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
| Cartridge contract | `blood/cartridge.blood`, `blood/mac/bc_cartridge.h` | None (pure) | `Question`, `Answer`, `Row` and `Does`, and the native calls a cartridge may use |
| Cartridge slot | `blood/cartridges.blood`, `plug.sh`, `bc_cartridges.m` | None (pure); Cocoa in `bc_cartridges.m` | `Deck`, which cartridges are on, where their rows go, whose request it is, the one page view, native start and stop |
| Drop-ins | `blood/drop_ins.blood`, `blood/mac/bc_dropins.m` | Files in `~/.config/claret/cartridges/`, child processes | Which folders are there, what was allowed, starting and stopping each program, and turning its JSON into rows |
| Cartridges | `blood/cartridges/<name>/` | Pure `.blood`; each `.m` owns its own Cocoa calls and permission | One job each. Off by default. A `Question` in, an `Answer` out |
| Effectful UI shell | `blood/ui.blood`, `blood/main.blood` | `Fs`, `Clock`, `Stdio`, `MacUI` | Event decoding, effect interpretation, CLI entrypoint |
| macOS platform adapter | `blood/mac/claret_abi.h`, `claret_bridge.c`, `bc_*.m` | Cocoa/POSIX/AX | Single `bc_ui_api_t` vtable, nonactivating `NSPanel`, OS actions, app name facts and running apps (`bc_apps.m`), background walker, atomic disk writes |

## System of record

| Store | Path | Writer | Derived read models | Bounds & validation |
| --- | --- | --- | --- | --- |
| Config | `~/.config/claret/config.tsv` | User (`ensure_config_file` creates template once) | `Config`, `walk_sig`, hotkey/theme | Max 32 folders, 64 skips, 256 commands; `resume_secs` `0..3600` |
| Frecency | `~/.local/state/claret/frecency.tsv` | Exclusive `flock` + `bc_write_file_atomic` (`F_FULLFSYNC` + `rename`) or `record_frecency` | `BoostLookup`, `Entry.frecency_boost` | Rejects bytes `< 32` or `127`, duplicate IDs, zero counts; 16 MiB read bound |
| Query history | `~/.local/state/claret/query_history.tsv` | `bc_ui_record_usage_async` (`bc_write_file_atomic`) | `QueryHistEntry` exact/prefix boost map | 500-row LRU cap, 128-byte normalized query, 4 MiB read bound |
| Failed searches | `~/.local/state/claret/failed_searches.tsv` | The query history writer, only with `failed_searches on` | `eval/failed_searches.py` | Never read by Claret; off by default; same bounds as query history, `0600`; not saved when a cartridge row is first, so what a cartridge was asked stays out |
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

A cartridge is a folder in namespace `cartridge.<name>` with two pure functions, `card()` and `answer(question)`. [cartridges.md](cartridges.md) is the spec for writing one.

- `plug.sh` runs at the start of every build. It checks each folder and writes `blood/plugged.blood`, the only place that names cartridges. That file is not in git, so two new cartridges never conflict.
- Cartridges are asked in name order. An answer can't see or change another one's rows.
- `Does` is a type, so a row can't be malformed, and `cartridges.blood` adds the cartridge's id to `Run`, `Page`, `Pick` and `Confirm`. A row can only reach the cartridge that made it.
- Claret's other private items can't be named from a cartridge's namespace. `plug.sh` refuses the public ones, other cartridges, and any header from `mac/` but `bc_cartridge.h`.
- Nothing reaches a cartridge that is off, not even from a row that was already showing. `ui.blood` reads the saved list again before it acts on a row. Drop-ins are not in that list: `bc_dropins.m` only sends to one that is on and running. A drop-in's `ask` becomes the same `Confirm`, and its rows travel in the same news as the row that asks, so the program is never waited for.
- A `Confirm` text that can't be shown in full is refused in `launcher_machine.blood`. While the question is open, its rows stay as they were first shown. `launcher_machine.blood` decides which rows ask. `bc_panel.m` then holds `Return` for 0.4 seconds, and drops clicks and held keys, because it closes the panel before the state machine hears about a key.
- A row's `other` goes through the same step as what it `does`. What was typed is not kept once a question was answered.
- `blood/mac/link/clang` is only used to link `blood/claret`. It moves the table of crash locations into space that would be empty, which saves 16 KB.
- Cartridge rows carry no id, so what they show is never saved in usage or search history.
- A drop-in is a separate program with its own process group, a small environment and none of Claret's open files. It is started suspended with `responsibility_spawnattrs_setdisclaim`, and only runs once macOS says it is responsible for itself. That call is private, so it is looked up when needed, and drop-ins are refused without it.
- All drop-in work happens on one queue, and each program's output is read on its own thread, so a slow or stuck one can't hold up the main thread.
- `downloads/gets.h` lists what Claret can download: the link, the size, and the SHA-256 of the zip and of the unpacked folder. The zip is checked before it is unpacked and the folder before it is moved into place. An entry with no size is not offered. `downloads/pack.sh` makes the zip and its line.
- Get never replaces a folder. `downloaded_cartridges.plist` holds the SHA-256 of each folder Claret downloaded. Update and Remove are only offered for a folder that still matches it, and put it in the Trash. Any other folder belongs to the person. Turning a cartridge off cancels its download.
- Mark is its own app, `downloads/mark`, so macOS gives screen access to Mark and not to Claret. It keeps that access through its own updates only if every version is signed with the same certificate.
- To publish Mark, run `downloads/mark/build.sh FOLDER VERSION IDENTITY PROFILE`, which signs it, sends it to Apple and staples the answer. Then run `downloads/pack.sh`, upload the zip, and put the line it prints in `gets.h`.
- Terminal and Browser can be downloads too. Build one with `drop-ins/<name>/build.sh FOLDER IDENTITY`, then pack it like Mark. They ask macOS to control other apps, so they are signed with `downloads/controls_apps.entitlements`, which the hardened runtime needs for that.
- `allowed_cartridges.plist` holds a SHA-256 of every file in an allowed folder. It is compared with a fresh copy in `~/.local/state/claret/running/`, which is what runs, and with the folder each time Claret or the Cartridges list opens.
- `eval/cartridges/check_removable.sh` builds Claret without each cartridge and with the example from the spec, and checks that `plug.sh` refuses what it should.

## Signing

macOS ties each permission to the app's signature. An ad hoc signature changes with every build, so every update loses Claret's screen and calendar access. A certificate keeps them the same.

- `packaging/sign-app.sh` is the only place that signs the app. `install-app.sh` calls it with `CLARET_SIGN_IDENTITY`, and signs ad hoc when that is empty.
- A Developer ID also turns on the hardened runtime, with only the two entitlements in `packaging/claret.entitlements`: controlling System Events for dark mode, and reading the calendar for Next Meeting.
- `packaging/notarize.sh` sends a Developer ID build to Apple, staples the answer, and makes the zip. It reads the sign-in from a `notarytool` keychain profile.
- Keys, passwords and profiles stay in the keychain, never in this repository.
- `eval/signing_check.sh` proves, with throwaway certificates on GitHub's Macs, that an update signed with the same certificate still matches the old build's requirement and that any other build doesn't.

## On-screen test

`.github/workflows/on-screen.yml` uses the real app on GitHub's virtual Macs, on macOS 15 and 26, so nobody's screen is needed. It runs when a pull request changes drawing, recording, native code, signing or the version, or when someone starts it. `eval/on_screen.sh` draws with the published version, checks that an ad hoc update loses screen access and that an update signed with the same certificate keeps it, then draws and records with the new build. It gives screen access by writing to the virtual Mac's permission list, so macOS's own question isn't tested.

## Verification gate

Run locally and verify green in `.github/workflows/ci.yml`:

```bash
./build.sh
(cd blood && "$HOME/.blood/bin/blood" lint)
python3 eval/test_concurrency.py blood/claret
python3 eval/run_eval.py --passes 2 --iters 20 --include-test --arm blood-v4=blood/claret::--mode::v4
python3 eval/run_eval_v2.py --variant check --passes 2 --no-report --flow-dir /tmp/bc-eval
ruby -c Casks/claret.rb
bash eval/command_check.sh
bash eval/cartridges/check_removable.sh
bash eval/cartridges/ask_check.sh
bash eval/cartridges/mark_check.sh
bash eval/cartridges/record_check.sh
bash eval/cartridges/record_check.sh --full
bash eval/cartridges/clips_check.sh
bash eval/cartridges/drop_in_check.sh
python3 eval/cartridges/finds.py
python3 eval/cartridges/confirm.py
python3 eval/failed_searches_check.py
python3 eval/scroll_check.py
python3 eval/cartridges/drop_ins.py
python3 eval/cartridges/drop_asks.py
python3 eval/cartridges/run.py
python3 eval/cartridges/run.py --jobs
for part in drag keys send disks heartbeat speed; do python3 eval/cartridges/moves.py $part; done
```
