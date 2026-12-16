import Foundation

// No shared protocol registration, application state, credentials or real URLs.
// This handler intercepts every request on the dedicated test session.
private final class MockChat: URLProtocol {
    static let sample = "他说“你好”\n下一句。"
    static let instruction = "Translate the supplied text."
    static let key = "mock-only-secret-123"
    static let started = AsyncStream<Void>.makeStream()
    static let stopped = AsyncStream<Void>.makeStream()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private func verifyRequest() {
        precondition(request.httpMethod == "POST")
        precondition(request.url?.path == "/request/v1/chat/completions")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + Self.key)
        precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
        precondition(request.timeoutInterval > 0 && request.timeoutInterval <= 25)
        var bytes = request.httpBody ?? Data()
        if bytes.isEmpty, let input = request.httpBodyStream {
            input.open()
            defer { input.close() }
            var buffer = [UInt8](repeating: 0, count: 512)
            while true {
                let count = input.read(&buffer, maxLength: 512)
                precondition(count >= 0)
                if count == 0 { break }
                bytes.append(contentsOf: buffer.prefix(count))
            }
        }
        guard let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let messages = object["messages"] as? [[String: String]] else {
            preconditionFailure("Missing JSON request")
        }
        precondition(object["model"] as? String == "example-model")
        precondition(object["stream"] as? Bool == false)
        precondition(messages == [["role": "system", "content": Self.instruction],
                                  ["role": "user", "content": Self.sample]])
        precondition(!String(decoding: bytes, as: UTF8.self).contains(Self.key))
    }

    private func reply(_ data: Data, status: Int = 200, headers: [String: String] = [:]) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                      httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func completion(_ content: Any, reason: String = "stop", refusal: Any = NSNull()) {
        let message: [String: Any] = ["role": "assistant", "content": content,
                                      "refusal": refusal, "reasoning_content": "server-secret"]
        let choice: [String: Any] = ["finish_reason": reason, "message": message]
        reply(try! JSONSerialization.data(withJSONObject: ["choices": [choice]]))
    }

    override func startLoading() {
        let url = request.url!
        precondition(url.host == "mock.invalid", "Redirect followed")
        let scenario = url.pathComponents[1]
        if let status = Int(scenario) {
            reply(Data("server-secret".utf8), status: status)
            return
        }
        switch scenario {
        case "request":
            verifyRequest()
            completion("<THINK>private\n<analysis>secret</analysis></THINK>\r\nHello,\tworld!\u{0}\u{202E}\u{200D}\u{0085}\u{001B}\u{2028}Done.")
        case "parts":
            completion([["type": "text", "text": "One."], ["type": "text", "text": " Two."]])
        case "refusal": completion("server-secret", refusal: "server-secret")
        case "part-refusal": completion([["type": "refusal", "refusal": "server-secret"]])
        case "length": completion("too short", reason: "length")
        case "filter": completion(NSNull(), reason: "content_filter")
        case "tool": completion("command", reason: "tool_calls")
        case "empty": completion(" \u{0}\u{200B} \n")
        case "thought-only": completion("<think>server-secret</think>")
        case "unbalanced": completion("<think>server-secret")
        case "orphan": completion("server-secret</think>")
        case "key": completion(Self.key)
        case "long": completion(String(repeating: "x", count: 4097))
        case "oversize": reply(Data(repeating: 65, count: 256 * 1024 + 1))
        case "oversize-header": reply(Data("server-secret".utf8), headers: ["Content-Length": "500000"])
        case "malformed": reply(Data("server-secret".utf8))
        case "truncated": reply(Data(#"{"choices":[{"message":{"content":"server-secret"}}]}"#.utf8))
        case "redirect":
            let target = URL(string: "https://other.invalid/never")!
            let response = HTTPURLResponse(url: url, statusCode: 307, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            // Declining the redirect leaves the original request active. The
            // mock must still deliver its 307 headers and end the response.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case "network", "timeout":
            let code: URLError.Code = scenario == "network" ? .notConnectedToInternet : .timedOut
            let error = NSError(domain: NSURLErrorDomain, code: code.rawValue, userInfo: [
                NSLocalizedDescriptionKey: "server-secret " + Self.key,
                NSURLErrorFailingURLErrorKey: url
            ])
            client?.urlProtocol(self, didFailWithError: error)
        case "cancel":
            Self.started.continuation.yield(())
        default:
            preconditionFailure("Unexpected mock request")
        }
    }

    override func stopLoading() {
        if request.url?.pathComponents.dropFirst().first == "cancel" {
            Self.stopped.continuation.yield(())
        }
    }
}

@main struct AIClientTests {
    private static func call(_ scenario: String, key: String = MockChat.key) async throws -> String {
        let endpoint = URL(string: "https://mock.invalid/" + scenario + "/v1/chat/completions")!
        return try await AIClient.translate(MockChat.sample, model: "example-model", endpoint: endpoint,
                                            key: key, instruction: MockChat.instruction, protocolClass: MockChat.self)
    }

    private static func expectFailure(_ scenario: String, _ fragment: String, key: String = MockChat.key) async {
        do {
            _ = try await call(scenario, key: key)
            preconditionFailure("Unexpected success for " + scenario)
        } catch {
            let message = error.localizedDescription
            precondition(message.contains(fragment), "Unexpected error category for " + scenario)
            for token in ["server-secret", "mock.invalid", "https://", MockChat.key,
                          MockChat.sample, MockChat.instruction] {
                precondition(!message.contains(token), "Unsafe error for " + scenario)
            }
        }
    }

    private static func expectSignal(_ stream: AsyncStream<Void>) async {
        let received = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in stream { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                return false
            }
            let result = await group.next() ?? false
            group.cancelAll()
            return result
        }
        precondition(received, "Mock transfer cancellation did not reach the protocol")
    }

    static func main() async throws {
        let result = try await call("request")
        precondition(result == "Hello, world! Done.")
        let parts = try await call("parts")
        precondition(parts == "One. Two.")
        for (scenario, message) in [
            ("401", "验证"), ("403", "拒绝访问"), ("404", "地址"), ("429", "额度"),
            ("400", "请求"), ("500", "暂时"), ("307", "跳转"), ("redirect", "跳转"),
            ("timeout", "超时"), ("network", "网络"), ("length", "截断"), ("filter", "拒绝翻译"),
            ("refusal", "拒绝翻译"), ("part-refusal", "拒绝翻译"), ("tool", "格式"),
            ("empty", "没有返回"), ("thought-only", "没有返回"), ("unbalanced", "格式"),
            ("orphan", "格式"), ("key", "格式"), ("long", "过长"), ("oversize", "过长"),
            ("oversize-header", "过长"), ("malformed", "格式"), ("truncated", "格式")
        ] {
            await expectFailure(scenario, message)
        }
        await expectFailure("invalid-key", "密钥", key: "fake\r\nHeader: value")
        let pending = Task { try await call("cancel") }
        await expectSignal(MockChat.started.stream)
        pending.cancel()
        do {
            _ = try await pending.value
            preconditionFailure("Cancelled operation completed")
        } catch is CancellationError { }
        await expectSignal(MockChat.stopped.stream)
        print("PASS mock chat completions • POST, sanitization, refusals, redirects, bounded responses, privacy, cancellation")
    }
}
