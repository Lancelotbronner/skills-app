import SwiftUI

struct SidebarView: View {
	@Binding var selectedFilter: SidebarFilter
	let skills: [Skill]
	var detectedAgents: [AgentDefinition] = AgentRegistry.installedAgents()
	var discoverableCount: Int = 0
	var projectSkillCount: Int = 0
	var agentDocCount: Int = 0
	var conflictCount: Int = 0
	var currentProjectURL: URL? = nil
	var showsOnlyControlCenter = false
	/// Collections in Control Center order, so one click opens any of them.
	var collections: [SidebarCollection] = []
	var onChooseProjectFolder: () -> Void = {}

	@State private var isLinkWorkspacePresented = false

	// Precomputed counts to avoid inline filtering in the view body
	private var allCount: Int { skills.count }
	private var starredCount: Int { skills.filter { $0.isStarred }.count }

	private var installedAgents: [AgentDefinition] {
		guard !showsOnlyControlCenter else { return [] }
		return detectedAgents.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
	}

	private func agentCount(for agent: String) -> Int {
		skills.filter { $0.compatibleAgents.contains(agent) }.count
	}

	private var addWorkspaceMenu: some View {
		Menu {
			Button("Add Project Folder…", action: onChooseProjectFolder)
			Button("Scan for Projects…", action: onChooseProjectFolder)
			Button("Link Agent Workspace…") { isLinkWorkspacePresented = true }
		} label: {
			Image(systemName: "plus")
				.frame(width: 22, height: 22)
		}
		.menuStyle(.borderlessButton)
		.accessibilityLabel("Add Workspace")
		.help("Add Workspace")
	}

	var body: some View {
		List(selection: $selectedFilter) {
			Section {
				SidebarRow(filter: .controlCenter, count: 0, selectedFilter: selectedFilter)
				if !showsOnlyControlCenter {
					SidebarRow(filter: .presets, count: 0, selectedFilter: selectedFilter)
					SidebarRow(filter: .backup, count: 0, selectedFilter: selectedFilter)
				}
			}

			if !showsOnlyControlCenter {
				Section("Library") {
					SidebarRow(filter: .discover, count: discoverableCount, selectedFilter: selectedFilter)
					SidebarRow(filter: .all, count: allCount, selectedFilter: selectedFilter)
					SidebarRow(filter: .starred, count: starredCount, selectedFilter: selectedFilter)
					if conflictCount > 0 {
						SidebarRow(filter: .conflicts, count: conflictCount, selectedFilter: selectedFilter)
					}
				}

				if !collections.isEmpty {
					Section("Presets") {
						ForEach(collections) { collection in
							let isSelected = selectedFilter == .collection(collection.id, name: collection.name)
							Label {
								HStack(spacing: 6) {
									Text(collection.name)
										.lineLimit(1)
									if collection.isMounted {
										Circle()
											.fill(ConsoleTheme.accent)
											.frame(width: 5.5, height: 5.5)
									}
								}
							} icon: {
								Image(systemName: collection.isMounted ? "folder.fill" : "folder")
									.foregroundStyle(isSelected ? ConsoleTheme.accent : Color.secondary)
							}
							.badge(collection.memberCount)
							.help(collection.isMounted
								  ? String(localized: "Mounted to at least one agent")
								  : String(localized: "Not mounted"))
							.tag(SidebarFilter.collection(collection.id, name: collection.name))
						}
					}
				}

				Section("Agents") {
					SidebarRow(filter: .allAgents, count: installedAgents.count, selectedFilter: selectedFilter)
					ForEach(installedAgents, id: \.id) { agent in
						SidebarRow(
							filter: .agent(agent.displayName),
							count: agentCount(for: agent.displayName),
							selectedFilter: selectedFilter,
							iconOverride: agent.icon
						)
					}
				}

				Section {
					if currentProjectURL != nil {
						SidebarRow(filter: .project, count: projectSkillCount, selectedFilter: selectedFilter)
						SidebarRow(filter: .agentDocs, count: agentDocCount, selectedFilter: selectedFilter)
					}
				} header: {
					HStack {
						Text("Project")
						Spacer()
						addWorkspaceMenu
					}
				}
			}
		}
		.listStyle(.sidebar)
		.navigationTitle("Skills")
			.sheet(isPresented: $isLinkWorkspacePresented) {
				LinkAgentWorkspacePlaceholder()
			}
	}
}

private struct LinkAgentWorkspacePlaceholder: View {
	@Environment(\.dismiss) private var dismiss
	@State private var selectedAgent: String?

	private var agentNames: [String] { AgentRegistry.installedAgents().map(\.displayName) }

	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			Text("Link an Agent Workspace").font(.title2.weight(.semibold))
			Text("Treat an agent’s global skills folder like a workspace and review its skills here.")
				.foregroundStyle(.secondary)
			Picker("Agent", selection: $selectedAgent) {
				Text("Choose…").tag(nil as String?)
				ForEach(agentNames, id: \.self) { Text($0).tag($0 as String?) }
			}
			Text("Workspace linking is not connected yet.")
				.font(.callout)
				.foregroundStyle(.secondary)
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
				Button("Link") {}
					.buttonStyle(.borderedProminent)
					.disabled(true)
			}
		}
		.padding(22)
		.frame(width: 460)
	}
}

struct SidebarCollection: Identifiable, Equatable {
	let id: UUID
	let name: String
	let memberCount: Int
	let isMounted: Bool
}

// MARK: - Row subview

private struct SidebarRow: View {
	let filter: SidebarFilter
	let count: Int
	let selectedFilter: SidebarFilter
	var titleOverride: String? = nil
	var showsIcon: Bool = true
	var iconOverride: String? = nil

	private var isSelected: Bool { selectedFilter == filter }

	var body: some View {
		Group {
			if showsIcon {
				Label {
					Text(titleOverride ?? filter.title)
				} icon: {
					Image(systemName: iconOverride ?? filter.icon)
						.foregroundStyle(isSelected ? ConsoleTheme.accent : Color.secondary)
				}
			} else {
				Text(titleOverride ?? filter.title)
			}
		}
		.badge(count)
		.tag(filter)
	}
}

#if DEBUG
#Preview {
	@Previewable @State var filter: SidebarFilter = .all
	SidebarView(
		selectedFilter: $filter,
		skills: Skill.mockSkills,
		discoverableCount: 3,
		projectSkillCount: 2,
		agentDocCount: 5,
		currentProjectURL: URL(fileURLWithPath: "/Users/user/my-project")
	)
	.frame(width: 220, height: 600)
}
#endif
