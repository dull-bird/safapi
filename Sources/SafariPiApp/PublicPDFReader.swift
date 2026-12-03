import Foundation
import PDFKit
import SafariPiCore

/// One explicitly authorized public HTTPS GET, followed by local PDFKit text extraction.
/// No OCR, browser session, persistent storage, redirects, authentication, or retry.
struct PublicPDFReader: Sendable {
    static let maximumBytes = 25 * 1_024 * 1_024
    static let maximumCharacters = 100_000
    static let maximumBlocks = 1_200
    static let maximumBlockCharacters = 6_000
    static let timeout: TimeInterval = 15

    struct Block: Equatable, Sendable, Codable {
        /// One-based index in the original PDF, including preceding blank pages.
        let page: Int
        let text: String
    }

    struct Document: Equatable, Sendable, Codable {
        let sourceURL: URL
        let title: String
        let pageCount: Int
        let blocks: [Block]
        /// Count of Swift Characters in block text (not bytes or separator characters).
        let characters: Int
        let truncated: Bool
        let excerpt: String
    }

    enum Failure: Error, Equatable, Sendable, LocalizedError {
        case unsupportedURL, redirectRefused, authenticationRequired
        case httpStatus(Int), responseTooLarge, invalidPDF, encryptedPDF, noExtractableText
        case timedOut, network(Int)

        var errorDescription: String? {
            switch self {
            case .unsupportedURL: "Only public HTTPS URLs without credentials are supported."
            case .redirectRefused: "The PDF request redirected; no redirected request was sent."
            case .authenticationRequired: "The PDF requires authentication or access was denied."
            case .httpStatus(let status): "The PDF server returned HTTP \(status)."
            case .responseTooLarge: "The PDF exceeds the 25 MiB download limit."
            case .invalidPDF: "The response is not a valid PDF."
            case .encryptedPDF: "Encrypted PDFs are not supported."
            case .noExtractableText: "The PDF has no extractable text; it may be scanned. OCR was not attempted."
            case .timedOut: "The PDF read exceeded its time limit."
            case .network(let code): "The PDF request failed (network error \(code))."
            }
        }
    }

    private let protocolClasses: [URLProtocol.Type]
    private let timeLimit: TimeInterval

    /// Protocol injection is for deterministic tests; production uses the default system HTTPS transport.
    init(protocolClasses: [URLProtocol.Type] = [], timeLimit: TimeInterval = Self.timeout) {
        precondition(timeLimit > 0 && timeLimit <= Self.timeout)
        self.protocolClasses = protocolClasses
        self.timeLimit = timeLimit
    }

    func read(url: URL) async throws -> Document {
        try Task.checkCancellation()
        guard url.scheme?.lowercased() == "https",
              SafariBrowserPolicy.publicWebURL(url.absoluteString) != nil else {
            throw Failure.unsupportedURL
        }
        let operation = PDFReadOperation(url: url, protocolClasses: protocolClasses, timeLimit: timeLimit)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { operation.start($0) }
        } onCancel: {
            operation.finish(.failure(CancellationError()))
        }
    }

    // Called only by the detached extraction task (or directly by synthetic-fixture tests).
    static func extract(data: Data, sourceURL: URL) throws -> Document {
        try Task.checkCancellation()
        guard data.starts(with: Data("%PDF-".utf8)), let pdf = PDFDocument(data: data), pdf.pageCount > 0 else {
            throw Failure.invalidPDF
        }
        guard !pdf.isEncrypted else { throw Failure.encryptedPDF }
        var blocks: [Block] = []
        var characters = 0
        var truncated = false
        pages: for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            guard let page = pdf.page(at: index) else { throw Failure.invalidPDF }
            let text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // Keep original page attribution; split long lines rather than silently dropping their tails.
            for line in text.split(whereSeparator: { $0.isNewline }) {
                var remaining = line.trimmingCharacters(in: .whitespacesAndNewlines)[...]
                while !remaining.isEmpty {
                    try Task.checkCancellation()
                    guard blocks.count < maximumBlocks, characters < maximumCharacters else {
                        truncated = true
                        break pages
                    }
                    let end = remaining.index(remaining.startIndex,
                        offsetBy: min(maximumBlockCharacters, maximumCharacters - characters),
                        limitedBy: remaining.endIndex) ?? remaining.endIndex
                    let chunk = String(remaining[..<end])
                    blocks.append(Block(page: index + 1, text: chunk))
                    characters += chunk.count
                    remaining = remaining[end...]
                }
            }
        }
        guard !blocks.isEmpty else { throw Failure.noExtractableText }
        let metadataTitle = (pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = String((metadataTitle.isEmpty ? sourceURL.lastPathComponent : metadataTitle).prefix(512))
        return Document(sourceURL: sourceURL, title: title, pageCount: pdf.pageCount, blocks: blocks,
                        characters: characters, truncated: truncated,
                        excerpt: String(blocks.map(\.text).joined(separator: "\n").prefix(1_200)))
    }
}

/// All mutable state is protected by lock, including races between cancellation, timeout,
/// delegate callbacks and detached extraction. Completion never waits for a synchronous PDFKit call.
private final class PDFReadOperation: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let url: URL
    private let protocolClasses: [URLProtocol.Type]
    private let timeLimit: TimeInterval
    private var continuation: CheckedContinuation<PublicPDFReader.Document, any Error>?
    private var result: Result<PublicPDFReader.Document, any Error>?
    private var session: URLSession?
    private var timer: DispatchWorkItem?
    private var extraction: Task<Void, Never>?
    private var data = Data()

    init(url: URL, protocolClasses: [URLProtocol.Type], timeLimit: TimeInterval) {
        self.url = url; self.protocolClasses = protocolClasses; self.timeLimit = timeLimit
    }

    func start(_ continuation: CheckedContinuation<PublicPDFReader.Document, any Error>) {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(with: result)
            return
        }
        self.continuation = continuation
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = timeLimit
        configuration.timeoutIntervalForResource = timeLimit
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        if !protocolClasses.isEmpty { configuration.protocolClasses = protocolClasses }
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session
        let timer = DispatchWorkItem { [weak self] in self?.finish(.failure(PublicPDFReader.Failure.timedOut)) }
        self.timer = timer
        DispatchQueue.global().asyncAfter(deadline: .now() + timeLimit, execute: timer)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeLimit)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("application/pdf", forHTTPHeaderField: "Accept")
        session.dataTask(with: request).resume()
        lock.unlock()
    }

    func finish(_ result: Result<PublicPDFReader.Document, any Error>) {
        lock.lock()
        guard self.result == nil else { lock.unlock(); return }
        self.result = result
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        timer?.cancel(); timer = nil
        extraction?.cancel(); extraction = nil
        data = Data()
        lock.unlock()
        session?.invalidateAndCancel()
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
        finish(.failure(PublicPDFReader.Failure.redirectRefused))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            finish(.failure(PublicPDFReader.Failure.authenticationRequired))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let failure: PublicPDFReader.Failure?
        if let http = response as? HTTPURLResponse {
            switch http.statusCode {
            case 200:
                failure = response.expectedContentLength > PublicPDFReader.maximumBytes ? .responseTooLarge : nil
            case 300..<400: failure = .redirectRefused
            case 401, 403, 407: failure = .authenticationRequired
            default: failure = .httpStatus(http.statusCode)
            }
        } else { failure = .invalidPDF }
        completionHandler(failure == nil ? .allow : .cancel)
        if let failure { finish(.failure(failure)) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        let failure: PublicPDFReader.Failure? = lock.withLock {
            guard result == nil else { return nil }
            guard chunk.count <= PublicPDFReader.maximumBytes - data.count else { return .responseTooLarge }
            data.append(chunk)
            if data.count >= 5 && !data.starts(with: Data("%PDF-".utf8)) { return .invalidPDF }
            return nil
        }
        if let failure { finish(.failure(failure)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error {
            let code = (error as NSError).code
            finish(.failure(code == NSURLErrorTimedOut ? PublicPDFReader.Failure.timedOut : .network(code)))
            return
        }
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        let bytes = data
        data = Data()
        extraction = Task.detached(priority: .userInitiated) { [self, url] in
            do { finish(.success(try PublicPDFReader.extract(data: bytes, sourceURL: url))) }
            catch { finish(.failure(error)) }
        }
        lock.unlock()
    }
}
