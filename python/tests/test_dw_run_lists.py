"""The files a run reads and fetches (inputs.jsonl, fetches.jsonl).

What the three languages must do alike is parity case run_files_read; here is
what only a unit test can see. The R sibling is test-dw_run_lists.R.
"""

from __future__ import annotations

import json
import os

import pandas as pd
import pytest

from cso_toolkit import _state, dw_api_fetch, dw_compare, dw_io, dw_merge, dw_use, dw_warnings


@pytest.fixture
def run(tmp_path, monkeypatch):
    folder = tmp_path / "run"
    folder.mkdir()
    monkeypatch.setenv("CSO_RUN_DIR", str(folder))
    monkeypatch.delenv("CSO_RUN_NODE", raising=False)
    dw_warnings(clear=True)
    return folder


def lines(folder, name="inputs.jsonl"):
    f = folder / name
    return [json.loads(x) for x in f.read_text(encoding="utf-8").splitlines()] if f.exists() else []


def csv(path, body="id,v\nx,1\n"):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(body.encode())
    return str(path)


def test_the_files_of_a_comparison_are_not_inputs(run, tmp_path):
    a, b = csv(tmp_path / "a.csv"), csv(tmp_path / "b.csv", "id,v\nx,2\n")
    dw_compare(a, b, by=["id"])
    assert lines(run) == []
    # and the next read is listed again
    dw_use(a)
    assert [os.path.basename(x["path"]) for x in lines(run)] == ["a.csv"]


def test_a_read_that_fails_leaves_the_list_on(run, tmp_path):
    with pytest.raises(FileNotFoundError), dw_io._unlisted():
        dw_use(str(tmp_path / "none.csv"))
    dw_use(csv(tmp_path / "a.csv"))
    assert len(lines(run)) == 1


def test_an_unchanged_file_is_hashed_once_and_a_changed_one_again(run, tmp_path, monkeypatch):
    f = csv(tmp_path / "a.csv")
    os.utime(f, (1_700_000_000, 1_700_000_000))
    n = []
    real = dw_io._sha256_file
    monkeypatch.setattr(dw_io, "_sha256_file", lambda p: n.append(p) or real(p))
    dw_use(f)
    monkeypatch.setenv("CSO_RUN_NODE", "gn")
    dw_use(f)
    assert len(n) == 1
    assert [x["node"] for x in lines(run)] == [None, "gn"]
    csv(tmp_path / "a.csv", "id,v\nx,2\n")      # the same size
    dw_use(f)
    assert len(n) == 2 and len({x["sha256"] for x in lines(run)}) == 2


def test_a_list_that_cannot_be_written_warns_and_the_file_is_read(run, tmp_path):
    (run / "inputs.jsonl").mkdir()
    x = dw_use(csv(tmp_path / "a.csv"))
    assert len(x) == 1
    w = dw_warnings()
    assert w["code"].tolist() == ["RUN_RECORD_INCOMPLETE"] and "a.csv could not be added" in w["message"][0]


def test_a_name_with_accents_and_a_relative_path(run, tmp_path, monkeypatch):
    csv(tmp_path / "São Tomé.csv")
    monkeypatch.chdir(tmp_path)
    dw_use("São Tomé.csv")
    dw_use("São Tomé.csv")
    got = lines(run)
    assert len(got) == 1 and got[0]["path"] == f"{tmp_path.as_posix()}/São Tomé.csv" and got[0]["file"] == got[0]["path"]


def test_every_fetch_is_listed_and_the_copy_read_after_it_is_not(run, tmp_path):
    _state.configure(teamsRawData=str(tmp_path / "raw"), teamsRawDataCanonical=str(tmp_path / "raw"),
                     dw_mode="producer", dw_apis_allowed=True)

    def get():
        return pd.DataFrame({"id": ["x"], "v": [1]})

    dw_api_fetch("mine", "k", fetch=get)
    dw_api_fetch("mine", "k", fetch=get)
    dw_api_fetch("mine", "k", fetch=get, overwrite=True)
    got = lines(run, "fetches.jsonl")
    assert [(x["api"], x["fetch_key"], x["status"], x["file"]) for x in got] == [("mine", "k", "fetched", "raw/_apis/mine/k.csv")] * 2
    assert lines(run) == []


def test_dw_merge_lists_the_file_it_reads_and_not_a_table(run, tmp_path):
    x = pd.DataFrame({"id": ["x"]})
    dw_merge(x, pd.DataFrame({"id": ["x"], "w": [1]}), by=["id"])
    assert lines(run) == []
    dw_merge(x, using=csv(tmp_path / "m.csv", "id,w\nx,5\n"), by=["id"])
    assert len(lines(run)) == 1
