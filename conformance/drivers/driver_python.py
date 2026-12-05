#!/usr/bin/env python3
# =====================================================================
# Parity certificate driver -- Python
# ---------------------------------------------------------------------
# Runs the parity cases Python implements against the toolkit in this
# working tree (python/src copied in as `cso_toolkit`, never an installed
# package) and writes one output per case into <out_dir>: <id>.csv (kind
# "values") or <id>.json (kind "json"); a case that crashes writes
# <id>.error.txt. Mirror of driver_r.R.
#
# Usage: python conformance/drivers/driver_python.py \
#          <case_ids,comma,separated> <fixtures_dir> <out_dir>
# =====================================================================
from __future__ import annotations

import hashlib
import importlib
import json
import logging
import os
import shutil
import sys
import tempfile
import traceback
import warnings
from pathlib import Path

REPO = Path(os.environ.get("CERT_REPO", ".")).resolve()


def _bootstrap() -> Path:
    """Import python/src of this tree as cso_toolkit, ahead of any install."""
    tmp = Path(tempfile.mkdtemp(prefix="cso_cert_pypkg_"))
    shutil.copytree(REPO / "python" / "src", tmp / "cso_toolkit")
    sys.path.insert(0, str(tmp))
    return tmp


PKG_ROOT = _bootstrap()
import pandas as pd  # noqa: E402

import cso_toolkit as m  # noqa: E402
from cso_toolkit import _state as state  # noqa: E402

sync = importlib.import_module("cso_toolkit.cso_toolkit_sync")
logging.disable(logging.CRITICAL)
warnings.simplefilter("ignore")

case_ids = sys.argv[1].split(",")
fix_dir = Path(sys.argv[2]).resolve()
out_dir = Path(sys.argv[3]).resolve()
work = out_dir / "_work"
work.mkdir(parents=True, exist_ok=True)


def fx(name: str) -> str:
    return str(fix_dir / name)


def out_csv(df: pd.DataFrame, cid: str) -> None:
    df.to_csv(out_dir / f"{cid}.csv", index=False, encoding="utf-8")


def out_json(obj, cid: str) -> None:
    (out_dir / f"{cid}.json").write_text(json.dumps(obj, indent=2, ensure_ascii=False),
                                         encoding="utf-8")


def is_envelope(e: BaseException) -> bool:
    return str(e).startswith("[cso_toolkit.")


def plain() -> None:
    """A plain local session: no dw_mode, so no mirror pre-flight, no reviewer lock."""
    state.configure(dw_mode=None, dw_apis_allowed=None, teamsWrkDataCanonical=None,
                    teamsRawDataCanonical=None, teamsFolderCanonical=None,
                    dw_z_available=False, dw_collaboration_model="single-producer",
                    dw_session_start="2000-01-01T00:00:00+0000")


def roundtrip(fixture: str, ext: str, cid: str) -> None:
    plain()
    x = m.dw_use(fx(fixture))
    p = work / f"{cid}.{ext}"
    m.dw_save(x, path=str(p), overwrite=True, provenance=False)
    out_csv(m.dw_use(str(p)), cid)


def save_isid_duplicate(cid: str) -> None:
    plain()
    x = m.dw_use(fx("duplicate_keys.csv"))
    p = work / f"{cid}.csv"
    err = None
    try:
        m.dw_save(x, path=str(p), isid=["REF_AREA", "TIME_PERIOD"], overwrite=True,
                  provenance=False)
    except Exception as e:  # noqa: BLE001
        err = e
    out_json({"error": err is not None, "envelope": err is not None and is_envelope(err),
              "file_written": p.exists()}, cid)


def reviewer_refuses_api(cid: str) -> None:
    d = work / cid
    d.mkdir(exist_ok=True)
    state.configure(dw_mode="reviewer", dw_apis_allowed=False, teamsRawData=str(d),
                    teamsRawDataCanonical=str(d))
    err = None
    try:
        m.dw_api_fetch("csv", cache_key="never_cached", url="https://example.org/x.csv")
    except Exception as e:  # noqa: BLE001
        err = e
    plain()
    out_json({"refused": err is not None, "envelope": err is not None and is_envelope(err)}, cid)


def provenance_sidecar(cid: str) -> None:
    plain()
    x = m.dw_use(fx("indicators.csv"))
    p = work / f"{cid}.csv"
    m.dw_save(x, path=str(p), overwrite=True, provenance=True)
    sc = Path(str(p) + ".provenance.json")
    prov = json.loads(sc.read_text(encoding="utf-8")) if sc.exists() else {}
    req = ["path", "written_at", "user", "dw_mode", "sha256", "schema"]
    schema = prov.get("schema") or {}
    out_json({"sidecar": sc.exists(),
              "missing_keys": [k for k in req if k not in prov],
              "sha256_matches": prov.get("sha256") == hashlib.sha256(p.read_bytes()).hexdigest(),
              "rows": schema.get("rows"), "cols": schema.get("cols")}, cid)


def compare_counts(cid: str) -> None:
    plain()
    ref = m.dw_use(fx("compare_reference.csv"))
    cur = m.dw_use(fx("compare_current.csv"))
    r = m.dw_compare(cur, ref, by=["REF_AREA", "TIME_PERIOD"], value_cols=["OBS_VALUE"],
                     numeric_value_cols=["OBS_VALUE"], tol=1e-6)
    s = r["summary"].iloc[0] if isinstance(r, dict) else r.summary.iloc[0]
    out_json({"added": int(s["added"]), "removed": int(s["removed"]),
              "changed": int(s["changed"])}, cid)


def aggregate_weighted_mean(cid: str) -> None:
    plain()
    x = m.dw_use(fx("aggregate_input.csv"))
    a = m.aggregate_data_v2(x, value="value", weight="weight", by=["Region_Code"],
                            method="weighted_mean", global_=True, global_label="WORLD")
    out_csv(a, cid)


def aggregate_total(cid: str) -> None:
    plain()
    x = m.dw_use(fx("aggregate_total_input.csv"))
    a = m.aggregate_data_v2(x, value="value", weight="weight", by=["Region_Code"],
                            method="total", global_=True, global_label="WORLD")
    out_csv(a, cid)


def version_compare(cid: str) -> None:
    case = json.loads((REPO / "conformance" / "cases" / f"{cid}.json").read_text(encoding="utf-8"))
    out_json({"behind": [sync._cso_version_behind(a, b) for a, b in case["pairs"]]}, cid)


def config_user_block(cid: str) -> None:
    import subprocess
    case = json.loads((REPO / "conformance" / "cases" / f"{cid}.json").read_text(encoding="utf-8"))
    d = work / cid
    (d / "repo" / ".git").mkdir(parents=True, exist_ok=True)
    profile = Path(m.create_profile(case["project"], output_path=d / "repo"))
    modes = []
    for i, f in enumerate(case["fixtures"], start=1):
        home = d / f"home{i}"
        (home / ".config").mkdir(parents=True, exist_ok=True)
        shutil.copyfile(fx(f), home / ".config" / "user_config.yml")
        env = dict(os.environ, USERNAME=case["user"], USER=case["user"], USERPROFILE=str(home),
                   PYTHONPATH=str(PKG_ROOT) + os.pathsep + os.environ.get("PYTHONPATH", ""))
        code = (f"exec(compile(open({str(profile)!r}, encoding='utf-8').read(), 'profile', 'exec'));"
                "print(f'MODE={dw_mode}')")
        res = subprocess.run([sys.executable, "-c", code], cwd=d / "repo", env=env,
                             capture_output=True, text=True)
        hit = [ln for ln in res.stdout.splitlines() if ln.startswith("MODE=")]
        modes.append(hit[0][len("MODE="):] if res.returncode == 0 and hit else None)
    out_json({"modes": modes}, cid)


def compare_diagnose(cid: str) -> None:
    plain()
    ref = m.dw_use(fx("compare_reference.csv"))
    cur = m.dw_use(fx("compare_current.csv"))
    p = m.dw_compare(cur, ref, by=["REF_AREA", "TIME_PERIOD"], value_cols=["OBS_VALUE"],
                     numeric_value_cols=["OBS_VALUE"], tol=1e-6, diagnose=True)["profile"]
    mag = p["magnitude"].set_index("column")
    def vals(df):
        return df.loc[df["key"] == "REF_AREA", "value"].tolist()
    out_json({"columns": p["columns"]["column"].tolist(),
              "n_changed": [int(x) for x in p["columns"]["n_changed"]],
              "rel_q50": float(mag.loc["OBS_VALUE", "rel_q50"]),
              "keys": vals(p["keys"]), "added": vals(p["added"]), "removed": vals(p["removed"])}, cid)


def compare_same_file(cid: str) -> None:
    plain()
    p = fx("compare_reference.csv")
    err = None
    try:
        m.dw_compare(p, p, by=["REF_AREA", "TIME_PERIOD"])
    except Exception as e:  # noqa: BLE001
        err = e
    out_json({"refused": err is not None, "envelope": err is not None and is_envelope(err)}, cid)


def deposit_fetch_inputs(cid: str) -> None:
    plain()
    local = work / cid / "local"
    shutil.rmtree(local, ignore_errors=True)
    mf = m.dw_fetch_inputs(local, "inputs", pattern=r"_20(23|24|25)\.csv$",
                           teams_root=str(fix_dir / "deposit" / "teams"), z_root=None,
                           verbose=False)
    out_csv(mf[["file", "sha256", "origin", "teams", "z"]], cid)


def provenance_diff_status(cid: str) -> None:
    plain()
    d = work / cid
    d.mkdir(parents=True, exist_ok=True)
    p = d / "out.csv"
    for f in (p, Path(str(p) + ".provenance.json")):
        f.unlink(missing_ok=True)

    def inp(files, shas):
        return pd.DataFrame({"file": files, "sha256": shas})

    def run(df, inputs):
        meta = {"title": "parity"}
        if inputs is not None:
            meta["inputs"] = inputs
        m.dw_save(df, path=str(p), metadata=meta, overwrite=True)

    df1 = pd.DataFrame({"k": ["x", "y"], "v": [1.0, 2.0]})
    in1 = inp(["a.csv", "b.csv"], ["aaa", "bbb"])
    st = []
    run(df1, in1)
    st.append(m.dw_provenance_diff(None, p, verbose=False)["status"])
    prev = m.dw_read_provenance(p, verbose=False)
    run(df1, in1)
    st.append(m.dw_provenance_diff(prev, p, verbose=False)["status"])
    prev = m.dw_read_provenance(p, verbose=False)
    run(df1.assign(v=df1["v"] * 10), in1)
    st.append(m.dw_provenance_diff(prev, p, warn=False, verbose=False)["status"])
    prev = m.dw_read_provenance(p, verbose=False)
    run(df1, inp(["a.csv", "c.csv"], ["aaa2", "ccc"]))
    r4 = m.dw_provenance_diff(prev, p, verbose=False)
    st.append(r4["status"])
    prev = m.dw_read_provenance(p, verbose=False)
    run(df1, None)
    st.append(m.dw_provenance_diff(prev, p, verbose=False)["status"])
    out_json({"statuses": st, "inputs_added": r4["inputs_added"],
              "inputs_removed": r4["inputs_removed"], "inputs_changed": r4["inputs_changed"]}, cid)


def collab_out_of_band(cid: str) -> None:
    plain()
    state.configure(dw_collaboration_model="multi-producer",
                    dw_session_start="2999-01-01T00:00:00+0000")
    old = os.environ.get("USERNAME")
    os.environ["USERNAME"] = "certify"
    try:
        p = work / f"{cid}.csv"
        for f in (p, Path(str(p) + ".provenance.json")):
            f.unlink(missing_ok=True)
        m.dw_save(pd.DataFrame({"a": [1, 2]}), path=str(p), overwrite=True)
        with open(p, "a", encoding="utf-8") as fh:
            fh.write("9\n")                                # changed without dw_save()
        err = None
        try:
            m.dw_save(pd.DataFrame({"a": [5]}), path=str(p), overwrite=True)
        except Exception as e:  # noqa: BLE001
            err = e
        m.dw_save(pd.DataFrame({"a": [5]}), path=str(p), overwrite=True, takeover=True)
        back = m.dw_use(str(p))
        out_json({"blocked": err is not None, "envelope": err is not None and is_envelope(err),
                  "takeover_written": len(back) == 1 and int(back["a"].iloc[0]) == 5}, cid)
    finally:
        if old is None:
            os.environ.pop("USERNAME", None)
        else:
            os.environ["USERNAME"] = old
        plain()


def stage_lifecycle(cid: str) -> None:
    import re
    import time
    d = work / cid
    shutil.rmtree(d, ignore_errors=True)
    teams, z, sb = d / "teams", d / "z", d / "sandbox"
    rel = Path("nt") / "regions.csv"
    for r in (teams, z, sb):
        (r / "nt").mkdir(parents=True, exist_ok=True)

    def put(root: Path, lines: list, f: Path = rel) -> None:
        (root / f).write_text("\n".join(lines) + "\n", encoding="utf-8")

    def sha(p: Path) -> str:
        return hashlib.sha256(Path(p).read_bytes()).hexdigest()

    put(teams, ["id,value", "AFG,1"])
    put(z, ["id,value", "AFG,1"])
    state.configure(dw_mode="reviewer", teamsRawData=str(sb), teamsWrkData=str(sb),
                    teamsFolder=str(sb), teamsRawDataCanonical=str(teams),
                    teamsWrkDataCanonical=str(teams), teamsFolderCanonical=str(teams),
                    dwZDrive=str(z), dw_z_available=True)
    try:
        sbp = sb / rel
        scp = Path(str(sbp) + ".staged.json")
        out = m.dw_stage(str(teams / rel))                 # canonical input -> sandbox
        sc = json.loads(scp.read_text(encoding="utf-8"))
        sc_sha_ok = sc.get("sha256") == sha(z / rel)
        mt = sbp.stat().st_mtime
        time.sleep(1.1)
        m.dw_stage(str(sbp))
        second_copied = sbp.stat().st_mtime != mt
        sbp.write_text("id,value\nXXX,9\n", encoding="utf-8")   # tampered sandbox
        e_drift = None
        try:
            m.dw_stage(str(sbp))
        except Exception as e:  # noqa: BLE001
            e_drift = e
        m.dw_stage(str(sbp), overwrite=True)
        restored = sha(sbp) == sha(teams / rel)
        time.sleep(1.1)
        put(teams, ["id,value", "AFG,9"])
        put(z, ["id,value", "AFG,9"])
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            m.dw_stage(str(sbp))
        w = next((str(x.message) for x in caught), None)
        rel2 = Path("nt") / "other.csv"
        put(teams, ["id", "A"], rel2)
        put(z, ["id", "B"], rel2)
        e_mirror = None
        try:
            m.dw_stage(str(sb / rel2))
        except Exception as e:  # noqa: BLE001
            e_mirror = e
        norm = m.dw_io._normalize
        out_json({
            "returns_sandbox": norm(out) == norm(sbp),
            "sidecar_keys": sorted(sc), "sidecar_type": sc.get("type"),
            "source_root": sc.get("source_root"),
            "sidecar_sha_matches": sc_sha_ok,
            "mtime_format_ok": bool(re.match(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d{4}$",
                                             sc.get("mtime") or "")),
            "second_call_copied": second_copied,
            "drift_stops": e_drift is not None and "SANDBOX DRIFT" in str(e_drift),
            "overwrite_restores": restored,
            "upstream_warns": w is not None and "UPSTREAM CHANGED" in w,
            "upstream_recopied": sha(sbp) == sha(teams / rel),
            "mirrors_disagree_stops": e_mirror is not None
            and "CANONICAL INTEGRITY" in str(e_mirror),
            "envelope": e_drift is not None and is_envelope(e_drift),
        }, cid)
    finally:
        state.configure(teamsRawData=None, teamsWrkData=None, teamsFolder=None, dwZDrive=None)
        plain()


def file_sha256(cid: str) -> None:
    from cso_toolkit.dw_project import _sha256_file
    d = Path(fx("sha256"))

    def errs(p: Path) -> bool:
        try:
            _sha256_file(p)
        except OSError:
            return True
        return False

    out_json({"all_bytes": _sha256_file(d / "all_bytes.bin"), "crlf": _sha256_file(d / "crlf.csv"),
              "lf": _sha256_file(d / "lf.csv"), "empty": _sha256_file(d / "empty.csv"),
              "missing_error": errs(d / "absent.csv"), "folder_error": errs(d)}, cid)


def save_line_endings(cid: str) -> None:
    import gzip
    plain()
    d = work / cid
    d.mkdir(parents=True, exist_ok=True)
    small = m.dw_use(fx("sha256/lf.csv"))
    ind = m.dw_use(fx("indicators.csv"))

    def save(x, f: str) -> Path:
        p = d / f
        m.dw_save(x, path=p, overwrite=True, provenance=False)
        return p

    def raw(p: Path) -> bytes:
        b = p.read_bytes()
        return gzip.decompress(b) if p.suffix == ".gz" else b

    gz_a = save(ind, "ind.csv.gz").read_bytes()
    gz_b = save(ind, "ind2.csv.gz").read_bytes()
    out_json({"small_csv_sha256": hashlib.sha256(raw(save(small, "small.csv"))).hexdigest(),
              "csv_cr_bytes": raw(save(ind, "ind.csv")).count(b"\r"),
              "tsv_cr_bytes": raw(save(ind, "ind.tsv")).count(b"\r"),
              "gz_cr_bytes": raw(d / "ind.csv.gz").count(b"\r"),
              "gz_mtime": int.from_bytes(gz_a[4:8], "little"),
              "gz_has_name": bool(gz_a[3] & 0x08),
              "gz_saves_identical": gz_a == gz_b}, cid)


def _refused(fn) -> dict:
    try:
        fn()
    except Exception as e:  # noqa: BLE001
        return {"refused": True, "envelope": is_envelope(e)}
    return {"refused": False, "envelope": False}


def isid_keys(cid: str) -> None:
    plain()
    ind = m.dw_use(fx("indicators.csv"))
    dup = m.dw_use(fx("duplicate_keys.csv"))
    d = _refused(lambda: m.dw_isid(dup, ["REF_AREA", "TIME_PERIOD"]))
    k = _refused(lambda: m.dw_isid(ind, ["REF_AREA", "NO_SUCH_KEY"]))
    na = pd.DataFrame({"k": [None, None], "v": [1, 2]})
    out_json({"unique_ok": m.dw_isid(ind, ["REF_AREA", "SEX", "TIME_PERIOD"]) is True,
              "dup_refused": d["refused"], "dup_envelope": d["envelope"],
              "missing_key_refused": k["refused"], "missing_key_envelope": k["envelope"],
              "empty_ok": m.dw_isid(ind.iloc[0:0], ["REF_AREA"]) is True,
              "na_keys_are_duplicates": _refused(lambda: m.dw_isid(na, ["k"]))["refused"]}, cid)


def merge_cardinality(cid: str) -> None:
    plain()
    x = m.dw_use(fx("merge_left.csv"))
    y = m.dw_use(fx("merge_right.csv"))

    def warned(how: str) -> list:
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            m.dw_merge(x, y, by=["REF_AREA"], how=how)
        msgs = [str(w.message) for w in caught]
        return ([s for s in ("left", "right") if any(f"{s}-side" in t for t in msgs)])

    r = m.dw_merge(x, y, by=["REF_AREA"], how="m:1")
    from_path = m.dw_merge(x, fx("merge_right.csv"), by=["REF_AREA"], how="m:1")

    def col(df, c):
        return [None if pd.isna(v) else (v.item() if hasattr(v, "item") else v) for v in df[c]]

    out_json({"rows": len(r), "columns": list(r.columns), "v": col(r, "v"), "name": col(r, "name"),
              "warnings": {h: warned(h) for h in ("m:1", "1:1", "1:m", "m:m")},
              "using_path_same": col(from_path, "name") == col(r, "name")
              and col(from_path, "v") == col(r, "v"),
              "bad_how_refused": _refused(lambda: m.dw_merge(x, y, by=["REF_AREA"],
                                                             how="2:2"))["refused"]}, cid)


def aggregate_v1(cid: str) -> None:
    plain()
    x = m.dw_use(fx("aggregate_v1_input.csv"))

    def run(method: str) -> pd.DataFrame:
        a = m.aggregate_data(x, value="value", weight="weight", by=["Region_Code"], method=method,
                             pop_coverage=True, country_coverage=True)
        a = a[["Region_Code", "Aggregate", "Pop_Covered", "Country_Coverage"]]
        return a.assign(method=method)[["method", "Region_Code", "Aggregate", "Pop_Covered",
                                        "Country_Coverage"]]

    out_csv(pd.concat([run("mean"), run("weighted_mean")], ignore_index=True), cid)


def time_window_latest(cid: str) -> None:
    plain()
    x = m.dw_use(fx("time_window_input.csv"))
    out_csv(m.apply_time_window(x, start_year=2016, end_year=2020, exemptions=["CCC"],
                                exclusions=["DDD"]), cid)


def agg_footnote(cid: str) -> None:
    f = m.generate_agg_footnote
    out_json({"text": [
        f(12, 20, 0.625),
        f(12, 20, 0.375),
        f(12, 20, 0.8, start_year=2015, end_year=2020),
        f(12, 20, 0.8, start_year=2015),
        f(12, 20, 0.8, start_year=2015, end_year=2020, exemptions=["AAA", "BBB"],
          exclusions=["CCC"]),
        f(12, 20, 0.8, exemptions=[]),
    ]}, cid)


def nestweight_redistribute(cid: str) -> None:
    plain()
    x = m.dw_use(fx("nestweight_input.csv"))
    a = m.dw_nestweight(x, value="value", by="stratum", weight="weight", verbose=False)
    u = m.dw_nestweight(x, value="value", by="stratum", new_weight="unit_adj", verbose=False)
    o = m.dw_nestweight(x, value="value", by="stratum", weight="weight", new_weight="only_adj",
                        only=x["asked"] == 1, verbose=False)
    out_csv(pd.DataFrame({"id": x["id"], "weight_adj": a["weight_adj"],
                          "unit_adj": u["unit_adj"], "only_adj": o["only_adj"]}), cid)


def toolkit_version_stamp(cid: str) -> None:
    import re
    v = m.dw_toolkit_version()
    toml = (REPO / "python" / "pyproject.toml").read_text(encoding="utf-8")
    pkg = re.search(r'^version\s*=\s*"([^"]+)"', toml, flags=re.M)   # no tomllib before 3.11
    out_json({"matches_package": bool(pkg) and v == pkg.group(1) == m.__version__,
              # the grammar of tools/check_versions.py: 0.4.3.1 and -rcN are releases too
              "well_formed": bool(re.match(r"^[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?(-rc[0-9]+)?$", v))},
             cid)


def unicef_allowlist(cid: str) -> None:
    case = json.loads((REPO / "conformance" / "cases" / f"{cid}.json").read_text(encoding="utf-8"))
    match = m.dw_io._is_allowlisted_url
    state.configure(dw_url_allowlist=())
    empty = match(case["urls"][0])
    state.configure(dw_url_allowlist=m.dw_default_unicef_allowlist())
    try:
        out_json({"patterns": list(m.dw_default_unicef_allowlist()),
                  "matches": [bool(match(u)) for u in case["urls"]],
                  "empty_allowlist_matches": bool(empty)}, cid)
    finally:
        state.configure(dw_url_allowlist=())


def _case(cid: str) -> dict:
    return json.loads((REPO / "conformance" / "cases" / f"{cid}.json").read_text(encoding="utf-8"))


def _fresh(cid: str) -> Path:
    d = work / cid
    shutil.rmtree(d, ignore_errors=True)
    d.mkdir(parents=True)
    return d


def root_resolve_paths(cid: str) -> None:
    plain()
    state.configure(teamsWrkData="/cert/wrk", teamsRawData="/cert/raw", dwMetaData=None)
    try:
        r = m.dw_resolve_path
        meta = _refused(lambda: r(name="x.csv", sector="ed", kind="meta"))
        none = _refused(lambda: r(kind="wrk"))
        out_json({
            "roots": [m.dw_root("wrk"), m.dw_root("raw"), m.dw_root("meta")],
            "resolved": [r(name="x.csv", sector="ed", kind="wrk"),
                         r(name="x.csv", sector="ed", vintage="2026-05", kind="raw"),
                         r(path="ed//sub/x.csv", kind="wrk"),
                         r(path="/ed/x.csv", kind="wrk"),
                         r(name="x.csv", kind="wrk")],
            "unset_root_refused": meta["refused"], "unset_root_envelope": meta["envelope"],
            "no_name_or_path_refused": none["refused"],
            "no_name_or_path_envelope": none["envelope"],
            "bad_kind_refused": _refused(lambda: r(path="x.csv", kind="tmp"))["refused"],
        }, cid)
    finally:
        state.configure(teamsWrkData=None, teamsRawData=None)


def canonical_paths(cid: str) -> None:
    case = _case(cid)
    w = str(_fresh(cid).resolve()).replace("\\", "/")

    def at(p: str) -> str:
        return p.replace("{w}", w)

    keys = ("teamsWrkDataCanonical", "teamsRawDataCanonical", "teamsFolderCanonical", "dwZDrive")
    state.configure(**{k: None for k in keys})
    try:
        none = m.dw_is_canonical(at(case["paths"][1]))
        state.configure(teamsWrkDataCanonical=at("{w}/can/wrk"), dwZDrive=at("{w}/z/060.DW-MASTER"))
        out_json({"no_roots": none,
                  "canonical": [m.dw_is_canonical(at(p)) for p in case["paths"]]}, cid)
    finally:
        state.configure(**{k: None for k in keys})


def verify_z_mirror(cid: str) -> None:
    d = _fresh(cid)
    for s in ("teams", "z", "other"):
        (d / s).mkdir()
    w = d.resolve()

    def put(f: str, text: str) -> None:
        (w / f).write_bytes(text.encode("utf-8"))

    put("teams/a.csv", "id\n1\n"); put("z/a.csv", "id\n1\n")
    put("teams/b.csv", "id\n1\n"); put("z/b.csv", "id\n2\n")
    put("teams/c.csv", "id\n1\n"); put("z/c.csv", "id\n10\n")
    put("teams/d.csv", "id\n1\n"); put("other/e.csv", "id\n1\n")
    state.configure(teamsFolderCanonical=str(w / "teams"), dwZDrive=str(w / "z"),
                    dw_z_available=True)
    try:
        def st(f: str, cmp: str) -> dict:
            return m.dw_verify_z(str(w / f), compare=cmp)
        a, cc = st("teams/a.csv", "size"), st("teams/c.csv", "size")
        res = {
            "size": [a["status"], st("teams/b.csv", "size")["status"], cc["status"],
                     st("teams/d.csv", "size")["status"], st("other/e.csv", "size")["status"]],
            "sha256": [st("teams/a.csv", "sha256")["status"], st("teams/b.csv", "sha256")["status"]],
            "z_path_is_the_copy": str(a["z_path"]).replace("\\", "/").endswith("/z/a.csv"),
            "sizes": [cc["primary_size"], cc["z_size"]],
            "bad_compare_refused": _refused(lambda: st("teams/a.csv", "md5"))["refused"],
        }
        state.configure(dw_z_available=False)
        res["z_unavailable"] = st("teams/a.csv", "size")["status"]
        out_json(res, cid)
    finally:
        state.configure(teamsFolderCanonical=None, dwZDrive=None, dw_z_available=False)


def collab_project_file(cid: str) -> None:
    d = _fresh(cid)
    for s in ("outer/repo/.git", "outer/repo/sub/deeper", "outer/repo/out", "bad/.git"):
        (d / s).mkdir(parents=True)
    w = d.resolve()
    repo_dir = w / "outer" / "repo"
    sc = repo_dir / "out" / "x.csv.provenance.json"
    sc.write_bytes(b'{\n  "path": "x.csv",\n  "sha256": "abc"\n}\n')
    (w / "bad" / "cso_project.yml").write_bytes(b"collaboration: weird\n")
    old = {k: os.environ.get(k) for k in ("USERNAME", "USER")}
    os.environ.update(USERNAME="certify", USER="certify")
    plain()
    try:
        deeper = repo_dir / "sub" / "deeper"
        before = m.dw_collaboration(root=deeper)
        outer = m.dw_set_collaboration("multi-producer", root=w / "outer", baseline=False)
        stops_at_git = m.dw_collaboration(root=deeper)
        first = m.dw_set_collaboration("multi-producer", root=repo_dir, members=["ann", "bob"])
        after = m.dw_collaboration(root=deeper)
        second = m.dw_set_collaboration("multi-producer", root=repo_dir, members=["ann", "bob"])
        raw = (repo_dir / "cso_project.yml").read_bytes()
        text = raw.decode("utf-8").split("\n")
        if text and text[-1] == "":
            text = text[:-1]                   # R's strsplit drops the trailing empty field
        prov = json.loads(sc.read_text(encoding="utf-8"))
        bad_model = _refused(lambda: m.dw_set_collaboration("solo", root=repo_dir))
        no_root = _refused(lambda: m.dw_set_collaboration("multi-producer", root=w / "absent"))
        bad_file = _refused(lambda: m.dw_collaboration(root=w / "bad"))
        state.configure(dw_mode="reviewer")
        reviewer = _refused(lambda: m.dw_set_collaboration("single-producer", root=repo_dir))
        state.configure(dw_mode=None)
        import re
        bl = prov.get("baseline") or {}
        out_json({
            "before": before, "outer_sidecars_updated": outer["sidecars_updated"],
            "stops_at_git": stops_at_git, "after": after,
            "first": {"changed": first["project_file_changed"], "found": first["sidecars_found"],
                      "updated": first["sidecars_updated"]},
            "second": {"changed": second["project_file_changed"], "found": second["sidecars_found"],
                       "updated": second["sidecars_updated"]},
            "project_file": [ln for ln in text if not ln.startswith("collaboration_since:")],
            "project_file_cr_bytes": raw.count(b"\r"),
            "sidecar_keys": sorted(prov), "sidecar_sha256": prov.get("sha256"),
            "baseline_collaboration": bl.get("collaboration"), "baseline_by": bl.get("by"),
            "baseline_at_ok": bool(re.match(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d{4}$",
                                            bl.get("at") or "")),
            "bad_model_refused": bad_model["refused"], "bad_model_envelope": bad_model["envelope"],
            "no_root_refused": no_root["refused"], "no_root_envelope": no_root["envelope"],
            "bad_file_refused": bad_file["refused"], "bad_file_envelope": bad_file["envelope"],
            "reviewer_refused": reviewer["refused"], "reviewer_envelope": reviewer["envelope"],
        }, cid)
    finally:
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        plain()


def review_profile_checks(cid: str) -> None:
    plain()
    d = _fresh(cid)
    (d / "repo" / ".git").mkdir(parents=True)
    p = m.create_profile("certproj", output_path=d / "repo")
    good = m.review_profile(p, verbose=False)
    bare = d / "bare.py"
    bare.write_text("x = 1\n", encoding="utf-8")
    b = m.review_profile(bare, verbose=False)
    lax = m.review_profile(bare, require_dw_mode=False, verbose=False)
    miss = _refused(lambda: m.review_profile(d / "absent.py", verbose=False))
    # Python names its last check "Imports block", R "Packages block": the same check.
    chk = ["dependencies block" if c == "Imports block" else c for c in good["check"]]
    out_json({"checks": chk, "generated": good["status"].tolist(),
              "bare": b["status"].tolist(), "bare_lax": lax["status"].tolist(),
              "missing_refused": miss["refused"], "missing_envelope": miss["envelope"]}, cid)


def api_cached_read(cid: str) -> None:
    d = _fresh(cid)
    (d / "_apis" / "wb").mkdir(parents=True)
    (d / "_apis" / "wb" / "pop.csv").write_bytes(b"REF_AREA,value\nAAA,1\nBBB,2\n")
    plain()
    try:
        unset = _refused(lambda: m.dw_api_cached("wb", "pop"))
        state.configure(teamsRawDataCanonical=str(d))
        x = m.dw_api_cached("wb", "pop")
        missing = _refused(lambda: m.dw_api_cached("wb", "absent"))
        wrong_ext = _refused(lambda: m.dw_api_cached("wb", "pop", ext="parquet"))
        state.configure(dw_mode="reviewer", dw_apis_allowed=False)
        rv = m.dw_api_cached("wb", "pop")
        out_json({"rows": len(x), "columns": list(x.columns),
                  "value": [int(v) for v in x["value"]], "reviewer_reads": len(rv) == 2,
                  "missing_refused": missing["refused"], "missing_envelope": missing["envelope"],
                  "wrong_ext_refused": wrong_ext["refused"],
                  "unset_root_refused": unset["refused"],
                  "unset_root_envelope": unset["envelope"]}, cid)
    finally:
        state.configure(teamsRawDataCanonical=None)
        plain()


CASES = {
    "root_resolve_paths": root_resolve_paths,
    "canonical_paths": canonical_paths,
    "verify_z_mirror": verify_z_mirror,
    "collab_project_file": collab_project_file,
    "review_profile_checks": review_profile_checks,
    "api_cached_read": api_cached_read,
    "isid_keys": isid_keys,
    "merge_cardinality": merge_cardinality,
    "aggregate_v1": aggregate_v1,
    "time_window_latest": time_window_latest,
    "agg_footnote": agg_footnote,
    "nestweight_redistribute": nestweight_redistribute,
    "toolkit_version_stamp": toolkit_version_stamp,
    "unicef_allowlist": unicef_allowlist,
    "io_roundtrip_csv": lambda cid: roundtrip("indicators.csv", "csv", cid),
    "io_roundtrip_dta": lambda cid: roundtrip("indicators.csv", "dta", cid),
    "io_edge_values": lambda cid: roundtrip("edge_values.csv", "csv", cid),
    "save_isid_duplicate": save_isid_duplicate,
    "reviewer_refuses_api": reviewer_refuses_api,
    "provenance_sidecar": provenance_sidecar,
    "compare_counts": compare_counts,
    "aggregate_weighted_mean": aggregate_weighted_mean,
    "aggregate_total": aggregate_total,
    "version_compare": version_compare,
    "config_user_block": config_user_block,
    "compare_diagnose": compare_diagnose,
    "compare_same_file": compare_same_file,
    "deposit_fetch_inputs": deposit_fetch_inputs,
    "provenance_diff_status": provenance_diff_status,
    "collab_out_of_band": collab_out_of_band,
    "stage_lifecycle": stage_lifecycle,
    "file_sha256": file_sha256,
    "save_line_endings": save_line_endings,
}

for cid in case_ids:
    fn = CASES.get(cid)
    if fn is None:
        continue                                           # not implemented in Python
    try:
        fn(cid)
    except Exception:  # noqa: BLE001
        (out_dir / f"{cid}.error.txt").write_text(traceback.format_exc(), encoding="utf-8")

out_json({"language": "python", "version": sys.version.split()[0],
          "toolkit": m.dw_toolkit_version()}, "_versions")
