import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension ContentView {
	var body: some View {
		splitView
			.environment(\.skillDeletionNeedsPreview, SkillDeletionNeedsPreview(action: skillDeletionNeedsPreview))
			.environment(\.sharedSkillSearchText, $skillSearchText)
			.preferredColorScheme(uiStateMatrixPreferredColorScheme)
			.onChange(of: selectedFilter) {
				selectedSkill = nil
				selectedAgentDoc = nil
				selectedDiscoverSkillID = nil
				selectedConflict = nil
			}
			.fileImporter(
				isPresented: Binding(
					get: { projectPickerPurpose != nil },
					set: {
						if !$0 {
							closedProjectPickerPurpose = projectPickerPurpose
							projectPickerPurpose = nil
						}
					}
				),
				allowedContentTypes: [.folder]
			) { result in
				guard !usesUIStateMatrixFixture else { return }
				handleProjectPickerResult(result)
			}
			.toolbar {
				// One group shares a single toolbar background instead of a large bubble per button.
				ToolbarItemGroup(placement: .primaryAction) {
					Button {
						pendingImport = ImportRequest(preselected: [])
					} label: {
						Label("Import Skills…", systemImage: "tray.and.arrow.down")
					}
					.disabled(usesUIStateMatrixFixture)
					.help("Move chosen Skills into the Skills Manager library")
					Menu {
						ForEach(NativeCollectionService.supportedHarnessIDs, id: \.self) { harnessID in
							let name = AgentRegistry.agent(id: harnessID)?.displayName ?? harnessID
							let isNative = NativeHarnessSettingsRecord.mode(of: harnessID, in: nativeHarnessSettings) == .native
							// A partial switch leaves native Collections with the mode still on links.
							let hasNativeEdges = NativeCollectionService.nativeEdges(modelContext: modelContext)
								.contains { $0.agentID == harnessID }
							Button(isNative ? String(localized: "\(name): Move Remaining Collections to Native…") : String(localized: "\(name): Load Natively…")) {
								prepareAgentSwitch(harnessID, .toNative, keepLinks: false)
							}
							if isNative || hasNativeEdges {
								Button("\(name): Switch Back to Links…") {
									prepareAgentSwitch(harnessID, .toMount, keepLinks: false)
								}
							}
						}
						if NativeHarnessSettingsRecord.mode(of: AmpNativeAdapter.harnessID, in: nativeHarnessSettings) == .native {
							Divider()
							let hidden = nativeHarnessSettings.first { $0.harnessID == AmpNativeAdapter.harnessID }?
								.disableGlobalAgentsSkills == true
							Button(hidden ? String(localized: "Amp: Show ~/.config/agents/skills Again…") : String(localized: "Amp: Hide ~/.config/agents/skills…")) {
								pendingAmpAgentsToggle = !hidden
							}
						}
					} label: {
						Label("Agent Loading", systemImage: "arrow.left.arrow.right")
					}
					.disabled(usesUIStateMatrixFixture || isSwitchingAgent)
					.menuIndicator(.hidden)
					.help("Move an agent between links and loading from the Skills Manager library")

					// Only when there is something to apply, clean or unbind.
					if !(projectBindingRecords.isEmpty && managedProjectLinkRecords.isEmpty) {
						Menu {
							Button("Reapply All") {
								prepareReapplyAll()
							}
							Button("Clean Stale Links") {
								prepareCleanStaleLinks()
							}
							if !projectBindingRecords.isEmpty {
								Divider()
								Menu("Unbind Project Collection") {
									ForEach(projectBindingRecords.sorted {
										bindingMenuLabel($0) < bindingMenuLabel($1)
									}, id: \.id) { binding in
										Button(bindingMenuLabel(binding)) {
											prepareBindingRemoval(binding)
										}
									}
								}
							}
							if !unresolvedProjectLinks.isEmpty {
								Divider()
								Button("Retry Unresolved Links") {
									prepareUnresolvedDebt(retry: true)
								}
								Button("Dismiss Unresolved Link Records", role: .destructive) {
									prepareUnresolvedDebt(retry: false)
								}
							}
						} label: {
							Label("Project Bindings", systemImage: "link.badge.plus")
						}
						.help("Preview explicit Project Binding changes")
						.menuIndicator(.hidden)
					}

					if hasLegacyCodexMountIntent {
						Menu {
							Button("Create Official Codex Links…") {
								prepareLegacyMountMigration(.createOfficialLinks)
							}
							Button("Clean Up Legacy Codex Links…", role: .destructive) {
								prepareLegacyMountMigration(.cleanupLegacyLinks)
							}
						} label: {
							Label("Codex Mount Migration", systemImage: "arrow.triangle.2.circlepath")
						}
						.help("Preview migration from ~/.codex/skills to ~/.agents/skills")
						.menuIndicator(.hidden)
					}

					Button {
						projectPickerPurpose = .scan
					} label: {
						Label("Open Project", systemImage: "folder.badge.plus")
					}
					.disabled(usesUIStateMatrixFixture)
					.help("Open a project folder to scan for local skills")
				}
			}
			.sheet(isPresented: $isNewAgentDocPresented) {
				NewAgentDocView { fileName, content in
					await store.createAgentDoc(fileName: fileName, content: content)
				}
			}
			.sheet(isPresented: $isAgentDocTargetsPresented) {
				if let projectURL = store.currentProjectURL {
					AgentDocTargetsView(projectURL: projectURL, manifest: store.agentDocsManifest) { targets in
						await store.setAgentDocTargets(targets)
					}
				}
			}
			.sheet(item: $pendingCollectionAdd) { request in
				CollectionPickerSheet(
					collections: collectionRecords,
					onPick: { collection in
						let newIDs = request.skills.filter { skill in
							!collection.memberSkillIDs.contains(where: {
								CollectionSupport.memberID($0, matches: skill, skills: store.skills)
							})
						}.map(\.persistenceID)
						if !newIDs.isEmpty {
							requestCollectionMemberChange(
								collection,
								desiredMemberSkillIDs: collection.memberSkillIDs + newIDs
							)
						}
					},
					onCreate: { name in
						let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
						guard !trimmed.isEmpty else { return }
						let id = UUID()
						let record = CollectionRecord(
							id: id,
							name: trimmed,
							sortOrder: collectionRecords.count,
							memberSkillIDs: request.skills.map(\.persistenceID),
							slug: CollectionSlug.unique(for: id, taken: Set(collectionRecords.map(\.slug)))
						)
						modelContext.insert(record)
						refreshCollectionMountStatuses()
					}
				)
			}
			.sheet(item: $pendingProjectLifecycle, onDismiss: {
				if isProcessingQueuedSkillDeletion {
					isProcessingQueuedSkillDeletion = false
				}
				presentNextQueuedSkillDeletion()
			}) { action in
				projectLifecyclePreviewSheet(action)
			}
			.sheet(item: $pendingGlobalMountReaderImpact) { preview in
				GlobalMountReaderImpactSheet(
					preview: preview,
					projectNames: projectNames,
						onConfirm: { confirmGlobalMountReaderImpact(preview) },
						onCancel: cancelPresetMountOperations
				)
			}
			.sheet(item: $pendingImport) { request in
				let service = LibraryImportService.live(modelContext: modelContext, openProject: store.currentProjectURL)
				ImportSkillsSheet(
					service: service,
					skills: store.skills,
					preselected: request.preselected,
					initialPicker: request.initialPicker,
					runImport: { preview in
						// Re-check against a fresh scan; rebuild native Collections afterwards.
						await store.reloadSkills()
						let result = service.execute(preview, skills: store.skills)
						await store.reloadSkills()
						refreshCollectionMountStatuses()
						refreshProjectBindingOverview()
						return result
					}
				)
			}
			.sheet(isPresented: $isProjectScanPresented) {
				ProjectScanSheet(onAdd: addScannedProjects)
			}
			.sheet(item: $pendingAgentSwitch) { plan in
				MountToNativeSwitchSheet(
					plan: plan,
					collectionName: { id in collectionRecords.first { $0.id == id }?.name ?? id.uuidString },
					onKeepLinksChange: { keep in prepareAgentSwitch(plan.harnessID, plan.direction, keepLinks: keep) },
					onConfirm: { executeAgentSwitch(plan) }
				)
			}
			.confirmationDialog(
				ampToggleTitle,
				isPresented: Binding(get: { pendingAmpAgentsToggle != nil }, set: { if !$0 { pendingAmpAgentsToggle = nil } }),
				titleVisibility: .visible
			) {
				Button(ampToggleButton) {
					if let enabled = pendingAmpAgentsToggle { setAmpAgentsToggle(enabled) }
					pendingAmpAgentsToggle = nil
				}
				Button("Cancel", role: .cancel) { pendingAmpAgentsToggle = nil }
			} message: {
				Text(ampToggleMessage)
			}
			.sheet(item: $pendingNativeChange) { preview in
				NativeChangePreviewSheet(
					preview: preview,
					harnessName: AgentRegistry.agent(id: preview.harnessID)?.displayName ?? preview.harnessID,
					skillName: { id in
						store.skills.first { $0.persistenceID == id || $0.id == id }?.name ?? id
					},
					onConfirm: { applyNativeChange(preview) },
						onCancel: cancelPresetMountOperations,
					onImportMembers: { ids in pendingImport = ImportRequest(preselected: Set(ids)) }
				)
			}
			.sheet(item: $pendingLegacyMountMigration) { pending in
				LegacyMountMigrationPreviewSheet(
					changeSet: pending.changeSet,
					onConfirm: { executeLegacyMountMigration(pending.changeSet) }
				)
			}
			.sheet(item: $pendingProjectBindingSetup) { setup in
				ProjectBindingPreview(
					draft: setup.draft,
					initialPreview: setup.initialPreview,
					buildPreview: { destinationIDs, manageGitExclude in
						try buildProjectBindingPreview(
							setup,
							destinationIDs: destinationIDs,
							manageGitExclude: manageGitExclude
						)
					},
					onConfirm: confirmProjectBinding
				)
			}
			.sheet(item: $pendingProjectGitExclude) { pending in
				ProjectGitExcludePreviewSheet(
					preview: pending.preview,
					projectName: projectNames[pending.id] ?? pending.id.uuidString,
					onConfirm: { confirmProjectGitExclude(pending.preview) }
				)
			}
			.sheet(item: $pendingProjectBindingAccessRecovery) { pending in
				ProjectBindingAccessRecoverySheet(
					projectPath: pending.projectURL.path,
					onChooseAgain: {
						pendingProjectBindingAccessRecovery = nil
						projectPickerPurpose = .bind(collectionID: pending.collectionID)
					},
					onTryAgain: {
						pendingProjectBindingAccessRecovery = nil
						prepareProjectBinding(
							collectionID: pending.collectionID,
							projectURL: pending.projectURL
						)
					},
					onOpenPrivacySecurity: openPrivacySecurity,
					onCancel: { pendingProjectBindingAccessRecovery = nil }
				)
			}
			.task {
#if DEBUG
				if usesUIStateMatrixFixture {
					seedUIStateMatrixFixture()
					return
				}
#endif
				// The Discover catalog takes seconds to load; nothing below depends on it.
				async let discover: Void = store.reloadDiscoverableSkillsDirectory()
				await store.reloadSkills()
				reconcileCollectionMemberIDs()
				refreshCollectionMountStatuses()
				refreshProjectBindingOverview()
				store.merge(records: skillRecords)
				store.startWatchingSkillDirectories()
				await discover
				store.startDiscoverDirectoryRefreshLoop()
			}
			.task(id: descriptionRefreshTrigger) {
				guard !usesUIStateMatrixFixture else { return }
				await store.refreshLocalizedDescriptions(using: locale)
			}
			.onChange(of: skillRecords) {
				guard !usesUIStateMatrixFixture else { return }
				store.merge(records: skillRecords)
			}
			.onChange(of: collectionRecords) {
				// The sidebar tag carries the name: follow a rename, leave a deleted Collection.
				if case let .collection(id, name) = selectedFilter {
					if let record = collectionRecords.first(where: { $0.id == id }) {
						if record.name != name { selectedFilter = .collection(id, name: record.name) }
					} else {
						selectedFilter = .controlCenter
					}
				}
				refreshCollectionMountStatuses()
				refreshProjectBindingOverview()
			}
			.onChange(of: boundProjectRecords) {
				refreshProjectBindingOverview()
			}
			.onChange(of: projectBindingRecords) {
				refreshProjectBindingOverview()
			}
			.onChange(of: managedProjectLinkRecords) {
				refreshProjectBindingOverview()
			}
			.onChange(of: skillPlacementSignature) {
				guard !usesUIStateMatrixFixture else { return }
				// Recompute status after a file-watcher rescan or ⌘R (for example, a manually deleted link turns the indicator amber).
				reconcileCollectionMemberIDs()
				refreshCollectionMountStatuses()
				refreshProjectBindingOverview()
			}



			.alert("Error", isPresented: Binding(
				get: { store.errorMessage != nil },
				set: { if !$0 { store.errorMessage = nil } }
			)) {
				Button("OK") { store.errorMessage = nil }
			} message: {
				Text(store.errorMessage ?? "")
			}
			.alert("Local Copy Modified", isPresented: Binding(
				get: { store.pendingUpdateOverwrite != nil },
				set: { if !$0 { store.pendingUpdateOverwrite = nil } }
			)) {
				Button("Update Anyway", role: .destructive) {
					if let skill = store.pendingUpdateOverwrite {
						store.pendingUpdateOverwrite = nil
						guard !usesUIStateMatrixFixture else { return }
						Task { await store.updateSkill(skill, confirmedOverwrite: true) }
					}
				}
				Button("Cancel", role: .cancel) { store.pendingUpdateOverwrite = nil }
			} message: {
				Text("The contents of “\(store.pendingUpdateOverwrite?.displayName ?? "")” differ from the installed record. Updating replaces local changes with the remote version; the replaced copy is kept in .skills-manager-history beside the Library directory.")
			}
			.focusedSceneValue(\.skillCommandActions, SkillCommandActions(
				refresh: { refreshSkillsCommand() },
				toggleStar: currentSelectedSkill.map { skill in { toggleStar(for: skill) } },
				isStarred: currentSelectedSkill?.isStarred ?? false
			))
	}

	var usesWorkspaceSplit: Bool {
		if selectedFilter == .controlCenter { return true }
		if case .collection = selectedFilter { return true }
		return false
	}

	var inspectorPresented: Binding<Bool> {
		Binding(
			get: { currentSelectedSkill != nil },
			set: { if !$0 { selectedSkill = nil } }
		)
	}

}
