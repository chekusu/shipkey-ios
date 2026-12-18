import Foundation

// A provisioner's link to a product token request, as its mail hands it out:
//
//   https://<host><base>/provision#<CODE>      (also <base>/provision/#<CODE>)
//
// The request is decided in the gateway's chat, where it waits among the others, so the link only says which host
// and which check code; what the request asks for is read from the provisioner itself.
public struct ProductLink: Hashable, Sendable {
    public let origin: URL      // https://<host>[:port]
    public let url: URL         // the provisioner's page for it, as the link gave it
    public let code: String     // the check code, upper case

    public var host: String { origin.host ?? "" }

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 2048, let parts = URLComponents(string: trimmed),
              parts.scheme?.lowercased() == "https", let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil,
              let code = ApprovalLink.checkCode(parts.fragment?.removingPercentEncoding ?? "") else { return nil }
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        guard path.range(of: "^(/[A-Za-z0-9._~-]+)*/provision$", options: .regularExpression) != nil,
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        var root = URLComponents()
        root.scheme = "https"
        root.host = host
        root.port = parts.port
        guard let origin = root.url, let url = URL(string: origin.absoluteString + path + "/#" + code) else { return nil }
        self.origin = origin
        self.url = url
        self.code = code
    }

    // Whether a waiting request's check code is this one: dashes and case aside.
    public func matches(_ other: String) -> Bool {
        Self.plain(other) == Self.plain(code)
    }

    private static func plain(_ code: String) -> String {
        code.uppercased().filter { $0.isLetter || $0.isNumber }
    }
}
