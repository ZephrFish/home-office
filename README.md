# Home Office

A Mac desktop widget for sound, screens and desk settings. It also works with monitors whose volume macOS can't change.

<img src="docs/screenshot.png" width="320" alt="The Home Office widget">

## Install

Needs macOS 26 or later and [Xcode](https://apps.apple.com/app/xcode/id497799835).

```sh
./install.sh
```

This builds the app, puts it in Applications and opens it. Run it again to update.

## Use

The widget sits on your desktop. The slider icon in the menu bar opens the same controls.

- **Sections:** click a title to collapse or expand it.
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
- **Batteries:** trackpad, keyboard, mouse and headphones.
- **Mac health:** processor, memory, free disk space and network speed.
- **Dark mode:** switches the Mac and every app that follows it.
- **Lock, Screens and Eject:** lock the Mac, turn the screens off, or eject all drives that aren't in use. Whether turning the screens off also locks the Mac depends on System Settings › Lock Screen.

## Settings

Gear menu › **Settings**:

- **General:** open at login, and make the volume and brightness keys work on monitors. The keys need the Accessibility permission.
- **Widget:** hide or reorder sections.
- **Modes:** give a mode a shortcut from **⌃⌥⌘1** to **⌃⌥⌘9**, or let it run shortcuts from the Shortcuts app, such as one that turns on Do Not Disturb.
- **Alerts:** upcoming meetings, breaks, a nearly full disk and low batteries.
- **Evening:** dim the monitors from sunset to sunrise or at set times.

Changing the code? Run `./setup-signing.sh` once first, or macOS asks for the permissions again after each rebuild.
