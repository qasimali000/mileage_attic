import Foundation

/// Talks to the Flask backend. The app never sees the OpenRouteService key; all routing happens server-side.
enum API {
    static let productionURL = URL(string: "https://web-production-8a1c4.up.railway.app")!

    /// Override with the `serverURL` user default, e.g. launch argument `-serverURL http://localhost:5001`.
    static var baseURL: URL {
        if let s = UserDefaults.standard.string(forKey: "serverURL"), !s.isEmpty, let u = URL(string: s) {
            return u
        }
        return productionURL
    }

    struct Failure: LocalizedError {
        let message: String
        let status: Int
        var errorDescription: String? { message }
    }

    private struct ErrorBody: Decodable { let error: String }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private static func request(_ path: String, method: String = "GET", token: String? = nil, body: [String: Any]? = nil) -> URLRequest {
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        req.httpMethod = method
        req.timeoutInterval = 30
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    private static func send<T: Decodable>(_ req: URLRequest, as type: T.Type) async throws -> T {
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = (try? decoder.decode(ErrorBody.self, from: data))?.error ?? "Server error (\(status))."
            throw Failure(message: msg, status: status)
        }
        return try decoder.decode(T.self, from: data)
    }

    // MARK: Auth

    struct SignInResult: Decodable { let email: String; let name: String; let token: String }
    struct Me: Decodable { let email: String; let name: String? }
    private struct OK: Decodable { let ok: Bool }

    static func register(password: String, name: String, email: String, phone: String) async throws -> SignInResult {
        let body: [String: Any] = [
            "password": password, "name": name, "email": email, "phone": phone, "client": "ios",
        ]
        return try await send(request("auth/register", method: "POST", body: body), as: SignInResult.self)
    }

    static func me(token: String) async throws -> Me {
        try await send(request("auth/me", token: token), as: Me.self)
    }

    static func logout(token: String) async {
        _ = try? await send(request("auth/logout", method: "POST", token: token), as: OK.self)
    }

    static func deleteAccount(token: String) async throws {
        _ = try await send(request("auth/account", method: "DELETE", token: token), as: OK.self)
    }

    // MARK: Distance (one leg, for the daily log)

    struct DistanceResult: Decodable {
        let miles: Double?
        let status: String
    }

    static func distance(token: String, from: String, to: String) async throws -> DistanceResult {
        try await send(request("distance", method: "POST", token: token, body: ["from": from, "to": to]),
                       as: DistanceResult.self)
    }

    // MARK: Calculate (Server-Sent Events)

    enum Event {
        case warning(String)
        case progress(JourneyProgress)
        case done(CalcResult)
    }

    private struct Warning: Decodable { let message: String }

    /// What to calculate: bulk notes text, or the daily log's journeys (with any miles already known).
    enum Input {
        case notes(String)
        case journeys([JourneyInput])
    }

    static func calculate(token: String, input: Input, ratePerMile: Double, name: String, month: String) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var body: [String: Any] = ["rate_per_mile": ratePerMile, "name": name, "month": month]
                    switch input {
                    case .notes(let text): body["notes"] = text
                    case .journeys(let list): body["journeys"] = list.map(\.json)
                    }
                    var req = request("calculate", method: "POST", token: token, body: body)
                    req.timeoutInterval = 600  // uncached months take a few minutes
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                    let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        throw Failure(message: status == 401 ? "Your session has expired. Sign in again." : "Server error (\(status)).", status: status)
                    }
                    // `lines` drops blank lines, so pair each data line with the latest event line.
                    var event = ""
                    for try await line in bytes.lines {
                        if line.hasPrefix("event:") {
                            event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:") {
                            let data = Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)
                            switch event {
                            case "warning":
                                continuation.yield(.warning(try decoder.decode(Warning.self, from: data).message))
                            case "progress":
                                continuation.yield(.progress(try decoder.decode(JourneyProgress.self, from: data)))
                            case "done":
                                continuation.yield(.done(try decoder.decode(CalcResult.self, from: data)))
                            default:
                                break
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: Models (mirror the `progress` / `done` payloads in webapp/app.py)

struct JourneyProgress: Decodable {
    let i: Int
    let total: Int
    let from: String
    let to: String
    let miles: Double?
    let status: String
}

struct Row: Decodable {
    let date: String
    let from: String
    let to: String
    let note: String
    let miles: Double?
    let status: String
    let waitTime: String
    let waitAmount: String
    let amount: String
}

struct Daily: Decodable {
    let date: String
    let miles: Double
    let amount: Double
}

struct Summary: Decodable {
    let totalMiles: Double
    let totalAmount: Double
    let totalWaitMinutes: Int
    let totalWaitAmount: Double
    let grandTotal: Double
    let ratePerMile: Double
    let waitingRatePerHour: Double
}

struct CalcResult: Decodable {
    let rows: [Row]
    let daily: [Daily]
    let summary: Summary?
    let csv: String
}
