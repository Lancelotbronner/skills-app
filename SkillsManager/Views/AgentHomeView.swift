import SwiftUI
import AppKit

// MARK: - Agent home (information architecture revision 1)
// Agents in the sidebar are destinations instead of filters: each agent has a home showing its detection state,
// skills directory, and skills list and conflicts. The Skills section reuses SkillListView
// for search, starring, context menus, and batch actions.

/// Pure logic for AgentHomeView, extracted for unit testing.
enum AgentHomeSupport {
	/// Conflicts involving an agent, where divergent copies exist in its directory.
	static func conflicts(involving agentName: String, from conflicts: [SkillConflict]) -> [SkillConflict] {
		conflicts.filter { conflict in
			conflict.instances.contains { $0.agents.contains(agentName) }
		}
	}
}

struct AgentHomeView: View {
	let agentName: String
	let skills: [Skill]
	let conflicts: [SkillConflict]
	@Binding var selectedSkill: Skill?
	let onInstall: (Skill) async -> Void
	let onUninstall: (Skill) async -> Void
	var onMoveToTrash: (Skill) async -> Void = { _ in }
	let onToggleStar: (Skill) -> Void
	let onShowConflicts: () -> Void

	private var definition: AgentDefinition? {
		AgentRegistry.all.first { $0.displayName == agentName }
	}

	private var isDetected: Bool {
		AgentRegistry.installedAgents().contains { $0.displayName == agentName }
	}

	private var agentConflicts: [SkillConflict] {
		AgentHomeSupport.conflicts(involving: agentName, from: conflicts)
	}

	var body: some View {
		SkillListView(
				skills: skills,
				filter: .agent(agentName),
				selectedSkill: $selectedSkill,
				onInstall: onInstall,
				onUninstall: onUninstall,
				onMoveToTrash: onMoveToTrash,
				onToggleStar: onToggleStar
			)
		.navigationTitle(agentName)
		.navigationSubtitle(Text(toolbarSubtitle))
		.toolbar {
			ToolbarItemGroup(placement: .primaryAction) {
				if !agentConflicts.isEmpty {
					Button {
						onShowConflicts()
						} label: {
						Label("\(agentConflicts.count) Conflicts", systemImage: "exclamationmark.triangle")
					}
					.help("View skill conflicts")
				}
				if let directory = skillsDirectory {
					Button {
						NSWorkspace.shared.activateFileViewerSelecting([directory])
					} label: {
						Label("Show Skills Folder", systemImage: "folder")
					}
					.help("Show skills directory in Finder")

					Button {
						NSPasteboard.general.clearContents()
						NSPasteboard.general.setString(directory.path, forType: .string)
					} label: {
						Label("Copy Skills Path", systemImage: "doc.on.doc")
					}
					.help("Copy skills directory path")
				}
			}
		}
	}

	private var skillsDirectory: URL? {
		definition.map { AgentRegistry.resolvedSkillsDir(for: $0) }
	}

	private var toolbarSubtitle: String {
		let status = isDetected ? String(localized: "Detected") : String(localized: "Not Detected")
		guard let skillsDirectory else { return status }
		return "\(status) · \(abbreviate(skillsDirectory.path))"
	}

	private func abbreviate(_ path: String) -> String {
		(path as NSString).abbreviatingWithTildeInPath
	}
}

#Preview("Agent Home") {
	@Previewable @State var selectedSkill: Skill? = nil
	let previewSkills = Skill.mockSkills.map { skill in
		var skill = skill
		skill.compatibleAgents = ["Codex"]
		return skill
	}
	AgentHomeView(
		agentName: "Codex",
		skills: previewSkills,
		conflicts: [],
		selectedSkill: $selectedSkill,
		onInstall: { _ in },
		onUninstall: { _ in },
		onToggleStar: { _ in },
		onShowConflicts: {}
	)
	.frame(width: 1100, height: 760)
}
