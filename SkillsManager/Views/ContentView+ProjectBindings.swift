import AppKit
import SwiftData
import SwiftUI

extension ContentView {
	func handleProjectPickerResult(_ result: Result<URL, Error>) {
		guard let purpose = projectPickerPurpose ?? closedProjectPickerPurpose else { return }
		projectPickerPurpose = nil
		closedProjectPickerPurpose = nil
		switch result {
		case let .success(url):
			switch purpose {
			case .scan:
				addProjectFolder(url)
			case let .bind(collectionID):
				prepareProjectBinding(collectionID: collectionID, projectURL: url)
			case let .reauthorize(projectID):
				reauthorizeProject(projectID: projectID, selectedURL: url)
			}
		case let .failure(error):
			if (error as? CocoaError)?.code != .userCancelled {
				store.errorMessage = error.localizedDescription
			}
		}
	}

	func addProjectFolder(_ url: URL) {
		guard registerProjectWorkspace(at: url) != nil else { return }
		Task {
			await store.openProject(url: url)
			selectedFilter = .project
		}
	}

	func addScannedProjects(_ urls: [URL]) {
		var added: [URL] = []
		for url in urls where registerProjectWorkspace(at: url) != nil {
			added.append(url)
		}
		guard let first = added.first else { return }
		Task {
			await store.openProject(url: first)
			selectedFilter = .project
		}
	}

	@discardableResult
	private func registerProjectWorkspace(at url: URL) -> BoundProjectRecord? {
		let normalizedPath = url.standardizedFileURL.path
		if let existing = boundProjectRecords.first(where: {
			URL(fileURLWithPath: $0.path).standardizedFileURL.path == normalizedPath
		}) {
			return existing
		}
		guard case let .success(snapshot) = BoundProjectSupport.inspectNewRoot(
			at: url,
			existingProjects: boundProjectRecords
		) else {
			store.errorMessage = String(localized: "This folder could not be added as a Project Workspace.")
			return nil
		}
		let record = snapshot.makeRecord(manageGitExclude: false)
		modelContext.insert(record)
		do {
			try modelContext.save()
			return record
		} catch {
			modelContext.delete(record)
			store.errorMessage = error.localizedDescription
			return nil
		}
	}

	func prepareProjectBinding(collectionID: UUID, projectURL: URL) {
		do {
			guard let collection = collectionRecords.first(where: { $0.id == collectionID })
					else { throw ProjectBindingExecutionError.collectionNotFound(collectionID) }
			guard !CollectionSupport.resolveMemberIDs(
				collection.memberSkillIDs,
				skills: store.skills
			).members.isEmpty else {
				throw ProjectBindingUIError(
					message: String(localized: "Add Skills before binding this Collection to a Project.")
				)
			}

			let compatibility = try projectBindingCompatibility()
			let selectedSnapshot: BoundProjectSnapshot
			switch BoundProjectSupport.inspectNewRoot(at: projectURL) {
			case let .success(snapshot):
				selectedSnapshot = snapshot
			case let .failure(issue):
				if projectBindingValidationFailureRoute(issue) == .accessRecovery {
					pendingProjectBindingAccessRecovery = PendingProjectBindingAccessRecovery(
						collectionID: collectionID,
						projectURL: projectURL
					)
					return
				}
				throw ProjectBindingUIError(message: projectBindingIssueText(issue))
			}

			let existingProject = boundProjectRecords.first {
				$0.volumeIdentifier == selectedSnapshot.volumeIdentifier
				&& $0.fileResourceIdentifier == selectedSnapshot.fileResourceIdentifier
			}
			let projectID: UUID
			let proposedProject: ProposedBoundProject?
			let manageGitExclude: Bool
			if let existingProject {
				switch BoundProjectSupport.validate(
					existingProject,
					otherProjects: boundProjectRecords
				) {
				case .success:
					break
				case let .failure(issue)
					where projectBindingValidationFailureRoute(issue) == .accessRecovery:
					pendingProjectBindingAccessRecovery = PendingProjectBindingAccessRecovery(
						collectionID: collectionID,
						projectURL: projectURL
					)
					return
				case .failure:
					throw ProjectBindingUIError(
						message: String(localized: "The existing Project Binding could not be revalidated.")
					)
				}
				guard !projectBindingRecords.contains(where: {
					$0.projectID == existingProject.id && $0.collectionID == collection.id
				}) else {
					throw ProjectBindingUIError(
						message: String(localized: "This Collection is already bound to the selected Project.")
					)
				}
				projectID = existingProject.id
				proposedProject = nil
				manageGitExclude = existingProject.manageGitExclude
			} else {
				switch BoundProjectSupport.inspectNewRoot(
					at: projectURL,
					existingProjects: boundProjectRecords
				) {
				case let .success(snapshot):
					let proposal = ProposedBoundProject(
						snapshot: snapshot,
						manageGitExclude: false
					)
					projectID = proposal.id
					proposedProject = proposal
					manageGitExclude = false
				case let .failure(issue):
					if projectBindingValidationFailureRoute(issue) == .accessRecovery {
						pendingProjectBindingAccessRecovery = PendingProjectBindingAccessRecovery(
							collectionID: collectionID,
							projectURL: projectURL
						)
						return
					}
					throw ProjectBindingUIError(message: projectBindingIssueText(issue))
				}
			}

			let destinations = compatibility.stableProjectDestinations(
				projectURL: projectURL
			)
			guard !destinations.isEmpty else {
				throw ProjectBindingUIError(
					message: String(localized: "No Stable Reader Destination is currently qualified.")
				)
			}
			let detector = ReaderAssessmentService()
			var detectedVersions: [String: InstalledReaderVersion] = [:]
			let options = destinations.map { destination in
				let surfaceSummaries = destination.readerSurfaceIDs.sorted().map { surfaceID in
					let installed: InstalledReaderVersion
					if let existing = detectedVersions[surfaceID] {
						installed = existing
					} else {
						let detected = (try? detector.detectInstalledVersion(surfaceID: surfaceID))
						?? .versionUnknown(rawOutput: nil)
						detectedVersions[surfaceID] = detected
						installed = detected
					}
					guard let edge = compatibility.stableEdges.first(where: {
						$0.surfaceID == surfaceID
						&& $0.destinationID == destination.definition.id
					}) else { return surfaceID }
					let assessment = compatibility.versionAssessment(
						for: edge,
						installedVersion: installed
					)
					readerVersionAssessments[surfaceID] = assessment
					return readerVersionText(surfaceID: surfaceID, assessment: assessment)
				}
				return ProjectBindingDestinationOption(
					id: destination.definition.id,
					path: projectRelativeDestinationLabel(destination.definition),
					readerSummary: surfaceSummaries.joined(separator: " · ")
				)
			}
			// Native config destinations, only for agents switched to native (Task 9).
			let nativeOptions = NativeProjectDestination.offeredHarnessIDs(modelContext: modelContext).map { harnessID in
				ProjectBindingDestinationOption(
					id: NativeProjectDestination.id(harnessID: harnessID),
					path: String.localizedStringWithFormat(
						String(localized: "%@ project config"),
						AgentRegistry.agent(id: harnessID)?.displayName ?? harnessID
					),
					readerSummary: String(localized: "Loads the Collection from the Skills Manager library. No links.")
				)
			}
			let existingBindings = projectBindingRecords.filter { $0.projectID == projectID }
			let intentID = UUID()
			pendingProjectBindingSetup = PendingProjectBindingSetup(
				id: intentID,
				collectionID: collection.id,
				projectID: projectID,
				proposedProject: proposedProject,
				draft: ProjectBindingDraft(
					id: intentID,
					collectionName: collection.name,
					projectName: URL(fileURLWithPath: selectedSnapshot.locatorPath)
						.lastPathComponent,
					projectPath: selectedSnapshot.locatorPath,
					destinations: options + nativeOptions,
					allowsGitExcludeChoice: existingBindings.isEmpty,
					initialGitExcludeEnabled: manageGitExclude
				),
				initialPreview: nil
			)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func buildProjectBindingPreview(
		_ setup: PendingProjectBindingSetup,
		destinationIDs: [String],
		manageGitExclude: Bool
	) throws -> ProjectBindingConfirmationPreview {
		guard collectionRecords.contains(where: { $0.id == setup.collectionID }) else {
			throw ProjectBindingExecutionError.collectionNotFound(setup.collectionID)
		}
		let intent = ProjectBindingIntentSnapshot(
			id: setup.id,
			projectID: setup.projectID,
			collectionID: setup.collectionID,
			destinationIDs: destinationIDs
		)
		let compatibility = try projectBindingCompatibility()
		if let proposed = setup.proposedProject {
			return try ProjectBindingService.bindingConfirmationPreview(
				intent: intent,
				proposedProject: ProposedBoundProject(
					id: proposed.id,
					snapshot: proposed.snapshot,
					manageGitExclude: manageGitExclude
				),
				modelContext: modelContext,
				skills: store.skills,
				compatibility: compatibility
			)
		}
		return try ProjectBindingService.bindingConfirmationPreview(
			intent: intent,
			modelContext: modelContext,
			skills: store.skills,
			compatibility: compatibility,
			manageGitExclude: setup.draft.allowsGitExcludeChoice
			? manageGitExclude
			: nil
		)
	}

	/// Each harness's one-time preparation (Claude Code's marketplace registration) runs off the
	/// main actor first, so the synchronous Project Binding execute finds nothing to prepare.
	func prepareNativeHarnesses(_ operations: [ProjectNativeConfigOperation]) async -> String? {
		let harnessIDs = Set(operations.filter { $0.action == .enable && !$0.isBlocked }.map(\.harnessID))
		for harnessID in harnessIDs.sorted() {
			guard let adapter = NativeCollectionService.liveAdapter(harnessID: harnessID),
				  !adapter.preparationPreview().isEmpty
					else { continue }
			do {
				_ = try await Task.detached { try adapter.prepare() }.value
			} catch {
				return error.localizedDescription
			}
		}
		return nil
	}

	func confirmProjectBinding(_ preview: ProjectBindingConfirmationPreview) {
		guard !usesUIStateMatrixFixture else {
			pendingProjectBindingSetup = nil
			return
		}
		Task { @MainActor in
			if let failure = await prepareNativeHarnesses(preview.changeSet.configOperations) {
				store.errorMessage = failure
				return
			}
			runProjectBinding(preview)
		}
	}

	func runProjectBinding(_ preview: ProjectBindingConfirmationPreview) {
		do {
			let report = try ProjectBindingService.confirmBindingAndExecute(
				preview,
				modelContext: modelContext,
				skills: { store.skills },
				compatibility: try projectBindingCompatibility()
			)
			pendingProjectBindingSetup = nil
			refreshProjectBindingOverview()
			if ProjectBindingService.lifecycleExecutionNeedsAttention(report) {
				store.errorMessage = String(localized: "The Project Binding was saved, but some items need attention. Review its Link state and Reader outcome.")
			}
			showNativeConfigOutcome(report)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	/// Config operations that did not apply cleanly: skipped, failed, or applied with a failed
	/// follow-up command. Added to whatever message the caller already set.
	func showNativeConfigOutcome(_ report: ProjectBindingExecutionReport?) {
		let lines = (report?.configResults ?? []).flatMap { result -> [String] in
			let harness = AgentRegistry.agent(id: result.operation.harnessID)?.displayName ?? result.operation.harnessID
			let subject = "\(harness), \(result.operation.collectionName)"
			switch result.outcome {
			case let .applied(warnings): return warnings.map { "\(subject): \($0)" }
			case let .skipped(reason): return [String(localized: "\(subject): skipped. \(reason)")]
			case let .failed(message): return [String(localized: "\(subject): failed. \(message)")]
			}
		}
		guard !lines.isEmpty else { return }
		store.errorMessage = ([store.errorMessage].compactMap { $0 } + lines).joined(separator: "\n")
	}

	func openCollection(_ collectionID: UUID) {
		guard let collection = collectionRecords.first(where: { $0.id == collectionID })
				else { return }
		selectedFilter = .collection(collection.id, name: collection.name)
	}

	func unbindProjectBinding(_ presentation: ProjectBindingPresentation) {
		guard let binding = projectBindingRecords.first(where: { $0.id == presentation.id })
				else { return }
		prepareBindingRemoval(binding)
	}

	func reapplyProjectBinding(_ presentation: ProjectBindingPresentation) {
		do {
			pendingProjectLifecycle = .reapply(
				try ProjectBindingService.reapplyProjectPreview(
					projectID: presentation.projectID,
					modelContext: modelContext,
					skills: store.skills,
					compatibility: try projectBindingCompatibility()
				)
			)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func changeProjectGitExclude(
		_ presentation: ProjectBindingPresentation,
		enabled: Bool
	) {
		do {
			pendingProjectGitExclude = PendingProjectGitExclude(
				preview: try ProjectBindingService.gitExcludePolicyPreview(
					projectID: presentation.projectID,
					enabled: enabled,
					modelContext: modelContext,
					skills: store.skills,
					compatibility: try projectBindingCompatibility()
				)
			)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func confirmProjectGitExclude(_ preview: ProjectGitExcludePolicyPreview) {
		do {
			let result = ProjectBindingService.confirmGitExcludePolicyChange(
				preview,
				modelContext: modelContext,
				skills: store.skills,
				compatibility: try projectBindingCompatibility()
			)
			switch result {
			case .applied:
				pendingProjectGitExclude = nil
				refreshProjectBindingOverview()
			case let .skipped(state):
				store.errorMessage = String.localizedStringWithFormat(
					String(localized: "Git exclusion change was skipped: %@"),
					gitExcludeStateText(state)
				)
			case let .failed(message):
				store.errorMessage = message
			}
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func chooseProjectAgain(_ presentation: ProjectBindingPresentation) {
		projectPickerPurpose = .reauthorize(projectID: presentation.projectID)
	}

	func reauthorizeProject(projectID: UUID, selectedURL: URL) {
		do {
			guard let record = boundProjectRecords.first(where: { $0.id == projectID }) else {
				throw ProjectBindingExecutionError.projectNotFound(projectID)
			}
			let selected = try BoundProjectSupport.inspectNewRoot(at: selectedURL).get()
			guard selected.volumeIdentifier == record.volumeIdentifier,
				  selected.fileResourceIdentifier == record.fileResourceIdentifier
					else {
				throw ProjectBindingUIError(
					message: String(localized: "The selected folder is not the bound Project. Unbind or Forget the old Binding before creating a new one.")
				)
			}
			guard case .success = BoundProjectSupport.validate(
				record,
				otherProjects: boundProjectRecords
			) else {
				throw ProjectBindingUIError(
					message: String(localized: "Skills Manager still cannot access the bound Project.")
				)
			}
			refreshProjectBindingOverview(reportError: true)
		} catch {
			store.errorMessage = error.localizedDescription
		}
	}

	func openPrivacySecurity() {
		guard let url = URL(
			string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
		) else { return }
		NSWorkspace.shared.open(url)
	}

	func refreshProjectBindingOverview(reportError: Bool = false) {
		guard !usesUIStateMatrixFixture else { return }
		do {
			let compatibility = try projectBindingCompatibility()
			projectBindingChangeSet = try ProjectBindingService.currentBindingChangeSet(
				modelContext: modelContext,
				skills: store.skills,
				compatibility: compatibility
			)
			var assessments: [String: ReaderVersionAssessment] = [:]
			let detector = ReaderAssessmentService()
			for edge in compatibility.stableEdges {
				guard assessments[edge.surfaceID] == nil else { continue }
				let installed = (try? detector.detectInstalledVersion(surfaceID: edge.surfaceID))
				?? .versionUnknown(rawOutput: nil)
				assessments[edge.surfaceID] = compatibility.versionAssessment(
					for: edge,
					installedVersion: installed
				)
			}
			readerVersionAssessments = assessments
		} catch {
			projectBindingChangeSet = nil
			if reportError { store.errorMessage = error.localizedDescription }
		}
	}

	func projectRelativeDestinationLabel(
		_ destination: SkillDestinationDefinition
	) -> String {
		switch destination.location {
		case let .projectRelative(path): path
		case let .homeRelative(path): "~/\(path)"
		}
	}

	func readerVersionText(
		surfaceID: String,
		assessment: ReaderVersionAssessment
	) -> String {
		switch assessment {
		case let .validated(version):
			String.localizedStringWithFormat(
				String(localized: "%1$@ · validated %2$@"),
				surfaceID,
				String(describing: version)
			)
		case let .allowedNotRevalidated(version):
			String.localizedStringWithFormat(
				String(localized: "%1$@ · %2$@, not revalidated"),
				surfaceID,
				String(describing: version)
			)
		case let .unsupported(installed, minimum):
			String.localizedStringWithFormat(
				String(localized: "%1$@ · %2$@, requires %3$@"),
				surfaceID,
				String(describing: installed),
				String(describing: minimum)
			)
		case .versionUnknown:
			String.localizedStringWithFormat(
				String(localized: "%@ · version not verified"),
				surfaceID
			)
		case .notInstalled:
			String.localizedStringWithFormat(
				String(localized: "%@ · not installed"),
				surfaceID
			)
		}
	}

	func projectBindingCompatibility() throws -> ProjectBindingCompatibility {
		try ProjectBindingCompatibility.loadBundled()
	}
}
