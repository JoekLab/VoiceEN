import Foundation

/// One throwaway session per dictation. The caller validates the complete
/// endpoint before retrieving its matching key.
enum AIClient {
    private static let responseLimit = 256 * 1024
    private static let outputLimit = 4096

    // Never surface an underlying NSError, HTTP response, or server message.
    private enum Failure: String, LocalizedError {
        case configuration = "请检查 AI 模型、密钥和翻译设置"
        case input = "请缩短口述内容后重试"
        case authorization = "AI 服务验证失败，请检查密钥和模型权限"
        case forbidden = "AI 服务拒绝访问，请检查账号和模型权限"
        case address = "请检查 AI 接口地址和模型名称"
        case redirect = "为保护密钥，已阻止跳转，请填写最终接口地址"
        case rate = "AI 请求过于频繁或额度不足，请稍后重试"
        case request = "AI 服务不接受此请求，请检查模型和接口设置"
        case unavailable = "AI 服务暂时不可用，请稍后重试"
        case timeout = "AI 翻译超时，请稍后重试"
        case network = "无法连接 AI 服务，请检查网络和接口设置"
        case invalid = "AI 返回格式异常，没有输入文字"
        case empty = "AI 没有返回译文，请重试"
        case refused = "AI 服务拒绝翻译本次内容"
        case length = "AI 译文过长或被截断，请分段口述"

        var errorDescription: String? { rawValue }
    }

    private final class Policy: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            urlSession(session, didReceive: challenge, completionHandler: completionHandler)
        }

        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            // Use normal certificate validation. Never supply client certificates,
            // proxy credentials, or alternate HTTP authentication credentials.
            if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
                completionHandler(.performDefaultHandling, nil)
            } else {
                completionHandler(.rejectProtectionSpace, nil)
            }
        }
    }

    static func translate(_ text: String, model: String, endpoint: URL, key: String,
                          instruction: String) async throws -> String {
        try await translate(text, model: model, endpoint: endpoint, key: key,
                            instruction: instruction, protocolClass: nil)
    }

    // In-process tests install a URLProtocol on this session alone.
    static func translate(_ text: String, model: String, endpoint: URL, key: String,
                          instruction: String, protocolClass: URLProtocol.Type?) async throws -> String {
        try Task.checkCancellation()
        guard !key.isEmpty, key.utf8.count <= 8192, key.utf8.allSatisfy({ (33...126).contains($0) }),
              !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, model.utf8.count <= 512,
              !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              instruction.utf8.count <= 16384 else { throw Failure.configuration }
        guard text.utf8.count <= 16384, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw Failure.input }

        let json: [String: Any] = [
            "model": model,
            "messages": [["role": "system", "content": instruction],
                         ["role": "user", "content": text]],
            "stream": false
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: json) else { throw Failure.input }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.httpBody = body

        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        config.waitsForConnectivity = false
        if let protocolClass { config.protocolClasses = [protocolClass] }
        let policy = Policy()
        let session = URLSession(configuration: config, delegate: policy, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            try Task.checkCancellation()
            // URLSession's async method owns cancellation until headers arrive.
            // Afterwards cancel the existing transfer, never invalidate a session
            // concurrently with creation of a new task.
            let (bytes, response) = try await session.bytes(for: request, delegate: policy)
            let transfer = bytes.task
            let data = try await withTaskCancellationHandler(operation: {
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse else { throw Failure.invalid }
                switch http.statusCode {
                case 200...299: break
                case 300...399: throw Failure.redirect
                case 401: throw Failure.authorization
                case 403: throw Failure.forbidden
                case 404, 405: throw Failure.address
                case 408, 504: throw Failure.timeout
                case 413: throw Failure.input
                case 429: throw Failure.rate
                case 400...499: throw Failure.request
                default: throw Failure.unavailable
                }
                guard response.expectedContentLength <= Int64(responseLimit) else { throw Failure.length }
                var data = Data()
                for try await byte in bytes {
                    guard data.count < responseLimit else { throw Failure.length }
                    if data.count.isMultiple(of: 4096) { try Task.checkCancellation() }
                    data.append(byte)
                }
                return data
            }, onCancel: { transfer.cancel() })
            try Task.checkCancellation()
            let result = try parse(data)
            guard key.utf8.count < 8 || !result.contains(key) else { throw Failure.invalid }
            try Task.checkCancellation()
            return result
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            if let safe = error as? Failure { throw safe }
            if let urlError = error as? URLError, urlError.code == .timedOut { throw Failure.timeout }
            throw Failure.network
        }
    }

    private static func parse(_ data: Data) throws -> String {
        typealias Object = [String: Any]
        guard !data.isEmpty else { throw Failure.empty }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? Object,
              json["error"] == nil || json["error"] is NSNull,
              let choices = json["choices"] as? [Object], let choice = choices.first,
              let reason = choice["finish_reason"] as? String else { throw Failure.invalid }
        switch reason {
        case "stop": break
        case "length", "max_tokens": throw Failure.length
        case "content_filter", "refusal", "safety": throw Failure.refused
        default: throw Failure.invalid
        }
        guard let message = choice["message"] as? Object,
              message["role"] == nil || message["role"] as? String == "assistant",
              message["function_call"] == nil || message["function_call"] is NSNull,
              message["tool_calls"] == nil || message["tool_calls"] is NSNull ||
                  (message["tool_calls"] as? [Any])?.isEmpty == true else { throw Failure.invalid }
        if let refusal = message["refusal"], !(refusal is NSNull), refusal as? String != "" {
            throw Failure.refused
        }
        if let content = message["content"] as? String { return try clean(content) }
        if let parts = message["content"] as? [Object] {
            var result = ""
            for part in parts {
                if part["type"] as? String == "refusal" { throw Failure.refused }
                guard part["type"] as? String == "text", let text = part["text"] as? String
                    else { throw Failure.invalid }
                result += text
            }
            return try clean(result)
        }
        throw Failure.empty
    }

    private static func clean(_ raw: String) throws -> String {
        // Normalize whitespace before checking tags, so invisible characters
        // cannot smuggle an extra return, tab, direction override or tag.
        var plain = ""
        for scalar in raw.unicodeScalars {
            if scalar.properties.isWhitespace { plain.append(" "); continue }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate: continue
            default: plain.unicodeScalars.append(scalar)
            }
        }
        // Handle nested reasoning spans without a greedy body regex. Reject
        // unmatched or incomplete tags rather than displaying their contents.
        let name = #"(think|thinking|reasoning|reasoning_content|thought|thoughts|analysis)\b"#
        let prefix = #"(?i)< *(/?) *"# + name
        guard let pattern = try? NSRegularExpression(pattern: prefix + #"[^<>]*>"#) else { throw Failure.invalid }
        let ns = plain as NSString
        let matches = pattern.matches(in: plain, range: NSRange(location: 0, length: ns.length))
        var stack: [String] = []
        var cursor = 0
        var visible = ""
        for match in matches {
            if stack.isEmpty {
                visible += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            }
            let tag = ns.substring(with: match.range(at: 2)).lowercased()
            if match.range(at: 1).length > 0 {
                guard stack.popLast() == tag else { throw Failure.invalid }
            } else {
                stack.append(tag)
            }
            cursor = NSMaxRange(match.range)
        }
        guard stack.isEmpty else { throw Failure.invalid }
        visible += ns.substring(from: cursor)
        guard visible.range(of: prefix, options: .regularExpression) == nil else { throw Failure.invalid }
        let output = visible.split(separator: " ").joined(separator: " ")
        guard !output.isEmpty else { throw Failure.empty }
        guard output.utf16.count <= outputLimit else { throw Failure.length }
        return output
    }
}
