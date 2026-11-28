"""writes test/fixtures; rerun after changing a case"""
import pathlib, shutil

root = pathlib.Path(__file__).parent / "fixtures"
shutil.rmtree(root, ignore_errors=True)

def put(case, side, rel, data):
    p = root / case / side / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_bytes(data if isinstance(data, bytes) else data.encode())

# three-way: every kind of action
c = "three"
for side, d in {
    "base":   {"m": "1", "b": "1", "c": "1", "list": "x"},
    "ours":   {"m": "5", "b": "1", "c": "7", "list": "x\n        y", "new": "3"},
    "theirs": {"m": "1", "b": "2", "c": "9", "list": "x", "d": "4"},
}.items():
    body = "".join(f"    I:{k}={v}\n" for k, v in d.items() if k != "list")
    put(c, side, "config/m.cfg", ("# changed comment\n" if side == "theirs" else "") +
        "general {\n" + body + "    S:l <\n        " + d["list"] + "\n     >\n}\n")
put(c, "base", "config/old/thing.cfg", "a {\n    I:x=1\n    I:y=1\n    I:z=1\n}\n")
put(c, "ours", "config/old/thing.cfg", "a {\n    I:x=1\n    I:y=8\n    I:z=1\n}\n")
put(c, "theirs", "config/new/thing.cfg", "a {\n    I:x=1\n    I:y=1\n    I:z=1\n    I:w=0\n}\n")
put(c, "base", "config/kept.cfg", "k {\n    I:radius=16\n}\n")
put(c, "ours", "config/kept.cfg", "k {\n    I:radius=64\n}\n")
put(c, "theirs", "config/kept.cfg", "k {\n    I:radius=16\n}\n")
put(c, "base", "server.properties", "motd=stock\nport=1\nlevel=a\n")
put(c, "ours", "server.properties", "motd=mine\nport=1\nlevel=a\nrcon=pw\n")
put(c, "theirs", "server.properties", "motd=new\nport=1\nlevel=b\n")
put(c, "base", "settings.json", '{\n  "a": 1,\n  "nested": { "x": true, "list": [1, 2] }\n}\n')
put(c, "ours", "settings.json", '{"a": 5, "nested": {"x": true, "list": [1, 2, 3]}, "mine": "yes"}\n')
put(c, "theirs", "settings.json", '{\n  "a": 1,\n  "nested": { "x": false, "list": [1, 2] },\n  "b": 2\n}\n')
put(c, "base", "notes.txt", "one\ntwo\nthree\n")
put(c, "ours", "notes.txt", "one\nTWO\nthree\n")
put(c, "theirs", "notes.txt", "one\ntwo\nthree\nfour\n")
put(c, "base", "clash.txt", "a\nb\nc\n")
put(c, "ours", "clash.txt", "a\nB\nc\n")
put(c, "theirs", "clash.txt", "a\nX\nc\n")
put(c, "base", "blob.bin", b"\x00base")
put(c, "ours", "blob.bin", b"\x00ours")
put(c, "theirs", "blob.bin", b"\x00theirs")
put(c, "base", "gone.txt", "x\n")
put(c, "ours", "gone.txt", "x changed\n")
put(c, "base", "dropped.txt", "y\n")
put(c, "theirs", "dropped.txt", "y changed\n")
put(c, "base", "stale.txt", "z\n")
put(c, "ours", "stale.txt", "z\n")
put(c, "base", "moved/here.txt", "same bytes\n")
put(c, "ours", "moved/here.txt", "same bytes\n")
put(c, "theirs", "moved/there.txt", "same bytes\n")
put(c, "base", "changed.txt", "1\n2\n3\n")
put(c, "ours", "changed.txt", "1\n2\n3\n")
put(c, "theirs", "changed.txt", "1\n2b\n3\n4\n")
put(c, "theirs", "fresh.txt", "new\nfile\n")
# mods: versions, disabled, removed, custom
put(c, "base", "mods/foo-1.0.jar", b"\x00foo1")
put(c, "ours", "mods/foo-1.0.jar.disabled", b"\x00foo1")
put(c, "theirs", "mods/foo-2.0.jar", b"\x00foo2")
put(c, "base", "mods/bar-1.0.jar", b"\x00bar1")
put(c, "theirs", "mods/bar-2.0.jar", b"\x00bar2")
put(c, "ours", "mods/baz-9.jar", b"\x00baz9")
put(c, "theirs", "mods/baz-1.0.jar", b"\x00baz1")
put(c, "base", "mods/qux-1.0.jar", b"\x00qux1")
put(c, "ours", "mods/qux-1.0.jar", b"\x00qux1")
put(c, "theirs", "mods/qux-1.1.jar", b"\x00qux11")
# a deep directory big enough to collapse with --summarize-min 3
for i in range(4):
    put(c, "theirs", f"deep/a/b/c/q{i}.txt", f"quest {i}\n")

# two-way: no base
c = "two"
put(c, "ours", "mods/foo-1.0.jar", b"\x00foo1")
put(c, "theirs", "mods/foo-2.0.jar", b"\x00foo2")
put(c, "ours", "mods/Ztones-2.3.3-custom.jar", b"\x00mine")
put(c, "theirs", "mods/Ztones-1.7.10-2.2.2.jar", b"\x00pack")
put(c, "ours", "mods/chisel-1.2.0.jar.disabled", b"\x00ch")
put(c, "theirs", "mods/chisel-1.2.0.jar", b"\x00ch")
put(c, "ours", "mods/off-1.0.jar.disabled", b"\x00off1")
put(c, "theirs", "mods/off-2.0.jar", b"\x00off2")
put(c, "ours", "server.cfg", "s {\n    B:back=true\n    S:motd=mine\n}\n")
put(c, "theirs", "server.cfg", "s {\n    B:back=false\n    S:motd=mine\n    I:new=1\n}\n")
put(c, "ours", "same.txt", "same\n")
put(c, "theirs", "same.txt", "same\n")
put(c, "theirs", "fresh.txt", "hello\n")
