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

import csv
import datetime
import hashlib
import importlib
import json
import logging
import os
import re
import shutil
import sys
import time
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
                    dw_z_available=None, dw_collaboration_model="single-producer",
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


def save_isid_missing_key(cid: str) -> None:
    plain()
    k = ["REF_AREA", "TIME_PERIOD"]

    def save_one(fixture: str, suffix: str) -> dict:
        x = m.dw_use(fx(fixture))
        p = work / f"{cid}_{suffix}.csv"
        if p.exists():
            p.unlink()
        err = None
        try:
            m.dw_save(x, path=str(p), isid=k, overwrite=True, provenance=False)
        except Exception as e:  # noqa: BLE001
            err = e
        return {"error": err is not None, "envelope": err is not None and is_envelope(err),
                "written": p.exists()}

    one = save_one("missing_key_one.csv", "one")
    two = save_one("missing_key_two.csv", "two")
    out_json({"one_missing_written": not one["error"] and one["written"],
              "two_missing_refused": two["error"], "two_missing_envelope": two["envelope"],
              "two_missing_not_written": not two["written"]}, cid)


def save_overwrite_default(cid: str) -> None:
    # Save a = 1, then try a = 9 over it with the same arguments.
    d = work / cid

    def twice(where: Path, **kw) -> dict:
        where.mkdir(parents=True, exist_ok=True)
        p = where / "x.csv"
        m.dw_save(pd.DataFrame({"a": [1]}), path=str(p), provenance=False, **kw)
        err = None
        try:
            m.dw_save(pd.DataFrame({"a": [9]}), path=str(p), provenance=False, **kw)
        except Exception as e:  # noqa: BLE001
            err = e
        return {"error": err is not None, "envelope": err is not None and is_envelope(err),
                "value": int(pd.read_csv(p)["a"].iloc[0])}

    res = {}
    plain()
    state.configure(dw_mode="reviewer", teamsWrkData=str(d / "wrk"))
    res["reviewer_sandbox"] = twice(d / "wrk" / "a")
    res["reviewer_explicit_false"] = twice(d / "wrk" / "b", overwrite=False)
    state.configure(teamsFolderCanonical=str(d / "canon"))
    res["reviewer_canonical"] = twice(d / "canon", allow_canonical_write=True)
    plain()
    state.configure(teamsWrkData=None)
    res["no_mode"] = twice(d / "plain")
    out_json(res, cid)


def reviewer_refuses_api(cid: str) -> None:
    d = work / cid
    d.mkdir(exist_ok=True)
    state.configure(dw_mode="reviewer", dw_apis_allowed=False, teamsRawData=str(d),
                    teamsRawDataCanonical=str(d))
    err = None
    try:
        m.dw_api_fetch("csv", fetch_key="never_cached", url="https://example.org/x.csv")
    except Exception as e:  # noqa: BLE001
        err = e
    plain()
    out_json({"refused": err is not None, "envelope": err is not None and is_envelope(err)}, cid)


def reviewer_guard_refuses(cid: str) -> None:
    state.configure(dw_mode="reviewer")
    err = None
    try:
        m.dw_require_no_api(context="certify")
    except Exception as e:  # noqa: BLE001
        err = e

    def stops(mode, flag):
        state.configure(dw_mode=mode, dw_apis_allowed=flag)
        try:
            m.dw_require_no_api(context="certify")
        except Exception:  # noqa: BLE001
            return True
        return False

    got = {"refused": err is not None, "envelope": err is not None and is_envelope(err),
           "producer_passes": not stops("producer", True),
           "reviewer_with_flag_refused": stops("reviewer", True),
           "producer_without_flag_refused": stops("producer", False),
           "no_mode_refused": stops(None, True)}
    plain()
    out_json(got, cid)


def provenance_sidecar(cid: str) -> None:
    plain()
    x = m.dw_use(fx("indicators.csv"))
    p = work / f"{cid}.csv"
    m.dw_save(x, path=str(p), overwrite=True, provenance=True,
              isid=["REF_AREA", "INDICATOR", "SEX", "AGE", "TIME_PERIOD"])
    sc = Path(str(p) + ".provenance.json")
    prov = json.loads(sc.read_text(encoding="utf-8")) if sc.exists() else {}
    req = _case(cid)["required_keys"]
    schema = prov.get("schema") or {}
    out_json({"sidecar": sc.exists(),
              "missing_keys": [k for k in req if k not in prov],
              "sha256_matches": prov.get("sha256") == hashlib.sha256(p.read_bytes()).hexdigest(),
              "rows": schema.get("rows"), "cols": schema.get("cols"),
              "isid": prov.get("isid")}, cid)


def compare_counts(cid: str) -> None:
    plain()
    ref = m.dw_use(fx("compare_reference.csv"))
    cur = m.dw_use(fx("compare_current.csv"))
    r = m.dw_compare(cur, ref, by=["REF_AREA", "TIME_PERIOD"], value_cols=["OBS_VALUE"],
                     numeric_value_cols=["OBS_VALUE"], tol=1e-6)
    s = r["summary"].iloc[0] if isinstance(r, dict) else r.summary.iloc[0]
    out_json({"added": int(s["added"]), "removed": int(s["removed"]),
              "changed": int(s["changed"])}, cid)


def compare_fold_strings(cid: str) -> None:
    plain()
    ref = m.dw_use(fx("compare_fold_reference.csv"))
    cur = m.dw_use(fx("compare_fold_current.csv"))
    r = m.dw_compare(cur, ref, by=["REF_AREA", "TIME_PERIOD"],
                     value_cols=["OBS_VALUE", "OBS_STATUS", "UNIT"],
                     numeric_value_cols=["OBS_VALUE"], tol=1e-6)
    s = r["summary"].iloc[0] if isinstance(r, dict) else r.summary.iloc[0]
    out_json({"added": int(s["added"]), "removed": int(s["removed"]),
              "changed": int(s["changed"])}, cid)


def compare_float_text(cid: str) -> None:
    plain()
    cur = pd.DataFrame({"TIME_PERIOD": [2020.0, 2021.0], "OBS_VALUE": [1.0, 2.5], "x": [0.1 + 0.2, 1.0]})
    ref = pd.DataFrame({"TIME_PERIOD": [2020, 2021], "OBS_VALUE": [1, 2], "x": [0.3, 1.0]})
    r = m.dw_compare(cur, ref, by=["TIME_PERIOD"], value_cols=["OBS_VALUE", "x"])
    s = r["summary"].iloc[0]
    out_json({"added": int(s["added"]), "removed": int(s["removed"]), "changed": int(s["changed"]),
              "changed_keys": [str(k) for k in r["changed"]["TIME_PERIOD"]]}, cid)


def aggregate_weighted_mean(cid: str) -> None:
    plain()
    x = m.dw_use(fx("aggregate_input.csv"))
    a = m.dw_aggregate_data_v2(x, value="value", weight="weight", by=["Region_Code"],
                            method="weighted_mean", global_=True, global_label="WORLD")
    out_csv(a, cid)


def aggregate_total(cid: str) -> None:
    plain()
    x = m.dw_use(fx("aggregate_total_input.csv"))
    a = m.dw_aggregate_data_v2(x, value="value", weight="weight", by=["Region_Code"],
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
    profile = Path(m.dw_profile_create(case["project"], output_path=d / "repo"))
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


def compare_report(cid: str) -> None:
    plain()
    ref = m.dw_use(fx("compare_report_reference.csv"))
    cur = m.dw_use(fx("compare_report_current.csv"))
    d = work / cid
    r = m.dw_compare(cur, ref, by=["REF_AREA", "INDICATOR", "TIME_PERIOD"], numeric_value_cols=["OBS_VALUE"],
                     label=cid, report=True, write_report_to=d, unit_col="REF_AREA",
                     base_units=["AAA", "BBB", "CCC", "DDD"], group_col="INDICATOR",
                     level_names=("countries", "aggregates"))["report"]
    # The file without its header: the same bytes for the same data.
    got = re.sub(rb"(?:> [^\n]*\n)+\n", b"", (d / f"{cid}_compare.md").read_bytes(), count=1)
    n = dict(zip(r["counts"]["rows"], r["counts"]["n"]))
    out_json({"identical": got == Path(fx("expected/compare_report.md")).read_bytes(), "bytes": len(got),
              "lines": len(got.decode("utf-8").splitlines()),
              "changed": int(n["changed"]), "added": int(n["added"]), "removed": int(n["removed"])}, cid)


def report_header(cid: str) -> None:
    import contextlib
    import hashlib
    import io
    cs = json.loads((REPO / "conformance" / "cases" / f"{cid}.json").read_text(encoding="utf-8"))
    d = _fresh(cid)
    d.mkdir(parents=True, exist_ok=True)
    old = os.environ.get("CSO_USER_ID")
    os.environ["CSO_USER_ID"] = "Reviewer One"

    def mode(x):
        plain()
        state.configure(dw_mode=x)

    def lines(f):
        return (d / f).read_text(encoding="utf-8").splitlines()

    def head_of(f):
        return [re.sub(r"(Reviewed by.*, )\d{4}-\d\d-\d\dT[\d:]{8}Z$", r"\1<time>", x)
                for x in lines(f) if x.startswith("> ")]

    for name, text in (("deposit.csv", cs["deposit"]), ("changed.csv", cs["deposit"] + "z,3\n"),
                       ("bare.csv", cs["deposit"]), ("summary.csv", cs["summary"])):
        (d / name).write_bytes(text.encode())
    for name in ("deposit.csv", "changed.csv", "summary.csv"):
        rec = dict(cs["record"])
        if name == "summary.csv":
            rec["sha256"] = hashlib.sha256(cs["summary"].encode()).hexdigest()
        (d / f"{name}.provenance.json").write_text(json.dumps(rec), encoding="utf-8")
    cols = ("REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE")

    def cmp(ref, **kw):
        m.dw_compare(pd.DataFrame({"k": ["x", "y"], "v": [1, 3]}), str(d / ref), by=["k"],
                     numeric_value_cols=["v"], label="c", report=True, write_report_to=d, **kw)

    def summary(**kw):
        m.dw_generate_markdown_report(d / "summary.csv", *cols, output_path=d, **kw)

    out = {}
    try:
        with contextlib.redirect_stdout(io.StringIO()), warnings.catch_warnings():
            warnings.simplefilter("ignore")
            mode("producer")
            cmp("deposit.csv")
            out["compare_producer"] = head_of("c_compare.md")
            t = lines("c_compare.md")
            out["compare_below_title"] = (t[0].startswith("# ") and t[1] == "" and t[2].startswith("> ")
                                          and t[4] == "")
            cmp("changed.csv")
            out["compare_changed_file"] = head_of("c_compare.md")[0]
            cmp("bare.csv")
            out["compare_no_record"] = head_of("c_compare.md")[0]
            mode("reviewer")
            cmp("deposit.csv")
            out["compare_reviewer"] = head_of("c_compare.md")
            (d / "c_compare.md").write_bytes(b"kept\n")
            cmp("deposit.csv", refresh=False)
            out["compare_kept"] = lines("c_compare.md") == ["kept"]
            cmp("deposit.csv")
            out["compare_written_again"] = lines("c_compare.md")[0].startswith("# ")
            mode("producer")
            summary()
            out["summary_producer"] = head_of("summary.md")
            mode("reviewer")
            summary()
            out["summary_reviewer"] = head_of("summary.md")
            body = re.sub(r"(?:> [^\n]*\n)+\n", "", (d / "summary.md").read_bytes().decode("utf-8"), count=1)
            out["summary_body"] = [x for x in body.removesuffix("\n").split("\n")
                                   if not x.startswith(("- **Date and Time**", "- **User**"))]
            (d / "summary.md").write_bytes(b"kept\n")
            summary(refresh=False)
            out["summary_kept"] = lines("summary.md") == ["kept"]
            m.dw_process_all_csv_files(d, *cols, output_path=d, refresh=False)
            out["folder_kept"] = lines("summary.md") == ["kept"]
            summary()
            out["summary_written_again"] = lines("summary.md")[0].startswith("# ")
    finally:
        os.environ.pop("CSO_USER_ID", None)
        if old is not None:
            os.environ["CSO_USER_ID"] = old
        plain()
    out_json(out, cid)


def compare_bad_keys(cid: str) -> None:
    plain()
    cur = m.dw_use(fx("compare_current.csv"))
    ref = m.dw_use(fx("compare_reference.csv"))
    dup = m.dw_use(fx("duplicate_keys.csv"))
    k = ["REF_AREA", "TIME_PERIOD"]

    def try_cmp(a, b, by) -> dict:
        try:
            m.dw_compare(a, b, by=by)
        except Exception as e:  # noqa: BLE001
            return {"refused": True, "envelope": is_envelope(e), "msg": str(e)}
        return {"refused": False, "envelope": False, "msg": ""}

    u = try_cmp(cur, ref, k)
    mb = try_cmp(cur, ref, ["REF_AREA", "NO_SUCH_KEY"])
    dc = try_cmp(dup, ref, k)
    dr = try_cmp(cur, dup, k)
    out_json({"unique_ok": not u["refused"],
              "missing_by_refused": mb["refused"], "missing_by_envelope": mb["envelope"],
              "missing_by_named": "NO_SUCH_KEY" in mb["msg"],
              "dup_current_refused": dc["refused"], "dup_current_envelope": dc["envelope"],
              "dup_reference_refused": dr["refused"], "dup_reference_envelope": dr["envelope"]}, cid)


def compare_missing_key(cid: str) -> None:
    plain()
    k = ["REF_AREA", "TIME_PERIOD"]
    ref = m.dw_use(fx("missing_key_one.csv"))
    cur = m.dw_use(fx("missing_key_one_current.csv"))
    two = m.dw_use(fx("missing_key_two.csv"))
    res: dict = {"one_missing_ok": False, "added": -1, "removed": -1, "changed": -1}
    try:
        r = m.dw_compare(cur, ref, by=k, value_cols=["OBS_VALUE"],
                         numeric_value_cols=["OBS_VALUE"], tol=1e-6)
        s = r["summary"].iloc[0] if isinstance(r, dict) else r.summary.iloc[0]
        res = {"one_missing_ok": True, "added": int(s["added"]),
               "removed": int(s["removed"]), "changed": int(s["changed"])}
    except Exception:  # noqa: BLE001
        pass

    def try_cmp(a, b) -> dict:
        try:
            m.dw_compare(a, b, by=k)
        except Exception as e:  # noqa: BLE001
            return {"refused": True, "envelope": is_envelope(e)}
        return {"refused": False, "envelope": False}

    dc = try_cmp(two, ref)
    dr = try_cmp(cur, two)
    res.update({"dup_current_refused": dc["refused"], "dup_current_envelope": dc["envelope"],
                "dup_reference_refused": dr["refused"], "dup_reference_envelope": dr["envelope"]})
    out_json(res, cid)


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
    prev = m.dw_provenance_read(p, verbose=False)
    run(df1, in1)
    st.append(m.dw_provenance_diff(prev, p, verbose=False)["status"])
    prev = m.dw_provenance_read(p, verbose=False)
    run(df1.assign(v=df1["v"] * 10), in1)
    st.append(m.dw_provenance_diff(prev, p, warn=False, verbose=False)["status"])
    prev = m.dw_provenance_read(p, verbose=False)
    run(df1, inp(["a.csv", "c.csv"], ["aaa2", "ccc"]))
    r4 = m.dw_provenance_diff(prev, p, verbose=False)
    st.append(r4["status"])
    prev = m.dw_provenance_read(p, verbose=False)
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


def recorded_identity(cid: str) -> None:
    plain()
    old = {k: os.environ.get(k) for k in ("USERNAME", "CSO_USER_ID")}
    os.environ["USERNAME"] = "certify"
    os.environ.pop("CSO_USER_ID", None)
    p = work / f"{cid}.csv"
    side = Path(f"{p}.provenance.json")

    def save(value: int, **kw) -> object:
        try:
            m.dw_save(pd.DataFrame({"a": [value]}), path=str(p), overwrite=True, **kw)
        except Exception as e:  # noqa: BLE001
            return e
        return None

    try:
        out = {"unset": m.dw_current_user()}
        os.environ["CSO_USER_ID"] = "  Data team  "
        out["set"] = m.dw_current_user()
        os.environ["CSO_USER_ID"] = "   "
        out["blank"] = m.dw_current_user()
        for f in (p, side):
            f.unlink(missing_ok=True)
        state.configure(dw_collaboration_model="multi-producer", dw_session_start="2000-01-01T00:00:00+0000")
        save(1)                                                  # saved under the login
        os.environ["CSO_USER_ID"] = "  Data team  "
        first = save(2)
        taken = save(2, takeover=True)
        after = save(3)
        text = side.read_text(encoding="utf-8")
        rec = json.loads(text)
        out.update({
            "sidecar_user": rec["user"],
            "login_in_sidecar": '"certify"' in text,
            "written_with": list(rec["written_with"]),
            "language_is_own": rec["written_with"]["language"] == "Python",
            "toolkit_is_own": rec["written_with"]["toolkit"] == m.dw_toolkit_version(),
            "first_save_stops": first is not None and is_envelope(first),
            "names_takeover": "takeover" in str(first),
            "takeover_passes": taken is None, "next_save_passes": after is None})
        out_json(out, cid)
    finally:
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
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

        def warned():
            with warnings.catch_warnings(record=True) as caught:
                warnings.simplefilter("always")
                m.dw_stage(str(sbp))
            return next((str(x.message) for x in caught), None)

        w = warned()
        # A sidecar from before v0.21.0, with the altered source's own time.
        old = json.loads(scp.read_text(encoding="utf-8"))
        old["mtime"] = time.strftime("%Y-%m-%dT%H:%M:%S+0000", time.gmtime((z / rel).stat().st_mtime // 1))
        scp.write_text(json.dumps(old, indent=2), encoding="utf-8")
        w_old = warned()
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
            "mtime_format_ok": bool(re.match(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$",
                                             sc.get("mtime") or "")),
            "second_call_copied": second_copied,
            "drift_stops": e_drift is not None and "SANDBOX DRIFT" in str(e_drift),
            "overwrite_restores": restored,
            "old_mtime_accepted": w_old is None,
            "upstream_warns": w is not None and "UPSTREAM CHANGED" in w,
            "upstream_recopied": sha(sbp) == sha(teams / rel),
            "mirrors_disagree_stops": e_mirror is not None
            and "CANONICAL INTEGRITY" in str(e_mirror),
            "envelope": e_drift is not None and is_envelope(e_drift),
        }, cid)
    finally:
        state.configure(teamsRawData=None, teamsWrkData=None, teamsFolder=None, dwZDrive=None)
        plain()


def stage_canonical_target(cid: str) -> None:
    d = work / cid
    shutil.rmtree(d, ignore_errors=True)
    teams, z, sb = d / "teams", d / "z", d / "sandbox"
    for r in (teams / "doc", z / "doc", sb):
        r.mkdir(parents=True, exist_ok=True)

    def put(root: Path, f: str, lines: list) -> None:
        (root / "doc" / f).write_text("\n".join(lines) + "\n", encoding="utf-8")

    def sha(p: Path) -> str:
        return hashlib.sha256(Path(p).read_bytes()).hexdigest()

    put(teams, "only_teams.csv", ["id", "A"])
    put(teams, "differs.csv", ["id", "A"])
    put(z, "differs.csv", ["id", "B"])
    put(z, "z_only.csv", ["id", "A"])
    # teamsFolder is not redirected: the hand-built session of #226.
    state.configure(dw_mode="reviewer", teamsRawData=str(sb), teamsWrkData=str(sb),
                    teamsFolder=str(teams),
                    teamsRawDataCanonical=str(teams / "011_rawdata"),
                    teamsWrkDataCanonical=str(teams / "013_wrkdata"),
                    teamsFolderCanonical=str(teams), dwZDrive=str(z), dw_z_available=True)
    try:
        before = sha(teams / "doc" / "differs.csv")

        def stops(p: Path) -> tuple:
            errs = []
            for ow in (False, True):
                try:
                    m.dw_stage(str(p), overwrite=ow)
                    errs.append(None)
                except Exception as e:  # noqa: BLE001
                    errs.append(e)
            ok = all(e is not None and "Refusing to stage" in str(e) for e in errs)
            return ok, errs[0]

        a_ok, a_err = stops(teams / "doc" / "only_teams.csv")
        b_ok, _ = stops(teams / "doc" / "differs.csv")
        c_ok, _ = stops(z / "doc" / "z_only.csv")
        left = [p for root in (teams, z) for p in root.rglob("*")
                if p.name.endswith((".staged.json", ".dw_stage.tmp"))]
        out_json({
            "z_lacks_stops": a_ok, "z_differs_stops": b_ok, "z_path_stops": c_ok,
            "deposit_unchanged": sha(teams / "doc" / "differs.csv") == before,
            "nothing_written": not left,
            "envelope": a_err is not None and is_envelope(a_err),
        }, cid)
    finally:
        state.configure(teamsRawData=None, teamsWrkData=None, teamsFolder=None, dwZDrive=None,
                        teamsRawDataCanonical=None, teamsWrkDataCanonical=None,
                        teamsFolderCanonical=None)
        plain()


def _role_report(file: Path, short: bool = False) -> list:
    """A role's report, with the session's user and the time of the review replaced."""
    import re
    from cso_toolkit.dw_project import _current_user
    if not file.exists():
        return []
    raw = file.read_bytes()
    assert b"\r" not in raw
    out = []
    for x in raw.decode("utf-8").splitlines():
        x = x.replace(_current_user(), "<user>")
        if x.startswith("> - **Reviewed by:**"):
            x = re.sub(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$", "<time>", x)
        if not short or x.startswith(("**", "| a.csv", "- ")):
            out.append(x)
    return out


def review_file(cid: str) -> None:
    import contextlib
    import io
    import re
    from cso_toolkit.dw_project import _current_user
    plain()
    d = work / cid
    shutil.rmtree(d, ignore_errors=True)
    dep, sb, rec = d / "deposit", d / "sandbox", d / "records"
    for r in (dep / "gn" / "sub", dep / "gn" / "v2", sb):
        r.mkdir(parents=True, exist_ok=True)
    state.configure(dw_mode="reviewer", teamsWrkData=str(sb), teamsWrkDataCanonical=str(dep),
                    dw_records_dir=str(rec))
    try:
        keys = ["REF_AREA", "TIME_PERIOD"]
        x = pd.DataFrame({"REF_AREA": ["AAA", "BBB", "CCC"], "TIME_PERIOD": [2020, 2020, 2020],
                          "OBS_VALUE": [1.5, 2.5, 3.5]})

        def sha(p: Path) -> str:
            return hashlib.sha256(Path(p).read_bytes()).hexdigest()

        def put(rel: str, lines: list) -> None:
            (dep / "gn" / rel).write_bytes(("\n".join(lines) + "\n").encode("utf-8"))

        def record(rel: str, rows: int = 3) -> None:
            """The deposit's record of a file, as a producer's dw_save() leaves it."""
            f = dep / "gn" / rel
            Path(f"{f}.provenance.json").write_text(json.dumps(
                {"sha256": sha(f), "user": "alice", "written_at": "2026-01-02T03:04:05Z", "isid": keys,
                 "schema": {"rows": rows}}), encoding="utf-8")

        def save(rel: str, **kwargs) -> None:
            with contextlib.redirect_stdout(io.StringIO()):
                m.dw_save(x, str(sb / "gn" / rel), isid=keys, **kwargs)

        head = "REF_AREA,TIME_PERIOD,OBS_VALUE"
        # The reviewer's own bytes, deposited: with a record, and without one.
        save("same.csv", review=False)
        for f in ("same.csv", "norecord.csv", "toobig.csv"):
            shutil.copyfile(sb / "gn" / "same.csv", dep / "gn" / f)
        record("same.csv")
        put("rows.csv", [head, "CCC,2020,3.5", "AAA,2020,1.5", "BBB,2020,2.5"])
        record("rows.csv")
        put("diff.csv", [head, "AAA,2020,1.5", "BBB,2020,9", "DDD,2020,4.5"])
        record("diff.csv")
        put("cols.csv", [head + ",NOTE", "AAA,2020,1.5,x", "BBB,2020,2.5,y", "CCC,2020,3.5,z"])
        record("cols.csv")
        # Deposited and not rerun: one beside the files rerun, one in the part v2
        # that the review covers, and one in the part sub that it does not.
        for f in ("later.csv", "v2/old.csv", "sub/later.csv", "gone.csv"):
            put(f, [head, "AAA,2020,1.5"])
            record(f, 1)
        # A file rerun and then gone from the sandbox (an output renamed): its
        # entry is dropped, and gone.csv is listed as not rerun.
        save("gone.csv")
        (sb / "gn" / "gone.csv").unlink()
        for f in ("same.csv", "norecord.csv", "rows.csv", "diff.csv", "cols.csv", "new.csv", "v2/new.csv"):
            save(f)
        # A deposited file without a record, too large to hash here: not checked.
        state.configure(dw_review_hash_max=0)
        save("toobig.csv")
        state.configure(dw_review_hash_max=None)
        file = rec / "gn" / "review.yml"
        first = file.read_bytes()
        save("same.csv")
        lines = [re.sub(r'"[0-9a-f]{64}"', '"<sha>"', ln) for ln in first.decode("utf-8").splitlines()]
        me = f'reviewer: "{_current_user()}"'
        lines = [ln.replace(me, 'reviewer: "<user>"') for ln in lines]
        out_json({"lines": lines, "lf_only": b"\r" not in first,
                  "unchanged_by_rerun": file.read_bytes() == first,
                  "report": _role_report(rec / "gn" / "report_reviewer.md")}, cid)
    finally:
        state.configure(teamsWrkData=None, teamsWrkDataCanonical=None, dw_records_dir=None)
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


def use_blank_text_cell(cid: str) -> None:
    plain()
    x = m.dw_use(fx("blank_text.csv")).sort_values("id")
    out_json({"missing": [bool(v) for v in x["s"].isna()], "rows": len(x)}, cid)


def use_whitespace_cell(cid: str) -> None:
    plain()
    x = m.dw_use(fx("whitespace_cells.csv")).sort_values("id")
    out_json({"s_missing": [bool(v) for v in x["s"].isna()],
              "n_numeric": bool(pd.api.types.is_numeric_dtype(x["n"])),
              "n_missing": [bool(v) for v in x["n"].isna()], "rows": len(x)}, cid)


def use_na_spellings(cid: str) -> None:
    plain()
    x = m.dw_use(fx("na_spellings.csv")).sort_values("id")
    out_json({"s_missing": [bool(v) for v in x["s"].isna()], "s_kept": " ".join(x["s"].dropna()),
              "numeric": [bool(pd.api.types.is_numeric_dtype(x[c])) for c in ("none", "null", "slash")],
              "rows": len(x)}, cid)


def _cells(x: pd.DataFrame) -> dict:
    """A table as text, the same in the three drivers: for each column n for
    numbers, t for text and e for one with no value; and the cells of each row."""
    def text(v):
        return "" if pd.isna(v) else v if isinstance(v, str) else f"{v:.15g}"
    kinds = ["e" if x[c].isna().all() else "n" if pd.api.types.is_numeric_dtype(x[c]) else "t" for c in x]
    return {"names": [str(c) for c in x], "types": " ".join(kinds),
            "rows": ["|".join(text(v) for v in row) for row in x.astype(object).itertuples(index=False, name=None)]}


def defaults_files(cid: str) -> None:
    """Each function with the arguments that say on what and where, no other."""
    d = _fresh(cid).resolve()
    plain()
    for f, text in (("teams/a.csv", "id\n1\n"), ("z/a.csv", "id\n2\n")):
        (d / f).parent.mkdir()
        (d / f).write_bytes(text.encode("utf-8"))
    deposit, local = str(fix_dir / "deposit" / "teams"), d / "local"
    site = (fix_dir / "download").as_uri()
    lists = [pd.DataFrame({"key": ["population"], "url": [f"{site}/{f}"], "rel_path": ["census/population.csv.gz"]})
             for f in ("population.csv.gz", "population_corrected.csv.gz")]
    (d / "raw").mkdir()
    try:
        state.configure(teamsWrkData="/cert/wrk", teamsFolderCanonical=str(d / "teams"), dwZDrive=str(d / "z"),
                        dw_z_available=True)
        out = {"root": m.dw_root(), "resolved": [m.dw_resolve_path(name="x.csv", sector="ed"), m.dw_resolve_path(path="ed/x.csv")],
               "verify_z": m.dw_verify_z(str(d / "teams" / "a.csv"))["status"]}
        state.configure(teamsFolderCanonical=None, dwZDrive=None, dw_z_available=None)
        got = m.dw_fetch_inputs(local, "inputs", teams_root=deposit)
        files = [str(local / f) for f in got["file"]]
        ok = m.dw_check_deposit(files, local, "inputs", teams_root=deposit)
        (local / "extra.csv").write_bytes(b"a\n1\n")
        out.update(fetched=list(got["file"]), origin=list(got["origin"]), copied=[os.path.isfile(f) for f in files],
                   gitkeep=(local / ".gitkeep").is_file(), deposited=[bool(x) for x in ok["ok"]],
                   not_deposited_stops=_refused(lambda: m.dw_check_deposit([str(local / "extra.csv")], local, "inputs",
                                                                           teams_root=deposit))["refused"])
        (d / "out").mkdir()
        saved = str(d / "out" / "saved.csv")
        m.dw_save(pd.DataFrame({"id": range(1, 9), "v": [1.5, 2.0, 100000.0, 1 / 3, 0.00002, 1e-7, 1e15, None],
                                "whole": [2020.0, 1e5, 0, -3, 1e6, 7, 8, None]}), saved)
        out.update(saved=Path(saved).read_bytes().decode("utf-8").replace("\n", "|"), record=os.path.isfile(saved + ".provenance.json"),
                   used=_cells(m.dw_use(saved).head(4)))
        state.configure(dw_mode="producer", dw_apis_allowed=True, dw_records_dir=None, teamsRawData=str(d / "raw"),
                        dw_url_allowlist=["^file://"])
        out["downloaded"] = [m.dw_download_files(lists[0], "census")["status"].iloc[0] for _ in range(2)]
        out["changed_file_stops"] = _refused(lambda: m.dw_download_files(lists[1], "census"))["refused"]
        out["producer_may_call"] = not _refused(lambda: m.dw_require_no_api())["refused"]
        new = m.create_official_stats_project(d / "project", "single-producer")
        out["project"] = sorted(f"{p} {s}" for p, s in zip(new["path"], new["status"]))
        r = m.dw_publish(str(d / "teams" / "a.csv"), indicator="IND_X", vintage="2026-01", sector="ws")
        out["published"] = [r["status"], r["response_body"]["endpoint"]]
        state.configure(dw_mode="reviewer", dw_apis_allowed=False)
        out["reviewer_may_call"] = not _refused(lambda: m.dw_require_no_api())["refused"]
        (d / "raw" / "_apis" / "csv").mkdir(parents=True)
        shutil.copyfile(fx("un_population_total.csv"), d / "raw" / "_apis" / "csv" / "un_population_total.csv")
        state.configure(teamsRawDataCanonical=str(d / "raw"))
        out["pop"] = _cells(m.dw_pop().sort_values("REF_AREA"))
        out_json(out, cid)
    finally:
        state.configure(teamsWrkData=None, teamsRawData=None, teamsRawDataCanonical=None, dw_url_allowlist=None)
        plain()


def defaults_analysis(cid: str) -> None:
    """Each function with the arguments that say on what, no other."""
    plain()
    left, right = m.dw_use(fx("merge_left.csv")), m.dw_use(fx("merge_right.csv"))
    ref, cur = m.dw_use(fx("compare_reference.csv")), m.dw_use(fx("compare_current.csv"))
    r = m.dw_compare(cur, ref, by=["REF_AREA", "TIME_PERIOD"])
    s, p = r["summary"].iloc[0], m.dw_profile_diff(r, by=["REF_AREA", "TIME_PERIOD"])["columns"]
    window = m.dw_apply_time_window(m.dw_use(fx("time_window_input.csv")), start_year=2016, end_year=2020)
    x, v2, w = (m.dw_use(fx(f)) for f in ("aggregate_v1_input.csv", "aggregate_input.csv", "nestweight_input.csv"))
    out_json({"merge": _cells(m.dw_merge(left, right, by=["REF_AREA"])),
              "aggregate_data": _cells(m.dw_aggregate_data(x, value="value", weight="weight", by=["Region_Code"])),
              "aggregate_data_v2": _cells(m.dw_aggregate_data_v2(v2, value="value", weight="weight", by=["Region_Code"])),
              "nestweight": _cells(m.dw_nestweight(w, value="value", by="stratum")),
              "compare": [int(s[k]) for k in ("added", "removed", "changed")],
              "profile": [f"{c} {int(n)}" for c, n in zip(p["column"], p["n_changed"])],
              "time_window": _cells(window.sort_values(["REF_AREA", "TIME_PERIOD"]))}, cid)


def use_number_spellings(cid: str) -> None:
    plain()
    m.dw_warnings(clear=True)
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        x = m.dw_use(fx("number_spellings.csv"))
        codes = list(m.dw_warnings(clear=True)["code"])
        m.dw_use(fx("na_spellings.csv"))
    out_json({"cells": _cells(x), "codes": codes, "clean_file_codes": len(m.dw_warnings(clear=True))}, cid)


def use_excel_codes(cid: str) -> None:
    plain()
    late = m.dw_use(fx("excel_late_text.xlsx"))["late"]
    out_json({"cells": _cells(m.dw_use(fx("excel_codes.xlsx"))),
              "late": {"text": all(isinstance(v, str) for v in late.dropna()), "missing": int(late.isna().sum()),
                       "first": str(late.iloc[0]), "last": str(late.iloc[-1])}}, cid)


def fetch_csv_cells(cid: str) -> None:
    d = _fresh(cid)
    plain()
    try:
        state.configure(teamsRawData=str(d), teamsRawDataCanonical=str(d), dw_mode="producer", dw_apis_allowed=True)
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            got = [_cells(m.dw_api_fetch("csv", "k", url=str(fx("fetched.csv")))) for _ in range(2)]
        frozen = (d / "_apis" / "csv" / "k.csv").read_text(encoding="utf-8").replace('"', "").splitlines()
        out_json({"first": got[0], "again": got[1], "frozen": frozen}, cid)
    finally:
        m.dw_warnings(clear=True)
        state.configure(teamsRawData=None, teamsRawDataCanonical=None)
        plain()


def fetch_wb_defaults(cid: str) -> None:
    from types import SimpleNamespace
    from unittest import mock
    from cso_toolkit import dw_api
    d = _fresh(cid)
    answers = json.loads(Path(fx("wb_answer.json")).read_text(encoding="utf-8"))

    def call(method, url, **kw):
        return SimpleNamespace(json=lambda: answers[url.rsplit("/", 1)[1]])

    def get(key, indicator, **kw):
        return _cells(m.dw_api_fetch("wb", key, indicator=indicator, start_date=2020, end_date=2021, **kw))
    plain()
    try:
        state.configure(teamsRawData=str(d), teamsRawDataCanonical=str(d), dw_mode="producer", dw_apis_allowed=True)
        with mock.patch.object(dw_api, "_http_call", call), warnings.catch_warnings():
            warnings.simplefilter("ignore")
            out = {"default": get("one", "SP.POP.TOTL"), "all": get("all", "SP.POP.TOTL", country="all"),
                   "two": get("two", ["SP.POP.TOTL", "SP.DYN.IMRT.IN"])}
        rec = json.loads((d / "_apis" / "wb" / "all.csv.provenance.json").read_text(encoding="utf-8"))
        out_json({**out, "same_request": rec["metadata"]["request"].get("country") == "all"}, cid)
    finally:
        m.dw_warnings(clear=True)
        state.configure(teamsRawData=None, teamsRawDataCanonical=None)
        plain()


def use_excel_missing(cid: str) -> None:
    plain()
    out = {}
    for ext in ("xlsx", "xlsm"):
        x = m.dw_use(fx(f"excel_missing.{ext}")).sort_values("id")
        out[ext] = {"s_missing": [bool(v) for v in x["s"].isna()],
                    "n_numeric": bool(pd.api.types.is_numeric_dtype(x["n"])),
                    "n_missing": [bool(v) for v in x["n"].isna()],
                    "none_numeric": bool(pd.api.types.is_numeric_dtype(x["none"])),
                    "none_missing": int(x["none"].isna().sum()),
                    "null_kept": " ".join(x["null"].dropna()),
                    "d_missing": [bool(v) for v in x["d"].isna()],
                    "d_first": x["d"].iloc[0].strftime("%Y-%m-%d")}
    out_json(out, cid)


def compare_fold_spaces(cid: str) -> None:
    plain()
    ref = pd.DataFrame({"k": list("ABCDEFG"), "v": ["x", "x", "", "", "", "", "x"]})
    cur = pd.DataFrame({"k": list("ABCDEFG"),
                        "v": ["x\u00a0", "\u3000x\t", "\u00a0NA", "nan", "None", "na", "x"]})
    r = m.dw_compare(cur, ref, by=["k"], value_cols=["v"])
    s = r["summary"].iloc[0]
    out_json({"added": int(s["added"]), "removed": int(s["removed"]), "changed": int(s["changed"]),
              "changed_keys": sorted(str(k) for k in r["changed"]["k"])}, cid)


def compare_ref_unreadable(cid: str) -> None:
    plain()
    d = work / cid
    d.mkdir(parents=True, exist_ok=True)
    cur = pd.DataFrame({"k": ["a", "b"], "v": ["1", "2"]})
    with warnings.catch_warnings(record=True) as rec:
        warnings.simplefilter("always")
        r = m.dw_compare(cur, str(d / "no_such_reference.csv"), by=["k"])
    first = any("first deposit" in str(w.message) for w in rec)
    zero = d / "zero.csv"
    zero.write_bytes(b"")
    folder = d / "folder.csv"
    folder.mkdir(exist_ok=True)
    z = _refused(lambda: m.dw_compare(cur, str(zero), by=["k"]))
    f = _refused(lambda: m.dw_compare(cur, str(folder), by=["k"]))
    out_json({"missing_first_deposit": first, "missing_added": int(r["summary"].iloc[0]["added"]),
              "zero_refused": z["refused"], "zero_envelope": z["envelope"],
              "folder_refused": f["refused"], "folder_envelope": f["envelope"]}, cid)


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


def merge_shared_column(cid: str) -> None:
    plain()
    x = pd.DataFrame({"REF_AREA": ["AAA", "BBB"], "v": [1, 2]})
    y = pd.DataFrame({"REF_AREA": ["AAA", "CCC"], "v": [10, 30], "name": ["a", "c"]})
    r = m.dw_merge(x, y, by=["REF_AREA"], how="1:1")
    out_json({"columns": list(r.columns), "v_x": r["v_x"].tolist(),
              "v_y": [None if pd.isna(v) else v for v in r["v_y"]]}, cid)


def compare_default_tolerance(cid: str) -> None:
    plain()
    ref = pd.DataFrame({"k": ["a", "b", "c"], "v": [1.0, 1.0, 1.0]})
    cur = pd.DataFrame({"k": ["a", "b", "c"], "v": [1.0, 1.000005, 1.00002]})
    r = m.dw_compare(cur, ref, by=["k"], numeric_value_cols=["v"])
    out_json({"changed": int(r["summary"].iloc[0]["changed"]), "changed_keys": sorted(r["changed"]["k"])}, cid)


def save_replace_producer(cid: str) -> None:
    d = work / cid
    shutil.rmtree(d, ignore_errors=True)
    d.mkdir(parents=True)
    state.configure(dw_mode="producer", teamsFolder=str(d), teamsFolderCanonical=str(d))
    p = d / "x.csv"

    def put(a: int, **kw):
        try:
            m.dw_save(pd.DataFrame({"a": [a]}), path=str(p), **kw)
        except Exception as e:  # noqa: BLE001
            return e
        return None

    def at() -> int:
        return int(pd.read_csv(p)["a"][0])

    try:
        put(1)
        e = put(2, overwrite=True)
        kept = at() == 1
        force_only = put(3, overwrite=False, force=True)
        put(4, overwrite=True, force=True)
        replaced = at() == 4
        plain()
        put(5, overwrite=True)
        no_mode = at() == 5
        state.configure(dw_mode="reviewer", teamsFolder=str(d), teamsWrkData=str(d), teamsFolderCanonical=None)
        put(6)
        out_json({"overwrite_alone_stops": e is not None, "envelope": e is not None and is_envelope(e),
                  "names_force": "force" in str(e), "file_kept": kept, "force_replaces": replaced,
                  "force_without_overwrite_stops": force_only is not None,
                  "no_mode_overwrite_replaces": no_mode, "reviewer_replaces": at() == 6}, cid)
    finally:
        state.configure(teamsFolder=None, teamsWrkData=None)
        plain()


def aggregate_v1(cid: str) -> None:
    plain()
    x = m.dw_use(fx("aggregate_v1_input.csv"))

    def run(method: str) -> pd.DataFrame:
        a = m.dw_aggregate_data(x, value="value", weight="weight", by=["Region_Code"], method=method,
                             pop_coverage=True, country_coverage=True)
        a = a[["Region_Code", "Aggregate", "Pop_Covered", "Country_Coverage"]]
        return a.assign(method=method)[["method", "Region_Code", "Aggregate", "Pop_Covered",
                                        "Country_Coverage"]]

    out_csv(pd.concat([run("mean"), run("weighted_mean")], ignore_index=True), cid)


def time_window_latest(cid: str) -> None:
    plain()
    x = m.dw_use(fx("time_window_input.csv"))
    out_csv(m.dw_apply_time_window(x, start_year=2016, end_year=2020, exemptions=["CCC"],
                                exclusions=["DDD"]), cid)


def time_window_by(cid: str) -> None:
    plain()
    x = m.dw_use(fx("time_window_by_input.csv"))
    out_csv(m.dw_apply_time_window(x, start_year=2015, end_year=2023, by=["INDICATOR", "SEX"]), cid)


def time_window_warnings(cid: str) -> None:
    plain()
    x = m.dw_use(fx("time_window_by_input.csv"))

    def run(by):
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            r = m.dw_apply_time_window(x, start_year=2015, end_year=2023, by=by)
        msgs = [str(w.message) for w in caught]
        found = []
        if any("more than one INDICATOR" in t for t in msgs):
            found.append("indicators")
        if any("more than one row in their latest year" in t for t in msgs):
            found.append("ties")
        return len(r), found

    runs = {"no_by": run(None), "by_indicator": run("INDICATOR"),
            "by_indicator_sex": run(["INDICATOR", "SEX"])}
    out_json({"rows": {k: v[0] for k, v in runs.items()},
              "warnings": {k: v[1] for k, v in runs.items()}}, cid)


def agg_footnote(cid: str) -> None:
    f = m.dw_generate_agg_footnote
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


def verbosity_options(cid: str) -> None:
    import contextlib
    import io
    st = m._state
    saved = (st.dw_verbose, st.dw_debug, logging.getLogger("cso_toolkit").level)
    st.dw_verbose = st.dw_debug = None
    state = lambda: {"verbose": st.dw_verbose, "debug": st.dw_debug}   # noqa: E731
    try:
        with contextlib.redirect_stdout(io.StringIO()):
            a = m.dw_verbosity(verbose=True, debug=False); a_opt = state()
            b = m.dw_verbosity(verbose=False, debug=True); b_opt = state()
            c0 = m.dw_verbosity(); c_opt = state()
            e = m.dw_verbosity(debug=False); e_opt = state()
    finally:
        st.dw_verbose, st.dw_debug = saved[0], saved[1]
        logging.getLogger("cso_toolkit").setLevel(saved[2])
    out_json({"on": a, "on_options": a_opt, "debug_on": b, "debug_on_options": b_opt,
              "no_args": c0, "no_args_options": c_opt,
              "debug_off": e, "debug_off_options": e_opt}, cid)


def publish_dry_run(cid: str) -> None:
    import re
    d = _fresh(cid).resolve()
    p = d / "artifact.csv"
    p.write_bytes(b"a,b\n1,2\n")

    def refused(call) -> dict:
        try:
            call()
        except Exception as e:  # noqa: BLE001
            return {"refused": True, "envelope": is_envelope(e)}
        return {"refused": False, "envelope": False}

    plain()
    try:
        q = lambda *a, **k: m.dw_publish(*a, verbose=False, **k)   # noqa: E731
        r = q(str(p), indicator="IND_X", vintage="2026-01", sector="ws")
        b = r["response_body"]
        checks = {
            "missing_args": refused(lambda: q(str(p))),
            "empty_arg": refused(lambda: q(str(p), indicator="", vintage="2026-01", sector="ws")),
            "vector_arg": refused(lambda: q(str(p), indicator="IND_X", vintage="2026-01", sector=["ws", "nt"])),
            "missing_file": refused(lambda: q(str(d / "absent.csv"), "IND_X", "2026-01", "ws")),
            "folder": refused(lambda: q(str(d), "IND_X", "2026-01", "ws")),
            "endpoint": refused(lambda: q(str(p), "IND_X", "2026-01", "ws", endpoint="sdmx")),
            "live": refused(lambda: q(str(p), "IND_X", "2026-01", "ws", dry_run=False)),
        }
        m._state.configure(dw_mode="reviewer", dw_apis_allowed=False)
        checks["reviewer"] = refused(lambda: q(str(p), "IND_X", "2026-01", "ws"))
    finally:
        plain()
    out_json({"names": list(r), "status": r["status"], "submission_id": r["submission_id"],
              "idempotent": r["idempotent"], "payload_names": list(b),
              "path_echoed": b["path"] == str(p), "indicator": b["indicator"], "vintage": b["vintage"],
              "sector": b["sector"], "endpoint": b["endpoint"], "sha256": b["sha256"], "bytes": b["bytes"],
              "built_at_utc": bool(re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z", b["built_at"])),
              "toolkit_is_version": b["toolkit"] == m.dw_toolkit_version(),
              "refusals": checks}, cid)


def mkdir_nested(cid: str) -> None:
    d = str(_fresh(cid).resolve()).replace("\\", "/")
    pre = os.path.isdir(f"{d}/a")
    ret = m.dw_mkdir(d, "a/b/c", verbose=False)
    made = os.path.isdir(f"{d}/a/b/c")
    try:
        m.dw_mkdir(d, "a/b/c", verbose=False)
        again = True
    except Exception:  # noqa: BLE001
        again = False
    m.dw_mkdir(d, "a/b/e", verbose=False)
    sib = os.path.isdir(f"{d}/a/b/e") and os.path.isdir(f"{d}/a/b/c")
    m.dw_mkdir(d, "x\\y", verbose=False)
    bs = os.path.isdir(f"{d}/x/y")
    err = None
    try:
        m.dw_mkdir(f"{d}/absent", "z", verbose=False)
    except Exception as e:  # noqa: BLE001
        err = e
    out_json({"fresh_folder": not pre, "created": made, "returns_folder": ret == f"{d}/a/b/c",
              "second_run_ok": again, "sibling_added": sib, "backslashes_split": bs,
              "missing_parent_refused": err is not None,
              "missing_parent_envelope": err is not None and is_envelope(err),
              "missing_parent_not_created": not os.path.isdir(f"{d}/absent")}, cid)


def map_drive_dryrun(cid: str) -> None:
    # Dry runs and discover only: no drive is mapped or removed. The letter is
    # one with no drive behind it; C: is a local disk with no share behind it.
    d = _fresh(cid).resolve()
    free = next(l for l in "qrtuvwxyponmlkjihg" if not os.path.isdir(f"{l}:/"))
    FREE = free.upper() + ":"

    def q(**kw):
        return m.dw_map_drive(verbose=False, **kw)

    x = q(letter=free, unc=r"\\host\share", dryrun=True)
    c0 = q(letter="c", unc=r"\\host\share", dryrun=True)
    cfg = d / "map_drive_cfg.yml"
    cfg.write_text(f'dw_mode: reviewer\ndwZDrive: "{free}:/"\n' + "dwZDriveUNC: '\\\\srv\\dwshare'\n",
                   encoding="utf-8")
    g = q(config=cfg, dryrun=True)
    o = q(config=cfg, letter="c", dryrun=True)
    cfg2 = d / "map_drive_cfg2.yml"
    cfg2.write_text(f'dw_mode: reviewer\ndwZDrive: "{free}:/"\n', encoding="utf-8")
    err = None
    try:
        q(config=cfg2, dryrun=True)
    except Exception as e:  # noqa: BLE001
        err = e
    dsc = q(letter="c", discover=True)
    out_json({"explicit_dryrun": x["status"] == "dryrun", "explicit_letter_normalised": x["letter"] == FREE,
              "explicit_unc": x["unc"] == r"\\host\share",
              "local_disk_already_mapped": c0["status"] == "already-mapped", "local_disk_letter": c0["letter"] == "C:",
              "config_dryrun": g["status"] == "dryrun", "config_letter": g["letter"] == FREE,
              "config_unc": g["unc"] == r"\\srv\dwshare",
              "option_overrides_config": o["letter"] == "C:" and o["unc"] == r"\\srv\dwshare",
              "no_share_refused": err is not None, "no_share_envelope": err is not None and is_envelope(err),
              "discover_letter": dsc["letter"] == "C:", "discover_local_disk_has_no_share": dsc["unc"] == ""}, cid)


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


def use_region_release_url(cid: str) -> None:
    import re
    case = _case(cid)
    # An empty allowlist: a URL the rule misses stops there, unfetched.
    state.configure(dw_url_allowlist=())
    errs = []
    for u in case["urls"]:
        try:
            m.dw_use(u)
            errs.append(None)
        except Exception as e:  # noqa: BLE001
            errs.append(e)
    msgs = ["" if e is None else str(e) for e in errs]
    refused = ["The region release file is read with" in s for s in msgs]
    sha = re.search(r"[0-9a-f]{40}", case["urls"][0]).group(0)
    out_json({"refused": refused,
              "envelope": errs[0] is not None and is_envelope(errs[0]),
              "fix_names_commit": f'Fix: dw_groupings(ref="{sha}")' in msgs[0],
              "others_reach_allowlist": all("dw_url_allowlist" in s
                                            for s, r in zip(msgs, refused) if not r)},
             cid)


def _case(cid: str) -> dict:
    return json.loads((REPO / "conformance" / "cases" / f"{cid}.json").read_text(encoding="utf-8"))


def _fresh(cid: str) -> Path:
    d = work / cid

    def writable(fn, p, _exc):                 # git object files are read-only on Windows
        os.chmod(p, 0o700)
        fn(p)

    if d.exists():
        shutil.rmtree(d, onerror=writable)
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


def shared_places(cid: str) -> None:
    w = _fresh(cid).resolve()

    def put(f: str, text: str) -> None:
        (w / f).parent.mkdir(parents=True, exist_ok=True)
        (w / f).write_bytes(text.encode("utf-8"))

    dw = "DW (1)+2"
    for f in (f"{dw}/01/deep/a b.csv", "z/01/deep/a b.csv", f"{dw}/top.csv", "z/top.csv"):
        put(f, "id,v\nAFG,1\n")
    put(f"{dw}-old/x.csv", "id,v\nAFG,1\n"); put("z/-old/x.csv", "id,v\nAFG,1\n")
    put("z/01/only_z.csv", "id,v\nAFG,3\n")
    put("box-old/x.csv", "id,v\nAFG,5\n"); put(f"{dw}/01-old/x.csv", "id,v\nAFG,9\n")
    put(f"{dw}/in/a.csv", "id,v\nAFG,1\n"); put("z/in/a.csv", "id,v\nAFG,1\n")
    put(f"{dw}/in/a.csv.provenance.json", '{"user": "p", "rows": 1, "metadata": {"n": [1, 2]}}\n')
    put("z/in/a.csv.provenance.json",
        '{"user": "p", "rows": 1, "metadata": {"n": [1, 2]}, "z_copy": {"copied_by": "r", "n": [1]}}\n')
    keys = ("teamsWrkData", "teamsWrkDataCanonical", "teamsFolderCanonical", "dwZDrive", "dw_z_available", "dw_mode")
    was = {k: getattr(state, k) for k in keys}
    state.configure(teamsWrkData=str(w / "box"), teamsWrkDataCanonical=str(w / dw / "01"),
                    teamsFolderCanonical=str(w / dw), dwZDrive=str(w / "z"), dw_z_available=True)
    try:
        def st(f: str, **kw) -> dict:
            return m.dw_verify_z(str(w / f), **kw)

        def read(f: str) -> int:
            return int(m.dw_use(str(w / f))["v"].iloc[0])

        rec = f"{dw}/in/a.csv.provenance.json"
        deep = st(f"{dw}/01/deep/a b.csv")
        res = {"deep": deep["status"], "top": st(f"{dw}/top.csv")["status"],
               "beside_the_root": st(f"{dw}-old/x.csv")["status"],
               "z_path": str(deep["z_path"]).replace("\\", "/").endswith("/z/01/deep/a b.csv"),
               "marked_record": st(rec)["status"], "marked_record_sha": st(rec, compare="sha256")["status"]}
        state.configure(dw_mode="producer")
        res["producer_reads"] = read("box/deep/a b.csv")
        state.configure(dw_mode="reviewer")
        res["reviewer_reads"] = read("box/deep/a b.csv")
        res["reviewer_reads_z"] = read("box/only_z.csv")
        res["reviewer_reads_beside"] = read("box-old/x.csv")
        state.configure(dw_mode=was["dw_mode"])
        got = m.dw_fetch_inputs(str(w / "local"), "in")
        res["inputs"] = [f"{r.file} {r.teams} {r.z}" for r in got.itertuples()]
        put("z/in/a.csv.provenance.json", '{"user": "q", "rows": 1, "metadata": {"n": [1, 2]}, "z_copy": {}}\n')
        res["other_record_refused"] = _refused(lambda: m.dw_fetch_inputs(str(w / "local"), "in"))["refused"]
    finally:
        state.configure(**was)
    out_json(res, cid)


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
        state.configure(teamsFolderCanonical=None, dwZDrive=None, dw_z_available=None)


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
            "baseline_at_ok": bool(re.match(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$",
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
    p = m.dw_profile_create("certproj", output_path=d / "repo")
    good = m.dw_profile_review(p, verbose=False)
    bare = d / "bare.py"
    bare.write_text("x = 1\n", encoding="utf-8")
    b = m.dw_profile_review(bare, verbose=False)
    lax = m.dw_profile_review(bare, require_dw_mode=False, verbose=False)
    miss = _refused(lambda: m.dw_profile_review(d / "absent.py", verbose=False))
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
        unset = _refused(lambda: m.dw_api_fetch("wb", "pop"))
        # An empty sandbox: the copy is found in the deposit.
        state.configure(teamsRawData=str(d / "sandbox"), teamsRawDataCanonical=str(d))
        x = m.dw_api_fetch("wb", "pop")
        state.configure(dw_mode="reviewer", dw_apis_allowed=False)
        rv = m.dw_api_fetch("wb", "pop")
        missing = _refused(lambda: m.dw_api_fetch("wb", "absent"))
        wrong_ext = _refused(lambda: m.dw_api_fetch("wb", "pop", ext="parquet"))
        out_json({"rows": len(x), "columns": list(x.columns),
                  "value": [int(v) for v in x["value"]], "reviewer_reads": len(rv) == 2,
                  "missing_refused": missing["refused"], "missing_envelope": missing["envelope"],
                  "wrong_ext_refused": wrong_ext["refused"],
                  "unset_root_refused": unset["refused"],
                  "unset_root_envelope": unset["envelope"]}, cid)
    finally:
        state.configure(teamsRawData=None, teamsRawDataCanonical=None)
        plain()


def _fetch_stub(bodies: dict):
    """Replace the HTTP call of dw_api by one that returns bodies[url]."""
    from types import SimpleNamespace
    from unittest import mock
    from cso_toolkit import dw_api
    calls = []

    def call(method, url, **kw):
        calls.append(url)
        return SimpleNamespace(content=bodies[url], headers={}, url=url)
    return mock.patch.object(dw_api, "_http_call", call), calls


def fetch_frozen(cid: str) -> None:
    """A frozen copy against its record and the call (#307, #607): see the case's notes."""
    d = _fresh(cid)
    src = str(d / "src.csv").replace("\\", "/")
    Path(src).write_bytes(b"id,v\n004,1.0\n005,2.5\n")
    body = b"id,v\n004,1\n005,2.5\n"
    a, b = "https://x.org/a.csv", "https://x.org/b.csv"

    def put(api, key, meta, text=body):
        f = d / "_apis" / api / f"{key}.csv"
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_bytes(text)
        Path(f"{f}.provenance.json").write_text(json.dumps(
            {"sha256": hashlib.sha256(body).hexdigest(), "metadata": meta}), encoding="utf-8")

    def step(*args, **kw):
        m.dw_warnings(clear=True)
        stopped = False
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            try:
                m.dw_api_fetch(*args, **kw)
            except Exception:  # noqa: BLE001
                stopped = True
        got = list(m.dw_warnings(clear=True)["code"])
        return got[-1] if got else "refused" if stopped else "silent"

    plain()
    try:
        state.configure(teamsRawData=str(d), teamsRawDataCanonical=str(d), dw_mode="producer", dw_apis_allowed=True)
        res = {"first": step("csv", "live", url=src), "again": step("csv", "live", url=src)}
        put("csv", "c", {"request": {"url": a}})
        res["other_url"] = step("csv", "c", url=b)
        res["ignored"] = step("csv", "c", url=b, ignore_args="url")
        res["nothing_asked"] = step("csv", "c")
        put("csv", "s", {"request": {"url": a + "?api_key=<redacted>&y=1"}})
        res["new_secret"] = step("csv", "s", url=a + "?api_key=other&y=1")
        put("github_raw", "g", {"request": {"owner_repo": "o/r", "path": "a.csv", "ref": "v1"}})
        res["default_ref"] = step("github_raw", "g", owner_repo="o/r", path="a.csv")
        put("csv", "o", {"fetch_args": f"url={a}"})
        res["old_text_same"] = step("csv", "o", url=a)
        res["old_text_other"] = step("csv", "o", url=b)
        put("csv", "o", {"fetch_args": {"url": a}})
        res["old_object_same"] = step("csv", "o", url=a)
        put("csv", "n", {"api": "csv"})
        res["no_arguments"] = step("csv", "n", url=a)
        put("csv", "e", {"request": {"url": a}}, body.replace(b"\n", b"\r\n"))
        res["line_endings"] = step("csv", "e", url=a)
        put("csv", "e", {"request": {"url": a}}, body.replace(b"2.5", b"9.5"))
        res["edited"] = step("csv", "e", url=a)
        state.configure(dw_apis_allowed=None)
        res["no_flag"] = step("csv", "absent", url=a)
        state.configure(dw_mode="producr", dw_apis_allowed=True)
        res["unknown_mode"] = step("csv", "absent", url=a)
        meta = json.loads((d / "_apis" / "csv" / "live.csv.provenance.json").read_text(encoding="utf-8"))["metadata"]
        out_json({**res, "record_keys": sorted(meta), "request_is_url": meta["request"] == {"url": src},
                  "request_hash": meta["request_sha256"] == hashlib.sha256(f"url\t{src}\n".encode()).hexdigest()}, cid)
    finally:
        state.configure(teamsRawData=None, teamsRawDataCanonical=None)
        plain()


def _publish_project(w: Path) -> dict:
    """Three files, their records, and a review, the same bytes in every language."""
    import shutil
    if w.exists():
        shutil.rmtree(w)
    teams, z = w / "teams" / "wrk" / "s1", w / "z" / "wrk" / "s1"
    for p in (teams / "sub", z / "sub", w / "box" / "s1"):
        p.mkdir(parents=True)

    def put(f: Path, text: str) -> None:
        f.write_bytes(text.encode("utf-8"))

    def record(sha: str, user: str, at: str, lang: str, mark: str = "") -> str:
        return ('{"user": "' + user + '", "written_at": "' + at + '", "sha256": "' + sha
                + '", "written_with": {"language": "' + lang + '", "version": "1.2", "toolkit": "0.22.0"}' + mark + "}\n")

    a, b, c = "id,v\na,1\n", "id,v\nb,2\n", "id,v\nc,3\n"
    sha = {k: hashlib.sha256(x.encode()).hexdigest() for k, x in (("a", a), ("b", b))}
    put(teams / "a.csv", a)
    put(z / "a.csv", a)
    put(teams / "a.csv.provenance.json", record(sha["a"], "ana", "2026-12-28T10:00:00Z", "R"))
    put(z / "a.csv.provenance.json", record(sha["a"], "ana", "2026-12-28T10:00:00Z", "R", ', "z_copy": {"what": "copied"}'))
    put(teams / "b.csv", b)
    put(z / "b.csv", a)
    put(teams / "b.csv.provenance.json", record(sha["b"], "ben", "2026-12-28T13:30:00+0100", "Python"))
    put(teams / "sub" / "c.csv", c)
    put(z / "sub" / "c.csv", c)
    for p in (teams, z):
        put(p / "sub" / "c.csv.provenance.json", record("0" * 64, "ana", "2026-12-27T10:00:00Z", "R"))
        put(p / "sub" / "d.xlsx", "id,v\nd,4\n")
        put(p / "sub" / "d.xlsx.provenance.json", record("0" * 64, "ana", "2026-12-27T10:00:00Z", "R"))
    state.configure(teamsWrkData=str(w / "teams" / "wrk"), teamsWrkDataCanonical=str(w / "teams" / "wrk"),
                    teamsFolderCanonical=str(w / "teams"), dwZDrive=str(w / "z"), dw_z_available=True,
                    dw_records_dir=str(w / "records"))
    return {"teams": teams, "z": z, "sha": sha, "put": put, "records": w / "records" / "s1"}


_PUBLISH_KEYS = ("teamsWrkData", "teamsWrkDataCanonical", "teamsFolderCanonical", "dwZDrive", "dw_z_available",
                 "dw_records_dir", "dw_mode", "dw_apis_allowed")


def _publish_step(path, mode, **kw) -> str:
    """The codes of one call, sorted, each once; refused without a code."""
    state.configure(dw_mode=mode)
    m.dw_warnings(clear=True)
    ok = True
    try:
        m.dw_publish(str(path), "IND_X", "2026-01", "s1", **kw)
    except Exception:  # noqa: BLE001
        ok = False
    codes = " ".join(sorted(set(m.dw_warnings(clear=True)["code"])))
    return codes or ("ok" if ok else "refused")


def publish_check(cid: str) -> None:
    """A publisher's session stops where the two places do not agree (#604)."""
    w = _fresh(cid).resolve() / "p"
    plain()
    was = {k: getattr(state, k) for k in _PUBLISH_KEYS}
    res: dict = {}

    def both(name: str, change=None, path=None) -> None:
        p = _publish_project(w)
        f = p["teams"] / "a.csv" if path is None else path
        if change is not None:
            change(p)
        res[name] = [_publish_step(f, "publisher"), _publish_step(f, "producer")]

    def drop(place: str, name: str):
        return lambda p: (p[place] / name).unlink()

    try:
        both("ready")
        both("by_z_path", path=w / "z/wrk/s1/a.csv")
        both("by_project_path", lambda p: state.configure(teamsWrkData=str(w / "box")), path=w / "box/s1/a.csv")
        both("file_not_on_z", drop("z", "a.csv"))
        both("file_not_in_deposit", drop("teams", "a.csv"))
        both("record_not_on_z", drop("z", "a.csv.provenance.json"))
        both("record_not_in_deposit", drop("teams", "a.csv.provenance.json"))
        both("files_differ", lambda p: p["put"](p["z"] / "a.csv", "id,v\na,9\n"))
        both("records_differ", lambda p: p["put"](p["z"] / "a.csv.provenance.json", '{"user": "x"}\n'))
        both("two_problems", path=w / "teams/wrk/s1/b.csv")
        both("record_of_another_file", path=w / "teams/wrk/s1/sub/c.csv")
        both("office_file_changed", path=w / "teams/wrk/s1/sub/d.xlsx")
        both("z_away", lambda p: state.configure(dw_z_available=False))
        both("no_z", lambda p: state.configure(dwZDrive=None, dw_z_available=None))
        both("no_place", lambda p: p["put"](w / "alone.csv", "a\n"), path=w / "alone.csv")
        both("no_file", path=w / "none.csv")
        p = _publish_project(w)
        f = p["teams"] / "a.csv"
        res["reviewer"] = _publish_step(f, "reviewer")
        res["no_mode"] = _publish_step(f, None)
        res["unknown_mode"] = _publish_step(f, "reviewr")
        res["kept_by_others"] = p["records"].exists()
        res["live_producer"] = _publish_step(f, "producer", dry_run=False)
        res["live_publisher"] = _publish_step(f, "publisher", dry_run=False)
        res["kept_by_publisher"] = sorted(x.relative_to(p["records"]).as_posix() for x in p["records"].rglob("*") if x.is_file())
        state.configure(dw_mode="publisher")
        m.dw_warnings(clear=True)
        try:
            m.dw_save(pd.DataFrame({"id": ["a"], "v": [1]}), str(p["teams"] / "n.csv"))
        except Exception:  # noqa: BLE001
            pass
        res["save"] = " ".join(m.dw_warnings(clear=True)["code"])
        res["saved"] = (p["teams"] / "n.csv").exists()
    finally:
        state.configure(**was)
        plain()
    out_json(res, cid)


def use_places(cid: str) -> None:
    """Where dw_use finds a file: one read a step, and its codes."""
    w = _fresh(cid).resolve() / "p"
    plain()
    keys = ("teamsFolder", "teamsFolderCanonical", "teamsWrkData", "teamsWrkDataCanonical", "teamsRawData",
            "teamsRawDataCanonical", "dwZDrive", "dw_z_available", "dw_mode")
    was = {k: getattr(state, k) for k in keys}
    for d in ("box/wrk", "box/other", "teams/wrk", "teams/other", "z/wrk", "z/other"):
        (w / d).mkdir(parents=True)
    for f in ("teams/wrk/t.csv", "z/wrk/z.csv", "teams/other/o.csv", "z/other/o.csv"):
        (w / f).write_bytes(b"id,v\na,1\n")
    res: dict = {}

    def step(name: str, mode: str, z: bool, path: str, **kw) -> None:
        state.configure(dw_mode=mode, dw_z_available=z)
        m.dw_warnings(clear=True)
        ok = True
        try:
            m.dw_use(str(w / path), **kw)
        except Exception:  # noqa: BLE001
            ok = False
        res[name] = " ".join(m.dw_warnings(clear=True)["code"]) or ("ok" if ok else "refused")

    try:
        state.configure(teamsFolder=str(w / "box"), teamsFolderCanonical=str(w / "teams"),
                        teamsWrkData=str(w / "box/wrk"), teamsWrkDataCanonical=str(w / "teams/wrk"),
                        teamsRawData=None, teamsRawDataCanonical=None, dwZDrive=str(w / "z"))
        step("z_away_in_deposit", "reviewer", False, "box/wrk/t.csv")
        step("z_away_only_on_z", "reviewer", False, "box/wrk/z.csv")
        step("z_here_not_on_z", "reviewer", True, "box/wrk/t.csv")
        step("deposit_path_only_on_z", "reviewer", True, "teams/wrk/z.csv")
        step("own_path_only_on_z", "reviewer", True, "box/wrk/z.csv")
        step("producer_own_folder", "producer", True, "box/other/o.csv")
        step("producer_no_fallback", "producer", True, "box/other/o.csv", fallback_canonical=False)
        step("reviewer_own_folder", "reviewer", True, "box/other/o.csv")
        step("publisher_only_on_z", "publisher", True, "teams/wrk/z.csv")
        step("z_path", "reviewer", True, "z/wrk/z.csv")
    finally:
        state.configure(**was)
        plain()
    out_json(res, cid)


def publish_report(cid: str) -> None:
    """The publisher's report, and the record it is made from (#604)."""
    w = _fresh(cid).resolve() / "p"
    plain()
    was = {k: getattr(state, k) for k in _PUBLISH_KEYS}
    try:
        p = _publish_project(w)
        p["records"].mkdir(parents=True)
        p["put"](p["records"] / "review.yml",
                 'files:\n  "a.csv":\n    status: same rows\n    producer: "ana"\n    reviewer: "carla"\n'
                 '    deposited: {sha256: "' + p["sha"]["a"] + '", rows: 1}\n    reviewed: {sha256: null, rows: 1}\n'
                 '  "sub/c.csv":\n    status: same\n    producer: "ana"\n    reviewer: "dan"\n'
                 '    deposited: {sha256: "' + "0" * 64 + '", rows: 1}\n    reviewed: {sha256: null, rows: 1}\n')
        steps = [_publish_step(p["teams"] / f, "publisher") for f in ("a.csv", "b.csv", "sub/c.csv", "sub/d.xlsx")]
        lines = (p["records"] / "report_publisher.md").read_text(encoding="utf-8").splitlines()
        kept = json.loads((p["records"] / "publish" / "b.csv.json").read_text(encoding="utf-8"))
    finally:
        state.configure(**was)
        plain()
    fields = ("format", "file", "folder", "decision", "codes", "indicator", "vintage", "sector", "endpoint", "dry_run",
              "submitted", "sha256", "record_describes_file", "produced_by", "produced_at", "produced_with", "review",
              "reviewed_by", "teams", "z", "same", "inputs_named", "fetches", "acknowledged", "problems")
    out_json({"steps": steps, "record": {k: kept[k] for k in fields},
              "report": ["> - **Checked by:** (who and when)" if x.startswith("> - **Checked by:**") else x for x in lines]}, cid)


def replace_z(cid: str) -> None:
    """A reviewer replaces one old copy on Z: with the deposit's file (#680)."""
    import contextlib
    import io
    from cso_toolkit.dw_project import _current_user
    w = _fresh(cid).resolve() / "p"
    plain()
    names = (*_PUBLISH_KEYS, "teamsRawData", "teamsRawDataCanonical")
    was = {k: getattr(state, k) for k in names}
    teams, z, sand = w / "teams", w / "z", w / "sandbox"

    def side(p: Path) -> Path:
        return Path(f"{p}.provenance.json")

    def body(v: str) -> bytes:
        return f"id,v\n1,{v}\n".encode()

    def record(words: str, content: bytes) -> bytes:
        """A record from the table's words: its kind, "@9" when it describes a file with that value, and its time."""
        kind, at = words.split(" ")
        kind, _, of = kind.partition("@")
        sha = hashlib.sha256(body(of) if of else content).hexdigest()

        def mark(when: str) -> list:
            return ['  "z_copy": {', '    "copied_by": "ben",', f'    "copied_at": "{when}",', f'    "sha256": "{sha}"', "  }"]
        own = ['  "user": "ana",'] + ([] if kind == "nodate" else [f'  "written_at": "{"2026-12-31T23:00:00Z" if kind == "fetch" else at}",'])
        last = f'  "sha256": "{sha}"'
        lines = {"mark": mark(at), "filled": [*own, last + ",", *mark("2026-12-31T00:00:00Z")],
                 "read": [*own, '  "record_origin": "read",', last],
                 "fetch": [*own, f'  "metadata": {{"fetched_at": "{at}"}},', last],
                 "original": [*own, '  "places": {"repo": "manifest only", "teams": "copy", "z": "original"},', last]}.get(kind, [*own, last])
        return "\n".join(["{", *lines, "}", ""]).encode()

    def project(name: str, tb: Optional[bytes], tr: str, zb: Optional[bytes], zr: str) -> None:
        shutil.rmtree(w, ignore_errors=True)
        for p in (teams / "raw", teams / "wrk/s1", z / "wrk/s1", sand / "wrk/s1", sand / "raw"):
            p.mkdir(parents=True)
        for root, content, words in ((teams, tb, tr), (z, zb, zr)):
            f = root / "wrk/s1" / name
            if content is not None:
                f.write_bytes(content)
            if words:
                side(f).write_bytes(record(words, content or b""))
        state.configure(dw_mode="reviewer", teamsWrkData=str(sand / "wrk"), teamsWrkDataCanonical=str(teams / "wrk"),
                        teamsRawData=str(sand / "raw"), teamsRawDataCanonical=str(teams / "raw"), teamsFolderCanonical=str(teams),
                        dwZDrive=str(z), dw_z_available=True, dw_records_dir=None)

    def stamp(x: str) -> str:
        """The time in the name of a copy that had no dated record is the file's own."""
        return re.sub(r"__(?!20261201T100000Z)[0-9]{8}T[0-9]{6}Z__", "__<time>__", x)

    def files(root: Path) -> dict:
        return {p.relative_to(root).as_posix(): p.read_bytes() for p in root.rglob("*") if p.is_file()}

    def ask(path: Path, option: str = "") -> list:
        before = files(teams)
        m.dw_warnings(clear=True)
        kw = {option: True} if option else {}
        try:
            with contextlib.redirect_stdout(io.StringIO()):
                x = "|".join(v or "" for v in m.dw_replace_z(path, **kw).values())
        except Exception:  # noqa: BLE001
            x = "stopped"
        said = " ".join(sorted(set(m.dw_warnings(clear=True)["code"])))
        assert files(teams) == before
        return [stamp(f"{x} {said}".strip()), stamp(" ".join(sorted(files(z))))]

    def value(f: Path) -> str:
        return f.read_text().split("\n")[1][2:] if f.exists() else "none"

    def at(root: Path) -> Path:
        return root / "wrk/s1/a.csv"

    res: dict = {}
    try:
        for s in csv.DictReader(Path(fx("replace_z_steps.csv")).open(encoding="utf-8")):
            project("a.csv", body(s["teams"]) if s["teams"] else None, s["teams_record"], body(s["z"]) if s["z"] else None, s["z_record"])
            if s["session"] in ("producer", "publisher", "none"):
                state.configure(dw_mode=None if s["session"] == "none" else s["session"])
            if s["session"] == "z_away":
                state.configure(dw_z_available=False)
            if s["session"] == "no_z":
                state.configure(dwZDrive=None, dw_z_available=None)
            path = {"sandbox": at(sand), "z": at(z), "folder": at(teams).parent, "outside": w / "a.csv"}.get(s["path"], at(teams))
            res[s["step"]] = [*ask(path, s["option"]), value(at(z))]
            if s["step"] == "older":
                lines = side(at(z)).read_bytes().decode("utf-8").rstrip("\n").split("\n")
                res["older_record"] = [re.sub(r'^(    "(copied_at|agent|code_commit|written_with)": ).*?(,?)$', r"\1<value>\3", x)
                                       .replace(f'"{_current_user()}"', '"<user>"') for x in lines]
                old = sorted((z / "wrk/s1/_superseded").iterdir())
                res["older_kept"] = [value(old[0]), json.loads(old[1].read_text())["written_at"]]
                res["again"] = ask(path)
                m.dw_warnings(clear=True)
                m.dw_save(pd.DataFrame({"id": [1], "v": [2]}), str(at(sand)), isid=["id"])
                res["reviewed_after"] = " ".join(["codes:", *m.dw_warnings(clear=True)["code"].unique()])
        books = {x: Path(fx(f"workbook/{x}.xlsx")).read_bytes() for x in ("as_saved", "repackaged", "one_cell")}
        book = teams / "wrk/s1/b.xlsx"
        project("b.xlsx", books["repackaged"], "", books["as_saved"], "")
        res["packed_again"] = ask(book)
        project("b.xlsx", books["one_cell"], "own 2026-12-30T10:00:00Z", books["as_saved"], "own 2026-12-01T10:00:00Z")
        res["one_cell"] = ask(book)
    finally:
        state.configure(**was)
        plain()
    out_json(res, cid)


_REVIEW_Z_STEPS = ("same", "file_missing", "record_missing", "no_record_anywhere", "file_differs", "record_differs",
                   "record_without_file", "same_rows", "not_reproduced", "told_none", "session_none", "unknown_word",
                   "z_away", "no_z", "deposit_changed")


def review_z(cid: str) -> None:
    """A reviewer's run looks at Z:, and adds a reproduced file that is not there (#663)."""
    import re
    from cso_toolkit.dw_project import _current_user
    w = _fresh(cid).resolve() / "p"
    plain()
    names = (*_PUBLISH_KEYS, "teamsRawData", "teamsRawDataCanonical", "dw_url_allowlist", "dw_fill_z")
    was = {k: getattr(state, k) for k in names}
    teams, z, sand = w / "teams", w / "z", w / "sandbox"
    f = "wrk/s1/a.csv"
    side = f + ".provenance.json"
    review = w / "records" / "s1" / "review.yml"
    text = "id,v\na,1\nb,2\n"

    def put(p: Path, t: str) -> None:
        p.write_bytes(t.encode("utf-8"))

    def record(t: str) -> str:
        return ('{\n  "user": "ana",\n  "sha256": "' + hashlib.sha256(t.encode()).hexdigest()
                + '",\n  "isid": ["id"],\n  "schema": {"rows": 2},\n  "note": "a/b, \u00e9"\n}\n')

    def project() -> None:
        shutil.rmtree(w, ignore_errors=True)
        for p in (teams / "wrk/s1", z / "wrk/s1", sand / "wrk/s1", teams / "raw/src", z / "raw", sand / "raw"):
            p.mkdir(parents=True)
        for p in (teams, z):
            put(p / f, text)
            put(p / side, record(text))
        state.configure(dw_mode="reviewer", teamsWrkData=str(sand / "wrk"), teamsWrkDataCanonical=str(teams / "wrk"),
                        teamsRawData=str(sand / "raw"), teamsRawDataCanonical=str(teams / "raw"),
                        teamsFolderCanonical=str(teams), dwZDrive=str(z), dw_z_available=True,
                        dw_records_dir=str(w / "records"), dw_fill_z=None)

    def user(t: str) -> str:
        return t.replace(f'"{_current_user()}"', '"<user>"')

    def codes(ok: bool) -> str:
        got = " ".join(sorted(set(m.dw_warnings(clear=True)["code"])))
        return got or ("ok" if ok else "refused")

    def on_z() -> str:
        return " ".join(sorted(p.relative_to(z).as_posix() for p in z.rglob("*") if p.is_file()))

    def save(add: int = 0, **kw) -> list:
        m.dw_warnings(clear=True)
        ok = True
        try:
            m.dw_save(pd.DataFrame({"id": ["a", "b"], "v": [1 + add, 2]}), str(sand / f), isid=["id"], **kw)
        except Exception:  # noqa: BLE001
            ok = False
        said = codes(ok)
        lines = review.read_text(encoding="utf-8").splitlines() if review.exists() else []
        return [said, user("".join(x.strip() for x in lines if x.startswith("    z: "))), on_z()]

    def kept() -> list:
        out = []
        for x in (z / side).read_bytes().decode("utf-8").split("\n"):
            x = re.sub(r'^(    "(copied_at|agent|code_commit|written_with)": ).*?(,?)$', r"\1<value>\3", x)
            out.append(re.sub(r'"[0-9a-f]{64}"', '"<sha>"', user(x)))
        return out

    res: dict = {}
    try:
        for s in _REVIEW_Z_STEPS:
            project()
            kw: dict = {}
            if s in ("file_missing", "no_record_anywhere", "same_rows", "not_reproduced", "told_none", "session_none",
                     "unknown_word", "deposit_changed"):
                (z / f).unlink()
                (z / side).unlink()
            if s == "record_missing":
                (z / side).unlink()
            if s == "no_record_anywhere":
                (teams / side).unlink()
            if s == "file_differs":
                put(z / f, "id,v\na,9\nb,2\n")
            if s == "record_differs":
                put(z / side, record(text).replace("ana", "ben"))
            if s == "record_without_file":
                (z / f).unlink()
            if s == "same_rows":
                put(teams / f, "id,v\nb,2\na,1\n")
                put(teams / side, record("id,v\nb,2\na,1\n"))
            if s == "told_none":
                kw = {"fill_z": "none"}
            if s == "session_none":
                state.configure(dw_fill_z="none")
            if s == "unknown_word":
                kw = {"fill_z": "yes"}
            if s == "z_away":
                state.configure(dw_z_available=False)
            if s == "no_z":
                state.configure(dwZDrive=None, dw_z_available=None)
            if s == "deposit_changed":
                put(teams / f, "id,v\na,7\nb,2\n")
            res[s] = save(1 if s == "not_reproduced" else 0, **kw)
            res[s + "_report"] = _role_report(review.with_name("report_reviewer.md"), short=True)
            if s in ("file_missing", "no_record_anywhere", "same_rows"):
                res[s + "_record"] = kept()
            if s == "file_missing":
                before = (z / side).read_bytes()
                res["again"] = save()
                res["again_left_alone"] = (z / side).read_bytes() == before
        project()
        name = "src/population.csv.gz"
        shutil.copyfile(fix_dir / "download" / "population.csv.gz", teams / "raw" / name)
        state.configure(dw_url_allowlist=["^file://"])
        url = (fix_dir / "download" / "population.csv.gz").as_uri()
        m.dw_warnings(clear=True)
        r = m.dw_download_raw(url, name).iloc[0]
        res["download"] = [codes(True), r["z"], user(f'"{r["z_filled_by"]}"'), on_z()]
        r = m.dw_download_files([{"key": "p", "url": url, "rel_path": name}], sector="s1").iloc[0]
        res["download_list"] = [codes(True), r["z"], user(f'"{r["z_filled_by"]}"'), on_z()]

        # The files a run only reads: a.csv, and b.csv of the raw data beside it.
        def read(rel: str = f, **kw) -> list:
            m.dw_warnings(clear=True)
            ok = True
            try:
                m.dw_use(str(sand / rel), **kw)
            except Exception:  # noqa: BLE001
                ok = False
            said = codes(ok)
            file = w / "records" / "s1" / "reads.yml"
            lines = file.read_text(encoding="utf-8").splitlines() if file.exists() else ["no file"]
            text_ = re.sub(rf'"{re.escape(_current_user())}, [0-9TZ:-]{{20}}"', '"<user>, <time>"', user("\n".join(lines)))
            return [said, *re.sub(r'"[0-9a-f]{64}"', '"<sha>"', text_).split("\n"), on_z()]

        for s in ("read_complete", "read_missing", "read_no_record", "read_all", "read_told_all", "read_own", "read_z_away"):
            project()
            if s not in ("read_complete", "read_no_record"):
                (z / f).unlink()
            if s != "read_complete":
                (z / side).unlink()
            if s == "read_all":
                state.configure(dw_fill_z="all")
            if s == "read_own":
                put(sand / f, text)
            if s == "read_z_away":
                state.configure(dw_z_available=False)
            res[s] = read(**{"read_told_all": {"fill_z": "all"}, "read_z_away": {"verify_z": False}}.get(s, {}))
            if s == "read_all":
                res["read_all_record"] = kept()
                state.configure(dw_fill_z=None)
                res["read_again"] = read()
            if s == "read_missing":
                (teams / "raw/s1").mkdir()
                put(teams / "raw/s1/b.csv", text)
                res["read_two"] = read("raw/s1/b.csv")
                res["read_then_saved"] = save(fill_z="none")
                res["read_then_saved_report"] = _role_report(review.with_name("report_reviewer.md"), short=True)
                res["read_after"] = read("raw/s1/b.csv", fill_z="all")
                res["read_after_saved"] = save()
                res["read_after_saved_report"] = _role_report(review.with_name("report_reviewer.md"), short=True)
    finally:
        state.configure(**was)
        plain()
    out_json(res, cid)


def produced_report(cid: str) -> None:
    """What a producer's saves leave in the folder for records."""
    import re
    from cso_toolkit.dw_project import _current_user
    w = _fresh(cid).resolve()
    roots = [w / "sandbox", w / "teams" / "wrk", w / "z" / "wrk"]
    for p in (*roots, w / "z2"):
        p.mkdir(parents=True)
    (w / "z2" / "wrk").write_bytes(b"a file")
    plain()
    keys = ("teamsWrkData", "teamsWrkDataCanonical", "teamsFolderCanonical", "dwZDrive", "dw_z_available", "dw_mode",
            "dw_records_dir")
    was = {k: getattr(state, k) for k in keys}

    def save(rel: str, add: int = 0, isid=("id",), **kw) -> None:
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            m.dw_save(pd.DataFrame({"id": ["a", "b"], "v": [1 + add, 2]}), str(roots[0] / rel), isid=list(isid),
                      overwrite=True, force=True, **kw)

    def lines(rel: str) -> list:
        raw = (w / "records" / rel).read_bytes()
        assert b"\r" not in raw
        out = []
        for x in raw.decode("utf-8").splitlines():
            x = re.sub(r'"[0-9a-f]{64}"', '"<sha>"', x.replace(_current_user(), "<user>"))
            x = re.sub(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z", "<time>", x)
            out.append(re.sub(r"Python [0-9.]+, cso-toolkit [0-9.]+", "<with>", x))
        return out

    try:
        z = {"dwZDrive": str(w / "z"), "dw_z_available": True}
        state.configure(teamsWrkData=str(roots[0]), teamsWrkDataCanonical=str(roots[1]), teamsFolderCanonical=str(w / "teams"),
                        dw_mode="producer", dw_records_dir=str(w / "records"), **z)
        save("s1/gone.csv")
        save("s1/a.csv")
        save("s1/a.csv", 1, vintage="2026", metadata={"inputs": [{"file": "x.csv", "sha256": "a" * 64},
                                                                 {"file": "y z.csv", "sha256": "b" * 64}]})
        for r in roots:
            for x in ("", ".provenance.json"):
                Path(f"{r / 's1' / 'gone.csv'}{x}").unlink()
        save("s1/c.csv")
        save("s1/c.csv")
        state.configure(dw_z_available=False)
        save("s1/sub/b.csv", isid=("id", "v"))
        state.configure(dwZDrive=str(w / "z2"), dw_z_available=True)
        save("s1/d.csv")
        state.configure(**z)
        save("s1/e.csv", provenance=False)
        state.configure(dwZDrive=None, dw_z_available=None)
        save("s2/a.csv")
        res = {"entries": lines("s1/produced.yml"), "report": lines("s1/report_producer.md"),
               "no_z": lines("s2/report_producer.md")}
    finally:
        state.configure(**was)
        plain()
    out_json(res, cid)


def save_places(cid: str) -> None:
    """A producer's save reaches the deposit and Z:, nobody else's does."""
    w = _fresh(cid).resolve()
    roots = [w / "sandbox", w / "teams" / "wrk", w / "z" / "wrk"]
    for p in roots:
        (p / "ed").mkdir(parents=True)
    (w / "scratch").mkdir()

    def at(i: int, name: str) -> Path:
        return roots[i] / "ed" / f"{name}.csv"

    def step(path: Path, value: int, **kw) -> str:
        m.dw_warnings(clear=True)
        try:
            m.dw_save(pd.DataFrame({"id": ["a"], "v": [value]}), str(path), **kw)
        except Exception:  # noqa: BLE001
            return " ".join(sorted(set(m.dw_warnings(clear=True)["code"]))) or "refused"
        return " ".join(sorted(set(m.dw_warnings(clear=True)["code"])))

    def values(name: str) -> str:
        fs = [at(i, name) for i in range(3)]
        return " ".join(f.read_text(encoding="utf-8").split("a,")[1].strip() for f in fs if f.exists())

    def same(name: str) -> bool:
        return all(len({Path(f"{at(i, name)}{x}").read_bytes() for i in range(3)}) == 1 for x in ("", ".provenance.json"))

    def drop(name: str, places) -> None:
        for i in places:
            for x in ("", ".provenance.json"):
                Path(f"{at(i, name)}{x}").unlink(missing_ok=True)

    plain()
    keys = ("teamsWrkData", "teamsWrkDataCanonical", "teamsFolderCanonical", "dwZDrive", "dw_z_available", "dw_mode")
    was = {k: getattr(state, k) for k in keys}
    state.configure(teamsWrkData=str(roots[0]), teamsWrkDataCanonical=str(roots[1]), teamsFolderCanonical=str(w / "teams"),
                    dwZDrive=str(w / "z"), dw_z_available=True, dw_mode="producer")
    try:
        k = at(0, "k")
        step(k, 1)
        res = {"first_files": sum(p.is_file() for p in w.rglob("*")), "first_same": same("k"), "second": step(k, 2)}
        drop("k", (0,))
        z = [Path(f"{at(2, 'k')}{x}").read_bytes() for x in ("", ".provenance.json")]
        drop("k", (2,))
        res["deposit_only"] = step(k, 2)
        drop("k", (1,))
        for x, b in zip(("", ".provenance.json"), z):
            Path(f"{at(2, 'k')}{x}").write_bytes(b)
        res["z_only"] = step(k, 2)
        res["overwrite_no_force"] = step(k, 2, overwrite=True)
        res["left"] = values("k")
        res["forced"] = step(k, 2, overwrite=True, force=True)
        res["forced_values"] = values("k")
        res["forced_same"] = same("k")
        (w / "z2").mkdir()
        (w / "z2" / "wrk").write_bytes(b"a file")
        state.configure(dwZDrive=str(w / "z2"))
        res["z_fails"] = step(at(0, "f"), 1)
        res["z_fails_deposited"] = at(1, "f").exists() and Path(f"{at(1, 'f')}.provenance.json").exists()
        state.configure(dwZDrive=str(w / "z"))
        res["scratch"] = step(w / "scratch" / "s.csv", 1)
        res["scratch_wrote"] = len(list((w / "scratch").iterdir()))
        step(at(1, "dep"), 5)
        res["allow"] = values("dep")
        res["straight_on_z"] = step(at(2, "sz"), 6)
        res["straight_on_z_wrote"] = values("sz")
        res["straight_on_z_allowed"] = step(at(2, "sz"), 6, allow_canonical_write=True)
        res["straight_on_z_values"] = values("sz")
        state.configure(dw_z_available=False)
        res["z_away"] = step(at(0, "away"), 1)
        res["z_away_values"] = values("away")
        res["z_away_in_deposit"] = step(at(1, "away2"), 1)
        state.configure(dw_z_available=None)
        res["z_not_set"] = step(at(0, "unset"), 1)
        state.configure(dw_z_available=True, dwZDrive=str(w))
        res["deposit_on_z"] = step(at(1, "dz"), 1)
        state.configure(dwZDrive=str(w / "z"), dw_mode="reviewer")
        step(k, 3)
        res["reviewer"] = values("k")
        res["reviewer_allow"] = step(at(1, "ra"), 7, allow_canonical_write=True)
        shutil.copy(at(1, "ra"), at(0, "ra"))
        shutil.copy(f"{at(1, 'ra')}.provenance.json", f"{at(0, 'ra')}.provenance.json")
        res["reviewer_allow_values"] = values("ra")
        res["reviewer_allow_same"] = same("ra")
        drop("ra", (0, 1))
        res["reviewer_allow_z_only"] = step(at(1, "ra"), 8, allow_canonical_write=True)
        state.configure(dw_mode=None)
        step(at(1, "na"), 9, allow_canonical_write=True)
        res["no_mode_allow"] = values("na")
        step(at(0, "n"), 4)
        res["no_mode"] = values("n")
    finally:
        state.configure(**was)
        plain()
    out_json(res, cid)


def fetch_places(cid: str) -> None:
    """A producer's fetch reaches the deposit and Z:, a reviewer's does not."""
    w = _fresh(cid).resolve()
    roots = [w / "sandbox", w / "teams" / "raw", w / "z" / "raw"]
    for p in roots:
        p.mkdir(parents=True)
    src = w / "src.csv"
    url = str(src).replace("\\", "/")

    def at(i: int, key: str) -> Path:
        return roots[i] / "_apis" / "csv" / f"{key}.csv"

    def step(key: str, value: int, **kw) -> str:
        src.write_bytes(f"id,v\na,{value}\n".encode())
        m.dw_warnings(clear=True)
        try:
            x = m.dw_api_fetch("csv", key, url=url, **kw)
        except Exception:  # noqa: BLE001
            return "refused"
        step.value = int(x["v"].iloc[0])
        return " ".join(sorted(set(m.dw_warnings(clear=True)["code"])))

    def value(f: Path) -> int:
        return int(f.read_text(encoding="utf-8").split("a,")[1])

    def same(key: str) -> bool:
        return all(len({Path(f"{at(i, key)}{x}").read_bytes() for i in range(3)}) == 1 for x in ("", ".provenance.json"))

    def kept(key: str) -> str:
        return " ".join(str(len(list((roots[i] / "_apis" / "csv" / "_superseded").glob(f"{key}__*")))) for i in range(3))

    def files() -> list:
        return sorted(str(p) for p in w.rglob("*") if p.is_file())

    plain()
    keys = ("teamsRawData", "teamsRawDataCanonical", "teamsFolderCanonical", "dwZDrive", "dw_z_available", "dw_mode",
            "dw_apis_allowed")
    was = {k: getattr(state, k) for k in keys}
    state.configure(teamsRawData=str(roots[0]), teamsRawDataCanonical=str(roots[1]), teamsFolderCanonical=str(w / "teams"),
                    dwZDrive=str(w / "z"), dw_z_available=True, dw_mode="producer", dw_apis_allowed=True)
    try:
        res = {"first": step("k", 1)}
        res["first_files"] = len(files()) - 1
        res["first_same"] = same("k")
        res["again"] = step("k", 9, overwrite=True)
        res["again_values"] = " ".join(str(value(at(i, "k"))) for i in range(3))
        res["again_same"] = same("k")
        res["kept"] = kept("k")
        at(2, "only").write_bytes(b"id,v\na,5\n")
        res["z_only"] = step("only", 6)
        res["z_only_left"] = f"{value(at(2, 'only'))} {sum(at(i, 'only').exists() for i in range(2))}"
        res["z_only_overwrite"] = step("only", 6, overwrite=True)
        res["z_only_kept"] = kept("only")
        (w / "z2" / "raw").mkdir(parents=True)
        (w / "z2" / "raw" / "_apis").write_bytes(b"a file")
        state.configure(dwZDrive=str(w / "z2"))
        res["z_fails"] = step("f", 3)
        res["z_fails_deposited"] = at(1, "f").exists() and Path(f"{at(1, 'f')}.provenance.json").exists()
        state.configure(dwZDrive=str(w / "z"), dw_mode="reviewer", dw_apis_allowed=False)
        before = files()
        step("k", 9)
        res["reviewer_reads"] = step.value
        res["reviewer_fetches"] = step("new", 1)
        res["reviewer_overwrites"] = step("k", 1, overwrite=True)
        res["reviewer_wrote"] = len(files()) - len(before)
    finally:
        state.configure(**was)
        plain()
    out_json(res, cid)


def fetch_kept(cid: str) -> None:
    """An overwrite keeps the copy it replaces (#601): see the case's notes."""
    d = _fresh(cid)
    src = d / "src.csv"
    src.write_bytes(b"id,v\na,9\n")
    url = str(src).replace("\\", "/")
    body, at = b"id,v\na,1\n", "2026-12-01T05:31:00Z"
    sha = hashlib.sha256(body).hexdigest()
    f = d / "_apis" / "csv" / "k.csv"
    f.parent.mkdir(parents=True)
    f.write_bytes(body)
    rec = Path(f"{f}.provenance.json")
    rec.write_text(json.dumps({"sha256": sha, "user": "ana",
                               "metadata": {"fetched_at": at, "request": {"url": url}}}), encoding="utf-8")
    kept = f.parent / "_superseded"

    def step(**kw):
        m.dw_warnings(clear=True)
        try:
            x = m.dw_api_fetch("csv", "k", **kw)
        except Exception:  # noqa: BLE001
            return "refused", "refused"
        got = list(m.dw_warnings(clear=True)["code"])
        return int(x["v"].iloc[0]), got[-1] if got else "silent"

    plain()
    try:
        state.configure(teamsRawData=str(d), teamsRawDataCanonical=str(d), dw_mode="producer", dw_apis_allowed=True)
        value, code = step(url=url, overwrite=True)
        names = sorted(p.name for p in kept.iterdir())
        prev = json.loads(rec.read_text(encoding="utf-8"))["metadata"]["previous_fetch"]
        res = {"code": code, "kept": names, "same_bytes": (kept / names[0]).read_bytes() == body,
               "previous_names_it": prev == {"sha256": sha, "user": "ana", "fetched_at": at,
                                             "kept_as": f"_superseded/{names[0]}"},
               "current": value, "earlier": step(fetched_at=at)[0], "earlier_by_day": step(fetched_at="2026-12-01")[0],
               "wrong_time": step(fetched_at="2025-01-01")[0], "not_a_time": step(fetched_at="yesterday")[0],
               "with_overwrite": step(fetched_at=at, overwrite=True)[0]}
        time.sleep(1.1)                    # the next fetch has a time of its own
        res["same_answer_code"] = step(url=url, overwrite=True)[1]
        names = [p.name for p in kept.iterdir()]
        hist = m.dw_api_inventory(history=True)
        res.update(data_files=sum(n.endswith(".csv") for n in names), records=sum(n.endswith(".json") for n in names),
                   listed=len(m.dw_api_inventory()), history=len(hist),
                   history_current=[bool(v) for v in hist["current"]],
                   history_first_at=hist["fetched_at"].iloc[0], history_first_by=hist["fetched_by"].iloc[0])
        out_json(res, cid)
    finally:
        state.configure(teamsRawData=None, teamsRawDataCanonical=None)
        plain()


def fetch_own_source(cid: str) -> None:
    """A source of the caller's own (#608): see the case's notes."""
    d = _fresh(cid)
    n = [0]

    def f() -> pd.DataFrame:
        n[0] += 1
        return pd.DataFrame({"iso": ["AAA", "BBB"], "v": [1, 2.5]})

    def step(key: str = "k", api: str = "my_source", fetch=f, **kw) -> str:
        m.dw_warnings(clear=True)
        try:
            x = m.dw_api_fetch(api, key, fetch=fetch, **kw)
            ok = x["iso"].tolist() == ["AAA", "BBB"] and x["v"].tolist() == [1, 2.5]
        except Exception:  # noqa: BLE001
            ok = False
        got = list(m.dw_warnings(clear=True)["code"])
        return got[-1] if got else "silent" if ok else "refused"

    ask = {"year": 2025, "token": "abc", "geo": ["A", "B"]}
    plain()
    try:
        state.configure(teamsRawData=str(d), teamsRawDataCanonical=str(d), dw_mode="producer", dw_apis_allowed=True)
        folder = d / "_apis" / "my_source"
        meta = lambda k: json.loads((folder / f"{k}.csv.provenance.json").read_text(encoding="utf-8"))["metadata"]  # noqa: E731
        res = {"defaults": step("plain"), "defaults_again": step("plain"), "defaults_request": meta("plain")["request"],
               "first": step(request=ask), "again": step(request=ask), "calls_1": n[0]}
        rec = meta("k")
        res.update(request=rec["request"], token=rec["fetch_args"]["token"], request_sha256=rec["request_sha256"],
                   bytes=(folder / "k.csv").read_text(encoding="utf-8"),
                   other_year=step(request={"year": 2024, "geo": ["A", "B"]}), no_list=step(request={"year": 2025}),
                   no_list_ignored=step(request={"year": 2025}, ignore_args="geo"), no_request=step(),
                   request_only=step(fetch=None, request=ask), overwrite=step(request=ask, overwrite=True), calls_2=n[0],
                   builtin=step(api="uis"), bad_name=step(api="a.b"), other_argument=step("n", url="x"),
                   no_table=step("n", fetch=lambda: None), nothing_frozen=not (folder / "n.csv").exists())
        state.configure(dw_mode="reviewer", dw_apis_allowed=False)
        res.update(reviewer=step(request=ask), reviewer_no_copy=step("n"), calls_3=n[0])
        out_json(res, cid)
    finally:
        state.configure(teamsRawData=None, teamsRawDataCanonical=None)
        plain()


def _days_ago(days: int) -> str:
    return (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=days, minutes=5)).strftime("%Y-%m-%dT%H:%M:%SZ")


def _aged(raw: Path) -> dict:
    """Four copies of the source csv: old (400 days), new (100), near (40), bare (no time)."""
    f = raw / "_apis" / "csv"
    f.mkdir(parents=True)
    out = {}
    for i, (k, days) in enumerate((("old", 400), ("new", 100), ("near", 40), ("bare", None)), start=1):
        body = f"id,v\na,{i}\n".encode()
        (f / f"{k}.csv").write_bytes(body)
        out[k] = {"sha": hashlib.sha256(body).hexdigest(), "at": _days_ago(days) if days else None}
        rec = {"sha256": out[k]["sha"], "user": "ana", "metadata": {"fetched_at": out[k]["at"]} if days else {}}
        (f / f"{k}.csv.provenance.json").write_text(json.dumps(rec), encoding="utf-8")
    return out


def fetch_age(cid: str) -> None:
    """How old a frozen fetch is (#603): see the case's notes."""
    d = _fresh(cid)
    made = _aged(d)
    was = os.environ.pop("CSO_RUN_DIR", None)

    def step(key: str, mode: str = "producer", age=None, spread=None, **kw) -> str:
        state.configure(dw_mode=mode, dw_apis_allowed=mode == "producer", dw_fetch_max_age=age, dw_fetch_max_spread=spread)
        m.dw_warnings(clear=True)
        try:
            m.dw_api_fetch("csv", key, **kw)
        except Exception:  # noqa: BLE001
            return "refused"
        w = m.dw_warnings(clear=True)
        return " ".join(f"{c} {v}" for c, v in zip(w["code"], w["level"])) or "silent"

    def run(name: str) -> Path:
        (d / name).mkdir()
        os.environ["CSO_RUN_DIR"] = str(d / name)
        return d / name / "fetches.jsonl"

    plain()
    try:
        state.configure(teamsRawData=str(d), teamsRawDataCanonical=str(d))
        inv = m.dw_api_inventory()
        lim = {"csv": 365}
        res = {"keys": inv["fetch_key"].tolist(), "ages": [None if pd.isna(x) else int(x) for x in inv["age_days"]],
               "defaults": step("old"), "limit": step("old", age=lim), "limit_reviewer": step("old", "reviewer", age=lim),
               "limit_new": step("new", age=lim), "one_number": step("old", age=365), "other_source": step("old", age={"uis": 1}),
               "chosen": step("old", age=lim, fetched_at=made["old"]["at"]), "no_time": step("bare", age=1),
               "bad_age": step("old", age={"csv": "x"}), "bad_spread": step("old", spread="x")}
        f = run("run1")
        res["run"] = [step(k) for k in ("new", "near", "old", "old")]
        lines = [json.loads(x) for x in f.read_text(encoding="utf-8").splitlines()]
        res.update(run_listed=[f"{x['api']}/{x['fetch_key']} {x['age_days']} {x['fetched_by']}" for x in lines],
                   run_fields=list(lines[0]))
        run("run2")
        res["run_spread"] = [step(k, spread=400) for k in ("new", "old")]
        run("run3")
        res["run_reviewer"] = [step(k, "reviewer") for k in ("new", "old")]
        out_json(res, cid)
    finally:
        os.environ.pop("CSO_RUN_DIR", None)
        if was is not None:
            os.environ["CSO_RUN_DIR"] = was
        state.configure(teamsRawData=None, teamsRawDataCanonical=None, dw_fetch_max_age=None, dw_fetch_max_spread=None)
        plain()


def run_files_read(cid: str) -> None:
    """The files a run reads and fetches: see the case's notes."""
    d = _fresh(cid).resolve()
    site = (fix_dir / "download").as_uri()
    raw, wrk = d / "teams" / "raw", d / "teams" / "wrk"

    def put(f: Path, body: str, rec=None) -> str:
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_bytes(body.encode())
        sha = hashlib.sha256(body.encode()).hexdigest()
        if rec is not None:
            Path(f"{f}.provenance.json").write_text(json.dumps({"sha256": sha, **rec}), encoding="utf-8")
        return str(f).replace("\\", "/")

    at = {"written_at": "2026-01-02T03:04:05Z", "user": "ana"}
    a = put(raw / "src" / "a.csv", "id,v\nx,1\n", {**at, "metadata": {"url": "https://example.org/a.csv", "fetched_at": "2026-01-02T03:00:00Z"}})
    b = put(wrk / "ed" / "b.csv", "id,v\nx,2\n")
    changed = put(wrk / "ed" / "e.csv", "id,v\nx,3\n", {**at, "sha256": "0" * 64})
    put(raw / "_apis" / "csv" / "k.csv", "id,v\nx,4\n", {"user": "ana", "metadata": {"api": "csv", "fetch_key": "k", "fetched_at": "2026-01-02T03:00:00Z"}})
    using = put(wrk / "ed" / "m.csv", "id,w\nx,5\n")
    put(raw / "_frozen" / "example.org" / "u.csv", "id,v\nx,6\n",
        {"url": "https://example.org/u.csv", "fetched_at": "2026-01-02T03:00:00Z", "fetched_by": "ana"})
    put(d / "z" / "raw" / "src" / "c.csv", "id,v\nx,7\n")
    out = put(d / "elsewhere" / "o.csv", "id,v\nx,8\n")
    was = {k: os.environ.pop(k, None) for k in ("CSO_RUN_DIR", "CSO_RUN_NODE")}

    def session(mode: str) -> None:
        here = d / ("teams" if mode == "producer" else "sandbox")
        state.configure(dw_mode=mode, dw_apis_allowed=mode == "producer", teamsFolder=str(here), teamsFolderCanonical=str(d / "teams"),
                        teamsRawData=str(here / "raw"), teamsRawDataCanonical=str(raw), teamsWrkData=str(here / "wrk"),
                        teamsWrkDataCanonical=str(wrk), dwZDrive=str(d / "z"), dw_z_available=True,
                        dw_frozen_root=str(raw / "_frozen"), dw_url_allowlist=["^file://", "^https://example"])

    def run(name: str, node=None) -> Path:
        (d / name).mkdir(exist_ok=True)
        os.environ["CSO_RUN_DIR"] = str(d / name)
        os.environ.pop("CSO_RUN_NODE", None)
        if node:
            os.environ["CSO_RUN_NODE"] = node
        return d / name

    def lines(folder: Path, name: str) -> list:
        f = folder / name
        return [json.loads(x) for x in f.read_text(encoding="utf-8").splitlines()] if f.exists() else []

    def row(*x) -> str:
        return "|".join("-" if v is None else str(v) for v in x)

    def inputs(folder: Path) -> list:
        return [row(x["file"].replace(str(d).replace("\\", "/"), "<d>"), x["bytes"], x["sha256"][:8], x["node"],
                    None if x["recorded_sha256"] is None else "same" if x["recorded_sha256"] == x["sha256"] else "other",
                    x["saved_at"], x["saved_by"], x["fetched_at"], x["source"]) for x in lines(folder, "inputs.jsonl")]

    def fetches(folder: Path) -> list:
        return [row(x["api"], x["fetch_key"], x["file"], x["bytes"], x["sha256"][:8], x["status"], x["function"], x["node"],
                    None if x["url"] is None else x["url"].rsplit("/", 1)[1],
                    x["fetched_at"] if x["status"] == "frozen" else x["age_days"],
                    x["fetched_by"] if x["status"] == "frozen" else bool(x["fetched_by"])) for x in lines(folder, "fetches.jsonl")]

    plain()
    try:
        session("producer")
        m.dw_use(a)
        (d / "quiet").mkdir()
        os.environ["CSO_RUN_DIR"] = str(d / "nowhere")
        m.dw_use(a)
        res = {"outside": [(d / "nowhere").exists(), (d / "quiet" / "inputs.jsonl").exists()]}
        f = run("run1", "ed")
        for p in (a, a, b, changed, out):
            m.dw_use(p)
        run("run1", "gn")
        m.dw_use(a)
        put(wrk / "ed" / "b.csv", "id,v\nx,9\n")
        m.dw_use(b)
        m.dw_merge(pd.DataFrame({"id": ["x"]}), using=using, by=["id"], how="1:1")
        m.dw_api_fetch("csv", "k")
        m.dw_api_fetch("csv", "k")
        m.dw_use("https://example.org/u.csv")
        m.dw_download_raw(f"{site}/population.csv.gz", "census/p.csv.gz")
        m.dw_download_raw(f"{site}/population.csv.gz", "census/p.csv.gz")
        m.dw_download_raw(f"{site}/population_corrected.csv.gz", "census/p.csv.gz", overwrite=True)
        res.update(inputs=inputs(f), fetches=fetches(f), input_fields=list(lines(f, "inputs.jsonl")[0]),
                   fetch_fields=list(lines(f, "fetches.jsonl")[0]))
        session("reviewer")
        f = run("run2")
        m.dw_use(str(d / "sandbox" / "raw" / "src" / "a.csv"))
        m.dw_use(str(d / "sandbox" / "raw" / "src" / "c.csv"))
        res["reviewer"] = inputs(f)
        out_json(res, cid)
    finally:
        for k, v in was.items():
            os.environ.pop(k, None)
            if v is not None:
                os.environ[k] = v
        m.dw_warnings(clear=True)
        state.configure(teamsFolder=None, teamsRawData=None, teamsWrkData=None, dwZDrive=None, dw_frozen_root=None, dw_url_allowlist=None)
        plain()


def _rr_session(d: Path):
    """A project's session in a role, for read_records and unzip."""
    def session(mode: str) -> None:
        here = d / ("sandbox" if mode == "reviewer" else "teams")
        state.configure(dw_mode=mode, dw_apis_allowed=mode == "producer", teamsFolder=str(here), teamsFolderCanonical=str(d / "teams"),
                        teamsRawData=str(here / "raw"), teamsRawDataCanonical=str(d / "teams/raw"), teamsWrkData=str(here / "wrk"),
                        teamsWrkDataCanonical=str(d / "teams/wrk"), dwZDrive=str(d / "z"), dw_z_available=True,
                        dw_records_dir=str(d / "records"))
        for p in ("teams/raw/src", "teams/wrk", "z/raw/src", "z/wrk", "sandbox/raw", "sandbox/wrk"):
            (d / p).mkdir(parents=True, exist_ok=True)
    return session


def _rr_codes(call, got=None) -> str:
    """The codes a call gives: ok is none, refused a stop without one."""
    m.dw_warnings(clear=True)
    ok = True
    try:
        r = call()
        if got is not None:
            got.append(r)
    except Exception:  # noqa: BLE001
        ok = False
    said = " ".join(sorted(set(m.dw_warnings(clear=True)["code"])))
    return said or ("ok" if ok else "refused")


def _rr_text(f: Path) -> list:
    """A file's lines, with the user and the times replaced and each SHA-256 cut."""
    import re
    from cso_toolkit.dw_project import _current_user
    if not f.exists():
        return ["no file"]
    raw = f.read_bytes()
    assert b"\r" not in raw
    x = raw.decode("utf-8").replace(_current_user(), "<user>")
    x = re.sub(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z", "<time>", x)
    return re.sub(r'"([0-9a-f]{8})[0-9a-f]{56}"', r'"\1"', x).splitlines()


def _rr_fields(f: Path) -> list:
    import re
    return re.findall(r'^  "([a-z0-9_]+)":', f.read_text(encoding="utf-8"), re.M)


def _rr_files(d: Path, p: str) -> list:
    import re
    return [re.sub(r"__[0-9TZ]+__", "__<time>__", x) for x in sorted(f.relative_to(d / p).as_posix() for f in (d / p).rglob("*") if f.is_file())]


def _rr_row(*x) -> str:
    return "|".join("-" if v is None else ",".join(v) if isinstance(v, list) else str(v) for v in x)


def places_setting(cid: str) -> None:
    """The block places of cso_project.yml, read from settings good and bad."""
    from cso_toolkit.dw_project import _home_of, _read_project
    d = _fresh(cid)
    names = ("raw/nt/a.csv", "raw/nt/small/a.csv", "raw/NTX/a.csv", "wrk/ed/a.csv", "raw/educação/a.csv")
    res = {}
    for block in ("\n" + Path(fx("places_settings.txt")).read_text(encoding="utf-8")).split("\n=== ")[1:]:
        name, body = block.split("\n", 1)
        f = d / "cso_project.yml"
        f.write_bytes((body.rstrip("\n") + "\n").encode("utf-8"))
        try:
            p = _read_project(f).get("places")
            res[name] = "no places" if p is None else "|".join([p["repo_raw"], p["repo_wrk"], *(_home_of(n, p) for n in names)])
        except ValueError:
            res[name] = "stop"
    out_json(res, cid)


def places_base(cid: str) -> None:
    """What this clone last had decides what a read and a save do: see the case's notes."""
    from cso_toolkit.dw_project import _base_decide, _base_file, _base_get, _base_key, _base_set
    d = _fresh(cid)
    res = {}
    for r in csv.DictReader(Path(fx("places_decisions.csv")).open(encoding="utf-8")):
        b, h, t = (None if r[k] == "?" else r[k].replace("-", "") for k in ("base", "local", "deposit"))
        x = _base_decide(b, h, t)
        res[r["case"]] = f"{x['read']}|{x['save']}"
    a, n = "a" * 64, "wrk/ed/educação.csv"
    res["_no_file"] = _base_key(d / "none.csv")
    res["_none"] = _base_get(d, n)
    _base_set(d, n, "b" * 64)
    res["_kept"] = "same" if _base_get(d, n) == "b" * 64 else "another"
    _base_set(d, n, a)
    res["_replaced"] = "same" if _base_get(d, n) == a else "another"
    res["_file"] = _base_file(d, n).read_bytes().decode()
    _base_file(d, n).write_bytes(b"abc\n")
    res["_broken"] = _base_get(d, n)
    res["_csv"] = "sha256" if _base_key(fx("indicators.csv")) == hashlib.sha256(Path(fx("indicators.csv")).read_bytes()).hexdigest() else "other"
    w = {k: _base_key(fx(f"workbook/{k}.xlsx")) for k in ("as_saved", "repackaged", "one_cell")}
    for k, o in (("_excel", "repackaged"), ("_excel_changed", "one_cell")):
        res[k] = "same key" if w["as_saved"] == w[o] else "another key"
    out_json(res, cid)


def places_where(cid: str) -> None:
    """A path in any of the three places is the same file: see the case's notes."""
    from cso_toolkit.dw_project import _where
    d = _fresh(cid).resolve()
    _rr_session(d)("producer")
    for p in ("repo/.git", "repo/sub", "run/final"):
        (d / p).mkdir(parents=True)
    at = str(d).replace("\\", "/")
    state.configure(teamsWrkData=f"{at}/run/final", rootFolder=f"{at}/repo")

    def ask(path: str, original: str = "") -> str:
        try:
            w = _where(f"{at}/{path}", original or None)
        except ValueError:
            return "stop"
        return "as today" if w is None else "|".join([w["name"], w["home"], *((w[k] or "").replace(at, "") for k in ("repo", "teams", "z"))])
    a = "teams/wrk/ed/a.csv"
    res = {"_no_places": ask(a), "_no_places_original": ask(a, "z")}
    (d / "repo/cso_project.yml").write_bytes(b"schema: cso_project/1\nplaces:\n  default: repo\n  repo_raw: 01/raw\n  repo_wrk: 01/wrk\n  raw/nt: teams\n")
    for r in csv.DictReader(Path(fx("places_paths.csv")).open(encoding="utf-8")):
        state.configure(dw_z_available=r["z"] == "1")
        res[r["case"]] = ask(r["path"], r["original"])
    state.configure(dw_z_available=True, rootFolder=f"{at}/repo/sub")
    res["_root_below"] = ask(a)
    here = os.getcwd()
    try:
        os.chdir(d / "repo")
        state.configure(rootFolder=None)
        res["_no_root"] = ask(a)
    finally:
        os.chdir(here)
        plain()
    out_json(res, cid)


_PLACES = b"schema: cso_project/1\nplaces:\n  default: repo\n  repo_raw: 01/raw\n  repo_wrk: 01/wrk\n  raw/nt: teams\n"


def _places_project(cid: str):
    """Two clones, a and b, of a project that sets places, for places_save and
    places_use: save and show add their answers to res."""
    import subprocess
    d = _fresh(cid).resolve()
    _rr_session(d)("producer")
    for k in ("a", "b"):
        (d / k).mkdir()
        subprocess.run(["git", "-C", str(d / k), "init", "-q"], check=True)
        (d / k / "cso_project.yml").write_bytes(_PLACES)
        (d / k / ".gitignore").write_bytes(b"01/**/*.csv\n.dw_base/\n")
    res = {}

    def rec(p: str):
        f = Path(f"{d / p}.provenance.json")
        return f.read_bytes() if f.exists() else None

    def save(key: str, clone: str, v: int, path: str, how: str) -> None:
        state.configure(rootFolder=str(d / clone))
        m.dw_warnings(clear=True)
        yes, ok = how != "plain", "saved"
        try:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                m.dw_save(pd.DataFrame({"id": [1], "v": [v]}), str(d / path), isid=["id"], overwrite=yes, force=yes, takeover=how == "takeover",
                          original=how if how in ("teams", "z", "repo") else None, provenance=how != "norecord")
        except Exception:  # noqa: BLE001 - every stop counts, its code tells which
            ok = "stopped"
        res[key] = " ".join([ok, *sorted(set(m.dw_warnings(clear=True)["code"]))])

    def show(key: str, path: str) -> None:
        f = d / path
        v = f.read_text().splitlines()[1].split(",")[1] if f.is_file() else "no file"
        r = None if rec(path) is None else json.loads(rec(path))
        res[key] = "|".join([v, *(["no record"] if r is None else [r["path"], ", ".join(r["places"][k] for k in ("repo", "teams", "z")), *r.get("takeover", {}).get("overrode", [])])])

    return d, res, rec, save, show


def places_save(cid: str) -> None:
    """A producer's saves in a project that sets places: see the case's notes."""
    import subprocess
    d, res, rec, save, show = _places_project(cid)

    def kept(key: str, path: str) -> None:
        res[key] = "as it was" if was == rec(path) else "changed"
    save("first", "a", 1, "teams/wrk/ed/t.csv", "")
    show("first_repo", "a/01/wrk/ed/t.csv")
    show("first_teams", "teams/wrk/ed/t.csv")
    show("first_z", "z/wrk/ed/t.csv")
    was = rec("a/01/wrk/ed/t.csv")
    save("again", "a", 1, "a/01/wrk/ed/t.csv", "")
    kept("again_record", "a/01/wrk/ed/t.csv")
    save("not_asked", "a", 2, "teams/wrk/ed/t.csv", "plain")
    save("never_read", "b", 2, "teams/wrk/ed/t.csv", "")
    save("never_read_takeover", "b", 2, "teams/wrk/ed/t.csv", "takeover")
    show("never_read_after", "teams/wrk/ed/t.csv")
    save("theirs", "a", 3, "teams/wrk/ed/t.csv", "")
    show("theirs_kept", "teams/wrk/ed/t.csv")
    save("theirs_takeover", "a", 3, "teams/wrk/ed/t.csv", "takeover")
    show("theirs_after", "teams/wrk/ed/t.csv")
    (d / "a/01/wrk/ed/t.csv").write_bytes(b"id,v\n1,9\n")
    save("mine", "a", 4, "teams/wrk/ed/t.csv", "")
    show("mine_after", "teams/wrk/ed/t.csv")
    (d / "b/01/wrk/ed/t.csv").write_bytes(b"id,v\n1,8\n")
    save("both", "b", 5, "teams/wrk/ed/t.csv", "")
    save("both_takeover", "b", 5, "teams/wrk/ed/t.csv", "takeover")
    show("both_after", "teams/wrk/ed/t.csv")
    (d / "teams/wrk/ed/t.csv").unlink()
    save("deleted", "b", 6, "teams/wrk/ed/t.csv", "")
    save("deleted_takeover", "b", 6, "teams/wrk/ed/t.csv", "takeover")
    show("deleted_after", "teams/wrk/ed/t.csv")
    save("teams_home", "a", 1, "teams/raw/nt/big.csv", "")
    show("teams_home_repo", "a/01/raw/nt/big.csv")
    show("teams_home_teams", "teams/raw/nt/big.csv")
    show("teams_home_z", "z/raw/nt/big.csv")
    save("teams_home_b", "b", 2, "teams/raw/nt/big.csv", "")
    save("z_path", "a", 1, "z/wrk/ed/z.csv", "")
    show("z_path_repo", "a/01/wrk/ed/z.csv")
    show("z_path_teams", "teams/wrk/ed/z.csv")
    show("z_path_z", "z/wrk/ed/z.csv")
    save("original_z", "a", 1, "teams/wrk/ed/y.csv", "z")
    show("original_z_z", "z/wrk/ed/y.csv")
    save("original_teams", "a", 1, "teams/wrk/ed/x.csv", "teams")
    show("original_teams_teams", "teams/wrk/ed/x.csv")
    save("original_bad", "a", 1, "teams/wrk/ed/w.csv", "repo")
    save("in_git", "a", 1, "teams/wrk/ed/t.tsv", "")
    show("in_git_teams", "teams/wrk/ed/t.tsv")
    state.configure(dw_z_available=False)
    save("no_z", "a", 1, "teams/wrk/ed/n.csv", "")
    show("no_z_repo", "a/01/wrk/ed/n.csv")
    save("no_z_z_path", "a", 1, "z/wrk/ed/v.csv", "")
    state.configure(dw_z_available=True)
    save("z_back", "a", 1, "teams/wrk/ed/n.csv", "")
    show("z_back_z", "z/wrk/ed/n.csv")
    state.configure(dw_z_available=False)
    was = rec("a/01/wrk/ed/n.csv")
    save("no_z_again", "a", 1, "teams/wrk/ed/n.csv", "")
    kept("no_z_again_record", "a/01/wrk/ed/n.csv")
    state.configure(dw_z_available=True)
    state.configure(teamsWrkDataCanonical=str(d / "gone/wrk"))
    save("no_teams", "a", 1, "a/01/wrk/ed/q.csv", "")
    show("no_teams_repo", "a/01/wrk/ed/q.csv")
    state.configure(teamsWrkDataCanonical=str(d / "teams/wrk"))
    (d / "teams/wrk/ed/tb.csv").mkdir()
    save("teams_fails", "a", 1, "teams/wrk/ed/tb.csv", "")
    show("teams_fails_repo", "a/01/wrk/ed/tb.csv")
    show("teams_fails_teams", "teams/wrk/ed/tb.csv")
    (d / "z/wrk/ed/zb.csv").mkdir()
    save("z_fails", "a", 1, "teams/wrk/ed/zb.csv", "")
    show("z_fails_teams", "teams/wrk/ed/zb.csv")
    save("no_record", "a", 1, "teams/wrk/ed/r.csv", "norecord")
    show("no_record_repo", "a/01/wrk/ed/r.csv")
    files = [f for f in d.rglob("*") if f.is_file()]
    res["_tmp_left"] = sum(f.name.endswith(".tmp") for f in files)
    res["_cr_in_records"] = sum(b"\r" in f.read_bytes() for f in files if f.name.endswith(".provenance.json"))
    lines = subprocess.run(["git", "-C", str(d / "a"), "status", "--short", "-uall"], capture_output=True, text=True, check=True).stdout.splitlines()
    res["_git_lists"] = " ".join(sorted(x[3:] for x in lines))
    res["_in_the_report"] = "t.csv" in (d / "records/ed/produced.yml").read_text(encoding="utf-8")
    m.dw_warnings(clear=True)
    state.configure(rootFolder=None)
    plain()
    out_json(res, cid)


def places_fetch(cid: str) -> None:
    """A producer's fetches, downloads and dw_unzip() in a project that sets
    places, and dw_use_fetch(): see the case's notes."""
    import subprocess
    d, res, rec, save, show = _places_project(cid)
    from cso_toolkit.dw_io import _content_sha256
    from cso_toolkit.dw_project import _sha256_file
    for k in ("a", "b"):
        (d / k / "cso_project.yml").write_bytes(_PLACES + b"  raw/big: teams\n  raw/_apis/big: teams\n")
        (d / k / ".gitignore").write_bytes(b"01/**\n!01/**/\n!01/**/*.provenance.json\n.dw_base/\n")
    calls = [0]

    def ask(key: str, clone: str, call) -> None:
        state.configure(rootFolder=str(d / clone))
        m.dw_warnings(clear=True)
        try:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                v = " ".join(str(x) for x in call())
        except Exception:  # noqa: BLE001 - every stop counts, its code tells which
            v = "stopped"
        res[key] = " ".join([v, *sorted(set(m.dw_warnings(clear=True)["code"]))])

    def fetch(key: str, clone: str, v: int, api: str = "mine", k: str = "a", **kw) -> None:
        def live():
            calls[0] += 1
            return pd.DataFrame({"id": [1], "v": [v]})
        ask(key, clone, lambda: m.dw_api_fetch(api, k, fetch=live, request={"y": 1}, **kw)["v"])

    def use(key: str, clone: str, api: str = "mine", y: int = 1, **kw) -> None:
        ask(key, clone, lambda: m.dw_use_fetch(api, "a", request={"y": y}, **kw)["v"])
    f = "raw/_apis/mine/a.csv"
    use("nothing", "a", script="01_fetch")
    fetch("first", "a", 1)
    show("first_repo", "a/01/raw/_apis/mine/a.csv")
    show("first_teams", f"teams/{f}")
    show("first_z", f"z/{f}")
    use("other_clone", "b")
    show("other_clone_repo", "b/01/raw/_apis/mine/a.csv")
    fetch("not_called", "b", 9)
    use("other_request", "b", y=2)
    fetch("replaced", "a", 2, overwrite=True)
    use("updated", "b")
    fetch(".", "a", 3, overwrite=True)
    calls[0] = 0
    fetch("unread", "b", 4, overwrite=True)
    res["unread_calls"] = calls[0]
    fetch("unread_takeover", "b", 4, overwrite=True, takeover=True)
    show("unread_takeover_teams", f"teams/{f}")
    use("back", "a")
    (d / "one.csv").write_bytes(b"id,v\n1,1\n")
    inv = m.dw_api_inventory("mine", history=True)
    res["inventory"] = f"{len(inv)} rows, {sum(p is not None and Path(p).exists() for p in inv['path'])} files"
    one = inv[inv["sha256"] == _sha256_file(str(d / "one.csv"))].iloc[0]
    use("earlier", "a", fetched_at=f"{one['fetched_at']}__{one['sha256'][:8]}")
    for x in ("", ".provenance.json"):
        (d / f"teams/{f}{x}").unlink()
    use("gone_from_the_deposit", "a")
    fetch("gone_not_called", "a", 9)
    fetch("teams_home", "a", 1, api="big")
    show("teams_home_repo", "a/01/raw/_apis/big/a.csv")
    show("teams_home_teams", "teams/raw/_apis/big/a.csv")
    use("teams_home_b", "b", api="big")
    state.configure(dw_z_available=False)
    fetch("no_z", "a", 1, k="n")
    state.configure(dw_z_available=True, teamsRawData=str(d / "gone/raw"), teamsRawDataCanonical=str(d / "gone/raw"))
    calls[0] = 0
    fetch("no_teams", "a", 1, k="m")
    res["no_teams_calls"] = calls[0]
    state.configure(teamsRawData=str(d / "teams/raw"), teamsRawDataCanonical=str(d / "teams/raw"))
    (d / "run").mkdir()
    os.environ["CSO_RUN_DIR"] = str(d / "run")
    try:
        use("in_a_run", "b", api="big")
    finally:
        del os.environ["CSO_RUN_DIR"]
    got = [json.loads(x) for x in (d / "run/fetches.jsonl").read_text(encoding="utf-8").splitlines()]
    res["_in_the_run"] = ", ".join([" ".join([x["function"], x["status"], x["file"]]) for x in got]
                                   + (["and inputs.jsonl"] if (d / "run/inputs.jsonl").exists() else []))

    def where(key: str, path: str) -> None:
        """Which places have a file, and what their records say."""
        at = {"a": "a/01/raw", "b": "b/01/raw", "teams": "teams/raw", "z": "z/raw"}
        recs = [x for x in (rec(f"{p}/{path}") for p in at.values()) if x is not None]
        x = json.loads(recs[-1])
        res[key] = "|".join([" ".join(k for k, p in at.items() if (d / p / path).exists()),
                             f"{len(recs)} records, {len(set(recs))} different", x["path"],
                             ", ".join(x["places"][k] for k in ("repo", "teams", "z"))])

    def book(n: str) -> str:
        return fx(f"workbook/{n}.xlsx")

    def get(key: str, clone: str, rel: str = "src/b.xlsx", **kw) -> None:
        ask(key, clone, lambda: m.dw_download_raw(Path(book("as_saved")).resolve().as_uri(), rel, verbose=False, **kw)["status"])

    def swap(n: str) -> None:
        shutil.copy(book(n), d / "teams/raw/src/b.xlsx")
    state.configure(dw_url_allowlist=["^file://"])
    get("download", "a")
    where("download_places", "src/b.xlsx")
    res["download_content"] = json.loads(rec("teams/raw/src/b.xlsx")).get("content_sha256") == _content_sha256(book("as_saved"))
    swap("repackaged")
    get("download_repackaged", "a")
    get("download_other_clone", "b")
    where("download_other_clone_places", "src/b.xlsx")
    swap("one_cell")
    get("download_differs", "a")
    get("download_replaced", "a", overwrite=True)
    get("download_teams_home", "a", "big/b.xlsx")
    where("download_teams_home_places", "big/b.xlsx")
    get("download_teams_home_b", "b", "big/b.xlsx")

    def unzip(key: str, clone: str) -> None:
        ask(key, clone, lambda: m.dw_unzip("src/t.zip", verbose=False)["status"])
    shutil.copy(fx("download/tables.zip"), d / "teams/raw/src/t.zip")
    unzip("unzip", "a")
    res["unzip_zip_here"] = (d / "a/01/raw/src/t.zip").exists()
    where("unzip_places", "src/t/data/population.csv")
    unzip("unzip_again", "a")
    unzip("unzip_other_clone", "b")
    where("unzip_other_clone_places", "src/t/notes.txt")
    ask("unzip_read", "b", lambda: m.dw_use(str(d / "teams/raw/src/t/data/population.csv")).iloc[:, 1])

    res.pop(".")
    names = [p.relative_to(d).as_posix() for p in d.rglob("*") if p.is_file()]
    kept = [n for n in names if re.search(r"raw/_apis/mine/_superseded/a__[^/]*[.]csv$", n)]
    res["_kept"] = " ".join(str(sum(n.startswith(k) for n in kept)) for k in ("a/", "b/", "teams/", "z/"))
    res["_tmp_left"] = sum(n.endswith((".tmp", ".part")) for n in names)
    res["_cr_in_records"] = sum(b"\r" in (d / n).read_bytes() for n in names if n.endswith(".provenance.json"))
    seen = subprocess.run(["git", "-C", str(d / "a"), "status", "--short", "-uall"], capture_output=True, text=True, check=True).stdout
    res["_git_lists_besides_records"] = " ".join(sorted(x[3:] for x in seen.splitlines() if not x.endswith(".provenance.json")))
    state.configure(dw_url_allowlist=None, rootFolder=None)
    plain()
    out_json(res, cid)


def places_again(cid: str) -> None:
    """A second download, unzip or fetch in a project that sets places: what
    the records say of a file that stays. See the case's notes."""
    d, res, rec, save, show = _places_project(cid)
    from cso_toolkit.dw_project import _sha256_file
    ignore = b"01/**\n!01/**/\n!01/**/*.provenance.json\n.dw_base/\n"
    for k in ("a", "b"):
        (d / k / ".gitignore").write_bytes(ignore)
    state.configure(dw_url_allowlist=["^file://"])

    def ask(key: str, clone: str, call) -> None:
        state.configure(rootFolder=str(d / clone))
        m.dw_warnings(clear=True)
        try:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                v = " ".join(str(x) for x in call())
        except Exception:  # noqa: BLE001 - every stop counts, its code tells which
            v = "stopped"
        res[key] = " ".join([v, *sorted(set(m.dw_warnings(clear=True)["code"]))])

    def get(key: str, clone: str, book: str, rel: str, what: str = "status", **kw) -> None:
        url = Path(fx(f"workbook/{book}.xlsx")).resolve().as_uri()
        ask(key, clone, lambda: m.dw_download_raw(url, rel, verbose=False, **kw)[what])

    def by(rel: str, places=("a/01", "b/01", "teams", "z")) -> None:
        """Say in the records that someone else saved the file."""
        for p in places:
            f = d / p / f"raw/{rel}.provenance.json"
            if f.exists():
                x = json.loads(f.read_text(encoding="utf-8"))
                x["user"] = "first"
                f.write_text(json.dumps(x, indent=2) + "\n", encoding="utf-8", newline="\n")

    def who(key: str, rel: str, book: str) -> None:
        """Who saved the file by Teams' record, and whether the record is of the file."""
        f = d / f"teams/raw/{rel}"
        x = json.loads(rec(f"teams/raw/{rel}"))
        sha = _sha256_file(str(f))
        res[key] = "|".join(["first" if x["user"] == "first" else "another", *(
            "yes" if y else "no" for y in (x["sha256"] == sha, x["metadata"]["bytes"] == f.stat().st_size, sha == _sha256_file(fx(f"workbook/{book}.xlsx"))))])
    get(".", "a", "as_saved", "src/b.xlsx")
    by("src/b.xlsx")
    get("packed_again", "a", "repackaged", "src/b.xlsx")
    who("packed_again_record", "src/b.xlsx", "as_saved")
    get(".", "a", "one_cell", "src/c.xlsx")
    get(".", "b", "one_cell", "src/c.xlsx")
    get(".", "a", "as_saved", "src/c.xlsx", overwrite=True)
    by("src/c.xlsx", ("teams", "z"))
    (d / "b/01/raw/src/c.xlsx").unlink()
    get("behind", "b", "repackaged", "src/c.xlsx")
    who("behind_record", "src/c.xlsx", "as_saved")
    _rr_session(d)("reviewer")
    get("reviewer", "b", "repackaged", "src/b.xlsx", "same_as_deposit")
    _rr_session(d)("producer")

    def unzip(key: str, zip: str) -> None:
        ask(key, "a", lambda: m.dw_unzip(zip, verbose=False)["status"])
    shutil.copy(fx("download/tables.zip"), d / "teams/raw/src/t.zip")
    (d / "a/.gitignore").write_bytes(ignore + b"!01/raw/src/t/notes.txt\n")
    unzip("unzip_in_git", "src/t.zip")
    res["unzip_in_git_saved"] = (d / "teams/raw/src/t").exists()
    (d / "a/.gitignore").write_bytes(ignore)
    unzip("unzip_by_its_place_here", str(d / "a/01/raw/src/t.zip"))

    def fetch(key: str, v: int, **kw) -> None:
        ask(key, "a", lambda: m.dw_api_fetch("mine", "a", fetch=lambda: pd.DataFrame({"id": [1], "v": [v]}), request={"y": 1}, **kw)["v"])
    fetch(".", 1)
    for p in ("a/01", "teams"):
        for x in ("", ".provenance.json"):
            (d / p / f"raw/_apis/mine/a.csv{x}").unlink()
    ask("only_on_z", "a", lambda: m.dw_use_fetch("mine", "a", request={"y": 1})["v"])
    fetch("only_on_z_not_called", 9)
    fetch("only_on_z_overwrite", 2, overwrite=True)
    fetch("only_on_z_replaced", 2, overwrite=True, takeover=True)
    show("only_on_z_teams", "teams/raw/_apis/mine/a.csv")
    res["only_on_z_kept"] = len(list((d / "z/raw/_apis/mine/_superseded").glob("a__*.csv")))
    res.pop(".")
    state.configure(dw_url_allowlist=None, rootFolder=None)
    plain()
    out_json(res, cid)


def _places_ask(d: Path, res: dict):
    """For places_sync, places_commit and places_publish: a project whose data
    Git ignores, and a call's answer with its codes."""
    import subprocess

    def git(clone: str, *args: str) -> str:
        r = subprocess.run(["git", "-C", str(d / clone), *args], check=True, capture_output=True)
        return r.stdout.decode("utf-8").strip().replace("\n", ", ")

    def ask(key: str, clone: str, call) -> None:
        state.configure(rootFolder=str(d / clone))
        m.dw_warnings(clear=True)
        try:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                v = call()
        except Exception:  # noqa: BLE001 - every stop counts, its code tells which
            v = "stopped"
        res[key] = " ".join([v, *sorted(set(m.dw_warnings(clear=True)["code"]))]).strip()

    def start(clone: str) -> None:
        (d / clone / ".gitignore").write_bytes(b"01/**\n!01/**/\n!01/**/*.provenance.json\n.dw_base/\n")
        git(clone, "symbolic-ref", "HEAD", "refs/heads/work")
        for k, v in (("user.name", "test"), ("user.email", "test@example.org"), ("commit.gpgsign", "false"), ("core.autocrlf", "false")):
            git(clone, "config", k, v)
        git(clone, "add", "cso_project.yml", ".gitignore")
        git(clone, "commit", "-q", "-m", "start")

    def put(path: str, v: int) -> None:
        (d / path).parent.mkdir(parents=True, exist_ok=True)
        (d / path).write_bytes(b"id,v\n1,%d\n" % v)
    for k in ("a", "b"):
        start(k)
    return ask, git, put, start


def places_sync(cid: str) -> None:
    """dw_sync_places(): see the case's notes."""
    d, res, rec, save, show = _places_project(cid)
    ask, _, put, _ = _places_ask(d, res)

    def sync(key: str, clone: str, path: str, **kw) -> None:
        def call() -> str:
            x = m.dw_sync_places(str(d / path), verbose=False, **kw)
            return "; ".join(f"{r.file}|{r.status}|{r.record}|{r.made}|{r.bytes}" for r in x.itertuples()) or "none"
        ask(key, clone, call)
    t = "teams/wrk/ed/t.csv"
    state.configure(dw_z_available=False)
    save(".", "a", 1, t, "")
    sync("no_z", "a", "teams/wrk/ed")
    state.configure(dw_z_available=True)
    sync("late_plan", "a", "teams/wrk/ed", dry_run=True)
    show("late_plan_z", "z/wrk/ed/t.csv")
    sync("late", "a", "teams/wrk/ed")
    show("late_z", "z/wrk/ed/t.csv")
    show("late_repo", "a/01/wrk/ed/t.csv")
    sync("late_again", "a", "a/01/wrk/ed")
    put("z/wrk/ed/t.csv", 9)
    sync("differs", "a", "z/wrk/ed")
    sync("differs_folder_by_hand", "a", "teams/wrk/ed", by_hand="teams")
    show("differs_z", "z/wrk/ed/t.csv")
    sync("settled", "a", t, by_hand="teams")
    show("settled_z", "z/wrk/ed/t.csv")
    res["settled_kept"] = len(list((d / "z/wrk/ed/_superseded").glob("t__*.csv")))
    h = "teams/raw/src/h.csv"
    put(h, 1)
    sync("no_record", "a", "teams/raw/src")
    show("no_record_repo", "a/01/raw/src/h.csv")
    sync("by_hand", "a", "teams/raw/src", by_hand="teams")
    show("by_hand_repo", "a/01/raw/src/h.csv")
    x = json.loads(rec("a/01/raw/src/h.csv"))
    res["by_hand_names"] = ", ".join(x)
    res["by_hand_says"] = f"{x['format']}|{x['record_origin']}|{x['dw_mode']}|{x['sha256']}|{', '.join(x['metadata'])}|{x['metadata']['placed_in']}|{x['metadata']['bytes']}"
    res["by_hand_same"] = rec("a/01/raw/src/h.csv") == rec(h) == rec("z/raw/src/h.csv")
    put(h, 2)
    sync("new_version", "a", h, by_hand="teams")
    show("new_version_z", "z/raw/src/h.csv")
    sync("other_clone", "b", "teams/raw/src")
    show("other_clone_repo", "b/01/raw/src/h.csv")
    put("teams/raw/src/k.csv", 1)
    sync("not_there", "a", "teams/raw/src/k.csv", by_hand="repo")
    put("b/01/raw/src/k.csv", 2)
    sync("never_read", "b", "b/01/raw/src/k.csv", by_hand="repo")
    show("never_read_teams", "teams/raw/src/k.csv")
    sync("takeover", "b", "b/01/raw/src/k.csv", by_hand="repo", takeover=True)
    show("takeover_teams", "teams/raw/src/k.csv")
    for f in (t, t + ".provenance.json"):
        (d / f).unlink()
    sync("deleted", "a", "teams/wrk/ed")
    sync("deleted_named", "a", t)
    show("deleted_named_teams", t)
    for p in ("a/01", "teams", "z"):
        put(f"{p}/raw/src/h.csv", 7)
    sync("changed", "a", "teams/raw/src/h.csv")
    sync("changed_by_hand", "a", "teams/raw/src/h.csv", by_hand="teams")
    put("teams/raw/nt/big.csv", 1)
    sync("teams_home", "a", "teams/raw/nt", by_hand="teams")
    show("teams_home_repo", "a/01/raw/nt/big.csv")
    show("teams_home_z", "z/raw/nt/big.csv")
    put("z/wrk/one/z.csv", 1)
    sync("only_on_z", "a", "z/wrk/one")
    put("teams/wrk/old/o.csv", 1)
    from cso_toolkit.dw_project import _sha256_file
    sha = _sha256_file(str(d / "teams/wrk/old/o.csv"))
    (d / "teams/wrk/old/o.csv.provenance.json").write_bytes(
        ('{\r\n  "path": "C:/elsewhere/o.csv",\r\n  "sha256": "%s",\r\n  "note": "caf\u00e9"\r\n}\r\n' % sha).encode("utf-8"))
    sync("old_record", "a", "teams/wrk/old")
    show("old_record_repo", "a/01/wrk/old/o.csv")
    res["old_record_text"] = rec("a/01/wrk/old/o.csv").decode("utf-8").replace(sha, "<sha>").splitlines()
    for f in (".hidden.csv", "~$a.csv", "b.csv.tmp", "_superseded/c.csv", "sub/\u00e9t\u00e9 1.csv", "Real.csv"):
        put(f"teams/raw/some/{f}", 1)
    sync("which_files", "a", "teams/raw/some", dry_run=True)
    (d / "teams/raw/empty").mkdir()
    sync("empty", "a", "teams/raw/empty")
    (d / "teams/raw/book").mkdir()
    b = d / "teams/raw/book/b.xlsx"
    shutil.copy(fx("workbook/as_saved.xlsx"), b)
    sync(".", "a", "teams/raw/book", by_hand="teams")
    shutil.copy(fx("workbook/repackaged.xlsx"), b)
    sync("packed_again", "a", "teams/raw/book")
    shutil.copy(fx("workbook/one_cell.xlsx"), b)
    sync("one_cell", "a", "teams/raw/book")
    sync("teams_home_colleague", "b", "teams/raw/nt")
    res["base_a_b"] = " ".join(str((d / k / ".dw_base/raw/nt/big.csv.sha256").exists()).upper() for k in ("a", "b"))
    put("a/01/raw/nt/c.csv", 1)
    sync("only_here", "a", "teams/raw/nt")
    sync("only_here_named", "a", "teams/raw/nt/c.csv")
    t = "teams/wrk/ed/m.csv"
    save(".", "a", 1, t, "")
    put(t, 5)
    sync("takeover_saved", "a", "a/01/wrk/ed/m.csv", by_hand="repo", takeover=True)
    show("takeover_saved_teams", t)
    (d / (t + ".provenance.json")).write_bytes(b"{}\n")
    sync("empty_record", "a", t)
    show("empty_record_teams", t)
    save(".", "a", 1, "teams/wrk/ed/y.csv", "z")
    state.configure(dw_z_available=False)
    sync("z_home_away", "a", "teams/wrk/ed/y.csv", by_hand="teams")
    state.configure(dw_z_available=True)
    (d / "a/.gitignore").write_bytes(b".dw_base/\n")
    put("teams/raw/git/g.csv", 1)
    sync("in_git", "a", "teams/raw/git")
    show("in_git_repo", "a/01/raw/git/g.csv")
    sync("not_found", "a", "teams/wrk/nowhere")
    sync("elsewhere", "a", "records")
    sync("bad_by_hand", "a", "teams/raw/src", by_hand="home")
    state.configure(dw_mode="reviewer")
    sync("reviewer", "a", "teams/raw/src")
    state.configure(dw_mode="producer", teamsRawDataCanonical=str(d / "gone/raw"))
    sync("no_teams", "a", "a/01/raw/src")
    res.pop(".")
    state.configure(rootFolder=None)
    plain()
    out_json(res, cid)


def places_commit(cid: str) -> None:
    """dw_commit_manifests(): see the case's notes."""
    d, res, rec, save, show = _places_project(cid)
    ask, git, put, start = _places_ask(d, res)

    def commit(key: str, clone: str = "a", *args, **kw) -> None:
        def call() -> str:
            x = m.dw_commit_manifests(*args, verbose=False, **kw)
            done = "nothing" if x["commit"] is None else "committed" if x["commit"] == git(clone, "rev-parse", "HEAD") else "another commit"
            return f"{', '.join(x['files'])}|{', '.join(x['left_out'])}|{x['branch']}|{done}"
        ask(key, clone, call)

    def last(key: str, clone: str = "a") -> None:
        res[key] = [git(clone, "log", "-1", "--format=%s"), git(clone, "-c", "core.quotePath=false", "show", "--format=", "--name-only", "HEAD"),
                    git(clone, "diff", "--cached", "--name-only")]
    commit("nothing_yet")
    save(".", "a", 1, "teams/wrk/ed/t.csv", "")
    put("teams/raw/src/\u00e9t\u00e9 1.csv", 1)
    ask(".", "a", lambda: str(len(m.dw_sync_places(str(d / "teams/raw/src"), by_hand="teams", verbose=False))))
    (d / "a/notes.txt").write_bytes(b"x\n")
    git("a", "add", "notes.txt")
    commit("plan", dry_run=True)
    last("plan_last")
    commit("first")
    last("first_last")
    commit("again")
    save(".", "a", 2, "teams/wrk/ed/t.csv", "")
    git("a", "add", "01/wrk/ed/t.csv.provenance.json")
    commit("own_message", "a", "The second round: \"v = 2\"")
    last("own_message_last")
    save(".", "a", 1, "teams/wrk/ed/u.csv", "")
    save(".", "a", 1, "teams/wrk/ed/w.csv", "")
    f = d / "a/01/wrk/ed/u.csv.provenance.json"
    f.write_bytes(f.read_bytes().replace(b'"teams": "copy"', b'"teams": "failed"'))
    commit("not_finished")
    f.write_bytes(f.read_bytes().replace(b'"teams": "failed"', b'"teams": "copy"'))
    hook = d / "a/.git/hooks/pre-commit"
    hook.parent.mkdir(exist_ok=True)
    hook.write_bytes(b"#!/bin/sh\nexit 1\n")
    hook.chmod(0o755)
    commit("refused")
    last("refused_last")
    save(".", "a", 5, "teams/wrk/ed/t.csv", "")
    commit("refused_changed")
    last("refused_changed_last")
    hook.unlink()
    (d / "a/.git/MERGE_HEAD").write_text(git("a", "rev-parse", "HEAD") + "\n", encoding="utf-8", newline="")
    commit("merging")
    last("merging_last")
    (d / "a/.git/MERGE_HEAD").unlink()
    f = d / "a/01/wrk/ed/r.csv.provenance.json"
    f.write_bytes(b'{"record_origin": "read"}\n')
    git("a", "rm", "-q", "--cached", "01/wrk/ed/w.csv.provenance.json")
    commit("read_and_taken_out", dry_run=True)
    git("a", "reset", "-q", "--", "01/wrk/ed/w.csv.provenance.json")
    f.unlink()
    git("a", "checkout", "-q", "--", "01/wrk/ed/t.csv.provenance.json")
    git("a", "checkout", "-q", "--detach")
    commit("no_branch")
    git("a", "checkout", "-q", "work")
    with open(d / "a/.gitignore", "ab") as g:
        g.write(b"01/wrk/**/*.provenance.json\n")
    commit("kept_out")
    (d / "s/p").mkdir(parents=True)
    git("s", "init", "-q")
    (d / "s/p/cso_project.yml").write_bytes(_PLACES)
    start_at = d / "s/.gitignore"
    git("s", "symbolic-ref", "HEAD", "refs/heads/work")
    for k, v in (("user.name", "test"), ("user.email", "test@example.org"), ("commit.gpgsign", "false"), ("core.autocrlf", "false")):
        git("s", "config", k, v)
    start_at.write_bytes(b"p/01/**\n!p/01/**/\n!p/01/**/*.provenance.json\n.dw_base/\n")
    git("s", "add", ".gitignore")
    git("s", "commit", "-q", "-m", "start")
    save(".", "s/p", 1, "teams/wrk/sub/s.csv", "")
    commit("subfolder", "s/p")
    last("subfolder_last", "s")
    state.configure(dw_mode="reviewer")
    commit("reviewer")
    state.configure(dw_mode="producer")
    (d / "a/cso_project.yml").write_bytes(b"schema: cso_project/1\n")
    commit("no_places")
    res.pop(".")
    state.configure(rootFolder=None)
    plain()
    out_json(res, cid)


def places_publish(cid: str) -> None:
    """A reviewer's and a publisher's look at the manifests: see the case's notes."""
    d, res, rec, save, show = _places_project(cid)
    ask, git, put, _ = _places_ask(d, res)
    t = "teams/wrk/ed/t.csv"
    session = _rr_session(d)

    def publish(key: str, clone: str, mode: str = "publisher") -> None:
        session(mode)
        ask(key, clone, lambda: m.dw_publish(path=str(d / t), indicator="ED_X", vintage="2026-12", sector="ed", verbose=False)["decision"].join(["decision: ", ""]))
        f = d / "records/ed/publish/t.csv.json"
        if mode == "publisher" and f.exists():
            x = json.loads(f.read_text(encoding="utf-8")).get("manifest")
            head = git(clone, "rev-parse", "HEAD")
            res[f"{key}_record"] = "none" if x is None else f"{x['status']}|{x['branch']}|{'this commit' if x['commit'] == head else x['commit']}"
            r = (d / "records/ed/report_publisher.md").read_text(encoding="utf-8").split("\n")
            at = r.index("## Manifests in Git") if "## Manifests in Git" in r else None
            res[f"{key}_report"] = "none" if at is None else r[at + 2].replace(head[:8], "<commit>")
        session("producer")
    save(".", "a", 1, t, "")
    publish("not_committed_producer", "a", "producer")
    publish("not_committed", "a")
    ask(".", "a", lambda: str(len(m.dw_commit_manifests(verbose=False)["files"])))
    publish("committed_producer", "a", "producer")
    publish("committed", "a")
    publish("other_branch", "b")
    save(".", "b", 2, t, "takeover")
    publish("newer_deposit", "a")

    def read(key: str, clone: str, mode: str) -> None:
        session(mode)
        ask(key, clone, lambda: str(m.dw_use(str(d / t))["v"][0]))
        session("producer")
    read("read_reviewer", "a", "reviewer")
    read("read_publisher", "a", "publisher")
    read("read_producer", "a", "producer")
    read("read_reviewer_b", "b", "reviewer")

    def review(key: str, clone: str) -> None:
        def call() -> str:
            m.dw_save(pd.DataFrame({"id": [1], "v": [2]}), str(d / "sandbox/wrk/ed/t.csv"), isid=["id"], overwrite=True, force=True)
            return "saved"
        session("reviewer")
        ask(key, clone, call)
        session("producer")
    f = d / "a/01/wrk/ed/t.csv.provenance.json"
    f.write_text(json.dumps({**json.loads(f.read_text(encoding="utf-8")), "user": "another"}), encoding="utf-8")
    review("review", "a")
    review("review_b", "b")
    with open(d / "b/.gitignore", "ab") as g:
        g.write(b"01/wrk/**/*.provenance.json\n")
    publish("kept_out", "b")
    save(".", "a", 3, t, "takeover")
    publish("kept_out_old", "b")
    read("kept_out_read", "b", "reviewer")
    (d / "b/.git").rename(d / "b/.git_away")
    (d / "b/.git").write_bytes(b"gitdir: nowhere\n")
    session("publisher")
    ask("no_git", "b", lambda: "decision: " + m.dw_publish(path=str(d / t), indicator="ED_X", vintage="2026-12", sector="ed", verbose=False)["decision"])
    session("producer")
    (d / "b/.git").unlink()
    (d / "b/.git_away").rename(d / "b/.git")
    (d / "b/cso_project.yml").write_bytes(b"schema: cso_project/1\n")
    publish("no_places", "b")
    res.pop(".")
    state.configure(rootFolder=None)
    plain()
    out_json(res, cid)


def places_use(cid: str) -> None:
    """A producer's reads in a project that sets places: see the case's notes."""
    d, res, _, save, show = _places_project(cid)

    def use(key: str, clone: str, path: str, fallback: bool = True) -> None:
        state.configure(rootFolder=str(d / clone))
        m.dw_warnings(clear=True)
        try:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                v = str(m.dw_use(str(d / path), fallback_canonical=fallback)["v"][0])
        except Exception:  # noqa: BLE001 - every stop counts, its code tells which
            v = "stopped"
        res[key] = " ".join([v, *sorted(set(m.dw_warnings(clear=True)["code"]))])
    save(".", "a", 1, "teams/wrk/ed/t.csv", "")
    use("first", "b", "teams/wrk/ed/t.csv")
    show("first_repo", "b/01/wrk/ed/t.csv")
    use("again", "b", "b/01/wrk/ed/t.csv")
    save(".", "a", 2, "teams/wrk/ed/t.csv", "")
    use("updated", "b", "teams/wrk/ed/t.csv")
    (d / "b/01/wrk/ed/t.csv").write_bytes(b"id,v\n1,9\n")
    use("changed_here", "b", "teams/wrk/ed/t.csv")
    use("as_given", "b", "teams/wrk/ed/t.csv", False)
    save(".", "a", 3, "teams/wrk/ed/t.csv", "")
    use("both_changed", "b", "teams/wrk/ed/t.csv")
    (d / "b/01/wrk/ed/t.csv").unlink()
    use("deleted_here", "b", "teams/wrk/ed/t.csv")
    save("saved_after_the_read", "b", 4, "teams/wrk/ed/t.csv", "")
    use("back", "a", "a/01/wrk/ed/t.csv")
    (d / "b/01/wrk/ed/u.csv").write_bytes(b"id,v\n1,5\n")
    save(".", "a", 6, "teams/wrk/ed/u.csv", "")
    use("never_read", "b", "teams/wrk/ed/u.csv")
    (d / "b/01/wrk/ed/s.csv").write_bytes(b"id,v\n1,7\n")
    save(".", "a", 7, "teams/wrk/ed/s.csv", "")
    use("same_by_hand", "b", "teams/wrk/ed/s.csv")
    (d / "teams/wrk/ed/s.csv").unlink()
    use("gone_from_the_deposit", "b", "teams/wrk/ed/s.csv")
    (d / "b/01/wrk/ed/q.csv").write_bytes(b"id,v\n1,8\n")
    use("only_here", "b", "b/01/wrk/ed/q.csv")
    use("nowhere", "b", "teams/wrk/ed/none.csv")
    state.configure(teamsWrkDataCanonical=str(d / "gone/wrk"))
    use("no_teams", "b", "b/01/wrk/ed/t.csv")
    use("no_teams_no_file", "b", "b/01/wrk/ed/none.csv")
    state.configure(teamsWrkDataCanonical=str(d / "teams/wrk"))
    save(".", "a", 1, "teams/raw/nt/big.csv", "")
    use("teams_home", "b", "b/01/raw/nt/big.csv")
    show("teams_home_repo", "b/01/raw/nt/big.csv")
    save("teams_home_save", "b", 2, "teams/raw/nt/big.csv", "")
    save(".", "a", 1, "teams/wrk/ed/y.csv", "z")
    (d / "z/wrk/ed/y.csv").write_bytes(b"id,v\n1,7\n")
    use("home_in_the_record", "a", "teams/wrk/ed/y.csv")
    state.configure(dw_z_available=False)
    use("home_not_connected", "a", "teams/wrk/ed/y.csv")
    state.configure(dw_z_available=True)
    (d / "teams/wrk/ed/g.tsv").write_bytes(b"id,v\n1,1\n")
    (d / "z/wrk/ed/g.tsv").write_bytes(b"id,v\n1,1\n")
    use("in_git", "b", "teams/wrk/ed/g.tsv")
    (d / "teams/wrk/ed/h.csv").write_bytes(b"id,v\n1,3\n")
    (d / "z/wrk/ed/h.csv").write_bytes(b"id,v\n1,3\n")
    use("by_hand", "b", "teams/wrk/ed/h.csv")
    made = [json.loads(Path(f"{d / f}.provenance.json").read_text(encoding="utf-8")) for f in ("b/01/wrk/ed/h.csv", "teams/wrk/ed/h.csv", "z/wrk/ed/h.csv")]
    res["by_hand_records"] = ", ".join(f"{x['path']} {x['record_origin']}" for x in made)
    (d / "z/wrk/ed/h.csv").write_bytes(b"id,v\n1,33\n")
    use("z_differs", "b", "teams/wrk/ed/h.csv")
    for k in ("a", "b"):
        (d / k / "cso_project.yml").write_bytes(_PLACES.replace(b"\n", b"\ncollaboration: multi-producer\n", 1))
    save(".", "a", 1, "teams/wrk/ed/m.csv", "")
    use("multi_read", "b", "teams/wrk/ed/m.csv")
    save("multi_save", "b", 2, "teams/wrk/ed/m.csv", "")
    (d / "run").mkdir()
    os.environ["CSO_RUN_DIR"] = str(d / "run")
    use("in_a_run", "b", "teams/wrk/ed/t.csv")
    del os.environ["CSO_RUN_DIR"]
    del res["."]
    for k in ("a", "b"):
        res[f"_kept_{k}"] = " ".join(sorted(f.read_text().splitlines()[1].split(",")[1] for f in (d / k / "01").rglob("*__*.csv")))
    res["_in_the_run"] = " ".join(json.loads(x)["file"] for x in (d / "run/inputs.jsonl").read_text(encoding="utf-8").splitlines())
    res["_in_reads"] = "wrk/ed/t.csv" in (d / "records/ed/reads.yml").read_text(encoding="utf-8")
    res["_tmp_left"] = sum(1 for _ in d.rglob("*.tmp"))
    m.dw_warnings(clear=True)
    state.configure(rootFolder=None)
    plain()
    out_json(res, cid)


def same_content(cid: str) -> None:
    """Files that differ in their bytes and say the same (issue 679): see the case's notes."""
    from cso_toolkit.dw_io import _content_sha256, _sha256_file
    d = _fresh(cid).resolve()
    plain()
    raw, z = d / "teams/raw/src", d / "z/raw/src"

    def w(n: str) -> str:
        return fx(f"workbook/{n}.xlsx")

    def put(name: str, on_teams: str, on_z: str) -> None:
        (raw / name).write_bytes(Path(w(on_teams)).read_bytes())
        (z / name).write_bytes(Path(w(on_z)).read_bytes())

    sha, content = _sha256_file(w("as_saved")), _content_sha256(w("as_saved"))

    def record(folder: Path, name: str, places: str, user: str = "ana", with_: bool = True) -> None:
        x = {"path": f"raw/src/{name}", "user": user, "sha256": sha, **({"content_sha256": content} if with_ else {}),
             "places": {"repo": "manifest only", "teams": "original", "z": places}}
        (folder / f"{name}.provenance.json").write_bytes((json.dumps(x) + "\n").encode())

    def both(name: str, **kw) -> None:
        record(raw, name, "copy", **kw)
        record(z, name, "pending", **kw)

    def read(name: str) -> str:
        return _rr_codes(lambda: m.dw_use(str(raw / name)))

    def on_z(name: str) -> str:
        return m.dw_verify_z(str(raw / name), compare="sha256")["status"]

    try:
        _rr_session(d)("producer")
        put("a.xlsx", "repackaged", "as_saved")
        both("a.xlsx")
        put("b.xlsx", "one_cell", "as_saved")
        both("b.xlsx")
        put("c.xlsx", "one_cell", "one_cell")
        both("c.xlsx", with_=False)
        put("n.xlsx", "repackaged", "repackaged")
        (d / "text.xlsx").write_bytes(b"id,v\n")
        res = {k: _content_sha256(w(k)) for k in ("as_saved", "repackaged", "one_cell")}
        res.update({k: _content_sha256(w(k)) or "" for k in ("part_outside", "part_twice")})
        res.update(not_a_workbook=_content_sha256(d / "text.xlsx") or "", repackaged_read=read("a.xlsx"), repackaged_on_z=on_z("a.xlsx"),
                   record_places=on_z("a.xlsx.provenance.json"), changed_read=read("b.xlsx"), changed_on_z=on_z("b.xlsx"),
                   changed_no_content=read("c.xlsx"), new_read=read("n.xlsx"))
        res["new_record"] = json.loads((raw / "n.xlsx.provenance.json").read_text(encoding="utf-8"))["content_sha256"]
        record(z, "a.xlsx", "copy", user="ben")
        res["record_user"] = on_z("a.xlsx.provenance.json")
        out_json(res, cid)
    finally:
        m.dw_warnings(clear=True)
        plain()


def read_records(cid: str) -> None:
    """What a read leaves behind (records, reads.yml, the reports): see the case's notes."""
    from cso_toolkit.dw_project import _current_user
    d = _fresh(cid).resolve()
    plain()
    session = _rr_session(d)

    def put(f: str, body: str) -> None:
        (d / f).parent.mkdir(parents=True, exist_ok=True)
        (d / f).write_bytes(body.encode())

    def files(p: str) -> list:
        return _rr_files(d, p)

    def use(p: str, **kw) -> str:
        return _rr_codes(lambda: m.dw_use(str(d / p), **kw))

    def record(p: str) -> str:
        x = json.loads((d / p).read_text(encoding="utf-8"))
        return _rr_row(x["path"], x["format"], x["record_origin"], x["written_at"], x["user"], x["dw_mode"], x["sha256"][:8], x["bytes"],
                       x["schema"]["rows"], x["schema"]["cols"], x["schema"]["columns"], "<user>" if x["read_by"] == _current_user() else None,
                       "with" if x["read_with"]["toolkit"] else None)

    def section(role: str) -> list:
        x = _rr_text(d / f"records/ed/report_{role}.md")
        return x[x.index("## Files read"):]

    for f in ("teams/raw/ed/a.csv", "z/raw/ed/a.csv"):
        put(f, "id,v\nx,1\n")
    put("teams/raw/ed/b.csv", "id,v\nx,2\n")
    put("teams/raw/ed/e.csv", "id,v\nx,3\n")
    other = '{"sha256": "' + "0" * 64 + '", "user": "ana"}'
    put("teams/raw/ed/e.csv.provenance.json", other)
    put("teams/raw/ed/c.csv", "id,v\nx,4\n")
    put("elsewhere/o.csv", "id,v\nx,5\n")
    put("teams/raw/ed/g.csv", "id,v\nx,6\n")
    put("teams/raw/ed/h.csv", "id,v\nx,7\n")
    side = d / "teams/raw/ed/a.csv.provenance.json"
    try:
        session("producer")
        res: dict = {"on_both": use("teams/raw/ed/a.csv"), "record": record("teams/raw/ed/a.csv.provenance.json"), "fields": _rr_fields(side),
                     "same_on_z": side.read_bytes() == (d / "z/raw/ed/a.csv.provenance.json").read_bytes()}
        res["some_columns"] = use("teams/raw/ed/b.csv", cols=["v"])
        res["some_columns_record"] = record("teams/raw/ed/b.csv.provenance.json")
        was = side.read_bytes()
        res["again"] = use("teams/raw/ed/a.csv")
        res["again_left_alone"] = side.read_bytes() == was
        res["other_content"] = use("teams/raw/ed/e.csv")
        res["other_content_left_alone"] = (d / "teams/raw/ed/e.csv.provenance.json").read_text(encoding="utf-8") == other
        res["elsewhere"] = use("elsewhere/o.csv")
        state.configure(dw_record_reads=False)
        res["turned_off"] = use("teams/raw/ed/g.csv")
        state.configure(dw_record_reads=None, dw_records_dir=None)
        res["no_records_folder"] = use("teams/raw/ed/h.csv")
        res["files"] = files("teams") + files("z") + files("elsewhere") + files("records")
        session("producer")
        res["reads"] = _rr_text(d / "records/ed/reads.yml")
        res["report"] = _rr_text(d / "records/ed/report_producer.md")
        session("reviewer")
        res["reviewer"] = use("sandbox/raw/ed/c.csv")
        res["reviewer_record"] = record("records/ed/read/c.csv.json")
        res["reviewer_reads_a"] = use("sandbox/raw/ed/a.csv")
        res["reviewer_report"] = section("reviewer")
        session("publisher")
        res["publisher"] = use("teams/raw/ed/a.csv")
        res["publish"] = _rr_codes(lambda: m.dw_publish(str(d / "teams/raw/ed/a.csv"), "X", "2026", "ed"))
        res["publisher_report"] = section("publisher")
        res["last_reads"] = _rr_text(d / "records/ed/reads.yml")
        res["last_files"] = files("teams") + files("z") + files("records")
        session("producer")
        for f in ("teams/wrk/ed/s.csv", "z/wrk/ed/s.csv"):
            put(f, "id,v\nx,8\n")
        res["then_saved"] = [use("teams/wrk/ed/s.csv"), _rr_codes(lambda: m.dw_save(
            pd.DataFrame({"id": ["x"], "v": [9]}), str(d / "teams/wrk/ed/s.csv"), isid=["id"], overwrite=True, force=True))]
        x = json.loads((d / "teams/wrk/ed/s.csv.provenance.json").read_text(encoding="utf-8"))
        res["then_saved_record"] = ["record_origin" not in x, x["user"] == _current_user()]
        put("z/wrk/ed/s.csv", "id,v\nx,10\n")
        res["then_z_differs"] = [use("teams/wrk/ed/s.csv"), *re.findall('"wrk/ed/s.csv": {z: "([^"]*)"', (d / "records/ed/reads.yml").read_text(encoding="utf-8"))]
        out_json(res, cid)
    finally:
        m.dw_warnings(clear=True)
        state.configure(**{k: None for k in (*_PUBLISH_KEYS, "teamsFolder", "teamsRawData", "teamsRawDataCanonical", "dw_record_reads")})
        plain()


def unzip(cid: str) -> None:
    """A zip of the raw data folder, extracted with its records: see the case's notes."""
    from cso_toolkit.dw_project import _current_user
    d = _fresh(cid).resolve()
    plain()
    site = (fix_dir / "download").as_uri()
    session = _rr_session(d)

    def files(p: str) -> list:
        return _rr_files(d, p)

    def extract(zip: str = "src/tables.zip", **kw) -> list:
        got: list = []
        said = _rr_codes(lambda: m.dw_unzip(zip, **kw), got)
        return [said] + ([_rr_row(x["file"], x["status"], x["bytes"], x["sha256"][:8], None if pd.isna(x["same_as_deposit"]) else bool(x["same_as_deposit"]))
                          for _, x in got[0].iterrows()] if got else [])

    def record(p: str) -> str:
        x = json.loads((d / p).read_text(encoding="utf-8"))
        y = x["metadata"]
        return _rr_row(x["path"], x["format"], "<user>" if x["user"] == _current_user() else None, x["dw_mode"], x["vintage"], x["sha256"][:8], y["zip"],
                       y["zip_sha256"][:8], y["zip_member"], y["bytes"], y["url"].rsplit("/", 1)[1], "fetched" if y["fetched_at"] else None)

    def manifest(p: str = "teams/raw/src/tables/unzip_manifest.json") -> list:
        x = json.loads((d / p).read_text(encoding="utf-8"))
        return [_rr_row(x["format"], x["zip"], x["zip_sha256"][:8], x["zip_bytes"], x["url"].rsplit("/", 1)[1], "fetched" if x["fetched_at"] else None,
                        "<user>" if x["unzipped_by"] == _current_user() else None),
                *(_rr_row(f["file"], f["bytes"], f["sha256"][:8], f["zip_sha256"][:8]) for f in x["files"])]

    def get(name: str, to: str = "src/tables.zip", **kw) -> str:
        return _rr_codes(lambda: m.dw_download_raw(f"{site}/{name}", to, **kw))

    here = d / "teams/raw/src/tables"
    try:
        session("producer")
        state.configure(dw_url_allowlist=["^file://"])
        get("tables.zip")
        res: dict = {"first": extract(), "first_files": files("teams") + files("z")}
        res["record"] = record("teams/raw/src/tables/data/population.csv.provenance.json")
        res["record_fields"] = _rr_fields(here / "data/population.csv.provenance.json")
        res["manifest"] = manifest()
        res["manifest_fields"] = _rr_fields(here / "unzip_manifest.json")

        def both() -> list:
            return [(here / x).read_bytes() for x in ("notes.txt.provenance.json", "unzip_manifest.json")]

        was = both()
        res["again"] = extract()
        res["again_left_alone"] = both() == was
        res["new_zip"] = [get("tables_new.zip"), get("tables_new.zip", overwrite=True)]
        res["new_zip_files"] = extract()
        res["one_file"] = extract(files="extra.csv")
        res["replaced"] = extract(overwrite=True)
        res["replaced_manifest"] = manifest()
        res["replaced_files"] = files("teams/raw/src/tables") + files("z/raw/src/tables")
        get("tables_damaged.zip", "src/damaged.zip")
        (d / "teams/raw/src/a.csv").write_bytes(b"id,v\nx,1\n")
        res["refused"] = (extract("src/damaged.zip") + extract(files="none.csv") + extract("src/a.csv") + extract("src/none.zip")
                          + extract("../a.zip"))
        res["nothing_saved"] = not (d / "teams/raw/src/damaged").exists()
        v: list = []
        res["read"] = _rr_codes(lambda: m.dw_use(str(here / "data/population.csv")), v)
        res["read_value"] = int(v[0]["v"].iloc[0])
        session("reviewer")
        res["reviewer"] = extract()
        res["reviewer_overwrites"] = extract(overwrite=True)
        res["reviewer_files"] = files("sandbox")
        res["reviewer_manifest"] = manifest("sandbox/raw/src/tables/unzip_manifest.json")
        session("publisher")
        res["publisher"] = extract()
        out_json(res, cid)
    finally:
        m.dw_warnings(clear=True)
        state.configure(**{k: None for k in (*_PUBLISH_KEYS, "teamsFolder", "teamsRawData", "teamsRawDataCanonical", "dw_url_allowlist")})
        plain()


def unzip_reads(cid: str) -> None:
    """The zip that dw_unzip() extracts, listed as a file that was read: see the case's notes."""
    from cso_toolkit.dw_project import _current_user
    d = _fresh(cid).resolve()
    plain()
    x = ".provenance.json"
    session = _rr_session(d)

    def place(name: str, *to: str) -> None:
        for t in to:
            shutil.copy(fx(f"download/{name}"), d / t)

    def extract(zip: str = "src/tables.zip") -> str:
        return _rr_codes(lambda: m.dw_unzip(zip))

    def use(p: str) -> str:
        return _rr_codes(lambda: m.dw_use(str(d / p / "raw/src/tables/data/population.csv")))

    def reads() -> list:
        return _rr_text(d / "records/src/reads.yml")[3:]

    def on_z() -> list:
        return [re.sub("^.*(z: [^,]*),.*$", r"\1", t) for t in reads() if "tables.zip" in t]

    def section(role: str) -> list:
        return [t for t in _rr_text(d / f"records/src/report_{role}.md") if t.startswith("| raw/")]

    zip_, csv = d / "teams/raw/src/tables.zip", d / "teams/raw/src/tables/data/population.csv"
    side, z_zip = Path(f"{zip_}{x}"), d / "z/raw/src/tables.zip"
    try:
        session("producer")
        place("tables.zip", "teams/raw/src/tables.zip", "z/raw/src/tables.zip")
        res: dict = {"unzip": extract()}
        r = json.loads(side.read_text(encoding="utf-8"))
        res["record"] = _rr_row(r["path"], r["format"], r["record_origin"], r["user"], r["dw_mode"], r["sha256"][:8], r["bytes"], r["schema"],
                                "<user>" if r["read_by"] == _current_user() else None, r["note"])
        res["record_fields"] = _rr_fields(side)
        res["same_on_z"] = side.read_bytes() == Path(f"{z_zip}{x}").read_bytes()
        res["reads"] = reads()
        was = side.read_bytes()
        res["again"] = extract()
        res["again_left_alone"] = side.read_bytes() == was
        res["use"] = use("teams")
        res["use_reads"] = reads()
        csv.write_bytes(b"id,v\nx,9\n")
        res["changed"] = use("teams")
        res["changed_reads"] = reads()
        csv.write_bytes(b"id,v\nx,1\n")
        res["put_back"] = use("teams")
        res["put_back_reads"] = reads()
        res["report"] = section("producer")
        session("reviewer")
        res["reviewer_use"] = use("sandbox")
        res["reviewer_use_reads"] = reads()
        res["reviewer_unzip"] = extract()
        res["reviewer_then_use"] = use("sandbox")
        res["reviewer_reads"] = reads()
        res["reviewer_report"] = section("reviewer")
        z_zip.unlink()
        Path(f"{z_zip}{x}").unlink()
        res["not_on_z"] = [extract(), *on_z()]
        state.configure(dw_fill_z="all")
        res["filled"] = [extract(), *on_z()]
        res["filled_there"] = z_zip.exists()
        state.configure(dw_fill_z=None)
        session("publisher")
        res["publisher_use"] = use("teams")
        session("producer")
        place("tables_new.zip", "teams/raw/src/other.zip", "teams/raw/src/off.zip")
        (d / f"teams/raw/src/other.zip{x}").write_bytes(('{"sha256": "' + "0" * 64 + '", "user": "ana"}').encode())
        res["other_content"] = extract("src/other.zip")
        state.configure(dw_record_reads=False)
        res["turned_off"] = [extract("src/off.zip"), "record" if (d / f"teams/raw/src/off.zip{x}").exists() else "no record"]
        state.configure(dw_record_reads=None)
        res["last_reads"] = reads()
        out_json(res, cid)
    finally:
        m.dw_warnings(clear=True)
        state.configure(**{k: None for k in (*_PUBLISH_KEYS, "teamsFolder", "teamsRawData", "teamsRawDataCanonical", "dw_record_reads", "dw_fill_z")})
        plain()


def publish_fetch_age(cid: str) -> None:
    """The age of the frozen fetches behind a file to publish (#603): see the case's notes."""
    w = _fresh(cid).resolve()
    plain()
    names = (*_PUBLISH_KEYS, "teamsRawData", "teamsRawDataCanonical", "dw_fetch_max_age")
    was = {k: getattr(state, k) for k in names}
    made = _aged(w / "teams" / "raw")
    a = w / "teams" / "wrk" / "s1"
    a.mkdir(parents=True)
    hand = {"file": "hand.xlsx", "sha256": "0" * 64}
    two = [{"file": f"{k}.csv", "sha256": made[k]["sha"]} for k in ("old", "new")]
    apis = w / "teams" / "raw" / "_apis" / "csv"
    gone = "gone__20251101T000000Z__aaaaaaaa.csv"
    for to in (f"_superseded/{gone}", "sub/deep.csv"):  # the bytes of old.csv, in the other places a copy can be
        (apis / to).parent.mkdir(exist_ok=True)
        for tail in ("", ".provenance.json"):
            shutil.copy(apis / f"old.csv{tail}", apis / f"{to}{tail}")
    other = [{"file": f, "sha256": made["old"]["sha"]} for f in (gone, "deep.csv")]
    for f, meta in (("a", {"inputs": [*two, hand]}), ("b", {"inputs": [hand]}), ("c", {}), ("d", {"inputs": other}), ("e", {"inputs": [hand]})):
        body = f"id,v\n{f},1\n".encode()
        (a / f"{f}.csv").write_bytes(body)
        (a / f"{f}.csv.provenance.json").write_text(json.dumps(
            {"user": "ana", "sha256": hashlib.sha256(body).hexdigest(), "metadata": meta}), encoding="utf-8")
    try:
        state.configure(teamsWrkData=str(w / "teams" / "wrk"), teamsWrkDataCanonical=str(w / "teams" / "wrk"),
                        teamsRawData=str(w / "teams" / "raw"), teamsRawDataCanonical=str(w / "teams" / "raw"),
                        teamsFolderCanonical=str(w / "teams"), dwZDrive=None, dw_z_available=None, dw_records_dir=str(w / "records"))

        def both(f: str = "a", **kw) -> list:
            return [_publish_step(a / f"{f}.csv", mode, **kw) for mode in ("publisher", "producer")]

        res = {"defaults": both()}
        state.configure(dw_fetch_max_age={"csv": 365})
        res.update(limit=both(), accept_one=both(acknowledge="FETCH_OLD"), accept_other=both(acknowledge="PUBLISH_FILE_MISSING"),
                   accept_both=both(acknowledge=["FETCH_OLD", "FETCH_DATES_MIXED"]), none_among=both("b"), no_inputs=both("c"), elsewhere=both("d"))
        state.configure(teamsRawDataCanonical=str(w / "teams" / "not_there"))
        res["no_folder"] = both("e")
        kept = json.loads((w / "records" / "s1" / "publish" / "a.csv.json").read_text(encoding="utf-8"))
        lines = (w / "records" / "s1" / "report_publisher.md").read_text(encoding="utf-8").splitlines()
        lines = lines[lines.index("## Frozen fetches behind the files"):lines.index("## Submitted")]
        lines = [re.sub("Accepted by .*, DATE", "Accepted by (who), DATE", re.sub(r"[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9:]+Z)?", "DATE", x))
                 for x in lines]
        res.update(record={"decision": kept["decision"], "inputs_named": kept["inputs_named"],
                           "fetches": [f"{x['api']}/{x['fetch_key']} {x['age_days']}" for x in kept["fetches"]],
                           "acknowledged": [x["code"] for x in kept["acknowledged"]]}, report=lines)
    finally:
        state.configure(**was)
        plain()
    out_json(res, cid)


def fetch_text_copy(cid: str) -> None:
    """Text answers, kept as they were sent (#307)."""
    d = _fresh(cid)
    raw = "https://raw.githubusercontent.com/o/r/main/a.md"
    sent = {"https://x.org/a.txt": "caf\u00e9 one\r\ntwo\n".encode("utf-8"),
            "https://x.org/a.json": b'{"a": [1.5, 2], "b": null, "c": {"x": "004"}}\n', raw: b"# T\n\nline\n"}
    patch, calls = _fetch_stub(sent)

    def three():
        return (m.dw_api_fetch("http", "h", url="https://x.org/a.txt"),
                m.dw_api_fetch("json_get", "j", url="https://x.org/a.json"),
                m.dw_api_fetch("github_raw", "g", owner_repo="o/r", path="a.md"))

    plain()
    try:
        state.configure(teamsRawData=str(d), teamsRawDataCanonical=str(d), dw_mode="producer", dw_apis_allowed=True)
        with patch, warnings.catch_warnings():
            warnings.simplefilter("ignore")
            first = three()
            n = len(calls)
            again = three() == first and len(calls) == n
        files = {str(f.relative_to(d / "_apis")).replace("\\", "/"): f.read_bytes()
                 for f in sorted((d / "_apis").rglob("*.*")) if not f.name.endswith(".provenance.json")}
        h, j, g = first
        out_json({"files": sorted(files), "bytes_as_sent": sorted(files.values()) == sorted(sent.values()),
                  "json_x": j["c"]["x"], "json_a": j["a"], "http": h, "github_raw": g, "same_again": again}, cid)
    finally:
        m.dw_warnings(clear=True)
        state.configure(teamsRawData=None, teamsRawDataCanonical=None)
        plain()


def warning_codes(cid: str) -> None:
    """Warnings with a code (#602): see the case's notes."""
    import warnings
    from cso_toolkit.dw_warnings import _warn
    d = _fresh(cid)
    apis = d / "_apis" / "csv"
    apis.mkdir(parents=True)
    (d / "run").mkdir()
    (apis / "bare.csv").write_bytes(b"a\n1\n")
    kept = apis / "kept.csv"
    old = {k: os.environ.get(k) for k in ("USERNAME", "CSO_RUN_DIR")}
    plain()
    try:
        os.environ.update(USERNAME="certify", CSO_RUN_DIR=str(d / "run"))
        m.dw_save(pd.DataFrame({"a": [1]}), path=str(kept))
        m.dw_warnings(clear=True)

        def new() -> None:
            _warn("FETCH_NEW", "dw_api_fetch", "New.", why="w", fix="f", path=str(kept))

        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            state.configure(teamsRawData=str(d), teamsRawDataCanonical=str(d), dw_mode="reviewer",
                            dw_apis_allowed=False)
            m.dw_api_fetch("csv", "bare")
            n1 = len(m.dw_warnings())
            m.dw_api_fetch("csv", "kept")
            silent = len(m.dw_warnings()) == n1
            state.configure(dw_mode="producer")
            new()
            state.configure(dw_mode="reviewer")
            new()
        w = m.dw_warnings(clear=True)
        lines = (d / "run" / "warnings.jsonl").read_text(encoding="utf-8").splitlines()
        out_json({
            "codes": list(w["code"]), "levels": list(w["level"]), "modes": list(w["mode"]),
            "no_record_who_empty": all(w[k][0] is None for k in ("fetched_at", "fetched_by", "fetched_with")),
            "recorded_by": w["fetched_by"][1], "recorded_with_is_own": w["fetched_with"][1] == "Python",
            "hash_matches": w["sha256"][1] == hashlib.sha256(kept.read_bytes()).hexdigest(),
            "language_is_own": set(w["language"]) == {"Python"}, "with_record_silent": silent,
            "file_lines": len(lines), "file_fields": list(json.loads(lines[0])),
            "after_clear": len(m.dw_warnings())}, cid)
    finally:
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        state.configure(teamsRawData=None, teamsRawDataCanonical=None)
        plain()


def analysis_warning_codes(cid: str) -> None:
    """The codes of the analysis functions and the vendored copy (#602): see the case's notes."""
    d = _fresh(cid).resolve()
    _cert_region_release(d, _cert_ref("c"), pd.DataFrame({
        "is_latest": "True", "unicef_root_code": "G", "unicef_aggregate_code": "R1", "country_iso3": ["AAA", "BBB"],
        "native_aggregate_name": "", "native_country_name": "", "unicef_country_name": ""}))
    for folder, pin in (("R", "v0.9.1"), ("python", "v0.9.1"), ("stata", "v0.9.0")):
        (d / "f" / folder).mkdir(parents=True)
        _put(d / "f" / folder, ".toolkit_manifest.yml",
             f'source: "unicef-drp/cso-toolkit"\npulled_version: "{pin}"\nvendored:\n  - a.R\n')
    x = pd.DataFrame({"REF_AREA": ["AAA", "AAA", "CCC"], "TIME_PERIOD": 2020, "INDICATOR": "X",
                      "value": [1.0, 2.0, 3.0], "w": 1.0, "s": ["a", None, "b"]})
    x.to_csv(d / "x.csv", index=False)

    def run(x: pd.DataFrame, country_id: str, value: str, target: str) -> None:
        m.dw_aggregate_data_v2(x, value="value", weight="w", by=["INDICATOR"], country_id=country_id)
        m.dw_apply_time_window(x, start_year=2015, end_year=2023)
        m.dw_nestweight(x, value="value", by="s", weight="w", verbose=False)
        m.dw_generate_markdown_report(str(d / "x.csv"), "REF_AREA", "TIME_PERIOD", "INDICATOR", value,
                                      output_path=str(d))
        m.dw_aggregate_groupings(x, value="value", weight="w", by=["INDICATOR", "TIME_PERIOD"], verbose=False)
        m.cso_toolkit_check(target_version=target)

    plain()
    try:
        state.configure(teamsRawData=str(d), teamsRawDataCanonical=str(d), dw_frozen_root=str(d / "_frozen"),
                        dw_grouping_ref=_cert_ref("c"), dw_mode="reviewer", dw_apis_allowed=False, dwFunct=str(d / "f"))
        m.dw_warnings(clear=True)
        run(x, "ISO", "nope", "v0.10.0")
        w = m.dw_warnings(clear=True)
        shutil.rmtree(d / "f" / "stata")
        run(x.iloc[[0]], "REF_AREA", "value", "v0.9.1")
        out_json({"codes": list(w["code"]), "functions": list(w["function"]), "levels": list(w["level"]),
                  "about_a_file": [p is not None for p in w["path"]],
                  "clean_calls_silent": len(m.dw_warnings(clear=True)) == 0}, cid)
    finally:
        state.configure(teamsRawData=None, teamsRawDataCanonical=None, dw_frozen_root=None, dw_grouping_ref=None, dwFunct=None)
        plain()


def io_warning_codes(cid: str) -> None:
    """The codes of the input and output functions (#602): see the case's notes."""
    d = _fresh(cid)
    teams, z, sb = d / "teams", d / "z", d / "sandbox"
    for r in (teams, z, sb):
        r.mkdir(parents=True)

    def put(root: Path, f: str, v: int) -> str:
        (root / f).write_text(f"k,v\nx,{v}\n", encoding="utf-8", newline="\n")
        return str(root / f)

    plain()
    m.dw_warnings(clear=True)
    one = pd.DataFrame({"k": ["x"], "v": [1]})
    try:
        m.dw_compare(one.iloc[0:0], one, by=["k"])
        m.dw_compare(one, one.iloc[0:0], by=["k"])
        right = pd.DataFrame({"k": ["x"], "w": [2]})
        m.dw_merge(pd.concat([one, one]), right, by=["k"], how="1:1")
        out = str(d / "out.csv")
        inputs = {"inputs": [{"file": "a.csv", "sha256": "aaa"}]}
        m.dw_save(one, path=out, isid=["k"], metadata=inputs)
        before = m.dw_provenance_read(out)
        m.dw_save(one.assign(v=2), path=out, isid=["k"], metadata=inputs, overwrite=True)
        m.dw_provenance_diff(before, out)
        source = put(teams, "staged.csv", 1)
        put(z, "staged.csv", 1)
        state.configure(dw_mode="reviewer", teamsWrkData=str(sb), teamsFolder=str(sb), teamsWrkDataCanonical=str(teams),
                        teamsFolderCanonical=str(teams), dwZDrive=str(z), dw_z_available=True)
        staged = m.dw_stage(source)
        put(teams, "staged.csv", 100)
        put(z, "staged.csv", 100)
        m.dw_stage(staged)
        m.dw_use(put(sb, "only.csv", 1))
        put(z, "copies.csv", 100)
        m.dw_use(put(teams, "copies.csv", 1))
        saved = put(teams, "saved.csv", 1)
        put(z, "saved.csv", 1)
        state.configure(dw_records_dir="records", rootFolder=None)
        m.dw_save(one, path=str(sb / "saved.csv"), isid=["k"])
        w = m.dw_warnings(clear=True)
        m.dw_compare(one, one, by=["k"])
        m.dw_merge(one, right, by=["k"], how="1:1")
        m.dw_use(saved)
        out_json({"codes": list(w["code"]), "functions": list(w["function"]), "levels": list(w["level"]),
                  "about_a_file": [p is not None for p in w["path"]],
                  "clean_calls_silent": len(m.dw_warnings(clear=True)) == 0}, cid)
    finally:
        state.configure(teamsWrkData=None, teamsFolder=None, teamsWrkDataCanonical=None, teamsFolderCanonical=None,
                        dwZDrive=None, dw_z_available=None, dw_records_dir=None)
        plain()


def stop_codes(cid: str) -> None:
    """The codes of the errors a script can act on (#602): see the case's notes."""
    d = _fresh(cid).resolve()
    teams, sb = d / "teams", d / "sandbox"
    for r in (teams, sb):
        r.mkdir(parents=True)
    plain()
    one = pd.DataFrame({"k": ["x"], "v": [1]})
    (d / "a.xyz").write_text("a", encoding="utf-8")
    m.dw_save(one, path=str(d / "there.csv"), isid=["k"])
    one.to_csv(teams / "in.csv", index=False)
    ref = _cert_ref("e")
    _cert_region_release(d, ref, one)
    m.dw_warnings(clear=True)
    same, coded = [], []

    def stops(was, call) -> None:
        try:
            call()
        except Exception as e:  # noqa: BLE001
            same.append(isinstance(e, was) and isinstance(e, m.DwError))
            coded.append(re.match(r"\[cso_toolkit\.[^\]]+\] " + str(e.code) + ": ", str(e)) is not None)
        else:
            same.append(False)

    try:
        stops(TypeError, lambda: m.dw_api_fetch("http", cache_key="x"))
        stops(FileNotFoundError, lambda: m.dw_use(str(d / "none.csv")))
        stops(ValueError, lambda: m.dw_use(str(d / "a.xyz")))
        stops(ValueError, lambda: m.dw_isid(pd.concat([one, one]), ["k"]))
        stops(FileExistsError, lambda: m.dw_save(one, path=str(d / "there.csv"), isid=["k"]))
        state.configure(dw_mode="producer", dw_apis_allowed=True, teamsRawData=str(d / "raw"),
                        teamsRawDataCanonical=str(d / "raw"))
        stops(RuntimeError, lambda: m.dw_api_fetch("http", "x", url="http://127.0.0.1:9/a.txt"))
        state.configure(dw_mode="reviewer", dw_apis_allowed=False, teamsWrkData=str(sb), teamsFolder=str(sb),
                        teamsWrkDataCanonical=str(teams), teamsFolderCanonical=str(teams), dw_frozen_root=str(d / "_frozen"))
        stops(PermissionError, lambda: m.dw_save(one, path=str(teams / "out.csv"), isid=["k"]))
        stops(RuntimeError, m.dw_require_no_api)
        staged = m.dw_stage(str(teams / "in.csv"))
        Path(staged).write_text("k,v\nx,2\n", encoding="utf-8")
        stops(RuntimeError, lambda: m.dw_stage(staged))
        Path(f"{staged}.staged.json").unlink()
        stops(RuntimeError, lambda: m.dw_stage(staged))
        next((d / "_frozen").rglob("country_region.csv")).write_text("k\n", encoding="utf-8")
        stops(ValueError, lambda: m.dw_groupings(ref=ref, verbose=False))
        w = m.dw_warnings(clear=True)
        plain()
        m.dw_compare(one, str(d / "none.csv"), by=["k"])
        out_json({"codes": list(w["code"]), "functions": list(w["function"]),
                  "about_a_file": [p is not None for p in w["path"]], "all_stops": set(w["level"]) == {"stop"},
                  "code_in_the_message": all(coded), "same_errors_as_before": all(same),
                  "first_deposit": list(m.dw_warnings(clear=True)["code"])}, cid)
    finally:
        state.configure(teamsRawData=None, teamsWrkData=None, teamsFolder=None, dw_frozen_root=None)
        plain()


def _git(d: Path, *args: str) -> str:
    import subprocess
    res = subprocess.run(["git", "-C", str(d), "-c", "user.name=certify",
                          "-c", "user.email=certify@example.org", "-c", "core.autocrlf=false",
                          "-c", "tag.gpgsign=false", "-c", "commit.gpgsign=false", *args],
                         capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)}: {res.stderr}")
    return res.stdout.strip()


def _put(d: Path, rel: str, text: str) -> None:
    p = d / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_bytes(text.encode("utf-8"))


def _vendor_upstream(case: dict, d: Path) -> Path:
    up = d / "upstream"
    up.mkdir(parents=True)
    _git(up, "init", "--quiet")
    for step in case["upstream"]:
        for rel, text in step["write"].items():
            _put(up, rel, text)
        for rel in step["delete"]:
            (up / rel).unlink()
        _git(up, "add", "-A")
        _git(up, "commit", "--quiet", "-m", step["tag"])
        if step["annotated"]:
            _git(up, "tag", "-a", step["tag"], "-m", step["tag"])
        else:
            _git(up, "tag", step["tag"])
    return up


def _vendor_consumer(case: dict, up: Path, d: Path, name: str) -> Path:
    c = case["consumer"]
    fd = d / name / "00_functions"
    fd.mkdir(parents=True)
    sha = _git(up, "rev-list", "-n", "1", c["from_tag"])
    for f in c["files"]:
        src = ("python/src/" if f.endswith(".py") else "r/R/") + f
        (fd / f).write_bytes(sync._cso_git_blob(up, sha, src))
    for f, text in c["edited"].items():
        _put(fd, f, text)
    _put(fd, ".toolkit_manifest.yml", c["manifest"])
    _git(fd.parent, "init", "--quiet")
    _git(fd.parent, "add", "-A")
    _git(fd.parent, "commit", "--quiet", "-m", "vendor")
    state.configure(dwFunct=str(fd))
    return fd


def _warned(fn) -> tuple:
    """Run fn; return (result, warning messages)."""
    with warnings.catch_warnings(record=True) as caught:
        warnings.simplefilter("always")
        r = fn()
    return r, [str(w.message) for w in caught]


def vendor_update_path(cid: str) -> None:
    import datetime as dt
    case = _case(cid)
    d = _fresh(cid).resolve()
    old = {k: os.environ.get(k) for k in ("USERNAME", "USER", "CSO_TOOLKIT_ROOT")}
    os.environ.update(USERNAME="certify", USER="certify")
    os.environ.pop("CSO_TOOLKIT_ROOT", None)
    interactive = sync._cso_interactive
    sync._cso_interactive = lambda: False
    plain()
    state.configure(dw_apis_allowed=True)
    try:
        up = _vendor_upstream(case, d)
        tags = {t["tag"]: _git(up, "rev-list", "-n", "1", t["tag"]) for t in case["upstream"]}

        def frame(df, col="status") -> dict:
            return dict(zip(df["file"], df[col]))

        def snap(fd: Path) -> dict:
            return {p.name: p.read_bytes() for p in sorted(fd.iterdir())}

        def hashes(fd: Path) -> dict:
            return {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                    for p in sorted(fd.iterdir()) if p.name != ".toolkit_manifest.yml"}

        def manifest(fd: Path, tag: str) -> list:
            out = []
            for ln in (fd / ".toolkit_manifest.yml").read_text(encoding="utf-8").split("\n"):
                if ln == f'pulled_commit: "{tags[tag]}"':
                    ln = 'pulled_commit: "<the tag\'s commit>"'
                elif ln == f'pulled_date: "{dt.date.today().isoformat()}"':
                    ln = 'pulled_date: "<today>"'
                out.append(ln)
            return out[:-1] if out and out[-1] == "" else out

        res: dict = {}
        # --- diff ------------------------------------------------------------
        c1 = _vendor_consumer(case, up, d, "c1")
        df = m.cso_toolkit_diff("v0.2.0", toolkit_source=up, verbose=False)
        res["diff_status"] = frame(df)
        res["diff_target_version"] = df.attrs["target_version"]
        res["diff_target_commit_is_tag"] = df.attrs["target_commit"] == tags["v0.2.0"]
        res["diff_pulled_version"] = df.attrs["pulled_version"]
        res["diff_sha256_target"] = {f: (None if pd.isna(v) else v)
                                     for f, v in frame(df, "sha256_target").items()}
        res["diff_sha256_local_missing"] = [f for f, v in frame(df, "sha256_local").items()
                                            if pd.isna(v)]
        res["diff_latest_tag"] = m.cso_toolkit_diff(toolkit_source=up,
                                                    verbose=False).attrs["target_version"]
        res["diff_bare_version_tag"] = m.cso_toolkit_diff("0.2.0", toolkit_source=up,
                                                          verbose=False).attrs["target_version"]
        before = snap(c1)
        dry, w = _warned(lambda: m.cso_toolkit_pull("v0.2.0", dry_run=True, toolkit_source=up,
                                                    verbose=False))
        res["dry_run_action"] = frame(dry, "action")
        res["dry_run_wrote_nothing"] = snap(c1) == before
        res["dry_run_warns_kept"] = any("gone.R" in t for t in w)
        (c1 / "c.R").write_bytes(b"# c at v0.1.0\r\n")
        res["crlf_only_is_unchanged"] = frame(m.cso_toolkit_diff(
            "v0.2.0", toolkit_source=up, verbose=False))["c.R"]
        # --- pull --------------------------------------------------------------
        c2 = _vendor_consumer(case, up, d, "c2")
        pull, w = _warned(lambda: m.cso_toolkit_pull("v0.2.0", confirm=False, toolkit_source=up,
                                                     verbose=False))
        res["pull_action"] = frame(pull, "action")
        res["pull_warning_kept"] = [t.split("\n")[0] for t in w if "kept as vendored" in t]
        res["pull_hashes"] = hashes(c2)
        res["pull_no_temp_files"] = not list(c2.glob("*.cso_tmp"))
        res["pull_manifest"] = manifest(c2, "v0.2.0")
        _git(c2.parent, "add", "-A")
        _git(c2.parent, "commit", "--quiet", "-m", "v0.2.0")
        _warned(lambda: m.cso_toolkit_pull("v0.10.0", confirm=False, toolkit_source=up,
                                           verbose=False))
        _git(c2.parent, "add", "-A")
        _git(c2.parent, "commit", "--quiet", "-m", "v0.10.0")
        down = _refused(lambda: m.cso_toolkit_pull("v0.2.0", confirm=False, toolkit_source=up,
                                                   verbose=False))
        res["downgrade_refused"], res["downgrade_envelope"] = down["refused"], down["envelope"]
        res["sync_up_to_date_is_null"] = m.cso_toolkit_sync(toolkit_source=up,
                                                            verbose=False) is None
        back, _ = _warned(lambda: m.cso_toolkit_pull("v0.2.0", confirm=False, toolkit_source=up,
                                                     allow_downgrade=True, verbose=False))
        res["downgrade_allowed_action"] = frame(back, "action")
        res["downgrade_allowed_a"] = (c2 / "a.R").read_text(encoding="utf-8")
        # --- refusals ------------------------------------------------------------
        c3 = _vendor_consumer(case, up, d, "c3")
        dirty_before = (c3 / "a.R").read_bytes()
        _put(c3, "c.R", "# c, uncommitted edit\n")
        dirty = _refused(lambda: m.cso_toolkit_pull("v0.2.0", confirm=False, toolkit_source=up,
                                                    verbose=False))
        res["dirty_refused"], res["dirty_envelope"] = dirty["refused"], dirty["envelope"]
        res["dirty_wrote_nothing"] = (c3 / "a.R").read_bytes() == dirty_before
        _git(c3.parent, "checkout", "--quiet", "--", ".")
        miss = _refused(lambda: m.cso_toolkit_pull("v9.9.9", confirm=False, toolkit_source=up,
                                                   verbose=False))
        res["missing_tag_refused"], res["missing_tag_envelope"] = miss["refused"], miss["envelope"]
        conf = _refused(lambda: m.cso_toolkit_pull("v0.2.0", toolkit_source=up, verbose=False))
        res["confirm_noninteractive_refused"] = conf["refused"]
        res["confirm_noninteractive_envelope"] = conf["envelope"]
        res["confirm_noninteractive_wrote_nothing"] = (c3 / "a.R").read_bytes() == dirty_before
        # --- sync: release notes ----------------------------------------------------
        _vendor_consumer(case, up, d, "c4")
        sy, _ = _warned(lambda: m.cso_toolkit_sync(dry_run=True, toolkit_source=up, verbose=False))
        res["sync_target_version"] = sy.attrs["target_version"]
        res["sync_action"] = frame(sy, "action")
        res["sync_news"] = list(sy.attrs["news"])
        # --- reviewer mode -------------------------------------------------------------
        state.configure(dw_mode="reviewer", dw_apis_allowed=False)
        rp = _refused(lambda: m.cso_toolkit_pull("v0.2.0", toolkit_source=up, verbose=False))
        rs = _refused(lambda: m.cso_toolkit_sync(toolkit_source=up, verbose=False))
        rd = _refused(lambda: m.cso_toolkit_diff("v0.2.0", verbose=False))
        res["reviewer_pull_refused"], res["reviewer_pull_envelope"] = rp["refused"], rp["envelope"]
        res["reviewer_sync_refused"], res["reviewer_sync_envelope"] = rs["refused"], rs["envelope"]
        res["reviewer_diff_github_refused"] = rd["refused"]
        res["reviewer_diff_github_envelope"] = rd["envelope"]
        res["reviewer_diff_local_rows"] = len(m.cso_toolkit_diff("v0.2.0", toolkit_source=up,
                                                                 verbose=False))
        out_json(res, cid)
    finally:
        sync._cso_interactive = interactive
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        state.configure(dwFunct=None)
        plain()


def vendor_update_command(cid: str) -> None:
    import datetime as dt
    case = _case(cid)
    d = _fresh(cid).resolve()
    old = {k: os.environ.get(k) for k in ("USERNAME", "USER", "CSO_TOOLKIT_ROOT")}
    os.environ.update(USERNAME="certify", USER="certify")
    os.environ.pop("CSO_TOOLKIT_ROOT", None)
    plain()
    state.configure(dw_apis_allowed=True)
    try:
        up = _vendor_upstream(case, d)
        tag_sha = _git(up, "rev-list", "-n", "1", "v0.2.0")

        def repo(name: str) -> Path:
            fd = _vendor_consumer(case, up, d, name)
            r = fd.parent
            _put(r, "README.md", case["consumer"]["readme"])
            _git(r, "branch", "-M", "main")
            for k, v in (("user.name", "certify"), ("user.email", "certify@example.org"),
                         ("core.autocrlf", "false"), ("commit.gpgsign", "false")):
                _git(r, "config", k, v)
            _git(r, "add", "-A")
            _git(r, "commit", "--quiet", "-m", "readme")
            return fd

        def norm(text: str, fd: Path) -> list:
            text = text.replace(tag_sha, "<the tag's commit>").replace(tag_sha[:7], "<sha7>")
            text = text.replace(_git(fd.parent, "rev-parse", "--absolute-git-dir"), "<git-dir>")
            text = text.replace(_git(fd.parent, "rev-parse", "--show-toplevel"), "<repo>")
            text = text.replace(f'pulled_date: "{dt.date.today().isoformat()}"', 'pulled_date: "<today>"')
            out = text.split("\n")
            return out[:-1] if out and out[-1] == "" else out

        def snap(fd: Path) -> dict:
            return {p.name: p.read_bytes() for p in sorted(fd.iterdir())}

        def heads(fd: Path) -> list:
            return sorted(_git(fd.parent, "for-each-ref", "--format=%(refname:short)",
                               "refs/heads").split("\n"))

        res: dict = {}
        # --- the update, end to end ----------------------------------------------------
        c1 = repo("c1")
        main = _git(c1.parent, "rev-parse", "HEAD")
        u, _ = _warned(lambda: m.cso_toolkit_update("v0.2.0", add=["n.R"],
                                                     test_command=["git", "--version"],
                                                     toolkit_source=up, verbose=False))
        res["update_branch"] = _git(c1.parent, "symbolic-ref", "--short", "HEAD")
        res["update_base"] = u["base"]
        res["update_main_untouched"] = _git(c1.parent, "rev-parse", "main") == main
        res["update_one_commit_on_main"] = _git(c1.parent, "rev-parse", "HEAD~1") == main
        res["update_commit_is_head"] = u["commit"] == _git(c1.parent, "rev-parse", "HEAD")
        res["update_message"] = norm(_git(c1.parent, "log", "-1", "--format=%B") + "\n", c1)
        res["update_message_is_returned"] = norm(u["message"], c1) == res["update_message"]
        res["update_changed"] = sorted(_git(c1.parent, "show", "--name-status", "--format=",
                                            "HEAD").split("\n"))
        res["update_clean_after"] = _git(c1.parent, "status", "--porcelain") == ""
        res["update_hashes"] = {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                                for p in sorted(c1.iterdir()) if p.name != ".toolkit_manifest.yml"}
        res["update_manifest"] = norm((c1 / ".toolkit_manifest.yml").read_text(encoding="utf-8"), c1)
        res["update_lists"] = {k: u[k] for k in ("updated", "added", "dropped", "skipped", "kept",
                                                  "not_taken")}
        res["update_tests"] = u["tests"]
        res["update_pr_body"] = norm(Path(u["pr_body_file"]).read_text(encoding="utf-8"), c1)
        res["update_commands"] = [norm(c, c1)[0] for c in u["commands"]]
        # --- dry run: a plan, no writes, what would stop a real run --------------------------
        c2 = repo("c2")
        _put(c2, "c.R", "# c, uncommitted\n")
        before = snap(c2)
        dry, _ = _warned(lambda: m.cso_toolkit_update("v0.2.0", add=["n.R"], dry_run=True,
                                                       toolkit_source=up, verbose=False))
        res["dry_run_action"] = dict(zip(dry["files"]["file"], dry["files"]["action"]))
        res["dry_run_problems"] = [norm(p, c2)[0] for p in dry["problems"]]
        res["dry_run_wrote_nothing"] = snap(c2) == before
        res["dry_run_no_branch"] = heads(c2) == ["main"]
        res["dry_run_news_first"] = dry["news"][0]
        # --- a failing test stops before the commit ------------------------------------------
        c3 = repo("c3")
        h3 = _git(c3.parent, "rev-parse", "HEAD")
        t = _refused(lambda: _warned(lambda: m.cso_toolkit_update(
            "v0.2.0", test_command=["git", "no-such-subcommand"], toolkit_source=up, verbose=False)))
        res["tests_fail_refused"] = t["refused"]
        res["tests_fail_envelope"] = t["envelope"]
        res["tests_fail_no_commit"] = _git(c3.parent, "rev-parse", "HEAD") == h3
        res["tests_fail_branch_kept"] = heads(c3) == ["chore/vendor-cso-toolkit-v0.2.0", "main"]
        # --- refusals: nothing written, no commit ---------------------------------------------
        c4 = repo("c4")

        def refusal(fn) -> list:
            before4, h4 = snap(c4), _git(c4.parent, "rev-parse", "HEAD")
            r = _refused(fn)
            return [r["refused"], r["envelope"],
                    snap(c4) == before4 and _git(c4.parent, "rev-parse", "HEAD") == h4]

        def upd(*a, **kw):
            kw.setdefault("test_command", False)
            return m.cso_toolkit_update(*a, toolkit_source=up, verbose=False, **kw)

        ref = {}
        state.configure(dw_apis_allowed=False)
        ref["reviewer"] = refusal(lambda: upd("v0.2.0"))
        state.configure(dw_apis_allowed=True)
        ref["no_target"] = refusal(lambda: upd())
        ref["add_not_in_release"] = refusal(lambda: upd("v0.2.0", add=["nope.R"]))
        ref["add_already_vendored"] = refusal(lambda: upd("v0.2.0", add=["a.R"]))
        ref["downgrade"] = refusal(lambda: upd("v0.0.9"))
        _git(c4.parent, "branch", "chore/vendor-cso-toolkit-v0.2.0")
        ref["branch_exists"] = refusal(lambda: upd("v0.2.0"))
        _git(c4.parent, "branch", "-D", "chore/vendor-cso-toolkit-v0.2.0")
        _put(c4.parent, "README.md", "# consumer, edited\n")
        ref["tracked_change_outside"] = refusal(lambda: upd("v0.2.0"))
        _git(c4.parent, "checkout", "--quiet", "--", "README.md")
        _put(c4, "scratch.R", "# untracked\n")
        ref["untracked_in_folder"] = refusal(lambda: upd("v0.2.0"))
        (c4 / "scratch.R").unlink()
        _git(c4.parent, "checkout", "--quiet", "--detach")
        ref["detached_head"] = refusal(lambda: upd("v0.2.0"))
        _git(c4.parent, "checkout", "--quiet", "main")
        res["refusals"] = ref
        res["refusals_no_branch"] = heads(c4) == ["main"]
        # --- already at the target -------------------------------------------------------------
        res["already_at_target_is_null"] = m.cso_toolkit_update("v0.1.0", toolkit_source=up,
                                                                verbose=False) is None
        out_json(res, cid)
    finally:
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        state.configure(dwFunct=None)
        plain()


def vendor_package_folder(cid: str) -> None:
    import datetime as dt
    case = _case(cid)
    d = _fresh(cid).resolve()
    old = {k: os.environ.get(k) for k in ("USERNAME", "USER", "CSO_TOOLKIT_ROOT")}
    os.environ.update(USERNAME="certify", USER="certify")
    os.environ.pop("CSO_TOOLKIT_ROOT", None)
    plain()
    state.configure(dw_apis_allowed=True)
    try:
        up = _vendor_upstream(case, d)
        c = case["consumer"]
        tag_sha = _git(up, "rev-list", "-n", "1", "v0.2.0")

        def consumer(name: str, manifest: str, copy: bool = True) -> Path:
            fd = d / name / "00_functions"
            fd.mkdir(parents=True)
            sha = _git(up, "rev-list", "-n", "1", c["from_tag"])
            for f, src in c["files"].items():
                if copy or not f.startswith("cso_toolkit/"):
                    (fd / f).parent.mkdir(parents=True, exist_ok=True)
                    (fd / f).write_bytes(sync._cso_git_blob(up, sha, src))
            for f, text in c["edited"].items():
                if copy or not f.startswith("cso_toolkit/"):
                    _put(fd, f, text)
            _put(fd, ".toolkit_manifest.yml", manifest)
            _put(fd.parent, ".gitignore", c["gitignore"])
            _git(fd.parent, "init", "--quiet")
            _git(fd.parent, "add", "-A")
            _git(fd.parent, "commit", "--quiet", "-m", "vendor")
            state.configure(dwFunct=str(fd))
            return fd

        def frame(df, col="status") -> dict:
            return dict(zip(df["file"], df[col]))

        def tree(fd: Path) -> dict:
            return {p.relative_to(fd).as_posix(): p.read_bytes()
                    for p in sorted(fd.rglob("*")) if p.is_file()}

        res: dict = {}
        c1 = consumer("c1", c["manifest"])
        df = m.cso_toolkit_diff("v0.2.0", toolkit_source=up, verbose=False)
        res["diff_files"] = list(df["file"])
        res["diff_status"] = list(df["status"])
        before = tree(c1)
        dry, _ = _warned(lambda: m.cso_toolkit_pull("v0.2.0", dry_run=True, toolkit_source=up,
                                                    verbose=False))
        res["dry_run_action"] = frame(dry, "action")
        res["dry_run_wrote_nothing"] = tree(c1) == before
        pull, w = _warned(lambda: m.cso_toolkit_pull("v0.2.0", confirm=False, toolkit_source=up,
                                                     verbose=False))
        res["pull_action"] = frame(pull, "action")
        res["pull_warning_kept"] = [t.split("\n")[0] for t in w if "kept as vendored" in t]
        res["pull_hashes"] = {f: hashlib.sha256(b).hexdigest() for f, b in sorted(tree(c1).items())
                              if f != ".toolkit_manifest.yml"}
        res["pull_no_temp_files"] = not list(c1.rglob("*.cso_tmp"))
        lines = []
        for ln in (c1 / ".toolkit_manifest.yml").read_text(encoding="utf-8").split("\n"):
            if ln == f'pulled_commit: "{tag_sha}"':
                ln = 'pulled_commit: "<the tag\'s commit>"'
            elif ln == f'pulled_date: "{dt.date.today().isoformat()}"':
                ln = 'pulled_date: "<today>"'
            lines.append(ln)
        res["pull_manifest"] = lines[:-1] if lines and lines[-1] == "" else lines
        res["after_pull_status"] = frame(m.cso_toolkit_diff("v0.2.0", toolkit_source=up,
                                                            verbose=False))
        consumer("c2", c["manifest"], copy=False)
        res["no_copy_status"] = frame(m.cso_toolkit_diff("v0.2.0", toolkit_source=up,
                                                         verbose=False))
        consumer("c3", c["manifest"].replace("  - cso_toolkit/\n", f"  - {c['other_folder']}\n"))
        other = _refused(lambda: m.cso_toolkit_diff("v0.2.0", toolkit_source=up, verbose=False))
        res["other_folder_refused"], res["other_folder_envelope"] = other["refused"], other["envelope"]
        out_json(res, cid)
    finally:
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        state.configure(dwFunct=None)
        plain()


def vendor_check_target(cid: str) -> None:
    d = _fresh(cid).resolve()
    plain()
    state.configure(dw_mode="reviewer", dw_apis_allowed=False)

    def manifest(name: str, body: str) -> None:
        fd = d / name
        fd.mkdir()
        _put(fd, ".toolkit_manifest.yml", body)
        state.configure(dwFunct=str(fd))

    def run(**kw) -> dict:
        r, w = _warned(lambda: m.cso_toolkit_check(**kw))
        warn = [t for t in w if t.startswith("[cso_toolkit.cso_toolkit_check]")]
        if r is None:
            return {"result": None, "warned": bool(warn)}
        keep = ("source", "pinned_version", "upstream_version", "updates_available",
                "target_version", "target_source", "behind_target")
        return {"result": {k: r[k] for k in keep}, "warned": bool(warn),
                "warning_names_target": bool(warn) and all(r["target_version"].lstrip("v") in t
                                                            for t in warn)}

    try:
        (d / "empty").mkdir()
        state.configure(dwFunct=str(d / "empty"))
        res = {"no_manifest": run()}
        manifest("m1", 'source: "unicef-drp/cso-toolkit"\npulled_version: "v0.9.1"\n'
                       "vendored:\n  - a.R\n")
        res["reviewer_no_target"] = run()
        res["behind_argument"] = run(target_version="v0.10.0")
        res["at_target"] = run(target_version="0.9.1")
        res["ahead_of_target"] = run(target_version="v0.9.0")
        manifest("m2", 'source: "unicef-drp/cso-toolkit"\npulled_version: "v0.9.1"\n'
                       'target_version: "v0.10.0"\nvendored:\n  - a.R\n')
        res["behind_manifest"] = run()
        res["argument_overrides_manifest"] = run(target_version="v0.9.1")
        manifest("m3", 'source: "unicef-drp/cso-toolkit"\npulled_version: "inrepo"\n'
                       "vendored:\n  - a.R\n")
        res["inrepo"] = run(target_version="v9.0.0")
        out_json(res, cid)
    finally:
        state.configure(dwFunct=None)
        plain()


def vendor_language_folders(cid: str) -> None:
    d = _fresh(cid).resolve()
    plain()
    state.configure(dw_mode="reviewer", dw_apis_allowed=False)

    def folders(name: str, pins: dict) -> None:
        for sub, pin in pins.items():
            fd = d / name / sub
            fd.mkdir(parents=True, exist_ok=True)
            _put(fd, ".toolkit_manifest.yml", 'source: "unicef-drp/cso-toolkit"\n'
                                              f'pulled_version: "{pin}"\nvendored:\n  - a.R\n')
        state.configure(dwFunct=str(d / name))

    def run(result: bool, **kw) -> dict:
        r, w = _warned(lambda: m.cso_toolkit_check(**kw))
        hit = [re.search(r"different cso-toolkit releases: (.*)\.\n", t) for t in w]
        pins = [h.group(1) for h in hit if h]
        out = {"pins_warning": pins[0] if pins else None}
        if result:
            keep = ("source", "pinned_version", "upstream_version", "updates_available",
                    "target_version", "target_source", "behind_target")
            out = {"result": {k: r[k] for k in keep}, **out}
        return out

    try:
        folders("own", {"R": "v0.9.1", "python": "v0.9.1", "stata": "v0.9.1"})
        res = {"own_folder": run(True, target_version="v0.9.1")}
        folders("flat", {"": "v0.10.0", "R": "v0.9.1", "python": "v0.9.1", "stata": "v0.9.1"})
        res["flat_first"] = run(True, target_version="v0.10.0")
        folders("differ", {"R": "v0.9.1", "python": "v0.10.0", "stata": "v0.9.1"})
        res["pins_differ"] = run(False)
        folders("inrepo", {"R": "inrepo", "python": "v0.10.0", "stata": "inrepo"})
        res["inrepo_left_out"] = run(False)
        out_json(res, cid)
    finally:
        state.configure(dwFunct=None)
        plain()


def script_rules(cid: str) -> None:
    case = _case(cid)
    d = _fresh(cid).resolve()
    for rel, lines in case["scripts"]["python"].items():
        _put(d, rel, "\n".join(lines) + "\n")
    neutral = {v["python"]: k for k, v in case["rules"].items()}
    custom = [dict(case["custom_rule"]), dict(case["custom_rule_raw"])]

    def rows(df) -> list:
        out = []
        for f, ln, rule, fam in zip(df["file"], df["line"], df["rule"], df["family"]):
            rel = Path(f).resolve().relative_to(d).as_posix() if Path(f).is_absolute() \
                else Path(f).as_posix()
            rel = rel.rsplit(".", 1)[0]          # bad.py and bad.R are both "bad"
            out.append([rel, int(ln), neutral.get(rule, "unmapped:" + rule), fam])
        return sorted(out)

    every = m.dw_test_scripts(str(d), verbose=False)
    style = m.dw_test_scripts(str(d / "style"), custom_rules=custom, error_on_violation=True,
                           verbose=False)
    fail = _refused(lambda: m.dw_test_scripts(str(d), error_on_violation=True, verbose=False))
    counts = []
    try:
        m.dw_test_scripts(str(d), custom_rules=custom, error_on_violation=True, verbose=False)
    except RuntimeError as e:
        counts = [int(x) for x in
                  re.search(r"(\d+) io/api violation\(s\) across (\d+) file\(s\)", str(e)).groups()]
    miss = _refused(lambda: m.dw_test_scripts(str(d / "absent"), verbose=False))
    clean = m.dw_test_scripts(str(d / "clean.py"), verbose=False)
    out_json({
        "all": rows(every),
        "not_recursive": rows(m.dw_test_scripts(str(d), recursive=False, verbose=False)),
        "one_file": [r[1:] for r in rows(m.dw_test_scripts(str(d / "sub" / "other.py"),
                                                         verbose=False))],
        "custom": [r[1:] for r in rows(m.dw_test_scripts(str(d / "bad.py"), custom_rules=custom,
                                                       verbose=False))],
        # error_on_violation=True, but a style rule never fails the audit
        "style_only_passes": rows(style),
        "audit_fails": fail["refused"], "audit_fails_envelope": fail["envelope"],
        "audit_counts": counts,
        "missing_refused": miss["refused"], "missing_envelope": miss["envelope"],
        "clean_rows": len(clean), "columns": list(clean.columns),
    }, cid)


def _md_report(p: Path) -> dict:
    lines = p.read_text(encoding="utf-8").splitlines()
    pre = [ln for ln in lines if ln.startswith("- **")
           and not ln.startswith(("- **Date and Time**", "- **User**"))]
    heads = [ln for ln in lines if ln.startswith("#")]

    def table(heading: str) -> list:
        if heading not in lines:
            return []
        i = lines.index(heading) + 1
        out = []
        while i < len(lines) and not lines[i].startswith("#"):
            if lines[i].startswith("| "):
                out.append([c.strip() for c in lines[i].strip().strip("|").split(" | ")])
            i += 1
        return out

    var = table("## Variable Details Preamble")
    summaries = {}
    for h in heads:
        if h.startswith("## Summary by "):
            t = table(h)
            summaries[h[len("## Summary by "):]] = {"header": t[0], "keys": [r[0] for r in t[1:]],
                                                    "rows": t[1:]}
    return {"preamble": pre, "headings": heads, "variable_header": var[0] if var else [],
            "variables": [r[:2] for r in var[1:]],
            "unique_cases": {r[0]: r[2] for r in var[1:]},
            "variable_rows": var[1:], "summaries": summaries}


def markdown_report(cid: str) -> None:
    d = _fresh(cid).resolve()
    src, out = d / "in", d / "out"
    src.mkdir()
    shutil.copy(fx("report_input.csv"), src / "report_input.csv")
    _put(src, "second.csv", "k,v\nx,1\n")
    _put(src, "notes.txt", "not a csv\n")
    cols = ("REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE")
    import contextlib
    import io
    with contextlib.redirect_stdout(io.StringIO()):
        m.dw_process_all_csv_files(str(src), *cols, output_path=str(out))
        miss = _refused(lambda: m.dw_generate_markdown_report(str(src / "absent.csv"), *cols,
                                                           output_path=str(out)))
    rep = _md_report(out / "report_input.md")
    sec = _md_report(out / "second.md")
    out_json({"reports": sorted(p.name for p in out.iterdir()), "report": rep,
              "second": {"preamble": sec["preamble"], "headings": sec["headings"],
                         "variables": sec["variables"]},
              "missing_refused": miss["refused"], "missing_envelope": miss["envelope"]}, cid)


def markdown_report_noise(cid: str) -> None:
    d = _fresh(cid).resolve()
    shutil.copy(fx("report_noise.csv"), d / "report_noise.csv")
    import contextlib
    import io
    with contextlib.redirect_stdout(io.StringIO()):
        m.dw_generate_markdown_report(str(d / "report_noise.csv"), "REF_AREA", "TIME_PERIOD",
                                   "INDICATOR", "OBS_VALUE", output_path=str(d))
    rep = _md_report(d / "report_noise.md")
    out_json({"variable_rows": rep["variable_rows"], "summaries": rep["summaries"]}, cid)


def _toolkit_clone(case: dict, d: Path) -> Path:
    """A git clone with r/DESCRIPTION and stub helpers, tagged: the same commit in every driver."""
    import subprocess
    c = case["clone"]
    cl = d / "clone"
    for f in c["files"]:
        _put(cl, f"r/R/{f}", c["stub"].format(file=f, tag=c["tag"]))
    _put(cl, "r/DESCRIPTION", c["description"])
    env = dict(os.environ, GIT_AUTHOR_DATE=c["date"], GIT_COMMITTER_DATE=c["date"])
    for args in (["init", "--quiet"], ["add", "--", "r"], ["commit", "--quiet", "-m", "stubs"],
                 ["tag", c["tag"]]):
        res = subprocess.run(["git", "-C", str(cl), "-c", "user.name=certify",
                              "-c", "user.email=certify@example.org", "-c", "core.autocrlf=false",
                              "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false", *args],
                             env=env, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"git {' '.join(args)}: {res.stderr}")
    return cl


def _certify_user():
    old = {k: os.environ.get(k) for k in ("USERNAME", "USER", "CSO_TOOLKIT_ROOT")}
    os.environ.update(USERNAME="certify", USER="certify")
    os.environ.pop("CSO_TOOLKIT_ROOT", None)

    def restore():
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
    return restore


def project_scaffold(cid: str) -> None:
    case = _case(cid)
    d = _fresh(cid).resolve()
    restore = _certify_user()
    plain()
    try:
        cl = _toolkit_clone(case, d)
        rows = []
        for kind, fn in (("research", m.create_research_project),
                         ("official-stats", m.create_official_stats_project)):
            root = d / kind / "certproj"
            res = fn(root, "multi-producer", members=["ann", "bob"], title="A Title",
                     vendor=True, toolkit_source=cl, workflows=True)
            for rel, status in zip(res["path"], res["status"]):
                rows.append({"kind": kind, "path": rel, "status": status,
                             "sha256": hashlib.sha256((root / rel).read_bytes()).hexdigest()})
        out_csv(pd.DataFrame(rows, columns=["kind", "path", "status", "sha256"]), cid)
    finally:
        restore()
        plain()


def _no_files(p: Path) -> bool:
    return not p.exists() or not any(x.is_file() for x in p.rglob("*"))


def project_scaffold_guards(cid: str) -> None:
    case = _case(cid)
    d = _fresh(cid).resolve()
    restore = _certify_user()
    plain()
    try:
        cl = _toolkit_clone(case, d)
        f = m.create_research_project
        root = d / "certproj"
        no_model = _refused(lambda: f(root, None))
        bad_model = _refused(lambda: f(root, "solo"))
        nothing_written = _no_files(root)
        first = f(root, "single-producer")
        second = f(root, "single-producer")
        (root / "README.md").write_bytes(b"# edited by hand\n")
        (root / "CONTRIBUTING.md").unlink()
        conflict = _refused(lambda: f(root, "single-producer"))
        stopped_before_writing = not (root / "CONTRIBUTING.md").exists()
        over = f(root, "single-producer", overwrite=True)
        st = dict(zip(over["path"], over["status"]))
        o = m.create_official_stats_project
        (d / "not_a_clone").mkdir()
        no_clone = _refused(lambda: o(d / "oc1", "single-producer", vendor=True,
                                      toolkit_source=d / "not_a_clone"))
        no_tag = _refused(lambda: o(d / "oc2", "single-producer", vendor=True, toolkit_source=cl,
                                    toolkit_version="v0.0.1"))
        out_json({
            "no_model_refused": no_model["refused"], "no_model_envelope": no_model["envelope"],
            "bad_model_refused": bad_model["refused"], "bad_model_envelope": bad_model["envelope"],
            "refusals_wrote_nothing": nothing_written,
            "first_all_written": set(first["status"]) == {"written"},
            "second_all_unchanged": set(second["status"]) == {"unchanged"},
            "same_files_both_runs": list(first["path"]) == list(second["path"]),
            "conflict_refused": conflict["refused"], "conflict_envelope": conflict["envelope"],
            "conflict_stopped_before_writing": stopped_before_writing,
            "overwrite_readme": st.get("README.md"), "overwrite_contributing": st.get("CONTRIBUTING.md"),
            "overwrite_others_unchanged": {s for p, s in st.items()
                                           if p not in ("README.md", "CONTRIBUTING.md")} == {"unchanged"},
            "vendor_not_a_clone_refused": no_clone["refused"],
            "vendor_not_a_clone_envelope": no_clone["envelope"],
            "vendor_no_tag_refused": no_tag["refused"], "vendor_no_tag_envelope": no_tag["envelope"],
            "vendor_refusals_wrote_nothing": _no_files(d / "oc1") and _no_files(d / "oc2"),
        }, cid)
    finally:
        restore()
        plain()


def sector_scripts(cid: str) -> None:
    import re
    d = _fresh(cid).resolve()
    plain()

    def info(path: str, under: Path, name: str) -> dict:
        p = Path(path)
        text = p.read_text(encoding="utf-8")
        calls = re.findall(r"(?:file\.path|Path)\(projectFolder, ([^)]*)\)", text)
        try:
            compile(text, str(p), "exec")
            parses = True
        except SyntaxError:
            parses = False
        return {"path": p.resolve().relative_to(under.resolve()).with_suffix("").as_posix(),
                "exists": p.is_file(),
                "input": re.findall(r"[\"']([^\"']*)[\"']", calls[0]) if calls else None,
                "output": re.findall(r"[\"']([^\"']*)[\"']", calls[1]) if len(calls) > 1 else None,
                "names_sector": f"{name} Run Script" in text,
                "parses": parses}

    import contextlib
    import io
    with contextlib.redirect_stdout(io.StringIO()):
        dw = m.create_dw_sector_script("Water and Sanitation", "ws", project_root=d / "dw")
        first = info(dw, d / "dw", "Water and Sanitation")
        again = _refused(lambda: m.create_dw_sector_script("Water and Sanitation", "ws",
                                                           project_root=d / "dw"))
        # A hand edit, so the checks below prove overwrite=True rewrote the script.
        Path(dw).write_bytes(b"# edited by hand\n")
        over = m.create_dw_sector_script("Water and Sanitation", "ws", project_root=d / "dw",
                                         overwrite=True)
        gen = m.dw_create_sector_script("Nutrition", "nt", base_dir=d / "gen")
        custom = m.dw_create_sector_script("Nutrition", "nt", base_dir=d / "custom",
                                        input_subpath=["in", "raw"], output_subpath=["out"])
    out_json({"dw": first, "exists_refused": again["refused"],
              "exists_envelope": again["envelope"], "overwrite_same_path": Path(over) == Path(dw),
              "overwritten": info(over, d / "dw", "Water and Sanitation"),
              "overwrite_replaced_the_edit": "# edited by hand" not in Path(over).read_text(encoding="utf-8"),
              "generic": info(gen, d / "gen", "Nutrition"), "custom": info(custom, d / "custom", "Nutrition")}, cid)


def api_inventory(cid: str) -> None:
    d = _fresh(cid)
    for rel, text in (("un/un.csv.v2.csv", "a\n1\n"), ("un/rates.pkl_2024.csv", "a\n22\n"),
                      ("un/.gitkeep", ""), ("wb/pop.csv", "a\n333\n"),
                      ("wb/pop.csv.provenance.json",
                       '{"metadata": {"fetched_at": "2026-01-02T03:04:05+0000"}}'),
                      ("wb/old.csv", "a\n4444\n"),
                      ("wb/old.csv.provenance.json", '{"written_at": "2025-06-07T08:09:10+0000"}')):
        _put(d / "_apis", rel, text)

    def rows(x: pd.DataFrame) -> list:
        if not len(x):
            return []
        x = x.sort_values(["api", "fetch_key"])
        return [{"api": r.api, "fetch_key": r.fetch_key, "ext": r.ext,
                 "size_bytes": int(r.size_bytes),
                 "fetched_at": None if pd.isna(r.fetched_at) else r.fetched_at,
                 "reads_back": len(m.dw_api_fetch(r.api, r.fetch_key, ext=r.ext)) == 1}
                for r in x.itertuples(index=False)]

    plain()
    try:
        unset = m.dw_api_inventory()
        state.configure(teamsRawDataCanonical=str(d), teamsRawData=str(d))
        inv = m.dw_api_inventory()
        out_json({"all": rows(inv), "columns": list(inv.columns),
                  "wb_only": sorted(m.dw_api_inventory("wb")["fetch_key"]),
                  "unknown_api_rows": len(m.dw_api_inventory("absent")),
                  "unset_root_rows": len(unset)}, cid)
    finally:
        state.configure(teamsRawDataCanonical=None, teamsRawData=None)
        plain()


def pop_from_cache(cid: str) -> None:
    d = _fresh(cid)
    (d / "_apis" / "wb").mkdir(parents=True)
    shutil.copyfile(fx("wb_population_cache.csv"),
                    d / "_apis" / "wb" / "wb_population_sp_pop_totl.csv")
    plain()
    try:
        state.configure(teamsRawDataCanonical=str(d), teamsRawData=str(d), dw_mode="reviewer",
                        dw_apis_allowed=False)
        calls = {"latest": {}, "year_2020": {"year": 2020},
                 "years_2019_2022": {"year": [2019, 2022]},
                 "countries_aaa_ccc": {"countries": ["AAA", "CCC"]},
                 "bbb_2021": {"countries": "BBB", "year": 2021}}
        parts = []
        for k, kw in calls.items():
            x = m.dw_pop(source="wb", verbose=False, **kw)
            if len(x):
                parts.append(x.assign(call=k)[["call", "REF_AREA", "TIME_PERIOD", "OBS_VALUE"]])
        out_csv(pd.concat(parts, ignore_index=True), cid)
    finally:
        state.configure(teamsRawDataCanonical=None, teamsRawData=None)
        plain()


def pop_un(cid: str) -> None:
    d = _fresh(cid)
    (d / "_apis" / "csv").mkdir(parents=True)
    (d / "_apis" / "un_wpp").mkdir(parents=True)
    for f in ("total", "total_by_sex", "age_2023", "age_2025"):
        shutil.copyfile(fx(f"un_population_{f}.csv"), d / "_apis" / "csv" / f"un_population_{f}.csv")
    shutil.copyfile(fx("un_population_scenarios.csv"), d / "_apis" / "un_wpp" / "un_population_scenarios.csv")
    plain()
    both = ["estimate", "projection"]
    calls = {
        "default": {},
        "projection": {"year": 2025, "type": "projection"},
        "series": {"year": range(2021, 2026), "type": both, "countries": "AAA"},
        "sex": {"source": "un", "year": 2023, "sex": ["F", "M", "_T"], "countries": ["AAA", "BBB"]},
        "age": {"source": "un", "year": 2023, "age": ["0-4", "15-49", "65+", "100+", "5"]},
        "age_projection": {"source": "un", "year": [2023, 2025], "type": both, "age": "6-11", "sex": "F", "countries": ["CCC", "BBB"]},
        "scenarios": {"source": "un", "year": [2023, 2025], "type": both,
                      "scenario": ["high", "medium", "accelerated_abr_decline_recovery"]},
        "scenario_sex": {"source": "un", "year": 2024, "type": "projection", "scenario": "low", "sex": ["F", "M"], "countries": "AAA"},
    }
    stops = {
        "needs_projection": {"year": 2025}, "past_projection": {"year": 2022, "type": "projection"},
        "no_year": {"type": "projection"}, "scenario_alone": {"scenario": "medium"},
        "scenario_unknown": {"year": 2025, "type": "projection", "scenario": "middle"},
        "scenario_age": {"year": 2025, "type": "projection", "scenario": "high", "age": "5"},
        "wb_age": {"source": "wb", "age": "5"}, "wb_projection": {"source": "wb", "year": 2025, "type": "projection"},
        "un_indicator": {"indicator": "SP.POP.TOTL"}, "un_year": {"year": 2200}, "age_wrong": {"age": "5-200"},
        "sex_wrong": {"sex": "X"}, "type_wrong": {"type": "actual"}, "source_wrong": {"source": "who"},
    }
    try:
        state.configure(teamsRawDataCanonical=str(d), teamsRawData=str(d), dw_mode="reviewer", dw_apis_allowed=False)
        out = {}
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            for k, kw in calls.items():
                m.dw_warnings(clear=True)
                x = m.dw_pop(verbose=False, **kw)
                said = m.dw_warnings(clear=True)
                said = said[said["code"].str.startswith("POP_")]
                out[k] = {"cells": _cells(x), "codes": sorted(said["code"]),
                          "said": sorted(said.loc[said["code"] != "POP_SOURCE_DEFAULT", "message"]),
                          "defaults": x.attrs["dw_pop_options"]["defaults"]}
            out["stops"] = {k: _refused(lambda kw=kw: m.dw_pop(verbose=False, **kw)) for k, kw in stops.items()}
        out_json(out, cid)
    finally:
        state.configure(teamsRawDataCanonical=None, teamsRawData=None)
        plain()


def _cert_ref(ch: str) -> str:
    """A made-up full commit hash: one hexadecimal character, forty times."""
    return ch * 40


def _cert_region_release(d: Path, ref: str, frame: pd.DataFrame, record: bool = True) -> None:
    """Freeze a synthetic release under <d>/_frozen, where dw_groupings() reads commit `ref`.

    `record=False` leaves out the provenance record that a release other than
    the toolkit's default is checked against.
    """
    p = (d / "_frozen" / "raw.githubusercontent.com" / "unicef-drp"
         / "Country-and-Region-Metadata-API-DB" / ref / "country_region.csv")
    p.parent.mkdir(parents=True)
    frame.to_csv(p, index=False, encoding="utf-8", lineterminator="\n")
    if record:
        Path(f"{p}.provenance.json").write_text(
            json.dumps({"sha256": hashlib.sha256(p.read_bytes()).hexdigest()}), encoding="utf-8")


def _refused(call) -> dict:
    try:
        call()
    except Exception as e:  # noqa: BLE001
        return {"refused": True, "envelope": is_envelope(e)}
    return {"refused": False, "envelope": False}


def _num15(x: float) -> float:
    """A number as R's JSON writer gives it: 15 significant digits."""
    return float(f"{x:.15g}")


def region_map(cid: str) -> None:
    d = _fresh(cid).resolve()
    _cert_region_release(d, _cert_ref("c"), pd.DataFrame({
        "is_latest": ["True"] * 10 + ["False"],
        "unicef_root_code": ["AU_AFRICA"] * 4 + ["UNSDG_REGION_GLOBAL"] * 7,
        "unicef_aggregate_code": ["AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA",
                                  "AU_EASTERN_AFRICA", "UNSDG_OCEANIA", "UNSDG_OCEANIA", "UNSDG_OCEANIA",
                                  "UNSDG_AUSTRALIANEWZEALAND", "UNSDG_AUSTRALIANEWZEALAND",
                                  "UNSDG_OCEANIA", "UNSDG_OCEANIA"],
        "country_iso3": ["DZA", "EGY", "", "KEN", "AUS", "NZL", "FJI", "AUS", "NZL", "FJI", "FRA"],
        "native_aggregate_name": "",
        "native_country_name": ["Algeria", "Egypt", "Sahrawi Republic", "Kenya", "Australia",
                                "New Zealand", "Fiji", "AUSTRALIA (source B)", "New Zealand", "Fiji",
                                "France"],
        "unicef_country_name": ["Algeria", "Egypt", "", "Kenya", "Australia", "New Zealand", "", "",
                                "New Zealand", "", "France"],
    }))
    _cert_region_release(d, _cert_ref("b"), pd.DataFrame({"iso": ["AAA"], "area": ["R1"]}))
    _cert_region_release(d, _cert_ref("d"), pd.DataFrame({
        "is_latest": ["True"], "unicef_root_code": ["G"], "unicef_aggregate_code": ["R1"],
        "country_iso3": ["AAA"], "native_aggregate_name": [""], "native_country_name": [""],
        "unicef_country_name": [""]}), record=False)

    def pairs(x: pd.DataFrame) -> list:
        return [f"{g} {r}" for g, r in zip(x["GROUP"], x["REF_AREA"])]

    plain()
    try:
        state.configure(dw_mode="reviewer", dw_frozen_root=str(d / "_frozen"),
                        dw_grouping_ref=_cert_ref("c"))
        q = lambda *a, **k: m.dw_groupings(*a, verbose=False, **k)   # noqa: E731
        x = q()
        out_json({
            "columns": list(x.columns),
            "pairs": pairs(x),
            "groupings": list(dict.fromkeys(x["GROUPING"])),
            "derived": pairs(x[x["derived"]]),
            "country_names": list(dict.fromkeys(f"{a}={n}" for a, n in zip(x["REF_AREA"], x["REF_AREA_NAME"]))),
            "as_released": pairs(q(derive=False)),
            "one_grouping": pairs(q("AU_AFRICA")),
            "unknown_grouping": _refused(lambda: q("NO_SUCH_GROUPING")),
            "file_without_columns": _refused(lambda: q(ref=_cert_ref("b"))),
            "not_frozen_in_reviewer_mode": _refused(lambda: q(ref=_cert_ref("0"))),
            "file_without_provenance_record": _refused(lambda: q(ref=_cert_ref("d"))),
            "ref_not_a_full_commit_hash": _refused(lambda: q(ref="main")),
        }, cid)
    finally:
        state.configure(dw_frozen_root=None, dw_grouping_ref=None)
        plain()


def region_map_live(cid: str) -> None:
    """Live: the toolkit's default release, fetched from GitHub into an empty store.

    Outside reviewer mode, dw_groupings() fetches it, checks its SHA-256 and
    freezes it. Needs the network and read access to the private release repository.
    """
    d = _fresh(cid).resolve()
    groupings = importlib.import_module("cso_toolkit.dw_groupings")
    plain()
    try:
        state.configure(dw_frozen_root=str(d / "_frozen"), dw_grouping_ref=None)
        x = m.dw_groupings(verbose=False)
        frozen = (d / "_frozen" / "raw.githubusercontent.com" / "unicef-drp"
                  / "Country-and-Region-Metadata-API-DB" / groupings._DEFAULT_REF / "country_region.csv")
        if not frozen.is_file():
            raise RuntimeError(f"region_map_live: dw_groupings() returned without freezing the release at {frozen}")
        x = x.assign(derived=x["derived"].astype(int))
        out_csv(x[["GROUPING", "GROUP", "GROUP_NAME", "REF_AREA", "REF_AREA_NAME", "derived"]], cid)
    finally:
        state.configure(dw_frozen_root=None, dw_grouping_ref=None)
        plain()


def region_fetch_commit_check(cid: str) -> None:
    """The fetch checks the file against its commit (#528), without the network.

    The download and GitHub's answer for the file's git blob id are stand-ins,
    and one made-up commit is recorded for the session.
    """
    d = _fresh(cid).resolve()
    g = importlib.import_module("cso_toolkit.dw_groupings")
    data = ("is_latest,unicef_root_code,unicef_aggregate_code,country_iso3,native_aggregate_name,native_country_name,unicef_country_name\n"
            "True,G,R1,AAA,,,\n" "True,G,R1,BBB,,,\n").encode()
    answer = {"blob": None}

    def download(ref, dest):
        Path(dest).write_bytes(data)
        return True

    def fetch(ref, remote):
        answer["blob"] = remote
        path = (d / "_frozen" / "raw.githubusercontent.com" / "unicef-drp"
                / "Country-and-Region-Metadata-API-DB" / ref / "country_region.csv")
        r = _refused(lambda: m.dw_groupings(ref=ref, verbose=False))
        prov = path.parent / (path.name + ".provenance.json")
        blob = json.loads(prov.read_text(encoding="utf-8")).get("git_blob") if prov.is_file() else None
        return {**r, "frozen": path.is_file(), "git_blob": blob or ""}

    saved = (g._download, g._remote_blob)
    g._download, g._remote_blob = download, (lambda ref: answer["blob"])
    g._RELEASES[_cert_ref("7")] = {
        "date": "2026-01-01", "sha256": "996f804053e71f56d8d62b673efccd4bd41ce6bb822781da66b109974d9c533e"}
    plain()
    try:
        state.configure(dw_mode="producer", dw_frozen_root=str(d / "_frozen"), dw_grouping_ref=None)
        out_json({
            "blob_matches": fetch(_cert_ref("9"), "0c23cfa0c356dc487f36b17370172c1795663f4b"),
            "blob_differs": fetch(_cert_ref("8"), "0" * 40),
            "no_blob_recorded_release": fetch(_cert_ref("7"), None),
            "no_blob_other_commit": fetch(_cert_ref("6"), None),
        }, cid)
    finally:
        g._download, g._remote_blob = saved
        g._RELEASES.pop(_cert_ref("7"), None)
        state.configure(dw_frozen_root=None, dw_grouping_ref=None)
        plain()


def regions_append(cid: str) -> None:
    d = _fresh(cid).resolve()
    (d / "_apis" / "csv").mkdir(parents=True)
    shutil.copyfile(fx("un_population_total.csv"), d / "_apis" / "csv" / "un_population_total.csv")
    _cert_region_release(d, _cert_ref("c"), pd.DataFrame({
        "is_latest": "True", "unicef_root_code": "G", "unicef_aggregate_code": ["R1", "R1", "R2", ""],
        "country_iso3": ["AAA", "BBB", "CCC", "EEE"], "native_aggregate_name": "",
        "native_country_name": "", "unicef_country_name": ""}))
    _cert_region_release(d, _cert_ref("b"), pd.DataFrame({"iso": ["AAA"], "area": ["R1"]}))
    x = pd.DataFrame({"INDICATOR": "X", "TIME_PERIOD": 2020, "REF_AREA": ["AAA", "BBB", "CCC", "DDD"],
                      "value": [10.0, 20.0, 30.0, 40.0], "w": [1.0, 3.0, 2.0, 5.0]})

    def regional(out: pd.DataFrame) -> dict:
        r = out[~out["REF_AREA"].isin(x["REF_AREA"])].sort_values("REF_AREA")
        return {"areas": list(r["REF_AREA"]), "value": [_num15(v) for v in r["value"]]}

    q = lambda *a, **k: m.dw_aggregate_groupings(*a, verbose=False, **k)   # noqa: E731
    plain()
    try:
        state.configure(teamsRawDataCanonical=str(d), teamsRawData=str(d), dw_mode="reviewer",
                        dw_apis_allowed=False, dw_frozen_root=str(d / "_frozen"),
                        dw_grouping_ref=_cert_ref("c"))
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            by_w = q(x, value="value", weight="w")
        warned = next((str(w.message) for w in caught if "dw_aggregate_groupings" in str(w.message)), None)
        # 2021: AAA has 110 and BBB 55.  2025 is a projection, which the call has
        # to ask for; a series over both asks for both.
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            def note() -> str:
                w = m.dw_warnings(clear=True)
                return "".join(w.loc[w["code"] == "POP_OPTIONS", "message"])

            note()
            late = q(x.assign(TIME_PERIOD=2025), value="value", pop_type="projection")
            notes = {"2025": note()}
            series = q(pd.concat([x.assign(TIME_PERIOD=2023), x.assign(TIME_PERIOD=2025)], ignore_index=True),
                       value="value", by="INDICATOR", pop_type=["estimate", "projection"])
            notes["series"] = note()
            by_pop = q(x.assign(TIME_PERIOD=2021), value="value")
            notes["2021"] = note()
            one = q(x, value="value", weight="w", groupings="G")
        kept = by_w.iloc[:len(x)][list(x.columns)].reset_index(drop=True)
        out_json({
            "weight_column": regional(by_w),
            "population_2025": regional(late),
            "population_series": regional(series),
            "projection_not_asked_for": _refused(lambda: q(x.assign(TIME_PERIOD=2025), value="value")),
            "estimate_not_asked_for": _refused(
                lambda: q(x.assign(TIME_PERIOD=2021), value="value", pop_type="projection")),
            "notes": notes,
            "population": regional(by_pop),
            "rows": len(by_w),
            "country_rows_kept": bool(kept.equals(x)),
            "columns_include_input": all(c in by_w.columns for c in x.columns),
            "unmapped_warning_envelope": warned is not None and warned.startswith("[cso_toolkit.dw_aggregate_groupings]"),
            "unmapped_warning_names_ddd": warned is not None and "DDD" in warned,
            "missing_column": _refused(lambda: q(x[["REF_AREA", "value"]], value="value")),
            "reserved_value_name": _refused(lambda: q(x.assign(Aggregate=x["value"]), value="Aggregate", weight="w")),
            "missing_weight_column": _refused(lambda: q(x, value="value", weight="absent")),
            "release_without_columns": _refused(lambda: q(x, value="value", weight="w", ref=_cert_ref("b"))),
            "one_grouping": regional(one),
        }, cid)
    finally:
        state.configure(teamsRawDataCanonical=None, teamsRawData=None, dw_frozen_root=None,
                        dw_grouping_ref=None)
        plain()


def regions_not_a_frame(cid: str) -> None:
    _fresh(cid)
    out_json({"not_a_frame": _refused(
        lambda: m.dw_aggregate_groupings({"a": 1}, value="value", verbose=False))}, cid)


def removed_names_scan(cid: str) -> None:
    import subprocess
    from cso_toolkit.cso_toolkit_sync import _cso_removed_body, _cso_removed_calls, _cso_tag
    inp = _case(cid)["input"]
    # Outside any repository (the work folder may be in one): a new git
    # repository, and a plain folder.
    base = Path(tempfile.mkdtemp(prefix="cert_scan_"))
    try:
        def write_files(root: Path) -> None:
            for rel, text in inp["files"].items():
                p = root / rel
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(text.encode("utf-8"))
        g, plain = base / "git", base / "plain"
        write_files(g)
        write_files(plain)
        subprocess.run(["git", "-C", str(g), "init", "--quiet"], capture_output=True)

        def scan(root, frm=inp["from"], to=inp["to"]):
            return _cso_removed_calls(root, inp["removed"], frm, to, inp["exclude"])
        rc = scan(g)
        past = scan(g, frm=inp["to"])
        tag = _cso_tag(inp["to"])
        found = {c["old"] for c in rc["calls"]}
        later = [c["old"] for c in scan(g, to="v0.21.0")["calls"]]
        out_json({
            "calls": rc["calls"],
            "own": rc["own"],
            "outside_git_files": sorted({c["file"] for c in scan(plain)["calls"]}),
            "already_past_count": len(past["calls"]),
            "before_removal_count": len(scan(g, to="v0.19.9")["calls"]),
            "not_a_version_count": len(scan(g, frm="inrepo")["calls"]),
            "later_release_new": [o for o in dict.fromkeys(later) if o not in found],
            "body": _cso_removed_body(rc, tag),
            "body_no_calls": _cso_removed_body(past, tag),
            "body_no_list": _cso_removed_body(None, tag),
        }, cid)
    finally:
        shutil.rmtree(base, ignore_errors=True)


def download_raw(cid: str) -> None:
    """The files of fixtures/download, read through file:// addresses: a first
    download, the same again, a corrected file without and with replace, a
    file cut short, and a reviewer's download into a sandbox."""
    d = work / cid
    shutil.rmtree(d, ignore_errors=True)
    teams, z, sb = d / "teams", d / "z", d / "sandbox"
    for r in (teams, z, sb):
        (r / "raw").mkdir(parents=True)
    roots = dict(teamsFolder=str(teams), teamsFolderCanonical=str(teams),
                 teamsRawData=str(teams / "raw"), teamsRawDataCanonical=str(teams / "raw"),
                 dwZDrive=str(z), dw_z_available=True, dw_url_allowlist=["^file://"])
    state.configure(dw_mode="producer", dw_records_dir=None, **roots)
    site = (fix_dir / "download").as_uri()
    rows = []

    def sha(p: Path) -> str:
        return hashlib.sha256(p.read_bytes()).hexdigest()

    def add(step: str, res, rel: str) -> None:
        # What the call returned (None when it stopped), and what is in the
        # raw data folder and on Z: after it.
        at = Path(state._get("teamsRawData")) / rel
        side = Path(str(at) + ".provenance.json")
        zf = z / "raw" / rel
        dep = None if res is None else res["same_as_deposit"]
        rows.append({
            "step": step, "status": "refused" if res is None else res["status"],
            "bytes": None if res is None else int(res["bytes"]),
            "sha256": None if res is None else res["sha256"],
            "same_as_deposit": None if dep is None or pd.isna(dep) else str(bool(dep)).lower(),
            "downloads": (len(json.loads(side.read_text(encoding="utf-8"))["metadata"]["downloads"])
                          if side.exists() else None),
            "z_copy": str(at.exists() and zf.exists() and sha(at) == sha(zf)).lower()})

    def attempt(url: str, rel: str):
        try:
            return m.dw_download_raw(url, rel).iloc[0]
        except OSError:
            return None

    try:
        rel = "census/2024/population.csv.gz"
        for step in ("first", "again"):
            add(step, m.dw_download_raw(f"{site}/population.csv.gz", rel, vintage="2024").iloc[0], rel)
        add("corrected", attempt(f"{site}/population_corrected.csv.gz", rel), rel)
        add("cut_short", attempt(f"{site}/cut_short.csv.gz", "census/2024/cut_short.csv.gz"),
            "census/2024/cut_short.csv.gz")
        for step in ("members", "members_cut_short"):
            to = f"census/2024/two_{step}.csv.gz"
            add(step, attempt(f"{site}/two_{step}.csv.gz", to), to)
        files = pd.DataFrame({"key": ["population", "codes"],
                              "url": [f"{site}/population_corrected.csv.gz", f"{site}/codes.zip"],
                              "rel_path": [rel, "census/2024/codes.zip"]})
        got = m.dw_download_files(files, sector="census", vintage="2024", overwrite=["population"])
        for _, r in got.iterrows():
            add("list_" + r["key"], r, r["file"])
        state.configure(dw_mode="reviewer", teamsRawData=str(sb / "raw"))
        add("reviewer", m.dw_download_raw(f"{site}/population.csv.gz", rel).iloc[0], rel)
    finally:
        state.configure(**{k: None for k in roots})
        plain()
    out = pd.DataFrame(rows)
    for c in ("bytes", "downloads"):
        out[c] = out[c].astype("Int64")
    out_csv(out, cid)


def download_kept(cid: str) -> None:
    """A download that replaces a file keeps it (#601): see the case's notes."""
    d = work / cid
    shutil.rmtree(d, ignore_errors=True)
    raw, z = d / "teams" / "raw", d / "z" / "raw"
    old = (fix_dir / "download" / "population.csv.gz").read_bytes()
    new = (fix_dir / "download" / "population_corrected.csv.gz").read_bytes()
    url = (fix_dir / "download" / "population_corrected.csv.gz").as_uri()
    sha = hashlib.sha256(old).hexdigest()

    def place(rel: str, record: bool = True, blocked: Optional[Path] = None) -> str:
        for root in (raw, z):
            (root / rel).parent.mkdir(parents=True, exist_ok=True)
            (root / rel).write_bytes(old)
            if record:
                Path(f"{root / rel}.provenance.json").write_text(json.dumps(
                    {"sha256": sha, "user": "ana", "metadata": {"fetched_at": "2026-12-01T05:31:00Z", "downloads": []}}),
                    encoding="utf-8")
        if blocked is not None:
            ((blocked / rel).parent / "_superseded").write_text("x", encoding="utf-8")
        return rel

    def step(rel: str, **kw):
        m.dw_warnings(clear=True)
        try:
            status = m.dw_download_raw(url, rel, **kw)["status"].iloc[0]
        except OSError:
            return "refused", "refused"
        got = list(m.dw_warnings(clear=True)["code"])
        return status, got[-1] if got else "silent"

    plain()
    try:
        state.configure(dw_mode="producer", dw_records_dir=None, teamsFolder=str(d / "teams"), teamsFolderCanonical=str(d / "teams"),
                        teamsRawData=str(raw), teamsRawDataCanonical=str(raw), dwZDrive=str(d / "z"),
                        dw_z_available=True, dw_url_allowlist=["^file://"])
        rel = place("census/2024/population.csv.gz")
        code = step(rel, overwrite=True)[1]
        kept = (raw / rel).parent / "_superseded"
        names = sorted(p.name for p in kept.iterdir())
        last = json.loads(Path(f"{raw / rel}.provenance.json").read_text(encoding="utf-8"))["metadata"]["downloads"][-1]
        res = {"code": code, "kept": names,
               "kept_on_z": sorted(p.name for p in ((z / rel).parent / "_superseded").iterdir()) == names,
               "same_bytes": (kept / names[0]).read_bytes() == old,
               "kept_record_user": json.loads((kept / names[1]).read_text(encoding="utf-8"))["user"],
               "record_names_it": last["replaced_sha256"] == sha and last["kept_as"] == f"_superseded/{names[0]}",
               "replaced": (raw / rel).read_bytes() == new and (z / rel).read_bytes() == new,
               "same_again": step(rel)[1], "kept_after_same": len(list(kept.iterdir()))}
        step(place("hand/a.csv.gz", record=False), overwrite=True)
        names = [p.name for p in (raw / "hand" / "_superseded").iterdir()]
        res["by_hand_kept"] = len(names)
        res["by_hand_name"] = bool(re.fullmatch(r"a__\d{8}T\d{6}Z__c50c3926\.csv\.gz", names[0]))
        rel = place("z/a.csv.gz", blocked=z)
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            res["z_blocked"] = step(rel, overwrite=True)[0]
        res["z_blocked_raw_new"] = (raw / rel).read_bytes() == new
        res["z_blocked_z_untouched"] = (z / rel).read_bytes() == old
        rel = place("raw/a.csv.gz", blocked=raw)
        res["raw_blocked"] = step(rel, overwrite=True)[0]
        res["raw_blocked_untouched"] = (raw / rel).read_bytes() == old and (z / rel).read_bytes() == old
        out_json(res, cid)
    finally:
        state.configure(teamsFolder=None, teamsFolderCanonical=None, teamsRawData=None, teamsRawDataCanonical=None,
                        dwZDrive=None, dw_z_available=None, dw_url_allowlist=None)
        plain()


CASES = {
    "api_inventory": api_inventory,
    "pop_from_cache": pop_from_cache,
    "pop_un": pop_un,
    "project_scaffold": project_scaffold,
    "project_scaffold_guards": project_scaffold_guards,
    "sector_scripts": sector_scripts,
    "script_rules": script_rules,
    "markdown_report": markdown_report,
    "markdown_report_noise": markdown_report_noise,
    "vendor_update_path": vendor_update_path,
    "vendor_package_folder": vendor_package_folder,
    "vendor_update_command": vendor_update_command,
    "vendor_check_target": vendor_check_target,
    "vendor_language_folders": vendor_language_folders,
    "root_resolve_paths": root_resolve_paths,
    "canonical_paths": canonical_paths,
    "shared_places": shared_places,
    "verify_z_mirror": verify_z_mirror,
    "collab_project_file": collab_project_file,
    "review_profile_checks": review_profile_checks,
    "api_cached_read": api_cached_read,
    "isid_keys": isid_keys,
    "merge_cardinality": merge_cardinality,
    "merge_shared_column": merge_shared_column,
    "compare_default_tolerance": compare_default_tolerance,
    "save_replace_producer": save_replace_producer,
    "aggregate_v1": aggregate_v1,
    "time_window_latest": time_window_latest,
    "time_window_by": time_window_by,
    "time_window_warnings": time_window_warnings,
    "agg_footnote": agg_footnote,
    "nestweight_redistribute": nestweight_redistribute,
    "toolkit_version_stamp": toolkit_version_stamp,
    "verbosity_options": verbosity_options,
    "publish_dry_run": publish_dry_run,
    "region_map": region_map,
    "region_map_live": region_map_live,
    "region_fetch_commit_check": region_fetch_commit_check,
    "regions_append": regions_append,
    "regions_not_a_frame": regions_not_a_frame,
    "removed_names_scan": removed_names_scan,
    "mkdir_nested": mkdir_nested,
    "map_drive_dryrun": map_drive_dryrun,
    "unicef_allowlist": unicef_allowlist,
    "use_region_release_url": use_region_release_url,
    "io_roundtrip_csv": lambda cid: roundtrip("indicators.csv", "csv", cid),
    "io_roundtrip_dta": lambda cid: roundtrip("indicators.csv", "dta", cid),
    "io_edge_values": lambda cid: roundtrip("edge_values.csv", "csv", cid),
    "save_isid_duplicate": save_isid_duplicate,
    "save_isid_missing_key": save_isid_missing_key,
    "save_overwrite_default": save_overwrite_default,
    "reviewer_refuses_api": reviewer_refuses_api,
    "reviewer_guard_refuses": reviewer_guard_refuses,
    "provenance_sidecar": provenance_sidecar,
    "compare_counts": compare_counts,
    "compare_fold_strings": compare_fold_strings,
    "compare_float_text": compare_float_text,
    "aggregate_weighted_mean": aggregate_weighted_mean,
    "aggregate_total": aggregate_total,
    "version_compare": version_compare,
    "config_user_block": config_user_block,
    "compare_diagnose": compare_diagnose,
    "compare_report": compare_report,
    "report_header": report_header,
    "compare_bad_keys": compare_bad_keys,
    "compare_missing_key": compare_missing_key,
    "compare_same_file": compare_same_file,
    "deposit_fetch_inputs": deposit_fetch_inputs,
    "provenance_diff_status": provenance_diff_status,
    "collab_out_of_band": collab_out_of_band,
    "recorded_identity": recorded_identity,
    "warning_codes": warning_codes,
    "analysis_warning_codes": analysis_warning_codes,
    "io_warning_codes": io_warning_codes,
    "stop_codes": stop_codes,
    "fetch_frozen": fetch_frozen,
    "publish_check": publish_check,
    "publish_report": publish_report,
    "use_places": use_places,
    "produced_report": produced_report,
    "save_places": save_places,
    "fetch_places": fetch_places,
    "fetch_kept": fetch_kept,
    "fetch_own_source": fetch_own_source,
    "fetch_age": fetch_age,
    "run_files_read": run_files_read,
    "places_base": places_base,
    "places_where": places_where,
    "places_save": places_save,
    "places_use": places_use,
    "places_fetch": places_fetch,
    "places_again": places_again,
    "places_sync": places_sync,
    "places_commit": places_commit,
    "places_publish": places_publish,
    "places_setting": places_setting,
    "same_content": same_content,
    "read_records": read_records,
    "unzip": unzip,
    "unzip_reads": unzip_reads,
    "publish_fetch_age": publish_fetch_age,
    "fetch_text_copy": fetch_text_copy,
    "stage_lifecycle": stage_lifecycle,
    "stage_canonical_target": stage_canonical_target,
    "file_sha256": file_sha256,
    "save_line_endings": save_line_endings,
    "use_blank_text_cell": use_blank_text_cell,
    "use_whitespace_cell": use_whitespace_cell,
    "use_na_spellings": use_na_spellings,
    "use_excel_missing": use_excel_missing,
    "use_number_spellings": use_number_spellings,
    "use_excel_codes": use_excel_codes,
    "defaults_files": defaults_files,
    "defaults_analysis": defaults_analysis,
    "fetch_csv_cells": fetch_csv_cells,
    "fetch_wb_defaults": fetch_wb_defaults,
    "compare_fold_spaces": compare_fold_spaces,
    "compare_ref_unreadable": compare_ref_unreadable,
    "review_file": review_file,
    "replace_z": replace_z,
    "review_z": review_z,
    "download_kept": download_kept,
    "download_raw": download_raw,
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
