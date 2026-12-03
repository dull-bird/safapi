import Foundation
import ApplicationServices
import Testing
@testable import SafariPiApp

@MainActor struct WindowBoundReadTests {
    private enum FixtureError: Error { case denied }

    @Test func staleSuccessAndErrorDoNotReachNewWindow() async throws {
        var current = UUID()
        let a = current
        let staleSuccess = try await WindowBoundRead.perform(stamp: a, current: { current }) {
            await Task.yield()
            current = UUID()
            return "A response"
        }
        #expect(staleSuccess == nil)
        let b = current
        let staleError: String? = try await WindowBoundRead.perform(stamp: b, current: { current }) {
            current = UUID()
            throw FixtureError.denied
        }
        #expect(staleError == nil)
        let c = current
        #expect(try await WindowBoundRead.perform(stamp: c, current: { current }) { "C response" } == "C response")
        do {
            let _: String? = try await WindowBoundRead.perform(stamp: c, current: { current }) { throw FixtureError.denied }
            Issue.record("A current-window error must not be swallowed")
        } catch FixtureError.denied { } catch { Issue.record("Unexpected fixture error: \(error)") }
    }

    @Test func productionTrackerInvalidatesLockedFocusAndGroupABAIncludingErrors() async throws {
        let tracker = SafariWindowTracker() // Not started: no Safari, observer or AX IPC.
        tracker.isLockedToCurrentWindow = true
        tracker.updateActiveTabGroupName("X")
        for event in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification] {
            let stamp = tracker.readStamp
            let value = try await WindowBoundRead.perform(stamp: stamp, current: { tracker.readStamp }) {
                tracker.noteReadContextNotification(event) // focus B
                tracker.noteReadContextNotification(event) // focus A again
                return "B response"
            }
            #expect(value == nil && tracker.readStamp.generation != stamp.generation)
            let errorStamp = tracker.readStamp
            let error: String? = try await WindowBoundRead.perform(stamp: errorStamp, current: { tracker.readStamp }) {
                tracker.noteReadContextNotification(event)
                tracker.noteReadContextNotification(event)
                throw FixtureError.denied
            }
            #expect(error == nil)
        }
        let groupStamp = tracker.readStamp
        let value = try await WindowBoundRead.perform(stamp: groupStamp, current: { tracker.readStamp }) {
            tracker.updateActiveTabGroupName("Y")
            tracker.updateActiveTabGroupName("X")
            return "Y response"
        }
        #expect(value == nil && tracker.readStamp.generation != groupStamp.generation)
        let groupErrorStamp = tracker.readStamp
        let groupError: String? = try await WindowBoundRead.perform(stamp: groupErrorStamp, current: { tracker.readStamp }) {
            tracker.updateActiveTabGroupName("Y")
            tracker.updateActiveTabGroupName("X")
            throw FixtureError.denied
        }
        #expect(groupError == nil)
        #expect(tracker.isLockedToCurrentWindow)
        let stable = tracker.readStamp
        tracker.noteReadContextNotification(kAXWindowMovedNotification)
        tracker.noteReadContextNotification(kAXWindowResizedNotification)
        tracker.updateActiveTabGroupName("X")
        #expect(tracker.readStamp == stable)
    }

    @Test func frameRecordsDoNotTransferBetweenWindowsOrDeleteOnRefusal() {
        let a = CGRect(x: 1, y: 2, width: 800, height: 600)
        let b = CGRect(x: 20, y: 30, width: 900, height: 700)
        var store = SafariWindowFrameStore<String>()
        let savedA = store.remember(a, for: "A/process1")
        let savedB = store.remember(b, for: "B/process1")
        let retainedA = store.remember(b, for: "A/process1")
        #expect(savedA && savedB && retainedA)
        var attempts: [String] = []
        store.restore { target, frame in
            attempts.append(target)
            #expect(frame == (target == "A/process1" ? a : b))
            return target == "B/process1"
        }
        #expect(attempts == ["A/process1", "B/process1"])
        #expect(store.entries.count == 1 && store.entries.first?.target == "A/process1")
        store.discard { $0 == "A/process1" }
        #expect(store.isEmpty)
        let newProcess = store.remember(b, for: "A/process2")
        #expect(newProcess)
        #expect(store.entries.first?.frame == b)
    }

    @Test func savedGeometryIsBoundedWithoutEvictingOtherWindowsRecovery() {
        var store = SafariWindowFrameStore<Int>()
        for target in 0..<64 {
            let saved = store.remember(.zero, for: target)
            #expect(saved)
        }
        let overflow = store.remember(.zero, for: 64)
        let retained = store.remember(.zero, for: 0)
        #expect(!overflow && retained)
        #expect(store.entries.count == 64)
    }
}
