#!/usr/bin/env python3
"""Check that no view iterates a binding to a collection by position.

The element bindings of ForEach($collection) (and of List, Table and OutlineGroup given a
binding) hold a position in the collection. A view that keeps one past its element's removal,
such as a focused text field in a device's settings pane, reads past the end of the collection
and traps the app. Use ForEach($collection.byID) instead (Services/UTMExtensions.swift), whose
bindings find their element by id.
"""
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SOURCES = ("Platform",)
VIEWS = re.compile(r"\b(ForEach|List|Table|OutlineGroup)\(\s*(\$[\w.]+)")
# string literals and comments, in the order the Swift lexer would see them
NOISE = re.compile(r'"""(?:\\.|[^\\])*?"""|"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*.*?\*/', re.S)


def blank(match):
    """Replaces everything but line breaks, so line numbers stay right."""
    return re.sub(r"[^\n]", " ", match.group(0))


def main():
    problems = []
    for source in SOURCES:
        for directory, _, files in os.walk(os.path.join(ROOT, source)):
            for name in sorted(files):
                if not name.endswith(".swift"):
                    continue
                path = os.path.join(directory, name)
                with open(path, encoding="utf-8") as fh:
                    text = NOISE.sub(blank, fh.read())
                for match in VIEWS.finditer(text):
                    view, collection = match.groups()
                    if not collection.endswith(".byID"):
                        number = text.count("\n", 0, match.start()) + 1
                        problems.append(f"{os.path.relpath(path, ROOT)}:{number}: {view}({collection}) binds by position; use {view}({collection}.byID)")
    for problem in problems:
        print(problem)
    if problems:
        return 1
    print("no view iterates a binding to a collection by position")
    return 0


if __name__ == "__main__":
    sys.exit(main())
