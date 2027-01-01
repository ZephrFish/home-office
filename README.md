# Home Office

A Mac desktop widget for sound, screens and desk settings. It also controls the volume of monitors that macOS can't.

<p align="center">
  <img src="docs/widget.png" width="290" align="top" alt="The widget with all sections open: modes, next meeting, world clocks, focus timer, music, sound, apps, microphone, brightness, batteries and Mac health">
  &nbsp;&nbsp;
  <img src="docs/widget-compact.png" width="290" align="top" alt="The same widget with its sections collapsed">
</p>
<p align="center"><sub>All sections open, and collapsed. Shown with sample data.</sub></p>

## Install

You need an Apple silicon Mac (M1 or later) with macOS 26 or later.

1. With [Homebrew](https://brew.sh), run:

   ```sh
   brew install zephrfish/tap/home-office
   ```

   Or download the zip from the [latest release](https://github.com/ZephrFish/home-office/releases/latest), open it and move **Home Office** to your Applications folder.
2. Open **Home Office**. macOS says it can't verify the app. Click **Done**.
3. Go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.

You only do this once. macOS asks because the app isn't registered with Apple, which costs a yearly fee. If you'd rather not trust a download, [build it yourself](#build-it-yourself).

The first time it opens, a short guide explains the permissions. All of them are optional.

<p align="center"><img src="docs/welcome.png" width="420" alt="The welcome window, with a button for each optional permission"></p>

## What it does

| | |
|---|---|
| **Modes** | Save all settings as a mode and switch back with one click. Modes can also start by themselves: when a call starts, a device connects, an app opens or at a set time |
| **Sound** | Set the volume of each monitor, headphone and app. Can switch to your favorite output when devices come and go |
| **Sound per app** | Choose where each app plays, such as calls on your headphones and music on a monitor |
| **Equalizer** | Bass, middle, treble and balance for each output. Click the sliders next to its name |
| **Headphones** | Connect and disconnect Bluetooth headphones and speakers |
| **Microphone** | Pick one, set its level, mute it from any app, and keep it when headphones connect |
| **Brightness** | Changes the monitor itself, or dims the picture if the monitor doesn't respond. Can dim in the evening |
| **Monitor input** | Switch a monitor to another computer or console. Turn it on in Settings › Monitors |
| **Meetings** | Shows the next one from the Calendar app, with a button to join Teams, Zoom, Meet or Webex |
| **Camera check** | Click the microphone and camera line to see yourself and your microphone level before a call |
| **Desktop clock** | A big LED clock in the size and color you like, with 12 or 24 hours. Turn it on in the gear menu and drag it anywhere |
| **World clocks** | The time in other cities. Add them in Settings › Widget |
| **Focus timer** | 25 or 50 minutes of work, then a break |
| **Media** | Controls for Spotify and Plex, while they are open |
| **Shortcut buttons** | Run anything from the Shortcuts app |
| **Shortcuts actions** | Use the widget in your own shortcuts: switch modes, mute the microphone, change the sound output, volume or brightness, and start the focus timer |
| **Status** | Microphone and camera in use, VPN, batteries, processor, memory, disk, network and backups |
| **Alerts** | Upcoming meetings, breaks, low batteries, a nearly full disk and overdue backups |
| **Desk** | Dark mode, keep awake, lock, turn the screens off and eject drives |

<p align="center">
  <img src="docs/clock.png" width="400" alt="The desktop clock with red LED digits, seconds and the date">
  &nbsp;&nbsp;
  <img src="docs/equalizer.png" width="300" alt="Balance, bass, middle and treble sliders below a monitor's volume">
</p>

## Getting started

The widget sits on your desktop, behind your windows. Press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>W</kbd> to bring it to the front, or click the slider icon in the menu bar.

1. **Make it yours:** click a section title to collapse it. Hide or reorder sections in **gear menu › Settings › Widget**.
2. **Save a mode:** set the sound, brightness and apps how you like them, press **+** and give it a name. Click the mode to get all of it back.
3. **Let it switch by itself:** right-click a mode › **Automation and Windows**.

Some modes to start with:

| Mode | Settings | Starts |
|---|---|---|
| **Meeting** | Headphones, music turned down | When a call starts |
| **Deep Work** | One bright screen, the other dimmed | With the focus timer |
| **Movie Night** | Big screen for sound, the other dark | When Plex opens |
| **Evening** | Lower brightness, dark mode | Every day at 18:00 |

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

Open them from the gear menu. **Settings › General › Export** saves all modes and settings to a file, to keep or to use on another Mac.

<img src="docs/settings.png" alt="The General, Sound and Monitors pages of the settings">

## Permissions and privacy

Without a permission, only the features next to it are missing.

| Permission | Needed for |
|---|---|
| System audio recording | Volume of monitors and apps, and where apps play. Nothing is recorded or stored |
| Accessibility | Volume and brightness keys on monitors, and arranging windows |
| Calendars | Next meeting and its reminder |
| Notifications | Alerts |
| Automation | Spotify, dark mode and Viscosity |
| Bluetooth | Connecting and disconnecting headphones |
| Camera and Microphone | The camera check, only while its window is open. Nothing is recorded or stored |
| Full Disk Access | Backup status only. This one is broad, so skip it if you don't need that |

The app collects no data, and your settings stay on your Mac. It only contacts GitHub, for updates: once a day if you turn on **Settings › General › Check for updates**, when you press **Check Now**, and to download an update when you press **Update**.

## Which monitors work

- **Volume:** any monitor that shows up as a sound output.
- **Brightness:** monitors that support DDC/CI, which most do. You may have to turn it on in the monitor's own menu, and some docks and adapters block it. For other monitors the widget dims the picture instead.

So far it has been tested with one MacBook Air and two monitors. The Dell U2725QE takes brightness commands; the Dell U4323QE didn't answer them.

**Does yours work, or not?** Go to **Settings › Monitors**, click **Copy Report** and paste it in an [issue](https://github.com/ZephrFish/home-office/issues). It lists what your monitors respond to, without serial numbers.

## If something doesn't work

- **A monitor stopped answering:** unplug it from power for a minute, then press **Retry**.
- **The Screens button locks the Mac:** that depends on System Settings › Lock Screen. Settings › General can make the button cover the screens in black instead, without locking.
- **Do Not Disturb with a mode:** create two shortcuts with the action Set Focus, one on and one off, then choose them in Settings › Modes.
- **A key does nothing:** another app may use it. Settings › General says so if it can tell.
- **Something broke after a macOS update:** monitor brightness, Plex, locking and app volume rely on parts of macOS that Apple doesn't document. Please open an issue.
- **A monitor stays dark after switching its input:** switch back with the monitor's own buttons.

## Update or remove

**To update,** press **Update** when the widget says a new version is out, or go to **Settings › General › Check Now**. It installs the update only if it's signed with the same certificate as your copy, and keeps the old version if anything goes wrong. Versions before 1.2.0 don't have this button: use Homebrew or the download once.

| | With Homebrew | Without |
|---|---|---|
| **Update by hand** | `brew upgrade home-office` | Download the new version and replace the old one |
| **Remove** | `brew uninstall --zap home-office` | Quit it from the gear menu, move it to the Trash, then run `defaults delete local.zephr.homeoffice` to clear its settings |

To clear its permissions too, run `tccutil reset All local.zephr.homeoffice`.

## Build it yourself

Needs [Xcode](https://apps.apple.com/app/xcode/id497799835).

```sh
git clone https://github.com/ZephrFish/home-office.git
cd home-office
./install.sh
```

This builds the app, puts it in Applications and opens it. Run it again to update.

If you change the code, run `./setup-signing.sh` once first. Otherwise macOS asks for the permissions again after each rebuild. `./build.sh` builds without installing, and `make-icon.swift` draws the icon.

| | |
|---|---|
| Memory | 46 MB |
| Processor | About 1% of one core, while adjusting an app's volume |
| Code | 7,600 lines of Swift, no dependencies |

Measured on a MacBook Air with M5 and macOS 27.2.

## License

[GPL-3.0](LICENSE). You may use, change and share it. If you share a changed version, share its source too.
