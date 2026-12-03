import Foundation
import SQLite3
import Testing
@testable import SafariPiCore

struct SafariHistoryReaderTests {
    @Test func historyIsBoundedPreparedAndReadOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("History.db")
        var db: OpaquePointer?
        #expect(sqlite3_open(url.path, &db) == SQLITE_OK)
        let schema = """
        CREATE TABLE history_items(id INTEGER PRIMARY KEY, url TEXT);
        CREATE TABLE history_visits(id INTEGER PRIMARY KEY, history_item INTEGER, title TEXT, visit_time REAL);
        INSERT INTO history_items VALUES (1,'https://example.com/learn'), (2,'https://example.com/literal%');
        INSERT INTO history_visits VALUES (1,1,'Safari lesson',100), (2,2,'Literal percent',200);
        """
        #expect(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        let before = try Data(contentsOf: url)
        let all = try SafariHistoryReader.search(database: url, query: "", limit: 1)
        #expect(all.count == 1); #expect(all[0].title == "Literal percent")
        #expect(try SafariHistoryReader.search(database: url, query: "%").count == 1)
        #expect(try SafariHistoryReader.search(database: url, query: "' OR 1=1 --").isEmpty)
        let lessons = try SafariHistoryReader.search(database: url, query: "lesson")
        #expect(lessons.count == 1); #expect(lessons[0].visitedAt.timeIntervalSinceReferenceDate == 100)
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func missingDatabaseDoesNotCreateIt() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(throws: (any Error).self) { try SafariHistoryReader.search(database: url, query: "") }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
