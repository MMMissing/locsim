# LocSim

[![Build](https://github.com/Rockykln/locsim/actions/workflows/build.yml/badge.svg)](https://github.com/Rockykln/locsim/actions/workflows/build.yml)
![iOS](https://img.shields.io/badge/iOS-17.4%2B-lightgrey)
[![TestFlight](https://img.shields.io/badge/TestFlight-public%20beta-0a84ff)](#testflight)
![Languages](https://img.shields.io/badge/languages-en%20%7C%20de%20%7C%20fr%20%7C%20es%20%7C%20it%20%7C%20pt--BR%20%7C%20nl%20%7C%20zh--Hans-lightgrey)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

Simulate the location of an iPhone on the iPhone itself, without a computer attached.
A developer tool for testing location-based apps.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/screenshots-dark-narrow.webp">
    <source media="(max-width: 600px)" srcset="docs/images/screenshots-light-narrow.webp">
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/screenshots-dark.webp">
    <img src="docs/images/screenshots-light.webp" alt="LocSim: map with an active simulated location, recent locations and the Live Activity on the Lock Screen" width="800">
  </picture>
</p>

<p align="center">
  <a href="#testflight">Beta on TestFlight</a> ·
  <a href="https://locsim.rockykln.com/setup/">Setup guide</a> ·
  <a href="https://locsim.rockykln.com/support/">Support</a> ·
  <a href="https://locsim.rockykln.com">Website</a>
</p>

## Status

**December 2026:** LocSim is in beta on TestFlight. What changed in each build is in the
[changelog](CHANGELOG.md).

LocSim uses the same location simulation service as Xcode. It reaches the iPhone's own
developer services through a small local tunnel, after a one-time pairing with a
computer.

## Features

**Setting a location**

- Long-press the map, search for a place or enter coordinates
  (`48.8566, 2.3522`, `48,8566 2,3522`, `48°51'23.8"N 2°21'07.9"E`)
- Paste coordinates, or links from Apple Maps, Google Maps, Waze and OpenStreetMap and
  `geo:` URIs; Google's short links (`maps.app.goo.gl`) have to be opened in a browser first
- Favorites and the last five locations; with iCloud Sync turned on (off by default), the
  same favorites on every device of the Apple Account
- From outside the app: the Home Screen widget (medium size: three favorites, the most
  used or the ones chosen under Edit Widget; a tap opens LocSim and sets one), quick
  actions on the app icon (Set Last Location, the two most used favorites, Search) and,
  on iOS 18 and later, a Control Center control for the last location
- Most used: most runs of 30 minutes or more, then the longest total time; counted
  only on the device
- Mainland China: Apple Maps on an iPhone in China shows places 100 to 700 m from their
  GPS position (GCJ-02). LocSim finds out whether the map is offset by comparing where the
  map and the location fix put the iPhone (needs location access); until it knows, nothing
  is converted. Places picked on the map, found in search or on a route are then sent as
  GPS positions, and GPX files are converted both ways. *Settings > Coordinates in China*
  (shown once the map is offset) sets whether typed, pasted and shown coordinates there are
  GPS or Chinese map coordinates. Hong Kong, Macau and Taiwan are not offset. On an iPhone
  in China, Apple Maps finds routes on roads only within mainland China; LocSim says so
  when a route search to or from elsewhere fails

**While a location is simulated**

- Live Activity on the Lock Screen (since when, with a Clear button) and in the Dynamic
  Island (status icon; expanded, a running timer and the Clear button); can be turned off
  in Settings
- Home Screen and Lock Screen widgets (inline, rectangular, circular) show the place;
  when LocSim may have ended, they say to open LocSim and check
- Clear Location from Control Center (iOS 18 and later) or as a quick action on the app
  icon
- Keeps the location while LocSim is in the background, also on cellular
- Sends the location again right away when iOS resets it while LocSim runs (needs
  location access)
- Siri phrases: set a favorite, clear the location. Shortcuts actions: Set Location
  to Favorite, Set Coordinates, Set Location to Place (name, address, coordinates or
  map link), Clear Location, and for automations Is Location Simulated and Get
  Simulated Location
- A notice, and in the background a notification, when the device's time zone follows
  the simulated place, with the setting that stops it
- Move Here: moves the location from the simulated place to the pin with up to two points
  a second (about 3 m apart at moderate speed, farther apart when fast), in a straight line or
  along roads by car or on foot (route from Apple Maps), at a preset or own speed. By car,
  Automatic takes the speed from the road numbers and names: motorways 120, other numbered
  roads 80, other roads 50 km/h. Each stretch goes by the instruction that leads onto it (the
  one of the step before), with the numbers read as in the country of the start, which Apple
  Maps looks up; a stretch without a number counts by its length (10 km and more as
  motorway, 4 km and more as main road), and when Apple Maps reports no highways on the
  route, no stretch counts as motorway. Pause, change the speed or end the route on the
  way; the map follows the moving point from the start, turned in the direction of travel,
  and the location button turns that on and off; the bar shows the time left and the
  arrival, the Live Activity the progress. Background location has to be on. Kilometers or
  miles under Settings > Units. Only in the app, up to 100 km and 200 km/h; after an hour
  of movement the location has to stand still for 15 minutes or be the real one for 5
  minutes. iOS gives simulated locations no speed or course (as with Xcode), so apps that
  read them see none; apps that work them out from the positions see the movement
- Favorites as a GPX file: all of them or one, through the share sheet
- GPX files from Files, AirDrop, the share sheet or Import in Favorites: add their places to
  Favorites, or play a track or route like Move Here, starting at its first point, at the
  speeds it was recorded at (also 2× or 4× faster) or at a chosen speed. The same limits
  apply; time spent standing is left out. Files stay on the device
- Clear, or closing LocSim, restores the real location

**Under the hood**

- Its own local tunnel; no other app is needed
- Installs the Developer Disk Image when iOS has not mounted it, after asking before the
  download (about 16 MB); it can also be downloaded in advance in Settings. Instead of the
  download, a copy from a Mac with Xcode can be taken with *Import Disk Image…* in Settings:
  the Restore folder in `/Library/Developer/DeveloperDiskImages/iOS_DDI`. iOS checks its
  signature when it is installed; *Remove Imported Disk Image* goes back to the download
- Reconnects on its own after network changes
- Portrait and landscape on iPhone; on the iPhone Duo a layout for the cover screen and,
  unfolded, search and panel in a sidebar next to the map
- English, German, French, Spanish, Italian, Portuguese (Brazil), Dutch and Simplified
  Chinese; the language follows *Settings > Apps > LocSim > Language* (iOS 18 and later) or
  *Settings > LocSim > Language* (iOS 17)

## Requirements

- iPhone on iOS 17.4 or later with Developer Mode on
- iPad: runs as an iPhone app; not tested extensively
- Wi-Fi only while the connection is established (any network; internet only when
  the Developer Disk Image has to be installed). Once connected, locations can be changed
  on cellular.
- A Mac, Windows or Linux computer once, for Developer Mode and the pairing file

## TestFlight

- **Public Beta**: stable test builds. [Join on TestFlight](https://testflight.apple.com/join/vyrbctky).
- **Early Access**: new features land here first. Request a personal invite on the
  [website](https://locsim.rockykln.com/#beta); it prepares the email for you.

## Installation

Join the [TestFlight beta](#testflight), or build and install LocSim with Xcode,
see [Building](#building). Building for a
device needs a paid Apple Developer membership, because free accounts cannot use
Network Extensions.

## Setup

Follow the [setup guide](https://locsim.rockykln.com/setup/): enable Developer Mode,
allow connections over Wi-Fi, create a pairing file and import it into LocSim. From a
clone of this repository, create the file with `tools/make-pairing.sh` or, on Windows,
`powershell -NoProfile -ExecutionPolicy Bypass -File tools\make-pairing.ps1`. If LocSim is installed, the script copies the file into the
app over USB and deletes it from the computer.

## Usage

1. Join any Wi-Fi network.
2. Open LocSim, allow the VPN configuration when iOS asks (once) and allow Local
   Network access, which is needed to find the pairing port. Location access is
   optional and only used for *Keep Location in Background*, for noticing when iOS resets
   the simulated location, for showing your real position and, in mainland China, for
   finding out whether the map is offset.
3. Long-press the map, search for a place or enter coordinates, then
   *Set Location*.
4. *Clear* restores the real location and closes the connection.

Wi-Fi is only needed for step 3 the first time, when the connection is built.
While it stays open, new locations can be set without Wi-Fi. After *Clear* or
closing the app, the next connection needs Wi-Fi again.

After a restart or an iOS update, nothing has to be set up again. A new pairing file is
needed after clearing trusted computers or Reset Location & Privacy; after erasing the
iPhone, the whole setup starts again.

## How it works

<details>
<summary>Tunnel, pairing and location service</summary>

```
LocSim ──TCP──▶ 10.7.0.1:<port> ──LocSimTunnel──▶ remotepairingd (same iPhone)
                                                    │ RPPairing + RemoteXPC tunnel
                                                    ▼
                                      com.apple.instruments.dtservicehub
                                      (DVT LocationSimulation)
```

1. LocSim starts its packet tunnel extension, which only routes the host
   `10.7.0.1`. It swaps the source and destination of each TCP packet, so the traffic
   reaches this iPhone's own services; anything else is dropped. It has no server and no settings, and stops
   with LocSim, or by itself a few minutes after LocSim was closed (its two-minute
   timeout only counts while the iPhone is awake). If StosVPN or LocalDevVPN, which route
   `10.7.0.1` back to the iPhone the same way, is already connected, LocSim uses that VPN
   instead of starting its own and leaves it on.
2. The tunnel is opened on the default RPPairing port 49152. If that fails, the
   port is discovered via Bonjour (`_remotepairing._tcp`), as it can differ on
   some devices.
3. [idevice](https://github.com/jkcoxson/idevice) performs pair-verify with the
   imported RPPairing file and builds the tunnel.
4. If the Developer Disk Image is missing it is installed, from the download or an
   imported copy (cryptex on iOS 26.4+, personalized image before).
5. The location is sent over DVT and resent periodically. iOS resets it as soon
   as the connection closes. While LocSim runs, the coarse location updates of
   *Keep Location in Background* are compared with the simulated location; a fix clearly more
   than 200 m away means iOS reset it, and LocSim sends it again.

</details>

## Troubleshooting

Errors show a code in the status line, for example LS-202. Tap it for details and
*Copy Details* for a support request; the technical log is under *Settings > Log*.
All codes and what to do are on the [support page](https://locsim.rockykln.com/support/).

Questions and ideas go to [Discussions](https://github.com/Rockykln/locsim/discussions),
in any language. Bugs go to [Issues](https://github.com/Rockykln/locsim/issues).

## Privacy

No account, no analytics, no ads. The pairing file, favorites and recent locations stay
on the device, and the local tunnel sends nothing off it. The only thing that goes to the
developer is the optional survey (until 31 January 2027): its answers, the app version, iPhone
model, iOS version, language and a random number made only for the survey (deleted from the
iPhone once sent), sent only on *Send* and deleted within 90 days. With Apple's DeviceCheck, the server checks
that the answers come from a real iPhone, and Apple keeps one bit per iPhone to note that it has sent. Location fixes are only
compared with the simulated location and, in mainland China, with where the map shows the
iPhone, and never stored; of that comparison LocSim keeps only whether the map is offset.
For the widgets, the app writes the simulated place and the favorites (name and
coordinate) into its App Group container on the device, so a widget can list the most
used ones or the ones chosen for it. How often each favorite was used is counted on the
device only. Only with iCloud Sync turned on are the favorites also kept in the user's
iCloud, for their other devices; LocSim runs no server for them. Notifications are made on the
device. LocSim only talks to Apple Maps for map tiles, search and routes on roads, to
GitHub when the Developer Disk Image has to be downloaded, to Apple's signing server
when it is installed, and, when the survey is sent, to `locsim.rockykln.com/api/survey`.
Only if the iPhone's pairing service does not answer on its usual port does it look for it
in the local network with Bonjour. A Developer Disk Image imported in Settings is used
instead of the download, so GitHub is not contacted. Details:
[privacy policy](https://locsim.rockykln.com/privacy/).

## Building

Requires Xcode 27.1 or later (its iOS 27.1 SDK lets LocSim use the whole inner screen of the iPhone Duo) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```
curl -fLO https://github.com/jkcoxson/idevice/releases/download/v0.1.68/idevice-xcframework-v0.1.68.zip
echo "c9eccdd1942de756d746a2569d93302774ab0eff1cff314ec8118f768b3d8dc7  idevice-xcframework-v0.1.68.zip" | shasum -a 256 -c -
unzip -q idevice-xcframework-v0.1.68.zip
mkdir -p Frameworks && mv swift/IDevice.xcframework Frameworks/ && rm -rf swift idevice-xcframework-v0.1.68.zip
echo "DEVELOPMENT_TEAM = <your team id>" > Config/Local.xcconfig
xcodegen generate
open LocSim.xcodeproj
```

The team ID is the 10-character value after `OU=` in
`security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject`.
`Config/Local.xcconfig` is ignored by git. Run `xcodegen generate` again after
pulling changes. The build commit is stamped into the app by a scheme pre-action
and shown under *Settings > About*. Signing needs a paid Apple Developer Program
membership: the packet tunnel extension requires the Network Extensions capability.

The identifiers belong to the official build. To build with your own team, change them
in these places, and keep them unchanged for the official one:

- the bundle ID prefix and the three bundle IDs in `project.yml`
  (`com.rockykln.locsim`, `.tunnel`, `.widgets`),
- the App Group `group.com.rockykln.locsim` in `LocSim/LocSim.entitlements`,
  `LocSimWidgets/LocSimWidgets.entitlements` and `LiveActivity/WidgetSnapshot.swift`,
- the bundle ID the setup scripts copy the pairing file to
  (`afc --documents com.rockykln.locsim` in `tools/make-pairing.sh` and `.ps1`).

GitHub Actions builds every push to `main` and `preview` that touches the app, and every
pull request. The TestFlight workflow has no upload key and is not used; builds are
uploaded from Xcode, see [docs/RELEASING.md](docs/RELEASING.md).

## Tests

The logic without UIKit or the device library lives in `Packages/LocSimCore` and
builds on macOS and Linux:

```
swift test --package-path Packages/LocSimCore
```

CI runs these tests on Linux; the iOS build only starts when they pass.

## Translations

Help is welcome: corrections and new languages go to
[Help review translations](https://github.com/Rockykln/locsim/discussions/2). A new language
is only added once a native speaker has checked it.

Xcode builds from the String Catalogs (`*.xcstrings`). `translations/<language>.json` holds
the same texts for one language, with the English text and a comment for each, so a
language can be reviewed and corrected without Xcode:

```
python3 tools/l10n.py export              # after texts changed in Xcode
python3 tools/l10n.py import de           # shows what translations/de.json changes
python3 tools/l10n.py import de --apply   # writes it into the catalogs, then run export
python3 tools/l10n.py export --discard    # drops translations that differ in the files
python3 tools/l10n.py check               # also run by CI
```

Export writes new texts and languages and changed English texts without asking. A
translation that differs between a file and the catalogs would be lost, so `export` lists
it and writes nothing, and `check` names both ways: `import <language> --apply` and then
`export` to take the file's translation into the catalogs, or `export --discard` to keep
the catalog's, e.g. after a correction in Xcode.

Import never adds, removes or empties a text, leaves texts with plural or device
variations to Xcode, and refuses changed placeholders: each `%@` or `%lld` of the English
text has to come exactly once and with the same kind; to change their order, number them
(`%2$@ … %1$lld`).

## Project layout

```
LocSim/
  App/        App entry and lifecycle
  Intents/    Shortcuts actions and Siri phrases
  Device/     idevice bridge, port discovery, pairing, DDI download and import
  Session/    Simulation state, keep-alive, search, settings, widget sync,
              quick actions, favorite use counts, routes (planning with Apple
              Maps, playback), GPX import and export, notifications, the map
              offset in mainland China
  Views/      SwiftUI screens, among them the route sheet and bar, What's New
              and the debug info of TestFlight builds
LocSimTunnel/ Packet tunnel extension
LocSimWidgets/ Live Activity, widgets and Control Center controls (extension)
LiveActivity/ Code shared by the app and the extension: activity attributes,
              intents, widget snapshot
Packages/     LocSimCore: parser, tunnel packets, ports, error codes, route math,
              road classes from road numbers, GPX reader and writer, the China
              offset with the mainland outline, the check of imported disk images,
              with unit tests
translations/ App texts per language, made from the String Catalogs
Config/       Shared xcconfig, local overrides are git-ignored
docs/         Release process, roadmap, TestFlight notes, README images
CHANGELOG.md  What changed in each TestFlight build
design/       App icon, mockups, screenshots, social images
site/         Website locsim.rockykln.com (Cloudflare Worker, static files in public/)
tools/        Pairing file creation (macOS, Linux, Windows), screenshots,
              fetch-vendor.sh to mirror all pinned downloads into vendor/,
              pin-setup.sh to point the setup guide at a build's commit,
              l10n.py for the files in translations/, china-outline.py for the
              mainland China outline
```

## Disclaimer

LocSim is a development tool. Using a simulated location may violate the terms of
other apps and services; you are responsible for how you use it. This project is
not affiliated with or endorsed by Apple.

## Acknowledgements

- [idevice](https://github.com/jkcoxson/idevice) by Jackson Coxson, MIT
- [DeveloperDiskImage](https://github.com/doronz88/DeveloperDiskImage) by doronz88
- [StosVPN](https://github.com/SideStore/StosVPN) by the SideStore Team; the local
  tunnel is based on it
- [StikDebug](https://github.com/StikDebug/StikDebug), which showed the on-device
  approach
- [Natural Earth](https://www.naturalearthdata.com/) for the outline of mainland China,
  public domain

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and, for the Rust crates inside
idevice, [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md), the [Code of Conduct](CODE_OF_CONDUCT.md) and
[ACCESSIBILITY.md](ACCESSIBILITY.md).

## License

[MIT](LICENSE), except the Inter font in `design/mockups/fonts/` (SIL Open Font License 1.1).
