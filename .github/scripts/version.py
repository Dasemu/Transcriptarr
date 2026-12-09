#!/usr/bin/env python3
"""Read, set and bump the project version (X.Y.Z) in every file listed in .github/version-files.

Usage:
  version.py get                 print the current version (from the first listed file)
  version.py set X.Y.Z           write X.Y.Z to every listed file and its lockfile
  version.py bump patch|minor    bump and print the new version

Supported files (by name): Cargo.toml, package.json, pyproject.toml, build.gradle(.kts),
gradle.properties, pom.xml, tauri.conf.json, VERSION. Lockfiles next to them (Cargo.lock,
package-lock.json, uv.lock) are kept in sync so `--locked` installs keep working.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LIST = ROOT / ".github" / "version-files"
SEMVER = re.compile(r"^(\d+)\.(\d+)\.(\d+)$")


def files():
    paths = [l.strip() for l in LIST.read_text().splitlines() if l.strip() and not l.startswith("#")]
    if not paths:
        sys.exit("version-files is empty")
    return [ROOT / p for p in paths]


def _section_sub(text, sections, new):
    """Replace `version = "..."` inside the first matching TOML section."""
    for sec in sections:
        m = re.search(rf"^\[{re.escape(sec)}\]\s*$", text, re.M)
        if not m:
            continue
        end = re.search(r"^\[", text[m.end():], re.M)
        stop = m.end() + end.start() if end else len(text)
        body = text[m.end():stop]
        vm = re.search(r'^(version\s*=\s*")([^"]*)(")', body, re.M)
        if vm:
            if new is None:
                return vm.group(2)
            body = body[:vm.start(2)] + new + body[vm.end(2):]
            return text[:m.end()] + body + text[stop:]
    return None


def _toml_name(text, sections):
    for sec in sections:
        m = re.search(rf"^\[{re.escape(sec)}\]\s*$", text, re.M)
        if m:
            end = re.search(r"^\[", text[m.end():], re.M)
            body = text[m.end(): m.end() + end.start() if end else len(text)]
            nm = re.search(r'^name\s*=\s*"([^"]*)"', body, re.M)
            if nm:
                return nm.group(1)
    return None


def handle(path, new=None):
    """Return the version in `path`, or write `new` to it when given."""
    name, text = path.name, path.read_text()
    if name == "Cargo.toml":
        r = _section_sub(text, ["workspace.package", "package"], new)
    elif name == "pyproject.toml":
        r = _section_sub(text, ["project", "tool.poetry"], new)
    elif name in ("package.json", "tauri.conf.json"):
        m = re.search(r'("version"\s*:\s*")([^"]*)(")', text)
        r = m and (m.group(2) if new is None else text[:m.start(2)] + new + text[m.end(2):])
    elif name.startswith("build.gradle"):
        m = re.search(r'^(\s*(?:versionName|version)\s*=?\s*["\'])([^"\']*)(["\'])', text, re.M)
        r = m and (m.group(2) if new is None else text[:m.start(2)] + new + text[m.end(2):])
    elif name == "gradle.properties":
        m = re.search(r"^(version\s*=\s*)(\S+)", text, re.M)
        r = m and (m.group(2) if new is None else text[:m.start(2)] + new + text[m.end(2):])
    elif name == "pom.xml":
        # The project version is the first <version> that is not inside <parent>.
        stripped = re.sub(r"<parent>.*?</parent>", lambda x: " " * len(x.group(0)), text, flags=re.S)
        m = re.search(r"<version>([^<]*)</version>", stripped)
        r = m and (m.group(1) if new is None else text[:m.start(1)] + new + text[m.end(1):])
    elif name == "VERSION":
        r = text.strip() if new is None else new + "\n"
    else:
        sys.exit(f"unsupported version file: {path}")
    if r is None:
        sys.exit(f"no version found in {path}")
    if new is not None:
        path.write_text(r)
        sync_lock(path, text, new)
    return r


def sync_lock(path, old_text, new):
    d = path.parent
    if path.name == "Cargo.toml":
        lock = _find_up(d, "Cargo.lock")
        if lock:
            names = _cargo_members(d)
            t = lock.read_text()
            for n in names:
                t = re.sub(rf'(\[\[package\]\]\nname = "{re.escape(n)}"\nversion = ")[^"]*(")', rf"\g<1>{new}\g<2>", t)
            lock.write_text(t)
    elif path.name == "package.json" and (d / "package-lock.json").exists():
        lock = d / "package-lock.json"
        data = json.loads(lock.read_text())
        data["version"] = new
        if "" in data.get("packages", {}):
            data["packages"][""]["version"] = new
        lock.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")
    elif path.name == "pyproject.toml" and (d / "uv.lock").exists():
        n = _toml_name(old_text, ["project", "tool.poetry"])
        if n:
            lock = d / "uv.lock"
            t = lock.read_text()
            t = re.sub(
                rf'(\[\[package\]\]\nname = "{re.escape(n)}"\nversion = ")[^"]*("\nsource = \{{ (?:editable|virtual) = )',
                rf"\g<1>{new}\g<2>",
                t,
            )
            lock.write_text(t)


def _find_up(d, name):
    for p in [d, *d.parents]:
        if (p / name).exists():
            return p / name
        if p == ROOT:
            break
    return None


def _cargo_members(d):
    """Names of crates that inherit or own the bumped version."""
    names = []
    for toml in ROOT.rglob("Cargo.toml"):
        if "target" in toml.parts:
            continue
        t = toml.read_text()
        n = _toml_name(t, ["package"])
        if n and (re.search(r"^version\.workspace\s*=\s*true", t, re.M) or toml.parent == d):
            names.append(n)
    return names


def get():
    return handle(files()[0])


def set_all(v):
    if not SEMVER.match(v):
        sys.exit(f"not X.Y.Z: {v}")
    for f in files():
        handle(f, v)


def bump(kind):
    cur = get()
    m = SEMVER.match(cur)
    x, y, z = (int(g) for g in m.groups()) if m else (1, 0, 0)
    if x < 1:  # versions always start at 1
        x, y, z = 1, 0, 0
    if kind == "minor":
        y, z = y + 1, 0
    elif kind == "patch":
        z += 1
    else:
        sys.exit(f"unknown bump kind: {kind}")
    new = f"{x}.{y}.{z}"
    set_all(new)
    return new


def key(v):
    m = SEMVER.match(v)
    return tuple(int(g) for g in m.groups()) if m else (0, 0, 0)


if __name__ == "__main__":
    cmd, *args = sys.argv[1:] or ["get"]
    if cmd == "get":
        print(get())
    elif cmd == "set":
        set_all(args[0])
        print(args[0])
    elif cmd == "bump":
        print(bump(args[0]))
    elif cmd == "max":
        print(max(args, key=key))
    else:
        sys.exit(__doc__)
