"""dw_create_sector_script / create_dw_sector_script use the deposit's stage
folders, 011_rawdata and 013_wrkdata, as R does since #28.

R's defaults were fixed in #28 (the canonical DW layout has no 011_input or
013_output folder); Python kept the old ones, so a generated Python sector
script read and wrote folders the deposit does not have. Mirror of
r/tests/testthat/test-create-sector-script-dw-paths.R.
"""

from __future__ import annotations

from pathlib import Path

import cso_toolkit as m


def _paths(script: str) -> str:
    return Path(script).read_text(encoding="utf-8")


def test_dw_wrapper_uses_the_deposit_stages(tmp_path):
    p = Path(m.create_dw_sector_script("WASH", "ws", project_root=tmp_path))
    assert p == (tmp_path / "01_dw_prep" / "012_codes" / "ws" / "00_run_ws.py").resolve()
    body = _paths(str(p))
    # Input reads 011_rawdata and output writes 013_wrkdata, not swapped.
    assert "input_folder = Path(projectFolder, '01_dw_prep', '011_rawdata', 'ws')" in body
    assert "output_folder = Path(projectFolder, '01_dw_prep', '013_wrkdata', 'ws')" in body
    assert "011_input" not in body and "013_output" not in body


def test_generic_defaults_are_the_deposit_stages(tmp_path):
    body = _paths(m.dw_create_sector_script("Nutrition", "nt", base_dir=tmp_path))
    assert "input_folder = Path(projectFolder, '01_dw_prep', '011_rawdata', 'nt')" in body
    assert "output_folder = Path(projectFolder, '01_dw_prep', '013_wrkdata', 'nt')" in body
    assert "011_input" not in body and "013_output" not in body


def test_explicit_subpaths_still_win(tmp_path):
    body = _paths(m.dw_create_sector_script("Nutrition", "nt", base_dir=tmp_path,
                                         input_subpath=("in",), output_subpath=("out",)))
    assert "input_folder = Path(projectFolder, 'in', 'nt')" in body
    assert "output_folder = Path(projectFolder, 'out', 'nt')" in body
