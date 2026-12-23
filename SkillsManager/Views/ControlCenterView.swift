import SwiftUI

// MARK: - Dashboard and collection management
// The landing page shows collections and their current mount state; the full library stays in the sidebar. Cards show only
// agents with a load intent (a collection can target dozens of agents, so showing all 45
// would be impractical). Add other agents from the “+ Mount to” menu.

struct ControlCenterView: View {
	let collections: [CollectionRecord]
	let skills: [Skill]
	let detectedAgents: [AgentDefinition]
	let statusFor: (CollectionRecord, String) -> MountStatus
	var mountReportFor: (CollectionRecord, String) -> MountReport? = { _, _ in nil }
	var isNativeRouteFor: (CollectionRecord, String) -> Bool = { _, _ in false }
	var projectBindingSummaryFor: (CollectionRecord) -> CollectionProjectBindingSummary = {
		_ in .empty
	}
	let onOpen: (CollectionRecord) -> Void
	var onOpenPresets: () -> Void = {}
	let onCreate: (String) -> Void
	let onToggleAgent: (CollectionRecord, String, Bool) -> Void
	let onReapply: (CollectionRecord, String) -> Void
	let onRename: (CollectionRecord, String) -> Void
	let onDelete: (CollectionRecord, _ unmountFirst: Bool) -> Void

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var isNamingPresented = false
	@State private var newName = ""
	@State private var isCreateCardHovered = false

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
			String(localized: "Collections: %lld · Mounted skills: %lld · Mounted agents: %lld"),
			Int64(collections.count),
			Int64(skillMounts),
			Int64(agents.count)
		)
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 16) {
				HStack {
					Text("Dashboard").font(.title2).fontWeight(.semibold)
					Spacer()
					Button("＋ Create Collection") { isNamingPresented = true }
						.buttonStyle(.borderedProminent)
						.tint(ConsoleTheme.accent)
				}
				Text(summaryText)
					.font(.caption)
					.monospacedDigit()
					.foregroundStyle(.secondary)
					.contentTransition(.numericText())
					.animation(reduceMotion ? nil : .snappy(duration: 0.24), value: summaryText)

				LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
					DashboardStatCard(title: "Skills", value: "\(skills.count)", symbol: "books.vertical")
					DashboardStatCard(title: "Enabled", value: "\(skills.filter { $0.installState == .installed }.count)", symbol: "checkmark.shield")
					DashboardStatCard(title: "Active agents", value: "\(activeAgentCount)", symbol: "cpu")
					DashboardStatCard(title: "Updates available", value: "—", symbol: "arrow.down.circle")
					DashboardStatCard(title: "Collections", value: "\(collections.count)", symbol: "square.stack.3d.up")
					DashboardStatCard(title: "Project bindings", value: "\(projectCount)", symbol: "folder")
					DashboardStatCard(title: "Needs repair", value: "\(repairCount)", symbol: "exclamationmark.triangle")
					DashboardStatCard(title: "Library size", value: "—", symbol: "internaldrive")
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
						Text("Preset management is not connected yet.")
							.foregroundStyle(.secondary)
						Button("Create a Preset", action: onOpenPresets)
							.buttonStyle(.bordered)
					}
					DashboardPanel(title: "Recent Activity", symbol: "clock") {
						Text("No recent activity is recorded yet.")
							.foregroundStyle(.secondary)
					}
				}

				Text("Collections").font(.title3).fontWeight(.semibold)

				LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: ConsoleTheme.gridSpacing)], spacing: ConsoleTheme.gridSpacing) {
					ForEach(collections, id: \.id) { collection in
						CollectionCard(
							collection: collection,
							resolvedMemberCount: CollectionSupport.resolveMemberIDs(collection.memberSkillIDs, skills: skills).members.count,
							missingCount: CollectionSupport.resolveMemberIDs(collection.memberSkillIDs, skills: skills).missingIDs.count,
							projectBindingSummary: projectBindingSummaryFor(collection),
							detectedAgents: detectedAgents,
							statusFor: { statusFor(collection, $0) },
							reportFor: { mountReportFor(collection, $0) },
							isNativeRouteFor: { isNativeRouteFor(collection, $0) },
							onOpen: { onOpen(collection) },
							onToggleAgent: { onToggleAgent(collection, $0, $1) },
							onReapply: { onReapply(collection, $0) },
							onRename: { onRename(collection, $0) },
							onDelete: { onDelete(collection, $0) }
						)
					}
					// Finish with the dashed “New Collection” card (design §5.2).
					Button { isNamingPresented = true } label: {
						VStack(spacing: 8) {
							Image(systemName: "plus").font(.title2)
							Text("Create Collection").font(.callout)
						}
						.foregroundStyle(isCreateCardHovered ? ConsoleTheme.accent : Color.secondary)
						.frame(maxWidth: .infinity, maxHeight: .infinity)
						.frame(minHeight: 170)
						.background(
							RoundedRectangle(cornerRadius: ConsoleTheme.cardRadius, style: .continuous)
								.fill(isCreateCardHovered ? ConsoleTheme.cardBackground.opacity(0.6) : .clear)
						)
						.overlay(
							RoundedRectangle(cornerRadius: ConsoleTheme.cardRadius, style: .continuous)
								.stroke(style: StrokeStyle(lineWidth: 1, dash: [6]))
								.foregroundStyle(isCreateCardHovered ? ConsoleTheme.cardHoverBorder : Color.secondary.opacity(0.32))
						)
					}
					.buttonStyle(.plain)
					.onHover { hovering in
						if reduceMotion {
							isCreateCardHovered = hovering
						} else {
							withAnimation(.easeOut(duration: 0.16)) { isCreateCardHovered = hovering }
						}
					}
				}
			}
			.padding(22)
		}
		.paperCanvas()
		.navigationTitle("Dashboard")
		.alert("Create Collection", isPresented: $isNamingPresented) {
			TextField("Collection Name", text: $newName)
			Button("Create") {
				onCreate(newName)
				newName = ""
			}
			Button("Cancel", role: .cancel) { newName = "" }
		}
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

	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: symbol)
				.font(.title3)
				.frame(width: 40, height: 40)
				.background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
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
		onOpen: { _ in },
		onCreate: { _ in },
		onToggleAgent: { _, _, _ in },
		onReapply: { _, _ in },
		onRename: { _, _ in },
		onDelete: { _, _ in }
	)
	}
	.frame(width: 1450, height: 900)
}

// MARK: - Collection card

private struct CollectionCard: View {
	let collection: CollectionRecord
	let resolvedMemberCount: Int
	let missingCount: Int
	let projectBindingSummary: CollectionProjectBindingSummary
	let detectedAgents: [AgentDefinition]
	let statusFor: (String) -> MountStatus
	var reportFor: (String) -> MountReport? = { _ in nil }
	var isNativeRouteFor: (String) -> Bool = { _ in false }
	let onOpen: () -> Void
	let onToggleAgent: (String, Bool) -> Void
	let onReapply: (String) -> Void
	let onRename: (String) -> Void
	let onDelete: (_ unmountFirst: Bool) -> Void

	@State private var isRenamePresented = false
	@State private var renameText = ""

	private var unmountedAgents: [AgentDefinition] {
		detectedAgents.filter { !collection.mountedAgentIDs.contains($0.id) }
	}

	private var mountedAgentNames: [String] {
		collection.mountedAgentIDs.map { id in
			detectedAgents.first { $0.id == id }?.displayName ?? id
		}
	}

	private var statusText: (text: String, isWarning: Bool) {
		guard !collection.mountedAgentIDs.isEmpty else { return (String(localized: "Not Mounted"), false) }
		guard resolvedMemberCount > 0 else {
			return (String(localized: "No Mountable Skills: mount intent cannot be applied"), true)
		}
		let notMounted = collection.mountedAgentIDs.filter { statusFor($0) != .mounted }
		if notMounted.isEmpty {
			let names = collection.mountedAgentIDs.compactMap { id in
				detectedAgents.first { $0.id == id }?.displayName
			}
			return (String.localizedStringWithFormat(
				String(localized: "Agent mounts match disk: %@"),
				names.joined(separator: ", ")
			), false)
		}
		let names = notMounted.compactMap { id in detectedAgents.first { $0.id == id }?.displayName }
		return (String.localizedStringWithFormat(String(localized: "%@: Differs from Disk"), names.joined(separator: ", ")), true)
	}

	private var memberSummary: String {
		let members = String.localizedStringWithFormat(String(localized: "%lld skills"), Int64(collection.memberSkillIDs.count))
		guard missingCount > 0 else { return members }
		let missing = String.localizedStringWithFormat(String(localized: "%lld missing"), Int64(missingCount))
		return "\(members) · \(missing)"
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			HStack(spacing: 10) {
				Image(systemName: "folder.fill")
					.font(.title3)
					.foregroundStyle(.secondary)
				Button(collection.name, action: onOpen)
					.buttonStyle(.plain)
					.font(.headline)
					.accessibilityLabel(collection.name)
					.accessibilityIdentifier("collection.\(collection.id.uuidString).open")
				Spacer()
				Menu {
					Button("Rename…") {
						renameText = collection.name
						isRenamePresented = true
					}
					Divider()
					// The deletion preview asks whether to remove the agent links too.
					Button("Delete Collection…", role: .destructive) { onDelete(true) }
				} label: {
					Image(systemName: "ellipsis")
						.frame(width: 24, height: 24)
						.contentShape(Rectangle())
				}
				.menuIndicator(.hidden)
				.menuStyle(.borderlessButton)
			}
			Text(memberSummary)
				.font(.caption)
				.foregroundStyle(.secondary)
			Text(projectBindingSummaryText(projectBindingSummary))
				.font(.caption)
				.foregroundStyle(projectBindingSummary.needsAttentionProjectCount > 0
								 ? ConsoleTheme.statusWarn
								 : Color.secondary)
				.accessibilityLabel("Project Bindings")
				.accessibilityValue(projectBindingSummaryText(projectBindingSummary))

			Divider()

			ForEach(collection.mountedAgentIDs, id: \.self) { agentID in
				HStack(spacing: 7) {
					MountStatusDot(status: statusFor(agentID))
					Text(detectedAgents.first { $0.id == agentID }?.displayName ?? agentID)
						.font(.callout)
					RouteStampBadge(isNative: isNativeRouteFor(agentID))
					if let report = reportFor(agentID), !report.skipped.isEmpty {
						Text("Succeeded \(report.changed.count) · Skipped \(report.skipped.count)")
							.font(.caption2)
							.foregroundStyle(ConsoleTheme.statusWarn)
							.help(report.skipped.map { "\($0.skillID):\($0.reason)" }.joined(separator: "\n"))
					}
					Spacer()
					if statusFor(agentID) == .diverged {
						Button("Reapply") { onReapply(agentID) }
							.buttonStyle(.bordered)
							.controlSize(.small)
					}
					Toggle("", isOn: Binding(
						get: { true },
						set: { _ in onToggleAgent(agentID, false) }
					))
					.toggleStyle(.switch)
					.controlSize(.small)
					.labelsHidden()
					.accessibilityLabel(Text("\(detectedAgents.first { $0.id == agentID }?.displayName ?? agentID) mount"))
					.tint(ConsoleTheme.accent)
				}
				.frame(height: ConsoleTheme.mountRowHeight)
			}

			if !unmountedAgents.isEmpty {
				if resolvedMemberCount == 0 {
					Label("Add Skills Before Mounting", systemImage: "plus")
						.font(.caption)
						.foregroundStyle(.tertiary)
						.help(missingCount > 0
							  ? String(localized: "Cannot mount while Collection members are missing.")
							  : String(localized: "An empty Collection has no mountable content."))
				} else {
					Menu {
						ForEach(unmountedAgents, id: \.id) { agent in
							Button(agent.displayName) { onToggleAgent(agent.id, true) }
						}
					} label: {
						Label("Mount To…", systemImage: "plus")
							.font(.caption)
					}
					.menuStyle(.borderlessButton)
				}
			}

			Spacer(minLength: 0)

			Text(statusText.text)
				.font(.caption2)
				.foregroundStyle(statusText.isWarning ? ConsoleTheme.statusWarn : Color.secondary)
				.lineLimit(1)
				.padding(.top, 2)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
		.paperCard(interactive: true)
		.frame(minHeight: 174)
		.contentShape(Rectangle())
		.onTapGesture(perform: onOpen)
		.alert("Rename Collection", isPresented: $isRenamePresented) {
			TextField("Collection Name", text: $renameText)
			Button("Rename") { onRename(renameText) }
			Button("Cancel", role: .cancel) {}
		}
	}
}
