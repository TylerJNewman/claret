# Browser for Claret

Find an open tab, a bookmark or a page you have been to, in Chrome, Thorium and other browsers built on Chromium. This is a drop-in: Claret does not include it, and it runs as its own program.

## Add it

You need Claret 0.15.0 or later, and Apple's command line tools (`xcode-select --install`). From this repository:

```bash
bash drop-ins/browser/build.sh ~/.config/claret/cartridges/browser
```

Open Claret, type `cartridges`, and turn on Browser. Claret warns you first, because a drop-in can do anything a program you start can do. Read [`src`](src) before you turn it on.

Bookmarks and history work right away. For open tabs, pick `Search Chrome's Open Tabs Too` once, and macOS asks whether to allow it. It asks once for each browser, and again after you build this with changes.

To remove it, turn it off and delete `~/.config/claret/cartridges/browser`.

## Use it

| Type | To search |
| --- | --- |
| `chrome` and words | Chrome's open tabs, bookmarks and history |
| `thorium` and words | The same in Thorium. Also `brave`, `edge`, `vivaldi` and `chromium` |
| `tabs` and words | Open tabs in all of them |
| `bookmarks` and words | Bookmarks in all of them |

- With only a space after the word, you see the open tabs and bookmarks you use most.
- `Return` switches to the tab, or opens the page in the browser it came from. `Cmd+Return` copies its address.
- Words can be in any order, and match the title or the address, up to the `?`.
- The order comes from how well the words match, and how often and how lately you visited the page, by the same rule Claret uses for apps. The visits come from the browser's own history. When matches are about equal, open tabs come first, then bookmarks. Visits count for much less when a word is only in the part of the address you don't see in the list, so `chrome co` finds a page called Copper before a busier page with `/company` in its address.
- A page that is an open tab and a bookmark is shown once, as the tab.

## Good to know

- `chrome` covers Chrome and Chrome Beta. All profiles are searched, but a page opens in the profile whose window you used last.
- It looks at the 10,000 pages you visited last in each profile. Chrome itself forgets history after 90 days.
- If a browser is too busy to list its tabs within a second, its bookmarks and history are shown first.
- Incognito windows are left out.
- Links that run code or open a file are left out.
- Chrome has started to keep a second, encrypted copy of bookmarks. If it stops writing the plain one, bookmarks will no longer be found here.

## What stays private

It keeps nothing, writes no files and does not use the internet itself. It reads the browser's bookmarks and history without changing them, only after you type one of the words above, and forgets them a minute later. It is told everything you type in Claret while it is on, as every drop-in is.

## Work on it

```bash
bash drop-ins/browser/tests/check.sh
```

This opens no window and no browser. `tests/on_screen.py` checks it inside a test copy of Claret, with a stand-in for the open tabs. `tests/real_browser.py` uses a real Chrome or Thorium, and runs only on GitHub's Macs.

| File | What it holds |
| --- | --- |
| `src/find.m` | The words, the order and the rows |
| `src/saved.m` | Bookmarks and history |
| `src/tabs.m` | Open tabs, and opening pages |
| `src/main.m` | Talking to Claret |
