# tuk

**A launcher for macOS that looks like it fell out of a 90s sci-fi anime.** Switch apps, find what you copied, open a terminal, and see
what the Mac is busy with. [한국어](README.ko.md)

![tuk opens over the desktop, its list turns along the dial, goes to the clipboard and folds away like an old screen](docs/pictures/film.webp)

**[Download for Mac](https://github.com/midagedev/tuk/releases/latest/download/Tuk-arm64.zip)** · Apple silicon, macOS 15 or newer · signed and notarized

Unzip and open it. It shows what to set up: it can move itself to Applications, take other keys, and start at login. The words in the app
are Korean only, for now.

Or with Homebrew, which by now asks for trust in a tap that isn't its own:

```sh
brew tap midagedev/tap
brew trust --cask midagedev/tap/tuk   # not known to an older Homebrew: leave it out
brew install --cask midagedev/tap/tuk
```

## Keys

| | |
|---|---|
| <kbd>⌘Space</kbd> | open. While Spotlight has that key, it is <kbd>⌥Space</kbd> |
| <kbd>⌥V</kbd> | the clipboard |
| two fingers up or down | turn the dial, with a tap in the trackpad for each row. Click its middle to open |
| two fingers sideways | the next tab |
| <kbd>⌘K</kbd> | what can be done with the chosen app or entry: hide, show in Finder, copy as one line, … |
| <kbd>></kbd> | only commands: lock the screen, dark mode, folders, panes of System Settings |
| <kbd>→</kbd> on an app | its windows, if the tab of windows is on |
| <kbd>⌘,</kbd> | set up: other keys for these two, start at login, pasting |
| <kbd>↩</kbd>, <kbd>⌘1</kbd>–<kbd>⌘9</kbd> | go to an app, or copy an entry again |
| <kbd>⇥</kbd>, <kbd>⌃⇥</kbd> | the next tab. In the terminal, only <kbd>⌃⇥</kbd> |
| <kbd>⌘T</kbd> | the terminal |
| <kbd>⌘Q</kbd> | quits the chosen app, not tuk |
| <kbd>esc</kbd> | close |

To give tuk <kbd>⌘Space</kbd>: *System Settings → Keyboard → Keyboard Shortcuts → Spotlight*, and turn off *Show Spotlight search*. tuk
notices and moves there by itself.

### Windows, if you want them

Turn on *창 탭* in <kbd>⌘,</kbd> and all open windows are laid out as pictures to pick from. It is off at first, because macOS gives pictures of
windows only with the permission for screen recording. tuk takes one small still of each window when you look at that tab, and drops them when it closes.
Nothing is recorded, stored or sent.

## What it does

- **Type a name.** Slips are forgiven (`safrai`), and so are initials (`vsc`), Korean names of English apps, and the wrong input language.
  Sums and units are answered in the middle of the dial (`128*1.1`, `10km mi`), and what fits nothing can go to the web or the terminal.
- **Apps.** Those that run come first, then those you used last. Each with its recent CPU and memory, helpers included.
- **The Mac.** Every core, memory, GPU, network, disk, battery and heat, beside the apps.
- **Clipboard.** Text, pictures and files, up to 1,000 entries. With the Accessibility permission it pastes too; without, it copies.
- **Terminal.** Your login shell, by [yeoul](https://github.com/midagedev/yeoul). It goes on while the window is closed, and shines
  through curved glass with scanlines, like the tubes of old.

![The terminal of tuk behind curved glass](docs/pictures/terminal.webp)

- **[battle](https://github.com/midagedev/battle) sessions**, if battle is installed. Otherwise there is no such tab.
- **ego lite tabs**, found by name together with the apps, if that browser runs and you allow it.

The motion never holds you up: you can type from the first frame, and when it closes, the keyboard is back in your app at once while
the picture is still fading. *Reduce motion* in the system settings turns all of it off.

## Good to know

- What you copy is kept in `~/Library/Application Support/dev.midagedev.tuk/clipboard.sqlite`, **not encrypted**. Copies that a password
  manager marks as concealed are skipped. The menu can erase everything.
- tuk makes no network calls and sends nothing anywhere. It doesn't look for new versions either: *Watch → Releases* does.
- To remove it, turn off *start at login*, quit it, and delete the app and that folder.

## Build

```sh
git clone https://github.com/midagedev/tuk && cd tuk
./build.sh && open build/Tuk.app
swift test
```

Needs Xcode 16 or newer. How it is made, and how to look at it without opening it: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) (Korean).

[MIT](LICENSE). Fonts: [Chakra Petch](Fonts/OFL-chakrapetch.txt) and [Orbit](Fonts/OFL-orbit.txt), under the SIL Open Font License.
