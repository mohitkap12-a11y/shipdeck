// Works with the Ed25519 key that signs updates, in Sparkle's own text format.
//   swift scripts/sparkle-key.swift new      prints a throwaway pair for tests: private, then public
//   swift scripts/sparkle-key.swift check    fails unless $SPARKLE_PRIVATE and $SPARKLE_PUBLIC belong together
import CryptoKit
import Foundation

func fail(_ why: String) -> Never {
    FileHandle.standardError.write(Data("error: \(why)\n".utf8))
    exit(1)
}

switch CommandLine.arguments.dropFirst().first {
case "new":
    let key = Curve25519.Signing.PrivateKey()
    print(key.rawRepresentation.base64EncodedString())
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "check":
    let env = ProcessInfo.processInfo.environment
    func read(_ name: String) -> Data {
        guard let text = env[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { fail("\(name) is empty") }
        guard let data = Data(base64Encoded: text) else { fail("\(name) is not a Sparkle key. Copy only the key itself, without quotes.") }
        return data
    }
    let secret = read("SPARKLE_PRIVATE"), expected = read("SPARKLE_PUBLIC")
    let actual: Data
    switch secret.count {
    case 32: actual = (try? Curve25519.Signing.PrivateKey(rawRepresentation: secret))?.publicKey.rawRepresentation ?? Data()
    case 96: actual = secret.suffix(32) // the format of older Sparkle versions ends with the public key
    default: fail("SPARKLE_PRIVATE has \(secret.count) bytes, expected 32 or 96")
    }
    guard actual == expected else { fail("the private and the public Sparkle key are not a pair. Apps built with this public key would refuse every update.") }
    print("The Sparkle keys belong together.")
default:
    fail("use new or check")
}
