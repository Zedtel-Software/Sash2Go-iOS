import Foundation

/// What a QR code, link or typed address says.
public struct Invitation: Equatable, Sendable {
    public let api: URL
    /// Lets this phone in without a password, once.
    public let code: String?

    /// Understands `sash2go://pair?server=…&code=…`, the scan page with or without a code, and a bare address.
    public init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased() else { return nil }
        if scheme == "sash2go" {
            let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            guard parts.host == "pair", let code = query["code"], !code.isEmpty, code.count <= 100,
                  let server = URL(string: query["server"] ?? ""), server.scheme == "https", server.host() != nil else { return nil }
            self.api = server
            self.code = code
            return
        }
        guard scheme == "https", parts.host?.isEmpty == false, parts.user == nil, parts.password == nil else { return nil }
        let page = parts.fragment ?? ""
        code = page.hasPrefix("/pair/") ? String(page.dropFirst(6)) : nil
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/scan") { path.removeLast(5) }
        parts.path = path + "/api/v1"
        parts.fragment = nil
        parts.query = nil
        guard let url = parts.url else { return nil }
        api = url
    }
}

public struct Door: Decodable, Sendable { public let organisation: String; public let access: String }
public struct Paired: Codable, Equatable, Sendable { public let token: String; public let organisation: String; public let user: String }
public struct Floor: Decodable, Identifiable, Hashable, Sendable { public let id: String; public let name: String; public let hasPlan: Bool }
public struct Site: Decodable, Identifiable, Sendable { public let id: String; public let name: String; public let floors: [Floor] }
public struct Survey: Decodable, Identifiable, Sendable { public let id: String; public let name: String }
/// The plan of a floor, or a saved one.
public struct PlanDetail: Decodable, Sendable {
    public let hasPlan: Bool
    public let scale: Double?
    public let walls: [Wall]
    /// Other plans of the floor. Older Sashinators have none.
    public let scans: [SavedScan]?
}
public struct SavedScan: Decodable, Identifiable, Hashable, Sendable { public let id: String; public let name: String }

/// One measurement. The id keeps the server from adding it twice when it is sent again.
public struct Point: Codable, Identifiable, Equatable, Sendable {
    public let clientId: UUID
    public let x: Double
    public let y: Double
    public let latencyMs: Double
    public let downloadMbps: Double
    public let measuredAt: Date
    public var id: UUID { clientId }
    public init(_ spot: Spot, latency: Double, download: Double, at time: Date) {
        clientId = UUID()
        (x, y) = (spot.x, spot.y)
        latencyMs = latency
        downloadMbps = download
        measuredAt = time
    }
}

/// The server said no. Trying again does not help, unlike with other errors.
public struct Refused: LocalizedError, Sendable {
    public let status: Int
    public let text: String
    public var errorDescription: String? { text }
}
public struct Unavailable: LocalizedError, Sendable {
    public let text: String
    public init(text: String) { self.text = text }
    public var errorDescription: String? { text }
}

/// The token must not follow to somewhere else.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

public struct Server: Sendable {
    public let api: URL
    private let token: String?
    private let session: URLSession

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    public init(api: URL, token: String? = nil) {
        self.api = api
        self.token = token
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        settings.urlCache = nil
        settings.httpShouldSetCookies = false
        session = URLSession(configuration: settings, delegate: NoRedirects(), delegateQueue: nil)
    }

    private func ask(_ method: String, _ path: String, body: Data? = nil, type: String = "application/json") async throws -> Data {
        guard let url = URL(string: api.absoluteString + "/sash2go" + path) else { throw Unavailable(text: "This address does not work") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue(token, forHTTPHeaderField: "X-Sash2Go-Token") }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) { return data }
        let detail = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["detail"] as? String
        // A server that is busy or being updated answers differently in a moment.
        if status >= 500 || status == 429 || status == 408 { throw Unavailable(text: detail ?? "The server is not available right now (\(status))") }
        throw Refused(status: status, text: detail ?? "The server answered with \(status). Is the address right?")
    }

    private func get<T: Decodable>(_ path: String) async throws -> T { try Self.decoder.decode(T.self, from: await ask("GET", path)) }
    private func send<T: Decodable>(_ method: String, _ path: String, _ body: some Encodable) async throws -> T {
        try Self.decoder.decode(T.self, from: await ask(method, path, body: Self.encoder.encode(body)))
    }

    // ── Getting in ──

    /// What the scan server asks of visitors.
    public func door() async throws -> Door { try await get("/server/door") }

    /// Returns a code for `claim`.
    public func knock(username: String?, password: String?) async throws -> String {
        struct Admitted: Decodable { let code: String }
        let answer: Admitted = try await send("POST", "/server/door", ["username": username, "password": password])
        return answer.code
    }

    public func claim(_ code: String, phone: String, version: String) async throws -> Paired {
        try await send("POST", "/claim", ["code": code, "name": phone, "version": version])
    }

    // ── Floors ──

    public func sites() async throws -> [Site] { try await get("/app/sites") }
    public func floor(_ id: String) async throws -> PlanDetail { try await get("/app/floors/\(id)") }
    public func scan(_ id: String) async throws -> PlanDetail { try await get("/app/scans/\(id)") }
    public func picture(floor: String, scan: String?) async throws -> Data {
        try await ask("GET", scan.map { "/app/scans/\($0)/plan" } ?? "/app/floors/\(floor)/plan")
    }

    public func setScale(_ floor: String, _ scale: Double) async throws {
        _ = try await ask("PUT", "/app/floors/\(floor)/scale", body: Self.encoder.encode(["scale": scale]))
    }

    /// Saves a scan of a floor. The floor keeps its plan until somebody in Sashinator uses the scan instead.
    public func save(_ drawing: Drawing, picture: Data, name: String, floor: String) async throws -> SavedScan {
        struct Layout: Encodable { let scale: Double; let walls: [Wall] }
        let layout = try Self.encoder.encode(Layout(scale: drawing.scale, walls: drawing.walls))
        let boundary = "sash2go-\(UUID().uuidString)"
        var body = Data()
        func part(_ head: String, _ data: Data) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; \(head)\r\n\r\n".utf8))
            body.append(data)
            body.append(Data("\r\n".utf8))
        }
        part("name=\"layout\"", layout)
        part("name=\"name\"", Data(name.utf8))
        part("name=\"file\"; filename=\"scan.png\"\r\nContent-Type: image/png", picture)
        body.append(Data("--\(boundary)--\r\n".utf8))
        return try Self.decoder.decode(SavedScan.self, from: await ask("POST", "/app/floors/\(floor)/scans", body: body, type: "multipart/form-data; boundary=\(boundary)"))
    }

    // ── Measuring ──

    public func startSurvey(floor: String, scan: String?, name: String) async throws -> Survey {
        try await send("POST", "/app/surveys", ["floor_id": floor, "scan_id": scan, "name": name])
    }

    public func finish(_ survey: String) async throws {
        _ = try await ask("PUT", "/app/surveys/\(survey)", body: Self.encoder.encode(["status": "completed"]))
    }

    public func add(_ points: [Point], to survey: String) async throws {
        for start in stride(from: 0, to: points.count, by: 200) {
            _ = try await ask("POST", "/app/surveys/\(survey)/points", body: Self.encoder.encode(Array(points[start..<min(start + 200, points.count)])))
        }
    }

    /// Milliseconds there and back: the middle one of three.
    public func latency() async throws -> Double {
        var times: [Double] = []
        for _ in 0..<3 { times.append(try await seconds(0) * 1000) }
        return times.sorted()[1]
    }

    /// Megabits per second for one download of this many bytes, and how long it took.
    public func download(_ size: Int) async throws -> (mbps: Double, seconds: Double) {
        let time = try await seconds(size)
        return (Double(size) * 8 / time / 1e6, time)
    }

    private func seconds(_ size: Int) async throws -> Double {
        let start = ContinuousClock.now
        _ = try await ask("GET", "/app/speed?size=\(size)")
        let time = (ContinuousClock.now - start).components
        return max(Double(time.seconds) + Double(time.attoseconds) / 1e18, 1e-6)
    }
}
