# Schnaps

<img src="Assets/Previews/Schnaps.png" width="128" alt="Liquid-glass Schnaps bottle with blueprint measurement lines">

**Schnaps is a free screen ruler for macOS.** Measure the gap between two buttons, check an icon’s size in points or pixels, and copy dimensions as CSS or capture a screenshot.

[Website](https://getschnaps.com) · [Download for Mac](https://getschnaps.com/download) · [Releases](https://github.com/gabriel/Schnaps/releases) · [Documentation](docs/README.md)

<img src="Assets/Previews/Schnaps-Demo.gif" width="440" alt="Schnaps measures the spacing between lines, switches to Measure Area with S, selects “fig. 6” and copies the selection as a screenshot with C.">

## Requirements and installation

macOS 15 or later. The app is universal for Apple Silicon and Intel.

1. Download and open the DMG.
2. Drag **Schnaps** into **Applications**, then launch it.
3. For edge detection, allow **Screen Recording** in **Schnaps → Settings → Permissions** and enable Schnaps in macOS privacy settings. Relaunch if macOS asks.

Manual area measurement works without Screen Recording permission. The app runs in the menu bar; reopening it shows the native settings window. The Dock icon and app menu appear while Settings, a preview, or Text Inspector is open, including minimized windows. Enable **Always show in dock** in General settings to keep the Dock icon visible after closing these windows. This is off by default and takes effect immediately.

## Tools

**Find Dimensions — ⇧⌘E**

Move the pointer to measure independent horizontal and vertical distances through nearby edges. Click to hold a reading, or drag loosely around an object to snap to its foreground bounds. Right-click or press A to toggle area snapping. Schnaps remembers the setting for future drags. Press H or V to pin one distance; Space pins both. Find Dimensions uses logical screen points on every display.

**Measure Area — ⇧⌘M**

Drag an exact rectangle. Move it by dragging inside, resize a corner, or use arrow keys to nudge. Shift-drag makes a square. Option-drag or right-drag bypasses object snapping in Find Dimensions.

| Action | Shortcut |
| --- | --- |
| Copy dimensions / CSS | Return / Shift-Return |
| Copy / save screenshot | C / P |
| Toggle screenshot padding | Hold Option with C / P |
| Switch overlay colors | X |
| Pin measurement | Space |
| Pin horizontal / vertical distance | H / V |
| Add horizontal / vertical guide | Shift-H / Shift-V |
| Move / resize selection | Arrows / Option-Arrows |
| Nudge by ten units | Add Shift |
| Switch points / display pixels in Measure Area | U |
| Switch tools | S |
| Change tolerance | T / Shift-T |
| Adjust tolerance in Find Dimensions | Scroll up / down |
| Toggle area snapping in Find Dimensions | Right-click / A |
| Refresh snapshot and clear measurements in Find Dimensions | R |
| Clear measurements | Command-K |
| Close overlay | Escape |

Color tolerance has six presets: Zero, Lowest, Low, Medium, High, and Highest. Choose one in the menu bar or Tolerance settings. Scroll during Find Dimensions to move between presets; disable this in Tolerance settings if preferred. Measurements respond immediately, while pins and manually drawn rectangles retain their geometry.

While you measure, the Schnaps menu bar icon shows the active tool. Brief messages such as **Pinned** and **Copied** appear beside the icon. Click it to see the current selection or held dimensions, tool settings, the latest result or error, and **Stop Measuring**. The menu stays available even when the screen is frozen.

If the menu bar is hidden, feedback appears beside your measurement or pointer. To measure the menu bar itself, turn off **Settings → General → Show in menu bar** and start the tool with a shortcut.

Detection uses color contrast, so solid UI surfaces work best. Gradients, shadows, text, and photos can yield partial or broad measurements. Manual selection is always available. CSS clipboard output uses logical screen coordinates.

## Settings

Global shortcuts can be changed or cleared in **Settings → Shortcuts**, with conflict detection and a restore-defaults button. In-tool keys remain fixed.

Settings include customizable tolerance presets, clipboard formats, Retina scaling, aspect ratios, snapping, live/frozen capture, screenshot export, login items, and appearance. See [measurement preferences](docs/preferences.md) for details. Each display uses its own scale and measurement canvas. The overlay keeps pins in memory for each tool and display while the app runs.

<img src="Assets/Previews/Schnaps-Settings.png" width="776" alt="Schnaps Settings open to Appearance, with controls for animations, overlay and guide colors, and automatic contrast">

## Design tools

Rulers, guides, frames, design grids/mockup overlays, screen templates, Loupe, Crosshair, text inspection, and image/window previews are available from the Design Tools menu and optional native floating Tool Overlay. The overlay is hidden by default; enable it in the menu bar to keep it present across restarts. The compact toolbar has no title bar or window controls. Its inspector button opens tool controls in a popover; Text Inspector and previews use separate windows. Use Control-Command-E to edit markers on screen; Escape dismisses the most recently shown tool; repeat to clear the screen. Turn off Edit on Screen to keep markers visible and click-through. Geometry, colors, and project layouts persist. See the [design tools guide](docs/design-tools.md) for shortcuts, permissions, and integration limits.

## Updates and privacy

**Check for Updates…** is available in **Settings → About Schnaps**, the menu-bar menu, and app menu. About also includes the Stable/Beta channel selector and automatic update check and installation preferences. Sparkle manages update checks and its standard permission flow. Updates and the appcast are signed with Ed25519; published app bundles and DMGs are Developer ID signed and notarized.

Screen images stay in memory on your Mac unless you explicitly copy or save a screenshot. No screenshots or inspected text are sent as analytics. There are no app accounts. Update checks and downloads use a first-party proxy for signed GitHub releases. The optional responsive preview contacts websites you open. Accessibility is needed only for resizing another app’s attached window; Screen Recording is needed for live pixel/window inspection. Manually placed markers and text tools work without either permission. The website is hosted on Cloudflare and uses cookie-free Cloudflare Web Analytics for visits, page views, and referrers. See [updates and release process](docs/releases.md).

## Build from source

Install [mise](https://mise.jdx.dev/getting-started.html) **2026.8.8** and Xcode (including its additional components and accepted license). Place Xcode at `/Applications/Xcode.app`, then run from the repository root:

```sh
mise trust
mise install
mise run setup
mise run test
mise exec -- make dev-open
```

`mise.toml` and `mise.lock` pin Node/npm, Python, GitHub CLI, Wrangler, and the WebP encoders for both Apple Silicon and Intel. It also selects the installed Xcode through `DEVELOPER_DIR`, keeping Swift, the macOS SDK, asset compilers, and signing/notarization tools together. Git, Make, shell commands, and macOS utilities come with macOS/Xcode. Sparkle and its release tools are pinned by SwiftPM. Signing identities, notarization credentials, and GitHub/Cloudflare authentication must be configured per developer.

Activate mise in your shell to use the commands below directly, or prefix them with `mise exec --`. For Xcode installed elsewhere, export `DEVELOPER_DIR=/path/to/Xcode.app/Contents/Developer` before running mise. Local builds use the installed Xcode version; CI explicitly selects and checks Xcode 16.4 and 26.3. Set `SCHNAPS_XCODE_VERSION` to require an exact version during `mise run setup`. CI installs the same pinned tools through `jdx/mise-action`. If an already-active shell still reports the removed `/Applications/Xcode_26.3.app` path, run `unset DEVELOPER_DIR SCHNAPS_XCODE_VERSION` and then `mise exec -- xcodebuild -version` to reload the default.

Run `make dev-open` to build, install, and launch `/Applications/SchnapsDebug.app`. `make dev` is an alias. Repeating the command quits the previous debug instance and replaces it at the same path. Debug uses its own bundle identifier (`com.gabrielhandford.Schnap.debug`), settings, and privacy permissions, separate from the release app.

The installer automatically signs with your Apple Development certificate when exactly one is available. Otherwise, set `SCHNAPS_SIGN_IDENTITY` to the development identity you want to keep using. Enable Screen Recording and any needed Accessibility access for **SchnapsDebug** once in System Settings → Privacy & Security. Keeping the same signing identity and bundle identifier lets macOS retain those grants across rebuilds. A signing identity change may require granting access again; ad hoc signing cannot preserve permissions reliably, so the installer requires certificate signing.

Codex local environment actions in `.codex/environments/environment.toml` install the mise environment and run tasks through mise: Debug launch, tests, beta planning, release-tool build, and beta/stable publishing.

```sh
swift test
swift Scripts/build-app.swift
open build/Schnaps.app
```

Open `Package.swift` in Xcode, or use SwiftPM. The app source is Swift using AppKit, SwiftUI, and ScreenCaptureKit. Sparkle 2 is the update framework; its binary package version and checksum are pinned in `Package.resolved`.

`make beta`, `make release`, and `make promote` require a clean `main` matching the latest `origin/main`. `make beta` publishes the next prerelease, and `make plan-beta` previews its version. `make promote` takes the version of the latest published beta and publishes a fresh stable build from `main`. See [release documentation](docs/releases.md) for signing setup and recovery.

`swift Scripts/build-app.swift --universal` builds both architectures. `--debug` builds `build/SchnapsDebug.app` with its own preferences, a D badge in the menu bar, and updates disabled, without installing it; `--install-debug` also installs it in `/Applications`. Debug builds automatically select a single available Apple Development identity; set `SCHNAPS_SIGN_IDENTITY` to choose one explicitly. Builds without an available identity are ad hoc signed and cannot use `--install-debug`. Distribution requires a Developer ID Application identity and notarization credentials.

The app, Dock, About, and website use the transparent liquid-glass bottle without a container background wherever the app controls its presentation. macOS may add its own container in system-owned surfaces. The bottle has external blueprint measurement lines in `Assets/Artwork/Schnaps-Liquid-Glass.png`. Run `swift Scripts/export-icon.swift` to regenerate both ICNS files, PNG previews, and the favicon.

## Project guide

- [Measurement and screenshot preferences](docs/preferences.md)
- [Architecture and measurement behavior](docs/architecture.md)
- [Signed releases, notarization, and Sparkle](docs/releases.md)
- [Build prompts and design iterations](docs/prompts.md)
- [Website source and Cloudflare deployment](website/README.md)
- [Icon artwork and generation prompt](Assets/README.md)

GitHub Actions tests and packages on macOS 15 / Xcode 16.4 and macOS 26 / Xcode 26.3. Trusted pull requests, main pushes and branch dispatches also test and package with the selected Xcode on the Tart VM. UI checks there share the graphical session lock with the other apps. All CI bundles use ad hoc signing. The app retains its original `com.gabrielhandford.Schnap` bundle identifier to preserve preferences and Screen Recording permission through the Schnaps rename.

Inspired by [xScope](https://xscopeapp.com/), [Vernier](https://usevernier.com/) and the measurement workflow in [PixelSnap](https://pixelsnap.com/). Implemented independently; their application source and artwork are not included. Sparkle's license is bundled with the app in `Contents/Resources/Acknowledgements`.
