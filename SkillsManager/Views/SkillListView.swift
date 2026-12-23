import SwiftUI
import AppKit

/// Whether deleting a Skill needs the project cleanup preview. When it does, that preview is the
/// only confirmation, so the list skips its own alert.
struct SkillDeletionNeedsPreview {
	private let action: @MainActor (Skill) -> Bool

	init(action: @escaping @MainActor (Skill) -> Bool = { _ in false }) {
		self.action = action
	}

	@MainActor
	func callAsFunction(_ skill: Skill) -> Bool {
		action(skill)
	}
}

extension EnvironmentValues {
	@Entry var skillDeletionNeedsPreview = SkillDeletionNeedsPreview()

	/// Search text shared by every Skill list, so it survives moving between All Skills,
	/// a Collection and an agent.
	@Entry var sharedSkillSearchText: Binding<String>?
}

/// ⌘F puts the cursor in the toolbar search field.
struct SearchFieldShortcut: ViewModifier {
	@FocusState private var isFocused: Bool

	func body(content: Content) -> some View {
		content
			.searchFocused($isFocused)
			.background {
				Button("Find") { isFocused = true }
					.keyboardShortcut("f", modifiers: .command)
					.opacity(0)
					.frame(width: 0, height: 0)
					.accessibilityHidden(true)
			}
	}
}

struct SkillListView: View {
	let skills: [Skill]
	let filter: SidebarFilter
	// Member allowlist when filter == .collection; nil means empty
	var memberIDs: Set<String>? = nil
	@Binding var selectedSkill: Skill?
	let onInstall: (Skill) async -> Void
	let onUninstall: (Skill) async -> Void
	var onMoveToTrash: (Skill) async -> Void = { _ in }
	let onToggleStar: (Skill) -> Void
	var onAddToCollection: ((Skill) -> Void)? = nil
	var onRemoveFromCollection: ((Skill) -> Void)? = nil
	var onAddSelectionToCollection: (([Skill]) -> Void)? = nil
	var startsInGrid = true

	@State private var listSelection: Set<Skill> = []
	@State private var searchQuery = SkillSearchQuery()
	@State private var isGridView = true
	/// Confirmed here, not in the row: an alert attached to a `List` row never appears on macOS 27.
	@State private var pendingRemoval: Skill?
	@Environment(\.skillDeletionNeedsPreview) private var deletionNeedsPreview
	@Environment(\.sharedSkillSearchText) private var sharedSearchText

	private var scopedSkills: [Skill] {
		switch filter {
		case .controlCenter, .allAgents, .presets, .backup, .discover, .project, .agentDocs, .conflicts:
			return []
		case .all:
			return skills
		case .installed:
			return skills.filter { $0.installState == .installed }
		case .starred:
			return skills.filter { $0.isStarred }
		case .trial:
			return skills.filter { $0.installState == .trial }
		case .agent(let name):
			return skills.filter { $0.compatibleAgents.contains(name) }
		case .source(let name):
			return skills.filter { skill in
				switch skill.source {
				case .local: name.lowercased() == "local"
				case .openClaw: name.lowercased() == "openclaw"
				case .symlinked: name.lowercased() == "symlinked"
				case .plugin(let pluginSource, _): pluginSource.lowercased() == name.lowercased()
				case .projectLocal: false
				}
			}
		case .collection:
			return skills.filter { memberIDs?.contains($0.id) ?? false }
		}
	}

	private var visibleSkills: [Skill] {
		SkillSearch.results(in: scopedSkills, query: searchQuery)
	}

	private var duplicateNames: Set<String> {
		Set(Dictionary(grouping: skills, by: \.name).filter { $0.value.count > 1 }.keys)
	}

	private var sourceOptions: [String] {
		Set(scopedSkills.map(SkillSearch.sourceName(for:))).sorted()
	}

	private var agentOptions: [String] {
		Set(scopedSkills.flatMap(\.compatibleAgents)).sorted()
	}

	private var batchRemovableSkills: [Skill] {
		listSelection.filter { skill in
			skill.installState == InstallState.installed && !skill.canMoveToTrash
		}
	}

	private var tableSelection: Binding<Set<Skill.ID>> {
		Binding(
			get: { Set(listSelection.map(\.id)) },
			set: { ids in
				listSelection = Set(visibleSkills.filter { ids.contains($0.id) })
			}
		)
	}

	private var showsLibraryTable: Bool {
		filter == .all || filter == .starred
	}

	var body: some View {
		// Searched once per update instead of once per use below.
		let visibleSkills = visibleSkills
		let scopedSkills = scopedSkills
		VStack(spacing: 0) {
			if visibleSkills.isEmpty {
				if scopedSkills.isEmpty {
					ContentUnavailableView(
						"No Skills",
						systemImage: "tray",
						description: Text("There are no skills in this view yet.")
					)
				} else {
					ContentUnavailableView {
						Label("No Results", systemImage: "magnifyingglass")
					} description: {
						Text("No skills match the current search and filters.")
					} actions: {
						Button("Clear Search and Filters") {
							searchQuery = SkillSearchQuery()
						}
					}
				}
			} else {
					Group {
						if isGridView {
							ScrollView {
								LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 12)], spacing: 12) {
									ForEach(visibleSkills) { skill in
										SkillGridCard(
											skill: skill,
											isSelected: listSelection.contains(skill),
											onSelect: { openPrimarySelection([skill]) },
											onToggleSelection: { toggleSelection(of: skill) },
											onToggleStar: { onToggleStar(skill) },
											onInstall: { Task { await onInstall(skill) } },
											onRemove: { requestRemoval(skill) },
											onAddToCollection: onAddToCollection.map { action in { action(skill) } },
											onRemoveFromCollection: onRemoveFromCollection.map { action in { action(skill) } }
										)
									}
								}
								.padding(16)
							}
							} else {
								if showsLibraryTable {
									libraryTable(visibleSkills)
								} else {
									List(selection: $listSelection) {
										ForEach(visibleSkills) { skill in
											row(for: skill)
										}
									}
									.contextMenu(forSelectionType: Skill.self) { selected in
										selectionMenu(for: Array(selected))
									} primaryAction: { selected in
										openPrimarySelection(Array(selected))
									}
								.listStyle(.plain)
								}
						}
					}
					.safeAreaInset(edge: .bottom, spacing: 0) {
					if listSelection.count > 1 {
						BatchActionBar(
							selection: listSelection,
							onInstall: {
								let batch = Array(listSelection)
								listSelection = []
								Task { await installBatch(batch) }
							},
							onUninstall: {
								let batch = batchRemovableSkills
								listSelection = []
								Task { await uninstallBatch(batch) }
							},
							onDeselect: { listSelection = [] },
							onAddToCollection: onAddSelectionToCollection.map { action in
								{
									let batch = listSelection.sorted { $0.displayName < $1.displayName }
									listSelection = []
									action(batch)
								}
							}
						)
					}
				}
			}
		}
		.navigationTitle(filter.title)
		.navigationSubtitle(resultCountText(visible: visibleSkills.count, total: scopedSkills.count))
		.frame(minWidth: 260)
		.searchable(text: $searchQuery.text, prompt: "Search names, descriptions, tags, agents")
		.toolbar {
			ToolbarItem(placement: .automatic) {
				filterMenu
			}
			ToolbarItem(placement: .principal) {
				Picker("View", selection: $isGridView) {
					Image(systemName: "square.grid.2x2").tag(true)
					Image(systemName: "list.bullet").tag(false)
				}
				.pickerStyle(.segmented)
				.labelsHidden()
				.fixedSize()
			}
		}
		.modifier(SearchFieldShortcut())
		.onAppear {
			isGridView = startsInGrid
			if let sharedSearchText, searchQuery.text != sharedSearchText.wrappedValue {
				searchQuery.text = sharedSearchText.wrappedValue
			}
		}
		.onChange(of: searchQuery.text) {
			sharedSearchText?.wrappedValue = searchQuery.text
		}
		// Clear selection when filter changes
		.onChange(of: filter) {
			listSelection = []
			searchQuery.clearFilters()
		}
		.onChange(of: visibleSkills.map(\.id)) {
			let visibleIDs = Set(visibleSkills.map(\.id))
			listSelection = listSelection.filter { visibleIDs.contains($0.id) }
		}
		.alert(
			pendingRemoval?.removalConfirmationTitle ?? "",
			isPresented: Binding(
				get: { pendingRemoval != nil },
				set: { if !$0 { pendingRemoval = nil } }
			),
			presenting: pendingRemoval
		) { skill in
			Button("Cancel", role: .cancel) {}
			if skill.canMoveToTrash {
				Button("Move to Trash", role: .destructive) { Task { await onMoveToTrash(skill) } }
			} else {
				Button(skill.removalTitle, role: .destructive) { Task { await onUninstall(skill) } }
			}
		} message: { skill in
			Text(skill.removalConfirmationMessage)
		}
	}

	private var filterMenu: some View {
		Menu {
			Picker("Status", selection: $searchQuery.installState) {
				Text("Any Status").tag(nil as InstallState?)
				ForEach(InstallState.allCases, id: \.rawValue) { state in
					Text(state.filterTitle).tag(state as InstallState?)
				}
			}

			Picker("Source", selection: $searchQuery.source) {
				Text("Any Source").tag(nil as String?)
				ForEach(sourceOptions, id: \.self) { source in
					Text(source).tag(source as String?)
				}
			}

			Picker("Agent", selection: $searchQuery.agent) {
				Text("Any Agent").tag(nil as String?)
				ForEach(agentOptions, id: \.self) { agent in
					Text(agent).tag(agent as String?)
				}
			}

			Divider()
			Toggle("Starred Only", isOn: $searchQuery.starredOnly)
			if searchQuery.activeFilterCount > 0 {
				Divider()
				Button("Clear Filters") { searchQuery.clearFilters() }
			}
		} label: {
			Label(
				searchQuery.activeFilterCount == 0
				? String(localized: "Filter")
				: String(localized: "Filters (\(searchQuery.activeFilterCount))"),
				systemImage: "line.3.horizontal.decrease.circle"
			)
		}
		.menuStyle(.borderlessButton)
		.help("Filter by status, source, agent, or starred state")
	}

	private func resultCountText(visible: Int, total: Int) -> String {
		visible == total
		? String(localized: "\(total) skills")
		: String(localized: "\(visible) of \(total) skills")
	}

	private func libraryTable(_ skills: [Skill]) -> some View {
		Table(skills, selection: tableSelection) {
			TableColumn("Name") { skill in
				HStack(spacing: 10) {
					Image(systemName: skill.installState == .installed ? "checkmark.circle.fill" : "circle")
						.foregroundStyle(skill.installState == .installed ? Color.green : Color.secondary)
					VStack(alignment: .leading, spacing: 2) {
						Text(skill.displayName).font(.body.weight(.medium)).lineLimit(1)
						Text(skill.description).font(.caption).foregroundStyle(.secondary).lineLimit(1)
					}
				}
				.tag(skill.id)
			}
			.width(min: 300, ideal: 420)

			TableColumn("Source") { skill in
				Label(sourceLabel(for: skill), systemImage: sourceIcon(for: skill))
					.font(.caption)
					.padding(.horizontal, 8)
					.padding(.vertical, 4)
					.background(.quaternary, in: Capsule())
			}
			.width(min: 110, ideal: 140)

			TableColumn("Tags") { skill in
				Text(skill.tags.joined(separator: ", "))
					.font(.caption)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
			.width(min: 90, ideal: 150)

			TableColumn("Deployed to") { skill in
				HStack(spacing: 6) {
					ForEach(skill.compatibleAgents, id: \.self) { agent in
						Label(agent, systemImage: AgentRegistry.all.first { $0.displayName == agent }?.icon ?? "cpu")
							.labelStyle(.iconOnly)
							.help(agent)
					}
				}
			}
			.width(min: 110, ideal: 150)

			TableColumn("Update") { skill in
				Image(systemName: skill.installState == .installed ? "checkmark.circle" : "minus.circle")
					.foregroundStyle(skill.installState == .installed ? Color.green : Color.secondary)
					.help(skill.installState == .installed ? String(localized: "Up to date") : String(localized: "Not installed"))
			}
			.width(min: 75, ideal: 90)

			TableColumn("Updated") { _ in
				Text("—").foregroundStyle(.secondary)
			}
			.width(min: 90, ideal: 120)
		}
		.contextMenu(forSelectionType: Skill.ID.self) { ids in
			selectionMenu(for: skills.filter { ids.contains($0.id) })
		} primaryAction: { ids in
			openPrimarySelection(skills.filter { ids.contains($0.id) })
		}
		.tableStyle(.inset(alternatesRowBackgrounds: true))
	}

	@ViewBuilder
	private func selectionMenu(for selectedSkills: [Skill]) -> some View {
		if selectedSkills.count == 1, let skill = selectedSkills.first {
			Button(skill.isStarred ? "Unstar" : "Star") { onToggleStar(skill) }
			if skill.installState == .installed {
				Button(skill.removalTitle, role: .destructive) { requestRemoval(skill) }
			} else {
				Button("Install") { Task { await onInstall(skill) } }
			}
			if let onAddToCollection {
				Button("Add to Preset…") { onAddToCollection(skill) }
			}
		} else if selectedSkills.count > 1 {
			let installable = selectedSkills.filter { $0.installState != .installed }
			if !installable.isEmpty {
				Button("Install \(installable.count) Skills") {
					Task { await installBatch(installable) }
				}
			}
			if let onAddSelectionToCollection {
				Button("Add \(selectedSkills.count) Skills to Preset…") {
					onAddSelectionToCollection(selectedSkills.sorted { $0.displayName < $1.displayName })
				}
			}
			Button("Deselect") { listSelection = [] }
		}
	}

	private func openPrimarySelection(_ skills: [Skill]) {
		guard skills.count == 1, let skill = skills.first else { return }
		selectedSkill = skill
	}

	private func sourceIcon(for skill: Skill) -> String {
		if skill.provenance.sourceURL != nil { return "arrow.branch" }
		if skill.storeRoot == .library { return "square.and.arrow.down" }
		return switch skill.source {
		case .local: skill.provenance.provider == .manual ? "square.and.arrow.down" : "arrow.branch"
		case .openClaw: "pawprint"
		case .plugin: "puzzlepiece"
		case .symlinked: "link"
		case .projectLocal: "folder"
		}
	}

	private func sourceLabel(for skill: Skill) -> String {
		if skill.provenance.sourceURL != nil { return String(localized: "Git") }
		if skill.storeRoot == .library { return String(localized: "Imported") }
		return SkillSearch.sourceName(for: skill)
	}

	private func requestRemoval(_ skill: Skill) {
		guard deletionNeedsPreview(skill) else {
			pendingRemoval = skill
			return
		}
		Task {
			if skill.canMoveToTrash { await onMoveToTrash(skill) } else { await onUninstall(skill) }
		}
	}

	private func toggleSelection(of skill: Skill) {
		if listSelection.contains(skill) {
			listSelection.remove(skill)
		} else {
			listSelection.insert(skill)
		}
	}

	// MARK: - Batch helpers

	private func row(for skill: Skill) -> some View {
		SkillRow(
			skill: skill,
			showsLocation: duplicateNames.contains(skill.name),
			onInstall: { Task { await onInstall(skill) } },
			onRequestRemoval: { requestRemoval(skill) },
			onToggleStar: { onToggleStar(skill) },
			onAddToCollection: onAddToCollection.map { callback in
				{ callback(skill) }
			},
			onRemoveFromCollection: onRemoveFromCollection.map { callback in
				{ callback(skill) }
			}
		)
		.tag(skill)
	}

	private func installBatch(_ batch: [Skill]) async {
		for skill in batch { await onInstall(skill) }
	}

	private func uninstallBatch(_ batch: [Skill]) async {
		for skill in batch { await onUninstall(skill) }
	}
}

private struct SkillGridCard: View {
	let skill: Skill
	let isSelected: Bool
	let onSelect: () -> Void
	let onToggleSelection: () -> Void
	let onToggleStar: () -> Void
	let onInstall: () -> Void
	let onRemove: () -> Void
	let onAddToCollection: (() -> Void)?
	let onRemoveFromCollection: (() -> Void)?
	@State private var isHovered = false

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(alignment: .top, spacing: 8) {
				Button(action: onSelect) {
					Text(skill.displayName)
						.font(.headline)
						.lineLimit(1)
					}
					.buttonStyle(.plain)
				Spacer(minLength: 0)
				if skill.installState == .installed {
					Image(systemName: "checkmark.circle.fill")
						.foregroundStyle(.green)
						.help("Installed")
				}
				if isSelected || isHovered {
					Toggle("Select \(skill.displayName)", isOn: Binding(
						get: { isSelected },
						set: { _ in onToggleSelection() }
					))
					.labelsHidden()
					.toggleStyle(.checkbox)
				}
			}
			Text(skill.description.isEmpty ? String(localized: "No description") : skill.description)
				.font(.caption)
				.foregroundStyle(.secondary)
				.lineLimit(2)
			Spacer(minLength: 0)
			Divider()
			HStack(spacing: 6) {
				Label(SkillSearch.sourceName(for: skill), systemImage: "arrow.branch")
					.font(.caption2)
					.foregroundStyle(.secondary)
				Spacer(minLength: 4)
				Button(action: onToggleStar) {
					Image(systemName: skill.isStarred ? "star.fill" : "star")
				}
				.buttonStyle(.plain)
				.foregroundStyle(skill.isStarred ? ConsoleTheme.starGold : .secondary)
				.accessibilityLabel(skill.isStarred ? "Unstar \(skill.displayName)" : "Star \(skill.displayName)")
				Menu {
					if let onAddToCollection {
						Button("Add to Collection…", action: onAddToCollection)
					}
					if let onRemoveFromCollection {
						Button("Remove from Collection", role: .destructive, action: onRemoveFromCollection)
					}
					Divider()
					if skill.installState == .installed {
						Button(skill.canMoveToTrash ? "Move to Trash…" : "\(skill.removalTitle)…", role: .destructive, action: onRemove)
					} else {
						Button(skill.installState == .trial ? "Keep" : "Install", action: onInstall)
					}
				} label: {
					Image(systemName: "ellipsis")
				}
				.menuStyle(.borderlessButton)
				.accessibilityLabel("More actions for \(skill.displayName)")
			}
		}
		.padding(12)
		.frame(maxWidth: .infinity, minHeight: 140, alignment: .leading)
		.background(.background, in: RoundedRectangle(cornerRadius: 10))
		.overlay {
			RoundedRectangle(cornerRadius: 10)
				.stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.18), lineWidth: isSelected ? 2 : 1)
		}
		.contentShape(RoundedRectangle(cornerRadius: 10))
		.onHover { isHovered = $0 }
	}
}

private extension InstallState {
	var filterTitle: String {
		switch self {
		case .installed: String(localized: "Installed")
		case .trial: String(localized: "Trial")
		case .notInstalled: String(localized: "Not Installed")
		}
	}
}

// MARK: - Batch action bar

private struct BatchActionBar: View {
	let selection: Set<Skill>
	let onInstall: () -> Void
	let onUninstall: () -> Void
	let onDeselect: () -> Void
	var onAddToCollection: (() -> Void)? = nil
	@State private var isConfirmingRemoval = false

	private var hasInstallable: Bool { selection.contains { $0.installState != .installed } }
	private var removableCount: Int {
		selection.count { $0.installState == .installed && !$0.canMoveToTrash }
	}

	var body: some View {
		HStack(spacing: 10) {
			Text("\(selection.count) selected")
				.font(.caption)
				.foregroundStyle(.secondary)

			Spacer()

			if let onAddToCollection {
				Button("Add to Collection…", action: onAddToCollection)
					.buttonStyle(.bordered)
					.controlSize(.small)
			}
			if hasInstallable {
				Button("Install") { onInstall() }
					.buttonStyle(.bordered)
					.controlSize(.small)
			}
			if removableCount > 0 {
				Button("Delete \(removableCount)…") { isConfirmingRemoval = true }
					.buttonStyle(.bordered)
					.controlSize(.small)
					.tint(ConsoleTheme.destructive)
			}
			Button("Deselect") { onDeselect() }
				.buttonStyle(.plain)
				.controlSize(.small)
				.foregroundStyle(.secondary)
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 8)
		.background(.bar)
		.overlay(alignment: .top) { Divider() }
		.alert("Delete \(removableCount) Skills from Library?", isPresented: $isConfirmingRemoval) {
			Button("Cancel", role: .cancel) {}
			Button("Delete", role: .destructive, action: onUninstall)
		} message: {
			Text("Each skill will be deleted through its detected lifecycle provider. External files that require separate Trash confirmation are excluded.")
		}
	}
}

// MARK: - Row

private struct SkillRow: View {
	let skill: Skill
	/// Another row has the same name: show the folder so the two can be told apart.
	var showsLocation = false
	let onInstall: () -> Void
	let onRequestRemoval: () -> Void
	let onToggleStar: () -> Void
	var onAddToCollection: (() -> Void)? = nil
	var onRemoveFromCollection: (() -> Void)? = nil

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var starBounceCount = 0

	var body: some View {
		HStack(alignment: .top, spacing: 10) {
			VStack(alignment: .leading, spacing: 3) {
				HStack(spacing: 5) {
					Text(skill.displayName)
						.font(.body.weight(.medium))
						.lineLimit(1)

					if skill.isDescriptionTranslated {
						Image(systemName: "globe")
							.font(.caption2)
							.foregroundStyle(.secondary)
							.help("Translated description")
					}
				}

				if !skill.description.isEmpty {
					Text(skill.description)
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}

				HStack(spacing: 5) {
					if showsLocation {
						Text(skill.folderLabel)
							.lineLimit(1)
							.truncationMode(.head)
							.help(skill.directoryPath.path)
						Text(verbatim: "·")
					}
					Text(SkillSearch.sourceName(for: skill))
					Text(verbatim: "·")
					Label(skill.installState.filterTitle, systemImage: installStateIcon)
				}
				.font(.caption2)
				.foregroundStyle(.tertiary)
				.lineLimit(1)
			}

			Spacer(minLength: 6)

			Button {
				if !reduceMotion {
					starBounceCount += 1
				}
				onToggleStar()
			} label: {
				Image(systemName: skill.isStarred ? "star.fill" : "star")
					.symbolEffect(.bounce, value: starBounceCount)
			}
			.buttonStyle(.plain)
			.foregroundStyle(skill.isStarred ? ConsoleTheme.starGold : Color.secondary)
			.accessibilityLabel(skill.isStarred ? String(localized: "Unstar \(skill.displayName)") : String(localized: "Star \(skill.displayName)"))
			.help(skill.isStarred ? String(localized: "Unstar") : String(localized: "Star"))

			Menu {
				actionMenuItems
			} label: {
				Image(systemName: "ellipsis")
					.frame(width: 18, height: 18)
			}
			.menuStyle(.borderlessButton)
			.fixedSize()
			.accessibilityLabel("More actions for \(skill.displayName)")
			.help("More actions")
		}
		.padding(.vertical, 5)
		.contentShape(.rect)
		.contextMenu {
			actionMenuItems
		}
	}

	@ViewBuilder
	private var actionMenuItems: some View {
		Button(skill.isStarred ? String(localized: "Unstar") : String(localized: "Star")) { onToggleStar() }
		if let onAddToCollection {
			Button("Add to Collection…", action: onAddToCollection)
		}
		if let onRemoveFromCollection {
			Button("Remove from Collection", role: .destructive, action: onRemoveFromCollection)
		}
		Divider()
		switch skill.installState {
		case .notInstalled:
			Button("Install") { onInstall() }
		case .installed:
			removalAction
		case .trial:
			Button("Keep") { onInstall() }
			removalAction
		}
		Divider()
		Button("Copy ID") { copyToPasteboard(skill.id) }
		Button("Show in Finder") { showSkillInFinder(skill) }
		Button("Copy Path") { copyToPasteboard(skill.directoryPath.standardizedFileURL.path) }
	}

	@ViewBuilder
	private var removalAction: some View {
		if skill.canMoveToTrash {
			Button("Move to Trash…", role: .destructive, action: onRequestRemoval)
		} else {
			Button("\(skill.removalTitle)…", role: .destructive, action: onRequestRemoval)
		}
	}

	private var installStateIcon: String {
		switch skill.installState {
		case .installed: "checkmark.circle"
		case .trial: "clock"
		case .notInstalled: "circle.dashed"
		}
	}
}

// MARK: - Removal text

extension Skill {
	var removalTitle: String {
		if installState == .trial { return String(localized: "Discard") }
		return switch provenance.provider {
		case .skillsCLI: String(localized: "Remove via Skills CLI")
		case .skillsManager: String(localized: "Delete from Library")
		case .manual: String(localized: "Uninstall")
		case .plugin: String(localized: "Move Plugin Cache to Trash")
		case .openClaw: String(localized: "Move OpenClaw Skill to Trash")
		}
	}

	var removalConfirmationTitle: String {
		canMoveToTrash
		? String(localized: "Move “\(displayName)” to Trash?")
		: removalQuestion
	}

	/// A whole question per action: word order differs between languages.
	private var removalQuestion: String {
		if installState == .trial { return String(localized: "Discard “\(displayName)”?") }
		return switch provenance.provider {
		case .skillsCLI: String(localized: "Remove “\(displayName)” via Skills CLI?")
		case .skillsManager: String(localized: "Delete “\(displayName)” from the Library?")
		case .manual: String(localized: "Uninstall “\(displayName)”?")
		case .plugin, .openClaw: String(localized: "Move “\(displayName)” to Trash?")
		}
	}

	var removalConfirmationMessage: String {
		if canMoveToTrash {
			return String(localized: "This moves \(trashTargetURL.path) to Trash. Links to this skill from other agents may stop working.")
		}
		return switch provenance.provider {
		case .skillsCLI:
			String(localized: "Skills Manager will ask Skills CLI to remove this skill, then rescan every agent location.")
		case .skillsManager:
			String(localized: "This permanently deletes the canonical Library copy and removes its managed links from agents. Collection unmounting does not delete the Library copy.")
		case .manual:
			String(localized: "This removes the current installation.")
		case .plugin:
			String(localized: "This moves the cached plugin skill to Trash. Reinstalling or refreshing the plugin may restore it.")
		case .openClaw:
			String(localized: "This moves the OpenClaw skill from its current location to Trash.")
		}
	}
}

private func copyToPasteboard(_ text: String) {
	NSPasteboard.general.clearContents()
	NSPasteboard.general.setString(text, forType: .string)
}

private func showSkillInFinder(_ skill: Skill) {
	NSWorkspace.shared.activateFileViewerSelecting([skill.directoryPath.standardizedFileURL])
}

#if DEBUG
#Preview("Library · Grid") {
	@Previewable @State var selected: Skill? = nil
	SkillListView(
		skills: Skill.mockSkills,
		filter: .all,
		selectedSkill: $selected,
		onInstall: { _ in },
		onUninstall: { _ in },
		onMoveToTrash: { _ in },
		onToggleStar: { _ in }
	)
		.frame(width: 1100, height: 760)
}

#Preview("Library · List") {
	@Previewable @State var selected: Skill? = nil
	SkillListView(
		skills: Skill.mockSkills,
		filter: .all,
		selectedSkill: $selected,
		onInstall: { _ in },
		onUninstall: { _ in },
		onMoveToTrash: { _ in },
		onToggleStar: { _ in },
		startsInGrid: false
	)
	.frame(width: 1100, height: 760)
}
#endif

extension Skill {
	/// The folder that holds this Skill, with the home folder as `~`.
	var folderLabel: String {
		let parent = directoryPath.deletingLastPathComponent().path
		let home = FileManager.default.homeDirectoryForCurrentUser.path
		return parent.hasPrefix(home) ? "~" + parent.dropFirst(home.count) : parent
	}
}
