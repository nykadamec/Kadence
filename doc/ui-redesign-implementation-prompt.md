# Prompt pro AI agenta: implementace nového UI designu

Zkopíruj celý text níže do agenta (Claude Code, Codex, Cursor…), který bude pracovat v tomto repu.

---

You are implementing a new UI design in **Robz Play**, a Qt 6 / QML PlayStation Remote Play client for macOS with frame generation (Metal). Work in the repository at `/Users/dominikadamec/PROJECTS/robz-play`.

## Goal

Recreate the new design faithfully, screen by screen, **without changing any behavior**. The design is a visual redesign only: same features, same signals, same C++ backend APIs.

## Design source of truth

- **Pencil document:** `untitled-5.pen` (open in Pen.app). Read it via the Pencil MCP tools if available. **Never edit it.**
- **Exported screenshots** (PNG, 1512×982) in `design/redesign/`, named by canvas node id:
  - `C2KrrD.png` → **Home** (console shelf)
  - `E086n.png` → **In game** (HUD + dock)
  - `rXj6R.png` → **Stream menu** (R3 overlay)
  - `EhDZ1.png` → **Library**
  - `k2MQjh.png` → **Activity**
  - `T7fAqr.png` → **Settings**
  - `Bum5t.png` → **Stream check** (dialog after a stream ends)
  - `nbChu.png` → **Add console** (dialog)
  - `Dh4My.png` → **PSN sign in** (dialog)
- If a screenshot is missing, export it from the `.pen` with the Pencil `Export` call; do not guess the design.

## Design tokens

Colors (dark graphite + coral accent):
```
ink      #0E0E10   window background
ink2     #121216   insets, fields
panel    #17171C   cards, rail
panel2   #1E1E25   hover / selected
line     #26262E   borders
line2    #1D1D23   subtle dividers
txt      #F3F1EC   primary text
dim      #A09DA6   secondary text
faint    #6B6872   tertiary text
accent   #FF6B4A   primary action, active state
onAccent #150805   text on accent
good     #7BD88F   ready / ok
warn     #E8C15A   sleeping / warning
bad      #F0705C   errors, end stream
```

Typography:
- Display / headings: **Inter Tight** (700, tight letter spacing, e.g. -0.9 at 30px)
- Body: **Inter**
- Numbers, small caps labels, metadata: **IBM Plex Mono** (letter spacing ~1.2, uppercase labels 8.5–10px)

If these fonts are not bundled, add them under `gui/res/fonts/` (all are OFL licensed), load them in `main.cpp` with `QFontDatabase::addApplicationFont`, and register them in the CMake/qrc files. Fall back to the macOS system font only if a font truly cannot be bundled.

Shape and spacing:
- Radius: 6–8 small (chips, key hints), 10 buttons/fields, 12–14 cards, 18 large panels, 20 dialogs.
- Window is 1512×982 in the design; layouts must stay responsive down to ~1280 wide (the current app already handles a narrow layout).
- Home layout: 76px icon rail on the left, content starts at x=112, content width 1364.

## Screen → code mapping

Locate the exact files yourself, but this is the expected mapping:

| Design screen | Main file(s) |
|---|---|
| Home | `gui/src/qml/MainView.qml` |
| In game (HUD, dock) | `gui/src/qml/StreamView.qml`, `gui/src/qml/StreamDock.qml` |
| Stream menu | `gui/src/qml/StreamMenuWindow.qml` |
| Library | new view; wire it into the rail navigation |
| Activity | new view; data can come from the existing session/stat sources |
| Settings | `gui/src/qml/SettingsDialog.qml` (large file — restyle section by section) |
| Stream check | the end-of-stream dialog (fed by `QmlBackend` stream report) |
| Add console | `RegistDialog.qml` / `ConsolePinDialog.qml` / `ManualHostDialog.qml` |
| PSN sign in | `PsnView.qml` / `PSNTokenDialog.qml` |

## Rules

1. **Visual change only.** Do not rename properties, signals, C++ methods or settings keys. Do not remove keyboard/gamepad navigation, focus handling, or accessibility behavior.
2. **One screen per step.** For each screen: read the screenshot and the current QML, restyle it, build, look at the result, then move on. Never restyle several screens in one unreviewed change.
3. **Build after every screen:** `cmake --build build --target RobzPlay`. Fix all errors and new warnings before continuing.
4. **Keep performance.** In `StreamView` and `StreamDock` the overlay must stay cheap: no `QtQuick.Effects` blur/shadow over the live video, no per-frame bindings, no new timers running while hidden. Overlays must still auto-hide and must not steal mouse/keyboard input when invisible.
4. **Keep the video path untouched.** Do not touch `lib/`, the decoder, frame generation (`robzfg/`, `gui/src/framegen.cpp`) or `robzsr/` for a visual redesign.
5. **All user-facing strings use `qsTr()`**, and keep the existing translation files working.
6. **Reuse the existing backend.** If a design element needs data the backend already exposes (fps, bitrate, 1% low, latency, audio delay, gaps…), bind to it. Only add C++ if the data truly doesn't exist, and then keep it minimal.
7. **macOS only.** No Windows-only code paths. The target is Apple Silicon with Metal + VideoToolbox.
8. **Don't create "fake" features.** If the design shows a control the app does not have, implement it as a real control wired to real behavior, or leave it out and note it — never add a dead button.
9. Do not start a dev server. The app is built with CMake and run as `build/gui/RobzPlay.app` (or the built binary).

## Acceptance criteria

For every screen:
- It matches the design's layout, spacing, colors and typography at 1512×982, and stays usable at 1280.
- No text is clipped, no layout is collapsed, no element overlaps another.
- Contrast of all text against its background is at least 4.5:1.
- The app builds clean and the screen works (navigable with keyboard, buttons do what they did before).

Final report: list each screen, what changed, which file(s), and anything from the design that was intentionally left out and why.
