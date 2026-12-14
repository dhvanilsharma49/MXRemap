# MX Remap

**Remap your Logitech MX mouse buttons, thumb wheel and keyboard shortcuts, and switch the scroll wheel between ratchet and free-spin, from a tiny menu bar app.**

Native Swift + SwiftUI. No third-party dependencies, no background polling, no Dock icon, no Logitech software required. About 0.6 MB download, ~70 MB of RAM and 0% CPU while idle.

<p align="center">
  <img src="docs/panel-dark.png" width="400" alt="MX Remap panel, dark mode">
  <img src="docs/panel-light.png" width="400" alt="MX Remap panel, light mode">
</p>

## What you can do

| | |
|---|---|
| **Remap mouse buttons** | Back, Forward, Middle, and the MX Master's **Top button** and **Gesture button**, which macOS normally can't see. |
| **Remap the thumb wheel** | Turn horizontal scrolling into anything, such as switching Desktops. |
| **Remap keyboard shortcuts** | Turn any `⌘ ⌥ ⌃ ⇧` combination or F-key into another action. |
| **Choose what happens** | Send a keyboard shortcut, Mission Control, switch Desktop, media keys and volume, toggle ratchet / free-spin, run a shell command, or pass through to the default. |
| **Control the scroll wheel** | **Ratchet**, **Free-spin** or **SmartShift** (auto-switches to free-spin at a speed you choose), from the panel or from any button. |
| **Per-app profiles** | Different mappings per app, switching automatically as you change apps. Anything an app doesn't list falls back to Global. |
| **Learn mode** | Click *Add Mapping…* and press the button, key combo or thumb wheel you want to change. No button numbers to look up. |

## Install

1. Download **`MXRemap-0.1.0.dmg`** from the [Releases](../../releases) page.
2. Open it and drag **MXRemap** to **Applications**.
3. Launch MXRemap. A mouse icon appears in the menu bar.

**First launch:** the app is not notarized by Apple, so macOS may say it can't verify the developer. Right-click the app → **Open** → **Open**, or run:

```sh
xattr -dr com.apple.quarantine /Applications/MXRemap.app
```

Requires **macOS 13 Ventura or later**. The download is a universal binary (Apple Silicon and Intel).

### Grant two permissions

MX Remap needs these to see and change input. Click **Grant…** in the panel, then switch **MXRemap** on in System Settings → Privacy & Security.

<p align="center"><img src="docs/permissions.png" width="400" alt="Permissions card"></p>

| Permission | Why |
|---|---|
| **Accessibility** | Intercept your remapped buttons and keys, and send the shortcut they trigger. |
| **Input Monitoring** | See keyboard input, and talk to the mouse for wheel control and the Top / Gesture buttons. |

Press **Check again** afterwards. If the card doesn't clear, quit and reopen the app. Nothing is sent over the network.

## Quick start

### Use the Top button for screenshots

The Top button is handled inside the mouse (it toggles the wheel mode), so macOS never sees it. MX Remap asks the mouse to forward it while a mapping exists.

1. **Add Mapping…**, then press the **Top button**. It appears as *Top button*.
2. Under *Do…* pick **Keyboard shortcut**, click **Record**, then press `⇧⌘4`.
3. Click **Add**.

<p align="center"><img src="docs/add-mapping.png" width="400" alt="Adding a mapping: Top button to Shift-Command-4"></p>

### Switch Desktops with the thumb wheel

Included by default: thumb wheel ← / → switches Desktop left / right. If left and right feel swapped, delete the two mappings and re-add them, turning the wheel in the direction you want each time. Adjust **Thumb wheel sensitivity** at the bottom of the panel.

### Toggle ratchet / free-spin with a button

Add Mapping → press any button → **System action → Toggle ratchet / free-spin**. Or just use the **Ratchet / Free-spin / SmartShift** switch in the panel. It also follows the physical mode button on the mouse.

### Different behaviour per app

Click **+** next to the profile chips and pick a running app. Mappings in an app's profile override Global while that app is in front. The chip shows a green dot for the active app.

<p align="center"><img src="docs/app-profile.png" width="400" alt="A Terminal profile where Back/Forward switch tabs"></p>

Handy trick: the thumb wheel replaces horizontal scrolling everywhere. In apps that need it (Figma, Excel, timelines), add a profile for that app and map the thumb wheel to **Default behaviour (pass through)**.

## What to expect

**Verified on real hardware:** MX Master 3S over Bluetooth LE: wheel mode (ratchet, free-spin, SmartShift) and diverting the Top and Gesture buttons. Standard remaps (Back/Forward, thumb wheel, key combos, shell commands) use plain macOS APIs and work with any mouse or keyboard.

**Likely but unverified:** other MX Master models (3, 2S) and Logi Bolt connections. They speak the same protocol, but I haven't tested them. Please open an issue with your results.

**Not supported yet:**
- The MX Keys **top row in media-key mode** sends system media events, not F-keys, so those keys can't be remapped. Shortcuts with `⌘ ⌥ ⌃ ⇧`, and `fn` + F-keys, work.
- Pointer DPI, battery level and other HID++ features.
- Multiple MX mice at once. The first one found is used.

**Safe by design:**
- Left and right click can't be remapped, so a bad mapping can't lock you out.
- Plain letter keys can't be triggers (a modifier or F-key is required), so typing can't break.
- When you quit, the Top and Gesture buttons are handed back to the mouse. The mouse also reverts them if it power-cycles.
- The switch in the panel header suspends everything instantly.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Orange dot, "Permissions needed" | Grant Accessibility and Input Monitoring, press **Check again**, or quit and reopen. |
| MXRemap is switched on in Settings but still not working | The entry is stale. Remove it with **−**, run `tccutil reset Accessibility io.github.dhvanilsharma49.mxremap`, reopen the app and grant again. |
| "Looking for an MX Master…" | Check the mouse is connected over Bluetooth and Input Monitoring is granted. Quit **Logi Options+** / G HUB if running, since they compete for the same channel. |
| Top / Gesture button isn't detected by Learn | It needs the HID++ connection above. Make sure the Scroll wheel section shows your mouse's name. |
| Thumb wheel directions feel swapped | Delete both thumb-wheel mappings and re-add them using Learn. |
| Horizontal scrolling stopped working | Add a profile for that app and map the thumb wheel to *Default behaviour*, or switch the mappings off. |

## How it works

| Piece | Implementation |
|---|---|
| Button, key and scroll interception | `CGEventTap` on the main run loop; runs only when you press something |
| Per-app profiles | `NSWorkspace` app-activation notifications |
| Sending shortcuts and media keys | `CGEvent` keyboard events and `NX_SYSDEFINED` media events, tagged so the app ignores its own output |
| Wheel mode and hidden buttons | HID++ 2.0 over `IOHIDManager` (SmartShift `0x2110`/`0x2111`, reprogrammable controls `0x1B04`) |
| Permission changes | macOS's accessibility-change notification: no polling |
| Storage | Profiles as JSON in `UserDefaults` |
| UI | `NSStatusItem` + borderless `NSPanel` hosting SwiftUI |

There are no timers anywhere except a one-second timeout per HID++ request.

## Privacy and security

- No network access, no analytics, no accounts. Profiles stay on your Mac.
- **Shell-command actions** run with your user privileges via `/bin/zsh -lc`. Only add commands you trust.
- The app reads input only to match your mappings. It does not log or store keystrokes.

## Build from source

Requires the Xcode Command Line Tools (`xcode-select --install`). No Xcode project needed.

```sh
git clone https://github.com/dhvanilsharma49/MXRemap.git
cd MXRemap
./scripts/setup-signing.sh   # once: stable local signing identity (see below)
./build.sh                   # native build → build/MXRemap.app
open build/MXRemap.app
```

| Command | Result |
|---|---|
| `UNIVERSAL=1 ./build.sh` | arm64 + x86_64 binary |
| `./scripts/make-dmg.sh` | `build/MXRemap-<version>.dmg` plus a SHA-256 file |
| `./scripts/screenshots.sh` | Regenerates `docs/*.png` by rendering the real UI with sample data |

**Why `setup-signing.sh`?** macOS ties Accessibility and Input Monitoring grants to the app's code signature. Ad-hoc signatures change on every build, so you'd re-grant after each rebuild. The script creates a local self-signed certificate in your login keychain, and `build.sh` uses it automatically so grants survive rebuilds. It is optional, and nothing leaves your keychain.

### Cutting a release

```sh
# bump CFBundleShortVersionString in Info.plist, then:
./scripts/make-dmg.sh
gh release create v0.1.1 build/MXRemap-0.1.1.dmg build/MXRemap-0.1.1.dmg.sha256 --generate-notes
```

Build releases from the same machine and signing identity each time, so users keep their permissions when they update.

## Project layout

```
Sources/
  main.swift          status item, floating panel, --snapshot entry
  InputManager.swift  event tap, permissions, Learn mode, running actions
  HidPP.swift         HID++ 2.0: SmartShift wheel mode, button diversion
  Models.swift        Trigger / Action / Mapping / Profile, key names, defaults
  ContentView.swift   SwiftUI panel and components
  Snapshot.swift      renders docs/*.png
scripts/              make-dmg, setup-signing, screenshots
docs/                 README images
Info.plist            LSUIElement, bundle metadata
build.sh              swiftc build (native or universal)
```

## Roadmap

- Pointer DPI and battery level (more HID++ features)
- Media-key (F-row) interception for MX Keys
- Import / export profiles as JSON
- Launch at login toggle

## License

MIT. See [LICENSE](LICENSE). Not affiliated with or endorsed by Logitech. "Logitech" and "MX" are trademarks of their owners.
