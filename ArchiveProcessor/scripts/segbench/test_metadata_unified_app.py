#!/usr/bin/env python3
"""The app's one metadata call is the measured lead request (W49.proc-metadata-unified-apply): UnifiedMetadata.template
is metadata_unified.lead_prompt's template byte for byte, with the slots {text}, {near}, {rule_dates} and {order}; its
cloud window, omission marker and neighbour openings are the bench's. The rendered prompts on the cases
metadata-unified-app-cases.json holds are the bench's too: `python3 test_metadata_unified_app.py write` writes
the fixture, and UnifiedMetadataTests renders each case and compares.

    python3 -m unittest test_metadata_unified_app
"""
import json
import os
import re
import sys
import unittest

import metadata_unified as M

HERE = os.path.dirname(os.path.abspath(__file__))
SWIFT = os.path.join(HERE, "..", "..", "ProcessorCore", "Sources", "ProcessorCore", "UnifiedMetadata.swift")
FIXTURE = os.path.join(HERE, "..", "..", "macOS", "Tests", "ArchiveProcessorTests", "Fixtures",
                       "metadata-unified-app-cases.json")


def swift_source():
    with open(SWIFT, encoding="utf-8") as fh:
        return fh.read()


def swift_template():
    """UnifiedMetadata.template's literal with Swift's indentation and line-continuation rules applied."""
    src = swift_source()
    body = src[src.index("static let template = \"\"\"\n"):]
    start = body.index('"""\n') + 4
    end = body.index('\n        """', start)
    lines = body[start:end].split("\n")
    assert all(not l or l.startswith("        ") for l in lines)
    text = "\n".join(l[8:] for l in lines).replace("\\\n", "")
    assert "\\" not in text, "an escape this test does not know about"
    return text


def bench_template():
    """lead_prompt's template, its four slots left as names."""
    order = "month before day"
    t = M.lead_prompt("\x00T", [], "\x00R", day_first=False)
    assert t.count("(none)\n") == 1 and t.count(order) == 1 and t.count("\x00T") == 1
    return t.replace("\x00T", "{text}").replace("(none)\n", "{near}", 1).replace("\x00R", "{rule_dates}") \
        .replace(order, "{order}")


def swift_int(name):
    return int(re.search(r"static let " + name + r" = (\d+)", swift_source()).group(1))


# Synthetic cases: no corpus text. Each neighbour is (label, its first page's text) as metadata_unified.neighbours gives.
LONG = "\n".join(f"Line {i} of the long report, about the committee's budget work." for i in range(200))
CASES = [
    {"id": "short-no-neighbours", "text": "Dear Mr. Smith,\nThank you for your letter of March 3, 1947.\nJohn Doe",
     "near": [], "day_first": False},
    {"id": "long-head-tail", "text": LONG + "\n\nSincerely,\nMary Jones\nDirector", "near": [], "day_first": True},
    {"id": "neighbours-rule-dates", "text": "Enclosed is the report you asked for.\n{near} {text} braces stay",
     "near": [["P2", "Memo\nMay 2, 1951\nTo: staff"], ["P1", "Dear Sir,\nI enclose the report.\n" + "x" * 2000],
              ["N1", "12/04/1952\nReply follows"]], "day_first": False},
    {"id": "accents-and-crlf", "text": "Café São Paulo\r\n1 de março de 1962\r\n" + "é" * 7990, "near": [],
     "day_first": True},
]


def render(case):
    return M.lead_prompt(case["text"], [tuple(n) for n in case["near"]], M.rule_dates(case["near"]),
                         day_first=case["day_first"])


class TestUnifiedTemplate(unittest.TestCase):
    def test_template_is_the_bench_lead_request(self):
        self.assertEqual(swift_template(), bench_template())

    def test_window_and_openings(self):
        self.assertEqual(swift_int("windowChars"), 8000)
        self.assertEqual(swift_int("headChars"), 6000)
        self.assertEqual(swift_int("tailChars"), 2000)
        self.assertEqual(swift_int("nearChars"), M.NEAR_CHARS)
        self.assertEqual(swift_int("previousChars"), M.PREV_CHARS)
        self.assertIn('static let omission = "' + M.OMISSION.replace("\n", "\\n") + '"', swift_source())
        self.assertEqual(M.cloud_text("a" * 8001), "a" * 6000 + M.OMISSION + "a" * 2000)

    def test_subject_rule_is_the_templates(self):
        m = re.search(r'static let subjectRule = (".*?")\n\n', swift_source(), re.S)
        rule = "".join(json.loads(p) for p in re.findall(r'"(?:[^"\\]|\\.)*"', m.group(1)))
        self.assertIn("\n" + rule + "\n", bench_template())

    def test_fixture_is_current(self):
        with open(FIXTURE, encoding="utf-8") as fh:
            saved = json.load(fh)
        self.assertEqual(saved, fixture(), "run: python3 test_metadata_unified_app.py write")


def fixture():
    return {"item": "W49.proc-metadata-unified-apply",
            "cases": [dict(c, prompt=render(c)) for c in CASES]}


if __name__ == "__main__":
    if sys.argv[1:] == ["write"]:
        with open(FIXTURE, "w", encoding="utf-8") as fh:
            json.dump(fixture(), fh, ensure_ascii=False, indent=1)
            fh.write("\n")
        print(f"wrote {len(CASES)} cases -> {FIXTURE}")
    else:
        unittest.main()
