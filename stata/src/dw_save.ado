*! version 1.7 07DEC2026 cso-toolkit cso-toolkit@unicef.org
*! Author: João Pedro Azevedo (port); original by Diana Goldemberg
*! v1.1 (v0.4.0): reviewer-mode guard broadened to canonical OR Z: drive
*! v1.2: the sidecar's JSON escaping no longer stops with invalid syntax
*!       (found by the parity certificate, #190)
*! v1.3: multi-producer guards and lineage fields (cso_project.yml,
*!       -takeover-); sha256 and an ISO-8601 UTC written_at in every
*!       sidecar when Stata's Python integration is available (#168, #191)
*! v1.4: the reviewer guard follows dw_is_canonical(): $teamsFolderCanonical
*!       and the OneDrive-synced library too; whole folder names, any
*!       slashes, a trailing slash, . and .., relative paths and roots,
*!       letter case on Windows
*! v1.5: a three-letter filename() is kept (it was cut to nothing)
*! v1.6: the sidecar also writes "isid", the id variables as a JSON array of
*!       names, as R and Python do; "idvars" and "datasignature" are kept.
*!       The names are expanded before the save, without an -isid- option
*!       such as idvars(id, missok)
*! v1.7: no Python: the sha256, UTC written_at and multi-producer guards
*!       use the operating system's hasher, clock and git through -shell-
*!       and a JSON reader in Mata (#334)

* dw_save — Stata sibling of the R dw_save() helper.
*
* Behaviour:
*   1. Validate that the target directory exists.
*   2. Enforce row uniqueness on `idvars()` via `isid`.
*   3. `compress` the dataset.
*   4. `save, replace` to <path>/<filename>(.dta).
*   5. Write a sibling .provenance.json sidecar with the same shape the
*      R helpers emit, so reviewer-mode integrity checks work across
*      both languages.
*
* Mode contract: if `$dw_mode == "reviewer"` and the target path lies under
* a canonical root ($teamsWrkDataCanonical / $teamsRawDataCanonical /
* $teamsFolderCanonical), the Z: drive root ($dwZDrive; v0.4.0 broadening)
* or the OneDrive-synced Teams library (v1.4, _dwsave_canon), the save is
* BLOCKED unless `allow_canonical_write` is passed. This mirrors
* dw_save() in r/R/dw_io.R and dw_save() in python/src/dw_io.py.
*
* Ported from World Bank EduAnalyticsToolkit `edukit_save` /
* `savemetadata` (v1.2 20MAR2020, Author: Diana Goldemberg), simplified
* and adjusted to align with the cso-toolkit provenance-sidecar pattern
* instead of edukit's `char _dta[]` metadata model.

* JSON-string escape: backslashes first, then double-quotes, then control
* characters. Order matters — escape `\` first so the `\"` we introduce next
* is not double-escaped. Returns r(out).
cap program drop _dwsave_jsonesc
program define   _dwsave_jsonesc, rclass
    syntax , string(string asis)
    local bs = char(92)
    local dq = char(34)
    local tb = char(9)
    local lf = char(10)
    local cr = char(13)
    * Macro functions, not subinstr() expressions: in an expression the
    * double-quote step expanded to subinstr(..., """, ...), invalid
    * syntax, so every dw_save with a sidecar stopped after writing the
    * .dta (#190). Assigning `string' without `=' also drops the compound
    * quotes that -asis- keeps.
    local s `string'
    local s : subinstr local s "`bs'" "`bs'`bs'", all
    local s : subinstr local s `"`dq'"' `"`bs'`dq'"', all
    local s : subinstr local s "`tb'" "`bs't", all
    local s : subinstr local s "`cr'" "`bs'r", all
    local s : subinstr local s "`lf'" "`bs'n", all
    return local out `"`s'"'
end

* An absolute folder path in one form, for comparing paths: forward slashes,
* a relative path read from the working folder, "." and ".." resolved, no
* trailing slash, and lower case on Windows (where paths ignore case). A
* drive (C:) or UNC (//server) prefix is kept. Returns r(path).
cap program drop _dwsave_normpath
program define   _dwsave_normpath, rclass
    args p
    local p = subinstr(`"`p'"', "\", "/", .)
    if !(substr(`"`p'"', 1, 1) == "/" | substr(`"`p'"', 2, 1) == ":") {
        local p = subinstr(c(pwd), "\", "/", .) + "/" + `"`p'"'
    }
    if substr(`"`p'"', 1, 2) == "//" {
        local pre "//"
        local p = substr(`"`p'"', 3, .)
    }
    else if substr(`"`p'"', 2, 1) == ":" {
        local pre = substr(`"`p'"', 1, 2) + "/"
        local p = substr(`"`p'"', 3, .)
    }
    else local pre "/"
    local n 0
    while `"`p'"' != "" {
        local k = strpos(`"`p'"', "/")
        if `k' == 0 {
            local seg `"`p'"'
            local p ""
        }
        else {
            local seg = substr(`"`p'"', 1, `k' - 1)
            local p = substr(`"`p'"', `k' + 1, .)
        }
        if `"`seg'"' == "" | `"`seg'"' == "." continue
        if `"`seg'"' == ".." {
            if `n' > 0 local --n
            continue
        }
        local ++n
        local s`n' `"`seg'"'
    }
    local out `"`pre'"'
    forvalues i = 1/`n' {
        local out = cond(`i' == 1, `"`out'`s`i''"', `"`out'/`s`i''"')
    }
    if "`c(os)'" == "Windows" local out = lower(`"`out'"')
    return local path `"`out'"'
end

* Is a folder in the deposit? Stata's dw_is_canonical() (r/R/dw_io.R): under
* $teamsWrkDataCanonical, $teamsRawDataCanonical, $teamsFolderCanonical or
* the Z: copy ($dwZDrive), or in the OneDrive-synced Teams library
* (.../UNICEF/<team> - Documents/060.DW-MASTER/...). The folder and every
* root go through _dwsave_normpath, so slashes, a trailing slash, "." and
* "..", a relative path or root, and (on Windows) letter case do not
* matter. A root must match whole folder names, so .../wrk-canary is not
* under .../wrk. Returns r(canonical) 1/0, r(where) and r(root).
cap program drop _dwsave_canon
program define   _dwsave_canon, rclass
    args p
    local win = "`c(os)'" == "Windows"
    _dwsave_normpath `"`p'"'
    local p `"`r(path)'"'
    return local canonical 0
    if ustrregexm(`"`p'/"', "/UNICEF/[^/]+ - Documents/060\.DW-MASTER/", `win') {
        return local canonical 1
        return local where "canonical (Teams) deposit"
        return local root "OneDrive-synced Teams library"
        exit
    }
    foreach g in teamsWrkDataCanonical teamsRawDataCanonical teamsFolderCanonical dwZDrive {
        local r `"${`g'}"'
        if strtrim(`"`r'"') == "" continue
        _dwsave_normpath `"`r'"'
        * A drive root (Z:/) already ends in a slash; any other root gets one,
        * so only whole folder names match.
        local stem `"`r(path)'"'
        if substr(`"`stem'"', -1, 1) != "/" local stem `"`stem'/"'
        if strpos(`"`p'/"', `"`stem'"') == 1 {
            return local canonical 1
            return local where = cond("`g'" == "dwZDrive", "Z: drive", "canonical (Teams) deposit")
            return local root `"`r'"'
            exit
        }
    }
end

cap program drop dw_save
program define   dw_save, rclass

    syntax , FILEname(string) Path(string) IDvars(string) ///
        [ METAdata(string asis)              ///
          TItle(string asis)                 ///
          PROducer(string asis)              ///
          SOurces(string asis)               ///
          CONtact(string)                    ///
          VIntage(string)                    ///
          allow_canonical_write              ///
          NOCompress                         ///
          NOSidecar                          ///
          TAKEover ]

    * -asis- keeps the caller's quotes: title("x") arrives as "x" and
    * title(`"say "hi""') with its compound quotes, which the sidecar then
    * wrote as literal quotes or lost. Strip one level of quoting (#190).
    foreach o in metadata title producer sources {
        local `o' ``o''
    }

    *----------------------------------------------------------
    * 1. Mode contract -- block canonical OR Z: writes in reviewer mode
    *
    * v0.4.0 (issue #14) broadens the v0.3.0 canonical-only guard to
    * also cover the Z: drive root, matching the R + Python siblings.
    * Reviewer sessions must keep canonical + Z: deposits read-only.
    *----------------------------------------------------------
    if "$dw_mode" == "reviewer" & "`allow_canonical_write'" == "" {
        _dwsave_canon `"`path'"'
        if "`r(canonical)'" == "1" {
            noi di as error `"{phang}[cso_toolkit.dw_save] Reviewer mode forbids writes to the `r(where)' [`r(root)'].{p_end}"'
            noi di as error "{phang}  Why: reviewer sessions keep the canonical deposit and its Z: copy read-only; writes go to the sandbox.{p_end}"
            noi di as error "{phang}  Fix: write under the sandbox (your profile's teamsWrkData), or pass -allow_canonical_write- for a deliberate Database Manager bootstrap.{p_end}"
            error 459
        }
    }

    *----------------------------------------------------------
    * 2. Validate path
    *----------------------------------------------------------
    mata : st_numscalar("r(dirExist)", direxists("`path'"))
    if `r(dirExist)' == 0 {
        noi di as error "{phang}[cso_toolkit.dw_save] Directory does not exist: `path'.{p_end}"
        noi di as error "{phang}  Why: dw_save writes into an existing folder; it does not create one.{p_end}"
        noi di as error "{phang}  Fix: create it first (dw_mkdir), or correct path().{p_end}"
        error 601
    }

    *----------------------------------------------------------
    * 3. Normalise filename
    *----------------------------------------------------------
    * Drop a trailing ".dta" (it is added back below). The test used to be
    * strrpos(...) == length - 3, which also held for a three-letter name
    * with no ".dta" (0 == 0) and cut it to nothing: filename(gdp) wrote
    * <path>/.dta.
    if length("`filename'") > 4 & substr("`filename'", -4, 4) == ".dta" {
        local filename = substr("`filename'", 1, length("`filename'") - 4)
    }
    local fullpath `"`path'/`filename'.dta"'
    local sidecarpath `"`fullpath'.provenance.json"'
    * The operating system's tools get the path made absolute, as Python's
    * os.path.abspath gave them (#334): -shell- runs cmd.exe, which cannot
    * start in a UNC working folder and starts in C:\Windows instead, so a
    * relative path would hash, or ask git about, the wrong place. The
    * sidecar's "path" keeps the path as given.
    local ospath `"`fullpath'"'
    if !ustrregexm(`"`path'"', "^([A-Za-z]:|[/\\~])") local ospath `"`c(pwd)'/`fullpath'"'
    local ospath = subinstr(`"`ospath'"', "\", "/", .)

    *----------------------------------------------------------
    * 4. isid contract
    *----------------------------------------------------------
    capture isid `idvars'
    if _rc != 0 {
        local rc = _rc
        noi di as error "{phang}[cso_toolkit.dw_save] idvars [`idvars'] do not uniquely identify the dataset (or contain missing). No file written.{p_end}"
        noi di as error "{phang}  Why: every output must be unique on its id variables, so a later merge or dw_compare is well defined.{p_end}"
        noi di as error "{phang}  Fix: find the duplicates with -duplicates report `idvars'-, then drop them or add the variable that tells them apart.{p_end}"
        error `rc'
    }
    * The id variables for the sidecar's "isid", abbreviations expanded.
    * idvars() may carry an -isid- option after a comma (missok); only the
    * names are expanded, and here, before anything is written: expanded
    * after the save, an option stopped dw_save with the file written and
    * no sidecar (review of #319).
    gettoken isid_names : idvars, parse(",")
    unab isid_vars : `isid_names'

    *----------------------------------------------------------
    * 4b. Collaboration model and multi-producer guards (#168)
    *
    * As R/Python dw_save: in a multi-producer project (cso_project.yml),
    * outside reviewer mode, replacing an output whose sidecar shows an
    * out-of-band change (the file's SHA-256 differs from the sidecar's)
    * or a concurrent write (another user wrote it after this session
    * started, and it did not arrive through git) stops unless -takeover-.
    * The hashing, timestamps, sidecar reading and git checks run natively
    * (#334): the operating system's hasher, clock and git through -shell-
    * (-_dw_shell-, -_dw_sha256-, -_dw_utc-, -_dw_git-) and a JSON reader in
    * Mata (-_dw_json-), in -_dw_preflight-. Without -shell-, or when the
    * file cannot be hashed, or the UTC clock cannot be read, a
    * multi-producer write stops: it cannot be guarded.
    *----------------------------------------------------------
    local me : env USERNAME
    foreach v in LOGNAME USER LNAME {
        if `"`me'"' == "" local me : env `v'
    }
    if `"`me'"' == "" local me `"`c(username)'"'
    quietly _dw_shell, probe
    local sh = r(ok)
    quietly dw_collaboration
    local multi = ("`r(model)'" == "multi-producer")
    local is_rev = ("$dw_mode" == "reviewer")
    local fired ""
    * guard: the guards ran (shell works, the UTC clock was read and the
    * file, if any, was hashed). nog: why not, for the message.
    local guard = `sh'
    local nog "-shell- does not run in this session"
    local nog_short "no shell"
    local now0 ""
    if `multi' & `sh' & !`is_rev' {
        * The concurrent guard compares UTC times: this session's start
        * (set by dw_collaboration) and the sidecar's written_at. Without a
        * UTC clock it cannot tell a concurrent write from an earlier one,
        * and this write's own written_at would be local time.
        quietly _dw_utc
        local now0 "`r(now)'"
        if "$dw_session_start" == "" | "`now0'" == "" {
            local guard 0
            local nog "the UTC clock could not be read (reg query, PowerShell or date -u), so a concurrent write cannot be told from an earlier one"
            local nog_short "no UTC clock"
        }
        else if "$DW_OSHASH_OK" != "1" {
            * The new file is hashed after the save. Without the OS hasher
            * or Java (Stata 17+) only Mata can, and only up to 1 MB, a size
            * not known before saving: find out now, on a small file of the
            * toolkit's own, whether one of the two runs. A success is kept
            * for the session.
            quietly findfile _dw_sha256.ado
            quietly _dw_sha256 using `"`r(fn)'"', nomata
            if "`r(sha256)'" != "" global DW_OSHASH_OK 1
            else {
                local guard 0
                local nog "the operating system's hasher does not run, nor does Java, and Mata can hash only files up to 1 MB, so the new file might not be hashed"
                local nog_short "no hasher"
            }
        }
    }
    if `multi' & `guard' {
        quietly _dw_preflight, path(`"`ospath'"') me(`"`me'"') start("$dw_session_start") `=cond(`is_rev', "reviewer", "")'
        * Reviewer mode runs no guards, so a file that cannot be hashed
        * does not stop it (Python's preflight(reviewer=True) writes).
        if !`is_rev' & !r(hashed) {
            local guard 0
            local nog "the file could not be hashed (no hasher, no Java, and too large for the Mata fallback)"
            local nog_short "the file could not be hashed"
        }
        foreach k in fired note previous_sha256 previous_user previous_written_at git_branch git_commit {
            local dwc_`k' `"`r(`k')'"'
        }
        local dwc_nwhy = r(nwhy)
        forvalues i = 1/`dwc_nwhy' {
            local dwc_why`i' `"`r(why`i')'"'
        }
    }
    if `multi' & !`guard' {
        if "`takeover'" == "" {
            noi di as error "{phang}[cso_toolkit.dw_save] Multi-producer project: cannot guard the write to `fullpath'.{p_end}"
            noi di as error "{phang}  Why: the guards hash the file with the operating system's hasher, read the UTC clock and ask git through -shell-, and `nog'.{p_end}"
            noi di as error "{phang}  Fix: allow -shell- (certutil, reg, git) and re-run; or run this write from R or Python; or, having checked nobody else is writing it, pass -takeover- (the write is recorded as an unguarded takeover).{p_end}"
            error 459
        }
        noi di as txt "{pstd}dw_save: takeover: writing `filename'.dta without the multi-producer guards (`nog_short').{p_end}"
    }
    else if `multi' {
        local fired `"`dwc_fired'"'
        if "`fired'" != "" & "`takeover'" == "" {
            noi di as error "{phang}[cso_toolkit.dw_save] Multi-producer project: refusing to replace `fullpath'.{p_end}"
            forvalues i = 1/`dwc_nwhy' {
                noi di as error `"{phang}  `dwc_why`i''{p_end}"'
            }
            noi di as error "{phang}  Fix: 1. Reconcile first: sync or pull the other change, check the file's history (git log, the sidecar's user and written_at), and re-run, OR{p_end}"
            noi di as error "{phang}  2. if you have checked it and mean to replace it, pass -takeover-; the takeover is recorded in the new sidecar.{p_end}"
            error 459
        }
        if "`fired'" != "" {
            noi di as txt "{pstd}dw_save: takeover: replacing `filename'.dta despite `fired' (recorded in the sidecar).{p_end}"
        }
        else if `"`dwc_note'"' != "" {
            noi di as txt `"{pstd}dw_save: note: `dwc_note'{p_end}"'
        }
    }

    *----------------------------------------------------------
    * 5. Compress (unless suppressed)
    *----------------------------------------------------------
    if "`nocompress'" == "" {
        quietly compress
    }

    *----------------------------------------------------------
    * 6. Capture schema for provenance sidecar (before save)
    *----------------------------------------------------------
    quietly count
    local n_rows = r(N)
    quietly describe, varlist
    local n_cols = r(k)
    local varnames `"`r(varlist)'"'

    * datasignature gives a content hash (SHA-1 of variables/values).
    * It is Stata-native, no external dep, and survives AppLocker.
    quietly datasignature
    local datasig `"`r(datasignature)'"'

    *----------------------------------------------------------
    * 7. Save
    *----------------------------------------------------------
    quietly save `"`fullpath'"', replace
    noi di as txt `"{pstd}dw_save: wrote `n_rows' x `n_cols' to `fullpath'{p_end}"'

    *----------------------------------------------------------
    * 8. Provenance sidecar (unless suppressed)
    *----------------------------------------------------------
    if "`nosidecar'" == "" {
        * With -shell-: the file's SHA-256 (the key every R/Python
        * integrity check compares, #191) and an ISO-8601 UTC written_at
        * that the R/Python concurrent-write guard can compare. Without it,
        * no sha256 and the local date and time, as before.
        local sha ""
        local now ""
        if `sh' {
            * Antivirus or a sync client can hold a file just written: try
            * the hash again, four times in all, half a second apart.
            forvalues try = 1/4 {
                capture quietly _dw_sha256 using `"`ospath'"'
                local hrc = _rc
                local sha ""
                if `hrc' == 0 local sha "`r(sha256)'"
                if "`sha'" != "" | `try' == 4 continue, break
                sleep 500
            }
            quietly _dw_utc
            local now "`r(now)'"
            if "`now'" == "" local now "`now0'"
        }
        if "`now'" == "" local now `"`c(current_date)' `c(current_time)'"'
        local user `"`me'"'
        local dwm  `"$dw_mode"'

        * Escape every value the user (or system) can influence before it
        * lands in the JSON. Windows paths contain backslashes; metadata
        * may contain quotes or newlines; downstream R dw_io readers will
        * reject malformed JSON.
        _dwsave_jsonesc, string(`"`fullpath'"')
        local esc_fullpath `"`r(out)'"'
        _dwsave_jsonesc, string(`"`now'"')
        local esc_now `"`r(out)'"'
        _dwsave_jsonesc, string(`"`user'"')
        local esc_user `"`r(out)'"'
        _dwsave_jsonesc, string(`"`dwm'"')
        local esc_dwm `"`r(out)'"'
        _dwsave_jsonesc, string(`"`datasig'"')
        local esc_datasig `"`r(out)'"'
        _dwsave_jsonesc, string(`"`idvars'"')
        local esc_idvars `"`r(out)'"'
        * "isid" as R and Python write it: the id variables, abbreviations
        * expanded (step 4 above), as a JSON array (step 4, decision 8,
        * docs/qa-audit-2026-12-05/decisions.md).
        local isid_json ""
        foreach v of local isid_vars {
            if `"`isid_json'"' != "" local isid_json `"`isid_json', "'
            local isid_json `"`isid_json'"`v'""'
        }

        tempname fh
        file open `fh' using `"`sidecarpath'"', write text replace

        file write `fh' "{" _n
        file write `fh' `"  "format": "dw_save.provenance/1","' _n
        file write `fh' `"  "path": "`esc_fullpath'","' _n
        file write `fh' `"  "written_at": "`esc_now'","' _n
        file write `fh' `"  "user": "`esc_user'","' _n
        file write `fh' `"  "dw_mode": "`esc_dwm'","' _n
        file write `fh' `"  "datasignature": "`esc_datasig'","' _n
        if "`sha'" != "" file write `fh' `"  "sha256": "`sha'","' _n
        if `multi' {
            * Lineage fields (multi-producer only, as R/Python): JSON
            * literals (quotes included; null when empty).
            if `guard' {
                foreach k in previous_sha256 previous_user previous_written_at git_branch git_commit {
                    if `"`dwc_`k''"' == "" local j_`k' "null"
                    else {
                        _dwsave_jsonesc, string(`"`dwc_`k''"')
                        local j_`k' `""`r(out)'""'
                    }
                }
            }
            else {
                foreach k in previous_sha256 previous_user previous_written_at git_branch git_commit {
                    local j_`k' "null"
                }
            }
            file write `fh' `"  "collaboration": "multi-producer","' _n
            foreach k in previous_sha256 previous_user previous_written_at git_branch git_commit {
                file write `fh' `"  "`k'": `j_`k'',"' _n
            }
            if "`takeover'" != "" {
                local over ""
                foreach f of local fired {
                    if `"`over'"' != "" local over `"`over', "'
                    local over `"`over'"`f'""'
                }
                if !`guard' local over `""unguarded""'
                file write `fh' `"  "takeover": { "user": "`esc_user'", "at": "`esc_now'", "overrode": [`over'] },"' _n
            }
        }
        file write `fh' `"  "schema": { "rows": `n_rows', "cols": `n_cols' },"' _n
        file write `fh' `"  "idvars": "`esc_idvars'","' _n
        file write `fh' `"  "isid": [`isid_json'],"' _n

        * Optional explicit metadata block
        file write `fh' `"  "metadata": {"' _n
        if `"`title'"' != "" {
            _dwsave_jsonesc, string(`"`title'"')
            file write `fh' `"    "title": "`r(out)'","' _n
        }
        if `"`producer'"' != "" {
            _dwsave_jsonesc, string(`"`producer'"')
            file write `fh' `"    "producer": "`r(out)'","' _n
        }
        if `"`sources'"' != "" {
            _dwsave_jsonesc, string(`"`sources'"')
            file write `fh' `"    "sources": "`r(out)'","' _n
        }
        if "`contact'" != "" {
            _dwsave_jsonesc, string(`"`contact'"')
            file write `fh' `"    "contact": "`r(out)'","' _n
        }
        if "`vintage'" != "" {
            _dwsave_jsonesc, string(`"`vintage'"')
            file write `fh' `"    "vintage": "`r(out)'","' _n
        }
        * Pass-through `metadata("key1 value1; key2 value2")` semicolon-separated
        if `"`metadata'"' != "" {
            local meta_remainder `"`metadata'"'
            while `"`meta_remainder'"' != "" {
                gettoken pair meta_remainder : meta_remainder, parse(";")
                local pair = trim(`"`pair'"')
                if `"`pair'"' != "" & `"`pair'"' != ";" {
                    gettoken k v : pair
                    local v = trim(`"`v'"')
                    _dwsave_jsonesc, string(`"`k'"')
                    local esc_k `"`r(out)'"'
                    _dwsave_jsonesc, string(`"`v'"')
                    local esc_v `"`r(out)'"'
                    file write `fh' `"    "`esc_k'": "`esc_v'","' _n
                }
                local meta_remainder = subinstr(`"`meta_remainder'"', ";", "", 1)
            }
        }
        file write `fh' `"    "_end": "true""' _n
        file write `fh' "  }" _n
        file write `fh' "}" _n
        file close `fh'

        noi di as txt `"{pstd}dw_save: wrote provenance sidecar -> `sidecarpath'{p_end}"'

        * The new file could not be hashed (decision 16,
        * docs/qa-audit-2026-12-05/decisions.md). The data and the sidecar
        * are in place, without "sha256". A guarded multi-producer write
        * stops here: the next writer's out-of-band guard would have no hash
        * to compare. Otherwise a warning.
        if `sh' & "`sha'" == "" {
            if `multi' & `guard' & !`is_rev' {
                noi di as error "{phang}[cso_toolkit.dw_save] Wrote `fullpath' but could not hash it: its sidecar has no sha256.{p_end}"
                noi di as error "{phang}  Why: no route could hash the new file in four tries (the operating system's hasher, Stata's Java, and Mata for files up to 1 MB); another program (antivirus, a sync client) may be holding it. Without the hash the next write's out-of-band guard, in any language, has nothing to compare.{p_end}"
                noi di as error "{phang}  Fix: the data and the rest of the sidecar are written. Once the file is free, run this dw_save again: it rewrites the file and its sidecar with the hash.{p_end}"
                error 459
            }
            noi di as txt `"{pstd}dw_save: warning: could not hash `filename'.dta; the sidecar has no sha256.{p_end}"'
        }
    }

    *----------------------------------------------------------
    * 9. Returns
    *----------------------------------------------------------
    return local path          `"`fullpath'"'
    return local sidecar       `"`sidecarpath'"'
    return scalar n_rows       = `n_rows'
    return scalar n_cols       = `n_cols'
    return local datasignature `"`datasig'"'

end
