*! version 1.7 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo
*! v1.1: the Z: size check reads sizes with -checksum- (it called a
*!       filesize() function Stata does not have, and stopped the read)
*! v1.2: -nofallback_canonical- turns the fallback off (it did nothing)
*! v1.3: reads .tsv, .csv.gz and .tsv.gz, as dw_save now writes them; the
*!       progress line follows dw_verbosity. A CSV or TSV header keeps its
*!       case, as in R and Python (it was lower-cased): case(lower) for the
*!       old names. A CSV or TSV cell that is exactly NA is read as missing,
*!       as in R and Python (#410)
*! v1.4: a path that starts with http:// or https:// goes through the
*!       remote-URL freeze (_dw_url_freeze), as in R and Python: allowlisted
*!       URLs only, a frozen copy read as is, a reviewer never fetches
*! v1.5: a CSV or TSV cell of whitespace only (spaces, tabs, a no-break
*!       space or any other Unicode space, quoted or not) is read as
*!       missing, as in R and Python, and a number column with such a cell
*!       still becomes numeric. A CSV or TSV is read as UTF-8, as R and
*!       Python read it; import delimited guessed, and read a UTF-8 file as
*!       Latin-1 in some sessions (#320)
*! v1.6: reads .xlsm (#358). In an .xlsx or .xlsm, a cell that is exactly NA
*!       and a cell of whitespace only are missing, as in a CSV and as in R
*!       and Python, and a column of numbers or dates with such a cell is
*!       still one of numbers or dates (#605)
*! v1.7: in a CSV or TSV, NaN and Excel's error values such as #N/A are missing
*!       in a column whose other cells are all numbers, with a warning, as in R
*!       and Python. In an .xlsx or .xlsm, the numbers, dates and logical values
*!       of a text column are written as in R and Python

* dw_use -- Stata sibling of the R / Python dw_use() helper.
*
* Read a file from the warehouse, dispatching on the extension. Same
* mode contract as the R / Python siblings: producer-mode reads are
* local-first (fall back to canonical), reviewer-mode reads are
* network-first (Teams -> Z: -> local with provenance warning ->
* hard-stop).
*
* Supported extensions:
*   .dta   -> use
*   .csv   -> import delimited
*   .tsv   -> import delimited, delimiters(tab)
*   .csv.gz / .tsv.gz -> decompressed with Java (Stata 17+), then as above
*   .xlsx / .xlsm -> import excel, firstrow
*
* For each canonical read the helper also runs a non-blocking Z:
* drive integrity check (size by default; Stata `datasignature` deep
* hash when verify_z(sha256) is passed). Mismatch emits a warning;
* the read still completes.
*
* Provenance: when a sibling .provenance.json sidecar exists, the
* helper stashes the recorded datasignature into r(prov_datasignature)
* and computes the live datasignature post-read; mismatches are
* surfaced via r(prov_status) without aborting the read.
*
* Out of scope (Stata-side, v0.4.0): .parquet, .rds / .rdata. Pipelines
* needing those formats should route through R / Python on the
* producer side and dw_save() to .dta for Stata consumption.

cap program drop dw_use
program define   dw_use, rclass

    local n_before = 0$DW_WARN_N
    * The toolkit's own reads are not among a run's inputs (_dw_run_list).
    local unlisted "$CSO_UNLISTED"
    global CSO_UNLISTED ""
    syntax , FILEname(string) ///
        [ Path(string)        ///
          AS(string)          ///
          COLs(string)        ///
          VERIFY_z(string)    ///
          CASE(string)        ///
          FILLz(string)       ///
          noFALLBACK_canonical ]
    _dw_mode, fn(dw_use)
    _dw_z_check setting, fn(dw_use) value(`"`fillz'"')
    local fillz "`r(fill)'"

    *---------------------------------------------------------------
    * 1. Defaults + flag normalisation
    *---------------------------------------------------------------
    * `fallback_canonical` defaults to TRUE (matches R / Python), and
    * `nofallback_canonical` is the opt-out. Declared as noFALLBACK_canonical,
    * the option accepts either spelling and the local holds
    * "nofallback_canonical" only for the opt-out. Declaring FALLBACK_canonical
    * and NOFALLBACK_canonical side by side, as before, made Stata read
    * `nofallback_canonical` as turning the first off and set neither local,
    * so the opt-out did nothing.
    if "`fallback_canonical'" == "nofallback_canonical" {
        local fb 0
    }
    else {
        local fb 1
    }

    * verify_z accepts: empty (default = size), "size", "sha256",
    * or "off". Anything else errors.
    if "`verify_z'" == "" local verify_z "size"
    * case(): the variable names of a CSV or TSV, as -import delimited-'s
    * option. preserve (the default) keeps the header's case, as R and
    * Python do; lower was the default before v1.3.
    if "`case'" == "" local case "preserve"
    if !inlist("`case'", "preserve", "lower", "upper") {
        noi di as error `"{phang}[cso_toolkit.dw_use] case() must be preserve, lower or upper; got `case'.{p_end}"'
        noi di as error "{phang}  Fix: drop case() to keep the header's case, or pass case(lower) for lower-case names.{p_end}"
        error 198
    }
    if !inlist("`verify_z'", "size", "sha256", "off") {
        noi di as error ///
            `"{phang}[cso_toolkit.dw_use] verify_z() must be one of "size", "sha256", or "off"; got `verify_z'.{p_end}"'
        noi di as error ///
            `"{phang}  Fix: drop verify_z() to take the default ("size"), or pick a supported value.{p_end}"'
        error 198
    }

    * Default extension: if `filename()` has no dot, assume `.dta` so
    * callers can write `dw_use, filename("dw_ed_edu")` mirroring the
    * `dw_save, filename("dw_ed_edu")` convention.
    if strpos(`"`filename'"', ".") == 0 {
        local filename `"`filename'.dta"'
    }

    * Path may be empty when the caller passes an absolute filename.
    if `"`path'"' != "" {
        local fullpath `"`path'/`filename'"'
    }
    else {
        local fullpath `"`filename'"'
    }

    *---------------------------------------------------------------
    * 2. Resolve the read path (mode-branched)
    *---------------------------------------------------------------
    local resolved ""
    local resolution "literal"

    if ustrregexm(`"`fullpath'"', "^[Hh][Tt][Tt][Pp][Ss]?://") {
        * Remote-URL freeze: the allowlist, then the frozen copy (fetched
        * once by a producer, never by a reviewer).
        _dw_url_freeze `"`fullpath'"'
        local resolved `"`r(path)'"'
        local resolution "frozen_url"
        _dw_run_list fetch `"`resolved'"', fn(dw_use) status(`r(status)') url(`"`fullpath'"')
    }
    else if inlist("$dw_mode", "reviewer", "publisher") {
        local who = cond("$dw_mode" == "publisher", "Publisher", "Reviewer")
        * Network-first: Teams canonical -> Z: drive -> repo-local.
        * If the caller passed a path that is ALREADY canonical or Z:,
        * skip the prefix-swap and accept the literal first so a
        * caller doing `dw_use, filename("...", path("$teamsWrkDataCanonical/..."))`
        * does not falsely hard-stop with `nofallback_canonical`.
        quietly dw_is_canonical `"`fullpath'"'
        if r(canonical) {
            local where = cond(`"`r(where)'"' == "Z: drive", "z_mirror", "teams_canonical")
            capture confirm file `"`fullpath'"'
            if _rc == 0 {
                local resolved `"`fullpath'"'
                local resolution "`where'"
            }
        }

        * The file's places in the deposit and on Z:, as dw_save finds them:
        * r(z) is empty when $dw_z_available is not set.
        _dw_places `"`fullpath'"'
        local teams_alt `"`r(teams)'"'
        local z_alt `"`r(z)'"'

        * 2a. Try Teams canonical
        if "`resolved'" == "" & `"`teams_alt'"' != "" {
            capture confirm file `"`teams_alt'"'
            if _rc == 0 {
                local resolved `"`teams_alt'"'
                local resolution "teams_canonical"
            }
        }

        * 2b. Try Z: drive mirror (derived from Teams canonical)
        if "`resolved'" == "" & `"`z_alt'"' != "" {
            capture confirm file `"`z_alt'"'
            if _rc == 0 {
                _dw_warn USE_Z_COPY, fn(dw_use) path(`"`z_alt'"') ///
                    message(`"The deposit does not have `filename', or cannot be reached: its copy on Z: was read, `z_alt'."') ///
                    why("the two shared stores should hold the same file, and only one has it.") ///
                    fix("check that Teams is in sync; if the file is not in the deposit, ask the producer to save it again.")
                local resolved `"`z_alt'"'
                local resolution "z_mirror"
            }
        }

        * 2c. Repo-local fallback with provenance warning
        if "`resolved'" == "" & `fb' == 1 {
            capture confirm file `"`fullpath'"'
            if _rc == 0 {
                _dw_warn USE_LOCAL_COPY, fn(dw_use) path(`"`fullpath'"') ///
                    message(`"`who'-mode canonical paths unavailable; falling back to repo-local copy at `fullpath'."') ///
                    why("nothing says that this copy is the deposited file, so a result made from it is not a review.") ///
                    fix("reconnect to Teams or Z: and run it again.")
                local resolved `"`fullpath'"'
                local resolution "local_fallback"
            }
        }

        * 2d. Hard-stop
        if "`resolved'" == "" {
            _dw_warn FILE_NOT_FOUND, fn(dw_use) rc(601) path(`"`fullpath'"') ///
                message("`who'-mode read: file `filename' not found on Teams, Z:, or in the repo.") ///
                fix("the producer has not deposited this artifact yet, or your network mount is missing. Contact the sector producer.")
        }
    }
    else {
        * Producer / unknown mode -- local-first with canonical fallback (v0.3.0)
        capture confirm file `"`fullpath'"'
        if _rc == 0 {
            local resolved `"`fullpath'"'
            local resolution "literal"
        }
        else if `fb' == 1 {
            * Try canonical equivalents
            foreach k in RawData WrkData Folder {
                if `"`resolved'"' != "" continue
                _dw_swap_root `"`fullpath'"' `"${teams`k'}"' `"${teams`k'Canonical}"'
                local alt `"`r(path)'"'
                if `"`alt'"' == "" continue
                capture confirm file `"`alt'"'
                if _rc == 0 {
                    local resolved `"`alt'"'
                    local resolution "teams_canonical"
                }
            }
        }
        if "`resolved'" == "" {
            _dw_warn FILE_NOT_FOUND, fn(dw_use) rc(601) path(`"`fullpath'"') ///
                message("File not found at literal path or under any configured canonical root: `fullpath'.") ///
                fix("confirm the file was produced by the upstream pipeline, or that team*Canonical globals are set to the right roots.")
        }
    }

    *---------------------------------------------------------------
    * 3. Read sibling .provenance.json (if present) -- best effort
    *---------------------------------------------------------------
    local sidecar `"`resolved'.provenance.json"'
    local prov_datasig ""
    capture confirm file `"`sidecar'"'
    if _rc == 0 {
        * Naive substring scan rather than a real JSON parse to keep
        * the helper dependency-free. Looks for `"datasignature": "..."`.
        tempname pfh
        file open `pfh' using `"`sidecar'"', read text
        file read `pfh' pline
        while r(eof) == 0 {
            local p `"`pline'"'
            local idx = strpos(`"`p'"', `""datasignature""')
            if `idx' > 0 {
                local rest = substr(`"`p'"', `idx', .)
                local q1 = strpos(`"`rest'"', ":") + 1
                local tail = trim(substr(`"`rest'"', `q1', .))
                * `tail' looks like:  "abc123...",
                if substr(`"`tail'"', 1, 1) == `"""' {
                    local tail = substr(`"`tail'"', 2, .)
                    local q2 = strpos(`"`tail'"', `"""')
                    if `q2' > 0 {
                        local prov_datasig = substr(`"`tail'"', 1, `q2' - 1)
                    }
                }
            }
            file read `pfh' pline
        }
        file close `pfh'
    }

    *---------------------------------------------------------------
    * 4. Auto-dispatch by extension
    *---------------------------------------------------------------
    local fname_lc = strlower(`"`filename'"')
    local ext ""
    local dot = strrpos(`"`fname_lc'"', ".")
    if `dot' > 0 {
        local ext = substr(`"`fname_lc'"', `dot' + 1, .)
    }
    * A gzipped CSV or TSV (.csv.gz, .tsv.gz): decompress it to a temporary
    * file with Java's GZIPInputStream, then read that.
    local readpath `"`resolved'"'
    if "`ext'" == "gz" {
        local inner = substr(`"`fname_lc'"', 1, `dot' - 1)
        local ext ""
        if substr(`"`inner'"', -4, 4) == ".csv" local ext "csv"
        if substr(`"`inner'"', -4, 4) == ".tsv" local ext "tsv"
        if "`ext'" == "" {
            _dw_warn FORMAT_NOT_SUPPORTED, fn(dw_use) rc(198) path(`"`resolved'"') ///
                message("Unsupported file extension (path: `resolved').") ///
                why("of gzipped files, the Stata side reads .csv.gz and .tsv.gz only.") ///
                fix("decompress the file first, or read it from R or Python.")
        }
        tempfile gunz
        local src `"`resolved'"'
        local dst `"`gunz'"'
        local gzok ""
        if c(stata_version) >= 17 {
            * One line and no braces: Stata 16 has no -java:-. The paths go
            * through sfi.
            capture java: java.util.zip.GZIPInputStream _dwui = new java.util.zip.GZIPInputStream(new java.io.FileInputStream(com.stata.sfi.Macro.getLocal("src"))); java.io.FileOutputStream _dwuo = new java.io.FileOutputStream(com.stata.sfi.Macro.getLocal("dst")); byte[] _dwub = new byte[1048576]; int _dwun; while ((_dwun = _dwui.read(_dwub)) > 0) _dwuo.write(_dwub, 0, _dwun); _dwui.close(); _dwuo.close(); com.stata.sfi.Macro.setLocal("gzok", "1");
            capture java: _dwui.close();
            capture java: _dwuo.close();
        }
        if "`gzok'" != "1" {
            noi di as error "{phang}[cso_toolkit.dw_use] Could not decompress `resolved'.{p_end}"
            noi di as error "{phang}  Why: Stata decompresses with Java (Stata 17 or later), and Java did not run or the file is not gzip.{p_end}"
            noi di as error "{phang}  Fix: decompress the file first, or read it in Stata 17 or later with Java available.{p_end}"
            error 693
        }
        local readpath `"`gunz'"'
    }

    local cols_clause ""
    if `"`cols'"' != "" {
        local cols_clause `"keepvars(`cols')"'
    }

    if "`ext'" == "dta" {
        if `"`cols'"' != "" {
            quietly use `cols' using `"`resolved'"', clear
        }
        else {
            quietly use `"`resolved'"', clear
        }
    }
    else if inlist("`ext'", "csv", "tsv") {
        local delim ""
        if "`ext'" == "tsv" local delim "delimiters(tab)"
        * Read as UTF-8, as R and Python read it and dw_save writes it (as
        * dw_groupings reads its CSV). Left to guess, import delimited read
        * the same UTF-8 file as Latin-1 in some sessions, so a no-break
        * space became two characters (#320).
        quietly import delimited `"`readpath'"', clear varnames(1) bindquote(strict) stringcols(_all) case(`case') encoding(utf-8) `delim'
        * Promote each numeric-looking column independently. Wrapping
        * `destring _all` in a single `capture` would let one
        * non-convertible variable abort the whole pass, leaving every
        * later column as a string -- so loop instead so each variable
        * gets its own try.  Variables that can't be cleanly converted
        * stay as strings (no data loss).
        * A cell that is exactly NA is missing, as R's and Python's
        * readers read it (#410); Stata's missing string is "". So is a
        * cell of whitespace only (#320). Both are cleared before the
        * numeric pass, so a numeric column with such a cell still becomes
        * numeric.
        _dwu_clear_missing
        _dwu_no_number `"`resolved'"'
        quietly describe, varlist
        foreach v of varlist `r(varlist)' {
            capture quietly destring `v', replace
        }
    }
    else if inlist("`ext'", "xlsx", "xlsm") {
        quietly import excel `"`resolved'"', firstrow clear
        _dwu_clear_missing
        if "`r(cleared)'" != "" _dwu_excel_types `"`resolved'"' `r(cleared)'
        _dwu_excel_text `"`resolved'"'
    }
    else {
        _dw_warn FORMAT_NOT_SUPPORTED, fn(dw_use) rc(198) path(`"`resolved'"') ///
            message("Unsupported file extension .`ext' (path: `resolved').") ///
            d1("Supported on the Stata side: .dta, .csv, .tsv, .csv.gz, .tsv.gz, .xlsx, .xlsm.") ///
            fix("for .parquet / .rds route through R / Python and dw_save() to .dta.")
    }

    quietly count
    local n_rows = r(N)
    quietly describe, varlist
    local n_cols = r(k)
    local varnames `"`r(varlist)'"'

    *---------------------------------------------------------------
    * 5. Provenance check (best effort -- non-blocking)
    *---------------------------------------------------------------
    local prov_status "no_sidecar"
    local live_datasig ""
    if "`ext'" == "dta" {
        capture quietly datasignature
        if _rc == 0 {
            local live_datasig `"`r(datasignature)'"'
        }
        if "`prov_datasig'" != "" & "`live_datasig'" != "" {
            if "`prov_datasig'" == "`live_datasig'" {
                local prov_status "match"
            }
            else {
                local prov_status "mismatch"
                _dw_warn USE_FILE_CHANGED, fn(dw_use) path(`"`resolved'"') ///
                    message("Provenance datasignature mismatch: the record says `prov_datasig', the data give `live_datasig'. The data were read.") ///
                    why("the file was changed after its record was written.") ///
                    fix("find out who changed it; the producer can save it again.")
            }
        }
        else if "`prov_datasig'" != "" {
            local prov_status "stata_live_failed"
        }
    }

    *---------------------------------------------------------------
    * 6. Z: integrity check (non-blocking)
    *---------------------------------------------------------------
    local z_status "skipped"
    local z_here = inlist(lower(strtrim("$dw_z_available")), "1", "true", "yes", "on", "t")
    if "`verify_z'" != "off" & `z_here' & "$dwZDrive" != "" & "$teamsFolderCanonical" != "" {
        _dw_swap_root `"`resolved'"' `"$teamsFolderCanonical"' `"$dwZDrive"'
        local z_path `"`r(path)'"'
        if `"`z_path'"' != "" {
            capture confirm file `"`z_path'"'
            if _rc != 0 {
                local z_status "z_missing"
                _dw_warn USE_COPIES_DIFFER, fn(dw_use) path(`"`resolved'"') ///
                    message(`"Z: mirror missing: `z_path'. The Teams file was read."') ///
                    why("the two shared stores should hold the same file; one was not updated, or was changed by hand.") ///
                    fix("find out which copy is right (dw_verify_z), then ask the producer to save the file again.")
            }
            else if "`verify_z'" == "size" {
                * -checksum- gives the length in bytes as r(filelen).
                * (Stata has no filesize() function: calling one stopped
                * every read of a canonical file with a Z: copy, r(133).)
                quietly checksum `"`resolved'"'
                local primary_size = r(filelen)
                quietly checksum `"`z_path'"'
                local z_size       = r(filelen)
                if `primary_size' == `z_size' {
                    local z_status "match_size"
                }
                else {
                    local z_status "size_mismatch"
                    _dw_warn USE_COPIES_DIFFER, fn(dw_use) path(`"`resolved'"') ///
                        message(`"Z: mirror size mismatch: Teams `primary_size' bytes, Z: `z_size' bytes. The Teams file was read."') ///
                        why("the two shared stores should hold the same file; one was not updated, or was changed by hand.") ///
                        fix("find out which copy is right (dw_verify_z), then ask the producer to save the file again.")
                }
            }
            else if "`verify_z'" == "sha256" {
                * Compare via Stata-native datasignature -- only works
                * for the .dta path that is currently in memory; the
                * helper requires a temporary swap to load the Z:
                * sibling, hash it, and reload the primary.
                if "`ext'" == "dta" {
                    preserve
                    capture noisily use `"`z_path'"', clear
                    if _rc == 0 {
                        capture quietly datasignature
                        local z_sig `"`r(datasignature)'"'
                    }
                    restore
                    if "`z_sig'" != "" & "`live_datasig'" != "" {
                        if "`z_sig'" == "`live_datasig'" {
                            local z_status "match_sha256"
                        }
                        else {
                            local z_status "sha256_mismatch"
                            _dw_warn USE_COPIES_DIFFER, fn(dw_use) path(`"`resolved'"') ///
                                message(`"Z: mirror content mismatch: the data signature is `live_datasig' on Teams and `z_sig' on Z:. The Teams file was read."') ///
                                why("the two shared stores should hold the same file; one was not updated, or was changed by hand.") ///
                                fix("find out which copy is right (dw_verify_z), then ask the producer to save the file again.")
                        }
                    }
                    else {
                        local z_status "sha256_unavailable"
                    }
                }
                else {
                    local z_status "sha256_unsupported_for_ext"
                }
            }
        }
    }

    *---------------------------------------------------------------
    * 6b. Reviewer: a file of the deposit that this run only reads, and that
    *     is not complete on Z:, is listed, or added there (_dw_review reads)
    *---------------------------------------------------------------
    if "$dw_mode" == "reviewer" {
        capture noisily _dw_review reads `"`resolved'"', fill(`fillz')
        if _rc {
            local rc = _rc
            _dw_warn REVIEW_CHECK_FAILED, fn(dw_use) path(`"`resolved'"') ///
                message(`"The list of the files only read could not be brought up to date with `filename' (error `rc'). The file itself was read."') ///
                why("Z: or the folder for records could not be read or written.") ///
                fix("check the folder dw_records_dir names, then read the file again.")
        }
    }

    * 6c. In a run, the file is one of its inputs.
    if "`unlisted'" == "" _dw_run_list input `"`resolved'"'

    *---------------------------------------------------------------
    * 7. as() coercion (only `as(data.frame)`-equivalent supported in
    *    Stata; documented for parity with R/Python signatures)
    *---------------------------------------------------------------
    if `"`as'"' != "" & "`as'" != "data.frame" {
        noi di as text ///
            "{phang}[cso_toolkit.dw_use] Note: as(`as') is documented for R / Python parity; Stata returns the read dataset in memory regardless.{p_end}"
    }

    *---------------------------------------------------------------
    * 8. Returns
    *---------------------------------------------------------------
    return local resolved          `"`resolved'"'
    return local resolution        "`resolution'"
    return local sidecar           `"`sidecar'"'
    return local prov_datasignature `"`prov_datasig'"'
    return local live_datasignature `"`live_datasig'"'
    return local prov_status       "`prov_status'"
    return local z_status          "`z_status'"
    return scalar n_rows           = `n_rows'
    return scalar n_cols           = `n_cols'

    if ("$dw_verbose" != "0" | "$dw_debug" == "1") {
        noi di as txt `"{pstd}dw_use: read `n_rows' x `n_cols' from `resolved' (resolution=`resolution', z=`z_status').{p_end}"'
    }
    quietly dw_warnings, from(`n_before')
    return add
end

* _dwu_clear_missing: a text cell that is exactly NA, or whitespace only,
* becomes "", Stata's missing string. r(cleared) lists the variables that had
* one. The class lists the Unicode White_Space characters, as R's
* .DW_WS_CLASS and Python's _WS_CHARS do, and as dw_compare trims them: tab to
* carriage return, space, next line, no-break space, ogham space mark, en quad
* to hair space, the line and paragraph separators, narrow no-break space,
* medium mathematical space, ideographic space.
cap program drop _dwu_clear_missing
program define   _dwu_clear_missing, rclass
    local ws "[\x{0009}-\x{000D}\x{0020}\x{0085}\x{00A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}]"
    local cleared
    quietly ds, has(type string)
    foreach v in `r(varlist)' {
        quietly count if `v' == "NA" | ustrregexm(`v', "^`ws'+$")
        if r(N) == 0 continue
        quietly replace `v' = "" if `v' == "NA" | ustrregexm(`v', "^`ws'+$")
        local cleared `cleared' `v'
    }
    return local cleared `cleared'
end

* _dwu_no_number <file>: in a column whose other cells are all numbers, NaN,
* #N/A and the like are missing, as R's fread() reads them, with a warning. The
* list is the one of R (.DW_NO_NUMBER) and Python (_NO_NUMBER). In a text
* column they are text.
cap program drop _dwu_no_number
program define   _dwu_no_number
    gettoken file : 0
    local none "^[ \t]*[+-]?(NaN|nan|NAN|NaNQ|NaN%|qNaN|sNaN|1\.#(IND|QNAN|SNAN)|#(N/A|VALUE!|REF!|NUM!|NAME\?|NULL!|DIV/0!))[ \t]*$"
    local n 0
    local cols
    local said
    tempvar hit
    quietly ds, has(type string)
    foreach v in `r(varlist)' {
        capture drop `hit'
        quietly gen byte `hit' = ustrregexm(`v', "`none'")
        quietly count if `hit'
        local k = r(N)
        if `k' == 0 continue
        quietly count if !`hit' & `v' != "" & missing(real(`v'))
        if r(N) > 0 continue
        quietly levelsof `v' if `hit', local(these) clean
        local said : list said | these
        quietly replace `v' = "" if `hit'
        local n = `n' + `k'
        local cols `cols' `v'
    }
    if `n' == 0 exit
    capture drop `hit'
    local said : list sort said
    local cols : subinstr local cols " " ", ", all
    local said : subinstr local said " " ", ", all
    _dw_warn USE_CELLS_AS_MISSING, fn(dw_use) path(`"`file'"') ///
        message("`n' cell(s) read as missing in the number column(s) `cols': `said'.") ///
        why("the other cells of each column are numbers, and these spellings, such as NaN and Excel's error values, stand for no number.") ///
        fix("nothing, if no value is what they mean; otherwise correct them in the file or where it comes from.")
end

* _dwu_excel_types <file> <varlist>: import excel reads a column of numbers or
* dates as text when one cell is text. For the variables whose text cells were
* just cleared, ask the workbook what the other cells are, and give a column
* of numbers or dates its type back. A column that holds any text cell, a
* code such as 01 included, stays text.
* The workbook is opened as a temporary copy: Mata's xl() saves a book it
* closes, even one it only read.
cap program drop _dwu_excel_types
program define   _dwu_excel_types
    gettoken file vars : 0
    quietly ds
    local all `r(varlist)'
    quietly import excel using `"`file'"', describe
    local sheet `"`r(worksheet_1)'"'
    local range "`r(range_1)'"
    tempfile stub
    local book "`stub'.xlsx"
    quietly copy `"`file'"' "`book'"
    foreach v of local vars {
        local j : list posof "`v'" in all
        tempvar num
        quietly gen double `num' = .
        local ok 0
        local dates 0
        capture mata: _dwu_excel_column(st_local("book"), st_local("sheet"), st_local("range"), `j', st_local("num"))
        if _rc | "`ok'" != "1" continue
        * A date comes as text such as 02jan2020 or 02jan2020 12:30:00.
        quietly count if `v' != "" & !regexm(`v', "^[0-9][0-9][a-z][a-z][a-z][0-9][0-9][0-9][0-9]")
        if r(N) == 0 {
            quietly count if strpos(`v', ":")
            if r(N) > 0 {
                quietly replace `num' = cond(strpos(`v', ":"), clock(`v', "DMYhms"), cofd(date(`v', "DMY")))
                format `num' %tc
            }
            else {
                quietly replace `num' = date(`v', "DMY")
                format `num' %td
            }
        }
        else if "`dates'" == "1" {
            * Or as Excel's short date, 1/2/2020. The number counts days from
            * 30 December 1899; the text must name the same day, or the
            * column stays text (a workbook may count from 1904).
            quietly replace `num' = floor(`num') + td(30dec1899)
            quietly count if `v' != "" & `num' != date(`v', "MDY") & `num' != date(`v', "DMY")
            if r(N) > 0 continue
            format `num' %td
        }
        else quietly compress `num'
        local lbl : variable label `v'
        order `num', after(`v')
        drop `v'
        rename `num' `v'
        label variable `v' `"`lbl'"'
    }
    capture erase "`book'"
end

* _dwu_excel_text <file>: a column with a text cell is text, and import excel
* writes its other cells in Stata's own way: .5, 02jan2020, and 1 for TRUE. They
* are written as R and Python give them: 0.5, the number Excel holds for the
* date (43832), TRUE. A text cell stays as it is.
cap program drop _dwu_excel_text
program define   _dwu_excel_text
    gettoken file : 0
    quietly ds
    local all `r(varlist)'
    local look
    quietly ds, has(type string)
    foreach v in `r(varlist)' {
        quietly count if regexm(`v', "^-?[0-9]*[.][0-9]|^[01]$|e[+-][0-9]+$|^[0-9][0-9][a-z][a-z][a-z][0-9][0-9][0-9][0-9]|^[0-9]+[/:][0-9]+[/:][0-9]+|^[0-9]+$")
        if r(N) > 0 local look `look' `v'
    }
    if "`look'" == "" exit
    quietly import excel using `"`file'"', describe
    local sheet `"`r(worksheet_1)'"'
    local range "`r(range_1)'"
    tempfile stub
    local book "`stub'.xlsx"
    quietly copy `"`file'"' "`book'"
    foreach v of local look {
        local j : list posof "`v'" in all
        capture mata: _dwu_excel_retext(st_local("book"), st_local("sheet"), st_local("range"), `j', "`v'")
    }
    capture erase "`book'"
end

version 16
mata:
// Local ok is 1, and the variable num holds the numbers, when every cell of
// column j that is not text cleared by the caller is a number or a date.
// Local dates is 1 when they are all dates.
void _dwu_excel_column(string scalar file, string scalar sheet, string scalar range,
                       real scalar j, string scalar num)
{
    class xl scalar b
    string scalar v, col
    string colvector type, text
    real scalar i, c, r
    v = tokens(st_local("all"))[j]
    text = st_sdata(., v)
    if (!any(text :!= "")) return
    // The first cell of the sheet's range, such as A1.
    if (!regexm(range, "^([A-Z]+)([0-9]+):")) return
    col = regexs(1)
    r = strtoreal(regexs(2))
    c = 0
    for (i = 1; i <= strlen(col); i++) c = c * 26 + ascii(substr(col, i, 1)) - 64
    b = xl()
    b.load_book(file)
    b.set_sheet(sheet)
    b.set_mode("open")
    type = b.get_cell_type((r + 1, r + st_nobs()), c + j - 1)
    if (all((type :== "numeric") :| (strpos(type, "date") :> 0) :| (text :== ""))) {
        st_local("dates", strofreal(all((strpos(type, "date") :> 0) :| (text :== ""))))
        st_store(., num, b.get_number((r + 1, r + st_nobs()), c + j - 1))
        st_local("ok", "1")
    }
    b.close_book()
}

// Column j of the sheet is the string variable v: write its cells that are
// not text in the form R's readxl gives.
void _dwu_excel_retext(string scalar file, string scalar sheet, string scalar range,
                       real scalar j, string scalar v)
{
    class xl scalar b
    string scalar col
    string colvector type, text
    real colvector num
    real scalar i, c, r
    if (!regexm(range, "^([A-Z]+)([0-9]+):")) return
    col = regexs(1)
    r = strtoreal(regexs(2))
    c = 0
    for (i = 1; i <= strlen(col); i++) c = c * 26 + ascii(substr(col, i, 1)) - 64
    text = st_sdata(., v)
    b = xl()
    b.load_book(file)
    b.set_sheet(sheet)
    b.set_mode("open")
    type = b.get_cell_type((r + 1, r + st_nobs()), c + j - 1)
    num = b.get_number((r + 1, r + st_nobs()), c + j - 1)
    b.close_book()
    for (i = 1; i <= rows(text); i++) {
        if (text[i] == "") continue
        // A logical cell has the type blank, and the text 1 or 0.
        if (type[i] == "blank") {
            if (text[i] == "1") text[i] = "TRUE"
            else if (text[i] == "0") text[i] = "FALSE"
        }
        else if ((type[i] == "numeric" | strpos(type[i], "date") > 0) & num[i] < .) text[i] = _dwu_g16(num[i])
    }
    if (max(strlen(text)) <= 2045) stata("quietly recast str" + strofreal(max(strlen(text) \ 1)) + " " + v + ", force")
    st_sstore(., v, text)
}

// A number as C's %.16g writes it: 0.5, 100000, 1e+20.
string scalar _dwu_g16(real scalar x)
{
    string scalar t, d, sign
    real scalar e
    if (x == 0) return("0")
    sign = x < 0 ? "-" : ""
    t = strtrim(strofreal(abs(x), "%24.15e"))
    e = strtoreal(substr(t, strpos(t, "e") + 1, .))
    d = subinstr(substr(t, 1, strpos(t, "e") - 1), ".", "")
    while (strlen(d) > 1 & substr(d, -1, 1) == "0") d = substr(d, 1, strlen(d) - 1)
    if (e < -4 | e >= 16) {
        return(sign + substr(d, 1, 1) + (strlen(d) > 1 ? "." + substr(d, 2, .) : "") +
               "e" + (e < 0 ? "-" : "+") + (abs(e) < 10 ? "0" : "") + strofreal(abs(e)))
    }
    if (e < 0) return(sign + "0." + (-e - 1) * "0" + d)
    if (strlen(d) <= e + 1) return(sign + d + (e + 1 - strlen(d)) * "0")
    return(sign + substr(d, 1, e + 1) + "." + substr(d, e + 2, .))
}
end
