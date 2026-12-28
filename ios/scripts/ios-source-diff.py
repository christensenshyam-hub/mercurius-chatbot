#!/usr/bin/env python3
"""Show what the iOS (or, with --mac, the macOS) compiler sees differently
between a base and the working tree: the source-level half of "iOS is
unchanged" and "the Mac is unchanged".

For every Swift file under ios/ that differs from the base, both versions
are reduced to the text that platform's build compiles: `#if` blocks whose
condition can be decided for it are resolved (for iOS: os(macOS) false,
os(iOS) true, canImport(UIKit) true, canImport(AppKit) false; for the Mac the
other way round; targetEnvironment(macCatalyst) false for both); any other
condition (DEBUG, compiler(...), swift(...)) keeps all its branches. Comments
and blank lines are dropped and runs of whitespace outside strings collapsed.
If the two reductions are equal, the change is invisible to that platform.

Reported:
  same      the file changed, but not for this platform (e.g. only
            #if os(macOS) code, when asked about iOS);
  CHANGED   the platform compiles different text: review it (a unified diff
            follows);
  NEW       a new file with code the platform compiles: new symbols. Nothing
            it already compiles can call them unless a CHANGED file does, but
            a new overload or extension member can capture an existing call:
            review these by hand (new Mac API: give it a `night`/`Night`
            prefix);
  new/mac   a new file that iOS doesn't compile at all (new/ios: that the Mac
            doesn't);
  RESOURCE  (--mac) a file the Mac app carries that isn't Swift: its assets,
            plist, entitlements, a package's fonts, pictures or pages, the
            package manifest, project.yml. Compared byte for byte.
Exit status 1 if anything is CHANGED (NEW and RESOURCE are reported, not
failed).

--mac leaves out what the Mac app never builds: tests, and the iPhone app's
own and its widgets' folders (all but the assets and the privacy manifest it
shares).

It compares text, not meaning: a CHANGED file can still draw the same Mac (a
new `if` that is false there). That takes the token tests and the pictures.

Usage, from anywhere in the repo:
  ios/scripts/ios-source-diff.py [--mac] [base] [--head DIR] [--quiet]
`base` is a git ref (default feat/mac-app-2026-10) or the folder of another
checkout; --head is the checkout to look at (default: this one); --quiet
leaves out the files that are the same.
"""
import argparse
import difflib
import os
import re
import subprocess
import sys

IOS = {
    "os(macOS)": False, "os(iOS)": True, "os(visionOS)": False, "os(tvOS)": False, "os(watchOS)": False,
    "canImport(UIKit)": True, "canImport(AppKit)": False,
    "targetEnvironment(macCatalyst)": False,
}
MAC = {
    **IOS, "os(macOS)": True, "os(OSX)": True, "os(iOS)": False,
    "canImport(UIKit)": False, "canImport(AppKit)": True,
    "targetEnvironment(simulator)": False,
}


def decide(cond, known=IOS):
    """True/False for the platform, or None when it depends on something else
    (three-valued: `DEBUG && os(macOS)` is False for iOS whatever DEBUG is)."""
    tokens = re.findall(r"&&|\|\||!|\(|\)|[A-Za-z_][A-Za-z0-9_]*(?:\([^()]*\))?", cond)
    pos = 0

    def peek():
        return tokens[pos] if pos < len(tokens) else None

    def take():
        nonlocal pos
        pos += 1
        return tokens[pos - 1]

    def primary():
        t = take()
        if t == "!":
            v = primary()
            return None if v is None else not v
        if t == "(":
            v = disjunction()
            take()  # ")"
            return v
        return known.get(t.replace(" ", ""))  # unknown atom (DEBUG, compiler(>=6.2), …) -> None

    def conjunction():
        v = primary()
        while peek() == "&&":
            take()
            w = primary()
            v = False if (v is False or w is False) else (None if (v is None or w is None) else True)
        return v

    def disjunction():
        v = conjunction()
        while peek() == "||":
            take()
            w = conjunction()
            v = True if (v is True or w is True) else (None if (v is None or w is None) else False)
        return v

    try:
        return disjunction()
    except IndexError:
        return None


def code_lines(text):
    """The code without its comments, one entry a line, spaces collapsed.
    Strings are kept as written (a "//" or a "#if" in one is text); one that
    runs over several lines stays in a single entry."""
    out = []
    n = len(text)

    def string(i):
        """Copy the string literal at i; the index after it."""
        hashes = 0
        while text[i + hashes] == "#":
            hashes += 1
        quote = '"""' if text.startswith('"""', i + hashes) else '"'
        end, escape = quote + "#" * hashes, "\\" + "#" * hashes
        out.append("#" * hashes + quote)
        i += hashes + len(quote)
        while i < n:
            if text.startswith(end, i):
                out.append(end)
                return i + len(end)
            if text.startswith(escape + "(", i):
                out.append(escape + "(")
                i = code(i + len(escape) + 1, inside=True)
            elif text.startswith(escape, i) and i + len(escape) < n:
                out.append(text[i:i + len(escape) + 1].replace("\n", "\\n"))
                i += len(escape) + 1
            elif text[i] == "\n":
                if quote == '"':  # not a string after all (a regex's quote)
                    return i
                out.append("\\n")
                i += 1
            else:
                out.append(text[i])
                i += 1
        return i

    def code(i, inside=False):
        """Copy code from i, to the ")" that ends an interpolation if inside."""
        depth = 0
        while i < n:
            c = text[i]
            if text.startswith("//", i):
                while i < n and text[i] != "\n":
                    i += 1
            elif text.startswith("/*", i):
                level, i = 1, i + 2
                while i < n and level:
                    if text.startswith("/*", i):
                        level, i = level + 1, i + 2
                    elif text.startswith("*/", i):
                        level, i = level - 1, i + 2
                    else:
                        i += 1
                out.append(" ")
            elif c == '"' or (c == "#" and re.match(r'#+"', text[i:i + 8])):
                i = string(i)
            elif c in " \t\r":
                if out and out[-1] not in (" ", "\n"):
                    out.append(" ")
                i += 1
            elif inside and c == ")" and depth == 0:
                out.append(c)
                return i + 1
            else:
                depth += (c == "(") - (c == ")")
                out.append(c)
                i += 1
        return i

    code(0)
    return [line.strip() for line in "".join(out).split("\n") if line.strip()]


def view(text, known=IOS):
    out = []
    # Each frame: this branch is compiled; a branch that surely is came
    # before; a condition here couldn't be decided (its directives are kept).
    stack = []

    def active():
        return all(f["active"] for f in stack)

    def outside():
        return all(f["active"] for f in stack[:-1])

    for line in code_lines(text):
        m = re.match(r"#\s*(if|elseif|else|endif)\b\s*(.*)$", line)
        if not m:
            if active():
                out.append(line)
            continue
        word, cond = m.groups()
        if word == "if":
            value = decide(cond, known)
            if value is None and active():
                out.append(line)
            stack.append({"active": value is not False, "taken": value is True, "unknown": value is None})
            continue
        frame = stack[-1]
        if word == "endif":
            if frame["unknown"] and outside():
                out.append(line)
            stack.pop()
            continue
        value = decide(cond, known) if word == "elseif" else True
        if frame["taken"]:
            value = False
        frame["unknown"] = frame["unknown"] or value is None
        frame["active"] = value is not False
        frame["taken"] = frame["taken"] or value is True
        if frame["active"] and frame["unknown"] and outside():
            out.append(line)
    return out


def ios_view(text):
    return view(text, IOS)


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, check=True).stdout.decode("utf-8", "replace")


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except (FileNotFoundError, IsADirectoryError):
        return None


BUILT = {".build", ".swiftpm", "build", "DerivedData", "node_modules", "xcuserdata"}


def files_in(root):
    found = set()
    for folder, folders, names in os.walk(f"{root}/ios"):
        folders[:] = [d for d in folders if d not in BUILT and not d.endswith(".xcodeproj")]
        found.update(os.path.relpath(f"{folder}/{name}", root) for name in names if name != ".DS_Store")
    return found


def differing(base, root):
    """(path, the base's bytes or None, the head's or None) for each file
    under ios/ that isn't the same in both."""
    if os.path.isdir(f"{base}/ios"):
        for path in sorted(files_in(base) | files_in(root)):
            old, new = read(f"{base}/{path}"), read(f"{root}/{path}")
            if old != new:
                yield path, old, new
        return
    tracked = git("-C", root, "diff", "--name-only", "--no-renames", "-z", base, "--", "ios").split("\0")
    untracked = git("-C", root, "ls-files", "--others", "--exclude-standard", "-z", "--", "ios").split("\0")
    for path in sorted({p for p in tracked + untracked if p}):
        shown = subprocess.run(["git", "-C", root, "show", f"{base}:{path}"], capture_output=True)
        yield path, shown.stdout if shown.returncode == 0 else None, read(f"{root}/{path}")


def mac_kind(path):
    """"swift" or "resource" for what the Mac app is built from, else None."""
    if path in ("ios/project.yml", "ios/Packages/Package.swift"):
        return "resource"
    if not (path.startswith(("ios/MercuriusMac/", "ios/Mercurius/Resources/Assets.xcassets/"))
            or path == "ios/Mercurius/Resources/PrivacyInfo.xcprivacy"
            or re.match(r"ios/Packages/[^/]+/Sources/", path)):
        return None
    return "swift" if path.endswith(".swift") else "resource"


def main():
    parser = argparse.ArgumentParser(description="What one platform compiles differently between two trees.")
    parser.add_argument("base", nargs="?", default="feat/mac-app-2026-10", help="a git ref, or another checkout's folder")
    parser.add_argument("--mac", action="store_true", help="what the Mac app compiles, instead of iOS")
    parser.add_argument("--head", help="the checkout to look at (default: this one)")
    parser.add_argument("--quiet", action="store_true", help="leave out the files that are the same")
    args = parser.parse_args()
    root = os.path.abspath(os.path.expanduser(args.head)) if args.head else git("rev-parse", "--show-toplevel").strip()
    base = os.path.expanduser(args.base)
    known, name, other = (MAC, "Mac", "ios") if args.mac else (IOS, "iOS", "mac")
    bad = new_files = resources = 0

    for path, old, new in differing(base, root):
        if args.mac:
            kind = mac_kind(path)
            if kind == "resource":
                resources += 1
                print(f"RESOURCE {path} ({'new' if old is None else 'deleted' if new is None else 'changed'})")
            if kind != "swift":
                continue
        elif not path.endswith(".swift"):
            continue
        elif path.startswith("ios/MercuriusMac/"):
            print(f"mac-app  {path}")  # the Mac target's own sources: never in an iOS build
            continue
        new_view = view((new or b"").decode("utf-8", "replace"), known)
        if old is None:
            new_files += bool(new_view)
            if new_view or not args.quiet:
                print(f"{'NEW     ' if new_view else f'new/{other} '} {path}")
            continue
        old_view = view(old.decode("utf-8", "replace"), known)
        if old_view == new_view:
            if not args.quiet:
                print(f"same     {path}")
        else:
            bad += 1
            print(f"CHANGED  {path}{' (deleted)' if new is None else ''}")
            for d in difflib.unified_diff(old_view, new_view, f"base ({name})", f"head ({name})", lineterm="", n=1):
                print("    " + d)
    extra = f", {new_files} new, {resources} resource(s)" if args.mac else ""
    print(f"ios-source-diff against {args.base}: {bad} file(s) with {name}-visible changes{extra}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
