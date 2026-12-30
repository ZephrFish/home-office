# Home Office

A Mac desktop widget for sound, screens and desk settings. It also works with monitors whose volume macOS can't change.

<img src="docs/screenshot.png" width="320" alt="The Home Office widget">

## Build

Needs macOS 26 or later and [Xcode](https://apps.apple.com/app/xcode/id497799835).

```sh
./build.sh
open "build/Home Office.app"
```

## Use

The widget sits on your desktop. The slider icon in the menu bar opens the same controls.

- **Sections:** click a title to collapse or expand it. Gear menu › **Choose Sections** hides or reorders them.
- **Modes:** press **+** to save the current settings, then click a mode to bring them back. Right-click to update or delete.
- **Automatic modes:** right-click a mode › **Automation and Windows** to switch when a call starts, a device connects or at a set time. When the call or connection ends, your earlier settings return. It can also open and arrange your windows.
- **Mic and camera:** shows which app is using a microphone and which camera is on.
- **VPN:** shows which of Tailscale, Mullvad, WireGuard, Viscosity or macOS's own VPNs is on.
- **Next meeting:** shows it from the Calendar app, with a button to join Teams, Zoom, Meet or Webex.
- **Spotify and Plex:** play, pause and skip. Each shows while its app is open.
- **Sound:** pick an output and set its volume. Monitors need the audio permission; nothing is recorded.
- **Apps:** set the volume of each app that plays sound, or mute it.
- **Microphone:** pick a microphone, set its level or mute it. **⌃⌥⌘M** mutes from any app; the menu bar icon shows it.
- **Brightness:** changes the monitor itself, or dims the picture if the monitor doesn't respond.
- **Batteries:** trackpad, keyboard, mouse and headphones, with an alert at 20%.
- **Dark mode:** switches the Mac and every app that follows it.
- **Volume keys:** makes the keyboard's volume keys work on monitors. Needs the Accessibility permission.
- **Gear menu:** choose sections, open at login, hide from the desktop, or quit.

Changing the code? Run `./setup-signing.sh` once first, or macOS asks for the permissions again after each rebuild.
