# Sofitree

A native Mac app that shows what is taking up your disk: a folder list sorted by size next to a treemap, in the spirit of WizTree.

![The folder list beside the treemap](docs/folders.jpg)

![The Largest Files list](docs/files.jpg)

The pictures show a made-up folder.

## Download

**[Download Sofitree](https://github.com/krysinka69/sofitree/releases/latest/download/Sofitree.dmg)** for macOS 14 or newer, on Apple silicon and Intel Macs. There is nothing to build.

1. Open the file and drag Sofitree onto the Applications folder.
2. Open Sofitree. macOS stops it the first time, because the app isn't registered with Apple. Close that message without moving the app to the Trash.
3. Go to System Settings → Privacy & Security, scroll down to Security and click **Open Anyway**. macOS asks for your password, and after that Sofitree opens normally.

Some folders stay hidden until you give the app Full Disk Access in System Settings. It tells you when that is missing.

## What it does

- Scans the whole Mac or one folder. A whole disk with 1.8 million files and folders took 6 seconds on a MacBook Air.
- **Folders** (⌘1) sorts every folder by size. **Largest Files** (⌘2) lists the 1,000 biggest files, wherever they are.
- Click a tile to find it in the list, double-click to zoom in, and use the arrow above the treemap to zoom out.
- **Move to Trash** always asks first. It refuses system folders and anything that was replaced since the scan.
- Nothing leaves your Mac. The app has no network code.

## Build it yourself

Needs macOS 14 or newer and Apple's command line tools (`xcode-select --install`).

    ./build.sh
    open Sofitree.app

macOS may ask for Full Disk Access again after you rebuild it. `./release.sh` makes the download above.

## How it works

- `Sources/CScan/scan.c` is a parallel scanner in C. It uses `getattrlistbulk`, which returns names and sizes for many files per call, so no file needs a call of its own.
- `Sources/CScan/treemap.c` paints a squarified treemap with cushion shading. It also stores which file each pixel belongs to, so finding what is under the mouse is one lookup.
- `Sources/Sofitree` is the window, in Swift and AppKit. There are no dependencies.
- `Sources/scantool` is a command-line tool for timing and checks.

Sizes are the space used on disk. Files with several names (hard links) count once. APFS clones count in full each time, because macOS
doesn't say cheaply what they share, so a total can come out above what is really used. iCloud files that aren't on the Mac are never downloaded.

## Tests

    Tests/run.sh              # uses /Applications for the scanner checks
    Tests/run.sh ~/Downloads  # or any other folder

The checks cover which paths may be trashed, the real Move to Trash dialog, and the scanner's totals and treemap. They make their own
junk files and clean up after themselves.
