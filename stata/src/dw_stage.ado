*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_stage -- stage a canonical input into the reviewer's sandbox, verified.
*
* Stata sibling of R's dw_stage() (r/R/dw_io.R) and Python's
* (python/src/dw_io.py). Outside reviewer mode it does nothing and returns
* the path. In reviewer mode:
*   - the path (in the sandbox, or under a canonical root the session
*     redirects to the sandbox) is mapped to its sandbox target; a target
*     that stays in the canonical deposit or on Z: stops before any I/O
*     (#226);
*   - on the first call, or with -overwrite-, the input is copied from Z:
*     (when it has it) or Teams, after checking that Z: and Teams agree,
*     and the copy's SHA-256 is checked; a <target>.staged.json sidecar
*     records the source, its SHA-256, size and modification time;
*   - on a later call the staged copy is checked against the sidecar (a
*     changed copy stops: SANDBOX DRIFT), and the source against the
*     sidecar (a changed source warns: UPSTREAM CHANGED; nothing is
*     re-copied until -overwrite-).
* The sidecar keys and the mtime format are the ones R and Python write, so
* a file staged in one language verifies in the others.
*
* Mode contract: reviewer mode only; writes only in the sandbox.
*
* Parity cases: conformance/cases/stage_lifecycle.json,
* stage_canonical_target.json.

cap program drop dw_stage
program define   dw_stage, rclass
    version 16
    local n_before = 0$DW_WARN_N
    syntax anything(name=path id="path") [, OVERwrite]
    local path `path'
    local pn = subinstr(`"`path'"', "\", "/", .)
    if "$dw_mode" != "reviewer" {
        return local path `"`path'"'
        return local status "not_reviewer"
        exit
    }
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")
    mata: st_local("base", pathbasename(st_local("pn")))

    * 1. The sandbox target: a canonical-rooted path the session redirects.
    local sandbox `"`pn'"'
    local done 0
    foreach pair in "teamsRawDataCanonical teamsRawData" "teamsWrkDataCanonical teamsWrkData" "teamsFolderCanonical teamsFolder" {
        if `done' continue
        gettoken gc gl : pair
        local gl = strtrim("`gl'")
        _dw_stage_under `"`pn'"' `"${`gc'}"' `"${`gl'}"'
        if "`r(rel)'" != "" | r(at_root) == 1 {
            local sandbox `"`r(to)'"'
            if `"`r(rel)'"' != "" local sandbox `"`sandbox'/`r(rel)'"'
            local done 1
        }
    }
    if `debug' noi di as txt `"{pstd}dw_stage: sandbox=`sandbox'{p_end}"'

    * #226: a target still in the canonical deposit or on Z: stops here.
    quietly dw_is_canonical `"`sandbox'"'
    if "`r(canonical)'" == "1" {
        noi di as error `"{phang}[cso_toolkit.dw_stage] Refusing to stage '`base'': the target is inside the canonical deposit or its Z: copy.{p_end}"'
        noi di as error `"{phang}  Target: `sandbox'{p_end}"'
        noi di as error "{phang}  Why: dw_stage copies into the reviewer's sandbox, and this path does not map to one, so staging would write into the deposit.{p_end}"
        noi di as error "{phang}  Fix: redirect teamsFolder, teamsRawData and teamsWrkData to the sandbox in reviewer mode (the standard profile does), or pass the sandbox path.{p_end}"
        error 459
    }

    * 2. The canonical sources: Teams through the Wrk/Raw roots, Z: from it.
    local teams ""
    local done 0
    foreach pair in "teamsWrkData teamsWrkDataCanonical" "teamsRawData teamsRawDataCanonical" {
        if `done' continue
        gettoken gl gc : pair
        local gc = strtrim("`gc'")
        _dw_stage_under `"`sandbox'"' `"${`gl'}"' `"${`gc'}"'
        if "`r(rel)'" != "" | r(at_root) == 1 {
            local teams `"`r(to)'"'
            if `"`r(rel)'"' != "" local teams `"`teams'/`r(rel)'"'
            local done 1
        }
    }
    local z ""
    local za = lower("$dw_z_available")
    if `"`teams'"' != "" & inlist("`za'", "1", "true") & "$teamsFolderCanonical" != "" & "$dwZDrive" != "" {
        _dw_stage_under `"`teams'"' `"$teamsFolderCanonical"' `"$dwZDrive"' force
        if "`r(rel)'" != "" local z `"`r(to)'/`r(rel)'"'
    }
    * A source that is the target itself is no source (#226).
    foreach s in teams z {
        if `"``s''"' != "" {
            _dw_stage_same `"``s''"' `"`sandbox'"'
            if r(same) local `s' ""
        }
    }
    if `debug' noi di as txt `"{pstd}dw_stage: teams=`teams' | z=`z'{p_end}"'

    local sidecar `"`sandbox'.staged.json"'
    capture confirm file `"`sandbox'"'
    local exists = _rc == 0

    * The first source that exists: Z:, then Teams.
    local src ""
    local root ""
    foreach s in z teams {
        if `"`src'"' == "" & `"``s''"' != "" {
            capture confirm file `"``s''"'
            if !_rc {
                local src `"``s''"'
                local root "`s'"
            }
        }
    }

    if !`exists' | "`overwrite'" != "" {
        if `"`src'"' == "" {
            noi di as error `"{phang}[cso_toolkit.dw_stage] '`base'' not found in sandbox, Z:, or Teams.{p_end}"'
            noi di as error `"{phang}  Looked: `sandbox' `z' `teams'{p_end}"'
            noi di as error "{phang}  Fix: ask the producer to deposit this input, or remount the missing canonical drive.{p_end}"
            error 601
        }
        * Both mirrors exist: they must agree.
        if `"`z'"' != "" & `"`teams'"' != "" {
            capture confirm file `"`z'"'
            local hz = _rc == 0
            capture confirm file `"`teams'"'
            if `hz' & !_rc {
                quietly _dw_sha256 using `"`z'"'
                local zsha "`r(sha256)'"
                quietly _dw_sha256 using `"`teams'"'
                local tsha "`r(sha256)'"
                if "`zsha'" != "" & "`tsha'" != "" & "`zsha'" != "`tsha'" {
                    noi di as error `"{phang}[cso_toolkit.dw_stage] CANONICAL INTEGRITY: Z: and Teams disagree for '`base''.{p_end}"'
                    noi di as error `"{phang}  Z=`=substr("`zsha'", 1, 12)' Teams=`=substr("`tsha'", 1, 12)'{p_end}"'
                    noi di as error "{phang}  Fix: re-deposit the canonical artifact on whichever mirror is stale and re-stage; the producer's deposit pipeline must converge Z: and Teams before any reviewer reads.{p_end}"
                    error 459
                }
            }
        }
        quietly _dw_sha256 using `"`src'"'
        local ssha "`r(sha256)'"
        mata: st_local("dd", pathgetparent(st_local("sandbox")))
        quietly _dw_files mkdir `"`dd'"'
        * Copy to <target>.dw_stage.tmp, check it, then onto the target and
        * check again (Stata has no rename); once more on a mismatch.
        local tmp `"`sandbox'.dw_stage.tmp"'
        local ok 0
        forvalues attempt = 1/2 {
            if `ok' continue
            capture erase `"`tmp'"'
            capture copy `"`src'"' `"`tmp'"', replace
            if !_rc {
                quietly _dw_sha256 using `"`tmp'"'
                if "`r(sha256)'" == "`ssha'" & "`ssha'" != "" {
                    capture copy `"`tmp'"' `"`sandbox'"', replace
                    if !_rc {
                        quietly _dw_sha256 using `"`sandbox'"'
                        if "`r(sha256)'" == "`ssha'" local ok 1
                    }
                }
            }
            capture erase `"`tmp'"'
            if !`ok' & `attempt' == 1 noi di as txt `"{pstd}[dw_stage] copy mismatch for `base' -- retrying once ...{p_end}"'
        }
        if !`ok' {
            capture _dw_sha256 using `"`sandbox'"'
            noi di as error `"{phang}[cso_toolkit.dw_stage] COPY INTEGRITY: sandbox copy of '`base'' does not match source after re-copy (src `=substr("`ssha'", 1, 12)' != sandbox `=substr("`r(sha256)'", 1, 12)').{p_end}"'
            noi di as error `"{phang}  Fix: investigate the filesystem between `=upper("`root'")' and the sandbox (disk full / antivirus / permission); re-stage with -overwrite- once the filesystem is healthy.{p_end}"'
            error 693
        }
        * The sidecar, with the keys R and Python write.
        quietly _dw_files size `"`src'"'
        local size = r(size)
        quietly _dw_files mtime `"`src'"'
        local mtime "`r(mtime)'"
        quietly _dw_utc
        local now "`r(now)'"
        quietly dw_toolkit_version
        local ver "`r(version)'"
        local jsrc = subinstr(subinstr(`"`src'"', "\", "\\", .), `"""', `"\""', .)
        tempname fh
        capture erase `"`sidecar'"'
        file open `fh' using `"`sidecar'"', write text
        file write `fh' "{" _n
        file write `fh' `"  "type": "dw_stage","' _n
        file write `fh' `"  "source": "`jsrc'","' _n
        file write `fh' `"  "source_root": "`root'","' _n
        file write `fh' `"  "sha256": "`ssha'","' _n
        file write `fh' `"  "size": `=string(`size', "%20.0f")',"' _n
        if "`mtime'" == "" file write `fh' `"  "mtime": null,"' _n
        else file write `fh' `"  "mtime": "`mtime'","' _n
        if "`now'" == "" file write `fh' `"  "staged_at": null,"' _n
        else file write `fh' `"  "staged_at": "`now'","' _n
        if "`ver'" == "" file write `fh' `"  "dw_toolkit_version": null"' _n
        else file write `fh' `"  "dw_toolkit_version": "`ver'""' _n
        file write `fh' "}" _n
        file close `fh'
        noi di as txt `"{pstd}[dw_stage] `base' staged from `=upper("`root'")' + copy verified (sha256 `=substr("`ssha'", 1, 12)'){p_end}"'
        return local path `"`sandbox'"'
        return local status "staged"
        return local sha256 "`ssha'"
        return local source `"`src'"'
        return local source_root "`root'"
        exit
    }

    * 3. A later call: check the staged copy, then the source; never re-copy.
    capture confirm file `"`sidecar'"'
    if _rc {
        noi di as error `"{phang}[cso_toolkit.dw_stage] '`base'' present in sandbox but has no archived hash sidecar at `sidecar'.{p_end}"'
        noi di as error "{phang}  Fix: re-stage with -overwrite- to establish the baseline.{p_end}"
        error 601
    }
    quietly _dw_json using `"`sidecar'"', keys(type sha256 size mtime)
    local sc_ok = r(ok)
    local sc_type `"`r(v1)'"'
    local sc_sha "`r(v2)'"
    local sc_size "`r(v3)'"
    local sc_mtime "`r(v4)'"
    if `sc_ok' & `"`sc_type'"' != "" & `"`sc_type'"' != "dw_stage" {
        noi di as error `"{phang}[cso_toolkit.dw_stage] sidecar at `sidecar' has type='`sc_type'' (expected 'dw_stage').{p_end}"'
        noi di as error "{phang}  Fix: re-stage with -overwrite- to refresh -- the sidecar was likely written by another tool (e.g. dw_save) and shouldn't be interpreted as a dw_stage archive.{p_end}"
        error 459
    }
    quietly _dw_sha256 using `"`sandbox'"'
    local live "`r(sha256)'"
    if !`sc_ok' | "`live'" == "" | "`live'" != "`sc_sha'" {
        local a = cond("`sc_sha'" == "", "<na>", substr("`sc_sha'", 1, 12))
        local b = cond("`live'" == "", "<na>", substr("`live'", 1, 12))
        noi di as error `"{phang}[cso_toolkit.dw_stage] SANDBOX DRIFT: '`base'' no longer matches its archived hash (archived `a' != live `b').{p_end}"'
        noi di as error "{phang}  The staged copy was modified out of band.{p_end}"
        noi di as error "{phang}  Fix: re-stage with -overwrite- to restore the canonical version, or investigate which tool wrote to the sandbox before re-running the review.{p_end}"
        error 459
    }
    * Upstream: size and mtime first; the SHA-256 only when either moved.
    local upstream 0
    if `"`src'"' != "" {
        quietly _dw_files size `"`src'"'
        local ssize = r(size)
        quietly _dw_files mtime `"`src'"'
        local smt "`r(mtime)'"
        * Compared as times: a sidecar written before v0.21.0 has the mtime in
        * local time with its offset.
        _dw_iso_ms "`smt'"
        local smt_ms = r(ms)
        _dw_iso_ms "`sc_mtime'"
        if "`ssize'" != "`sc_size'" | ("`smt'" != "`sc_mtime'" & (`smt_ms' != r(ms) | missing(`smt_ms'))) {
            quietly _dw_sha256 using `"`src'"'
            if "`r(sha256)'" != "`sc_sha'" {
                local upstream 1
                _dw_warn STAGE_SOURCE_CHANGED, fn(dw_stage) path(`"`src'"') ///
                    message(`"UPSTREAM CHANGED: '`base'' on `=upper("`root'")' differs from the staged copy, which is the one read."') ///
                    why("the file was deposited again after you staged it. It is not refreshed by itself, so that a reviewer decides when an input moves.") ///
                    fix("stage it again with overwrite to read the new version.")
            }
        }
    }
    if `verbose' noi di as txt `"{pstd}dw_stage: verified staged copy of `base'{p_end}"'
    return local path `"`sandbox'"'
    return local status "verified"
    return scalar upstream_changed = `upstream'
    return local sha256 "`sc_sha'"
    quietly dw_warnings, from(`n_before')
    return add
end

* Is <path> under <from> (a root the session redirects to <to>)? Returns
* r(to) (<to>, normalised), r(rel) (the rest of the path) and r(at_root)
* (the path is <from> itself). Empty when either root is unset, when the two
* are the same folder (not redirected) unless -force-, or when the path is
* not under <from>. Slashes and a trailing slash do not matter; letter case
* does not on Windows.
cap program drop _dw_stage_under
program define _dw_stage_under, rclass
    args path from to force
    return local to ""
    return local rel ""
    return scalar at_root = 0
    if `"`from'"' == "" | `"`to'"' == "" exit
    foreach v in path from to {
        local `v' = subinstr(`"``v''"', "\", "/", .)
        while length(`"``v''"') > 1 & substr(`"``v''"', -1, 1) == "/" {
            local `v' = substr(`"``v''"', 1, length(`"``v''"') - 1)
        }
    }
    local win = c(os) == "Windows"
    local pc = cond(`win', lower(`"`path'"'), `"`path'"')
    local fc = cond(`win', lower(`"`from'"'), `"`from'"')
    local tc = cond(`win', lower(`"`to'"'), `"`to'"')
    if `"`fc'"' == `"`tc'"' & "`force'" == "" exit
    if `"`pc'"' == `"`fc'"' {
        return local to `"`to'"'
        return scalar at_root = 1
        exit
    }
    if substr(`"`pc'"', 1, length(`"`fc'"') + 1) == `"`fc'/"' {
        return local to `"`to'"'
        return local rel = substr(`"`path'"', length(`"`from'"') + 2, .)
    }
end

* Two paths name the same file (slashes; case on Windows).
cap program drop _dw_stage_same
program define _dw_stage_same, rclass
    args a b
    local a = subinstr(`"`a'"', "\", "/", .)
    local b = subinstr(`"`b'"', "\", "/", .)
    if c(os) == "Windows" {
        local a = lower(`"`a'"')
        local b = lower(`"`b'"')
    }
    return scalar same = `"`a'"' == `"`b'"'
end
