import Foundation
import Testing
@testable import SafariPiCore

struct PiRpcProtocolTests {
    @Test func jsonlLineSplitterHandlesChunkBoundariesCRLFAndUnicodeSeparators() {
        var splitter = JsonlLineSplitter()

        // Split mid-UTF8-sequence and mid-JSON line; include literal U+2028/U+2029 inside JSON string and CRLF.
        let full = "{\"a\":\"行1\u{2028}行2\u{2029}测试\"}\r\n\n{\"b\":2}\n{\"c\":3}"
        let data = Data(full.utf8)

        var collected: [String] = []
        let chunkSizes = [3, 5, 7, 11, 20]
        var offset = 0
        var chunkIdx = 0
        while offset < data.count {
            let len = min(chunkSizes[chunkIdx % chunkSizes.count], data.count - offset)
            let slice = Data(data[offset..<(offset + len)])
            for lineData in splitter.append(slice) {
                collected.append(String(data: lineData, encoding: .utf8) ?? "")
            }
            offset += len
            chunkIdx += 1
        }

        #expect(collected.count == 2)
        #expect(collected[0] == "{\"a\":\"行1\u{2028}行2\u{2029}测试\"}")
        #expect(collected[1] == "{\"b\":2}")

        let trailing = splitter.flushRemaining()
        #expect(trailing.flatMap { String(data: $0, encoding: .utf8) } == "{\"c\":3}")
        #expect(splitter.flushRemaining() == nil)
    }

    @Test func newSessionSuccessIsNotTheSameAsAppliedReplacement() throws {
        let cancelledLine = Data(#"{"id":"n","type":"response","command":"new_session","success":true,"data":{"cancelled":true}}"#.utf8)
        guard case .response(let response) = try PiRpcParser.parseLine(cancelledLine) else { Issue.record("Missing response"); return }
        #expect(response.success)
        #expect(try PiRpcParser.decodeNewSessionResult(from: #require(response.dataJSON)).cancelled)
        #expect(try !PiRpcParser.decodeNewSessionResult(from: Data(#"{"cancelled":false}"#.utf8)).cancelled)
    }
    @Test func malformedReplacementConfirmationFailsClosed() {
        for value in [#"{}"#, #"{"cancelled":null}"#, #"{"cancelled":"false"}"#, #"{"cancelled":0}"#] {
            #expect(throws: (any Error).self) { try PiRpcParser.decodeNewSessionResult(from: Data(value.utf8)) }
        }
    }

    @Test func encoderProducesSingleLineJSONWithTrailingLF() throws {
        let promptLine = try PiRpcEncoder.prompt(
            id: "req-1",
            message: "Line 1\nLine 2",
            streamingBehavior: .steer
        )
        #expect(promptLine.last == 0x0A)
        let withoutLF = promptLine.dropLast()
        #expect(!withoutLF.contains(0x0A))

        let decoded = try JSONSerialization.jsonObject(with: Data(withoutLF)) as? [String: Any]
        #expect(decoded?["id"] as? String == "req-1")
        #expect(decoded?["type"] as? String == "prompt")
        #expect(decoded?["message"] as? String == "Line 1\nLine 2")
        #expect(decoded?["streamingBehavior"] as? String == "steer")

        let modelCmd = try PiRpcEncoder.setModel(id: "req-2", provider: "anthropic", modelId: "claude-sonnet-4")
        let modelObj = try JSONSerialization.jsonObject(with: Data(modelCmd.dropLast())) as? [String: Any]
        #expect(modelObj?["type"] as? String == "set_model")
        #expect(modelObj?["provider"] as? String == "anthropic")
        #expect(modelObj?["modelId"] as? String == "claude-sonnet-4")

        let uiCancel = try PiRpcEncoder.extensionUICancelResponse(id: "ui-9")
        let uiObj = try JSONSerialization.jsonObject(with: Data(uiCancel.dropLast())) as? [String: Any]
        #expect(uiObj?["type"] as? String == "extension_ui_response")
        #expect(uiObj?["cancelled"] as? Bool == true)
    }

    @Test func parserDecodesResponsesEventsAndUnknownTypes() throws {
        let stateLine = """
        {"id":"smoke-1","type":"response","command":"get_state","success":true,"data":{"model":{"id":"claude-sonnet-4","name":"Claude Sonnet 4","provider":"anthropic","reasoning":true,"contextWindow":200000},"thinkingLevel":"medium","isStreaming":false,"isCompacting":false,"sessionId":"abc","messageCount":2,"pendingMessageCount":0}}
        """
        guard case .response(let stateResp) = try PiRpcParser.parseLine(Data(stateLine.utf8)) else {
            Issue.record("Expected response")
            return
        }
        #expect(stateResp.id == "smoke-1")
        #expect(stateResp.success == true)
        let state = try PiRpcParser.decodeState(from: #require(stateResp.dataJSON))
        #expect(state.model?.provider == "anthropic")
        #expect(state.model?.displayName == "Claude Sonnet 4")
        #expect(state.thinkingLevel == "medium")
        #expect(state.messageCount == 2)

        let modelsLine = """
        {"id":"m-1","type":"response","command":"get_available_models","success":true,"data":{"models":[{"id":"gpt-5","name":"GPT-5","provider":"openai","reasoning":true}]}}
        """
        if case .response(let mResp) = try PiRpcParser.parseLine(Data(modelsLine.utf8)) {
            let models = try PiRpcParser.decodeAvailableModels(from: #require(mResp.dataJSON))
            #expect(models.count == 1)
            #expect(models[0].qualifiedKey == "openai/gpt-5")
        } else {
            Issue.record("Expected models response")
        }

        let statsLine = """
        {"id":"s-1","type":"response","command":"get_session_stats","success":true,"data":{"userMessages":1,"assistantMessages":1,"toolCalls":2,"tokens":{"total":1500},"cost":0.02,"contextUsage":{"tokens":1500,"contextWindow":200000,"percent":0.75}}}
        """
        if case .response(let sResp) = try PiRpcParser.parseLine(Data(statsLine.utf8)) {
            let stats = try PiRpcParser.decodeSessionStats(from: #require(sResp.dataJSON))
            #expect(stats.totalTokens == 1500)
            #expect(stats.contextUsage?.percent == 0.75)
        } else {
            Issue.record("Expected stats response")
        }

        let deltaLine = """
        {"type":"message_update","usage":{"input":10,"output":2,"cacheRead":0,"cacheWrite":0,"totalTokens":12,"cost":{"total":0.001}},"assistantMessageEvent":{"type":"text_delta","contentIndex":0,"delta":"Hello"}}
        """
        if case .messageUpdate(let delta, let usage) = try PiRpcParser.parseLine(Data(deltaLine.utf8)) {
            #expect(delta == .textDelta(contentIndex: 0, delta: "Hello"))
            #expect(usage?.totalTokens == 12)
        } else {
            Issue.record("Expected message_update")
        }

        let toolEndLine = """
        {"type":"tool_execution_end","toolCallId":"call_1","toolName":"bash","result":{"content":[{"type":"text","text":"done"}],"details":{}},"isError":false,"durationMs":42}
        """
        let toolRec = try PiRpcParser.parseLine(Data(toolEndLine.utf8))
        #expect(toolRec == .toolExecutionEnd(toolCallId: "call_1", toolName: "bash", resultText: "done", isError: false, durationMs: 42))

        let uiReqLine = """
        {"type":"extension_ui_request","id":"u1","method":"confirm","title":"Confirm?","message":"Run tool?"}
        """
        if case .extensionUIRequest(let uiReq) = try PiRpcParser.parseLine(Data(uiReqLine.utf8)) {
            #expect(uiReq.isDialog == true)
            #expect(uiReq.title == "Confirm?")
        } else {
            Issue.record("Expected extension_ui_request")
        }

        let unknownLine = #"{"type":"future_event_v2","foo":"bar"}"#
        #expect(try PiRpcParser.parseLine(Data(unknownLine.utf8)) == .unknown(type: "future_event_v2"))
    }
}
