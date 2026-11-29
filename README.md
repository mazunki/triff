# triff

three-way review and merge of files and directory trees. the command is `tri`.

mainly made to update running minecraft modpack servers. i got tired of applying the same config changes on top of every single version update

```sh
tri compare [-b BASE] OURS THEIRS      # how they differ, what a merge would do
tri merge   [-b BASE] OURS THEIRS      # back up what it touches, then write into OURS
tri merge -o OUT [-b BASE] OURS THEIRS # write the result to OUT instead, OURS untouched
tri diff    [-b BASE] [-f PATH] OURS THEIRS

triff [-b BASE] OURS THEIRS            # side by side, like sdiff
triff -o OUT [-b BASE] OURS THEIRS     # merge into OUT, asking about every change
```

flags go before the paths. `triff` is a link to `tri` (which acts on the name it's called by), shaped like sdiff: `merge_command="triff -o %merged %orig %new"` in etc-update.conf. with `-Daliases`, `compare` and `merge` are linked too, as `tri compare` and `tri merge` on their own (the nix package has them; off by default, they clash with imagemagick and rcs). without `-b` there is no base, so wherever both have something, ours wins.

`BASE` refers to the previous version, and `THEIRS` to the new version. `OURS` refers to the running server (which branched from `BASE`). we assume that any changes on `OURS` were intentional, and will thus be kept... unless `THEIRS` changed to something else entirely.

if there were no changes in `OURS` from `BASE`, then `THEIRS` is kept instead. there is some language-specific support: `.json`, `.properties` and `.cfg`/`.conf` for forge config files. i'll extend this with new formats as i need them (or per request)

## install

```sh
nix run github:mazunki/triff -- compare …    # try it
nix profile install github:mazunki/triff     # tri, triff, compare and merge on your PATH
```

or with zig 0.17: `zig build -Doptimize=ReleaseFast [-Daliases]`, binaries end up in `zig-out/bin`

## looks

themes are based on [delta](https://github.com/dandavison/delta), and tries to mimic the layout found in the `[delta]` section of your git config. `$XDG_CONFIG_HOME/tri/config` allows the same syntax for override, plus `[tri] style = unified` for plain diffs.

check `tri config --default` to see all supported keys

## layout

- `src/lib/`: the merging itself, usable without a terminal
- `src/term/`: drawing it in a terminal
- `src/commands/`, `src/cli/`: the `tri` command

`zig build test` runs the unit tests, `zig build e2e` the whole tool over `test/`.

eventually we'll get gui support. am lazy.

## ai
claude wrote the tests lol

## license
AGPL-3.0, see `LICENSE`. if you want to use it on other terms (say, in something closed or commercial), ask me for a separate license
