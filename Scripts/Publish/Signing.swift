import CryptoKit
import Darwin
import Foundation
import Security

/// The local settings contain paths and a profile name only. Keep the Apple
/// identity in its dedicated keychain and the existing Sparkle export private.
struct ReleaseSigning: Decodable {
    let keychain: String
    let passwordFile: String
    let notaryProfile: String

    static func requirePrivate(_ path: String, directory: Bool = false) throws {
        var info = stat()
        guard path.hasPrefix("/"), lstat(path, &info) == 0, info.st_uid == getuid(),
            info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG), info.st_mode & 0o077 == 0
        else {
            throw PublishError("Expected an owner-only, non-symlink \(directory ? "directory" : "file") at \(path).")
        }
    }

    static func configure(_ runner: inout Runner, planOnly: Bool) throws {
        let override = runner.environment["SCHNAPS_RELEASE_SIGNING_DIR"]
        if let override { try requirePrivate(override, directory: true) }
        let directory = override.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Schnaps Release")
        let settings = directory.appendingPathComponent("signing.json")
        // Only the publisher sets these for its packaging subprocesses.
        runner.environment.removeValue(forKey: "SCHNAPS_RELEASE_KEYCHAIN")
        runner.environment.removeValue(forKey: "SCHNAPS_SPARKLE_KEY_FILE")
        var info = stat()
        if override == nil && lstat(settings.path, &info) != 0 && errno == ENOENT { return }
        try requirePrivate(directory.path, directory: true)
        try requirePrivate(settings.path)
        let config = try JSONDecoder().decode(Self.self, from: Data(contentsOf: settings))
        let sparkle = directory.appendingPathComponent("sparkle-key").path
        try requirePrivate(sparkle)
        runner.environment["SCHNAPS_SPARKLE_KEY_FILE"] = sparkle
        if planOnly { return }

        try requirePrivate(config.keychain)
        try requirePrivate(config.passwordFile)
        let password = try Data(contentsOf: URL(fileURLWithPath: config.passwordFile))
        var reference: SecKeychain?
        guard !password.isEmpty, !config.notaryProfile.isEmpty,
            SecKeychainOpen(config.keychain, &reference) == errSecSuccess, let reference,
            password.withUnsafeBytes({ bytes in
                SecKeychainUnlock(reference, UInt32(bytes.count), bytes.baseAddress, true)
            }) == errSecSuccess
        else { throw PublishError("Could not unlock the dedicated release keychain. Check signing.json and the unlock file.") }
        runner.environment["SCHNAPS_RELEASE_KEYCHAIN"] = config.keychain
        runner.environment["SCHNAPS_NOTARY_PROFILE"] = runner.environment["SCHNAPS_NOTARY_PROFILE"] ?? config.notaryProfile
    }

    static func verifySparkle(runner: Runner, signer: String, options: [String], publicKey: String) throws {
        let manifest = "Config/Release.json"
        let signature = try runner.run([signer] + options + ["-p", manifest], capture: true)
        guard let key = Data(base64Encoded: publicKey), let bytes = Data(base64Encoded: signature),
            try Curve25519.Signing.PublicKey(rawRepresentation: key).isValidSignature(
                bytes, for: Data(contentsOf: runner.root.appendingPathComponent(manifest)))
        else { throw PublishError("Sparkle signing key does not match Config/Release.json.") }
    }
}
