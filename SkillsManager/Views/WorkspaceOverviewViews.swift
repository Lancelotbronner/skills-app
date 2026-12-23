import SwiftUI

struct AllAgentsView: View {
    let skills: [Skill]
    let agents: [AgentDefinition]
    let onSelect: (String) -> Void

    var body: some View {
        List {
            ForEach(agents, id: \.id) { agent in
                Button {
                    onSelect(agent.displayName)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "cpu")
                            .font(.title2)
                            .frame(width: 42, height: 42)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(agent.displayName).font(.headline)
                            Text("Coding agent").font(.caption).foregroundStyle(.secondary)
                            Text(agent.globalSkillsDir.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        Spacer()
                        Text("\(skills.filter { $0.compatibleAgents.contains(agent.displayName) }.count) library skills")
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, 4)
            }
        }
        .listStyle(.inset)
        .navigationTitle("All Agents")
        .overlay {
            if agents.isEmpty {
                ContentUnavailableView("No Agents Found", systemImage: "cpu", description: Text("Install a supported coding agent to see it here."))
            }
        }
    }
}

struct PresetsView: View {
    @State private var isCreatePresented = false

    var body: some View {
        ContentUnavailableView {
            Label("Presets", systemImage: "square.stack.3d.up")
        } description: {
            Text("Presets will bundle skills and agent deployment choices so you can switch workflows together.")
        } actions: {
            Button("New Preset…") { isCreatePresented = true }
                .help("Preset storage and deployment are not connected yet.")
        }
        .navigationTitle("Presets")
        .sheet(isPresented: $isCreatePresented) {
            PresetSetupPlaceholder()
        }
    }
}

private struct PresetSetupPlaceholder: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Preset").font(.title2.weight(.semibold))
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
            Text("Saving and applying presets are not connected yet.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Create") {}
                    .buttonStyle(.borderedProminent)
                    .disabled(true)
            }
        }
        .padding(22)
        .frame(width: 420)
    }
}

struct BackupView: View {
    @State private var snapshotMessage = ""
    @State private var remoteAddress = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Your skill library can be backed up to a local Git repository and a private remote.")
                    .foregroundStyle(.secondary)
                GroupBox("Local Snapshots") {
                    VStack(alignment: .leading, spacing: 12) {
                        LabeledContent("Branch", value: "—")
                        LabeledContent("Uncommitted", value: "—")
                        LabeledContent("Last snapshot", value: "—")
                        TextField("Message (optional)", text: $snapshotMessage)
                            .textFieldStyle(.roundedBorder)
                        Toggle("Automatically commit after changes", isOn: .constant(false))
                        HStack {
                            Button("Sync with Disk") {}
                                .disabled(true)
                            Spacer()
                            Button("Save Snapshot") {}
                                .buttonStyle(.borderedProminent)
                                .disabled(true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("Remote") {
                    HStack {
                        TextField("git@github.com:you/skills-backup.git", text: $remoteAddress)
                            .textFieldStyle(.roundedBorder)
                        Button("Set Remote") {}
                            .disabled(true)
                    }
                }
                GroupBox("History") {
                    ContentUnavailableView("No Snapshot History", systemImage: "clock.arrow.circlepath", description: Text("Git snapshot storage is not connected yet."))
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(22)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Backup")
    }
}

#Preview("All Agents") {
	AllAgentsView(skills: Skill.mockSkills, agents: AgentRegistry.installedAgents()) { _ in }
	.frame(width: 900, height: 650)
}

#Preview("Presets") {
	PresetsView()
	.frame(width: 900, height: 650)
}

#Preview("New Preset") {
	PresetSetupPlaceholder()
}

#Preview("Backup") {
	BackupView()
	.frame(width: 900, height: 720)
}
