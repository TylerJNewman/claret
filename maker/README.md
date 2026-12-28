# Make a cartridge by asking

An experiment. Say what you want, and Claude writes a [drop-in cartridge](../docs/cartridges.md) for Claret. You see what it does before it is added.

```bash
python3 maker/make.py "turn a hex color like #ff6600 into rgb and hsl, and back"
```

It needs a Mac, Python 3.9 or newer, and `claude` signed in from a terminal. A request took 3 to 7 minutes, or a few seconds if it can't be done. Your request is sent to Claude. Nothing else is.

1. **Plan.** Claude writes 8 examples and the searches that must stay quiet, or says why it can't be done.
2. **Write.** Claude writes one Python file. It has no tools, so it can't touch your Mac, and it sees only 4 of the examples.
3. **Test.** `check.py` runs the program inside its limits, with all 8 examples, hundreds of ordinary searches and odd input. Claude gets 3 tries.
4. **Ask.** You see what each example gave. Only typing `yes` adds it, switched off. Claret warns once more before it first runs.

## The limits

`run` and `limits.sb` come from this folder, never from Claude. macOS then blocks the program from the internet, from reading or changing your files, and from starting other programs. If the limits can't be set, it doesn't start. `check.py` tries to break them every time.

- It still sees what you type in Claret while it is on.
- A row can open an `https://` link when you press `Return`, and the link can hold what you typed.
- Claret's own warning says that a drop-in can use your files and the internet. That is true of drop-ins in general, not of these.
- The limits use `sandbox-exec`, which Apple marks as deprecated.

[`drop-ins/city-time`](../drop-ins/city-time) and [`drop-ins/color-converter`](../drop-ins/color-converter) were made this way, each on the first try, and are unedited.

## Test it

```bash
python3 maker/tests/test_maker.py
python3 maker/check.py drop-ins/city-time
```

The first uses a stand-in for Claude. After `bash build.sh`, `maker/tests/in_claret.py drop-ins/city-time` tries one in a test copy of Claret.
