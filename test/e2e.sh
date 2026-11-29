#!/bin/sh
# runs tri over test/fixtures and compares with test/expected
# usage: e2e.sh TRI [--update]
set -eu
tri=$(realpath "$1")
update=${2:-}
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# nothing from the person running it: no delta config, fixed width, no colour hints
export HOME="$work/home" XDG_CONFIG_HOME="$work/home/.config" COLUMNS=100
unset NO_COLOR CLICOLOR_FORCE TRI_THEME COLORFGBG 2>/dev/null || true
mkdir -p "$HOME"

fails=0
out="$work/out"
mkdir -p "$out"

run() { # name, command...
    name=$1
    shift
    "$tri" "$@" > "$out/$name.txt" 2>&1 < /dev/null || echo "exit $?" >> "$out/$name.txt"
}

# a tree as text: every file, text as is, binaries as a hash
dump() { # name, dir
    (cd "$2" && find . -type f | LC_ALL=C sort | while read -r f; do
        printf '== %s\n' "$f"
        if grep -qI . "$f" 2>/dev/null || [ ! -s "$f" ]; then cat "$f"; else sha256sum < "$f" | cut -c1-16; fi
    done) > "$out/$1.txt"
}

for case in three two; do
    cp -r "$here/fixtures/$case" "$work/$case"
    cd "$work/$case"
    b=""
    [ -d base ] && b="-b base"
    run "$case-plan" compare --color=never $b ours theirs
    run "$case-plan-color" compare --color=always --theme light $b ours theirs
    run "$case-plan-all" compare --all-values --color=always --theme dark $b ours theirs
    run "$case-plan-summary" compare --summarize-min 3 --color=never $b ours theirs
    for p in ours theirs base; do
        rm -rf merged
        run "$case-apply-$p" merge --prefer "$p" --color=never -o merged $b ours theirs
        dump "$case-tree-$p" merged
    done
    rm -rf merged
    run "$case-apply-undecided" merge --color=never -o merged $b ours theirs
    dump "$case-tree-undecided" merged
    cd "$work"
done

cd "$work/three"
run diff-plain diff --color=never -b base -f notes.txt ours theirs
run diff-color diff --color=always --theme light -b base -f config/m.cfg ours theirs
run diff-y diff -y -W 80 --color=never -b base -f changed.txt ours theirs

if [ "$update" = --update ]; then
    rm -rf "$here/expected"
    cp -r "$out" "$here/expected"
    echo "expected/ updated"
    exit 0
fi
for f in "$out"/*.txt; do
    n=$(basename "$f")
    if ! diff -u "$here/expected/$n" "$f" > "$work/d" 2>&1; then
        echo "FAIL $n"
        head -40 "$work/d"
        fails=$((fails + 1))
    fi
done
[ "$fails" -eq 0 ] && echo "e2e: all $(ls "$out" | wc -l) outputs match"
exit "$fails"
