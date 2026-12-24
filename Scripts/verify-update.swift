// CryptoKit checks Ed25519 signatures.
import CryptoKit
// Foundation reads the file.
import Foundation

// Checks that a file's signature belongs to a public key, the way the updater will.
// Usage: swift verify-update.swift <file> <signature, base64> <public key, base64>

// What it's told.
let arguments = CommandLine.arguments
// All three, readable.
guard arguments.count == 4, let file = try? Data(contentsOf: URL(fileURLWithPath: arguments[1])),
    let signature = Data(base64Encoded: arguments[2]), let raw = Data(base64Encoded: arguments[3]),
    let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
else {
    // Something isn't what it should be.
    exit(EXIT_FAILURE)
}
// Yes or no.
exit(key.isValidSignature(signature, for: file) ? EXIT_SUCCESS : EXIT_FAILURE)
