# Trackpad Controls for macOS

A small, local-only menu-bar app for an Apple silicon Mac with macOS 14 or newer. Hold **Fn / Globe**, start a one-finger slide on the **right edge** to adjust volume or the **left edge** to adjust built-in screen brightness. Slide up to increase and down to decrease. The pointer pauses during an active, adjustable edge slide. Lift your finger or release the key to stop. Normal pointing, clicks and scrolling remain available otherwise. No gesture timer runs once the short continuation window ends.

**v0.1.1 hardware preview:** The v0.1 build and both controls were tried successfully on a MacBook Air M1. This update adds a vertical indicator on the matching edge of the built-in display: amber at the left shows brightness, blue at the right shows volume. The filled bar and number show the current level; the display lingers for 1.5 seconds by default after lifting your finger or releasing the key. Use **Keep indicator visible** in the menu to choose instant, 0.75, 1.5, or 3 seconds. The app releases the pointer immediately; the overlay never intercepts clicks. While it is visible, start a new one-finger vertical slide on that same trackpad edge to fine-tune without Fn. A click, keyboard press, scroll, different edge or expired timer ends that permission to continue. The updated sources cross-compiled and linked and the gesture tests passed, but the revised HUD still needs its first live Mac check. The raw trackpad and brightness interfaces are undocumented and can vary by macOS version. This is source, not a notarized app download.

## Build and open

1. On your Mac, install Apple's **Xcode Command Line Tools** if they are missing: open Terminal, run `xcode-select --install`, and complete Apple's installer. A full Xcode install and developer account are not required.
2. In GitHub, choose **Code > Download ZIP**, unzip it, then navigate to that folder in Terminal. Tip: type `cd `, drag the unzipped folder into Terminal, then press Return.
3. Run `bash build.sh --install`. This builds and ad hoc signs the app, saves a copy to `build/`, and opens the stable install at `~/Applications/Trackpad Controls.app`. No `sudo` required. To update, quit the old app from its menu, download and unzip the current source into a fresh folder and run the same command there. If a new signature causes macOS to forget the permission, remove the old entry and add the new app copy under **Accessibility**, then restart it. To build without installing, use `bash build.sh`.
4. Click the Trackpad Controls icon in the menu bar and choose **Request Accessibility access**. Enable only **Trackpad Controls** in **System Settings > Privacy & Security > Accessibility**, then quit and reopen it. Run **Reconnect / recheck access** if needed. If Accessibility is enabled but the menu says input access is unavailable, check whether this macOS version also lists the app under **Input Monitoring**. Approve there only if you are comfortable. No Screen Recording permission is needed.

## One-minute smoke test

- Put the Mac on its built-in speakers and open the lid. Move the pointer with no key held: it should behave normally.
- Hold **Fn**, then slide up and down near the far right. Confirm the sound level changes and the HUD says **Volume**. Lift and repeat on the far left; the screen should dim or brighten and the HUD should say **Brightness**. Start in the middle as a negative control: nothing should change.
- Release **Fn** mid-slide. The pointer should move again immediately. The HUD should stay on the correct side for the selected delay, then disappear. Before it disappears, lift and try another vertical slide on the same edge without Fn. Start on the other side or in the middle as a negative control: it must not change a level. Try switching sides with Fn held: the glow and bar should move to the new side. Try a two-finger scroll without holding Fn; it should remain normal.
- If Fn triggers an OS feature or cannot be detected, choose **Hold key > Option** and repeat. Make sure you hold the key before touching the edge. If using a monitor or fixed digital audio device, brightness still targets the MacBook panel; a non-adjustable audio device is left alone.
- If an expected step fails, check the menu status and note the macOS version, whether Option works, and which edge failed. **Pause trackpad controls** is the immediate off switch. **Open at login** is off until you enable it from the menu.

To uninstall: turn off **Open at login** if enabled, quit, remove the app from `~/Applications`, and remove its Accessibility and Input Monitoring permissions in System Settings.

## Files and validation

- `TrackpadControls.swift`: AppKit menu, permission handling, pointer gating, indicator and opt-in login item. Only the default audio device and built-in display are eligible. Touch coordinates and key state are used transiently and not saved or sent. No network requests, background daemon, dependencies or telemetry.
- `EdgeEngine.swift`: pure Swift gesture state machine. Locks a single finger to the original edge, filters noise, and uses relative changes so touching down does not jump a setting. Stale or multiple touches release the pointer.
- `Hardware.c` / `Hardware.h`: narrow C ABI adapter and one-frame buffer. It resolves required `MultitouchSupport` and `DisplayServices` symbols with `dlopen` / `dlsym`; neither private framework is linked at build time. If raw input is unavailable, the menu stays usable and the pointer is untouched. If brightness or volume is unavailable, that zone does not capture. A future private ABI change is not detectable in every case; don't assume this will work after a macOS update until tested.
- `EngineTests.swift`: synthetic input assertions. Run `bash build.sh --test` on macOS or on a system with `swiftc` available.
- `Info.plist`, `build.sh`: macOS app bundle metadata and native build/install.

Next only after the hardware test: configurable shortcut on the top edge, app-specific video scrub on the bottom edge, and recorded free-form shapes in the center. v1 has menu settings for modifier, HUD visibility and delay, and launch; it does not include a full zone editor or a gesture library.

Reference points for the undocumented interfaces: [MultitouchSupport contact declarations](https://github.com/machinarii/hypervibe/blob/main/MultitouchSupport.h) and [DisplayServices on an M1 Air](https://github.com/nriley/brightness/pull/36). No external source files are bundled.
