<p align="center">
  <img src="Assets/icon-1024.png" width="160" alt="Network Speed Bar icon">
</p>

<h1 align="center">Network Speed Bar</h1>

<p align="center">A tiny, native menu bar app for macOS that shows live upload and download speed.</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-13%2B-blue" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-lightgrey" alt="Universal">
  <img src="https://img.shields.io/badge/Swift-5-orange" alt="Swift 5">
  <img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license">
</p>

<!-- Add a screenshot of the menu bar here, e.g. ![Network Speed Bar](docs/screenshot.png) -->

## Features

- Live ↑ upload / ↓ download speed in the menu bar: two lines, one line, download only or upload only
- Bytes (KB/s, MB/s) or bits (Kb/s, Mb/s), with your locale's decimal separator
- Refresh every 1, 2 or 5 seconds, with optional smoothing so bursty traffic doesn't flicker
- Session totals since launch (resettable)
- Open at Login, shortcut to Activity Monitor
- VoiceOver support
- Follows light/dark menu bar automatically, no Dock icon
- Universal binary (Apple Silicon + Intel), one Swift file, no dependencies

## Battery friendly

Network Speed Bar does very little work, and only while you can see it:

- One system call per refresh to read the network byte counters macOS already keeps
- Skips redrawing when the numbers haven't changed (for example, idle at 0.0 KB/s)
- Pauses completely while the display is off or the Mac is asleep
- Loose timer tolerance so macOS can batch its wake-ups with other work
- No network connections, no analytics, no special permissions

## Install

### Download
Grab `NetworkSpeedBar.zip` from the [Releases](../../releases) page, unzip, and move **Network Speed Bar.app** to Applications.

The app is not notarized by Apple, so macOS blocks it the first time. Either:
- open **System Settings → Privacy & Security** and click **Open Anyway**, or
- run `xattr -dr com.apple.quarantine "/Applications/Network Speed Bar.app"`

### Build from source
Requires macOS 13+ and Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/<your-username>/network-speed-bar.git
cd network-speed-bar
./build.sh
cp -R "build/Network Speed Bar.app" /Applications/
open "/Applications/Network Speed Bar.app"
```

You can also open `Package.swift` in Xcode to edit and run the code. Use `./build.sh` for the real app bundle (icon, Open at Login, no Dock icon).

## Good to know

**Can't see it in the menu bar?** On MacBooks with a notch, macOS hides menu bar items when there isn't room, with no warning. Quit a few other menu bar apps, or switch to a narrower mode (two lines, or download only).

**What traffic is counted?** Wi-Fi, Ethernet (including USB/Thunderbolt adapters) and iPhone USB tethering. VPN tunnels are skipped, because their traffic already passes through Wi-Fi/Ethernet and would otherwise be counted twice. Local network traffic, such as a Time Machine backup to a NAS or AirPlay to a speaker, *is* counted, since it goes through the same interface.

**Why does it show 0 right after waking?** Network Speed Bar pauses while the Mac sleeps and starts fresh on wake rather than showing an average over the whole sleep. Session totals still include everything.

## Releasing

GitHub Actions builds the app on every push. To publish a release with a downloadable zip:

```bash
git tag v1.0.0
git push origin v1.0.0
```

The workflow sets the app version from the tag and attaches `NetworkSpeedBar.zip` to a new GitHub release.

## Project layout

```
Sources/NetworkSpeedBar.swift the whole app
Info.plist                    bundle settings (menu bar only via LSUIElement)
build.sh                      builds "build/Network Speed Bar.app" (universal, ad-hoc signed)
Package.swift                 for opening in Xcode / swift build
Assets/icon.svg               icon source
Assets/icon-1024.png          icon master, turned into .icns at build time
Assets/AppIcon.icns           prebuilt icon fallback
.github/workflows/build.yml   CI build + releases on v* tags
```

## License

MIT, see [LICENSE](LICENSE).
