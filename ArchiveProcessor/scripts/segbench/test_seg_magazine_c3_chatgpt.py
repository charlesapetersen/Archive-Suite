"""Subscription transport and freeze/replacement regressions, with no model calls."""
from types import SimpleNamespace

import pytest

import seg_magazine_c3_chatgpt as GPT


def test_subscription_call_strips_key_and_ignores_config(tmp_path, monkeypatch):
    wc = GPT.wc()
    for name in ("OPENAI_API_KEY", "CODEX_API_KEY", "OPENAI_BASE_URL"):
        monkeypatch.setenv(name, "fake")
    image = tmp_path / "image.jpg"

    def run(cmd, *, env, **kwargs):
        assert "--ignore-user-config" in cmd
        assert cmd[cmd.index("-s") + 1] == "read-only"
        assert cmd[cmd.index("-i") + 1] == str(image)
        assert {"OPENAI_API_KEY", "CODEX_API_KEY", "OPENAI_BASE_URL"}.isdisjoint(env)
        (tmp_path / "answer.txt").write_text("OK")
        return SimpleNamespace(returncode=0, stdout="", stderr=f"model: {wc.CODEX_MODEL}\n")

    monkeypatch.setattr(wc.subprocess, "run", run)
    assert wc.call_codex("prompt", tmp_path, [image], subscription_only=True)["result"] == "OK"
    monkeypatch.setattr(wc.subprocess, "run",
                        lambda *_a, **_kw: SimpleNamespace(returncode=0, stdout="", stderr="model: other\n"))
    with pytest.raises(RuntimeError, match="did not acknowledge"):
        wc.call_codex("prompt", tmp_path, [image], subscription_only=True)


def test_collect_test_requires_the_committed_freeze(tmp_path, monkeypatch):
    freeze = tmp_path / "frozen.json"
    freeze.write_text("{}")
    monkeypatch.setattr(GPT, "FROZEN", freeze)
    monkeypatch.setattr(GPT, "REPORT", tmp_path / "report.json")
    monkeypatch.setattr(GPT, "chosen", lambda: GPT.MODEL)
    monkeypatch.setattr(GPT, "_committed", lambda _p: False)
    monkeypatch.setattr(GPT, "collect", lambda *_: pytest.fail("opened the test boxes"))
    with pytest.raises(SystemExit, match="commit frozen.json"):
        GPT.cmd_collect(SimpleNamespace(boxes="test"))


def test_replacement_preserves_c1_and_the_mix_predecessor():
    previous = {"voters": ["Claude prompt w1", "GPT-6.1 Sol prompt c3"], "level": 0.85, "rule": "min",
                "figures": {"test": {"checks": 10}, "test_by_box": {}, "dev_held_out": {}},
                "tokens_per_1000_pages": {}, "cost": {}, "replaces": {"voters": ["Claude", "Gemini"]},
                "figures_note": "Earlier instructions"}
    c1 = GPT.replaced_c1(previous)
    assert c1["voters"] == ["Claude prompt w1", "GPT-6.1 Sol prompt c1"]
    assert c1["level"] == 0.85 and c1["test"] == {"checks": 10}
    assert c1["replaces"] == previous["replaces"]
    assert "figures_note" not in c1
