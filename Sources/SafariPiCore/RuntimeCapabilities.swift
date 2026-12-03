import Foundation

public struct RuntimeToolCapability: Decodable, Identifiable, Sendable {
    public let name: String
    public let description: String
    public let parameters: String
    public let active: Bool
    public let readOnly: Bool
    public var id: String { name }
}
public struct RuntimeCapabilities: Decodable, Sendable {
    public let `protocol`: String
    public let profile: String
    public let tools: [RuntimeToolCapability]
    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 128_000 else { throw CocoaError(.fileReadTooLarge) }
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard result.protocol == "safapi-capabilities/1", result.profile == "safari-companion",
              result.tools.count <= 64, Set(result.tools.map(\.name)).count == result.tools.count,
              result.tools.allSatisfy({ $0.name.range(of: "^[a-z][a-z0-9_]{1,63}$", options: .regularExpression) != nil && $0.description.count <= 3000 && $0.parameters.count <= 16000 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return result
    }
}
