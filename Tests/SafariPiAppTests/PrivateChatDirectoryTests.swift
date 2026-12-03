import Darwin
import Foundation
import Testing
@testable import SafariPiApp

@MainActor struct PrivateChatDirectoryTests {
    private func fixture(_ body: (URL, URL) throws -> Void) throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: base) }
        try body(base.appendingPathComponent("archive"), base)
    }

    @Test func boundedReadAndExactSnapshotAtomicMetadataReplacement() throws {
        try fixture { root, _ in
            let directory = try PrivateChatDirectory(root: root, create: true)
            try directory.writeAtomic("index.json", data: Data("first".utf8))
            let first = try directory.read("index.json")
            #expect(String(decoding: first.data, as: UTF8.self) == "first")
            #expect(throws: (any Error).self) { try directory.writeAtomic("index.json", data: Data("wrong".utf8)) }
            try directory.writeAtomic("index.json", data: Data("second".utf8), replacing: first)
            #expect(throws: (any Error).self) { try directory.writeAtomic("index.json", data: Data("stale".utf8), replacing: first) }
            #expect(String(decoding: try directory.read("index.json").data, as: UTF8.self) == "second")
            #expect(throws: (any Error).self) { try directory.read("index.json", maximumBytes: 2) }
            let attributes = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("index.json").path)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["index.json"])
        }
    }

    @Test func traversalSymlinksHardlinksAndFIFOsRefuseWithoutTouchingUnrelatedBytes() throws {
        try fixture { root, base in
            let directory = try PrivateChatDirectory(root: root, create: true)
            let outside = base.appendingPathComponent("unrelated.json")
            try Data("preserve".utf8).write(to: outside)
            for name in ["../unrelated.json", "/unrelated.json", ".", "..", "bad\0name"] {
                #expect(throws: (any Error).self) { try directory.read(name) }
            }
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.json"), withDestinationURL: outside)
            #expect(throws: (any Error).self) { try directory.read("link.json") }
            try FileManager.default.linkItem(at: outside, to: root.appendingPathComponent("hard.json"))
            #expect(throws: (any Error).self) { try directory.read("hard.json") }
            #expect(mkfifo(root.appendingPathComponent("pipe").path, 0o600) == 0)
            #expect(throws: (any Error).self) { try directory.read("pipe") }
            #expect(try Data(contentsOf: outside) == Data("preserve".utf8))
        }
    }

    @Test func symlinkedRootAncestorAndNonPrivateDirectoryAreNotAdopted() throws {
        try fixture { root, base in
            let real = base.appendingPathComponent("real")
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try FileManager.default.createSymbolicLink(at: root, withDestinationURL: real)
            #expect(throws: (any Error).self) { try PrivateChatDirectory(root: root) }
            #expect(throws: (any Error).self) { try PrivateChatDirectory(root: root.appendingPathComponent("child"), create: true) }
            #expect(!FileManager.default.fileExists(atPath: real.appendingPathComponent("child").path))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: real.path)
            #expect(throws: (any Error).self) { try PrivateChatDirectory(root: real) }
        }
    }

    @Test func descriptorRelativeReadCannotFollowAReplacedRootIntoOtherMaterial() throws {
        try fixture { root, base in
            let directory = try PrivateChatDirectory(root: root, create: true)
            try directory.writeAtomic("item.json", data: Data("own".utf8))
            let moved = base.appendingPathComponent("old-root"), outside = base.appendingPathComponent("outside")
            try FileManager.default.moveItem(at: root, to: moved)
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
            try Data("foreign".utf8).write(to: outside.appendingPathComponent("item.json"))
            try FileManager.default.createSymbolicLink(at: root, withDestinationURL: outside)
            #expect(try directory.read("item.json").data == Data("own".utf8))
            #expect(throws: (any Error).self) { try directory.writeAtomic("new.json", data: Data("refuse".utf8)) }
            #expect(!FileManager.default.fileExists(atPath: moved.appendingPathComponent("new.json").path))
            #expect(try Data(contentsOf: outside.appendingPathComponent("item.json")) == Data("foreign".utf8))
        }
    }
}
