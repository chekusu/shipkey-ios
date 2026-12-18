import XCTest
@testable import ShipkeyKit

final class ProductLinkTests: XCTestCase {
    func testTheProvisionersMailLink() throws {
        for text in ["https://issuer.example.com/provision/#2j79-wg7a", "https://Issuer.Example.com/provision#2J79-WG7A", " https://issuer.example.com/provision/#2J79-WG7A\n"] {
            let link = try XCTUnwrap(ProductLink(text), text)
            XCTAssertEqual(link.code, "2J79-WG7A")
            XCTAssertEqual(link.host, "issuer.example.com")
            XCTAssertEqual(link.origin.absoluteString, "https://issuer.example.com")
            XCTAssertEqual(link.url.absoluteString, "https://issuer.example.com/provision/#2J79-WG7A")
            XCTAssertTrue(link.matches("2j79wg7a"))
            XCTAssertFalse(link.matches("2J79-WG7B"))
        }
    }

    func testUnderABasePath() throws {
        let link = try XCTUnwrap(ProductLink("https://issuer.example.com:8443/keys/provision#ABCD1234"))
        XCTAssertEqual(link.url.absoluteString, "https://issuer.example.com:8443/keys/provision/#ABCD1234")
    }

    func testOtherLinksAreNotProductLinks() {
        for text in [
            "https://issuer.example.com/#ABCD-1234",            // a grant
            "https://issuer.example.com/provision",             // no code
            "https://issuer.example.com/provision/#nope",
            "https://issuer.example.com/provision/vault#ABCD-1234",
            "https://issuer.example.com/provision?x=1#ABCD-1234",
            "http://issuer.example.com/provision/#ABCD-1234",
            "shipkey://open?link=x"
        ] {
            XCTAssertNil(ProductLink(text), text)
        }
    }
}
