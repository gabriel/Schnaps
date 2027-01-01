# Measurement preferences

Schnaps keeps its native sidebar settings. General, Screenshots, Tolerance, and Appearance cover the controls inspected in the installed PixelSnap 2 preferences. Schnaps implements these independently in Swift.

## General

- Language: system default, English, Simplified Chinese, Spanish, French, Italian, Japanese, or Russian. The measurement preferences, tool feedback, and menus update immediately. Pro, Sparkle, and some existing About/shortcut copy retain their own language behavior.
- Activation: default tool, start at login through macOS Login Items, menu-bar visibility, and **Always show in dock**. The Dock icon and app menu also appear automatically while Settings, previews, or Text Inspector are open, including minimized windows. Reopen Schnaps from Finder or use its global shortcuts if both icons are hidden.
- With **Show in menu bar** on, the active tool name temporarily gives way to short confirmations and warnings. Open the menu for the current reading, settings, and the most recent result. **Stop Measuring** ends the session just like Escape. Turn **Show in menu bar** off to include the menu bar in the measurement canvas. Feedback then appears near the active measurement or pointer.
- Retina: Measure Area supports fractional points, rounded points, and physical display pixels. Find Dimensions uses logical screen points, with rounding when Points (rounded) is selected. Display units, width/height indicators, and the cursor are independently configurable.
- Clipboard: width/height or height/width; CSS or indented-syntax SASS in either property order. Shift-Return always copies width-first CSS. CSS and SASS use logical points as CSS pixels, regardless of Retina scaling.
- Aspect ratios: automatic, integer standard ratios, decimal ratios, or common ratios only. Enable independently for Find Dimensions and Measure Area. Common ratios allow a 0.5% size mismatch for pixel rounding.
- Find Dimensions snaps to guides and pinned rectangles independently. Only edges crossing the pointer's ruler participate; the nearest boundary on either side wins.
- Freeze screen is on by default. Off leaves the underlying application active and displays the live desktop; Find Dimensions refreshes its edge-detection frame approximately four times per second. Holding a reading or drawing a selection keeps its geometry stable until cleared. R refreshes manually.

## Screenshots

During measurement, C copies the current area or the rectangle formed by the two distance rulers. P saves it. Export uses the frozen image when available. For a fresh capture, the measurement canvases briefly hide their marks. Screen Recording permission is required for export. Manual area measurement also works with capture permission denied.

Choose an export folder, PNG/JPEG, native Retina or 1x resolution, and capture sounds. Padding ranges from 0–100 logical points; Auto adds 8% of the shorter side, bounded to 8–64 points. Turning Auto off restores your last manual value, even after restarting. Padding clips at the display edge. Hold Option with C/P to toggle it: configured padding becomes zero; zero becomes Auto.

Copy sound and Save sound each offer Pop, Purr, Glass, and Tink, with a speaker button to preview each selection. Copy defaults to Pop and Save defaults to Purr. The selections are saved independently. Play sounds controls both copying and saving screenshots and disables both sound selectors and preview buttons when off.

## Tolerance

Customize each of the six presets from 0–100 with a slider or an editable numeric field. Typed values are clamped to that range. Choose a default preset; the menu bar, T/Shift-T, and optional scroll adjustment share this selection. Changing a preset updates active measurements immediately. Preset identity remains stable even when values overlap or are reordered.

Restore Defaults resets the six thresholds to 0, 2, 8, 12, 24, and 36 and selects Low.

## Appearance

Choose System, Light, or Dark; enable brief feedback animations; set primary, alternative, and guide colors; and enable automatic contrast. X switches between primary and alternative colors for the current canvas. Auto contrast chooses between those colors against the captured background and adds a fine contrasting stroke to rulers. Reduce Motion suppresses feedback animation. Full-screen activation never animates, avoiding a desktop zoom effect.

Restore Defaults resets only appearance preferences.
