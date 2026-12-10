import Foundation

// A link an issuer hands out, as a QR code, in a notice or typed in:
//
//   https://<host><base>#<CODE>          a grant request, by its check code (also <base>/#<CODE>)
//   https://<host><base>/deploy#<ID>     a deploy approval
//   https://<host><base>/pair            pairing this device with the issuer (no fragment)
//   https://<host>/node/setup#<CODE>     a self-hosted node's one-time setup code: this iPhone becomes an approver
//
// The app never trusts a link beyond where it points: what is being approved is read from the issuer itself, and
// the passkey only signs for the issuer's own relying party.
public struct ApprovalLink: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case grant(code: String)
        case deploy(id: String)
        case pair
        case setup(code: String)
    }

    public let origin: URL      // https://<host>[:port]
    public let api: URL         // origin + base path: where the issuer's endpoints are
    public let kind: Kind

    public var host: String { origin.host ?? "" }

    public init(origin: URL, api: URL, kind: Kind) {
        self.origin = origin
        self.api = api
        self.kind = kind
    }

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 2048, let parts = URLComponents(string: trimmed),
              parts.scheme?.lowercased() == "https", let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil else { return nil }
        let fragment = parts.fragment?.removingPercentEncoding ?? ""

        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        guard path.range(of: "^(/[A-Za-z0-9._~-]+)*$", options: .regularExpression) != nil,
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }

        let kind: Kind
        if path.hasSuffix("/node/setup") {
            // The code `shipkey-node invite` prints: sixteen letters and digits, read as typed.
            let code = fragment.uppercased()
            guard Self.matches(code, "^[A-Z0-9]{16}$") else { return nil }
            kind = .setup(code: code)
            path.removeLast("/node/setup".count)
        } else if path.hasSuffix("/deploy") {
            guard Self.matches(fragment, "^ca-[0-9a-f]{24}$") else { return nil }
            kind = .deploy(id: fragment)
            path.removeLast("/deploy".count)
        } else if path.hasSuffix("/pair") {
            // The pairing page's fragment is for the page itself (a device key the app hands it), never for the app.
            kind = .pair
            path.removeLast("/pair".count)
        } else {
            guard let code = Self.checkCode(fragment) else { return nil }
            kind = .grant(code: code)
        }

        var root = URLComponents()
        root.scheme = "https"
        root.host = host
        root.port = parts.port
        guard let origin = root.url, let api = URL(string: origin.absoluteString + path) else { return nil }
        self.init(origin: origin, api: api, kind: kind)
    }

    // The same link again, e.g. to open the issuer's own approval page in a browser.
    public var url: URL {
        let (path, fragment): (String, String) = {
            switch kind {
            case .grant(let code): return ("", code)
            case .deploy(let id): return ("/deploy", id)
            case .pair: return ("/pair", "")
            case .setup(let code): return ("/node/setup", code)
            }
        }()
        let base = api.absoluteString
        return URL(string: (path.isEmpty && base == origin.absoluteString ? base + "/" : base + path) + (fragment.isEmpty ? "" : "#" + fragment))!
    }

    // A check code as people type it: eight letters and digits, with or without the dash in the middle.
    public static func checkCode(_ text: String) -> String? {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return matches(code, "^[A-Z0-9]{4}-?[A-Z0-9]{4}$") ? code : nil
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}
