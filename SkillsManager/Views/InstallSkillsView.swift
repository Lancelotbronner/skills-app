import SwiftUI

struct InstallSkillsView<Catalog: View>: View {
    let onImportFolder: () -> Void
    let onImportArchive: () -> Void
    let catalog: Catalog

    @State private var selectedSource: InstallSkillSource
    @State private var sourceLocation = ""

    init(
        onImportFolder: @escaping () -> Void,
        onImportArchive: @escaping () -> Void,
        catalog: Catalog,
        initialSource: InstallSkillSource = .local
    ) {
        self.onImportFolder = onImportFolder
        self.onImportArchive = onImportArchive
        self.catalog = catalog
        _selectedSource = State(initialValue: initialSource)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Install source", selection: $selectedSource) {
                ForEach(InstallSkillSource.allCases) { source in
                    Text(source.title).tag(source)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 560)
            .padding()

            Divider()

            Group {
                switch selectedSource {
                case .local:
                    localContent
                case .git:
                unavailableSource(
                        title: "Git",
                        symbol: "shippingbox",
                        description: "Preview a repository and choose skills to install.",
                    placeholder: "https://github.com/owner/repo/tree/main/skills"
                    )
                case .skillsSh:
                    catalog
                case .wellKnown:
                    unavailableSource(
                        title: "Well-Known",
                        symbol: "globe",
                        description: "Browse skills published at /.well-known/agent-skills/index.json.",
                        placeholder: "example.com"
                    )
                case .discovered:
                    discoveredContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Install Skills")
    }

    private var localContent: some View {
        VStack(spacing: 16) {
            Image(systemName: "square.and.arrow.down")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Drop skill folders or archives here")
                .font(.title3.weight(.semibold))
            Text("A skill is any folder containing SKILL.md. Dropping a parent folder installs every skill found inside, up to four levels deep. Files are copied into the library; originals stay where they are.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 620)
            HStack {
                Button("Choose Folder…", action: onImportFolder)
                    .buttonStyle(.borderedProminent)
                Button("Choose Archive…", action: onImportArchive)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: 900, minHeight: 320, maxHeight: .infinity)
        .padding(24)
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(style: StrokeStyle(lineWidth: 1, dash: [6]))
                .foregroundStyle(.tertiary)
        }
        .padding(36)
    }

    private var discoveredContent: some View {
        ContentUnavailableView {
            Label("Unmanaged Skills", systemImage: "magnifyingglass")
        } description: {
            Text("Scan agent folders for skills that are not managed by the library, then import or adopt them.")
        } actions: {
            Button("Scan Agent Folders…", action: onImportFolder)
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: 620)
    }

    private func unavailableSource(
        title: String,
        symbol: String,
        description: String,
        placeholder: String
    ) -> some View {
        VStack(spacing: 16) {
            Label(title, systemImage: symbol).font(.title2.weight(.semibold))
            Text(description)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
            HStack {
                TextField(placeholder, text: $sourceLocation)
                    .textFieldStyle(.roundedBorder)
                Button(title == "Git" ? "Preview" : "Fetch") {}
                    .disabled(true)
            }
            .frame(maxWidth: 620)
            Label("This source is not connected yet.", systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

enum InstallSkillSource: String, CaseIterable, Identifiable {
    case local
    case git
    case skillsSh
    case wellKnown
    case discovered

    var id: Self { self }

    var title: String {
        switch self {
        case .local: "Local"
        case .git: "Git"
        case .skillsSh: "skills.sh"
        case .wellKnown: "Well-Known"
        case .discovered: "Discovered"
        }
    }
}

#Preview("Install Skills · Local") {
    InstallSkillsView(onImportFolder: {}, onImportArchive: {}, catalog: Text("skills.sh catalog"))
	.frame(width: 1100, height: 760)
}

#Preview("Install Skills · Git") {
    InstallSkillsView(onImportFolder: {}, onImportArchive: {}, catalog: Text("skills.sh catalog"), initialSource: .git)
	.frame(width: 1100, height: 760)
}

#Preview("Install Skills · Well-Known") {
    InstallSkillsView(onImportFolder: {}, onImportArchive: {}, catalog: Text("skills.sh catalog"), initialSource: .wellKnown)
	.frame(width: 1100, height: 760)
}

#Preview("Install Skills · Discovered") {
    InstallSkillsView(onImportFolder: {}, onImportArchive: {}, catalog: Text("skills.sh catalog"), initialSource: .discovered)
	.frame(width: 1100, height: 760)
}
