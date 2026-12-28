# Make a cartridge

A cartridge adds one job to Claret. It is a folder in `blood/cartridges/`. Drop the folder in, build, and it appears in the Cartridges list, switched off. Take the folder out and nothing of it is left. No other file changes.

## Start from the example

```bash
cp -R docs/example-cartridge/count blood/cartridges/count
bash build.sh
```

`count` answers `count some words` with the number of words. It is 25 lines, and its tests are next to it.

To make your own, copy the folder under a new name and change the name in three places: the folder, the files, and the `namespace` line at the top of each file. The name uses small letters, digits and `_`, and is the cartridge's id everywhere.

To try it in the app, run `./install-app.sh`, open Claret, type `cartridges`, and turn yours on.

## The two functions

Every cartridge has `<name>/<name>.blood`, which starts with `namespace cartridge.<name>` and has these two functions:

```blood
pub fn card() -> cartridge.Card
pub fn answer(question: cartridge.Question) -> cartridge.Answer
```

`card` gives the name and the one line shown in the Cartridges list. `answer` is called each time the person types, but only while the cartridge is on. Both are plain functions: same question, same answer, with no files, network or clock.

**`Question`**

| Field | What it holds |
| --- | --- |
| `query` | What was typed, as typed |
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

**`Row`** has a `name`, a grey `detail`, an `icon`, a `keys` line that says what `Return` does, and what it `does`. The icon is an [SF Symbol](https://developer.apple.com/sf-symbols/) name, or the path of an app or file to show its icon.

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
| `.PageOnce(request)` | The same, but what was typed is not brought back when Claret opens again. Use it for something that should not happen twice by accident |
| `.Confirm(text)` | Asks first, by calling `answer` with `confirming` set to the text. The rows you put in `first` are the ways to say yes |

`Run`, `Page`, `PageOnce`, `Pick` and `Confirm` always go to your own cartridge.

A row can also have an `other`, such as `other: .Some(.Run("there"))`. It is what `Cmd+Return` does. Say so in `keys`.

While `confirming`, Claret shows the whole name of the first row, however long it is, so put everything that will happen in it. Only `Return` and `Cmd+Return` answer, not a click, and not in the first 0.4 seconds. Typing closes the question, and so does `Esc`. News that arrives does not change it.

`blood/cartridge.blood` has all of this, and four helpers: `lower`, `words_after`, `last_part` and `most_rows`, the number of rows Claret can show. `cartridge.typed(query, news)` makes a question for tests.

## Native code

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
| `bc_cartridge_answer(name, text)` | The same, and moves the selection back to the top row. Use it when the person is waiting for the result |
| `bc_page_put(text)` | Shows the text on the page a `Page` row opened. `stop` is called when the page closes |
| `g_page_busy = YES` | Says more text is coming, so `Return` waits. Set it to `NO` before the last `bc_page_put` |
| `bc_begin()` then `bc_fail(turn, message)` | Says what went wrong, unless the person has moved on to something else |
| `bc_turn()` | The current turn, without starting one |
| `bc_quitting()` | `YES` when Claret is quitting, for long loops |
| `bc_card(width, height)`, `bc_announce(window, words)` | A small floating message, and the same words for VoiceOver |
| `bc_paste_text(text)` | Copies the text, and pastes it in the app the person came from if `bc_can_paste()` says so and the same window is still in front |
| `bc_screen_refusal(allowed)` | `nil` if you can see the screen. Otherwise `no`, or `updated` when an update took access away. Send it as news, and show `cartridge.screen_row(news)` |
| `bc_files_changed()` | Tells file search to look again |
| `bc_write_file_atomic(...)` | Saves a file so that it is never half written |

Make every function and variable `static`, and start their names with your cartridge's name. If macOS needs a reason for a permission, put that key in `<name>/Info.plist`. It replaces Claret's own text for that key, so cover what Claret uses it for too.

## Rules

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

## Share it

Open a pull request with the folder and a line in the README. The whole app has to stay under 1,000,000 bytes, so keep it small. `eval/cartridges/check_removable.sh` checks that Claret still builds without your cartridge, and that the example still works.
