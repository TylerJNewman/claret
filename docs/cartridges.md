# Make a cartridge

A cartridge adds one job to Claret. There are two kinds:

| | Drop-in | Built-in |
| --- | --- | --- |
| Where it goes | `~/.config/claret/cartridges/<name>/` | `blood/cartridges/<name>/` |
| To add it | Put the folder there | Put the folder there and build Claret |
| Written in | Any language | Blood, and Objective-C if it needs macOS |
| Runs | As its own program | Inside Claret, with Claret's permissions |
| Can do | Rows as you type, pages of text, jobs | Also file actions, choosing an app or folder, and shortcuts |

Both appear in the Cartridges list, switched off. Take the folder out and it is gone from Claret.

## Make a drop-in

```bash
mkdir -p ~/.config/claret/cartridges
cp -R docs/example-drop-in/count ~/.config/claret/cartridges/count
```

Open Claret, type `cartridges`, and turn on Count Words. Then type `count some words`. The example needs Python 3.

For a larger one that is compiled, asks first, shows output as it comes, and opens other apps, see [Terminal](../drop-ins/terminal/README.md).

The folder's name uses small letters, digits, `_` and `-`, starts with a letter, and has at most 32 characters. Two files are needed:

- `card` is plain text. The first line is the name, and the second is the line shown in the Cartridges list.
- `run` is the program. It can be a script with a `#!` line, or a compiled file, and has to be executable: `chmod +x run`.

Claret starts `run` once and keeps it running. It writes one line of JSON to its input for each event, and reads one line of JSON at a time from its output.

| Claret sends | When |
| --- | --- |
| `{"event":"typed","query":"count a b","now":1767000000}` | The person typed. `now` is the time in seconds since 1970 |
| `{"event":"open"}` | Claret was opened while you were already running |
| `{"event":"run","request":"…"}` | `Return` on your `run` row. Claret has closed |
| `{"event":"page","request":"…"}` | `Return` on your `page` row. Claret shows a waiting page |
| `{"event":"stop"}` | The page was closed |
| `{"event":"off"}` | You are being switched off. Delete what you stored. You have one second |

Answer `typed` with rows, and with the same `query`, so that Claret can drop an answer that comes too late:

```json
{"query": "count a b", "rows": [{"name": "2 words", "detail": "a b", "icon": "textformat.123", "copy": "2 words"}]}
```

Answer `page` with `{"request": "…", "page": "the text"}`, with the same `request`. Send it again to replace the text. Add `"busy": true` while more is coming: `Return` then waits, and `Esc` still closes the page. The next answer without it ends that, and so does your program stopping. Add `"fixed": true` to each answer that needs a fixed-width font, so that columns line up. Claret 0.15 and earlier ignore it.

If a `run` request goes wrong, send `{"request": "…", "failed": "what went wrong"}`. Claret shows it once, after your name from `card`. In the first 5 seconds Claret opens to show it. Later, or while Claret is open, it is a small message that disappears by itself and leaves what the person is typing alone. It is dropped if they have started something else since.

Each row has a `name`, and can have a `detail` and an `icon`, which is an [SF Symbol](https://developer.apple.com/sf-symbols/) name. Add `"place": "last"` to put it below Claret's own results. It also has exactly one of these, which says what `Return` does:

| Field | On `Return` |
| --- | --- |
| `copy` | Copies the text |
| `open` | Opens a link, app, file or folder |
| `type` | Puts the words in the search field |
| `file` | Opens the file at this full path. The row gets everything files have, such as Quick Look and dragging, but not if it has an `other` or is inside an `ask` |
| `run` | Closes Claret and sends you the request |
| `page` | Opens a page of text that you fill |
| `ask` | Asks first. See below |

Add `other`, with one of the first six, to say what `Cmd+Return` does:

```json
{"name": "Build", "run": "build", "other": {"page": "build log"}}
```

Claret writes the line that says what the keys do, so it is always true.

When `Return` opens a page, `Cmd+Return` on that page does the row's `other` too. It works while the page is busy: Claret sends you `stop` first, then the new request. If the page came from an `ask`, `Cmd+Return` waits until the page is no longer busy, and then shows the same question again, so nothing is done twice without asking. The line under the page says all this. To name an app there, put `⌘Return for` and its name in the row's `detail`, in at most 40 bytes, with `  ·  ` between it and anything else.

**Ask before anything that can lose work.** `ask` has the `text` to confirm and 1 to 4 `rows`, which are the ways to say yes:

```json
{"name": "Empty the build folder", "ask": {"text": "rm -r build", "rows": [
  {"name": "Empty it", "run": "rm -r build"},
  {"name": "Empty it and show what goes", "page": "rm -rv build"}
]}}
```

`Return` shows the whole text above those rows, and only a second `Return` or `Cmd+Return` does something. Put everything that will happen in the text, because your requests are not shown. Claret has the rows already, so it never waits for you, and what you send later does not change an open question. The rows can have an `other`, but can't ask again. A row with `ask` has no other action and no `other` of its own, and an `other` can't have an `ask` or an `other`.

Good to know:

- Send each answer at once. In Python, use `print(…, flush=True)`.
- Answer other words with no rows, and answer fast. If you are slow, read ahead and answer only the newest line.
- You are sent nothing, and your rows are not shown, when the search is empty or longer than 600 characters. Your rows are also left out while someone types `cartridges`.
- If you print faster than Claret reads, only your newest 100 lines are used each time.
- Only the first 8 rows are read. A line can be 1 MB, a page 100,000 characters.
- A row is left out if its text is empty or longer than 20,000 characters, or 4,000 for `run` and `page`. All your rows for one answer can have 170,000 characters together.
- A row is also left out if it has more than one action, if anything in its `other` or `ask` is wrong, or if a `run` or `page` request has a line break or a hidden character. It never falls back to doing something at the first `Return`.
- The `text` of an `ask` has at most 600 characters, with no line breaks and no hidden characters. Some emoji are joined by a hidden character, so they count too. It is never cut. Two rows in one answer can't ask about the same text: the second is left out.
- Keep what `failed` says short. It is cut at 200 characters, or 255 bytes with your name if that comes first. The small message has room for about 65 characters, and shortens longer text in the middle.
- The folder can hold 500 files and 20 MB, and no links inside it. The folder itself can be a link to where you keep it. It has to be on this Mac, not on a network disk. `.git` and `.DS_Store` are left out of the check and of the copy that runs. Save your own data somewhere else, because changing a file in the folder switches the drop-in off.
- You start in a copy of your folder that is made again each time, with only `HOME`, `TMPDIR`, `PATH`, `LANG` and two Python settings in the environment. What you write to the error output is thrown away, so test in a terminal: `echo '{"event":"typed","query":"count a b","now":0}' | ./run`
- If you exit, Claret starts you again the next time it is opened, and first ends anything you left running.

### What keeps drop-ins safe

A drop-in is someone else's program. Claret does not check what it does.

- It never runs until the person turns it on. The first `Return` only shows a warning, with staying off selected.
- Claret remembers the exact contents of the folder. If any file changes, even back to an earlier version, the drop-in is stopped, switched off, and warned about again. Claret looks when it opens and when the Cartridges list opens.
- What runs is a private copy, checked after it is made, so a file that changes later is never run by accident.
- It runs as its own program. macOS asks for it separately, so it can't use the permissions Claret has. If macOS can't keep them apart, Claret does not start it.
- **It can still do what any program you start can do**: read and change ordinary files, use the internet, and see everything typed in Claret while it is on.
- Turning it off, or quitting Claret, stops it and what it started. A program that sets out to stay running can get around this.
- To remove it, turn it off and delete its folder. Claret forgets that it was allowed.

The list of allowed drop-ins is in `~/.local/state/claret/allowed_cartridges.plist`.

## Make a built-in

The rest of this page is about cartridges that are built into Claret.

### Start from the example

```bash
cp -R docs/example-cartridge/count blood/cartridges/count
bash build.sh
```

`count` answers `count some words` with the number of words. It is 25 lines, and its tests are next to it.

To make your own, copy the folder under a new name and change the name in three places: the folder, the files, and the `namespace` line at the top of each file. The name uses small letters, digits and `_`, and is the cartridge's id everywhere.

To try it in the app, run `./install-app.sh`, open Claret, type `cartridges`, and turn yours on.

### The two functions

Every cartridge has `<name>/<name>.blood`, which starts with `namespace cartridge.<name>` and has these two functions:

```blood
pub fn card() -> cartridge.Card
pub fn answer(question: cartridge.Question) -> cartridge.Answer
```

`card` gives the name and the one line shown in the Cartridges list. `answer` is called each time the person types, but only while the cartridge is on. Both are plain functions: same question, same answer, with no files, network or clock.

**`Question`**

| Field | What it holds |
| --- | --- |
| `query` | What was typed, as typed. It is `""` while a file search, a path or help is showing, and your rows are not shown there |
| `now` | The time, in seconds since 1970 |
| `news` | The last text your native code sent, or `""` |
| `file` | The file or folder the person is choosing an action for, or `""` |
| `picking` | `true` while the person is choosing from the list a `Pick` row opened |
| `confirming` | The text of the `Confirm` row the person is being asked about, or `""` |
| `places` | While picking: the apps and folders that match what was typed |

**`Answer`** starts as `cartridge.nothing()`. Add rows to it:

| Field | Where it shows |
| --- | --- |
| `first` | Above Claret's own results. Use it when the person clearly asked for you |
| `last` | Below them. Use it for a guess, such as a half-typed word |
| `actions` | In the actions of `question.file`. Ignored otherwise |
| `title` | The heading while `picking` or `confirming` |
| `ask` | A request for your native code. It is sent once each time it changes, and `answer` is called again when the news arrives. Leaving it empty does not reset it. To ask again for the same thing, add the time: `"look ${question.now}"` |

**`Row`** has a `name`, a grey `detail`, an `icon`, a `keys` line that says what `Return` does, and what it `does`. Set `alert: true` to show the detail in color, for something the person should act on. The icon is an [SF Symbol](https://developer.apple.com/sf-symbols/) name, or the path of an app or file to show its icon.

| `does` | On `Return` |
| --- | --- |
| `.Copy(text)` | Copies the text |
| `.Open(link)` | Opens a link, app, file or folder |
| `.Type(words)` | Puts the words in the search field |
| `.File(path)` | Opens the file. The row also gets everything files have, such as Quick Look and dragging. Leave `icon`, `keys` and `detail` as `""` for the usual ones |
| `.OpenWith { app, file }` | Opens the file in that app |
| `.Pick(file)` | Asks for an app or folder, by calling `answer` with `picking` on |
| `.Run(request)` | Closes Claret and sends the request to your native code |
| `.Page(request)` | Opens a page of text that your native code fills |
| `.Confirm(text)` | Asks first, by calling `answer` with `confirming` set to the text. The rows you put in `first` are the ways to say yes |

`Run`, `Page`, `Pick` and `Confirm` always go to your own cartridge.

A row can also have an `other`, such as `other: .Some(.Run("there"))`. It is what `Cmd+Return` does. Say so in `keys`. If the row opens a page, `Cmd+Return` on that page does it too, or asks again if the page came from a `Confirm`.

While `confirming`, Claret itself shows the whole text of the `Confirm` above your rows, so put everything that will happen in it. A text with more than 600 characters, a line break or a hidden control character is refused, never cut: Claret says so and runs nothing. Above 300 bytes, only your first 4 rows are shown. Only `Return` and `Cmd+Return` answer, not a click, and not in the first 0.4 seconds. Typing closes the question, and so does `Esc`. News that arrives does not change it. Once it is answered, what was typed is not brought back when Claret opens again, so nothing runs twice by accident.

`blood/cartridge.blood` has all of this, and four helpers: `lower`, `words_after`, `last_part` and `most_rows`, the number of rows Claret can show. `cartridge.typed(query, news)` makes a question for tests.

### Native code

Most cartridges don't need any. If yours has to ask macOS for something, add `<name>.m` to the folder. It can use what is in `blood/mac/bc_cartridge.h` and nothing else from Claret:

```objc
#import "mac/bc_cartridge.h"

static uint64_t g_disk_turn = 0;

static int32_t disk_start(NSString *request) {
    uint64_t turn = ++g_disk_turn;
    if ([request isEqualToString:@"off"]) {
        bc_cartridge_news("disk", @"");
        return 0;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSNumber *free = [NSFileManager.defaultManager attributesOfFileSystemForPath:@"/" error:NULL][NSFileSystemFreeSize];
        NSString *news = free == nil ? @"failed" : [@"ok\t" stringByAppendingString:[NSByteCountFormatter stringFromByteCount:free.longLongValue countStyle:NSByteCountFormatterCountStyleFile]];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (turn == g_disk_turn) {
                bc_cartridge_news("disk", news);
            }
        });
    });
    return 0;
}

__attribute__((constructor)) static void disk_register(void) {
    bc_cartridge_add((bc_cartridge_t){ .name = "disk", .start = disk_start });
}
```

The turn number drops an answer that arrives after `off` or after a newer request. News is any text you like. The existing cartridges start it with a word for the state, such as `ok`, then tabs. Empty news means nothing has arrived yet, so show a waiting row. Give a row with nothing to do `.Type(question.query.clone())`.

`start` is called on the main thread, so move slow work to a queue. Unit tests cover the `.blood` side only, so try native code in the app. The request is one of these:

| Request | When |
| --- | --- |
| `""` | Claret was opened |
| `on`, `off` | The person just switched the cartridge. Ask for a permission only on `on`. On `off`, stop everything and delete what you stored |
| `launch` | Claret started. Sent only if you set `.at_launch = YES`, for a cartridge with its own shortcut |
| anything else | What your `ask`, `Run` or `Page` said |

| Call | What it does |
| --- | --- |
| `bc_cartridge_news(name, text)` | Sets `question.news`, up to 512 KB, and refreshes the list. The usual form is one item per line with tabs between fields |
| `bc_cartridge_answer(name, text)` | The same, and moves the selection back to the top row. If that row changes, `Return` waits 0.4 seconds, so nobody picks a row they have not seen. Use it when the person is waiting for the result |
| `bc_page_put(text)` | Shows the text on the page a `Page` row opened. `stop` is called when the page closes |
| `g_page_busy = YES` | Says more text is coming, so `Return` waits. Set it to `NO` before the last `bc_page_put` |
| `g_page_fixed = YES` | Shows the page in a fixed-width font. Set it before `bc_page_put`. It is `NO` again when the page closes |
| `bc_begin()` then `bc_fail(turn, message)` | Says what went wrong, unless the person has moved on to something else |
| `bc_turn()` | The current turn, without starting one |
| `bc_quitting()` | `YES` when Claret is quitting, for long loops |
| `bc_card(width, height)`, `bc_announce(window, words)` | A small floating message, and the same words for VoiceOver |
| `bc_paste_text(text)` | Copies the text, and pastes it in the app the person came from if `bc_can_paste()` says so and the same window is still in front |
| `bc_screen_refusal(allowed)` | `nil` if you can see the screen. Otherwise `no`, or `updated` when an update took access away. Send it as news, and show `cartridge.screen_row(news)` |
| `bc_files_changed()` | Tells file search to look again |
| `bc_write_file_atomic(...)` | Saves a file so that it is never half written |

Make every function and variable `static`, and start their names with your cartridge's name. If macOS needs a reason for a permission, put that key in `<name>/Info.plist`.

### Rules

`bash build.sh` stops on these:

1. The folder, its main file, its namespace and its native name are all the same.
2. A cartridge uses only `cartridge.*` and `bc_cartridge.h`. It never uses Claret's own code or another cartridge.
3. There are no code comments, and `blood lint` has no warnings. CI checks this one.

Reviewers look for these:

4. It stays quiet unless it was asked for. Test that ordinary words give no rows.
5. `Return` does what `keys` says. Anything that can lose work asks for a second `Return`, with `Confirm`.
6. It works on anyone's Mac. No names, folders, accounts or apps from your own setup.
7. It says on its row when something is missing, and how to fix it.
8. It says in the README what it reads, keeps and sends.

Cartridges run inside Claret, with Claret's permissions, so read one before you build it.

### Share it

Open a pull request with the folder and a line in the README. The whole app has to stay under 1,000,000 bytes, so keep it small. `eval/cartridges/check_removable.sh` checks that Claret still builds without your cartridge, and that the example still works.
