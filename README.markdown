<div align="center">
  <img src="AppIcon.svg" width="104" height="104" alt="Trackpad Controls icon">
  <h1>Trackpad Controls</h1>
  <p>Hold Fn and turn the edges of your MacBook trackpad into shortcuts.</p>
</div>

## Gestures

Hold **Fn / Globe** (or choose another **Hold key** from the menu).

| Start here | Do this |
| --- | --- |
| Right edge | Slide up or down for volume. |
| Left edge | Slide up or down for built-in display brightness. |
| Top edge | Rest one finger briefly and lift for a screenshot. |
| Bottom edge | Swipe right for the next browser tab, or left for the previous tab. Lift between swipes. |

The guide shows which zones are available. The level bar uses Apple Liquid Glass on supported builds and a translucent fill otherwise. No extension or background service to install.

Tab switching works in Safari, Chrome, Edge, and Brave with macOS input and keyboard shortcut access. Screenshots can use macOS keyboard shortcut access or a separate, opt-in Screen Recording permission. See [permissions and troubleshooting](TROUBLESHOOTING.md).

## Install

Requires an **Apple silicon MacBook**, **macOS 14 or later**, and Apple's Command Line Tools.

1. If you don't have the tools, run `xcode-select --install`.
2. On GitHub, choose **Code > Download ZIP**, then extract it. If updating, quit the old app first.
3. From the extracted folder, run:

   ```sh
   bash build.sh --install
   ```

On the first build, enter `y` when asked to create the local signing key. If macOS asks to use it, choose **Allow**, not **Always Allow**. The key stays in your login keychain so later builds keep the same app identity. If you're updating from 0.2.3 or older, [grant the permissions you want once more](TROUBLESHOOTING.md#input-permission-for-full-mode).

Find the trackpad icon in the menu bar. To pause or quit, use that menu.

## Privacy

The app runs locally: no network calls, telemetry, accounts, or uploads. It doesn't store touch positions, keystrokes, or browsing history. It saves your menu preferences and any screenshots you choose to take. macOS permissions are never granted automatically. Screen Recording is optional and used only for a screenshot you trigger if keyboard shortcut access isn't available.

## Contributing

Have an idea or found a bug? Open an issue or a pull request. For input bugs, include your Mac model, macOS version, and which gesture you tried. Run `bash build.sh --test` before submitting a change.

[MIT License](LICENSE)
