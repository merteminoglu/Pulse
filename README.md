<p align="center">
  <img src="docs/icon.png" width="96" alt="Pulse icon">
</p>

<h1 align="center">Pulse</h1>

<p align="center">A small, quiet system monitor for the macOS menu bar.<br>CPU, GPU, memory, disk, network and battery at a glance, with a detail panel one click away.</p>

<p align="center">
  <img src="docs/menubar.png" width="350" alt="Pulse in the menu bar">
</p>

<p align="center">
  <img src="docs/panel-cpu.png" width="24%" alt="CPU panel">
  <img src="docs/panel-memory.png" width="24%" alt="Memory panel">
  <img src="docs/panel-disk.png" width="24%" alt="Disk panel">
  <img src="docs/panel-network.png" width="24%" alt="Network panel">
</p>

## Features

- **Menu bar readouts** as a number, a graph or a bar. They blend in with the system icons, including dimming on inactive displays.
- **Detail panels** with 1 minute, 1 hour and 24 hours of history. Point at a chart to read any moment.
- **Timeline** puts every metric on one time axis, with the apps that were running at the moment you point at. Turn it on in Settings.
- **App details:** what an app uses, who signed it, where it runs from and what started it. Code without a developer signature is marked.
- **Alerts** for CPU, memory pressure, disk space, busy apps and apps without a developer signature. Click one to see what caused it. All off until you turn them on.
- **Your layout:** ⌘-drag items to reorder them among other menu bar apps, or hide the ones you don't need.
- **Light on resources:** about 1% CPU and 15–20 MB of memory while its panels are closed. Items hidden in the menu bar's overflow aren't drawn at all.
- **Private:** everything is read locally from macOS. History is kept in memory only, and Pulse makes no network requests.

<p align="center">
  <img src="docs/timeline.png" width="62%" alt="Timeline, looking back at a download">
</p>

## Download

Grab **Pulse.zip** from the [latest release](https://github.com/merteminoglu/Pulse/releases/latest), unzip it and move `Pulse.app` to `/Applications`. It's a universal build for Apple Silicon and Intel.

Pulse isn't notarized by Apple, so macOS blocks the first launch. To allow it, open **System Settings → Privacy & Security** and click **Open Anyway**. Or run:

```sh
xattr -dr com.apple.quarantine /Applications/Pulse.app
```

## Requirements

macOS 14 Sonoma or later. Built with Swift, SwiftUI and AppKit, with no third-party dependencies.

## Build

```sh
git clone https://github.com/merteminoglu/Pulse.git
cd Pulse
Scripts/build.sh
open build/Build/Products/Release/Pulse.app
```

`Scripts/test.sh` runs the tests and `Scripts/install.sh` builds, copies the app to `/Applications` and relaunches it. Or open `Pulse.xcodeproj` in Xcode and press ⌘R. Run the tests with ⌘U.

For **Open at Login**, move `Pulse.app` to `/Applications` first.

## Usage

| Action | Result |
|---|---|
| Click an item | Open or close its panel |
| ← → in a panel | Go to the next item's panel; in Timeline, move through time |
| Point at a chart | Read that moment. In Timeline, click to pin it |
| Click an app | Show its details |
| Click the power icon or the gear in a panel | Quit Pulse, or open Settings |
| Right-click an item | Show or hide items, update interval, Settings, Quit |
| ⌘-drag an item | Move it anywhere in the menu bar |
| Esc or click outside | Close the panel |

Pulse can only read your own processes. What macOS and other users' processes use is shown as one row, "macOS and others". Temperatures, fan speeds and per-app network use are left out because they need private APIs.

## License

[MIT](LICENSE)
