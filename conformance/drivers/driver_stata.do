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
    syntax , id(string) cmd(string asis) [find(string)]
    local lf "$CERT_WORK/`id'_try.log"
    capture log close _certtry
    quietly log using "`lf'", text replace name(_certtry)
    capture noisily `cmd'
    local rc = _rc
    quietly log close _certtry
    local env 0
    local found 0
    tempname fh
    file open `fh' using "`lf'", read text
    file read `fh' line
    while r(eof) == 0 {
        if strpos(`"`macval(line)'"', "[cso_toolkit.") local env 1
        if `"`find'"' != "" & strpos(`"`macval(line)'"', `"`find'"') local found 1
        file read `fh' line
    }
    file close `fh'
    return scalar rc = `rc'
    return scalar envelope = `env'
    return scalar found = `found'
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

* A JSON array of strings from a Stata list (a name with spaces quoted).
program define _cert_jlist, rclass
    local out ""
    foreach x of local 0 {
        if `"`out'"' != "" local out `"`out', "'
        local out `"`out'"`x'""'
    }
    return local s `"[`out']"'
end

* dw_compare, diagnose (what dw_profile_diff runs): the profile R and
* Python's dw_profile_diff give for the same two files.
program define case_compare_diagnose
    local id compare_diagnose
    import delimited using "$CERT_FIX/compare_reference.csv", clear varnames(1) case(preserve) asdouble
    quietly save "$CERT_WORK/cmpd_ref.dta", replace
    import delimited using "$CERT_FIX/compare_current.csv", clear varnames(1) case(preserve) asdouble
    quietly save "$CERT_WORK/cmpd_cur.dta", replace
    dw_profile_diff, current("$CERT_WORK/cmpd_cur.dta") reference("$CERT_WORK/cmpd_ref.dta") ///
        idvars(REF_AREA TIME_PERIOD) valuevars(OBS_VALUE) numericvars(OBS_VALUE) tol(1e-6)
    * Every r() first: the helper below replaces them. REF_AREA is the
    * first id variable.
    local cols `"`r(diag_columns)'"'
    local ncols = subinstr(trim("`r(diag_columns_n)'"), " ", ", ", .)
    tempname m
    matrix `m' = r(diag_magnitude)
    local rel = strtrim(string(`m'[rownumb(`m', "OBS_VALUE"), colnumb(`m', "rel_q50")], "%21.17g"))
    * JSON needs the leading zero Stata's %g leaves out.
    if substr("`rel'", 1, 1) == "." local rel "0`rel'"
    if substr("`rel'", 1, 2) == "-." local rel = "-0" + substr("`rel'", 2, .)
    local keys `"`r(diag_changed_1)'"'
    local add `"`r(diag_added_1)'"'
    local rem `"`r(diag_removed_1)'"'
    foreach k in cols keys add rem {
        _cert_jlist ``k''
        local `k' `"`r(s)'"'
    }
    _cert_json, id(`id') body(`"{"columns": `cols', "n_changed": [`ncols'], "rel_q50": `rel', "keys": `keys', "added": `add', "removed": `rem'}"')
end

* Five runs of one output with dw_save: first run, reproduced, output
* changed, inputs changed (a.csv changed, b.csv removed, c.csv added), and
* no input record. The previous sidecar is kept with dw_provenance_read,
* saving() before each new run replaces the output.
program define case_provenance_diff_status
    local id provenance_diff_status
    local d "$CERT_WORK/`id'"
    capture mkdir "`d'"
    foreach f in out.csv out.csv.provenance.json prev.provenance.json {
        capture erase "`d'/`f'"
    }
    * (no -input ... end- here: its end would close the program)
    clear
    quietly set obs 2
    quietly gen str1 k = cond(_n == 1, "x", "y")
    quietly gen double v = _n
    local in1 `"a.csv aaa b.csv bbb"'
    local st ""
    quietly dw_save, filename(out.csv) path("`d'") idvars(k) title("parity") overwrite inputs(`in1')
    quietly dw_provenance_diff, current("`d'/out.csv")
    local st `"`st' `r(status)'"'
    quietly dw_provenance_read "`d'/out.csv", saving("`d'/prev") replace
    quietly dw_save, filename(out.csv) path("`d'") idvars(k) title("parity") overwrite inputs(`in1')
    quietly dw_provenance_diff, current("`d'/out.csv") previous("`d'/prev")
    local st `"`st' `r(status)'"'
    quietly dw_provenance_read "`d'/out.csv", saving("`d'/prev") replace
    preserve
    quietly replace v = v * 10
    quietly dw_save, filename(out.csv) path("`d'") idvars(k) title("parity") overwrite inputs(`in1')
    restore
    quietly dw_provenance_diff, current("`d'/out.csv") previous("`d'/prev") nowarn
    local st `"`st' `r(status)'"'
    quietly dw_provenance_read "`d'/out.csv", saving("`d'/prev") replace
    quietly dw_save, filename(out.csv) path("`d'") idvars(k) title("parity") overwrite inputs(a.csv aaa2 c.csv ccc)
    quietly dw_provenance_diff, current("`d'/out.csv") previous("`d'/prev")
    local st `"`st' `r(status)'"'
    local added `"`r(inputs_added)'"'
    local removed `"`r(inputs_removed)'"'
    local changed `"`r(inputs_changed)'"'
    quietly dw_provenance_read "`d'/out.csv", saving("`d'/prev") replace
    quietly dw_save, filename(out.csv) path("`d'") idvars(k) title("parity") overwrite
    quietly dw_provenance_diff, current("`d'/out.csv") previous("`d'/prev")
    local st `"`st' `r(status)'"'
    foreach k in st added removed changed {
        _cert_jlist ``k''
        local `k' `"`r(s)'"'
    }
    _cert_json, id(`id') body(`"{"statuses": `st', "inputs_added": `added', "inputs_removed": `removed', "inputs_changed": `changed'}"')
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
    dw_save, filename(x) path("`d'") idvars(a) overwrite
    gen b = 9
    quietly save "`d'/x.dta", replace                  // changed without dw_save
    clear
    set obs 1
    gen a = 5
    _cert_try, id(`id') cmd(dw_save, filename(x) path("`d'") idvars(a) overwrite)
    local blocked = r(rc) != 0
    local env = r(envelope)
    dw_save, filename(x) path("`d'") idvars(a) overwrite takeover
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

* The hash dw_save records: -_dw_sha256-, the operating system's hasher (#334).
program define case_file_sha256
    local id file_sha256
    local d "$CERT_FIX/sha256"
    foreach p in all:all_bytes.bin crlf:crlf.csv lf:lf.csv empty:empty.csv {
        gettoken k f : p, parse(":")
        local f = substr("`f'", 2, .)
        quietly _dw_sha256 using "`d'/`f'"
        if "`r(sha256)'" == "" {
            di as error "file_sha256: no hash for `f' (no route gave one: the operating system's hasher, Java, Mata)"
            exit 198
        }
        local s_`k' "`r(sha256)'"
    }
    capture _dw_sha256 using "`d'/absent.csv"
    local miss = _rc != 0
    capture _dw_sha256 using "`d'"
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

* ---- The Stata core (v0.16.0) (dw_root ... dw_verify_z, dw_save CSV) ------

* Clear session globals (dw_* commands read them).
program define _cert_unset
    foreach g of local 0 {
        global `g' ""
    }
end

* A JSON value from a Stata value: a string in quotes, missing as null.
program define _cert_jstr, rclass
    args x
    if `"`x'"' == "" return local s "null"
    else return local s `""`x'""'
end

* The CR bytes in a file; -gz- decompresses it first (Java).
program define _cert_cr, rclass
    syntax anything(name=f) [, gz]
    local f `f'
    if "`gz'" != "" {
        tempfile raw
        local src `"`f'"'
        local dst `"`raw'"'
        java: java.util.zip.GZIPInputStream _cgi = new java.util.zip.GZIPInputStream(new java.io.FileInputStream(com.stata.sfi.Macro.getLocal("src"))); java.io.FileOutputStream _cgo = new java.io.FileOutputStream(com.stata.sfi.Macro.getLocal("dst")); byte[] _cgb = new byte[65536]; int _cgn; while ((_cgn = _cgi.read(_cgb)) > 0) _cgo.write(_cgb, 0, _cgn); _cgi.close(); _cgo.close();
        local f `"`raw'"'
    }
    mata: st_local("n", strofreal(_cert_count_cr(st_local("f"))))
    return scalar n = `n'
end
mata:
string scalar _cert_bytes(string scalar f)
{
    real scalar fh, n
    string scalar b
    fh = fopen(f, "r")
    fseek(fh, 0, 1)
    n = ftell(fh)
    fseek(fh, 0, -1)
    b = (n > 0 ? fread(fh, n) : "")
    fclose(fh)
    return(b)
}
real scalar _cert_count_cr(string scalar f)
{
    string scalar b
    b = _cert_bytes(f)
    return(strlen(b) - strlen(subinstr(b, char(13), "", .)))
}
void _cert_put(string scalar f, string scalar text)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, text)
    fclose(fh)
}
end

program define case_verbosity_options
    local id verbosity_options
    local sv "$dw_verbose"
    local sd "$dw_debug"
    _cert_unset dw_verbose dw_debug
    local body ""
    local i 0
    foreach k in on debug_on no_args debug_off {
        local ++i
        local call : word `i' of "verbose nodebug" "noverbose debug" "" "nodebug"
        if `"`call'"' == "" dw_verbosity
        else dw_verbosity, `call'
        _cert_flags verbose `r(verbose)' debug `r(debug)'
        local ret `"{`r(s)'}"'
        local ov = cond("$dw_verbose" == "", "null", cond("$dw_verbose" == "1", "true", "false"))
        local od = cond("$dw_debug" == "", "null", cond("$dw_debug" == "1", "true", "false"))
        if `"`body'"' != "" local body `"`body', "'
        local body `"`body'"`k'": `ret', "`k'_options": {"verbose": `ov', "debug": `od'}"'
    }
    global dw_verbose "`sv'"
    global dw_debug "`sd'"
    _cert_json, id(`id') body(`"{`body'}"')
end

* The release in the .pkg, as net install shows it ("d Version: x.y.z").
program define case_toolkit_version_stamp
    local id toolkit_version_stamp
    dw_toolkit_version
    local v "`r(version)'"
    local pkg ""
    tempname fh
    file open `fh' using "$CERT_ADO/../cso_toolkit.pkg", read text
    file read `fh' line
    while r(eof) == 0 {
        if ustrregexm(`"`line'"', "^d Version: (.+)$") local pkg = strtrim(ustrregexs(1))
        file read `fh' line
    }
    file close `fh'
    local ok = "`v'" == "`pkg'"
    local wf = ustrregexm("`v'", "^[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?(-rc[0-9]+)?$")
    _cert_flags matches_package `ok' well_formed `wf'
    _cert_json, id(`id') body(`"{`r(s)'}"')
end

program define case_root_resolve_paths
    local id root_resolve_paths
    global teamsWrkData "/cert/wrk"
    global teamsRawData "/cert/raw"
    global dwMetaData ""
    local roots ""
    foreach k in wrk raw meta {
        dw_root `k'
        _cert_jstr `"`r(root)'"'
        local roots = cond(`"`roots'"' == "", `"`r(s)'"', `"`roots', `r(s)'"')
    }
    local res ""
    foreach call in `"name(x.csv) sector(ed) kind(wrk)"' `"name(x.csv) sector(ed) vintage(2026-05) kind(raw)"' ///
        `"path(ed//sub/x.csv) kind(wrk)"' `"path(/ed/x.csv) kind(wrk)"' `"name(x.csv) kind(wrk)"' {
        dw_resolve_path, `call'
        local res = cond(`"`res'"' == "", `""`r(path)'""', `"`res', "`r(path)'""')
    }
    _cert_try, id(`id'_meta) cmd(dw_resolve_path, name(x.csv) sector(ed) kind(meta))
    local m_r = r(rc) != 0
    local m_e = r(envelope)
    _cert_try, id(`id'_none) cmd(dw_resolve_path, kind(wrk))
    local n_r = r(rc) != 0
    local n_e = r(envelope)
    _cert_try, id(`id'_kind) cmd(dw_resolve_path, path(x.csv) kind(tmp))
    local k_r = r(rc) != 0
    _cert_unset teamsWrkData teamsRawData
    _cert_flags unset_root_refused `m_r' unset_root_envelope `m_e' no_name_or_path_refused `n_r' ///
        no_name_or_path_envelope `n_e' bad_kind_refused `k_r'
    _cert_json, id(`id') body(`"{"roots": [`roots'], "resolved": [`res'], `r(s)'}"')
end

* The paths are the case's (conformance/cases/canonical_paths.json), with
* {w} the case's work folder.
program define case_canonical_paths
    local id canonical_paths
    local w "$CERT_WORK/`id'"
    capture mkdir "`w'"
    local keys teamsWrkDataCanonical teamsRawDataCanonical teamsFolderCanonical dwZDrive
    _cert_unset `keys'
    local p1 "`w'/can/wrk"
    local p2 "`w'/can/wrk/ed/x.csv"
    local p3 "`w'/can/wrk-canary/x.csv"
    local p4 "`w'/z/060.DW-MASTER/ed/x.csv"
    local p5 "`w'/z/060.DW-MASTER-other/x.csv"
    local p6 "`w'/elsewhere/x.csv"
    local p7 "`w'/home/UNICEF/DW Team - Documents/060.DW-MASTER/x.csv"
    local p8 "`w'/home/UNICEF/DW Team - Documents/060.DW-MASTER-copy/x.csv"
    dw_is_canonical "`p2'"
    _cert_bool `r(canonical)'
    local none `r(s)'
    global teamsWrkDataCanonical "`w'/can/wrk"
    global dwZDrive "`w'/z/060.DW-MASTER"
    local out ""
    forvalues i = 1/8 {
        dw_is_canonical "`p`i''"
        _cert_bool `r(canonical)'
        local out = cond(`i' == 1, "`r(s)'", "`out', `r(s)'")
    }
    _cert_unset `keys'
    _cert_json, id(`id') body(`"{"no_roots": `none', "canonical": [`out']}"')
end

program define case_isid_keys
    local id isid_keys
    dw_use, filename(indicators.csv) path("$CERT_FIX")
    capture dw_isid REF_AREA SEX TIME_PERIOD
    local u = _rc == 0
    _cert_try, id(`id'_missing) cmd(dw_isid REF_AREA NO_SUCH_KEY)
    local m_r = r(rc) != 0
    local m_e = r(envelope)
    quietly keep if 0
    capture dw_isid REF_AREA
    local empty = _rc == 0
    dw_use, filename(duplicate_keys.csv) path("$CERT_FIX")
    _cert_try, id(`id'_dup) cmd(dw_isid REF_AREA TIME_PERIOD)
    local d_r = r(rc) != 0
    local d_e = r(envelope)
    clear
    quietly set obs 2
    quietly gen k = .
    quietly gen v = _n
    capture dw_isid k
    local na = _rc != 0
    _cert_flags unique_ok `u' dup_refused `d_r' dup_envelope `d_e' missing_key_refused `m_r' ///
        missing_key_envelope `m_e' empty_ok `empty' na_keys_are_duplicates `na'
    _cert_json, id(`id') body(`"{`r(s)'}"')
end

program define case_merge_cardinality
    local id merge_cardinality
    local right "$CERT_WORK/`id'_right.dta"
    local left "$CERT_WORK/`id'_left.dta"
    dw_use, filename(merge_right.csv) path("$CERT_FIX")
    quietly save "`right'", replace
    dw_use, filename(merge_left.csv) path("$CERT_FIX")
    quietly save "`left'", replace
    * The m:1 result: rows, columns, v and name.
    dw_merge m:1 REF_AREA using "`right'"
    quietly describe, varlist
    local cols ""
    foreach c in `r(varlist)' {
        local cols = cond(`"`cols'"' == "", `""`c'""', `"`cols', "`c'""')
    }
    local vs ""
    local ns ""
    forvalues i = 1/`=_N' {
        local vs = cond(`i' == 1, "`=v[`i']'", "`vs', `=v[`i']'")
        _cert_jstr `"`=name[`i']'"'
        local ns = cond(`i' == 1, `"`r(s)'"', `"`ns', `r(s)'"')
    }
    local rows = _N
    local sig_v `"`vs'"'
    local sig_n `"`ns'"'
    * The warnings, by cardinality.
    local warns ""
    foreach how in m:1 1:1 1:m m:m {
        use "`left'", clear
        dw_merge `how' REF_AREA using "`right'"
        local w ""
        foreach s in `r(warnings)' {
            local w = cond(`"`w'"' == "", `""`s'""', `"`w', "`s'""')
        }
        local warns = cond(`"`warns'"' == "", `""`how'": [`w']"', `"`warns', "`how'": [`w']"')
    }
    * using as a CSV path, read with dw_use.
    use "`left'", clear
    dw_merge m:1 REF_AREA using "$CERT_FIX/merge_right.csv"
    local pv ""
    local pn ""
    forvalues i = 1/`=_N' {
        local pv = cond(`i' == 1, "`=v[`i']'", "`pv', `=v[`i']'")
        _cert_jstr `"`=name[`i']'"'
        local pn = cond(`i' == 1, `"`r(s)'"', `"`pn', `r(s)'"')
    }
    local same = (`"`pv'"' == `"`sig_v'"') & (`"`pn'"' == `"`sig_n'"')
    use "`left'", clear
    _cert_try, id(`id'_bad) cmd(dw_merge 2:2 REF_AREA using "`right'")
    local bad = r(rc) != 0
    _cert_flags using_path_same `same' bad_how_refused `bad'
    _cert_json, id(`id') body(`"{"rows": `rows', "columns": [`cols'], "v": [`sig_v'], "name": [`sig_n'], "warnings": {`warns'}, `r(s)'}"')
end

* Save a = 1, then try a = 9 over it with the same options; report the
* refusal and the value left in the file.
program define _cert_twice, rclass
    syntax , id(string) where(string) [opts(string)]
    capture mkdir "`where'"
    clear
    quietly set obs 1
    quietly gen a = 1
    dw_save, filename(x.csv) path("`where'") idvars(a) nosidecar `opts'
    quietly replace a = 9
    _cert_try, id(`id') cmd(dw_save, filename(x.csv) path("`where'") idvars(a) nosidecar `opts')
    local err = r(rc) != 0
    local env = r(envelope)
    dw_use, filename(x.csv) path("`where'")
    local val = a[1]
    _cert_flags error `err' envelope `env'
    return local s `"{`r(s)', "value": `val'}"'
end

program define case_save_overwrite_default
    local id save_overwrite_default
    local d "$CERT_WORK/`id'"
    capture mkdir "`d'"
    capture mkdir "`d'/wrk"
    global dw_mode "reviewer"
    global teamsWrkData "`d'/wrk"
    _cert_twice, id(`id'_a) where("`d'/wrk/a")
    local a `"`r(s)'"'
    _cert_twice, id(`id'_b) where("`d'/wrk/b") opts(nooverwrite)
    local b `"`r(s)'"'
    global teamsFolderCanonical "`d'/canon"
    _cert_twice, id(`id'_c) where("`d'/canon") opts(allow_canonical_write)
    local c `"`r(s)'"'
    _cert_unset dw_mode teamsWrkData teamsFolderCanonical
    _cert_twice, id(`id'_d) where("`d'/plain")
    local n `"`r(s)'"'
    _cert_json, id(`id') body(`"{"reviewer_sandbox": `a', "reviewer_explicit_false": `b', "reviewer_canonical": `c', "no_mode": `n'}"')
end

program define case_save_line_endings
    local id save_line_endings
    local d "$CERT_WORK/`id'"
    capture mkdir "`d'"
    dw_use, filename(lf.csv) path("$CERT_FIX/sha256")
    dw_save, filename(small.csv) path("`d'") idvars(iso3) nosidecar overwrite
    quietly _dw_sha256 using "`d'/small.csv"
    local sha "`r(sha256)'"
    dw_use, filename(indicators.csv) path("$CERT_FIX")
    foreach f in ind.csv ind.tsv ind.csv.gz ind2.csv.gz {
        dw_save, filename(`f') path("`d'") idvars(REF_AREA INDICATOR SEX AGE TIME_PERIOD) nosidecar overwrite
    }
    _cert_cr "`d'/ind.csv"
    local cr_csv = r(n)
    _cert_cr "`d'/ind.tsv"
    local cr_tsv = r(n)
    _cert_cr "`d'/ind.csv.gz", gz
    local cr_gz = r(n)
    mata: _b = ascii(substr(_cert_bytes("`d'/ind.csv.gz"), 1, 8)); st_local("mtime", strofreal(_b[5] + 256*_b[6] + 65536*_b[7] + 16777216*_b[8])); st_local("fname", strofreal(mod(floor(_b[4]/8), 2)))
    mata: st_local("same", strofreal(_cert_bytes("`d'/ind.csv.gz") == _cert_bytes("`d'/ind2.csv.gz")))
    _cert_flags gz_has_name `fname' gz_saves_identical `same'
    _cert_json, id(`id') body(`"{"small_csv_sha256": "`sha'", "csv_cr_bytes": `cr_csv', "tsv_cr_bytes": `cr_tsv', "gz_cr_bytes": `cr_gz', "gz_mtime": `mtime', `r(s)'}"')
end

program define case_verify_z_mirror
    local id verify_z_mirror
    local w "$CERT_WORK/`id'"
    foreach s in "" /teams /z /other {
        capture mkdir "`w'`s'"
    }
    local nl = char(10)
    mata: _cert_put("`w'/teams/a.csv", "id`nl'1`nl'"); _cert_put("`w'/z/a.csv", "id`nl'1`nl'")
    mata: _cert_put("`w'/teams/b.csv", "id`nl'1`nl'"); _cert_put("`w'/z/b.csv", "id`nl'2`nl'")
    mata: _cert_put("`w'/teams/c.csv", "id`nl'1`nl'"); _cert_put("`w'/z/c.csv", "id`nl'10`nl'")
    mata: _cert_put("`w'/teams/d.csv", "id`nl'1`nl'"); _cert_put("`w'/other/e.csv", "id`nl'1`nl'")
    global teamsFolderCanonical "`w'/teams"
    global dwZDrive "`w'/z"
    global dw_z_available "1"
    local size ""
    foreach f in teams/a teams/b teams/c teams/d other/e {
        dw_verify_z "`w'/`f'.csv", compare(size)
        local size = cond(`"`size'"' == "", `""`r(status)'""', `"`size', "`r(status)'""')
        if "`f'" == "teams/a" local copy = substr(`"`r(z_path)'"', -8, 8) == "/z/a.csv"
        if "`f'" == "teams/c" local sizes "`r(primary_size)', `r(z_size)'"
    }
    local sha ""
    foreach f in a b {
        dw_verify_z "`w'/teams/`f'.csv", compare(sha256)
        local sha = cond(`"`sha'"' == "", `""`r(status)'""', `"`sha', "`r(status)'""')
    }
    _cert_try, id(`id'_md5) cmd(dw_verify_z "`w'/teams/a.csv", compare(md5))
    local bad = r(rc) != 0
    global dw_z_available "0"
    dw_verify_z "`w'/teams/a.csv"
    local unav "`r(status)'"
    _cert_unset teamsFolderCanonical dwZDrive dw_z_available
    _cert_flags z_path_is_the_copy `copy' bad_compare_refused `bad'
    _cert_json, id(`id') body(`"{"size": [`size'], "sha256": [`sha'], "sizes": [`sizes'], "z_unavailable": "`unav'", `r(s)'}"')
end

* ---- Aggregation and groupings (v0.16.0) ---------------------------------

* A fixture is read as R and Python read it; dw_use reads an NA cell as
* missing (#410).
program define _cert_fixture
    args f
    dw_use, filename(`f') path("$CERT_FIX")
end

program define case_time_window_latest
    _cert_fixture time_window_input.csv
    dw_apply_time_window, startyear(2016) endyear(2020) exemptions(CCC) exclusions(DDD)
    _cert_export time_window_latest
end

program define case_agg_footnote
    local t ""
    foreach call in ///
        `"countrycoverage(12) totalcountries(20) popcoverage(0.625)"' ///
        `"countrycoverage(12) totalcountries(20) popcoverage(0.375)"' ///
        `"countrycoverage(12) totalcountries(20) popcoverage(0.8) startyear(2015) endyear(2020)"' ///
        `"countrycoverage(12) totalcountries(20) popcoverage(0.8) startyear(2015)"' ///
        `"countrycoverage(12) totalcountries(20) popcoverage(0.8) startyear(2015) endyear(2020) exemptions(AAA BBB) exclusions(CCC)"' ///
        `"countrycoverage(12) totalcountries(20) popcoverage(0.8) exemptions()"' {
        quietly dw_generate_agg_footnote, `call'
        local t = cond(`"`t'"' == "", `""`r(footnote)'""', `"`t', "`r(footnote)'""')
    }
    _cert_json, id(agg_footnote) body(`"{"text": [`t']}"')
end

program define case_aggregate_v1
    tempfile acc
    foreach m in mean weighted_mean {
        _cert_fixture aggregate_v1_input.csv
        dw_aggregate_data, value(value) weight(weight) by(Region_Code) method(`m') popcoverage countrycoverage
        gen method = "`m'"
        order method
        if "`m'" == "weighted_mean" append using `acc'
        quietly save `acc', replace
    }
    _cert_export aggregate_v1
end

program define case_aggregate_total
    _cert_fixture aggregate_total_input.csv
    dw_aggregate_data_v2, value(value) weight(weight) by(Region_Code) method(total) globallabel(WORLD)
    _cert_export aggregate_total
end

program define case_aggregate_weighted_mean
    _cert_fixture aggregate_input.csv
    dw_aggregate_data_v2, value(value) weight(weight) by(Region_Code) method(weighted_mean) globallabel(WORLD)
    _cert_export aggregate_weighted_mean
end

program define case_nestweight_redistribute
    _cert_fixture nestweight_input.csv
    dw_nestweight value, by(stratum) weight(weight)
    dw_nestweight value, by(stratum) newweight(unit_adj)
    dw_nestweight value, by(stratum) weight(weight) newweight(only_adj) only(asked == 1)
    keep id weight_adj unit_adj only_adj
    _cert_export nestweight_redistribute
end

* A synthetic region release, frozen where dw_groupings reads it: lines()
* are the lines of its CSV; with its .provenance.json unless norecord.
program define _cert_release
    syntax , dir(string) ref(string) lines(string asis) [norecord]
    local p "`dir'/_frozen/raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/`ref'"
    _cert_mkdirs "`p'"
    tempname fh
    file open `fh' using "`p'/country_region.csv", write text replace
    foreach l of local lines {
        file write `fh' `"`l'"' _n
    }
    file close `fh'
    if "`record'" == "" {
        quietly _dw_sha256 using "`p'/country_region.csv"
        file open `fh' using "`p'/country_region.csv.provenance.json", write text replace
        file write `fh' `"{"sha256": "`r(sha256)'"}"' _n
        file close `fh'
    }
end

program define _cert_mkdirs
    args p
    local acc ""
    local rest `"`p'"'
    while `"`rest'"' != "" {
        local i = strpos(`"`rest'"', "/")
        if `i' == 0 {
            local part `"`rest'"'
            local rest ""
        }
        else {
            local part = substr(`"`rest'"', 1, `i' - 1)
            local rest = substr(`"`rest'"', `i' + 1, .)
        }
        local acc = cond(`"`acc'"' == "" & `"`part'"' == "", "/", cond(`"`acc'"' == "", `"`part'"', `"`acc'/`part'"'))
        if `"`part'"' != "" & !strpos(`"`part'"', ":") capture mkdir `"`acc'"'
    }
end

* A work folder for a case, in Stata's temporary folder: the frozen-file path
* under it is long, and $CERT_WORK can push it past Windows' 260 characters.
program define _cert_fresh, rclass
    args id
    local d = subinstr("`c(tmpdir)'", "\", "/", .)
    if substr("`d'", -1, 1) != "/" local d "`d'/"
    local d "`d'cso_cert_`id'"
    capture mkdir "`d'"
    return local d "`d'"
end

* "GROUP REF_AREA" of each row (optionally if <exp>), as a JSON array.
program define _cert_pairs, rclass
    syntax [if]
    local s ""
    forvalues i = 1/`=_N' {
        local keep 1
        if `"`if'"' != "" {
            local cond = substr(`"`if'"', 4, .)
            local keep = (`cond'[`i'])
        }
        if `keep' local s = cond(`"`s'"' == "", `""`=GROUP[`i']' `=REF_AREA[`i']'""', `"`s', "`=GROUP[`i']' `=REF_AREA[`i']'""')
    }
    return local s `"[`s']"'
end

* {"refused": .., "envelope": ..} for a command run under _cert_try.
program define _cert_refused, rclass
    syntax , id(string) cmd(string asis)
    preserve
    _cert_try, id(`id') cmd(`cmd')
    local r = cond(r(rc) != 0, "true", "false")
    local e = cond(r(rc) != 0 & r(envelope), "true", "false")
    restore
    return local s `"{"refused": `r', "envelope": `e'}"'
end

program define case_region_map
    _cert_fresh region_map
    local d "`r(d)'"
    local c = 40 * "c"
    local b = 40 * "b"
    local dd = 40 * "d"
    local z = 40 * "0"
    _cert_release, dir(`d') ref(`c') lines( ///
        `"is_latest,unicef_root_code,unicef_aggregate_code,country_iso3,native_aggregate_name,native_country_name,unicef_country_name"' ///
        `"True,AU_AFRICA,AU_NORTHERN_AFRICA,DZA,,Algeria,Algeria"' ///
        `"True,AU_AFRICA,AU_NORTHERN_AFRICA,EGY,,Egypt,Egypt"' ///
        `"True,AU_AFRICA,AU_NORTHERN_AFRICA,,,Sahrawi Republic,"' ///
        `"True,AU_AFRICA,AU_EASTERN_AFRICA,KEN,,Kenya,Kenya"' ///
        `"True,UNSDG_REGION_GLOBAL,UNSDG_OCEANIA,AUS,,Australia,Australia"' ///
        `"True,UNSDG_REGION_GLOBAL,UNSDG_OCEANIA,NZL,,New Zealand,New Zealand"' ///
        `"True,UNSDG_REGION_GLOBAL,UNSDG_OCEANIA,FJI,,Fiji,"' ///
        `"True,UNSDG_REGION_GLOBAL,UNSDG_AUSTRALIANEWZEALAND,AUS,,AUSTRALIA (source B),"' ///
        `"True,UNSDG_REGION_GLOBAL,UNSDG_AUSTRALIANEWZEALAND,NZL,,New Zealand,New Zealand"' ///
        `"True,UNSDG_REGION_GLOBAL,UNSDG_OCEANIA,FJI,,Fiji,"' ///
        `"False,UNSDG_REGION_GLOBAL,UNSDG_OCEANIA,FRA,,France,France"')
    _cert_release, dir(`d') ref(`b') lines(`"iso,area"' `"AAA,R1"')
    _cert_release, dir(`d') ref(`dd') lines(`"is_latest,unicef_root_code,unicef_aggregate_code,country_iso3,native_aggregate_name,native_country_name,unicef_country_name"' `"True,G,R1,AAA,,,"') norecord
    global dw_grouping_ref "`c'"
    global dw_mode "reviewer"
    global dw_frozen_root "`d'/_frozen"
    global dw_verbose "0"
    dw_groupings
    quietly describe, varlist
    local cols ""
    foreach v in `r(varlist)' {
        local cols = cond(`"`cols'"' == "", `""`v'""', `"`cols', "`v'""')
    }
    _cert_pairs
    local pairs `"`r(s)'"'
    _cert_pairs if derived
    local derived `"`r(s)'"'
    local gs ""
    local names ""
    forvalues i = 1/`=_N' {
        local g = GROUPING[`i']
        if !strpos(`"`gs'"', `""`g'""') local gs = cond(`"`gs'"' == "", `""`g'""', `"`gs', "`g'""')
        local n = REF_AREA[`i'] + "=" + REF_AREA_NAME[`i']
        if !strpos(`"`names'"', `""`n'""') local names = cond(`"`names'"' == "", `""`n'""', `"`names', "`n'""')
    }
    dw_groupings, noderive
    _cert_pairs
    local asrel `"`r(s)'"'
    dw_groupings, groupings(AU_AFRICA)
    _cert_pairs
    local one `"`r(s)'"'
    _cert_refused, id(region_map_unknown) cmd(dw_groupings, groupings(NO_SUCH_GROUPING))
    local unknown `"`r(s)'"'
    _cert_refused, id(region_map_cols) cmd(dw_groupings, ref(`b'))
    local nocols `"`r(s)'"'
    _cert_refused, id(region_map_frozen) cmd(dw_groupings, ref(`z'))
    local notfrozen `"`r(s)'"'
    _cert_refused, id(region_map_record) cmd(dw_groupings, ref(`dd'))
    local norecord `"`r(s)'"'
    _cert_refused, id(region_map_ref) cmd(dw_groupings, ref(main))
    local badref `"`r(s)'"'
    _cert_unset dw_grouping_ref dw_mode dw_frozen_root dw_verbose
    _cert_json, id(region_map) body(`"{"columns": [`cols'], "pairs": `pairs', "groupings": [`gs'], "derived": `derived', "country_names": [`names'], "as_released": `asrel', "one_grouping": `one', "unknown_grouping": `unknown', "file_without_columns": `nocols', "not_frozen_in_reviewer_mode": `notfrozen', "file_without_provenance_record": `norecord', "ref_not_a_full_commit_hash": `badref'}"')
end

* Group rows (REF_AREA not among the data's countries), sorted: areas and values.
program define _cert_regional, rclass
    preserve
    quietly keep if !inlist(REF_AREA, "AAA", "BBB", "CCC", "DDD")
    sort REF_AREA
    local a ""
    local v ""
    forvalues i = 1/`=_N' {
        local a = cond(`"`a'"' == "", `""`=REF_AREA[`i']'""', `"`a', "`=REF_AREA[`i']'""')
        local x = strtrim(strofreal(value[`i'], "%24.15g"))
        local v = cond(`"`v'"' == "", "`x'", "`v', `x'")
    }
    restore
    return local s `"{"areas": [`a'], "value": [`v']}"'
end

program define _cert_regions_data
    clear
    quietly set obs 4
    gen str1 INDICATOR = "X"
    gen int TIME_PERIOD = 2020
    gen str3 REF_AREA = word("AAA BBB CCC DDD", _n)
    gen double value = 10 * _n
    gen double w = real(word("1 3 2 5", _n))
end

program define case_regions_append
    local ls = c(linesize)
    set linesize 255
    _cert_fresh regions_append
    local d "`r(d)'"
    local c = 40 * "c"
    local b = 40 * "b"
    _cert_release, dir(`d') ref(`c') lines(`"is_latest,unicef_root_code,unicef_aggregate_code,country_iso3,native_aggregate_name,native_country_name,unicef_country_name"' `"True,G,R1,AAA,,,"' ///
        `"True,G,R1,BBB,,,"' `"True,G,R2,CCC,,,"' `"True,G,,EEE,,,"')
    _cert_release, dir(`d') ref(`b') lines(`"iso,area"' `"AAA,R1"')
    global dw_grouping_ref "`c'"
    global dw_mode "reviewer"
    global dw_frozen_root "`d'/_frozen"
    global dw_verbose "0"
    _cert_regions_data
    tempfile x
    quietly save `x'
    _cert_try, id(regions_append_warn) cmd(dw_aggregate_groupings, value(value) weight(w))
    local warn_env 0
    local warn_ddd 0
    tempname fh
    file open `fh' using "$CERT_WORK/regions_append_warn_try.log", read text
    file read `fh' line
    while r(eof) == 0 {
        if strpos(`"`macval(line)'"', "[cso_toolkit.dw_aggregate_groupings] Warning:") local warn_env 1
        if strpos(`"`macval(line)'"', "excluded from the group aggregates") & strpos(`"`macval(line)'"', "DDD") local warn_ddd 1
        file read `fh' line
    }
    file close `fh'
    local rows = _N
    _cert_regional
    local byw `"`r(s)'"'
    preserve
    quietly keep in 1/4
    quietly keep INDICATOR TIME_PERIOD REF_AREA value w
    capture cf _all using `x'
    local kept = (_rc == 0)
    restore
    local incl 1
    foreach v in INDICATOR TIME_PERIOD REF_AREA value w {
        capture confirm variable `v', exact
        if _rc local incl 0
    }
    use `x', clear
    quietly replace TIME_PERIOD = 2021
    _cert_refused, id(regions_append_pop) cmd(dw_aggregate_groupings, value(value) weight(population))
    local pop `"`r(s)'"'
    use `x', clear
    preserve
    quietly keep REF_AREA value
    _cert_refused, id(regions_append_cols) cmd(dw_aggregate_groupings, value(value) weight(w))
    local misscol `"`r(s)'"'
    restore
    gen Aggregate = value
    _cert_refused, id(regions_append_reserved) cmd(dw_aggregate_groupings, value(Aggregate) weight(w))
    local reserved `"`r(s)'"'
    use `x', clear
    _cert_refused, id(regions_append_weight) cmd(dw_aggregate_groupings, value(value) weight(absent))
    local missw `"`r(s)'"'
    _cert_refused, id(regions_append_release) cmd(dw_aggregate_groupings, value(value) weight(w) ref(`b'))
    local norel `"`r(s)'"'
    quietly dw_aggregate_groupings, value(value) weight(w) groupings(G)
    _cert_regional
    local one `"`r(s)'"'
    _cert_unset dw_grouping_ref dw_mode dw_frozen_root dw_verbose
    _cert_bool `kept'
    local kept `r(s)'
    _cert_bool `incl'
    local incl `r(s)'
    _cert_bool `warn_env'
    local warn_env `r(s)'
    _cert_bool `warn_ddd'
    local warn_ddd `r(s)'
    set linesize `ls'
    _cert_json, id(regions_append) body(`"{"weight_column": `byw', "population": `pop', "rows": `rows', "country_rows_kept": `kept', "columns_include_input": `incl', "unmapped_warning_envelope": `warn_env', "unmapped_warning_names_ddd": `warn_ddd', "not_a_frame": null, "missing_column": `misscol', "reserved_value_name": `reserved', "missing_weight_column": `missw', "release_without_columns": `norel', "one_grouping": `one'}"')
end

* ---- Deposit and staging (v0.16.0) ---------------------------------------

mata:
void _cert_rmtree(string scalar d)
{
    string colvector f
    real scalar i
    if (!direxists(d)) return
    f = dir(d, "files", "*")
    for (i = 1; i <= rows(f); i++) (void) _unlink(d + "/" + f[i])
    f = dir(d, "dirs", "*")
    for (i = 1; i <= rows(f); i++) _cert_rmtree(d + "/" + f[i])
    (void) _rmdir(d)
}
// The keys of a flat JSON object, sorted, as a JSON list's items.
string scalar _cert_json_keys(string scalar f)
{
    string scalar b, q, re, m, out
    string colvector ks
    real scalar i
    q = char(34)
    re = q + "([A-Za-z0-9_]+)" + q + "[ ]*:"
    b = _cert_bytes(f)
    ks = J(0, 1, "")
    while (ustrregexm(b, re)) {
        m = ustrregexs(0)
        ks = ks \ ustrregexs(1)
        b = usubstr(b, ustrpos(b, m) + ustrlen(m), .)
    }
    ks = sort(ks, 1)
    out = ""
    for (i = 1; i <= rows(ks); i++) out = out + (out == "" ? "" : ", ") + q + ks[i] + q
    return(out)
}
end

* An empty local folder filled from fixtures/deposit/teams; Z: unavailable.
program define case_deposit_fetch_inputs
    local id deposit_fetch_inputs
    local lr "$CERT_WORK/`id'/local"
    mata: _cert_rmtree("$CERT_WORK/`id'")
    _cert_unset teamsFolderCanonical dwZDrive dw_z_available
    capture frame drop _certfi
    quietly dw_fetch_inputs, localroot("`lr'") reldir("inputs") pattern("_20(23|24|25)\.csv$") ///
        teamsroot("$CERT_FIX/deposit/teams") frame(_certfi)
    frame _certfi {
        keep file sha256 origin teams z
        _cert_export `id'
    }
    frame drop _certfi
end

* Reviewer globals for a staging case: sandbox, canonical and Z: roots.
program define _cert_stage_session
    args sb tf traw twrk tcan z
    global dw_mode "reviewer"
    global teamsRawData "`sb'"
    global teamsWrkData "`sb'"
    global teamsFolder "`tf'"
    global teamsRawDataCanonical "`traw'"
    global teamsWrkDataCanonical "`twrk'"
    global teamsFolderCanonical "`tcan'"
    global dwZDrive "`z'"
    global dw_z_available "1"
end

program define case_stage_lifecycle
    local id stage_lifecycle
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    foreach r in teams z sandbox {
        _cert_mkdirs "`d'/`r'/nt"
    }
    local nl = char(10)
    mata: _cert_put("`d'/teams/nt/regions.csv", "id,value`nl'AFG,1`nl'"); _cert_put("`d'/z/nt/regions.csv", "id,value`nl'AFG,1`nl'")
    _cert_stage_session "`d'/sandbox" "`d'/sandbox" "`d'/teams" "`d'/teams" "`d'/teams" "`d'/z"
    local sbp "`d'/sandbox/nt/regions.csv"
    local scp "`sbp'.staged.json"
    * First stage: a canonical path comes back as the sandbox path.
    quietly dw_stage "`d'/teams/nt/regions.csv"
    _dw_normpath "`r(path)'"
    local p1 "`r(path)'"
    _dw_normpath "`sbp'"
    local ret = "`r(path)'" == "`p1'"
    mata: st_local("keys", _cert_json_keys(st_local("scp")))
    quietly _dw_json using "`scp'", keys(type source_root sha256 mtime)
    local sc_type "`r(v1)'"
    local sc_root "`r(v2)'"
    local sc_sha "`r(v3)'"
    local sc_mt "`r(v4)'"
    quietly _dw_sha256 using "`d'/z/nt/regions.csv"
    local sha_ok = "`sc_sha'" == "`r(sha256)'"
    local mt_ok = ustrregexm("`sc_mt'", "^[0-9]{4}-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9][+-][0-9][0-9][0-9][0-9]$")
    * A second call verifies and does not copy.
    _dw_files mtime "`sbp'"
    local mt1 "`r(mtime)'"
    sleep 1100
    quietly dw_stage "`sbp'"
    _dw_files mtime "`sbp'"
    local copied2 = "`r(mtime)'" != "`mt1'"
    * A sandbox changed out of band stops; overwrite restores it.
    mata: _cert_put("`sbp'", "id,value`nl'XXX,9`nl'")
    _cert_try, id(`id'_drift) cmd(dw_stage "`sbp'") find(SANDBOX DRIFT)
    local drift = r(rc) != 0 & r(found)
    local env = r(rc) != 0 & r(envelope)
    quietly dw_stage "`sbp'", overwrite
    quietly _dw_sha256 using "`sbp'"
    local s_sb "`r(sha256)'"
    quietly _dw_sha256 using "`d'/teams/nt/regions.csv"
    local restored = "`s_sb'" == "`r(sha256)'"
    * The source changed: a warning, no re-copy.
    sleep 1100
    mata: _cert_put("`d'/teams/nt/regions.csv", "id,value`nl'AFG,9`nl'"); _cert_put("`d'/z/nt/regions.csv", "id,value`nl'AFG,9`nl'")
    _cert_try, id(`id'_up) cmd(dw_stage "`sbp'") find(UPSTREAM CHANGED)
    local upw = r(rc) == 0 & r(found)
    quietly _dw_sha256 using "`sbp'"
    local s_sb "`r(sha256)'"
    quietly _dw_sha256 using "`d'/teams/nt/regions.csv"
    local recop = "`s_sb'" == "`r(sha256)'"
    * Teams and Z: disagree: stop.
    mata: _cert_put("`d'/teams/nt/other.csv", "id`nl'A`nl'"); _cert_put("`d'/z/nt/other.csv", "id`nl'B`nl'")
    _cert_try, id(`id'_mirror) cmd(dw_stage "`d'/sandbox/nt/other.csv") find(CANONICAL INTEGRITY)
    local mirr = r(rc) != 0 & r(found)
    _cert_unset dw_mode teamsRawData teamsWrkData teamsFolder teamsRawDataCanonical teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available
    _cert_flags returns_sandbox `ret'
    local f1 `"`r(s)'"'
    _cert_flags sidecar_sha_matches `sha_ok' mtime_format_ok `mt_ok' second_call_copied `copied2' drift_stops `drift' overwrite_restores `restored' upstream_warns `upw' upstream_recopied `recop' mirrors_disagree_stops `mirr' envelope `env'
    _cert_json, id(`id') body(`"{`f1', "sidecar_keys": [`keys'], "sidecar_type": "`sc_type'", "source_root": "`sc_root'", `r(s)'}"')
end

* A target that stays in the deposit or on Z: stops before any I/O.
program define case_stage_canonical_target
    local id stage_canonical_target
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    foreach r in teams/doc z/doc sandbox {
        _cert_mkdirs "`d'/`r'"
    }
    local nl = char(10)
    mata: _cert_put("`d'/teams/doc/only_teams.csv", "id`nl'A`nl'"); _cert_put("`d'/teams/doc/differs.csv", "id`nl'A`nl'")
    mata: _cert_put("`d'/z/doc/differs.csv", "id`nl'B`nl'"); _cert_put("`d'/z/doc/z_only.csv", "id`nl'A`nl'")
    * teamsFolder is not redirected: the hand-built session of #226.
    _cert_stage_session "`d'/sandbox" "`d'/teams" "`d'/teams/011_rawdata" "`d'/teams/013_wrkdata" "`d'/teams" "`d'/z"
    quietly _dw_sha256 using "`d'/teams/doc/differs.csv"
    local before "`r(sha256)'"
    local env 0
    foreach t in a b c {
        if "`t'" == "a" local p "`d'/teams/doc/only_teams.csv"
        if "`t'" == "b" local p "`d'/teams/doc/differs.csv"
        if "`t'" == "c" local p "`d'/z/doc/z_only.csv"
        local ok_`t' 1
        foreach k in 0 1 {
            if `k' _cert_try, id(`id'_`t'`k') cmd(dw_stage "`p'", overwrite) find(Refusing to stage)
            else   _cert_try, id(`id'_`t'`k') cmd(dw_stage "`p'") find(Refusing to stage)
            if !(r(rc) != 0 & r(found)) local ok_`t' 0
            if "`t'`k'" == "a0" local env = r(rc) != 0 & r(envelope)
        }
    }
    _cert_unset dw_mode teamsRawData teamsWrkData teamsFolder teamsRawDataCanonical teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available
    quietly _dw_sha256 using "`d'/teams/doc/differs.csv"
    local same = "`r(sha256)'" == "`before'"
    local none 1
    foreach r in teams z {
        _dw_files list "`d'/`r'"
        foreach f in `r(files)' {
            if strpos("`f'", ".staged.json") | strpos("`f'", ".dw_stage.tmp") local none 0
        }
    }
    _cert_flags z_lacks_stops `ok_a' z_differs_stops `ok_b' z_path_stops `ok_c' deposit_unchanged `same' nothing_written `none' envelope `env'
    _cert_json, id(`id') body(`"{`r(s)'}"')
end

* ---- The project's collaboration model -----------------------------------

mata:
// The top-level keys of a JSON object, sorted, as a JSON list's items
// (strings are skipped over, so a nested object's keys are not listed).
string scalar _cert_json_top_keys(string scalar f)
{
    string scalar b, ch, q, k, out
    string colvector ks
    real scalar i, n, depth, instr, start, j
    b = _cert_bytes(f)
    q = char(34)
    ks = J(0, 1, "")
    depth = instr = 0
    n = strlen(b)
    for (i = 1; i <= n; i++) {
        ch = substr(b, i, 1)
        if (instr) {
            if (ch == "\") i++
            else if (ch == q) instr = 0
            continue
        }
        if (ch == "{" | ch == "[") depth++
        else if (ch == "}" | ch == "]") depth--
        else if (ch == q) {
            start = i + 1
            j = start
            while (j <= n) {
                if (substr(b, j, 1) == "\") j = j + 2
                else if (substr(b, j, 1) == q) break
                else j++
            }
            k = substr(b, start, j - start)
            i = j
            // a key: the next non-space character is a colon
            j = i + 1
            while (j <= n & strpos(" " + char(9) + char(10) + char(13), substr(b, j, 1))) j++
            if (depth == 1 & substr(b, j, 1) == ":") ks = ks \ k
        }
    }
    ks = sort(ks, 1)
    out = ""
    for (i = 1; i <= rows(ks); i++) out = out + (out == "" ? "" : ", ") + q + ks[i] + q
    return(out)
}
// The lines of a text file as JSON list items, LF-split (a final empty
// field dropped), skipping lines that start with skip.
string scalar _cert_json_lines(string scalar f, string scalar skip)
{
    string scalar t, ln, q, out
    real scalar c
    t = _cert_bytes(f)
    q = char(34)
    out = ""
    while (strlen(t)) {
        c = strpos(t, char(10))
        if (c == 0) {
            ln = t
            t = ""
        }
        else {
            ln = substr(t, 1, c - 1)
            t = substr(t, c + 1, .)
        }
        if (skip != "" & substr(ln, 1, strlen(skip)) == skip) continue
        ln = subinstr(subinstr(ln, "\", "\\"), q, "\" + q)
        out = out + (out == "" ? "" : ", ") + q + ln + q
    }
    return(out)
}
end

program define case_collab_project_file
    local id collab_project_file
    _cert_fresh `id'
    local w "`r(d)'"
    mata: _cert_rmtree("`w'")
    foreach s in outer/repo/.git outer/repo/sub/deeper outer/repo/out bad/.git {
        _cert_mkdirs "`w'/`s'"
    }
    local repo "`w'/outer/repo"
    local sc "`repo'/out/x.csv.provenance.json"
    local nl = char(10)
    mata: _cert_put("`sc'", "{" + char(10) + `"  "path": "x.csv","' + char(10) + `"  "sha256": "abc""' + char(10) + "}" + char(10))
    mata: _cert_put("`w'/bad/cso_project.yml", "collaboration: weird`nl'")
    _cert_unset dw_mode dw_collaboration_model dw_project_file
    local deeper "`repo'/sub/deeper"
    dw_collaboration, root("`deeper'")
    local before "`r(model)'"
    quietly dw_set_collaboration multi-producer, root("`w'/outer") nobaseline
    local outer = r(sidecars_updated)
    dw_collaboration, root("`deeper'")
    local stops "`r(model)'"
    quietly dw_set_collaboration multi-producer, root("`repo'") members(ann bob)
    local f_c = r(project_file_changed)
    local f_f = r(sidecars_found)
    local f_u = r(sidecars_updated)
    dw_collaboration, root("`deeper'")
    local after "`r(model)'"
    quietly dw_set_collaboration multi-producer, root("`repo'") members(ann bob)
    local s_c = r(project_file_changed)
    local s_f = r(sidecars_found)
    local s_u = r(sidecars_updated)
    local pf "`repo'/cso_project.yml"
    mata: st_local("lines", _cert_json_lines(st_local("pf"), "collaboration_since:"))
    _cert_cr "`pf'"
    local cr = r(n)
    mata: st_local("keys", _cert_json_top_keys(st_local("sc")))
    quietly _dw_json using "`sc'", keys(sha256 baseline.collaboration baseline.by baseline.at)
    local sha "`r(v1)'"
    local blc "`r(v2)'"
    local blb "`r(v3)'"
    local at_ok = ustrregexm("`r(v4)'", "^[0-9]{4}-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9][+-][0-9][0-9][0-9][0-9]$")
    _cert_try, id(`id'_model) cmd(dw_set_collaboration solo, root("`repo'"))
    local bm_r = r(rc) != 0
    local bm_e = r(rc) != 0 & r(envelope)
    _cert_try, id(`id'_root) cmd(dw_set_collaboration multi-producer, root("`w'/absent"))
    local nr_r = r(rc) != 0
    local nr_e = r(rc) != 0 & r(envelope)
    _cert_try, id(`id'_file) cmd(dw_collaboration, root("`w'/bad"))
    local bf_r = r(rc) != 0
    local bf_e = r(rc) != 0 & r(envelope)
    global dw_mode "reviewer"
    _cert_try, id(`id'_rev) cmd(dw_set_collaboration single-producer, root("`repo'"))
    local rv_r = r(rc) != 0
    local rv_e = r(rc) != 0 & r(envelope)
    _cert_unset dw_mode dw_collaboration_model dw_project_file dw_session_start
    foreach x in f_c s_c {
        _cert_bool ``x''
        local `x' `r(s)'
    }
    _cert_flags baseline_at_ok `at_ok' bad_model_refused `bm_r' bad_model_envelope `bm_e' ///
        no_root_refused `nr_r' no_root_envelope `nr_e' bad_file_refused `bf_r' bad_file_envelope `bf_e' ///
        reviewer_refused `rv_r' reviewer_envelope `rv_e'
    _cert_json, id(`id') body(`"{"before": "`before'", "outer_sidecars_updated": `outer', "stops_at_git": "`stops'", "after": "`after'", "first": {"changed": `f_c', "found": `f_f', "updated": `f_u'}, "second": {"changed": `s_c', "found": `s_f', "updated": `s_u'}, "project_file": [`lines'], "project_file_cr_bytes": `cr', "sidecar_keys": [`keys'], "sidecar_sha256": "`sha'", "baseline_collaboration": "`blc'", "baseline_by": "`blb'", `r(s)'}"')
end

* ---- API cache reads ------------------------------------------------------

program define case_api_cached_read
    local id api_cached_read
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'/_apis/wb"
    local nl = char(10)
    mata: _cert_put("`d'/_apis/wb/pop.csv", "REF_AREA,value`nl'AAA,1`nl'BBB,2`nl'")
    _cert_unset dw_mode teamsRawDataCanonical dw_apis_allowed
    _cert_try, id(`id'_unset) cmd(dw_api_cached wb pop)
    local un_r = r(rc) != 0
    local un_e = r(rc) != 0 & r(envelope)
    global teamsRawDataCanonical "`d'"
    dw_api_cached wb pop
    local rows = _N
    quietly ds
    local cols ""
    foreach v in `r(varlist)' {
        local cols = cond(`"`cols'"' == "", `""`v'""', `"`cols', "`v'""')
    }
    local vals ""
    forvalues i = 1/`=_N' {
        local vals = cond("`vals'" == "", "`=value[`i']'", "`vals', `=value[`i']'")
    }
    _cert_try, id(`id'_missing) cmd(dw_api_cached wb absent)
    local mi_r = r(rc) != 0
    local mi_e = r(rc) != 0 & r(envelope)
    _cert_try, id(`id'_ext) cmd(dw_api_cached wb pop, ext(parquet))
    local we_r = r(rc) != 0
    global dw_mode "reviewer"
    global dw_apis_allowed "FALSE"
    clear
    dw_api_cached wb pop
    local rv = _N == 2
    _cert_unset dw_mode teamsRawDataCanonical dw_apis_allowed
    _cert_flags reviewer_reads `rv' missing_refused `mi_r' missing_envelope `mi_e' wrong_ext_refused `we_r' ///
        unset_root_refused `un_r' unset_root_envelope `un_e'
    _cert_json, id(`id') body(`"{"rows": `rows', "columns": [`cols'], "value": [`vals'], `r(s)'}"')
end

program define case_api_inventory
    local id api_inventory
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    foreach a in un wb {
        _cert_mkdirs "`d'/_apis/`a'"
    }
    local nl = char(10)
    mata: _cert_put("`d'/_apis/un/un.csv.v2.csv", "a`nl'1`nl'"); _cert_put("`d'/_apis/un/rates.pkl_2024.csv", "a`nl'22`nl'"); _cert_put("`d'/_apis/un/.gitkeep", "")
    mata: _cert_put("`d'/_apis/wb/pop.csv", "a`nl'333`nl'"); _cert_put("`d'/_apis/wb/old.csv", "a`nl'4444`nl'")
    mata: _cert_put("`d'/_apis/wb/pop.csv.provenance.json", `"{"metadata": {"fetched_at": "2026-01-02T03:04:05+0000"}}"')
    mata: _cert_put("`d'/_apis/wb/old.csv.provenance.json", `"{"written_at": "2025-06-07T08:09:10+0000"}"')
    _cert_unset teamsRawDataCanonical teamsRawData
    dw_api_inventory
    local unset = _N
    global teamsRawDataCanonical "`d'"
    global teamsRawData "`d'"
    dw_api_inventory
    quietly ds
    local cols ""
    foreach v in `r(varlist)' {
        local cols = cond(`"`cols'"' == "", `""`v'""', `"`cols', "`v'""')
    }
    tempfile inv
    quietly save `inv'
    local n = _N
    local all ""
    forvalues i = 1/`n' {
        use `inv' in `i', clear
        local a = api[1]
        local k = cache_key[1]
        local e = ext[1]
        local s = size_bytes[1]
        local f = fetched_at[1]
        local fj = cond(`"`f'"' == "", "null", `""`f'""')
        quietly dw_api_cached `a' `k', ext(`e')
        local rb = cond(_N == 1, "true", "false")
        local row `"{"api": "`a'", "cache_key": "`k'", "ext": "`e'", "size_bytes": `s', "fetched_at": `fj', "reads_back": `rb'}"'
        local all = cond(`"`all'"' == "", `"`row'"', `"`all', `row'"')
    }
    dw_api_inventory wb
    local wb ""
    forvalues i = 1/`=_N' {
        local wb = cond(`"`wb'"' == "", `""`=cache_key[`i']'""', `"`wb', "`=cache_key[`i']'""')
    }
    dw_api_inventory absent
    local unk = _N
    _cert_unset teamsRawDataCanonical teamsRawData
    _cert_json, id(`id') body(`"{"all": [`all'], "columns": [`cols'], "wb_only": [`wb'], "unknown_api_rows": `unk', "unset_root_rows": `unset'}"')
end

program define case_pop_from_cache
    local id pop_from_cache
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'/_apis/wb"
    copy "$CERT_FIX/wb_population_cache.csv" "`d'/_apis/wb/wb_population_sp_pop_totl.csv"
    global teamsRawDataCanonical "`d'"
    global teamsRawData "`d'"
    global dw_mode "reviewer"
    global dw_apis_allowed "FALSE"
    tempfile all
    local first 1
    foreach call in latest year_2020 years_2019_2022 countries_aaa_ccc bbb_2021 {
        if "`call'" == "latest" dw_pop
        if "`call'" == "year_2020" dw_pop, year(2020)
        if "`call'" == "years_2019_2022" dw_pop, year(2019 2022)
        if "`call'" == "countries_aaa_ccc" dw_pop, countries(AAA CCC)
        if "`call'" == "bbb_2021" dw_pop, countries(BBB) year(2021)
        quietly gen strL call = "`call'"
        order call
        if !`first' quietly append using `all'
        quietly save `all', replace
        local first 0
    }
    _cert_unset teamsRawDataCanonical teamsRawData dw_mode dw_apis_allowed
    _cert_export `id'
end

* ---- Publish (dry run) ------------------------------------------------------

mata:
// The top-level keys of a one-line JSON object, in order (the values the
// caller wrote hold no quote-colon pair).
string scalar _cert_body_keys(string scalar b)
{
    string scalar q, re, m, out
    q = char(34)
    re = q + "([A-Za-z0-9_]+)" + q + ": "
    out = ""
    while (ustrregexm(b, re)) {
        m = ustrregexs(0)
        out = out + (out == "" ? "" : ", ") + q + ustrregexs(1) + q
        b = usubstr(b, ustrpos(b, m) + ustrlen(m), .)
    }
    return(out)
}
end

program define case_publish_dry_run
    local id publish_dry_run
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'"
    local p "`d'/artifact.csv"
    local nl = char(10)
    mata: _cert_put("`p'", "a,b`nl'1,2`nl'")
    _cert_unset dw_mode
    dw_publish "`p'", indicator(IND_X) vintage(2026-01) sector(ws)
    local rm : r(macros)
    local rs : r(scalars)
    local have `rm' `rs'
    local names ""
    foreach n in submission_id status response_body idempotent {
        if `: list n in have' local names = cond(`"`names'"' == "", `""`n'""', `"`names', "`n'""')
    }
    local status "`r(status)'"
    local sid = cond(missing(r(submission_id)), "null", "`r(submission_id)'")
    local idem = cond(missing(r(idempotent)), "null", "`r(idempotent)'")
    local body `"`r(response_body)'"'
    mata: st_local("pnames", _cert_body_keys(st_local("body")))
    mata: _cert_put("$CERT_WORK/`id'_body.json", st_local("body"))
    _dw_json using "$CERT_WORK/`id'_body.json", keys(path indicator vintage sector endpoint sha256 bytes built_at toolkit)
    local echo = `"`r(v1)'"' == `"`p'"'
    local ind "`r(v2)'"
    local vin "`r(v3)'"
    local sec "`r(v4)'"
    local ep "`r(v5)'"
    local sha "`r(v6)'"
    local by "`r(v7)'"
    local utc = ustrregexm("`r(v8)'", "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\+0000$")
    local tkb "`r(v9)'"
    dw_toolkit_version
    local tkv = "`tkb'" == "`r(version)'" & "`tkb'" != ""

    local refs ""
    foreach c in missing_args empty_arg vector_arg missing_file folder endpoint live reviewer {
        if "`c'" == "missing_args" local cmd `"dw_publish "`p'""'
        if "`c'" == "empty_arg" local cmd `"dw_publish "`p'", indicator("") vintage(2026-01) sector(ws)"'
        if "`c'" == "vector_arg" local cmd `"dw_publish "`p'", indicator(IND_X) vintage(2026-01) sector(ws nt)"'
        if "`c'" == "missing_file" local cmd `"dw_publish "`d'/absent.csv", indicator(IND_X) vintage(2026-01) sector(ws)"'
        if "`c'" == "folder" local cmd `"dw_publish "`d'", indicator(IND_X) vintage(2026-01) sector(ws)"'
        if "`c'" == "endpoint" local cmd `"dw_publish "`p'", indicator(IND_X) vintage(2026-01) sector(ws) endpoint(sdmx)"'
        if "`c'" == "live" local cmd `"dw_publish "`p'", indicator(IND_X) vintage(2026-01) sector(ws) live"'
        if "`c'" == "reviewer" {
            global dw_mode "reviewer"
            local cmd `"dw_publish "`p'", indicator(IND_X) vintage(2026-01) sector(ws)"'
        }
        _cert_try, id(`id'_`c') cmd(`cmd')
        local rf = r(rc) != 0
        local en = r(rc) != 0 & r(envelope)
        _cert_flags refused `rf' envelope `en'
        local one `""`c'": {`r(s)'}"'
        local refs = cond(`"`refs'"' == "", `"`one'"', `"`refs', `one'"')
    }
    _cert_unset dw_mode
    _cert_flags path_echoed `echo'
    local s_echo `"`r(s)'"'
    _cert_flags built_at_utc `utc' toolkit_is_version `tkv'
    _cert_json, id(`id') body(`"{"names": [`names'], "status": "`status'", "submission_id": `sid', "idempotent": `idem', "payload_names": [`pnames'], `s_echo', "indicator": "`ind'", "vintage": "`vin'", "sector": "`sec'", "endpoint": "`ep'", "sha256": "`sha'", "bytes": `by', `r(s)', "refusals": {`refs'}}"')
end

* ---- URL freeze allowlist -------------------------------------------------

mata:
// A JSON string literal: backslashes and quotes escaped.
string scalar _cert_jesc(string scalar s)
{
    s = subinstr(s, char(92), char(92) + char(92))
    s = subinstr(s, char(34), char(92) + char(34))
    return(char(34) + s + char(34))
}
// The strings of a flat JSON array of strings named key in file f, one
// per line of the result (no string holds a newline or an escaped quote).
string colvector _cert_json_strlist(string scalar f, string scalar key)
{
    string scalar b, q, a
    string colvector out
    real scalar i
    q = char(34)
    b = _cert_bytes(f)
    i = strpos(b, q + key + q)
    if (!i) return(J(0, 1, ""))
    b = substr(b, i, .)
    a = substr(b, strpos(b, "[") + 1, .)
    a = substr(a, 1, strpos(a, "]") - 1)
    out = J(0, 1, "")
    while (ustrregexm(a, q + "([^" + q + "]*)" + q)) {
        out = out \ ustrregexs(1)
        a = usubstr(a, ustrpos(a, ustrregexs(0)) + ustrlen(ustrregexs(0)), .)
    }
    return(out)
}
end

program define case_unicef_allowlist
    local id unicef_allowlist
    local cf = regexr("$CERT_FIX", "/fixtures/?$", "/cases") + "/`id'.json"
    mata: _cert_urls = _cert_json_strlist(st_local("cf"), "urls")
    mata: st_local("nurl", strofreal(rows(_cert_urls)))
    global dw_url_allowlist ""
    mata: st_local("u1", _cert_urls[1])
    _dw_url_allowed "`u1'"
    local empty = r(allowed)
    dw_default_unicef_allowlist, set
    local pats ""
    forvalues i = 1/`r(n)' {
        local p "`r(pattern`i')'"
        mata: st_local("j", _cert_jesc(st_local("p")))
        local pats = cond(`"`pats'"' == "", `"`j'"', `"`pats', `j'"')
    }
    local ms ""
    forvalues i = 1/`nurl' {
        mata: st_local("u", _cert_urls[`i'])
        _dw_url_allowed "`u'"
        local b = cond(r(allowed), "true", "false")
        local ms = cond("`ms'" == "", "`b'", "`ms', `b'")
    }
    global dw_url_allowlist ""
    _cert_flags empty_allowlist_matches `empty'
    _cert_json, id(`id') body(`"{"patterns": [`pats'], "matches": [`ms'], `r(s)'}"')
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
