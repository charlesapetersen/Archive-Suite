"""W47.wh-seg-magazine-c3-apply: the c1 voters move to c3 in options.json, labelled, and nothing else moves."""
import copy
import json

import seg_magazine_c3_app as MC3


def _opts():
    return json.loads((MC3.RESULTS / "options.json").read_text())


def test_options_json_is_applied():
    opts = _opts()
    assert copy.deepcopy(opts) == MC3.apply(copy.deepcopy(opts))   # idempotent on the committed file
    voters = {v.split(" (")[0]: v for ap in opts["approaches"] for v in ap["voters"]}
    for name in MC3.VOTERS:
        assert "prompt c3" in voters[name]
    assert not any("prompt c1" in v for v in voters.values())
    assert opts["c3_switch"]["item"] == MC3.TAG


def test_only_rows_with_a_moved_voter_get_the_note():
    noted = {ap["id"] for ap in _opts()["approaches"] if ap.get("figures_note") == MC3.FIGURES_NOTE}
    assert noted == {"openai", "mix"}   # glm and local were refit on c3 (W47.wh-seg-magazine-c3-refit)


def test_from_c1():
    opts = _opts()
    for ap in opts["approaches"]:
        ap["voters"] = [v.replace("prompt c3", "prompt c1") for v in ap["voters"]]
        if ap.get("figures_note") == MC3.FIGURES_NOTE:
            del ap["figures_note"]
    del opts["c3_switch"]
    assert MC3.apply(opts) == _opts()


def test_another_note_is_not_overwritten():
    opts = _opts()
    ap = next(a for a in opts["approaches"] if a["id"] == "openai")
    ap["figures_note"] = "something else"
    try:
        MC3.apply(opts)
    except SystemExit:
        return
    raise AssertionError("a row's own figures note was overwritten")
