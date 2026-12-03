import Foundation
import Testing
@testable import SafariPiCore

struct SafariSnapshotTests {
    @Test func parsesMultiWindowSnapshotAndMarksActiveTab() throws {
        let json = """
        {
          "running": true,
          "windows": [
            {
              "id": 42,
              "name": "Safari - Paper",
              "activeTabIndex": 2,
              "tabs": [
                { "index": 1, "title": "Apple Developer", "url": "https://developer.apple.com" },
                { "index": 2, "title": "中文标题 & 引号 \\"测试\\"", "url": "https://example.org/paper?id=1" }
              ]
            },
            {
              "id": 99,
              "name": "Second Window",
              "activeTabIndex": 1,
              "tabs": [
                { "index": 1, "title": "", "url": "https://example.com" }
              ]
            }
          ]
        }
        """

        let snapshot = try SafariSnapshotParser.parseJSON(Data(json.utf8))
        #expect(snapshot.source == .appleEventsMetadataOnly)
        #expect(snapshot.windows.count == 2)
        #expect(snapshot.totalTabCount == 3)
        #expect(snapshot.frontActiveTab?.id == "42:2")
        #expect(snapshot.frontActiveTab?.title == "中文标题 & 引号 \"测试\"")
        #expect(snapshot.windows[0].tabs[0].isActive == false)
        #expect(snapshot.windows[1].tabs[0].title == "(无标题)")
    }

    @Test func invalidJSONThrowsParseFailed() {
        #expect(throws: SafariContextError.self) {
            _ = try SafariSnapshotParser.parseJSON(Data("not json".utf8))
        }
    }

    @Test func memoryMetricsReportsNonZeroFootprint() {
        let mem = MemoryMetrics.currentProcess()
        #expect(mem != nil)
        #expect((mem?.physicalFootprintBytes ?? 0) > 0)
        #expect((mem?.formattedPhysicalFootprint.hasSuffix(" MB")) == true)
    }
}
