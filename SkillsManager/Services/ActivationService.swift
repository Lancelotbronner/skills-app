import Foundation

enum MountStatus: String, Sendable {
	case unmounted   // Intent is unmounted and no link exists on disk
	case mounted     // Intent is mounted and all disk links are in place
	case diverged    // Otherwise, intent and disk state differ or mounting is partial
}

struct MountReport: Equatable, Sendable {
	struct Skipped: Equatable, Sendable {
		let skillID: String
		let reason: String
	}
	var changed: [String] = []
	var skipped: [Skipped] = []

	var summaryText: String {
		var parts: [String] = []
		if !changed.isEmpty {
			parts.append(String.localizedStringWithFormat(String(localized: "Succeeded: %lld"), Int64(changed.count)))
		}
		if !skipped.isEmpty {
			let reasons = skipped.map { "\($0.skillID) (\($0.reason))" }.joined(separator: ", ")
			parts.append(String.localizedStringWithFormat(String(localized: "Skipped: %lld (%@)"), Int64(skipped.count), reasons))
		}
		return parts.isEmpty ? String(localized: "No changes") : parts.joined(separator: ", ")
	}
}

struct MountProbe: Equatable, Sendable {
	var linkedCount: Int = 0
	var report = MountReport()
}

/// Collection mount service: symlink skills into agent directories to mount, or remove links to unmount.
/// canonical (~/.config/agents/skills/) is the library itself and is never deleted.
/// Move physical skills (.local) into canonical before mounting, leaving a link at the original location so the original agent is unaffected.
enum ActivationService {
	static let missingLibraryMemberReason = String(localized: "Library member missing")
	static let missingCanonicalContentReason = String(localized: "canonical content missing")
	static let missingAgentLinkReason = String(localized: "agent link missing")
	static let wrongSymlinkDestinationReason = String(localized: "wrong symlink destination")
	static let conflictingRealFileReason = String(localized: "real file or directory exists")
	static let sharedCollectionReferenceReason = String(localized: "referenced by another Collection at the same target directory")
	static let projectBindingReferenceReason = String(localized: "referenced by a Project Binding")

	/// Pure status function: intent and disk facts determine the card and switch state.
	static func status(intentMounted: Bool, linkedCount: Int, memberCount: Int) -> MountStatus {
		// An empty collection has nothing to mount and cannot diverge; do not leave it in a diverged state that can never turn green.
		guard memberCount > 0 else { return .unmounted }
		if intentMounted && linkedCount == memberCount { return .mounted }
		if !intentMounted && linkedCount == 0 { return .unmounted }
		return .diverged
	}

	/// Read-only disk probe for reconstructing actionable collection diagnostics.
	static func probeMount(
		memberSkills: [Skill],
		missingMemberIDs: [String],
		agentSkillsDir: URL,
		canonicalDir: URL = AgentRegistry.canonicalGlobalSkillsDir,
		fm: FileManager = .default
	) -> MountProbe {
		var probe = MountProbe()
		for id in missingMemberIDs {
			probe.report.skipped.append(.init(skillID: id, reason: missingLibraryMemberReason))
		}

		for skill in memberSkills {
			let link = agentSkillsDir.appendingPathComponent(SymlinkInstaller.sanitize(skill.name))
			let canonical = canonicalPath(for: skill, canonicalDir: canonicalDir)
			let canonicalHasContent = hasCanonicalContent(at: canonical, fm: fm)
			if !canonicalHasContent {
				probe.report.skipped.append(.init(skillID: skill.persistenceID, reason: missingCanonicalContentReason))
			}

			if let raw = try? fm.destinationOfSymbolicLink(atPath: link.path) {
				if linkDestination(raw, from: link, pointsTo: canonical), canonicalHasContent {
					probe.linkedCount += 1
					probe.report.changed.append(skill.persistenceID)
				} else if !linkDestination(raw, from: link, pointsTo: canonical) {
					probe.report.skipped.append(.init(skillID: skill.persistenceID, reason: wrongSymlinkDestinationReason))
				}
			} else if fm.fileExists(atPath: link.path) {
				probe.report.skipped.append(.init(skillID: skill.persistenceID, reason: conflictingRealFileReason))
			} else {
				probe.report.skipped.append(.init(skillID: skill.persistenceID, reason: missingAgentLinkReason))
			}
		}

		return probe
	}

	/// Mount: ensure each skill has a canonical copy, then create a link in agentSkillsDir.
	/// Record per-skill errors (conflicts, I/O failures) as skipped without blocking the collection; throw only if agentSkillsDir creation fails.
	static func mount(
		skills: [Skill],
		agentSkillsDir: URL,
		canonicalDir: URL = AgentRegistry.canonicalGlobalSkillsDir,
		fm: FileManager = .default
	) throws -> MountReport {
		var report = MountReport()
		try fm.createDirectory(at: agentSkillsDir, withIntermediateDirectories: true)
		for skill in skills {
			do {
				let canonical = try ensureCanonical(skill: skill, canonicalDir: canonicalDir, fm: fm)
				let link = agentSkillsDir.appendingPathComponent(SymlinkInstaller.sanitize(skill.name))
				try createLink(from: canonical, at: link, fm: fm)
				report.changed.append(skill.id)
			} catch {
				report.skipped.append(.init(skillID: skill.id, reason: error.localizedDescription))
			}
		}
		return report
	}

	/// Unmount: remove links to canonical from agentSkillsDir; leave physical directories and canonical intact.
	static func unmount(
		skills: [Skill],
		agentSkillsDir: URL,
		canonicalDir: URL = AgentRegistry.canonicalGlobalSkillsDir,
		fm: FileManager = .default
	) -> MountReport {
		var report = MountReport()
		for skill in skills {
			let link = agentSkillsDir.appendingPathComponent(SymlinkInstaller.sanitize(skill.name))
			let canonical = canonicalPath(for: skill, canonicalDir: canonicalDir)
			if LibraryBackLinks.isBackLink(link) {
				// Left by an import at the Skill's old home, which other agents read. It stays,
				// and is not a failure: Mount never created it. The import preview says so.
				continue
			} else if isLink(link, pointingTo: canonical, fm: fm) {
				try? fm.removeItem(at: link)
				report.changed.append(skill.id)
			} else if (try? fm.attributesOfItem(atPath: link.path)) != nil {
				report.skipped.append(.init(skillID: skill.id, reason: String(localized: "Real file or directory was not removed")))
			}
		}
		return report
	}

	// MARK: - Internal

	enum ActivationError: LocalizedError {
		case conflict(URL)
		var errorDescription: String? {
			switch self {
			case .conflict(let url): String(localized: "A file or directory already exists at \(url.path).")
			}
		}
	}

	static func canonicalPath(for skill: Skill, canonicalDir: URL) -> URL {
		skill.canonicalPath ?? canonicalDir.appendingPathComponent(SymlinkInstaller.sanitize(skill.name))
	}

	/// Ensure the skill has a physical canonical copy: move a dedicated .local directory and leave a link at the original location;
	/// copy loose files or read-only sources (such as plugins). Return immediately if canonical already exists.
	private static func ensureCanonical(skill: Skill, canonicalDir: URL, fm: FileManager) throws -> URL {
		let dest = canonicalDir.appendingPathComponent(SymlinkInstaller.sanitize(skill.name))
		if let existing = skill.canonicalPath,
		   (try? fm.attributesOfItem(atPath: existing.path)) != nil {
			return existing
		}
		if (try? fm.attributesOfItem(atPath: dest.path)) != nil {
			guard SymlinkInstaller.isManagedCanonicalDirectory(dest, fm: fm) else {
				throw ActivationError.conflict(dest)
			}
			return dest
		}

		try fm.createDirectory(at: canonicalDir, withIntermediateDirectories: true)
		// Move only a dedicated skill directory (the direct parent of SKILL.md equals directoryPath);
		// copy loose files (such as ~/.claude/skills/commit.md, where directoryPath is a shared root),
		// or the user’s entire shared skills directory could be moved.
		var shouldMigrate = false
		if case .local = skill.source {
			shouldMigrate = skill.isDedicatedDirectory
			&& (try? fm.attributesOfItem(atPath: skill.directoryPath.path)) != nil
		}
		if shouldMigrate {
			// Move the physical directory and replace its original location with a link; roll back on failure so the original agent is unaffected.
			do {
				try fm.moveItem(at: skill.directoryPath, to: dest)
				// The manifest is the provenance trust anchor; an external directory moved into the library must not bring its own.
				try? fm.removeItem(at: dest.appendingPathComponent(SymlinkInstaller.managedManifestName))
				try "1\n".write(
					to: dest.appendingPathComponent(SymlinkInstaller.managedMarkerName),
					atomically: true,
					encoding: .utf8
				)
				// Leave the link at the skill’s original entry point, using directoryPath as-is without resolving symlinks.
				try fm.createSymbolicLink(atPath: skill.directoryPath.path, withDestinationPath: dest.path)
			} catch {
				try? fm.moveItem(at: dest, to: skill.directoryPath)
				throw error
			}
		} else {
			// Loose files and read-only sources: write a content copy.
			try fm.createDirectory(at: dest, withIntermediateDirectories: true)
			try skill.markdownContent.write(
				to: dest.appendingPathComponent("SKILL.md"),
				atomically: true,
				encoding: .utf8
			)
			try "1\n".write(
				to: dest.appendingPathComponent(SymlinkInstaller.managedMarkerName),
				atomically: true,
				encoding: .utf8
			)
		}
		return dest
	}

	private static func createLink(from canonical: URL, at link: URL, fm: FileManager) throws {
		if (try? fm.attributesOfItem(atPath: link.path)) != nil {
			guard isLink(link, pointingTo: canonical, fm: fm) else {
				throw ActivationError.conflict(link)
			}
			return // Already mounted; this operation is idempotent.
		}
		try fm.createSymbolicLink(atPath: link.path, withDestinationPath: canonical.path)
	}

	private static func isLink(_ link: URL, pointingTo target: URL, fm: FileManager) -> Bool {
		guard let raw = try? fm.destinationOfSymbolicLink(atPath: link.path) else { return false }
		return linkDestination(raw, from: link, pointsTo: target)
	}

	private static func linkDestination(_ raw: String, from link: URL, pointsTo target: URL) -> Bool {
		let destination: URL = raw.hasPrefix("/")
		? URL(fileURLWithPath: raw)
		: link.deletingLastPathComponent().appendingPathComponent(raw)
		return destination.resolvingSymlinksInPath().standardizedFileURL.path
		== target.resolvingSymlinksInPath().standardizedFileURL.path
	}

	private static func hasCanonicalContent(at canonical: URL, fm: FileManager) -> Bool {
		var isDirectory: ObjCBool = false
		let skillFile = canonical.appendingPathComponent("SKILL.md")
		guard fm.fileExists(atPath: skillFile.path, isDirectory: &isDirectory) else {
			return false
		}
		return !isDirectory.boolValue
	}
}
