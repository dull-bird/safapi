import Foundation
import Testing
@testable import SafariPiApp

private final class YouTubeProtocolFixture: URLProtocol, @unchecked Sendable {
    struct Response: Sendable {
        var status = 200
        var data = Data()
        var length: Int? = nil
        var stalls = false
        var redirect = false
        var delay: TimeInterval = 0
    }
    final class Store: @unchecked Sendable {
        let lock = NSLock()
        var responses: [URL: Response] = [:]
        var requests: [URLRequest] = []
        var stopped: Set<URL> = []
        func set(_ response: Response, at url: URL) { lock.withLock { responses[url] = response } }
        func calls(_ url: URL) -> [URLRequest] { lock.withLock { requests.filter { $0.url == url } } }
        func didStop(_ url: URL) -> Bool { lock.withLock { stopped.contains(url) } }
    }
    static let store = Store()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let fixture = Self.store.lock.withLock {
            Self.store.requests.append(request)
            return Self.store.responses[request.url!] ?? Response(status: 599)
        }
        guard !fixture.stalls else { return }
        if fixture.delay > 0 { Thread.sleep(forTimeInterval: fixture.delay) }
        if fixture.redirect {
            let target = URL(string: "https://must-not-be-requested.example/captions")!
            let response = HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: nil,
                                           headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            return
        }
        var headers = ["Content-Type": request.url!.path == "/watch" ? "text/html" : "application/json",
                       "Set-Cookie": "must-not-persist=secret"]
        if let length = fixture.length { headers["Content-Length"] = String(length) }
        let response = HTTPURLResponse(url: request.url!, statusCode: fixture.status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        var offset = 0
        while offset < fixture.data.count {
            let end = min(offset + 65_536, fixture.data.count)
            client?.urlProtocol(self, didLoad: fixture.data.subdata(in: offset..<end))
            offset = end
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { _ = Self.store.lock.withLock { Self.store.stopped.insert(request.url!) } }
}

struct PublicYouTubeCaptionsReaderTests {
    private typealias Reader = PublicYouTubeCaptionsReader
    private var reader: Reader { Reader(protocolClasses: [YouTubeProtocolFixture.self]) }
    private func identity() -> (String, URL, URL) {
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(11))
        return (id, URL(string: "https://www.youtube.com/watch?v=\(id)")!,
                URL(string: "https://www.youtube.com/api/timedtext?v=\(id)&lang=en&fmt=json3")!)
    }
    private func html(_ id: String, tracks: [[String: Any]]? = nil, status: String = "OK", assignment: String = "var ytInitialPlayerResponse = ") throws -> Data {
        var player: [String: Any] = ["playabilityStatus": ["status": status],
            "videoDetails": ["videoId": id, "title": "Real {title} \"quoted\"", "author": "Actual channel", "lengthSeconds": "123"]]
        if let tracks { player["captions"] = ["playerCaptionsTracklistRenderer": ["captionTracks": tracks]] }
        let json = String(data: try JSONSerialization.data(withJSONObject: player), encoding: .utf8)!
        return Data("<!doctype html><script>\(assignment)\(json); doNotExecute();</script>".utf8)
    }
    private func track(_ id: String, language: String = "en", url: String? = nil) -> [String: Any] {
        ["baseUrl": url ?? "https://www.youtube.com/api/timedtext?v=\(id)&lang=\(language)", "languageCode": language, "kind": "asr"]
    }
    private func captions(_ events: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["events": events])
    }
    private func event(_ text: String = "Real caption", start: Double = 1200, duration: Double = 2300) -> [String: Any] {
        ["tStartMs": start, "dDurationMs": duration, "segs": [["utf8": text]]]
    }
    private func selection(_ id: String) throws -> Reader.Selection {
        try Reader.selectTrack(data: html(id, tracks: [track(id)]), videoID: id)
    }

    @Test func twoPublicGETsReturnHonestMetadataAndReferenceTimes() async throws {
        let (id, watch, caption) = identity()
        let tracks = [track(id, language: "fr"), track(id)]
        YouTubeProtocolFixture.store.set(.init(data: try html(id, tracks: tracks)), at: watch)
        YouTubeProtocolFixture.store.set(.init(data: try captions([event("<b>Hello</b> &amp; world\u{0000}", start: 2000), event("Earlier", start: 0)])), at: caption)
        let doc = try await reader.read(url: watch)
        #expect(doc.sourceURL == watch && doc.videoID == id)
        #expect(doc.title == "Real {title} \"quoted\"" && doc.channel == "Actual channel" && doc.duration == 123)
        #expect(doc.languageCode == "en" && doc.isAutomatic && doc.referenceOnly)
        #expect(doc.cues.map(\.start) == [0, 2])
        #expect(doc.cues.last?.end == 4.3 && doc.cues.last?.text == "Hello & world")
        #expect(doc.characters == doc.cues.reduce(0) { $0 + $1.text.count } && !doc.truncated)
        for url in [watch, caption] {
            let requests = YouTubeProtocolFixture.store.calls(url)
            #expect(requests.count == 1 && requests[0].httpMethod == "GET")
            for header in ["Cookie", "Authorization", "Proxy-Authorization", "Referer"] {
                #expect(requests[0].value(forHTTPHeaderField: header) == nil)
            }
            #expect(!requests[0].httpShouldHandleCookies)
        }
    }

    @Test func rejectsWatchSpoofsBeforeTransport() async {
        for raw in ["http://www.youtube.com/watch?v=iXWSYlAX5Lg", "https://www.youtube.com.evil.test/watch?v=iXWSYlAX5Lg",
                    "https://user:pass@www.youtube.com/watch?v=iXWSYlAX5Lg", "https://www.youtube.com:443/watch?v=iXWSYlAX5Lg",
                    "https://www.youtube.com/watch?v=iXWSYlAX5Lg&v=abcdefghijk", "https://www.youtube.com/watch?v=short",
                    "https://www.youtube.com/%77atch?v=iXWSYlAX5Lg", "https://127.0.0.1/watch?v=iXWSYlAX5Lg"] {
            let url = URL(string: raw)!
            await #expect(throws: Reader.Failure.unsupportedURL) { try await reader.read(url: url) }
            #expect(YouTubeProtocolFixture.store.calls(url).isEmpty)
        }
    }

    @Test func refusesTrackSpoofingRebindingTranslationAndTokensWithoutSecondGET() async throws {
        for suffix in ["https://www.youtube.com.evil.test/api/timedtext?v=ID",
                       "https://evil.test/api/timedtext?v=ID", "http://www.youtube.com/api/timedtext?v=ID",
                       "https://u:p@www.youtube.com/api/timedtext?v=ID", "https://www.youtube.com:443/api/timedtext?v=ID",
                       "https://www.youtube.com/api/%74imedtext?v=ID", "https://www.youtube.com/api/timedtext?v=abcdefghijk",
                       "https://www.youtube.com/api/timedtext?v=ID&v=ID", "https://www.youtube.com/api/timedtext?v=ID&tlang=en",
                       "https://www.youtube.com/api/timedtext?v=ID&pot=secret", "https://www.youtube.com/api/timedtext?v=ID#fragment"] {
            let (id, watch, _) = identity()
            let raw = suffix.replacingOccurrences(of: "ID", with: id)
            YouTubeProtocolFixture.store.set(.init(data: try html(id, tracks: [track(id, url: raw)])), at: watch)
            await #expect(throws: Reader.Failure.invalidCaptionTrack) { try await reader.read(url: watch) }
            #expect(YouTubeProtocolFixture.store.calls(watch).count == 1)
            #expect(YouTubeProtocolFixture.store.calls(URL(string: raw)!).isEmpty)
        }
    }

    @Test func distinguishesAbsenceAccessFailuresMismatchAndInvalidHTML() async throws {
        let (id, _, _) = identity()
        #expect(throws: Reader.Failure.noDeclaredCaptions) { try Reader.selectTrack(data: html(id), videoID: id) }
        #expect(throws: Reader.Failure.authenticationRequired) { try Reader.selectTrack(data: html(id, status: "LOGIN_REQUIRED"), videoID: id) }
        #expect(throws: Reader.Failure.accessRestricted) { try Reader.selectTrack(data: html(id, status: "UNPLAYABLE"), videoID: id) }
        #expect(throws: Reader.Failure.videoMismatch) { try Reader.selectTrack(data: html("abcdefghijk"), videoID: id) }
        for raw in ["<html>Sign in / bot challenge</html>", "<script>ytInitialPlayerResponse={bad};</script>",
                    "<script>ytInitialPlayerResponse = fetch('https://evil.test');</script>"] {
            #expect(throws: Reader.Failure.invalidWatchResponse) { try Reader.selectTrack(data: Data(raw.utf8), videoID: id) }
        }
        let selected = try Reader.selectTrack(data: html(id, tracks: [track(id, language: "ja")], assignment: "window[\"ytInitialPlayerResponse\"] = "), videoID: id)
        #expect(selected.languageCode == "ja")
    }

    @Test func truthfulHTTPRedirectAndInvalidCaptionFailuresNeverRetry() async throws {
        for status in [302, 401, 403, 407, 404, 429, 500] {
            for stage in [Reader.Stage.watch, .captions] {
                let (id, watch, caption) = identity()
                YouTubeProtocolFixture.store.set(.init(data: try html(id, tracks: [track(id)])), at: watch)
                let url = stage == .watch ? watch : caption
                YouTubeProtocolFixture.store.set(.init(status: status), at: url)
                let failure: Reader.Failure = status == 302 ? .redirectRefused : [401, 403, 407].contains(status) ? .authenticationRequired : .httpStatus(stage, status)
                await #expect(throws: failure) { try await reader.read(url: watch) }
                #expect(YouTubeProtocolFixture.store.calls(watch).count == 1)
                #expect(YouTubeProtocolFixture.store.calls(caption).count == (stage == .watch ? 0 : 1))
            }
        }
        for stage in [Reader.Stage.watch, .captions] {
            let (id, watch, caption) = identity()
            YouTubeProtocolFixture.store.set(.init(data: try html(id, tracks: [track(id)])), at: watch)
            YouTubeProtocolFixture.store.set(.init(redirect: true), at: stage == .watch ? watch : caption)
            await #expect(throws: Reader.Failure.redirectRefused) { try await reader.read(url: watch) }
        }
        #expect(YouTubeProtocolFixture.store.calls(URL(string: "https://must-not-be-requested.example/captions")!).isEmpty)
        let (id, watch, caption) = identity()
        YouTubeProtocolFixture.store.set(.init(data: try html(id, tracks: [track(id)])), at: watch)
        YouTubeProtocolFixture.store.set(.init(data: Data("<html>Sign in</html>".utf8)), at: caption)
        await #expect(throws: Reader.Failure.invalidCaptions) { try await reader.read(url: watch) }
        #expect(YouTubeProtocolFixture.store.calls(caption).count == 1)
    }

    @Test func enforcesDeclaredAndStreamingByteLimitsAtBothStages() async throws {
        for stage in [Reader.Stage.watch, .captions] {
            for declared in [true, false] {
                let (id, watch, caption) = identity()
                let limit = stage == .watch ? Reader.maximumWatchBytes : Reader.maximumCaptionBytes
                YouTubeProtocolFixture.store.set(.init(data: try html(id, tracks: [track(id)])), at: watch)
                let response = declared ? YouTubeProtocolFixture.Response(length: limit + 1)
                    : .init(data: Data(repeating: 32, count: limit + 1))
                YouTubeProtocolFixture.store.set(response, at: stage == .watch ? watch : caption)
                await #expect(throws: Reader.Failure.responseTooLarge(stage)) { try await reader.read(url: watch) }
                #expect(YouTubeProtocolFixture.store.calls(caption).count == (stage == .watch ? 0 : 1))
            }
        }
    }

    @Test func filtersInvalidCuesAndReportsAllOutputTruncation() throws {
        let (id, watch, _) = identity()
        let selected = try selection(id)
        let invalid: [[String: Any]] = [event("negative", start: -1), event("bad duration", duration: -1),
                                        event("too late", start: 1_000_000_001), ["tStartMs": 0, "segs": [["utf8": "missing duration"]]], event("<b></b>")]
        #expect(throws: Reader.Failure.noUsableCues) {
            try Reader.extract(data: captions(invalid), sourceURL: watch, videoID: id, selection: selected)
        }
        let long = try Reader.extract(data: captions([event(String(repeating: "a", count: 501))]), sourceURL: watch, videoID: id, selection: selected)
        #expect(long.cues[0].text.count == 500 && long.truncated)
        let chars = try Reader.extract(data: captions(Array(repeating: event(String(repeating: "x", count: 500)), count: 401)), sourceURL: watch, videoID: id, selection: selected)
        #expect(chars.characters == 200_000 && chars.truncated)
        // Compact JSON stays under the 1 MiB input cap even with 10,001 events.
        let many = try Reader.extract(data: captions(Array(repeating: event("x", start: 0, duration: 1), count: 10_001)), sourceURL: watch, videoID: id, selection: selected)
        #expect(many.cues.count == 10_000 && many.truncated)
        let exact = try Reader.extract(data: captions(Array(repeating: event("x", start: 0, duration: 1), count: 10_000)), sourceURL: watch, videoID: id, selection: selected)
        #expect(exact.cues.count == 10_000 && !exact.truncated)
    }

    @Test func missingMetadataStaysMissingAndExistingFormatIsReplaced() throws {
        let (id, watch, _) = identity()
        let rawTrack = track(id, language: "de", url: "https://www.youtube.com/api/timedtext?v=\(id)&lang=de&fmt=srv3&signature=private-signed-value")
        let object: [String: Any] = ["playabilityStatus": ["status": "OK"], "videoDetails": ["videoId": id],
            "captions": ["playerCaptionsTracklistRenderer": ["captionTracks": [rawTrack]]]]
        let json = String(data: try JSONSerialization.data(withJSONObject: object), encoding: .utf8)!
        let selected = try Reader.selectTrack(data: Data("<script>ytInitialPlayerResponse = \(json);</script>".utf8), videoID: id)
        let formats = URLComponents(url: selected.url, resolvingAgainstBaseURL: false)!.queryItems!.filter { $0.name == "fmt" }
        #expect(formats.count == 1 && formats[0].value == "json3")
        #expect(selected.title == nil && selected.channel == nil && selected.duration == nil && selected.languageCode == "de")
        let doc = try Reader.extract(data: captions([event()]), sourceURL: watch, videoID: id, selection: selected)
        let encoded = String(data: try JSONEncoder().encode(doc), encoding: .utf8)!
        #expect(!encoded.contains("private-signed-value") && !encoded.contains("timedtext"))
        #expect(encoded.contains("referenceOnly"))
        for failure in [Reader.Failure.invalidCaptionTrack, .invalidCaptions, .httpStatus(.captions, 403), .network(-1009)] {
            #expect(!failure.localizedDescription.contains("private-signed-value"))
        }
    }

    @Test func malformedJSONAndPrecancelledTaskFailWithoutNetwork() async throws {
        let (id, watch, _) = identity()
        let selected = try selection(id)
        for raw in ["", "<html>challenge</html>", "{}", "{\"events\":\"wrong type\"}"] {
            #expect(throws: Reader.Failure.invalidCaptions) {
                try Reader.extract(data: Data(raw.utf8), sourceURL: watch, videoID: id, selection: selected)
            }
        }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await reader.read(url: watch)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(YouTubeProtocolFixture.store.calls(watch).isEmpty)
    }

    @Test func optionalAuthorizedPublicExampleProbe() async {
        guard ProcessInfo.processInfo.environment["SAFAPI_YOUTUBE_PUBLIC_PROBE"] == "1" else { return }
        let url = URL(string: "https://www.youtube.com/watch?v=iXWSYlAX5Lg")!
        do {
            let doc = try await PublicYouTubeCaptionsReader().read(url: url)
            print("PUBLIC_YOUTUBE_PROBE_AVAILABLE id=\(doc.videoID) language=\(doc.languageCode) cues=\(doc.cues.count) chars=\(doc.characters) partial=\(doc.truncated) referenceOnly=\(doc.referenceOnly)")
        } catch let failure as Reader.Failure {
            print("PUBLIC_YOUTUBE_PROBE_UNAVAILABLE classification=\(failure.localizedDescription)")
        } catch {
            print("PUBLIC_YOUTUBE_PROBE_UNAVAILABLE unclassified; no retry")
        }
    }

    @Test func wholeOperationTimeoutAndCancellationCoverBothStages() async throws {
        for stage in [Reader.Stage.watch, .captions] {
            let (id, watch, caption) = identity()
            YouTubeProtocolFixture.store.set(.init(data: try html(id, tracks: [track(id)])), at: watch)
            let stalled = stage == .watch ? watch : caption
            YouTubeProtocolFixture.store.set(.init(stalls: true), at: stalled)
            let short = Reader(protocolClasses: [YouTubeProtocolFixture.self], timeLimit: 0.1)
            let start = ContinuousClock.now
            await #expect(throws: Reader.Failure.timedOut) { try await short.read(url: watch) }
            #expect(start.duration(to: .now) < .seconds(2))

            let (cancelID, cancelWatch, cancelCaption) = identity()
            YouTubeProtocolFixture.store.set(.init(data: try html(cancelID, tracks: [track(cancelID)])), at: cancelWatch)
            let cancelURL = stage == .watch ? cancelWatch : cancelCaption
            YouTubeProtocolFixture.store.set(.init(stalls: true), at: cancelURL)
            let task = Task { try await reader.read(url: cancelWatch) }
            for _ in 0..<1000 where YouTubeProtocolFixture.store.calls(cancelURL).isEmpty { try await Task.sleep(for: .milliseconds(1)) }
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
            for _ in 0..<100 where !YouTubeProtocolFixture.store.didStop(cancelURL) { try await Task.sleep(for: .milliseconds(1)) }
            #expect(YouTubeProtocolFixture.store.didStop(cancelURL))
            #expect(YouTubeProtocolFixture.store.calls(cancelURL).count == 1)
        }
        // The watch delay consumes most of the same deadline, not a new budget for captions.
        let (id, watch, caption) = identity()
        YouTubeProtocolFixture.store.set(.init(data: try html(id, tracks: [track(id)]), delay: 0.12), at: watch)
        YouTubeProtocolFixture.store.set(.init(stalls: true), at: caption)
        let short = Reader(protocolClasses: [YouTubeProtocolFixture.self], timeLimit: 0.2)
        let start = ContinuousClock.now
        await #expect(throws: Reader.Failure.timedOut) { try await short.read(url: watch) }
        #expect(start.duration(to: .now) < .milliseconds(300))
    }
}
