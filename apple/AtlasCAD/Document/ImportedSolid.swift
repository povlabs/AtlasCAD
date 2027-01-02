import CryptoKit
import Foundation

/// The exact solid of a STEP file, as the core stores it. Only the core can read
/// `data`, and damaged data could crash it. So a stored solid whose data does not
/// match its checksum cannot be decoded.
struct ImportedSolid: Codable, Equatable, Sendable {
    let fileName: String
    let data: Data
    /// Lowercase hex of `data`.
    let sha256: String

    init(fileName: String, data: Data) {
        self.fileName = fileName
        self.data = data
        sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(fileName: try values.decode(String.self, forKey: .fileName),
                  data: try values.decode(Data.self, forKey: .data))
        guard !data.isEmpty, try values.decode(String.self, forKey: .sha256) == sha256 else {
            throw DecodingError.dataCorruptedError(forKey: .data, in: values,
                                                   debugDescription: "the solid does not match its checksum")
        }
    }
}
