import AppKit
import SwiftData
import SwiftUI

extension ContentView {
	/// Mount or unmount a collection on an agent: update disk first, then load intent, then refresh scans and status.
	@discardableResult
	func setMounted(
		collection: CollectionRecord,
		agentID: String,
		mount: Bool,
		expectedReaderImpact: GlobalMountReaderImpactPreview? = nil
	) -> Bool {
#if DEBUG
		if usesUIStateMatrixFixture {
			setUIStateMatrixFixtureMounted(collection: collection, agentID: agentID, mount: mount)
			return true
		}
#endif
		if let expectedReaderImpact {
			do {
				let fresh = try ProjectBindingService.globalMountReaderImpactPreview(
					collectionID: collection.id,
					agentID: agentID,
					desiredMounted: mount,
					modelContext: modelContext,
					skills: store.skills,
					compatibility: try projectBindingCompatibility(),
					previouslyRemovedAgentIDs: Set(
						expectedReaderImpact.previouslyRemovedAgentIDs
					)
				)
				guard fresh == expectedReaderImpact else {
					store.errorMessage = String(localized: "The Agent Mount or Project Binding state changed. Review a fresh preview.")
					return false
				}
			} catch {
				store.errorMessage = error.localizedDescription
				return false
			}
		}
		guard let definition = AgentRegistry.agent(id: agentID) else { return false }
		let resolution = CollectionSupport.resolveMemberIDs(collection.memberSkillIDs, skills: store.skills)
		let dir = AgentRegistry.resolvedSkillsDir(for: definition)
		var operationSucceeded = true
		if mount {
			var report = MountReport(
				skipped: resolution.missingIDs.map {
					.init(skillID: $0, reason: ActivationService.missingLibraryMemberReason)
				}
			)
			guard !resolution.members.isEmpty else {
				store.recordMountReport(report, collectionID: collection.id, agentID: agentID)
				refreshCollectionMountStatuses()
				return report.skipped.isEmpty
			}
			do {
				let mountReport = try ActivationService.mount(skills: resolution.members, agentSkillsDir: dir)
				report.changed.append(contentsOf: mountReport.changed)
				report.skipped.append(contentsOf: mountReport.skipped)
				if !collection.mountedAgentIDs.contains(agentID) {
					collection.mountedAgentIDs.append(agentID)
				}
				store.recordMountReport(report, collectionID: collection.id, agentID: agentID)
			} catch {
				// Only failure to create the agent skills directory throws; per-skill errors are in report.skipped.
				store.errorMessage = error.localizedDescription
				operationSucceeded = false
			}
		} else {
			let sharedIntentProtectedIDs = CollectionSupport.protectedMountedMemberIDs(
				excluding: collection,
				agentID: agentID,
				collections: collectionRecords,
				skills: store.skills,
				nativeEdges: NativeCollectionService.nativeEdges(modelContext: modelContext)
			)
			let projectProtectedIDs: Set<String>
			do {
				projectProtectedIDs = try ProjectBindingService.globalMountReaderImpactPreview(
					collectionID: collection.id,
					agentID: agentID,
					desiredMounted: false,
					modelContext: modelContext,
					skills: store.skills,
					compatibility: try projectBindingCompatibility()
				).protectedProjectMemberSkillIDs
			} catch {
				store.errorMessage = error.localizedDescription
				return false
			}
			let allProtectedIDs = sharedIntentProtectedIDs.union(projectProtectedIDs)
			let sharedIntentProtected = resolution.members.filter {
				sharedIntentProtectedIDs.contains($0.persistenceID)
				&& !projectProtectedIDs.contains($0.persistenceID)
			}
			let projectProtected = resolution.members.filter {
				projectProtectedIDs.contains($0.persistenceID)
			}
			let unmountable = resolution.members.filter {
				!allProtectedIDs.contains($0.persistenceID)
			}
			let unmountReport = ActivationService.unmount(skills: unmountable, agentSkillsDir: dir)
			var report = unmountReport
			report.skipped.append(contentsOf: resolution.missingIDs.map {
				.init(skillID: $0, reason: ActivationService.missingLibraryMemberReason)
			})
			report.skipped.append(contentsOf: sharedIntentProtected.map {
				.init(skillID: $0.persistenceID, reason: ActivationService.sharedCollectionReferenceReason)
			})
			report.skipped.append(contentsOf: projectProtected.map {
				.init(skillID: $0.persistenceID, reason: ActivationService.projectBindingReferenceReason)
			})
			// Keep the load intent when content remains (for example, a physical directory was not removed), so status stays amber and can be reapplied,
			// and a conflict is not reported as a successful unmount.
			if unmountReport.skipped.isEmpty && resolution.missingIDs.isEmpty {
				collection.mountedAgentIDs.removeAll { $0 == agentID }
			}
			operationSucceeded = unmountReport.skipped.isEmpty
			&& resolution.missingIDs.isEmpty
			store.recordMountReport(report, collectionID: collection.id, agentID: agentID)
		}
		refreshCollectionMountStatuses()
		Task {
			await store.reloadSkills()
			// Migration changes path-keyed IDs to name-keyed IDs; match member IDs by name after rescanning.
			reconcileCollectionMemberIDs()
			refreshCollectionMountStatuses()
		}
		return operationSucceeded
	}

	func refreshCollectionMountStatuses() {
#if DEBUG
		if usesUIStateMatrixFixture {
			applyUIStateMatrixFixtureStatuses(collections: collectionRecords)
			return
		}
#endif
		let nativeEdges = NativeCollectionService.nativeEdges(modelContext: modelContext)
		let services = NativeCollectionService.supportedHarnessIDs
			.filter { harnessID in
				NativeHarnessSettingsRecord.mode(of: harnessID, in: nativeHarnessSettings) == .native
				|| nativeEdges.contains { $0.agentID == harnessID }
			}
			.compactMap { NativeCollectionService.live(harnessID: $0, modelContext: modelContext) }
		guard let first = services.first else {
			store.refreshMountStatuses(collections: collectionRecords)
			return
		}
		// One materialized tree serves every harness; sync it once.
		first.syncMaterialized(collections: collectionRecords, skills: store.skills)
		let ledger = (try? first.ledger()) ?? []
		let observations = Dictionary(uniqueKeysWithValues: services.map {
			($0.adapter.harnessID, ($0, $0.adapter.observe(scope: .global, ledger: ledger)))
		})
		store.refreshMountStatuses(collections: collectionRecords) { collection, agentID in
			guard let (service, observation) = observations[agentID] else { return nil }
			let resolution = CollectionSupport.resolveMemberIDs(collection.memberSkillIDs, skills: store.skills)
			// A Collection on the Mount route keeps Mount status, even on a native harness.
			guard NativeCollectionService.usesNativeRoute(
				collectionID: collection.id,
				harnessID: agentID,
				mode: NativeHarnessSettingsRecord.mode(of: agentID, in: nativeHarnessSettings),
				nativeEdges: nativeEdges,
				hasMountIntent: collection.mountedAgentIDs.contains(agentID),
				members: resolution.members,
				missingMemberIDs: resolution.missingIDs,
				materializer: service.materializer
			) else { return nil }
			return service.status(
				collection: collection,
				members: resolution.members,
				missingMemberIDs: resolution.missingIDs,
				observation: observation,
				shadowing: NativeCollectionService.shadowing(
					harnessID: agentID,
					members: resolution.members,
					folders: NativeCollectionService.nativeFolders(
						harnessID: agentID, home: FileManager.default.homeDirectoryForCurrentUser)
				)
			)
		}
	}

	// MARK: - Native harness route

	/// Per Collection: see NativeCollectionService.usesNativeRoute. Default is Mount.
	func usesNativeRoute(collection: CollectionRecord, agentID: String) -> Bool {
		guard NativeCollectionService.supportedHarnessIDs.contains(agentID) else { return false }
		let resolution = CollectionSupport.resolveMemberIDs(collection.memberSkillIDs, skills: store.skills)
		return NativeCollectionService.usesNativeRoute(
			collectionID: collection.id,
			harnessID: agentID,
			mode: NativeHarnessSettingsRecord.mode(of: agentID, in: nativeHarnessSettings),
			nativeEdges: NativeCollectionService.nativeEdges(modelContext: modelContext),
			hasMountIntent: collection.mountedAgentIDs.contains(agentID),
			members: resolution.members,
			missingMemberIDs: resolution.missingIDs,
			materializer: CollectionMaterializer(root: AgentRegistry.skillsManagerHome())
		)
	}

	// MARK: - Agent switch

	var ampToggleTitle: String {
		pendingAmpAgentsToggle == true
		? String(localized: "Hide ~/.config/agents/skills in Amp?")
		: String(localized: "Show ~/.config/agents/skills in Amp again?")
	}

	var ampToggleButton: String {
		pendingAmpAgentsToggle == true ? String(localized: "Hide") : String(localized: "Show")
	}

	var ampToggleMessage: String {
		let key = AmpNativeAdapter.disableGlobalAgentsSkillsKey
		return pendingAmpAgentsToggle == true
		? String(localized: "Sets \(key): true in ~/.config/amp/settings.json (backed up first). Amp stops loading every Skill in ~/.config/agents/skills, including Skills of other tools and Collections still on links.")
		: String(localized: "Removes \(key), which Skills Manager set, from ~/.config/amp/settings.json.")
	}

	func prepareAgentSwitch(_ harnessID: String, _ direction: MountToNativeSwitch.Direction, keepLinks: Bool) {
		do {
			guard let switcher = MountToNativeSwitch.live(
				harnessID: harnessID, modelContext: modelContext, skills: store.skills,
				compatibility: try projectBindingCompatibility())
					else { return }
			pendingAgentSwitch = try switcher.plan(direction, keepLinks: keepLinks, skills: store.skills)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func executeAgentSwitch(_ plan: MountToNativeSwitch.Plan) {
		isSwitchingAgent = true
		Task { @MainActor in
			defer { isSwitchingAgent = false }
			do {
				guard let switcher = MountToNativeSwitch.live(
					harnessID: plan.harnessID, modelContext: modelContext, skills: store.skills,
					compatibility: try projectBindingCompatibility())
						else { return }
				let result = try await switcher.execute(plan, skills: store.skills)
				let lines = result.failed.map(\.1) + result.warnings
				+ (result.keptLinks.isEmpty ? [] : [String(localized: "Links kept: \(result.keptLinks.joined(separator: ", "))")])
				if !lines.isEmpty { store.errorMessage = lines.joined(separator: "\n") }
			} catch {
				store.errorMessage = error.localizedDescription
			}
			refreshCollectionMountStatuses()
			await store.reloadSkills()
			refreshCollectionMountStatuses()
		}
	}

	/// Amp's `disableGlobalAgentsSkills`, offered only once Amp is native: it hides canonical,
	/// which is Amp's Mount folder (spec §4.4). The record marks that Skills Manager set it.
	func setAmpAgentsToggle(_ enabled: Bool) {
		guard NativeHarnessSettingsRecord.mode(of: AmpNativeAdapter.harnessID, in: nativeHarnessSettings) == .native,
			  let amp = NativeCollectionService.liveAdapter(harnessID: AmpNativeAdapter.harnessID) as? AmpNativeAdapter
				else { return }
		let record = nativeHarnessSettings.first { $0.harnessID == AmpNativeAdapter.harnessID }
		switch amp.planToggle(key: AmpNativeAdapter.disableGlobalAgentsSkillsKey, enabled: enabled,
							  setByApp: record?.disableGlobalAgentsSkills == true) {
		case .unchanged:
			record?.disableGlobalAgentsSkills = enabled ? record?.disableGlobalAgentsSkills : nil
		case let .edit(edit):
			do {
				_ = try ConfigFileWriter(backupRoot: amp.backupRoot).write(edit.newText, replacing: edit.snapshot)
				record?.disableGlobalAgentsSkills = enabled ? true : nil
			} catch {
				store.errorMessage = error.localizedDescription
			}
		case let .refused(refusal):
			store.errorMessage = ProjectNativeConfigPlanner.describe(refusal)
		}
		try? modelContext.save()
	}

	func requestNativeChange(collection: CollectionRecord, agentID: String, enable: Bool) {
		let resolution = CollectionSupport.resolveMemberIDs(collection.memberSkillIDs, skills: store.skills)
		guard let service = NativeCollectionService.live(harnessID: agentID, modelContext: modelContext) else { return }
		do {
			pendingNativeChange = try service.preview(
				enable ? .enable : .disable,
				collection: collection,
				members: resolution.members,
				missingMemberIDs: resolution.missingIDs,
				allCollections: collectionRecords
			)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func applyNativeChange(_ preview: NativeCollectionService.Preview) {
		pendingNativeChange = nil
		guard let collection = collectionRecords.first(where: { $0.id == preview.collectionID }) else { return }
		let members = CollectionSupport.resolveMemberIDs(collection.memberSkillIDs, skills: store.skills).members
		guard let service = NativeCollectionService.live(harnessID: preview.harnessID, modelContext: modelContext) else { return }
		Task { @MainActor in
			do {
				let result = try await service.apply(preview, collection: collection, members: members)
				if !result.warnings.isEmpty {
					store.errorMessage = result.warnings.joined(separator: "\n")
				}
				// Links kept by the switch (or left by a failed check) would keep loading the
				// bare names. Off means off: remove the ones Mount owns and nothing else needs.
				if preview.action == .disable, !collection.mountedAgentIDs.contains(preview.harnessID) {
					_ = setMounted(collection: collection, agentID: preview.harnessID, mount: false)
				}
			} catch {
				store.errorMessage = error.localizedDescription
			}
			refreshCollectionMountStatuses()
			processNextPresetMountOperation()
		}
	}

	func reconcileCollectionMemberIDs() {
		guard pendingProjectLifecycle == nil else { return }
		// This only rewrites legacy IDs that resolve to the same physical Skill.
		// Never let identity reconciliation invalidate an open filesystem preview.
		for collection in collectionRecords {
			let reconciled = CollectionSupport.reconcileMemberIDs(collection.memberSkillIDs, skills: store.skills)
			if collection.memberSkillIDs != reconciled {
				collection.memberSkillIDs = reconciled
			}
		}
		// Project link rows on a pre-3.0 shared GitHub ID: the link's name says which Skill.
		let rows = (try? modelContext.fetch(FetchDescriptor<ManagedProjectLinkRecord>())) ?? []
		for row in rows {
			if let skillID = CollectionSupport.reconciledLinkSkillID(row.skillID, linkPath: row.linkPath, skills: store.skills),
			   skillID != row.skillID {
				row.skillID = skillID
			}
		}
	}

	func refreshSkillsCommand() {
#if DEBUG
		if usesUIStateMatrixFixture {
			seedUIStateMatrixFixture()
			return
		}
#endif
		Task { await store.reloadSkills() }
	}

	/// What mount and binding state depends on. A star or a translated description changes
	/// `store.skills` but none of this, so it no longer re-runs those refreshes.
	var skillPlacementSignature: [String] {
		store.skills.map { skill in
			[skill.id, skill.persistenceID, skill.directoryPath.path, skill.canonicalPath?.path ?? "",
			 skill.installState.rawValue, skill.compatibleAgents.joined(separator: ",")]
				.joined(separator: "|")
		}
	}

	/// Toggles a skill's star in both SwiftData and the state file shared with the TUI.
	func toggleStar(for skill: Skill) {
		let newValue = !skill.isStarred
		let record = SkillRecord.recordForStarWrite(for: skill, in: modelContext)
		record.isStarred = newValue
		guard !usesUIStateMatrixFixture else {
			if let index = store.skills.firstIndex(where: { $0.id == skill.id }) {
				store.skills[index].isStarred = newValue
			}
			return
		}
		store.setSkillStarred(skill, isStarred: newValue)
	}
}
