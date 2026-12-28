# Claret Architecture Guide

Claret uses `/uncomplect` (Hickey complection, Ousterhout deep modules, Young one-week deletability, DDD boundaries, pure core + typed effects) and `/rat-stack-mode` (named system of record, single policy owner, bounded reads, honest outcomes, mechanical fences).

## Bounded contexts and paved path

Each concern has one named place. Do not braid concerns across layers.

| Context | Files | Allowed effects | Owns |
| --- | --- | --- | --- |
| Text folding & matching | `blood/fold.blood` | None (pure) | ASCII/Latin/NFD folding, masks, initials, noise penalties |
| App/command search | `blood/index.blood` | `std.sys.Fs` (load only) | `Index`, `blood-v4` CSR/bitset engine, streaming single query |
| App names | `blood/app_names.blood` | `std.sys.Fs` | Which name an app is shown by, which names find it, and the names it had before |
| File search | `blood/file_index.blood` | `std.sys.Fs` (load/dir browse) | `FileIndex`, `>` search, live `~/` and `/` browsing |
| User config | `blood/config.blood` | `std.sys.Fs` | `Config`, `config.tsv` parsing, `walk_sig` |
| Usage projections | `blood/frecency.blood` | `std.sys.Fs`, `std.sys.Clock` | `FrecencyStat`, `BoostLookup`, `QueryHistEntry`, CLI `--record` |
| Launcher lifecycle | `blood/launcher_machine.blood` | None (pure) | `LauncherState`, `LauncherEvent`, `LauncherEffect`, 10s resume, inline file rows, previous-app row order, `ItemAction`, `ActionCaps`, command icon IDs |
| Cartridge slot | `blood/cartridges.blood`, `blood/mac/bc_cartridge.h`, `bc_cartridges.m` | None (pure); Cocoa in `bc_cartridges.m` | `Deck`, which cartridges are on, where their rows go, the one page view, native start and stop |
| Cartridges | `blood/cartridges/<name>/` | Pure `.blood`; each `.m` owns its own Cocoa calls and permission | One job each. Off by default. Text news in, `CartridgeRow`s out |
| Effectful UI shell | `blood/ui.blood`, `blood/main.blood` | `Fs`, `Clock`, `Stdio`, `MacUI` | Event decoding, effect interpretation, CLI entrypoint |
| macOS platform adapter | `blood/mac/claret_abi.h`, `claret_bridge.c`, `bc_*.m` | Cocoa/POSIX/AX | Single `bc_ui_api_t` vtable, nonactivating `NSPanel`, OS actions, app name facts and running apps (`bc_apps.m`), background walker, atomic disk writes |

## System of record

| Store | Path | Writer | Derived read models | Bounds & validation |
| --- | --- | --- | --- | --- |
| Config | `~/.config/claret/config.tsv` | User (`ensure_config_file` creates template once) | `Config`, `walk_sig`, hotkey/theme | Max 32 folders, 64 skips, 256 commands; `resume_secs` `0..3600` |
| Frecency | `~/.local/state/claret/frecency.tsv` | Exclusive `flock` + `bc_write_file_atomic` (`F_FULLFSYNC` + `rename`) or `record_frecency` | `BoostLookup`, `Entry.frecency_boost` | Rejects bytes `< 32` or `127`, duplicate IDs, zero counts; 16 MiB read bound |
| Query history | `~/.local/state/claret/query_history.tsv` | `bc_ui_record_usage_async` (`bc_write_file_atomic`) | `QueryHistEntry` exact/prefix boost map | 500-row LRU cap, 128-byte normalized query, 4 MiB read bound |
| Past app names | `~/.local/state/claret/app_names.tsv` | `save_past_app_names` (unique temp file + `rename`), only when an app shows a new name | `name_apps` | 2,000 apps, newest 16 names each; an id shared by two installed apps is neither learned nor used; an unreadable file is left alone |
| Document text | `~/.local/state/claret/documents/` | `cartridges/documents/documents.m` via `bc_write_file_atomic`, one file per document | `inside` and `markdown` results | Rebuilt from `files.bin` and `anydoc`; newest 5,000 documents, 2 MiB of text each, `0600`; deleted when the cartridge is turned off |
| Screen recordings | `~/Movies/Claret/<date time>/` | `ScreenCaptureKit` (video) and `cartridges/record/record.m` (pictures) | Latest recording row, text for the agent | New `0700` folder each time; `unfinished.mp4` until complete; 5 minutes, 20 pictures; never deleted or uploaded |
| File snapshot | `~/.local/state/claret/files.bin` | `bc_walker.m` via `bc_write_file_atomic` | `FileIndex` | `BCFI` v2 gated by `walk_sig`, `O_NOFOLLOW_ANY`, `0600` |

## Standing rules

1. **Keep the pure core pure.** Put UI state, timers, resume rules, command routing, and reload policy in `blood/launcher_machine.blood` with deterministic unit tests in `blood/claret_tests.blood`.
2. **Zero domain policy in Objective-C.** `blood/mac/bc_panel.m` renders rows and capability bits (`BC_CAP_*`, icon IDs); never match command strings or query prefixes in `.m` files.
3. **One deep ABI seam.** All dynamic UI symbols cross a single `bc_ui_api(BC_UI_ABI_VERSION)` vtable lookup in `blood/mac/claret_bridge.c`.
4. **Nonactivating open/close feel.** `ClaretPanel` uses `NSWindowStyleMaskNonactivatingPanel`, `canBecomeMainWindow = NO`, `animationBehavior = NSWindowAnimationBehaviorNone`, startup surface pre-warm, memoized row views, and a deferred outside-click global monitor. Never call `[NSApp activateIgnoringOtherApps:YES]` on open or `[NSApp hide:nil]` on close. Emit `PresentPanel` before background checks.
5. **One atomic disk helper.** Route durable C writes through `bc_write_file_atomic` (`O_EXCL | O_NOFOLLOW`, `0600`, `F_FULLFSYNC`, `rename`) and increment `g_persist_errors` on failure.
6. **Zero headless UI linkage.** `otool -L blood/claret` must link only `/usr/lib/libSystem.B.dylib`.
7. **Zero code comments and zero warnings.** Keep `blood/` free of `//` and `/*` comments and `blood lint` free of warnings, errors, and `silent_try_discard` advices.

## Cartridges

A cartridge is a folder with one pure function, `<name>_cartridge(mut deck)`, and one line in `plug_in_cartridges`. It reads `deck.query`, `deck.now` and its own `cartridge_news`, and adds rows to `deck.first` or `deck.last`. A row's target is `copy:`, `open:`, `query:`, `run:<name>:<request>`, `page:<name>:<request>`, `with:<app>\t<file>` or `pick:<name>:<file>`. A row whose target is a path is a file row, with everything files can do. A row's `other` is a second target, for `Cmd+Return`. `once:<name>:<request>` is a page whose query is not brought back when the panel opens again, for something that should not run twice by accident. A cartridge whose native side needs to know what was typed calls `ask_cartridge_for`, which sends a request once each time it changes. A cartridge that needs macOS adds a `.m` file that registers itself, gets requests through `start`, and answers with `bc_cartridge_news` or `bc_page_put`. `bc_paste_text` puts text on the clipboard and, when `bc_can_paste` says so, presses `Cmd+V` in the app the person came from, but only while the same window is in front. Set `g_page_busy` while a page is still being written, and `Return` waits until it ends. To add to the actions of a file, a cartridge reads `deck.file` and adds rows to `deck.actions`. A `pick:` row lets the person choose an app or folder: `deck.picking` is true, `deck.query` is what they typed, `deck.found` holds the matching apps and folders, and only that cartridge is asked. `sure:<name>:<request>` opens the same screen as a question: it shows a long first row in full, only `Return` and `Cmd+Return` answer it, not in its first 0.4 seconds, and typing anything closes it. An empty request means the panel opened, and `on` and `off` mean it was just switched, so `on` is the only time to ask for a permission. A cartridge that has to work before the panel is first opened, such as one with its own shortcut, sets `at_launch` and also gets `launch` when Claret starts.

- A cartridge never names another cartridge, and Claret names a cartridge only in that one line.
- Cartridge rows carry no id, so what they show is never saved in usage or search history.
- `eval/cartridges/check_removable.sh` removes each cartridge in turn and runs the checks and tests.

## Verification gate

Run locally and verify green in `.github/workflows/ci.yml`:

```bash
./build.sh
(cd blood && "$HOME/.blood/bin/blood" lint)
python3 eval/test_concurrency.py blood/claret
python3 eval/run_eval.py --passes 2 --iters 20 --include-test --arm blood-v4=blood/claret::--mode::v4
python3 eval/run_eval_v2.py --variant check --passes 2 --no-report --flow-dir /tmp/bc-eval
ruby -c Casks/claret.rb
bash eval/cartridges/check_removable.sh
bash eval/cartridges/ask_check.sh
bash eval/cartridges/mark_check.sh
bash eval/cartridges/record_check.sh
bash eval/cartridges/record_check.sh --full
bash eval/cartridges/clips_check.sh
python3 eval/cartridges/finds.py
python3 eval/cartridges/run.py
python3 eval/cartridges/run.py --jobs
for part in words reading again hurry hosts switching path early finding running stopping asking whole killed private twice; do python3 eval/cartridges/terminal.py $part; done
for part in drag keys send disks heartbeat speed; do python3 eval/cartridges/moves.py $part; done
```
