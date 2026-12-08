# DeskStorage

A tiny macOS menu bar app that shows how full your disk is and which project folders are growing, a sibling of DeskLamp. The menu bar icon is a bookend on a shelf that fills with books as the disk fills: a third book from 60% used, a fourth from 80%, and a fifth tipping off the end of the shelf from 92%.

![DeskStorage's four menu bar stages, light and dark](design/menubar/stages.png)

Click it for the details:

![The DeskStorage popover, light and dark](design/screens/popover-demo.png)

## Features

- Free space at a glance, and a chart of it over the last 24 hours, 7 days, or 30 days.
- Track a folder, like the one that holds your code. Every folder inside it is a project, listed by size with its change over the period and a small trend line. Click a project to reveal it in Finder.
- When free space falls by more than 5 GB within an hour, the drop is marked on the chart, and the next scan names the projects that grew most.
- Right-click or Control-click for Track Folder…, Launch at Login, and Quit.

Free space is sampled every 15 minutes and on wake. Projects are measured every 6 hours, or when you click Scan Now. History is kept for 90 days.

Optional disk-cleanup integration ("Can free"): if you use the `disk-cleanup.sh` dry-run (`--json ~/.local/state/desk-storage/reclaimable.json`), the popover adds a short "can be freed" section from that file, with a Clean up… button that opens Claude in your terminal (Ghostties, else Terminal) running `/disk-cleanup`. The section appears only if `~/.local/state/desk-storage/reclaimable.json` exists; without it, it is hidden.

Read-only: DeskStorage never deletes or moves anything. No network. Nothing collected.

## Requirements

macOS 14 or later.

## Install

Requires Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen). `scripts/install.sh` builds a Release build and installs it to `/Applications`. See below.

## Build from source

```sh
brew install xcodegen
xcodegen generate
```

Then open `DeskStorage.xcodeproj` in Xcode, or run:

```sh
scripts/install.sh
```

`scripts/install.sh` builds a Release build and installs it to `/Applications`, ad-hoc signed, then launches it.

Run the tests with `xcodebuild test -project DeskStorage.xcodeproj -scheme DeskStorage`. The images above are rendered from the app's own drawing and view code by the `Snapshots` scheme, with made-up demo data:

```sh
xcodebuild -project DeskStorage.xcodeproj -scheme Snapshots -configuration Release -derivedDataPath build build
build/Build/Products/Release/Snapshots stages design/menubar/stages.png
build/Build/Products/Release/Snapshots popover-demo design/screens/popover-demo.png
```

## How it works

Free space is the volume's "available for important usage" figure, which counts purgeable space macOS would free on demand, so it can read higher than Finder's. Project sizes are the allocated size of every file inside, measured on one background thread at low priority. Tracked folders are kept as read-only security-scoped bookmarks, so the sandboxed app can read them again after a relaunch. History lives in small JSON-lines files in the app's container.

## License

MIT. See [LICENSE](LICENSE).
