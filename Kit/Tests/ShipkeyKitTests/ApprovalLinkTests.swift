import XCTest
@testable import ShipkeyKit

final class ApprovalLinkTests: XCTestCase {
    func testGrantLinkAtTheRoot() throws {
        let link = try XCTUnwrap(ApprovalLink("https://issuer.example.com/#abcd-1234"))
        XCTAssertEqual(link.kind, .grant(code: "ABCD-1234"))
        XCTAssertEqual(link.api.absoluteString, "https://issuer.example.com")
        XCTAssertEqual(link.host, "issuer.example.com")
        XCTAssertEqual(link.url.absoluteString, "https://issuer.example.com/#ABCD-1234")
    }

    func testGrantLinkUnderABasePath() throws {
        for text in ["https://issuer.example.com/keys#ABCD1234", "https://issuer.example.com/keys/#ABCD1234", " https://Issuer.Example.com/keys#ABCD1234\n"] {
            let link = try XCTUnwrap(ApprovalLink(text), text)
            XCTAssertEqual(link.kind, .grant(code: "ABCD1234"))
            XCTAssertEqual(link.api.absoluteString, "https://issuer.example.com/keys")
            XCTAssertEqual(link.url.absoluteString, "https://issuer.example.com/keys#ABCD1234")
        }
    }

    func testDeployAndPairLinks() throws {
        let deploy = try XCTUnwrap(ApprovalLink("https://issuer.example.com/keys/deploy#ca-0123456789abcdef01234567"))
        XCTAssertEqual(deploy.kind, .deploy(id: "ca-0123456789abcdef01234567"))
        XCTAssertEqual(deploy.api.absoluteString, "https://issuer.example.com/keys")
        XCTAssertEqual(deploy.url.absoluteString, "https://issuer.example.com/keys/deploy#ca-0123456789abcdef01234567")

        let pair = try XCTUnwrap(ApprovalLink("https://issuer.example.com:8443/pair"))
        XCTAssertEqual(pair.kind, .pair)
        XCTAssertEqual(pair.url.absoluteString, "https://issuer.example.com:8443/pair")
        XCTAssertEqual(ApprovalLink("https://issuer.example.com/keys/pair#k=abc")?.api.absoluteString, "https://issuer.example.com/keys")
        XCTAssertEqual(pair.origin.absoluteString, "https://issuer.example.com:8443")
        XCTAssertEqual(pair.api.absoluteString, "https://issuer.example.com:8443")
    }

    func testWhatIsNotALink() {
        for text in [
            "", "ABCD1234", "http://issuer.example.com/#ABCD1234", "shipkey://issuer.example.com/#ABCD1234",
            "https://issuer.example.com/", "https://issuer.example.com/#", "https://issuer.example.com/#ABC",
            "https://user:pw" + "@issuer.example.com/#ABCD1234", "https://issuer.example.com/?next=x#ABCD1234",
            "https://issuer.example.com/a b#ABCD1234", "https://issuer.example.com/../x#ABCD1234",
            "https://issuer.example.com/deploy#ABCD1234", "https://issuer.example.com/deploy#ca-XYZ",
            "https://issuer.example.com/#ABCD1234/../../grants"
        ] {
            XCTAssertNil(ApprovalLink(text), text)
        }
    }

    func testCheckCodes() {
        XCTAssertEqual(ApprovalLink.checkCode(" abcd1234 "), "ABCD1234")
        XCTAssertEqual(ApprovalLink.checkCode("abcd-1234"), "ABCD-1234")
        XCTAssertNil(ApprovalLink.checkCode("abcd 1234"))
        XCTAssertNil(ApprovalLink.checkCode("abcd12345"))
    }

    func testBase64URL() {
        let bytes = Data([0xfb, 0xff, 0xfe, 0x00, 0x01])
        XCTAssertEqual(Base64URL.encode(bytes), "-__-AAE")
        XCTAssertEqual(Base64URL.decode("-__-AAE"), bytes)
        XCTAssertEqual(Base64URL.decode(""), Data())
        XCTAssertNil(Base64URL.decode("+/8="))
        XCTAssertNil(Base64URL.decode("A"))
    }
}
