// Verify the actual Sparkle enclosures against the public key shipped in Arcadia.
// The signing account alone cannot catch a mismatched release key.
import CryptoKit
import Foundation

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("Update verification failed: \(reason)\n".utf8))
    exit(1)
}

let args = CommandLine.arguments
guard args.count == 4, let rawKey = Data(base64Encoded: args[1]) else { fail("expected key, feed and archive") }
let key = try Curve25519.Signing.PublicKey(rawRepresentation: rawKey)
let feed = try XMLDocument(contentsOf: URL(fileURLWithPath: args[2]), options: .nodeLoadExternalEntitiesNever)
let zip = URL(fileURLWithPath: args[3])
let ns = "http://www.andymatuschak.org/xml-namespaces/sparkle"
guard let item = try feed.nodes(forXPath: "/rss/channel/item[1]").first as? XMLElement,
      let version = item.elements(forLocalName: "shortVersionString", uri: ns).first?.stringValue,
      let full = item.elements(forName: "enclosure").first else { fail("missing release") }
let base = "https://github.com/shepardxia/arcadia/releases/download/v\(version)/"
guard full.attribute(forName: "url")?.stringValue == base + zip.lastPathComponent else { fail("wrong archive URL") }
for case let entry as XMLElement in try item.nodes(forXPath: ".//enclosure") {
    guard let url = entry.attribute(forName: "url")?.stringValue,
          let name = URL(string: url)?.lastPathComponent, url == base + name,
          let encoded = entry.attribute(forLocalName: "edSignature", uri: ns)?.stringValue,
          let signature = Data(base64Encoded: encoded) else { fail("invalid enclosure") }
    let data = try Data(contentsOf: zip.deletingLastPathComponent().appendingPathComponent(name), options: .mappedIfSafe)
    guard entry.attribute(forName: "length")?.stringValue == String(data.count),
          key.isValidSignature(signature, for: data) else { fail("invalid length or signature for \(name)") }
    print("Verified Sparkle signature for \(name)")
}
