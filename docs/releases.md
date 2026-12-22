# Releases and Sparkle updates

## Configuration

`Config/Release.json` is the version/build and update configuration. Increase both `version` and the monotonically increasing `build` before a release. The first public release is 0.3.0 (3).

Legacy clients use `https://github.com/gabriel/Schnaps/releases/latest/download/appcast.xml`, which redirects to the repository under `rel-me`. Keep the old repository path available for GitHub’s redirects, including those used by historical enclosure URLs. New builds use the combined Stable/Beta feed described below. Each latest stable release must include its signed feed and the stable `Schnaps.dmg` download alias. Enclosures use immutable versioned GitHub release asset URLs.

The public Ed25519 key is safe to commit. By default the private key is stored in the macOS login Keychain under account `com.gabrielhandford.Schnaps`. Never export it into this repository. Preserve it for future releases; Sparkle key rotation requires following Sparkle's signed-update migration procedure.

## Local prerequisites

- Xcode with Swift 6 support. Icons use the checked-in transparent ICNS on every supported macOS version.
- SwiftPM dependencies resolved: `swift package resolve`.
- An installed Developer ID Application certificate with its private key.
- A valid `notarytool` Keychain credential profile for the certificate's developer team.
- Sparkle's Ed25519 signing key in Keychain. For a new project only, generate it with `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account com.gabrielhandford.Schnaps`, then update the public key in the release config before shipping.

## Unattended signing over SSH

The Make publisher reads `~/Library/Application Support/Schnaps Release/signing.json`
when present. To use another directory, set `SCHNAPS_RELEASE_SIGNING_DIR`
to its absolute path. An explicit directory requires a valid configuration.
Without either setting the publisher uses the login Keychain. Create the
directory with mode 700 under the release account and keep the settings,
Keychain, password file and Sparkle export owner-only (mode 600 or 400).
Use absolute paths to a dedicated file Keychain and its raw password file.
The password file must contain the exact password bytes without a trailing newline.

```json
{
  "keychain": "/Users/release/Library/Application Support/Signing/signing.keychain-db",
  "passwordFile": "/Users/release/Library/Application Support/Signing/keychain-password",
  "notaryProfile": "Schnaps"
}
```

The Keychain must contain the existing Developer ID Application identity
authorized for `codesign` and a validated notarization profile for the same team.
An existing dedicated Keychain and profile for that team can be reused.
Otherwise import the identity into a separate Keychain using Keychain Access
and run `xcrun notarytool store-credentials Schnaps --keychain /absolute/path/to/signing.keychain-db`.
Keep the login Keychain as the macOS default. The publisher unlocks the
selected Keychain without changing the search list.

On the original signing Mac, export the **existing** Sparkle key once to an
owner-only directory outside the checkout. Use the pinned
`.build/artifacts/sparkle/Sparkle/bin/generate_keys --account com.gabrielhandford.Schnaps -x /private/path/sparkle-key`.
Transfer it securely to `sparkle-key` beside `signing.json` and remove the
temporary export. Anyone with access to the release files can sign updates.
Never put key contents or passwords in shell arguments, Git or logs.

Run `make check-release-credentials` under the release account. It verifies a
test signature against the public key in `Config/Release.json`, signs and
verifies a temporary executable and queries Apple without publishing.
Once this passes, `make beta`, `make release` and `make promote` use these
settings for signing and notarization, including feed updates and retries.
Git and GitHub CLI access must also work in that session. A configured but
incomplete setup stops the publisher. Direct Swift packaging below uses
interactive defaults unless launched by the publisher.

## Build and notarize

```sh
export SCHNAPS_SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)'
export SCHNAPS_NOTARY_PROFILE='your-notarytool-profile'
swift test
swift Scripts/release.swift
```

The release script builds a universal app, signs nested Sparkle code from the inside out with hardened runtime and secure timestamps, verifies the app, notarizes and staples it, and checks Gatekeeper assessment. It creates a compressed DMG with the app and Applications symlink, signs/notarizes/staples the DMG, and verifies the disk image. It then generates and validates the signed Sparkle appcast and archive signatures, a stable download alias, and SHA-256 checksums.

If DMG signing reports a missing secure timestamp or an unavailable timestamp service, the packager retries signing twice. If all attempts fail, check that the release Mac can reach `timestamp.apple.com` and rerun the original command. The DMG must be signed with a secure timestamp before it is submitted for notarization.

Outputs are under `build/releases/<version>/`. Notarization reports stay there for inspection; do not publish those operational reports. Keep Sparkle signing keys, Developer ID private keys, and notarization credentials outside source control.

The build script retains symlinks and executable permissions when embedding `Sparkle.framework`, and includes its license acknowledgment. It never uses `codesign --deep` to produce signatures; `--deep --strict` is used only for verification.

## Publish

Merge reviewed code only after CI passes. Run the release from the merged commit, then create a GitHub release at its version tag. Upload:

- `Schnaps-<version>.dmg`: immutable Sparkle update archive.
- `Schnaps.dmg`: byte-identical alias for the website's latest download.
- `appcast.xml`: signed feed generated from that archive.
- `SHA256SUMS` and release notes.

Example:

```sh
gh release create v0.3.0 \
  build/releases/0.3.0/Schnaps-0.3.0.dmg \
  build/releases/0.3.0/Schnaps.dmg \
  build/releases/0.3.0/appcast.xml \
  build/releases/0.3.0/SHA256SUMS \
  --title 'Schnaps 0.3.0' --notes-file releases/0.3.0.md
```

Verify the public feed and download URLs and test **Check for Updates…** in the installed app. First release validation can verify the current-version response; a full upgrade installation requires a second real version. Never modify a signed feed or release notes without regenerating its signature. Never replace the bytes of an archive that an existing signed feed references.

The website is deployed with Wrangler from `website/`. Cloudflare provisions HTTPS for the custom domain; registrar ownership must be configured first. Keep GitHub source publishing, DMG release publishing, and website deployment as distinct verifiable steps.

## Stable and Beta channels

About Schnaps → Updates → Channel offers Stable and Beta. Stable is the default for normal builds; a fresh beta install defaults to Beta. An explicit choice persists across builds. Beta permits Sparkle's `beta` channel plus normal stable updates; Stable permits only normal releases. Switching to Stable does not downgrade an already installed beta: it receives the next stable build with a higher build number.

New builds use `https://getschnaps.com/appcast.xml`, a byte-identical first-party proxy of the signed combined feed at `https://github.com/rel-me/Schnaps/releases/download/updates/appcast.xml`. The app routes archive requests through its first-party proxy without modifying signed feed or archive bytes. The `updates` prerelease is only a feed host. Existing clients keep using the stable latest-release feed; stable releases still publish `appcast.xml` and `Schnaps.dmg` at the legacy latest-release URLs. Beta releases are GitHub prereleases and never become Latest or replace the stable website download.

Development builds are packaged as `build/SchnapsDebug.app` with a separate bundle identifier, a D badge beside the menu bar icon, and no Sparkle feed URL or update public key. They do not start Sparkle or offer release updates. Their app identity (for example `SchnapsDebug.app`) can differ from the published `Schnaps.app`, so Sparkle cannot install the release into them even when both signatures are valid. Rebuild development apps to update them. To test beta updates, open `/Applications/Schnaps.app` and select About Schnaps → Updates → Channel → Beta, then Check for Updates….

### One-command beta publication

```sh
make plan-beta                 # Read-only plan; no release is published
make beta                      # Build, sign, notarize, and publish the next beta
make beta ARGS='--version 0.7.0' # Start a new beta series explicitly
```

The publisher uses the Keychain notary profile `Schnaps` by default and automatically selects a Developer ID Application identity only when exactly one is installed. Override `SCHNAPS_SIGN_IDENTITY` and `SCHNAPS_NOTARY_PROFILE` when needed. macOS may request access to signing keys; approve those prompts in macOS. For unattended signing, configure the dedicated credentials below.

If the notarization preflight reports HTTP 403 with a missing or expired agreement, the team's Account Holder must sign in to [Apple Developer](https://developer.apple.com/account/) and accept the required agreements, then retry `make beta` (or the original publish target). This is an Apple account requirement; changing the Keychain profile does not resolve it. See [Apple's access guidance](https://developer.apple.com/help/account/access/resolving-access-issues). A failure at this preflight happens before packaging or uploading, so rerun the original command after resolving it. Other preflight failures preserve the `notarytool` diagnostic; only an explicit missing Keychain profile error recommends changing `SCHNAPS_NOTARY_PROFILE`.

`make beta`, `make release`, and `make promote` require `main` with no staged, unstaged, or untracked changes. The current commit must exactly match the live `origin/main`; publishing fails if the remote cannot be verified, or local `main` is behind, ahead, or diverged. These checks also apply with `ARGS='--plan'` and `--resume`. Use `make plan-beta` to preview a version from any branch without publishing. Version planning considers existing release tags, signed feeds, and reserved draft builds. It increments the beta suffix and chooses a globally increasing internal build number. The checked-in stable version/build is not changed. A generated `Release.json` supplies overrides to both the app builder and packager; beta bundles contain `SchnapsUpdateChannel=beta` and beta appcast items contain `sparkle:channel=beta`.

The publisher stages a draft with immutable versioned archives, publishes it as a prerelease, then merges, signs, verifies, and uploads the combined channel feed. Only the combined feed is overwritten. Versioned public archives are never replaced. Both individual release feeds and the combined feed participate in build allocation, including after a failed feed upload. A local lock prevents overlapping publishers on one Mac, and a final feed refresh detects build numbers claimed by another publisher.

If publication fails after packaging, keep `build/releases/<version>/` and resume from the original commit:

```sh
make beta ARGS='--resume 0.6.3-beta.1'
```

Resume validates the manifest, checksums, stapling, code signature, appcast signature, and archive signature before publishing. It can finish a draft or repair a missing combined-feed upload without changing public archive bytes. A fresh invocation can rebuild unpublished local output. It only reuses a completed package that matches the current release plan, including the commit.

macOS releases the lock when the publisher exits, even if interrupted. Leave the `build/Publish.lock` file in place so publishers share the same lock. If an earlier publisher left a `build/Publish.lock` directory, verify its publisher has stopped and remove the directory once with `rmdir build/Publish.lock`.

For stable releases, update `Config/Release.json` to the intended stable version and publish from merged `main` with `make release`. The same publisher updates both the legacy stable assets and combined channel feed. The allocated build number is always higher than all known stable/beta builds, even when the checked-in build was lower. Authored notes in `releases/<version>.md` are embedded; otherwise a concise commit-based note is generated.

Run `make promote` to use the highest published beta version as the basis for a stable release. For example, `0.7.6-beta.3` becomes `0.7.6`. The publisher builds, signs, notarizes, and publishes the stable release from the current `main` commit. It skips draft betas and stops if an equal or newer stable version already exists. Preview the selection with `make promote ARGS='--plan'` or resume an interrupted promotion with `make promote ARGS='--resume 0.7.6'` using the stable version from the original run.
