import SwiftUI

struct ProjectBindingLifecyclePreviewSheet: View {
	@Environment(\.dismiss) private var dismiss
	@State private var pendingUnownedRemoval: ProjectUnownedLinkRemovalPreview?

	let title: String
	let message: String
	let changeSet: ProjectBindingChangeSet
	let projectNames: [UUID: String]
	var readerOutcomeChanges: [ProjectBindingReaderOutcomeChange] = []
	let primaryTitle: String
	var secondaryTitle: String? = nil
	var primaryIsDestructive = false
	var secondaryIsDestructive = false
	let onPrimary: () -> Void
	var onSecondary: (() -> Void)? = nil
	var unownedLinkPreview: ((ProjectBindingConflict) -> ProjectUnownedLinkRemovalPreview?)? = nil
	var onRemoveUnownedLink: ((ProjectUnownedLinkRemovalPreview) -> Void)? = nil
	/// A choice that changes this preview, shown under the message.
	var option: (title: String, isOn: Binding<Bool>)? = nil

	private var projectIDs: [UUID] {
		let values = changeSet.linksToCreate.map(\.key.projectID)
		+ changeSet.linksToRemove.map(\.projectID)
		+ changeSet.linksToRetarget.map(\.key.projectID)
		+ changeSet.unavailableProjects.map(\.projectID)
		+ changeSet.unresolvedOwnedLinks.map(\.projectID)
		+ changeSet.conflicts.compactMap(\.projectID)
		+ changeSet.gitExcludeProbes.map(\.projectID)
		+ changeSet.readerOutcomes.map(\.key.projectID)
		+ readerOutcomeChanges.map(\.key.projectID)
		return Array(Set(values)).sorted { lhs, rhs in
			projectLabel(lhs) < projectLabel(rhs)
		}
	}

	private var cancelButton: some View {
		Button("Cancel", role: .cancel) { dismiss() }
	}

	@ViewBuilder
	private var secondaryButton: some View {
		if let secondaryTitle, let onSecondary {
			Button(secondaryTitle, role: secondaryIsDestructive ? .destructive : nil, action: onSecondary)
		}
	}

	private var primaryButton: some View {
		Button(primaryTitle, role: primaryIsDestructive ? .destructive : nil, action: onPrimary)
			.keyboardShortcut(.defaultAction)
	}

	var body: some View {
		NavigationStack {
			VStack(alignment: .leading, spacing: 16) {
				Text(message)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)

				if let option {
					Toggle(option.title, isOn: option.isOn)
				}

				if projectIDs.isEmpty {
					ContentUnavailableView(
						"No Project Filesystem Changes",
						systemImage: "checkmark.circle",
						description: Text("The model change does not need to create, retarget, or remove a Project link.")
					)
				} else {
					List(projectIDs, id: \.self) { projectID in
						DisclosureGroup {
							ForEach(details(for: projectID), id: \.self) { detail in
								Text(detail)
									.textSelection(.enabled)
							}
							if let unownedLinkPreview {
								ForEach(
									Array(unownedConflicts(for: projectID).enumerated()),
									id: \.offset
								) { _, conflict in
									Button("Review Unowned Link Removal…") {
										pendingUnownedRemoval = unownedLinkPreview(conflict)
									}
									.accessibilityHint(conflict.linkPath ?? "")
								}
							}
						} label: {
							VStack(alignment: .leading, spacing: 2) {
								Text(projectLabel(projectID))
								Text(summary(for: projectID))
									.font(.caption)
									.foregroundStyle(.secondary)
							}
						}
						.accessibilityLabel("\(projectLabel(projectID)), \(summary(for: projectID))")
					}
					.listStyle(.inset)
				}

				Divider()
				// Long translations (German, Spanish, Korean…) don't fit in one row:
				// stack the buttons instead of truncating their titles.
				ViewThatFits(in: .horizontal) {
					HStack {
						cancelButton
						Spacer()
						secondaryButton
						primaryButton
					}
					VStack(alignment: .trailing, spacing: 8) {
						primaryButton
						secondaryButton
						cancelButton
					}
					.frame(maxWidth: .infinity, alignment: .trailing)
				}
			}
			.padding(20)
			.navigationTitle(title)
		}
		.frame(minWidth: 620, minHeight: 430)
		.alert(
			"Remove Unowned Link?",
			isPresented: Binding(
				get: { pendingUnownedRemoval != nil },
				set: { if !$0 { pendingUnownedRemoval = nil } }
			),
			presenting: pendingUnownedRemoval
		) { preview in
			Button("Remove Unowned Link", role: .destructive) {
				pendingUnownedRemoval = nil
				onRemoveUnownedLink?(preview)
			}
			Button("Cancel", role: .cancel) {
				pendingUnownedRemoval = nil
			}
		} message: { preview in
			Text("This exact symlink is not in the Skills Manager ledger. Its path and raw target will be checked again before removal.\n\nPath: \(preview.linkPath)\nTarget: \(preview.rawTargetPath)")
		}
	}

	private func projectLabel(_ id: UUID) -> String {
		projectNames[id] ?? String(localized: "Project \(id.uuidString.prefix(8))")
	}

	private func summary(for projectID: UUID) -> String {
		let createCount = changeSet.linksToCreate.filter { $0.key.projectID == projectID }.count
		let retargetCount = changeSet.linksToRetarget.filter { $0.key.projectID == projectID }.count
		let removeCount = changeSet.linksToRemove.filter { $0.projectID == projectID }.count
		let attentionCount = changeSet.unavailableProjects.filter { $0.projectID == projectID }.count
		+ changeSet.unresolvedOwnedLinks.filter { $0.projectID == projectID }.count
		+ changeSet.conflicts.filter { $0.projectID == projectID }.count
		+ changeSet.gitExcludeProbes.filter {
			$0.projectID == projectID
			&& ProjectBindingService.gitExcludeNeedsAttention($0.state)
		}.count
		+ changeSet.readerOutcomes.filter {
			$0.key.projectID == projectID
			&& $0.diagnostics.contains { $0.severity == .actionRequired }
		}.count
		+ changeSet.configOperations.filter { $0.projectID == projectID && $0.isBlocked }.count
		+ readerOutcomeChanges.filter {
			$0.key.projectID == projectID
			&& ($0.before + $0.after).contains { $0.severity == .actionRequired }
		}.count
		let readerCount = changeSet.readerOutcomes.filter {
			$0.key.projectID == projectID
		}.count + readerOutcomeChanges.filter {
			$0.key.projectID == projectID
		}.count
		let configCount = changeSet.configOperations.filter { $0.projectID == projectID }.count
		return String(localized: "Create \(createCount) · Retarget \(retargetCount) · Remove \(removeCount) · Config \(configCount) · Reader \(readerCount) · Attention \(attentionCount)")
	}

	private func details(for projectID: UUID) -> [String] {
		var details = changeSet.linksToCreate.filter {
			$0.key.projectID == projectID
		}.map { String(localized: "Create \($0.linkPath)") }
		details += changeSet.linksToRetarget.filter {
			$0.key.projectID == projectID
		}.map { String(localized: "Retarget \($0.linkPath)") }
		details += changeSet.linksToRemove.filter {
			$0.projectID == projectID
		}.map { String(localized: "Remove owned link \($0.linkPath)") }
		details += changeSet.configOperations.filter { $0.projectID == projectID }.flatMap { operation in
			[operation.action == .enable
			 ? String(localized: "Enable \(operation.collectionName) in \(operation.harnessID) project config")
			 : String(localized: "Remove \(operation.collectionName) from \(operation.harnessID) project config")]
			+ projectNativeConfigDetails(operation)
		}
		details += changeSet.unavailableProjects.filter {
			$0.projectID == projectID
		}.map {
			switch $0.reason {
			case .missingRecord:
				return String(localized: "The Project record is missing.")
			case let .validationFailed(issue):
				return projectBindingIssueText(issue)
			}
		}
		details += changeSet.unresolvedOwnedLinks.filter {
			$0.projectID == projectID
		}.map { String(localized: "Unresolved owned link: \($0.linkPath)") }
		details += changeSet.conflicts.filter {
			$0.projectID == projectID
		}.map { conflict in
			let reason = projectBindingConflictText(conflict.kind)
			guard let path = conflict.linkPath else { return reason }
			return reason + "\n" + String.localizedStringWithFormat(
				String(localized: "Path: %@"), path
			)
		}
		let gitProbes = changeSet.gitExcludeProbes.filter {
			$0.projectID == projectID
		}
		details += gitProbes.flatMap { probe in
			let diff = gitExcludeEntryDiff(probe)
			return diff.added.map {
				String.localizedStringWithFormat(
					String(localized: "Add local Git exclusion: %@"), $0
				)
			} + diff.removed.map {
				String.localizedStringWithFormat(
					String(localized: "Remove local Git exclusion: %@"), $0
				)
			}
		}
		details += gitProbes.filter {
			$0.projectID == projectID
			&& ProjectBindingService.gitExcludeNeedsAttention($0.state)
		}.map { gitExcludeStateText($0.state) }
		details += changeSet.readerOutcomes.filter {
			$0.key.projectID == projectID
		}.flatMap { outcome in
			outcome.diagnostics.map {
				String(localized: "Reader \(outcome.surfaceID): \(localizedReaderDiagnosticText($0))")
			}
		}
		details += readerOutcomeChanges.filter {
			$0.key.projectID == projectID
		}.map { change in
			let before = change.before.map(localizedReaderDiagnosticText).joined(separator: "; ")
			let after = change.after.map(localizedReaderDiagnosticText).joined(separator: "; ")
			return String(localized: "Reader \(change.surfaceID): \(before) → \(after)")
		}
		return details.isEmpty ? [String(localized: "No filesystem operation is required.")] : details
	}

	private func unownedConflicts(for projectID: UUID) -> [ProjectBindingConflict] {
		changeSet.conflicts.filter {
			$0.projectID == projectID && $0.kind == .unownedCanonicalLink
		}
	}
}

struct GlobalMountReaderImpactSheet: View {
	@Environment(\.dismiss) private var dismiss

	let preview: GlobalMountReaderImpactPreview
	let projectNames: [UUID: String]
	let onConfirm: () -> Void
	var onCancel: () -> Void = {}

	private var projectIDs: [UUID] {
		Array(Set(preview.readerOutcomeChanges.map(\.key.projectID))).sorted {
			projectLabel($0) < projectLabel($1)
		}
	}

	var body: some View {
		NavigationStack {
			VStack(alignment: .leading, spacing: 16) {
				Text(preview.desiredMounted
					 ? String(localized: "This Agent Mount changes how the listed Reader surfaces may discover same-name Project Skills. It does not modify Project links.")
					 : String(localized: "This Agent Unmount changes how the listed Reader surfaces may discover same-name Project Skills. Project links remain in place."))
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)

				List(projectIDs, id: \.self) { projectID in
					DisclosureGroup {
						ForEach(
							Array(changes(for: projectID).enumerated()),
							id: \.offset
						) { _, change in
							VStack(alignment: .leading, spacing: 4) {
								Text("\(change.surfaceID) · \(change.key.linkName)")
									.font(.headline)
								Text("Before: \(change.before.map(localizedReaderDiagnosticText).joined(separator: "; "))")
								Text("After: \(change.after.map(localizedReaderDiagnosticText).joined(separator: "; "))")
							}
							.textSelection(.enabled)
							.padding(.vertical, 4)
						}
					} label: {
						Text(projectLabel(projectID))
					}
				}
				.listStyle(.inset)

				Divider()
				HStack {
					Button("Cancel", role: .cancel) {
						onCancel()
						dismiss()
					}
					Spacer()
					Button(preview.desiredMounted ? String(localized: "Continue Mount") : String(localized: "Continue Unmount")) {
						onConfirm()
					}
					.keyboardShortcut(.defaultAction)
				}
			}
			.padding(20)
			.navigationTitle("Review Reader Impact")
		}
		.frame(minWidth: 620, minHeight: 430)
	}

	private func projectLabel(_ id: UUID) -> String {
		projectNames[id] ?? String(localized: "Project \(id.uuidString.prefix(8))")
	}

	private func changes(for projectID: UUID) -> [ProjectBindingReaderOutcomeChange] {
		preview.readerOutcomeChanges.filter { $0.key.projectID == projectID }
	}
}

struct LegacyMountMigrationPreviewSheet: View {
	@Environment(\.dismiss) private var dismiss

	let changeSet: LegacyMountMigrationChangeSet
	let onConfirm: () -> Void

	private var operationCount: Int {
		switch changeSet.phase {
		case .createOfficialLinks: changeSet.linksToCreate.count
		case .cleanupLegacyLinks: changeSet.legacyLinksToRemove.count
		}
	}

	private var title: String {
		switch changeSet.phase {
		case .createOfficialLinks: String(localized: "Create Official Codex Links")
		case .cleanupLegacyLinks: String(localized: "Clean Up Legacy Codex Links")
		}
	}

	var body: some View {
		NavigationStack {
			VStack(alignment: .leading, spacing: 14) {
				if !changeSet.releaseGateSatisfied {
					Label(
						"Migration is blocked until both Stable Reader Canaries pass. Existing ~/.codex/skills links will remain unchanged.",
						systemImage: "lock.trianglebadge.exclamationmark"
					)
					.foregroundStyle(.orange)
				} else {
					Text(changeSet.phase == .createOfficialLinks
						 ? String(localized: "Official links are created in ~/.agents/skills first. No legacy link is removed by this operation.")
						 : String(localized: "Only exact 2.0-managed legacy symlinks with a verified official replacement are removed. Reader impact is rechecked before every removal."))
					.foregroundStyle(.secondary)
				}

				List {
					migrationImpactSection(
						String(localized: "Will become discoverable by"),
						entries: changeSet.readerImpact.willBecomeDiscoverableBy
					)
					migrationImpactSection(
						String(localized: "May stop being discoverable by"),
						entries: changeSet.readerImpact.mayStopBeingDiscoverableBy
					)
					migrationImpactSection(
						String(localized: "May create duplicate discovery in"),
						entries: changeSet.readerImpact.mayCreateDuplicateDiscoveryIn
					)
					migrationImpactSection(
						String(localized: "Reader impact unknown"),
						entries: changeSet.readerImpact.unknown
					)

					Section("Filesystem ChangeSet") {
						ForEach(changeSet.linksToCreate, id: \.officialLinkPath) {
							Text("Create \($0.officialLinkPath) → \($0.canonicalTargetPath)")
								.textSelection(.enabled)
						}
						ForEach(changeSet.legacyLinksToRemove, id: \.legacyLinkPath) {
							Text("Remove exact legacy link \($0.legacyLinkPath)")
								.textSelection(.enabled)
						}
						ForEach(changeSet.alreadySatisfied, id: \.linkName) {
							Text("Already satisfied: \($0.officialLinkPath)")
								.foregroundStyle(.secondary)
								.textSelection(.enabled)
						}
						ForEach(Array(changeSet.conflicts.enumerated()), id: \.offset) { _, item in
							Text("Conflict: \(item.linkPath ?? item.skillIDs.joined(separator: ", ")) — \(String(describing: item.reason))")
								.foregroundStyle(.orange)
								.textSelection(.enabled)
						}
						ForEach(changeSet.preservedLegacyLinks, id: \.linkPath) { item in
							Text("Preserve \(item.linkPath) — \(String(describing: item.reason))")
								.foregroundStyle(.secondary)
								.textSelection(.enabled)
						}
						if operationCount == 0,
						   changeSet.conflicts.isEmpty,
						   changeSet.preservedLegacyLinks.isEmpty {
							Text("No migration filesystem change is required.")
								.foregroundStyle(.secondary)
						}
					}
				}
				.listStyle(.inset)

				Divider()
				HStack {
					Button("Cancel", role: .cancel) { dismiss() }
					Spacer()
					if changeSet.phase == .cleanupLegacyLinks {
						Button("Remove Exact Legacy Links", role: .destructive) {
							onConfirm()
						}
						.disabled(operationCount == 0 || !changeSet.readerImpact.cleanupAuthorized)
						.keyboardShortcut(.defaultAction)
					} else {
						Button("Create Official Links") { onConfirm() }
							.disabled(operationCount == 0 || !changeSet.releaseGateSatisfied)
							.keyboardShortcut(.defaultAction)
					}
				}
			}
			.padding(20)
			.navigationTitle(title)
		}
		.frame(minWidth: 700, minHeight: 520)
	}

	@ViewBuilder
	private func migrationImpactSection(
		_ title: String,
		entries: [LegacyReaderImpactEntry]
	) -> some View {
		if !entries.isEmpty {
			Section(title) {
				ForEach(entries, id: \.reader.id) { entry in
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.reader.displayName)
						Text("\(entry.affectedLinkNames.count) link(s) · \(entry.evidenceSummary)")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
			}
		}
	}
}

func legacyMigrationSkipReasonText(
	_ reason: LegacyMountMigrationSkipReason
) -> String {
	switch reason {
	case .stalePreview:
		String(localized: "State changed after preview")
	case .conflict:
		String(localized: "Filesystem conflict")
	case .readerImpactUnknown:
		String(localized: "Reader impact is not fully established")
	case .postconditionFailed:
		String(localized: "Postcondition failed")
	case let .revalidationFailed(message):
		String(localized: "Could not revalidate: \(message)")
	case let .executionFailed(message):
		String(localized: "Filesystem operation failed: \(message)")
	}
}

#Preview {
	ContentView()
		.modelContainer(
			for: [
				SkillRecord.self,
				CollectionRecord.self,
				BoundProjectRecord.self,
				ProjectCollectionBindingRecord.self,
				ManagedProjectLinkRecord.self,
			],
			inMemory: true
		)
		.frame(width: 1100, height: 700)
}

/// Opens the Import panel, optionally with Skills already selected.
