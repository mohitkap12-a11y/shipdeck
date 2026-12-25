import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Signs in with a short code typed at github.com/login/device.
/// The app never sees a password, and needs only a public client ID.
public struct DeviceFlow: Sendable {
    public struct Code: Equatable, Sendable {
        public var userCode: String
        public var verificationURL: URL
        public var deviceCode: String
        public var interval: TimeInterval
        public var expiresAt: Date

        public init(userCode: String, verificationURL: URL, deviceCode: String, interval: TimeInterval, expiresAt: Date) {
            self.userCode = userCode
            self.verificationURL = verificationURL
            self.deviceCode = deviceCode
            self.interval = interval
            self.expiresAt = expiresAt
        }
    }

    public enum Failure: Error, Equatable, LocalizedError, Sendable {
        case expired, denied, notSetUp, offline, busy
        public var errorDescription: String? {
            switch self {
            case .expired: "The code ran out. Get a new one."
            case .denied: "Sign-in was cancelled on GitHub."
            case .notSetUp: "GitHub does not know this copy of Shipdeck. Use an access token instead."
            case .busy: "GitHub did not answer as expected. Try again in a minute."
            case .offline: "Can’t reach GitHub. Check your network and try again."
            }
        }
    }

    /// `repo` covers code, pull requests, Actions and settings. `workflow` lets a fix edit workflow files.
    /// `read:org` shows organization repositories and their two-factor setting.
    public static let scopes = "repo workflow read:org"

    let host: String
    let clientID: String
    let transport: Transport

    public init(host: String = "github.com", clientID: String, transport: Transport = URLSessionTransport()) {
        self.host = host
        self.clientID = clientID
        self.transport = transport
    }

    public func start() async throws -> Code {
        struct Reply: Decodable {
            var device_code: String?; var user_code: String?; var verification_uri: URL?; var interval: Double?; var expires_in: Double?
        }
        let r: Reply = try await post("/login/device/code", ["client_id": clientID, "scope": Self.scopes])
        guard let device = r.device_code, let user = r.user_code, let url = r.verification_uri else { throw Failure.notSetUp }
        return Code(userCode: user, verificationURL: url, deviceCode: device, interval: r.interval ?? 5, expiresAt: Date().addingTimeInterval(r.expires_in ?? 900))
    }

    /// Waits until the person has approved the code, then returns the token.
    public func wait(for code: Code) async throws -> String {
        struct Reply: Decodable { var access_token: String?; var error: String?; var interval: Double? }
        var pause = code.interval
        while Date() < code.expiresAt {
            try await Task.sleep(for: .seconds(pause))
            let r: Reply
            do {
                r = try await post("/login/oauth/access_token", [
                    "client_id": clientID, "device_code": code.deviceCode, "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                ])
            } catch Failure.offline, Failure.busy { continue } // the approval is still waiting on GitHub

            if let token = r.access_token { return token }
            switch r.error {
            case "authorization_pending": continue
            case "slow_down": pause = r.interval ?? pause + 5
            case "access_denied": throw Failure.denied
            case "expired_token", "token_expired", "incorrect_device_code": throw Failure.expired
            default: throw Failure.notSetUp
            }
        }
        throw Failure.expired
    }

    private func post<T: Decodable>(_ path: String, _ fields: [String: String]) async throws -> T {
        var request = URLRequest(url: URL(string: "https://\(host)\(path)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        let data: Data, answer: HTTPURLResponse
        do { (data, answer) = try await transport.send(request) } catch is CancellationError { throw CancellationError() } catch { throw Failure.offline }
        if Task.isCancelled { throw CancellationError() }
        if answer.statusCode == 429 || answer.statusCode >= 500 { throw Failure.busy }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw Failure.busy }
    }
}
