import Foundation

// MARK: - Errors

enum APIError: LocalizedError {
    case invalidURL
    case missingKey
    case httpStatus(Int, String)
    case emptyResponse
    case cancelled
    case network(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "接口地址不对，请检查 Base URL。"
        case .missingKey:
            return "没有配置 API Key，请先在模型管理里填写。"
        case .httpStatus(let code, let body):
            return APIError.hint(for: code, body: body)
        case .emptyResponse:
            return "模型没有返回内容。"
        case .cancelled:
            return "请求已取消。"
        case .network(let error):
            return "网络请求失败：\(error.localizedDescription)"
        }
    }

    static func hint(for code: Int, body: String) -> String {
        let clean = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let snippet = clean.isEmpty ? "" : "（\(clean.prefix(200))）"
        switch code {
        case 401, 403:
            return "API Key 可能错误或已过期，请检查后重试。\(snippet)"
        case 402, 429:
            return "可能是余额不足或触发了限流，请稍后再试。\(snippet)"
        case 404:
            return "模型名或接口地址可能不对，请检查模型名称和 Base URL。\(snippet)"
        case 400:
            return "请求参数有问题：\(snippet)"
        case 500...:
            return "服务商服务器出错，请稍后再试。\(snippet)"
        default:
            return "请求失败（HTTP \(code)）。\(snippet)"
        }
    }
}

// MARK: - SSE stream events

enum StreamEvent {
    case delta(String)
    case toolCallDelta(id: String, name: String?, argumentsFragment: String)
    case usage(Usage)
    case done
}

// MARK: - Client

/// 底层 HTTP 客户端：SSE 流式 + 普通 POST，超时、重试、取消、友好错误。
/// API Key 只出现在请求头里，绝不写入日志。
enum APIClient {
    static func makeRequest(url: URL, method: String = "POST", headers: [String: String], body: Data?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 120
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = body
        return request
    }

    /// 普通 POST，带 3 次重试（4xx 不重试）。
    static func postJSON(url: URL, headers: [String: String], body: Data) async throws -> (Data, Int) {
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                let (data, response) = try await URLSession.shared.data(for: makeRequest(url: url, headers: headers, body: body))
                guard let http = response as? HTTPURLResponse else { throw APIError.emptyResponse }
                if (200..<300).contains(http.statusCode) {
                    return (data, http.statusCode)
                }
                if (400..<500).contains(http.statusCode) {
                    throw APIError.httpStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
                }
                throw APIError.httpStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            } catch let error as APIError {
                // 4xx 不重试
                if case .httpStatus(let code, _) = error, (400..<500).contains(code) { throw error }
                lastError = error
            } catch is CancellationError {
                throw APIError.cancelled
            } catch {
                lastError = APIError.network(error)
            }
            if attempt < 2 {
                try? await Task.sleep(nanoseconds: UInt64(500_000_000 * (attempt + 1)))
            }
        }
        throw lastError ?? APIError.emptyResponse
    }

    /// SSE 流式：逐行解析 `data:`，把 JSON 对象交给 caller。
    static func streamSSE(url: URL, headers: [String: String], body: Data) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: makeRequest(url: url, headers: headers, body: body))
                    guard let http = response as? HTTPURLResponse else {
                        continuation.finish(throwing: APIError.emptyResponse)
                        return
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        var errorText = ""
                        for try await line in bytes.lines {
                            errorText += line
                            if errorText.count > 500 { break }
                        }
                        continuation.finish(throwing: APIError.httpStatus(http.statusCode, errorText))
                        return
                    }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" {
                            continuation.finish()
                            return
                        }
                        guard let data = payload.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                        continuation.yield(obj)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: APIError.cancelled)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}

// MARK: - JSON helpers

enum JSONUtil {
    static func encode(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value)
    }

    static func string(_ obj: [String: Any], _ key: String) -> String? {
        obj[key] as? String
    }

    static func int(_ obj: [String: Any], _ key: String) -> Int? {
        if let v = obj[key] as? Int { return v }
        if let v = obj[key] as? Double { return Int(v) }
        return nil
    }

    static func dict(_ obj: [String: Any], _ key: String) -> [String: Any]? {
        obj[key] as? [String: Any]
    }

    static func array(_ obj: [String: Any], _ key: String) -> [[String: Any]]? {
        obj[key] as? [[String: Any]]
    }
}
