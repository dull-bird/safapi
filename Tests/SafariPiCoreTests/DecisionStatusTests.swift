import Foundation
import Testing
@testable import SafariPiCore

struct DecisionStatusTests {
    private func status(last: String = "null", provider: String = "openai-decision") -> Data {
        Data("""
        {"moduleLoaded":true,"provider":"\(provider)","model":"gpt-6-luna","keyConfigured":true,"attempts":1,"maxAttempts":20,"last":\(last)}
        """.utf8)
    }
    @Test func credentialPresenceIsNotConnectionProof() throws {
        let saved = try DecisionStatus.decode(status())
        #expect(saved.summary == "密钥已配置，连接尚未测试")
        let success = try DecisionStatus.decode(status(last: #"{"status":"ok","called":true,"elapsedMs":1555}"#))
        #expect(success.summary == "连接正常，1.55秒")
        let skipped = try DecisionStatus.decode(status(last: #"{"status":"skipped","called":false,"errorCode":"missing_key"}"#))
        #expect(skipped.summary == "还没有配置密钥")
    }
    @Test func unknownProvidersAndInvalidBudgetsAreRejected() {
        #expect(throws: (any Error).self) { try DecisionStatus.decode(status(provider: "openai")) }
        let invalid = String(decoding: status(), as: UTF8.self).replacingOccurrences(of: #""maxAttempts":20"#, with: #""maxAttempts":999"#)
        #expect(throws: (any Error).self) { try DecisionStatus.decode(Data(invalid.utf8)) }
    }
}
