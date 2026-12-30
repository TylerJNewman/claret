# Claret

Claret (called BloodCast until v0.7.0) is a fast macOS launcher and Spotlight-free file search written in [Blood](https://github.com/anomalyco/blood) (`0.0.22`) with a thin AppKit bridge.

<p align="center">
  <img src="docs/demo.gif" alt="Animated illustration of Claret: vsc finds Visual Studio Code, spotfy finds Spotify, left lists window commands, invoice lists files newest first" width="800" />
</p>

## See it work

**Add extras to Claret** (52 seconds)

https://github.com/user-attachments/assets/c2170514-cd9e-4523-97d3-7e2f4d53ebed

**Give Claret a new look** (40 seconds)

https://github.com/user-attachments/assets/0d4571c3-e140-4721-9d10-7d42c34b8bca

**Close a frozen app** (59 seconds)

https://github.com/user-attachments/assets/98524576-e66b-410a-b7f4-dc8b83640998

## What it does

- Scans macOS app folders directly without Spotlight and ranks results by fuzzy score, prefix/acronym match, diacritic and macOS NFD folding (while preserving raw NFD bytes), zero-cost Damerau-1 typo fallback, file search by whole words, short forms, months, kinds (`beach photo`) and folder names with the newest version first, noise-file downranking, local frecency (`~/.local/state/claret/frecency.tsv`), and query-conditioned selection memory (`~/.local/state/claret/query_history.tsv`).
- An app's own name counts most. An old or alternate name still finds it (`codex` finds ChatGPT), but past use then counts for less, so `co` puts Copper before ChatGPT even if you open ChatGPT more.
- Opens and closes as a true nonactivating `NSPanel` (`canBecomeMainWindow = NO`, `animationBehavior = None`, outside-click global monitor, startup surface pre-warm, memoized row views) with zero macOS app activation switching, zero `[NSApp hide:nil]` handoff stalls, and a single atomic paint per open.
- Dismisses immediately on `Return` with async app launching, window commands, and background frecency and query-history writes so activation never stalls the UI. Reopening within 10 seconds after blur or hotkey toggle resumes the last query selected for instant overwrite (`resume_secs` in config, `0` to disable).
- Finds apps by the name macOS shows and by the names they also go by, so a renamed app still turns up under its old name (`cursor` and `grok build` both find Grok Build). Claret also remembers the names each app has had on this Mac (`~/.local/state/claret/app_names.tsv`), so an app that renames itself without saying so is still found by the old one.
- Puts the previous app first so you can open Claret and press `Return` to switch back. A matching app that is already open says **Running**.
- Searches files alongside apps once you type three characters. A matching folder or file name can beat a partial app match.
- Click **Files only** or press `Cmd+F` to narrow the same words to files and folders. Try `downloads invoice`, `invoice downloads`, `downloads/pdf` or an acronym like `lphl`. Click **Files only** again or press `Cmd+F` to keep your words and search everything. Click **Folders searched** or press `Cmd+I` to see the configured folders and exclusions.
- Click **Browse folders** or press `Cmd+B` to start at Home. Type to filter the current folder. Click a folder or press `Return` to enter it. Click a parent folder in the path to go back, or choose **Go to folder** to edit the path. Press `Cmd+Shift+G` to enter a path directly from search. To browse beside a file you found, press `Cmd+Up` or choose **Parent folder**. Press `Esc` to return to your search and selection.
- You can also type `browse folders`, `files only`, `web search`, `search github` or `saved scripts` and press `Return` to open that tool.
- Searches files using a background walker that saves a private index in `~/.local/state/claret/files.bin` (`0600`). Claret refreshes Desktop and Downloads in the background on open. Folder browsing reads the folder directly.
- With no matches, press `Return` to search in Finder. Use `Down` and `Return` to preview a Google search, then `Return` again to open your browser. In **Files only**, the second option brings apps back into the results.
- Opens a file in the app you choose with `Cmd+O`. Press `Cmd+K` for more actions, including quitting a running app.
- Has 10 looks to choose from, each a symbol with a matching color: type `look` and press `Return`.
- Runs everyday Mac commands: `Sleep`, `Start Screen Saver`, and `Toggle Dark Mode`.
- Comes back and says what went wrong when an app or file can't be opened.
- Includes window tiling, Quick Look, Finder reveal and live-reloaded settings. App and file searches run on your Mac. Web searches open in your default browser only when you choose the result.

## Basic metrics

Measured on Apple M4 Max (macOS 27.3, commit `65e674b`, built with `--opt=z`):

| What | Result |
|---|---:|
| App and command search, 2.1k entries (`eval/corpus.tsv`, 40 q) | `0.33 us` p50, `5.9 us` p95 |
| File search, 100k real files (Files only, 13 q) | `1.92 ms` p50, `4.12 ms` p95 |
| Stripped CLI | `697.8 KiB`, `2.27 MiB` peak RSS, `4.72 ms` fresh process |
| App binaries (`claret` and `libclaret_ui.dylib`) | `970,208` bytes |
| Memory and CPU at idle | `19.0 MB`, `0.0%` |

Claret scores `30/30 (100%)` Top-1 and `10/10 (100%)` negative specificity on the 40-query regression suite, and `60/60 (100%)` across the v2 cross-repo quality suite (diacritics, macOS NFD, ordering invariants, multi-term, noise files, Damerau-1 typos, and hard negatives).

### Compared with other matchers (v0.4.0)

These are v0.4.0 figures (commit `9518bcb`, built with `--opt=s`), from interleaved head-to-head runs against release builds of `saghen/frizbee` (ARM64 NEON, 1-thread and 8-thread), `helix-editor/nucleo` (Rust), and `jhawthorn/fzy` (C). They have not been repeated on the current build. File search does more matching now and is slower than it was then, so the last row no longer describes Claret:

| Corpus | Claret v0.4.0 (1 thread) | `frizbee` NEON 1t | `frizbee` NEON 8t | `nucleo` (Rust) | `fzy` (C) |
|---|---:|---:|---:|---:|---:|
| 2.1k launcher (`eval/corpus.tsv`, 40 q) | **0.23 us** | 7.19 us | 35.47 us | 19.09 us | 66.53 us |
| 13k UE4 paths (20 q) | **4.44 us** | 50.01 us | 86.69 us | 223.45 us | 404.97 us |
| 47k Steam titles (20 q) | **34.69 us** | 352.94 us | 137.72 us | 1,561.14 us | 1,655.95 us |
| 69k real files (`FileIndex`, 13 q) | **37.56 us** | 979.44 us | 298.41 us | 3,288.88 us | 6,671.00 us |

See [BENCHMARKS.md](BENCHMARKS.md) for the full 8-arm suite, how the build setting changes size and speed, v2 hill-climb trajectory, and reproducible commands.

## Install on macOS

Requires Apple Silicon and macOS 15 or later.

### Homebrew Cask (recommended)

Clears the Gatekeeper quarantine attribute automatically (no manual `xattr` step):

```bash
brew tap TylerJNewman/claret https://github.com/TylerJNewman/claret
brew install --cask TylerJNewman/claret/claret
```

### Prebuilt release zip

Download `Claret-v0.16.1-macos-arm64.zip` from [GitHub Releases](https://github.com/TylerJNewman/claret/releases). The archive is ad-hoc signed and not notarized:

```bash
unzip Claret-v0.16.1-macos-arm64.zip -d ~/Applications/
xattr -dr com.apple.quarantine ~/Applications/Claret.app
open ~/Applications/Claret.app
```

### Build from source

Requires [Blood](https://github.com/anomalyco/blood) (`0.0.22`):

```bash
git clone https://github.com/TylerJNewman/claret.git
cd claret
./install-app.sh
```

`install-app.sh` builds `~/Applications/Claret.app`, installs a `RunAtLoad` LaunchAgent, and starts Claret in the background. Pass `--no-launch-agent` or `--no-open` to skip either step.

If Spotlight already uses `Cmd+Space`, Claret opens with `Option+Space` instead, and says so on its opening screen. To use `Cmd+Space`, disable Show Spotlight search under System Settings, Keyboard, Keyboard Shortcuts, Spotlight, then press `Cmd+R` in Claret. The first time you use `Toggle Dark Mode`, macOS asks whether Claret may control System Events. Window commands require Accessibility permission under System Settings, Privacy & Security, Accessibility. After an update, macOS can show Claret as allowed and still refuse it. Remove Claret from that list with `−`, add it again with `+`, then reopen Claret. Turning it off and on is not enough.

## Customize

To change the key that opens Claret, type `shortcut`, press `Return`, and press the new keys. Claret refuses keys that other apps rely on, such as `Cmd+C`.

To change the symbol and color, type `look`, press `Return`, and pick one. It changes right away.

For everything else, press `Cmd+,` in Claret, run `Edit Config`, or choose **Edit Config...** from the menu bar icon. Claret creates a commented `~/.config/claret/config.tsv` and opens it in your default text editor. Saving the file applies changes automatically (or press `Cmd+R`):

```tsv
# Global shortcut: cmd+space, opt+space, ctrl+space, cmd+shift+space, opt+k, none
hotkey	opt+space

# Symbol and color: claret (default), water, rain, sun, honey, leaf, ember, moon, blossom, pearl
# With a theme below, the look keeps its symbol and color and the theme sets the background.
# An accent color below replaces the look's color.
look	claret

# Theme preset: blood (default), slate, midnight, amber, emerald, light
theme	slate

# Optional hex color overrides (#RRGGBB)
# accent	#60a5fa
# bg	#121a2c

# Search box text, panel width in pixels (480 to 960), and query resume window in seconds (0 disables)
placeholder	Launch
width	680
resume_secs	10

# Extra folders to index for file search, and extra directory names to skip
folder	~/Work
skip	.venv
# default_folders	off

# Keep a private list of searches you gave up on (off by default)
# failed_searches	on

# Custom commands (tab-separated): open (URL or path) or shell
cmd	GitHub	open	https://github.com
cmd	Notes	open	~/Documents/Notes
cmd	Sleep Display	shell	pmset displaysleepnow
```

Claret doesn't show what a `shell` command prints, only that it failed, so test it in a terminal first.

## Cartridges

Cartridges are extras you can add. They are all off until you turn them on: type `cartridges`, press `Return`, and pick from the list. To make your own, see [Make a cartridge](docs/cartridges.md). You can add one by putting its folder in `~/.config/claret/cartridges/`, with no build. Claret warns you before it first runs, because it is someone else's program. Two are ready to add: [Browser](drop-ins/browser/README.md) finds open tabs, bookmarks and history in Chrome, Thorium and other Chromium browsers, and [Terminal](drop-ins/terminal/README.md) runs commands.

- **Calculator**: type `18% tip on 62.50`, `20% off 80`, `5 km in miles` or `sqrt 2`. Press `Return` to copy the answer.
- **Ask and Search**: type `ask`, then a question. Claret passes it to the Codex or Claude Code command on your Mac and shows the answer. It uses your own Codex or Claude Code sign-in, and only offers a command you have installed. Neither can run commands or read your files. `Ask Claude` comes after Codex and Google, so a question goes to Claude only when you pick it. `google` and `github` search those sites. Your question goes to the service you pick.
- **Search Inside Documents**: type `inside` and a few words to find PDF, Word, PowerPoint, Excel, OpenDocument, RTF and EPUB files by what they say. `markdown` and a few words copies one as Markdown. It needs [anydoc](https://github.com/bangedorrunt/bloody-anydoc) by bangedorrunt. If you installed Claret with Homebrew, run `brew update && brew install TylerJNewman/claret/anydoc`. If not, run `brew tap TylerJNewman/claret https://github.com/TylerJNewman/claret` first. Claret looks in `~/.local/bin`, then `/opt/homebrew/bin`, then `/usr/local/bin`, and uses the first one it finds. It starts reading when you turn it on, and covers the folders Claret already searches, including iCloud Drive files that are on this Mac. Claret keeps the text of your 5,000 newest documents, up to 2 MB each, in `~/.local/state/claret/documents`, on this Mac only, and deletes it when you turn this off. Scanned PDFs are found by name only.
- **Next Meeting**: type `meeting` to see what is next and join the call. A meeting that is about to start also shows when you open Claret. It asks for access to your calendar when you turn it on.
- **Quit a Stuck App**: type `quit` to see what to close first. Apps that are not responding come first, then ones slowing your Mac down, then the rest, biggest memory first. The reason is on each row, in color when it matters. If no app is the problem, the first row says whether your Mac is fine or busy overall, and `Return` opens Activity Monitor instead of quitting anything. An app that is not responding also gets a `Force Quit` row. It takes about half a second to look, only when you type `quit`, and nothing is saved or sent. macOS calls an app not responding some seconds after it ignores a click or a key. If an app is still open a few seconds after you quit it, Claret offers to force quit it. `force quit` and the app's name does it right away. Add a name, like `quit raycast`, to find apps that run in the background. It needs no permission. A small heartbeat shows while the app closes, and goes flat only once it has really quit.
- **Send to…**: press `Cmd+K` on a file or folder and pick `Send to…`. Type a few letters of an app to open it there, or of a folder to move it there. Claret never replaces a file that has the same name. To undo the last move, open Claret and pick `Put … Back`, or type `undo`. A file sent to another disk, or moved around on a USB stick, is copied there, and the original goes to the Trash.
- **Mark Up the Screen**: press `Ctrl+Option+M`, or type `mark`. The screen holds still while you circle something or drag an arrow to it. When you let go, a rough loop becomes a clean circle or oval, and a line becomes a clean arrow, straight or curved, with its head where you stopped. Anything else stays as you drew it. The line is thin and see-through, so you can still read what is under it. A second after you stop drawing, or when you press `Return`, a picture of that part of the screen with your marks is on the clipboard, ready to paste. `Esc` cancels. Claret puts the picture on the clipboard and nowhere else: it never saves or sends it. It needs macOS 15.2 or later, and asks for Screen Recording access when you turn it on.
- **Record the Screen**: press `Ctrl+Option+R`, or type `record`. Drag over an area, or press `Return` for the whole screen, and `Esc` cancels. Hold `Shift` while recording to put a red glow around the pointer. The glow leaves a short trail when you circle something. Click the small timer or press the shortcut again to stop. Claret saves a silent video and up to 20 pictures from it in a new folder in `~/Movies/Claret`, and copies text that tells an agent on this Mac where they are. Typing `record` again shows the latest video, ready to drag. It stops by itself after 5 minutes, or when the screen locks, the Mac sleeps or the display changes. Nothing is uploaded. It needs macOS 15 or later and the Screen Recording permission, which macOS asks for when you turn it on.
- **Clipboard History**: type `clip` to see the text you copied, newest first, and `clip` with a few words to find an older one. `Return` pastes it into the app you were using if Claret has Accessibility access, and otherwise copies it. If you switch windows first, Claret does not paste, and says that the text is copied. It keeps the last 50 pieces of text, in memory only, so they are gone when Claret quits or you turn this off. `clip clear` forgets them right away. It skips what password managers mark as private, and it does not keep pictures or files. macOS may ask whether Claret can read the clipboard when you turn it on.
- **Emoji**: type `emoji` and a word, like `emoji rocket`, or a chat name, like `:tada`. `Return` pastes it, or copies it if Claret has no Accessibility access. Names come from macOS and are in English.

## Shortcuts

| Shortcut | Action |
|---|---|
| `Cmd+Space` (fallback `Option+Space`) | Toggle Claret |
| `Up` / `Down` or `Ctrl+P` / `Ctrl+N` | Move selection |
| `Option+Up` / `Option+Down` | Jump eight rows. Every list scrolls when there are more results than fit |
| `Return` | Open or switch to app, or open file, folder, or command. While browsing, go into a folder. With no match, the first option searches in Finder |
| `Cmd+F` | Narrow a search to files and folders. Press again to search everything |
| `Space` before typing | Start a file search |
| `Cmd+B`, `~/` or `/` | Browse live folders from Home or the disk root. Type to filter, or press `Up` on the first item to jump to the last |
| `Cmd+Shift+G` | Select the full path from search or a folder. From search, Claret starts at Home |
| `Cmd+L` while browsing | Edit the full path. Press `Esc` to return to filtering |
| `Cmd+I` with file results or no matches | Show or hide the folders Claret searches |
| `Tab` or `Cmd+Down` on a folder | Look inside |
| `Right` / `Left` with an empty folder filter | Enter the selected folder or go up one level |
| `Shift+Tab` or `Cmd+Up` | Clear the folder filter, move up a folder or browse a result’s containing folder. Also works from a file’s Actions menu |
| `Cmd+O` on a file | Choose an app to open it with. Start typing to filter the list |
| `Cmd+T` on a folder | Open a Terminal window in that folder |
| `Cmd+G` | Preview a Google search with the current words. Press again to go back to local search |
| `g weather` or `gh claret` | Search Google or GitHub. Press `Return` to open the search |
| `!` | List saved scripts. Type part of a name to filter, then press `Return` to run the selected script |
| `Cmd+K` or right-click | List actions for the selection. Type to filter actions. On a file, try `folder` or move down once from **Open** to **Show in Finder** |
| `Cmd+Y` | Quick Look preview |
| `Cmd+Return` or `Cmd+Shift+O` | Reveal in Finder |
| `Cmd+C` | Copy the file or folder itself |
| `Cmd+Shift+C` | Copy path |
| `Cmd+K`, type `name`, then `Return` | Copy just the file or folder name, including any extension |
| `Cmd+1` to `Cmd+8` | Jump to row. Hold `Cmd` to see the numbers |
| Drag a file or folder | Drop a copy into an email, a chat or a Finder folder |
| `Cmd+R` | Refresh apps, files, and config |
| `Cmd+,` | Edit config (`~/.config/claret/config.tsv`) |
| `Esc` | Return to your place after browsing, Actions or Open With. Otherwise, clear the search or close Claret |
| `Cmd+W` / `Cmd+Q` | Close the window. Claret keeps running; quit it from the menu bar icon |

Click **Help**, press `Cmd+?` or type `help` and press `Return`. **Try a search** shows results for Notes without opening it. Choose **Web search and scripts** for Google, GitHub and saved scripts. **Settings** opens appearance, add-ons and the settings file. Type `shortcut` and press `Return` to change the keys that open Claret.

Choose **All results** to return from a web or script search with the same words. If there are no local matches, press `Return` to search in Finder. Press `Cmd+G` to preview a Google search first.

Web shortcuts work without a cartridge. Type lowercase `g` or `gh`, then a space or `Tab`. A bare keyword stays local.

The script list includes only `shell` commands saved in [your config](#customize). The letters after `!` filter names and never become part of the command. You can still find a saved command by typing its name directly.

After building, run `python3 eval/launcher_paths.py` to exercise these shortcuts in a hidden panel with temporary files and intercepted launches.

## Searches that failed

With `failed_searches	on`, Claret keeps a list of searches you cleared with `Esc` or closed without opening anything, and what was shown first, in `~/.local/state/claret/failed_searches.tsv`. It is off unless you turn it on. The list stays on your Mac, only your account can read it, and it holds the last 500. It can contain anything you typed in the search box, except what a cartridge answered. Delete the file to clear it. Turning the setting off stops adding to the list and keeps the file.

From a copy of the source, `python3 eval/failed_searches.py` shows the list, `add` saves one as a private test in `~/.local/share/claret-evals`, and `run` tries those tests on the current build. Neither file is in this repository. To add a real search to the public tests, write it there by hand with invented names.

## License

Parts of the cartridges come from other open source projects. See [THIRD_PARTY.md](THIRD_PARTY.md).

[MIT](LICENSE)
