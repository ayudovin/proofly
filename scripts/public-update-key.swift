// Reads a private update key for Sparkle on standard input and prints its public key. Both are in Sparkle's own format.
import CryptoKit
import Foundation

guard let line = readLine(), let seed = Data(base64Encoded: line), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed)
else { FileHandle.standardError.write(Data("Not a private update key.\n".utf8)); exit(1) }
print(key.publicKey.rawRepresentation.base64EncodedString())
