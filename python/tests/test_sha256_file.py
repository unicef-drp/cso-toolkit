"""Tests for ``_sha256_file``, the one place the Python toolkit hashes a file.

Python mirror of ``r/tests/testthat/test-dw_sha256_file.R``. R's size switch
(``dw.sha256_read_max``) has no Python counterpart: Python streams the file in
64 KiB blocks whatever its size, so S5 checks the block boundaries instead.
Parity case ``conformance/cases/file_sha256.json`` holds the three languages
to the same digests.
"""

from __future__ import annotations

import ast
import hashlib
import warnings
from pathlib import Path

import pytest

from cso_toolkit import dw_deposit, dw_io, dw_project
from cso_test_helpers import fixture_bytes

sha_file = dw_project._sha256_file
SRC = Path(dw_project.__file__).resolve().parent

EMPTY = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
ABC = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"


def ref(p: Path) -> str:
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()


@pytest.fixture
def fx(tmp_path):
    # The byte files are the shared fixtures the parity case file_sha256 hashes
    # (conformance/fixtures/sha256/); copied, because some tests rename them.
    files = {name: fixture_bytes("sha256", name)
             for name in ("all_bytes.bin", "crlf.csv", "lf.csv", "empty.csv")}
    files["abc.txt"] = b"abc"
    for name, data in files.items():
        (tmp_path / name).write_bytes(data)
    return tmp_path


def test_s1_same_hash_for_binary_crlf_and_empty(fx):
    for name in ("all_bytes.bin", "crlf.csv", "empty.csv"):
        assert sha_file(fx / name) == ref(fx / name), name
    # Known values, so the helper and the reference cannot be wrong together.
    assert sha_file(fx / "empty.csv") == EMPTY
    assert sha_file(fx / "abc.txt") == ABC


def test_s2_text_is_hashed_byte_for_byte(fx):
    assert sha_file(fx / "lf.csv") != sha_file(fx / "crlf.csv")


def test_s3_path_with_space_and_non_ascii(tmp_path):
    p = tmp_path / "educação 2024.csv"
    try:
        p.write_bytes(b"abc")
    except OSError:
        pytest.skip("this file system cannot hold the test's file name")
    assert sha_file(p) == ABC
    assert sha_file(str(p)) == ABC


def test_s4_one_helper():
    # dw_io and dw_deposit import the helper; neither keeps a copy of its own.
    assert dw_io._sha256_file is dw_project._sha256_file
    assert dw_deposit._sha256_file is dw_project._sha256_file


@pytest.mark.parametrize("size", [65535, 65536, 65537, 3 * 65536 + 7])
def test_s5_files_across_block_boundaries(tmp_path, size):
    p = tmp_path / f"block_{size}.bin"
    p.write_bytes(bytes(i % 251 for i in range(size)))
    assert sha_file(p) == ref(p)


def test_s6_missing_file_and_folder_raise(fx):
    with pytest.raises(FileNotFoundError):
        sha_file(fx / "absent.csv")
    with pytest.raises(OSError):      # IsADirectoryError, or PermissionError on Windows
        sha_file(fx)


def test_s7_no_warning_on_local_files(fx):
    with warnings.catch_warnings():
        warnings.simplefilter("error")
        for name in ("all_bytes.bin", "crlf.csv", "empty.csv"):
            sha_file(fx / name)


# ---- the package is held to the helper -------------------------------------

def _hashlib_calls():
    """(module, enclosing function, call) for every hashlib.sha256(...) in python/src."""
    found = []
    for path in sorted(SRC.glob("*.py")):
        tree = ast.parse(path.read_text(encoding="utf-8"))
        for fn in ast.walk(tree):
            if not isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)):
                continue
            for node in ast.walk(fn):
                if (isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute)
                        and node.func.attr == "sha256" and isinstance(node.func.value, ast.Name)
                        and node.func.value.id == "hashlib"):
                    found.append((path.stem, fn.name))
    return found


def test_s8_only_the_helper_hashes_a_file():
    # Every other hashlib.sha256 call hashes bytes already in memory: the
    # line-ending variants of a text file, the vendored files' bytes, the
    # text of a frozen fetch's request, and the parts of an Excel workbook.
    allowed = {("dw_project", "_sha256_file"), ("dw_project", "_sha256_eol_variants"),
               ("cso_toolkit_sync", "_cso_sha256"), ("dw_api", "_request_sha256"),
               ("dw_io", "_content_sha256")}
    assert set(_hashlib_calls()) <= allowed
    defs = [(p.stem, n.name) for p in sorted(SRC.glob("*.py"))
            for n in ast.walk(ast.parse(p.read_text(encoding="utf-8")))
            if isinstance(n, ast.FunctionDef) and n.name == "_sha256_file"]
    assert defs == [("dw_project", "_sha256_file")]
