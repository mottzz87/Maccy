// Signs an update archive with the Sparkle EdDSA (Ed25519) private key.
// Usage: SPARKLE_ED_PRIVATE_KEY=<base64 32-byte seed> swift sparkle_sign.swift <file> <expected-public-key-base64>
// Prints the base64 signature (sparkle:edSignature) to stdout.
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 3 else {
  FileHandle.standardError.write("usage: sparkle_sign.swift <file> <expected-public-key-base64>\n".data(using: .utf8)!)
  exit(2)
}
guard let seedB64 = ProcessInfo.processInfo.environment["SPARKLE_ED_PRIVATE_KEY"],
      let seed = Data(base64Encoded: seedB64.trimmingCharacters(in: .whitespacesAndNewlines)),
      seed.count == 32 else {
  FileHandle.standardError.write("SPARKLE_ED_PRIVATE_KEY must be base64 of a 32-byte Ed25519 seed\n".data(using: .utf8)!)
  exit(2)
}
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
let publicB64 = key.publicKey.rawRepresentation.base64EncodedString()
guard publicB64 == args[2] else {
  FileHandle.standardError.write("private key does not match SUPublicEDKey in Info.plist\n".data(using: .utf8)!)
  exit(1)
}
let data = try Data(contentsOf: URL(fileURLWithPath: args[1]))
let signature = try key.signature(for: data)
print(signature.base64EncodedString())
