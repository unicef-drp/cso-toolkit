"""Vendor a pinned copy of the cso-toolkit Stata files the build needs, with a
checksum record, or verify such a copy. Standard library only (calls git).

  python -I vendor_cso_toolkit.py fetch --clone <cso-toolkit clone> --rev <commit|tag> --out <dir>
      Writes the files from <rev>:stata/src/ into <dir>, bytes unchanged, and
      <dir>/VENDOR.tsv (file, sha256, source = unicef-drp/cso-toolkit@<full sha>:stata/src/<file>).
      Refuses to replace a file that is already there with different bytes.
  python -I vendor_cso_toolkit.py verify --dir <dir>
      Re-hashes every file listed in <dir>/VENDOR.tsv. Exit 1 on any mismatch or missing file.

The default file set is what ipumsmics and its generated build files call:
dw_save (+ its Python side _dw_py / dw_stata_helpers.py, and dw_collaboration,
which dw_save calls) and dw_mkdir, with their help files. Pass --files to change it.
Read the clone with `git show`, so its checked-out branch does not matter and is
never switched.
"""
import csv
import hashlib
import os
import subprocess
import sys

DEFAULT = ["_dw_py.ado", "dw_collaboration.ado", "dw_collaboration.sthlp", "dw_mkdir.ado",
           "dw_mkdir.sthlp", "dw_save.ado", "dw_save.sthlp", "dw_stata_helpers.py", "README.md"]


def git(clone, *args, binary=False):
    p = subprocess.run(["git", "-C", clone, *args], capture_output=True)
    if p.returncode != 0:
        raise SystemExit(f"git {' '.join(args)} failed: {p.stderr.decode(errors='replace').strip()}")
    return p.stdout if binary else p.stdout.decode().strip()


def fetch(clone, rev, out, files):
    sha = git(clone, "rev-parse", "--verify", rev + "^{commit}")
    os.makedirs(out, exist_ok=True)
    rows = []
    for f in files:
        data = git(clone, "show", f"{sha}:stata/src/{f}", binary=True)
        dest = os.path.join(out, f)
        if os.path.exists(dest) and open(dest, "rb").read() != data:
            raise SystemExit(f"REFUSED: {dest} exists with different bytes; vendor into an empty folder")
        with open(dest, "wb") as fh:
            fh.write(data)
        rows.append([f, hashlib.sha256(data).hexdigest(), f"unicef-drp/cso-toolkit@{sha}:stata/src/{f}"])
        print(f"  {f}  {rows[-1][1][:12]}")
    with open(os.path.join(out, "VENDOR.tsv"), "w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh, delimiter="\t", lineterminator="\n")
        w.writerow(["file", "sha256", "source"])
        w.writerows(rows)
    print(f"vendored {len(rows)} files from cso-toolkit@{sha[:7]} into {out} (VENDOR.tsv written)")


def verify(d):
    # VENDOR_cso-toolkit.tsv: the name the v04 build gave the record in _reference/.../ado
    rec = next((os.path.join(d, n) for n in ("VENDOR.tsv", "VENDOR_cso-toolkit.tsv")
                if os.path.isfile(os.path.join(d, n))), None)
    if rec is None:
        raise SystemExit(f"no VENDOR.tsv in {d}")
    bad = 0
    for r in csv.DictReader(open(rec, encoding="utf-8"), delimiter="\t"):
        p = os.path.join(d, r["file"])
        got = hashlib.sha256(open(p, "rb").read()).hexdigest() if os.path.isfile(p) else "missing"
        ok = got == r["sha256"]
        bad += not ok
        print(f"{'ok  ' if ok else 'FAIL'}  {r['file']}  {r['source']}")
    print("all files match VENDOR.tsv" if not bad else f"{bad} file(s) do not match VENDOR.tsv")
    raise SystemExit(1 if bad else 0)


def main(argv):
    if not argv or argv[0] not in ("fetch", "verify"):
        raise SystemExit(__doc__)
    cmd, rest = argv[0], argv[1:]

    def opt(name, required=True):
        if name in rest:
            return rest[rest.index(name) + 1]
        if required:
            raise SystemExit(f"{cmd} needs {name}")
        return None

    if cmd == "verify":
        verify(opt("--dir"))
    files = DEFAULT
    if "--files" in rest:
        files = rest[rest.index("--files") + 1:]
        files = files[:next((i for i, x in enumerate(files) if x.startswith("--")), len(files))]
    fetch(opt("--clone"), opt("--rev"), opt("--out"), files)


if __name__ == "__main__":
    main(sys.argv[1:])
