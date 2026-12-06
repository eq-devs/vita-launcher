# Architecture

## Layers

- **VitaCore** (pure Swift, no AppKit): grid geometry, the paging spring, the page model and
  reflow, folders, wallpapers list and palette, special-key and pinch decoding. Unit-tested with
  `swift test`.
- **VitaLauncher** (AppKit + Core Animation): the launcher panel, the home view and its motion,
  folders, search, settings and the setup wizard (SwiftUI), and the system hooks.

## Rendering and motion

- AppKit and Core Animation for the launcher, SwiftUI only for chrome (Settings, edit bar,
  wallpaper picker, setup wizard). The motion is a hand-tuned spring and physics model; the
  main-thread cost is about 0.005–0.010 ms a frame.
- A display link runs only while something moves; everything that loops (idle bob, wobble,
  drift, launch fade) is a Core Animation animation, so at rest the app does no work.
- Bubbles, names and shadows are pre-rendered bitmaps: no live shadows, masks or text layout.
- Wallpapers are one full-screen Metal fragment shader (one draw call a frame) or a Core
  Graphics drawing; no image files.
- The folder is a full-screen page over the home screen, animated by critically damped Core
  Animation springs. Blurs cost the window server, not the app, so a blur sits on the smallest
  layer that shows it, never on a container of off-screen content.

## Using it as the Mac's launcher

macOS has no "default launcher" setting, so each way of opening the system's launcher is
handled separately:

- 🚀 Apps key and a user-chosen key: a session event tap (needs Accessibility).
- Four-finger pinch and spread: raw trackpad contacts read through the MultitouchSupport
  framework, decoded by `PinchDetector` in VitaCore. The system's own pinch is the Dock
  preference `showLaunchpadGestureEnabled`; on macOS 26 it has no switch in System Settings,
  so the wizard offers one (it changes the preference only when clicked).
- Dock: the wizard swaps the Apps tile for Vita Launcher's in one Dock restart; the Dock as
  it was is kept so the restore wizard can put it back.
- Hot corner: a global mouse-moved monitor. Open at login: `SMAppService`.

## Testing

- `swift test`: unit tests for VitaCore.
- `VitaLauncher --headless <dir> <w> <h>`: a deterministic off-screen run with ~117 checks and
  frames, the regression net for "looks and moves the same".
- `VitaLauncher --setup-shots <dir>`: every wizard step as a picture.
- `scripts/smoke-test.sh` and the `*-onscreen.sh` scripts drive the installed app with
  synthetic input and measure frame times.

## Possible next steps

- One `LauncherState` value in VitaCore (pages of entries, folders inside) with the views
  rebuilt from it, instead of `HomeView` owning input, physics, paging and edit mode.
- One versioned Codable document for persistence instead of parallel arrays in UserDefaults.
- Watch the app folders (Spotlight query or FSEvents) instead of rescanning on show.
- Remote commands over a local socket with a token instead of distributed notifications.
