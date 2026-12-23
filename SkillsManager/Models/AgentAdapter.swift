import Foundation

protocol AgentAdapter: Sendable {
	var agentName: String { get }
	// SF Symbol name
	var agentIcon: String { get }
	var skillsDirectories: [URL] { get }

	func scanSkills() async throws -> [Skill]
}
