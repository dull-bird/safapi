import Foundation

public struct DecisionStatus: Codable, Equatable, Sendable {
    public struct Check: Codable, Equatable, Sendable {
        public let status: String
        public let called: Bool
        public let errorCode: String?
        public let elapsedMs: Int?
        public let tokens: Int?
        public let testedAt: String?
    }
    public let moduleLoaded: Bool
    public let provider: String
    public let model: String
    public let keyConfigured: Bool
    public let attempts: Int
    public let maxAttempts: Int
    public let last: Check?
    public static func decode(_ data: Data) throws -> Self {
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.moduleLoaded, value.provider == "openai-decision", value.model == "gpt-6-luna",
              value.attempts >= 0, value.attempts <= 20, value.maxAttempts == 20 else { throw CocoaError(.coderInvalidValue) }
        return value
    }
    public var summary: String {
        if let last {
            if last.status == "ok", last.called { return "连接正常，\(String(format: "%.2f", Double(last.elapsedMs ?? 0) / 1000))秒" }
            switch last.errorCode {
            case "missing_key": return "还没有配置密钥"
            case "authentication_failed": return "密钥未通过验证，请检查后再试"
            case "quota_or_billing": return "API额度或计费受限，请检查独立账户"
            case "timeout": return "连接超时，稍后可手动再试"
            case "invalid_answer": return "服务返回了异常测试结果"
            case "save_failed": return "密钥未能保存，请检查输入与凭据存储"
            case "call_limit": return "本次运行的测试次数已用完"
            case "busy": return "正在测试连接"
            default: if last.status == "error" { return "连接失败，可检查网络后再试" }
            }
        }
        return keyConfigured ? "密钥已配置，连接尚未测试" : "还没有配置密钥"
    }
}
