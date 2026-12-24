# Trackpad Controls for macOS

A local-only menu-bar app for Apple silicon Macs with macOS 14 or newer. Hold **Fn / Globe**, then start a one-finger slide on the **right edge** to change volume or the **left edge** to change built-in screen brightness. Up increases the level; down decreases it. A translucent pill at the bottom center shows the level as a horizontal segmented bar. The left icon identifies the control: speaker for volume, sun for brightness. While you hold the key, a small trackpad map just below the level bar marks both edges. A dot shows your finger’s horizontal position, and the matching zone brightens when it engages. The map disappears on release; the level bar can linger. Neither overlay intercepts clicks. **Show zone indicator** controls both overlays. Choose **Keep indicator visible** in the menu to change the default 1.5-second delay.

**v0.1.5 display update:** Both pills use Apple’s native SwiftUI Liquid Glass when built with a compatible macOS 26-or-newer SDK and run on macOS 26 or later. Otherwise they keep the rounded translucent fill from v0.1.4. The trackpad map stays below the level bar, and both overlays remain click-through. The v0.1.2 permission recovery is unchanged. If macOS allows the input filter, the pointer pauses during a slide and you can start another deliberate slide on the same edge without Fn while the bar lingers. If the filter is denied, the app offers **Basic mode**: volume and brightness still use Fn + a slide, with no pointer freeze or Fn-free follow-up. The Accessibility indicator in System Settings is not used as the sole gate for either mode. This version cross-compiled and linked for arm64 macOS and passed the gesture tests. The v0.1.3 controls and map worked in a hands-on MacBook test; the Liquid Glass appearance still needs an on-device visual check.

## Gestures added in v0.2.0: top and bottom edges

- **Screenshot:** When the top edge appears in the guide, hold Fn and briefly rest one finger near the center of the top edge, then lift it while Fn is still down. A mere brush, drag, or second finger cancels. With keyboard shortcut access, it runs Shift-Command-3 and uses macOS's usual save location. Without that access, **Screenshot via Screen Recording…** offers a separate, opt-in fallback. After you grant Trackpad Controls permission in System Settings, it saves one PNG of the built-in screen to Desktop. It doesn't capture audio or video or upload anything. If macOS asks you to quit and reopen the app after granting access, do that.
- **Video seek:** In full mode, click a regular YouTube video or Netflix title in Safari, Chrome, Edge, or Brave, then hold Fn and slide along the bottom edge. Right goes forward and left goes back in 10-second steps. This is stepped seeking, not a frame-by-frame scrub. There is no play/pause. Start between the bottom corners; the corners still belong to the side controls. The app does nothing if it cannot verify the focused playback page or if a text field is focused. If full-screen playback hides the page from macOS Accessibility, try normal windowed playback.
- **Basic mode** still adjusts volume and brightness; it can also take a screenshot if either keyboard shortcut access or the Screen Recording fallback is available. Bottom-edge video seek still needs Full mode and permission to post shortcuts. The map only shows the command edges available to the running app. No extensions, script injection, or page modification are needed.

## Build, update and open

1. On your Mac, install Apple's **Xcode Command Line Tools** only if missing: run `xcode-select --install` in Terminal and complete Apple's installer. No full Xcode, developer account, or `sudo` needed.
2. If updating, quit the old app from its menu. On GitHub, choose **Code > Download ZIP** and extract into a fresh folder. In Terminal, type `cd `, drag that folder into Terminal, and press Return.
3. Run `bash build.sh --install`. It builds and ad hoc signs the app, replaces the copy at `~/Applications/Trackpad Controls.app`, prints the version, and opens that copy. It does not reset or grant any private system permissions. **There is no ordinary app window:** look in the menu bar for the monochrome trackpad icon. New in v0.2.1: the installed app has a graphite-and-amber icon in Finder, too.
4. Hold Fn and try both sides even if the menu says **Basic mode**. If Fn opens a system action, choose **Hold key > Option**. To build a separate copy without installing, use `bash build.sh`. On macOS 26 or later, **Permission status…** shows whether the app is using **Apple Liquid Glass** or the compatibility fill. If you are on a recent macOS and want Glass, update Xcode Command Line Tools via Software Update if available and rebuild. `xcrun --sdk macosx --show-sdk-version` reports the selected SDK.

## Input permission for full mode

You only need this section if you want the pointer to stay still, the Fn-free follow-up, or the two new zones. Use **Input permission settings** from the app menu. In **System Settings > Privacy & Security**, the English pane depends on macOS:

| macOS | Pane |
| --- | --- |
| 14 through 26 | **Accessibility** |
| 27.0 through 27.2.x | **Device Control and Data Access** |
| 27.3 | **System & App Protection Override** |

Use **+** to add `~/Applications/Trackpad Controls.app` and switch it on, then choose **Reconnect / recheck access** from the app menu. A rebuilt local app has the same bundle identifier but a new ad hoc code signature. If macOS shows an older allowed row, remove that row and explicitly add the installed copy once. If it still falls back to Basic mode, use **Permission status…** to see the app version and path, Accessibility trust, Input Monitoring, keyboard shortcut permission, and whether the event filter failed to create, was denied some event types, or could not be verified. If macOS allows the filter but not keyboard posting, choose **Request keyboard shortcut access…** and follow the system prompt. No need to repeat the same removal or reset other apps' permissions. See [Apple's permission change](https://developer.apple.com/news/?id=oqng0zjk) and [code-signing requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

## One-minute smoke test

- Use the MacBook's built-in panel and speakers. Move the pointer with no key held and confirm it behaves normally.
- Hold Fn with no finger on the pad: the trackpad map should appear near the bottom with a sun on the left and a speaker on the right. Touch the middle and check that the dot shows your position without lighting either edge. Lift, then slide up and down near the far right. Volume should change, and a bottom-center bar should appear with a speaker icon, and the map should sit just below it and its right edge should brighten. On a light background, check that the native material is confined to the pill shape, without bright rectangular patches outside it. Repeat at the far left; the same bar should show a sun icon. Start in the middle as a negative control: no level should change.
- Lift or release Fn to stop the active slide. The bar should linger for the configured delay. In full mode, try another deliberate vertical slide on that same trackpad edge, without Fn, before the bar disappears. It should resume the same control. In Basic mode, the pointer stays live and every slide requires Fn.
- When top-edge screenshot is available, try it from a normal desktop app (no browser needed). Then in Full mode, from a focused YouTube or Netflix player, test one short drag each way and check the playback time changes without pausing. In a blank browser tab or a text field, the bottom edge should do nothing.
- If a step fails, share the failing edge, whether Option works, and the app's **Permission status…**. **Pause trackpad controls** is the immediate off switch. Launch-at-login is opt-in.

To uninstall, disable **Open at login** if enabled, quit the app, remove it from `~/Applications`, and remove its entry from the corresponding macOS input privacy pane.

## Files and validation

- `TrackpadControls.swift`: AppKit status menu, app permission handling, event filter, indicator and opt-in login item. Basic mode polls only public modifier-state flags; there is no global event filtering in Basic mode; screenshots use a permitted system shortcut or an explicitly enabled Screen Recording capture. Touch positions and modifier state are transient. No network requests, telemetry, dependencies or background daemon.
- `EdgeEngine.swift`, `EngineTests.swift`: relative adjustment, zone lock, continuation window, and Basic-mode modifier tests. Run `bash build.sh --test` on macOS or on a system with Swift installed.
- `Hardware.c` / `Hardware.h`: C adapter with a one-frame buffer. It resolves `MultitouchSupport` and `DisplayServices` with `dlopen` / `dlsym`, not link-time references. If raw touch input is unavailable, it does not capture the pointer. If the default audio device or internal display has no adjustable level, the corresponding area does nothing. These are undocumented interfaces, so compatibility after an OS update needs real testing.
- `AppIcon.svg`, `AppIcon.icns`: editable icon artwork and packaged macOS icon (16 through 1024 pixels).
- `Info.plist`, `build.sh`: app metadata and native local build/install. This is source, not a notarized download.

The two command zones use standard macOS/browser shortcuts only. Gesture state and focused playback-page checks are transient; no URLs, touch positions, or keys are logged.

Reference points for the undocumented interfaces: [MultitouchSupport contact declarations](https://github.com/machinarii/hypervibe/blob/main/MultitouchSupport.h) and [DisplayServices on an M1 Air](https://github.com/nriley/brightness/pull/36). No external source files are bundled.
