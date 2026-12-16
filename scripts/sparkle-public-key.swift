// Prints the public half of a Sparkle private key (base64, as generate_keys -x exports it) read from stdin.
// Release CI uses it to refuse a signing key that the app would not trust.
import CryptoKit
import Foundation

let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
guard let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), data.count >= 32,
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data.prefix(32)) else {
    FileHandle.standardError.write(Data("not a Sparkle EdDSA private key\n".utf8))
    exit(1)
}
print(key.publicKey.rawRepresentation.base64EncodedString())
