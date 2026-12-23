import AppKit
import SwiftData
import SwiftUI

#if DEBUG
extension ContentView {
static let uiStateMatrixAgentIDs = ["claude-code", "codex", "cursor"]

	static var uiStateMatrixAgents: [AgentDefinition] {
		uiStateMatrixAgentIDs.compactMap { AgentRegistry.agent(id: $0) }
	}

	func seedUIStateMatrixFixture() {
		let arguments = ProcessInfo.processInfo.arguments
		let skills = arguments.contains("--ui-state-matrix-empty") ? [] : Skill.mockSkills
		store.skills = skills
		store.conflicts = []
		store.discoverableSkills = []
		store.discoverSearchResults = []
		store.discoverableSkillDetails = [:]
		store.discoverableSkillTotal = 0

		guard !skills.isEmpty else {
			selectedFilter = .controlCenter
			applyUIStateMatrixFixtureStatuses(collections: [])
			return
		}

		let collections: [CollectionRecord]
		if collectionRecords.isEmpty {
			let ids = skills.map(\.persistenceID)
			collections = [
				CollectionRecord(
					id: UUID(uuidString: "00000000-0000-0000-0000-000000000201")!,
					name: String(localized: "2.0 RC: Mounted"),
					sortOrder: 0,
					memberSkillIDs: Array(ids.prefix(2)),
					mountedAgentIDs: ["claude-code"]
				),
				CollectionRecord(
					id: UUID(uuidString: "00000000-0000-0000-0000-000000000202")!,
					name: String(localized: "2.0 RC: Partially Missing"),
					sortOrder: 1,
					memberSkillIDs: [ids[2], "legacy:missing-skill"],
					mountedAgentIDs: ["codex"]
				),
				CollectionRecord(
					id: UUID(uuidString: "00000000-0000-0000-0000-000000000203")!,
					name: String(localized: "2.0 RC: Empty Collection"),
					sortOrder: 2,
					memberSkillIDs: [],
					mountedAgentIDs: ["cursor"]
				),
				CollectionRecord(
					id: UUID(uuidString: "00000000-0000-0000-0000-000000000204")!,
					name: String(localized: "2.0 RC: Shared Mount"),
					sortOrder: 3,
					memberSkillIDs: [ids[0]],
					mountedAgentIDs: ["claude-code"]
				),
			]
			for collection in collections {
				modelContext.insert(collection)
			}
			do {
				try modelContext.save()
			} catch {
				store.errorMessage = "UI state matrix fixture failed: \(error.localizedDescription)"
			}
		} else {
			collections = collectionRecords
		}

		if arguments.contains("--ui-state-matrix-project-bindings") {
			seedProjectBindingUIFixture(
				collections: collections,
				accessDenied: arguments.contains(
					"--ui-state-matrix-project-bindings-access-denied"
				)
			)
		}
		if arguments.contains("--ui-state-matrix-project-bindings-project") {
			selectedFilter = .project
			store.currentProjectURL = URL(fileURLWithPath: "/Users/example/ExampleProject")
			store.projectSkills = Array(skills.prefix(2))
		} else {
			selectedFilter = .controlCenter
		}
		applyUIStateMatrixFixtureStatuses(collections: collections)
		if arguments.contains("--ui-state-matrix-project-lifecycle") {
			Task { @MainActor in
				try? await Task.sleep(for: .milliseconds(250))
				pendingProjectLifecycle = .reapply(Self.projectLifecycleUIFixture())
			}
		}
		if arguments.contains("--ui-state-matrix-project-binding-preview"),
		   let collection = collections.last {
			Task { @MainActor in
				try? await Task.sleep(for: .milliseconds(250))
				pendingProjectBindingSetup = Self.projectBindingConfirmationUIFixture(
					collection: collection
				)
			}
		}
		if arguments.contains("--ui-state-matrix-project-binding-access-recovery"),
		   let collection = collections.first {
			Task { @MainActor in
				try? await Task.sleep(for: .milliseconds(250))
				pendingProjectBindingAccessRecovery = PendingProjectBindingAccessRecovery(
					collectionID: collection.id,
					projectURL: URL(fileURLWithPath: "/Users/example/Documents/PrivateProject")
				)
			}
		}
		if arguments.contains("--ui-state-matrix-update-drift") {
			store.pendingUpdateOverwrite = skills[0]
		}
	}

	func applyUIStateMatrixFixtureStatuses(collections: [CollectionRecord]) {
		var statuses: [String: MountStatus] = [:]
		var reports: [String: MountReport] = [:]
		for collection in collections {
			let resolution = CollectionSupport.resolveMemberIDs(collection.memberSkillIDs, skills: store.skills)
			for agentID in collection.mountedAgentIDs {
				let key = "\(collection.id.uuidString):\(agentID)"
				statuses[key] = ActivationService.status(
					intentMounted: true,
					linkedCount: resolution.members.count,
					memberCount: collection.memberSkillIDs.count
				)
				var report = MountReport(changed: resolution.members.map(\.persistenceID))
				report.skipped = resolution.missingIDs.map {
					.init(skillID: $0, reason: ActivationService.missingLibraryMemberReason)
				}
				if !report.skipped.isEmpty {
					reports[key] = report
				}
			}
		}
		store.mountStatuses = statuses
		store.mountReports = reports
	}

	func seedProjectBindingUIFixture(
		collections: [CollectionRecord],
		accessDenied: Bool
	) {
		guard let collection = collections.first else { return }
		let firstProjectID = UUID(uuidString: "00000000-0000-0000-0000-000000000311")!
		let secondProjectID = UUID(uuidString: "00000000-0000-0000-0000-000000000312")!
		let firstBindingID = UUID(uuidString: "00000000-0000-0000-0000-000000000321")!
		let secondBindingID = UUID(uuidString: "00000000-0000-0000-0000-000000000322")!
		if boundProjectRecords.isEmpty {
			modelContext.insert(BoundProjectRecord(
				id: firstProjectID,
				path: "/Users/example/ExampleProject",
				volumeIdentifier: "fixture-volume",
				fileResourceIdentifier: "fixture-project-one",
				manageGitExclude: true
			))
			modelContext.insert(BoundProjectRecord(
				id: secondProjectID,
				path: "/Volumes/Team/Long Project Name",
				volumeIdentifier: "fixture-volume",
				fileResourceIdentifier: "fixture-project-two"
			))
			modelContext.insert(ProjectCollectionBindingRecord(
				id: firstBindingID,
				projectID: firstProjectID,
				collectionID: collection.id,
				destinationIDs: ["agents-project-skills"]
			))
			modelContext.insert(ProjectCollectionBindingRecord(
				id: secondBindingID,
				projectID: secondProjectID,
				collectionID: collection.id,
				destinationIDs: ["agents-project-skills"]
			))
			try? modelContext.save()
		}

		let firstKey = ExpectedProjectLinkKey(
			projectID: firstProjectID,
			physicalDestinationPath: "/Users/example/ExampleProject/.agents/skills",
			linkName: "review"
		)
		let secondKey = ExpectedProjectLinkKey(
			projectID: secondProjectID,
			physicalDestinationPath: "/Volumes/Team/Long Project Name/.agents/skills",
			linkName: "review"
		)
		let unavailable: [ProjectBindingUnavailableProject] = accessDenied ? [
			ProjectBindingUnavailableProject(
				projectID: secondProjectID,
				bindingIDs: [secondBindingID],
				reason: .validationFailed(.accessDenied)
			),
		] : []
		let conflicts: [ProjectBindingConflict] = accessDenied ? [] : [
			ProjectBindingConflict(
				projectID: secondProjectID,
				bindingIDs: [secondBindingID],
				destinationIDs: ["agents-project-skills"],
				skillIDs: ["local:review"],
				linkPath: secondKey.physicalDestinationPath + "/review",
				kind: .realObject
			),
		]
		projectBindingChangeSet = ProjectBindingChangeSet(
			linksToCreate: [],
			linksToRemove: [],
			linksToRetarget: [],
			excludeEntriesToAdd: [],
			excludeEntriesToRemove: [],
			conflicts: conflicts,
			unavailableProjects: unavailable,
			unresolvedOwnedLinks: [],
			readerOutcomes: [
				ProjectBindingReaderOutcome(
					key: firstKey,
					bindingIDs: [firstBindingID],
					destinationID: "agents-project-skills",
					surfaceID: "codex-cli",
					diagnostics: [ReaderDiagnostic(
						readerID: "codex",
						surfaceID: "codex-cli",
						kind: .codexCoexistingDuplicate(scope: .user),
						severity: .compatibilityNote,
						relatedPath: URL(fileURLWithPath: "/Users/example/.agents/skills/review")
					)]
				),
				ProjectBindingReaderOutcome(
					key: secondKey,
					bindingIDs: [secondBindingID],
					destinationID: "agents-project-skills",
					surfaceID: "codex-cli",
					diagnostics: [ReaderDiagnostic(
						readerID: "codex",
						surfaceID: "codex-cli",
						kind: .environmentNotFullyVerifiable(
							scopeID: "codex-system",
							reason: "Bundled scope is not inspectable."
						),
						severity: .compatibilityNote,
						relatedPath: nil
					)]
				),
			],
			gitExcludeProbes: []
		)
		if let version = SemanticReaderVersion.parse(from: "0.148.0") {
			readerVersionAssessments["codex-cli"] = .allowedNotRevalidated(version)
		}
	}

	func setUIStateMatrixFixtureMounted(collection: CollectionRecord, agentID: String, mount: Bool) {
		if mount {
			if !collection.mountedAgentIDs.contains(agentID) {
				collection.mountedAgentIDs.append(agentID)
			}
		} else {
			collection.mountedAgentIDs.removeAll { $0 == agentID }
		}
		applyUIStateMatrixFixtureStatuses(collections: collectionRecords)
	}

	static func projectLifecycleUIFixture() -> ProjectBindingBatchPreview {
		let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000000301")!
		let key = ExpectedProjectLinkKey(
			projectID: projectID,
			physicalDestinationPath: "/Users/example/Project/.agents/skills",
			linkName: "review"
		)
		let changeSet = ProjectBindingChangeSet(
			linksToCreate: [ProjectLinkCreate(
				key: key,
				linkPath: "/Users/example/Project/.agents/skills/review",
				targetPath: "/Users/example/.agents/skills/review",
				bindingIDs: [UUID(uuidString: "00000000-0000-0000-0000-000000000302")!],
				destinationIDs: ["agents-project-skills"],
				skillIDs: ["local:review"],
				existingLedgerID: nil
			)],
			linksToRemove: [],
			linksToRetarget: [],
			excludeEntriesToAdd: ["/.agents/skills/review"],
			excludeEntriesToRemove: [],
			conflicts: [],
			unavailableProjects: [],
			unresolvedOwnedLinks: [],
			readerOutcomes: [],
			gitExcludeProbes: []
		)
		return ProjectBindingBatchPreview(
			executionProjection: ProjectBindingIntentProjection(
				operationSelection: .reapplyOnly
			),
			changeSet: changeSet
		)
	}

	static func projectBindingConfirmationUIFixture(
		collection: CollectionRecord
	) -> PendingProjectBindingSetup {
		let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000000311")!
		let bindingID = UUID(uuidString: "00000000-0000-0000-0000-000000000329")!
		let key = ExpectedProjectLinkKey(
			projectID: projectID,
			physicalDestinationPath: "/Users/example/ExampleProject/.agents/skills",
			linkName: "release-notes"
		)
		let intent = ProjectBindingIntentSnapshot(
			id: bindingID,
			projectID: projectID,
			collectionID: collection.id,
			destinationIDs: ["agents-project-skills"]
		)
		let preview = ProjectBindingConfirmationPreview(
			intent: intent,
			changeSet: ProjectBindingChangeSet(
				linksToCreate: [ProjectLinkCreate(
					key: key,
					linkPath: "/Users/example/ExampleProject/.agents/skills/release-notes",
					targetPath: "/Users/example/.agents/skills/release-notes",
					bindingIDs: [bindingID],
					destinationIDs: ["agents-project-skills"],
					skillIDs: ["local:release-notes"],
					existingLedgerID: nil
				)],
				linksToRemove: [],
				linksToRetarget: [],
				excludeEntriesToAdd: ["/.agents/skills/release-notes"],
				excludeEntriesToRemove: [],
				conflicts: [],
				unavailableProjects: [],
				unresolvedOwnedLinks: [],
				readerOutcomes: [ProjectBindingReaderOutcome(
					key: key,
					bindingIDs: [bindingID],
					destinationID: "agents-project-skills",
					surfaceID: "codex-cli",
					diagnostics: [ReaderDiagnostic(
						readerID: "codex",
						surfaceID: "codex-cli",
						kind: .codexCoexistingDuplicate(scope: .user),
						severity: .compatibilityNote,
						relatedPath: URL(
							fileURLWithPath: "/Users/example/.agents/skills/release-notes"
						)
					)]
				)],
				gitExcludeProbes: []
			)
		)
		return PendingProjectBindingSetup(
			id: bindingID,
			collectionID: collection.id,
			projectID: projectID,
			proposedProject: nil,
			draft: ProjectBindingDraft(
				id: bindingID,
				collectionName: collection.name,
				projectName: "ExampleProject",
				projectPath: "/Users/example/ExampleProject",
				destinations: [ProjectBindingDestinationOption(
					id: "agents-project-skills",
					path: ".agents/skills",
					readerSummary: "codex-cli · 0.148.0, not revalidated"
				)],
				allowsGitExcludeChoice: false,
				initialGitExcludeEnabled: true
			),
			initialPreview: preview
		)
	}
}
#endif
