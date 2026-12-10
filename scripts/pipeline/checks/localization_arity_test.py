#!/usr/bin/env python3
"""Check that every localised string is used with the right number of values.

## WHY THIS EXISTS

`Localization.tf(key, a)` formats the string with ONE value, `tf2` with two and
`tf3` with three. A string that carries MORE placeholders than the helper
supplies is a runtime error in the screen that uses it: the Progress screen's
unlock rule had three `%d` placeholders and was formatted through `tf2`, so
every build printed

    ERROR: String formatting error: not enough arguments for format string

on every screen load, and no test noticed. This check finds that class of bug
by reading the call sites.

## THE TWO CALL SHAPES

    Localization.tf("key", [a, b])     an ARRAY of values - tf supplies one
                                        argument, the array carries two
    Localization.tf2("key", a, b)       two scalars

So a call's value count is the array's ELEMENT count when the argument is an
array, and the helper's arity otherwise.

    python scripts/pipeline/checks/localization_arity_test.py
"""

from __future__ import annotations

import os
import re
import sys
import unittest

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                    "..", "..", ".."))
LOCALIZATION = os.path.join(ROOT, "scripts", "core", "localization.gd")
SKIP = {".godot", ".git", "node_modules", "__pycache__", "builds", "doc"}

STRING_RE = re.compile(r'"([a-z0-9_]+)"\s*:\s*"((?:[^"\\]|\\.)*)"')
CALL_RE = re.compile(r"Localization\.(tf|tf2|tf3)\(\s*\"([a-z0-9_]+)\"")
HELPER_ARITY = {"tf": 1, "tf2": 2, "tf3": 3}


def split_args(text: str, start: int):
    """The top-level argument texts of the call whose key ends at `start`."""
    i = start
    while i < len(text) and text[i] in " \t\r\n":
        i += 1
    if i >= len(text) or text[i] == ")":
        return []
    if text[i] == ",":
        # The comma that separates the KEY from the first argument is not an
        # argument separator.
        i += 1
        while i < len(text) and text[i] in " \t\r\n":
            i += 1
    depth_paren = 0
    depth_bracket = 0
    in_string = False
    arg_start = i
    args = []
    while i < len(text):
        c = text[i]
        if in_string:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_string = False
        elif c == '"':
            in_string = True
        elif c == "(":
            depth_paren += 1
        elif c == ")":
            if depth_paren == 0:
                args.append(text[arg_start:i])
                return args
            depth_paren -= 1
        elif c == "[":
            depth_bracket += 1
        elif c == "]":
            depth_bracket -= 1
        elif c == "," and depth_paren == 0 and depth_bracket == 0:
            args.append(text[arg_start:i])
            arg_start = i + 1
        i += 1
    args.append(text[arg_start:i])
    return args


def array_elements(literal: str) -> int:
    body = literal.strip()
    if not body.startswith("["):
        return 0
    body = body[1:body.rfind("]")] if body.rfind("]") > 0 else body[1:]
    depth = 0
    in_string = False
    count = 1
    seen = False
    i = 0
    while i < len(body):
        c = body[i]
        if in_string:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_string = False
            i += 1
            continue
        if c == '"':
            in_string = True
            seen = True
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "," and depth == 0:
            count += 1
        elif c not in " \t\r\n":
            seen = True
        i += 1
    return count if seen else 0


def placeholders(text: str) -> int:
    return len(re.findall(r"%[ds]", text))


def read_strings():
    """Every localised string, in both languages, with its placeholder count."""
    with open(LOCALIZATION, encoding="utf-8") as handle:
        source = handle.read()
    out = {}
    for m in STRING_RE.finditer(source):
        out.setdefault(m.group(1), []).append(m.group(2))
    return out


def walk_sources():
    for dirpath, dirnames, filenames in os.walk(ROOT):
        dirnames[:] = [d for d in dirnames if d not in SKIP]
        for name in filenames:
            if name.endswith(".gd"):
                path = os.path.join(dirpath, name)
                yield os.path.relpath(path, ROOT).replace("\\", "/"), \
                    open(path, encoding="utf-8", errors="replace").read()


class LocalisationArityTests(unittest.TestCase):
    def test_every_call_site_matches_its_string(self):
        strings = read_strings()
        problems = []
        checked = 0
        for path, text in walk_sources():
            for m in CALL_RE.finditer(text):
                helper, key = m.group(1), m.group(2)
                if key not in strings:
                    continue
                checked += 1
                if not any(placeholders(v) for v in strings[key]):
                    continue
                args = split_args(text, m.end())
                if len(args) == 1 and args[0].strip().startswith("["):
                    supplied = array_elements(args[0])
                else:
                    supplied = HELPER_ARITY[helper]
                want = placeholders(strings[key][0])
                if want != supplied:
                    problems.append(
                        f"{path}: Localization.{helper}(\"{key}\") supplies "
                        f"{supplied} value(s), the string has {want} placeholder(s)"
                    )
        self.assertEqual([], problems, f"{checked} call sites checked")
        self.assertGreater(checked, 10, "the scan found no call sites at all")

    def test_every_string_has_the_same_placeholder_count_in_both_languages(self):
        with open(LOCALIZATION, encoding="utf-8") as handle:
            source = handle.read()
        en_start = source.find("LANG_EN:")
        tl_start = source.find("LANG_TL:")
        self.assertTrue(en_start > 0 and tl_start > en_start,
                        "the two language tables were not found")
        english = {}
        for m in STRING_RE.finditer(source[en_start:tl_start]):
            english[m.group(1)] = placeholders(m.group(2))
        tagalog = {}
        for m in STRING_RE.finditer(source[tl_start:]):
            tagalog.setdefault(m.group(1), placeholders(m.group(2)))
        mismatched = []
        for key, count in english.items():
            if key in tagalog and tagalog[key] != count:
                mismatched.append(
                    f"{key}: EN {count} placeholder(s), TL {tagalog[key]}")
        self.assertEqual([], mismatched)

    def test_the_strings_the_progress_and_results_screens_use(self):
        strings = read_strings()
        self.assertEqual(3, placeholders(strings["unlock_needs_sessions"][0]))
        self.assertEqual(0, placeholders(strings["perfect_score_status"][0]))
        self.assertEqual(2, placeholders(strings["near_miss_status"][0]))


if __name__ == "__main__":
    unittest.main(verbosity=2)
