import Foundation

/// The code signature macOS keeps of a running program (`csops`, CS_OPS_BLOB): its code directory, which names the
/// program and its team and holds the hashes of its code, and the certificate's signature over that directory. It is
/// there also when the program's file is gone, as an earlier Cra's is after an update (#2903). The names in it are only
/// claims until the hash and the certificate are checked (`MCPPeerIdentity.deletedBridge`).
public struct MCPPeerSignature: Equatable, Sendable {
    /// The code directory's bytes, header and all: what the certificate signed and what macOS hashes.
    public let codeDirectory: Data
    /// The CMS message with the certificate's signature.
    public let certificateSignature: Data
    public let signingID: String?
    public let teamID: String?
    public let adHoc: Bool
    public let hardened: Bool

    private static let superBlobMagic = 0xfade_0cc0, directoryMagic = 0xfade_0c02, signatureMagic = 0xfade_0b01
    private static let directorySlot = 0, signatureSlot = 0x10000
    private static let adHocFlag = 0x2, runtimeFlag = 0x1_0000
    private static let sha256: UInt8 = 2
    /// No signature is near this large; a length beyond it isn't read (Cra's own is about 100 KB).
    public static let maxLength = 16 << 20

    /// The length a blob's first 8 bytes give for the whole of it.
    public static func length(ofHeader header: [UInt8]) -> Int? {
        guard header.count >= 8 else { return nil }
        let length = header[4..<8].reduce(0) { $0 << 8 | Int($1) }
        return (12...maxLength).contains(length) ? length : nil
    }

    /// Nil for anything but one SHA-256 code directory and one certificate signature, each wholly inside the blob.
    public init?(blob: Data) {
        guard let whole = Self.length(ofHeader: [UInt8](blob.prefix(8))), whole <= blob.count else { return nil }
        // macOS hands out the file's whole signature area, with the padding codesign leaves after the blob.
        let bytes = [UInt8](blob.prefix(whole))
        guard Self.number(bytes, 0) == Self.superBlobMagic,
              let count = Self.number(bytes, 8), (1...64).contains(count) else { return nil }
        var directory: [UInt8]?, signature: [UInt8]?
        for i in 0..<count {
            guard let slot = Self.number(bytes, 12 + i * 8), let offset = Self.number(bytes, 16 + i * 8) else { return nil }
            guard slot == Self.directorySlot || slot == Self.signatureSlot else { continue }
            guard offset >= 12 + count * 8, let magic = Self.number(bytes, offset), let length = Self.number(bytes, offset + 4),
                  length >= 8, length <= bytes.count - offset else { return nil }
            let part = Array(bytes[offset..<(offset + length)])
            if slot == Self.directorySlot {
                guard directory == nil, magic == Self.directoryMagic else { return nil }
                directory = part
            } else {
                guard signature == nil, magic == Self.signatureMagic else { return nil }
                signature = Array(part.dropFirst(8))
            }
        }
        guard let directory, let signature, !signature.isEmpty, directory.count >= 44, directory[37] == Self.sha256,
              let version = Self.number(directory, 8), let flags = Self.number(directory, 12) else { return nil }
        codeDirectory = Data(directory)
        certificateSignature = Data(signature)
        adHoc = flags & Self.adHocFlag != 0
        hardened = flags & Self.runtimeFlag != 0
        signingID = Self.string(directory, at: 20)
        teamID = version >= 0x20200 ? Self.string(directory, at: 48) : nil
    }

    /// A big-endian 32-bit number at `offset`, nil past the end.
    private static func number(_ bytes: [UInt8], _ offset: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - 4 else { return nil }
        return bytes[offset..<(offset + 4)].reduce(0) { $0 << 8 | Int($1) }
    }

    /// The text whose offset is stored at `field`, up to its closing zero.
    private static func string(_ bytes: [UInt8], at field: Int) -> String? {
        guard let start = number(bytes, field), start >= 44, start < bytes.count,
              let end = bytes[start...].firstIndex(of: 0), end > start else { return nil }
        return String(bytes: bytes[start..<end], encoding: .utf8)
    }
}
