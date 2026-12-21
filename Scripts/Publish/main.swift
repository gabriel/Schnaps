import Darwin
import Foundation

struct GitHubRelease: Decodable {
    let tagName: String
    let isDraft: Bool
    let isPrerelease: Bool
}
struct Manifest: Codable, Equatable {
    let version: String
    let build: Int
    let channel: String
    let revision: String
}

@main struct Publisher {
    static func main() {
        do { try publish() } catch {
            FileHandle.standardError.write(Data("Release failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
    static func publish() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        let checkOnly = args == ["check-release-credentials"]
        let promote = args.first == "promote"
        guard let first = args.first, let channel = (promote || checkOnly) ? .stable : UpdateChannel(rawValue: first) else {
            throw PublishError(
                "Use make beta, make release, or make promote. Optional ARGS: --plan, --version X.Y.Z, --resume VERSION.")
        }
        var index = 1
        var seen = Set<String>()
        while index < args.count {
            let argument = args[index]
            guard ["--plan", "--version", "--resume"].contains(argument), seen.insert(argument).inserted else {
                throw PublishError("Unknown or repeated option: \(argument)")
            }
            index += argument == "--plan" ? 1 : 2
        }
        guard !(seen.contains("--version") && seen.contains("--resume")) else {
            throw PublishError("Use --version or --resume, not both.")
        }
        func option(_ name: String) throws -> String? {
            guard let index = args.firstIndex(of: name) else { return nil }
            guard args.indices.contains(index + 1), !args[index + 1].hasPrefix("--") else {
                throw PublishError("Missing value for \(name).")
            }
            return args[index + 1]
        }
        let planOnly = args.contains("--plan")
        let requested = try option("--version")
        let resume = try option("--resume")
        if promote && requested != nil {
            throw PublishError("make promote selects the latest published beta. Use make release to specify a version.")
        }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let manager = FileManager.default
        var runner = Runner(root: root)
        var config = try JSONDecoder().decode(
            [String: String].self, from: Data(contentsOf: root.appendingPathComponent("Config/Release.json")))
        guard let repository = config["repository"], repository == "rel-me/Schnaps",
            let account = config["keychainAccount"], let publicKey = config["publicEDKey"],
            let configuredVersion = config["version"], let configuredBuild = Int(config["build"] ?? "")
        else { throw PublishError("Invalid release configuration.") }
        let revision = try runner.run(["git", "rev-parse", "HEAD"], capture: true)
        if !planOnly && !checkOnly {
            try runner.run(["sh", "Scripts/check-release-source.sh"])
        }
        let lock = root.appendingPathComponent("build/Publish.lock")
        try manager.createDirectory(at: lock.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(lock.path, O_WRONLY | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else {
            let failure = errno
            switch failure {
            case EWOULDBLOCK:
                throw PublishError("Another publisher is running (build/Publish.lock).")
            case EISDIR:
                throw PublishError(
                    "Found a legacy build/Publish.lock directory. Remove it with rmdir only after verifying its publisher has stopped."
                )
            default:
                throw PublishError("Could not lock build/Publish.lock: \(String(cString: strerror(failure))).")
            }
        }
        // Keep the file so all invocations lock the same inode. macOS releases the lock when the descriptor closes.
        defer { close(descriptor) }
        let temporary = root.appendingPathComponent("build/Publish-\(UUID().uuidString)")
        try manager.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: temporary) }
        let tools = root.appendingPathComponent(".build/artifacts/sparkle/Sparkle/bin")
        if !manager.fileExists(atPath: tools.path) { try runner.run(["swift", "package", "resolve"]) }
        try ReleaseSigning.configure(&runner, planOnly: planOnly)
        let signer = tools.appendingPathComponent("sign_update").path
        let sparkle = runner.environment["SCHNAPS_SPARKLE_KEY_FILE"].map { ["--ed-key-file", $0] } ?? ["--account", account]
        func selectIdentity() throws {
            if runner.environment["SCHNAPS_SIGN_IDENTITY"] != nil { return }
            let paths = runner.environment["SCHNAPS_RELEASE_KEYCHAIN"].map { [$0] } ?? []
            let identities = try runner.run(["security", "find-identity", "-v", "-p", "codesigning"] + paths, capture: true)
                .split(separator: "\n").compactMap { line -> String? in
                    let quoted = line.split(separator: "\"")
                    return quoted.count > 1 && quoted[1].hasPrefix("Developer ID Application:")
                        ? String(quoted[1]) : nil
                }
            guard identities.count == 1 else {
                throw PublishError("Set SCHNAPS_SIGN_IDENTITY to the intended Developer ID Application identity.")
            }
            runner.environment["SCHNAPS_SIGN_IDENTITY"] = identities[0]
        }
        if checkOnly || runner.environment["SCHNAPS_SPARKLE_KEY_FILE"] != nil {
            try ReleaseSigning.verifySparkle(runner: runner, signer: signer, options: sparkle, publicKey: publicKey)
        }
        if checkOnly {
            try selectIdentity()
            guard let identity = runner.environment["SCHNAPS_SIGN_IDENTITY"], identity.hasPrefix("Developer ID Application:") else {
                throw PublishError("Expected a Developer ID Application identity.")
            }
            let probe = temporary.appendingPathComponent("signing-probe")
            try manager.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: probe)
            try runner.run(["codesign", "--force", "--sign", identity, "--timestamp=none"] + runner.keychainOptions + [probe.path])
            try runner.run(["codesign", "--verify", "--strict", probe.path])
            try NotarizationPreflight.validate(runner: runner, profile: runner.environment["SCHNAPS_NOTARY_PROFILE"] ?? "Schnaps")
            print("Verified Sparkle, Developer ID signing and Apple notarization credentials.")
            return
        }
        func releases() throws -> [GitHubRelease] {
            let json = try runner.run(
                [
                    "gh", "release", "list", "--repo", repository, "--limit", "100", "--json",
                    "tagName,isDraft,isPrerelease",
                ], capture: true)
            return try JSONDecoder().decode([GitHubRelease].self, from: Data(json.utf8))
        }
        func downloadFeed(tag: String) throws -> Data {
            let directory = temporary.appendingPathComponent(UUID().uuidString)
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            try runner.run([
                "gh", "release", "download", tag, "--repo", repository, "--pattern", "appcast.xml", "--dir",
                directory.path,
            ])
            let path = directory.appendingPathComponent("appcast.xml")
            try runner.run([signer] + sparkle + ["--verify", path.path])
            let data = try Data(contentsOf: path)
            _ = try ReleaseFeed.entries(data)
            return data
        }
        func latestRelease(_ available: [GitHubRelease], beta: Bool, includeDrafts: Bool = false)
            -> (tag: String, version: ReleaseVersion)?
        {
            available.compactMap { release -> (tag: String, version: ReleaseVersion)? in
                guard (includeDrafts || !release.isDraft), release.isPrerelease == beta,
                    release.tagName.hasPrefix("v"), let version = ReleaseVersion(String(release.tagName.dropFirst())),
                    (version.beta != nil) == beta
                else { return nil }
                return (release.tagName, version)
            }.max { $0.version < $1.version }
        }
        func seedFeeds(_ available: [GitHubRelease], includeDrafts: Bool = false) throws -> [Data] {
            var feeds: [Data] = []
            // Individual release feeds recover build allocation if a prior feed upload failed.
            for beta in [false, true] {
                if let release = latestRelease(available, beta: beta, includeDrafts: includeDrafts) {
                    feeds.append(try downloadFeed(tag: release.tag))
                }
            }
            if available.contains(where: { $0.tagName == "updates" && !$0.isDraft }) {
                feeds.append(try downloadFeed(tag: "updates"))
            }
            return feeds
        }
        let available = try releases()
        let initialFeeds = try seedFeeds(available, includeDrafts: true)
        let known = available.filter { $0.tagName.hasPrefix("v") }.map { String($0.tagName.dropFirst()) }
        let manifest: Manifest
        if let resume {
            guard ReleaseVersion(resume) != nil else { throw PublishError("Invalid resume version.") }
            manifest = try JSONDecoder().decode(
                Manifest.self,
                from: Data(contentsOf: root.appendingPathComponent("build/releases/\(resume)/release-manifest.json")))
            guard manifest.version == resume, manifest.revision == revision, manifest.channel == channel.rawValue else {
                throw PublishError("Resume must use the original commit and channel.")
            }
        } else {
            let version: ReleaseVersion
            if channel == .beta {
                version = try ReleasePlanning.nextBeta(
                    configured: configuredVersion, known: known, requested: requested)
            } else {
                let target: String
                if promote {
                    guard let beta = latestRelease(available, beta: true) else {
                        throw PublishError("No published beta release to promote.")
                    }
                    target = beta.version.base
                } else {
                    target = requested ?? configuredVersion
                }
                guard let stable = ReleaseVersion(target), stable.beta == nil
                else {
                    throw PublishError("Increase the stable version in Config/Release.json or use --version X.Y.Z.")
                }
                if known.compactMap(ReleaseVersion.init).contains(where: { $0.beta == nil && $0 >= stable }) {
                    throw PublishError(
                        promote
                            ? "Cannot promote \(stable.string): an equal or newer stable version already exists."
                            : "Increase the stable version in Config/Release.json or use --version X.Y.Z.")
                }
                version = stable
            }
            let builds = try initialFeeds.flatMap { try ReleaseFeed.entries($0).map(\.build) }
            manifest = Manifest(
                version: version.string,
                build: try ReleasePlanning.nextBuild(configured: configuredBuild, published: builds),
                channel: channel.rawValue, revision: revision)
        }
        let output = root.appendingPathComponent("build/releases/\(manifest.version)")
        let tag = "v\(manifest.version)"
        print("\(channel.title): \(manifest.version) (\(manifest.build)) from \(revision.prefix(12))")
        if planOnly { return }
        config["version"] = manifest.version
        config["build"] = String(manifest.build)
        config["defaultChannel"] = channel.rawValue
        let existing = available.first { $0.tagName == tag }
        guard existing == nil || resume != nil else {
            throw PublishError("Release \(tag) already exists; use --resume \(manifest.version).")
        }
        let ready = output.appendingPathComponent("packaged.txt")
        let manifestURL = output.appendingPathComponent("release-manifest.json")
        let packagedManifest = try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
        let reusePackage = manager.fileExists(atPath: ready.path) && packagedManifest == manifest
        if !reusePackage {
            guard existing == nil else {
                throw PublishError(
                    "Cannot rebuild files already uploaded to a release. Restore the original packaged artifacts before resuming."
                )
            }
            if manager.fileExists(atPath: output.path) { try manager.removeItem(at: output) }
            try manager.createDirectory(at: output, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: manifestURL)
        let configURL = output.appendingPathComponent("Release.json")
        try encoder.encode(config).write(to: configURL)
        runner.environment["SCHNAPS_RELEASE_CONFIG"] = configURL.path
        try selectIdentity()
        if !reusePackage {
            let profile = runner.environment["SCHNAPS_NOTARY_PROFILE"] ?? "Schnaps"
            try NotarizationPreflight.validate(runner: runner, profile: profile)
            try runner.run(["swift", "Scripts/release.swift"])
        }
        let dmg = output.appendingPathComponent("Schnaps-\(manifest.version).dmg")
        let appcast = output.appendingPathComponent("appcast.xml")
        try Runner(root: output, environment: runner.environment).run(["shasum", "-a", "256", "--check", "SHA256SUMS"])
        try runner.run(["codesign", "--verify", "--strict", dmg.path])
        try runner.run(["xcrun", "stapler", "validate", dmg.path])
        try runner.run([signer] + sparkle + ["--verify", appcast.path])
        let entry = try ReleaseFeed.entries(Data(contentsOf: appcast)).first
        guard let entry, entry.version == manifest.version, entry.build == manifest.build, entry.channel == channel
        else { throw PublishError("Packaged appcast does not match the release plan.") }
        try runner.run([signer] + sparkle + ["--verify", dmg.path, entry.signature])
        let notes = output.appendingPathComponent("release-notes.md")
        let authored = root.appendingPathComponent("releases/\(manifest.version).md")
        let noteText =
            manager.fileExists(atPath: authored.path)
            ? try String(contentsOf: authored, encoding: .utf8)
            : "Schnaps \(manifest.version)\n\n\(channel == .beta ? "Early build" : "Release") from commit \(revision).\n\nUniversal for Apple Silicon and Intel. Requires macOS 15 or later.\n"
        try Data(noteText.utf8).write(to: notes)
        let files = [
            dmg.path, output.appendingPathComponent("Schnaps.dmg").path, appcast.path,
            output.appendingPathComponent("SHA256SUMS").path,
            output.appendingPathComponent("release-manifest.json").path,
        ]
        if existing == nil {
            try runner.run(
                [
                    "gh", "release", "create", tag, "--repo", repository, "--draft", "--target", revision,
                    "--title", "Schnaps \(manifest.version)", "--notes-file", notes.path,
                ] + (channel == .beta ? ["--prerelease"] : []) + files)
        } else if existing?.isDraft == true {
            // Draft artifacts are not public. Published archives are never overwritten.
            try runner.run(["gh", "release", "upload", tag, "--repo", repository, "--clobber"] + files)
        } else {
            let downloaded = temporary.appendingPathComponent("published")
            try manager.createDirectory(at: downloaded, withIntermediateDirectories: true)
            try runner.run([
                "gh", "release", "download", tag, "--repo", repository, "--pattern", "release-manifest.json", "--dir",
                downloaded.path,
            ])
            let prior = try JSONDecoder().decode(
                Manifest.self, from: Data(contentsOf: downloaded.appendingPathComponent("release-manifest.json")))
            guard prior.revision == revision, prior.build == manifest.build, prior.channel == manifest.channel else {
                throw PublishError("Published release belongs to a different plan.")
            }
        }
        // Refresh immediately before publication; catch a build claimed by another publisher.
        let fresh = try releases()
        let feeds = try seedFeeds(fresh)
        let reservedFeeds = try seedFeeds(fresh, includeDrafts: true)
        let newer = try reservedFeeds.flatMap { try ReleaseFeed.entries($0) }.contains {
            $0.build >= manifest.build && $0.version != manifest.version
        }
        guard !newer else {
            throw PublishError(
                "Another release claimed this build or a newer build. Plan a new release before publishing.")
        }
        if existing == nil || existing?.isDraft == true {
            try runner.run([
                "gh", "release", "edit", tag, "--repo", repository, "--draft=false", "--prerelease=\(channel == .beta)",
                "--latest=\(channel == .stable)",
            ])
        }
        let combined = temporary.appendingPathComponent("appcast.xml")
        try ReleaseFeed.merge(feeds + [Data(contentsOf: appcast)]).write(to: combined)
        try runner.run([signer] + sparkle + [combined.path])
        try runner.run([signer] + sparkle + ["--verify", combined.path])
        if fresh.contains(where: { $0.tagName == "updates" }) {
            try runner.run(["gh", "release", "upload", "updates", "--repo", repository, "--clobber", combined.path])
        } else {
            try runner.run([
                "gh", "release", "create", "updates", "--repo", repository, "--target", revision, "--prerelease",
                "--latest=false",
                "--title", "Sparkle update feed", "--notes",
                "Signed Stable and Beta update feed. Download app releases from their versioned release pages.",
                combined.path,
            ])
        }
        print("Published https://github.com/\(repository)/releases/tag/\(tag)")
        print("Signed channel feed: \(config["feedURL"]!)")
    }
}
