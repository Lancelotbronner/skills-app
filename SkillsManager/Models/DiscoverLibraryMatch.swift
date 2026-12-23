import Foundation

/// Relationship between a Discover entry and a library skill.
/// Matching names alone is not enough: the Installed badge and library removal require exact provenance,
/// or a user-created skill with the same name could be mislabeled or deleted.
enum DiscoverLibraryMatch: Equatable, Sendable {
	case installed(Skill)   // provenance (skillID + repository source) matches this entry
	case sameNameOnly       // Same name only: source differs or is unknown, so do not treat it as installed
	case none
}

enum DiscoverLibraryMatcher {
	static func match(entry: DiscoverSkill, in skills: [Skill]) -> DiscoverLibraryMatch {
		if let exact = skills.first(where: { provenanceMatches($0, entry: entry) }) {
			return .installed(exact)
		}
		if skills.contains(where: { $0.name == entry.skillId || $0.name == entry.name }) {
			return .sameNameOnly
		}
		return .none
	}

	static func isInstalled(entry: DiscoverSkill, in skills: [Skill]) -> Bool {
		if case .installed = match(entry: entry, in: skills) { return true }
		return false
	}

	static func provenanceMatches(_ skill: Skill, entry: DiscoverSkill) -> Bool {
		guard let skillID = skill.provenance.skillID,
			  let sourceURL = skill.provenance.sourceURL,
			  skillID == entry.skillId,
			  let installedRepo = canonicalGitHubRepoIdentity(sourceURL)
				else { return false }
		let entrySourceRepo = URL(string: "https://github.com/\(entry.source)")
			.flatMap(canonicalGitHubRepoIdentity)
		return installedRepo == canonicalGitHubRepoIdentity(entry.repoURL)
		|| installedRepo == entrySourceRepo
	}

	/// Normalize to lowercase "owner/repo", removing .git and ignoring the scheme, query, and fragment; return nil for non-GitHub repositories.
	static func canonicalGitHubRepoIdentity(_ url: URL) -> String? {
		guard url.host?.lowercased() == "github.com" else { return nil }
		let parts = url.pathComponents.filter { $0 != "/" }
		guard parts.count >= 2 else { return nil }
		let repo = parts[1].lowercased().hasSuffix(".git")
		? String(parts[1].dropLast(4))
		: parts[1]
		return "\(parts[0])/\(repo)".lowercased()
	}
}
