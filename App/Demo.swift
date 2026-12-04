import Foundation
import ShipkeyKit

// The -demo launch argument: made-up requests from an issuer that does not exist. Nothing leaves the device.
enum Demo {
    static let host = "issuer.example.com"
    static let name = "Example keys"
    static let grantLink = "https://\(host)/#DEMO-0001"
    static let deployLink = "https://\(host)/deploy#ca-000000000000000000000001"

    static let paired = PairedIssuer(name: name, host: host, api: "https://\(host)", origin: "https://\(host)", rpId: host, pairedAt: .now)

    static func credential() -> AssertionCredential {
        AssertionCredential(credentialID: Data("demo".utf8), clientDataJSON: Data("{}".utf8), authenticatorData: Data(), signature: Data())
    }
}

struct DemoTransport: Transport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.sleep(for: .milliseconds(350))
        let path = request.url?.path ?? ""
        let now = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-140))
        let options = #"{"publicKey":{"challenge":"ZGVtbw","rpId":"\#(Demo.host)","timeout":120000,"userVerification":"required","allowCredentials":[]}}"#
        let manifest = #"{"version":1,"tokenHours":12,"renewDays":30,"read":{"keys":{"web":["STRIPE_KEY","DATABASE_URL"]}},"cloudflare":[{"scope":"account","permissions":["Workers Scripts Write","D1 Write"]}],"gateway":{"providers":["anthropic","openai"]},"seal":{"names":["browser"]}}"#
        func grant(_ status: String, _ extra: String = "") -> String {
            #"{"id":"g-demo","env":"cloud-env-7","profile":"agent","enrolled":false,"anonymous":false,"requestedEnv":"cloud-env-7","status":"\#(status)","note":"Nightly build agent","requestedFrom":"Tokyo, JP","createdAt":"\#(now)","manifest":\#(manifest),"manifestCurrent":true\#(extra)}"#
        }
        func deploy(_ status: String) -> String {
            #"{"id":"ca-000000000000000000000001","status":"\#(status)","rule":"site-production","ruleCurrent":true,"repository":"example/site","ref":"refs/heads/main","sha":"3f9a1c20b7d84e6f9a0b1c2d3e4f5a6b7c8d9e0f","previousSha":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678","workflow":".github/workflows/deploy.yml","runId":"1024","actor":"octocat","createdAt":"\#(now)","minutes":30,"cloudflare":[{"scope":"worker","workers":["00000000aaaa"],"permissions":["Workers Scripts Write"]}]}"#
        }
        let body: String
        switch path {
        case "/.well-known/shipkey.json":
            body = #"{"version":1,"name":"\#(Demo.name)","rpId":"\#(Demo.host)","origin":"https://\#(Demo.host)","issuer":"https://\#(Demo.host)","api":"https://\#(Demo.host)","gatewayAudience":null,"deployApprovals":true,"apps":[]}"#
        case "/approvals/find": body = grant("pending")
        case let p where p.hasSuffix("/options"): body = options
        case "/devices/pair": body = #"{"device":{"id":"dv-00000000000000000000","name":"iPhone","pairedBy":"owner","createdAt":"\#(now)","lastSeenAt":null,"push":false}}"#
        case "/app/inbox":
            body = #"{"device":{"id":"dv-00000000000000000000","name":"iPhone","pairedBy":"owner","createdAt":"\#(now)","lastSeenAt":"\#(now)","push":true,"current":true},"pushConfigured":true,"grants":[{"id":"g-demo","env":"cloud-env-7","note":"Nightly build agent","code":"DEMO-0001","profile":"agent","enrolled":false,"requestedFrom":"Tokyo, JP","createdAt":"\#(now)"}],"deploys":[{"id":"ca-000000000000000000000001","rule":"site-production","repository":"example/site","ref":"refs/heads/main","sha":"3f9a1c20b7d84e6f9a0b1c2d3e4f5a6b7c8d9e0f","workflow":".github/workflows/deploy.yml","runId":"1024","actor":"octocat","createdAt":"\#(now)","expiresAt":null}],"devices":[{"id":"dv-00000000000000000000","name":"iPhone","pairedBy":"owner","createdAt":"\#(now)","lastSeenAt":"\#(now)","push":true,"current":true},{"id":"dv-11111111111111111111","name":"Old iPhone","pairedBy":"owner","createdAt":"\#(now)","lastSeenAt":"\#(now)","push":false,"current":false}]}"#
        case "/admin/list":
            body = #"{"grants":[{"id":"g-1","env":"cloud-env-7","status":"issued","expiresAt":"\#(now)"},{"id":"g-2","env":"cloud-env-7","status":"issued","expiresAt":"\#(now)"},{"id":"g-3","env":"laptop","status":"issued","expiresAt":"\#(now)"}]}"#
        case let p where p.hasSuffix("/revoke") || p.hasSuffix("/remove") || p == "/app/unpair": body = "{}"
        case "/grants/g-demo/approve": body = grant("issued")
        case "/grants/g-demo/reject": body = grant("rejected")
        case let p where p.hasSuffix("/approve"): body = deploy("approved")
        case let p where p.hasSuffix("/reject"): body = deploy("rejected")
        default: body = deploy("pending")
        }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
