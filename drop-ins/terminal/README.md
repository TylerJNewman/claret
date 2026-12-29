# Terminal for Claret

Type a command in Claret and run it there, or open it in Rex, Ghostty or Terminal. This is a drop-in: Claret does not include it, and it runs as its own program.

## Add it

You need Claret with support for `ask` rows, and Apple's command line tools (`xcode-select --install`). From this repository:

```bash
bash drop-ins/terminal/build.sh ~/.config/claret/cartridges/terminal
```

Open Claret, type `cartridges`, and turn on Terminal. Claret warns you first, because a drop-in can do anything a program you start can do. Read [`src`](src) before you turn it on.

After you build it again with changes, Claret switches it off and warns you again, and macOS asks again about the apps it may control.

To remove it, turn it off and delete `~/.config/claret/cartridges/terminal`.

## Use it

Type a command, such as `ls ~/Desktop`. The first word has to be exactly a command on your `PATH`: it is never corrected. When the words could be ordinary ones, like `make dinner`, your apps and files stay above it. Start with `$ ` to put the command first and see everywhere it can run.

- **One `Return` is enough** for commands known to only read, with options known to only read: `ls`, `pwd`, `whoami`, `echo`, `date`, `cat`, `head`, `tail`, `wc`, `du`, `df`, `which`, `file`, `ps`, `uptime`, `uname`, `id`, `sort`, `grep`, and reading parts of `git`, `docker`, `kubectl`, `npm`, `brew` and `gh`. Six sign-in commands also open on one `Return`, always in your terminal app: `aws sso login`, `gh auth login`, `gcloud auth login`, `az login`, `npm login` and `vercel login`. With anything added, they ask first.
- **Everything else asks first**, and shows the exact command. That includes quotes, wildcards, variables, pipes, `;`, `&&` and `>`.
- **`Cmd+Return`** opens it in Rex or Ghostty, or in Terminal if you have neither. Commands that need a real terminal, such as `vim` or `ssh`, always open there.
- **From the output to a real terminal**: `Cmd+Return` on the output opens the same command in that app, where you can type and carry on. This runs it again. If it is still running, it is stopped here first. A command that asked first has to end or be closed with `Esc`, and then asks again. This needs a Claret newer than 0.15.
- **Another computer**: while Rex is open, the hosts you saved in it are listed after `$ `, once macOS lets this drop-in control Rex. It asks the first time you open a command in Rex. A host is used only when you pick it.
- **Not offered**: text with hidden characters or right-to-left letters, because it could read differently from what runs, and lines of more than 500 bytes.

## How it runs

- In your shell, in your home folder, with your `PATH` and without your aliases. The command gets no input.
- `Esc`, clicking away, turning this off, or quitting Claret stops it and what it started, even if Claret or this program crashes. A program that moves itself to a session of its own, as some background services do, can keep running.
- When a command ends, what it left in the background is stopped too, and the page says so. A background job that still writes to the page keeps the command going until it ends.
- In Rex, Ghostty or Terminal, a shell is there when the command ends, also after `Ctrl+C`.
- It stops after 5 minutes. Only the last 64 KB of output is shown. `Return` copies it once the command has ended.
- To learn your `PATH`, it starts your shell once in the background, which runs its startup files. If that fails or takes more than 5 seconds, it uses the usual folders and tries again later. After changing your `PATH`, turn this off and on.

## What stays private

It keeps nothing you type, writes no files and no log, and does not use the internet itself. While a command runs, other programs on your Mac can see its full text, so do not type a password in it. A terminal app may keep a command in its own history, or your shell's.

## Work on it

```bash
bash drop-ins/terminal/tests/check.sh
```

This opens no window and no app. `tests/after.py`, which it runs, checks in a hidden terminal that Rex's line leaves a shell. `tests/on_screen.py` checks it inside a test copy of Claret, which does open windows, with a stand-in for the terminal apps.

| File | What it holds |
| --- | --- |
| `src/rules.m` | Which commands may run, which ask, and the rows |
| `src/names.m` | Which commands there are |
| `src/run.m` | Running and stopping |
| `src/apps.m` | Rex, Ghostty and Terminal |
| `src/main.m` | Talking to Claret |
