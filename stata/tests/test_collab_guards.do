*! test_collab_guards.do -- multi-producer guards in Stata dw_save (#168).
*
* Mirrors r/tests/testthat/test-dw_project.R and
* python/tests/test_dw_project.py: in a multi-producer project
* (cso_project.yml) dw_save stops on an out-of-band change or a concurrent
* write unless -takeover-, a write that arrived through git is not
* concurrent, a follow-on write only prints a note, reviewer mode skips the
* guards, and a project without the file is single-producer. The lineage
* (null on a first write; the replaced file's hash and the takeover's user
* and time after one) is read back, and a session where -shell- cannot run
* cannot write unguarded except by -takeover-. dw_save needs no Python
* (#334); this suite reads the sidecars back and runs git through Stata's
* Python integration (Stata 16+), as an independent check.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_collab_guards.do

version 16
clear all
set linesize 255
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
global dw_mode ""
global DW_TEST_FAILHASH ""
global DW_TEST_SHELLCWD ""
global DW_TEST_NOCLOCK ""

* Helpers --------------------------------------------------------------
program define _proj
    * _proj <dir> <model>: a repository folder with cso_project.yml.
    args d model
    capture mkdir "`d'"
    capture mkdir "`d'/.git"
    if "`model'" != "" {
        tempname fh
        file open `fh' using "`d'/cso_project.yml", write text replace
        file write `fh' "schema: cso_project/1" _n "collaboration: `model'" _n "collaboration_since: 2026-11-20" _n
        file close `fh'
    }
end

program define _data
    args n
    clear
    set obs `n'
    gen id = _n
    gen v = _n * 10
end

program define _sidecar, rclass
    * r(user), r(sha_ok), r(keys), r(overrode), r(collaboration),
    * r(previous_user): the sidecar of <file>.dta, read in Python.
    args f
    python: import json, sfi, hashlib; p = sfi.Macro.getLocal("f"); d = json.load(open(p + ".provenance.json", encoding="utf-8")); sfi.Macro.setLocal("u", d.get("user", "")); sfi.Macro.setLocal("ok", "1" if d.get("sha256") == hashlib.sha256(open(p, "rb").read()).hexdigest() else "0"); sfi.Macro.setLocal("k", " ".join(sorted(d))); sfi.Macro.setLocal("over", " ".join((d.get("takeover") or {}).get("overrode", []))); sfi.Macro.setLocal("col", str(d.get("collaboration") or "")); sfi.Macro.setLocal("pu", str(d.get("previous_user") or ""))
    return local user "`u'"
    return local sha_ok "`ok'"
    return local keys "`k'"
    return local overrode "`over'"
    return local collaboration "`col'"
    return local previous_user "`pu'"
end

program define _lineage, rclass
    * The lineage of <file>.dta's sidecar: r(prev_sha), r(prev_user),
    * r(prev_at), r(user), r(written_at), r(to_user), r(to_at) (the
    * takeover's). "null" for a JSON null, "absent" for a missing key.
    args f
    python: import json, sfi; d = json.load(open(sfi.Macro.getLocal("f") + ".provenance.json", encoding="utf-8")); t = d.get("takeover") or {}; s = lambda x: "null" if x is None else str(x); [sfi.Macro.setLocal(k, s(x)) for k, x in (("ps", d.get("previous_sha256", "absent")), ("pu", d.get("previous_user", "absent")), ("pa", d.get("previous_written_at", "absent")), ("u", d.get("user", "absent")), ("w", d.get("written_at", "absent")), ("tu", t.get("user", "absent")), ("ta", t.get("at", "absent")))]
    return local prev_sha "`ps'"
    return local prev_user "`pu'"
    return local prev_at "`pa'"
    return local user "`u'"
    return local written_at "`w'"
    return local to_user "`tu'"
    return local to_at "`ta'"
end

program define _sha, rclass
    * r(sha): the SHA-256 of <file>.
    args f
    python: import hashlib, sfi; sfi.Macro.setLocal("h", hashlib.sha256(open(sfi.Macro.getLocal("f"), "rb").read()).hexdigest())
    return local sha "`h'"
end

program define _logged, rclass
    * _logged <logfile> <command>: run <command> under a text log; r(rc).
    gettoken lf 0 : 0
    quietly log using "`lf'", text replace name(_cg)
    capture noisily `0'
    local rc = _rc
    quietly log close _cg
    return scalar rc = `rc'
end

program define _set_sidecar_user
    * Rewrite the sidecar's user and written_at (as if someone else wrote it).
    args f user at
    python: import json, sfi; p = sfi.Macro.getLocal("f") + ".provenance.json"; d = json.load(open(p, encoding="utf-8")); d["user"] = sfi.Macro.getLocal("user"); d["written_at"] = sfi.Macro.getLocal("at"); json.dump(d, open(p, "w", encoding="utf-8"), indent=2)
end

tempfile base
local root "`base'_collab"
local root = subinstr("`root'", "\", "/", .)
capture mkdir "`root'"

* META-01. No cso_project.yml: single-producer; the sidecar has sha256 and an ISO time.
local d "`root'/single"
_proj "`d'" ""
cd "`d'"
dw_collaboration, reload
assert "`r(model)'" == "single-producer"
_data 3
dw_save, filename(x) path("`d'") idvars(id) overwrite
_sidecar "`d'/x.dta"
assert "`r(sha_ok)'" == "1"
* Exactly the single-producer keys: no lineage fields, nothing else.
assert "`r(keys)'" == "datasignature dw_mode format idvars isid metadata path schema sha256 user written_at written_with"
python: import json, sfi; t = json.load(open(sfi.Macro.getLocal("d") + "/x.dta.provenance.json", encoding="utf-8"))["written_at"]; sfi.Macro.setLocal("t", t)
assert ustrregexm("`t'", "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")

* ERR-01. Out-of-band change: stops, file untouched; takeover writes and records it.
local d "`root'/oob"
_proj "`d'" "multi-producer"
cd "`d'"
dw_collaboration, reload
assert "`r(model)'" == "multi-producer"
global dw_session_start "2999-01-01T00:00:00+0000"
_data 2
dw_save, filename(x) path("`d'") idvars(id) overwrite
* A first write has nothing before it: the previous_* fields are null.
_lineage "`d'/x.dta"
assert "`r(prev_sha)'" == "null" & "`r(prev_user)'" == "null" & "`r(prev_at)'" == "null"
assert "`r(to_user)'" == "absent"
_data 5
quietly save "`d'/x.dta", replace                   // changed without dw_save
_sha "`d'/x.dta"
local oob_sha "`r(sha)'"
_data 1
_logged "`root'/oob.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 459
* The out-of-band guard fired, alone, with the envelope and the Fix.
_log_has "`root'/oob.log" "[cso_toolkit.dw_save] FILE_DIFFERS: Multi-producer project: refusing to replace"
assert "`r(found)'" == "1"
_log_has "`root'/oob.log" "Why (out-of-band change): the file's SHA-256"
assert "`r(found)'" == "1"
_log_has "`root'/oob.log" "Why (concurrent write)"
assert "`r(found)'" == "0"
_log_has "`root'/oob.log" "Fix: 1. Reconcile first"
assert "`r(found)'" == "1"
use "`d'/x.dta", clear
assert _N == 5                                       // the out-of-band bytes are still there
_data 1
dw_save, filename(x) path("`d'") idvars(id) overwrite takeover
_sidecar "`d'/x.dta"
assert "`r(overrode)'" == "out_of_band"
assert strpos("`r(keys)'", "previous_sha256") & strpos("`r(keys)'", "collaboration")
* The takeover names who took over and when (this write's user and time),
* and the lineage holds the hash of the file it replaced, as in R/Python.
_lineage "`d'/x.dta"
assert "`r(to_user)'" == "`r(user)'" & "`r(to_user)'" != "absent"
assert "`r(to_at)'" == "`r(written_at)'"
assert "`r(prev_sha)'" == "`oob_sha'"

* ERR-01b. The guards apply in producer mode set explicitly, not only with no mode.
* The folder is the deposit: a producer's save anywhere else needs a place there.
global dw_mode "producer"
global teamsWrkDataCanonical "`d'"
_data 5
quietly save "`d'/x.dta", replace                   // changed without dw_save again
_data 2
_logged "`root'/prod.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 459
_log_has "`root'/prod.log" "Why (out-of-band change)"
assert "`r(found)'" == "1"
global dw_mode ""
global teamsWrkDataCanonical ""

* ERR-02. Concurrent write: someone else wrote it after this session started.
local d "`root'/conc"
_proj "`d'" "multi-producer"
cd "`d'"
dw_collaboration, reload
global dw_session_start "2000-01-01T00:00:00+0000"
_data 2
dw_save, filename(x) path("`d'") idvars(id) overwrite
_set_sidecar_user "`d'/x.dta" "karen" "2026-11-20T10:00:00+0000"
_data 3
_logged "`root'/conc.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 459
* The concurrent guard fired, alone, and names who wrote it and when.
_log_has "`root'/conc.log" "Why (concurrent write): karen wrote it at 2026-11-20T10:00:00+0000, after this session started"
assert "`r(found)'" == "1"
_log_has "`root'/conc.log" "Why (out-of-band change)"
assert "`r(found)'" == "0"
dw_save, filename(x) path("`d'") idvars(id) overwrite takeover
_sidecar "`d'/x.dta"
assert "`r(overrode)'" == "concurrent"

* DET-01. A follow-on write (karen wrote before this session started): a note only.
global dw_session_start "2999-01-01T00:00:00+0000"
_set_sidecar_user "`d'/x.dta" "karen" "2026-11-20T10:00:00+0000"
_data 4
_logged "`root'/note.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 0
_log_has "`root'/note.log" "dw_save: note: x.dta was last written by karen at 2026-11-20T10:00:00+0000; your write follows theirs in its lineage."
assert "`r(found)'" == "1"
use "`d'/x.dta", clear
assert _N == 4                                       // the write landed
_sidecar "`d'/x.dta"
assert "`r(sha_ok)'" == "1"
assert "`r(previous_user)'" == "karen"               // and its lineage names karen
assert "`r(user)'" != "karen"
assert "`r(overrode)'" == ""                         // not a takeover

* INT-01. Arrived through git: committed and unmodified, so not concurrent (#178).
local d "`root'/git"
_proj "`d'" "multi-producer"
capture rmdir "`d'/.git"
cd "`d'"
python: import subprocess, sfi; d = sfi.Macro.getLocal("d"); [subprocess.run(["git", "-C", d] + a, check=True, capture_output=True) for a in (["init", "-q"], ["config", "user.email", "t@example.org"], ["config", "user.name", "t"])]
dw_collaboration, reload
global dw_session_start "2000-01-01T00:00:00+0000"
_data 2
dw_save, filename(x) path("`d'") idvars(id) overwrite
_set_sidecar_user "`d'/x.dta" "karen" "2026-11-20T10:00:00+0000"
python: import subprocess, sfi; d = sfi.Macro.getLocal("d"); [subprocess.run(["git", "-C", d] + a, check=True, capture_output=True) for a in (["add", "x.dta", "x.dta.provenance.json"], ["commit", "-q", "-m", "karen-output"])]
_data 3
dw_save, filename(x) path("`d'") idvars(id) overwrite                // no takeover needed
* ...but the same write, uncommitted, is concurrent again.
_set_sidecar_user "`d'/x.dta" "karen" "2026-11-20T11:00:00+0000"
_data 4
_logged "`root'/git.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 459
_log_has "`root'/git.log" "Why (concurrent write): karen wrote it at 2026-11-20T11:00:00+0000"
assert "`r(found)'" == "1"

* INT-01b. A relative path(): the hasher and git get it made absolute, so git
*     answers for the right folder even when the shell starts elsewhere
*     (cmd.exe cannot start in a UNC working folder and starts in
*     C:\Windows). $DW_TEST_SHELLCWD starts the shell in another folder.
python: import subprocess, sfi; d = sfi.Macro.getLocal("d"); [subprocess.run(["git", "-C", d] + a, check=True, capture_output=True) for a in (["add", "x.dta", "x.dta.provenance.json"], ["commit", "-q", "-m", "karen-output-2"])]
global DW_TEST_SHELLCWD "`root'"
cd "`d'"
_data 4
_logged "`root'/rel.log" dw_save, filename(x) path(.) idvars(id) overwrite    // committed: no takeover needed
assert r(rc) == 0
global DW_TEST_SHELLCWD ""
_lineage "`d'/x.dta"
assert "`r(prev_user)'" == "karen"
_sidecar "`d'/x.dta"
assert "`r(sha_ok)'" == "1"
python: import json, sfi; d = json.load(open(sfi.Macro.getLocal("d") + "/x.dta.provenance.json", encoding="utf-8")); sfi.Macro.setLocal("gb", str(d.get("git_branch") or ""))
assert "`gb'" != ""                                  // git ran in the repository

* DET-02. Reviewer mode skips the guards.
local d "`root'/rev"
_proj "`d'" "multi-producer"
cd "`d'"
dw_collaboration, reload
global dw_session_start "2999-01-01T00:00:00+0000"
_data 2
dw_save, filename(x) path("`d'") idvars(id) overwrite
_data 5
quietly save "`d'/x.dta", replace
global dw_mode "reviewer"
_data 1
_logged "`root'/rev.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 0
global dw_mode ""
* The out-of-band change would have stopped a producer: the guards were
* skipped, not untriggered. The write landed, without a takeover, and the
* lineage is still recorded (as in R).
_log_has "`root'/rev.log" "refusing to replace"
assert "`r(found)'" == "0"
use "`d'/x.dta", clear
assert _N == 1
_sidecar "`d'/x.dta"
assert "`r(sha_ok)'" == "1"
assert "`r(overrode)'" == ""
assert "`r(collaboration)'" == "multi-producer"

* DET-02b. Reviewer mode writes even when the existing file cannot be hashed: no
*     guard runs, so there is nothing to refuse (as Python's
*     preflight(reviewer=True)). A producer cannot guard that write and stops.
*     $DW_TEST_FAILHASH makes -_dw_sha256- fail on the file.
global DW_TEST_FAILHASH "rev/x.dta"
global dw_mode "reviewer"
_data 6
_logged "`root'/rev2.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 0
global dw_mode ""
_log_has "`root'/rev2.log" "cannot guard"
assert "`r(found)'" == "0"
use "`d'/x.dta", clear
assert _N == 6
_data 7
_logged "`root'/rev3.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 459
_log_has "`root'/rev3.log" "the file could not be hashed"
assert "`r(found)'" == "1"
use "`d'/x.dta", clear
assert _N == 6                                       // untouched
global DW_TEST_FAILHASH ""

* ERR-03. An invalid collaboration value stops.
local d "`root'/bad"
_proj "`d'" "two-producer"
cd "`d'"
_logged "`root'/bad.log" dw_collaboration, reload
assert r(rc) == 459
_log_has "`root'/bad.log" "sets -collaboration: two-producer-; it must be 'single-producer' or 'multi-producer'."
assert "`r(found)'" == "1"
_log_has "`root'/bad.log" "Fix: correct the value"
assert "`r(found)'" == "1"

* ERR-03b. The option refresh stops and names reload.
_logged "`root'/old.log" dw_collaboration, refresh
assert r(rc) == 198
_log_has "`root'/old.log" "The option refresh was renamed reload in v0.21.0."
assert "`r(found)'" == "1"

* EDGE-01. The shipped template reads: its comments hold backticks and quotes,
* which once stopped dw_collaboration (and so every dw_save) with r(198).
local d "`root'/tpl"
_proj "`d'" ""
copy "`repo'/templates/cso_project.yml" "`d'/cso_project.yml", replace
cd "`d'"
_logged "`root'/tpl.log" dw_collaboration, reload
assert r(rc) == 0
dw_collaboration, reload
assert "`r(model)'" == "single-producer"

* ERR-04. Without -shell- a multi-producer write cannot be guarded: it stops,
*    file untouched, unless -takeover-, recorded as unguarded.
*    $DW_TEST_NOSHELL makes -_dw_shell- behave as if -shell- were disabled.
local d "`root'/nopy"
_proj "`d'" "multi-producer"
cd "`d'"
dw_collaboration, reload
global dw_session_start "2999-01-01T00:00:00+0000"
_data 2
dw_save, filename(x) path("`d'") idvars(id) overwrite
global DW_TEST_NOSHELL 1
_data 3
_logged "`root'/nopy.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 459
_log_has "`root'/nopy.log" "[cso_toolkit.dw_save] Multi-producer project: cannot guard the write to"
assert "`r(found)'" == "1"
_log_has "`root'/nopy.log" "-shell- does not run in this session"
assert "`r(found)'" == "1"
use "`d'/x.dta", clear
assert _N == 2                                       // untouched
_data 3
_logged "`root'/nopy2.log" dw_save, filename(x) path("`d'") idvars(id) overwrite takeover
assert r(rc) == 0
_log_has "`root'/nopy2.log" "without the multi-producer guards (no shell)"
assert "`r(found)'" == "1"
global DW_TEST_NOSHELL ""
global DW_SHELL_OK ""
_sidecar "`d'/x.dta"
assert "`r(overrode)'" == "unguarded"
_lineage "`d'/x.dta"
assert "`r(prev_sha)'" == "null"                     // nothing hashed without shell
use "`d'/x.dta", clear
assert _N == 3

* ERR-04b. Without a UTC clock a multi-producer write cannot be guarded either:
*     the concurrent guard compares UTC times. It stops, file untouched,
*     naming the clock, unless -takeover-, recorded as unguarded.
*     $DW_TEST_NOCLOCK makes -_dw_utc- fail.
local d "`root'/noclock"
_proj "`d'" "multi-producer"
cd "`d'"
dw_collaboration, reload
global dw_session_start "2999-01-01T00:00:00+0000"
_data 2
dw_save, filename(x) path("`d'") idvars(id) overwrite
global DW_TEST_NOCLOCK 1
_data 3
_logged "`root'/noclock.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 459
_log_has "`root'/noclock.log" "[cso_toolkit.dw_save] Multi-producer project: cannot guard the write to"
assert "`r(found)'" == "1"
_log_has "`root'/noclock.log" "the UTC clock could not be read"
assert "`r(found)'" == "1"
use "`d'/x.dta", clear
assert _N == 2                                       // untouched
* The session start is empty when dw_collaboration could not read the clock.
macro drop dw_session_start
quietly dw_collaboration, reload
assert "$dw_session_start" == ""
_data 3
_logged "`root'/noclock2.log" dw_save, filename(x) path("`d'") idvars(id) overwrite takeover
assert r(rc) == 0
_log_has "`root'/noclock2.log" "without the multi-producer guards (no UTC clock)"
assert "`r(found)'" == "1"
global DW_TEST_NOCLOCK ""
_sidecar "`d'/x.dta"
assert "`r(overrode)'" == "unguarded"
use "`d'/x.dta", clear
assert _N == 3

* ERR-04c. The hasher (decision 16). Before the save: when the OS hasher does
*     not run, Mata hashes only files up to 1 MB, a size not known before
*     saving, so the write stops, nothing written, unless -takeover-. After
*     the save: a new file that cannot be hashed keeps its data and a
*     sidecar without sha256, and the write stops with 459; run again, the
*     hash is recorded. $DW_TEST_FAILHASH makes -_dw_sha256- fail on a path.
local d "`root'/nohash"
_proj "`d'" "multi-producer"
cd "`d'"
dw_collaboration, reload
global dw_session_start "2999-01-01T00:00:00+0000"
global DW_OSHASH_OK ""
global DW_TEST_FAILHASH "_dw_sha256.ado"           // the file the hasher is tried on
_data 2
_logged "`root'/nohash.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 459
_log_has "`root'/nohash.log" "the operating system's hasher does not run"
assert "`r(found)'" == "1"
capture confirm file "`d'/x.dta"
assert _rc == 601                                    // nothing written
_logged "`root'/nohash2.log" dw_save, filename(x) path("`d'") idvars(id) overwrite takeover
assert r(rc) == 0
_log_has "`root'/nohash2.log" "without the multi-producer guards (no hasher)"
assert "`r(found)'" == "1"
assert "$DW_OSHASH_OK" == ""                         // a failure is not kept
_sidecar "`d'/x.dta"
assert "`r(overrode)'" == "unguarded"
local d "`root'/nohash_after"
_proj "`d'" "multi-producer"
cd "`d'"
dw_collaboration, reload
global DW_TEST_FAILHASH "nohash_after/x.dta"
_data 2
_logged "`root'/nohash3.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 459
assert "$DW_OSHASH_OK" == "1"                        // the hasher (or Java) ran on the ado
_log_has "`root'/nohash3.log" "could not hash it: its sidecar has no sha256"
assert "`r(found)'" == "1"
use "`d'/x.dta", clear
assert _N == 2                                       // the data are written
_sidecar "`d'/x.dta"
assert !strpos(" `r(keys)' ", " sha256 ")            // and the sidecar, without sha256
assert "`r(user)'" != ""
global DW_TEST_FAILHASH ""
_logged "`root'/nohash4.log" dw_save, filename(x) path("`d'") idvars(id) overwrite
assert r(rc) == 0
_sidecar "`d'/x.dta"
assert "`r(sha_ok)'" == "1"

macro drop dw_collaboration_model dw_project_file dw_session_start
cd "`repo'"
display as result "PASS: Stata dw_save multi-producer guards (out-of-band, concurrent, git, follow-on, reviewer, takeover)."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
