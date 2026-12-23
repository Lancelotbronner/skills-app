import Foundation

struct ProjectDiscoveryScanner: Sendable {
    private static let skillDirectories = [
        ".agents/skills",
        ".claude/skills",
        ".codex/skills",
        ".copilot/skills",
        ".cursor/rules",
        ".gemini/skills",
        ".github/skills",
        ".opencode/skills"
    ]

    private static let ignoredDirectoryNames: Set<String> = [
        ".build", ".git", "DerivedData", "node_modules", "Pods", "vendor"
    ]

    func scan(root: URL, depthLimit: Int) -> [URL] {
        let fileManager = FileManager.default
        var projects: [URL] = []

        func containsAgentSkills(_ directory: URL) -> Bool {
            Self.skillDirectories.contains { relativePath in
                var isDirectory: ObjCBool = false
                let url = directory.appendingPathComponent(relativePath, isDirectory: true)
                return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
            }
        }

        func visit(_ directory: URL, depth: Int) {
            if containsAgentSkills(directory) {
                projects.append(directory.standardizedFileURL)
                return
            }
            guard depth < depthLimit,
                  let children = try? fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                  ) else { return }

            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard !Self.ignoredDirectoryNames.contains(child.lastPathComponent),
                      let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      values.isDirectory == true,
                      values.isSymbolicLink != true else { continue }
                visit(child, depth: depth + 1)
            }
        }

        visit(root, depth: 0)
        return projects
    }
}
