"""Check the outputs of an ipumsmics build in a datalib-layout root. Standard library only.

  python -I check_build.py <root> --vintage v04 [SURVEY ...]
                           [--prev-root <root> --prev-vintage v03]
                           [--baseline <dir>] [--snapshot <dir>] [--out report.tsv]

With no SURVEY, every <ISO>/<S>/<S>_v01_M_<vintage>_A_IPUMS folder under <root> is checked.
For every output <S>_v01_M_<vintage>_A_IPUMS_<unit>:
  - reverse check, recomputed: each IPUMS section of the build file equals its syntax file in
    Programs/ipums_syntax/ with only the recorded using line changed (the stored
    reverse_check value is not trusted);
  - the build log Doc/build/<name>.log holds IPUMSMICS_BUILD_OK <name>;
  - the .dta has a dw_save sidecar whose sha256 matches the file, and a datasignature;
  - sidecar rows = the sum of the .dat records in the generator record, and the .dta
    header agrees with the sidecar on rows and columns;
  - the sidecar's idvars are the unit's id variables.
--prev-root/--prev-vintage: rows and variable names against the previous vintage's file
  (read from the .dta header). A difference is reported, not failed: it needs a reason.
--baseline <dir>: compare each datasignature with a saved sidecar <dir>/<name>.dta.provenance.json
  (or <name>.run1.json). The determinism gate: same datasignature; sha256 is expected to
  differ because Stata stamps the save time into the file. A missing baseline fails.
Works on a build root (cso-toolkit records beside the files) and on a deposited library, where
each record sits under "build" in a datalib-provenance/1 sidecar.
--snapshot <dir>: copy the current sidecars into <dir> (to use as a baseline before a rebuild).
Never prints data values. Exit 1 if any output fails a check.

Generalised from the v04 pilot's pilot_check.py (vintage v04/v03 and pyreadstat were
hard-wired there; the .dta header is now read with the standard library).
"""
import glob
import hashlib
import json
import os
import re
import shutil
import struct
import sys

IDVARS = {"hh": "sample serial", "hl": "sample serial lineno", "wm": "sample serial linewm",
          "ch": "sample serial linech", "fs": "sample serial linech", "mn": "sample serial linemn",
          "bh": "sample serial linewm linenobh"}


def sha(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def dta_header(path):
    """(rows, [variable names]) from a Stata .dta header: formats 113-115 and 117-119."""
    with open(path, "rb") as f:
        head = f.read(64)
        if head.startswith(b"<stata_dta>"):
            rel = int(re.search(rb"<release>(\d+)</release>", head).group(1))
            f.seek(0)
            buf = f.read(1024)
            bo = "<" if b"<byteorder>LSF" in buf else ">"
            k0 = buf.index(b"<K>") + 3
            kfmt, nfmt = ("I", "Q") if rel == 119 else ("H", "Q" if rel == 118 else "I")
            K = struct.unpack(bo + kfmt, buf[k0:k0 + struct.calcsize(kfmt)])[0]
            n0 = buf.index(b"<N>") + 3
            N = struct.unpack(bo + nfmt, buf[n0:n0 + struct.calcsize(nfmt)])[0]
            m0 = buf.index(b"<map>") + 5
            f.seek(m0)
            offsets = struct.unpack(bo + "14Q", f.read(14 * 8))
            width = 33 if rel == 117 else 129
            f.seek(offsets[3] + len(b"<varnames>"))
            raw = f.read(K * width)
            names = [raw[i * width:(i + 1) * width].split(b"\0", 1)[0].decode("utf-8", "replace") for i in range(K)]
            return N, names
        rel = head[0]
        if rel not in (113, 114, 115):
            raise ValueError(f"{path}: unsupported .dta format {rel}")
        bo = ">" if head[1] == 1 else "<"
        K, N = struct.unpack(bo + "HI", head[4:10])
        f.seek(10 + 81 + 18 + K)
        raw = f.read(K * 33)
        names = [raw[i * 33:(i + 1) * 33].split(b"\0", 1)[0].decode("latin-1") for i in range(K)]
        return N, names


def record(path):
    """A build record: the file itself, or its "build" key once deposited (datalib-provenance/1)."""
    d = json.load(open(path, encoding="utf-8"))
    if d.get("schema") == "datalib-provenance/1":
        if not isinstance(d.get("build"), dict):
            raise KeyError("build")
        b = dict(d["build"])
        b.setdefault("sha256", d.get("sha256"))
        b["_library_sha256"] = d.get("sha256")
        return b
    return d


def reverse_check(gen, adir, g):
    """Recompute the generator's check: each BEGIN/END IPUMS section equals its syntax file with
    only the recorded using line changed."""
    lines = open(gen, encoding="latin-1", newline="").read().split("\n")
    for s in g["samples"]:
        fn = os.path.basename(s["ipums_syntax"])
        try:
            i0 = lines.index(f"* ==== BEGIN IPUMS {fn} ====")
            i1 = lines.index(f"* ==== END IPUMS {fn} ====", i0)
        except ValueError:
            return f"no section for {fn}"
        orig_p = os.path.join(adir, "Programs", "ipums_syntax", fn)
        if not os.path.exists(orig_p):
            return f"no syntax file {fn}"
        orig = open(orig_p, encoding="latin-1", newline="").read()
        if orig.count(s["changed_line_from"]) != 1:
            return f"{fn}: using line not found exactly once"
        want = orig.replace(s["changed_line_from"], s["changed_line_to"])
        got = "\n".join(lines[i0 + 1:i1])
        if got != want.rstrip("\n") and got + "\n" != want:
            return f"{fn}: section differs from the syntax file"
    return "passed"


def outputs(root, vintage, surveys):
    if not surveys:
        surveys = sorted(os.path.basename(os.path.dirname(p))
                         for p in glob.glob(os.path.join(root, "*", "*", f"*_v01_M_{vintage}_A_IPUMS")))
    for S in surveys:
        adapt = f"{S}_v01_M_{vintage}_A_IPUMS"
        adir = os.path.join(root, S[:3], S, adapt)
        for gen in sorted(glob.glob(os.path.join(adir, "Programs", f"{adapt}_??.do"))):
            yield S, gen[-5:-3], adapt, adir, gen


def main(argv):
    args = list(argv)

    def opt(name):
        if name in args:
            k = args.index(name)
            v = args[k + 1]
            del args[k:k + 2]
            return v
        return None

    vintage, prev_root, prev_v = opt("--vintage"), opt("--prev-root"), opt("--prev-vintage")
    baseline, snapshot, out = opt("--baseline"), opt("--snapshot"), opt("--out")
    if not args or not vintage:
        raise SystemExit(__doc__)
    if bool(prev_root) != bool(prev_v):
        raise SystemExit("--prev-root and --prev-vintage go together")
    root, surveys = args[0], args[1:]
    if snapshot:
        os.makedirs(snapshot, exist_ok=True)

    cols = ["survey", "unit", "samples", "reverse_check", "log_ok", "rows", "dat_records", "rows_ok",
            "cols", "header_ok", "idvars_ok", "sidecar_sha_ok", "datasignature", "baseline_sig"]
    if prev_root:
        cols += [f"{prev_v}_rows", f"{prev_v}_cols", "vars_added", "vars_dropped"]
    lines = ["\t".join(cols)]
    bad = n = 0
    for S, u, adapt, adir, gen in outputs(root, vintage, surveys):
        n += 1
        name = f"{adapt}_{u}"
        r = dict.fromkeys(cols, "")
        r.update(survey=S, unit=u)
        try:
            g = record(gen + ".provenance.json")
            r["samples"] = ",".join(s["stem"] for s in g["samples"])
            r["reverse_check"] = reverse_check(gen, adir, g)
            recs = sum(int(s["records"]) for s in g["samples"])
        except (OSError, ValueError, KeyError) as e:
            r["reverse_check"], recs = f"no generator record ({type(e).__name__})", None
        r["dat_records"] = recs
        log = os.path.join(adir, "Doc", "build", f"{name}.log")
        r["log_ok"] = os.path.exists(log) and f"IPUMSMICS_BUILD_OK {name}" in open(
            log, encoding="utf-8", errors="replace").read()
        dta = os.path.join(adir, "Data", "Stata", f"{name}.dta")
        side = dta + ".provenance.json"
        sc = None
        if os.path.exists(side) and os.path.exists(dta):
            try:
                sc = record(side)
            except ValueError:
                r["sidecar_sha_ok"] = "sidecar is not valid JSON"
            except KeyError:
                r["sidecar_sha_ok"] = "library sidecar has no build record"
        else:
            r["sidecar_sha_ok"] = "no .dta or no sidecar"
        if sc:
            r["sidecar_sha_ok"] = sc.get("sha256") == sha(dta)
            r["datasignature"] = sc.get("datasignature", "")
            r["rows"], r["cols"] = sc.get("schema", {}).get("rows"), sc.get("schema", {}).get("cols")
            r["idvars_ok"] = sc.get("idvars", "").split() == IDVARS[u].split()
            try:
                hn, hv = dta_header(dta)
                r["header_ok"] = hn == r["rows"] and len(hv) == r["cols"]
            except (ValueError, struct.error, AttributeError) as e:
                r["header_ok"], hv = f"unreadable ({e})", None
            if snapshot:
                shutil.copy2(side, os.path.join(snapshot, os.path.basename(side)))
            if baseline:
                b = next((p for p in (os.path.join(baseline, f"{name}.dta.provenance.json"),
                                      os.path.join(baseline, f"{name}.run1.json")) if os.path.exists(p)), None)
                if b:
                    bsc = json.load(open(b, encoding="utf-8"))
                    r["baseline_sig"] = "same" if bsc.get("datasignature") == r["datasignature"] else "DIFFERENT"
                else:
                    r["baseline_sig"] = "NO BASELINE"
            if prev_root and hv is not None:
                pdta = os.path.join(prev_root, S[:3], S, f"{S}_v01_M_{prev_v}_A_IPUMS", "Data", "Stata",
                                    f"{S}_v01_M_{prev_v}_A_IPUMS_{u}.dta")
                if os.path.exists(pdta):
                    try:
                        pn, pv = dta_header(pdta)
                        a, b2 = {c.lower() for c in hv}, {c.lower() for c in pv}
                        r.update({f"{prev_v}_rows": pn, f"{prev_v}_cols": len(pv),
                                  "vars_added": len(a - b2), "vars_dropped": len(b2 - a)})
                    except (ValueError, struct.error, AttributeError) as e:
                        r[f"{prev_v}_rows"] = f"unreadable ({e})"
                else:
                    r[f"{prev_v}_rows"] = "none"
        r["rows_ok"] = recs is not None and r["rows"] == recs
        ok = (r["reverse_check"] == "passed" and r["log_ok"] is True and r["rows_ok"] and r["header_ok"] is True
              and r["idvars_ok"] is True and r["sidecar_sha_ok"] is True and r["datasignature"]
              and r["baseline_sig"] in ("", "same"))
        bad += not ok
        lines.append("\t".join(str(r[c]) for c in cols))
    text = "\n".join(lines) + "\n"
    if out:
        open(out, "w", encoding="utf-8", newline="\n").write(text)
    sys.stdout.write(text)
    print(f"# {n} output(s) checked, {bad} failing a check", file=sys.stderr)
    raise SystemExit(1 if bad or not n else 0)


if __name__ == "__main__":
    main(sys.argv[1:])
