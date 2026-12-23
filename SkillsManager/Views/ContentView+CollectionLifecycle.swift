import AppKit
import SwiftData
import SwiftUI

extension ContentView {
	// MARK: - Collections

	@discardableResult
	func createPreset(name: String) -> CollectionRecord? {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		let id = UUID()
		let preset = CollectionRecord(
			id: id,
			name: trimmed,
			sortOrder: collectionRecords.count,
			slug: CollectionSlug.unique(for: id, taken: Set(collectionRecords.map(\.slug)))
		)
		modelContext.insert(preset)
		refreshCollectionMountStatuses()
		return preset
	}

	func duplicatePreset(_ preset: CollectionRecord) {
		let id = UUID()
		let copy = CollectionRecord(
			id: id,
			name: "\(preset.name) Copy",
			sortOrder: collectionRecords.count,
			memberSkillIDs: preset.memberSkillIDs,
			slug: CollectionSlug.unique(for: id, taken: Set(collectionRecords.map(\.slug)))
		)
		modelContext.insert(copy)
	}

	func applyPreset(_ preset: CollectionRecord, exclusively: Bool) {
		var operations: [PresetMountOperation] = []
		if exclusively {
			for other in collectionRecords where other.id != preset.id {
				for agentID in other.mountedAgentIDs {
					operations.append(PresetMountOperation(collectionID: other.id, agentID: agentID, mount: false))
				}
			}
		}
		for agentID in preset.mountedAgentIDs {
			operations.append(PresetMountOperation(collectionID: preset.id, agentID: agentID, mount: true))
		}
		guard !operations.isEmpty else {
			store.errorMessage = String(localized: "Choose at least one agent for this preset before applying it.")
			return
		}
		presetMountOperations = operations
		processNextPresetMountOperation()
	}

	func deactivatePreset(_ preset: CollectionRecord) {
		presetMountOperations = preset.mountedAgentIDs.map {
			PresetMountOperation(collectionID: preset.id, agentID: $0, mount: false)
		}
		processNextPresetMountOperation()
	}

	func cancelPresetMountOperations() {
		presetMountOperations.removeAll()
	}

	func processNextPresetMountOperation() {
		guard pendingGlobalMountReaderImpact == nil, pendingNativeChange == nil,
			  let operation = presetMountOperations.first else { return }
		presetMountOperations.removeFirst()
		guard let preset = collectionRecords.first(where: { $0.id == operation.collectionID }) else {
			processNextPresetMountOperation()
			return
		}
		requestSetMounted(collection: preset, agentID: operation.agentID, mount: operation.mount)
		if pendingGlobalMountReaderImpact == nil && pendingNativeChange == nil {
			processNextPresetMountOperation()
		}
	}



	func requestCollectionMemberChange(
		_ collection: CollectionRecord,
		desiredMemberSkillIDs: [String]
	) {
		guard !usesUIStateMatrixFixture else {
			collection.memberSkillIDs = desiredMemberSkillIDs
			refreshCollectionMountStatuses()
			return
		}
		do {
			let compatibility = try projectBindingCompatibility()
			let preview = try ProjectBindingService.collectionMemberChangePreview(
				collectionID: collection.id,
				desiredMemberSkillIDs: desiredMemberSkillIDs,
				modelContext: modelContext,
				skills: store.skills,
				compatibility: compatibility
			)
			if preview.affectedProjectIDs.isEmpty {
				_ = try ProjectBindingService.confirmCollectionMemberChange(
					preview,
					choice: .later,
					modelContext: modelContext,
					skills: { store.skills },
					compatibility: compatibility
				)
				refreshCollectionMountStatuses()
				reapplyLinkMounts(
					collectionID: collection.id,
					previousMemberSkillIDs: preview.expectedMemberSkillIDs
				)
			} else {
				pendingProjectLifecycle = .members(
					collectionName: collection.name,
					preview
				)
			}
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func skillUsage(_ skill: Skill) -> SkillUsage {
		let ids = Set([skill.persistenceID, skill.id] + [skill.legacyPersistenceID].compactMap { $0 })
		let collections = collectionRecords.filter { !ids.isDisjoint(with: $0.memberSkillIDs) }
		let collectionIDs = Set(collections.map(\.id))
		let agentNames = Set(collections.flatMap(\.mountedAgentIDs))
			.map { AgentRegistry.agent(id: $0)?.displayName ?? $0 }
		let projectNames = Set(projectBindingPresentations
			.filter { collectionIDs.contains($0.collectionID) }
			.map(\.projectName))
		return SkillUsage(
			collections: collections.map { .init(id: $0.id, name: $0.name) },
			agentNames: agentNames.sorted(),
			projectNames: projectNames.sorted()
		)
	}

	func renameCollection(_ collection: CollectionRecord, to name: String) {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmed.isEmpty { collection.name = trimmed }
	}

	func mountedAgentNames(_ agentIDs: [String]) -> String {
		agentIDs.map { AgentRegistry.agent(id: $0)?.displayName ?? $0 }.joined(separator: ", ")
	}

	func requestCollectionDeletion(
		_ collection: CollectionRecord,
		unmountFirst: Bool
	) {
		guard !usesUIStateMatrixFixture else {
			modelContext.delete(collection)
			return
		}
		do {
			let preview = try ProjectBindingService.collectionDeletionPreview(
				collectionID: collection.id,
				modelContext: modelContext,
				skills: store.skills,
				compatibility: try projectBindingCompatibility()
			)
			pendingProjectLifecycle = .deleteCollection(
				collectionName: collection.name,
				preview: preview,
				unmountFirst: unmountFirst
			)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func requestDiscoverSkillDeletion(_ entry: DiscoverSkill) {
		guard case let .installed(skill) = DiscoverLibraryMatcher.match(
			entry: entry,
			in: store.skills
		) else { return }
		requestSkillDeletion(skill, useTrash: false)
	}

	func requestSkillDeletion(_ skill: Skill, useTrash: Bool) {
		guard !usesUIStateMatrixFixture else { return }
		queuedSkillDeletions.append(QueuedSkillDeletion(
			skill: skill,
			useTrash: useTrash
		))
		presentNextQueuedSkillDeletion()
	}

	/// True when deleting the Skill touches a Collection, a bound project or a ledger entry,
	/// so the cleanup preview opens and confirms on its own.
	func skillDeletionNeedsPreview(_ skill: Skill) -> Bool {
		guard !usesUIStateMatrixFixture,
			  let compatibility = try? projectBindingCompatibility(),
			  let preview = try? ProjectBindingService.librarySkillDeletionPreview(
				skill: skill,
				modelContext: modelContext,
				skills: store.skills,
				compatibility: compatibility
			  )
				else { return false }
		return !(preview.affectedCollectionIDs.isEmpty
				 && preview.affectedProjectIDs.isEmpty
				 && preview.affectedLedgers.isEmpty)
	}

	func presentNextQueuedSkillDeletion() {
		guard !isProcessingQueuedSkillDeletion,
			  pendingProjectLifecycle == nil,
			  !queuedSkillDeletions.isEmpty
				else { return }
		isProcessingQueuedSkillDeletion = true
		let request = queuedSkillDeletions.removeFirst()
		do {
			let preview = try ProjectBindingService.librarySkillDeletionPreview(
				skill: request.skill,
				modelContext: modelContext,
				skills: store.skills,
				compatibility: try projectBindingCompatibility()
			)
			if preview.affectedCollectionIDs.isEmpty
				&& preview.affectedProjectIDs.isEmpty
				&& preview.affectedLedgers.isEmpty {
				Task { @MainActor in
					do {
						try await removeSkillAfterLifecycleThrowing(
							request.skill,
							useTrash: request.useTrash
						)
					} catch {
						store.errorMessage = error.localizedDescription
					}
					isProcessingQueuedSkillDeletion = false
					presentNextQueuedSkillDeletion()
				}
			} else {
				pendingProjectLifecycle = .deleteSkill(
					skill: request.skill,
					preview: preview,
					useTrash: request.useTrash
				)
			}
		} catch {
			store.errorMessage = error.localizedDescription
			isProcessingQueuedSkillDeletion = false
			presentNextQueuedSkillDeletion()
		}
	}

	func prepareReapplyAll() {
		do {
			pendingProjectLifecycle = .reapply(try ProjectBindingService.reapplyAllPreview(
				modelContext: modelContext,
				skills: store.skills,
				compatibility: try projectBindingCompatibility()
			))
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func prepareCleanStaleLinks() {
		do {
			pendingProjectLifecycle = .cleanStale(
				try ProjectBindingService.cleanStaleLinksPreview(
					modelContext: modelContext,
					skills: store.skills,
					compatibility: try projectBindingCompatibility()
				)
			)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	/// After members change, bring agents that load this Collection through links up to date:
	/// remove links for dropped members that nothing else protects, then mount current members.
	/// Native agents read the materialized Collection directly.
	func reapplyLinkMounts(collectionID: UUID, previousMemberSkillIDs: [String]) {
		guard let collection = collectionRecords.first(where: { $0.id == collectionID }) else { return }
		let linkMountedAgents = collection.mountedAgentIDs.filter {
			!usesNativeRoute(collection: collection, agentID: $0)
		}
		guard !linkMountedAgents.isEmpty else { return }

		let previousMembers = CollectionSupport.resolveMemberIDs(previousMemberSkillIDs, skills: store.skills).members
		let currentResolution = CollectionSupport.resolveMemberIDs(collection.memberSkillIDs, skills: store.skills)
		let currentIDs = Set(currentResolution.members.map(\.persistenceID))
		let hasRemovedMembers = previousMembers.contains { !currentIDs.contains($0.persistenceID) }

		var didUnmountRemoved = false
		if hasRemovedMembers {
			do {
				let protectedProjectPaths = try ProjectBindingService.protectedProjectLinkPaths(
					modelContext: modelContext,
					skills: store.skills,
					compatibility: try projectBindingCompatibility()
				)
				let nativeEdges = NativeCollectionService.nativeEdges(modelContext: modelContext)
				for agentID in linkMountedAgents {
					guard let definition = AgentRegistry.agent(id: agentID) else { continue }
					let dir = AgentRegistry.resolvedSkillsDir(for: definition)
					let unmountable = CollectionSupport.unmountableRemovedMembers(
						previousMemberSkillIDs: previousMemberSkillIDs,
						currentMemberSkillIDs: collection.memberSkillIDs,
						agentID: agentID,
						agentSkillsDir: dir,
						collections: collectionRecords,
						skills: store.skills,
						protectedProjectLinkPaths: protectedProjectPaths,
						nativeEdges: nativeEdges
					)
					if !unmountable.isEmpty {
						let report = ActivationService.unmount(skills: unmountable, agentSkillsDir: dir)
						didUnmountRemoved = didUnmountRemoved || !report.changed.isEmpty
					}
				}
			} catch {
				store.errorMessage = error.localizedDescription
			}
		}

		for agentID in linkMountedAgents {
			requestSetMounted(collection: collection, agentID: agentID, mount: true)
		}

		if didUnmountRemoved && currentResolution.members.isEmpty {
			Task {
				await store.reloadSkills()
				reconcileCollectionMemberIDs()
				refreshCollectionMountStatuses()
			}
		}
	}

	func applyMemberChange(
		_ preview: ProjectCollectionMemberChangePreview,
		choice: ProjectCollectionMemberChangeChoice
	) {
		do {
			let result = try ProjectBindingService.confirmCollectionMemberChange(
				preview,
				choice: choice,
				modelContext: modelContext,
				skills: { store.skills },
				compatibility: try projectBindingCompatibility()
			)
			pendingProjectLifecycle = nil
			refreshCollectionMountStatuses()
			refreshProjectBindingOverview()
			reapplyLinkMounts(
				collectionID: preview.collectionID,
				previousMemberSkillIDs: preview.expectedMemberSkillIDs
			)
			if let report = result.executionReport,
			   ProjectBindingService.lifecycleExecutionNeedsAttention(report) {
				store.errorMessage = String(localized: "The member change was saved, but some Project links still need Reapply.")
			}
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	/// The user-level config entries a delete removes first, from the ledger.
	func nativeDeletionText(collectionID: UUID) -> String {
		let rows = ((try? modelContext.fetch(FetchDescriptor<ManagedConfigEntryRecord>())) ?? [])
			.filter { $0.collectionID == collectionID && $0.scope == NativeConfigScope.global.storageName }
		guard !rows.isEmpty else { return "" }
		let lines = rows.map { row in
			let agent = AgentRegistry.agent(id: row.harnessID)?.displayName ?? row.harnessID
			return String(localized: "\(agent): remove \(row.keyPath.joined(separator: ".")) = \(row.writtenValue) from \(row.filePath)")
		}.sorted()
		return "\n\n" + String(localized: "It is first turned off where it loads natively:") + "\n" + lines.joined(separator: "\n")
	}

	/// Native edges go first, each through a fresh plan, so a delete never strands a config
	/// entry. Then the deletion continues only if its own preview is unchanged.
	func disableNativeThenDelete(
		_ preview: ProjectCollectionDeletionPreview,
		harnessIDs: [String],
		unmountFirst: Bool,
		forceForget: Bool
	) {
		Task { @MainActor in
			do {
				guard let collection = collectionRecords.first(where: { $0.id == preview.collectionID }) else { return }
				let resolution = CollectionSupport.resolveMemberIDs(collection.memberSkillIDs, skills: store.skills)
				for harnessID in harnessIDs {
					guard let service = NativeCollectionService.live(harnessID: harnessID, modelContext: modelContext) else { continue }
					let disable = try service.preview(
						.disable, collection: collection, members: resolution.members,
						missingMemberIDs: resolution.missingIDs, allCollections: collectionRecords)
					guard !disable.isBlocked else {
						let reason = disable.change?.refusal.map(ProjectNativeConfigPlanner.describe) ?? String(localized: "Blocked")
						let agent = AgentRegistry.agent(id: harnessID)?.displayName ?? harnessID
						guard forceForget else {
							store.errorMessage = String(localized: "\(collection.name) could not be turned off in \(agent): \(reason) The Collection was kept. Use Delete Anyway to forget the entry and leave it in the file.")
							return
						}
						// Force Forget (plan §2): drop the rows, touch no file, name what is left.
						let rows = try modelContext.fetch(FetchDescriptor<ManagedConfigEntryRecord>()).filter {
							$0.collectionID == collection.id && $0.harnessID == harnessID
							&& $0.scope == NativeConfigScope.global.storageName
						}
						let left = rows.map { String(localized: "\($0.keyPath.joined(separator: ".")) in \($0.filePath)") }
						rows.forEach(modelContext.delete)
						collection.mountedAgentIDs.removeAll { $0 == harnessID }
						try modelContext.save()
						store.errorMessage = String(localized: "Left in \(agent)'s config, no longer managed: \(left.joined(separator: ", ")). \(reason)")
						continue
					}
					let result = try await service.apply(disable, collection: collection, members: resolution.members)
					if !result.warnings.isEmpty { store.errorMessage = result.warnings.joined(separator: "\n") }
				}
				let fresh = try ProjectBindingService.collectionDeletionPreview(
					collectionID: preview.collectionID,
					modelContext: modelContext,
					skills: store.skills,
					compatibility: try projectBindingCompatibility()
				)
				guard fresh.globalMountReaderImpacts == preview.globalMountReaderImpacts,
					  fresh.removal.changeSet.sameEffect(as: preview.removal.changeSet)
						else {
					refreshCollectionMountStatuses()
					pendingProjectLifecycle = .deleteCollection(collectionName: fresh.expectedName, preview: fresh, unmountFirst: unmountFirst)
					store.errorMessage = String(localized: "The Collection is off in native agents now, but its links or Project Bindings changed. Review the fresh preview.")
					return
				}
				deleteCollection(fresh, unmountFirst: unmountFirst, forceForget: forceForget)
			} catch {
				store.errorMessage = error.localizedDescription
				refreshCollectionMountStatuses()
			}
		}
	}

	func deleteCollection(
		_ preview: ProjectCollectionDeletionPreview,
		unmountFirst: Bool,
		forceForget: Bool
	) {
		let nativeHarnessIDs = NativeCollectionService.nativeEdges(modelContext: modelContext)
			.filter { $0.collectionID == preview.collectionID }.map(\.agentID).sorted()
		if !nativeHarnessIDs.isEmpty {
			disableNativeThenDelete(preview, harnessIDs: nativeHarnessIDs, unmountFirst: unmountFirst, forceForget: forceForget)
			return
		}
		do {
			let compatibility = try projectBindingCompatibility()
			var currentPreview = preview
			if unmountFirst {
				let collections = try modelContext.fetch(FetchDescriptor<CollectionRecord>())
				guard let collection = collections.first(where: {
					$0.id == preview.collectionID
				}) else {
					throw ProjectBindingExecutionError.collectionNotFound(preview.collectionID)
				}
				guard collection.name == preview.expectedName,
					  collection.memberSkillIDs == preview.expectedMemberSkillIDs,
					  collection.mountedAgentIDs == preview.expectedMountedAgentIDs
						else {
					throw ProjectBindingExecutionError.collectionChanged(preview.collectionID)
				}
				let freshDeletionPreview = try ProjectBindingService.collectionDeletionPreview(
					collectionID: collection.id,
					modelContext: modelContext,
					skills: store.skills,
					compatibility: compatibility
				)
				guard freshDeletionPreview.globalMountReaderImpacts
						== preview.globalMountReaderImpacts else {
					throw ProjectBindingExecutionError.bindingSetChanged
				}
				let allUnmounted = collection.mountedAgentIDs.sorted()
					.map { agentID in
						setMounted(
							collection: collection,
							agentID: agentID,
							mount: false,
							expectedReaderImpact: preview.globalMountReaderImpacts.first {
								$0.agentID == agentID
							}
						)
					}
					.allSatisfy { $0 }
				guard allUnmounted else {
					store.errorMessage = String(localized: "Collection links could not all be unmounted. The Collection was kept so you can retry.")
					return
				}
				currentPreview = try ProjectBindingService.collectionDeletionPreview(
					collectionID: preview.collectionID,
					modelContext: modelContext,
					skills: store.skills,
					compatibility: compatibility
				)
				guard currentPreview.removal.bindings == preview.removal.bindings,
					  currentPreview.removal.affectedProjectIDs
						== preview.removal.affectedProjectIDs,
					  currentPreview.expectedName == preview.expectedName,
					  currentPreview.expectedMemberSkillIDs == preview.expectedMemberSkillIDs
						else {
					throw ProjectBindingExecutionError.bindingSetChanged
				}
			}
			if forceForget {
				let cleanup = try ProjectBindingService.confirmCollectionDeletion(
					currentPreview,
					modelContext: modelContext,
					skills: { store.skills },
					compatibility: compatibility
				)
				if cleanup.finalization == .blocked {
					let remaining = try ProjectBindingService.collectionDeletionPreview(
						collectionID: currentPreview.collectionID,
						modelContext: modelContext,
						skills: store.skills,
						compatibility: compatibility
					)
					try ProjectBindingService.forceForgetBindings(
						remaining.removal,
						deletingCollection: remaining,
						modelContext: modelContext,
						skills: store.skills,
						compatibility: compatibility
					)
				}
			} else {
				let result = try ProjectBindingService.confirmCollectionDeletion(
					currentPreview,
					modelContext: modelContext,
					skills: { store.skills },
					compatibility: compatibility
				)
				defer { showNativeConfigOutcome(result.executionReport) }
				guard result.finalization == .finalized else {
					let fresh = try ProjectBindingService.collectionDeletionPreview(
						collectionID: currentPreview.collectionID,
						modelContext: modelContext,
						skills: store.skills,
						compatibility: compatibility
					)
					pendingProjectLifecycle = .deleteCollection(
						collectionName: fresh.expectedName,
						preview: fresh,
						unmountFirst: false
					)
					store.errorMessage = String(localized: "Project cleanup is incomplete. The Collection and its Bindings were kept. Retry, or explicitly leave unresolved-link debt.")
					return
				}
			}
			pendingProjectLifecycle = nil
			selectedFilter = .controlCenter
			refreshCollectionMountStatuses()
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func deleteSkill(
		_ skill: Skill,
		preview: ProjectLibrarySkillDeletionPreview,
		useTrash: Bool,
		allowDebt: Bool
	) {
		Task { @MainActor in
			do {
				let cleanup = try ProjectBindingService.confirmLibrarySkillProjectCleanup(
					preview,
					modelContext: modelContext,
					skills: { store.skills },
					compatibility: try projectBindingCompatibility()
				)
				if cleanup.finalization == .blocked && !allowDebt {
					let fresh = try ProjectBindingService.librarySkillDeletionPreview(
						skill: skill,
						modelContext: modelContext,
						skills: store.skills,
						compatibility: try projectBindingCompatibility()
					)
					pendingProjectLifecycle = .deleteSkill(
						skill: skill,
						preview: fresh,
						useTrash: useTrash
					)
					store.errorMessage = String(localized: "Project cleanup is incomplete. The Library Skill and Collection memberships were kept.")
					return
				}
				let leavesDebt = cleanup.finalization == .blocked
				let changedDebtIDs = try ProjectBindingService.commitLibrarySkillDeletionMembership(
					preview,
					leavingUnresolvedLinks: leavesDebt,
					modelContext: modelContext
				)
				do {
					try await removeSkillAfterLifecycleThrowing(skill, useTrash: useTrash)
				} catch {
					let operationError = error
					let sourceStillExists = skillRemovalSourceStillExists(
						skill,
						useTrash: useTrash
					)
					if sourceStillExists {
						do {
							try ProjectBindingService.restoreLibrarySkillDeletionMembership(
								preview,
								restoringLedgerIDs: changedDebtIDs,
								modelContext: modelContext
							)
						} catch {
							throw ProjectLifecycleCompensationError(
								operationError: operationError,
								compensationError: error
							)
						}
						throw ProjectLifecycleRemovalError(operationError: operationError)
					}
					throw operationError
				}
				pendingProjectLifecycle = nil
				selectedSkill = nil
				refreshCollectionMountStatuses()
			} catch {
				store.errorMessage = error.localizedDescription
			}
		}
	}

	func executeBatch(_ preview: ProjectBindingBatchPreview) {
		Task { @MainActor in
			if let failure = await prepareNativeHarnesses(preview.changeSet.configOperations) {
				store.errorMessage = failure
				return
			}
			runBatch(preview)
		}
	}

	func runBatch(_ preview: ProjectBindingBatchPreview) {
		do {
			let result = try ProjectBindingService.executeBatchLifecycle(
				preview,
				modelContext: modelContext,
				skills: { store.skills },
				compatibility: try projectBindingCompatibility()
			)
			pendingProjectLifecycle = nil
			refreshProjectBindingOverview()
			defer { showNativeConfigOutcome(result.executionReport) }
			if result.finalization == .blocked {
				switch preview.executionProjection.operationSelection {
				case .reapplyOnly:
					pendingProjectLifecycle = .reapply(
						try ProjectBindingService.reapplyAllPreview(
							modelContext: modelContext,
							skills: store.skills,
							compatibility: try projectBindingCompatibility()
						)
					)
				case .removalsOnly:
					pendingProjectLifecycle = .cleanStale(
						try ProjectBindingService.cleanStaleLinksPreview(
							modelContext: modelContext,
							skills: store.skills,
							compatibility: try projectBindingCompatibility()
						)
					)
				case .all:
					break
				}
				store.errorMessage = String(localized: "Some Project Binding changes could not be completed. The remaining items are still visible for retry.")
			}
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func prepareBindingRemoval(_ binding: ProjectCollectionBindingRecord) {
		do {
			let preview = try ProjectBindingService.bindingRemovalPreview(
				bindingIDs: [binding.id],
				modelContext: modelContext,
				skills: store.skills,
				compatibility: try projectBindingCompatibility()
			)
			pendingProjectLifecycle = .removeBindings(
				title: bindingMenuLabel(binding),
				preview
			)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func removeBindings(
		_ preview: ProjectBindingRemovalPreview,
		forceForget: Bool
	) {
		do {
			let compatibility = try projectBindingCompatibility()
			let result = try ProjectBindingService.confirmBindingRemoval(
				preview,
				modelContext: modelContext,
				skills: { store.skills },
				compatibility: compatibility
			)
			defer { showNativeConfigOutcome(result.executionReport) }
			if result.finalization == .blocked && forceForget {
				let remaining = try ProjectBindingService.bindingRemovalPreview(
					bindingIDs: preview.bindings.map(\.id),
					modelContext: modelContext,
					skills: store.skills,
					compatibility: compatibility
				)
				try ProjectBindingService.forceForgetBindings(
					remaining,
					modelContext: modelContext,
					skills: store.skills,
					compatibility: compatibility
				)
			} else if result.finalization == .blocked {
				let fresh = try ProjectBindingService.bindingRemovalPreview(
					bindingIDs: preview.bindings.map(\.id),
					modelContext: modelContext,
					skills: store.skills,
					compatibility: compatibility
				)
				let freshTitle = fresh.bindings.first.flatMap { snapshot in
					projectBindingRecords.first { $0.id == snapshot.id }
				}.map(bindingMenuLabel) ?? "the selected Binding"
				pendingProjectLifecycle = .removeBindings(
					title: freshTitle,
					fresh
				)
				store.errorMessage = String(localized: "Project cleanup is incomplete. The Binding was kept so you can retry.")
				return
			}
			pendingProjectLifecycle = nil
			refreshProjectBindingOverview()
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func prepareUnresolvedDebt(retry: Bool) {
		do {
			let preview = try ProjectBindingService.unresolvedDebtPreview(
				ledgerIDs: unresolvedProjectLinks.map(\.id),
				modelContext: modelContext,
				skills: store.skills,
				compatibility: try projectBindingCompatibility()
			)
			pendingProjectLifecycle = retry ? .retryDebt(preview) : .dismissDebt(preview)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func retryDebt(_ preview: ProjectBindingDebtPreview) {
		do {
			let result = try ProjectBindingService.retryUnresolvedDebt(
				preview,
				modelContext: modelContext,
				skills: { store.skills },
				compatibility: try projectBindingCompatibility()
			)
			pendingProjectLifecycle = nil
			if result.finalization == .blocked {
				let selectedIDs = Set(preview.ledgers.map(\.id))
				let remainingIDs = try modelContext.fetch(
					FetchDescriptor<ManagedProjectLinkRecord>()
				).filter {
					selectedIDs.contains($0.id)
					&& $0.typedCleanupState == .unresolved
				}.map(\.id)
				if !remainingIDs.isEmpty {
					pendingProjectLifecycle = .retryDebt(
						try ProjectBindingService.unresolvedDebtPreview(
							ledgerIDs: remainingIDs,
							modelContext: modelContext,
							skills: store.skills,
							compatibility: try projectBindingCompatibility()
						)
					)
				}
				store.errorMessage = String(localized: "Some unresolved links still need attention. Their ledger records were kept for retry.")
			}
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func dismissDebt(_ preview: ProjectBindingDebtPreview) {
		do {
			try ProjectBindingService.dismissUnresolvedDebt(
				preview,
				modelContext: modelContext
			)
			pendingProjectLifecycle = nil
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func prepareUnownedLinkRemoval(
		_ conflict: ProjectBindingConflict
	) -> ProjectUnownedLinkRemovalPreview? {
		guard let projectID = conflict.projectID,
			  let destinationID = conflict.destinationIDs.first,
			  let linkPath = conflict.linkPath
				else {
			store.errorMessage = String(localized: "The unowned link preview is incomplete. Refresh Project Bindings and try again.")
			return nil
		}
		do {
			guard let preview = try ProjectBindingService.unownedLinkRemovalPreview(
				projectID: projectID,
				destinationID: destinationID,
				linkPath: linkPath,
				modelContext: modelContext,
				skills: store.skills,
				compatibility: try projectBindingCompatibility()
			) else {
				store.errorMessage = String(localized: "The unowned link changed after preview. Refresh Project Bindings and try again.")
				return nil
			}
			return preview
		} catch {
			store.errorMessage = error.localizedDescription
			return nil
		}
	}

	func removeUnownedLink(_ preview: ProjectUnownedLinkRemovalPreview) {
		do {
			let result = ProjectBindingService.removeSelectedUnownedLink(
				preview,
				modelContext: modelContext,
				skills: store.skills,
				compatibility: try projectBindingCompatibility()
			)
			switch result {
			case .removed:
				pendingProjectLifecycle = nil
			case let .skipped(reason):
				store.errorMessage = String(localized: "The unowned link was not removed: \(String(describing: reason)).")
			case let .failed(message):
				store.errorMessage = message
			}
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func bindingMenuLabel(_ binding: ProjectCollectionBindingRecord) -> String {
		let project = boundProjectRecords.first { $0.id == binding.projectID }
			.map { URL(fileURLWithPath: $0.path).lastPathComponent }
		?? String(localized: "Missing Project")
		let collection = collectionRecords.first { $0.id == binding.collectionID }?.name
		?? String(localized: "Missing Collection")
		return "\(project) — \(collection)"
	}

	func debtDismissalChangeSet(
		_ preview: ProjectBindingDebtPreview
	) -> ProjectBindingChangeSet {
		ProjectBindingChangeSet(
			linksToCreate: [],
			linksToRemove: [],
			linksToRetarget: [],
			excludeEntriesToAdd: [],
			excludeEntriesToRemove: [],
			conflicts: [],
			unavailableProjects: [],
			unresolvedOwnedLinks: preview.ledgers.map {
				UnresolvedOwnedProjectLink(
					ledgerID: $0.id,
					projectID: $0.projectID,
					linkPath: $0.linkPath,
					reason: .cleanupDebt
				)
			},
			readerOutcomes: [],
			gitExcludeProbes: []
		)
	}

	func removeSkillAfterLifecycleThrowing(
		_ skill: Skill,
		useTrash: Bool
	) async throws {
		if useTrash {
			try await store.moveSkillToTrashThrowing(skill)
		} else {
			try await store.deleteSkillFromLibrary(skill)
		}
	}

	func skillRemovalSourceStillExists(_ skill: Skill, useTrash: Bool) -> Bool {
		let target = useTrash
		? skill.trashTargetURL
		: skill.canonicalPath ?? skill.trashTargetURL
		return FileManager.default.fileExists(atPath: target.path)
	}

	func requestSetMounted(
		collection: CollectionRecord,
		agentID: String,
		mount: Bool
	) {
		guard !usesUIStateMatrixFixture else {
			_ = setMounted(collection: collection, agentID: agentID, mount: mount)
			return
		}
		if usesNativeRoute(collection: collection, agentID: agentID) {
			requestNativeChange(collection: collection, agentID: agentID, enable: mount)
			return
		}
		do {
			let preview = try ProjectBindingService.globalMountReaderImpactPreview(
				collectionID: collection.id,
				agentID: agentID,
				desiredMounted: mount,
				modelContext: modelContext,
				skills: store.skills,
				compatibility: try projectBindingCompatibility()
			)
			if preview.readerOutcomeChanges.isEmpty {
				_ = setMounted(
					collection: collection,
					agentID: agentID,
					mount: mount,
					expectedReaderImpact: preview
				)
			} else {
				pendingGlobalMountReaderImpact = preview
			}
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func prepareLegacyMountMigration(_ phase: LegacyMountMigrationPhase) {
		do {
			let changeSet = try LegacyMountMigrationService.preview(
				phase: phase,
				modelContext: modelContext,
				skills: store.skills,
				compatibility: try projectBindingCompatibility()
			)
			pendingLegacyMountMigration = PendingLegacyMountMigration(changeSet: changeSet)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func executeLegacyMountMigration(_ preview: LegacyMountMigrationChangeSet) {
		do {
			let compatibility = try projectBindingCompatibility()
			let report = LegacyMountMigrationService.execute(
				preview,
				modelContext: modelContext,
				skills: { store.skills },
				compatibility: compatibility
			)
			pendingLegacyMountMigration = nil
			refreshCollectionMountStatuses()
			if !report.skipped.isEmpty || !report.rollbackFailures.isEmpty {
				let skipped = report.skipped.prefix(3).map {
					"\($0.linkPath): \(legacyMigrationSkipReasonText($0.reason))"
				}
				let rollbacks = report.rollbackFailures.prefix(3).map {
					String(localized: "Rollback failed: \($0)")
				}
				store.errorMessage = ([
					String(localized: "The Codex migration completed with items that need attention."),
				] + skipped + rollbacks).joined(separator: "\n")
			}
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func confirmGlobalMountReaderImpact(
		_ preview: GlobalMountReaderImpactPreview
	) {
		do {
			let fresh = try ProjectBindingService.globalMountReaderImpactPreview(
				collectionID: preview.collectionID,
				agentID: preview.agentID,
				desiredMounted: preview.desiredMounted,
				modelContext: modelContext,
				skills: store.skills,
				compatibility: try projectBindingCompatibility()
			)
			guard fresh == preview,
				  let collection = collectionRecords.first(where: {
					  $0.id == preview.collectionID
				  }) else {
				store.errorMessage = String(localized: "The Agent Mount or Project Binding state changed. Review a fresh preview.")
				pendingGlobalMountReaderImpact = fresh
				return
			}
			pendingGlobalMountReaderImpact = nil
			_ = setMounted(
				collection: collection,
				agentID: preview.agentID,
				mount: preview.desiredMounted,
				expectedReaderImpact: preview
			)
			processNextPresetMountOperation()
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

}
