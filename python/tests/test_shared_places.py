"""Where a file's place is below another root (the sandbox, the deposit, Z:),
and when two records are the same record.  The parity case ``shared_places``
checks the same through dw_verify_z(), dw_use() and dw_fetch_inputs()."""

from __future__ import annotations

import os

import pytest

import cso_toolkit as m
from cso_toolkit import _state, dw_io
from cso_toolkit.dw_io import _rel_under, _same_record, _swap_root


def test_a_path_is_inside_a_folder_only_when_whole_folder_names_match(tmp_path):
    d = str(tmp_path.resolve()).replace("\\", "/")
    root = f"{d}/DW (1)+2"
    assert _rel_under(f"{root}/a/b c.csv", root) == "a/b c.csv"
    assert _rel_under(root, root) == "" == _rel_under(root + "/", root)
    assert _rel_under(f"{root}/a.csv", root + "/") == "a.csv"
    assert _rel_under(f"{root}-old/a.csv", root) is None
    assert _rel_under(d, root) is None
    assert _swap_root(f"{root}/a/b.csv", root, f"{d}/z") == f"{d}/z/a/b.csv"
    assert _swap_root(root, root, f"{d}/z") == f"{d}/z"
    assert _swap_root(f"{root}/a.csv", root, None) is None
    assert _swap_root(f"{root}/a.csv", "", f"{d}/z") is None


@pytest.mark.parametrize("fold", [True, False])
def test_the_root_of_a_drive_a_network_share_and_letter_case(monkeypatch, fold):
    # Text only, so that it says the same on every system.
    monkeypatch.setattr(dw_io, "_normalize", lambda p: str(p).replace("\\", "/"))
    monkeypatch.setattr(dw_io, "_FOLD_CASE", fold)
    assert _rel_under("Z:/a/b.csv", "Z:/") == "a/b.csv"
    assert _swap_root("C:/dw/x/b.csv", "C:/dw", "Z:/") == "Z:/x/b.csv"
    assert _swap_root("C:/dw", "C:/dw", "Z:/") == "Z:/"
    assert _swap_root("C:/dw/b.csv", "C:/dw/", "//srv/share/") == "//srv/share/b.csv"
    assert _rel_under("/none/a.csv", "/") == "none/a.csv"
    # The letter case of the path is kept in what comes back.
    assert _rel_under("C:/DW/X/b.csv", "c:/dw") == ("X/b.csv" if fold else None)


def test_a_producers_read_falls_back_to_the_deposit_not_to_a_folder_beside_it(tmp_path, monkeypatch):
    d = tmp_path.resolve()
    for f, v in (("dep (1)+2/a", 1), ("dep (1)+2-old", 9)):
        (d / f).mkdir(parents=True)
        (d / f / "x.csv").write_text(f"v\n{v}\n", encoding="utf-8")
    for k, v in {"dw_mode": "producer", "teamsRawData": str(d / "raw"),
                 "teamsRawDataCanonical": str(d / "dep (1)+2")}.items():
        monkeypatch.setattr(_state, k, v, raising=False)
    assert m.dw_use(str(d / "raw/a/x.csv"))["v"].tolist() == [1]
    with pytest.raises(FileNotFoundError):
        m.dw_use(str(d / "raw-old/x.csv"))


def test_two_records_are_the_same_but_for_the_mark_of_a_copy_to_z(tmp_path):
    n = iter(range(100))

    def put(text, name="x.csv.provenance.json"):
        f = tmp_path / str(next(n)) / name
        f.parent.mkdir()
        f.write_text(text, encoding="utf-8")
        return str(f)

    plain = put('{"user": "p", "metadata": {"n": [1, 2], "note": null}}')
    marked = put('{"metadata": {"note": null, "n": [1, 2]}, "user": "p", "z_copy": {"by": "r"}}')
    assert _same_record(plain, marked) and _same_record(marked, plain)
    assert _same_record(marked, put('{"user": "p", "metadata": {"n": [1, 2], "note": null}, "z_copy": {"by": "s"}}'))
    # something else differs
    for text in ('{"user": "q", "metadata": {"n": [1, 2], "note": null}, "z_copy": {}}',
                 '{"user": "p", "metadata": {"n": [2, 1], "note": null}, "z_copy": {}}',
                 '{"user": "p", "metadata": {"n": [1, 2], "note": null, "z_copy": 1}, "z_copy": {}}',
                 '{"user": "p", "metadata": {"n": [1, 2]}, "z_copy": {}}',
                 # no mark in either: the bytes decide
                 '{"metadata": {"n": [1, 2], "note": null}, "user": "p"}',
                 # not readable, not a record
                 "not json", "[1]"):
        assert not _same_record(plain, put(text)), text
    assert not _same_record(put('{"a": 1}', "x.json"), put('{"a": 1, "z_copy": {}}', "x.json"))
    assert not _same_record(plain, os.path.join(tmp_path, "none.provenance.json"))
