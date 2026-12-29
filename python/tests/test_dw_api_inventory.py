"""dw_api_inventory: one row per cache file, keyed as dw_api_fetch reads it.

A cache file is ``<fetch_key>.<ext>`` (dw_api_fetch), so the key is the name
without its last extension, as R's ``tools::file_path_sans_ext`` gives it.
Python removed ".csv" and ".pkl" anywhere in the name, so a key such as
``un.csv.v2`` came back as ``un.v2``, which dw_api_fetch cannot read. A
dotfile (``.gitkeep``) is not a cache file: R's list.files skips it.
"""

from __future__ import annotations

import pytest

import cso_toolkit as m
from cso_toolkit import _state


@pytest.fixture
def cache(tmp_path, monkeypatch):
    root = tmp_path / "raw"
    (root / "_apis" / "un").mkdir(parents=True)
    (root / "_apis" / "wb").mkdir(parents=True)
    (root / "_apis" / "un" / "un.csv.v2.csv").write_bytes(b"a\n1\n")
    (root / "_apis" / "un" / "rates.pkl_2024.csv").write_bytes(b"a\n2\n")
    (root / "_apis" / "un" / ".gitkeep").write_bytes(b"")
    (root / "_apis" / "wb" / "pop.csv").write_bytes(b"a\n3\n")
    (root / "_apis" / "wb" / "pop.csv.provenance.json").write_text(
        '{"metadata": {"fetched_at": "2026-01-02T03:04:05+0000"}}', encoding="utf-8")
    monkeypatch.setattr(_state, "teamsRawDataCanonical", str(root), raising=False)
    monkeypatch.setattr(_state, "teamsRawData", str(root), raising=False)
    return root


def test_the_key_is_the_name_without_its_last_extension(cache):
    inv = m.dw_api_inventory()
    assert sorted(zip(inv["api"], inv["fetch_key"], inv["ext"])) == [
        ("un", "rates.pkl_2024", "csv"), ("un", "un.csv.v2", "csv"), ("wb", "pop", "csv")]


def test_every_listed_key_reads_back(cache):
    inv = m.dw_api_inventory()
    for api, key, ext in zip(inv["api"], inv["fetch_key"], inv["ext"]):
        assert len(m.dw_api_fetch(api, key, ext=ext)) == 1


def test_sidecars_and_dotfiles_are_not_cache_files(cache):
    inv = m.dw_api_inventory("un")
    assert ".gitkeep" not in set(inv["fetch_key"]) and "" not in set(inv["ext"])
    wb = m.dw_api_inventory("wb")
    assert list(wb["fetch_key"]) == ["pop"]
    assert list(wb["fetched_at"]) == ["2026-01-02T03:04:05+0000"]
