// Ed25519 signing for Lorewright releases (MVP E4). Uses CryptoKit, nothing to install.
//   swift scripts/release-tool.swift keygen                 creates ~/.config/lorewright/release-ed25519.key (private, never in the repo)
//   swift scripts/release-tool.swift sign <file>             writes <file>.sig (base64)
//   swift scripts/release-tool.swift verify <file> <pubkey>  checks <file>.sig against the base64 public key
import CryptoKit
import Foundation

let args = CommandLine.arguments
let keyURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/lorewright/release-ed25519.key")
func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

switch args.count > 1 ? args[1] : "" {
case "keygen":
    if FileManager.default.fileExists(atPath: keyURL.path) { fail("A key already exists at \(keyURL.path)") }
    try FileManager.default.createDirectory(at: keyURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let k = Curve25519.Signing.PrivateKey()
    // created readable by the owner only from the start, never world-readable for a moment
    guard FileManager.default.createFile(atPath: keyURL.path, contents: Data(k.rawRepresentation.base64EncodedString().utf8), attributes: [.posixPermissions: 0o600]) else {
        fail("Could not write \(keyURL.path)")
    }
    print(k.publicKey.rawRepresentation.base64EncodedString())
case "pubkey":
    guard let s = try? String(contentsOf: keyURL, encoding: .utf8), let d = Data(base64Encoded: s.trimmingCharacters(in: .whitespacesAndNewlines)),
          let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) else { fail("No signing key at \(keyURL.path)") }
    print(k.publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard args.count > 2 else { fail("usage: sign <file>") }
    guard let s = try? String(contentsOf: keyURL, encoding: .utf8), let d = Data(base64Encoded: s.trimmingCharacters(in: .whitespacesAndNewlines)),
          let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) else { fail("No signing key at \(keyURL.path); run keygen first") }
    if let p = (try? FileManager.default.attributesOfItem(atPath: keyURL.path))?[.posixPermissions] as? NSNumber, p.intValue & 0o077 != 0 {
        FileHandle.standardError.write("warning: \(keyURL.path) is readable by others; run chmod 600 on it\n".data(using: .utf8)!)
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
    try (try k.signature(for: data).base64EncodedString() + "\n").write(toFile: args[2] + ".sig", atomically: true, encoding: .utf8)
    print("signed \(args[2])")
case "verify":
    guard args.count > 3, let pk = Data(base64Encoded: args[3]), let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pk) else { fail("usage: verify <file> <base64 public key>") }
    guard let data = FileManager.default.contents(atPath: args[2]),
          let sigText = try? String(contentsOfFile: args[2] + ".sig", encoding: .utf8),
          let sig = Data(base64Encoded: sigText.trimmingCharacters(in: .whitespacesAndNewlines)) else { fail("missing \(args[2]) or its .sig") }
    if pub.isValidSignature(sig, for: data) { print("signature ok: \(args[2])") } else { fail("SIGNATURE DOES NOT MATCH: \(args[2])") }
default:
    fail("usage: release-tool.swift keygen | pubkey | sign <file> | verify <file> <pubkey>")
}
