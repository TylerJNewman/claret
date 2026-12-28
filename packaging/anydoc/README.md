# anydoc for Homebrew

[anydoc](https://github.com/bangedorrunt/bloody-anydoc) is written by bangedorrunt. This folder packages it so that Claret users can install it with one command. The author did not make or check the package.

## Updating it

1. Read what changed in the source, and check that `LICENSE` and the packages in `package.lock` still allow this. Add anything new to `THIRD-PARTY.md`.
2. Run `packaging/anydoc/build.sh <commit> <blood version>`. It needs that Blood in `~/.blood/toolchains`. It prints the file it made and its checksum. `BUILD.txt` inside the file lists the packages that were really used, because the script moves them to the ones that match that Blood. Check those too.
3. Publish the file, keeping Claret's own release as the latest one. The version is anydoc's own plus the date of the commit. If that version is already out, add `-r1` to the release name and `revision 1` under `sha256` in the formula, then count up:
   `gh release create anydoc-<version> <file> --latest=false --title "anydoc <version>, packaged for Claret"`
4. Put the new version, address and checksum in `Formula/anydoc.rb`, and merge it once CI has installed and tested it.

People then get it with `brew upgrade anydoc`.
