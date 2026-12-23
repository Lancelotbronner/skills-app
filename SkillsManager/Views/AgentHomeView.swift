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
		VStack(spacing: 0) {
			VStack(alignment: .leading, spacing: 10) {
				headerCard
				if !agentConflicts.isEmpty {
					conflictsCard
				}
			}
			.padding(12)

			Divider()

			SkillListView(
				skills: skills,
				filter: .agent(agentName),
				selectedSkill: $selectedSkill,
				onInstall: onInstall,
				onUninstall: onUninstall,
				onMoveToTrash: onMoveToTrash,
				onToggleStar: onToggleStar
			)
		}
		.navigationTitle(agentName)
	}

	// MARK: Header card

	private var headerCard: some View {
		HStack(spacing: 10) {
			Image(systemName: definition?.icon ?? "cpu")
				.font(.title2)
				.foregroundStyle(.secondary)
			VStack(alignment: .leading, spacing: 2) {
				Text(agentName)
					.font(.headline)
				if let dir = definition.map({ AgentRegistry.resolvedSkillsDir(for: $0) }) {
					Text(abbreviate(dir.path))
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
						.textSelection(.enabled)
				}
			}
			Spacer()
			SkillMetaBadge(
				text: isDetected ? String(localized: "Detected") : String(localized: "Not Detected"),
				tint: isDetected ? .green : .secondary
			)
			if let dir = definition.map({ AgentRegistry.resolvedSkillsDir(for: $0) }) {
				Button {
					NSWorkspace.shared.activateFileViewerSelecting([dir])
				} label: {
					Image(systemName: "folder")
				}
				.buttonStyle(.bordered)
				.controlSize(.small)
				.help("Show skills directory in Finder")
				Button {
					NSPasteboard.general.clearContents()
					NSPasteboard.general.setString(dir.path, forType: .string)
				} label: {
					Image(systemName: "doc.on.doc")
				}
				.buttonStyle(.bordered)
				.controlSize(.small)
				.help("Copy skills directory path")
			}
		}
		.paperCard()
	}

	// MARK: Conflict card

	private var conflictsCard: some View {
		HStack(spacing: 10) {
			Image(systemName: "exclamationmark.triangle.fill")
				.foregroundStyle(.orange)
			VStack(alignment: .leading, spacing: 2) {
				Text("\(agentConflicts.count) skill conflicts")
					.font(.callout)
					.fontWeight(.medium)
				Text(agentConflicts.map(\.name).joined(separator: ", "))
					.font(.caption)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
			Spacer()
			Button("View", action: onShowConflicts)
				.buttonStyle(.bordered)
				.controlSize(.small)
		}
		.paperCard()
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
