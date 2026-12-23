import AppKit
import SwiftUI

struct ProjectScanSheet: View {
    let onAdd: ([URL]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var rootURL: URL?
    @State private var depth = 3
    @State private var projects: [URL] = []
    @State private var selectedPaths: Set<String> = []
    @State private var isScanning = false
    @State private var hasSecurityScope = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Scan for Projects")
                .font(.title2.weight(.semibold))
            Text("Looks for folders that contain agent skill directories, such as .claude/skills or .cursor/rules.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text(rootURL?.path ?? "No folder chosen")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text("Depth")
                Stepper(value: $depth, in: 1...6) {
                    Text("\(depth)")
                        .monospacedDigit()
                        .frame(width: 20)
                }
                Button("Choose Folder…", action: chooseFolder)
            }

            Group {
                if isScanning {
                    ProgressView("Scanning folders…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if projects.isEmpty {
                    ContentUnavailableView(
                        "Choose a Folder to Begin",
                        systemImage: "magnifyingglass",
                        description: Text("Project folders with supported agent skill directories will appear here.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(projects, id: \.path) { project in
                        Toggle(isOn: Binding(
                            get: { selectedPaths.contains(project.path) },
                            set: { isSelected in
                                if isSelected { selectedPaths.insert(project.path) }
                                else { selectedPaths.remove(project.path) }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.lastPathComponent)
                                    .fontWeight(.medium)
                                Text(project.path)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minHeight: 300)

            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                Spacer()
                if rootURL != nil {
                    Button("Scan") { scanProjects() }
                        .disabled(isScanning)
                }
                Button("Add \(selectedPaths.count) Projects") {
                    onAdd(projects.filter { selectedPaths.contains($0.path) })
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedPaths.isEmpty || isScanning)
            }
        }
        .padding(20)
        .frame(width: 720, height: 560)
        .onChange(of: depth) {
            if rootURL != nil { scanProjects() }
        }
        .onDisappear {
            if hasSecurityScope { rootURL?.stopAccessingSecurityScopedResource() }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if hasSecurityScope { rootURL?.stopAccessingSecurityScopedResource() }
        hasSecurityScope = url.startAccessingSecurityScopedResource()
        rootURL = url
        projects = []
        selectedPaths = []
        scanProjects()
    }

    private func scanProjects() {
        guard let rootURL else { return }
        isScanning = true
        let selectedDepth = depth
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                ProjectDiscoveryScanner().scan(root: rootURL, depthLimit: selectedDepth)
            }.value
            projects = found
            selectedPaths = Set(found.map(\.path))
            isScanning = false
        }
    }
}

#Preview("Scan for Projects") {
    ProjectScanSheet(onAdd: { _ in })
}
