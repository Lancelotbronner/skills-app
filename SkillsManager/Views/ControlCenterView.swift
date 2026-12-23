import SwiftUI

// MARK: - Dashboard

struct ControlCenterView: View {
	let collections: [CollectionRecord]
	let skills: [Skill]
	let detectedAgents: [AgentDefinition]
	let statusFor: (CollectionRecord, String) -> MountStatus
	var projectBindingSummaryFor: (CollectionRecord) -> CollectionProjectBindingSummary = {
		_ in .empty
	}
	var onOpenPresets: () -> Void = {}

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var summaryText: String {
		var skillMounts = 0
		var agents = Set<String>()
		for collection in collections {
			for agentID in collection.mountedAgentIDs where statusFor(collection, agentID) == .mounted {
				skillMounts += CollectionSupport.resolveMemberIDs(collection.memberSkillIDs, skills: skills).members.count
				agents.insert(agentID)
			}
		}
		return String.localizedStringWithFormat(
			String(localized: "Presets: %lld · Mounted skills: %lld · Mounted agents: %lld"),
			Int64(collections.count),
			Int64(skillMounts),
			Int64(agents.count)
		)
	}

	private var activePreset: CollectionRecord? {
		collections.first { !$0.mountedAgentIDs.isEmpty }
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 16) {
				Text("Dashboard").font(.title2).fontWeight(.semibold)
				Text(summaryText)
					.font(.caption)
					.monospacedDigit()
					.foregroundStyle(.secondary)
					.contentTransition(.numericText())
					.animation(reduceMotion ? nil : .snappy(duration: 0.24), value: summaryText)

				LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
					DashboardStatCard(title: "Skills", value: "\(skills.count)", symbol: "books.vertical", color: .indigo)
					DashboardStatCard(title: "Enabled", value: "\(skills.filter { $0.installState == .installed }.count)", symbol: "checkmark.shield", color: .green)
					DashboardStatCard(title: "Active agents", value: "\(activeAgentCount)", symbol: "cpu", color: .purple)
					DashboardStatCard(title: "Updates available", value: "—", symbol: "arrow.down.circle", color: .orange)
					DashboardStatCard(title: "Presets", value: "\(collections.count)", symbol: "square.stack.3d.up", color: .pink)
					DashboardStatCard(title: "Projects", value: "\(projectCount)", symbol: "folder", color: .teal)
					DashboardStatCard(title: "Needs repair", value: "\(repairCount)", symbol: "exclamationmark.triangle", color: .secondary)
					DashboardStatCard(title: "Library size", value: "—", symbol: "internaldrive", color: .gray)
				}

				LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 12) {
					DashboardPanel(title: "Updates", symbol: "arrow.down.circle") {
						Text("Update checks aren’t available yet.")
							.foregroundStyle(.secondary)
					}
					DashboardPanel(title: "Agents", symbol: "cpu") {
						if detectedAgents.isEmpty {
							Text("No agents detected").foregroundStyle(.secondary)
						} else {
							ForEach(detectedAgents, id: \.id) { agent in
								Label(agent.displayName, systemImage: "checkmark.circle")
							}
						}
					}
					DashboardPanel(title: "Active Preset", symbol: "square.stack.3d.up") {
						if let activePreset {
							Text(activePreset.name).fontWeight(.medium)
							Text("\(activePreset.memberSkillIDs.count) skills · \(activePreset.mountedAgentIDs.count) agents")
								.font(.caption)
								.foregroundStyle(.secondary)
						} else {
							Text("No preset is active.")
								.foregroundStyle(.secondary)
						}
						Button("Manage Presets", action: onOpenPresets)
							.buttonStyle(.bordered)
					}
					DashboardPanel(title: "Recent Activity", symbol: "clock") {
						Text("No recent activity is recorded yet.")
							.foregroundStyle(.secondary)
					}
				}
			}
			.padding(22)
		}
		.navigationTitle("Dashboard")
	}

	private var activeAgentCount: Int {
		Set(collections.flatMap { collection in
			collection.mountedAgentIDs.filter { statusFor(collection, $0) == .mounted }
		}).count
	}

	private var projectCount: Int {
		collections.reduce(0) { $0 + projectBindingSummaryFor($1).projectCount }
	}

	private var repairCount: Int {
		collections.reduce(0) { $0 + projectBindingSummaryFor($1).needsAttentionProjectCount }
	}
}

private struct DashboardStatCard: View {
	let title: String
	let value: String
	let symbol: String
	let color: Color

	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: symbol)
				.font(.title3)
				.foregroundStyle(color)
				.frame(width: 40, height: 40)
				.background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
			VStack(alignment: .leading, spacing: 2) {
				Text(value)
					.font(.title2.weight(.semibold))
					.monospacedDigit()
				Text(title)
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
		.padding(12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
	}
}

private struct DashboardPanel<Content: View>: View {
	let title: String
	let symbol: String
	let content: Content

	init(title: String, symbol: String, @ViewBuilder content: () -> Content) {
		self.title = title
		self.symbol = symbol
		self.content = content()
	}

	var body: some View {
		GroupBox {
			VStack(alignment: .leading, spacing: 8) { content }
				.frame(maxWidth: .infinity, alignment: .leading)
		} label: {
			Label(title, systemImage: symbol)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}

#Preview("Dashboard") {
	@Previewable @State var selectedFilter: SidebarFilter = .controlCenter
	let skills = Skill.mockSkills
	NavigationSplitView {
		SidebarView(selectedFilter: $selectedFilter, skills: skills, detectedAgents: AgentRegistry.installedAgents())
	} detail: {
	ControlCenterView(
		collections: [
			CollectionRecord(name: "Web", memberSkillIDs: Array(Skill.mockSkills.prefix(3).map(\.persistenceID)), mountedAgentIDs: ["codex"]),
			CollectionRecord(name: "SwiftUI", memberSkillIDs: [Skill.mockSkills[2].persistenceID], mountedAgentIDs: [])
		],
		skills: Skill.mockSkills,
		detectedAgents: AgentRegistry.installedAgents(),
		statusFor: { _, _ in .mounted },
	)
	}
	.frame(width: 1450, height: 900)
}
