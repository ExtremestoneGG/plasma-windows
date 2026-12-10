# SPDX-License-Identifier: GPL-2.0-only
"""Work around missing captured MSVC output in the dedicated Meson 1.9.0."""
import ast
import importlib.metadata
import importlib.util
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(sys.argv[1]).resolve()
if Path(sys.executable).resolve().parent != root / "bin":
    raise SystemExit("Run this repair using the dedicated Craft Python.")
version = importlib.metadata.version("meson")
if version != "1.9.0":
    raise SystemExit(f"Unexpected Meson version {version}; refusing to patch it.")
spec = importlib.util.find_spec("mesonbuild.utils.universal")
if not spec or not spec.origin:
    raise SystemExit("Meson capture implementation not found.")
path = Path(spec.origin).resolve()
if not path.is_relative_to(root):
    raise SystemExit("Refusing to modify Meson outside CraftRoot.")
marker = "# PLASMA_WINDOWS_FILE_CAPTURE_V12"
original = path.read_text(encoding="utf-8")
needle = """    try:
        if not sys.stdout.encoding or encoding.upper() != 'UTF-8':
            p, o, e = Popen_safe_legacy(args, write=write, stdin=stdin, stdout=stdout, stderr=stderr, **kwargs)
"""
replacement = """    try:
        # PLASMA_WINDOWS_FILE_CAPTURE_V12
        # On Windows, avoid the pipe reader threads for fully captured calls.
        # This also avoids decoding failures inside subprocess reader threads.
        if os.name == 'nt' and stdout == subprocess.PIPE and stderr == subprocess.PIPE:
            import tempfile
            with tempfile.TemporaryFile() as captured_out, tempfile.TemporaryFile() as captured_err:
                p = subprocess.Popen(args, stdin=stdin, stdout=captured_out,
                                     stderr=captured_err, close_fds=True, **kwargs)
                p.communicate(write.encode('utf-8') if write is not None else None)
                captured_out.seek(0)
                captured_err.seek(0)
                o = captured_out.read().decode(encoding, errors='replace').replace('\\r\\n', '\\n')
                e = captured_err.read().decode(encoding, errors='replace').replace('\\r\\n', '\\n')
        elif not sys.stdout.encoding or encoding.upper() != 'UTF-8':
            p, o, e = Popen_safe_legacy(args, write=write, stdin=stdin, stdout=stdout, stderr=stderr, **kwargs)
"""
if marker not in original:
    if original.count(needle) != 1:
        raise SystemExit(f"Meson capture source differs from upstream 1.9.0: {path}")
    result = original.replace(needle, replacement, 1)
    ast.parse(result, filename=str(path))
    backup = root / "plasma-core-recovery" / "meson-1.9.0-universal.py.original"
    backup.parent.mkdir(parents=True, exist_ok=True)
    if not backup.exists():
        shutil.copy2(path, backup)
    temporary = path.with_suffix(".plasma-tmp")
    temporary.write_text(result, encoding="utf-8", newline="\n")
    os.replace(temporary, path)
    # Remove only this module's cached bytecode, not any build artifacts.
    cached = Path(importlib.util.cache_from_source(str(path)))
    cached.unlink(missing_ok=True)
    print(f"Applied Meson capture workaround; original preserved: {backup}", flush=True)
else:
    print("Meson capture workaround already present.", flush=True)

if "--verify" in sys.argv[2:]:
    from mesonbuild.utils.universal import Popen_safe
    cl = shutil.which("cl")
    if not cl:
        raise SystemExit("MSVC cl.exe is unavailable in the Craft environment.")
    proc, out, err = Popen_safe([cl, "/?"])
    banner = (out or "") + "\n" + (err or "")
    print("MSVC:", cl, "exit:", proc.returncode, flush=True)
    print("\n".join(banner.splitlines()[:5]), flush=True)
    if "Microsoft" not in banner or "19." not in banner:
        raise SystemExit("MSVC banner capture failed; no Qt build started.")
    # A small independent Meson project checks compiler and linker detection.
    with tempfile.TemporaryDirectory(prefix="plasma-meson-check-", dir=root / "build") as tmp:
        source = Path(tmp)
        (source / "meson.build").write_text("project('plasma_meson_check', 'c')\nexecutable('probe', 'probe.c')\n", encoding="utf-8")
        (source / "probe.c").write_text("int main(void) { return 0; }\n", encoding="utf-8")
        meson = root / "bin" / "Scripts" / "meson.exe"
        subprocess.run([str(meson), "setup", str(source / "out"), str(source)], check=True)
        subprocess.run([str(meson), "compile", "-C", str(source / "out")], check=True)
    print("Meson MSVC compile/link preflight passed.", flush=True)
