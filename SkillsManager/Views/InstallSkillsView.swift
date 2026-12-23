import SwiftUI

struct InstallSkillsView<Catalog: View>: View {
    let onImportLocal: () -> Void
    let catalog: Catalog

    @State private var selectedSource: InstallSkillSource
    @State private var sourceLocation = ""

    init(
        onImportLocal: @escaping () -> Void,
        catalog: Catalog,
        initialSource: InstallSkillSource = .local
    ) {
        self.onImportLocal = onImportLocal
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
        ContentUnavailableView {
            Label("Install from Local Files", systemImage: "square.and.arrow.down")
        } description: {
            Text("Choose a folder to find skill folders containing SKILL.md. Files are copied into the library and the original stays where it is.")
        } actions: {
            Button("Choose Folder…", action: onImportLocal)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: 900, minHeight: 320)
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
            Button("Scan Agent Folders…", action: onImportLocal)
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
	InstallSkillsView(onImportLocal: {}, catalog: Text("skills.sh catalog"))
	.frame(width: 1100, height: 760)
}

#Preview("Install Skills · Git") {
	InstallSkillsView(onImportLocal: {}, catalog: Text("skills.sh catalog"), initialSource: .git)
	.frame(width: 1100, height: 760)
}

#Preview("Install Skills · Well-Known") {
	InstallSkillsView(onImportLocal: {}, catalog: Text("skills.sh catalog"), initialSource: .wellKnown)
	.frame(width: 1100, height: 760)
}

#Preview("Install Skills · Discovered") {
	InstallSkillsView(onImportLocal: {}, catalog: Text("skills.sh catalog"), initialSource: .discovered)
	.frame(width: 1100, height: 760)
}
