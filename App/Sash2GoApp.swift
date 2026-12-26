import Sash2GoCore
import SwiftUI

let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"

@main
struct Sash2GoApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                if let server = app.server { FloorsView(server: server) } else { ConnectView() }
            }
            .environment(app)
            .tint(.cyan)
            .preferredColorScheme(.dark)
            .onOpenURL { url in Task { await app.enter(url.absoluteString) } }
            .alert("That did not work", isPresented: Binding(get: { app.problem != nil }, set: { if !$0 { app.problem = nil } })) {
                Button("OK") {}
            } message: { Text(app.problem ?? "") }
        }
    }
}

/// Which Sashinator this phone is connected to.
@MainActor @Observable
final class AppModel {
    struct Connection: Codable { let api: URL; let paired: Paired }

    private(set) var connection: Connection?
    private(set) var server: Server?
    /// A scan server that wants a name or a password first.
    private(set) var door: (api: URL, door: Door)?
    private(set) var busy = false
    var problem: String?

    init() {
        if let saved = Keychain.load().flatMap({ try? JSONDecoder().decode(Connection.self, from: $0) }) { use(saved) }
    }

    private func use(_ new: Connection?) {
        connection = new
        server = new.map { Server(api: $0.api, token: $0.paired.token) }
        Keychain.save(new.flatMap { try? JSONEncoder().encode($0) })
    }

    /// With what a QR code, link or typed address says.
    func enter(_ text: String) async {
        guard let invitation = Invitation(text) else {
            problem = "This is not a link to a Sashinator with https."
            return
        }
        await attempt {
            if let code = invitation.code { return try await self.claim(code, at: invitation.api) }
            let door = try await Server(api: invitation.api).door()
            if door.access == "open" { try await self.knock(at: invitation.api) } else { self.door = (invitation.api, door) }
        }
    }

    func signIn(username: String?, password: String) async {
        guard let door else { return }
        await attempt { try await self.knock(at: door.api, username: username, password: password) }
    }

    func leaveDoor() { door = nil }
    func disconnect() { use(nil) }

    /// Shows what went wrong. A phone that was removed has to connect again.
    func report(_ error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
        if let refused = error as? Refused, refused.status == 401, server != nil { disconnect() }
        problem = error.localizedDescription
    }

    private func knock(at api: URL, username: String? = nil, password: String? = nil) async throws {
        try await claim(Server(api: api).knock(username: username, password: password), at: api)
    }

    private func claim(_ code: String, at api: URL) async throws {
        let phone = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        use(Connection(api: api, paired: try await Server(api: api).claim(code, phone: phone, version: "ios \(appVersion)")))
        door = nil
    }

    private func attempt(_ work: @escaping () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { try await work() } catch { report(error) }
    }
}

/// Keeps the connection where only this app can read it, on this phone only.
enum Keychain {
    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "sash2go", kSecAttrAccount: "connection"]

    static func load() -> Data? {
        var found: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { a, _ in a }
        return SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    static func save(_ data: Data?) {
        SecItemDelete(item as CFDictionary)
        guard let data else { return }
        let new = item.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { a, _ in a }
        SecItemAdd(new as CFDictionary, nil)
    }
}
