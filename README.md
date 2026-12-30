# Home Office

A Mac desktop widget for sound, screens and desk settings. It also controls the volume of monitors that macOS can't.

<p align="center">
  <img src="docs/widget.png" width="290" align="top" alt="The widget with all sections open: modes, next meeting, focus timer, music, sound, apps, microphone, brightness, batteries and Mac health">
  &nbsp;&nbsp;
  <img src="docs/widget-compact.png" width="290" align="top" alt="The same widget with its sections collapsed">
</p>
<p align="center"><sub>All sections open, and collapsed. Shown with sample data.</sub></p>

## Install

Needs an Apple silicon Mac with macOS 26 or later, and [Xcode](https://apps.apple.com/app/xcode/id497799835).

```sh
git clone https://github.com/ZephrFish/home-office.git
cd home-office
./install.sh
```

This builds the app, puts it in Applications and opens it. Run `./install.sh` again to update.

## What it does

| | |
|---|---|
| **Modes** | Save all settings as a mode and switch back with one click. Modes can also start by themselves: when a call starts, a device connects or at a set time |
| **Sound** | Pick an output, and set the volume of each monitor, headphone and app |
| **Microphone** | Pick one, set its level, mute it from any app, and keep it when headphones connect |
| **Brightness** | Changes the monitor itself, or dims the picture if the monitor doesn't respond. Can dim in the evening |
| **Meetings** | Shows the next one, with a button to join Teams, Zoom, Meet or Webex |
| **Focus timer** | 25 or 50 minutes of work, then a break |
| **Media** | Controls for Spotify and Plex |
| **Shortcut buttons** | Run anything from the Shortcuts app |
| **Status** | Microphone and camera in use, VPN, batteries, processor, memory, disk, network and backups |
| **Alerts** | Upcoming meetings, breaks, low batteries, a nearly full disk and overdue backups |
| **Desk** | Dark mode, keep awake, lock, turn the screens off and eject drives |

The widget sits on your desktop. The slider icon in the menu bar opens the same controls.

- Click a section title to collapse it.
- Press **+** to save the current settings as a mode. Right-click a mode to update, automate or delete it.

## Keys

These work from any app. Each can be turned off in Settings › General.

| Keys | |
|---|---|
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>W</kbd> | Show the widget over your windows |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>M</kbd> | Mute the microphone |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>←</kbd> or <kbd>→</kbd> | Move the window to one side: half, then a third, then two thirds |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>↑</kbd> | Fill the screen |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>↓</kbd> | Send the window to the next screen |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>1</kbd> to <kbd>9</kbd> | Switch to a mode, once chosen in Settings › Modes |

The volume and brightness keys can control monitors too. Turn that on in Settings › General.

## Settings

Open them from the gear menu.

<img src="docs/settings.png" alt="The General, Modes and Alerts pages of the settings">

## Permissions

Every permission is optional. Without one, only the features next to it are missing.

| Permission | Needed for |
|---|---|
| System audio recording | Volume of monitors and apps. Nothing is recorded or stored |
| Accessibility | Volume and brightness keys on monitors, and arranging windows |
| Calendars | Next meeting and its reminder |
| Notifications | Alerts |
| Automation | Spotify, dark mode and Viscosity |
| Full Disk Access | Backup status only. This one is broad, so skip it if you don't need that |

The app makes no network requests of its own and collects no data.

## In numbers

| | |
|---|---|
| Memory | 46 MB |
| Processor | About 1% of one core, while adjusting an app's volume |
| Size on disk | 3.1 MB |
| Code | 5,100 lines of Swift, no dependencies |

Measured on a MacBook Air with M5 and macOS 27.2.

## Good to know

- **Tested monitors:** the Dell U2725QE takes brightness commands. The Dell U4323QE didn't answer them here, so its picture is dimmed instead.
- **Monitor brightness stopped working?** Unplug the monitor from power for a minute, then press **Retry**.
- **Screens button locks the Mac?** That depends on System Settings › Lock Screen. Settings › General can make the button cover the screens in black instead, without locking.
- **Do Not Disturb with a mode:** create two shortcuts with the action Set Focus, one on and one off, then choose them in Settings › Modes.
- **After a macOS update,** some features may need a fix: monitor brightness, Plex, locking and app volume rely on parts of macOS that Apple doesn't document.

## Change the code

Run `./setup-signing.sh` once first, or macOS asks for the permissions again after each rebuild. `./build.sh` builds without installing. The icon comes from `make-icon.swift`.
