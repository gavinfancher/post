import CryptoKit
import Foundation
import Network

/// Your own Google Cloud OAuth client (type "Desktop app"). post has no client of its own and no server:
/// the app talks to Google with credentials you made, so no third party ever sits between you and Gmail.
public struct OAuthClientConfig: Codable, Hashable, Sendable {
    public var clientId: String
    /// Google calls desktop-app secrets "not confidential", but it is still kept in the keychain.
    public var clientSecret: String
    public init(clientId: String, clientSecret: String) {
        self.clientId = Self.clean(clientId); self.clientSecret = Self.cleanSecret(clientSecret)
    }

    /// A client ID as pasted from the console, tidied: no `https://`, quotes, slashes or spaces around it
    /// (Google rejects the ID on its own sign-in page, which never comes back to post to say so).
    static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'`<>")))
        for scheme in ["https://", "http://"] where t.lowercased().hasPrefix(scheme) { t.removeFirst(scheme.count) }
        return t.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    }

    static func cleanSecret(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'`")))
    }

    /// `<digits>-<letters and digits>.apps.googleusercontent.com`, and a secret.
    public var looksValid: Bool {
        clientId.range(of: #"^[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com$"#, options: .regularExpression) != nil && !clientSecret.isEmpty
    }

    /// The Google client built into this copy of post (Resources/oauth-client.json, put in the app by
    /// scripts/build-app.sh): with it, signing in is one button and nobody makes a Cloud project.
    /// A client you saved yourself (Settings, or the setup screen's "use your own") takes precedence.
    public static func bundled(_ bundle: Bundle = .main) -> OAuthClientConfig? {
        guard let url = bundle.url(forResource: "oauth-client", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let c = try? JSONDecoder().decode(OAuthClientConfig.self, from: data) else { return nil }
        let clean = OAuthClientConfig(clientId: c.clientId, clientSecret: c.clientSecret)
        return clean.looksValid ? clean : nil
    }

    static let keychainKey = "oauth-client"
    /// The saved client, tidied (one saved before tidying existed is fixed and saved again).
    public static func load() -> OAuthClientConfig? {
        guard let stored = Keychain.getCodable(OAuthClientConfig.self, for: keychainKey) else { return nil }
        let clean = OAuthClientConfig(clientId: stored.clientId, clientSecret: stored.clientSecret)
        if clean != stored { try? clean.save() }
        return clean
    }
    public func save() throws { try Keychain.setCodable(self, for: Self.keychainKey) }
    public static func remove() { Keychain.delete(keychainKey) }
}

public struct OAuthTokens: Codable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var scope: String?

    public static func key(for email: String) -> String { "account:\(email.lowercased())" }
    public static func load(for email: String) -> OAuthTokens? { Keychain.getCodable(OAuthTokens.self, for: key(for: email)) }
    public func save(for email: String) throws { try Keychain.setCodable(self, for: Self.key(for: email)) }
    public static func remove(for email: String) { Keychain.delete(key(for: email)) }
}

public enum OAuthError: LocalizedError {
    case cancelled, timedOut, stateMismatch, denied(String), noCode, noRefreshToken, missingScope
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .cancelled: return "Sign-in was cancelled."
        case .timedOut: return "Sign-in timed out. Try again."
        case .stateMismatch: return "The sign-in response didn't match this request, so it was ignored."
        case .denied(let e): return "Google said no: \(e)."
        case .noCode: return "Google didn't send a sign-in code back."
        case .noRefreshToken: return "Google didn't send a refresh token. Remove post's access at myaccount.google.com/permissions and try again."
        case .missingScope: return "post needs the Gmail permission to work. Try again and leave its box ticked."
        case .server(let s): return s
        }
    }
}

/// Google's OAuth 2.0 for installed apps: PKCE, a loopback redirect on 127.0.0.1 and your own browser.
/// post never sees your Google password, and the browser is yours, not an embedded web view.
public enum OAuth {
    /// What post needs: read, send, label and delete-to-trash. Not permanent deletion, not contacts.
    public static let scope = "https://www.googleapis.com/auth/gmail.modify"
    /// For rules only: Gmail's filters (and nothing else in settings that post touches). Asked for at
    /// sign-in; untick it and everything but rules still works.
    public static let settingsScope = "https://www.googleapis.com/auth/gmail.settings.basic"
    static var requested: String { scope + " " + settingsScope }
    static let authURL = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    static let revokeURL = URL(string: "https://oauth2.googleapis.com/revoke")!

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        return URLSession(configuration: c)
    }()

    public static func authorize(config: OAuthClientConfig, loginHint: String? = nil,
                                 open: @escaping @Sendable (URL) -> Void) async throws -> OAuthTokens {
        let verifier = randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
        let state = randomString(24)

        let server = try LoopbackServer(state: state)
        let port = try await server.start()
        defer { server.stop() }
        let redirect = "http://127.0.0.1:\(port)"

        var comps = URLComponents(url: authURL, resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            .init(name: "client_id", value: config.clientId),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: requested),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
            .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent"),
        ] + (loginHint.map { [.init(name: "login_hint", value: $0)] } ?? [])
        open(comps.url!)

        let callback = try await server.waitForCallback(timeout: 300)
        let items = URLComponents(string: "http://x\(callback)")?.queryItems ?? []
        func item(_ n: String) -> String? { items.first { $0.name == n }?.value }
        if let err = item("error") { throw err == "access_denied" ? OAuthError.cancelled : OAuthError.denied(err) }
        guard item("state") == state else { throw OAuthError.stateMismatch }
        guard let code = item("code") else { throw OAuthError.noCode }
        if let granted = item("scope"), !granted.contains(scope) { throw OAuthError.missingScope }

        let tokens = try await tokenRequest([
            "code": code,
            "client_id": config.clientId,
            "client_secret": config.clientSecret,
            "redirect_uri": redirect,
            "grant_type": "authorization_code",
            "code_verifier": verifier,
        ], previousRefresh: nil)
        guard !tokens.refreshToken.isEmpty else { throw OAuthError.noRefreshToken }
        return tokens
    }

    public static func refresh(config: OAuthClientConfig, refreshToken: String) async throws -> OAuthTokens {
        try await tokenRequest([
            "client_id": config.clientId,
            "client_secret": config.clientSecret,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token",
        ], previousRefresh: refreshToken)
    }

    /// Tell Google to forget this grant (used when an account is removed).
    public static func revoke(token: String) async {
        var req = URLRequest(url: revokeURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form(["token": token])
        _ = try? await session.data(for: req)
    }

    struct TokenResponse: Decodable {
        var access_token: String?
        var refresh_token: String?
        var expires_in: Double?
        var scope: String?
        var error: String?
        var error_description: String?
    }

    static func tokenRequest(_ params: [String: String], previousRefresh: String?) async throws -> OAuthTokens {
        var req = URLRequest(url: tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form(params)
        let (data, resp) = try await session.data(for: req)
        return try tokens(from: data, status: (resp as? HTTPURLResponse)?.statusCode ?? 0, previousRefresh: previousRefresh)
    }

    static func tokens(from data: Data, status: Int, previousRefresh: String?) throws -> OAuthTokens {
        guard let r = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            throw OAuthError.server("Google's sign-in service didn't answer properly (\(status)). Try again in a minute.")
        }
        if let e = r.error {
            // The saved sign-in has expired or been revoked: the account has to sign in again.
            if e == "invalid_grant", previousRefresh != nil { throw GmailError.http(400, "invalid_grant") }
            throw OAuthError.server(r.error_description.map { "\(e): \($0)" } ?? e)
        }
        guard let access = r.access_token else { throw OAuthError.server("Google sent no access token.") }
        return OAuthTokens(
            accessToken: access,
            refreshToken: r.refresh_token ?? previousRefresh ?? "",
            expiresAt: Date().addingTimeInterval((r.expires_in ?? 3600) - 60),
            scope: r.scope
        )
    }

    static func form(_ params: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(params.map { k, v in
            "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.sorted().joined(separator: "&").utf8)
    }

    static func randomString(_ bytes: Int) -> String {
        var b = [UInt8](repeating: 0, count: bytes)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes, &b)
        return Data(b).base64URLEncodedString()
    }
}

/// Keeps an account's access token fresh. One refresh at a time, shared by everyone who asks.
public actor TokenManager {
    let config: OAuthClientConfig
    let email: String
    var tokens: OAuthTokens
    var inFlight: Task<OAuthTokens, Error>?

    public init(config: OAuthClientConfig, email: String, tokens: OAuthTokens) {
        self.config = config; self.email = email; self.tokens = tokens
    }

    public func accessToken(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, tokens.expiresAt > Date() { return tokens.accessToken }
        if let t = inFlight { return try await t.value.accessToken }
        let config = config, refresh = tokens.refreshToken
        let task = Task { try await OAuth.refresh(config: config, refreshToken: refresh) }
        inFlight = task
        defer { inFlight = nil }
        let fresh = try await task.value
        tokens = fresh
        try? fresh.save(for: email)
        return fresh.accessToken
    }

    public var refreshToken: String { tokens.refreshToken }
}

/// A one-shot HTTP listener on 127.0.0.1 for Google's redirect. Never listens on other interfaces.
final class LoopbackServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "post.oauth.loopback")
    private var callback: CheckedContinuation<String, Error>?
    private var pending: Result<String, Error>?

    /// Only an answer carrying this counts: anything else on this Mac, or a web page, can reach the port too.
    private let state: String

    init(state: String) throws {
        self.state = state
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        params.acceptLocalOnly = true
        listener = try NWListener(using: params)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt16, Error>) in
            let once = Once()
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    let port = self?.listener.port?.rawValue ?? 0
                    once.run { cont.resume(returning: port) }
                case .failed(let e):
                    once.run { cont.resume(throwing: e) }
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
            listener.start(queue: queue)
        }
    }

    func waitForCallback(timeout: TimeInterval) async throws -> String {
        let timer = Task { [weak self] in
            try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            self?.queue.async { self?.finish(.failure(OAuthError.timedOut)) }
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
                queue.async {
                    if let p = self.pending { cont.resume(with: p); self.pending = nil }
                    else { self.callback = cont }
                }
            }
        } onCancel: { [weak self] in
            self?.queue.async { self?.finish(.failure(OAuthError.cancelled)) }
        }
    }

    func stop() { listener.cancel() }

    private func finish(_ r: Result<String, Error>) {
        if let c = callback { callback = nil; c.resume(with: r) }
        else if pending == nil { pending = r }
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        var buffer = Data()
        func receive() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, done, err in
                if let data { buffer.append(data) }
                if let head = String(data: buffer, encoding: .utf8), head.contains("\r\n\r\n") || done || err != nil {
                    self?.respond(conn, request: head)
                } else if buffer.count < 65_536 {
                    receive()
                } else {
                    conn.cancel()
                }
            }
        }
        receive()
    }

    private func respond(_ conn: NWConnection, request: String) {
        let line = request.components(separatedBy: "\r\n").first ?? ""
        let parts = line.split(separator: " ")
        let target = parts.count >= 2 ? String(parts[1]) : "/"
        let items = URLComponents(string: "http://x\(target)")?.queryItems ?? []
        let isCallback = items.contains { $0.name == "state" && $0.value == state }
        let failed = items.contains { $0.name == "error" }
        let body = isCallback
            ? """
              <!doctype html><meta charset="utf-8"><title>post</title>
              <body style="background:#0b0c0c;color:#ececea;font:15px -apple-system,system-ui,sans-serif;display:grid;place-items:center;height:90vh;margin:0">
              <div style="text-align:center"><p style="font:600 13px ui-monospace,monospace;letter-spacing:3px;color:#ef8a73">POST</p>
              <p>\(failed ? "You're not signed in." : "Google answered.") You can close this tab and go back to post.</p></div></body>
              """
            : "Not found"
        let status = isCallback ? "200 OK" : "404 Not Found"
        let resp = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n\(body)"
        conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in conn.cancel() })
        if isCallback { finish(.success(target)) }
    }
}

/// Runs a block at most once, from any thread.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { body() }
    }
}
