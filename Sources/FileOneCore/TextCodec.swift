import Foundation

/// A decoded text file together with the information needed to write it back unchanged.
public struct DecodedText: Equatable, Sendable {
    public var text: String
    public var encoding: String.Encoding
    public var hasBOM: Bool

    public init(text: String, encoding: String.Encoding, hasBOM: Bool) {
        self.text = text
        self.encoding = encoding
        self.hasBOM = hasBOM
    }
}

public enum TextCodecError: Error, LocalizedError, Equatable {
    case binaryContent
    case undecodable

    public var errorDescription: String? {
        switch self {
        case .binaryContent: return "The file contains binary data and can't be shown as text."
        case .undecodable: return "The file's text encoding couldn't be detected reliably."
        }
    }
}

public enum TextCodec {
    /// Decodes data, preserving BOM and encoding so `encode` can reproduce the same bytes.
    public static func decode(_ data: Data) throws -> DecodedText {
        if data.isEmpty { return DecodedText(text: "", encoding: .utf8, hasBOM: false) }
        let bytes = [UInt8](data.prefix(4))
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            guard let s = String(data: data.dropFirst(3), encoding: .utf8) else { throw TextCodecError.undecodable }
            return DecodedText(text: s, encoding: .utf8, hasBOM: true)
        }
        if bytes.starts(with: [0xFF, 0xFE]) {
            guard let s = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) else { throw TextCodecError.undecodable }
            return DecodedText(text: s, encoding: .utf16LittleEndian, hasBOM: true)
        }
        if bytes.starts(with: [0xFE, 0xFF]) {
            guard let s = String(data: data.dropFirst(2), encoding: .utf16BigEndian) else { throw TextCodecError.undecodable }
            return DecodedText(text: s, encoding: .utf16BigEndian, hasBOM: true)
        }
        // NUL bytes in the head strongly indicate binary content.
        if data.prefix(8192).contains(0) { throw TextCodecError.binaryContent }
        if let s = String(data: data, encoding: .utf8) {
            return DecodedText(text: s, encoding: .utf8, hasBOM: false)
        }
        // Common legacy encodings for Chinese/Western text. Validate by round-tripping.
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        for enc in [gb18030, String.Encoding.windowsCP1252] {
            if let s = String(data: data, encoding: enc), s.data(using: enc) == data {
                return DecodedText(text: s, encoding: enc, hasBOM: false)
            }
        }
        throw TextCodecError.undecodable
    }

    public static func encode(_ decoded: DecodedText) throws -> Data {
        guard var body = decoded.text.data(using: decoded.encoding, allowLossyConversion: false) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        if decoded.hasBOM {
            let bom: [UInt8]
            switch decoded.encoding {
            case .utf8: bom = [0xEF, 0xBB, 0xBF]
            case .utf16LittleEndian: bom = [0xFF, 0xFE]
            case .utf16BigEndian: bom = [0xFE, 0xFF]
            default: bom = []
            }
            body.insert(contentsOf: bom, at: 0)
        }
        return body
    }
}
