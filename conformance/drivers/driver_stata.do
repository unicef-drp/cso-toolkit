*===================================================================
* Parity certificate driver -- Stata
*-------------------------------------------------------------------
* Runs the parity cases Stata implements against the ado files in this
* working tree (stata/src) and writes one output per case into
* $CERT_OUT: <id>.csv (kind "values") or <id>.json (kind "json"); a case
* that stops writes <id>.error.txt. Mirror of driver_r.R.
*
* conformance/certify.py writes a small do-file that sets the globals
* below, then runs this one in batch (Windows: StataMP-64.exe /e do ...).
*   CERT_CASES  case ids, space separated
*   CERT_FIX    conformance/fixtures
*   CERT_OUT    output folder for this language
*   CERT_ADO    stata/src
*===================================================================

version 17
clear all
set more off
set varabbrev off
adopath ++ "$CERT_ADO"
global dw_mode ""
capture mkdir "$CERT_OUT/_work"
global CERT_WORK "$CERT_OUT/_work"

* ---- helpers -------------------------------------------------------

* Write one line of JSON as <id>.json.
program define _cert_json
    syntax , id(string) body(string asis)
    tempname fh
    file open `fh' using "$CERT_OUT/`id'.json", write text replace
    file write `fh' `body' _n
    file close `fh'
end

* Run a command under capture; return its rc and whether its output
* carried the [cso_toolkit.<fn>] envelope (Stata cannot catch the text
* of an error, so the command runs inside a log that is then searched).
program define _cert_try, rclass
    syntax , id(string) cmd(string asis)
    local lf "$CERT_WORK/`id'_try.log"
    capture log close _certtry
    quietly log using "`lf'", text replace name(_certtry)
    capture noisily `cmd'
    local rc = _rc
    quietly log close _certtry
    local env 0
    tempname fh
    file open `fh' using "`lf'", read text
    file read `fh' line
    while r(eof) == 0 {
        if strpos(`"`macval(line)'"', "[cso_toolkit.") local env 1
        file read `fh' line
    }
    file close `fh'
    return scalar rc = `rc'
    return scalar envelope = `env'
end

program define _cert_bool, rclass
    args x
    return local s = cond(`x', "true", "false")
end

* Export the data in memory as <id>.csv, numbers at full precision.
program define _cert_export
    args id
    quietly ds, has(type numeric)
    if "`r(varlist)'" != "" format `r(varlist)' %24.17g
    export delimited using "$CERT_OUT/`id'.csv", replace datafmt
end

* Read a fixture with dw_use, save it with dw_save (Stata writes .dta),
* read it back with dw_use and export it.
program define _cert_roundtrip
    args fixture id keys
    dw_use, filename(`fixture') path("$CERT_FIX")
    capture rename *, upper
    dw_save, filename(`id') path("$CERT_WORK") idvars(`keys') nosidecar
    dw_use, filename(`id'.dta) path("$CERT_WORK")
    _cert_export `id'
end

* ---- cases ---------------------------------------------------------

program define case_io_roundtrip_csv
    _cert_roundtrip indicators.csv io_roundtrip_csv "REF_AREA INDICATOR SEX AGE TIME_PERIOD"
end

program define case_io_roundtrip_dta
    _cert_roundtrip indicators.csv io_roundtrip_dta "REF_AREA INDICATOR SEX AGE TIME_PERIOD"
end

program define case_io_edge_values
    _cert_roundtrip edge_values.csv io_edge_values "REF_AREA TIME_PERIOD"
end

* missing() of the text column s by row: "" is Stata's missing string.
program define case_use_blank_text_cell
    local id use_blank_text_cell
    dw_use, filename(blank_text.csv) path("$CERT_FIX")
    destring id, replace
    sort id
    local body
    forvalues i = 1/`=_N' {
        local sep = cond(`i' > 1, ", ", "")
        local b = cond(missing(s[`i']), "true", "false")
        local body "`body'`sep'`b'"
    }
    _cert_json, id(`id') body(`"{"missing": [`body'], "rows": `=_N'}"')
end

program define case_save_isid_duplicate
    local id save_isid_duplicate
    dw_use, filename(duplicate_keys.csv) path("$CERT_FIX")
    capture rename *, upper
    capture erase "$CERT_WORK/`id'.dta"
    _cert_try, id(`id') cmd(dw_save, filename(`id') path("$CERT_WORK") idvars(REF_AREA TIME_PERIOD) nosidecar)
    local err = r(rc) != 0
    local env = r(envelope)
    capture confirm file "$CERT_WORK/`id'.dta"
    local written = _rc == 0
    _cert_bool `err'
    local s_err `r(s)'
    _cert_bool `env'
    local s_env `r(s)'
    _cert_bool `written'
    local s_wr `r(s)'
    _cert_json, id(`id') body(`"{"error": `s_err', "envelope": `s_env', "file_written": `s_wr'}"')
end

program define case_reviewer_refuses_api
    local id reviewer_refuses_api
    global dw_mode "reviewer"
    _cert_try, id(`id') cmd(dw_require_no_api, context(certify))
    local refused = r(rc) != 0
    local env = r(envelope)
    global dw_mode ""
    _cert_bool `refused'
    local s_ref `r(s)'
    _cert_bool `env'
    local s_env `r(s)'
    _cert_json, id(`id') body(`"{"refused": `s_ref', "envelope": `s_env'}"')
end

program define case_provenance_sidecar
    local id provenance_sidecar
    dw_use, filename(indicators.csv) path("$CERT_FIX")
    capture rename *, upper
    dw_save, filename(`id') path("$CERT_WORK") idvars(REF_AREA INDICATOR SEX AGE TIME_PERIOD)
    local sc "$CERT_WORK/`id'.dta.provenance.json"
    capture confirm file "`sc'"
    local have = _rc == 0
    local rows "null"
    local cols "null"
    local found ""
    if `have' {
        tempname fh
        file open `fh' using "`sc'", read text
        file read `fh' line
        while r(eof) == 0 {
            foreach k in path written_at user dw_mode sha256 schema isid {
                if strpos(`"`macval(line)'"', `""`k'":"') local found `found' `k'
            }
            if ustrregexm(`"`macval(line)'"', `""rows": *([0-9]+)"') local rows = ustrregexs(1)
            if ustrregexm(`"`macval(line)'"', `""cols": *([0-9]+)"') local cols = ustrregexs(1)
            file read `fh' line
        }
        file close `fh'
    }
    local missing ""
    foreach k in path written_at user dw_mode sha256 schema isid {
        local in : list k in found
        if !`in' {
            if `"`missing'"' != "" local missing `"`missing', "'
            local missing `"`missing'"`k'""'
        }
    }
    * Stata has no sha256 of its own: a sidecar without the key cannot match.
    local shaok : list posof "sha256" in found
    local shaok = `shaok' > 0
    if `shaok' {
        * Verify through Stata's Python integration when the key exists.
        python: import hashlib, json, sfi; p = sfi.Macro.getLocal("sc"); d = json.load(open(p, encoding="utf-8")); f = p[:-len(".provenance.json")]; sfi.Macro.setLocal("shaok", "1" if d.get("sha256") == hashlib.sha256(open(f, "rb").read()).hexdigest() else "0")
    }
    * The sidecar's isid, as JSON (null without a sidecar or the key).
    local isid "null"
    if `have' {
        python: import json, sfi; d = json.load(open(sfi.Macro.getLocal("sc"), encoding="utf-8")); sfi.Macro.setLocal("isid", json.dumps(d.get("isid")))
    }
    _cert_bool `have'
    local s_have `r(s)'
    _cert_bool `shaok'
    local s_sha `r(s)'
    _cert_json, id(`id') body(`"{"sidecar": `s_have', "missing_keys": [`missing'], "sha256_matches": `s_sha', "rows": `rows', "cols": `cols', "isid": `isid'}"')
end

program define case_compare_counts
    local id compare_counts
    import delimited using "$CERT_FIX/compare_reference.csv", clear varnames(1) case(preserve) asdouble
    quietly save "$CERT_WORK/cmp_ref.dta", replace
    import delimited using "$CERT_FIX/compare_current.csv", clear varnames(1) case(preserve) asdouble
    quietly save "$CERT_WORK/cmp_cur.dta", replace
    dw_compare, current("$CERT_WORK/cmp_cur.dta") reference("$CERT_WORK/cmp_ref.dta") ///
        idvars(REF_AREA TIME_PERIOD) valuevars(OBS_VALUE) tol(1e-6)
    * "changed" is rows, as in R and Python; r(n_changed) is cells.
    _cert_json, id(`id') body(`"{"added": `=r(n_added)', "removed": `=r(n_removed)', "changed": `=r(n_changed_rows)'}"')
end

program define case_compare_fold_strings
    local id compare_fold_strings
    import delimited using "$CERT_FIX/compare_fold_reference.csv", clear varnames(1) case(preserve) asdouble stringcols(4 5)
    quietly save "$CERT_WORK/cmpf_ref.dta", replace
    import delimited using "$CERT_FIX/compare_fold_current.csv", clear varnames(1) case(preserve) asdouble stringcols(4 5)
    quietly save "$CERT_WORK/cmpf_cur.dta", replace
    dw_compare, current("$CERT_WORK/cmpf_cur.dta") reference("$CERT_WORK/cmpf_ref.dta") ///
        idvars(REF_AREA TIME_PERIOD) valuevars(OBS_VALUE OBS_STATUS UNIT) tol(1e-6)
    _cert_json, id(`id') body(`"{"added": `=r(n_added)', "removed": `=r(n_removed)', "changed": `=r(n_changed_rows)'}"')
end

program define case_config_user_block
    * The fixtures, user and project of cases/config_user_block.json, in
    * its order (Stata reads no JSON; a reordered case fails visibly).
    local id config_user_block
    local body ""
    foreach f in user_block project_override other_project flat top_level_map missing {
        macro drop dw_mode
        capture dw_load_config, filepath("$CERT_FIX/config/`f'.yml") user(tester) project(proj-x)
        local rc = _rc
        if `"`body'"' != "" local body `"`body', "'
        if `rc' local body `"`body'null"'
        else local body `"`body'"$dw_mode""'
    }
    global dw_mode ""
    _cert_json, id(`id') body(`"{"modes": [`body']}"')
end

program define case_collab_out_of_band
    local id collab_out_of_band
    local d "$CERT_WORK/`id'"
    capture mkdir "`d'"
    capture mkdir "`d'/.git"
    tempname fh
    file open `fh' using "`d'/cso_project.yml", write text replace
    file write `fh' "schema: cso_project/1" _n "collaboration: multi-producer" _n
    file close `fh'
    dw_collaboration, root("`d'") refresh
    global dw_session_start "2999-01-01T00:00:00+0000"
    capture erase "`d'/x.dta"
    capture erase "`d'/x.dta.provenance.json"
    clear
    set obs 2
    gen a = _n
    dw_save, filename(x) path("`d'") idvars(a)
    gen b = 9
    quietly save "`d'/x.dta", replace                  // changed without dw_save
    clear
    set obs 1
    gen a = 5
    _cert_try, id(`id') cmd(dw_save, filename(x) path("`d'") idvars(a))
    local blocked = r(rc) != 0
    local env = r(envelope)
    dw_save, filename(x) path("`d'") idvars(a) takeover
    use "`d'/x.dta", clear
    local ok = (_N == 1 & a[1] == 5)
    * Back to the plain session the other cases expect.
    global dw_collaboration_model "single-producer"
    global dw_project_file ""
    global dw_session_start ""
    _cert_bool `blocked'
    local s_b `r(s)'
    _cert_bool `env'
    local s_e `r(s)'
    _cert_bool `ok'
    local s_ok `r(s)'
    _cert_json, id(`id') body(`"{"blocked": `s_b', "envelope": `s_e', "takeover_written": `s_ok'}"')
end

program define case_compare_same_file
    local id compare_same_file
    import delimited using "$CERT_FIX/compare_reference.csv", clear varnames(1) case(preserve) asdouble
    quietly save "$CERT_WORK/same.dta", replace
    _cert_try, id(`id') cmd(dw_compare, current("$CERT_WORK/same.dta") reference("$CERT_WORK/same.dta") idvars(REF_AREA TIME_PERIOD))
    local refused = r(rc) != 0
    local env = r(envelope)
    _cert_bool `refused'
    local s_r `r(s)'
    _cert_bool `env'
    local s_e `r(s)'
    _cert_json, id(`id') body(`"{"refused": `s_r', "envelope": `s_e'}"')
end

* The hash dw_save records, from dw_stata_helpers.py through Stata's Python.
program define case_file_sha256
    local id file_sha256
    quietly _dw_py
    if r(ok) != 1 {
        di as error "file_sha256: Stata's Python integration is not available"
        exit 198
    }
    python: import os, sfi, dw_stata_helpers as _h; _d = os.path.join(sfi.Macro.getGlobal("CERT_FIX"), "sha256"); [sfi.Macro.setLocal(k, _h.sha256_file(os.path.join(_d, f))) for k, f in (("s_all", "all_bytes.bin"), ("s_crlf", "crlf.csv"), ("s_lf", "lf.csv"), ("s_empty", "empty.csv"))]
    capture python: import os, sfi, dw_stata_helpers as _h; _h.sha256_file(os.path.join(sfi.Macro.getGlobal("CERT_FIX"), "sha256", "absent.csv"))
    local miss = _rc != 0
    capture python: import os, sfi, dw_stata_helpers as _h; _h.sha256_file(os.path.join(sfi.Macro.getGlobal("CERT_FIX"), "sha256"))
    local fold = _rc != 0
    _cert_bool `miss'
    local s_m `r(s)'
    _cert_bool `fold'
    local s_f `r(s)'
    _cert_json, id(`id') body(`"{"all_bytes": "`s_all'", "crlf": "`s_crlf'", "lf": "`s_lf'", "empty": "`s_empty'", "missing_error": `s_m', "folder_error": `s_f'}"')
end

* JSON of name/0-1 pairs: _cert_flags a 1 b 0 -> "a": true, "b": false
program define _cert_flags, rclass
    local out ""
    while `"`1'"' != "" {
        local s = cond(`2', "true", "false")
        if `"`out'"' != "" local out `"`out', "'
        local out `"`out'"`1'": `s'"'
        macro shift 2
    }
    return local s `"`out'"'
end

program define case_mkdir_nested
    local id mkdir_nested
    local d "$CERT_WORK/`id'"
    capture mkdir "`d'"
    mata: st_local("pre", strofreal(direxists("`d'/a")))
    dw_mkdir, parent("`d'") newfolders("a/b/c")
    local ret = `"`r(folder)'"' == "`d'/a/b/c"
    mata: st_local("made", strofreal(direxists("`d'/a/b/c")))
    capture noisily dw_mkdir, parent("`d'") newfolders("a/b/c")
    local again = _rc == 0
    dw_mkdir, parent("`d'") newfolders("a/b/e")
    mata: st_local("sib", strofreal(direxists("`d'/a/b/e") & direxists("`d'/a/b/c")))
    dw_mkdir, parent("`d'") newfolders("x\y")
    mata: st_local("bs", strofreal(direxists("`d'/x/y")))
    _cert_try, id(`id') cmd(dw_mkdir, parent("`d'/absent") newfolders("z"))
    local refused = r(rc) != 0
    local env = r(envelope)
    mata: st_local("absent", strofreal(direxists("`d'/absent")))
    _cert_flags fresh_folder `=1-`pre'' created `made' returns_folder `ret' second_run_ok `again' ///
        sibling_added `sib' backslashes_split `bs' missing_parent_refused `refused' ///
        missing_parent_envelope `env' missing_parent_not_created `=1-`absent''
    _cert_json, id(`id') body(`"{`r(s)'}"')
end

program define case_map_drive_dryrun
    * A dry run never maps a drive. The letter used is one with no drive
    * behind it on this machine, so the call reaches its net use step;
    * C: is a local disk with no share behind it, so it counts as mapped.
    local id map_drive_dryrun
    local free ""
    foreach l in q r t u v w x y p o n m l k j i h g {
        mata: st_local("a", strofreal(direxists("`l':/")))
        if "`a'" == "0" & "`free'" == "" local free "`l'"
    }
    local FREE = upper("`free'") + ":"
    global dwZDrive ""
    global dwZDriveUNC ""

    dw_map_drive, letter(`free') unc(\\host\share) dryrun
    local x_st = "`r(status)'" == "dryrun"
    local x_l = "`r(letter)'" == "`FREE'"
    local x_u = `"`r(unc)'"' == "\\host\share"

    dw_map_drive, letter(c) unc(\\host\share) dryrun
    local c_st = "`r(status)'" == "already-mapped"
    local c_l = "`r(letter)'" == "C:"

    local cfg "$CERT_WORK/map_drive_cfg.yml"
    tempname fh
    file open `fh' using "`cfg'", write text replace
    file write `fh' "dw_mode: reviewer" _n `"dwZDrive: "`free':/""' _n `"dwZDriveUNC: '\\srv\dwshare'"' _n
    file close `fh'
    dw_map_drive, config("`cfg'") dryrun
    local g_st = "`r(status)'" == "dryrun"
    local g_l = "`r(letter)'" == "`FREE'"
    local g_u = `"`r(unc)'"' == "\\srv\dwshare"

    dw_map_drive, config("`cfg'") letter(c) dryrun
    local o_l = "`r(letter)'" == "C:" & `"`r(unc)'"' == "\\srv\dwshare"

    local cfg2 "$CERT_WORK/map_drive_cfg2.yml"
    file open `fh' using "`cfg2'", write text replace
    file write `fh' "dw_mode: reviewer" _n `"dwZDrive: "`free':/""' _n
    file close `fh'
    global dwZDrive ""
    global dwZDriveUNC ""
    _cert_try, id(`id') cmd(dw_map_drive, config("`cfg2'") dryrun)
    local n_r = r(rc) == 198
    local n_e = r(envelope)

    dw_map_drive, discover letter(c)
    local d_l = "`r(letter)'" == "C:"
    local d_u = `"`r(unc)'"' == ""

    global dwZDrive ""
    global dwZDriveUNC ""
    global dw_mode ""
    _cert_flags explicit_dryrun `x_st' explicit_letter_normalised `x_l' explicit_unc `x_u' ///
        local_disk_already_mapped `c_st' local_disk_letter `c_l' ///
        config_dryrun `g_st' config_letter `g_l' config_unc `g_u' option_overrides_config `o_l' ///
        no_share_refused `n_r' no_share_envelope `n_e' ///
        discover_letter `d_l' discover_local_disk_has_no_share `d_u'
    _cert_json, id(`id') body(`"{`r(s)'}"')
end

* ---- run -----------------------------------------------------------

foreach id of global CERT_CASES {
    capture program list case_`id'
    if _rc continue
    capture noisily case_`id'
    local rc = _rc
    if `rc' {
        tempname fh
        file open `fh' using "$CERT_OUT/`id'.error.txt", write text replace
        file write `fh' "Stata error r(`rc') in case_`id'" _n
        file close `fh'
    }
}

_cert_json, id(_versions) body(`"{"language": "stata", "version": "`c(stata_version)'", "edition": "`c(edition_real)'", "toolkit": null}"')
