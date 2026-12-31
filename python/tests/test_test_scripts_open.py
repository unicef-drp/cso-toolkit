"""The Python auditor's ``io-open`` rule fires on raw ``open()``.

Lines are matched after string literals are scrubbed, so the rule used to
look for a quoted mode that was never there and never fired.  For the same
reason it cannot tell a read mode from a write mode, so it was renamed from
``io-open-write`` to ``io-open``; ``# cso-allow: io-open-write`` keeps
working (step 4, decision 9, docs/qa-audit-2026-12-05/decisions.md).
"""

from __future__ import annotations

import pytest

import cso_toolkit as m


def _rules(tmp_path, line: str) -> list:
    d = tmp_path / "scripts"
    d.mkdir(exist_ok=True)
    (d / "s.py").write_text(line + "\n", encoding="utf-8")
    out = m.dw_test_scripts(str(d), verbose=False)
    return out["rule"].tolist()


@pytest.mark.parametrize("line", [
    'fh = open(p, "w")',
    "fh = open(p, 'a')",
    'fh = open(p, mode="wb")',
    'with open(f"{out}/x.txt", "w") as fh:',
    'fh = open(p, "r")',
])
def test_open_with_a_mode_is_flagged(tmp_path, line):
    assert _rules(tmp_path, line) == ["io-open"]


@pytest.mark.parametrize("line", [
    "fh = open(p)",
    'x = reopen(p, "w")',
    '# open(p, "w") in a comment',
    'fh = open(p, "w")  # cso-allow: io-open',
    # The old name still silences the rule.
    'fh = open(p, "w")  # cso-allow: io-open-write',
    'fh = open(p, "w")  # cso-allow: io-yaml, io-open-write',
])
def test_not_flagged(tmp_path, line):
    assert _rules(tmp_path, line) == []


def test_old_name_silences_only_this_rule(tmp_path):
    line = 'fh = open(p, "w"); x = yaml.safe_load(fh)  # cso-allow: io-open-write'
    assert _rules(tmp_path, line) == ["io-yaml"]
