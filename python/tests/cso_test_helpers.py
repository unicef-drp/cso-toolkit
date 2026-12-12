"""Helpers the test files share: git in a test repository and the shared fixtures.

pytest puts this folder on sys.path (python/tests has no __init__.py), so a
test file imports them with ``from cso_test_helpers import git, fixture_path``.
The module name is long on purpose: tools/check runs several test folders in
one pytest session, and a short name such as ``helpers`` could collide.
Mirror: r/tests/testthat/helper-git.R, r/tests/testthat/helper-fixtures.R,
stata/tests/_helpers.do.
"""
from __future__ import annotations

import subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
# The shared synthetic fixtures; conformance/fixtures/manifest.json says what
# each one is for. R reads a copy (tools/sync_fixtures.py); Python reads these.
FIXTURES = REPO / "conformance" / "fixtures"


def git(d: Path, *args: str) -> str:
    """git -C <d> <args>, with a fixed identity and no line-ending conversion.

    A test's commits are then the same on every machine. Fails the test with
    git's message when git fails; returns its output, stripped, otherwise.
    """
    res = subprocess.run(["git", "-C", str(d), "-c", "user.name=test",
                          "-c", "user.email=test@example.org", "-c", "core.autocrlf=false",
                          *args], capture_output=True, text=True)
    assert res.returncode == 0, res.stderr
    return res.stdout.strip()


def fixture_path(*parts: str) -> Path:
    """Path to a shared fixture. A missing fixture is an error, never a skip."""
    p = FIXTURES.joinpath(*parts)
    if not p.exists():
        raise FileNotFoundError(f"fixture not found: {'/'.join(parts)} (looked in {FIXTURES})")
    return p


def fixture_bytes(*parts: str) -> bytes:
    """The bytes of a shared fixture, as written."""
    return fixture_path(*parts).read_bytes()
