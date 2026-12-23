import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

enum PendingProjectLifecycleAction: Identifiable {
	case members(collectionName: String, ProjectCollectionMemberChangePreview)
	case removeBindings(title: String, ProjectBindingRemovalPreview)
	case deleteCollection(
		collectionName: String,
		preview: ProjectCollectionDeletionPreview,
		unmountFirst: Bool
	)
	case deleteSkill(skill: Skill, preview: ProjectLibrarySkillDeletionPreview, useTrash: Bool)
	case retryDebt(ProjectBindingDebtPreview)
	case dismissDebt(ProjectBindingDebtPreview)
	case reapply(ProjectBindingBatchPreview)
	case cleanStale(ProjectBindingBatchPreview)

	var id: String {
		switch self {
		case let .members(_, preview): "members-\(preview.collectionID.uuidString)"
		case let .removeBindings(_, preview):
			"remove-bindings-\(preview.bindings.map(\.id.uuidString).joined(separator: "-"))"
		case let .deleteCollection(_, preview, _): "collection-\(preview.collectionID.uuidString)"
		case let .deleteSkill(_, preview, _): "skill-\(preview.skillID)"
		case let .retryDebt(preview):
			"retry-debt-\(preview.ledgers.map(\.id.uuidString).joined(separator: "-"))"
		case let .dismissDebt(preview):
			"dismiss-debt-\(preview.ledgers.map(\.id.uuidString).joined(separator: "-"))"
		case .reapply: "reapply"
		case .cleanStale: "clean-stale"
		}
	}
}

struct ProjectLifecycleCompensationError: LocalizedError {
	let operationError: Error
	let compensationError: Error

	var errorDescription: String? {
		String(localized: "The Skill source operation failed: \(operationError.localizedDescription) Restoring Collection membership also failed: \(compensationError.localizedDescription)")
	}
}

struct ProjectLifecycleRemovalError: LocalizedError {
	let operationError: Error

	var errorDescription: String? {
		String(localized: "The Skill source operation failed: \(operationError.localizedDescription) Collection membership was restored, but Project links already cleaned were not recreated automatically. Review the preview and use Reapply All.")
	}
}

struct ProjectBindingUIError: LocalizedError {
	let message: String

	var errorDescription: String? { message }
}

struct QueuedSkillDeletion {
	let skill: Skill
	let useTrash: Bool
}

struct PendingLegacyMountMigration: Identifiable {
	let changeSet: LegacyMountMigrationChangeSet

	var id: String {
		switch changeSet.phase {
		case .createOfficialLinks: "create-official-links"
		case .cleanupLegacyLinks: "cleanup-legacy-links"
		}
	}
}

enum ProjectPickerPurpose {
	case scan
	case bind(collectionID: UUID)
	case reauthorize(projectID: UUID)
}

struct PendingProjectBindingSetup: Identifiable {
	let id: UUID
	let collectionID: UUID
	let projectID: UUID
	let proposedProject: ProposedBoundProject?
	let draft: ProjectBindingDraft
	let initialPreview: ProjectBindingConfirmationPreview?
}

struct PendingProjectGitExclude: Identifiable {
	let preview: ProjectGitExcludePolicyPreview

	var id: UUID { preview.change.projectID }
}

struct PendingProjectBindingAccessRecovery: Identifiable {
	let id = UUID()
	let collectionID: UUID
	let projectURL: URL
}

struct DescriptionRefreshTrigger: Equatable {
	let mode: String
	let manualLocale: String
	let localeIdentifier: String
}

struct ContentView: View {
	@Environment(\.modelContext) var modelContext
	@Environment(\.locale) var locale
	@Query var skillRecords: [SkillRecord]
	@Query(sort: \CollectionRecord.sortOrder) var collectionRecords: [CollectionRecord]
	@Query var boundProjectRecords: [BoundProjectRecord]
	@Query var projectBindingRecords: [ProjectCollectionBindingRecord]
	@Query var managedProjectLinkRecords: [ManagedProjectLinkRecord]
	@Query var nativeHarnessSettings: [NativeHarnessSettingsRecord]
	@AppStorage(AppSettings.descriptionLanguageModeKey) var descriptionLanguageMode = DescriptionLanguageMode.system.rawValue
	@AppStorage(AppSettings.manualDescriptionLocaleKey) var manualDescriptionLocale = ""

	var descriptionRefreshTrigger: DescriptionRefreshTrigger {
		DescriptionRefreshTrigger(
			mode: descriptionLanguageMode,
			manualLocale: manualDescriptionLocale,
			localeIdentifier: locale.identifier
		)
	}

	@State var store = SkillStore()
	@State var selectedFilter: SidebarFilter = .controlCenter
	@State var selectedSkill: Skill? = nil
	@State var selectedAgentDoc: AgentDoc? = nil
	@State var selectedConflict: SkillConflict? = nil
	@State var selectedDiscoverSkillID: String? = nil
	@State var pendingCollectionAdd: CollectionAddRequest? = nil
	@State var pendingDetailRemoval: Skill? = nil
	/// A Collection just created from Control Center: its detail opens with the Skill picker.
	@State var memberPickerCollectionID: UUID? = nil
	@State var skillSearchText = ""
	@State var isNewAgentDocPresented = false
	@State var isAgentDocTargetsPresented = false
	@State var columnVisibility: NavigationSplitViewVisibility = .all
	@State var projectPickerPurpose: ProjectPickerPurpose?
	/// The purpose of a picker that just closed. SwiftUI may clear `isPresented` before it calls
	/// the completion handler (seen on macOS 27), so the handler must not rely on
	/// `projectPickerPurpose` alone.
	@State var closedProjectPickerPurpose: ProjectPickerPurpose?
	@State var pendingProjectLifecycle: PendingProjectLifecycleAction?
	@State var pendingGlobalMountReaderImpact: GlobalMountReaderImpactPreview?
	@State var pendingNativeChange: NativeCollectionService.Preview?
	@State var pendingAgentSwitch: MountToNativeSwitch.Plan?
	@State var pendingImport: ImportRequest?
	@State var isSwitchingAgent = false
	@State var pendingAmpAgentsToggle: Bool?
	@State var pendingLegacyMountMigration: PendingLegacyMountMigration?
	@State var pendingProjectBindingSetup: PendingProjectBindingSetup?
	@State var pendingProjectGitExclude: PendingProjectGitExclude?
	@State var pendingProjectBindingAccessRecovery:
	PendingProjectBindingAccessRecovery?
	@State var projectBindingChangeSet: ProjectBindingChangeSet?
	@State var readerVersionAssessments: [String: ReaderVersionAssessment] = [:]
	@State var queuedSkillDeletions: [QueuedSkillDeletion] = []
	@State var isProcessingQueuedSkillDeletion = false

	var resolvedDiscoverSkills: [DiscoverSkill] {
		store.discoverableSkills.map { store.discoverableSkillDetails[$0.id] ?? $0 }
	}

	var resolvedDiscoverSearchResults: [DiscoverSkill] {
		store.discoverSearchResults.map { store.discoverableSkillDetails[$0.id] ?? $0 }
	}

	var selectedDiscoverSkill: DiscoverSkill? {
		guard let selectedDiscoverSkillID else { return nil }
		if let detail = store.discoverableSkillDetails[selectedDiscoverSkillID] {
			return detail
		}
		return (resolvedDiscoverSkills + resolvedDiscoverSearchResults)
			.first { $0.id == selectedDiscoverSkillID }
	}

	var currentSelectedSkill: Skill? {
		guard let selectedSkill else { return nil }
		switch selectedFilter {
		case .project:
			return store.projectSkills.first { $0.id == selectedSkill.id } ?? selectedSkill
		case .discover, .agentDocs, .conflicts, .controlCenter:
			return selectedSkill
		case .all, .installed, .starred, .trial, .agent, .source, .collection:
			return store.skills.first { $0.id == selectedSkill.id } ?? selectedSkill
		}
	}

	var detectedAgents: [AgentDefinition] {
#if DEBUG
		if usesUIStateMatrixFixture { return Self.uiStateMatrixAgents }
#endif
		return AgentRegistry.installedAgents()
	}

	var unresolvedProjectLinks: [ManagedProjectLinkRecord] {
		managedProjectLinkRecords.filter { $0.typedCleanupState == .unresolved }
	}

	var projectNames: [UUID: String] {
		Dictionary(uniqueKeysWithValues: boundProjectRecords.map {
			($0.id, URL(fileURLWithPath: $0.path).lastPathComponent)
		})
	}

	var projectBindingPresentations: [ProjectBindingPresentation] {
		ProjectBindingPresentationSupport.presentations(
			bindings: projectBindingRecords,
			projects: boundProjectRecords,
			collections: collectionRecords,
			changeSet: projectBindingChangeSet,
			readerVersionAssessments: readerVersionAssessments
		)
	}

	var currentProjectBindingPresentations: [ProjectBindingPresentation] {
		guard let projectID = currentBoundProjectID else { return [] }
		return projectBindingPresentations.filter { $0.projectID == projectID }
	}

	var currentBoundProjectID: UUID? {
		guard let projectURL = store.currentProjectURL else { return nil }
		let selectedPath = projectURL.standardizedFileURL.path
		if let exact = boundProjectRecords.first(where: {
			URL(fileURLWithPath: $0.path).standardizedFileURL.path == selectedPath
		}) {
			return exact.id
		}
		guard case let .success(snapshot) = BoundProjectSupport.inspectNewRoot(at: projectURL)
				else { return nil }
		return boundProjectRecords.first {
			$0.volumeIdentifier == snapshot.volumeIdentifier
			&& $0.fileResourceIdentifier == snapshot.fileResourceIdentifier
		}?.id
	}

	var hasLegacyCodexMountIntent: Bool {
		collectionRecords.contains { $0.mountedAgentIDs.contains("codex") }
	}

	var usesUIStateMatrixFixture: Bool {
#if DEBUG
		ProcessInfo.processInfo.arguments.contains("--ui-state-matrix")
#else
		false
#endif
	}

	var uiStateMatrixPreferredColorScheme: ColorScheme? {
#if DEBUG
		ProcessInfo.processInfo.arguments.contains("--ui-state-matrix-dark") ? .dark : nil
#else
		nil
#endif
	}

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
					onConfirm: { confirmGlobalMountReaderImpact(preview) }
				)
			}
			.sheet(item: $pendingImport) { request in
				let service = LibraryImportService.live(modelContext: modelContext, openProject: store.currentProjectURL)
				ImportSkillsSheet(
					service: service,
					skills: store.skills,
					preselected: request.preselected,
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

	@ViewBuilder
	func projectLifecyclePreviewSheet(
		_ action: PendingProjectLifecycleAction
	) -> some View {
		switch action {
		case let .members(collectionName, preview):
			ProjectBindingLifecyclePreviewSheet(
				title: String(localized: "Apply Collection Changes?"),
				message: String(localized: "“\(collectionName)” changed. Apply the new membership to \(preview.affectedProjectIDs.count) bound project(s), or save it for later Reapply."),
				changeSet: preview.changeSet,
				projectNames: projectNames,
				primaryTitle: String(localized: "Apply to \(preview.affectedProjectIDs.count) Projects"),
				secondaryTitle: String(localized: "Later"),
				onPrimary: { applyMemberChange(preview, choice: .apply) },
				onSecondary: { applyMemberChange(preview, choice: .later) },
				unownedLinkPreview: prepareUnownedLinkRemoval,
				onRemoveUnownedLink: removeUnownedLink
			)
		case let .removeBindings(title, preview):
			ProjectBindingLifecyclePreviewSheet(
				title: String(localized: "Unbind Project Collection?"),
				message: String(localized: "Unbinding \(title) removes only Skills Manager-owned Project links. Changed, inaccessible, or unowned items keep the Binding for retry."),
				changeSet: preview.changeSet,
				projectNames: projectNames,
				primaryTitle: String(localized: "Clean Up and Unbind"),
				secondaryTitle: preview.candidateLedgerIDs.isEmpty
				? String(localized: "Forget Binding and Leave Files Unmanaged")
				: String(localized: "Forget Binding and Leave \(preview.candidateLedgerIDs.count) Unresolved Record(s)"),
				primaryIsDestructive: true,
				secondaryIsDestructive: true,
				onPrimary: { removeBindings(preview, forceForget: false) },
				onSecondary: { removeBindings(preview, forceForget: true) },
				unownedLinkPreview: prepareUnownedLinkRemoval,
				onRemoveUnownedLink: removeUnownedLink
			)
		case let .deleteCollection(collectionName, preview, unmountFirst):
			ProjectBindingLifecyclePreviewSheet(
				title: String(localized: "Delete Collection?"),
				message: (unmountFirst
						  ? String(localized: "Deleting “\(collectionName)” removes only Skills Manager-owned Project links and its current global Mount links. Any inaccessible or changed links keep the Collection by default.")
						  : String(localized: "Deleting “\(collectionName)” removes only Skills Manager-owned Project links. Any inaccessible or changed links keep the Collection by default."))
				+ nativeDeletionText(collectionID: preview.collectionID),
				changeSet: preview.removal.changeSet,
				projectNames: projectNames,
				readerOutcomeChanges: unmountFirst
				? preview.globalMountReaderImpacts.flatMap(\.readerOutcomeChanges)
				: [],
				primaryTitle: String(localized: "Clean Up and Delete"),
				secondaryTitle: preview.removal.candidateLedgerIDs.isEmpty
				? String(localized: "Delete Anyway and Leave Files Unmanaged")
				: String(localized: "Delete Anyway and Leave \(preview.removal.candidateLedgerIDs.count) Unresolved Record(s)"),
				primaryIsDestructive: true,
				secondaryIsDestructive: true,
				onPrimary: {
					deleteCollection(
						preview,
						unmountFirst: unmountFirst,
						forceForget: false
					)
				},
				onSecondary: {
					deleteCollection(
						preview,
						unmountFirst: unmountFirst,
						forceForget: true
					)
				},
				unownedLinkPreview: prepareUnownedLinkRemoval,
				onRemoveUnownedLink: removeUnownedLink
				,
				option: preview.expectedMountedAgentIDs.isEmpty ? nil : (
					title: String(localized: "Also remove its links from \(mountedAgentNames(preview.expectedMountedAgentIDs))"),
					isOn: Binding(
						get: { unmountFirst },
						set: { pendingProjectLifecycle = .deleteCollection(
							collectionName: collectionName,
							preview: preview,
							unmountFirst: $0
						) }
					)
				)
			)
		case let .deleteSkill(skill, preview, useTrash):
			ProjectBindingLifecyclePreviewSheet(
				title: useTrash ? String(localized: "Move Skill to Trash?") : String(localized: "Delete Library Skill?"),
				message: String(localized: "“\(skill.displayName)” belongs to \(preview.affectedCollectionIDs.count) Collection(s) and \(preview.affectedProjectIDs.count) bound project(s). Project links are cleaned before the Skill source is removed."),
				changeSet: preview.changeSet,
				projectNames: projectNames,
				primaryTitle: useTrash ? String(localized: "Clean Up and Move to Trash") : String(localized: "Clean Up and Delete"),
				secondaryTitle: preview.candidateLedgerIDs.isEmpty
				? String(localized: "Delete Anyway and Leave Files Unmanaged")
				: String(localized: "Delete Anyway and Leave \(preview.candidateLedgerIDs.count) Unresolved Record(s)"),
				primaryIsDestructive: true,
				secondaryIsDestructive: true,
				onPrimary: {
					deleteSkill(
						skill,
						preview: preview,
						useTrash: useTrash,
						allowDebt: false
					)
				},
				onSecondary: {
					deleteSkill(
						skill,
						preview: preview,
						useTrash: useTrash,
						allowDebt: true
					)
				},
				unownedLinkPreview: prepareUnownedLinkRemoval,
				onRemoveUnownedLink: removeUnownedLink
			)
		case let .retryDebt(preview):
			ProjectBindingLifecyclePreviewSheet(
				title: String(localized: "Retry Unresolved Links?"),
				message: String(localized: "Retries only the exact unresolved records shown here. Every path and raw target is checked again before a filesystem change."),
				changeSet: preview.changeSet,
				projectNames: projectNames,
				primaryTitle: String(localized: "Retry Unresolved Links"),
				onPrimary: { retryDebt(preview) },
				unownedLinkPreview: prepareUnownedLinkRemoval,
				onRemoveUnownedLink: removeUnownedLink
			)
		case let .dismissDebt(preview):
			ProjectBindingLifecyclePreviewSheet(
				title: String(localized: "Dismiss Unresolved Link Records?"),
				message: String(localized: "This forgets only the exact Skills Manager ledger records shown here. Files on disk are not removed and will no longer be managed."),
				changeSet: debtDismissalChangeSet(preview),
				projectNames: projectNames,
				primaryTitle: String(localized: "Dismiss Records"),
				primaryIsDestructive: true,
				onPrimary: { dismissDebt(preview) }
			)
		case let .reapply(preview):
			ProjectBindingLifecyclePreviewSheet(
				title: String(localized: "Reapply Project Bindings?"),
				message: String(localized: "Creates missing managed links and retargets owned links. Stale links and unowned objects are not removed."),
				changeSet: preview.changeSet,
				projectNames: projectNames,
				primaryTitle: String(localized: "Reapply All"),
				onPrimary: { executeBatch(preview) },
				unownedLinkPreview: prepareUnownedLinkRemoval,
				onRemoveUnownedLink: removeUnownedLink
			)
		case let .cleanStale(preview):
			ProjectBindingLifecyclePreviewSheet(
				title: String(localized: "Clean Stale Project Links?"),
				message: String(localized: "Removes only links recorded in the Skills Manager ledger whose exact raw targets still match. Unowned links and unresolved debt are left untouched."),
				changeSet: preview.changeSet,
				projectNames: projectNames,
				primaryTitle: String(localized: "Clean Stale Links"),
				primaryIsDestructive: true,
				onPrimary: { executeBatch(preview) },
				unownedLinkPreview: prepareUnownedLinkRemoval,
				onRemoveUnownedLink: removeUnownedLink
			)
		}
	}

	@ViewBuilder
	var splitView: some View {
		if usesWorkspaceSplit {
			NavigationSplitView(columnVisibility: $columnVisibility) {
				sidebarColumn
			} detail: {
				if case .collection = selectedFilter {
					primaryColumn
						.inspector(isPresented: inspectorPresented) {
							detailContent
								.inspectorColumnWidth(min: 320, ideal: 380, max: 520)
						}
				} else {
					primaryColumn
				}
			}
		} else {
			NavigationSplitView(columnVisibility: $columnVisibility) {
				sidebarColumn
			} content: {
				// Wide enough for a row's badges (Translated, Installed, source, installs).
				primaryColumn
					.navigationSplitViewColumnWidth(min: 300, ideal: 340)
			} detail: {
				detailContent
			}
		}
	}

	var sidebarColumn: some View {
		SidebarView(
			selectedFilter: Binding(
				get: { selectedFilter },
				set: { filter in
					guard !usesUIStateMatrixFixture || filter == .controlCenter else { return }
					selectedFilter = filter
				}
			),
			skills: store.skills,
			detectedAgents: detectedAgents,
			discoverableCount: store.discoverableSkillTotal,
			projectSkillCount: store.projectSkills.count,
			agentDocCount: store.agentDocs.count,
			conflictCount: store.conflicts.count,
			currentProjectURL: store.currentProjectURL,
			showsOnlyControlCenter: usesUIStateMatrixFixture,
			collections: collectionRecords.map {
				SidebarCollection(
					id: $0.id,
					name: $0.name,
					memberCount: $0.memberSkillIDs.count,
					isMounted: !$0.mountedAgentIDs.isEmpty
				)
			}
		)
		.navigationSplitViewColumnWidth(min: 200, ideal: 220)
	}

	@ViewBuilder
	var primaryColumn: some View {
		if selectedFilter == .controlCenter {
			ControlCenterView(
				collections: collectionRecords,
				skills: store.skills,
				detectedAgents: detectedAgents,
				statusFor: { store.mountStatus(collectionID: $0.id, agentID: $1) },
				mountReportFor: { store.mountReport(collectionID: $0.id, agentID: $1) },
				isNativeRouteFor: { usesNativeRoute(collection: $0, agentID: $1) },
				projectBindingSummaryFor: { collection in
					ProjectBindingPresentationSupport.summary(
						collectionID: collection.id,
						presentations: projectBindingPresentations
					)
				},
				onOpen: { selectedFilter = .collection($0.id, name: $0.name) },
				onCreate: { name in
					// Open the new Collection with its Skill picker: the next step is always adding Skills.
					if let record = createCollection(name: name) {
						memberPickerCollectionID = record.id
						selectedFilter = .collection(record.id, name: record.name)
					}
				},
				onToggleAgent: { collection, agentID, mount in
					requestSetMounted(collection: collection, agentID: agentID, mount: mount)
				},
				onReapply: { collection, agentID in
					requestSetMounted(collection: collection, agentID: agentID, mount: true)
				},
				onRename: { collection, name in renameCollection(collection, to: name) },
				onDelete: { collection, unmountFirst in
					requestCollectionDeletion(collection, unmountFirst: unmountFirst)
				}
			)
		} else if selectedFilter == .discover {
			DiscoverView(
				category: store.discoverCategory,
				skills: resolvedDiscoverSkills,
				totalCount: store.discoverableSkillTotal,
				installedSkills: store.skills,
				isLoading: store.isLoadingDiscover,
				isSyncing: store.isSyncing,
				installingSkillIDs: Set(store.discoverInstallActivities.compactMap { $0.status == .running ? $0.skillID : nil }),
				selectedSkillID: $selectedDiscoverSkillID,
				onSelectCategory: { category in await store.setDiscoverCategory(category) },
				onSearch: { query in try await store.searchDiscoverableSkillsDirectory(query: query) },
				onLoadDetail: { entry in await store.loadDiscoverSkillDetail(entry) },
				onInstall: { entry in await store.installDiscoverSkill(entry) },
				onUninstall: { entry in requestDiscoverSkillDeletion(entry) },
				onRefresh: { await store.refreshDiscoverableSkillsDirectory() },
			)
		} else if selectedFilter == .project {
			ProjectSkillsView(
				projectURL: store.currentProjectURL,
				skills: store.projectSkills,
				isLoading: store.isLoadingProject,
				selectedSkill: $selectedSkill,
				onPromote: { skill in await store.promoteSkill(skill) },
				projectBindings: currentProjectBindingPresentations,
				onOpenProject: { projectPickerPurpose = .scan },
				onOpenCollectionList: { selectedFilter = .controlCenter },
				onOpenCollection: openCollection,
				onReapplyProjectBinding: reapplyProjectBinding,
				onUnbindProject: unbindProjectBinding,
				onChangeProjectGitExclude: changeProjectGitExclude,
				onChooseProjectAgain: chooseProjectAgain,
				onRetryProjectBinding: { _ in
					refreshProjectBindingOverview(reportError: true)
				},
				onOpenPrivacySecurity: openPrivacySecurity
			)
		} else if selectedFilter == .agentDocs {
			AgentDocsView(
				projectURL: store.currentProjectURL,
				docs: store.agentDocs,
				statuses: store.agentDocsStatus,
				isLoading: store.isLoadingAgentDocs,
				isSyncing: store.isSyncingAgentDocs,
				selectedDoc: $selectedAgentDoc,
				onRefresh: { await store.loadAgentDocs() },
				onSync: { await store.syncAgentDocs() },
				onNew: { isNewAgentDocPresented = true },
				onTargets: { isAgentDocTargetsPresented = true },
				onOpen: { doc in store.openDocInEditor(doc) }
			)
		} else if selectedFilter == .conflicts {
			ConflictsView(
				conflicts: store.conflicts,
				selectedConflict: $selectedConflict
			)
		} else if case .collection(let id, _) = selectedFilter,
				  let collection = collectionRecords.first(where: { $0.id == id }) {
			CollectionDetailView(
				collection: collection,
				skills: store.skills,
				detectedAgents: detectedAgents,
				statusFor: { store.mountStatus(collectionID: id, agentID: $0) },
				reportFor: { store.mountReport(collectionID: id, agentID: $0) },
				isNativeRouteFor: { usesNativeRoute(collection: collection, agentID: $0) },
				projectBindings: projectBindingPresentations.filter {
					$0.collectionID == collection.id
				},
				selectedSkill: $selectedSkill,
				opensMemberPicker: memberPickerCollectionID == collection.id,
				onMemberPickerOpened: { memberPickerCollectionID = nil },
				onRename: { name in renameCollection(collection, to: name) },
				onDelete: { requestCollectionDeletion(collection, unmountFirst: true) },
				onToggleAgent: { agentID, mount in
					requestSetMounted(collection: collection, agentID: agentID, mount: mount)
				},
				onReapply: { agentID in
					requestSetMounted(collection: collection, agentID: agentID, mount: true)
				},
				onAddMembers: { ids in
					requestCollectionMemberChange(
						collection,
						desiredMemberSkillIDs: collection.memberSkillIDs
						+ ids.filter { !collection.memberSkillIDs.contains($0) }
					)
				},
				onRemoveMember: { skill in
					requestCollectionMemberChange(
						collection,
						desiredMemberSkillIDs: collection.memberSkillIDs.filter {
							!CollectionSupport.memberID(
								$0,
								matches: skill,
								skills: store.skills
							)
						}
					)
				},
				onInstall: { skill in
					guard !usesUIStateMatrixFixture else { return }
					await store.installSkill(skill)
				},
				onUninstall: { skill in
					guard !usesUIStateMatrixFixture else { return }
					requestSkillDeletion(skill, useTrash: false)
				},
				onMoveToTrash: { skill in
					guard !usesUIStateMatrixFixture else { return }
					requestSkillDeletion(skill, useTrash: true)
				},
				onToggleStar: { skill in toggleStar(for: skill) },
				onBindToProject: {
					projectPickerPurpose = .bind(collectionID: collection.id)
				},
				onReapplyProjectBinding: reapplyProjectBinding,
				onUnbindProject: unbindProjectBinding,
				onChangeProjectGitExclude: changeProjectGitExclude,
				onChooseProjectAgain: chooseProjectAgain,
				onRetryProjectBinding: { _ in
					refreshProjectBindingOverview(reportError: true)
				},
				onOpenPrivacySecurity: openPrivacySecurity
			)
		} else if case .agent(let name) = selectedFilter {
			AgentHomeView(
				agentName: name,
				skills: store.skills,
				conflicts: store.conflicts,
				selectedSkill: $selectedSkill,
				onInstall: { skill in await store.installSkill(skill) },
				onUninstall: { skill in requestSkillDeletion(skill, useTrash: false) },
				onMoveToTrash: { skill in requestSkillDeletion(skill, useTrash: true) },
				onToggleStar: { skill in toggleStar(for: skill) },
				onShowConflicts: { selectedFilter = .conflicts }
			)
		} else {
			SkillListView(
				skills: store.skills,
				filter: selectedFilter,
				selectedSkill: $selectedSkill,
				onInstall: { skill in await store.installSkill(skill) },
				onUninstall: { skill in requestSkillDeletion(skill, useTrash: false) },
				onMoveToTrash: { skill in requestSkillDeletion(skill, useTrash: true) },
				onToggleStar: { skill in toggleStar(for: skill) },
				onAddToCollection: { skill in pendingCollectionAdd = CollectionAddRequest(skills: [skill]) },
				onAddSelectionToCollection: { skills in pendingCollectionAdd = CollectionAddRequest(skills: skills) }
			)
		}
	}

	@ViewBuilder
	var detailContent: some View {
		if selectedFilter == .discover {
			DiscoverDetailView(
				entry: selectedDiscoverSkill,
				isInstalled: selectedDiscoverSkill.map { entry in
					DiscoverLibraryMatcher.isInstalled(entry: entry, in: store.skills)
				} ?? false,
				removalNeedsPreview: {
					guard let entry = selectedDiscoverSkill,
						  case .installed(let skill) = DiscoverLibraryMatcher.match(entry: entry, in: store.skills)
							else { return false }
					return skillDeletionNeedsPreview(skill)
				},
				isInstalling: selectedDiscoverSkill.map { store.isInstallingDiscoverSkill($0) } ?? false,
				installActivities: store.orderedDiscoverInstallActivities(prioritizing: selectedDiscoverSkillID),
				onLoadDetail: { entry in await store.loadDiscoverSkillDetail(entry) },
				onInstall: { entry in await store.installDiscoverSkill(entry) },
				onUninstall: { entry in requestDiscoverSkillDeletion(entry) }
			)
		} else if selectedFilter == .agentDocs {
			AgentDocDetailView(doc: selectedAgentDoc)
		} else if selectedFilter == .conflicts {
			ConflictsDetailView(conflict: selectedConflict)
		} else {
			SkillDetailView(
				skill: currentSelectedSkill,
				onToggleStar: {
					guard let skill = currentSelectedSkill else { return }
					toggleStar(for: skill)
				},
				onPromote: { skill in
					guard !usesUIStateMatrixFixture else { return }
					await store.promoteSkill(skill)
				},
				onInstallToAgent: { skill, agentIDs in
					guard !usesUIStateMatrixFixture else { return }
					await store.installSkillToAgents(skill, agentIDs: agentIDs)
				},
				onUpdate: { skill in
					guard !usesUIStateMatrixFixture else { return }
					await store.updateSkill(skill)
				},
				onImportToLibrary: usesUIStateMatrixFixture ? nil : { skill in
					pendingImport = ImportRequest(preselected: [skill.persistenceID])
				},
				usage: currentSelectedSkill.map(skillUsage) ?? .empty,
				onOpenCollection: { id in
					if let record = collectionRecords.first(where: { $0.id == id }) {
						selectedFilter = .collection(id, name: record.name)
					}
				},
				onAddToCollection: { skill in pendingCollectionAdd = CollectionAddRequest(skills: [skill]) },
				onRemove: usesUIStateMatrixFixture ? nil : { skill in
					if skillDeletionNeedsPreview(skill) {
						requestSkillDeletion(skill, useTrash: skill.canMoveToTrash)
					} else {
						pendingDetailRemoval = skill
					}
				}
			)
			.alert(
				pendingDetailRemoval?.removalConfirmationTitle ?? "",
				isPresented: Binding(
					get: { pendingDetailRemoval != nil },
					set: { if !$0 { pendingDetailRemoval = nil } }
				),
				presenting: pendingDetailRemoval
			) { skill in
				Button("Cancel", role: .cancel) {}
				Button(skill.canMoveToTrash ? String(localized: "Move to Trash") : skill.removalTitle, role: .destructive) {
					requestSkillDeletion(skill, useTrash: skill.canMoveToTrash)
				}
			} message: { skill in
				Text(skill.removalConfirmationMessage)
			}
		}
	}





}


struct ImportRequest: Identifiable {
	let id = UUID()
	let preselected: Set<String>
}

/// Skills waiting for the Collection picker: one from a row, several from a selection.
struct CollectionAddRequest: Identifiable {
	let id = UUID()
	let skills: [Skill]
}
