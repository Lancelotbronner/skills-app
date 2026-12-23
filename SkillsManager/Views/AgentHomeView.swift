import SwiftUI
import AppKit

enum AgentHomeSupport {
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

	@State private var isAddSkillsPresented = false

	private var definition: AgentDefinition? {
		AgentRegistry.all.first { $0.displayName == agentName }
	}

	private var isDetected: Bool {
		AgentRegistry.installedAgents().contains { $0.displayName == agentName }
	}

	private var agentSkills: [Skill] {
		skills.filter { $0.compatibleAgents.contains(agentName) }
	}

	private var managedCount: Int {
		agentSkills.filter { $0.storeRoot != nil }.count
	}

	private var unmanagedCount: Int {
		agentSkills.count - managedCount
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
					Button(action: onShowConflicts) {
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
				Button {
					isAddSkillsPresented = true
				} label: {
					Label("Add Skills", systemImage: "plus")
				}
				.disabled(!isDetected)
				.help("Deploy library skills to this agent")
			}
		}
		.sheet(isPresented: $isAddSkillsPresented) {
			AddSkillsToAgentSheet(
				agentName: agentName,
				skills: skills.filter { $0.storeRoot != nil },
				installedIDs: Set(agentSkills.map(\.persistenceID)),
				onInstall: onInstall
			)
		}
	}

	private var skillsDirectory: URL? {
		definition.map { AgentRegistry.resolvedSkillsDir(for: $0) }
	}

	private var toolbarSubtitle: String {
		let status = isDetected ? String(localized: "Installed") : String(localized: "Not Detected")
		guard let skillsDirectory else { return status }
		return "\(status) · \(abbreviate(skillsDirectory.path))"
	}

	private func abbreviate(_ path: String) -> String {
		(path as NSString).abbreviatingWithTildeInPath
	}
}

private struct AddSkillsToAgentSheet: View {
	@Environment(\.dismiss) private var dismiss
	let agentName: String
	let skills: [Skill]
	let installedIDs: Set<String>
	let onInstall: (Skill) async -> Void

	@State private var searchText = ""
	@State private var selectedIDs = Set<String>()
	@State private var isInstalling = false

	private var availableSkills: [Skill] {
		skills.filter { skill in
			!installedIDs.contains(skill.persistenceID)
			&& (searchText.isEmpty
				|| skill.displayName.localizedCaseInsensitiveContains(searchText)
				|| skill.description.localizedCaseInsensitiveContains(searchText))
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			Text("Add skills to \(agentName)")
				.font(.title2.weight(.semibold))
			TextField("Filter", text: $searchText)
				.textFieldStyle(.roundedBorder)
			List(availableSkills, selection: $selectedIDs) { skill in
				VStack(alignment: .leading, spacing: 3) {
					HStack {
						Text(skill.displayName).fontWeight(.medium)
						Spacer()
						Text("Library")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					if !skill.description.isEmpty {
						Text(skill.description)
							.font(.caption)
							.foregroundStyle(.secondary)
							.lineLimit(2)
					}
				}
				.tag(skill.persistenceID)
			}
			.listStyle(.inset)
			.frame(minHeight: 240)
			HStack {
				Button("Select All") { selectedIDs = Set(availableSkills.map(\.persistenceID)) }
				Spacer()
				Text("\(selectedIDs.count) selected").foregroundStyle(.secondary)
			}
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
				Button("Deploy \(selectedIDs.count)") {
					let selected = skills.filter { selectedIDs.contains($0.persistenceID) }
					isInstalling = true
					Task {
						for skill in selected {
							await onInstall(skill)
						}
						isInstalling = false
						dismiss()
					}
				}
				.buttonStyle(.borderedProminent)
				.disabled(selectedIDs.isEmpty || isInstalling)
			}
		}
		.padding(20)
		.frame(width: 520, height: 480)
	}
}

#Preview("Agent Home") {
	@Previewable @State var selectedSkill: Skill? = nil
	let previewSkills = Skill.mockSkills.map { skill in
		var skill = skill
		skill.compatibleAgents = ["Codex"]
		skill.storeRoot = .library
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
