"""dw_use() refuses the region release file's URL (#552).

Python port of r/tests/testthat/test-dw_io-region-release-url.R.
dw_groupings() checks the release file against its commit before it freezes
it; dw_use() would freeze it unchecked, at the path dw_groupings() reads. So
dw_use() refuses the file's URL in every mode and names dw_groupings(ref=).
No test here touches the network: the refusal comes before the allowlist,
the frozen copy and any download. conftest.py restores the session state
after each test.
"""

from __future__ import annotations

import importlib
from pathlib import Path

import pytest

import cso_toolkit as m
from cso_toolkit import _state
from cso_test_helpers import assert_envelope

dio = importlib.import_module("cso_toolkit.dw_io")
dgm = importlib.import_module("cso_toolkit.dw_groupings")

SHA = "bcb388cbb101b21ae555e6a2222f6b1fefae6564"
REFUSED = "read with dw_groupings(), not dw_use()"


def _url(ref: str = SHA) -> str:
    return ("https://raw.githubusercontent.com/unicef-drp/"
            f"Country-and-Region-Metadata-API-DB/{ref}/country_region.csv")


def _files(root: Path) -> list:
    return [p for p in root.rglob("*")]


def _error(url: str) -> Exception:
    with pytest.raises(Exception) as err:
        m.dw_use(url)
    return err.value


def test_refused_in_producer_mode_and_nothing_is_fetched(tmp_path):
    _state.configure(dw_url_allowlist=tuple(m.dw_default_unicef_allowlist()),
                     dw_mode="producer", dw_frozen_root=str(tmp_path))
    err = _error(_url())
    assert isinstance(err, ValueError)
    msg = assert_envelope(err, "dw_use")
    assert REFUSED in msg
    assert f'dw_groupings(ref="{SHA}")' in msg
    assert _files(tmp_path) == []


def test_refused_even_when_a_frozen_copy_is_on_disk(tmp_path):
    _state.configure(dw_url_allowlist=tuple(m.dw_default_unicef_allowlist()),
                     dw_mode="reviewer", dw_frozen_root=str(tmp_path))
    frozen = (tmp_path / "raw.githubusercontent.com" / "unicef-drp"
              / "Country-and-Region-Metadata-API-DB" / SHA / "country_region.csv")
    frozen.parent.mkdir(parents=True)
    frozen.write_text("a,b\n1,x\n", encoding="utf-8")
    msg = assert_envelope(_error(_url()), "dw_use")
    assert REFUSED in msg


@pytest.mark.parametrize("url", [
    _url(),
    _url("main"),
    _url("refs/heads/staging"),
    "https://raw.githubusercontent.com/unicef-drp/country-and-region-metadata-api-db/main/country_region.csv",
    "https://RAW.GITHUBUSERCONTENT.COM/UNICEF-DRP/Country-and-Region-Metadata-API-DB/main/COUNTRY_REGION.CSV",
    "https://github.com/unicef-drp/Country-and-Region-Metadata-API-DB/raw/main/country_region.csv",
    "https://github.com/unicef-drp/Country-and-Region-Metadata-API-DB/blob/main/country_region.csv?raw=true",
    "http://raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/main/country_region.csv#top",
])
def test_every_github_form_is_refused_before_the_allowlist(url):
    _state.configure(dw_url_allowlist=())
    err = _error(url)
    assert isinstance(err, ValueError)
    assert REFUSED in str(err)


def test_the_fix_shows_the_commit_or_a_placeholder():
    _state.configure(dw_url_allowlist=())
    assert 'dw_groupings(ref="<full commit hash>")' in str(_error(_url("main")))
    assert f'dw_groupings(ref="{SHA}")' in str(_error(_url(SHA.upper())))


@pytest.mark.parametrize("url", [
    _url().replace("country_region.csv", "README.md"),
    _url() + ".bak",
    "https://raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata/main/country_region.csv",
    "https://raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB-fork/main/country_region.csv",
    "https://raw.githubusercontent.com/other-org/Country-and-Region-Metadata-API-DB/main/country_region.csv",
])
def test_other_files_and_repositories_are_left_to_the_allowlist(url):
    _state.configure(dw_url_allowlist=())
    err = _error(url)
    assert isinstance(err, PermissionError)
    assert REFUSED not in str(err)
    assert "dw_url_allowlist" in str(err)


def test_the_rule_matches_every_url_dw_groupings_builds():
    refs = {dgm._DEFAULT_REF, *dgm._RELEASES}
    for ref in refs:
        assert dio._is_region_release_url(dgm._url(ref)), ref
