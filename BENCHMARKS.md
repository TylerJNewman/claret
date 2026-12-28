# Claret benchmarks and architecture

This document holds the full 8-arm benchmark methodology, query and ranking specification, provenance hashes, and reproducible test commands for Claret.

## Architecture notes

- The stripped CLI and launcher binary links only `libSystem.B.dylib`, loading the Objective-C AppKit and file-walker bridge (`libclaret_ui.dylib`, built from `blood/mac/bc_panel.m`, `bc_actions.m`, `bc_walker.m`, and `bc_frecency.m`) via a single versioned `bc_ui_api_t` vtable lookup only in `--ui` mode. The Blood core is split into `fold.blood`, `frecency.blood`, `config.blood`, `index.blood`, `file_index.blood`, `launcher_machine.blood`, `ui.blood`, and `main.blood`, with architecture guides in [AGENTS.md](AGENTS.md) and [docs/architecture.md](docs/architecture.md) and structural fences verified on `macos-15` in `.github/workflows/ci.yml`.
- Open and close use a true nonactivating `NSPanel` (`canBecomeMainWindow = NO`, `animationBehavior = None`, outside-click global monitor, startup surface pre-warm, memoized `ClaretRowView` styling/layout, and single-frame `PresentPanel` before background config/walk checks), avoiding full macOS app activation and `[NSApp hide:nil]` stalls (`3.09 ms` p50 open and `2.95 ms` p50 / `6.73 ms` p95 close across 15 cycles, with `15/15` key-window reliability, measured on an earlier `--opt=s` build).
- App discovery reads `/Applications`, `/System/Applications`, `/System/Applications/Utilities`, `/Applications/Utilities`, and `~/Applications` directly, without Spotlight (`mdfind`).
- File indexing walks `~`, `Desktop`, `Downloads`, `Documents`, `Pictures`, `Movies`, `Music`, `Projects`, `Developer`, `code`, and iCloud Drive on a background `QOS_CLASS_UTILITY` queue using `openat` with `O_NOFOLLOW_ANY`. Package bundles (`.app`, `.photoslibrary`, `.xcodeproj`, and similar directories) are stored as single files instead of descended. The snapshot is saved atomically (`0600`) to `~/.local/state/claret/files.bin`, and opening the panel triggers an async depth-1 `Desktop` and `Downloads` scan on `QOS_CLASS_USER_INITIATED`.
- Activation history lives in `~/.local/state/claret/frecency.tsv`. The frecency boost is `0` when `count == 0`, otherwise `min(floor(ln(count + 1) * 60) + recency_tier, 400)` with recency tiers `0d = +120`, `1-2d = +80`, `3-6d = +50`, `7-29d = +20`, and `30+d = 0`.
- Query-conditioned selection memory lives in `~/.local/state/claret/query_history.tsv` (`norm_query\ttarget_id\tcount\tlast_ts`, capped at 500 entries by oldest `last_ts`, written asynchronously with `flock`, `F_FULLFSYNC`, and atomic rename). Exact normalized query matches add up to `+680` and prefix matches add up to `+160`, with zero cost when history is empty.
- Frecency writes take an exclusive lock on `<path>.lock`, keep `last_ts = max(prev.last_ts, now_ts)`, sync a unique `CreateNew` temp file with `Fs.sync(..., Ordered)`, and replace via `rename`. Loading rejects missing explicit files, unreadable files, duplicate IDs, malformed rows, zero counts, and control characters without altering existing files.

## Query and ranking

All variants except `rust-litecast` use literal multi-term fuzzy matching with ASCII case folding and ASCII whitespace normalization (` `, `\t`, `\n`, `\r` collapse to a single space). Punctuation (`!`, `^`, `$`, `'`) is matched literally. `rust-litecast` keeps `nucleo-matcher`'s `Pattern::parse` syntax as a baseline.

The benchmark tests two ranking families:

- Base fuzzy (`rust-tuned`, `blood-v0`) adds kind bias (`app = +100`, `cmd = +110`, `file = 0`) and frecency boost to the fuzzy score.
- Structural (`rust-bitmask`, `rust-bitmask-top8`, `blood-v1`, `blood-v3`, `blood-v4`) adds kind bias (`app = +100`, `cmd = +100`, `file = 0`), frecency boost, and one of two mutually exclusive bonuses. A case-insensitive prefix match against the normalized query adds `+260`, plus `+180` on exact length match. Otherwise, a single-term ASCII acronym prefix match of at least 2 bytes against word initials, CamelCase capitals, or 2-3 letter uppercase words adds `+320`, plus `+120` on exact acronym match (`lms` matches `LM Studio`, `pdfe` matches `PDF Expert`). Acronym extraction is disabled on names containing non-ASCII bytes.

`blood-v4` produces the exact same top-8 `(id, name, score)` rankings as unpruned `blood-v1` (verified with 0 mismatches across 1,350 differential queries and 101 single-query streaming parity checks). It splits entries into a frecency-sorted `hot` tier (apps, commands, frecent entries, non-ASCII names) and a tie-break-sorted `cold` tier (zero-frecency ASCII files), uses 64-wide ordered-pair bitsets with single-`u64` super-bitsets, CSR 2-byte prefix and acronym tables for structural cutoff skips, exact 4-tier boundary branch-and-bound against `pkg/fuzzy` score ceilings, reusable query scratch buffers, and a single-pass streaming scanner for one-shot `--corpus --query` invocations.

`blood-v3`, `blood-v4`, and `rust-bitmask-top8` share structural bonuses, bounded top-8 insertion, and tie-breaking by score descending, name length ascending, name ascending, target ascending, and ID ascending. Claret folds Latin-1/Extended-A diacritics and strips Unicode combining marks (macOS NFD) on non-ASCII entries and queries with zero ASCII-path overhead while preserving original raw bytes, downranks build/swap noise files (`.o`, `.swp`, `~`, `.DS_Store`), applies a single-pass Damerau-1 adjacent-transposition fallback only when exact/fuzzy matching returns zero hits (across both `Index` and `FileIndex`), and uses `pref2`/`init2`/`word2` CSR-first pruning for large corpora (`> 4,096` entries).

Entries use stable IDs (`app:<path>`, `cmd:<name>`, `file:<path>`). Corpus files require three tab-separated columns with kind `app`, `cmd`, or `file` and no control bytes below `0x20` or equal to `0x7f`.

## Benchmark results

Measured on clean commit `65e674b433b33c2f884738d7cc8542b3d7cff216` (`git_dirty: false`) on Apple M4 Max (16 cores), macOS 27.3 (Build `26C62`), Blood `0.0.22` (`--release --opt=z --lto=full`), and Rust `1.96.0` (`ac68faa20`).

- Blood binary SHA-256: `b76926c79267e77e03a4c887c3ca118a653986fc6a2a477aeccda49dc6bd367b`
- Rust binary SHA-256: `000183d0cf0d3e0d962ee5ddd4cf7d46b2d013dd8e6ebde72021ab2e2c499074`
- Corpus ([eval/corpus.tsv](eval/corpus.tsv), SHA-256 `11570490...`): 2,178 entries (157 apps, 18 commands, 16 hand-authored synthetic files, 3 accented Unicode files, and 1,984 sequentially numbered synthetic filenames) with 20 seeded frecency rows ([eval/frecency.tsv](eval/frecency.tsv)).

Each query ran for 5 alternating-order passes of 200 timed iterations (1,000 runs per query) after 2 warm-ups. Reported `p50` and `p95` values are percentiles across per-query medians in each split, so on the 40-query suite `p95` is the 38th sorted query median rather than per-call tail latency. Fresh-process time and peak RSS are medians across 7 runs of `/usr/bin/time -l`. Sizes use `KiB` (1,024 bytes) and `MiB` (1,048,576 bytes). `MRR@8` truncates at 8 returned hits, and ranked `(id, name, score)` tuples are verified identical across all 5 passes.

[eval/queries_test.json](eval/queries_test.json) contains 30 positive and 10 negative queries disjoint from `train` and `val`. Three search queries (`x02` `Go Chrome`, `x36` `goo !z`, and `x37` `!z`) also appear in unit tests, so this split is a fixed evaluation and regression suite rather than a blind holdout. Excluding `x36` and `x37`, all eight variants score `8/8 (100%)` on the remaining negative queries.

### Fixed evaluation and regression suite (30 positive, 10 negative)

| Variant | Engine and control | Binary | Peak RSS | Fresh-proc | Eval p50 | Eval p95 | Eval Top-1 | Eval MRR@8 | Eval Neg Spec |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `rust-litecast` | Rust `nucleo-matcher`, `Pattern::parse`, per-query `Matcher::new`, full sort | 473.6 KiB | 2.84 MiB | 5.88 ms | 23.3 us | 100.5 us | 24/30 (80.0%) | 0.830 | 8/10 (80%) |
| `rust-tuned` | Rust `nucleo-matcher`, pre-alloc and `Utf32String`, literal terms, full sort | 473.6 KiB | 2.84 MiB | 5.55 ms | 19.7 us | 78.0 us | 26/30 (86.7%) | 0.896 | 10/10 (100%) |
| `rust-bitmask` | Rust `nucleo-matcher`, L1 `u32` bitmask, structural bonus, full sort | 473.6 KiB | 2.84 MiB | 5.84 ms | 2.2 us | 72.1 us | 29/30 (96.7%) | 0.983 | 10/10 (100%) |
| `rust-bitmask-top8` | Rust `nucleo-matcher`, L1 `u32` bitmask, structural bonus, bounded top-8 | 473.6 KiB | 2.83 MiB | 5.45 ms | 2.2 us | 45.9 us | 29/30 (96.7%) | 0.983 | 10/10 (100%) |
| `blood-v0` | Blood `pkg/fuzzy`, linear scan, bounded top-8 | 697.8 KiB | 2.25 MiB | 5.12 ms | 28.4 us | 47.5 us | 26/30 (86.7%) | 0.905 | 10/10 (100%) |
| `blood-v1` | Blood `pkg/fuzzy`, structural bonus, bounded top-8 | 697.8 KiB | 2.27 MiB | 4.81 ms | 27.9 us | 54.6 us | 30/30 (100.0%) | 1.000 | 10/10 (100%) |
| `blood-v3` | Blood `pkg/fuzzy`, L1 `u32` bitmask, structural bonus, bounded top-8 | 697.8 KiB | 2.27 MiB | 4.92 ms | 1.6 us | 39.7 us | 30/30 (100.0%) | 1.000 | 10/10 (100%) |
| `blood-v4` | Blood `pkg/fuzzy`, ordered-pair super-bitsets, CSR struct2, 4-tier exact pruning | 697.8 KiB | 2.27 MiB | 4.72 ms | 0.33 us | 5.9 us | 30/30 (100.0%) | 1.000 | 10/10 (100%) |

### Train and validation splits (27 positive, 3 negative each)

| Variant | Train p50 | Val p50 | Val p95 | Train Top-1 | Val Top-1 | Val MRR@8 | Val Neg Spec |
|---|---:|---:|---:|---:|---:|---:|---:|
| `rust-litecast` | 20.9 us | 22.1 us | 78.4 us | 23/27 (85.2%) | 21/27 (77.8%) | 0.849 | 3/3 (100%) |
| `rust-tuned` | 17.9 us | 19.6 us | 75.6 us | 23/27 (85.2%) | 21/27 (77.8%) | 0.849 | 3/3 (100%) |
| `rust-bitmask` | 1.6 us | 1.7 us | 72.4 us | 27/27 (100.0%) | 26/27 (96.3%) | 0.982 | 3/3 (100%) |
| `rust-bitmask-top8` | 1.6 us | 1.7 us | 36.8 us | 27/27 (100.0%) | 26/27 (96.3%) | 0.982 | 3/3 (100%) |
| `blood-v0` | 27.7 us | 27.9 us | 45.5 us | 23/27 (85.2%) | 22/27 (81.5%) | 0.872 | 3/3 (100%) |
| `blood-v1` | 28.1 us | 28.6 us | 55.1 us | 27/27 (100.0%) | 26/27 (96.3%) | 0.982 | 3/3 (100%) |
| `blood-v3` | 1.8 us | 1.6 us | 35.1 us | 27/27 (100.0%) | 26/27 (96.3%) | 0.982 | 3/3 (100%) |
| `blood-v4` | 0.27 us | 0.29 us | 3.2 us | 27/27 (100.0%) | 26/27 (96.3%) | 0.982 | 3/3 (100%) |

Between `blood-v4` and `rust-bitmask-top8`, Blood is 6.7x faster at Eval p50 (`0.33 us` vs `2.22 us`), 7.8x faster at Eval p95 (`5.88 us` vs `45.92 us`), 11.6x faster at Val p95 (`3.18 us` vs `36.78 us`), and 0.56 MiB lower in peak RSS (`2.27 MiB` vs `2.83 MiB`). Its binary is 224.2 KiB larger (`697.8 KiB` vs `473.6 KiB`), because it is the whole launcher and the Rust baseline is only the matcher. Compared to `blood-v3`, `blood-v4` is 5.0x faster at Eval p50 (`0.33 us` vs `1.65 us`), 11.1x faster at Val p95 (`3.18 us` vs `35.14 us`), and 6.7x faster at Eval p95 (`5.88 us` vs `39.66 us`). `blood-v0` and `blood-v1` have a slower p50 than `rust-tuned`.

### Building for size

Claret is built with `--opt=z`. Until v0.10.0 it was built with `--opt=s`. Both were built from the same source and compared in 5 interleaved rounds on the same Mac while other work was running (load 12 to 16). Speeds are medians, with the middle half of the rounds in brackets. File search ran the 13 queries in [eval/run_eval_v2.py](eval/run_eval_v2.py) on a live `files.bin` with 100,329 entries.

| Build | `claret` | `libclaret_ui.dylib` | Launcher p50 | Launcher p95 | File search p50 | File search p95 |
|---|---:|---:|---:|---:|---:|---:|
| `--opt=s` | 778,256 bytes | 218,000 bytes | 0.22 us (0.21-0.24) | 2.26 us (2.23-2.56) | 2.11 ms (2.04-2.71) | 4.46 ms (4.43-5.85) |
| `--opt=z` | 714,528 bytes | 218,000 bytes | 0.30 us (0.29-0.31) | 2.83 us (2.80-3.00) | 3.32 ms (3.27-3.62) | 6.94 ms (6.87-7.83) |
| `--opt=z`, five helpers inlined (current) | 714,528 bytes | 218,000 bytes | 0.30 us (0.30-0.34) | 3.14 us (3.09-3.40) | 1.92 ms (1.89-2.30) | 4.12 ms (4.02-4.78) |

`--opt=z` alone made file search about 57% slower. Marking the five small word-matching helpers `@inline(always)` undoes that. App and command search stays about 0.1 us slower at p50 and 0.9 us slower at p95.

### Live 69k file search (`>` mode), earlier build

Measured before v0.4.0 with `--opt=s`, and not remeasured. File search has since gained whole-word, month and kind matching, which costs more per query. For current figures see [Building for size](#building-for-size).

Matched A/B run on a live 69,290-entry `~/.local/state/claret/files.bin` snapshot comparing the earlier linear `u32` mask scan against the indexed `FileIndex` (`pref2` and `init2` CSR tables, 64-wide character bitsets, topological directory prefiltering, and zero-allocation path reconstruction; 50 iterations per query, 14/14 top-1 parity):

| Query | Linear scan | Indexed `FileIndex` | Speedup |
|---|---:|---:|---:|
| `> pdf` | 627 us | 2 us | 313.5x |
| `> a` | 1,144 us | 5 us | 228.8x |
| `> inv` | 303 us | 4 us | 75.8x |
| `> invoice` | 118 us | 3 us | 39.3x |
| `> readme` | 316 us | 20 us | 15.8x |
| `> 2026` | 550 us | 38 us | 14.5x |
| `> bloodcast main` | 1,091 us | 102 us | 10.7x |
| `> doc pdf` | 1,990 us | 202 us | 9.9x |
| `> downloads invoice` | 1,010 us | 272 us | 3.7x |
| `> downloads/pdf` | 400 us | 204 us | 2.0x |
| 14-query median | 475 us | 34 us | 14.0x |

The one Top-1 difference on the 40-query suite (`30/30` vs `29/30`) is `mc`, where Blood scores `MonitorControl` at `587` over `Mission Control` at `585` and Rust scores `Mission Control` at `593` over `MonitorControl` at `589`.

An earlier `blood-v2` variant packed names into a flat buffer with `fuzzy.Matcher.scan_ascii_records` and a 220 KiB byte-offset lookup table. It regressed p95, fresh-process time, and binary size on this 2.1k corpus and was reverted in favor of `blood-v3` and `blood-v4`.

### v0.4.0 cross-repo eval and competitor head-to-head

These are v0.4.0 figures, built with `--opt=s`. They have not been remeasured, because the other tools' builds and the 13k and 47k corpora are not in this repository. They do not describe the current build. Current file search takes 1.92 ms at p50 on 100,329 files, so the v0.4.0 lead on the 69k row no longer holds.

Evaluated on commit `9518bcb` (Apple M4 Max, 16 cores, macOS 27.3, load ~21) across 3 interleaved alternating rounds against release builds of `saghen/frizbee` (ARM64 NEON, 1-thread and 8-thread), `helix-editor/nucleo` (Rust), and `jhawthorn/fzy` (C):

| Corpus | Claret `v0.4.0` (1t) | `frizbee` NEON 1t | `frizbee` NEON 8t | `nucleo` (Rust) | `fzy` (C) |
|---|---:|---:|---:|---:|---:|
| 2.1k launcher (40 q) | **0.23 us** (`0.22-0.23`) | 7.19 us | 35.47 us | 19.09 us | 66.53 us |
| 13k UE4 paths (20 q) | **4.44 us** (`4.17-4.87`) | 50.01 us | 86.69 us | 223.45 us | 404.97 us |
| 47k Steam titles (20 q) | **34.69 us** (`27.15-37.34`) | 352.94 us | 137.72 us | 1,561.14 us | 1,655.95 us |
| 69k live disk (`>` `FileIndex`, 13 q) | **37.56 us** (`36.48-40.73`) | 979.44 us | 298.41 us | 3,288.88 us | 6,671.00 us |

Tail note: on `47k_steam` non-prefix / non-word-start p95 queries, 8-thread NEON `frizbee` (`170.5 us`) remains faster than single-threaded Claret (`574.7 us`).

On the 60-case v2 cross-repo quality suite ([eval/v2_cases.json](eval/v2_cases.json), [eval/run_eval_v2.py](eval/run_eval_v2.py), 20 train / 20 val / 20 test covering Vicinae diacritics and ordering, Verve macOS NFD byte preservation, fzy pairwise invariants, noise-file downranking, Damerau-1 typos, and hard negatives):

- Baseline (`5b085a3`): `14/20 (70%)` train, `12/20 (60%)` val, `11/20 (55%)` test
- `v0.4.0` (`9518bcb`): `20/20 (100%)` train, `20/20 (100%)` val, `20/20 (100%)` test (`100%` negative specificity; original `eval/run_eval.py` guardrail unchanged at `30/30` Top-1, `10/10` Neg Spec, `0.2 us` p50, `4.0 us` p95, `502.6 KiB`, `2.06 MiB` RSS)
- Cold `bc_ui_init(0)` (5-round interleaved A/B): `92.52 ms` (`84.44-113.32`) -> `79.09 ms` (`72.81-84.17`), `WritingTools` loaded `True -> False`, init `phys_footprint` `15.19 -> 14.31 MiB`, live `Claret.app` footprint `33 MB -> 26 MB`.
- An intermediate `v4` `FileIndex` expansion (`+650` LOC, `+32 KiB`) only gained `1.07x` median while regressing 6 single-term queries (`> 2026`, `> readme`) and was reverted before `v0.4.0`.

## CLI usage

```bash
./build.sh
./blood/claret --help
./blood/claret --ui
./blood/claret --live --query "gc"
./blood/claret --record "app:/Applications/Ghostty.app"
./blood/claret --corpus eval/corpus.tsv --frecency /tmp/frec.tsv --now 1798145000 --query "gh"
```

## Run tests and benchmark

```bash
./build.sh
(cd blood && blood lint)
(cd rust-baseline && cargo test && cargo build --release)
python3 eval/test_concurrency.py

python3 eval/run_eval.py --passes 5 --iters 200 --include-test \
  --arm "rust-litecast=rust-baseline/target/release/rust-baseline::--mode::litecast" \
  --arm "rust-tuned=rust-baseline/target/release/rust-baseline::--mode::tuned" \
  --arm "rust-bitmask=rust-baseline/target/release/rust-baseline::--mode::bitmask" \
  --arm "rust-bitmask-top8=rust-baseline/target/release/rust-baseline::--mode::bitmask-top8" \
  --arm "blood-v0=blood/claret::--mode::v0" \
  --arm "blood-v1=blood/claret::--mode::v1" \
  --arm "blood-v3=blood/claret::--mode::v3" \
  --arm "blood-v4=blood/claret::--mode::v4"
```
