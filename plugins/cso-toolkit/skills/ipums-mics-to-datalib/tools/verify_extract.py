"""Verify IPUMS MICS extract zips against the IPUMS-side record, then unzip them
with a sha256 per file. Standard library only.

  python -I verify_extract.py fingerprint <zip_dir> [<zip> ...]
      Print, per zip: unit, samples, variables, variable-list fingerprint, zip sha256.
      Use it to compare with the record written when the extract was checked on the
      IPUMS side, and to write the expected table below.

  python -I verify_extract.py verify <zip_dir> --expected <expected.tsv>
      Check every zip named in the table. Writes nothing. Exit 1 on any FAIL.

  python -I verify_extract.py unzip <zip_dir> --expected <expected.tsv> --out <dir>
      Verify, and only if every zip passes, unzip into <dir>/extract/<unit>/ (bytes
      unchanged) and write <dir>/extract/VERIFY_ZIPS.tsv and EXTRACT_RECORD.tsv
      (zip, unit, member, size_bytes, sha256). Refuses if <dir>/extract exists.

expected.tsv (tab-separated, header row):
  zip  unit  samples  variables  fingerprint
  mics_0010.zip  hh  237  583  eefbf3dc8558
`fingerprint` is a prefix (12 hex characters is usual) of the VARIABLE-LIST
FINGERPRINT, not of the zip's sha256:
  sha256(",".join(sorted(lower(v) for v in union of the final `keep` list of every syntax file)))
The zip's own sha256 is recorded in VERIFY_ZIPS.tsv as the new baseline.

Checks per zip: fingerprint prefix, sample count (= .dat count = syntax count),
variable count, every .dat has its syntax file and vice versa, the top-level
mics_00NN.do calls every syntax file, no unexpected members, zip CRC (testzip).

Generalised from the v04 pilot's phase0_verify_extract.py, whose expected values
were hard-coded; the check logic is unchanged.
"""
import csv
import hashlib
import os
import re
import sys
import zipfile

CHUNK = 1 << 20
UNIT_RE = re.compile(r"data/[a-z]{2}\d{4}[a-z]_([a-z]{2})\.dat")


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(CHUNK), b""):
            h.update(b)
    return h.hexdigest()


def detect_unit(names):
    units = {m.group(1) for n in names if (m := UNIT_RE.fullmatch(n))}
    if len(units) != 1:
        raise SystemExit(f"cannot tell the unit of this zip: .dat suffixes {sorted(units)}")
    return units.pop()


def inspect(path, unit=None):
    """Everything the checks need, from one pass over the zip."""
    r = {"zip": os.path.basename(path), "size_bytes": os.path.getsize(path), "sha256": sha256_file(path)}
    z = zipfile.ZipFile(path)
    names = z.namelist()
    unit = unit or detect_unit(names)
    r["unit"] = unit
    dats = {m.group(1) for n in names if (m := re.fullmatch(r"data/(\w+)_" + unit + r"\.dat", n))}
    syns = {m.group(1) for n in names if (m := re.fullmatch(r"syntax/(\w+)_" + unit + r"_mics\.do", n))}
    other = [n for n in names
             if not (n.endswith("/") or re.fullmatch(r"(data/\w+\.dat|syntax/\w+\.do|mics_00\d\d\.do)", n))]
    kept = set()
    for s in syns:
        lines = z.read(f"syntax/{s}_{unit}_mics.do").decode("latin-1").splitlines()
        keep = [x for x in lines if re.match(r"^\s*keep\s", x)]
        kept |= set(keep[-1].split()[1:]) if keep else set()
    top = [n for n in names if re.fullmatch(r"mics_00\d\d\.do", n)]
    called = set(re.findall(r'do "syntax/(\w+)_' + unit + r'_mics\.do"',
                            z.read(top[0]).decode("latin-1"))) if top else set()
    r["varlist_fingerprint"] = hashlib.sha256(",".join(sorted(v.lower() for v in kept)).encode()).hexdigest()
    r.update(n_dat=len(dats), n_syntax=len(syns), pairs_match=dats == syns,
             master_calls_all=bool(top) and called == syns, n_vars=len(kept), unexpected_members=len(other))
    r["crc_ok"] = z.testzip() is None
    return r


def check(r, exp):
    r["fingerprint_ok"] = r["varlist_fingerprint"].startswith(exp["fingerprint"].lower())
    r["unit_ok"] = r["unit"] == exp["unit"]
    r["samples_ok"] = r["n_dat"] == int(exp["samples"]) and r["n_syntax"] == int(exp["samples"])
    r["vars_ok"] = r["n_vars"] == int(exp["variables"])
    r["PASS"] = all([r["fingerprint_ok"], r["unit_ok"], r["samples_ok"], r["vars_ok"], r["pairs_match"],
                     r["master_calls_all"], r["crc_ok"], r["unexpected_members"] == 0])
    return r


def read_expected(path):
    rows = list(csv.DictReader(open(path, encoding="utf-8"), delimiter="\t"))
    need = {"zip", "unit", "samples", "variables", "fingerprint"}
    if not rows or not need <= set(rows[0]):
        raise SystemExit(f"{path}: needs the columns {sorted(need)}")
    for e in rows:
        if len(e["fingerprint"]) < 8:
            raise SystemExit(f"{path}: fingerprint for {e['zip']} is shorter than 8 characters")
    return rows


def cmd_fingerprint(zip_dir, zips):
    zips = zips or sorted(f for f in os.listdir(zip_dir) if re.fullmatch(r"mics_\d+\.zip", f))
    print("zip\tunit\tsamples\tvariables\tfingerprint\tzip_sha256\tcrc_ok\tpairs_match")
    for zn in zips:
        r = inspect(os.path.join(zip_dir, zn))
        print(f"{zn}\t{r['unit']}\t{r['n_dat']}\t{r['n_vars']}\t{r['varlist_fingerprint']}\t{r['sha256']}"
              f"\t{r['crc_ok']}\t{r['pairs_match']}", flush=True)


def cmd_verify(zip_dir, expected):
    rows = []
    listed = {e["zip"] for e in expected}
    extra = sorted(f for f in os.listdir(zip_dir) if re.fullmatch(r"mics_\d+\.zip", f) and f not in listed)
    if extra:
        print(f"note: IPUMS MICS zips in the folder but not in the expected table (not used): {', '.join(extra)}")
    for e in expected:
        p = os.path.join(zip_dir, e["zip"])
        if not os.path.isfile(p):
            raise SystemExit(f"MISSING: {p}")
        r = check(inspect(p, e["unit"]), e)
        rows.append(r)
        print(f"{e['zip']} {r['unit']}: dat={r['n_dat']} syntax={r['n_syntax']} vars={r['n_vars']} "
              f"fingerprint={r['varlist_fingerprint'][:12]} zip_sha={r['sha256'][:12]} crc={r['crc_ok']} "
              f"-> {'PASS' if r['PASS'] else 'FAIL'}", flush=True)
    bad = [r for r in rows if not r["PASS"]]
    for r in bad:
        print("FAIL detail:", r)
    return rows, not bad


def cmd_unzip(zip_dir, expected, out_dir):
    ext = os.path.join(out_dir, "extract")
    if os.path.exists(ext):
        raise SystemExit(f"REFUSED: {ext} already exists")
    rows, ok = cmd_verify(zip_dir, expected)
    if not ok:
        raise SystemExit(1)
    os.makedirs(ext)
    with open(os.path.join(ext, "VERIFY_ZIPS.tsv"), "w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=list(rows[0]), delimiter="\t")
        w.writeheader()
        w.writerows(rows)
    n = 0
    with open(os.path.join(ext, "EXTRACT_RECORD.tsv"), "w", newline="", encoding="utf-8") as rec:
        rw = csv.writer(rec, delimiter="\t")
        rw.writerow(["zip", "unit", "member", "size_bytes", "sha256"])
        for e in expected:
            z = zipfile.ZipFile(os.path.join(zip_dir, e["zip"]))
            for info in z.infolist():
                if info.is_dir():
                    continue
                dest = os.path.join(ext, e["unit"], *info.filename.split("/"))
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                h = hashlib.sha256()
                size = 0
                with z.open(info) as src, open(dest + ".part", "wb") as dst:  # z.open checks CRC at EOF
                    for b in iter(lambda: src.read(CHUNK), b""):
                        h.update(b)
                        dst.write(b)
                        size += len(b)
                if size != info.file_size:
                    raise SystemExit(f"SIZE MISMATCH {e['zip']}:{info.filename}")
                os.replace(dest + ".part", dest)
                rw.writerow([e["zip"], e["unit"], info.filename, size, h.hexdigest()])
                n += 1
            print(f"extracted {e['zip']} -> extract/{e['unit']}/", flush=True)
    print(f"done: {n} files extracted and hashed")


def main(argv):
    if len(argv) < 2 or argv[0] not in ("fingerprint", "verify", "unzip"):
        raise SystemExit(__doc__)
    cmd, zip_dir, rest = argv[0], argv[1], argv[2:]

    def opt(name):
        if name in rest:
            k = rest.index(name)
            v = rest[k + 1]
            del rest[k:k + 2]
            return v
        return None

    exp_path, out_dir = opt("--expected"), opt("--out")
    if cmd == "fingerprint":
        cmd_fingerprint(zip_dir, rest)
        return
    if not exp_path:
        raise SystemExit(f"{cmd} needs --expected <expected.tsv>")
    expected = read_expected(exp_path)
    if cmd == "verify":
        _, ok = cmd_verify(zip_dir, expected)
        print("all PASS; nothing written" if ok else "FAIL")
        raise SystemExit(0 if ok else 1)
    if not out_dir:
        raise SystemExit("unzip needs --out <dir>")
    cmd_unzip(zip_dir, expected, out_dir)


if __name__ == "__main__":
    main(sys.argv[1:])
