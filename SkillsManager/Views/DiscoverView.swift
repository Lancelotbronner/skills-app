import SwiftUI

struct DiscoverView: View {
	let category: DiscoverDirectoryCategory
	let skills: [DiscoverSkill]
	let totalCount: Int
	let installedSkills: [Skill]
	let isLoading: Bool
	let isSyncing: Bool
	let installingSkillIDs: Set<String>
	@Binding var selectedSkillID: String?
	let onSelectCategory: (DiscoverDirectoryCategory) async -> Void
	let onSearch: (String) async throws -> (skills: [DiscoverSkill], count: Int)
	let onLoadDetail: (DiscoverSkill) async -> Void
	let onInstall: (DiscoverSkill) async -> Void
	let onUninstall: (DiscoverSkill) async -> Void
	let onRefresh: () async -> Void

	@State private var searchText = ""
	@State private var searchResults: [DiscoverSkill] = []
	@State private var searchResultCount = 0
	@State private var isSearching = false
	@State private var searchErrorMessage: String?
	@State private var selectedSource: String?
	@State private var isSourceMenuHovered = false
	@State private var pendingRemoval: DiscoverSkill?
	@Environment(\.skillDeletionNeedsPreview) private var deletionNeedsPreview

	/// A Skill in use opens the deletion preview straight away instead of an alert first.
	private func requestRemoval(_ entry: DiscoverSkill) {
		if case .installed(let skill) = DiscoverLibraryMatcher.match(entry: entry, in: installedSkills),
		   deletionNeedsPreview(skill) {
			Task { await onUninstall(entry) }
		} else {
			pendingRemoval = entry
		}
	}

	private var activeSearchText: String {
		searchText.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private var visibleSkills: [DiscoverSkill] {
		activeSearchText.isEmpty ? skills : searchResults
	}

	private var visibleCount: Int {
		activeSearchText.isEmpty ? totalCount : searchResultCount
	}

	private var sourceCounts: [(source: String, count: Int)] {
		Dictionary(grouping: visibleSkills, by: \.source)
			.map { ($0.key, $0.value.count) }
			.sorted { $0.source < $1.source }
	}

	private var filtered: [DiscoverSkill] {
		visibleSkills.filter { skill in
			let matchesSource = selectedSource == nil || skill.source == selectedSource
			return matchesSource
		}
	}

	private var emptyStateDescription: String {
		if let searchErrorMessage, !activeSearchText.isEmpty {
			return String(localized: "Search failed: \(searchErrorMessage)")
		}
		if activeSearchText.isEmpty {
			return String(localized: "No discoverable skills loaded from skills.sh.")
		}
		return String(localized: "No skills match \"\(searchText)\".")
	}

	var body: some View {
		VStack(spacing: 0) {
			HStack(spacing: 10) {
				HStack(spacing: 8) {
					ForEach(DiscoverDirectoryCategory.allCases) { discoverCategory in
						CategoryChip(
							label: discoverCategory.title,
							isSelected: category == discoverCategory
						) {
							Task { await onSelectCategory(discoverCategory) }
						}
					}
				}

				Spacer(minLength: 12)

				if !sourceCounts.isEmpty {
					Menu {
						Button {
							selectedSource = nil
						} label: {
							if selectedSource == nil {
								Label("All Sources (\(visibleCount))", systemImage: "checkmark")
							} else {
								Text("All Sources (\(visibleCount))")
							}
						}
						Divider()
						ForEach(sourceCounts, id: \.source) { source, count in
							Button {
								selectedSource = source
							} label: {
								if selectedSource == source {
									Label("\(source) (\(count))", systemImage: "checkmark")
								} else {
									Text("\(source) (\(count))")
								}
							}
						}
					} label: {
						Text("Sources")
							.font(.caption)
							.lineLimit(1)
							.fixedSize()
							.padding(.horizontal, 10)
							.padding(.vertical, 5)
							.background(
								Capsule()
									.fill(isSourceMenuHovered ? Color.primary.opacity(0.05) : Color.secondary.opacity(0.1))
							)
							.overlay(alignment: .bottom) {
								Capsule()
									.fill(Color.primary.opacity(isSourceMenuHovered ? 0.10 : 0))
									.frame(height: 2)
							}
							.foregroundStyle(Color.primary)
					}
					.menuStyle(.borderlessButton)
					.fixedSize()
					.onHover { isHovered in
						isSourceMenuHovered = isHovered
					}
					.animation(.easeInOut(duration: 0.12), value: isSourceMenuHovered)
				}
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 10)
			Divider()

			if isLoading || isSearching {
				ProgressView(isSearching ? String(localized: "Searching skills.sh...") : String(localized: "Loading skills.sh..."))
					.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else if filtered.isEmpty {
				ContentUnavailableView(
					activeSearchText.isEmpty ? String(localized: "No Skills") : String(localized: "No Results"),
					systemImage: "magnifyingglass",
					description: Text(emptyStateDescription)
				)
			} else {
				List(selection: $selectedSkillID) {
					ForEach(filtered) { entry in
						DiscoverSkillRow(
							entry: entry,
							match: DiscoverLibraryMatcher.match(entry: entry, in: installedSkills),
							isInstalling: installingSkillIDs.contains(entry.id),
							onLoadDetail: { Task { await onLoadDetail(entry) } },
							onInstall: { Task { await onInstall(entry) } },
							onRequestRemoval: { requestRemoval(entry) }
						)
						.listRowSeparator(.hidden)
						.tag(entry.id)
					}
				}
				.listStyle(.plain)
			}
		}
		.searchable(text: $searchText, prompt: "Search all skills.sh...")
		.modifier(SearchFieldShortcut())
		.navigationTitle("Discover")
		// Outside the List: an alert attached to a row never appears on macOS 27.
		.alert(
			"Remove “\(pendingRemoval?.name ?? "")” from Library?",
			isPresented: Binding(
				get: { pendingRemoval != nil },
				set: { if !$0 { pendingRemoval = nil } }
			),
			presenting: pendingRemoval
		) { entry in
			Button("Cancel", role: .cancel) {}
			Button("Remove", role: .destructive) { Task { await onUninstall(entry) } }
		} message: { _ in
			Text("The detected lifecycle provider will remove this skill and its managed agent links.")
		}
		.onChange(of: filtered.map(\.id)) {
			if let selectedSkillID, !filtered.contains(where: { $0.id == selectedSkillID }) {
				self.selectedSkillID = nil
			}
		}
		.task(id: searchText) {
			let query = activeSearchText
			guard !query.isEmpty else {
				searchResults = []
				searchResultCount = 0
				searchErrorMessage = nil
				return
			}

			isSearching = true
			defer { isSearching = false }

			do {
				try await Task.sleep(nanoseconds: 250_000_000)
				guard !Task.isCancelled else { return }
				let result = try await onSearch(query)
				guard !Task.isCancelled else { return }
				searchResults = result.skills
				searchResultCount = result.count
				searchErrorMessage = nil
			} catch is CancellationError {
				return
			} catch {
				searchResults = []
				searchResultCount = 0
				searchErrorMessage = error.localizedDescription
			}
		}
		.toolbar {
			if #available(macOS 26.0, *) {
				ToolbarSpacer(.fixed, placement: .primaryAction)
			}
			ToolbarItemGroup(placement: .primaryAction) {
				Button {
					Task { await onRefresh() }
				} label: {
					if isSyncing {
						ProgressView().controlSize(.small)
					} else {
						Label("Refresh", systemImage: "arrow.clockwise")
					}
				}
				.disabled(isSyncing)
				.help("Refresh skills.sh directory")
			}
		}
	}
}

private struct DiscoverSkillRow: View {
	let entry: DiscoverSkill
	let match: DiscoverLibraryMatch
	let isInstalling: Bool
	let onLoadDetail: () -> Void
	let onInstall: () -> Void
	let onRequestRemoval: () -> Void

	var body: some View {
		SkillCard(
			title: entry.name,
			description: entry.summary ?? ""
		) {
			if entry.isDescriptionTranslated {
				SkillMetaBadge(text: String(localized: "Translated"), tint: ConsoleTheme.accent)
			}
			if isInstalled {
				SkillMetaBadge(text: String(localized: "Installed"), tint: ConsoleTheme.statusOk)
			} else if match == .sameNameOnly {
				SkillMetaBadge(text: String(localized: "Same name in library"))
			}
			SkillMetaBadge(text: sourceLabel, maxWidth: 96)
			SkillMetaBadge(text: compactInstalls)
		} actions: {
			HStack(spacing: 8) {
				if isInstalled {
					Button("Remove from Library…", action: onRequestRemoval)
						.buttonStyle(.bordered)
						.controlSize(.small)
						.tint(ConsoleTheme.destructive)
				} else {
					Button(action: onInstall) {
						if isInstalling {
							HStack(spacing: 6) {
								ProgressView().controlSize(.small)
								Text("Installing")
							}
						} else {
							Text("Install")
						}
					}
					.buttonStyle(.borderedProminent)
					.tint(ConsoleTheme.accent)
					.controlSize(.small)
					.disabled(isInstalling)
				}
			}
		}
		.task(id: entry.id) {
			if entry.summary == nil {
				onLoadDetail()
			}
		}
	}

	private var isInstalled: Bool {
		if case .installed = match { return true }
		return false
	}

	private var sourceLabel: String {
		entry.source.split(separator: "/").last.map(String.init) ?? entry.source
	}

	private var compactInstalls: String {
		switch entry.installs {
		case 1_000_000...:
			let value = Double(entry.installs) / 1_000_000
			return String(localized: "\(value.formatted(.number.precision(.fractionLength(value >= 10 ? 0 : 1))))M installs")
		case 1_000...:
			let value = Double(entry.installs) / 1_000
			return String(localized: "\(value.formatted(.number.precision(.fractionLength(value >= 100 ? 0 : 1))))K installs")
		default:
			return String(localized: "\(entry.installs.formatted()) installs")
		}
	}
}

struct DiscoverDetailView: View {
	let entry: DiscoverSkill?
	let isInstalled: Bool
	var removalNeedsPreview: () -> Bool = { false }
	let isInstalling: Bool
	let installActivities: [DiscoverInstallActivity]
	let onLoadDetail: (DiscoverSkill) async -> Void
	let onInstall: (DiscoverSkill) async -> Void
	let onUninstall: (DiscoverSkill) async -> Void

	var body: some View {
		Group {
			if let entry {
				DiscoverDetailContent(
					entry: entry,
					isInstalled: isInstalled,
					removalNeedsPreview: removalNeedsPreview,
					isInstalling: isInstalling,
					installActivities: installActivities,
					onInstall: { Task { await onInstall(entry) } },
					onUninstall: { Task { await onUninstall(entry) } }
				)
				.task(id: entry.id) {
					if entry.summary == nil || entry.readmeExcerpt == nil {
						await onLoadDetail(entry)
					}
				}
			} else {
				if installActivities.isEmpty {
					ContentUnavailableView(
						"Select a Skill",
						systemImage: "safari",
						description: Text("Choose a skill from Discover to view its details.")
					)
				} else {
					DiscoverInstallActivityPanel(activities: installActivities, selectedSkillID: nil)
						.padding(20)
				}
			}
		}
		.frame(minWidth: 320)
	}
}

private struct DiscoverDetailContent: View {
	let entry: DiscoverSkill
	let isInstalled: Bool
	let removalNeedsPreview: () -> Bool
	let isInstalling: Bool
	let installActivities: [DiscoverInstallActivity]
	let onInstall: () -> Void
	let onUninstall: () -> Void
	@State private var isConfirmingRemoval = false

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 16) {
				HStack(alignment: .top) {
					VStack(alignment: .leading, spacing: 6) {
						Text(entry.name)
							.font(.largeTitle)
							.fontWeight(.bold)
							.textSelection(.enabled)
						Text(entry.source)
							.font(.headline)
							.foregroundStyle(.secondary)
							.textSelection(.enabled)
					}
					Spacer()
					HStack(spacing: 10) {
						if isInstalled {
							Button("Remove from Library…") {
								if removalNeedsPreview() { onUninstall() } else { isConfirmingRemoval = true }
							}
							.buttonStyle(.bordered)
							.tint(ConsoleTheme.destructive)
						} else {
							Button(action: onInstall) {
								if isInstalling {
									HStack(spacing: 8) {
										ProgressView().controlSize(.small)
										Text("Installing")
									}
								} else {
									Text("Install")
								}
							}
							.buttonStyle(.borderedProminent)
							.tint(ConsoleTheme.accent)
							.disabled(isInstalling)
						}
					}
				}

				HStack(spacing: 8) {
					detailBadge("skills.sh")
					if entry.isDescriptionTranslated {
						detailBadge(String(localized: "Translated"), tint: ConsoleTheme.accent)
					}
					detailBadge(String(localized: "\(entry.installs.formatted()) installs"))
					detailBadge(entry.skillId)
				}

				HStack(spacing: 10) {
					Link(destination: entry.detailURL) {
						Label("Open on skills.sh", systemImage: "safari")
					}
					Link(destination: entry.repoURL) {
						Label("Repository", systemImage: "arrow.up.forward.square")
					}
				}
				.buttonStyle(.bordered)
				.controlSize(.small)

				if let summary = entry.summary, !summary.isEmpty {
					detailSection(String(localized: "Summary")) {
						Text(summary)
							.textSelection(.enabled)
					}
				}

				detailSection(String(localized: "Alternative CLI Command")) {
					VStack(alignment: .leading, spacing: 8) {
						HStack(alignment: .center, spacing: 8) {
							Text("Skills Manager installs this skill natively. Use this command only when working outside the app.")
								.font(.caption)
								.foregroundStyle(.secondary)
							Spacer(minLength: 8)
							TactileCopyButton(
								label: String(localized: "Copy"),
								valueToCopy: entry.installCommand
							)
						}
						Text(entry.installCommand)
							.font(.system(.body, design: .monospaced))
							.textSelection(.enabled)
					}
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(12)
					.background(ConsoleTheme.wellBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
					.overlay(
						RoundedRectangle(cornerRadius: 9, style: .continuous)
							.stroke(ConsoleTheme.cardBorder, lineWidth: 1)
					)
				}

				if let excerpt = entry.readmeExcerpt, !excerpt.isEmpty {
					detailSection(String(localized: "SKILL.md Excerpt")) {
						Text(excerpt)
							.textSelection(.enabled)
					}
				} else {
					detailSection(String(localized: "SKILL.md Excerpt")) {
						Text("Loading detail content…")
							.foregroundStyle(.secondary)
					}
				}

				if !installActivities.isEmpty {
					detailSection(String(localized: "Install Activity")) {
						DiscoverInstallActivityPanel(
							activities: installActivities,
							selectedSkillID: entry.id
						)
					}
				}
			}
			.padding(20)
		}
		.paperCanvas()
		.alert("Remove “\(entry.name)” from Library?", isPresented: $isConfirmingRemoval) {
			Button("Cancel", role: .cancel) {}
			Button("Remove", role: .destructive, action: onUninstall)
		} message: {
			Text("The detected lifecycle provider will remove this skill and its managed agent links.")
		}
	}

	private func detailBadge(_ text: String, tint: Color = .secondary) -> some View {
		Text(text)
			.font(.caption)
			.foregroundStyle(tint)
			.padding(.horizontal, 7)
			.padding(.vertical, 2.5)
			.background(tint.opacity(0.09), in: Capsule())
			.overlay(
				Capsule()
					.stroke(tint.opacity(0.18), lineWidth: 0.75)
			)
	}

	private func detailSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(title)
				.font(.headline)
			content()
				.frame(maxWidth: .infinity, alignment: .leading)
		}
	}
}

private struct DiscoverInstallActivityPanel: View {
	let activities: [DiscoverInstallActivity]
	let selectedSkillID: String?

	private var enumeratedActivities: [(offset: Int, element: DiscoverInstallActivity)] {
		Array(activities.enumerated())
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			ForEach(enumeratedActivities, id: \.element.id) { item in
				DiscoverInstallActivityCard(
					activity: item.element,
					isSelected: item.element.skillID == selectedSkillID
				)
			}
		}
	}
}

private struct DiscoverInstallActivityCard: View {
	let activity: DiscoverInstallActivity
	let isSelected: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			HStack(alignment: .center, spacing: 8) {
				Text(activity.skillName)
					.font(.headline)
				statusBadge(for: activity.status)
				if isSelected {
					Text("Selected")
						.font(.caption2)
						.foregroundStyle(ConsoleTheme.accent)
						.padding(.horizontal, 6)
						.padding(.vertical, 2)
						.background(ConsoleTheme.accentSoft, in: Capsule())
				}
				Spacer()
			}

			Text(activity.command)
				.font(.system(.caption, design: .monospaced))
				.foregroundStyle(.secondary)
				.textSelection(.enabled)

			if !activity.targetAgents.isEmpty {
				Text("Targets: \(activity.targetAgents.joined(separator: ", "))")
					.font(.caption)
					.foregroundStyle(.secondary)
			}

			ScrollView {
				Text(activity.log.joined(separator: "\n"))
					.font(.system(.caption, design: .monospaced))
					.textSelection(.enabled)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			.frame(minHeight: 88, maxHeight: 140)
			.padding(10)
			.background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
		}
		.padding(12)
		.background(.secondary.opacity(isSelected ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 10))
	}

	@ViewBuilder
	private func statusBadge(for status: DiscoverInstallStatus) -> some View {
		let tint: Color = switch status {
		case .queued: .secondary
		case .running: ConsoleTheme.accent
		case .succeeded: ConsoleTheme.statusOk
		case .failed: ConsoleTheme.destructive
		}

		let title: String = switch status {
		case .queued: String(localized: "Queued")
		case .running: String(localized: "Running")
		case .succeeded: String(localized: "Succeeded")
		case .failed: String(localized: "Failed")
		}

		Text(title)
			.font(.caption2)
			.foregroundStyle(tint)
			.padding(.horizontal, 6)
			.padding(.vertical, 2)
			.background(tint.opacity(0.12), in: Capsule())
	}
}

private struct CategoryChip: View {
	let label: String
	let isSelected: Bool
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			Text(label)
				.font(.caption)
				.lineLimit(1)
				.fixedSize()
				.padding(.horizontal, 10)
				.padding(.vertical, 5)
				.background(isSelected ? Color.primary : Color.secondary.opacity(0.1), in: Capsule())
				.foregroundStyle(isSelected ? Color.white : Color.primary)
		}
		.buttonStyle(.plain)
	}
}

#Preview {
	DiscoverView(
		category: .allTime,
		skills: [
			DiscoverSkill(
				id: "vercel-labs/agent-skills:vercel-react-best-practices",
				source: "vercel-labs/agent-skills",
				skillId: "vercel-react-best-practices",
				name: "vercel-react-best-practices",
				installs: 261141,
				repoURL: URL(string: "https://github.com/vercel-labs/agent-skills")!,
				installCommand: "npx skills add https://github.com/vercel-labs/agent-skills --skill vercel-react-best-practices",
				baseDescription: nil,
				baseDescriptionLocale: "en",
				localizedDescription: nil,
				readmeExcerpt: nil
			)
		],
		totalCount: 91573,
		installedSkills: [],
		isLoading: false,
		isSyncing: false,
		installingSkillIDs: [],
		selectedSkillID: .constant(nil),
		onSelectCategory: { _ in },
		onSearch: { _ in (skills: [], count: 0) },
		onLoadDetail: { _ in },
		onInstall: { _ in },
		onUninstall: { _ in },
		onRefresh: {},
	)
	.frame(width: 700, height: 600)
}
