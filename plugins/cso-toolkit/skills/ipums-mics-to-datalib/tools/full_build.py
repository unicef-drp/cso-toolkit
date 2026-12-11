"""Build every survey of an IPUMS MICS extract LOCALLY, in N parallel Stata batch
sessions, into a local root with the datalib layout. Standard library only.

  python full_build.py prepare --work <dir> --root <local datalib root> --extract <dir>
                               --sample-map <tsv> --vintage v04 --extract-date 2026-12-06
                               --ado-dir <dir> --stata <StataMP-64.exe>
                               [--shards 4] [--processors 2] [--surveys S1,S2,...]
                               [--fixed-s 5] [--s-per-mb 0.9]
      Copies ipumsmics.ado and the vendored cso-toolkit files (checked against
      VENDOR.tsv) into <root>/_reference/ipums_mics/<vintage>_<extract-date>/ado/,
      writes <work>/config.json, BUILD_PLAN.tsv and one shard<k>.do per shard.
  python full_build.py run --work <dir> [--max-hours 12]
      Launches the shards detached (Stata /e) and supervises until each writes
      SHARD_DONE or its process ends. Kills only the PIDs it started (pids.json).
  python full_build.py status --work <dir>
      Progress and failures from the shard status files.

Resumable: `prepare` lists only survey x unit outputs that have no dw_save sidecar
yet, so after a stop, prepare + run again continues (prepare moves the previous
round's shard files to <work>/round_<time>/ and refuses while a shard PID is alive). Nothing here writes outside
<work> and <root>; the transfer to the network library is a separate process.

Inputs
  --extract     the unzipped extract (verify_extract.py unzip): <extract>/<unit>/data/*.dat,
                <extract>/<unit>/syntax/*_mics.do and <extract>/EXTRACT_RECORD.tsv
  --sample-map  TSV with at least the columns `sample` (IPUMS stem, e.g. bd2019a) and
                `survey_folder` (datalib survey id, e.g. BGD_2019_MICS)
  --ado-dir     a folder with ipumsmics.ado, the vendored cso-toolkit files and VENDOR.tsv
                (vendor_cso_toolkit.py fetch writes the last two)

Generalised from the v04 pilot's full_build.py (paths, vintage and extract date were
hard-coded there). Two behaviour changes: vintage() and extract() are passed to
ipumsmics explicitly (the ado's defaults are v04 / 2026-12-06), and completion is
judged by the SHARD_DONE sentinel alone (the original also accepted any `r(N);` line
plus "end of do-file" in the log tail, which a captured build failure can print while
the shard is still running).
"""
import csv
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from collections import defaultdict

UNITS = ["hh", "hl", "bh", "fs", "mn", "ch", "wm"]
STEM_RE = re.compile(r"[a-z]{2}\d{4}[a-z]")
SURVEY_RE = re.compile(r"[A-Z]{3}_\d{4}_MICS")


def opts(argv, spec):
    """Tiny --key value parser: spec = {name: default or REQUIRED}."""
    out, rest = {}, list(argv)
    for name, default in spec.items():
        flag = "--" + name
        if flag in rest:
            k = rest.index(flag)
            out[name] = rest[k + 1]
            del rest[k:k + 2]
        elif default is REQUIRED:
            raise SystemExit(f"missing {flag}\n\n{__doc__}")
        else:
            out[name] = default
    if rest:
        raise SystemExit(f"unknown arguments: {rest}")
    return out


REQUIRED = object()


def fwd(p):
    return os.path.abspath(p).replace("\\", "/")


def adapt_dir(cfg, S):
    return f"{cfg['root']}/{S[:3]}/{S}/{S}_v01_M_{cfg['vintage']}_A_IPUMS"


def plan(cfg):
    surveys = defaultdict(list)
    for r in csv.DictReader(open(cfg["sample_map"], encoding="utf-8"), delimiter="\t"):
        S, s = r["survey_folder"].strip(), r["sample"].strip()
        if not SURVEY_RE.fullmatch(S) or not STEM_RE.fullmatch(s):
            raise SystemExit(f"sample map: bad row sample={s!r} survey_folder={S!r}")
        surveys[S].append(s)
    size = {}
    for r in csv.DictReader(open(f"{cfg['extract']}/EXTRACT_RECORD.tsv", encoding="utf-8"), delimiter="\t"):
        m = re.fullmatch(r"data/(\w+)_(\w\w)\.dat", r["member"])
        if m:
            size[(m.group(1), m.group(2))] = int(r["size_bytes"])
    mapped = {s for v in surveys.values() for s in v}
    unmapped = sorted({s for s, _ in size} - mapped)
    if unmapped:
        raise SystemExit(f"samples in the extract with no row in the sample map: {' '.join(unmapped)}")
    absent = sorted(mapped - {s for s, _ in size})
    if absent:
        print(f"note: sample-map rows with no file in this extract: {' '.join(absent)}")
    only = set(cfg["surveys"].split(",")) if cfg["surveys"] else None
    jobs = {}
    for S, stems in sorted(surveys.items()):
        if only and S not in only:
            continue
        units = [u for u in UNITS if any((s, u) in size for s in stems)]
        a = adapt_dir(cfg, S)
        todo = [u for u in units
                if not os.path.exists(f"{a}/Data/Stata/{S}_v01_M_{cfg['vintage']}_A_IPUMS_{u}.dta.provenance.json")]
        mb = sum(size.get((s, u), 0) for s in stems for u in todo) / 1e6
        jobs[S] = dict(stems=sorted(stems), units=units, todo=todo,
                       cost=float(cfg["fixed_s"]) * len(todo) + float(cfg["s_per_mb"]) * mb)
    return jobs


def copy_reference(cfg):
    ado = cfg["ado_dir"]
    rec = f"{ado}/VENDOR.tsv"
    if not os.path.isfile(f"{ado}/ipumsmics.ado") or not os.path.isfile(rec):
        raise SystemExit(f"{ado} must hold ipumsmics.ado and VENDOR.tsv")
    for r in csv.DictReader(open(rec, encoding="utf-8"), delimiter="\t"):
        got = hashlib.sha256(open(f"{ado}/{r['file']}", "rb").read()).hexdigest()
        if got != r["sha256"]:
            raise SystemExit(f"vendored {r['file']} does not match VENDOR.tsv; re-vendor before building")
    ref = f"{cfg['root']}/{cfg['ref']}"
    os.makedirs(ref, exist_ok=True)
    listed = [r["file"] for r in csv.DictReader(open(rec, encoding="utf-8"), delimiter="	")]
    # every vendored file VENDOR.tsv lists, ipumsmics.ado, and VENDOR.tsv under its own name, so
    # `vendor_cso_toolkit.py verify --dir <ref>` checks the deposited copy
    for f in sorted(set(listed) | {"ipumsmics.ado", "VENDOR.tsv"}):
        src, dst = f"{ado}/{f}", f"{ref}/{f}"
        if os.path.exists(dst) and open(dst, "rb").read() != open(src, "rb").read():
            raise SystemExit(f"{dst} exists with different bytes: one vintage, one tool copy")
        shutil.copy2(src, dst)


def prepare(argv):
    cfg = opts(argv, {"work": REQUIRED, "root": REQUIRED, "extract": REQUIRED, "sample-map": REQUIRED,
                      "vintage": REQUIRED, "extract-date": REQUIRED, "ado-dir": REQUIRED, "stata": REQUIRED,
                      "shards": "4", "processors": "2", "surveys": "", "fixed-s": "5", "s-per-mb": "0.9"})
    cfg = {k.replace("-", "_"): v for k, v in cfg.items()}
    for k in ("work", "root", "extract", "sample_map", "ado_dir"):
        cfg[k] = fwd(cfg[k])
    if not re.fullmatch(r"v\d\d", cfg["vintage"]) or not re.fullmatch(r"\d{4}-\d\d-\d\d", cfg["extract_date"]):
        raise SystemExit("--vintage looks like v04 and --extract-date like 2026-12-06")
    if not os.path.isfile(cfg["stata"]):
        raise SystemExit(f"no Stata executable at {cfg['stata']}")
    cfg["ref"] = f"_reference/ipums_mics/{cfg['vintage']}_{cfg['extract_date']}/ado"
    nshards = int(cfg["shards"])
    if os.path.exists(f"{cfg['work']}/pids.json"):
        live = [p for p in json.load(open(f"{cfg['work']}/pids.json")).values() if alive(p)]
        if live:
            raise SystemExit(f"shard processes still running (PIDs {live}); let them finish first")
    copy_reference(cfg)
    jobs = plan(cfg)
    pending = sorted((j for j in jobs.items() if j[1]["todo"]), key=lambda kv: -kv[1]["cost"])
    bins = [[0.0, []] for _ in range(nshards)]
    for S, j in pending:  # longest first, into the lightest shard
        b = min(bins, key=lambda x: x[0])
        b[0] += j["cost"]
        b[1].append(S)
    bins = [b for b in bins if b[1]]  # no Stata session for an empty shard
    run = cfg["work"]
    os.makedirs(run, exist_ok=True)
    if os.path.exists(f"{run}/pids.json"):
        live = [p for p in json.load(open(f"{run}/pids.json")).values() if alive(p)]
        if live:
            raise SystemExit(f"shard processes still running (PIDs {live}); let them finish first")
    # A new plan starts a new round: earlier shard files move to round_<time>/, so an
    # old SHARD_DONE cannot make `run` skip a shard and the status files start empty.
    old = [f for f in os.listdir(run)
           if re.fullmatch(r"(shard\d+(\.do|\.log|_status\.tsv)|pids\.json|BUILD_PLAN\.tsv|config\.json)", f)]
    if old:
        arch = f"{run}/round_{time.strftime('%Y%m%dT%H%M%S')}"
        os.makedirs(arch)
        for f in old:
            os.replace(f"{run}/{f}", f"{arch}/{f}")
        print(f"previous round's files moved to {arch}")
    json.dump(cfg, open(f"{run}/config.json", "w"), indent=1)
    with open(f"{run}/BUILD_PLAN.tsv", "w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh, delimiter="\t", lineterminator="\n")
        w.writerow(["shard", "survey", "samples", "units_todo", "est_seconds"])
        for k, (cost, ss) in enumerate(bins, 1):
            for S in ss:
                j = jobs[S]
                w.writerow([k, S, " ".join(j["stems"]), " ".join(j["todo"]), round(j["cost"])])
    v, x = cfg["vintage"], cfg["extract_date"]
    for k, (cost, ss) in enumerate(bins, 1):
        st = f"{run}/shard{k}_status.tsv"
        L = [f"* generated by full_build.py prepare; shard {k} of {nshards}; est {cost / 60:.0f} min",
             "clear all", "set more off", f"set processors {cfg['processors']}",
             f'global datalib "{cfg["root"]}"',
             f'adopath ++ "${{datalib}}/{cfg["ref"]}"',
             f'local X "{cfg["extract"]}"',
             "capture program drop _st",
             "program define _st",
             "    args survey unit step rc",
             "    tempname fh",
             f'    file open `fh\' using "{st}", write append text',
             '    file write `fh\' "`survey\'" _tab "`unit\'" _tab "`step\'" _tab "`rc\'" _tab "`c(current_date)\' `c(current_time)\'" _n',
             "    file close `fh'",
             "end"]
        for S in ss:
            j = jobs[S]
            L.append(f'capture noisily ipumsmics place {S}, samples({" ".join(j["stems"])}) from("`X\'") '
                     f'vintage({v}) createmaster')
            L.append(f"_st {S} all place `=_rc'")
            for u in j["todo"]:
                L.append(f"capture noisily ipumsmics build {S}, units({u}) vintage({v}) extract({x}) replace")
                L.append(f"_st {S} {u} build `=_rc'")
        L.append('display "SHARD_DONE"')
        open(f"{run}/shard{k}.do", "w", encoding="utf-8", newline="\n").write("\n".join(L) + "\n")
        print(f"shard {k}: {len(ss)} surveys, est {cost / 60:.0f} min")
    print(f"pending surveys: {len(pending)} of {len(jobs)}")


def load_cfg(argv, extra):
    o = opts(argv, {"work": REQUIRED, **extra})
    cfg = json.load(open(f"{fwd(o['work'])}/config.json"))
    cfg.update({k: v for k, v in o.items() if k != "work"})
    return cfg


def status(argv=None, cfg=None):
    cfg = cfg or load_cfg(argv, {})
    run = cfg["work"]
    rows = []
    for f in sorted(os.listdir(run)):
        if re.fullmatch(r"shard\d+_status\.tsv", f):
            rows += [ln.rstrip("\n").split("\t") + [f.split("_")[0]] for ln in open(f"{run}/{f}", encoding="utf-8")]
    builds = [r for r in rows if r[2] == "build"]
    fails = [r for r in rows if r[3] != "0"]
    todo = sum(len(r["units_todo"].split())
               for r in csv.DictReader(open(f"{run}/BUILD_PLAN.tsv", encoding="utf-8"), delimiter="\t"))
    print(f"builds finished {len(builds)} of {todo}; failures {len(fails)}")
    for r in fails[:40]:
        print("  FAIL", "\t".join(r))
    return fails


def done_in_log(log):
    if not os.path.exists(log):
        return False
    with open(log, "rb") as f:
        f.seek(max(0, os.path.getsize(log) - 4000))
        return re.search(rb"(?m)^SHARD_DONE\s*$", f.read()) is not None


def alive(pid):
    out = subprocess.run(["tasklist", "/FI", f"PID eq {pid}", "/NH"], capture_output=True, text=True).stdout
    return re.search(rf"\b{pid}\b", out) is not None


def run(argv):
    cfg = load_cfg(argv, {"max-hours": "12"})
    rdir = cfg["work"]
    shards = sorted(int(m.group(1)) for f in os.listdir(rdir) if (m := re.fullmatch(r"shard(\d+)\.do", f)))
    state_f = f"{rdir}/pids.json"
    pids = json.load(open(state_f)) if os.path.exists(state_f) else {}
    flags = getattr(subprocess, "DETACHED_PROCESS", 0) | getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0)
    for k in shards:
        if str(k) in pids and alive(pids[str(k)]):
            continue
        if done_in_log(f"{rdir}/shard{k}.log"):
            continue
        # /e, not -b: with -b Stata ends on a dialog and never exits. The batch log is
        # named after the LAST argument's basename (shard<k>.do -> shard<k>.log) in cwd.
        p = subprocess.Popen([cfg["stata"], "/e", "do", f"shard{k}.do"], cwd=rdir, creationflags=flags)
        pids[str(k)] = p.pid
        print(f"launched shard {k} pid {p.pid}", flush=True)
    json.dump(pids, open(state_f, "w"))
    t0, finished = time.time(), set()
    while len(finished) < len(shards) and time.time() - t0 < float(cfg["max-hours"]) * 3600:
        time.sleep(30)
        for k in shards:
            if k in finished:
                continue
            pid = pids.get(str(k))
            if done_in_log(f"{rdir}/shard{k}.log"):
                time.sleep(10)
                if pid and alive(pid):  # /e can linger after the last line; only our own PID
                    subprocess.run(["taskkill", "/PID", str(pid), "/F"], capture_output=True)
                finished.add(k)
                print(f"shard {k} finished ({(time.time() - t0) / 60:.0f} min)", flush=True)
            elif pid and not alive(pid):
                finished.add(k)
                print(f"shard {k} EXITED WITHOUT SHARD_DONE: read shard{k}.log", flush=True)
    if len(finished) < len(shards):
        print(f"supervision stopped after {cfg['max-hours']} h; shards still running are NOT killed. "
              "Run `run` again to resume supervising.", flush=True)
    else:
        os.remove(state_f)
    return status(cfg=cfg)


if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in ("prepare", "run", "status"):
        raise SystemExit(__doc__)
    fails = {"prepare": prepare, "run": run, "status": status}[sys.argv[1]](sys.argv[2:])
    raise SystemExit(1 if fails else 0)   # run and status: exit 1 when any build failed
