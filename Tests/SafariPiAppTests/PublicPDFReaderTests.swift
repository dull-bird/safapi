import CoreGraphics
import CoreText
import Foundation
import PDFKit
import SafariPiCore
import Testing
@testable import SafariPiApp

private final class PDFProtocolFixture: URLProtocol, @unchecked Sendable {
    struct Response: Sendable {
        var status = 200
        var data = Data()
        var contentLength: Int? = nil
        var stalls = false
        var redirect = false
    }
    final class Store: @unchecked Sendable {
        let lock = NSLock()
        var responses: [URL: Response] = [:]
        var requests: [URLRequest] = []
        var stopped: Set<URL> = []
        func register(_ response: Response, url: URL? = nil) -> URL {
            lock.withLock {
                let url = url ?? URL(string: "https://pdf-fixture.example/\(UUID().uuidString).pdf")!
                responses[url] = response
                return url
            }
        }
        func calls(_ url: URL) -> [URLRequest] { lock.withLock { requests.filter { $0.url == url } } }
        func didStop(_ url: URL) -> Bool { lock.withLock { stopped.contains(url) } }
    }
    static let store = Store()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let fixture = Self.store.lock.withLock {
            Self.store.requests.append(request)
            return Self.store.responses[request.url!]!
        }
        guard !fixture.stalls else { return }
        var headers = ["Content-Type": "application/pdf"]
        if let length = fixture.contentLength { headers["Content-Length"] = String(length) }
        if fixture.redirect {
            let response = HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: nil,
                                           headerFields: ["Location": "https://must-not-be-requested.example/other.pdf"])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: "https://must-not-be-requested.example/other.pdf")!), redirectResponse: response)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: fixture.status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // Deliberately omit Content-Length by default and deliver bounded chunks, not one giant buffer.
        var offset = 0
        while offset < fixture.data.count {
            let end = min(offset + 64 * 1_024, fixture.data.count)
            client?.urlProtocol(self, didLoad: fixture.data.subdata(in: offset..<end))
            offset = end
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {
        _ = Self.store.lock.withLock { Self.store.stopped.insert(request.url!) }
    }
}

struct PublicPDFReaderTests {
    private var reader: PublicPDFReader { PublicPDFReader(protocolClasses: [PDFProtocolFixture.self]) }

    private func pdf(_ pages: [String], title: String = "Synthetic PDF fixture", encrypted: Bool = false) -> Data {
        let data = NSMutableData()
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        var box = CGRect(x: 0, y: 0, width: 100_000, height: 40_000)
        var info: [CFString: Any] = [kCGPDFContextTitle: title]
        if encrypted {
            info[kCGPDFContextOwnerPassword] = "owner-fixture"
            info[kCGPDFContextUserPassword] = "user-fixture"
        }
        let context = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary)!
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        for page in pages {
            context.beginPDFPage(nil)
            for (index, text) in page.components(separatedBy: "\n").enumerated() {
                context.textPosition = CGPoint(x: 20, y: 39_960 - index * 16)
                let attributed = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    @Test func extractsMetadataAndOriginalPageIndicesWithOneGET() async throws {
        let url = PDFProtocolFixture.store.register(.init(data: pdf(["", "Hello public PDF\nSecond line", "Final page"])))
        let document = try await reader.read(url: url)
        #expect(document.sourceURL == url)
        #expect(document.title == "Synthetic PDF fixture")
        #expect(document.pageCount == 3)
        #expect(document.blocks.map(\.page) == [2, 2, 3])
        #expect(document.blocks.map(\.text) == ["Hello public PDF", "Second line", "Final page"])
        #expect(document.characters == document.blocks.reduce(0) { $0 + $1.text.count })
        #expect(!document.truncated && document.excerpt.contains("Hello public PDF"))
        let calls = PDFProtocolFixture.store.calls(url)
        #expect(calls.count == 1 && calls.first?.httpMethod == "GET")
        #expect(calls.first?.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(calls.first?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func extensionlessArxivURLUsesPublicPDFExtractionAndPageAttributedContext() async throws {
        let url = PDFProtocolFixture.store.register(.init(data: pdf(["Arxiv paper body", "Second page evidence"])),
            url: URL(string: "https://arxiv.org/pdf/2310.15008")!)
        #expect(CompanionPrivacy.looksLikePDFURL(url.absoluteString))
        let document = try await reader.read(url: url)
        let context = PublicPDFContext.preparation(document)
        #expect(context["kind"] as? String == "pdf")
        #expect(context["url"] as? String == url.absoluteString)
        let blocks = try #require(context["blocks"] as? [[String: Any]])
        #expect(blocks.map { $0["page"] as? Int } == [1, 2])
        #expect(blocks.last?["sourceURL"] as? String == "https://arxiv.org/pdf/2310.15008#page=2")
        #expect(blocks.allSatisfy { $0["elementId"] == nil })
        #expect(PDFProtocolFixture.store.calls(url).count == 1)
    }

    @Test func contextAdaptersKeepPageAttributionTruncationAndDoNotInventDOMTargets() throws {
        let doc = try PublicPDFReader.extract(data: pdf(["", "Real page two"]), sourceURL: URL(string: "https://example.com/paper.pdf")!)
        let preparation = PublicPDFContext.preparation(doc)
        #expect(preparation["kind"] as? String == "pdf")
        let blocks = preparation["blocks"] as! [[String: Any]]
        #expect(blocks.first?["page"] as? Int == 2)
        #expect(blocks.first?["sourceURL"] as? String == "https://example.com/paper.pdf#page=2")
        #expect(blocks.first?["elementId"] == nil)
        #expect(preparation["fields"] as? [String] == [])
        let partial = PublicPDFReader.Document(sourceURL: doc.sourceURL, title: doc.title, pageCount: doc.pageCount,
            blocks: doc.blocks, characters: doc.characters, truncated: true, excerpt: doc.excerpt)
        let content = PublicPDFContext.pageContent(partial, windowID: 3, tabIndex: 2, maxChars: 12000)
        #expect(content.truncated && content.selectionText.isEmpty)
        #expect(content.excerptText.contains("[PDF 第 2 页] Real page two"))
    }

    @Test func rejectsNonPublicOrNonHTTPSBeforeTransport() async {
        for raw in ["http://example.com/a.pdf", "file:///tmp/a.pdf", "https://localhost/a.pdf",
                    "https://127.0.0.1/a.pdf", "https://[::1]/a.pdf", "https://host.local/a.pdf",
                    "https://user:password@example.com/a.pdf"] {
            let url = URL(string: raw)!
            await #expect(throws: PublicPDFReader.Failure.unsupportedURL) { try await reader.read(url: url) }
            #expect(PDFProtocolFixture.store.calls(url).isEmpty)
        }
    }

    @Test func truthfulHTTPAndInvalidDocumentFailuresDoNotRetry() async {
        let cases: [(PDFProtocolFixture.Response, PublicPDFReader.Failure)] = [
            (.init(status: 401), .authenticationRequired),
            (.init(status: 403), .authenticationRequired),
            (.init(status: 404), .httpStatus(404)),
            (.init(status: 302), .redirectRefused),
            (.init(data: Data("<html>Sign in</html>".utf8)), .invalidPDF),
            (.init(data: Data("%PDF-not-a-document".utf8)), .invalidPDF),
            (.init(data: Data()), .invalidPDF),
            (.init(data: pdf([""])), .noExtractableText),
            (.init(data: pdf(["Secret"], encrypted: true)), .encryptedPDF)
        ]
        for (response, failure) in cases {
            let url = PDFProtocolFixture.store.register(response)
            await #expect(throws: failure) { try await reader.read(url: url) }
            #expect(PDFProtocolFixture.store.calls(url).count == 1)
        }
    }

    @Test func redirectDelegateNeverFollowsTarget() async {
        let url = PDFProtocolFixture.store.register(.init(redirect: true))
        await #expect(throws: PublicPDFReader.Failure.redirectRefused) { try await reader.read(url: url) }
        #expect(PDFProtocolFixture.store.calls(url).count == 1)
        #expect(PDFProtocolFixture.store.calls(URL(string: "https://must-not-be-requested.example/other.pdf")!).isEmpty)
    }

    @Test func enforcesDeclaredAndUnknownLengthByteLimits() async {
        let declared = PDFProtocolFixture.store.register(.init(contentLength: PublicPDFReader.maximumBytes + 1))
        await #expect(throws: PublicPDFReader.Failure.responseTooLarge) { try await reader.read(url: declared) }
        var oversized = Data("%PDF-".utf8)
        oversized.append(Data(repeating: 32, count: PublicPDFReader.maximumBytes))
        let unknown = PDFProtocolFixture.store.register(.init(data: oversized))
        await #expect(throws: PublicPDFReader.Failure.responseTooLarge) { try await reader.read(url: unknown) }
        #expect(PDFProtocolFixture.store.calls(unknown).count == 1)
    }

    @Test func splitsLongBlocksWithoutSilentLossAndCapsCharacters() throws {
        let url = URL(string: "https://example.com/fixture.pdf")!
        let longLine = String(repeating: "a", count: 6_100)
        let split = try PublicPDFReader.extract(data: pdf([longLine]), sourceURL: url)
        #expect(split.blocks.map { $0.text.count } == [6_000, 100])
        #expect(split.characters == 6_100 && !split.truncated)
        let capped = try PublicPDFReader.extract(data: pdf([Array(repeating: longLine, count: 18).joined(separator: "\n")]), sourceURL: url)
        #expect(capped.characters == PublicPDFReader.maximumCharacters && capped.truncated)
        #expect(capped.blocks.allSatisfy { $0.text.count <= 6_000 && $0.page == 1 })
        #expect(capped.excerpt.count <= 1_200)
    }

    @Test func blockLimitReportsTruncationAndKeepsPageNumbers() throws {
        let url = URL(string: "https://example.com/fixture.pdf")!
        let lines = Array(repeating: "x", count: 601).joined(separator: "\n")
        let document = try PublicPDFReader.extract(data: pdf([lines, "", lines]), sourceURL: url)
        #expect(document.blocks.count == 1_200 && document.truncated)
        #expect(document.pageCount == 3 && document.blocks.last?.page == 3)
        let exact = try PublicPDFReader.extract(data: pdf([Array(repeating: "x", count: 1_200).joined(separator: "\n")]), sourceURL: url)
        #expect(exact.blocks.count == 1_200 && !exact.truncated)
    }

    @Test func totalTimeoutAndCancellationStopStalledDownloads() async throws {
        let timeoutURL = PDFProtocolFixture.store.register(.init(stalls: true))
        let shortReader = PublicPDFReader(protocolClasses: [PDFProtocolFixture.self], timeLimit: 0.1)
        let started = ContinuousClock.now
        await #expect(throws: PublicPDFReader.Failure.timedOut) { try await shortReader.read(url: timeoutURL) }
        #expect(started.duration(to: .now) < .seconds(2))
        let cancelURL = PDFProtocolFixture.store.register(.init(stalls: true))
        let task = Task { try await reader.read(url: cancelURL) }
        for _ in 0..<1_000 where PDFProtocolFixture.store.calls(cancelURL).isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        #expect(!PDFProtocolFixture.store.calls(cancelURL).isEmpty)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        for _ in 0..<100 where !PDFProtocolFixture.store.didStop(cancelURL) { try await Task.sleep(for: .milliseconds(1)) }
        #expect(PDFProtocolFixture.store.didStop(cancelURL))
        #expect(PDFProtocolFixture.store.calls(cancelURL).count == 1)
    }

    /// A separate opt-in for the user's exact arXiv example; no Safari or model calls.
    @Test func authorizedArxivLiveVerification() async throws {
        guard ProcessInfo.processInfo.environment["SAFAPI_VERIFY_ARXIV_PDF"] == "1" else { return }
        let url = URL(string: "https://arxiv.org/pdf/2310.15008")!
        let document = try await PublicPDFReader().read(url: url)
        print("ARXIV_PDF_VERIFICATION title=\(document.title.debugDescription) pages=\(document.pageCount) characters=\(document.characters) blocks=\(document.blocks.count) truncated=\(document.truncated)")
        #expect(CompanionPrivacy.looksLikePDFURL(url.absoluteString))
        #expect(document.sourceURL == url && document.pageCount > 0 && document.characters > 0)
        #expect(document.characters <= 100_000 && document.blocks.count <= 1_200)
        #expect(document.blocks.allSatisfy { (1...document.pageCount).contains($0.page) && $0.text.count <= 6_000 })
        let context = PublicPDFContext.preparation(document)
        #expect(context["kind"] as? String == "pdf" && context["url"] as? String == url.absoluteString)
        #expect((context["blocks"] as? [[String: Any]])?.isEmpty == false)
    }

    /// Opt-in only: the exact single GET authorized for this implementation verification.
    @Test func authorizedLiveVerification() async throws {
        guard ProcessInfo.processInfo.environment["SAFAPI_VERIFY_PUBLIC_PDF"] == "1" else { return }
        let url = URL(string: "https://www.eecs.tufts.edu/~dvotipka/files/papers/VotipkaGhidraEuroSP2021.pdf")!
        let document = try await PublicPDFReader().read(url: url)
        print("PUBLIC_PDF_VERIFICATION title=\(document.title.debugDescription) pages=\(document.pageCount) characters=\(document.characters) blocks=\(document.blocks.count) truncated=\(document.truncated) largestBlock=\(document.blocks.map { $0.text.count }.max() ?? 0)")
        #expect(document.sourceURL == url && document.pageCount > 0 && document.characters > 0)
        #expect(document.characters <= 100_000 && document.blocks.count <= 1_200)
        #expect(document.blocks.allSatisfy { $0.text.count <= 6_000 })
    }
}
