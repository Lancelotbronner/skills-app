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
	@AppStorage("linkedAgentWorkspaceIDs") var linkedAgentWorkspaceIDs = ""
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
	@State var skillSearchText = ""
	@State var isNewAgentDocPresented = false
	@State var isAgentDocTargetsPresented = false
	@State var columnVisibility: NavigationSplitViewVisibility = .all
	@State var projectPickerPurpose: ProjectPickerPurpose?
	@State var isProjectScanPresented = false
	/// The purpose of a picker that just closed. SwiftUI may clear `isPresented` before it calls
	/// the completion handler (seen on macOS 27), so the handler must not rely on
	/// `projectPickerPurpose` alone.
	@State var closedProjectPickerPurpose: ProjectPickerPurpose?
	@State var pendingProjectLifecycle: PendingProjectLifecycleAction?
	@State var pendingGlobalMountReaderImpact: GlobalMountReaderImpactPreview?
	@State var presetMountOperations: [PresetMountOperation] = []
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
			case .discover, .agentDocs, .conflicts, .controlCenter, .allAgents, .presets, .backup:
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







}


struct ImportRequest: Identifiable {
	let id = UUID()
	let preselected: Set<String>
	var initialPicker: LocalImportPicker? = nil
}

enum LocalImportPicker {
	case folder
	case archive
}

struct PresetMountOperation: Identifiable {
	let id = UUID()
	let collectionID: UUID
	let agentID: String
	let mount: Bool
}

/// Skills waiting for the Collection picker: one from a row, several from a selection.
struct CollectionAddRequest: Identifiable {
	let id = UUID()
	let skills: [Skill]
}
