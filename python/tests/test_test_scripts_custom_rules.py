"""dw_test_scripts(custom_rules=...): a rule is a plain mapping, as in R.

R's ``custom_rules`` is a list of named lists (``id``, ``family``,
``pattern``, ``message``, ``suggest``). Python took only instances of the
private ``_Rule`` class, so a dict with the same keys failed with an
AttributeError. Both forms work now.

A rule with ``raw=True`` is matched against the line before its string
literals are blanked, as R's ``raw = TRUE`` is; Python ignored the key
(step 4, decision 10, docs/qa-audit-2026-12-05/decisions.md).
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
    out = m.dw_test_scripts(str(script), custom_rules=[RULE], verbose=False)
    assert list(zip(out["line"], out["rule"], out["family"])) == [
        (2, "custom-print", "style"), (3, "io-read-csv", "io")]
    assert out.loc[out["rule"] == "custom-print", "message"].item() == RULE["message"]


def test_a_rule_instance_still_works(script):
    out = m.dw_test_scripts(str(script), custom_rules=[_Rule(**RULE)], verbose=False)
    assert "custom-print" in set(out["rule"])


def test_a_dict_rule_missing_a_key_stops_with_the_envelope(script):
    bad = {k: v for k, v in RULE.items() if k != "pattern"}
    with pytest.raises(ValueError, match=r"\[cso_toolkit\.dw_test_scripts\].*pattern"):
        m.dw_test_scripts(str(script), custom_rules=[bad], verbose=False)


def test_a_style_rule_does_not_fail_the_audit(tmp_path):
    p = tmp_path / "s.py"
    p.write_text("print(1)\n", encoding="utf-8")
    out = m.dw_test_scripts(str(p), custom_rules=[RULE], error_on_violation=True, verbose=False)
    assert out["rule"].tolist() == ["custom-print"]


URL_RULE = {"id": "url-literal", "family": "api", "pattern": r"[\"']https?://",
            "message": "URL literal.", "suggest": "Use dw_api_fetch()."}


def _rules(tmp_path, text, rules):
    p = tmp_path / "s.py"
    p.write_text(text, encoding="utf-8")
    return m.dw_test_scripts(str(p), custom_rules=rules, verbose=False)["rule"].tolist()


def test_a_raw_rule_sees_string_literals_and_a_plain_one_does_not(tmp_path):
    text = "u = 'https://example.org'\n"
    assert _rules(tmp_path, text, [URL_RULE]) == []
    assert _rules(tmp_path, text, [dict(URL_RULE, raw=True)]) == ["url-literal"]
    assert _rules(tmp_path, text, [dict(URL_RULE, raw=False)]) == []


def test_a_raw_rule_instance_works(tmp_path):
    rule = _Rule(**URL_RULE, raw=True)
    assert _rules(tmp_path, "u = 'https://example.org'\n", [rule]) == ["url-literal"]


def test_a_raw_rule_still_skips_comments_and_honours_allow(tmp_path):
    rule = dict(URL_RULE, raw=True)
    assert _rules(tmp_path, "x = 1  # see 'https://example.org'\n", [rule]) == []
    assert _rules(tmp_path, "u = 'https://example.org'  # cso-allow: url-literal\n",
                  [rule]) == []


def test_raw_applies_only_to_its_rule(tmp_path):
    # The built-in rules still see the line with its literals blanked.
    text = "u = 'pd.read_csv(p)'\n"
    assert _rules(tmp_path, text, [dict(URL_RULE, raw=True)]) == []


def test_only_raw_true_makes_a_rule_raw(tmp_path):
    # Review of #317: bool(r.get("raw")) made raw="false" or 1 raw; R's
    # isTRUE(rule$raw) takes only TRUE.
    text = "u = 'https://example.org'\n"
    for not_raw in ("false", "yes", 1, None):
        assert _rules(tmp_path, text, [dict(URL_RULE, raw=not_raw)]) == [], not_raw
