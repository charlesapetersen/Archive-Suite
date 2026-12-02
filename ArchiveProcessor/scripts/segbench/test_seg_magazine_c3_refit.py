"""W47.wh-seg-magazine-c3-refit: c3 changes only rule 10 of each voter's own request, and a refit row keeps the c1
row it replaces."""
import copy
import json

import pytest

import seg_magazine_c3_refit as R
from magazine_rule import RULE10_G1, RULE10_G2


def test_c3_prompt_changes_rule_10_alone():
    c1 = "1. a rule\n" + RULE10_G1 + "11. another\n"
    c3 = R.c3_prompt(c1)
    assert c3 == "1. a rule\n" + RULE10_G2 + "11. another\n"
    with pytest.raises(RuntimeError):
        R.c3_prompt(c3)   # already c3: no c1 rule 10 to replace
    with pytest.raises(RuntimeError):
        R.c3_prompt(c1 + RULE10_G1)


def test_the_c3_context_leaves_the_c1_keys_alone():
    import method_local as L
    import method_openrouter as M
    before = (L.request, dict(L.MODELS), dict(M.CHEAP))
    with R.c3() as (L2, M2, orig):
        R.on_c3(L2, orig)
        assert R.LOCAL in L.MODELS and R.GLM in M.CHEAP
        assert M.CHEAP[R.GLM] == M.CHEAP[R.GLM_C1]
        assert L.request is not orig
    assert (L.request, dict(L.MODELS), dict(M.CHEAP)) == before


def _row(code, level=0.9):
    figs = {"test": {"x": 1}, "test_by_box": {"Stanton": {"x": 1}}, "dev_held_out": {"x": 2}}
    return {"id": "glm", "voters": ["v (prompt c3)"], "level": level, "figures": figs, "figures_note": "earlier",
            "note": "base.", "tokens_per_1000_pages": {code: {"model": "m"}},
            "cost": {"per_model": {code: {"list_usd_per_1000_pages": 1.0,
                                          "prices_usd_per_mtok": {"in": 0.15, "out": 0.5}}},
                     "total": {"list_usd_per_1000_pages": 1.0}}}


def test_new_row_replaces_figures_and_keeps_c1():
    old = _row("Z")
    recs = [{"prompt_tokens": 1000, "gen_tokens": 100, "cost": 0.01}] * 2
    new = R.new_row(copy.deepcopy(old), R.GLM, 0.95, {"test": {"y": 1}, "test_by_box": {}}, {"y": 2}, recs, 1000)
    assert "figures_note" not in new
    assert new["level"] == 0.95 and new["figures"]["dev_held_out"] == {"y": 2}
    assert new["replaces"]["level"] == 0.9 and new["replaces"]["test"] == {"x": 1}
    assert new["tokens_per_1000_pages"]["Z"]["input_per_1000_pages"] == 2000
    assert abs(new["cost"]["total"]["list_usd_per_1000_pages"] - (2000 * 0.15 + 200 * 0.5) / 1e6) < 1e-12
    again = R.new_row(copy.deepcopy(new), R.GLM, 0.95, {"test": {"y": 1}, "test_by_box": {}}, {"y": 2}, recs, 1000)
    assert again == new   # a rerun rebuilds from `replaces`, never stacks
    assert again["note"].count("Refit on prompt c3") == 1


def test_test_boxes_refused_before_the_freeze(tmp_path, monkeypatch):
    monkeypatch.setattr(R, "FROZEN", tmp_path / "frozen.json")
    assert R.boxes_of("dev") == R.DEV
    with pytest.raises(SystemExit):
        R.boxes_of("test")
    (tmp_path / "frozen.json").write_text(json.dumps({"levels": {}}))
    assert R.boxes_of("test") == R.TEST
