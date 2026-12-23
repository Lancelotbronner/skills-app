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
	var projectWorkspaces: [SidebarProject] = []
	var linkedAgents: [AgentDefinition] = []
	var onOpenProjectWorkspace: (SidebarProject) -> Void = { _ in }
	var onOpenLinkedAgent: (AgentDefinition) -> Void = { _ in }
	var onChooseProjectFolder: () -> Void = {}
	var onScanProjects: () -> Void = {}
	var onLinkAgentWorkspace: (AgentDefinition) -> Void = { _ in }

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
			Button("Scan for Projects…", action: onScanProjects)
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

				if !projectWorkspaces.isEmpty || !linkedAgents.isEmpty {
					Section("Project Workspaces") {
						ForEach(projectWorkspaces) { project in
							Button {
								onOpenProjectWorkspace(project)
							} label: {
								Label(project.name, systemImage: "folder.badge.link")
									.lineLimit(1)
							}
							.buttonStyle(.plain)
								.help(project.url.path)
							}
							ForEach(linkedAgents, id: \.id) { agent in
								Button {
									onOpenLinkedAgent(agent)
								} label: {
									Label(agent.displayName, systemImage: agent.icon)
										.lineLimit(1)
								}
								.buttonStyle(.plain)
								.help(AgentRegistry.resolvedSkillsDir(for: agent).path)
							}
					}
				}

				Section("Project") {
					if currentProjectURL != nil {
						SidebarRow(filter: .project, count: projectSkillCount, selectedFilter: selectedFilter)
						SidebarRow(filter: .agentDocs, count: agentDocCount, selectedFilter: selectedFilter)
					}
				}
				.sectionActions {
					addWorkspaceMenu
				}
			}
		}
		.listStyle(.sidebar)
		.navigationTitle("Skills")
			.sheet(isPresented: $isLinkWorkspacePresented) {
			LinkAgentWorkspacePlaceholder(agents: detectedAgents, onLink: onLinkAgentWorkspace)
			}
	}
}

private struct LinkAgentWorkspacePlaceholder: View {
	@Environment(\.dismiss) private var dismiss
	let agents: [AgentDefinition]
	let onLink: (AgentDefinition) -> Void
	@State private var selectedAgentID: String?

	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			Text("Link an Agent Workspace").font(.title2.weight(.semibold))
			Text("Treat an agent’s global skills folder like a workspace and review its skills here.")
				.foregroundStyle(.secondary)
			Picker("Agent", selection: $selectedAgentID) {
				Text("Choose…").tag(nil as String?)
				ForEach(agents, id: \.id) { agent in Text(agent.displayName).tag(agent.id as String?) }
			}
			Text("Linking opens this agent’s global skills page. Project-specific links stay managed through project bindings.")
				.font(.callout)
				.foregroundStyle(.secondary)
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
				Button("Link") {
					guard let agent = agents.first(where: { $0.id == selectedAgentID }) else { return }
					onLink(agent)
					dismiss()
				}
					.buttonStyle(.borderedProminent)
					.disabled(selectedAgentID == nil)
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

struct SidebarProject: Identifiable, Equatable {
	let id: UUID
	let name: String
	let url: URL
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
