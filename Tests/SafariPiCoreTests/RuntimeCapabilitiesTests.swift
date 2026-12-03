import Foundation
import Testing
@testable import SafariPiCore
struct RuntimeCapabilitiesTests {
    @Test func catalogCarriesActualStateAndRejectsDuplicateTools() throws {
        let tool: [String: Any] = ["name":"safari_current_tab","description":"Current metadata","parameters":"{}", "active":true,"readOnly":true]
        let value: [String: Any] = ["protocol":"safapi-capabilities/1","profile":"safari-companion","tools":[tool]]
        let decoded = try RuntimeCapabilities.decode(JSONSerialization.data(withJSONObject: value))
        #expect(decoded.tools.count == 1 && decoded.tools[0].active)
        let duplicate: [String: Any] = ["protocol":"safapi-capabilities/1","profile":"safari-companion","tools":[tool,tool]]
        #expect(throws: (any Error).self) { try RuntimeCapabilities.decode(JSONSerialization.data(withJSONObject: duplicate)) }
    }
}
