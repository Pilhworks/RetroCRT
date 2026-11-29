"""Syntax-check WoW Lua files with a real Lua 5.1 parser (lupa.lua51).

Usage:  <venv python> luasyntax.py file1.lua [file2.lua ...]
Exit code 1 if any file fails to compile.
"""
import sys
from lupa import lua51

rt = lua51.LuaRuntime(unpack_returned_tuples=True)
check = rt.eval("function(src, name) local f, err = loadstring(src, name) if f then return true, nil end return false, err end")

bad = 0
for path in sys.argv[1:]:
    with open(path, "r", encoding="utf-8") as fh:
        src = fh.read()
    ok, err = check(src, "@" + path)
    if ok:
        print(f"OK    {path}")
    else:
        bad += 1
        print(f"FAIL  {path}: {err}")
sys.exit(1 if bad else 0)
