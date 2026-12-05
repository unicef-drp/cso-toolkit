"""test_scripts(custom_rules=...): a rule is a plain mapping, as in R.

R's ``custom_rules`` is a list of named lists (``id``, ``family``,
``pattern``, ``message``, ``suggest``). Python took only instances of the
private ``_Rule`` class, so a dict with the same keys failed with an
AttributeError. Both forms work now.
"""

from __future__ import annotations

import pytest

import cso_toolkit as m
from cso_toolkit.test_scripts import _Rule

RULE = {"id": "custom-print", "family": "style", "pattern": r"(?<![A-Za-z0-9_.])print\s*\(",
        "message": "print() in a pipeline script.", "suggest": "use logging"}


@pytest.fixture
def script(tmp_path):
    p = tmp_path / "s.py"
    p.write_text("x = 1\nprint(x)\ny = pd.read_csv(p)\n", encoding="utf-8")
    return p


def test_a_dict_rule_is_applied(script):
    out = m.test_scripts(str(script), custom_rules=[RULE], verbose=False)
    assert list(zip(out["line"], out["rule"], out["family"])) == [
        (2, "custom-print", "style"), (3, "io-read-csv", "io")]
    assert out.loc[out["rule"] == "custom-print", "message"].item() == RULE["message"]


def test_a_rule_instance_still_works(script):
    out = m.test_scripts(str(script), custom_rules=[_Rule(**RULE)], verbose=False)
    assert "custom-print" in set(out["rule"])


def test_a_dict_rule_missing_a_key_stops_with_the_envelope(script):
    bad = {k: v for k, v in RULE.items() if k != "pattern"}
    with pytest.raises(ValueError, match=r"\[cso_toolkit\.test_scripts\].*pattern"):
        m.test_scripts(str(script), custom_rules=[bad], verbose=False)


def test_a_style_rule_does_not_fail_the_audit(tmp_path):
    p = tmp_path / "s.py"
    p.write_text("print(1)\n", encoding="utf-8")
    out = m.test_scripts(str(p), custom_rules=[RULE], error_on_violation=True, verbose=False)
    assert out["rule"].tolist() == ["custom-print"]
