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
	let presets: [CollectionRecord]
	let skills: [Skill]
	let agents: [AgentDefinition]
	let onCreate: (String) -> Void
	let onDuplicate: (CollectionRecord) -> Void
	let onRename: (CollectionRecord, String) -> Void
	let onDelete: (CollectionRecord) -> Void
	let onAddSkills: (CollectionRecord, [String]) -> Void
	let onRemoveSkill: (CollectionRecord, String) -> Void
	let onToggleAgent: (CollectionRecord, String, Bool) -> Void
	let onApply: (CollectionRecord, Bool) -> Void
	let onDeactivate: (CollectionRecord) -> Void

	@State private var selectedPresetID: UUID?
	@State private var isCreatePresented = false
	@State private var isAddSkillsPresented = false
	@State private var isRenamePresented = false
	@State private var renameText = ""

	private var selectedPreset: CollectionRecord? {
		presets.first { $0.id == selectedPresetID } ?? presets.first
	}

	private var selectedSkills: [Skill] {
		guard let selectedPreset else { return [] }
		return CollectionSupport.resolveMemberIDs(selectedPreset.memberSkillIDs, skills: skills).members
	}

	var body: some View {
		HStack(spacing: 0) {
			List(selection: $selectedPresetID) {
				ForEach(presets, id: \.id) { preset in
					VStack(alignment: .leading, spacing: 3) {
						Label(preset.name, systemImage: "square.stack.3d.up")
						Text("\(preset.memberSkillIDs.count) skills · \(preset.mountedAgentIDs.count)/\(agents.count) agents")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					.tag(preset.id)
				}
			}
			.listStyle(.sidebar)
			.frame(minWidth: 210, idealWidth: 245, maxWidth: 300)

			Divider()

			Group {
				if let selectedPreset {
					presetDetail(selectedPreset)
				} else {
					ContentUnavailableView("No Presets", systemImage: "square.stack.3d.up", description: Text("Create a preset to bundle skills and choose the agents that should load them."))
				}
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.navigationTitle("Presets")
		.toolbar {
			ToolbarItem(placement: .primaryAction) {
				Button("New Preset", systemImage: "plus") { isCreatePresented = true }
			}
			if selectedPreset != nil {
				ToolbarItem {
					Button("Add Skills", systemImage: "plus.square.on.square") { isAddSkillsPresented = true }
				}
				ToolbarItem {
					Menu {
						Button("Rename…") {
							guard let selectedPreset else { return }
							renameText = selectedPreset.name
							isRenamePresented = true
						}
						Button("Duplicate") {
							if let selectedPreset { onDuplicate(selectedPreset) }
						}
						Divider()
						Button("Delete…", role: .destructive) {
							if let selectedPreset { onDelete(selectedPreset) }
						}
					} label: {
						Label("Preset Actions", systemImage: "ellipsis")
					}
				}
			}
		}
		.sheet(isPresented: $isCreatePresented) {
			PresetNameSheet(title: "New Preset", actionTitle: "Create", initialName: "", onSave: onCreate)
		}
		.sheet(isPresented: $isRenamePresented) {
			if let selectedPreset {
				PresetNameSheet(title: "Rename Preset", actionTitle: "Save", initialName: renameText) {
					onRename(selectedPreset, $0)
				}
			}
		}
		.sheet(isPresented: $isAddSkillsPresented) {
			if let selectedPreset {
				PresetSkillPicker(preset: selectedPreset, skills: skills) {
					onAddSkills(selectedPreset, $0)
				}
			}
		}
		.onChange(of: presets.map(\.id)) { _, ids in
			if let selectedPresetID, ids.contains(selectedPresetID) { return }
			selectedPresetID = ids.first
		}
		.onAppear {
			if selectedPresetID == nil { selectedPresetID = presets.first?.id }
		}
	}

	@ViewBuilder
	private func presetDetail(_ preset: CollectionRecord) -> some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				HStack(spacing: 12) {
					Image(systemName: "square.stack.3d.up.fill")
						.font(.largeTitle)
						.foregroundStyle(.tint)
						.frame(width: 56, height: 56)
						.background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
					VStack(alignment: .leading, spacing: 4) {
						Text(preset.name).font(.title2.weight(.semibold))
						Text("\(preset.mountedAgentIDs.count) of \(agents.count) agent deployments are active.")
							.foregroundStyle(.secondary)
					}
					Spacer()
					Button("Apply") { onApply(preset, false) }
						.buttonStyle(.borderedProminent)
					Button("Apply Exclusively") { onApply(preset, true) }
					Button("Deactivate", role: .destructive) { onDeactivate(preset) }
						.disabled(preset.mountedAgentIDs.isEmpty)
				}

				GroupBox {
					VStack(alignment: .leading, spacing: 12) {
						Text("Each checked agent loads this preset’s skills. Changes apply through the existing mount safety checks.")
							.font(.callout)
							.foregroundStyle(.secondary)
						ForEach(agents, id: \.id) { agent in
							Toggle(isOn: Binding(
								get: { preset.mountedAgentIDs.contains(agent.id) },
								set: { onToggleAgent(preset, agent.id, $0) }
							)) {
								Label(agent.displayName, systemImage: agent.icon)
							}
						}
					}
					.frame(maxWidth: .infinity, alignment: .leading)
				} label: {
					Label("Agents", systemImage: "cpu")
				}

				GroupBox {
					if selectedSkills.isEmpty {
						ContentUnavailableView("No Skills in This Preset", systemImage: "tray", description: Text("Add library skills to build this preset."))
					} else {
						ForEach(selectedSkills, id: \.persistenceID) { skill in
							HStack {
								VStack(alignment: .leading, spacing: 2) {
									Text(skill.displayName).fontWeight(.medium)
									Text(skill.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
								}
								Spacer()
								Button("Remove", systemImage: "minus.circle") {
									onRemoveSkill(preset, skill.persistenceID)
								}
								.labelStyle(.iconOnly)
								.buttonStyle(.borderless)
								.help("Remove Skill from Preset")
							}
							.padding(.vertical, 4)
							if skill.persistenceID != selectedSkills.last?.persistenceID { Divider() }
						}
					}
				} label: {
					Label("Skills · \(selectedSkills.count)", systemImage: "list.bullet")
				}
			}
			.padding(24)
			.frame(maxWidth: 940, alignment: .leading)
			.frame(maxWidth: .infinity, alignment: .topLeading)
		}
	}
}

private struct PresetNameSheet: View {
	let title: String
	let actionTitle: String
	let initialName: String
	let onSave: (String) -> Void
	@Environment(\.dismiss) private var dismiss
	@State private var name: String

	init(title: String, actionTitle: String, initialName: String, onSave: @escaping (String) -> Void) {
		self.title = title
		self.actionTitle = actionTitle
		self.initialName = initialName
		self.onSave = onSave
		_name = State(initialValue: initialName)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			Text(title).font(.title2.weight(.semibold))
			TextField("Name", text: $name).textFieldStyle(.roundedBorder)
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
				Button(actionTitle) {
					onSave(name.trimmingCharacters(in: .whitespacesAndNewlines))
					dismiss()
				}
				.buttonStyle(.borderedProminent)
				.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
			}
		}
		.padding(22)
		.frame(width: 440)
	}
}

private struct PresetSkillPicker: View {
	let preset: CollectionRecord
	let skills: [Skill]
	let onAdd: ([String]) -> Void
	@Environment(\.dismiss) private var dismiss
	@State private var selectedIDs: Set<String>
	@State private var filter = ""

	init(preset: CollectionRecord, skills: [Skill], onAdd: @escaping ([String]) -> Void) {
		self.preset = preset
		self.skills = skills
		self.onAdd = onAdd
		_selectedIDs = State(initialValue: [])
	}

	private var availableSkills: [Skill] {
		let existing = Set(preset.memberSkillIDs)
		return skills.filter { $0.storeRoot == .library && !existing.contains($0.persistenceID) && $0.displayName.localizedCaseInsensitiveContains(filter) }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text("Add Skills to \(preset.name)").font(.title2.weight(.semibold))
			TextField("Filter", text: $filter).textFieldStyle(.roundedBorder)
			List(availableSkills, id: \.persistenceID) { skill in
				HStack {
					Toggle(isOn: Binding(
						get: { selectedIDs.contains(skill.persistenceID) },
						set: { isSelected in
							if isSelected { selectedIDs.insert(skill.persistenceID) }
							else { selectedIDs.remove(skill.persistenceID) }
						}
					)) { EmptyView() }
						.labelsHidden()
					Text(skill.displayName)
					Spacer()
					Text(skill.storeRoot?.displayName ?? "Imported").font(.caption).foregroundStyle(.secondary)
				}
			}
			.listStyle(.inset)
			HStack {
				Button("Select All") { selectedIDs = Set(availableSkills.map(\.persistenceID)) }
				Button("Clear") { selectedIDs.removeAll() }
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
				Button("Add \(selectedIDs.count)") {
					onAdd(Array(selectedIDs))
					dismiss()
				}
				.buttonStyle(.borderedProminent)
				.disabled(selectedIDs.isEmpty)
			}
		}
		.padding(20)
		.frame(width: 620, height: 540)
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
	PresetsView(
		presets: [CollectionRecord(name: "Web", memberSkillIDs: Skill.mockSkills.prefix(3).map(\.persistenceID), mountedAgentIDs: ["codex"])],
		skills: Skill.mockSkills,
		agents: AgentRegistry.installedAgents(),
		onCreate: { _ in },
		onDuplicate: { _ in },
		onRename: { _, _ in },
		onDelete: { _ in },
		onAddSkills: { _, _ in },
		onRemoveSkill: { _, _ in },
		onToggleAgent: { _, _, _ in },
		onApply: { _, _ in },
		onDeactivate: { _ in }
	)
	.frame(width: 900, height: 650)
}

#Preview("Backup") {
	BackupView()
	.frame(width: 900, height: 720)
}
