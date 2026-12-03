import Foundation

/// Bounded, cookieless public data reads only. No player JavaScript, retries, authentication,
/// translation or transcription. Returned times belong to this YouTube video, not a reupload.
struct PublicYouTubeCaptionsReader: Sendable {
    static let maximumWatchBytes = 2 * 1_024 * 1_024
    static let maximumCaptionBytes = 1_024 * 1_024
    static let maximumCues = 10_000
    static let maximumCharacters = 200_000
    static let maximumCueCharacters = 500
    static let timeout: TimeInterval = 15

    struct Cue: Equatable, Sendable, Codable {
        let start: Double
        let end: Double
        let text: String
    }

    struct Document: Equatable, Sendable, Encodable {
        let sourceURL: URL
        let videoID: String
        let title: String?
        let channel: String?
        let duration: Double?
        let languageCode: String
        let isAutomatic: Bool
        let cues: [Cue]
        let characters: Int
        let truncated: Bool
        /// No cross-platform timestamp mapping has been verified by this reader.
        let referenceOnly = true
    }

    enum Stage: String, Equatable, Sendable { case watch, captions }
    enum Failure: Error, Equatable, Sendable, LocalizedError {
        case unsupportedURL, redirectRefused, authenticationRequired, accessRestricted
        case httpStatus(Stage, Int), responseTooLarge(Stage)
        case invalidWatchResponse, videoMismatch, noDeclaredCaptions, invalidCaptionTrack
        case invalidCaptions, noUsableCues, timedOut, network(Int)

        var errorDescription: String? {
            switch self {
            case .unsupportedURL: "A public HTTPS YouTube watch URL with one video ID is required."
            case .redirectRefused: "YouTube redirected; no redirected request was sent."
            case .authenticationRequired: "YouTube requires authentication or denied public access."
            case .accessRestricted: "YouTube did not expose a publicly playable response (possibly bot or access restrictions)."
            case .httpStatus(let stage, let code): "YouTube \(stage.rawValue) returned HTTP \(code)."
            case .responseTooLarge(let stage): "YouTube \(stage.rawValue) exceeded its download limit."
            case .invalidWatchResponse: "The public watch page did not contain a valid player response."
            case .videoMismatch: "The player response does not match the requested video."
            case .noDeclaredCaptions: "The public player response declares no caption tracks."
            case .invalidCaptionTrack: "The declared caption track is not a supported, video-bound public timedtext URL."
            case .invalidCaptions: "The caption response is not valid JSON3 caption data."
            case .noUsableCues: "The declared caption track returned no usable timed cues."
            case .timedOut: "The public YouTube caption read exceeded its time limit."
            case .network(let code): "The public YouTube request failed (network error \(code))."
            }
        }
    }

    private let protocolClasses: [URLProtocol.Type]
    private let timeLimit: TimeInterval

    init(protocolClasses: [URLProtocol.Type] = [], timeLimit: TimeInterval = Self.timeout) {
        precondition(timeLimit > 0 && timeLimit <= Self.timeout)
        self.protocolClasses = protocolClasses
        self.timeLimit = timeLimit
    }

    func read(url: URL) async throws -> Document {
        try Task.checkCancellation()
        let (sourceURL, videoID) = try Self.watchIdentity(url)
        let operation = YouTubeReadOperation(sourceURL: sourceURL, videoID: videoID,
                                            protocolClasses: protocolClasses, timeLimit: timeLimit)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { operation.start($0) }
        } onCancel: {
            operation.finish(.failure(CancellationError()))
        }
    }

    private static func watchIdentity(_ url: URL) throws -> (URL, String) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme?.lowercased() == "https", c.user == nil, c.password == nil, c.port == nil,
              ["www.youtube.com", "youtube.com", "m.youtube.com"].contains(c.host?.lowercased() ?? ""),
              c.percentEncodedPath == "/watch",
              let ids = c.queryItems?.filter({ $0.name == "v" }), ids.count == 1,
              let id = ids[0].value, id.count == 11,
              id.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }) else {
            throw Failure.unsupportedURL
        }
        return (URL(string: "https://www.youtube.com/watch?v=\(id)")!, id)
    }

    private struct Player: Decodable {
        struct Details: Decodable {
            let videoId: String
            let title: String?
            let author: String?
            let lengthSeconds: String?
        }
        struct Playability: Decodable { let status: String }
        struct Captions: Decodable {
            struct Tracks: Decodable { let captionTracks: [Track]? }
            let playerCaptionsTracklistRenderer: Tracks?
        }
        let videoDetails: Details?
        let playabilityStatus: Playability?
        let captions: Captions?
    }
    private struct Track: Decodable {
        let baseUrl: String
        let languageCode: String
        let kind: String?
    }
    struct Selection: Sendable {
        let url: URL
        let title: String?
        let channel: String?
        let duration: Double?
        let languageCode: String
        let isAutomatic: Bool
    }

    /// Reads only a JSON object assigned to the known player-response variable inside a script.
    /// Braces inside JSON strings are tracked; no script is evaluated or script URL fetched.
    static func selectTrack(data: Data, videoID: String) throws -> Selection {
        try Task.checkCancellation()
        guard data.count <= maximumWatchBytes, let html = String(data: data, encoding: .utf8) else {
            throw Failure.invalidWatchResponse
        }
        let scripts = try NSRegularExpression(pattern: #"<script\b[^>]*>([\s\S]*?)</script\s*>"#, options: .caseInsensitive)
        let assignment = try NSRegularExpression(pattern: #"(?:^|[;\n])\s*(?:(?:(?:var|let|const)\s+)?ytInitialPlayerResponse|window\s*\[\s*["']ytInitialPlayerResponse["']\s*\])\s*=\s*"#)
        var player: Player?
        for script in scripts.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            try Task.checkCancellation()
            guard let scriptRange = Range(script.range(at: 1), in: html) else { continue }
            let body = String(html[scriptRange])
            guard let match = assignment.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
                  let end = Range(match.range, in: body)?.upperBound else { continue }
            let bytes = Array(body[end...].utf8)
            guard bytes.first == 123 else { throw Failure.invalidWatchResponse }
            var depth = 0, quoted = false, escaped = false
            var objectEnd: Int?
            for (index, byte) in bytes.enumerated() {
                if index % 4096 == 0 { try Task.checkCancellation() }
                if quoted {
                    if escaped { escaped = false }
                    else if byte == 92 { escaped = true }
                    else if byte == 34 { quoted = false }
                } else if byte == 34 { quoted = true }
                else if byte == 123 { depth += 1 }
                else if byte == 125 {
                    depth -= 1
                    if depth == 0 { objectEnd = index + 1; break }
                }
            }
            guard let objectEnd, let decoded = try? JSONDecoder().decode(Player.self, from: Data(bytes[..<objectEnd])) else {
                throw Failure.invalidWatchResponse
            }
            player = decoded
            break
        }
        guard let player, let status = player.playabilityStatus?.status else { throw Failure.invalidWatchResponse }
        if status == "LOGIN_REQUIRED" { throw Failure.authenticationRequired }
        guard status == "OK" else { throw Failure.accessRestricted }
        guard let details = player.videoDetails, details.videoId == videoID else { throw Failure.videoMismatch }
        let tracks = player.captions?.playerCaptionsTracklistRenderer?.captionTracks ?? []
        guard !tracks.isEmpty else { throw Failure.noDeclaredCaptions }
        // Stable declared order within each rank; do not retry another track on failure.
        let track = tracks.first { $0.languageCode == "en" }
            ?? tracks.first { $0.languageCode.hasPrefix("en-") } ?? tracks[0]
        guard !track.languageCode.isEmpty, track.languageCode.count <= 64,
              track.languageCode.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }),
              var c = URLComponents(string: track.baseUrl), c.scheme == "https", c.host == "www.youtube.com",
              c.user == nil, c.password == nil, c.port == nil, c.fragment == nil,
              c.percentEncodedPath == "/api/timedtext", let items = c.queryItems,
              items.filter({ $0.name == "v" }).count == 1,
              items.first(where: { $0.name == "v" })?.value == videoID,
              !items.contains(where: { ["tlang", "pot", "poToken"].contains($0.name) }) else {
            throw Failure.invalidCaptionTrack
        }
        c.queryItems = items.filter { $0.name != "fmt" } + [URLQueryItem(name: "fmt", value: "json3")]
        guard let url = c.url else { throw Failure.invalidCaptionTrack }
        let seconds = details.lengthSeconds.flatMap(Double.init)
        let duration = seconds.flatMap { $0.isFinite && $0 >= 0 && $0 <= 1_000_000 ? $0 : nil }
        return Selection(url: url, title: cleanMetadata(details.title), channel: cleanMetadata(details.author),
                         duration: duration, languageCode: track.languageCode, isAutomatic: track.kind == "asr")
    }

    private struct JSON3: Decodable {
        struct Event: Decodable {
            struct Segment: Decodable { let utf8: String? }
            let tStartMs: Double?
            let dDurationMs: Double?
            let segs: [Segment]?
        }
        let events: [Event]
    }

    static func extract(data: Data, sourceURL: URL, videoID: String, selection: Selection) throws -> Document {
        try Task.checkCancellation()
        guard data.count <= maximumCaptionBytes, let json = try? JSONDecoder().decode(JSON3.self, from: data) else {
            throw Failure.invalidCaptions
        }
        var cues: [Cue] = [], characters = 0, truncated = false
        for event in json.events {
            try Task.checkCancellation()
            guard let segments = event.segs, let ms = event.tStartMs, let duration = event.dDurationMs,
                  ms.isFinite, duration.isFinite, ms >= 0, duration >= 0,
                  (ms + duration).isFinite, ms + duration <= 1_000_000_000 else { continue }
            let text = sanitize(segments.compactMap(\.utf8).joined())
            guard !text.isEmpty else { continue }
            guard cues.count < maximumCues, characters < maximumCharacters else { truncated = true; break }
            let bounded = String(text.prefix(min(maximumCueCharacters, maximumCharacters - characters)))
            if bounded.count < text.count { truncated = true }
            characters += bounded.count
            cues.append(Cue(start: ms / 1000, end: (ms + duration) / 1000, text: bounded))
        }
        guard !cues.isEmpty else { throw Failure.noUsableCues }
        // Preserve declared order for equal starts, including rolling/overlapping ASR events.
        cues = cues.enumerated().sorted { $0.element.start == $1.element.start ? $0.offset < $1.offset : $0.element.start < $1.element.start }.map(\.element)
        return Document(sourceURL: sourceURL, videoID: videoID, title: selection.title, channel: selection.channel,
                        duration: selection.duration, languageCode: selection.languageCode, isAutomatic: selection.isAutomatic,
                        cues: cues, characters: characters, truncated: truncated)
    }

    private static func cleanMetadata(_ value: String?) -> String? {
        guard let value else { return nil }
        let text = String(sanitize(value).prefix(512))
        return text.isEmpty ? nil : text
    }

    private static func sanitize(_ value: String) -> String {
        let noTags = value.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        let decoded = noTags.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
        let scalars = decoded.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) || $0 == "\n" || $0 == "\t"
        }.filter { ![0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069].contains($0.value) }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// One session and deadline span both GETs and parsing. Mutable state is lock-protected;
/// completion cancels transport and parsing without waiting for synchronous JSON decoding.
private final class YouTubeReadOperation: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    typealias Reader = PublicYouTubeCaptionsReader
    private let lock = NSLock()
    private let sourceURL: URL
    private let videoID: String
    private let protocolClasses: [URLProtocol.Type]
    private let timeLimit: TimeInterval
    private var continuation: CheckedContinuation<Reader.Document, any Error>?
    private var result: Result<Reader.Document, any Error>?
    private var session: URLSession?
    private var timer: DispatchWorkItem?
    private var parsing: Task<Void, Never>?
    private var stage: Reader.Stage = .watch
    private var selection: Reader.Selection?
    private var data = Data()

    init(sourceURL: URL, videoID: String, protocolClasses: [URLProtocol.Type], timeLimit: TimeInterval) {
        self.sourceURL = sourceURL; self.videoID = videoID
        self.protocolClasses = protocolClasses; self.timeLimit = timeLimit
    }

    func start(_ continuation: CheckedContinuation<Reader.Document, any Error>) {
        lock.lock()
        if let result { lock.unlock(); continuation.resume(with: result); return }
        self.continuation = continuation
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = timeLimit
        config.timeoutIntervalForResource = timeLimit
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        if !protocolClasses.isEmpty { config.protocolClasses = protocolClasses }
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let timer = DispatchWorkItem { [weak self] in self?.finish(.failure(Reader.Failure.timedOut)) }
        self.timer = timer
        DispatchQueue.global().asyncAfter(deadline: .now() + timeLimit, execute: timer)
        request(sourceURL, accept: "text/html")
        lock.unlock()
    }

    /// Caller holds lock. Only watchIdentity/selectTrack-validated addresses reach this seam.
    private func request(_ url: URL, accept: String) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeLimit)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue(accept, forHTTPHeaderField: "Accept")
        session?.dataTask(with: request).resume()
    }

    func finish(_ result: Result<Reader.Document, any Error>) {
        lock.lock()
        guard self.result == nil else { lock.unlock(); return }
        self.result = result
        let continuation = self.continuation; self.continuation = nil
        let session = self.session; self.session = nil
        timer?.cancel(); timer = nil
        parsing?.cancel(); parsing = nil
        data = Data()
        lock.unlock()
        session?.invalidateAndCancel()
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
        finish(.failure(Reader.Failure.redirectRefused))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            finish(.failure(Reader.Failure.authenticationRequired))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let failure: Reader.Failure? = lock.withLock {
            guard result == nil else { return .invalidWatchResponse }
            guard let http = response as? HTTPURLResponse else { return stage == .watch ? .invalidWatchResponse : .invalidCaptions }
            switch http.statusCode {
            case 200:
                let limit = stage == .watch ? Reader.maximumWatchBytes : Reader.maximumCaptionBytes
                return response.expectedContentLength > limit ? .responseTooLarge(stage) : nil
            case 300..<400: return .redirectRefused
            case 401, 403, 407: return .authenticationRequired
            default: return .httpStatus(stage, http.statusCode)
            }
        }
        completionHandler(failure == nil ? .allow : .cancel)
        if let failure { finish(.failure(failure)) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        let failure: Reader.Failure? = lock.withLock {
            guard result == nil else { return nil }
            let limit = stage == .watch ? Reader.maximumWatchBytes : Reader.maximumCaptionBytes
            guard chunk.count <= limit - data.count else { return .responseTooLarge(stage) }
            data.append(chunk)
            return nil
        }
        if let failure { finish(.failure(failure)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error {
            let code = (error as NSError).code
            finish(.failure(code == NSURLErrorTimedOut ? Reader.Failure.timedOut : .network(code)))
            return
        }
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        let bytes = data; data = Data()
        let currentSelection = selection
        parsing = Task.detached(priority: .userInitiated) { [self] in
            do {
                if let currentSelection {
                    let document = try Reader.extract(data: bytes, sourceURL: sourceURL, videoID: videoID, selection: currentSelection)
                    try Task.checkCancellation()
                    finish(.success(document))
                } else {
                    let selected = try Reader.selectTrack(data: bytes, videoID: videoID)
                    try Task.checkCancellation()
                    lock.withLock {
                        guard result == nil else { return }
                        selection = selected; stage = .captions
                        request(selected.url, accept: "application/json")
                    }
                }
            } catch { finish(.failure(error)) }
        }
        lock.unlock()
    }
}
