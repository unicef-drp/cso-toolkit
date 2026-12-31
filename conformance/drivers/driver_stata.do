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

* Is the text in the log? The log's line wraps and runs of spaces are read as
* one space: where a message wraps depends on the length of what is before it.
mata:
void _cert_find(string scalar lf, string scalar find)
{
    string colvector L
    string scalar all
    L = cat(st_local(lf))
    L = regexr(L, "^> ", " ")
    all = stritrim(invtokens(strtrim(L)'))
    if (strpos(all, "[cso_toolkit.")) st_local("env", "1")
    if (st_local(find) != "" & strpos(all, stritrim(strtrim(st_local(find))))) st_local("found", "1")
}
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
    mata: _cert_find("lf", "find")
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

* missing() of s and of n by row, and whether n is numeric (#320).
program define case_use_whitespace_cell
    local id use_whitespace_cell
    dw_use, filename(whitespace_cells.csv) path("$CERT_FIX")
    destring id, replace
    sort id
    local sm
    local nm
    forvalues i = 1/`=_N' {
        local sep = cond(`i' > 1, ", ", "")
        local sm "`sm'`sep'`=cond(missing(s[`i']), "true", "false")'"
        local nm "`nm'`sep'`=cond(missing(n[`i']), "true", "false")'"
    }
    capture confirm numeric variable n
    local num = cond(_rc == 0, "true", "false")
    _cert_json, id(`id') body(`"{"s_missing": [`sm'], "n_numeric": `num', "n_missing": [`nm'], "rows": `=_N'}"')
end

* missing() of a variable by row, as a JSON array's body; and its text cells.
program define _cert_missing, rclass
    args v
    local out
    local kept
    forvalues i = 1/`=_N' {
        local out "`out'`=cond(`i' > 1, ", ", "")'`=cond(missing(`v'[`i']), "true", "false")'"
        capture confirm string variable `v'
        if _rc == 0 {
            if `v'[`i'] != "" local kept "`kept' `=`v'[`i']'"
        }
    }
    return local kept = strtrim("`kept'")
    return local missing "`out'"
end

* Only NA is missing: None, NULL, N/A, nan and the like are text (#605).
program define case_use_na_spellings
    local id use_na_spellings
    dw_use, filename(na_spellings.csv) path("$CERT_FIX")
    sort id
    _cert_missing s
    local sm "`r(missing)'"
    local kept "`r(kept)'"
    local num
    foreach v in none null slash {
        capture confirm numeric variable `v'
        local num "`num'`=cond("`num'" == "", "", ", ")'`=cond(_rc == 0, "true", "false")'"
    }
    _cert_json, id(`id') body(`"{"s_missing": [`sm'], "s_kept": "`kept'", "numeric": [`num'], "rows": `=_N'}"')
end

* The data in memory as text, the same in the three drivers: for each column n
* for numbers, t for text and e for one with no value; and the cells of each row.
mata:
void _cert_cells()
{
    real scalar i, j, n, k
    string scalar q, s, names, types, rows
    string matrix T
    q = char(34)
    k = st_nvar()
    n = st_nobs()
    T = J(n, k, "")
    for (j = 1; j <= k; j++) {
        if (st_isstrvar(j)) T[., j] = st_sdata(., j)
        else for (i = 1; i <= n; i++) {
            s = st_data(i, j) >= . ? "" : strtrim(strofreal(st_data(i, j), "%18.0g"))
            if (substr(s, 1, 1) == ".") s = "0" + s
            if (substr(s, 1, 2) == "-.") s = "-0" + substr(s, 2, .)
            T[i, j] = s
        }
        names = names + (j > 1 ? ", " : "") + q + (st_varlabel(j) != "" ? st_varlabel(j) : st_varname(j)) + q
        types = types + (j > 1 ? " " : "") + (all(T[., j] :== "") ? "e" : (st_isstrvar(j) ? "t" : "n"))
    }
    for (i = 1; i <= n; i++) rows = rows + (i > 1 ? ", " : "") + q + invtokens(T[i, .], "|") + q
    st_global("CERT_CELLS", "{" + q + "names" + q + ": [" + names + "], " + q + "types" + q + ": " + q + types + q + ", " + q + "rows" + q + ": [" + rows + "]}")
}
end

program define case_use_number_spellings
    local id use_number_spellings
    quietly dw_warnings, clear
    dw_use, filename(number_spellings.csv) path("$CERT_FIX")
    mata: _cert_cells()
    quietly dw_warnings, clear
    local codes "`r(warning_codes)'"
    dw_use, filename(na_spellings.csv) path("$CERT_FIX")
    quietly dw_warnings, clear
    _cert_json, id(`id') body(`"{"cells": $CERT_CELLS, "codes": ["`codes'"], "clean_file_codes": `=r(n_warnings)'}"')
end

* Each command with the options that say on what and where, no other.
program define case_defaults_files
    local id defaults_files
    _cert_fresh `id'
    local d "`r(d)'"
    foreach s in teams z raw {
        _cert_mkdirs "`d'/`s'"
    }
    local nl = char(10)
    mata: _cert_put("`d'/teams/a.csv", "id`nl'1`nl'"); _cert_put("`d'/z/a.csv", "id`nl'2`nl'")
    global teamsWrkData "/cert/wrk"
    global teamsFolderCanonical "`d'/teams"
    global dwZDrive "`d'/z"
    global dw_z_available "1"
    dw_root
    local root "`r(root)'"
    dw_resolve_path, name(x.csv) sector(ed)
    local p1 "`r(path)'"
    dw_resolve_path, path(ed/x.csv)
    local p2 "`r(path)'"
    dw_verify_z "`d'/teams/a.csv"
    local vz "`r(status)'"
    _cert_unset teamsFolderCanonical dwZDrive dw_z_available
    local fix = subinstr("$CERT_FIX", "\", "/", .)
    if !regexm("`fix'", "^(/|[A-Za-z]:)") local fix = subinstr(c(pwd), "\", "/", .) + "/`fix'"
    foreach f in _certdf _certdc _certdd {
        capture frame drop `f'
    }
    dw_fetch_inputs, localroot("`d'/local") reldir("inputs") teamsroot("`fix'/deposit/teams") frame(_certdf)
    local paths ""
    foreach v in fetched origin copied deposited {
        local `v' ""
    }
    frame _certdf: local n = _N
    forvalues i = 1/`n' {
        frame _certdf {
            local f = file[`i']
            local o = origin[`i']
        }
        local c = cond(`i' == 1, "", ", ")
        local fetched `"`fetched'`c'"`f'""'
        local origin `"`origin'`c'"`o'""'
        capture confirm file "`d'/local/`f'"
        local copied "`copied'`c'`=cond(_rc == 0, "true", "false")'"
        local paths `"`paths' "`d'/local/`f'""'
    }
    capture confirm file "`d'/local/.gitkeep"
    local keep = _rc == 0
    dw_check_deposit `paths', localroot("`d'/local") reldir("inputs") teamsroot("`fix'/deposit/teams") frame(_certdc)
    forvalues i = 1/`n' {
        frame _certdc: local o = ok[`i']
        local deposited "`deposited'`=cond(`i' == 1, "", ", ")'`=cond(`o', "true", "false")'"
    }
    mata: _cert_put("`d'/local/extra.csv", "a`nl'1`nl'")
    _cert_try, id(`id'_extra) cmd(dw_check_deposit "`d'/local/extra.csv", localroot("`d'/local") reldir("inputs") teamsroot("`fix'/deposit/teams"))
    local stops = r(rc) != 0
    _cert_mkdirs "`d'/out"
    clear
    quietly set obs 8
    gen long id = _n
    gen double v = .
    gen double whole = .
    local i 0
    foreach x in 1.5 2 1e5 1/3 0.00002 1e-7 1e15 {
        quietly replace v = `x' in `++i'
    }
    local i 0
    foreach x in 2020 1e5 0 -3 1e6 7 8 {
        quietly replace whole = `x' in `++i'
    }
    dw_save, filename(saved.csv) path("`d'/out") idvars(id)
    mata: st_local("saved", _cert_jesc(subinstr(_cert_wholefile("`d'/out/saved.csv"), char(10), "|")))
    capture confirm file "`d'/out/saved.csv.provenance.json"
    local record = _rc == 0
    dw_use, filename(saved.csv) path("`d'/out")
    quietly keep in 1/4
    mata: _cert_cells()
    local used `"$CERT_CELLS"'
    global dw_mode "producer"
    global dw_apis_allowed "true"
    global teamsRawData "`d'/raw"
    global dw_url_allowlist `""^file://""'
    local srec "$dw_records_dir"
    global dw_records_dir ""
    local site = "file://" + cond(substr("`fix'", 1, 1) == "/", "", "/") + "`fix'/download"
    mata: _cert_put("`d'/one.csv", "key,url,rel_path`nl'population,`site'/population.csv.gz,census/population.csv.gz`nl'")
    mata: _cert_put("`d'/two.csv", "key,url,rel_path`nl'population,`site'/population_corrected.csv.gz,census/population.csv.gz`nl'")
    forvalues i = 1/2 {
        capture frame drop _certdd
        dw_download_files using "`d'/one.csv", sector(census) frame(_certdd)
        frame _certdd: local dl`i' = status[1]
    }
    _cert_try, id(`id'_changed) cmd(dw_download_files using "`d'/two.csv", sector(census))
    local changed = r(rc) != 0
    capture noisily dw_require_no_api
    local prod = _rc == 0
    quietly create_official_stats_project "`d'/project", collaboration(single-producer)
    local new ""
    forvalues i = 1/`r(n)' {
        local new `"`new' `"`r(path`i')' `r(status`i')'"'"'
    }
    local new : list sort new
    local project ""
    foreach w of local new {
        local project = `"`project'`=cond(`"`project'"' == "", "", ", ")'"`w'""'
    }
    dw_publish "`d'/teams/a.csv", indicator(IND_X) vintage(2026-01) sector(ws)
    local pub "`r(status)'"
    local ep "`r(endpoint)'"
    global dw_mode "reviewer"
    global dw_apis_allowed ""
    capture noisily dw_require_no_api
    local rev = _rc == 0
    _cert_mkdirs "`d'/raw/_apis/csv"
    copy "$CERT_FIX/un_population_total.csv" "`d'/raw/_apis/csv/un_population_total.csv"
    global teamsRawDataCanonical "`d'/raw"
    dw_pop
    sort REF_AREA
    mata: _cert_cells()
    local pop `"$CERT_CELLS"'
    global dw_records_dir "`srec'"
    _cert_unset dw_mode teamsWrkData teamsRawData teamsRawDataCanonical dw_url_allowlist
    foreach f in _certdf _certdc _certdd {
        capture frame drop `f'
    }
    _cert_flags record `record' gitkeep `keep' not_deposited_stops `stops' changed_file_stops `changed' producer_may_call `prod' reviewer_may_call `rev'
    _cert_json, id(`id') body(`"{"root": "`root'", "resolved": ["`p1'", "`p2'"], "verify_z": "`vz'", "fetched": [`fetched'], "origin": [`origin'], "copied": [`copied'], "deposited": [`deposited'], "downloaded": ["`dl1'", "`dl2'"], "published": ["`pub'", "`ep'"], "saved": `saved', "used": `used', "project": [`project'], "pop": `pop', `r(s)'}"')
end

* Each command with the options that say on what, no other. dw_merge has no
* default in Stata: its first word is the cardinality.
program define case_defaults_analysis
    local id defaults_analysis
    _cert_fixture merge_left.csv
    dw_merge m:1 REF_AREA using "$CERT_FIX/merge_right.csv"
    mata: _cert_cells()
    local mg `"$CERT_CELLS"'
    _cert_fixture aggregate_v1_input.csv
    dw_aggregate_data, value(value) weight(weight) by(Region_Code)
    mata: _cert_cells()
    local a1 `"$CERT_CELLS"'
    _cert_fixture aggregate_input.csv
    dw_aggregate_data_v2, value(value) weight(weight) by(Region_Code)
    mata: _cert_cells()
    local a2 `"$CERT_CELLS"'
    _cert_fixture nestweight_input.csv
    dw_nestweight value, by(stratum)
    mata: _cert_cells()
    local nw `"$CERT_CELLS"'
    _cert_fixture time_window_input.csv
    dw_apply_time_window, startyear(2016) endyear(2020)
    sort REF_AREA TIME_PERIOD
    mata: _cert_cells()
    local tw `"$CERT_CELLS"'
    foreach f in reference current {
        _cert_fixture compare_`f'.csv
        quietly save "$CERT_WORK/`id'_`f'.dta", replace
    }
    dw_compare, current("$CERT_WORK/`id'_current.dta") reference("$CERT_WORK/`id'_reference.dta") idvars(REF_AREA TIME_PERIOD)
    local cmp "`=r(n_added)', `=r(n_removed)', `=r(n_changed_rows)'"
    dw_profile_diff, current("$CERT_WORK/`id'_current.dta") reference("$CERT_WORK/`id'_reference.dta") idvars(REF_AREA TIME_PERIOD)
    local cols `"`r(diag_columns)'"'
    local n "`r(diag_columns_n)'"
    local prof ""
    foreach c of local cols {
        gettoken k n : n
        local prof = `"`prof'`=cond(`"`prof'"' == "", "", ", ")'"`c' `k'""'
    }
    _cert_json, id(`id') body(`"{"merge": `mg', "aggregate_data": `a1', "aggregate_data_v2": `a2', "nestweight": `nw', "time_window": `tw', "compare": [`cmp'], "profile": [`prof']}"')
end

program define case_use_excel_codes
    local id use_excel_codes
    dw_use, filename(excel_late_text.xlsx) path("$CERT_FIX")
    capture confirm string variable late
    local text = cond(_rc == 0, "true", "false")
    quietly count if missing(late)
    local late `""text": `text', "missing": `r(N)', "first": "`=late[1]'", "last": "`=late[_N]'""'
    dw_use, filename(excel_codes.xlsx) path("$CERT_FIX")
    mata: _cert_cells()
    _cert_json, id(`id') body(`"{"cells": $CERT_CELLS, "late": {`late'}}"')
end

program define case_fetch_csv_cells
    local id fetch_csv_cells
    _cert_fresh `id'
    local d "`r(d)'"
    global teamsRawData "`d'"
    global teamsRawDataCanonical "`d'"
    global dw_mode "producer"
    global dw_apis_allowed "true"
    foreach t in first again {
        dw_api_fetch csv, fetchkey(k) url("$CERT_FIX/fetched.csv")
        mata: _cert_cells()
        local `t' `"$CERT_CELLS"'
    }
    local frozen
    tempname fh
    file open `fh' using "`d'/_apis/csv/k.csv", read text
    file read `fh' line
    while r(eof) == 0 {
        local line = subinstr(`"`macval(line)'"', char(34), "", .)
        local frozen `"`frozen', "`line'""'
        file read `fh' line
    }
    file close `fh'
    local frozen = substr(`"`frozen'"', 3, .)
    quietly dw_warnings, clear
    global teamsRawData
    global teamsRawDataCanonical
    global dw_mode
    global dw_apis_allowed
    _cert_json, id(`id') body(`"{"first": `first', "again": `again', "frozen": [`frozen']}"')
end

* The same rule in an Excel file, .xlsx and .xlsm (#605, #358).
program define case_use_excel_missing
    local id use_excel_missing
    foreach ext in xlsx xlsm {
        dw_use, filename(excel_missing.`ext') path("$CERT_FIX")
        sort id
        foreach v in s n d {
            _cert_missing `v'
            local m_`v' "`r(missing)'"
        }
        foreach v in n none {
            capture confirm numeric variable `v'
            local num_`v' = cond(_rc == 0, "true", "false")
        }
        quietly count if missing(none)
        local none_missing = r(N)
        _cert_missing null
        local b_`ext' `""s_missing": [`m_s'], "n_numeric": `num_n', "n_missing": [`m_n'], "none_numeric": `num_none', "none_missing": `none_missing', "null_kept": "`r(kept)'", "d_missing": [`m_d'], "d_first": "`=string(d[1], "%tdCCYY-NN-DD")'""'
    }
    _cert_json, id(`id') body(`"{"xlsx": {`b_xlsx'}, "xlsm": {`b_xlsm'}}"')
end

* The fold, one key at a time: dw_compare returns counts, not the changed
* keys, so each key is compared on its own (#320).
program define case_compare_fold_spaces
    local id compare_fold_spaces
    local nb = uchar(160)
    local ideo = uchar(12288)
    local refv `""x" "x" "" "" "" "" "x""'
    local curv `""x`nb'" "`ideo'x`=char(9)'" "`nb'NA" "nan" "None" "na" "x""'
    clear
    quietly set obs 7
    gen str1 k = char(64 + _n)
    gen strL v = ""
    forvalues i = 1/7 {
        local a : word `i' of `refv'
        quietly replace v = `"`a'"' in `i'
    }
    quietly save "$CERT_WORK/cfs_ref.dta", replace
    forvalues i = 1/7 {
        local a : word `i' of `curv'
        quietly replace v = `"`a'"' in `i'
    }
    quietly save "$CERT_WORK/cfs_cur.dta", replace
    dw_compare, current("$CERT_WORK/cfs_cur.dta") reference("$CERT_WORK/cfs_ref.dta") idvars(k) valuevars(v)
    local added = r(n_added)
    local removed = r(n_removed)
    local changed = r(n_changed_rows)
    local keys
    forvalues i = 1/7 {
        foreach side in ref cur {
            use "$CERT_WORK/cfs_`side'.dta", clear
            quietly keep in `i'
            quietly save "$CERT_WORK/cfs_`side'_`i'.dta", replace
        }
        local kk = k[1]
        quietly dw_compare, current("$CERT_WORK/cfs_cur_`i'.dta") reference("$CERT_WORK/cfs_ref_`i'.dta") idvars(k) valuevars(v)
        if r(n_changed_rows) > 0 local keys `keys' `kk'
    }
    _cert_jlist `keys'
    _cert_json, id(`id') body(`"{"added": `added', "removed": `removed', "changed": `changed', "changed_keys": `r(s)'}"')
end

* A missing reference is a first deposit; a zero-byte one and a folder are
* refused (#320). The current side has two rows.
program define case_compare_ref_unreadable
    local id compare_ref_unreadable
    local d "$CERT_WORK/`id'"
    capture mkdir "`d'"
    clear
    quietly set obs 2
    gen str1 k = cond(_n == 1, "a", "b")
    gen str1 v = cond(_n == 1, "1", "2")
    quietly save "`d'/cur.dta", replace
    _cert_try, id(`id'_missing) cmd(dw_compare, current("`d'/cur.dta") reference("`d'/no_such_reference.dta") idvars(k)) find(first)
    local first = r(rc) == 0 & r(found)
    quietly dw_compare, current("`d'/cur.dta") reference("`d'/no_such_reference.dta") idvars(k)
    local added = r(n_added)
    tempname fh
    file open `fh' using "`d'/zero.dta", write binary replace
    file close `fh'
    capture mkdir "`d'/folder.dta"
    _cert_try, id(`id'_zero) cmd(dw_compare, current("`d'/cur.dta") reference("`d'/zero.dta") idvars(k))
    local z_r = r(rc) != 0
    local z_e = r(envelope)
    _cert_try, id(`id'_folder) cmd(dw_compare, current("`d'/cur.dta") reference("`d'/folder.dta") idvars(k))
    local f_r = r(rc) != 0
    local f_e = r(envelope)
    _cert_flags missing_first_deposit `first'
    local a `"`r(s)'"'
    _cert_flags zero_refused `z_r' zero_envelope `z_e' folder_refused `f_r' folder_envelope `f_e'
    _cert_json, id(`id') body(`"{`a', "missing_added": `added', `r(s)'}"')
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

* One missing key is accepted; two with the same missing key are refused
* and nothing is written (#512).
program define case_save_isid_missing_key
    local id save_isid_missing_key
    foreach w in one two {
        capture erase "$CERT_WORK/`id'_`w'.dta"
        dw_use, filename(missing_key_`w'.csv) path("$CERT_FIX")
        capture rename *, upper
        _cert_try, id(`id'_`w') cmd(dw_save, filename(`id'_`w') path("$CERT_WORK") idvars(REF_AREA TIME_PERIOD) nosidecar)
        local rc_`w' = r(rc)
        local env_`w' = r(envelope)
        capture confirm file "$CERT_WORK/`id'_`w'.dta"
        local wr_`w' = _rc == 0
    }
    local w1 = `rc_one' == 0 & `wr_one'
    local r2 = `rc_two' != 0
    local nw2 = !`wr_two'
    _cert_flags one_missing_written `w1' two_missing_refused `r2' two_missing_envelope `env_two' ///
        two_missing_not_written `nw2'
    _cert_json, id(`id') body(`"{`r(s)'}"')
end

program define case_reviewer_refuses_api
    local id reviewer_refuses_api
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    capture mkdir "`d'"
    global dw_mode "reviewer"
    global dw_apis_allowed "FALSE"
    global teamsRawData "`d'"
    global teamsRawDataCanonical "`d'"
    _cert_try, id(`id') cmd(dw_api_fetch csv, fetchkey(never_cached) url("https://example.org/x.csv"))
    local refused = r(rc) != 0
    local env = r(rc) != 0 & r(envelope)
    _cert_unset dw_mode dw_apis_allowed teamsRawData teamsRawDataCanonical
    _cert_bool `refused'
    local s_ref `r(s)'
    _cert_bool `env'
    local s_env `r(s)'
    _cert_json, id(`id') body(`"{"refused": `s_ref', "envelope": `s_env'}"')
end

program define case_reviewer_guard_refuses
    local id reviewer_guard_refuses
    global dw_mode "reviewer"
    _cert_try, id(`id') cmd(dw_require_no_api, context(certify))
    local refused = r(rc) != 0
    local env = r(rc) != 0 & r(envelope)
    local i 0
    foreach state in "producer true" "reviewer true" "producer false" ". true" {
        local ++i
        global dw_mode : word 1 of `state'
        if "$dw_mode" == "." global dw_mode ""
        global dw_apis_allowed : word 2 of `state'
        capture dw_require_no_api, context(certify)
        _cert_bool `=cond(`i' == 1, _rc == 0, _rc != 0)'
        local s`i' `r(s)'
    }
    global dw_mode ""
    global dw_apis_allowed ""
    _cert_bool `refused'
    local s_ref `r(s)'
    _cert_bool `env'
    local s_env `r(s)'
    _cert_json, id(`id') body(`"{"refused": `s_ref', "envelope": `s_env', "producer_passes": `s1', "reviewer_with_flag_refused": `s2', "producer_without_flag_refused": `s3', "no_mode_refused": `s4'}"')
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
            foreach k in path written_at user dw_mode written_with sha256 schema isid {
                if strpos(`"`macval(line)'"', `""`k'":"') local found `found' `k'
            }
            if ustrregexm(`"`macval(line)'"', `""rows": *([0-9]+)"') local rows = ustrregexs(1)
            if ustrregexm(`"`macval(line)'"', `""cols": *([0-9]+)"') local cols = ustrregexs(1)
            file read `fh' line
        }
        file close `fh'
    }
    local missing ""
    foreach k in path written_at user dw_mode written_with sha256 schema isid {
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

* The detailed report of dw_compare, written to a file: whether its bytes
* are those of expected/compare_report.md, and its size.
capture mata: mata drop _cert_wholefile()
capture mata: mata drop _cert_nohead()
mata:
string scalar _cert_wholefile(string scalar path)
{
    real scalar fh
    string scalar s
    string matrix b
    fh = fopen(path, "r")
    s = ""
    while ((b = fread(fh, 65536)) != J(0, 0, "")) s = s + b
    fclose(fh)
    return(s)
}
// A report without its header: the lines that start with ">" and the empty
// line after them.
string scalar _cert_nohead(string scalar s)
{
    real scalar a, b
    a = strpos(s, char(10) + "> ")
    if (!a) return(s)
    b = strpos(substr(s, a + 1, .), char(10) + char(10))
    return(substr(s, 1, a) + substr(s, a + b + 2, .))
}
end
program define case_compare_report
    local id compare_report
    foreach side in reference current {
        import delimited using "$CERT_FIX/compare_report_`side'.csv", clear varnames(1) case(preserve) asdouble
        quietly save "$CERT_WORK/cmpr_`side'.dta", replace
    }
    local md "$CERT_WORK/`id'_compare.md"
    dw_compare, current("$CERT_WORK/cmpr_current.dta") reference("$CERT_WORK/cmpr_reference.dta") ///
        idvars(REF_AREA INDICATOR TIME_PERIOD) tol(1e-5) label(`id') report("`md'") ///
        unitvar(REF_AREA) baseunits(AAA BBB CCC DDD) groupvar(INDICATOR) levelnames(countries aggregates)
    local chg = r(n_changed_rows)
    local add = r(n_added)
    local rem = r(n_removed)
    * The file without its header: the same bytes for the same data.
    mata: _cert_md = _cert_nohead(_cert_wholefile(st_local("md")))
    mata: st_local("same", _cert_md == _cert_wholefile("$CERT_FIX/expected/compare_report.md") ? "true" : "false")
    mata: st_local("bytes", strofreal(strlen(_cert_md)))
    mata: st_local("lines", strofreal(strlen(_cert_md) - strlen(subinstr(_cert_md, char(10), ""))))
    _cert_json, id(`id') body(`"{"identical": `same', "bytes": `bytes', "lines": `lines', "changed": `chg', "added": `add', "removed": `rem'}"')
end

* The header of the two Markdown reports, and refresh.
program define case_report_header
    local id report_header
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree(st_local("d")); _cert_rmkdirs(st_local("d"))
    local nl = char(10)
    local dep "k,v`nl'x,1`nl'y,2`nl'"
    local smry "REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE`nl'AAA,2020,X,1`nl'AAA,2021,X,2.5`nl',2020,X,3`nl'"
    mata: _cert_put("`d'/deposit.csv", st_local("dep")); _cert_put("`d'/bare.csv", st_local("dep")); _cert_put("`d'/changed.csv", st_local("dep") + "z,3" + char(10)); _cert_put("`d'/summary.csv", st_local("smry"))
    foreach f in deposit summary changed {
        if "`f'" != "changed" quietly _dw_sha256 using "`d'/`f'.csv"
        if "`f'" != "changed" local sha_`f' "`r(sha256)'"
        local sha = cond("`f'" == "summary", "`sha_summary'", "`sha_deposit'")
        local j `"{"user": "Data team", "written_at": "2026-12-01T10:20:30+0200", "written_with": {"language": "Python", "version": "3.11.9", "toolkit": "0.21.0"}, "sha256": "`sha'"}"'
        mata: _cert_put("`d'/`f'.csv.provenance.json", st_local("j") + char(10))
    }
    clear
    quietly set obs 2
    quietly gen str1 k = cond(_n == 1, "x", "y")
    quietly gen double v = _n
    quietly save "`d'/ref.dta", replace
    quietly replace v = 3 in 2
    quietly save "`d'/cur.dta", replace
    global CSO_USER_ID "Reviewer One"
    local md "`d'/c_compare.md"
    local sm "`d'/summary.md"
    local cmp `"quietly dw_compare, current("`d'/cur.dta") reference("`d'/ref.dta") idvars(k) label(c) report("`md'")"'
    local cols country(REF_AREA) year(TIME_PERIOD) indicator(INDICATOR) value(OBS_VALUE)
    local sum `"quietly dw_generate_markdown_report "`d'/summary.csv", `cols' outputpath("`d'")"'
    global dw_mode "producer"
    `cmp' refsource("`d'/deposit.csv")
    mata: st_local("j1", _cert_vstrs(_cert_head("`md'")))
    mata: _cert_l = cat("`md'"); st_local("below", substr(_cert_l[1], 1, 2) == "# " & _cert_l[2] == "" & substr(_cert_l[3], 1, 2) == "> " & _cert_l[5] == "" ? "true" : "false")
    `cmp' refsource("`d'/changed.csv")
    mata: st_local("j2", _cert_vjs(_cert_head("`md'")[1]))
    `cmp' refsource("`d'/bare.csv")
    mata: st_local("j3", _cert_vjs(_cert_head("`md'")[1]))
    global dw_mode "reviewer"
    `cmp' refsource("`d'/deposit.csv")
    mata: st_local("j4", _cert_vstrs(_cert_head("`md'")))
    mata: _cert_put("`md'", "kept" + char(10))
    `cmp' refsource("`d'/deposit.csv") norefresh
    mata: st_local("k1", _cert_wholefile("`md'") == "kept" + char(10) ? "true" : "false")
    `cmp' refsource("`d'/deposit.csv")
    mata: st_local("k2", substr(_cert_wholefile("`md'"), 1, 2) == "# " ? "true" : "false")
    global dw_mode "producer"
    `sum'
    mata: st_local("j5", _cert_vstrs(_cert_head("`sm'")))
    global dw_mode "reviewer"
    `sum'
    mata: st_local("j6", _cert_vstrs(_cert_head("`sm'")))
    mata: st_local("j7", _cert_vstrs(_cert_sumbody("`sm'")))
    mata: _cert_put("`sm'", "kept" + char(10))
    `sum' norefresh
    mata: st_local("k3", _cert_wholefile("`sm'") == "kept" + char(10) ? "true" : "false")
    quietly dw_process_all_csv_files "`d'", `cols' outputpath("`d'") norefresh
    mata: st_local("k4", _cert_wholefile("`sm'") == "kept" + char(10) ? "true" : "false")
    `sum'
    mata: st_local("k5", substr(_cert_wholefile("`sm'"), 1, 2) == "# " ? "true" : "false")
    _cert_unset dw_mode CSO_USER_ID
    _cert_json, id(`id') body(`"{"compare_producer": `j1', "compare_below_title": `below', "compare_changed_file": `j2', "compare_no_record": `j3', "compare_reviewer": `j4', "compare_kept": `k1', "compare_written_again": `k2', "summary_producer": `j5', "summary_reviewer": `j6', "summary_body": `j7', "summary_kept": `k3', "folder_kept": `k4', "summary_written_again": `k5'}"')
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
    dw_collaboration, root("`d'") reload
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

* The recorded name (#261) and written_with (#600). certify.py runs Stata with
* USERNAME=certify; the identity is the global, as Stata sets no variable.
program define case_recorded_identity
    local id recorded_identity
    local d "$CERT_WORK/`id'"
    capture mkdir "`d'"
    capture mkdir "`d'/.git"
    tempname fh
    file open `fh' using "`d'/cso_project.yml", write text replace
    file write `fh' "schema: cso_project/1" _n "collaboration: multi-producer" _n
    file close `fh'
    global CSO_USER_ID ""
    dw_current_user
    local unset "`r(user)'"
    global CSO_USER_ID "  Data team  "
    dw_current_user
    local set "`r(user)'"
    global CSO_USER_ID "   "
    dw_current_user
    local blank "`r(user)'"
    dw_collaboration, root("`d'") reload
    global dw_session_start "2000-01-01T00:00:00+0000"
    capture erase "`d'/x.dta"
    capture erase "`d'/x.dta.provenance.json"
    clear
    set obs 1
    gen a = 1
    dw_save, filename(x) path("`d'") idvars(a) overwrite        // under the login
    global CSO_USER_ID "  Data team  "
    replace a = 2
    _cert_try, id(`id') cmd(dw_save, filename(x) path("`d'") idvars(a) overwrite) find(takeover)
    _cert_bool `=(r(rc) != 0 & r(envelope))'
    local s_first `r(s)'
    _cert_try, id(`id'_b) cmd(dw_save, filename(x) path("`d'") idvars(a) overwrite) find(takeover)
    _cert_bool `r(found)'
    local s_names `r(s)'
    capture noisily dw_save, filename(x) path("`d'") idvars(a) overwrite takeover
    _cert_bool `=(_rc == 0)'
    local s_taken `r(s)'
    replace a = 3
    capture noisily dw_save, filename(x) path("`d'") idvars(a) overwrite
    _cert_bool `=(_rc == 0)'
    local s_next `r(s)'
    local sc "`d'/x.dta.provenance.json"
    quietly _dw_json using "`sc'", keys(user written_with written_with.language written_with.version written_with.toolkit)
    local user "`r(v1)'"
    local nkeys "`r(v2)'"
    local lang "`r(v3)'"
    local vers "`r(v4)'"
    local tk "`r(v5)'"
    quietly dw_toolkit_version
    _cert_bool `=("`tk'" == "`r(version)'")'
    local s_tk `r(s)'
    _cert_bool `=("`lang'" == "Stata")'
    local s_lang `r(s)'
    mata: st_local("login", strofreal(strpos(invtokens(cat(st_local("sc"))'), char(34) + "certify" + char(34)) > 0))
    _cert_bool `login'
    local s_login `r(s)'
    local ww "[]"
    if "`lang'" != "" & "`vers'" != "" & "`tk'" != "" local ww `"["language", "version", "toolkit"]"'
    * Back to the plain session the other cases expect.
    global CSO_USER_ID ""
    global dw_collaboration_model "single-producer"
    global dw_project_file ""
    global dw_session_start ""
    _cert_json, id(`id') body(`"{"unset": "`unset'", "set": "`set'", "blank": "`blank'", "sidecar_user": "`user'", "login_in_sidecar": `s_login', "written_with": `ww', "language_is_own": `s_lang', "toolkit_is_own": `s_tk', "first_save_stops": `s_first', "names_takeover": `s_names', "takeover_passes": `s_taken', "next_save_passes": `s_next'}"')
end

* dw_compare refuses a missing id variable and repeated ids on either side (#455).
program define case_compare_bad_keys
    local id compare_bad_keys
    foreach f in compare_current compare_reference duplicate_keys {
        import delimited using "$CERT_FIX/`f'.csv", clear varnames(1) case(preserve) asdouble
        quietly save "$CERT_WORK/cbk_`f'.dta", replace
    }
    local cur "$CERT_WORK/cbk_compare_current.dta"
    local ref "$CERT_WORK/cbk_compare_reference.dta"
    local dup "$CERT_WORK/cbk_duplicate_keys.dta"
    capture dw_compare, current("`cur'") reference("`ref'") idvars(REF_AREA TIME_PERIOD)
    local u = _rc == 0
    _cert_try, id(`id'_missing) cmd(dw_compare, current("`cur'") reference("`ref'") idvars(REF_AREA NO_SUCH_KEY)) find(NO_SUCH_KEY)
    local m_r = r(rc) != 0
    local m_e = r(envelope)
    local m_n = r(found)
    _cert_try, id(`id'_dupcur) cmd(dw_compare, current("`dup'") reference("`ref'") idvars(REF_AREA TIME_PERIOD))
    local c_r = r(rc) != 0
    local c_e = r(envelope)
    _cert_try, id(`id'_dupref) cmd(dw_compare, current("`cur'") reference("`dup'") idvars(REF_AREA TIME_PERIOD))
    local r_r = r(rc) != 0
    local r_e = r(envelope)
    _cert_flags unique_ok `u' missing_by_refused `m_r' missing_by_envelope `m_e' missing_by_named `m_n' ///
        dup_current_refused `c_r' dup_current_envelope `c_e' dup_reference_refused `r_r' dup_reference_envelope `r_e'
    _cert_json, id(`id') body(`"{`r(s)'}"')
end

* One missing key on each side is accepted and the two are matched (#512).
program define case_compare_missing_key
    local id compare_missing_key
    foreach f in missing_key_one missing_key_one_current missing_key_two {
        import delimited using "$CERT_FIX/`f'.csv", clear varnames(1) case(preserve) asdouble
        quietly save "$CERT_WORK/cmk_`f'.dta", replace
    }
    local ref "$CERT_WORK/cmk_missing_key_one.dta"
    local cur "$CERT_WORK/cmk_missing_key_one_current.dta"
    local two "$CERT_WORK/cmk_missing_key_two.dta"
    capture dw_compare, current("`cur'") reference("`ref'") idvars(REF_AREA TIME_PERIOD) ///
        valuevars(OBS_VALUE) tol(1e-6)
    local ok = _rc == 0
    local add = cond(`ok', r(n_added), -1)
    local rem = cond(`ok', r(n_removed), -1)
    local chg = cond(`ok', r(n_changed_rows), -1)
    _cert_try, id(`id'_dupcur) cmd(dw_compare, current("`two'") reference("`ref'") idvars(REF_AREA TIME_PERIOD))
    local c_r = r(rc) != 0
    local c_e = r(envelope)
    _cert_try, id(`id'_dupref) cmd(dw_compare, current("`cur'") reference("`two'") idvars(REF_AREA TIME_PERIOD))
    local r_r = r(rc) != 0
    local r_e = r(envelope)
    _cert_flags one_missing_ok `ok' dup_current_refused `c_r' dup_current_envelope `c_e' ///
        dup_reference_refused `r_r' dup_reference_envelope `r_e'
    _cert_json, id(`id') body(`"{`r(s)', "added": `add', "removed": `rem', "changed": `chg'}"')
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

program define case_merge_shared_column
    local id merge_shared_column
    clear
    quietly set obs 2
    gen str3 REF_AREA = cond(_n == 1, "AAA", "CCC")
    gen v = cond(_n == 1, 10, 30)
    gen str1 name = cond(_n == 1, "a", "c")
    quietly save "$CERT_WORK/`id'_right.dta", replace
    drop name
    quietly replace REF_AREA = "BBB" in 2
    quietly replace v = _n
    dw_merge 1:1 REF_AREA using "$CERT_WORK/`id'_right.dta"
    quietly describe, varlist
    local cols ""
    foreach c in `r(varlist)' {
        local cols = cond(`"`cols'"' == "", `""`c'""', `"`cols', "`c'""')
    }
    foreach c in v_x v_y {
        local `c' ""
        forvalues i = 1/`=_N' {
            local one = cond(missing(`c'[`i']), "null", string(`c'[`i']))
            local `c' = cond(`i' == 1, "`one'", "``c'', `one'")
        }
    }
    _cert_json, id(`id') body(`"{"columns": [`cols'], "v_x": [`v_x'], "v_y": [`v_y']}"')
end

program define case_compare_default_tolerance
    local id compare_default_tolerance
    clear
    quietly set obs 3
    gen str1 k = char(96 + _n)
    gen double v = 1
    quietly save "$CERT_WORK/`id'_ref.dta", replace
    quietly replace v = 1.000005 in 2
    quietly replace v = 1.00002 in 3
    quietly save "$CERT_WORK/`id'_cur.dta", replace
    tempname ch
    dw_compare, current("$CERT_WORK/`id'_cur.dta") reference("$CERT_WORK/`id'_ref.dta") idvars(k) valuevars(v)
    local n = r(n_changed_rows)
    * The changed key: the comparison again, one row at a time.
    local keys ""
    foreach k in a b c {
        foreach f in cur ref {
            use "$CERT_WORK/`id'_`f'.dta", clear
            quietly keep if k == "`k'"
            quietly save "$CERT_WORK/`id'_`f'1.dta", replace
        }
        quietly dw_compare, current("$CERT_WORK/`id'_cur1.dta") reference("$CERT_WORK/`id'_ref1.dta") idvars(k) valuevars(v)
        if r(n_changed_rows) local keys = cond(`"`keys'"' == "", `""`k'""', `"`keys', "`k'""')
    }
    _cert_json, id(`id') body(`"{"changed": `n', "changed_keys": [`keys']}"')
end

program define case_save_replace_producer
    local id save_replace_producer
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    capture mkdir "`d'"
    global dw_mode "producer"
    global teamsFolder "`d'"
    global teamsFolderCanonical "`d'"
    local save dw_save, filename(x.csv) path("`d'") idvars(a)
    clear
    quietly set obs 1
    gen a = 1
    quietly `save'
    quietly replace a = 2
    _cert_try, id(`id') cmd(`save' overwrite) find(force)
    local stops = r(rc) != 0
    local env = r(rc) != 0 & r(envelope)
    local names = r(found)
    _cert_a `d'
    local kept = r(a) == 1
    quietly replace a = 3
    capture `save' nooverwrite force
    local fonly = _rc != 0
    quietly replace a = 4
    quietly `save' overwrite force
    _cert_a `d'
    local forced = r(a) == 4
    global dw_mode ""
    quietly replace a = 5
    quietly `save' overwrite
    _cert_a `d'
    local nomode = r(a) == 5
    global dw_mode "reviewer"
    global teamsWrkData "`d'"
    global teamsFolderCanonical ""
    quietly replace a = 6
    quietly `save'
    _cert_a `d'
    local rev = r(a) == 6
    _cert_unset dw_mode teamsFolder teamsWrkData teamsFolderCanonical
    _cert_flags overwrite_alone_stops `stops' envelope `env' names_force `names' file_kept `kept' force_replaces `forced' force_without_overwrite_stops `fonly' no_mode_overwrite_replaces `nomode' reviewer_replaces `rev'
    _cert_json, id(`id') body(`"{`r(s)'}"')
end

* The one value of x.csv in a folder, the data in memory untouched.
program define _cert_a, rclass
    args d
    preserve
    quietly import delimited using "`d'/x.csv", clear
    return scalar a = a[1]
    restore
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

* A reviewer's dw_save: the check against the deposit and the review file.
* The deposit's files are written as bytes and their records by hand.
program define _cert_review_x
    clear
    quietly set obs 3
    gen str3 REF_AREA = word("AAA BBB CCC", _n)
    gen int TIME_PERIOD = 2020
    gen double OBS_VALUE = _n + 0.5
end

mata:
/* A role's report as JSON strings, with the user and the time of the review replaced. */
string scalar _cert_role_report(string scalar file, string scalar me, real scalar brief)
{
    string colvector L
    string scalar s, t, bs, dq
    real scalar i
    bs = char(92)
    dq = char(34)
    if (!fileexists(file)) return("")
    if (strpos(_cert_bytes(file), char(13))) _error(3498, "a carriage return in " + file)
    L = cat(file)
    s = ""
    for (i = 1; i <= rows(L); i++) {
        t = subinstr(L[i], me, "<user>")
        if (substr(t, 1, 20) == "> - **Reviewed by:**") t = ustrregexra(t, "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$", "<time>")
        if (brief & !(substr(t, 1, 2) == "**" | substr(t, 1, 7) == "| a.csv" | substr(t, 1, 2) == "- ")) continue
        t = subinstr(subinstr(t, bs, bs + bs), dq, bs + dq)
        s = s + (s == "" ? "" : ", ") + dq + t + dq
    }
    return(s)
}
end
program define _cert_review_rec
    args f rows
    quietly _dw_sha256 using "`f'"
    local j `"{"sha256": "`r(sha256)'", "user": "alice", "written_at": "2026-01-02T03:04:05Z", "isid": ["REF_AREA", "TIME_PERIOD"], "schema": {"rows": `rows'}}"'
    mata: _cert_put(st_local("f") + ".provenance.json", st_local("j") + char(10))
end

program define case_review_file
    local id review_file
    local d "$CERT_WORK/`id'"
    foreach f in "" /deposit /deposit/gn /deposit/gn/sub /deposit/gn/v2 /sandbox /sandbox/gn /sandbox/gn/v2 /records {
        capture mkdir "`d'`f'"
    }
    local dep "`d'/deposit/gn"
    local sb "`d'/sandbox/gn"
    local file "`d'/records/gn/review.yml"
    capture erase "`file'"
    global dw_mode "reviewer"
    global teamsWrkData "`d'/sandbox"
    global teamsWrkDataCanonical "`d'/deposit"
    global dw_records_dir "`d'/records"
    local keys "REF_AREA TIME_PERIOD"
    local head "REF_AREA,TIME_PERIOD,OBS_VALUE"
    * The reviewer's own bytes, deposited: with a record, and without one.
    _cert_review_x
    quietly dw_save, filename(same.csv) path("`sb'") idvars(`keys') noreview
    copy "`sb'/same.csv" "`dep'/same.csv", replace
    copy "`sb'/same.csv" "`dep'/norecord.csv", replace
    copy "`sb'/same.csv" "`dep'/toobig.csv", replace
    _cert_review_rec "`dep'/same.csv" 3
    mata: _cert_put("`dep'/rows.csv", "`head'" + char(10) + "CCC,2020,3.5" + char(10) + "AAA,2020,1.5" + char(10) + "BBB,2020,2.5" + char(10))
    _cert_review_rec "`dep'/rows.csv" 3
    mata: _cert_put("`dep'/diff.csv", "`head'" + char(10) + "AAA,2020,1.5" + char(10) + "BBB,2020,9" + char(10) + "DDD,2020,4.5" + char(10))
    _cert_review_rec "`dep'/diff.csv" 3
    mata: _cert_put("`dep'/cols.csv", "`head',NOTE" + char(10) + "AAA,2020,1.5,x" + char(10) + "BBB,2020,2.5,y" + char(10) + "CCC,2020,3.5,z" + char(10))
    _cert_review_rec "`dep'/cols.csv" 3
    * Deposited and not rerun: one beside the files rerun, one in the part v2
    * that the review covers, and one in the part sub that it does not.
    foreach f in later.csv v2/old.csv sub/later.csv gone.csv {
        mata: _cert_put("`dep'/`f'", "`head'" + char(10) + "AAA,2020,1.5" + char(10))
        _cert_review_rec "`dep'/`f'" 1
    }
    * A file rerun and then gone from the sandbox (an output renamed): its
    * entry is dropped, and gone.csv is listed as not rerun.
    _cert_review_x
    quietly dw_save, filename(gone.csv) path("`sb'") idvars(`keys')
    erase "`sb'/gone.csv"
    foreach f in same norecord rows diff cols new {
        _cert_review_x
        quietly dw_save, filename(`f'.csv) path("`sb'") idvars(`keys')
    }
    _cert_review_x
    quietly dw_save, filename(new.csv) path("`sb'/v2") idvars(`keys')
    * A deposited file without a record, too large to hash here: not checked.
    global dw_review_hash_max 0
    _cert_review_x
    quietly dw_save, filename(toobig.csv) path("`sb'") idvars(`keys')
    global dw_review_hash_max ""
    mata: _cert_review_first = _cert_bytes("`file'")
    _cert_review_x
    quietly dw_save, filename(same.csv) path("`sb'") idvars(`keys')
    local me : env USERNAME
    foreach v in LOGNAME USER LNAME {
        if `"`me'"' == "" local me : env `v'
    }
    if `"`me'"' == "" local me `"`c(username)'"'
    mata: _cert_review_out("`file'", _cert_review_first, st_local("me"), "$CERT_OUT/`id'.json")
    _cert_unset dw_mode teamsWrkData teamsWrkDataCanonical dw_records_dir
end
mata:
void _cert_review_out(string scalar file, string scalar first, string scalar me, string scalar out)
{
    string colvector L
    string scalar s, t, bs, dq
    real scalar i
    bs = char(92)
    dq = char(34)
    L = cat(file)
    s = ""
    for (i = 1; i <= rows(L); i++) {
        t = ustrregexra(L[i], dq + "[0-9a-f]{64}" + dq, dq + "<sha>" + dq)
        t = subinstr(t, "reviewer: " + dq + me + dq, "reviewer: " + dq + "<user>" + dq)
        t = subinstr(subinstr(t, bs, bs + bs), dq, bs + dq)
        s = s + (i > 1 ? ", " : "") + dq + t + dq
    }
    _cert_put(out, "{" + dq + "lines" + dq + ": [" + s + "], " + dq + "lf_only" + dq + ": " + (strpos(first, char(13)) ? "false" : "true") + ", " + dq + "unchanged_by_rerun" + dq + ": " + (_cert_bytes(file) == first ? "true" : "false") + ", " + dq + "report" + dq + ": [" + _cert_role_report(subinstr(file, "review.yml", "report_reviewer.md"), me, 0) + "]}" + char(10))
}
end

* A reviewer's run looks at Z:, and adds a reproduced file that is not there (#663).
mata:
string scalar _cert_rz_user(string scalar s) return(subinstr(s, char(34) + st_global("CERT_ME") + char(34), char(34) + "<user>" + char(34)))
string scalar _cert_rz_q(string scalar s) return(char(34) + subinstr(subinstr(s, char(92), char(92) + char(92)), char(34), char(92) + char(34)) + char(34))
void _cert_rz_line(string scalar f)
{
    string colvector L
    real scalar i
    string scalar s
    s = ""
    if (fileexists(f)) {
        L = cat(f)
        for (i = 1; i <= rows(L); i++) if (substr(L[i], 1, 7) == "    z: ") s = s + strtrim(L[i])
    }
    st_local("line", _cert_rz_q(_cert_rz_user(s)))
}
void _cert_rz_lines(string scalar f)
{
    string colvector L
    real scalar i
    string scalar s
    L = (fileexists(f) ? cat(f) : "no file")
    s = ""
    for (i = 1; i <= rows(L); i++) {
        L[i] = ustrregexra(subinstr(_cert_rz_user(L[i]), char(34) + st_global("CERT_ME") + ", ", char(34) + "<user>, "), "<user>, [0-9TZ:-]{20}", "<user>, <time>")
        L[i] = ustrregexra(L[i], char(34) + "[0-9a-f]{64}" + char(34), char(34) + "<sha>" + char(34))
        s = s + (i == 1 ? "" : ", ") + _cert_rz_q(L[i])
    }
    st_local("lines", s)
}
void _cert_rz_kept(string scalar f, | real scalar shas)
{
    string scalar x, t, out, q
    q = char(34)
    x = _cert_bytes(f)
    out = ""
    while (1) {
        t = (strpos(x, char(10)) ? substr(x, 1, strpos(x, char(10)) - 1) : x)
        if (ustrregexm(t, "^(    " + q + "(copied_at|agent|code_commit|written_with)" + q + ": ).*?(,?)$")) t = ustrregexs(1) + "<value>" + ustrregexs(3)
        t = _cert_rz_user(t)
        if (args() < 2) t = ustrregexra(t, q + "[0-9a-f]{64}" + q, q + "<sha>" + q)
        out = out + (out == "" ? "" : ", ") + _cert_rz_q(t)
        if (!strpos(x, char(10))) break
        x = substr(x, strpos(x, char(10)) + 1, .)
    }
    st_local("kept", out)
}
end
program define _cert_rz_put
    args f text
    _dw_files mkdir "`=substr("`f'", 1, strrpos("`f'", "/") - 1)'"
    mata: _cert_put("`f'", "id,v" + char(10) + subinstr(st_local("text"), " ", char(10)) + char(10))
end
program define _cert_rz_record
    args f of user
    quietly _dw_sha256 using "`of'"
    local sha "`r(sha256)'"
    mata: q = char(34); n = char(10); _cert_put("`f'", "{" + n + "  " + q + "user" + q + ": " + q + "`user'" + q + "," + n + "  " + q + "sha256" + q + ": " + q + "`sha'" + q + "," + n + "  " + q + "isid" + q + ": [" + q + "id" + q + "]," + n + "  " + q + "schema" + q + ": {" + q + "rows" + q + ": 2}," + n + "  " + q + "note" + q + ": " + q + "a/b, " + uchar(233) + q + n + "}" + n)
end
program define _cert_rz_project
    args w
    mata: _cert_rmtree("`w'")
    foreach p in teams/raw/src z/raw sandbox/wrk/s1 sandbox/raw {
        _cert_mkdirs "`w'/`p'"
    }
    foreach p in teams z {
        _cert_rz_put "`w'/`p'/wrk/s1/a.csv" "a,1 b,2"
        _cert_rz_record "`w'/`p'/wrk/s1/a.csv.provenance.json" "`w'/`p'/wrk/s1/a.csv" ana
    }
    global dw_mode "reviewer"
    global teamsWrkData "`w'/sandbox/wrk"
    global teamsWrkDataCanonical "`w'/teams/wrk"
    global teamsRawData "`w'/sandbox/raw"
    global teamsRawDataCanonical "`w'/teams/raw"
    global teamsFolderCanonical "`w'/teams"
    global dwZDrive "`w'/z"
    global dw_z_available "1"
    global dw_records_dir "`w'/records"
    global dw_fill_z ""
end
* The codes since the last call, and the files on Z:.
program define _cert_rz_said, rclass
    args w rc
    quietly dw_warnings, clear
    local codes "`r(warning_codes)' `r(note_codes)' `r(stop_codes)'"
    local codes : list uniq codes
    local codes : list sort codes
    if "`codes'" == "" local codes = cond(`rc', "refused", "ok")
    _dw_files list "`w'/z"
    return local z `"`r(files)'"'
    return local codes "`codes'"
end
program define _cert_rz_save, rclass
    args w add opts
    clear
    quietly set obs 2
    generate str1 id = cond(_n == 1, "a", "b")
    generate int v = cond(_n == 1, 1 + `add', 2)
    quietly dw_warnings, clear
    capture noisily dw_save, filename(a.csv) path("`w'/sandbox/wrk/s1") idvars(id) `opts'
    _cert_rz_said "`w'" `=_rc'
    local s `""`r(codes)'""'
    local z `"`r(z)'"'
    mata: _cert_rz_line("`w'/records/s1/review.yml")
    return local out `"[`s', `line', "`z'"]"'
end
program define _cert_rz_read, rclass
    args w rel opts
    quietly dw_warnings, clear
    capture noisily dw_use, filename("`w'/sandbox/`rel'") `opts'
    _cert_rz_said "`w'" `=_rc'
    local s `""`r(codes)'""'
    local z `"`r(z)'"'
    mata: _cert_rz_lines("`w'/records/s1/reads.yml")
    return local out `"[`s', `lines', "`z'"]"'
end
program define case_review_z
    local id review_z
    _cert_fresh `id'
    local w "`r(d)'/p"
    local z "`w'/z/wrk/s1/a.csv"
    local a "`w'/teams/wrk/s1/a.csv"
    local x ".provenance.json"
    _dw_current_user me, session
    global CERT_ME `"`me'"'
    local body ""
    foreach s in same file_missing record_missing no_record_anywhere file_differs record_differs record_without_file ///
        same_rows not_reproduced told_none session_none unknown_word z_away no_z deposit_changed {
        _cert_rz_project "`w'"
        if inlist("`s'", "file_missing", "no_record_anywhere", "same_rows", "not_reproduced") | ///
            inlist("`s'", "told_none", "session_none", "unknown_word", "deposit_changed") {
            erase "`z'"
            erase "`z'`x'"
        }
        if "`s'" == "record_missing" erase "`z'`x'"
        if "`s'" == "no_record_anywhere" erase "`a'`x'"
        if "`s'" == "file_differs" _cert_rz_put "`z'" "a,9 b,2"
        if "`s'" == "record_differs" _cert_rz_record "`z'`x'" "`a'" ben
        if "`s'" == "record_without_file" erase "`z'"
        if "`s'" == "same_rows" {
            _cert_rz_put "`a'" "b,2 a,1"
            _cert_rz_record "`a'`x'" "`a'" ana
        }
        if "`s'" == "session_none" global dw_fill_z "none"
        if "`s'" == "z_away" global dw_z_available "0"
        if "`s'" == "no_z" _cert_unset dwZDrive dw_z_available
        if "`s'" == "deposit_changed" _cert_rz_put "`a'" "a,7 b,2"
        local opts ""
        if "`s'" == "told_none" local opts "fillz(none)"
        if "`s'" == "unknown_word" local opts "fillz(yes)"
        _cert_rz_save "`w'" `=("`s'" == "not_reproduced")' "`opts'"
        local body `"`body'"`s'": `r(out)', "'
        mata: st_local("rep", _cert_role_report("`w'/records/s1/report_reviewer.md", st_global("CERT_ME"), 1))
        local body `"`body'"`s'_report": [`rep'], "'
        if inlist("`s'", "file_missing", "no_record_anywhere", "same_rows") {
            mata: _cert_rz_kept("`z'`x'")
            local body `"`body'"`s'_record": [`kept'], "'
        }
        if "`s'" == "file_missing" {
            mata: _cert_rz_was = _cert_bytes("`z'`x'")
            _cert_rz_save "`w'" 0
            mata: st_local("same", _cert_bytes("`z'`x'") == _cert_rz_was ? "true" : "false")
            local body `"`body'"again": `r(out)', "again_left_alone": `same', "'
        }
    }
    _cert_rz_project "`w'"
    local fix = subinstr("$CERT_FIX", "\", "/", .)
    if !regexm("`fix'", "^(/|[A-Za-z]:)") local fix = subinstr(c(pwd), "\", "/", .) + "/`fix'"
    copy "`fix'/download/population.csv.gz" "`w'/teams/raw/src/population.csv.gz"
    global dw_url_allowlist `""^file://""'
    local url = "file://" + cond(substr("`fix'", 1, 1) == "/", "", "/") + "`fix'/download/population.csv.gz"
    quietly dw_warnings, clear
    foreach s in download download_list {
        if "`s'" == "download" {
            quietly dw_download_raw "`url'", to(src/population.csv.gz)
            local one "`r(z)'"
            local who `"`r(z_filled_by)'"'
        }
        else {
            mata: _cert_put("`w'/list.csv", "key,url,rel_path" + char(10) + "p,`url',src/population.csv.gz" + char(10))
            capture frame drop _certgot
            quietly dw_download_files using "`w'/list.csv", sector(s1) frame(_certgot)
            frame _certgot: local one = z[1]
            frame _certgot: local who = z_filled_by[1]
            frame drop _certgot
        }
        mata: st_local("who", _cert_rz_q(_cert_rz_user(char(34) + st_local("who") + char(34))))
        _cert_rz_said "`w'" 0
        local body `"`body'"`s'": ["`r(codes)'", "`one'", `who', "`r(z)'"], "'
    }
    * The files a run only reads: a.csv, and b.csv of the raw data beside it.
    foreach s in read_complete read_missing read_no_record read_all read_told_all read_own read_z_away {
        _cert_rz_project "`w'"
        if !inlist("`s'", "read_complete", "read_no_record") erase "`z'"
        if "`s'" != "read_complete" erase "`z'`x'"
        if "`s'" == "read_all" global dw_fill_z "all"
        if "`s'" == "read_own" _cert_rz_put "`w'/sandbox/wrk/s1/a.csv" "a,1 b,2"
        if "`s'" == "read_z_away" global dw_z_available "0"
        _cert_rz_read "`w'" wrk/s1/a.csv "`=cond("`s'" == "read_told_all", "fillz(all)", cond("`s'" == "read_z_away", "verify_z(off)", ""))'"
        local body `"`body'"`s'": `r(out)'"'
        if "`s'" == "read_all" {
            mata: _cert_rz_kept("`z'`x'")
            global dw_fill_z ""
            _cert_rz_read "`w'" wrk/s1/a.csv
            local body `"`body', "read_all_record": [`kept'], "read_again": `r(out)'"'
        }
        if "`s'" == "read_missing" {
            _cert_rz_put "`w'/teams/raw/s1/b.csv" "a,1 b,2"
            _cert_rz_read "`w'" raw/s1/b.csv
            local body `"`body', "read_two": `r(out)'"'
            _cert_rz_save "`w'" 0 "fillz(none)"
            mata: st_local("rep", _cert_role_report("`w'/records/s1/report_reviewer.md", st_global("CERT_ME"), 1))
            local body `"`body', "read_then_saved": `r(out)', "read_then_saved_report": [`rep']"'
            _cert_rz_read "`w'" raw/s1/b.csv "fillz(all)"
            local body `"`body', "read_after": `r(out)'"'
            _cert_rz_save "`w'" 0
            mata: st_local("rep", _cert_role_report("`w'/records/s1/report_reviewer.md", st_global("CERT_ME"), 1))
            local body `"`body', "read_after_saved": `r(out)', "read_after_saved_report": [`rep']"'
        }
        if "`s'" != "read_z_away" local body `"`body', "'
    }
    _cert_unset dw_mode teamsWrkData teamsWrkDataCanonical teamsRawData teamsRawDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_records_dir dw_fill_z dw_url_allowlist CERT_ME
    _cert_json, id(`id') body(`"{`body'}"')
end

* A reviewer replaces one old copy on Z: with the deposit's file (#680).
mata:
/* A record from the table's words: its kind, "@9" when it describes a file
   with that value, and its time. */
void _cert_rpz_record(string scalar f, string scalar words, string scalar sha)
{
    string scalar kind, at, q, own, last, mark, body
    q = char(34)
    kind = tokens(words)[1]
    at = tokens(words)[2]
    if (strpos(kind, "@")) kind = substr(kind, 1, strpos(kind, "@") - 1)
    own = "  'user': 'ana',|" + (kind == "nodate" ? "" : "  'written_at': '" + (kind == "fetch" ? "2026-12-31T23:00:00Z" : at) + "',|")
    last = "  'sha256': '" + sha + "'"
    mark = "  'z_copy': {|    'copied_by': 'ben',|    'copied_at': '" + (kind == "filled" ? "2026-12-31T00:00:00Z" : at) + "',|    'sha256': '" + sha + "'|  }"
    body = own + last
    if (kind == "mark") body = mark
    if (kind == "filled") body = own + last + ",|" + mark
    if (kind == "read") body = own + "  'record_origin': 'read',|" + last
    if (kind == "fetch") body = own + "  'metadata': {'fetched_at': '" + at + "'},|" + last
    if (kind == "original") body = own + "  'places': {'repo': 'manifest only', 'teams': 'copy', 'z': 'original'},|" + last
    _cert_put(f, subinstr(subinstr("{|" + body + "|}|", "'", q), "|", char(10)))
}
/* The time in the name of a copy that had no dated record is the file's own. */
string scalar _cert_rpz_stamp(string scalar s) return(ustrregexra(s, "__(?!20261201T100000Z)[0-9]{8}T[0-9]{6}Z__", "__<time>__"))
string scalar _cert_rpz_value(string scalar f) return(fileexists(f) ? substr(cat(f)[2], 3, .) : "none")
end
* _cert_rpz_project <folder> <name> <teams> <teams_record> <z> <z_record>: a
* value makes a small table, a path is a file to copy, and "" is no file.
program define _cert_rpz_project
    args w name tb tr zb zr
    mata: _cert_rmtree("`w'")
    foreach p in teams/raw teams/wrk/s1 z/wrk/s1 sandbox/wrk/s1 sandbox/raw {
        _cert_mkdirs "`w'/`p'"
    }
    foreach s in t z {
        local f "`w'/`=cond("`s'" == "t", "teams", "z")'/wrk/s1/`name'"
        if strpos("``s'b'", "/") quietly copy "``s'b'" "`f'"
        else if "``s'b'" != "" mata: _cert_put("`f'", "id,v" + char(10) + "1,``s'b'" + char(10))
        if "``s'r'" == "" continue
        local of "`f'"
        if ustrregexm("``s'r'", "@([0-9])") {
            local of "`w'/of.csv"
            mata: _cert_put("`of'", "id,v" + char(10) + "1," + ustrregexs(1) + char(10))
        }
        quietly _dw_sha256 using "`of'"
        mata: _cert_rpz_record("`f'.provenance.json", "``s'r'", "`r(sha256)'")
    }
    global dw_mode "reviewer"
    global teamsWrkData "`w'/sandbox/wrk"
    global teamsWrkDataCanonical "`w'/teams/wrk"
    global teamsRawData "`w'/sandbox/raw"
    global teamsRawDataCanonical "`w'/teams/raw"
    global teamsFolderCanonical "`w'/teams"
    global dwZDrive "`w'/z"
    global dw_z_available "1"
end
program define _cert_rpz_ask, rclass
    args w path opts
    foreach k in a b {
        if "`k'" == "b" {
            quietly dw_warnings, clear
            if "`opts'" == "" capture noisily dw_replace_z "`path'"
            else capture noisily dw_replace_z "`path'", `opts'
            local out "stopped"
            if !_rc local out `"`r(file)'|`r(status)'|`r(reason)'|`r(deposit_at)'|`r(z_at)'|`r(kept_as)'"'
        }
        _dw_files list "`w'/teams"
        local is_`k' `"`r(files)'"'
        foreach f in a.csv b.xlsx a.csv.provenance.json b.xlsx.provenance.json {
            capture quietly _dw_sha256 using "`w'/teams/wrk/s1/`f'"
            if !_rc local is_`k' `"`is_`k'' `r(sha256)'"'
        }
    }
    assert `"`is_a'"' == `"`is_b'"'
    _cert_rz_said "`w'" 1
    if "`r(codes)'" != "refused" local out `"`out' `r(codes)'"'
    mata: st_local("out", _cert_rz_q(_cert_rpz_stamp(st_local("out"))) + ", " + _cert_rz_q(_cert_rpz_stamp(st_global("r(z)"))))
    return local out `"`out'"'
end
program define case_replace_z
    local id replace_z
    _cert_fresh `id'
    local w "`r(d)'/p"
    local z "`w'/z/wrk/s1/a.csv"
    local x ".provenance.json"
    _dw_current_user me, session
    global CERT_ME `"`me'"'
    local body ""
    preserve
    quietly import delimited using "$CERT_FIX/replace_z_steps.csv", clear varnames(1) stringcols(_all)
    local N = _N
    forvalues i = 1/`N' {
        foreach v in step teams teams_record z z_record path option session {
            local x_`v'`i' = `v'[`i']
        }
    }
    restore
    forvalues i = 1/`N' {
        local s "`x_step`i''"
        _cert_rpz_project "`w'" a.csv "`x_teams`i''" "`x_teams_record`i''" "`x_z`i''" "`x_z_record`i''"
        if inlist("`x_session`i''", "producer", "publisher") global dw_mode "`x_session`i''"
        if "`x_session`i''" == "none" global dw_mode ""
        if "`x_session`i''" == "z_away" global dw_z_available "0"
        if "`x_session`i''" == "no_z" _cert_unset dwZDrive dw_z_available
        local path "`w'/teams/wrk/s1/a.csv"
        if "`x_path`i''" == "sandbox" local path "`w'/sandbox/wrk/s1/a.csv"
        if "`x_path`i''" == "z" local path "`z'"
        if "`x_path`i''" == "folder" local path "`w'/teams/wrk/s1"
        if "`x_path`i''" == "outside" local path "`w'/a.csv"
        _cert_rpz_ask "`w'" "`path'" "`=subinstr("`x_option`i''", "dry_run", "dryrun", 1)'"
        local out `"`r(out)'"'
        mata: st_local("v", _cert_rpz_value("`z'"))
        local body `"`body'"`s'": [`out', "`v'"], "'
        if "`s'" != "older" continue
        mata: _cert_rz_kept("`z'`x'", 1)
        local kept = substr(`"`kept'"', 1, strlen(`"`kept'"') - 4)
        local old "`w'/z/wrk/s1/_superseded/a__20261201T100000Z__147e0064.csv"
        mata: st_local("v", _cert_rpz_value("`old'"))
        quietly _dw_json using "`old'`x'", keys(written_at)
        local body `"`body'"older_record": [`kept'], "older_kept": ["`v'", "`r(v1)'"], "'
        _cert_rpz_ask "`w'" "`path'"
        local body `"`body'"again": [`r(out)'], "'
        clear
        quietly set obs 1
        generate byte id = 1
        generate byte v = 2
        quietly dw_warnings, clear
        quietly dw_save, filename(a.csv) path("`w'/sandbox/wrk/s1") idvars(id)
        _cert_rz_said "`w'" 0
        local body `"`body'"reviewed_after": "`=strtrim("codes: " + subinword("`r(codes)'", "ok", "", 1))'", "'
    }
    local fix = subinstr("$CERT_FIX", "\", "/", .)
    if !regexm("`fix'", "^(/|[A-Za-z]:)") local fix = subinstr(c(pwd), "\", "/", .) + "/`fix'"
    _cert_rpz_project "`w'" b.xlsx "`fix'/workbook/repackaged.xlsx" "" "`fix'/workbook/as_saved.xlsx" ""
    _cert_rpz_ask "`w'" "`w'/teams/wrk/s1/b.xlsx"
    local body `"`body'"packed_again": [`r(out)'], "'
    _cert_rpz_project "`w'" b.xlsx "`fix'/workbook/one_cell.xlsx" "own 2026-12-30T10:00:00Z" "`fix'/workbook/as_saved.xlsx" "own 2026-12-01T10:00:00Z"
    _cert_rpz_ask "`w'" "`w'/teams/wrk/s1/b.xlsx"
    local body `"`body'"one_cell": [`r(out)']"'
    _cert_unset dw_mode teamsWrkData teamsWrkDataCanonical teamsRawData teamsRawDataCanonical teamsFolderCanonical dwZDrive dw_z_available CERT_ME
    _cert_json, id(`id') body(`"{`body'}"')
end

program define case_shared_places
    local id shared_places
    _cert_fresh `id'
    local w "`r(d)'"
    local dw "DW (1)+2"
    foreach s in "`dw'/01/deep" "`dw'/in" "`dw'/01-old" "`dw'-old" z/01/deep z/in z/-old box box-old local {
        _cert_mkdirs "`w'/`s'"
    }
    local nl = char(10)
    foreach f in "`dw'/01/deep/a b" "z/01/deep/a b" "`dw'/top" z/top "`dw'-old/x" z/-old/x "`dw'/in/a" z/in/a {
        mata: _cert_put("`w'/`f'.csv", "id,v`nl'AFG,1`nl'")
    }
    mata: _cert_put("`w'/z/01/only_z.csv", "id,v`nl'AFG,3`nl'")
    mata: _cert_put("`w'/box-old/x.csv", "id,v`nl'AFG,5`nl'")
    mata: _cert_put("`w'/`dw'/01-old/x.csv", "id,v`nl'AFG,9`nl'")
    capture erase "`w'/local/a.csv"
    capture erase "`w'/local/a.csv.provenance.json"
    local rec "`w'/`dw'/in/a.csv.provenance.json"
    local zrec "`w'/z/in/a.csv.provenance.json"
    mata: _cert_put(st_local("rec"), subinstr("{'user': 'p', 'rows': 1, 'metadata': {'n': [1, 2]}}", "'", char(34)) + char(10))
    mata: _cert_put(st_local("zrec"), subinstr("{'user': 'p', 'rows': 1, 'metadata': {'n': [1, 2]}, 'z_copy': {'copied_by': 'r', 'n': [1]}}", "'", char(34)) + char(10))
    global teamsWrkData "`w'/box"
    global teamsWrkDataCanonical "`w'/`dw'/01"
    global teamsFolderCanonical "`w'/`dw'"
    global dwZDrive "`w'/z"
    global dw_z_available "1"
    dw_verify_z "`w'/`dw'/01/deep/a b.csv"
    local deep "`r(status)'"
    local zp = substr(`"`r(z_path)'"', -18, 18) == "/z/01/deep/a b.csv"
    dw_verify_z "`w'/`dw'/top.csv"
    local top "`r(status)'"
    dw_verify_z "`w'/`dw'-old/x.csv"
    local beside "`r(status)'"
    dw_verify_z "`rec'"
    local mark "`r(status)'"
    dw_verify_z "`rec'", compare(sha256)
    local marksha "`r(status)'"
    global dw_mode "producer"
    dw_use, filename("a b.csv") path("`w'/box/deep")
    local v1 = v[1]
    global dw_mode "reviewer"
    dw_use, filename("a b.csv") path("`w'/box/deep")
    local v2 = v[1]
    dw_use, filename("only_z.csv") path("`w'/box")
    local v3 = v[1]
    dw_use, filename("x.csv") path("`w'/box-old")
    local v4 = v[1]
    global dw_mode ""
    dw_fetch_inputs, localroot("`w'/local") reldir("in") frame(_certsp)
    local inputs ""
    frame _certsp {
        sort file
        forvalues i = 1/`=_N' {
            local inputs `"`inputs'`=cond(`i' > 1, ", ", "")'"`=file[`i']' `=teams[`i']' `=z[`i']'""'
        }
    }
    frame drop _certsp
    mata: _cert_put(st_local("zrec"), subinstr("{'user': 'q', 'rows': 1, 'metadata': {'n': [1, 2]}, 'z_copy': {}}", "'", char(34)) + char(10))
    _cert_try, id(`id'_other) cmd(dw_fetch_inputs, localroot("`w'/local") reldir("in"))
    local other = r(rc) != 0
    _cert_unset teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_mode
    _cert_flags z_path `zp' other_record_refused `other'
    _cert_json, id(`id') body(`"{"deep": "`deep'", "top": "`top'", "beside_the_root": "`beside'", "marked_record": "`mark'", "marked_record_sha": "`marksha'", "producer_reads": `v1', "reviewer_reads": `v2', "reviewer_reads_z": `v3', "reviewer_reads_beside": `v4', "inputs": [`inputs'], `r(s)'}"')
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

program define case_time_window_by
    _cert_fixture time_window_by_input.csv
    dw_apply_time_window, startyear(2015) endyear(2023) by(INDICATOR SEX)
    _cert_export time_window_by
end

program define case_time_window_warnings
    local rows ""
    local warns ""
    foreach b in no_by by_indicator by_indicator_sex {
        _cert_fixture time_window_by_input.csv
        local o ""
        if "`b'" == "by_indicator"     local o "by(INDICATOR)"
        if "`b'" == "by_indicator_sex" local o "by(INDICATOR SEX)"
        dw_apply_time_window, startyear(2015) endyear(2023) `o'
        local w ""
        foreach s in `r(warnings)' {
            local w = cond(`"`w'"' == "", `""`s'""', `"`w', "`s'""')
        }
        local rows = cond(`"`rows'"' == "", `""`b'": `r(N)'"', `"`rows', "`b'": `r(N)'"')
        local warns = cond(`"`warns'"' == "", `""`b'": [`w']"', `"`warns', "`b'": [`w']"')
    }
    _cert_json, id(time_window_warnings) body(`"{"rows": {`rows'}, "warnings": {`warns'}}"')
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

* The commit of Stata's own default release: the known_ref line of the ado
* file under test ("" if there is none).
mata:
string scalar _cert_pin(string scalar f)
{
    string colvector L
    real scalar i
    L = cat(f)
    for (i = 1; i <= rows(L); i++) {
        if (ustrregexm(L[i], `"^\s*local known_ref "([0-9a-f]{40})""')) return(ustrregexs(1))
    }
    return("")
}
end

* Live: the toolkit's default release, fetched from GitHub. Stata does not
* fetch, by design, so the driver fetches the commit of Stata's own pin with
* the GitHub CLI into an empty frozen-file store, as a producer would deposit
* it; Stata then reads it in reviewer mode, which checks the SHA-256 the
* toolkit records. Needs the network and read access to the private release
* repository.
program define case_region_map_live
    _cert_fresh region_map_live
    local d "`r(d)'"
    mata: st_local("ref", _cert_pin(st_global("CERT_ADO") + "/dw_groupings.ado"))
    if "`ref'" == "" {
        di as error "region_map_live: no known_ref line in $CERT_ADO/dw_groupings.ado"
        exit 198
    }
    local dir "`d'/_frozen/raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/`ref'"
    _cert_mkdirs "`dir'"
    local f "`dir'/country_region.csv"
    capture erase "`f'"
    capture erase "`f'.provenance.json"
    local fw = subinstr("`f'", "/", "\", .)
    shell gh api -H "Accept: application/vnd.github.raw" "repos/unicef-drp/Country-and-Region-Metadata-API-DB/contents/country_region.csv?ref=`ref'" > "`fw'"
    capture checksum "`f'"
    if _rc | r(filelen) == 0 {
        di as error "region_map_live: the GitHub CLI fetched no file for commit `ref' (no network, gh not signed in, or no read access to unicef-drp/Country-and-Region-Metadata-API-DB)"
        exit 601
    }
    global dw_grouping_ref ""
    global dw_mode "reviewer"
    global dw_frozen_root "`d'/_frozen"
    global dw_verbose "0"
    capture noisily dw_groupings
    local rc = _rc
    local got "`r(ref)'"
    _cert_unset dw_grouping_ref dw_mode dw_frozen_root dw_verbose
    if `rc' exit `rc'
    if "`got'" != "`ref'" {
        di as error "region_map_live: dw_groupings read commit `got', not the pinned `ref'"
        exit 9
    }
    keep GROUPING GROUP GROUP_NAME REF_AREA REF_AREA_NAME derived
    order GROUPING GROUP GROUP_NAME REF_AREA REF_AREA_NAME derived
    _cert_export region_map_live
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

* The message of the session's POP_OPTIONS note, in r(s); the data stay.
program define _cert_pop_note, rclass
    quietly dw_warnings, clear
    local s ""
    forvalues i = 1/`=r(n_notes)' {
        if "`r(note`i'_code)'" == "POP_OPTIONS" local s `"`s'`r(note`i'_message)'"'
    }
    return local s `"`s'"'
end

program define case_regions_append
    local ls = c(linesize)
    set linesize 255
    _cert_fresh regions_append
    local d "`r(d)'"
    _cert_mkdirs "`d'/_apis/csv"
    copy "$CERT_FIX/un_population_total.csv" "`d'/_apis/csv/un_population_total.csv", replace
    local c = 40 * "c"
    local b = 40 * "b"
    _cert_release, dir(`d') ref(`c') lines(`"is_latest,unicef_root_code,unicef_aggregate_code,country_iso3,native_aggregate_name,native_country_name,unicef_country_name"' `"True,G,R1,AAA,,,"' ///
        `"True,G,R1,BBB,,,"' `"True,G,R2,CCC,,,"' `"True,G,,EEE,,,"')
    _cert_release, dir(`d') ref(`b') lines(`"iso,area"' `"AAA,R1"')
    global dw_grouping_ref "`c'"
    global dw_mode "reviewer"
    global dw_apis_allowed "FALSE"
    global teamsRawDataCanonical "`d'"
    global teamsRawData "`d'"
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
        if strpos(`"`macval(line)'"', "[cso_toolkit.dw_aggregate_groupings] GROUP_COUNTRY_OUTSIDE:") local warn_env 1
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
    * 2025 is a projection, which the call has to ask for; a series over both
    * asks for both.
    use `x', clear
    quietly replace TIME_PERIOD = 2025
    _cert_refused, id(regions_append_projection) cmd(dw_aggregate_groupings, value(value))
    local noproj `"`r(s)'"'
    quietly dw_warnings, clear
    quietly dw_aggregate_groupings, value(value) poptype(projection)
    _cert_pop_note
    local note_2025 `"`r(s)'"'
    _cert_regional
    local late `"`r(s)'"'
    use `x', clear
    quietly expand 2, gen(copy)
    quietly replace TIME_PERIOD = cond(copy, 2025, 2023)
    drop copy
    quietly dw_warnings, clear
    quietly dw_aggregate_groupings, value(value) by(INDICATOR) poptype(estimate projection)
    _cert_pop_note
    local note_series `"`r(s)'"'
    _cert_regional
    local series `"`r(s)'"'
    * 2021: AAA has 110 and BBB 55. The default weight is the frozen UN
    * population, as in R and Python.
    use `x', clear
    quietly replace TIME_PERIOD = 2021
    _cert_refused, id(regions_append_estimate) cmd(dw_aggregate_groupings, value(value) poptype(projection))
    local noesti `"`r(s)'"'
    quietly dw_warnings, clear
    quietly dw_aggregate_groupings, value(value)
    _cert_pop_note
    local note_2021 `"`r(s)'"'
    _cert_regional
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
    _cert_unset dw_grouping_ref dw_mode dw_apis_allowed teamsRawDataCanonical teamsRawData dw_frozen_root dw_verbose
    _cert_bool `kept'
    local kept `r(s)'
    _cert_bool `incl'
    local incl `r(s)'
    _cert_bool `warn_env'
    local warn_env `r(s)'
    _cert_bool `warn_ddd'
    local warn_ddd `r(s)'
    set linesize `ls'
    _cert_json, id(regions_append) body(`"{"weight_column": `byw', "population_2025": `late', "population_series": `series', "projection_not_asked_for": `noproj', "estimate_not_asked_for": `noesti', "notes": {"2021": "`note_2021'", "2025": "`note_2025'", "series": "`note_series'"}, "population": `pop', "rows": `rows', "country_rows_kept": `kept', "columns_include_input": `incl', "unmapped_warning_envelope": `warn_env', "unmapped_warning_names_ddd": `warn_ddd', "missing_column": `misscol', "reserved_value_name": `reserved', "missing_weight_column": `missw', "release_without_columns": `norel', "one_grouping": `one'}"')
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
    local mt_ok = ustrregexm("`sc_mt'", "^[0-9]{4}-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$")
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
    * A sidecar from before v0.21.0, with the altered source's own time.
    quietly _dw_json using "`scp'", keys(mtime)
    local was "`r(v1)'"
    _dw_files mtime "`d'/z/nt/regions.csv"
    local now = subinstr("`r(mtime)'", "Z", "+0000", 1)
    mata: _cert_put("`scp'", subinstr(_cert_bytes("`scp'"), "`was'", "`now'"))
    _cert_try, id(`id'_old) cmd(dw_stage "`sbp'") find(UPSTREAM CHANGED)
    local oldok = r(rc) == 0 & !r(found)
    * Teams and Z: disagree: stop.
    mata: _cert_put("`d'/teams/nt/other.csv", "id`nl'A`nl'"); _cert_put("`d'/z/nt/other.csv", "id`nl'B`nl'")
    _cert_try, id(`id'_mirror) cmd(dw_stage "`d'/sandbox/nt/other.csv") find(CANONICAL INTEGRITY)
    local mirr = r(rc) != 0 & r(found)
    _cert_unset dw_mode teamsRawData teamsWrkData teamsFolder teamsRawDataCanonical teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available
    _cert_flags returns_sandbox `ret'
    local f1 `"`r(s)'"'
    _cert_flags sidecar_sha_matches `sha_ok' mtime_format_ok `mt_ok' second_call_copied `copied2' drift_stops `drift' overwrite_restores `restored' old_mtime_accepted `oldok' upstream_warns `upw' upstream_recopied `recop' mirrors_disagree_stops `mirr' envelope `env'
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
    local at_ok = ustrregexm("`r(v4)'", "^[0-9]{4}-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$")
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
    _cert_unset dw_mode teamsRawData teamsRawDataCanonical dw_apis_allowed
    _cert_try, id(`id'_unset) cmd(dw_api_fetch wb, fetchkey(pop))
    local un_r = r(rc) != 0
    local un_e = r(rc) != 0 & r(envelope)
    * An empty sandbox: the copy is found in the deposit.
    global teamsRawData "`d'/sandbox"
    global teamsRawDataCanonical "`d'"
    dw_api_fetch wb, fetchkey(pop)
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
    global dw_mode "reviewer"
    global dw_apis_allowed "FALSE"
    _cert_try, id(`id'_missing) cmd(dw_api_fetch wb, fetchkey(absent))
    local mi_r = r(rc) != 0
    local mi_e = r(rc) != 0 & r(envelope)
    _cert_try, id(`id'_ext) cmd(dw_api_fetch wb, fetchkey(pop) ext(parquet))
    local we_r = r(rc) != 0
    clear
    dw_api_fetch wb, fetchkey(pop)
    local rv = _N == 2
    _cert_unset dw_mode teamsRawData teamsRawDataCanonical dw_apis_allowed
    _cert_flags reviewer_reads `rv' missing_refused `mi_r' missing_envelope `mi_e' wrong_ext_refused `we_r' ///
        unset_root_refused `un_r' unset_root_envelope `un_e'
    _cert_json, id(`id') body(`"{"rows": `rows', "columns": [`cols'], "value": [`vals'], `r(s)'}"')
end

* A frozen copy against its record and the call (#307, #607): see the case's
* notes. <meta> is JSON with ' for a double quote.
program define _cert_frozen_put
    args api key meta text
    local f "$teamsRawData/_apis/`api'/`key'.csv"
    local body "id,v|004,1|005,2.5|"
    _cert_mkdirs "$teamsRawData/_apis/`api'"
    mata: _cert_put(st_local("f"), subinstr(st_local("body"), "|", char(10)))
    quietly _dw_sha256 using "`f'"
    local sha "`r(sha256)'"
    if "`text'" == "crlf" mata: _cert_put(st_local("f"), subinstr(st_local("body"), "|", char(13) + char(10)))
    if "`text'" == "edited" mata: _cert_put(st_local("f"), subinstr(subinstr(st_local("body"), "2.5", "9.5"), "|", char(10)))
    mata: _cert_put(st_local("f") + ".provenance.json", subinstr("{'sha256': '`sha'', 'metadata': {" + st_local("meta") + "}}", "'", char(34)))
end
program define _cert_frozen_step
    gettoken name 0 : 0
    quietly dw_warnings, clear
    capture noisily dw_api_fetch `0'
    local rc = _rc
    local got = cond(`rc', "refused", "silent")
    if 0$DW_WARN_N > 0 local got "${DW_WARN${DW_WARN_N}_code}"
    global CERT_FROZEN `"$CERT_FROZEN"`name'": "`got'", "'
end
program define case_fetch_frozen
    local id fetch_frozen
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'"
    global CERT_FROZEN ""
    local src "`d'/src.csv"
    mata: _cert_put("`src'", subinstr("id,v|004,1.0|005,2.5|", "|", char(10)))
    local a "https://x.org/a.csv"
    local b "https://x.org/b.csv"
    global teamsRawData "`d'"
    global teamsRawDataCanonical "`d'"
    global dw_mode "producer"
    global dw_apis_allowed "true"
    _cert_frozen_step first csv, fetchkey(live) url("`src'")
    _cert_frozen_step again csv, fetchkey(live) url("`src'")
    _cert_frozen_put csv c "'request': {'url': '`a''}"
    _cert_frozen_step other_url csv, fetchkey(c) url("`b'")
    _cert_frozen_step ignored csv, fetchkey(c) url("`b'") ignoreargs(url)
    _cert_frozen_step nothing_asked csv, fetchkey(c)
    _cert_frozen_put csv s "'request': {'url': '`a'?api_key=<redacted>&y=1'}"
    _cert_frozen_step new_secret csv, fetchkey(s) url("`a'?api_key=other&y=1")
    _cert_frozen_put github_raw g "'request': {'owner_repo': 'o/r', 'path': 'a.csv', 'ref': 'v1'}"
    _cert_frozen_step default_ref github_raw, fetchkey(g) ownerrepo(o/r) path(a.csv)
    _cert_frozen_put csv o "'fetch_args': 'url=`a''"
    _cert_frozen_step old_text_same csv, fetchkey(o) url("`a'")
    _cert_frozen_step old_text_other csv, fetchkey(o) url("`b'")
    _cert_frozen_put csv o "'fetch_args': {'url': '`a''}"
    _cert_frozen_step old_object_same csv, fetchkey(o) url("`a'")
    _cert_frozen_put csv n "'api': 'csv'"
    _cert_frozen_step no_arguments csv, fetchkey(n) url("`a'")
    _cert_frozen_put csv e "'request': {'url': '`a''}" crlf
    _cert_frozen_step line_endings csv, fetchkey(e) url("`a'")
    _cert_frozen_put csv e "'request': {'url': '`a''}" edited
    _cert_frozen_step edited csv, fetchkey(e) url("`a'")
    global dw_apis_allowed ""
    _cert_frozen_step no_flag csv, fetchkey(absent) url("`a'")
    global dw_mode "producr"
    global dw_apis_allowed "true"
    _cert_frozen_step unknown_mode csv, fetchkey(absent) url("`a'")
    quietly _dw_json using "`d'/_apis/csv/live.csv.provenance.json", keys(metadata.request.url metadata.request_sha256) under(metadata)
    local same = `"`r(v1)'"' == `"`src'"'
    local sha "`r(v2)'"
    * _end is how dw_save closes the block.
    local keys `"`r(under)'"'
    local out _end
    local keys : list keys - out
    local kj ""
    foreach k of local keys {
        local kj `"`kj', "`k'""'
    }
    local kj = substr(`"`kj'"', 3, .)
    mata: _cert_put("`d'/request.txt", "url" + char(9) + st_local("src") + char(10))
    quietly _dw_sha256 using "`d'/request.txt"
    local hash = "`r(sha256)'" == "`sha'"
    quietly dw_warnings, clear
    _cert_unset dw_mode teamsRawData teamsRawDataCanonical dw_apis_allowed
    _cert_flags request_is_url `same' request_hash `hash'
    local flags `"`r(s)'"'
    _cert_json, id(`id') body(`"{$CERT_FROZEN"record_keys": [`kj'], `flags'}"')
    global CERT_FROZEN ""
end

* An overwrite keeps the copy it replaces (#601): see the case's notes.
mata:
/* A review file as dw_save writes it, for two of the three files. */
void _cert_pub_review(string scalar f, string scalar sha)
{
    string scalar q, nl
    q = char(34)
    nl = char(10)
    _cert_put(f, "files:" + nl +
        "  " + q + "a.csv" + q + ":" + nl + "    status: same rows" + nl + "    producer: " + q + "ana" + q + nl +
        "    reviewer: " + q + "carla" + q + nl + "    deposited: {sha256: " + q + sha + q + ", rows: 1}" + nl +
        "    reviewed: {sha256: null, rows: 1}" + nl +
        "  " + q + "sub/c.csv" + q + ":" + nl + "    status: same" + nl + "    producer: " + q + "ana" + q + nl +
        "    reviewer: " + q + "dan" + q + nl + "    deposited: {sha256: " + q + 64 * "0" + q + ", rows: 1}" + nl +
        "    reviewed: {sha256: null, rows: 1}" + nl)
}
/* The case's result: the steps, the kept record without who checked it, when
   and with what, and the report's lines. */
void _cert_pub_out(string scalar f, string scalar rec, string scalar steps)
{
    string colvector L, R
    string scalar out, q, t
    real scalar i
    q = char(34)
    out = "{" + q + "steps" + q + ": [" + steps + "], " + q + "record" + q + ": "
    R = cat(rec + "/publish/b.csv.json")
    for (i = 1; i <= rows(R); i++) {
        if (ustrregexm(R[i], "^  .(checked_by|checked_at|written_with).: ")) continue
        out = out + R[i] + char(10)
    }
    out = out + ", " + q + "report" + q + ": ["
    L = cat(rec + "/report_publisher.md")
    for (i = 1; i <= rows(L); i++) {
        t = L[i]
        if (strpos(t, "> - **Checked by:**") == 1) t = "> - **Checked by:** (who and when)"
        out = out + (i > 1 ? ", " : "") + q + subinstr(t, q, char(92) + q) + q
    }
    _cert_put(f, out + "]}" + char(10))
}
end

* A project to publish from: three files, their records, the same bytes in
* every language.
program define _cert_pub_project, rclass
    args w
    mata: _cert_rmtree("`w'")
    foreach p in teams/wrk/s1/sub z/wrk/s1/sub box/s1 {
        _cert_mkdirs "`w'/`p'"
    }
    local a "`w'/teams/wrk/s1"
    local z "`w'/z/wrk/s1"
    local nl = char(10)
    foreach f in a b {
        mata: _cert_put("`a'/`f'.csv", "id,v`nl'`f',`=cond("`f'" == "a", 1, 2)'`nl'")
        quietly _dw_sha256 using "`a'/`f'.csv"
        local sha_`f' "`r(sha256)'"
        mata: _cert_put("`z'/`f'.csv", "id,v`nl'a,1`nl'")
    }
    _cert_pub_record "`a'/a.csv" `sha_a' ana 2026-12-28T10:00:00Z R
    _cert_pub_record "`z'/a.csv" `sha_a' ana 2026-12-28T10:00:00Z R `", "z_copy": {"what": "copied"}"'
    _cert_pub_record "`a'/b.csv" `sha_b' ben 2026-12-28T13:30:00+0100 Python
    foreach p in a z {
        mata: _cert_put("``p''/sub/c.csv", "id,v`nl'c,3`nl'")
        _cert_pub_record "``p''/sub/c.csv" `=substr("0" * 64, 1, 64)' ana 2026-12-27T10:00:00Z R
        mata: _cert_put("``p''/sub/d.xlsx", "id,v`nl'd,4`nl'")
        _cert_pub_record "``p''/sub/d.xlsx" `=substr("0" * 64, 1, 64)' ana 2026-12-27T10:00:00Z R
    }
    global teamsWrkData "`w'/teams/wrk"
    global teamsWrkDataCanonical "`w'/teams/wrk"
    global teamsFolderCanonical "`w'/teams"
    global dwZDrive "`w'/z"
    global dw_z_available "1"
    global dw_records_dir "`w'/records"
    return local sha "`sha_a'"
end
program define _cert_pub_record
    args f sha user at lang mark
    local t `"{"user": "`user'", "written_at": "`at'", "sha256": "`sha'", "written_with": {"language": "`lang'", "version": "1.2", "toolkit": "0.22.0"}`mark'}"'
    mata: _cert_put(st_local("f") + ".provenance.json", st_local("t") + char(10))
end
* The codes of one call, sorted, each once; refused without a code.
program define _cert_pub_step, rclass
    args path mode opts
    global dw_mode "`mode'"
    quietly dw_warnings, clear
    capture noisily dw_publish "`path'", indicator(IND_X) vintage(2026-01) sector(s1) `opts'
    local rc = _rc
    quietly dw_warnings
    local codes "`r(warning_codes)' `r(note_codes)' `r(stop_codes)'"
    local codes : list uniq codes
    local codes : list sort codes
    if "`codes'" == "" local codes = cond(`rc', "refused", "ok")
    return local codes "`codes'"
end

* A publisher's session stops where the two places do not agree (#604).
program define case_publish_check
    local id publish_check
    _cert_fresh `id'
    local w "`r(d)'/p"
    local a "`w'/teams/wrk/s1/a.csv"
    local z "`w'/z/wrk/s1/a.csv"
    local nl = char(10)
    local body ""
    foreach s in ready by_z_path by_project_path file_not_on_z file_not_in_deposit record_not_on_z ///
        record_not_in_deposit files_differ records_differ two_problems record_of_another_file office_file_changed z_away no_z no_place no_file {
        _cert_pub_project "`w'"
        local f "`a'"
        if "`s'" == "by_z_path" local f "`z'"
        if "`s'" == "by_project_path" {
            global teamsWrkData "`w'/box"
            local f "`w'/box/s1/a.csv"
        }
        if "`s'" == "file_not_on_z" erase "`z'"
        if "`s'" == "file_not_in_deposit" erase "`a'"
        if "`s'" == "record_not_on_z" erase "`z'.provenance.json"
        if "`s'" == "record_not_in_deposit" erase "`a'.provenance.json"
        if "`s'" == "files_differ" mata: _cert_put("`z'", "id,v`nl'a,9`nl'")
        if "`s'" == "records_differ" {
            local t `"{"user": "x"}"'
            mata: _cert_put("`z'.provenance.json", st_local("t") + char(10))
        }
        if "`s'" == "two_problems" local f "`w'/teams/wrk/s1/b.csv"
        if "`s'" == "record_of_another_file" local f "`w'/teams/wrk/s1/sub/c.csv"
        if "`s'" == "office_file_changed" local f "`w'/teams/wrk/s1/sub/d.xlsx"
        if "`s'" == "z_away" global dw_z_available "0"
        if "`s'" == "no_z" _cert_unset dwZDrive dw_z_available
        if "`s'" == "no_place" {
            local f "`w'/alone.csv"
            mata: _cert_put("`f'", "a`nl'")
        }
        if "`s'" == "no_file" local f "`w'/none.csv"
        _cert_pub_step "`f'" publisher
        local one "`r(codes)'"
        _cert_pub_step "`f'" producer
        local body `"`body'"`s'": ["`one'", "`r(codes)'"], "'
    }
    _cert_pub_project "`w'"
    foreach s in reviewer no_mode unknown_mode {
        _cert_pub_step "`a'" "`=cond("`s'" == "reviewer", "reviewer", cond("`s'" == "no_mode", "", "reviewr"))'"
        local body `"`body'"`s'": "`r(codes)'", "'
    }
    mata: st_local("kept", direxists("`w'/records/s1") ? "true" : "false")
    local body `"`body'"kept_by_others": `kept', "'
    foreach s in producer publisher {
        _cert_pub_step "`a'" `s' live
        local body `"`body'"live_`s'": "`r(codes)'", "'
    }
    _dw_files list "`w'/records/s1"
    local files ""
    foreach f in `r(files)' {
        local files `"`files'`=cond(`"`files'"' == "", "", ", ")'"`f'""'
    }
    global dw_mode "publisher"
    quietly dw_warnings, clear
    clear
    quietly set obs 1
    generate str1 id = "a"
    capture noisily dw_save, filename(n.csv) path("`w'/teams/wrk/s1") idvars(id)
    quietly dw_warnings
    local save "`r(stop_codes)'"
    mata: st_local("saved", fileexists("`w'/teams/wrk/s1/n.csv") ? "true" : "false")
    quietly dw_warnings, clear
    _cert_unset dw_mode teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_records_dir
    _cert_json, id(`id') body(`"{`body'"kept_by_publisher": [`files'], "save": "`save'", "saved": `saved'}"')
end

* Where dw_use finds a file: one read a step, and its codes.
program define case_use_places
    local id use_places
    _cert_fresh `id'
    local w "`r(d)'/p"
    local nl = char(10)
    foreach p in box/wrk box/other teams/wrk teams/other z/wrk z/other {
        _cert_mkdirs "`w'/`p'"
    }
    foreach f in teams/wrk/t.csv z/wrk/z.csv teams/other/o.csv z/other/o.csv {
        mata: _cert_put("`w'/`f'", "id,v`nl'a,1`nl'")
    }
    global teamsFolder "`w'/box"
    global teamsFolderCanonical "`w'/teams"
    global teamsWrkData "`w'/box/wrk"
    global teamsWrkDataCanonical "`w'/teams/wrk"
    global teamsRawData ""
    global teamsRawDataCanonical ""
    global dwZDrive "`w'/z"
    local body ""
    foreach s in "z_away_in_deposit reviewer 0 box/wrk/t.csv" "z_away_only_on_z reviewer 0 box/wrk/z.csv" ///
        "z_here_not_on_z reviewer 1 box/wrk/t.csv" "deposit_path_only_on_z reviewer 1 teams/wrk/z.csv" ///
        "own_path_only_on_z reviewer 1 box/wrk/z.csv" "producer_own_folder producer 1 box/other/o.csv" ///
        "producer_no_fallback producer 1 box/other/o.csv nofallback_canonical" "reviewer_own_folder reviewer 1 box/other/o.csv" ///
        "publisher_only_on_z publisher 1 teams/wrk/z.csv" "z_path reviewer 1 z/wrk/z.csv" {
        tokenize "`s'"
        global dw_mode "`2'"
        global dw_z_available "`3'"
        quietly dw_warnings, clear
        capture noisily dw_use, filename("`w'/`4'") `5'
        local rc = _rc
        quietly dw_warnings
        local codes = strtrim("`r(warning_codes)' `r(note_codes)' `r(stop_codes)'")
        if "`codes'" == "" local codes = cond(`rc', "refused", "ok")
        local body `"`body'`=cond(`"`body'"' == "", "", ", ")'"`1'": "`codes'""'
    }
    _cert_unset dw_mode teamsFolder teamsFolderCanonical teamsWrkData teamsWrkDataCanonical teamsRawData teamsRawDataCanonical dwZDrive dw_z_available
    _cert_json, id(`id') body(`"{`body'}"')
end

* The publisher's report, and the record it is made from (#604).
program define case_publish_report
    local id publish_report
    _cert_fresh `id'
    local w "`r(d)'/p"
    _cert_pub_project "`w'"
    local sha "`r(sha)'"
    local rec "`w'/records/s1"
    _cert_mkdirs "`rec'"
    mata: _cert_pub_review("`rec'/review.yml", "`sha'")
    local steps ""
    foreach f in a.csv b.csv sub/c.csv sub/d.xlsx {
        _cert_pub_step "`w'/teams/wrk/s1/`f'" publisher
        local steps `"`steps'`=cond(`"`steps'"' == "", "", ", ")'"`r(codes)'""'
    }
    quietly dw_warnings, clear
    _cert_unset dw_mode teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_records_dir
    mata: _cert_pub_out("$CERT_OUT/`id'.json", "`rec'", st_local("steps"))
end

* A producer's save reaches the deposit and Z:, nobody else's does.
* One save of one row: r(codes), sorted, each once; refused without a code.
program define _cert_save_step, rclass
    args dir name value opts
    clear
    quietly set obs 1
    generate str1 id = "a"
    generate int v = `value'
    quietly dw_warnings, clear
    capture noisily dw_save, filename(`name'.csv) path("`dir'") idvars(id) `opts'
    local rc = _rc
    quietly dw_warnings
    local codes "`r(warning_codes)' `r(note_codes)' `r(stop_codes)'"
    local codes : list uniq codes
    local codes : list sort codes
    if `rc' & "`codes'" == "" local codes "refused"
    return local codes "`codes'"
end
* The values of a file in the three places, those that have it; r(n) files
* with records; r(same) whether they are the same.
program define _cert_save_look, rclass
    args w name
    local values ""
    local n 0
    local same 1
    foreach p in sandbox teams/wrk z/wrk {
        local f "`w'/`p'/ed/`name'.csv"
        foreach x in "" .provenance.json {
            local i = cond("`x'" == "", 1, 2)
            capture confirm file "`f'`x'"
            if _rc continue
            local ++n
            quietly _dw_sha256 using "`f'`x'"
            if "`sha`i''" == "" local sha`i' "`r(sha256)'"
            else if "`sha`i''" != "`r(sha256)'" local same 0
        }
        capture confirm file "`f'"
        if _rc continue
        quietly import delimited using "`f'", clear varnames(1)
        local values "`values' `=v[1]'"
    }
    return local values = strtrim("`values'")
    return scalar n = `n'
    return scalar same = `same' & `n' == 6
end
program define _cert_save_drop
    args f
    capture erase "`f'"
    capture erase "`f'.provenance.json"
end
mata:
/* The lines of a file of the folder for records, as JSON strings. */
string scalar _cert_prod_lines(string scalar file, string scalar me)
{
    string colvector L
    string scalar s, t, dq
    real scalar i
    dq = char(34)
    if (strpos(_cert_bytes(file), char(13))) _error(3498, "a carriage return in " + file)
    L = cat(file)
    s = ""
    for (i = 1; i <= rows(L); i++) {
        t = ustrregexra(subinstr(L[i], me, "<user>"), dq + "[0-9a-f]{64}" + dq, dq + "<sha>" + dq)
        t = ustrregexra(t, "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z", "<time>")
        t = ustrregexra(t, "Stata [0-9.]+, cso-toolkit [0-9.]+", "<with>")
        s = s + (i > 1 ? ", " : "") + dq + subinstr(subinstr(t, char(92), char(92) + char(92)), dq, char(92) + dq) + dq
    }
    return(s)
}
end
program define _cert_prod_save
    args dir name add keys opts
    clear
    quietly set obs 2
    generate str1 id = cond(_n == 1, "a", "b")
    generate int v = cond(_n == 1, 1 + `add', 2)
    quietly dw_save, filename(`name'.csv) path("$teamsWrkData/`dir'") idvars(`keys') overwrite force `opts'
end
program define case_produced_report
    local id produced_report
    _cert_fresh `id'
    local w "`r(d)'"
    mata: _cert_rmtree("`w'")
    foreach p in sandbox/s1/sub sandbox/s2 teams/wrk z/wrk z2 {
        _cert_mkdirs "`w'/`p'"
    }
    mata: _cert_put(st_local("w") + "/z2/wrk", "a file")
    global teamsWrkData "`w'/sandbox"
    global teamsWrkDataCanonical "`w'/teams/wrk"
    global teamsFolderCanonical "`w'/teams"
    global dwZDrive "`w'/z"
    global dw_z_available "1"
    global dw_mode "producer"
    global dw_records_dir "`w'/records"
    _cert_prod_save s1 gone 0 id
    _cert_prod_save s1 a 0 id
    local ha = "a" * 64
    local hb = "b" * 64
    _cert_prod_save s1 a 1 id `"vintage(2026) inputs("x.csv" `ha' "y z.csv" `hb')"'
    foreach p in sandbox teams/wrk z/wrk {
        erase "`w'/`p'/s1/gone.csv"
        erase "`w'/`p'/s1/gone.csv.provenance.json"
    }
    _cert_prod_save s1 c 0 id
    _cert_prod_save s1 c 0 id
    global dw_z_available "0"
    _cert_prod_save s1/sub b 0 "id v"
    global dwZDrive "`w'/z2"
    global dw_z_available "1"
    _cert_prod_save s1 d 0 id
    global dwZDrive "`w'/z"
    _cert_prod_save s1 e 0 id nosidecar
    global dwZDrive ""
    global dw_z_available ""
    _cert_prod_save s2 a 0 id
    _dw_current_user me, session
    local r "`w'/records"
    mata: _cert_put("$CERT_OUT/`id'.json", "{" + char(34) + "entries" + char(34) + ": [" + _cert_prod_lines("`r'/s1/produced.yml", st_local("me")) + "], " + char(34) + "report" + char(34) + ": [" + _cert_prod_lines("`r'/s1/report_producer.md", st_local("me")) + "], " + char(34) + "no_z" + char(34) + ": [" + _cert_prod_lines("`r'/s2/report_producer.md", st_local("me")) + "]}" + char(10))
    _cert_unset dw_mode teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_records_dir
end
program define case_save_places
    local id save_places
    _cert_fresh `id'
    local w "`r(d)'"
    mata: _cert_rmtree("`w'")
    foreach p in sandbox teams/wrk z/wrk {
        _cert_mkdirs "`w'/`p'/ed"
    }
    _cert_mkdirs "`w'/scratch"
    _cert_mkdirs "`w'/z2"
    global teamsWrkData "`w'/sandbox"
    global teamsWrkDataCanonical "`w'/teams/wrk"
    global teamsFolderCanonical "`w'/teams"
    global dwZDrive "`w'/z"
    global dw_z_available "1"
    global dw_mode "producer"
    local box "`w'/sandbox/ed"
    _cert_save_step "`box'" k 1
    _cert_save_look "`w'" k
    local n = r(n)
    local same1 = r(same)
    _cert_save_step "`box'" k 2
    local second "`r(codes)'"
    _cert_save_drop "`box'/k.csv"
    foreach x in "" .provenance.json {
        copy "`w'/z/wrk/ed/k.csv`x'" "`w'/held`x'", replace
    }
    _cert_save_drop "`w'/z/wrk/ed/k.csv"
    _cert_save_step "`box'" k 2
    local dep "`r(codes)'"
    _cert_save_drop "`w'/teams/wrk/ed/k.csv"
    foreach x in "" .provenance.json {
        copy "`w'/held`x'" "`w'/z/wrk/ed/k.csv`x'"
    }
    _cert_save_step "`box'" k 2
    local zonly "`r(codes)'"
    _cert_save_step "`box'" k 2 overwrite
    local noforce "`r(codes)'"
    _cert_save_look "`w'" k
    local left "`r(values)'"
    _cert_save_step "`box'" k 2 "overwrite force"
    local forced "`r(codes)'"
    _cert_save_look "`w'" k
    local fvalues "`r(values)'"
    local same2 = r(same)
    mata: _cert_put(st_local("w") + "/z2/wrk", "a file")
    global dwZDrive "`w'/z2"
    _cert_save_step "`box'" f 1
    local fails "`r(codes)'"
    global dwZDrive "`w'/z"
    local there 1
    foreach x in "" .provenance.json {
        capture confirm file "`w'/teams/wrk/ed/f.csv`x'"
        if _rc local there 0
    }
    _cert_save_step "`w'/scratch" s 1
    local scratch "`r(codes)'"
    local ls : dir "`w'/scratch" files "*"
    local wrote : word count `ls'
    _cert_save_step "`w'/teams/wrk/ed" dep 5
    _cert_save_look "`w'" dep
    local allow "`r(values)'"
    local more ""
    _cert_save_step "`w'/z/wrk/ed" sz 6
    local more `"`more', "straight_on_z": "`r(codes)'""'
    _cert_save_look "`w'" sz
    local more `"`more', "straight_on_z_wrote": "`r(values)'""'
    _cert_save_step "`w'/z/wrk/ed" sz 6 allow_canonical_write
    local more `"`more', "straight_on_z_allowed": "`r(codes)'""'
    _cert_save_look "`w'" sz
    local more `"`more', "straight_on_z_values": "`r(values)'""'
    global dw_z_available "0"
    _cert_save_step "`box'" away 1
    local more `"`more', "z_away": "`r(codes)'""'
    _cert_save_look "`w'" away
    local more `"`more', "z_away_values": "`r(values)'""'
    _cert_save_step "`w'/teams/wrk/ed" away2 1
    local more `"`more', "z_away_in_deposit": "`r(codes)'""'
    global dw_z_available ""
    _cert_save_step "`box'" unset 1
    local more `"`more', "z_not_set": "`r(codes)'""'
    global dw_z_available "1"
    global dwZDrive "`w'"
    _cert_save_step "`w'/teams/wrk/ed" dz 1
    local more `"`more', "deposit_on_z": "`r(codes)'""'
    global dwZDrive "`w'/z"
    global dw_mode "reviewer"
    _cert_save_step "`box'" k 3
    _cert_save_look "`w'" k
    local reviewer "`r(values)'"
    _cert_save_step "`w'/teams/wrk/ed" ra 7 allow_canonical_write
    local more `"`more', "reviewer_allow": "`r(codes)'""'
    foreach x in "" .provenance.json {
        copy "`w'/teams/wrk/ed/ra.csv`x'" "`w'/sandbox/ed/ra.csv`x'"
    }
    _cert_save_look "`w'" ra
    local more `"`more', "reviewer_allow_values": "`r(values)'""'
    local same3 = r(same)
    _cert_save_drop "`w'/sandbox/ed/ra.csv"
    _cert_save_drop "`w'/teams/wrk/ed/ra.csv"
    _cert_save_step "`w'/teams/wrk/ed" ra 8 allow_canonical_write
    local more `"`more', "reviewer_allow_z_only": "`r(codes)'""'
    global dw_mode ""
    _cert_save_step "`w'/teams/wrk/ed" na 9 allow_canonical_write
    _cert_save_look "`w'" na
    local more `"`more', "no_mode_allow": "`r(values)'""'
    _cert_save_step "`box'" n 4
    _cert_save_look "`w'" n
    local nomode "`r(values)'"
    quietly dw_warnings, clear
    _cert_unset dw_mode teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available
    _cert_flags first_same `same1' forced_same `same2' z_fails_deposited `there' reviewer_allow_same `same3'
    _cert_json, id(`id') body(`"{"first_files": `n', "second": "`second'", "deposit_only": "`dep'", "z_only": "`zonly'", "overwrite_no_force": "`noforce'", "left": "`left'", "forced": "`forced'", "forced_values": "`fvalues'", "z_fails": "`fails'", "scratch": "`scratch'", "scratch_wrote": `wrote', "reviewer": "`reviewer'", "no_mode": "`nomode'", "allow": "`allow'"`more', `r(s)'}"')
end

* A producer's fetch reaches the deposit and Z:, a reviewer's does not.
* One call; r(value) is what it read and r(codes) its codes, sorted, each once.
program define _cert_place_step, rclass
    args src key value overwrite
    mata: _cert_put(st_local("src"), "id,v" + char(10) + "a," + st_local("value") + char(10))
    quietly dw_warnings, clear
    capture noisily dw_api_fetch csv, fetchkey(`key') url("`src'") `overwrite'
    if _rc {
        return local codes "refused"
        exit
    }
    return local value = v[1]
    quietly dw_warnings
    local codes "`r(warning_codes)' `r(note_codes)'"
    local codes : list uniq codes
    local codes : list sort codes
    return local codes "`codes'"
end
* The files of a key in the three places: r(n), whether the copies and the
* records are the same, r(same), their values and what is kept of them.
program define _cert_place_look, rclass
    args w key
    local n 0
    local same 1
    local values ""
    local kept ""
    foreach p in sandbox teams/raw z/raw {
        local f "`w'/`p'/_apis/csv/`key'.csv"
        foreach x in "" .provenance.json {
            local i = cond("`x'" == "", 1, 2)
            capture confirm file "`f'`x'"
            if _rc {
                local same 0
                continue
            }
            local ++n
            quietly _dw_sha256 using "`f'`x'"
            if "`sha`i''" == "" local sha`i' "`r(sha256)'"
            else if "`sha`i''" != "`r(sha256)'" local same 0
        }
        capture confirm file "`f'"
        if !_rc {
            quietly import delimited using "`f'", clear varnames(1)
            local values "`values' `=v[1]'"
        }
        local k ""
        capture local k : dir "`w'/`p'/_apis/csv/_superseded" files "`key'__*", respectcase
        local kept "`kept' `: word count `k''"
    }
    return scalar n = `n'
    return scalar same = `same'
    return local values = strtrim("`values'")
    return local kept = strtrim("`kept'")
end
program define case_fetch_places
    local id fetch_places
    _cert_fresh `id'
    local w "`r(d)'"
    mata: _cert_rmtree("`w'")
    _cert_mkdirs "`w'/sandbox"
    _cert_mkdirs "`w'/teams/raw"
    _cert_mkdirs "`w'/z/raw"
    _cert_mkdirs "`w'/z2/raw"
    local src "`w'/src.csv"
    global teamsRawData "`w'/sandbox"
    global teamsRawDataCanonical "`w'/teams/raw"
    global teamsFolderCanonical "`w'/teams"
    global dwZDrive "`w'/z"
    global dw_z_available "1"
    global dw_mode "producer"
    global dw_apis_allowed "true"
    _cert_place_step "`src'" k 1
    local first "`r(codes)'"
    _cert_place_look "`w'" k
    local n = r(n)
    local same1 = r(same)
    _cert_place_step "`src'" k 9 overwrite
    local again "`r(codes)'"
    _cert_place_look "`w'" k
    local same2 = r(same)
    local values "`r(values)'"
    local kept "`r(kept)'"
    mata: _cert_put(st_local("w") + "/z/raw/_apis/csv/only.csv", "id,v" + char(10) + "a,5" + char(10))
    _cert_place_step "`src'" only 6
    local zonly "`r(codes)'"
    _cert_place_look "`w'" only
    local left "`r(values)' `=r(n) - 1'"
    _cert_place_step "`src'" only 6 overwrite
    local zover "`r(codes)'"
    _cert_place_look "`w'" only
    local zkept "`r(kept)'"
    mata: _cert_put(st_local("w") + "/z2/raw/_apis", "a file")
    global dwZDrive "`w'/z2"
    _cert_place_step "`src'" f 3
    local fails "`r(codes)'"
    global dwZDrive "`w'/z"
    local dep 1
    foreach x in "" .provenance.json {
        capture confirm file "`w'/teams/raw/_apis/csv/f.csv`x'"
        if _rc local dep 0
    }
    global dw_mode "reviewer"
    global dw_apis_allowed "false"
    _cert_place_step "`src'" k 9
    local reads `r(value)'
    _cert_place_step "`src'" new 1
    local new "`r(codes)'"
    _cert_place_step "`src'" k 1 overwrite
    local over "`r(codes)'"
    _cert_place_look "`w'" new
    local wrote = r(n)
    _cert_place_look "`w'" k
    if "`r(values)' `r(kept)'" != "`values' `kept'" local ++wrote
    quietly dw_warnings, clear
    _cert_unset dw_mode teamsRawData teamsRawDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_apis_allowed
    _cert_flags first_same `same1' again_same `same2' z_fails_deposited `dep'
    _cert_json, id(`id') body(`"{"first": "`first'", "first_files": `n', "again": "`again'", "again_values": "`values'", "kept": "`kept'", "z_only": "`zonly'", "z_only_left": "`left'", "z_only_overwrite": "`zover'", "z_only_kept": "`zkept'", "z_fails": "`fails'", "reviewer_reads": `reads', "reviewer_fetches": "`new'", "reviewer_overwrites": "`over'", "reviewer_wrote": `wrote', `r(s)'}"')
end

program define _cert_kept_step, rclass
    quietly dw_warnings, clear
    capture noisily dw_api_fetch csv, fetchkey(k) `0'
    if _rc {
        return local value `""refused""'
        return local code "refused"
        exit
    }
    return local value = v[1]
    return local code = cond(0$DW_WARN_N > 0, "${DW_WARN${DW_WARN_N}_code}", "silent")
end
program define case_fetch_kept
    local id fetch_kept
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'/_apis/csv"
    local src "`d'/src.csv"
    local f "`d'/_apis/csv/k.csv"
    local kept "`d'/_apis/csv/_superseded"
    local at "2026-12-01T05:31:00Z"
    local nl = char(10)
    mata: _cert_put("`src'", "id,v`nl'a,9`nl'")
    mata: _cert_put("`f'", "id,v`nl'a,1`nl'")
    quietly _dw_sha256 using "`f'"
    local sha "`r(sha256)'"
    mata: _cert_put("`f'.provenance.json", subinstr("{'sha256': '`sha'', 'user': 'ana', 'metadata': {'fetched_at': '`at'', 'request': {'url': '`src''}}}", "'", char(34)))
    global teamsRawData "`d'"
    global teamsRawDataCanonical "`d'"
    global dw_mode "producer"
    global dw_apis_allowed "true"
    _cert_kept_step url("`src'") overwrite
    local code "`r(code)'"
    local current `"`r(value)'"'
    local names : dir "`kept'" files "*", respectcase
    local names : list sort names
    local first : word 1 of `names'
    local nj ""
    foreach n of local names {
        local nj `"`nj', "`n'""'
    }
    local nj = substr(`"`nj'"', 3, .)
    quietly _dw_sha256 using "`kept'/`first'"
    local bytes = "`r(sha256)'" == "`sha'"
    quietly _dw_json using "`f'.provenance.json", keys(metadata.previous_fetch.sha256 metadata.previous_fetch.user metadata.previous_fetch.fetched_at metadata.previous_fetch.kept_as)
    local prev = "`r(v1)'" == "`sha'" & "`r(v2)'" == "ana" & "`r(v3)'" == "`at'" & "`r(v4)'" == "_superseded/`first'"
    local i 0
    foreach o in "fetchedat(`at')" "fetchedat(2026-12-01)" "fetchedat(2025-01-01)" "fetchedat(yesterday)" "fetchedat(`at') overwrite" {
        local ++i
        _cert_kept_step `o'
        local v`i' `"`r(value)'"'
    }
    sleep 1100
    _cert_kept_step url("`src'") overwrite
    local again "`r(code)'"
    local data : dir "`kept'" files "*.csv", respectcase
    local recs : dir "`kept'" files "*.json", respectcase
    quietly dw_api_inventory
    local listed = r(N)
    quietly dw_api_inventory, history
    local history = r(N)
    local cur ""
    forvalues i = 1/`history' {
        local cur = "`cur', " + cond(current[`i'], "true", "false")
    }
    local cur = substr("`cur'", 3, .)
    local h_at = fetched_at[1]
    local h_by = fetched_by[1]
    quietly dw_warnings, clear
    _cert_unset dw_mode teamsRawData teamsRawDataCanonical dw_apis_allowed
    _cert_flags same_bytes `bytes' previous_names_it `prev'
    local flags `"`r(s)'"'
    _cert_json, id(`id') body(`"{"code": "`code'", "kept": [`nj'], `flags', "current": `current', "earlier": `v1', "earlier_by_day": `v2', "wrong_time": `v3', "not_a_time": `v4', "with_overwrite": `v5', "same_answer_code": "`again'", "data_files": `: word count `data'', "records": `: word count `recs'', "listed": `listed', "history": `history', "history_current": [`cur'], "history_first_at": "`h_at'", "history_first_by": "`h_by'"}"')
end

* A source of the caller's own (#608): see the case's notes.
program define _cert_own
    global CERT_CALLS = $CERT_CALLS + 1
    clear
    quietly set obs 2
    gen iso = cond(_n == 1, "AAA", "BBB")
    gen double v = cond(_n == 1, 1, 2.5)
end
program define _cert_own_step
    gettoken name 0 : 0
    gettoken api 0 : 0
    gettoken key 0 : 0
    quietly dw_warnings, clear
    capture noisily dw_api_fetch `api', fetchkey(`key') `0'
    local rc = _rc
    local s = cond(0$DW_WARN_N > 0, "${DW_WARN${DW_WARN_N}_code}", "refused")
    if !`rc' & 0$DW_WARN_N == 0 {
        if _N == 2 & iso[1] == "AAA" & iso[2] == "BBB" & v[1] == 1 & v[2] == 2.5 local s "silent"
    }
    global CERT_OWN `"$CERT_OWN, "`name'": "`s'""'
end
program define case_fetch_own_source
    local id fetch_own_source
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'"
    global CERT_CALLS 0
    global CERT_OWN ""
    global teamsRawData "`d'"
    global teamsRawDataCanonical "`d'"
    global dw_mode "producer"
    global dw_apis_allowed "true"
    local s "_cert_own_step"
    local ask "request(year=2025 token=abc geo=A geo=B)"
    local f "`d'/_apis/my_source"
    `s' defaults my_source plain fetch(_cert_own)
    `s' defaults_again my_source plain fetch(_cert_own)
    quietly _dw_json using "`f'/plain.csv.provenance.json", keys(metadata.request) under(metadata.request)
    local empty = cond("`r(t1)'" == "object" & `"`r(under)'"' == "", "{}", "null")
    `s' first my_source k fetch(_cert_own) `ask'
    `s' again my_source k fetch(_cert_own) `ask'
    local calls1 $CERT_CALLS
    quietly _dw_json using "`f'/k.csv.provenance.json", keys(metadata.request.year metadata.request.geo[1] metadata.request.geo[2] metadata.fetch_args.token metadata.request_sha256) under(metadata.request)
    local req `""request": {"geo": ["`r(v2)'", "`r(v3)'"], "year": "`r(v1)'"}, "token": "`r(v4)'", "request_sha256": "`r(v5)'""'
    if `"`r(under)'"' != `""geo" "year""' local req `""request": "`r(under)'""'
    mata: st_local("bytes", subinstr(_cert_text("`f'/k.csv"), char(10), char(92) + "n"))
    `s' other_year my_source k fetch(_cert_own) request(year=2024 geo=A geo=B)
    `s' no_list my_source k fetch(_cert_own) request(year=2025)
    `s' no_list_ignored my_source k fetch(_cert_own) request(year=2025) ignoreargs(geo)
    `s' no_request my_source k fetch(_cert_own)
    `s' request_only my_source k `ask'
    `s' overwrite my_source k fetch(_cert_own) `ask' overwrite
    local calls2 $CERT_CALLS
    `s' builtin uis k fetch(_cert_own)
    `s' bad_name a.b k fetch(_cert_own)
    `s' other_argument my_source n fetch(_cert_own) url(x)
    `s' no_table my_source n fetch(clear)
    capture confirm file "`f'/n.csv"
    local none = _rc != 0
    global dw_mode "reviewer"
    global dw_apis_allowed "false"
    `s' reviewer my_source k fetch(_cert_own) `ask'
    `s' reviewer_no_copy my_source n fetch(_cert_own)
    quietly dw_warnings, clear
    _cert_unset dw_mode teamsRawData teamsRawDataCanonical dw_apis_allowed
    _cert_flags nothing_frozen `none'
    _cert_json, id(`id') body(`"{"defaults_request": `empty', "calls_1": `calls1', "calls_2": `calls2', "calls_3": $CERT_CALLS, `req', "bytes": "`bytes'", `r(s)'$CERT_OWN}"')
    _cert_unset CERT_CALLS CERT_OWN
end

* Four copies of the source csv: old (400 days), new (100), near (40), bare (no time).
program define _cert_aged, rclass
    args raw
    _cert_mkdirs "`raw'/_apis/csv"
    local nl = char(10)
    quietly _dw_utc
    quietly _dw_iso_ms "`r(now)'"
    local now = r(ms)
    local i 0
    foreach k in old new near bare {
        local ++i
        local days : word `i' of 400 100 40 .
        local f "`raw'/_apis/csv/`k'.csv"
        mata: _cert_put("`f'", "id,v`nl'a,`i'`nl'")
        quietly _dw_sha256 using "`f'"
        local sha "`r(sha256)'"
        local meta ""
        if "`k'" != "bare" {
            local at = string(`now' - `days' * 86400000 - 300000, "%tcCCYY-NN-DD!THH:MM:SS") + "Z"
            local meta `""fetched_at": "`at'""'
            return local at_`k' "`at'"
        }
        local t `"{"sha256": "`sha'", "user": "ana", "metadata": {`meta'}}"'
        mata: _cert_put(st_local("f") + ".provenance.json", st_local("t"))
        return local sha_`k' "`sha'"
    }
end

* How old a frozen fetch is (#603): see the case's notes.
program define _cert_age_step, rclass
    args key mode age spread opts
    global dw_mode "`mode'"
    global dw_apis_allowed = cond("`mode'" == "producer", "true", "false")
    global dw_fetch_max_age "`age'"
    global dw_fetch_max_spread "`spread'"
    quietly dw_warnings, clear
    capture noisily dw_api_fetch csv, fetchkey(`key') `opts'
    if _rc {
        return local s "refused"
        exit
    }
    local s ""
    forvalues i = 1/0$DW_WARN_N {
        local s "`s' ${DW_WARN`i'_code} ${DW_WARN`i'_level}"
    }
    return local s = cond("`s'" == "", "silent", strtrim("`s'"))
end
program define case_fetch_age
    local id fetch_age
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_aged "`d'"
    local at "`r(at_old)'"
    _cert_unset CSO_RUN_DIR
    global teamsRawData "`d'"
    global teamsRawDataCanonical "`d'"
    quietly dw_api_inventory
    local keys ""
    local ages ""
    forvalues i = 1/`=_N' {
        local keys `"`keys', "`=fetch_key[`i']'""'
        local ages "`ages', `=cond(missing(age_days[`i']), "null", string(age_days[`i']))'"
    }
    local body `""keys": [`=substr(`"`keys'"', 3, .)'], "ages": [`=substr("`ages'", 3, .)']"'
    foreach s in defaults limit limit_reviewer limit_new one_number other_source chosen no_time bad_age bad_spread {
        local key = cond("`s'" == "limit_new", "new", cond("`s'" == "no_time", "bare", "old"))
        local mode = cond("`s'" == "limit_reviewer", "reviewer", "producer")
        local age "csv 365"
        if inlist("`s'", "defaults", "bad_spread") local age ""
        if "`s'" == "one_number" local age "365"
        if "`s'" == "other_source" local age "uis 1"
        if "`s'" == "no_time" local age "1"
        if "`s'" == "bad_age" local age "csv x"
        _cert_age_step `key' `mode' "`age'" "`=cond("`s'" == "bad_spread", "x", "")'" "`=cond("`s'" == "chosen", "fetchedat(`at')", "")'"
        local body `"`body', "`s'": "`r(s)'""'
    }
    foreach r in run run_spread run_reviewer {
        _cert_mkdirs "`d'/`r'"
        global CSO_RUN_DIR "`d'/`r'"
        local got ""
        foreach k in `=cond("`r'" == "run", "new near old old", "new old")' {
            _cert_age_step `k' `=cond("`r'" == "run_reviewer", "reviewer", "producer")' "" "`=cond("`r'" == "run_spread", "400", "")'"
            local got `"`got', "`r(s)'""'
        }
        local body `"`body', "`r'": [`=substr(`"`got'"', 3, .)']"'
    }
    mata: st_local("n", strofreal(rows(cat("`d'/run/fetches.jsonl"))))
    mata: st_local("fields", _cert_keys(cat("`d'/run/fetches.jsonl")[1]))
    local got ""
    forvalues i = 1/`n' {
        tempfile one
        mata: _cert_put(st_local("one"), cat("`d'/run/fetches.jsonl")[`i'])
        quietly _dw_json using "`one'", keys(api fetch_key age_days fetched_by)
        local got `"`got', "`r(v1)'/`r(v2)' `r(v3)' `r(v4)'""'
    }
    quietly dw_warnings, clear
    _cert_unset dw_mode teamsRawData teamsRawDataCanonical dw_apis_allowed CSO_RUN_DIR dw_fetch_max_age dw_fetch_max_spread
    _cert_json, id(`id') body(`"{`body', "run_listed": [`=substr(`"`got'"', 3, .)'], "run_fields": [`fields']}"')
end

* The files a run reads and fetches: see the case's notes.
program define _cert_rf_put
    args f body rec
    local dir = substr("`f'", 1, strrpos("`f'", "/") - 1)
    _cert_mkdirs "`dir'"
    local nl = char(10)
    mata: _cert_put("`f'", "`=subinstr("`body'", ";", char(10), .)'`nl'")
    if `"`rec'"' == "" exit
    quietly _dw_sha256 using "`f'"
    local rec = subinstr(`"`rec'"', "<sha>", "`r(sha256)'", 1)
    mata: _cert_put(st_local("f") + ".provenance.json", st_local("rec"))
end
program define _cert_rf_session
    args d mode
    local here = "`d'/" + cond("`mode'" == "producer", "teams", "sandbox")
    global dw_mode "`mode'"
    global dw_apis_allowed = cond("`mode'" == "producer", "true", "false")
    global teamsFolder "`here'"
    global teamsFolderCanonical "`d'/teams"
    global teamsRawData "`here'/raw"
    global teamsRawDataCanonical "`d'/teams/raw"
    global teamsWrkData "`here'/wrk"
    global teamsWrkDataCanonical "`d'/teams/wrk"
    global dwZDrive "`d'/z"
    global dw_z_available "1"
    global dw_frozen_root "`d'/teams/raw/_frozen"
    global dw_url_allowlist `""^file://" "^https://example""'
end
* The lines of a list as one JSON array: r(s).
program define _cert_rf_lines, rclass
    args file which d
    mata: st_local("n", strofreal(rows(cat(st_local("file")))))
    local s ""
    forvalues i = 1/`n' {
        tempfile one
        mata: _cert_put(st_local("one"), cat(st_local("file"))[`i'])
        local keys = cond("`which'" == "inputs", "file bytes sha256 node recorded_sha256 saved_at saved_by fetched_at source", "api fetch_key file bytes sha256 status function node url fetched_at fetched_by age_days")
        quietly _dw_json using "`one'", keys(`keys')
        local nk : word count `keys'
        forvalues j = 1/`nk' {
            local v`j' = cond("`r(t`j')'" == "null", "-", `"`r(v`j')'"')
        }
        if "`which'" == "inputs" {
            local v5 = cond("`v5'" == "-", "-", cond("`v5'" == "`v3'", "same", "other"))
            local v3 = substr("`v3'", 1, 8)
            local v1 = subinstr("`v1'", "`d'", "<d>", 1)
            local x "`v1'|`v2'|`v3'|`v4'|`v5'|`v6'|`v7'|`v8'|`v9'"
        }
        else {
            local v5 = substr("`v5'", 1, 8)
            local v9 = substr("`v9'", strrpos("`v9'", "/") + 1, .)
            if "`v6'" != "frozen" {
                local v10 "`v12'"
                local v11 = cond("`v11'" == "-", "-", "True")
            }
            local x "`v1'|`v2'|`v3'|`v4'|`v5'|`v6'|`v7'|`v8'|`v9'|`v10'|`v11'"
        }
        local s `"`s', "`x'""'
    }
    return local s = substr(`"`s'"', 3, .)
end
program define case_run_files_read
    local id run_files_read
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    local fix = subinstr("$CERT_FIX", "\", "/", .)
    if !regexm("`fix'", "^(/|[A-Za-z]:)") local fix = subinstr(c(pwd), "\", "/", .) + "/`fix'"
    local site = "file://" + cond(substr("`fix'", 1, 1) == "/", "", "/") + "`fix'/download"
    local at `""written_at": "2026-01-02T03:04:05Z", "user": "ana""'
    local then `""fetched_at": "2026-01-02T03:00:00Z""'
    _cert_rf_put "`d'/teams/raw/src/a.csv" "id,v;x,1" `"{"sha256": "<sha>", `at', "metadata": {"url": "https://example.org/a.csv", `then'}}"'
    _cert_rf_put "`d'/teams/wrk/ed/b.csv" "id,v;x,2"
    _cert_rf_put "`d'/teams/wrk/ed/e.csv" "id,v;x,3" `"{"sha256": "`=64 * "0"'", `at'}"'
    _cert_rf_put "`d'/teams/raw/_apis/csv/k.csv" "id,v;x,4" `"{"sha256": "<sha>", "user": "ana", "metadata": {"api": "csv", "fetch_key": "k", `then'}}"'
    _cert_rf_put "`d'/teams/wrk/ed/m.csv" "id,w;x,5"
    _cert_rf_put "`d'/teams/raw/_frozen/example.org/u.csv" "id,v;x,6" `"{"url": "https://example.org/u.csv", "sha256": "<sha>", `then', "fetched_by": "ana"}"'
    _cert_rf_put "`d'/z/raw/src/c.csv" "id,v;x,7"
    _cert_rf_put "`d'/elsewhere/o.csv" "id,v;x,8"
    local srec "$dw_records_dir"
    _cert_unset CSO_RUN_DIR DW_RUN_NODE dw_records_dir
    _cert_rf_session "`d'" producer
    quietly dw_use, filename("`d'/teams/raw/src/a.csv")
    _cert_mkdirs "`d'/quiet"
    global CSO_RUN_DIR "`d'/nowhere"
    quietly dw_use, filename("`d'/teams/raw/src/a.csv")
    mata: st_local("made", direxists("`d'/nowhere") ? "true" : "false")
    mata: st_local("wrote", fileexists("`d'/quiet/inputs.jsonl") ? "true" : "false")
    local body `""outside": [`made', `wrote']"'
    _cert_mkdirs "`d'/run1"
    global CSO_RUN_DIR "`d'/run1"
    global DW_RUN_NODE "ed"
    foreach p in teams/raw/src/a teams/raw/src/a teams/wrk/ed/b teams/wrk/ed/e elsewhere/o {
        quietly dw_use, filename("`d'/`p'.csv")
    }
    global DW_RUN_NODE "gn"
    quietly dw_use, filename("`d'/teams/raw/src/a.csv")
    _cert_rf_put "`d'/teams/wrk/ed/b.csv" "id,v;x,9"
    quietly dw_use, filename("`d'/teams/wrk/ed/b.csv")
    clear
    quietly set obs 1
    quietly gen id = "x"
    quietly dw_merge 1:1 id using "`d'/teams/wrk/ed/m.csv"
    quietly dw_api_fetch csv, fetchkey(k)
    quietly dw_api_fetch csv, fetchkey(k)
    quietly dw_use, filename("https://example.org/u.csv")
    quietly dw_download_raw "`site'/population.csv.gz", to("census/p.csv.gz")
    quietly dw_download_raw "`site'/population.csv.gz", to("census/p.csv.gz")
    quietly dw_download_raw "`site'/population_corrected.csv.gz", to("census/p.csv.gz") overwrite
    foreach w in inputs fetches {
        _cert_rf_lines "`d'/run1/`w'.jsonl" `w' "`d'"
        local body `"`body', "`w'": [`r(s)']"'
        mata: st_local("fields", _cert_keys(cat("`d'/run1/`w'.jsonl")[1]))
        local body `"`body', "`=cond("`w'" == "inputs", "input", "fetch")'_fields": [`fields']"'
    }
    _cert_rf_session "`d'" reviewer
    _cert_mkdirs "`d'/run2"
    global CSO_RUN_DIR "`d'/run2"
    global DW_RUN_NODE ""
    quietly dw_use, filename("`d'/sandbox/raw/src/a.csv")
    quietly dw_use, filename("`d'/sandbox/raw/src/c.csv")
    _cert_rf_lines "`d'/run2/inputs.jsonl" inputs "`d'"
    local body `"`body', "reviewer": [`r(s)']"'
    quietly dw_warnings, clear
    _cert_unset dw_mode dw_apis_allowed teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical dwZDrive dw_z_available dw_frozen_root dw_url_allowlist CSO_RUN_DIR DW_RUN_NODE
    global dw_records_dir "`srec'"
    _cert_json, id(`id') body(`"{`body'}"')
end

* What a read leaves behind, and a zip extracted with its records: see the
* notes of the cases read_records and unzip.
mata:
/* A file's lines as JSON strings, from the line start (or the first), with the
   user and the times replaced and each SHA-256 cut. */
string scalar _cert_rr_text(string scalar f, | string scalar start)
{
    string colvector L
    string scalar s, t, q
    real scalar i, on
    q = char(34)
    if (!fileexists(f)) return(_cert_rz_q("no file"))
    if (strpos(_cert_bytes(f), char(13))) _error(3498, "a carriage return in " + f)
    L = cat(f)
    s = ""
    on = (args() == 1)
    for (i = 1; i <= rows(L); i++) {
        if (!on) if (L[i] == start) on = 1
        if (!on) continue
        t = subinstr(L[i], st_global("CERT_ME"), "<user>")
        t = ustrregexra(t, "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z", "<time>")
        t = ustrregexra(t, q + "([0-9a-f]{8})[0-9a-f]{56}" + q, q + "$1" + q)
        s = s + (s == "" ? "" : ", ") + _cert_rz_q(t)
    }
    return(s)
}
/* The names of the fields at the top of a JSON file, in their order. */
string scalar _cert_rr_fields(string scalar f)
{
    string colvector L
    string scalar s
    real scalar i
    L = cat(f)
    s = ""
    for (i = 1; i <= rows(L); i++) {
        if (ustrregexm(L[i], "^  " + char(34) + "([a-z0-9_]+)" + char(34) + ":")) s = s + (s == "" ? "" : ", ") + _cert_rz_q(ustrregexs(1))
    }
    return(s)
}
end
program define _cert_rr_session
    args d mode
    local here = "`d'/" + cond("`mode'" == "reviewer", "sandbox", "teams")
    global dw_mode "`mode'"
    global dw_apis_allowed = cond("`mode'" == "producer", "true", "false")
    global teamsFolder "`here'"
    global teamsFolderCanonical "`d'/teams"
    global teamsRawData "`here'/raw"
    global teamsRawDataCanonical "`d'/teams/raw"
    global teamsWrkData "`here'/wrk"
    global teamsWrkDataCanonical "`d'/teams/wrk"
    global dwZDrive "`d'/z"
    global dw_z_available "1"
    global dw_records_dir "`d'/records"
    foreach p in teams/raw/src teams/wrk z/raw/src z/wrk sandbox/raw sandbox/wrk {
        _cert_mkdirs "`d'/`p'"
    }
end
* _cert_rr_run <command>: r(codes), and the rows of a dw_unzip as r(rows).
program define _cert_rr_run, rclass
    quietly dw_warnings, clear
    capture noisily `0'
    local rc = _rc
    local rows ""
    if !`rc' & "`1'" == "dw_unzip" {
        forvalues i = 1/`=r(n)' {
            local s "`r(same_as_deposit`i')'"
            local s = cond("`s'" == "", "-", cond("`s'" == "1", "True", "False"))
            local rows `"`rows', "`r(file`i')'|`r(status`i')'|`=r(bytes`i')'|`=substr("`r(sha256`i')'", 1, 8)'|`s'""'
        }
    }
    quietly dw_warnings, clear
    local codes "`r(warning_codes)' `r(note_codes)' `r(stop_codes)'"
    local codes : list uniq codes
    local codes : list sort codes
    if "`codes'" == "" local codes = cond(`rc', "refused", "ok")
    return local codes "`codes'"
    return local rows `"`rows'"'
end
* The files of folders, as JSON strings: r(s).
program define _cert_rr_files, rclass
    gettoken d 0 : 0
    local s ""
    foreach p of local 0 {
        _dw_files list "`d'/`p'"
        foreach f in `r(files)' {
            local f = ustrregexra("`f'", "__[0-9TZ]+__", "__<time>__")
            local s `"`s', "`f'""'
        }
    }
    return local s = substr(`"`s'"', 3, .)
end
* Values of a JSON file joined by |: a missing one is -, a SHA-256 is cut, the
* user, an address and a time are shown as the other drivers show them.
program define _cert_rr_values, rclass
    args f keys
    quietly _dw_json using "`f'", keys(`keys') any
    local s ""
    local i 0
    foreach k of local keys {
        local ++i
        local v = cond("`r(t`i')'" == "null" | "`r(t`i')'" == "", "-", `"`r(v`i')'"')
        if substr("`k'", -6, 6) == "sha256" local v = substr("`v'", 1, 8)
        if inlist("`k'", "user", "read_by", "unzipped_by") & "`v'" == "$CERT_ME" local v "<user>"
        if inlist("`k'", "url", "metadata.url") local v = substr("`v'", strrpos("`v'", "/") + 1, .)
        if inlist("`k'", "fetched_at", "metadata.fetched_at") & "`v'" != "-" local v "fetched"
        if "`k'" == "read_with.toolkit" & "`v'" != "-" local v "with"
        local s = "`s'" + cond(`i' == 1, "", cond("`k'" == "schema.columns[2]", ",", "|")) + "`v'"
    }
    return local s "`s'"
end
program define _cert_rr_manifest, rclass
    args f
    quietly _dw_json using "`f'", keys(files)
    local n = r(v1)
    _cert_rr_values "`f'" "format zip zip_sha256 zip_bytes url fetched_at unzipped_by"
    local s `""`r(s)'""'
    forvalues i = 1/`n' {
        _cert_rr_values "`f'" "files[`i'].file files[`i'].bytes files[`i'].sha256 files[`i'].zip_sha256"
        local s `"`s', "`r(s)'""'
    }
    return local s `"`s'"'
end

* The block places of cso_project.yml, read from settings good and bad.
mata:
/* Writes the i-th setting to a file and gives its name; "" after the last. */
string scalar _cert_place_block(string scalar from, real scalar i, string scalar to)
{
    string colvector L
    string scalar s, name
    real scalar j, n
    L = cat(from)
    n = 0
    s = name = ""
    for (j = 1; j <= rows(L); j++) {
        if (substr(L[j], 1, 4) == "=== ") {
            n++
            if (n == i) name = substr(L[j], 5, .)
        }
        else if (n == i) s = s + L[j] + char(10)
    }
    if (name != "") _cert_put(to, s)
    return(name)
}
end
program define case_places_setting
    local id places_setting
    _cert_fresh `id'
    local f "`r(d)'/cso_project.yml"
    local body ""
    forvalues i = 1/99 {
        mata: st_local("name", _cert_place_block("$CERT_FIX/places_settings.txt", `i', "`f'"))
        if "`name'" == "" continue, break
        capture _dw_homes using "`f'"
        if _rc local s "stop"
        else if !r(set) local s "no places"
        else {
            local s "`r(repo_raw)'|`r(repo_wrk)'"
            foreach n in raw/nt/a.csv raw/nt/small/a.csv raw/NTX/a.csv wrk/ed/a.csv raw/educação/a.csv {
                _dw_homes using "`f'", name("`n'")
                local s "`s'|`r(home)'"
            }
        }
        local body `"`body'`=cond(`i' == 1, "", ", ")'"`name'": "`s'""'
    }
    _cert_json, id(`id') body(`"{`body'}"')
end

* A producer's saves in a project that sets places: see the notes of the case
* places_save. Each step adds its answer to the global CERT_PS.
program define _cert_ps_save
    args key d clone v folder name how
    global rootFolder "`d'/`clone'"
    quietly dw_warnings, clear
    clear
    quietly set obs 1
    quietly gen id = 1
    quietly gen v = `v'
    local o = cond("`how'" == "plain", "", "overwrite force")
    if "`how'" == "takeover" local o "`o' takeover"
    if inlist("`how'", "teams", "z", "repo") local o "`o' original(`how')"
    if "`how'" == "norecord" local o "`o' nosidecar"
    capture noisily dw_save, filename("`name'") path("`d'/`folder'") idvars(id) `o'
    local ok = cond(_rc, "stopped", "saved")
    quietly dw_warnings, clear
    local codes "`r(warning_codes)' `r(note_codes)' `r(stop_codes)'"
    local codes : list uniq codes
    local codes : list sort codes
    if "`key'" != "." global CERT_PS `"$CERT_PS"`key'": "`=strtrim("`ok' `codes'")'", "'
end
program define _cert_ps_show
    args key f
    local s "no file"
    capture confirm file "`f'"
    if !_rc {
        tempname fh
        file open `fh' using "`f'", read text
        file read `fh' l
        file read `fh' l
        file close `fh'
        local s = substr("`l'", 3, .)
    }
    capture confirm file "`f'.provenance.json"
    if _rc local s "`s'|no record"
    else {
        quietly _dw_json using "`f'.provenance.json", keys(path places.repo places.teams places.z takeover.overrode[1] takeover.overrode[2])
        local s "`s'|`r(v1)'|`r(v2)', `r(v3)', `r(v4)'"
        if "`r(v5)'" != "" local s "`s'|`r(v5)'"
        if "`r(v6)'" != "" local s "`s'|`r(v6)'"
    }
    global CERT_PS `"$CERT_PS"`key'": "`s'", "'
end
program define _cert_ps_kept
    args key f was
    mata: st_local("s", _cert_wholefile("`f'") == _cert_wholefile("`was'") ? "as it was" : "changed")
    global CERT_PS `"$CERT_PS"`key'": "`s'", "'
end
* The two clones, a and b, of a project that sets places; more: lines for its
* project file, with | for the line's end.
program define _cert_ps_clones
    args d more
    foreach k in a b {
        _cert_mkdirs "`d'/`k'"
        quietly _dw_shell, cmd(git -C "`d'/`k'" init -q)
        mata: _cert_put("`d'/`k'/cso_project.yml", subinstr("schema: cso_project/1|`more'places:|  default: repo|  repo_raw: 01/raw|  repo_wrk: 01/wrk|  raw/nt: teams|", "|", char(10)))
        mata: _cert_put("`d'/`k'/.gitignore", "01/**/*.csv" + char(10) + ".dw_base/" + char(10))
    }
end
program define _cert_ps_use
    args key d clone folder name how
    global rootFolder "`d'/`clone'"
    quietly dw_warnings, clear
    capture noisily dw_use, filename("`name'") path("`d'/`folder'") `=cond("`how'" == "", "", "nofallback_canonical")'
    local v = cond(_rc, "stopped", strofreal(v[1]))
    quietly dw_warnings, clear
    local codes "`r(warning_codes)' `r(note_codes)' `r(stop_codes)'"
    local codes : list uniq codes
    local codes : list sort codes
    global CERT_PS `"$CERT_PS"`key'": "`=strtrim("`v' `codes'")'", "'
end
program define _cert_ps_made
    args key f1 f2 f3
    local s ""
    forvalues i = 1/3 {
        quietly _dw_json using "`f`i''.provenance.json", keys(path record_origin) any
        local s "`s'`=cond(`i' == 1, "", ", ")'`r(v1)' `r(v2)'"
    }
    global CERT_PS `"$CERT_PS"`key'": "`s'", "'
end
program define case_places_save
    local id places_save
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'"
    local srec "$dw_records_dir"
    local sroot "$rootFolder"
    preserve
    _cert_rr_session "`d'" producer
    _cert_ps_clones "`d'"
    global CERT_PS ""
    _cert_ps_save first "`d'" a 1 "teams/wrk/ed" "t.csv"
    _cert_ps_show first_repo "`d'/a/01/wrk/ed/t.csv"
    _cert_ps_show first_teams "`d'/teams/wrk/ed/t.csv"
    _cert_ps_show first_z "`d'/z/wrk/ed/t.csv"
    quietly copy "`d'/a/01/wrk/ed/t.csv.provenance.json" "`d'/kept", replace
    _cert_ps_save again "`d'" a 1 "a/01/wrk/ed" "t.csv"
    _cert_ps_kept again_record "`d'/a/01/wrk/ed/t.csv.provenance.json" "`d'/kept"
    _cert_ps_save not_asked "`d'" a 2 "teams/wrk/ed" "t.csv" plain
    _cert_ps_save never_read "`d'" b 2 "teams/wrk/ed" "t.csv"
    _cert_ps_save never_read_takeover "`d'" b 2 "teams/wrk/ed" "t.csv" takeover
    _cert_ps_show never_read_after "`d'/teams/wrk/ed/t.csv"
    _cert_ps_save theirs "`d'" a 3 "teams/wrk/ed" "t.csv"
    _cert_ps_show theirs_kept "`d'/teams/wrk/ed/t.csv"
    _cert_ps_save theirs_takeover "`d'" a 3 "teams/wrk/ed" "t.csv" takeover
    _cert_ps_show theirs_after "`d'/teams/wrk/ed/t.csv"
    mata: _cert_put("`d'/a/01/wrk/ed/t.csv", "id,v" + char(10) + "1,9" + char(10))
    _cert_ps_save mine "`d'" a 4 "teams/wrk/ed" "t.csv"
    _cert_ps_show mine_after "`d'/teams/wrk/ed/t.csv"
    mata: _cert_put("`d'/b/01/wrk/ed/t.csv", "id,v" + char(10) + "1,8" + char(10))
    _cert_ps_save both "`d'" b 5 "teams/wrk/ed" "t.csv"
    _cert_ps_save both_takeover "`d'" b 5 "teams/wrk/ed" "t.csv" takeover
    _cert_ps_show both_after "`d'/teams/wrk/ed/t.csv"
    erase "`d'/teams/wrk/ed/t.csv"
    _cert_ps_save deleted "`d'" b 6 "teams/wrk/ed" "t.csv"
    _cert_ps_save deleted_takeover "`d'" b 6 "teams/wrk/ed" "t.csv" takeover
    _cert_ps_show deleted_after "`d'/teams/wrk/ed/t.csv"
    _cert_ps_save teams_home "`d'" a 1 "teams/raw/nt" "big.csv"
    _cert_ps_show teams_home_repo "`d'/a/01/raw/nt/big.csv"
    _cert_ps_show teams_home_teams "`d'/teams/raw/nt/big.csv"
    _cert_ps_show teams_home_z "`d'/z/raw/nt/big.csv"
    _cert_ps_save teams_home_b "`d'" b 2 "teams/raw/nt" "big.csv"
    _cert_ps_save z_path "`d'" a 1 "z/wrk/ed" "z.csv"
    _cert_ps_show z_path_repo "`d'/a/01/wrk/ed/z.csv"
    _cert_ps_show z_path_teams "`d'/teams/wrk/ed/z.csv"
    _cert_ps_show z_path_z "`d'/z/wrk/ed/z.csv"
    _cert_ps_save original_z "`d'" a 1 "teams/wrk/ed" "y.csv" z
    _cert_ps_show original_z_z "`d'/z/wrk/ed/y.csv"
    _cert_ps_save original_teams "`d'" a 1 "teams/wrk/ed" "x.csv" teams
    _cert_ps_show original_teams_teams "`d'/teams/wrk/ed/x.csv"
    _cert_ps_save original_bad "`d'" a 1 "teams/wrk/ed" "w.csv" repo
    _cert_ps_save in_git "`d'" a 1 "teams/wrk/ed" "t.tsv"
    _cert_ps_show in_git_teams "`d'/teams/wrk/ed/t.tsv"
    global dw_z_available "0"
    _cert_ps_save no_z "`d'" a 1 "teams/wrk/ed" "n.csv"
    _cert_ps_show no_z_repo "`d'/a/01/wrk/ed/n.csv"
    _cert_ps_save no_z_z_path "`d'" a 1 "z/wrk/ed" "v.csv"
    global dw_z_available "1"
    _cert_ps_save z_back "`d'" a 1 "teams/wrk/ed" "n.csv"
    _cert_ps_show z_back_z "`d'/z/wrk/ed/n.csv"
    global dw_z_available "0"
    quietly copy "`d'/a/01/wrk/ed/n.csv.provenance.json" "`d'/kept", replace
    _cert_ps_save no_z_again "`d'" a 1 "teams/wrk/ed" "n.csv"
    _cert_ps_kept no_z_again_record "`d'/a/01/wrk/ed/n.csv.provenance.json" "`d'/kept"
    global dw_z_available "1"
    global teamsWrkDataCanonical "`d'/gone/wrk"
    _cert_ps_save no_teams "`d'" a 1 "a/01/wrk/ed" "q.csv"
    _cert_ps_show no_teams_repo "`d'/a/01/wrk/ed/q.csv"
    global teamsWrkDataCanonical "`d'/teams/wrk"
    mkdir "`d'/teams/wrk/ed/tb.csv"
    _cert_ps_save teams_fails "`d'" a 1 "teams/wrk/ed" "tb.csv"
    _cert_ps_show teams_fails_repo "`d'/a/01/wrk/ed/tb.csv"
    _cert_ps_show teams_fails_teams "`d'/teams/wrk/ed/tb.csv"
    mkdir "`d'/z/wrk/ed/zb.csv"
    _cert_ps_save z_fails "`d'" a 1 "teams/wrk/ed" "zb.csv"
    _cert_ps_show z_fails_teams "`d'/teams/wrk/ed/zb.csv"
    _cert_ps_save no_record "`d'" a 1 "teams/wrk/ed" "r.csv" norecord
    _cert_ps_show no_record_repo "`d'/a/01/wrk/ed/r.csv"
    quietly _dw_files list "`d'"
    local tmps 0
    local crs 0
    foreach f in `r(files)' {
        if substr("`f'", -4, 4) == ".tmp" local ++tmps
        if substr("`f'", -16, 16) != ".provenance.json" continue
        mata: st_local("cr", strofreal(strpos(_cert_wholefile("`d'/`f'"), char(13)) > 0))
        local crs = `crs' + `cr'
    }
    quietly _dw_shell, cmd(git -C "`d'/a" status --short -uall)
    local lists ""
    forvalues i = 1/`=r(n)' {
        local lists `"`lists' `=substr("`r(out`i')'", 4, .)'"'
    }
    local lists : list sort lists
    mata: st_local("in", strpos(_cert_wholefile("`d'/records/ed/produced.yml"), "t.csv") ? "true" : "false")
    local body `"$CERT_PS"_tmp_left": `tmps', "_cr_in_records": `crs', "_git_lists": "`lists'", "_in_the_report": `in'"'
    restore
    global CERT_PS ""
    quietly dw_warnings, clear
    global rootFolder "`sroot'"
    global dw_records_dir "`srec'"
    _cert_json, id(`id') body(`"{`body'}"')
end

* A producer's reads in a project that sets places: see the notes of the case
* places_use.
program define case_places_use
    local id places_use
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'"
    local srec "$dw_records_dir"
    local sroot "$rootFolder"
    preserve
    _cert_rr_session "`d'" producer
    _cert_ps_clones "`d'"
    global CERT_PS ""
    _cert_ps_save . "`d'" a 1 "teams/wrk/ed" "t.csv"
    _cert_ps_use first "`d'" b "teams/wrk/ed" "t.csv"
    _cert_ps_show first_repo "`d'/b/01/wrk/ed/t.csv"
    _cert_ps_use again "`d'" b "b/01/wrk/ed" "t.csv"
    _cert_ps_save . "`d'" a 2 "teams/wrk/ed" "t.csv"
    _cert_ps_use updated "`d'" b "teams/wrk/ed" "t.csv"
    mata: _cert_put("`d'/b/01/wrk/ed/t.csv", "id,v" + char(10) + "1,9" + char(10))
    _cert_ps_use changed_here "`d'" b "teams/wrk/ed" "t.csv"
    _cert_ps_use as_given "`d'" b "teams/wrk/ed" "t.csv" nofallback
    _cert_ps_save . "`d'" a 3 "teams/wrk/ed" "t.csv"
    _cert_ps_use both_changed "`d'" b "teams/wrk/ed" "t.csv"
    erase "`d'/b/01/wrk/ed/t.csv"
    _cert_ps_use deleted_here "`d'" b "teams/wrk/ed" "t.csv"
    _cert_ps_save saved_after_the_read "`d'" b 4 "teams/wrk/ed" "t.csv"
    _cert_ps_use back "`d'" a "a/01/wrk/ed" "t.csv"
    mata: _cert_put("`d'/b/01/wrk/ed/u.csv", "id,v" + char(10) + "1,5" + char(10))
    _cert_ps_save . "`d'" a 6 "teams/wrk/ed" "u.csv"
    _cert_ps_use never_read "`d'" b "teams/wrk/ed" "u.csv"
    mata: _cert_put("`d'/b/01/wrk/ed/s.csv", "id,v" + char(10) + "1,7" + char(10))
    _cert_ps_save . "`d'" a 7 "teams/wrk/ed" "s.csv"
    _cert_ps_use same_by_hand "`d'" b "teams/wrk/ed" "s.csv"
    erase "`d'/teams/wrk/ed/s.csv"
    _cert_ps_use gone_from_the_deposit "`d'" b "teams/wrk/ed" "s.csv"
    mata: _cert_put("`d'/b/01/wrk/ed/q.csv", "id,v" + char(10) + "1,8" + char(10))
    _cert_ps_use only_here "`d'" b "b/01/wrk/ed" "q.csv"
    _cert_ps_use nowhere "`d'" b "teams/wrk/ed" "none.csv"
    global teamsWrkDataCanonical "`d'/gone/wrk"
    _cert_ps_use no_teams "`d'" b "b/01/wrk/ed" "t.csv"
    _cert_ps_use no_teams_no_file "`d'" b "b/01/wrk/ed" "none.csv"
    global teamsWrkDataCanonical "`d'/teams/wrk"
    _cert_ps_save . "`d'" a 1 "teams/raw/nt" "big.csv"
    _cert_ps_use teams_home "`d'" b "b/01/raw/nt" "big.csv"
    _cert_ps_show teams_home_repo "`d'/b/01/raw/nt/big.csv"
    _cert_ps_save teams_home_save "`d'" b 2 "teams/raw/nt" "big.csv"
    _cert_ps_save . "`d'" a 1 "teams/wrk/ed" "y.csv" z
    mata: _cert_put("`d'/z/wrk/ed/y.csv", "id,v" + char(10) + "1,7" + char(10))
    _cert_ps_use home_in_the_record "`d'" a "teams/wrk/ed" "y.csv"
    global dw_z_available "0"
    _cert_ps_use home_not_connected "`d'" a "teams/wrk/ed" "y.csv"
    global dw_z_available "1"
    mata: _cert_put("`d'/teams/wrk/ed/g.tsv", "id,v" + char(10) + "1,1" + char(10))
    mata: _cert_put("`d'/z/wrk/ed/g.tsv", "id,v" + char(10) + "1,1" + char(10))
    _cert_ps_use in_git "`d'" b "teams/wrk/ed" "g.tsv"
    mata: _cert_put("`d'/teams/wrk/ed/h.csv", "id,v" + char(10) + "1,3" + char(10))
    mata: _cert_put("`d'/z/wrk/ed/h.csv", "id,v" + char(10) + "1,3" + char(10))
    _cert_ps_use by_hand "`d'" b "teams/wrk/ed" "h.csv"
    _cert_ps_made by_hand_records "`d'/b/01/wrk/ed/h.csv" "`d'/teams/wrk/ed/h.csv" "`d'/z/wrk/ed/h.csv"
    mata: _cert_put("`d'/z/wrk/ed/h.csv", "id,v" + char(10) + "1,33" + char(10))
    _cert_ps_use z_differs "`d'" b "teams/wrk/ed" "h.csv"
    _cert_ps_clones "`d'" "collaboration: multi-producer|"
    _cert_ps_save . "`d'" a 1 "teams/wrk/ed" "m.csv"
    _cert_ps_use multi_read "`d'" b "teams/wrk/ed" "m.csv"
    _cert_ps_save multi_save "`d'" b 2 "teams/wrk/ed" "m.csv"
    _cert_mkdirs "`d'/run"
    global CSO_RUN_DIR "`d'/run"
    _cert_ps_use in_a_run "`d'" b "teams/wrk/ed" "t.csv"
    global CSO_RUN_DIR ""
    quietly _dw_files list "`d'"
    local all `"`r(files)'"'
    local tmps 0
    foreach k in a b {
        local kept_`k' ""
    }
    foreach f of local all {
        if substr("`f'", -4, 4) == ".tmp" local ++tmps
        if !ustrregexm("`f'", "^([ab])/01/.*__.*[.]csv$") continue
        local k = ustrregexs(1)
        mata: st_local("l", cat("`d'/`f'")[2])
        local kept_`k' "`kept_`k'' `=substr("`l'", 3, .)'"
    }
    mata: st_local("n", strofreal(rows(cat("`d'/run/inputs.jsonl"))))
    mata: st_local("place", ustrregexm(cat("`d'/run/inputs.jsonl")[1], "^[{]" + char(34) + "file" + char(34) + ": ?" + char(34) + "([^" + char(34) + "]*)") ? ustrregexs(1) : "?")
    if `n' != 1 local place "`n' lines"
    mata: st_local("in", strpos(_cert_wholefile("`d'/records/ed/reads.yml"), "wrk/ed/t.csv") ? "true" : "false")
    local body `"$CERT_PS"_kept_a": "`: list sort kept_a'", "_kept_b": "`: list sort kept_b'", "_in_the_run": "`place'", "_in_reads": `in', "_tmp_left": `tmps'"'
    restore
    global CERT_PS ""
    quietly dw_warnings, clear
    global rootFolder "`sroot'"
    global dw_records_dir "`srec'"
    _cert_json, id(`id') body(`"{`body'}"')
end

* Fetches, downloads and dw_unzip in a project that sets places: see the notes
* of the case places_fetch. what: the answer is v[1], the second variable of
* the data, r(status) or the statuses of the files of a zip.
program define _cert_pf_source
    global CERT_CALLS = 0$CERT_CALLS + 1
    clear
    quietly set obs 1
    quietly gen id = 1
    quietly gen v = $CERT_V
end
program define _cert_pf_ask
    gettoken key 0 : 0
    gettoken root 0 : 0
    gettoken what 0 : 0
    global rootFolder "`root'"
    quietly dw_warnings, clear
    capture noisily `0'
    local rc = _rc
    local v "stopped"
    if !`rc' {
        if "`what'" == "v" local v = strofreal(v[1])
        if "`what'" == "status" local v "`r(status)'"
        if "`what'" == "asdep" local v = cond("`r(same_as_deposit)'" == "1", "True", "False")
        if "`what'" == "second" {
            quietly ds
            local x : word 2 of `r(varlist)'
            local v = strofreal(`x'[1])
        }
        if "`what'" == "files" {
            local v ""
            forvalues i = 1/`r(n)' {
                local v "`v' `r(status`i')'"
            }
        }
    }
    quietly dw_warnings, clear
    local codes "`r(warning_codes)' `r(note_codes)' `r(stop_codes)'"
    local codes : list uniq codes
    local codes : list sort codes
    if "`key'" != "." global CERT_PS `"$CERT_PS"`key'": "`=strtrim(stritrim("`v' `codes'"))'", "'
end
* Which places have a file, and what their records say.
program define _cert_pf_where
    args key d path
    local who ""
    local n 0
    local shas ""
    foreach k in a b teams z {
        local f = "`d'/`k'/" + cond(inlist("`k'", "a", "b"), "01/", "") + "raw/`path'"
        capture confirm file "`f'"
        if !_rc local who "`who' `k'"
        capture confirm file "`f'.provenance.json"
        if _rc continue
        local ++n
        quietly _dw_sha256 using "`f'.provenance.json"
        local shas "`shas' `r(sha256)'"
        quietly _dw_json using "`f'.provenance.json", keys(path places.repo places.teams places.z)
        local s "`r(v1)'|`r(v2)', `r(v3)', `r(v4)'"
    }
    local shas : list uniq shas
    global CERT_PS `"$CERT_PS"`key'": "`=strtrim("`who'")'|`n' records, `: word count `shas'' different|`s'", "'
end
program define case_places_fetch
    local id places_fetch
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'"
    local srec "$dw_records_dir"
    local sroot "$rootFolder"
    local sv "$dw_verbose"
    local fix = subinstr("$CERT_FIX", "\", "/", .)
    if !regexm("`fix'", "^(/|[A-Za-z]:)") local fix = subinstr(c(pwd), "\", "/", .) + "/`fix'"
    preserve
    _cert_rr_session "`d'" producer
    global dw_records_dir ""
    global dw_verbose "0"
    _cert_ps_clones "`d'"
    foreach k in a b {
        mata: _cert_put("`d'/`k'/cso_project.yml", _cert_wholefile("`d'/`k'/cso_project.yml") + "  raw/big: teams" + char(10) + "  raw/_apis/big: teams" + char(10))
        mata: _cert_put("`d'/`k'/.gitignore", "01/**" + char(10) + "!01/**/" + char(10) + "!01/**/*.provenance.json" + char(10) + ".dw_base/" + char(10))
    }
    global CERT_PS ""
    global CERT_CALLS 0
    local fetch "fetch(_cert_pf_source) request(y=1)"
    local f "raw/_apis/mine/a.csv"
    local big "raw/_apis/big/a.csv"
    _cert_pf_ask nothing "`d'/a" v dw_use_fetch mine, fetchkey(a) request(y=1) script(01_fetch)
    global CERT_V 1
    _cert_pf_ask first "`d'/a" v dw_api_fetch mine, fetchkey(a) `fetch'
    _cert_ps_show first_repo "`d'/a/01/`f'"
    _cert_ps_show first_teams "`d'/teams/`f'"
    _cert_ps_show first_z "`d'/z/`f'"
    _cert_pf_ask other_clone "`d'/b" v dw_use_fetch mine, fetchkey(a) request(y=1)
    _cert_ps_show other_clone_repo "`d'/b/01/`f'"
    global CERT_V 9
    _cert_pf_ask not_called "`d'/b" v dw_api_fetch mine, fetchkey(a) `fetch'
    _cert_pf_ask other_request "`d'/b" v dw_use_fetch mine, fetchkey(a) request(y=2)
    global CERT_V 2
    _cert_pf_ask replaced "`d'/a" v dw_api_fetch mine, fetchkey(a) `fetch' overwrite
    _cert_pf_ask updated "`d'/b" v dw_use_fetch mine, fetchkey(a) request(y=1)
    global CERT_V 3
    _cert_pf_ask . "`d'/a" v dw_api_fetch mine, fetchkey(a) `fetch' overwrite
    global CERT_CALLS 0
    global CERT_V 4
    _cert_pf_ask unread "`d'/b" v dw_api_fetch mine, fetchkey(a) `fetch' overwrite
    global CERT_PS `"$CERT_PS"unread_calls": $CERT_CALLS, "'
    _cert_pf_ask unread_takeover "`d'/b" v dw_api_fetch mine, fetchkey(a) `fetch' overwrite takeover
    _cert_ps_show unread_takeover_teams "`d'/teams/`f'"
    _cert_pf_ask back "`d'/a" v dw_use_fetch mine, fetchkey(a) request(y=1)
    mata: _cert_put("`d'/one.csv", "id,v" + char(10) + "1,1" + char(10))
    quietly _dw_sha256 using "`d'/one.csv"
    local sha "`r(sha256)'"
    clear
    quietly dw_api_inventory mine, history
    local rows = _N
    local there 0
    local when ""
    forvalues i = 1/`rows' {
        capture confirm file `"`=path[`i']'"'
        if !_rc & path[`i'] != "" local ++there
        if sha256[`i'] == "`sha'" local when = fetched_at[`i'] + "__" + substr("`sha'", 1, 8)
    }
    clear
    global CERT_PS `"$CERT_PS"inventory": "`rows' rows, `there' files", "'
    _cert_pf_ask earlier "`d'/a" v dw_use_fetch mine, fetchkey(a) request(y=1) fetchedat(`when')
    erase "`d'/teams/`f'"
    erase "`d'/teams/`f'.provenance.json"
    _cert_pf_ask gone_from_the_deposit "`d'/a" v dw_use_fetch mine, fetchkey(a) request(y=1)
    global CERT_V 9
    _cert_pf_ask gone_not_called "`d'/a" v dw_api_fetch mine, fetchkey(a) `fetch'
    global CERT_V 1
    _cert_pf_ask teams_home "`d'/a" v dw_api_fetch big, fetchkey(a) `fetch'
    _cert_ps_show teams_home_repo "`d'/a/01/`big'"
    _cert_ps_show teams_home_teams "`d'/teams/`big'"
    _cert_pf_ask teams_home_b "`d'/b" v dw_use_fetch big, fetchkey(a) request(y=1)
    global dw_z_available "0"
    _cert_pf_ask no_z "`d'/a" v dw_api_fetch mine, fetchkey(n) `fetch'
    global dw_z_available "1"
    global teamsRawData "`d'/gone/raw"
    global teamsRawDataCanonical "`d'/gone/raw"
    global CERT_CALLS 0
    _cert_pf_ask no_teams "`d'/a" v dw_api_fetch mine, fetchkey(m) `fetch'
    global CERT_PS `"$CERT_PS"no_teams_calls": $CERT_CALLS, "'
    global teamsRawData "`d'/teams/raw"
    global teamsRawDataCanonical "`d'/teams/raw"
    _cert_mkdirs "`d'/run"
    global CSO_RUN_DIR "`d'/run"
    _cert_pf_ask in_a_run "`d'/b" v dw_use_fetch big, fetchkey(a) request(y=1)
    global CSO_RUN_DIR ""
    mata: st_local("n", strofreal(rows(cat("`d'/run/fetches.jsonl"))))
    mata: _cert_put("`d'/line.json", cat("`d'/run/fetches.jsonl")[1])
    quietly _dw_json using "`d'/line.json", keys(function status file)
    local run "`r(v1)' `r(v2)' `r(v3)'`=cond(`n' == 1, "", ", `n' lines")'"
    capture confirm file "`d'/run/inputs.jsonl"
    if !_rc local run "`run', and inputs.jsonl"

    global dw_url_allowlist `""^file://""'
    local url = "file://" + cond(substr("`fix'", 1, 1) == "/", "", "/") + "`fix'/workbook/as_saved.xlsx"
    local b "`d'/teams/raw/src/b.xlsx"
    _cert_pf_ask download "`d'/a" status dw_download_raw "`url'", to(src/b.xlsx)
    _cert_pf_where download_places "`d'" src/b.xlsx
    quietly _dw_content_sha256 using "`fix'/workbook/as_saved.xlsx"
    local sha "`r(sha256)'"
    quietly _dw_json using "`b'.provenance.json", keys(content_sha256)
    global CERT_PS `"$CERT_PS"download_content": `=cond("`sha'" != "" & "`r(v1)'" == "`sha'", "true", "false")', "'
    quietly copy "`fix'/workbook/repackaged.xlsx" "`b'", replace
    _cert_pf_ask download_repackaged "`d'/a" status dw_download_raw "`url'", to(src/b.xlsx)
    _cert_pf_ask download_other_clone "`d'/b" status dw_download_raw "`url'", to(src/b.xlsx)
    _cert_pf_where download_other_clone_places "`d'" src/b.xlsx
    quietly copy "`fix'/workbook/one_cell.xlsx" "`b'", replace
    _cert_pf_ask download_differs "`d'/a" status dw_download_raw "`url'", to(src/b.xlsx)
    _cert_pf_ask download_replaced "`d'/a" status dw_download_raw "`url'", to(src/b.xlsx) overwrite
    _cert_pf_ask download_teams_home "`d'/a" status dw_download_raw "`url'", to(big/b.xlsx)
    _cert_pf_where download_teams_home_places "`d'" big/b.xlsx
    _cert_pf_ask download_teams_home_b "`d'/b" status dw_download_raw "`url'", to(big/b.xlsx)

    quietly copy "`fix'/download/tables.zip" "`d'/teams/raw/src/t.zip"
    _cert_pf_ask unzip "`d'/a" files dw_unzip "src/t.zip"
    capture confirm file "`d'/a/01/raw/src/t.zip"
    global CERT_PS `"$CERT_PS"unzip_zip_here": `=cond(_rc, "false", "true")', "'
    _cert_pf_where unzip_places "`d'" src/t/data/population.csv
    _cert_pf_ask unzip_again "`d'/a" files dw_unzip "src/t.zip"
    _cert_pf_ask unzip_other_clone "`d'/b" files dw_unzip "src/t.zip"
    _cert_pf_where unzip_other_clone_places "`d'" src/t/notes.txt
    _cert_pf_ask unzip_read "`d'/b" second dw_use, filename(population.csv) path("`d'/teams/raw/src/t/data")

    quietly _dw_files list "`d'"
    local all `"`r(files)'"'
    local tmps 0
    local crs 0
    foreach k in a b teams z {
        local kept_`k' 0
    }
    foreach x of local all {
        if ustrregexm("`x'", "[.](tmp|part)$") local ++tmps
        if ustrregexm("`x'", "^(a|b|teams|z)/.*raw/_apis/mine/_superseded/a__[^/]*[.]csv$") {
            local k = ustrregexs(1)
            local ++kept_`k'
        }
        if substr("`x'", -16, 16) != ".provenance.json" continue
        mata: st_local("cr", strofreal(strpos(_cert_wholefile("`d'/`x'"), char(13)) > 0))
        local crs = `crs' + `cr'
    }
    quietly _dw_shell, cmd(git -C "`d'/a" status --short -uall)
    local lists ""
    forvalues i = 1/`=r(n)' {
        local x = substr("`r(out`i')'", 4, .)
        if substr("`x'", -16, 16) != ".provenance.json" local lists "`lists' `x'"
    }
    local lists : list sort lists
    local body `"$CERT_PS"_in_the_run": "`run'", "_kept": "`kept_a' `kept_b' `kept_teams' `kept_z'", "_tmp_left": `tmps', "_cr_in_records": `crs', "_git_lists_besides_records": "`lists'""'
    restore
    _cert_unset CERT_PS CERT_CALLS CERT_V dw_url_allowlist
    quietly dw_warnings, clear
    global rootFolder "`sroot'"
    global dw_records_dir "`srec'"
    global dw_verbose "`sv'"
    _cert_json, id(`id') body(`"{`body'}"')
end

* A second download, unzip or fetch in a project that sets places: what the
* records say of a file that stays. See the case's notes.
program define _cert_pa_by
    args d rel places
    foreach p of local places {
        local f "`d'/`p'/raw/`rel'.provenance.json"
        capture confirm file "`f'"
        if !_rc mata: _cert_put("`f'", ustrregexrf(_cert_wholefile("`f'"), char(34) + "user" + char(34) + ": " + char(34) + "[^" + char(34) + "]*" + char(34), char(34) + "user" + char(34) + ": " + char(34) + "first" + char(34)))
    }
end
program define _cert_pa_who
    args key d rel book
    local f "`d'/teams/raw/`rel'"
    quietly _dw_sha256 using "`f'"
    local sha "`r(sha256)'"
    quietly _dw_sha256 using "`book'"
    local is = cond("`r(sha256)'" == "`sha'", "yes", "no")
    quietly _dw_files size "`f'"
    local size = r(size)
    quietly _dw_json using "`f'.provenance.json", keys(user sha256 metadata.bytes)
    global CERT_PS `"$CERT_PS"`key'": "`=cond("`r(v1)'" == "first", "first", "another")'|`=cond("`r(v2)'" == "`sha'", "yes", "no")'|`=cond(real("`r(v3)'") == `size', "yes", "no")'|`is'", "'
end
program define case_places_again
    local id places_again
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'"
    local srec "$dw_records_dir"
    local sroot "$rootFolder"
    local sv "$dw_verbose"
    local fix = subinstr("$CERT_FIX", "\", "/", .)
    if !regexm("`fix'", "^(/|[A-Za-z]:)") local fix = subinstr(c(pwd), "\", "/", .) + "/`fix'"
    preserve
    _cert_rr_session "`d'" producer
    global dw_verbose "0"
    _cert_ps_clones "`d'"
    local ignore `""01/**" + char(10) + "!01/**/" + char(10) + "!01/**/*.provenance.json" + char(10) + ".dw_base/" + char(10)"'
    foreach k in a b {
        mata: _cert_put("`d'/`k'/.gitignore", `ignore')
    }
    global CERT_PS ""
    global dw_url_allowlist `""^file://""'
    local b "`fix'/workbook"
    local u = "file://" + cond(substr("`fix'", 1, 1) == "/", "", "/") + "`b'"
    _cert_pf_ask . "`d'/a" status dw_download_raw "`u'/as_saved.xlsx", to(src/b.xlsx)
    _cert_pa_by "`d'" src/b.xlsx "a/01 teams z"
    _cert_pf_ask packed_again "`d'/a" status dw_download_raw "`u'/repackaged.xlsx", to(src/b.xlsx)
    _cert_pa_who packed_again_record "`d'" src/b.xlsx "`b'/as_saved.xlsx"
    _cert_pf_ask . "`d'/a" status dw_download_raw "`u'/one_cell.xlsx", to(src/c.xlsx)
    _cert_pf_ask . "`d'/b" status dw_download_raw "`u'/one_cell.xlsx", to(src/c.xlsx)
    _cert_pf_ask . "`d'/a" status dw_download_raw "`u'/as_saved.xlsx", to(src/c.xlsx) overwrite
    _cert_pa_by "`d'" src/c.xlsx "teams z"
    erase "`d'/b/01/raw/src/c.xlsx"
    _cert_pf_ask behind "`d'/b" status dw_download_raw "`u'/repackaged.xlsx", to(src/c.xlsx)
    _cert_pa_who behind_record "`d'" src/c.xlsx "`b'/as_saved.xlsx"
    _cert_rr_session "`d'" reviewer
    _cert_pf_ask reviewer "`d'/b" asdep dw_download_raw "`u'/repackaged.xlsx", to(src/b.xlsx)
    _cert_rr_session "`d'" producer

    quietly copy "`fix'/download/tables.zip" "`d'/teams/raw/src/t.zip"
    mata: _cert_put("`d'/a/.gitignore", `ignore' + "!01/raw/src/t/notes.txt" + char(10))
    _cert_pf_ask unzip_in_git "`d'/a" files dw_unzip "src/t.zip"
    mata: st_local("made", direxists("`d'/teams/raw/src/t") ? "true" : "false")
    global CERT_PS `"$CERT_PS"unzip_in_git_saved": `made', "'
    mata: _cert_put("`d'/a/.gitignore", `ignore')
    _cert_pf_ask unzip_by_its_place_here "`d'/a" files dw_unzip "`d'/a/01/raw/src/t.zip"

    local fetch "fetch(_cert_pf_source) request(y=1)"
    global CERT_CALLS 0
    global CERT_V 1
    _cert_pf_ask . "`d'/a" v dw_api_fetch mine, fetchkey(a) `fetch'
    foreach p in a/01 teams {
        erase "`d'/`p'/raw/_apis/mine/a.csv"
        erase "`d'/`p'/raw/_apis/mine/a.csv.provenance.json"
    }
    _cert_pf_ask only_on_z "`d'/a" v dw_use_fetch mine, fetchkey(a) request(y=1)
    global CERT_V 9
    _cert_pf_ask only_on_z_not_called "`d'/a" v dw_api_fetch mine, fetchkey(a) `fetch'
    global CERT_V 2
    _cert_pf_ask only_on_z_overwrite "`d'/a" v dw_api_fetch mine, fetchkey(a) `fetch' overwrite
    _cert_pf_ask only_on_z_replaced "`d'/a" v dw_api_fetch mine, fetchkey(a) `fetch' overwrite takeover
    _cert_ps_show only_on_z_teams "`d'/teams/raw/_apis/mine/a.csv"
    local kept : dir "`d'/z/raw/_apis/mine/_superseded" files "a__*.csv"
    local body `"$CERT_PS"only_on_z_kept": `: word count `kept''"'
    restore
    _cert_unset CERT_PS CERT_CALLS CERT_V dw_url_allowlist
    quietly dw_warnings, clear
    global rootFolder "`sroot'"
    global dw_records_dir "`srec'"
    global dw_verbose "`sv'"
    _cert_json, id(`id') body(`"{`body'}"')
end

* For places_sync, places_commit and places_publish: a project whose data Git
* ignores, a small file, and the codes of a call.
program define _cert_pg_start
    args clone files ignored
    mata: _cert_put("`clone'/.gitignore", subinstr("`ignored'", "|", char(10)))
    quietly _dw_shell, cmd(cd "`clone'" && git symbolic-ref HEAD refs/heads/work && git config user.name test && git config user.email test@example.org && git config commit.gpgsign false && git config core.autocrlf false && git add `files' && git commit -q -m start)
    if r(ok) != 1 error 498
end
program define _cert_pg_put
    args f v
    _dw_files mkdir "`=substr("`f'", 1, strrpos("`f'", "/") - 1)'"
    mata: _cert_put(st_local("f"), "id,v" + char(10) + "1,`v'" + char(10))
end
program define _cert_pg_codes
    args key v
    quietly dw_warnings, clear
    local codes "`r(warning_codes)' `r(note_codes)' `r(stop_codes)'"
    local codes : list uniq codes
    local codes : list sort codes
    if "`key'" == "." exit
    mata: st_local("j", _cert_pg_q(strtrim(st_local("v") + " " + st_local("codes"))))
    global CERT_PS `"$CERT_PS"`key'": `j', "'
end
program define _cert_pg_sync
    gettoken key 0 : 0
    gettoken root 0 : 0
    global rootFolder "`root'"
    quietly dw_warnings, clear
    capture noisily dw_sync_places `0'
    local v "stopped"
    if !_rc {
        local v = cond(r(n) == 0, "none", "")
        forvalues i = 1/`r(n)' {
            local v "`v'`=cond(`i' == 1, "", "; ")'`r(file`i')'|`r(status`i')'|`r(record`i')'|`r(made`i')'|`r(bytes`i')'"
        }
    }
    _cert_pg_codes `key' `"`v'"'
end
program define _cert_pg_commit
    gettoken key 0 : 0
    gettoken root 0 : 0
    global rootFolder "`root'"
    quietly dw_warnings, clear
    capture noisily dw_commit_manifests `0'
    local v "stopped"
    if !_rc {
        local v ""
        local w ""
        forvalues i = 1/`r(n)' {
            local v "`v'`=cond(`i' == 1, "", ", ")'`r(file`i')'"
        }
        forvalues i = 1/`r(n_left)' {
            local w "`w'`=cond(`i' == 1, "", ", ")'`r(left`i')'"
        }
        local v "`v'|`w'|`r(branch)'"
        local commit "`r(commit)'"
        quietly _dw_shell, cmd(git -C "`root'" rev-parse HEAD)
        local v "`v'|`=cond("`commit'" == "", "nothing", cond("`commit'" == "`r(out1)'", "committed", "another commit"))'"
    }
    _cert_pg_codes `key' `"`v'"'
end
program define _cert_pg_last
    args key root
    local s ""
    local i 0
    foreach c in "log -1 --format=%s" "show --format= --name-only HEAD" "diff --cached --name-only" {
        local ++i
        quietly _dw_shell, cmd(git -C "`root'" -c core.quotePath=false `c')
        mata: st_local("j", _cert_pg_joined())
        local s `"`s'`=cond(`i' == 1, "", ", ")'`j'"'
    }
    global CERT_PS `"$CERT_PS"`key'": [`s'], "'
end
mata:
string scalar _cert_pg_q(string scalar s)
{
    return(char(34) + subinstr(subinstr(s, char(92), char(92) + char(92)), char(34), char(92) + char(34)) + char(34))
}
string scalar _cert_pg_joined()
{
    string scalar s, x
    real scalar i
    s = ""
    for (i = 1; i <= st_numscalar("r(n)"); i++) {
        x = st_global("r(out" + strofreal(i) + ")")
        if (x != "") s = s + (s == "" ? "" : ", ") + x
    }
    return(_cert_pg_q(s))
}
end

program define case_places_sync
    local id places_sync
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'"
    local srec "$dw_records_dir"
    local sroot "$rootFolder"
    local sv "$dw_verbose"
    preserve
    _cert_rr_session "`d'" producer
    global dw_verbose "0"
    _cert_ps_clones "`d'"
    local ignore "01/**|!01/**/|!01/**/*.provenance.json|.dw_base/|"
    foreach k in a b {
        _cert_pg_start "`d'/`k'" "cso_project.yml .gitignore" "`ignore'"
    }
    global CERT_PS ""
    local ed "teams/wrk/ed"
    local t "`d'/`ed'/t.csv"
    global dw_z_available "0"
    _cert_ps_save . "`d'" a 1 "`ed'" t.csv ""
    _cert_pg_sync no_z "`d'/a" "`d'/`ed'"
    global dw_z_available "1"
    _cert_pg_sync late_plan "`d'/a" "`d'/`ed'", dryrun
    _cert_ps_show late_plan_z "`d'/z/wrk/ed/t.csv"
    _cert_pg_sync late "`d'/a" "`d'/`ed'"
    _cert_ps_show late_z "`d'/z/wrk/ed/t.csv"
    _cert_ps_show late_repo "`d'/a/01/wrk/ed/t.csv"
    _cert_pg_sync late_again "`d'/a" "`d'/a/01/wrk/ed"
    _cert_pg_put "`d'/z/wrk/ed/t.csv" 9
    _cert_pg_sync differs "`d'/a" "`d'/z/wrk/ed"
    _cert_pg_sync differs_folder_by_hand "`d'/a" "`d'/`ed'", byhand(teams)
    _cert_ps_show differs_z "`d'/z/wrk/ed/t.csv"
    _cert_pg_sync settled "`d'/a" "`t'", byhand(teams)
    _cert_ps_show settled_z "`d'/z/wrk/ed/t.csv"
    local kept : dir "`d'/z/wrk/ed/_superseded" files "t__*.csv"
    global CERT_PS `"$CERT_PS"settled_kept": `: word count `kept'', "'
    local src "`d'/teams/raw/src"
    _cert_pg_put "`src'/h.csv" 1
    _cert_pg_sync no_record "`d'/a" "`src'"
    _cert_ps_show no_record_repo "`d'/a/01/raw/src/h.csv"
    _cert_pg_sync by_hand "`d'/a" "`src'", byhand(teams)
    _cert_ps_show by_hand_repo "`d'/a/01/raw/src/h.csv"
    local r "`d'/a/01/raw/src/h.csv.provenance.json"
    mata: _cert_pg_names("`r'")
    global CERT_PS `"$CERT_PS"by_hand_names": "`names'", "'
    quietly _dw_json using "`r'", keys(format record_origin dw_mode sha256 metadata.placed_in metadata.bytes)
    global CERT_PS `"$CERT_PS"by_hand_says": "`r(v1)'|`r(v2)'|`r(v3)'|`r(v4)'|`inner'|`r(v5)'|`r(v6)'", "'
    mata: st_local("s", _cert_wholefile("`r'") == _cert_wholefile("`src'/h.csv.provenance.json") & _cert_wholefile("`r'") == _cert_wholefile("`d'/z/raw/src/h.csv.provenance.json") ? "true" : "false")
    global CERT_PS `"$CERT_PS"by_hand_same": `s', "'
    _cert_pg_put "`src'/h.csv" 2
    _cert_pg_sync new_version "`d'/a" "`src'/h.csv", byhand(teams)
    _cert_ps_show new_version_z "`d'/z/raw/src/h.csv"
    _cert_pg_sync other_clone "`d'/b" "`src'"
    _cert_ps_show other_clone_repo "`d'/b/01/raw/src/h.csv"
    _cert_pg_put "`src'/k.csv" 1
    _cert_pg_sync not_there "`d'/a" "`src'/k.csv", byhand(repo)
    _cert_pg_put "`d'/b/01/raw/src/k.csv" 2
    _cert_pg_sync never_read "`d'/b" "`d'/b/01/raw/src/k.csv", byhand(repo)
    _cert_ps_show never_read_teams "`src'/k.csv"
    _cert_pg_sync takeover "`d'/b" "`d'/b/01/raw/src/k.csv", byhand(repo) takeover
    _cert_ps_show takeover_teams "`src'/k.csv"
    erase "`t'"
    erase "`t'.provenance.json"
    _cert_pg_sync deleted "`d'/a" "`d'/`ed'"
    _cert_pg_sync deleted_named "`d'/a" "`t'"
    _cert_ps_show deleted_named_teams "`t'"
    foreach p in a/01 teams z {
        _cert_pg_put "`d'/`p'/raw/src/h.csv" 7
    }
    _cert_pg_sync changed "`d'/a" "`src'/h.csv"
    _cert_pg_sync changed_by_hand "`d'/a" "`src'/h.csv", byhand(teams)
    _cert_pg_put "`d'/teams/raw/nt/big.csv" 1
    _cert_pg_sync teams_home "`d'/a" "`d'/teams/raw/nt", byhand(teams)
    _cert_ps_show teams_home_repo "`d'/a/01/raw/nt/big.csv"
    _cert_ps_show teams_home_z "`d'/z/raw/nt/big.csv"
    _cert_pg_put "`d'/z/wrk/one/z.csv" 1
    _cert_pg_sync only_on_z "`d'/a" "`d'/z/wrk/one"
    local o "`d'/teams/wrk/old/o.csv"
    _cert_pg_put "`o'" 1
    quietly _dw_sha256 using "`o'"
    local sha = lower("`r(sha256)'")
    mata: _cert_put("`o'.provenance.json", subinstr(subinstr("{|  'path': 'C:/elsewhere/o.csv',|  'sha256': '`sha'',|  'note': 'café'|}|", "'", char(34)), "|", char(13) + char(10)))
    _cert_pg_sync old_record "`d'/a" "`d'/teams/wrk/old"
    _cert_ps_show old_record_repo "`d'/a/01/wrk/old/o.csv"
    mata: _cert_pg_text("`d'/a/01/wrk/old/o.csv.provenance.json", "`sha'")
    global CERT_PS `"$CERT_PS"old_record_text": [`text'], "'
    * A macro cannot hold the name of a file Office has open: Mata writes it.
    _cert_mkdirs "`d'/teams/raw/some"
    mata: _cert_put("`d'/teams/raw/some/~" + char(36) + "a.csv", "id,v" + char(10))
    foreach f in ".hidden.csv" "b.csv.tmp" "_superseded/c.csv" "sub/été 1.csv" "Real.csv" {
        _cert_pg_put "`d'/teams/raw/some/`f'" 1
    }
    _cert_pg_sync which_files "`d'/a" "`d'/teams/raw/some", dryrun
    _cert_mkdirs "`d'/teams/raw/empty"
    _cert_pg_sync empty "`d'/a" "`d'/teams/raw/empty"
    _cert_mkdirs "`d'/teams/raw/book"
    local b "`d'/teams/raw/book"
    quietly copy "$CERT_FIX/workbook/as_saved.xlsx" "`b'/b.xlsx"
    _cert_pg_sync . "`d'/a" "`b'", byhand(teams)
    quietly copy "$CERT_FIX/workbook/repackaged.xlsx" "`b'/b.xlsx", replace
    _cert_pg_sync packed_again "`d'/a" "`b'"
    quietly copy "$CERT_FIX/workbook/one_cell.xlsx" "`b'/b.xlsx", replace
    _cert_pg_sync one_cell "`d'/a" "`b'"
    _cert_pg_sync teams_home_colleague "`d'/b" "`d'/teams/raw/nt"
    mata: st_local("s", (fileexists("`d'/a/.dw_base/raw/nt/big.csv.sha256") ? "TRUE" : "FALSE") + " " + (fileexists("`d'/b/.dw_base/raw/nt/big.csv.sha256") ? "TRUE" : "FALSE"))
    global CERT_PS `"$CERT_PS"base_a_b": "`s'", "'
    _cert_pg_put "`d'/a/01/raw/nt/c.csv" 1
    _cert_pg_sync only_here "`d'/a" "`d'/teams/raw/nt"
    _cert_pg_sync only_here_named "`d'/a" "`d'/teams/raw/nt/c.csv"
    local m "`d'/`ed'/m.csv"
    _cert_ps_save . "`d'" a 1 "`ed'" m.csv ""
    _cert_pg_put "`m'" 5
    _cert_pg_sync takeover_saved "`d'/a" "`d'/a/01/wrk/ed/m.csv", byhand(repo) takeover
    _cert_ps_show takeover_saved_teams "`m'"
    mata: _cert_put("`m'.provenance.json", "{}" + char(10))
    _cert_pg_sync empty_record "`d'/a" "`m'"
    _cert_ps_show empty_record_teams "`m'"
    _cert_ps_save . "`d'" a 1 "`ed'" y.csv z
    global dw_z_available "0"
    _cert_pg_sync z_home_away "`d'/a" "`d'/`ed'/y.csv", byhand(teams)
    global dw_z_available "1"
    mata: _cert_put("`d'/a/.gitignore", ".dw_base/" + char(10))
    _cert_pg_put "`d'/teams/raw/git/g.csv" 1
    _cert_pg_sync in_git "`d'/a" "`d'/teams/raw/git"
    _cert_ps_show in_git_repo "`d'/a/01/raw/git/g.csv"
    _cert_pg_sync not_found "`d'/a" "`d'/teams/wrk/nowhere"
    _cert_pg_sync elsewhere "`d'/a" "`d'/records"
    _cert_pg_sync bad_by_hand "`d'/a" "`src'", byhand(home)
    global dw_mode "reviewer"
    _cert_pg_sync reviewer "`d'/a" "`src'"
    global dw_mode "producer"
    global teamsRawDataCanonical "`d'/gone/raw"
    _cert_pg_sync no_teams "`d'/a" "`d'/a/01/raw/src"
    _cert_pg_end `id' "`srec'" "`sroot'" "`sv'"
    restore
end
program define _cert_pg_end
    args id srec sroot sv
    local body = substr(`"$CERT_PS"', 1, strlen(`"$CERT_PS"') - 2)
    _cert_unset CERT_PS
    quietly dw_warnings, clear
    global rootFolder "`sroot'"
    global dw_records_dir "`srec'"
    global dw_verbose "`sv'"
    _cert_json, id(`id') body(`"{`body'}"')
end
mata:
/* The names in a record, and those of its metadata, in the file's order. */
void _cert_pg_names(string scalar f)
{
    string colvector L
    string scalar a, b, q
    real scalar i
    q = char(34)
    L = cat(f)
    a = b = ""
    for (i = 1; i <= rows(L); i++) {
        if (ustrregexm(L[i], "^  " + q + "([a-z0-9_]+)" + q)) a = a + (a == "" ? "" : ", ") + ustrregexs(1)
        else if (ustrregexm(L[i], "^    " + q + "([a-z0-9_]+)" + q) & strpos(a, "metadata")) b = b + (b == "" ? "" : ", ") + ustrregexs(1)
    }
    st_local("names", a)
    st_local("inner", b)
}
void _cert_pg_text(string scalar f, string scalar sha)
{
    string colvector L
    string scalar s
    real scalar i
    L = cat(f)
    s = ""
    for (i = 1; i <= rows(L); i++) s = s + (i == 1 ? "" : ", ") + _cert_pg_q(subinstr(L[i], sha, "<sha>"))
    st_local("text", s)
}
end

program define case_places_commit
    local id places_commit
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'"
    local srec "$dw_records_dir"
    local sroot "$rootFolder"
    local sv "$dw_verbose"
    preserve
    _cert_rr_session "`d'" producer
    global dw_verbose "0"
    _cert_ps_clones "`d'"
    local ignore "01/**|!01/**/|!01/**/*.provenance.json|.dw_base/|"
    foreach k in a b {
        _cert_pg_start "`d'/`k'" "cso_project.yml .gitignore" "`ignore'"
    }
    global CERT_PS ""
    local ed "teams/wrk/ed"
    _cert_pg_commit nothing_yet "`d'/a"
    _cert_ps_save . "`d'" a 1 "`ed'" t.csv ""
    _cert_pg_put "`d'/teams/raw/src/été 1.csv" 1
    _cert_pg_sync . "`d'/a" "`d'/teams/raw/src", byhand(teams)
    mata: _cert_put("`d'/a/notes.txt", "x" + char(10))
    quietly _dw_shell, cmd(git -C "`d'/a" add notes.txt)
    _cert_pg_commit plan "`d'/a", dryrun
    _cert_pg_last plan_last "`d'/a"
    _cert_pg_commit first "`d'/a"
    _cert_pg_last first_last "`d'/a"
    _cert_pg_commit again "`d'/a"
    _cert_ps_save . "`d'" a 2 "`ed'" t.csv ""
    quietly _dw_shell, cmd(git -C "`d'/a" add 01/wrk/ed/t.csv.provenance.json)
    _cert_pg_commit own_message "`d'/a", message(`"The second round: "v = 2""')
    _cert_pg_last own_message_last "`d'/a"
    _cert_ps_save . "`d'" a 1 "`ed'" u.csv ""
    _cert_ps_save . "`d'" a 1 "`ed'" w.csv ""
    local u "`d'/a/01/wrk/ed/u.csv.provenance.json"
    mata: _cert_put("`u'", subinstr(_cert_wholefile("`u'"), char(34) + "teams" + char(34) + ": " + char(34) + "copy", char(34) + "teams" + char(34) + ": " + char(34) + "failed"))
    _cert_pg_commit not_finished "`d'/a"
    mata: _cert_put("`u'", subinstr(_cert_wholefile("`u'"), char(34) + "teams" + char(34) + ": " + char(34) + "failed", char(34) + "teams" + char(34) + ": " + char(34) + "copy"))
    _cert_mkdirs "`d'/a/.git/hooks"
    mata: _cert_put("`d'/a/.git/hooks/pre-commit", "#!/bin/sh" + char(10) + "exit 1" + char(10))
    if c(os) != "Windows" quietly _dw_shell, cmd(chmod 755 "`d'/a/.git/hooks/pre-commit")
    _cert_pg_commit refused "`d'/a"
    _cert_pg_last refused_last "`d'/a"
    _cert_ps_save . "`d'" a 5 "`ed'" t.csv ""
    _cert_pg_commit refused_changed "`d'/a"
    _cert_pg_last refused_changed_last "`d'/a"
    erase "`d'/a/.git/hooks/pre-commit"
    quietly _dw_shell, cmd(git -C "`d'/a" rev-parse HEAD)
    mata: _cert_put("`d'/a/.git/MERGE_HEAD", "`r(out1)'" + char(10))
    _cert_pg_commit merging "`d'/a"
    _cert_pg_last merging_last "`d'/a"
    erase "`d'/a/.git/MERGE_HEAD"
    mata: _cert_put("`d'/a/01/wrk/ed/r.csv.provenance.json", subinstr("{'record_origin': 'read'}", "'", char(34)) + char(10))
    quietly _dw_shell, cmd(git -C "`d'/a" rm -q --cached 01/wrk/ed/w.csv.provenance.json)
    _cert_pg_commit read_and_taken_out "`d'/a", dryrun
    quietly _dw_shell, cmd(git -C "`d'/a" reset -q -- 01/wrk/ed/w.csv.provenance.json)
    erase "`d'/a/01/wrk/ed/r.csv.provenance.json"
    quietly _dw_shell, cmd(git -C "`d'/a" checkout -q -- 01/wrk/ed/t.csv.provenance.json)
    quietly _dw_shell, cmd(git -C "`d'/a" checkout -q --detach)
    _cert_pg_commit no_branch "`d'/a"
    quietly _dw_shell, cmd(git -C "`d'/a" checkout -q work)
    mata: _cert_put("`d'/a/.gitignore", subinstr("`ignore'01/wrk/**/*.provenance.json|", "|", char(10)))
    _cert_pg_commit kept_out "`d'/a"
    _cert_mkdirs "`d'/s/p"
    quietly _dw_shell, cmd(git -C "`d'/s" init -q)
    quietly copy "`d'/a/cso_project.yml" "`d'/s/p/cso_project.yml"
    _cert_pg_start "`d'/s" ".gitignore" "p/01/**|!p/01/**/|!p/01/**/*.provenance.json|.dw_base/|"
    _cert_ps_save . "`d'" s/p 1 "teams/wrk/sub" s.csv ""
    _cert_pg_commit subfolder "`d'/s/p"
    _cert_pg_last subfolder_last "`d'/s"
    global dw_mode "reviewer"
    _cert_pg_commit reviewer "`d'/a"
    global dw_mode "producer"
    mata: _cert_put("`d'/a/cso_project.yml", "schema: cso_project/1" + char(10))
    _cert_pg_commit no_places "`d'/a"
    _cert_pg_end `id' "`srec'" "`sroot'" "`sv'"
    restore
end

program define _cert_pg_publish
    args key d clone mode
    _cert_rr_session "`d'" `mode'
    global rootFolder "`d'/`clone'"
    quietly dw_warnings, clear
    capture noisily dw_publish "`d'/teams/wrk/ed/t.csv", indicator(ED_X) vintage(2026-12) sector(ed)
    local v = cond(_rc, "stopped", "decision: `r(decision)'")
    _cert_pg_codes `key' "`v'"
    capture confirm file "`d'/records/ed/publish/t.csv.json"
    if !_rc & "`mode'" == "publisher" {
        quietly _dw_json using "`d'/records/ed/publish/t.csv.json", keys(manifest.status manifest.branch manifest.commit)
        local s "`r(v1)'"
        local b "`r(v2)'"
        local c "`r(v3)'"
        quietly _dw_shell, cmd(git -C "`d'/`clone'" rev-parse HEAD)
        local head "`r(out1)'"
        global CERT_PS `"$CERT_PS"`key'_record": "`=cond("`s'" == "", "none", "`s'|`b'|" + cond("`c'" == "`head'", "this commit", "`c'"))'", "'
        mata: _cert_pg_line("`d'/records/ed/report_publisher.md", substr("`head'", 1, 8))
        global CERT_PS `"$CERT_PS"`key'_report": "`line'", "'
    }
    _cert_rr_session "`d'" producer
end
mata:
void _cert_pg_line(string scalar f, string scalar head)
{
    string colvector L
    real scalar i
    L = cat(f)
    st_local("line", "none")
    for (i = 1; i <= rows(L) - 2; i++) if (L[i] == "## Manifests in Git") st_local("line", subinstr(L[i + 2], head, "<commit>"))
}
end
program define _cert_pg_read
    args key d clone mode
    _cert_rr_session "`d'" `mode'
    global rootFolder "`d'/`clone'"
    quietly dw_warnings, clear
    capture noisily dw_use, filename("t.csv") path("`d'/teams/wrk/ed")
    local v = cond(_rc, "stopped", strofreal(v[1]))
    _cert_pg_codes `key' "`v'"
    _cert_rr_session "`d'" producer
end
program define _cert_pg_review
    args key d clone
    _cert_rr_session "`d'" reviewer
    _cert_mkdirs "`d'/sandbox/wrk/ed"
    global rootFolder "`d'/`clone'"
    clear
    quietly set obs 1
    quietly gen id = 1
    quietly gen v = 2
    quietly dw_warnings, clear
    capture noisily dw_save, filename("t.csv") path("`d'/sandbox/wrk/ed") idvars(id) overwrite
    local v = cond(_rc, "stopped", "saved")
    _cert_pg_codes `key' "`v'"
    _cert_rr_session "`d'" producer
end
program define case_places_publish
    local id places_publish
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'"
    local srec "$dw_records_dir"
    local sroot "$rootFolder"
    local sv "$dw_verbose"
    preserve
    _cert_rr_session "`d'" producer
    global dw_verbose "0"
    _cert_ps_clones "`d'"
    local ignore "01/**|!01/**/|!01/**/*.provenance.json|.dw_base/|"
    foreach k in a b {
        _cert_pg_start "`d'/`k'" "cso_project.yml .gitignore" "`ignore'"
    }
    global CERT_PS ""
    _cert_ps_save . "`d'" a 1 "teams/wrk/ed" t.csv ""
    _cert_pg_publish not_committed_producer "`d'" a producer
    _cert_pg_publish not_committed "`d'" a publisher
    _cert_pg_commit . "`d'/a"
    _cert_pg_publish committed_producer "`d'" a producer
    _cert_pg_publish committed "`d'" a publisher
    _cert_pg_publish other_branch "`d'" b publisher
    _cert_ps_save . "`d'" b 2 "teams/wrk/ed" t.csv takeover
    _cert_pg_publish newer_deposit "`d'" a publisher
    _cert_pg_read read_reviewer "`d'" a reviewer
    _cert_pg_read read_publisher "`d'" a publisher
    _cert_pg_read read_producer "`d'" a producer
    _cert_pg_read read_reviewer_b "`d'" b reviewer
    local r "`d'/a/01/wrk/ed/t.csv.provenance.json"
    mata: _cert_put("`r'", ustrregexra(_cert_wholefile("`r'"), char(34) + "user" + char(34) + ": " + char(34) + "[^" + char(34) + "]*" + char(34), char(34) + "user" + char(34) + ": " + char(34) + "another" + char(34)))
    _cert_pg_review review "`d'" a
    _cert_pg_review review_b "`d'" b
    mata: _cert_put("`d'/b/.gitignore", subinstr("`ignore'01/wrk/**/*.provenance.json|", "|", char(10)))
    _cert_pg_publish kept_out "`d'" b publisher
    _cert_ps_save . "`d'" a 3 "teams/wrk/ed" t.csv takeover
    _cert_pg_publish kept_out_old "`d'" b publisher
    _cert_pg_read kept_out_read "`d'" b reviewer
    * git's own folder is away, so git does not answer.
    local mv = cond(c(os) == "Windows", "attrib -h .git && ren .git .git_away", "mv .git .git_away")
    quietly _dw_shell, cmd(cd "`d'/b" && `mv')
    mata: _cert_put("`d'/b/.git", "gitdir: nowhere" + char(10))
    _cert_rr_session "`d'" publisher
    global rootFolder "`d'/b"
    quietly dw_warnings, clear
    capture noisily dw_publish "`d'/teams/wrk/ed/t.csv", indicator(ED_X) vintage(2026-12) sector(ed)
    _cert_pg_codes no_git "`=cond(_rc, "stopped", "decision: `r(decision)'")'"
    _cert_rr_session "`d'" producer
    erase "`d'/b/.git"
    local mv = cond(c(os) == "Windows", "ren .git_away .git", "mv .git_away .git")
    quietly _dw_shell, cmd(cd "`d'/b" && `mv')
    mata: _cert_put("`d'/b/cso_project.yml", "schema: cso_project/1" + char(10))
    _cert_pg_publish no_places "`d'" b publisher
    _cert_pg_end `id' "`srec'" "`sroot'" "`sv'"
    restore
end

* A path in any of the three places is the same file: see the notes of the case
* places_where.
program define _cert_where, rclass
    args at path original
    local o = cond("`original'" == "", "", "original(`original')")
    capture _dw_where `"`at'/`path'"', `o'
    if _rc {
        return local s "stop"
        exit
    }
    if !r(set) {
        return local s "as today"
        exit
    }
    local s `"`r(name)'|`r(home)'"'
    foreach k in repo teams z {
        local s `"`s'|`=subinstr(`"`r(`k')'"', "`at'", "", 1)'"'
    }
    return local s `"`s'"'
end
program define case_places_where
    local id places_where
    _cert_fresh `id'
    local at "`r(d)'"
    mata: _cert_rmtree("`at'")
    _cert_mkdirs "`at'"
    local srec "$dw_records_dir"
    local sroot "$rootFolder"
    _cert_rr_session "`at'" producer
    foreach p in repo/.git repo/sub run/final {
        _cert_mkdirs "`at'/`p'"
    }
    global teamsWrkData "`at'/run/final"
    global rootFolder "`at'/repo"
    local a "teams/wrk/ed/a.csv"
    _cert_where "`at'" "`a'"
    local body `""_no_places": "`r(s)'", "'
    _cert_where "`at'" "`a'" z
    local body `"`body'"_no_places_original": "`r(s)'", "'
    mata: _cert_put("`at'/repo/cso_project.yml", subinstr("schema: cso_project/1|places:|  default: repo|  repo_raw: 01/raw|  repo_wrk: 01/wrk|  raw/nt: teams|", "|", char(10)))
    preserve
    quietly import delimited using "$CERT_FIX/places_paths.csv", clear varnames(1) stringcols(_all) encoding("UTF-8") case(preserve)
    local N = _N
    forvalues i = 1/`N' {
        global dw_z_available = z[`i']
        local n = case[`i']
        local o = original[`i']
        mata: st_local("p", st_sdata(`i', "path"))
        _cert_where "`at'" `"`macval(p)'"' `o'
        local body `"`body'"`n'": "`r(s)'", "'
    }
    restore
    global dw_z_available "1"
    global rootFolder "`at'/repo/sub"
    _cert_where "`at'" "`a'"
    local body `"`body'"_root_below": "`r(s)'", "'
    local here `"`c(pwd)'"'
    quietly cd "`at'/repo"
    global rootFolder ""
    _cert_where "`at'" "`a'"
    quietly cd `"`here'"'
    local body `"`body'"_no_root": "`r(s)'""'
    global rootFolder "`sroot'"
    global dw_records_dir "`srec'"
    _cert_json, id(`id') body(`"{`body'}"')
end

* What this clone last had decides what a read and a save do: see the notes of
* the case places_base.
program define case_places_base
    local id places_base
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'"
    local body ""
    preserve
    quietly import delimited using "$CERT_FIX/places_decisions.csv", clear varnames(1) stringcols(_all)
    local N = _N
    forvalues i = 1/`N' {
        foreach v in case base local deposit {
            local x_`v' = `v'[`i']
            if "`v'" != "case" & "`x_`v''" == "-" local x_`v' ""
        }
        local cut = cond("`x_deposit'" == "?", "cutoff", "deposit(`x_deposit')")
        _dw_base decide, base(`x_base') local(`x_local') `cut'
        local body `"`body'"`x_case'": "`r(read)'|`r(save)'", "'
    }
    restore
    local a = "a" * 64
    local b = "b" * 64
    local n "wrk/ed/educação.csv"
    _dw_base key using "`d'/none.csv"
    local body `"`body'"_no_file": "`r(key)'", "'
    _dw_base get, root("`d'") name("`n'")
    local body `"`body'"_none": "`r(key)'", "'
    foreach k in b a {
        _dw_base set, root("`d'") name("`n'") key(``k'')
        _dw_base get, root("`d'") name("`n'")
        local s_`k' = cond("`r(key)'" == "``k''", "same", "another")
    }
    local body `"`body'"_kept": "`s_b'", "_replaced": "`s_a'", "'
    local f "`d'/.dw_base/`n'.sha256"
    mata: st_local("s", subinstr(_cert_wholefile(st_local("f")), char(10), "\n"))
    local body `"`body'"_file": "`s'", "'
    mata: _cert_put(st_local("f"), "abc" + char(10))
    _dw_base get, root("`d'") name("`n'")
    local body `"`body'"_broken": "`r(key)'", "'
    _dw_base key using "$CERT_FIX/indicators.csv"
    local k "`r(key)'"
    quietly _dw_sha256 using "$CERT_FIX/indicators.csv"
    local body `"`body'"_csv": "`=cond("`k'" == "`r(sha256)'", "sha256", "other")'", "'
    foreach w in as_saved repackaged one_cell {
        _dw_base key using "$CERT_FIX/workbook/`w'.xlsx"
        local w_`w' "`r(key)'"
    }
    local body `"`body'"_excel": "`=cond("`w_as_saved'" == "`w_repackaged'", "same key", "another key")'", "'
    local body `"`body'"_excel_changed": "`=cond("`w_as_saved'" == "`w_one_cell'", "same key", "another key")'""'
    _cert_json, id(`id') body(`"{`body'}"')
end

* Files that differ in their bytes and say the same (issue 679): see the notes
* of the case same_content.
program define _cert_sc_put
    args d name on_teams on_z
    copy "$CERT_FIX/workbook/`on_teams'.xlsx" "`d'/teams/raw/src/`name'", replace
    copy "$CERT_FIX/workbook/`on_z'.xlsx" "`d'/z/raw/src/`name'", replace
    capture erase "`d'/teams/raw/src/`name'.provenance.json"
    capture erase "`d'/z/raw/src/`name'.provenance.json"
end
program define _cert_sc_record
    args to sha content places user
    local c = cond("`content'" == "", "", `", "content_sha256": "`content'""')
    local s `"{"path": "raw/src", "user": "`user'", "sha256": "`sha'"`c', "places": {"repo": "manifest only", "teams": "original", "z": "`places'"}}"'
    mata: _cert_put(st_local("to") + ".provenance.json", st_local("s") + char(10))
end
program define case_same_content
    local id same_content
    _cert_fresh `id'
    local d "`r(d)'"
    local srec "$dw_records_dir"
    _cert_rr_session "`d'" producer
    local raw "`d'/teams/raw/src"
    local z "`d'/z/raw/src"
    local w "$CERT_FIX/workbook"
    quietly _dw_sha256 using "`w'/as_saved.xlsx"
    local sha "`r(sha256)'"
    local body ""
    foreach k in as_saved repackaged one_cell {
        _dw_content_sha256 using "`w'/`k'.xlsx"
        local c_`k' "`r(sha256)'"
        local body `"`body'"`k'": "`c_`k''", "'
    }
    mata: _cert_put("`d'/text.xlsx", "id,v" + char(10))
    _dw_content_sha256 using "`d'/text.xlsx"
    local body `"`body'"not_a_workbook": "`r(sha256)'""'
    foreach k in part_outside part_twice {
        _dw_content_sha256 using "`w'/`k'.xlsx"
        local body `"`body', "`k'": "`r(sha256)'""'
    }
    _cert_sc_put "`d'" a.xlsx repackaged as_saved
    _cert_sc_put "`d'" b.xlsx one_cell as_saved
    _cert_sc_put "`d'" c.xlsx one_cell one_cell
    _cert_sc_put "`d'" n.xlsx repackaged repackaged
    foreach f in a b c {
        local c = cond("`f'" == "c", "", "`c_as_saved'")
        _cert_sc_record "`raw'/`f'.xlsx" `sha' "`c'" copy ana
        _cert_sc_record "`z'/`f'.xlsx" `sha' "`c'" pending ana
    }
    _cert_rr_run dw_use, filename("`raw'/a.xlsx")
    local body `"`body', "repackaged_read": "`r(codes)'""'
    dw_verify_z "`raw'/a.xlsx", compare(sha256)
    local body `"`body', "repackaged_on_z": "`r(status)'""'
    dw_verify_z "`raw'/a.xlsx.provenance.json", compare(sha256)
    local body `"`body', "record_places": "`r(status)'""'
    _cert_rr_run dw_use, filename("`raw'/b.xlsx")
    local body `"`body', "changed_read": "`r(codes)'""'
    dw_verify_z "`raw'/b.xlsx", compare(sha256)
    local body `"`body', "changed_on_z": "`r(status)'""'
    _cert_rr_run dw_use, filename("`raw'/c.xlsx")
    local body `"`body', "changed_no_content": "`r(codes)'""'
    _cert_rr_run dw_use, filename("`raw'/n.xlsx")
    local body `"`body', "new_read": "`r(codes)'""'
    quietly _dw_json using "`raw'/n.xlsx.provenance.json", keys(content_sha256) any
    local body `"`body', "new_record": "`r(v1)'""'
    _cert_sc_record "`z'/a.xlsx" `sha' "`c_as_saved'" copy ben
    dw_verify_z "`raw'/a.xlsx.provenance.json", compare(sha256)
    local body `"`body', "record_user": "`r(status)'""'
    _cert_unset dw_mode dw_apis_allowed teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical teamsWrkData ///
        teamsWrkDataCanonical dwZDrive dw_z_available
    global dw_records_dir "`srec'"
    _cert_json, id(`id') body(`"{`body'}"')
end

program define case_read_records
    local id read_records
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _dw_current_user me, session
    global CERT_ME `"`me'"'
    local srec "$dw_records_dir"
    local keys "path format record_origin written_at user dw_mode sha256 bytes schema.rows schema.cols schema.columns[1] schema.columns[2] read_by read_with.toolkit"
    local raw "`d'/teams/raw/ed"
    local x ".provenance.json"
    _cert_rf_put "`raw'/a.csv" "id,v;x,1"
    _cert_rf_put "`d'/z/raw/ed/a.csv" "id,v;x,1"
    _cert_rf_put "`raw'/b.csv" "id,v;x,2"
    local other `"{"sha256": "`=64 * "0"'", "user": "ana"}"'
    _cert_rf_put "`raw'/e.csv" "id,v;x,3" `"`other'"'
    _cert_rf_put "`raw'/c.csv" "id,v;x,4"
    _cert_rf_put "`d'/elsewhere/o.csv" "id,v;x,5"
    _cert_rf_put "`raw'/g.csv" "id,v;x,6"
    _cert_rf_put "`raw'/h.csv" "id,v;x,7"
    _cert_rr_session "`d'" producer
    _cert_rr_run dw_use, filename("`raw'/a.csv")
    local body `""on_both": "`r(codes)'""'
    _cert_rr_values "`raw'/a.csv`x'" "`keys'"
    local body `"`body', "record": "`r(s)'""'
    mata: st_local("s", _cert_rr_fields("`raw'/a.csv`x'"))
    mata: st_local("same", _cert_bytes("`raw'/a.csv`x'") == _cert_bytes("`d'/z/raw/ed/a.csv`x'") ? "true" : "false")
    local body `"`body', "fields": [`s'], "same_on_z": `same'"'
    _cert_rr_run dw_use, filename("`raw'/b.csv") cols(v)
    local body `"`body', "some_columns": "`r(codes)'""'
    _cert_rr_values "`raw'/b.csv`x'" "`keys'"
    local body `"`body', "some_columns_record": "`r(s)'""'
    mata: _cert_rr_was = _cert_bytes("`raw'/a.csv`x'")
    _cert_rr_run dw_use, filename("`raw'/a.csv")
    mata: st_local("same", _cert_bytes("`raw'/a.csv`x'") == _cert_rr_was ? "true" : "false")
    local body `"`body', "again": "`r(codes)'", "again_left_alone": `same'"'
    _cert_rr_run dw_use, filename("`raw'/e.csv")
    mata: st_local("same", _cert_bytes("`raw'/e.csv`x'") == st_local("other") ? "true" : "false")
    local body `"`body', "other_content": "`r(codes)'", "other_content_left_alone": `same'"'
    _cert_rr_run dw_use, filename("`d'/elsewhere/o.csv")
    local body `"`body', "elsewhere": "`r(codes)'""'
    global dw_record_reads "0"
    _cert_rr_run dw_use, filename("`raw'/g.csv")
    local body `"`body', "turned_off": "`r(codes)'""'
    _cert_unset dw_record_reads dw_records_dir
    _cert_rr_run dw_use, filename("`raw'/h.csv")
    local body `"`body', "no_records_folder": "`r(codes)'""'
    _cert_rr_files "`d'" teams z elsewhere records
    local body `"`body', "files": [`r(s)']"'
    _cert_rr_session "`d'" producer
    mata: st_local("s", _cert_rr_text("`d'/records/ed/reads.yml"))
    mata: st_local("t", _cert_rr_text("`d'/records/ed/report_producer.md"))
    local body `"`body', "reads": [`s'], "report": [`t']"'
    _cert_rr_session "`d'" reviewer
    _cert_rr_run dw_use, filename("`d'/sandbox/raw/ed/c.csv")
    local body `"`body', "reviewer": "`r(codes)'""'
    _cert_rr_values "`d'/records/ed/read/c.csv.json" "`keys'"
    local body `"`body', "reviewer_record": "`r(s)'""'
    _cert_rr_run dw_use, filename("`d'/sandbox/raw/ed/a.csv")
    mata: st_local("t", _cert_rr_text("`d'/records/ed/report_reviewer.md", "## Files read"))
    local body `"`body', "reviewer_reads_a": "`r(codes)'", "reviewer_report": [`t']"'
    _cert_rr_session "`d'" publisher
    _cert_rr_run dw_use, filename("`raw'/a.csv")
    local body `"`body', "publisher": "`r(codes)'""'
    _cert_rr_run dw_publish "`raw'/a.csv", indicator(X) vintage(2026) sector(ed)
    mata: st_local("t", _cert_rr_text("`d'/records/ed/report_publisher.md", "## Files read"))
    mata: st_local("s", _cert_rr_text("`d'/records/ed/reads.yml"))
    local body `"`body', "publish": "`r(codes)'", "publisher_report": [`t'], "last_reads": [`s']"'
    _cert_rr_files "`d'" teams z records
    local body `"`body', "last_files": [`r(s)']"'
    _cert_rr_session "`d'" producer
    _cert_rf_put "`d'/teams/wrk/ed/s.csv" "id,v;x,8"
    _cert_rf_put "`d'/z/wrk/ed/s.csv" "id,v;x,8"
    _cert_rr_run dw_use, filename("`d'/teams/wrk/ed/s.csv")
    local s `""`r(codes)'""'
    clear
    quietly set obs 1
    quietly generate str1 id = "x"
    quietly generate byte v = 9
    _cert_rr_run dw_save, filename("s.csv") path("`d'/teams/wrk/ed") idvars(id) overwrite force
    local body `"`body', "then_saved": [`s', "`r(codes)'"]"'
    quietly _dw_json using "`d'/teams/wrk/ed/s.csv`x'", keys(record_origin user) any
    local body `"`body', "then_saved_record": [`=cond("`r(t1)'" == "", "true", "false")', `=cond("`r(v2)'" == "$CERT_ME", "true", "false")']"'
    _cert_rf_put "`d'/z/wrk/ed/s.csv" "id,v;x,10"
    _cert_rr_run dw_use, filename("`d'/teams/wrk/ed/s.csv")
    local s "`r(codes)'"
    mata: st_local("t", ustrregexm(_cert_wholefile("`d'/records/ed/reads.yml"), char(34) + "wrk/ed/s.csv" + char(34) + ": [{]z: " + char(34) + "([^" + char(34) + "]*)") ? ustrregexs(1) : "?")
    local body `"`body', "then_z_differs": ["`s'", "`t'"]"'
    _cert_unset dw_mode dw_apis_allowed teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical dwZDrive dw_z_available CERT_ME
    global dw_records_dir "`srec'"
    _cert_json, id(`id') body(`"{`body'}"')
end

program define case_unzip
    local id unzip
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _dw_current_user me, session
    global CERT_ME `"`me'"'
    local srec "$dw_records_dir"
    local fix = subinstr("$CERT_FIX", "\", "/", .)
    if !regexm("`fix'", "^(/|[A-Za-z]:)") local fix = subinstr(c(pwd), "\", "/", .) + "/`fix'"
    local site = "file://" + cond(substr("`fix'", 1, 1) == "/", "", "/") + "`fix'/download"
    local here "`d'/teams/raw/src/tables"
    local x ".provenance.json"
    _cert_rr_session "`d'" producer
    global dw_url_allowlist `""^file://""'
    quietly dw_download_raw "`site'/tables.zip", to("src/tables.zip")
    _cert_rr_run dw_unzip "src/tables.zip"
    local body `""first": ["`r(codes)'"`r(rows)']"'
    _cert_rr_files "`d'" teams z
    local body `"`body', "first_files": [`r(s)']"'
    _cert_rr_values "`here'/data/population.csv`x'" "path format user dw_mode vintage sha256 metadata.zip metadata.zip_sha256 metadata.zip_member metadata.bytes metadata.url metadata.fetched_at"
    mata: st_local("s", _cert_rr_fields("`here'/data/population.csv`x'"))
    local body `"`body', "record": "`r(s)'", "record_fields": [`s']"'
    _cert_rr_manifest "`here'/unzip_manifest.json"
    mata: st_local("s", _cert_rr_fields("`here'/unzip_manifest.json"))
    local body `"`body', "manifest": [`r(s)'], "manifest_fields": [`s']"'
    mata: _cert_rr_was = _cert_bytes("`here'/notes.txt`x'") + _cert_bytes("`here'/unzip_manifest.json")
    _cert_rr_run dw_unzip "src/tables.zip"
    mata: st_local("same", _cert_bytes("`here'/notes.txt`x'") + _cert_bytes("`here'/unzip_manifest.json") == _cert_rr_was ? "true" : "false")
    local body `"`body', "again": ["`r(codes)'"`r(rows)'], "again_left_alone": `same'"'
    _cert_rr_run dw_download_raw "`site'/tables_new.zip", to("src/tables.zip")
    local s `""`r(codes)'""'
    _cert_rr_run dw_download_raw "`site'/tables_new.zip", to("src/tables.zip") overwrite
    local body `"`body', "new_zip": [`s', "`r(codes)'"]"'
    _cert_rr_run dw_unzip "src/tables.zip"
    local body `"`body', "new_zip_files": ["`r(codes)'"`r(rows)']"'
    _cert_rr_run dw_unzip "src/tables.zip", files("extra.csv")
    local body `"`body', "one_file": ["`r(codes)'"`r(rows)']"'
    _cert_rr_run dw_unzip "src/tables.zip", overwrite
    local body `"`body', "replaced": ["`r(codes)'"`r(rows)']"'
    _cert_rr_manifest "`here'/unzip_manifest.json"
    local body `"`body', "replaced_manifest": [`r(s)']"'
    _cert_rr_files "`d'" teams/raw/src/tables z/raw/src/tables
    local body `"`body', "replaced_files": [`r(s)']"'
    quietly dw_download_raw "`site'/tables_damaged.zip", to("src/damaged.zip")
    _cert_rf_put "`d'/teams/raw/src/a.csv" "id,v;x,1"
    _cert_rr_run dw_unzip "src/damaged.zip"
    local s `""`r(codes)'""'
    _cert_rr_run dw_unzip "src/tables.zip", files("none.csv")
    local s `"`s', "`r(codes)'""'
    foreach f in src/a.csv src/none.zip ../a.zip {
        _cert_rr_run dw_unzip "`f'"
        local s `"`s', "`r(codes)'""'
    }
    mata: st_local("none", direxists("`d'/teams/raw/src/damaged") ? "false" : "true")
    local body `"`body', "refused": [`s'], "nothing_saved": `none'"'
    _cert_rr_run dw_use, filename("`here'/data/population.csv")
    local body `"`body', "read": "`r(codes)'", "read_value": `=v[1]'"'
    _cert_rr_session "`d'" reviewer
    _cert_rr_run dw_unzip "src/tables.zip"
    local body `"`body', "reviewer": ["`r(codes)'"`r(rows)']"'
    _cert_rr_run dw_unzip "src/tables.zip", overwrite
    local body `"`body', "reviewer_overwrites": ["`r(codes)'"`r(rows)']"'
    _cert_rr_files "`d'" sandbox
    local body `"`body', "reviewer_files": [`r(s)']"'
    _cert_rr_manifest "`d'/sandbox/raw/src/tables/unzip_manifest.json"
    local body `"`body', "reviewer_manifest": [`r(s)']"'
    _cert_rr_session "`d'" publisher
    _cert_rr_run dw_unzip "src/tables.zip"
    local body `"`body', "publisher": ["`r(codes)'"`r(rows)']"'
    _cert_unset dw_mode dw_apis_allowed teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical dwZDrive dw_z_available dw_url_allowlist CERT_ME
    global dw_records_dir "`srec'"
    _cert_json, id(`id') body(`"{`body'}"')
end

* The zip that dw_unzip extracts, listed as a file that was read: see the notes
* of the case unzip_reads. _cert_ur_reads: the entries of reads.yml, and what it
* says of the zip on Z:.
mata:
string scalar _cert_ur_lines(string scalar f, string scalar start, real scalar skip)
{
    string colvector L
    string scalar s, t, q
    real scalar i
    q = char(34)
    if (strpos(_cert_bytes(f), char(13))) _error(3498, "a carriage return in " + f)
    L = cat(f)
    s = ""
    for (i = skip + 1; i <= rows(L); i++) {
        if (start != "") if (substr(L[i], 1, strlen(start)) != start) continue
        t = subinstr(L[i], st_global("CERT_ME"), "<user>")
        t = ustrregexra(t, "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z", "<time>")
        t = ustrregexra(t, q + "([0-9a-f]{8})[0-9a-f]{56}" + q, q + "$1" + q)
        s = s + (s == "" ? "" : ", ") + _cert_rz_q(t)
    }
    return(s)
}
string scalar _cert_ur_z(string scalar f)
{
    string colvector L
    real scalar i
    L = cat(f)
    for (i = 1; i <= rows(L); i++) if (strpos(L[i], "tables.zip")) if (ustrregexm(L[i], "(z: [^,]*),")) return(_cert_rz_q(ustrregexs(1)))
    return(_cert_rz_q("?"))
}
end
program define _cert_ur_reads, rclass
    args d
    mata: st_local("s", _cert_ur_lines("`d'/records/src/reads.yml", "", 3))
    mata: st_local("z", _cert_ur_z("`d'/records/src/reads.yml"))
    return local s `"`s'"'
    return local z `"`z'"'
end
program define _cert_ur_use, rclass
    args f
    _cert_rr_run dw_use, filename("`f'/raw/src/tables/data/population.csv")
    return local codes "`r(codes)'"
end
program define case_unzip_reads
    local id unzip_reads
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _dw_current_user me, session
    global CERT_ME `"`me'"'
    local srec "$dw_records_dir"
    local x ".provenance.json"
    local zip "`d'/teams/raw/src/tables.zip"
    local z_zip "`d'/z/raw/src/tables.zip"
    local csv "`d'/teams/raw/src/tables/data/population.csv"
    _cert_rr_session "`d'" producer
    quietly copy "$CERT_FIX/download/tables.zip" "`zip'"
    quietly copy "$CERT_FIX/download/tables.zip" "`z_zip'"
    _cert_rr_run dw_unzip "src/tables.zip"
    local body `""unzip": "`r(codes)'""'
    _cert_rr_values "`zip'`x'" "path format record_origin user dw_mode sha256 bytes schema read_by note"
    mata: st_local("f", _cert_rr_fields("`zip'`x'"))
    mata: st_local("same", _cert_bytes("`zip'`x'") == _cert_bytes("`z_zip'`x'") ? "true" : "false")
    local body `"`body', "record": "`r(s)'", "record_fields": [`f'], "same_on_z": `same'"'
    _cert_ur_reads "`d'"
    local body `"`body', "reads": [`r(s)']"'
    mata: _cert_rr_was = _cert_bytes("`zip'`x'")
    _cert_rr_run dw_unzip "src/tables.zip"
    mata: st_local("same", _cert_bytes("`zip'`x'") == _cert_rr_was ? "true" : "false")
    local body `"`body', "again": "`r(codes)'", "again_left_alone": `same'"'
    foreach step in use changed put_back {
        if "`step'" == "changed" _cert_rf_put "`csv'" "id,v;x,9"
        if "`step'" == "put_back" _cert_rf_put "`csv'" "id,v;x,1"
        _cert_ur_use "`d'/teams"
        local codes "`r(codes)'"
        _cert_ur_reads "`d'"
        local body `"`body', "`step'": "`codes'", "`step'_reads": [`r(s)']"'
    }
    mata: st_local("s", _cert_ur_lines("`d'/records/src/report_producer.md", "| raw/", 0))
    local body `"`body', "report": [`s']"'
    _cert_rr_session "`d'" reviewer
    _cert_ur_use "`d'/sandbox"
    local codes "`r(codes)'"
    _cert_ur_reads "`d'"
    local body `"`body', "reviewer_use": "`codes'", "reviewer_use_reads": [`r(s)']"'
    _cert_rr_run dw_unzip "src/tables.zip"
    local body `"`body', "reviewer_unzip": "`r(codes)'""'
    _cert_ur_use "`d'/sandbox"
    local codes "`r(codes)'"
    _cert_ur_reads "`d'"
    local body `"`body', "reviewer_then_use": "`codes'", "reviewer_reads": [`r(s)']"'
    mata: st_local("s", _cert_ur_lines("`d'/records/src/report_reviewer.md", "| raw/", 0))
    local body `"`body', "reviewer_report": [`s']"'
    erase "`z_zip'"
    erase "`z_zip'`x'"
    foreach step in not_on_z filled {
        if "`step'" == "filled" global dw_fill_z "all"
        _cert_rr_run dw_unzip "src/tables.zip"
        local codes "`r(codes)'"
        _cert_ur_reads "`d'"
        local body `"`body', "`step'": ["`codes'", `r(z)']"'
    }
    mata: st_local("there", fileexists("`z_zip'") ? "true" : "false")
    local body `"`body', "filled_there": `there'"'
    _cert_unset dw_fill_z
    _cert_rr_session "`d'" publisher
    _cert_ur_use "`d'/teams"
    local body `"`body', "publisher_use": "`r(codes)'""'
    _cert_rr_session "`d'" producer
    quietly copy "$CERT_FIX/download/tables_new.zip" "`d'/teams/raw/src/other.zip"
    quietly copy "$CERT_FIX/download/tables_new.zip" "`d'/teams/raw/src/off.zip"
    local other `"{"sha256": "`=64 * "0"'", "user": "ana"}"'
    mata: _cert_put("`d'/teams/raw/src/other.zip`x'", st_local("other"))
    _cert_rr_run dw_unzip "src/other.zip"
    local body `"`body', "other_content": "`r(codes)'""'
    global dw_record_reads "0"
    _cert_rr_run dw_unzip "src/off.zip"
    mata: st_local("there", fileexists("`d'/teams/raw/src/off.zip`x'") ? "record" : "no record")
    local body `"`body', "turned_off": ["`r(codes)'", "`there'"]"'
    _cert_unset dw_record_reads
    _cert_ur_reads "`d'"
    local body `"`body', "last_reads": [`r(s)']"'
    _cert_unset dw_mode dw_apis_allowed teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical dwZDrive dw_z_available CERT_ME
    global dw_records_dir "`srec'"
    _cert_json, id(`id') body(`"{`body'}"')
end

* The age of the frozen fetches behind a file to publish (#603): see the case's notes.
program define case_publish_fetch_age
    local id publish_fetch_age
    _cert_fresh `id'
    local w "`r(d)'"
    mata: _cert_rmtree("`w'")
    _cert_aged "`w'/teams/raw"
    local old "`r(sha_old)'"
    local new "`r(sha_new)'"
    local a "`w'/teams/wrk/s1"
    _cert_mkdirs "`a'"
    local nl = char(10)
    local zeros = substr("0" * 64, 1, 64)
    local hand `"{"file": "hand.xlsx", "sha256": "`zeros'"}"'
    * the bytes of old.csv, in the other places a copy can be
    local apis "`w'/teams/raw/_apis/csv"
    local gone "gone__20251101T000000Z__aaaaaaaa.csv"
    foreach to in _superseded sub {
        _cert_mkdirs "`apis'/`to'"
        local to = cond("`to'" == "sub", "sub/deep.csv", "_superseded/`gone'")
        copy "`apis'/old.csv" "`apis'/`to'"
        copy "`apis'/old.csv.provenance.json" "`apis'/`to'.provenance.json"
    }
    foreach f in a b c d e {
        mata: _cert_put("`a'/`f'.csv", "id,v`nl'`f',1`nl'")
        quietly _dw_sha256 using "`a'/`f'.csv"
        local meta ""
        if "`f'" == "a" local meta `""inputs": [{"file": "old.csv", "sha256": "`old'"}, {"file": "new.csv", "sha256": "`new'"}, `hand']"'
        if inlist("`f'", "b", "e") local meta `""inputs": [`hand']"'
        if "`f'" == "d" local meta `""inputs": [{"file": "`gone'", "sha256": "`old'"}, {"file": "deep.csv", "sha256": "`old'"}]"'
        local t `"{"user": "ana", "sha256": "`r(sha256)'", "metadata": {`meta'}}"'
        mata: _cert_put("`a'/`f'.csv.provenance.json", st_local("t"))
    }
    global teamsWrkData "`w'/teams/wrk"
    global teamsWrkDataCanonical "`w'/teams/wrk"
    global teamsRawData "`w'/teams/raw"
    global teamsRawDataCanonical "`w'/teams/raw"
    global teamsFolderCanonical "`w'/teams"
    global dw_records_dir "`w'/records"
    _cert_unset dwZDrive dw_z_available
    local body ""
    foreach s in defaults limit accept_one accept_other accept_both none_among no_inputs elsewhere no_folder {
        if "`s'" == "limit" global dw_fetch_max_age "csv 365"
        if "`s'" == "no_folder" global teamsRawDataCanonical "`w'/teams/not_there"
        local f = cond("`s'" == "none_among", "b", cond("`s'" == "no_inputs", "c", cond("`s'" == "elsewhere", "d", cond("`s'" == "no_folder", "e", "a"))))
        local o ""
        if "`s'" == "accept_one" local o "acknowledge(FETCH_OLD)"
        if "`s'" == "accept_other" local o "acknowledge(PUBLISH_FILE_MISSING)"
        if "`s'" == "accept_both" local o "acknowledge(FETCH_OLD FETCH_DATES_MIXED)"
        foreach m in publisher producer {
            _cert_pub_step "`a'/`f'.csv" `m' "`o'"
            local `m' "`r(codes)'"
        }
        local body `"`body'"`s'": ["`publisher'", "`producer'"], "'
    }
    quietly _dw_json using "`w'/records/s1/publish/a.csv.json", keys(decision inputs_named fetches acknowledged ///
        fetches[1].api fetches[1].fetch_key fetches[1].age_days fetches[2].api fetches[2].fetch_key fetches[2].age_days ///
        acknowledged[1].code acknowledged[2].code)
    local rec `"{"decision": "`r(v1)'", "inputs_named": `r(v2)', "fetches": ["`r(v5)'/`r(v6)' `r(v7)'", "`r(v8)'/`r(v9)' `r(v10)'"], "acknowledged": ["`r(v11)'", "`r(v12)'"]}"'
    if "`r(v3)' `r(v4)'" != "2 2" local rec `""`r(v3)' `r(v4)'""'
    mata: st_local("lines", _cert_age_lines("`w'/records/s1/report_publisher.md"))
    quietly dw_warnings, clear
    _cert_unset dw_mode teamsWrkData teamsWrkDataCanonical teamsRawData teamsRawDataCanonical teamsFolderCanonical dw_records_dir dw_fetch_max_age
    _cert_json, id(`id') body(`"{`body'"record": `rec', "report": [`lines']}"')
end
mata:
string scalar _cert_age_lines(string scalar f)
{
    string colvector L
    string scalar out, t
    real scalar i, on
    L = cat(f)
    out = ""
    on = 0
    for (i = 1; i <= rows(L); i++) {
        if (L[i] == "## Frozen fetches behind the files") on = 1
        if (L[i] == "## Submitted") on = 0
        if (!on) continue
        t = ustrregexra(L[i], "[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9:]+Z)?", "DATE")
        t = ustrregexra(t, "Accepted by .*, DATE", "Accepted by (who), DATE")
        out = out + (out == "" ? "" : ", ") + char(34) + t + char(34)
    }
    return(out)
}
string scalar _cert_text(string scalar f)
{
    real scalar fh
    string scalar s
    fh = fopen(f, "r")
    s = fread(fh, 10000)
    fclose(fh)
    return(s)
}
end

* Warnings with a code (#602): see the case's notes.
program define case_warning_codes
    local id warning_codes
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    _cert_mkdirs "`d'/_apis/csv"
    _cert_mkdirs "`d'/run"
    local nl = char(10)
    mata: _cert_put("`d'/_apis/csv/bare.csv", "a`nl'1`nl'")
    _cert_unset dw_mode teamsRawData teamsRawDataCanonical dw_apis_allowed
    clear
    quietly set obs 1
    gen byte a = 1
    quietly dw_save, filename(kept.csv) path("`d'/_apis/csv") idvars(a)
    global CSO_RUN_DIR "`d'/run"
    quietly dw_warnings, clear
    global teamsRawData "`d'"
    global teamsRawDataCanonical "`d'"
    global dw_mode "reviewer"
    global dw_apis_allowed "FALSE"
    dw_api_fetch csv, fetchkey(bare)
    local empty = `"`r(warning1_fetched_at)'`r(warning1_fetched_by)'`r(warning1_fetched_with)'"' == "" & r(n_warnings) == 1
    dw_api_fetch csv, fetchkey(kept)
    local silent = r(n_warnings) == 0 & r(n_notes) == 0
    foreach m in producer reviewer {
        global dw_mode "`m'"
        _dw_warn FETCH_NEW, fn(dw_api_fetch) message("New.") why("w") fix("f") path("`d'/_apis/csv/kept.csv")
    }
    quietly _dw_sha256 using "`d'/_apis/csv/kept.csv"
    local sha "`r(sha256)'"
    * In the order they came: a warning, a note, a warning.
    foreach k in code level mode language {
        local s_`k' `""${DW_WARN1_`k'}", "${DW_WARN2_`k'}", "${DW_WARN3_`k'}""'
    }
    dw_warnings, clear
    local by "`r(note1_fetched_by)'"
    local with = "`r(note1_fetched_with)'" == "Stata"
    local hash = "`r(note1_sha256)'" == "`sha'" & "`sha'" != ""
    local own = "`r(warning1_language)'`r(note1_language)'`r(warning2_language)'" == "StataStataStata"
    dw_warnings
    local left = r(n_warnings) + r(n_notes)
    local fields ""
    mata: st_local("nl", strofreal(rows(cat("`d'/run/warnings.jsonl"))))
    mata: st_local("fields", _cert_keys(cat("`d'/run/warnings.jsonl")[1]))
    _cert_unset dw_mode teamsRawData teamsRawDataCanonical dw_apis_allowed CSO_RUN_DIR
    _cert_flags no_record_who_empty `empty' recorded_with_is_own `with' hash_matches `hash' language_is_own `own' with_record_silent `silent'
    _cert_json, id(`id') body(`"{"codes": [`s_code'], "levels": [`s_level'], "modes": [`s_mode'], "recorded_by": "`by'", `r(s)', "file_lines": `nl', "file_fields": [`fields'], "after_clear": `left'}"')
end

* A file k,v with one row.
program define _cert_kv
    args f v
    local nl = char(10)
    mata: _cert_put("`f'", "k,v`nl'x,`v'`nl'")
end

* The codes of the input and output commands (#602): see the case's notes.
* The calls of analysis_warning_codes on the data in memory, each on its own copy.
program define _cert_awc
    args d country value target
    tempfile x
    quietly save "`x'"
    quietly dw_aggregate_data_v2, value(value) weight(w) by(INDICATOR) countryid(`country')
    use "`x'", clear
    quietly dw_apply_time_window, startyear(2015) endyear(2023)
    use "`x'", clear
    quietly dw_nestweight value, by(s) weight(w)
    quietly dw_generate_markdown_report "`d'/x.csv", country(REF_AREA) year(TIME_PERIOD) ///
        indicator(INDICATOR) value(`value') outputpath("`d'")
    use "`x'", clear
    quietly dw_aggregate_groupings, value(value) weight(w) by(INDICATOR TIME_PERIOD)
    quietly cso_toolkit_check `target'
    use "`x'", clear
end

program define case_analysis_warning_codes
    local id analysis_warning_codes
    _cert_fresh `id'
    local d "`r(d)'"
    local c = 40 * "c"
    _cert_release, dir(`d') ref(`c') lines(`"is_latest,unicef_root_code,unicef_aggregate_code,country_iso3,native_aggregate_name,native_country_name,unicef_country_name"' `"True,G,R1,AAA,,,"' ///
        `"True,G,R1,BBB,,,"')
    _cert_vfolders "`d'/f" R=v0.9.1 python=v0.9.1 stata=v0.9.0
    global dw_grouping_ref "`c'"
    global dw_mode "reviewer"
    global dw_apis_allowed "FALSE"
    global teamsRawDataCanonical "`d'"
    global teamsRawData "`d'"
    global dw_frozen_root "`d'/_frozen"
    global dw_verbose "0"
    clear
    quietly set obs 3
    quietly gen REF_AREA = word("AAA AAA CCC", _n)
    quietly gen TIME_PERIOD = 2020
    quietly gen INDICATOR = "X"
    quietly gen double value = _n
    quietly gen double w = 1
    quietly gen s = cond(_n == 2, "", cond(_n == 1, "a", "b"))
    quietly export delimited using "`d'/x.csv", replace
    quietly dw_warnings, clear
    _cert_awc "`d'" ISO nope v0.10.0
    local n = 0$DW_WARN_N
    foreach k in code function level file {
        local j_`k' ""
    }
    forvalues i = 1/`n' {
        local c = cond(`i' > 1, ", ", "")
        foreach k in code function level {
            local j_`k' `"`j_`k''`c'"${DW_WARN`i'_`k'}""'
        }
        local j_file "`j_file'`c'`=cond(`"${DW_WARN`i'_path}"' == "", "false", "true")'"
    }
    quietly dw_warnings, clear
    mata: _cert_rmtree("`d'/f/python")
    mata: _cert_rmtree("`d'/f/R")
    quietly keep in 1
    _cert_awc "`d'" REF_AREA value v0.9.0
    local silent = 0$DW_WARN_N == 0
    quietly dw_warnings, clear
    _cert_unset dw_mode dw_apis_allowed dwFunct dw_verbose dw_grouping_ref teamsRawDataCanonical teamsRawData dw_frozen_root
    _cert_flags clean_calls_silent `silent'
    _cert_json, id(`id') body(`"{"codes": [`j_code'], "functions": [`j_function'], "levels": [`j_level'], "about_a_file": [`j_file'], `r(s)'}"')
end

* One stop of stop_codes: the number it must end with, then the command.
program define _cert_stops
    gettoken was cmd : 0
    global CERT_STOPS = $CERT_STOPS + 1
    tempfile lf
    capture log close _cert_stop
    quietly log using `"`lf'"', text replace name(_cert_stop)
    capture noisily `cmd'
    local rc = _rc
    quietly log close _cert_stop
    global CERT_SAME = $CERT_SAME & `rc' == `was'
    local code "${DW_WARN${CERT_STOPS}_code}"
    mata: st_local("said", strofreal(strpos(invtokens(cat(st_local("lf"))'), "] " + st_local("code") + ": ") > 0))
    global CERT_SAID = $CERT_SAID & "`code'" != "" & `said'
end

program define case_stop_codes
    local id stop_codes
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    foreach r in teams sandbox {
        _cert_mkdirs "`d'/`r'"
    }
    local names dw_mode dw_apis_allowed teamsRawData teamsRawDataCanonical teamsWrkData teamsFolder teamsWrkDataCanonical teamsFolderCanonical dw_frozen_root dwZDrive dw_z_available
    foreach g of local names {
        local s_`g' `"${`g'}"'
        global `g' ""
    }
    local e = 40 * "e"
    local nl = char(10)
    mata: _cert_put("`d'/a.xyz", "a")
    _cert_kv "`d'/teams/in.csv" 1
    _cert_kv "`d'/one.csv" 1
    _cert_release, dir(`d') ref(`e') lines(`"k,v"' `"x,1"')
    import delimited using "`d'/one.csv", clear varnames(1) case(preserve)
    quietly save "`d'/one.dta"
    quietly dw_save, filename(there.csv) path("`d'") idvars(k)
    quietly dw_warnings, clear
    global CERT_STOPS 0
    global CERT_SAME 1
    global CERT_SAID 1
    _cert_stops 198 dw_api_fetch csv, cachekey(x)
    _cert_stops 601 dw_use, filename("`d'/none.csv")
    _cert_stops 198 dw_use, filename("`d'/a.xyz")
    quietly use "`d'/one.dta", clear
    quietly expand 2
    _cert_stops 459 dw_isid k
    quietly use "`d'/one.dta", clear
    _cert_stops 602 dw_save, filename(there.csv) path("`d'") idvars(k)
    global dw_mode "producer"
    global dw_apis_allowed "TRUE"
    global teamsRawData "`d'/raw"
    global teamsRawDataCanonical "`d'/raw"
    _cert_stops 631 dw_api_fetch csv, fetchkey(x) url("http://127.0.0.1:9/a.csv")
    global dw_mode "reviewer"
    global dw_apis_allowed "FALSE"
    global teamsWrkData "`d'/sandbox"
    global teamsFolder "`d'/sandbox"
    global teamsWrkDataCanonical "`d'/teams"
    global teamsFolderCanonical "`d'/teams"
    global dw_frozen_root "`d'/_frozen"
    quietly use "`d'/one.dta", clear
    _cert_stops 459 dw_save, filename(out.csv) path("`d'/teams") idvars(k)
    _cert_stops 459 dw_require_no_api
    quietly dw_stage "`d'/teams/in.csv"
    local staged `"`r(path)'"'
    _cert_kv "`staged'" 2
    _cert_stops 459 dw_stage "`staged'"
    erase "`staged'.staged.json"
    _cert_stops 601 dw_stage "`staged'"
    mata: _cert_put("`d'/_frozen/raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/`e'/country_region.csv", "k" + char(10))
    _cert_stops 459 dw_groupings, ref(`e')
    local n = 0$DW_WARN_N
    foreach k in code function file {
        local j_`k' ""
    }
    local stops 1
    forvalues i = 1/`n' {
        local c = cond(`i' > 1, ", ", "")
        foreach k in code function {
            local j_`k' `"`j_`k''`c'"${DW_WARN`i'_`k'}""'
        }
        local j_file "`j_file'`c'`=cond(`"${DW_WARN`i'_path}"' == "", "false", "true")'"
        local stops = `stops' & "${DW_WARN`i'_level}" == "stop"
    }
    quietly dw_warnings, clear
    foreach g of local names {
        global `g' ""
    }
    quietly dw_compare, current("`d'/one.dta") reference("`d'/none.dta") idvars(k)
    local first ""
    forvalues i = 1/`=0$DW_WARN_N' {
        local first `"`first'`=cond(`i' > 1, ", ", "")'"${DW_WARN`i'_code}""'
    }
    quietly dw_warnings, clear
    foreach g of local names {
        global `g' `"`s_`g''"'
    }
    _cert_flags all_stops `stops' code_in_the_message $CERT_SAID same_errors_as_before $CERT_SAME
    _cert_json, id(`id') body(`"{"codes": [`j_code'], "functions": [`j_function'], "about_a_file": [`j_file'], `r(s)', "first_deposit": [`first']}"')
    macro drop CERT_STOPS CERT_SAME CERT_SAID
end

program define case_io_warning_codes
    local id io_warning_codes
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree("`d'")
    foreach r in teams z sandbox {
        _cert_mkdirs "`d'/`r'"
    }
    local names dw_mode teamsWrkData teamsFolder teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_records_dir
    foreach g in `names' projectFolder {
        local s_`g' `"${`g'}"'
        global `g' ""
    }
    quietly dw_warnings, clear
    _cert_kv "`d'/one.csv" 1
    import delimited using "`d'/one.csv", clear varnames(1) case(preserve)
    quietly save "`d'/one.dta"
    quietly save "`d'/same.dta"
    quietly drop in 1
    quietly save "`d'/none.dta", emptyok
    mata: _cert_put("`d'/two.csv", "k,v" + char(10) + "x,1" + char(10) + "x,1" + char(10))
    mata: _cert_put("`d'/right.csv", "k,w" + char(10) + "x,2" + char(10))
    quietly dw_compare, current("`d'/none.dta") reference("`d'/one.dta") idvars(k)
    quietly dw_compare, current("`d'/one.dta") reference("`d'/none.dta") idvars(k)
    import delimited using "`d'/two.csv", clear varnames(1) case(preserve)
    quietly dw_merge 1:1 k using "`d'/right.csv"
    import delimited using "`d'/one.csv", clear varnames(1) case(preserve)
    quietly dw_save, filename(out.csv) path("`d'") idvars(k) inputs(a.csv aaa)
    quietly dw_provenance_read "`d'/out.csv", saving("`d'/prev") replace
    quietly replace v = 2
    quietly dw_save, filename(out.csv) path("`d'") idvars(k) inputs(a.csv aaa) overwrite
    quietly dw_provenance_diff, current("`d'/out.csv") previous("`d'/prev")
    foreach r in teams z {
        _cert_kv "`d'/`r'/staged.csv" 1
    }
    global dw_mode "reviewer"
    global teamsWrkData "`d'/sandbox"
    global teamsFolder "`d'/sandbox"
    global teamsWrkDataCanonical "`d'/teams"
    global teamsFolderCanonical "`d'/teams"
    global dwZDrive "`d'/z"
    global dw_z_available "1"
    quietly dw_stage "`d'/teams/staged.csv"
    local staged `"`r(path)'"'
    foreach r in teams z {
        _cert_kv "`d'/`r'/staged.csv" 100
    }
    quietly dw_stage "`staged'"
    _cert_kv "`d'/sandbox/only.csv" 1
    quietly dw_use, filename("`d'/sandbox/only.csv")
    _cert_kv "`d'/teams/copies.csv" 1
    _cert_kv "`d'/z/copies.csv" 100
    quietly dw_use, filename("`d'/teams/copies.csv")
    foreach r in teams z {
        _cert_kv "`d'/`r'/saved.csv" 1
    }
    global dw_records_dir "records"
    import delimited using "`d'/one.csv", clear varnames(1) case(preserve)
    quietly dw_save, filename(saved.csv) path("`d'/sandbox") idvars(k)
    local n = 0$DW_WARN_N
    foreach k in code function level file {
        local j_`k' ""
    }
    forvalues i = 1/`n' {
        local c = cond(`i' > 1, ", ", "")
        foreach k in code function level {
            local j_`k' `"`j_`k''`c'"${DW_WARN`i'_`k'}""'
        }
        local j_file "`j_file'`c'`=cond(`"${DW_WARN`i'_path}"' == "", "false", "true")'"
    }
    quietly dw_warnings, clear
    quietly dw_compare, current("`d'/same.dta") reference("`d'/one.dta") idvars(k)
    import delimited using "`d'/one.csv", clear varnames(1) case(preserve)
    * dw_merge reads its file with dw_use: a reviewer would be told it is a local one.
    global dw_mode "producer"
    quietly dw_merge 1:1 k using "`d'/right.csv"
    global dw_mode "reviewer"
    quietly dw_use, filename("`d'/teams/saved.csv")
    local silent = 0$DW_WARN_N == 0
    quietly dw_warnings, clear
    foreach g in `names' projectFolder {
        global `g' `"`s_`g''"'
    }
    _cert_flags clean_calls_silent `silent'
    _cert_json, id(`id') body(`"{"codes": [`j_code'], "functions": [`j_function'], "levels": [`j_level'], "about_a_file": [`j_file'], `r(s)'}"')
end

* The keys of a flat JSON object written on one line, as a JSON array's body.
mata:
string scalar _cert_keys(string scalar line)
{
    string scalar s, out, q
    q = char(34)
    s = line
    out = ""
    while (ustrregexm(s, "[{,]" + q + "([a-z0-9_]+)" + q + ":(null|true|false|[0-9]+|" + q + "([^" + q + "\\\\]|\\\\.)*" + q + ")")) {
        out = out + (out == "" ? "" : ", ") + q + ustrregexs(1) + q
        s = usubstr(s, ustrpos(s, ustrregexs(0)) + ustrlen(ustrregexs(0)), .)
    }
    return(out)
}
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
        local k = fetch_key[1]
        local e = ext[1]
        local s = size_bytes[1]
        local f = fetched_at[1]
        local fj = cond(`"`f'"' == "", "null", `""`f'""')
        quietly dw_api_fetch `a', fetchkey(`k') ext(`e')
        local rb = cond(_N == 1, "true", "false")
        local row `"{"api": "`a'", "fetch_key": "`k'", "ext": "`e'", "size_bytes": `s', "fetched_at": `fj', "reads_back": `rb'}"'
        local all = cond(`"`all'"' == "", `"`row'"', `"`all', `row'"')
    }
    dw_api_inventory wb
    local wb ""
    forvalues i = 1/`=_N' {
        local wb = cond(`"`wb'"' == "", `""`=fetch_key[`i']'""', `"`wb', "`=fetch_key[`i']'""')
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
        if "`call'" == "latest" dw_pop, source(wb)
        if "`call'" == "year_2020" dw_pop, source(wb) year(2020)
        if "`call'" == "years_2019_2022" dw_pop, source(wb) year(2019 2022)
        if "`call'" == "countries_aaa_ccc" dw_pop, source(wb) countries(AAA CCC)
        if "`call'" == "bbb_2021" dw_pop, source(wb) countries(BBB) year(2021)
        quietly gen strL call = "`call'"
        order call
        if !`first' quietly append using `all'
        quietly save `all', replace
        local first 0
    }
    _cert_unset teamsRawDataCanonical teamsRawData dw_mode dw_apis_allowed
    _cert_export `id'
end

program define case_pop_un
    local id pop_un
    _cert_fresh `id'
    local d "`r(d)'"
    _cert_mkdirs "`d'/_apis/csv"
    _cert_mkdirs "`d'/_apis/un_wpp"
    foreach f in total total_by_sex age_2023 age_2025 {
        copy "$CERT_FIX/un_population_`f'.csv" "`d'/_apis/csv/un_population_`f'.csv", replace
    }
    copy "$CERT_FIX/un_population_scenarios.csv" "`d'/_apis/un_wpp/un_population_scenarios.csv", replace
    global teamsRawDataCanonical "`d'"
    global teamsRawData "`d'"
    global dw_mode "reviewer"
    global dw_apis_allowed "FALSE"
    local both type(estimate projection)
    local c_default        ""
    local c_projection     "year(2025) type(projection)"
    local c_series         "year(2021/2025) `both' countries(AAA)"
    local c_sex            "source(un) year(2023) sex(F M _T) countries(AAA BBB)"
    local c_age            "source(un) year(2023) age(0-4 15-49 65+ 100+ 5)"
    local c_age_projection "source(un) year(2023 2025) `both' age(6-11) sex(F) countries(CCC BBB)"
    local c_scenarios      "source(un) year(2023 2025) `both' scenario(high medium accelerated_abr_decline_recovery)"
    local c_scenario_sex   "source(un) year(2024) type(projection) scenario(low) sex(F M) countries(AAA)"
    local body ""
    foreach k in default projection series sex age age_projection scenarios scenario_sex {
        quietly dw_warnings, clear
        quietly dw_pop, `c_`k''
        local def ""
        foreach w in `r(defaults)' {
            local def = `"`def'`=cond(`"`def'"' == "", "", ", ")'"`w'""'
        }
        mata: _cert_cells()
        quietly dw_warnings, clear
        local codes ""
        local said ""
        foreach t in note warning {
            forvalues i = 1/`=r(n_`t's)' {
                local c "`r(`t'`i'_code)'"
                if substr("`c'", 1, 4) != "POP_" continue
                local codes "`codes' `c'"
                if "`c'" != "POP_SOURCE_DEFAULT" local said `"`said' `"`r(`t'`i'_message)'"'"'
            }
        }
        local codes : list sort codes
        local said : list sort said
        local sj ""
        foreach w of local said {
            if `"`sj'"' != "" local sj `"`sj', "'
            local sj `"`sj'"`w'""'
        }
        local cj ""
        foreach w of local codes {
            local cj = `"`cj'`=cond(`"`cj'"' == "", "", ", ")'"`w'""'
        }
        local body = `"`body'"`k'": {"cells": $CERT_CELLS, "codes": [`cj'], "said": [`sj'], "defaults": [`def']}, "'
    }
    local s_needs_projection "year(2025)"
    local s_past_projection  "year(2022) type(projection)"
    local s_no_year          "type(projection)"
    local s_scenario_alone   "scenario(medium)"
    local s_scenario_unknown "year(2025) type(projection) scenario(middle)"
    local s_scenario_age     "year(2025) type(projection) scenario(high) age(5)"
    local s_wb_age           "source(wb) age(5)"
    local s_wb_projection    "source(wb) year(2025) type(projection)"
    local s_un_indicator     "indicator(SP.POP.TOTL)"
    local s_un_year          "year(2200)"
    local s_age_wrong        "age(5-200)"
    local s_sex_wrong        "sex(X)"
    local s_type_wrong       "type(actual)"
    local s_source_wrong     "source(who)"
    local st ""
    foreach k in needs_projection past_projection no_year scenario_alone scenario_unknown scenario_age wb_age wb_projection un_indicator un_year age_wrong sex_wrong type_wrong source_wrong {
        _cert_refused, id(`id'_`k') cmd(dw_pop, `s_`k'')
        local st = `"`st'`=cond(`"`st'"' == "", "", ", ")'"`k'": `r(s)'"'
    }
    _cert_unset teamsRawDataCanonical teamsRawData dw_mode dw_apis_allowed
    _cert_json, id(`id') body(`"{`body'"stops": {`st'}}"')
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
    * An empty r(report) is no macro in r(): no publisher's session, no report.
    foreach n in submission_id status response_body idempotent decision codes report {
        if `: list n in have' | ("`n'" == "report" & "`r(report)'" == "") local names = cond(`"`names'"' == "", `""`n'""', `"`names', "`n'""')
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
    local utc = ustrregexm("`r(v8)'", "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")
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

* dw_use refuses the region release file (#552). An empty allowlist: a URL
* the rule misses stops there, unfetched. The messages are read from the
* try log one line at a time; each phrase sought fits on a line.
program define case_use_region_release_url
    local id use_region_release_url
    local cf = regexr("$CERT_FIX", "/fixtures/?$", "/cases") + "/`id'.json"
    mata: _cert_urls = _cert_json_strlist(st_local("cf"), "urls")
    mata: st_local("nurl", strofreal(rows(_cert_urls)))
    global dw_url_allowlist ""
    local rs ""
    local others 1
    forvalues i = 1/`nurl' {
        mata: st_local("u", _cert_urls[`i'])
        _cert_try, id(`id') cmd(dw_use, filename("`u'")) find(The region release file is read with)
        local found = r(found)
        if `i' == 1 local env = r(rc) != 0 & r(envelope)
        local b = cond(`found', "true", "false")
        local rs = cond("`rs'" == "", "`b'", "`rs', `b'")
        if !`found' {
            _cert_try, id(`id') cmd(dw_use, filename("`u'")) find(URL not in the dw_url_allowlist global)
            if !r(found) local others 0
        }
    }
    mata: st_local("u", _cert_urls[1])
    local sha ""
    if ustrregexm(`"`u'"', "[0-9a-f]{40}") local sha = ustrregexs(0)
    _cert_try, id(`id') cmd(dw_use, filename("`u'")) find(Fix: dw_groupings, ref(`sha'))
    local fix = r(found) & "`sha'" != ""
    _cert_flags envelope `env' fix_names_commit `fix' others_reach_allowlist `others'
    _cert_json, id(`id') body(`"{"refused": [`rs'], `r(s)'}"')
end

* ---- Vendoring (cso_toolkit_check ... cso_toolkit_update) ------------------
*
* As driver_python.py: each case builds the upstream repository from the
* case's `upstream` (git) and consumer folders holding 00_functions/, then
* reads everything through toolkitsource(): no network. certify.py runs
* Stata with USERNAME=certify, so pulled_by is certify (Stata cannot set an
* environment variable). The case file is read with _dw_json's parser.

mata:
string scalar _cert_vq(string scalar s)
{
    return(char(34) + s + char(34))
}
string scalar _cert_vtmp()
{
    return(subinstr(st_tempfilename(), char(92), "/"))
}
// A JSON string literal: backslash, quote and control characters escaped.
string scalar _cert_vjs(string scalar s)
{
    string scalar t
    t = subinstr(s, char(92), char(92) + char(92))
    t = subinstr(t, char(34), char(92) + char(34))
    t = subinstr(t, char(10), char(92) + "n")
    t = subinstr(t, char(13), char(92) + "r")
    t = subinstr(t, char(9), char(92) + "t")
    // a backtick or quote next to the JSON quotes would read as a compound quote
    t = subinstr(t, char(96), char(92) + "u0060")
    t = subinstr(t, char(39), char(92) + "u0027")
    return(char(34) + t + char(34))
}
// An r() scalar; . when it is not there.
real scalar _cert_vnum(string scalar name)
{
    real matrix v
    v = st_numscalar(name)
    return(rows(v) ? v : .)
}
string scalar _cert_vb(real scalar x)
{
    return(x >= . ? "null" : (x ? "true" : "false"))
}
string scalar _cert_vjoin(string vector v, string scalar sep)
{
    string scalar out
    real scalar i
    out = ""
    for (i = 1; i <= length(v); i++) out = out + (i > 1 ? sep : "") + v[i]
    return(out)
}
string scalar _cert_vdict(string vector k, string vector v)
{
    string rowvector p
    real scalar i
    p = J(1, 0, "")
    for (i = 1; i <= length(k); i++) p = p, _cert_vjs(k[i]) + ": " + v[i]
    return("{" + _cert_vjoin(p, ", ") + "}")
}
string scalar _cert_vlist(string vector v)
{
    return("[" + _cert_vjoin(v, ", ") + "]")
}
// The header of a report, the time of the review as <time>.
string rowvector _cert_head(string scalar f)
{
    string colvector L
    real scalar i
    L = cat(f)
    L = select(L, substr(L, 1, 2) :== "> ")
    for (i = 1; i <= rows(L); i++) {
        if (strpos(L[i], "Reviewed by")) L[i] = ustrregexra(L[i], ", [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$", ", <time>")
    }
    return(L')
}
// The summary report without its header, its date and its user.
string rowvector _cert_sumbody(string scalar f)
{
    string scalar s
    string rowvector L
    s = subinstr(_cert_nohead(_cert_wholefile(f)), char(10) + char(10), char(10) + char(1) + char(10))
    s = subinstr(s, char(10) + char(10), char(10) + char(1) + char(10))
    L = tokens(s, char(10))
    L = select(L, L :!= char(10))
    L = subinstr(L, char(1), "")
    return(select(L, (substr(L, 1, 19) :!= "- **Date and Time**") :& (substr(L, 1, 10) :!= "- **User**")))
}
string scalar _cert_vstrs(string vector v)
{
    string rowvector p
    real scalar i
    p = J(1, 0, "")
    for (i = 1; i <= length(v); i++) p = p, _cert_vjs(v[i])
    return(_cert_vlist(p))
}
string rowvector _cert_vsplit(string scalar s, string scalar sep)
{
    string rowvector out
    string scalar t
    real scalar i
    out = J(1, 0, "")
    t = s
    while ((i = strpos(t, sep)) > 0) {
        out = out, substr(t, 1, i - 1)
        t = substr(t, i + strlen(sep), .)
    }
    return((out, t))
}
// Run a command line; stdout bytes in out; 1 on success.
real scalar _cert_vsh(string scalar cmd, string scalar out)
{
    string scalar o, e, st, s
    real scalar i
    o = _cert_vtmp()
    e = _cert_vtmp()
    st = _cert_vtmp()
    // a shell that left no status file did not start: try twice more
    for (i = 1; i <= 3; i++) {
        stata("quietly shell set GIT_TERMINAL_PROMPT=0&& " + cmd + " >" + _cert_vq(o) + " 2>" +
            _cert_vq(e) + " && echo __OK__>" + _cert_vq(st) + " || echo __FAIL__>" + _cert_vq(st))
        if (fileexists(st)) break
    }
    out = (fileexists(o) ? _cert_bytes(o) : "")
    s = (fileexists(st) ? _cert_bytes(st) : "")
    if (!strpos(s, "__OK__") & fileexists(e)) errprintf("%s\n", _cert_bytes(e))
    return(strpos(s, "__OK__") > 0)
}
string scalar _cert_vstrip(string scalar s)
{
    return(ustrregexra(ustrregexra(s, "^\s+", ""), "\s+$", ""))
}
// driver_python.py's _git(): the certify identity, output stripped; stops on failure.
string scalar _cert_vgit(string scalar d, string scalar args)
{
    string scalar out
    if (!_cert_vsh("git -C " + _cert_vq(d) + " -c user.name=certify -c user.email=certify@example.org" +
        " -c core.autocrlf=false -c tag.gpgsign=false -c commit.gpgsign=false " + args, out)) {
        errprintf("git %s failed in %s\n", args, d)
        exit(459)
    }
    return(_cert_vstrip(out))
}
void _cert_vmk(string scalar p)
{
    string rowvector parts
    string scalar acc
    real scalar i
    parts = _cert_vsplit(p, "/")
    acc = ""
    for (i = 1; i <= cols(parts); i++) {
        acc = (i == 1 ? parts[1] : acc + "/" + parts[i])
        if (parts[i] == "" | (i == 1 & strpos(parts[1], ":"))) continue
        if (!direxists(acc)) (void) _mkdir(acc)
    }
}
void _cert_vput(string scalar d, string scalar rel, string scalar text)
{
    string scalar f
    f = d + "/" + rel
    _cert_vmk(substr(f, 1, strrpos(f, "/") - 1))
    _cert_put(f, text)
}
// The bytes of a file at a commit (git cat-file blob), exactly.
string scalar _cert_vblob(string scalar d, string scalar spec)
{
    string scalar out
    if (!_cert_vsh("git -C " + _cert_vq(d) + " cat-file blob " + spec, out)) {
        errprintf("no blob %s\n", spec)
        exit(459)
    }
    return(out)
}
string scalar _cert_vget(string scalar k)
{
    external transmorphic _cert_vA
    return(asarray(_cert_vA, k)[2])
}
// The keys under prefix (an object's members), sorted.
string colvector _cert_vmembers(string scalar prefix)
{
    external transmorphic _cert_vA
    string colvector K, out
    real scalar i
    K = asarray_keys(_cert_vA)
    out = J(0, 1, "")
    for (i = 1; i <= rows(K); i++) {
        if (substr(K[i], 1, strlen(prefix)) == prefix & strlen(K[i]) > strlen(prefix)) {
            out = out \ substr(K[i], strlen(prefix) + 1, .)
        }
    }
    return(rows(out) ? sort(out, 1) : out)
}
string scalar _cert_vupstream(string scalar d)
{
    string scalar up, tag, pre
    string colvector w
    real scalar n, k, i, nd
    up = d + "/upstream"
    _cert_vmk(up)
    (void) _cert_vgit(up, "init --quiet")
    n = strtoreal(_cert_vget("upstream"))
    for (k = 1; k <= n; k++) {
        pre = "upstream[" + strofreal(k) + "]"
        tag = _cert_vget(pre + ".tag")
        w = _cert_vmembers(pre + ".write.")
        for (i = 1; i <= rows(w); i++) _cert_vput(up, w[i], _cert_vget(pre + ".write." + w[i]))
        nd = strtoreal(_cert_vget(pre + ".delete"))
        for (i = 1; i <= nd; i++) unlink(up + "/" + _cert_vget(pre + ".delete[" + strofreal(i) + "]"))
        (void) _cert_vgit(up, "add -A")
        (void) _cert_vgit(up, "commit --quiet -m " + tag)
        if (_cert_vget(pre + ".annotated") == "true") (void) _cert_vgit(up, "tag -a " + tag + " -m " + tag)
        else (void) _cert_vgit(up, "tag " + tag)
    }
    return(up)
}
// driver_python.py's _vendor_consumer(): 00_functions/ at from_tag (files a
// list), edited files, the manifest, one commit; $dwFunct points at it.
string scalar _cert_vconsumer(string scalar up, string scalar d, string scalar name)
{
    string scalar fd, sha, f
    string colvector e
    real scalar n, i
    fd = d + "/" + name + "/00_functions"
    _cert_vmk(fd)
    sha = _cert_vgit(up, "rev-list -n 1 " + _cert_vget("consumer.from_tag"))
    n = strtoreal(_cert_vget("consumer.files"))
    for (i = 1; i <= n; i++) {
        f = _cert_vget("consumer.files[" + strofreal(i) + "]")
        _cert_put(fd + "/" + f, _cert_vblob(up, sha + ":" + (substr(f, -3, 3) == ".py" ? "python/src/" : "r/R/") + f))
    }
    e = _cert_vmembers("consumer.edited.")
    for (i = 1; i <= rows(e); i++) _cert_vput(fd, e[i], _cert_vget("consumer.edited." + e[i]))
    _cert_vput(fd, ".toolkit_manifest.yml", _cert_vget("consumer.manifest"))
    (void) _cert_vgit(d + "/" + name, "init --quiet")
    (void) _cert_vgit(d + "/" + name, "add -A")
    (void) _cert_vgit(d + "/" + name, "commit --quiet -m vendor")
    st_global("dwFunct", fd)
    return(fd)
}
// The package-folder consumer (files a mapping, a .gitignore; copy = 0
// leaves the cso_toolkit/ copy out).
string scalar _cert_vpkgconsumer(string scalar up, string scalar d, string scalar name,
                                 string scalar manifest, real scalar copy)
{
    string scalar fd, sha
    string colvector f, e
    real scalar i
    fd = d + "/" + name + "/00_functions"
    _cert_vmk(fd)
    sha = _cert_vgit(up, "rev-list -n 1 " + _cert_vget("consumer.from_tag"))
    f = _cert_vmembers("consumer.files.")
    for (i = 1; i <= rows(f); i++) {
        if (copy | substr(f[i], 1, 12) != "cso_toolkit/") {
            _cert_vput(fd, f[i], _cert_vblob(up, sha + ":" + _cert_vget("consumer.files." + f[i])))
        }
    }
    e = _cert_vmembers("consumer.edited.")
    for (i = 1; i <= rows(e); i++) {
        if (copy | substr(e[i], 1, 12) != "cso_toolkit/") _cert_vput(fd, e[i], _cert_vget("consumer.edited." + e[i]))
    }
    _cert_vput(fd, ".toolkit_manifest.yml", manifest)
    _cert_vput(d + "/" + name, ".gitignore", _cert_vget("consumer.gitignore"))
    (void) _cert_vgit(d + "/" + name, "init --quiet")
    (void) _cert_vgit(d + "/" + name, "add -A")
    (void) _cert_vgit(d + "/" + name, "commit --quiet -m vendor")
    st_global("dwFunct", fd)
    return(fd)
}
string colvector _cert_vwalk(string scalar root, string scalar rel)
{
    string colvector F, D, out
    string scalar b
    real scalar i
    b = (rel == "" ? root : root + "/" + rel)
    F = dir(b, "files", "*")
    D = dir(b, "dirs", "*")
    out = J(0, 1, "")
    for (i = 1; i <= rows(F); i++) out = out \ (rel == "" ? F[i] : rel + "/" + F[i])
    for (i = 1; i <= rows(D); i++) out = out \ _cert_vwalk(root, rel == "" ? D[i] : rel + "/" + D[i])
    return(rows(out) ? sort(out, 1) : out)
}
// Every file and its bytes: equal snapshots mean nothing was written.
string scalar _cert_vsnap(string scalar fd)
{
    string colvector F
    string scalar s
    real scalar i
    F = _cert_vwalk(fd, "")
    s = ""
    for (i = 1; i <= rows(F); i++) s = s + F[i] + char(0) + _cert_bytes(fd + "/" + F[i]) + char(0)
    return(s)
}
string scalar _cert_vsha(string scalar f)
{
    stata("quietly _dw_sha256 using " + _cert_vq(f))
    return(st_global("r(sha256)"))
}
// {file: sha256} of every file (top = 1: only the folder's own files), the
// manifest left out.
string scalar _cert_vhashes(string scalar fd, real scalar top)
{
    string colvector F
    string rowvector k, v
    real scalar i
    F = (top ? sort(dir(fd, "files", "*"), 1) : _cert_vwalk(fd, ""))
    k = J(1, 0, "")
    v = J(1, 0, "")
    for (i = 1; i <= rows(F); i++) {
        if (F[i] == ".toolkit_manifest.yml") continue
        k = k, F[i]
        v = v, _cert_vjs(_cert_vsha(fd + "/" + F[i]))
    }
    return(_cert_vdict(k, v))
}
// The frame in r(): {file: column} (empty -> null when nulls).
string scalar _cert_vfr(string scalar col, real scalar nulls)
{
    string rowvector k, v
    string scalar x
    real scalar n, i
    n = _cert_vnum("r(n)")
    k = J(1, 0, "")
    v = J(1, 0, "")
    for (i = 1; i <= n; i++) {
        k = k, st_global("r(file" + strofreal(i) + ")")
        x = st_global("r(" + col + strofreal(i) + ")")
        v = v, (nulls & x == "" ? "null" : _cert_vjs(x))
    }
    return(_cert_vdict(k, v))
}
string rowvector _cert_vcol(string scalar col)
{
    string rowvector v
    real scalar n, i
    n = _cert_vnum("r(n)")
    v = J(1, 0, "")
    for (i = 1; i <= n; i++) v = v, st_global("r(" + col + strofreal(i) + ")")
    return(v)
}
// The first line of each warning in r() that contains text.
string scalar _cert_vwarned(string scalar text)
{
    string rowvector v
    string scalar w
    real scalar n, i
    n = _cert_vnum("r(nwarnings)")
    v = J(1, 0, "")
    if (n >= .) n = 0
    for (i = 1; i <= n; i++) {
        w = st_global("r(warning" + strofreal(i) + ")")
        if (strpos(w, text)) v = v, _cert_vsplit(w, char(10))[1]
    }
    return(_cert_vstrs(v))
}
// A manifest's lines, the tag's commit and today's date as placeholders.
string scalar _cert_vmanifest(string scalar fd, string scalar sha)
{
    string rowvector L
    string scalar today
    real scalar i
    today = st_global("CERT_TODAY")
    L = _cert_vsplit(_cert_bytes(fd + "/.toolkit_manifest.yml"), char(10))
    for (i = 1; i <= cols(L); i++) {
        if (L[i] == "pulled_commit: " + _cert_vq(sha)) L[i] = "pulled_commit: " + _cert_vq("<the tag's commit>")
        else if (L[i] == "pulled_date: " + _cert_vq(today)) L[i] = "pulled_date: " + _cert_vq("<today>")
    }
    if (cols(L)) if (L[cols(L)] == "") L = (cols(L) > 1 ? L[1..cols(L) - 1] : J(1, 0, ""))
    return(_cert_vstrs(L))
}
// driver_python.py's norm() of vendor_update_command: hashes, dates and
// paths as placeholders, the text's lines.
string rowvector _cert_vnorm(string scalar text, string scalar sha, string scalar repo)
{
    string scalar t
    string rowvector L
    t = subinstr(text, sha, "<the tag's commit>")
    t = subinstr(t, substr(sha, 1, 7), "<sha7>")
    t = subinstr(t, _cert_vgit(repo, "rev-parse --absolute-git-dir"), "<git-dir>")
    t = subinstr(t, _cert_vgit(repo, "rev-parse --show-toplevel"), "<repo>")
    t = subinstr(t, "pulled_date: " + _cert_vq(st_global("CERT_TODAY")), "pulled_date: " + _cert_vq("<today>"))
    L = _cert_vsplit(t, char(10))
    if (cols(L)) if (L[cols(L)] == "") L = (cols(L) > 1 ? L[1..cols(L) - 1] : J(1, 0, ""))
    return(L)
}
string scalar _cert_vheads(string scalar repo)
{
    string rowvector L
    L = _cert_vsplit(_cert_vgit(repo, "for-each-ref " + _cert_vq("--format=%(refname:short)") + " refs/heads"), char(10))
    return(_cert_vjoin(sort(L', 1)', " "))
}
// cso_toolkit_check's result as driver_python.py's run() reports it.
string scalar _cert_vcheck_json()
{
    string scalar w, tv
    real scalar warned, names, n, i
    n = _cert_vnum("r(nwarnings)")
    if (n >= .) n = 0
    warned = 0
    names = 1
    tv = st_global("r(target_version)")
    if (substr(tv, 1, 1) == "v") tv = substr(tv, 2, .)
    for (i = 1; i <= n; i++) {
        w = st_global("r(warning" + strofreal(i) + ")")
        if (substr(w, 1, 31) != "[cso_toolkit.cso_toolkit_check]") continue
        warned = 1
        if (!strpos(w, tv)) names = 0
    }
    if (st_global("r(pinned_version)") == "") return("{" + _cert_vjs("result") + ": null, " + _cert_vjs("warned") + ": " + _cert_vb(warned) + "}")
    return(_cert_vdict(("result", "warned", "warning_names_target"), (
        _cert_vdict(("source", "pinned_version", "upstream_version", "updates_available", "target_version",
            "target_source", "behind_target"), (_cert_vjs(st_global("r(source)")),
            _cert_vjs(st_global("r(pinned_version)")),
            (st_global("r(upstream_version)") == "" ? "null" : _cert_vjs(st_global("r(upstream_version)"))),
            _cert_vb(_cert_vnum("r(updates_available)")), _cert_vjs(st_global("r(target_version)")),
            (st_global("r(target_source)") == "" ? "null" : _cert_vjs(st_global("r(target_source)"))),
            _cert_vb(_cert_vnum("r(behind_target)")))),
        _cert_vb(warned), _cert_vb(warned & names))))
}
end

* A fresh work folder for a vendoring case (git objects are read-only on
* Windows, so the shell removes an old one).
program define _cert_vfresh, rclass
    args id
    _cert_fresh `id'
    local d "`r(d)'"
    local w = subinstr("`d'", "/", "\", .)
    if c(os) == "Windows" quietly shell rmdir /s /q "`w'"
    else quietly shell rm -rf "`d'"
    _cert_mkdirs "`d'"
    global CERT_TODAY = string(date(c(current_date), "DMY"), "%tdCCYY-NN-DD")
    global dw_mode ""
    global dw_apis_allowed ""
    global dw_verbose "0"
    global dwFunct ""
    return local d "`d'"
end

* Read the case file into the Mata global _cert_vA (_dw_json's parser).
program define _cert_vcase
    args id
    local cf = regexr("$CERT_FIX", "/fixtures/?$", "/cases") + "/`id'.json"
    quietly _dw_json using "`cf'", keys(id)
    capture mata: mata which _dw_json_read()
    if _rc {
        quietly findfile _dw_json.ado
        quietly run `"`r(fn)'"'
    }
    mata: _cert_vA = _dw_json_read(st_local("cf"))
end

* {"refused": .., "envelope": ..} as a JSON pair list "refused, envelope".
program define _cert_vref, rclass
    syntax , id(string) cmd(string asis)
    _cert_try, id(`id') cmd(`cmd')
    return local refused = cond(r(rc) != 0, "true", "false")
    return local envelope = cond(r(rc) != 0 & r(envelope), "true", "false")
end

program define case_version_compare
    local id version_compare
    local cf = regexr("$CERT_FIX", "/fixtures/?$", "/cases") + "/`id'.json"
    quietly _dw_json using "`cf'", keys(pairs)
    local n = r(v1)
    local out ""
    forvalues i = 1/`n' {
        quietly _dw_json using "`cf'", keys(pairs[`i'][1] pairs[`i'][2])
        local a "`r(v1)'"
        local b "`r(v2)'"
        _cso_version_behind "`a'" "`b'"
        local v = cond(missing(r(behind)), "null", cond(r(behind), "true", "false"))
        local out = cond("`out'" == "", "`v'", "`out', `v'")
    }
    _cert_json, id(`id') body(`"{"behind": [`out']}"')
end

program define _cert_vcheck, rclass
    args tag
    quietly cso_toolkit_check `tag'
    mata: st_local("s", _cert_vcheck_json())
    return local s `"`s'"'
end

program define case_vendor_check_target
    local id vendor_check_target
    _cert_vfresh `id'
    local d "`r(d)'"
    global dw_mode "reviewer"
    global dw_apis_allowed "false"
    local nl = char(10)
    _cert_mkdirs "`d'/empty"
    global dwFunct "`d'/empty"
    _cert_vcheck
    local r1 `"`r(s)'"'
    _cert_mkdirs "`d'/m1"
    local m `"source: "unicef-drp/cso-toolkit"`nl'pulled_version: "v0.9.1"`nl'vendored:`nl'  - a.R`nl'"'
    mata: _cert_put("`d'/m1/.toolkit_manifest.yml", st_local("m"))
    global dwFunct "`d'/m1"
    _cert_vcheck
    local r2 `"`r(s)'"'
    _cert_vcheck v0.10.0
    local r3 `"`r(s)'"'
    _cert_vcheck 0.9.1
    local r4 `"`r(s)'"'
    _cert_vcheck v0.9.0
    local r5 `"`r(s)'"'
    _cert_mkdirs "`d'/m2"
    local m `"source: "unicef-drp/cso-toolkit"`nl'pulled_version: "v0.9.1"`nl'target_version: "v0.10.0"`nl'vendored:`nl'  - a.R`nl'"'
    mata: _cert_put("`d'/m2/.toolkit_manifest.yml", st_local("m"))
    global dwFunct "`d'/m2"
    _cert_vcheck
    local r6 `"`r(s)'"'
    _cert_vcheck v0.9.1
    local r7 `"`r(s)'"'
    _cert_mkdirs "`d'/m3"
    local m `"source: "unicef-drp/cso-toolkit"`nl'pulled_version: "inrepo"`nl'vendored:`nl'  - a.R`nl'"'
    mata: _cert_put("`d'/m3/.toolkit_manifest.yml", st_local("m"))
    global dwFunct "`d'/m3"
    _cert_vcheck v9.0.0
    local r8 `"`r(s)'"'
    _cert_unset dw_mode dw_apis_allowed dwFunct dw_verbose
    _cert_json, id(`id') body(`"{"no_manifest": `r1', "reviewer_no_target": `r2', "behind_argument": `r3', "at_target": `r4', "ahead_of_target": `r5', "behind_manifest": `r6', "argument_overrides_manifest": `r7', "inrepo": `r8'}"')
end

* One manifest per folder: _cert_vfolders <root> <folder>=<pin> ...
program define _cert_vfolders
    gettoken root 0 : 0
    local nl = char(10)
    foreach p of local 0 {
        gettoken sub pin : p, parse("=")
        local pin = substr("`pin'", 2, .)
        local fd "`root'/`sub'"
        if "`sub'" == "flat" local fd "`root'"
        _cert_mkdirs "`fd'"
        local m `"source: "unicef-drp/cso-toolkit"`nl'pulled_version: "`pin'"`nl'vendored:`nl'  - a.R`nl'"'
        mata: _cert_put("`fd'/.toolkit_manifest.yml", st_local("m"))
    }
    global dwFunct "`root'"
end

* cso_toolkit_check [tag]: r(pins), the list the pins warning names, as JSON;
* r(s), the result as in vendor_check_target.
program define _cert_vpins, rclass
    args tag
    quietly cso_toolkit_check `tag'
    local pins "null"
    forvalues i = 1/9 {
        local w `"`r(warning`i')'"'
        if ustrregexm(`"`w'"', "different cso-toolkit releases: ([^\n]*)\.\n") local pins = `"""' + ustrregexs(1) + `"""'
    }
    mata: st_local("s", _cert_vcheck_json())
    return local s `"`s'"'
    return local pins `"`pins'"'
end

program define case_vendor_language_folders
    local id vendor_language_folders
    _cert_vfresh `id'
    local d "`r(d)'"
    global dw_mode "reviewer"
    global dw_apis_allowed "false"
    _cert_vfolders "`d'/own" R=v0.9.1 python=v0.9.1 stata=v0.9.1
    _cert_vpins v0.9.1
    local r1 `"`r(s)'"'
    local p1 `"`r(pins)'"'
    _cert_vfolders "`d'/flat" flat=v0.10.0 R=v0.9.1 python=v0.9.1 stata=v0.9.1
    _cert_vpins v0.10.0
    local r2 `"`r(s)'"'
    local p2 `"`r(pins)'"'
    _cert_vfolders "`d'/differ" R=v0.9.1 python=v0.10.0 stata=v0.9.1
    _cert_vpins
    local p3 `"`r(pins)'"'
    _cert_vfolders "`d'/inrepo" R=inrepo python=v0.10.0 stata=inrepo
    _cert_vpins
    local p4 `"`r(pins)'"'
    * The result alone, without the warned keys of vendor_check_target.
    foreach k in 1 2 {
        mata: st_local("r`k'", ustrregexra(st_local("r`k'"), ", .warned.*$", ""))
        mata: st_local("r`k'", substr(st_local("r`k'"), 2, .))
    }
    _cert_unset dw_mode dw_apis_allowed dwFunct dw_verbose
    _cert_json, id(`id') body(`"{"own_folder": {`r1', "pins_warning": `p1'}, "flat_first": {`r2', "pins_warning": `p2'}, "pins_differ": {"pins_warning": `p3'}, "inrepo_left_out": {"pins_warning": `p4'}}"')
end

program define case_vendor_package_folder
    local id vendor_package_folder
    _cert_vfresh `id'
    local d "`r(d)'"
    _cert_vcase `id'
    global dw_apis_allowed "true"
    mata: st_local("up", _cert_vupstream(st_local("d")))
    mata: st_local("sha", _cert_vgit(st_local("up"), "rev-list -n 1 v0.2.0"))
    mata: st_local("c1", _cert_vpkgconsumer(st_local("up"), st_local("d"), "c1", _cert_vget("consumer.manifest"), 1))
    quietly cso_toolkit_diff v0.2.0, toolkitsource("`up'")
    mata: st_local("j_files", _cert_vstrs(_cert_vcol("file"))); st_local("j_status", _cert_vstrs(_cert_vcol("status")))
    mata: _cert_vbefore = _cert_vsnap(st_local("c1"))
    quietly cso_toolkit_pull v0.2.0, dryrun toolkitsource("`up'")
    mata: st_local("j_dry", _cert_vfr("action", 0)); st_local("j_dry_none", _cert_vb(_cert_vsnap(st_local("c1")) == _cert_vbefore))
    quietly cso_toolkit_pull v0.2.0, noconfirm toolkitsource("`up'")
    mata: st_local("j_pull", _cert_vfr("action", 0)); st_local("j_kept", _cert_vwarned("kept as vendored"))
    mata: st_local("j_hashes", _cert_vhashes(st_local("c1"), 0))
    mata: _cert_vF = _cert_vwalk(st_local("c1"), ""); st_local("j_notmp", _cert_vb(!sum(substr(_cert_vF, -8, 8) :== ".cso_tmp")))
    mata: st_local("j_manifest", _cert_vmanifest(st_local("c1"), st_local("sha")))
    quietly cso_toolkit_diff v0.2.0, toolkitsource("`up'")
    mata: st_local("j_after", _cert_vfr("status", 0))
    mata: (void) _cert_vpkgconsumer(st_local("up"), st_local("d"), "c2", _cert_vget("consumer.manifest"), 0)
    quietly cso_toolkit_diff v0.2.0, toolkitsource("`up'")
    mata: st_local("j_nocopy", _cert_vfr("status", 0))
    mata: (void) _cert_vpkgconsumer(st_local("up"), st_local("d"), "c3", subinstr(_cert_vget("consumer.manifest"), "  - cso_toolkit/" + char(10), "  - " + _cert_vget("consumer.other_folder") + char(10)), 1)
    _cert_vref, id(`id'_other) cmd(cso_toolkit_diff v0.2.0, toolkitsource("`up'"))
    local j_other `""other_folder_refused": `r(refused)', "other_folder_envelope": `r(envelope)'"'
    _cert_unset dw_apis_allowed dwFunct dw_verbose
    _cert_json, id(`id') body(`"{"diff_files": `j_files', "diff_status": `j_status', "dry_run_action": `j_dry', "dry_run_wrote_nothing": `j_dry_none', "pull_action": `j_pull', "pull_warning_kept": `j_kept', "pull_hashes": `j_hashes', "pull_no_temp_files": `j_notmp', "pull_manifest": `j_manifest', "after_pull_status": `j_after', "no_copy_status": `j_nocopy', `j_other'}"')
end

program define case_vendor_update_path
    local id vendor_update_path
    _cert_vfresh `id'
    local d "`r(d)'"
    _cert_vcase `id'
    global dw_apis_allowed "true"
    local s `"toolkitsource("`d'/upstream")"'
    mata: st_local("up", _cert_vupstream(st_local("d")))
    mata: st_local("t_v0_2_0", _cert_vgit(st_local("up"), "rev-list -n 1 v0.2.0"))
    * --- diff
    mata: st_local("c1", _cert_vconsumer(st_local("up"), st_local("d"), "c1"))
    quietly cso_toolkit_diff v0.2.0, `s'
    local j_tv `"`r(target_version)'"'
    local j_tc = cond("`r(target_commit)'" == "`t_v0_2_0'", "true", "false")
    local j_pv `"`r(pulled_version)'"'
    mata: st_local("j_status", _cert_vfr("status", 0)); st_local("j_shat", _cert_vfr("sha256_target", 1))
    mata: _cert_vk = _cert_vcol("file"); _cert_vl = _cert_vcol("sha256_local"); st_local("j_shlm", _cert_vstrs(select(_cert_vk, _cert_vl :== "")))
    quietly cso_toolkit_diff, `s'
    local j_latest `"`r(target_version)'"'
    quietly cso_toolkit_diff 0.2.0, `s'
    local j_bare `"`r(target_version)'"'
    mata: _cert_vbefore = _cert_vsnap(st_local("c1"))
    quietly cso_toolkit_pull v0.2.0, dryrun `s'
    mata: st_local("j_dry", _cert_vfr("action", 0)); st_local("j_dry_none", _cert_vb(_cert_vsnap(st_local("c1")) == _cert_vbefore))
    mata: st_local("j_dry_warn", _cert_vb(strpos(st_global("r(warning)"), "gone.R") > 0))
    mata: _cert_put(st_local("c1") + "/c.R", "# c at v0.1.0" + char(13) + char(10))
    quietly cso_toolkit_diff v0.2.0, `s'
    mata: _cert_vk = _cert_vcol("file"); _cert_vl = _cert_vcol("status"); st_local("j_crlf", _cert_vjs(select(_cert_vl, _cert_vk :== "c.R")))
    * --- pull
    mata: st_local("c2", _cert_vconsumer(st_local("up"), st_local("d"), "c2"))
    quietly cso_toolkit_pull v0.2.0, noconfirm `s'
    mata: st_local("j_pull", _cert_vfr("action", 0)); st_local("j_kept", _cert_vwarned("kept as vendored"))
    mata: st_local("j_hashes", _cert_vhashes(st_local("c2"), 1))
    mata: _cert_vF = _cert_vwalk(st_local("c2"), ""); st_local("j_notmp", _cert_vb(!sum(substr(_cert_vF, -8, 8) :== ".cso_tmp")))
    mata: st_local("j_manifest", _cert_vmanifest(st_local("c2"), st_local("t_v0_2_0")))
    mata: (void) _cert_vgit(st_local("d") + "/c2", "add -A"); (void) _cert_vgit(st_local("d") + "/c2", "commit --quiet -m v0.2.0")
    quietly cso_toolkit_pull v0.10.0, noconfirm `s'
    mata: (void) _cert_vgit(st_local("d") + "/c2", "add -A"); (void) _cert_vgit(st_local("d") + "/c2", "commit --quiet -m v0.10.0")
    _cert_vref, id(`id'_down) cmd(cso_toolkit_pull v0.2.0, noconfirm `s')
    local j_down `""downgrade_refused": `r(refused)', "downgrade_envelope": `r(envelope)'"'
    quietly cso_toolkit_sync, `s'
    local j_sync_null = cond(r(up_to_date) == 1, "true", "false")
    quietly cso_toolkit_pull v0.2.0, noconfirm allowdowngrade `s'
    mata: st_local("j_back", _cert_vfr("action", 0)); st_local("j_back_a", _cert_vjs(_cert_bytes(st_local("c2") + "/a.R")))
    * --- refusals
    mata: st_local("c3", _cert_vconsumer(st_local("up"), st_local("d"), "c3")); _cert_vbefore = _cert_bytes(st_local("c3") + "/a.R")
    mata: _cert_put(st_local("c3") + "/c.R", "# c, uncommitted edit" + char(10))
    _cert_vref, id(`id'_dirty) cmd(cso_toolkit_pull v0.2.0, noconfirm `s')
    local j_dirty `""dirty_refused": `r(refused)', "dirty_envelope": `r(envelope)'"'
    mata: st_local("j_dirty_none", _cert_vb(_cert_bytes(st_local("c3") + "/a.R") == _cert_vbefore))
    mata: (void) _cert_vgit(st_local("d") + "/c3", "checkout --quiet -- .")
    _cert_vref, id(`id'_miss) cmd(cso_toolkit_pull v9.9.9, noconfirm `s')
    local j_miss `""missing_tag_refused": `r(refused)', "missing_tag_envelope": `r(envelope)'"'
    _cert_vref, id(`id'_conf) cmd(cso_toolkit_pull v0.2.0, `s')
    local j_conf `""confirm_noninteractive_refused": `r(refused)', "confirm_noninteractive_envelope": `r(envelope)'"'
    mata: st_local("j_conf_none", _cert_vb(_cert_bytes(st_local("c3") + "/a.R") == _cert_vbefore))
    * --- sync: release notes
    mata: (void) _cert_vconsumer(st_local("up"), st_local("d"), "c4")
    quietly cso_toolkit_sync, dryrun `s'
    local j_stv `"`r(target_version)'"'
    mata: st_local("j_sact", _cert_vfr("action", 0))
    mata: _cert_vn = _cert_vnum("r(nnews)"); _cert_vv = J(1, 0, ""); for (_cert_vi = 1; _cert_vi <= _cert_vn; _cert_vi++) _cert_vv = _cert_vv, st_global("r(news" + strofreal(_cert_vi) + ")"); st_local("j_news", _cert_vstrs(_cert_vv))
    * --- reviewer mode
    global dw_mode "reviewer"
    global dw_apis_allowed "false"
    _cert_vref, id(`id'_rp) cmd(cso_toolkit_pull v0.2.0, `s')
    local j_rp `""reviewer_pull_refused": `r(refused)', "reviewer_pull_envelope": `r(envelope)'"'
    _cert_vref, id(`id'_rs) cmd(cso_toolkit_sync, `s')
    local j_rs `""reviewer_sync_refused": `r(refused)', "reviewer_sync_envelope": `r(envelope)'"'
    _cert_vref, id(`id'_rd) cmd(cso_toolkit_diff v0.2.0)
    local j_rd `""reviewer_diff_github_refused": `r(refused)', "reviewer_diff_github_envelope": `r(envelope)'"'
    quietly cso_toolkit_diff v0.2.0, `s'
    local j_rows = r(n)
    _cert_unset dw_mode dw_apis_allowed dwFunct dw_verbose
    _cert_json, id(`id') body(`"{"diff_status": `j_status', "diff_target_version": "`j_tv'", "diff_target_commit_is_tag": `j_tc', "diff_pulled_version": "`j_pv'", "diff_sha256_target": `j_shat', "diff_sha256_local_missing": `j_shlm', "diff_latest_tag": "`j_latest'", "diff_bare_version_tag": "`j_bare'", "dry_run_action": `j_dry', "dry_run_wrote_nothing": `j_dry_none', "dry_run_warns_kept": `j_dry_warn', "crlf_only_is_unchanged": `j_crlf', "pull_action": `j_pull', "pull_warning_kept": `j_kept', "pull_hashes": `j_hashes', "pull_no_temp_files": `j_notmp', "pull_manifest": `j_manifest', `j_down', "sync_up_to_date_is_null": `j_sync_null', "downgrade_allowed_action": `j_back', "downgrade_allowed_a": `j_back_a', `j_dirty', "dirty_wrote_nothing": `j_dirty_none', `j_miss', `j_conf', "confirm_noninteractive_wrote_nothing": `j_conf_none', "sync_target_version": "`j_stv'", "sync_action": `j_sact', "sync_news": `j_news', `j_rp', `j_rs', `j_rd', "reviewer_diff_local_rows": `j_rows'}"')
end

* driver_python.py's repo() of vendor_update_command: the consumer, a
* README, branch main, the certify identity in the repository's config.
program define _cert_vrepo, rclass
    args up d name
    mata: st_local("fd", _cert_vconsumer(st_local("up"), st_local("d"), st_local("name")))
    local r "`d'/`name'"
    mata: _cert_put(st_local("r") + "/README.md", _cert_vget("consumer.readme"))
    mata: (void) _cert_vgit(st_local("r"), "branch -M main")
    mata: (void) _cert_vgit(st_local("r"), "config user.name certify"); (void) _cert_vgit(st_local("r"), "config user.email certify@example.org")
    mata: (void) _cert_vgit(st_local("r"), "config core.autocrlf false"); (void) _cert_vgit(st_local("r"), "config commit.gpgsign false")
    mata: (void) _cert_vgit(st_local("r"), "add -A"); (void) _cert_vgit(st_local("r"), "commit --quiet -m readme")
    return local fd "`fd'"
    return local r "`r'"
end

* [refused, envelope, nothing written and no commit] for one update call in c4.
program define _cert_vrefusal, rclass
    syntax , id(string) repo(string) cmd(string asis)
    mata: _cert_vbefore = _cert_vsnap(st_local("repo") + "/00_functions"); _cert_vhead = _cert_vgit(st_local("repo"), "rev-parse HEAD")
    _cert_vref, id(`id') cmd(`cmd')
    local rf "`r(refused)'"
    local en "`r(envelope)'"
    mata: st_local("same", _cert_vb(_cert_vsnap(st_local("repo") + "/00_functions") == _cert_vbefore & _cert_vgit(st_local("repo"), "rev-parse HEAD") == _cert_vhead))
    return local s "[`rf', `en', `same']"
end

program define case_vendor_update_command
    local id vendor_update_command
    _cert_vfresh `id'
    local d "`r(d)'"
    _cert_vcase `id'
    global dw_apis_allowed "true"
    local s `"toolkitsource("`d'/upstream")"'
    mata: st_local("up", _cert_vupstream(st_local("d")))
    mata: st_local("sha", _cert_vgit(st_local("up"), "rev-list -n 1 v0.2.0"))
    * --- the update, end to end
    _cert_vrepo "`up'" "`d'" c1
    local fd "`r(fd)'"
    local r "`r(r)'"
    mata: st_local("main", _cert_vgit(st_local("r"), "rev-parse HEAD"))
    quietly cso_toolkit_update v0.2.0, add(n.R) testcommand(git --version) `s'
    local u_base `"`r(base)'"'
    local u_commit `"`r(commit)'"'
    local u_tests `"`r(tests)'"'
    local u_body `"`r(pr_body_file)'"'
    mata: _cert_vmsg = st_global("r(message)"); _cert_vcm = J(1, 0, ""); for (_cert_vi = 1; _cert_vi <= _cert_vnum("r(ncommands)"); _cert_vi++) _cert_vcm = _cert_vcm, st_global("r(command" + strofreal(_cert_vi) + ")")
    mata: _cert_vlists = J(1, 0, ""); _cert_vnames = ("updated", "added", "dropped", "skipped", "kept", "not_taken"); for (_cert_vi = 1; _cert_vi <= 6; _cert_vi++) _cert_vlists = _cert_vlists, _cert_vstrs(tokens(st_global("r(" + _cert_vnames[_cert_vi] + ")"))); st_local("j_lists", _cert_vdict(_cert_vnames, _cert_vlists))
    mata: st_local("j_branch", _cert_vjs(_cert_vgit(st_local("r"), "symbolic-ref --short HEAD")))
    mata: st_local("j_main", _cert_vb(_cert_vgit(st_local("r"), "rev-parse main") == st_local("main"))); st_local("j_one", _cert_vb(_cert_vgit(st_local("r"), "rev-parse HEAD~1") == st_local("main")))
    mata: st_local("j_head", _cert_vb(st_local("u_commit") == _cert_vgit(st_local("r"), "rev-parse HEAD")))
    mata: _cert_vm = _cert_vnorm(_cert_vgit(st_local("r"), "log -1 " + _cert_vq("--format=%B")) + char(10), st_local("sha"), st_local("r")); st_local("j_msg", _cert_vstrs(_cert_vm))
    mata: st_local("j_msg_ret", _cert_vb(_cert_vjoin(_cert_vnorm(_cert_vmsg, st_local("sha"), st_local("r")), char(10)) == _cert_vjoin(_cert_vm, char(10))))
    mata: _cert_vch = _cert_vsplit(_cert_vgit(st_local("r"), "show --name-status --format= HEAD"), char(10)); st_local("j_changed", _cert_vstrs(sort(_cert_vch', 1)'))
    mata: st_local("j_clean", _cert_vb(_cert_vgit(st_local("r"), "status --porcelain") == ""))
    mata: st_local("j_hashes", _cert_vhashes(st_local("fd"), 1))
    mata: st_local("j_manifest", _cert_vstrs(_cert_vnorm(_cert_bytes(st_local("fd") + "/.toolkit_manifest.yml"), st_local("sha"), st_local("r"))))
    mata: st_local("j_body", _cert_vstrs(_cert_vnorm(_cert_bytes(st_local("u_body")), st_local("sha"), st_local("r"))))
    mata: _cert_vc1 = J(1, 0, ""); for (_cert_vi = 1; _cert_vi <= cols(_cert_vcm); _cert_vi++) _cert_vc1 = _cert_vc1, _cert_vnorm(_cert_vcm[_cert_vi], st_local("sha"), st_local("r"))[1]; st_local("j_cmds", _cert_vstrs(_cert_vc1))
    * --- dry run
    _cert_vrepo "`up'" "`d'" c2
    local fd2 "`r(fd)'"
    local r2 "`r(r)'"
    mata: _cert_put(st_local("fd2") + "/c.R", "# c, uncommitted" + char(10)); _cert_vbefore = _cert_vsnap(st_local("fd2"))
    quietly cso_toolkit_update v0.2.0, add(n.R) dryrun `s'
    mata: st_local("j_dry", _cert_vfr("action", 0)); st_local("j_dry_news", _cert_vjs(st_global("r(news1)")))
    mata: _cert_vp = J(1, 0, ""); for (_cert_vi = 1; _cert_vi <= _cert_vnum("r(nproblems)"); _cert_vi++) _cert_vp = _cert_vp, _cert_vnorm(st_global("r(problem" + strofreal(_cert_vi) + ")"), st_local("sha"), st_local("r2"))[1]; st_local("j_problems", _cert_vstrs(_cert_vp))
    mata: st_local("j_dry_none", _cert_vb(_cert_vsnap(st_local("fd2")) == _cert_vbefore)); st_local("j_dry_nobr", _cert_vb(_cert_vheads(st_local("r2")) == "main"))
    * --- a failing test stops before the commit
    _cert_vrepo "`up'" "`d'" c3
    local r3 "`r(r)'"
    mata: st_local("h3", _cert_vgit(st_local("r3"), "rev-parse HEAD"))
    _cert_vref, id(`id'_tests) cmd(cso_toolkit_update v0.2.0, testcommand(git no-such-subcommand) `s')
    local j_tf `""tests_fail_refused": `r(refused)', "tests_fail_envelope": `r(envelope)'"'
    mata: st_local("j_tf_nc", _cert_vb(_cert_vgit(st_local("r3"), "rev-parse HEAD") == st_local("h3"))); st_local("j_tf_br", _cert_vb(_cert_vheads(st_local("r3")) == "chore/vendor-cso-toolkit-v0.2.0 main"))
    * --- refusals: nothing written, no commit
    _cert_vrepo "`up'" "`d'" c4
    local r4 "`r(r)'"
    global dw_apis_allowed "false"
    _cert_vrefusal, id(`id'_r1) repo(`r4') cmd(cso_toolkit_update v0.2.0, notest `s')
    local f1 "`r(s)'"
    global dw_apis_allowed "true"
    _cert_vrefusal, id(`id'_r2) repo(`r4') cmd(cso_toolkit_update, notest `s')
    local f2 "`r(s)'"
    _cert_vrefusal, id(`id'_r3) repo(`r4') cmd(cso_toolkit_update v0.2.0, add(nope.R) notest `s')
    local f3 "`r(s)'"
    _cert_vrefusal, id(`id'_r4) repo(`r4') cmd(cso_toolkit_update v0.2.0, add(a.R) notest `s')
    local f4 "`r(s)'"
    _cert_vrefusal, id(`id'_r5) repo(`r4') cmd(cso_toolkit_update v0.0.9, notest `s')
    local f5 "`r(s)'"
    mata: (void) _cert_vgit(st_local("r4"), "branch chore/vendor-cso-toolkit-v0.2.0")
    _cert_vrefusal, id(`id'_r6) repo(`r4') cmd(cso_toolkit_update v0.2.0, notest `s')
    local f6 "`r(s)'"
    mata: (void) _cert_vgit(st_local("r4"), "branch -D chore/vendor-cso-toolkit-v0.2.0")
    mata: _cert_put(st_local("r4") + "/README.md", "# consumer, edited" + char(10))
    _cert_vrefusal, id(`id'_r7) repo(`r4') cmd(cso_toolkit_update v0.2.0, notest `s')
    local f7 "`r(s)'"
    mata: (void) _cert_vgit(st_local("r4"), "checkout --quiet -- README.md")
    mata: _cert_put(st_local("r4") + "/00_functions/scratch.R", "# untracked" + char(10))
    _cert_vrefusal, id(`id'_r8) repo(`r4') cmd(cso_toolkit_update v0.2.0, notest `s')
    local f8 "`r(s)'"
    mata: unlink(st_local("r4") + "/00_functions/scratch.R")
    mata: (void) _cert_vgit(st_local("r4"), "checkout --quiet --detach")
    _cert_vrefusal, id(`id'_r9) repo(`r4') cmd(cso_toolkit_update v0.2.0, notest `s')
    local f9 "`r(s)'"
    mata: (void) _cert_vgit(st_local("r4"), "checkout --quiet main")
    mata: st_local("j_nobr", _cert_vb(_cert_vheads(st_local("r4")) == "main"))
    * --- already at the target
    quietly cso_toolkit_update v0.1.0, `s'
    local j_null = cond(r(up_to_date) == 1, "true", "false")
    _cert_unset dw_apis_allowed dwFunct dw_verbose
    _cert_json, id(`id') body(`"{"update_branch": `j_branch', "update_base": "`u_base'", "update_main_untouched": `j_main', "update_one_commit_on_main": `j_one', "update_commit_is_head": `j_head', "update_message": `j_msg', "update_message_is_returned": `j_msg_ret', "update_changed": `j_changed', "update_clean_after": `j_clean', "update_hashes": `j_hashes', "update_manifest": `j_manifest', "update_lists": `j_lists', "update_tests": "`u_tests'", "update_pr_body": `j_body', "update_commands": `j_cmds', "dry_run_action": `j_dry', "dry_run_problems": `j_problems', "dry_run_wrote_nothing": `j_dry_none', "dry_run_no_branch": `j_dry_nobr', "dry_run_news_first": `j_dry_news', `j_tf', "tests_fail_no_commit": `j_tf_nc', "tests_fail_branch_kept": `j_tf_br', "refusals": {"reviewer": `f1', "no_target": `f2', "add_not_in_release": `f3', "add_already_vendored": `f4', "downgrade": `f5', "branch_exists": `f6', "tracked_change_outside": `f7', "untracked_in_folder": `f8', "detached_head": `f9'}, "refusals_no_branch": `j_nobr', "already_at_target_is_null": `j_null'}"')
end

* ---- Review and reporting (dw_profile_review, the Markdown report, ------
* ---- dw_test_scripts) -----------------------------------------------------
*
* As driver_python.py: the profile review audits a profile dw_profile_create
* wrote and a bare one; the report is parsed as _md_report() parses it; the
* auditor scans the case's `scripts.stata' with its rules named through
* `rules' (the case file is read with _dw_json's parser, _cert_vcase).

mata:
// A file's lines, as Python's str.splitlines() (LF, CRLF or CR).
string colvector _cert_rlines(string scalar f)
{
    string scalar b
    string colvector L
    real scalar i
    b = _cert_bytes(f)
    b = subinstr(b, char(13) + char(10), char(10))
    b = subinstr(b, char(13), char(10))
    if (substr(b, -1, 1) == char(10)) b = substr(b, 1, strlen(b) - 1)
    L = J(0, 1, "")
    if (b == "") return(L)
    while ((i = strpos(b, char(10))) > 0) {
        L = L \ substr(b, 1, i - 1)
        b = substr(b, i + 1, .)
    }
    return(L \ b)
}
// A table row's cells: strip(), strip("|"), split(" | "), strip() each.
string rowvector _cert_rcells(string scalar ln)
{
    string scalar s
    string rowvector out
    real scalar i
    s = strtrim(ln)
    while (substr(s, 1, 1) == "|") s = substr(s, 2, .)
    while (strlen(s) & substr(s, -1, 1) == "|") s = substr(s, 1, strlen(s) - 1)
    out = J(1, 0, "")
    while ((i = strpos(s, " | ")) > 0) {
        out = out, strtrim(substr(s, 1, i - 1))
        s = substr(s, i + 3, .)
    }
    return((out, strtrim(s)))
}
string scalar _cert_rjrow(string rowvector v)
{
    string rowvector j
    real scalar i
    j = J(1, cols(v), "")
    for (i = 1; i <= cols(v); i++) j[i] = _cert_vjs(v[i])
    return(_cert_vlist(j))
}
// The rows (cells joined by char(31)) of the table under heading.
string colvector _cert_rtable(string colvector L, string scalar heading)
{
    string colvector out
    real scalar i, k
    out = J(0, 1, "")
    k = 0
    for (i = 1; i <= rows(L); i++) if (L[i] == heading) { k = i; break; }
    if (!k) return(out)
    for (i = k + 1; i <= rows(L); i++) {
        if (substr(L[i], 1, 1) == "#") break
        if (substr(L[i], 1, 2) == "| ") out = out \ _cert_vjoin(_cert_rcells(L[i]), char(31))
    }
    return(out)
}
// The cells of a row stored by _cert_rtable().
string rowvector _cert_rcells2(string scalar s)
{
    string rowvector out
    real scalar i
    out = J(1, 0, "")
    while ((i = strpos(s, char(31))) > 0) {
        out = out, substr(s, 1, i - 1)
        s = substr(s, i + 1, .)
    }
    return((out, s))
}
// _md_report(): preamble, headings, variable_header, variables,
// unique_cases, variable_rows, summaries, each as JSON.
string rowvector _cert_rmd(string scalar f)
{
    string colvector L, var, t
    string rowvector pre, heads, vr, vs, uq, rw, sm, hs, ks, rs, c
    real scalar i, j
    L = _cert_rlines(f)
    pre = heads = J(1, 0, "")
    for (i = 1; i <= rows(L); i++) {
        if (substr(L[i], 1, 4) == "- **" & substr(L[i], 1, 17) != "- **Date and Time" &
            substr(L[i], 1, 10) != "- **User**") pre = pre, _cert_vjs(L[i])
        if (substr(L[i], 1, 1) == "#") heads = heads, L[i]
    }
    var = _cert_rtable(L, "## Variable Details Preamble")
    vs = uq = rw = J(1, 0, "")
    for (i = 2; i <= rows(var); i++) {
        c = _cert_rcells2(var[i])
        vs = vs, _cert_rjrow(c[1..2])
        uq = uq, _cert_vjs(c[1]) + ": " + _cert_vjs(c[3])
        rw = rw, _cert_rjrow(c)
    }
    vr = (rows(var) ? _cert_rcells2(var[1]) : J(1, 0, ""))
    sm = J(1, 0, "")
    for (i = 1; i <= cols(heads); i++) {
        if (substr(heads[i], 1, 14) != "## Summary by ") continue
        t = _cert_rtable(L, heads[i])
        hs = _cert_rcells2(t[1])
        ks = rs = J(1, 0, "")
        for (j = 2; j <= rows(t); j++) {
            c = _cert_rcells2(t[j])
            ks = ks, _cert_vjs(c[1])
            rs = rs, _cert_rjrow(c)
        }
        sm = sm, _cert_vjs(substr(heads[i], 15, .)) + ": {" + char(34) + "header" + char(34) + ": " +
            _cert_rjrow(hs) + ", " + char(34) + "keys" + char(34) + ": " + _cert_vlist(ks) + ", " +
            char(34) + "rows" + char(34) + ": " + _cert_vlist(rs) + "}"
    }
    return((_cert_vlist(pre), _cert_rjrow(heads), _cert_rjrow(vr), _cert_vlist(vs),
        "{" + _cert_vjoin(uq, ", ") + "}", _cert_vlist(rw), "{" + _cert_vjoin(sm, ", ") + "}"))
}
// Create a folder and its missing parents.
void _cert_rmkdirs(string scalar d)
{
    string rowvector parts
    string scalar acc
    real scalar i
    parts = tokens(d, "/")
    parts = select(parts, parts :!= "/")
    acc = (substr(d, 1, 1) == "/" ? "/" : "")
    for (i = 1; i <= cols(parts); i++) {
        acc = (acc == "" | acc == "/" ? acc : acc + "/") + parts[i]
        if (strpos(parts[i], ":") & i == 1) continue
        if (!direxists(acc)) (void) _mkdir(acc)
    }
}
// Write the case's scripts.stata under d.
void _cert_sscripts(string scalar d)
{
    external transmorphic _cert_vA
    string colvector K
    string rowvector rels
    string scalar k, rel, pre, txt
    real scalar i, j, n, s
    K = sort(asarray_keys(_cert_vA), 1)
    pre = "scripts.stata."
    rels = J(1, 0, "")
    for (i = 1; i <= rows(K); i++) {
        k = K[i]
        if (substr(k, 1, strlen(pre)) != pre) continue
        if (!ustrregexm(k, "^(.*)\[[0-9]+\]$")) continue
        rel = substr(ustrregexs(1), strlen(pre) + 1, .)
        if (!anyof(rels, rel)) rels = rels, rel
    }
    for (i = 1; i <= cols(rels); i++) {
        n = strtoreal(asarray(_cert_vA, pre + rels[i])[2])
        txt = ""
        for (j = 1; j <= n; j++) txt = txt + asarray(_cert_vA, pre + rels[i] + "[" + strofreal(j) + "]")[2] + char(10)
        s = strrpos(rels[i], "/")
        if (s) _cert_rmkdirs(d + "/" + substr(rels[i], 1, s - 1))
        _cert_put(d + "/" + rels[i], txt)
    }
}
// The neutral name of a Stata rule id, from the case's `rules'.
string scalar _cert_sneutral(string scalar id)
{
    external transmorphic _cert_vA
    string colvector K
    real scalar i
    K = asarray_keys(_cert_vA)
    for (i = 1; i <= rows(K); i++) {
        if (!ustrregexm(K[i], "^rules\.([^.]+)\.stata$")) continue
        if (asarray(_cert_vA, K[i])[2] == id) return(ustrregexs(1))
    }
    return("unmapped:" + id)
}
// The violations in r(), as driver_python.py's rows(): [file, line, rule,
// family], file relative to d without its extension, sorted; dropfile
// drops the file.
string scalar _cert_srows(string scalar d, real scalar dropfile)
{
    string matrix M
    string rowvector out
    string scalar f, rel
    real scalar i, n, dot
    n = st_numscalar("r(N)")
    M = J(n, 4, "")
    for (i = 1; i <= n; i++) {
        f = st_global("r(file" + strofreal(i) + ")")
        rel = (substr(f, 1, strlen(d) + 1) == d + "/" ? substr(f, strlen(d) + 2, .) : f)
        dot = strrpos(rel, ".")
        if (dot) rel = substr(rel, 1, dot - 1)
        M[i, 1] = rel
        M[i, 2] = strofreal(st_numscalar("r(line" + strofreal(i) + ")"), "%09.0f")
        M[i, 3] = _cert_sneutral(st_global("r(rule" + strofreal(i) + ")"))
        M[i, 4] = st_global("r(family" + strofreal(i) + ")")
    }
    if (n) M = sort(M, (1, 2, 3, 4))
    out = J(1, n, "")
    for (i = 1; i <= n; i++) {
        out[i] = "[" + (dropfile ? "" : _cert_vjs(M[i, 1]) + ", ") + strofreal(strtoreal(M[i, 2])) +
            ", " + _cert_vjs(M[i, 3]) + ", " + _cert_vjs(M[i, 4]) + "]"
    }
    return(_cert_vlist(out))
}
// customrules() for one rule of the case: custom_rule or custom_rule_raw.
string scalar _cert_srule(string scalar key)
{
    external transmorphic _cert_vA
    string scalar s, raw
    string rowvector f
    real scalar i
    f = ("id", "family", "pattern", "message", "suggest")
    s = "("
    for (i = 1; i <= 5; i++) {
        s = s + (i > 1 ? " " : "") + char(96) + char(34) + asarray(_cert_vA, key + "." + f[i])[2] + char(34) + "'"
    }
    raw = asarray(_cert_vA, key + ".raw")[1]
    return(s + (raw == "true" ? " raw" : "") + ")")
}
end

program define case_review_profile_checks
    local id review_profile_checks
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree(st_local("d")); _cert_rmkdirs(st_local("d") + "/repo/.git")
    global dw_verbose "0"
    quietly dw_profile_create certproj, outputpath("`d'/repo")
    local p "`r(path)'"
    local res ""
    foreach t in generated bare bare_lax {
        if "`t'" == "generated" quietly dw_profile_review "`p'"
        else {
            mata: _cert_put(st_local("d") + "/bare.do", "local x 1" + char(10))
            quietly dw_profile_review "`d'/bare.do" `=cond("`t'" == "bare_lax", ", norequiredwmode", "")'
        }
        * R's last check is "Packages block", Python's "Imports block": the same check.
        mata: _cert_rs = J(1, 0, ""); _cert_rc = J(1, 0, ""); for (_cert_ri = 1; _cert_ri <= st_numscalar("r(n)"); _cert_ri++) { _cert_rs = _cert_rs, _cert_vjs(st_global("r(status" + strofreal(_cert_ri) + ")")); _cert_rc = _cert_rc, _cert_vjs(st_global("r(check" + strofreal(_cert_ri) + ")") == "Packages block" ? "dependencies block" : st_global("r(check" + strofreal(_cert_ri) + ")")); }
        mata: st_local("j_`t'", _cert_vlist(_cert_rs)); st_local("j_checks", _cert_vlist(_cert_rc))
    }
    _cert_vref, id(`id'_missing) cmd(dw_profile_review "`d'/absent.do")
    local miss `""missing_refused": `r(refused)', "missing_envelope": `r(envelope)'"'
    _cert_unset dw_verbose
    _cert_json, id(`id') body(`"{"checks": `j_checks', "generated": `j_generated', "bare": `j_bare', "bare_lax": `j_bare_lax', `miss'}"')
end

program define case_markdown_report
    local id markdown_report
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree(st_local("d")); _cert_rmkdirs(st_local("d") + "/in")
    local src "`d'/in"
    local out "`d'/out"
    copy "$CERT_FIX/report_input.csv" "`src'/report_input.csv", replace
    mata: _cert_put(st_local("src") + "/second.csv", "k,v" + char(10) + "x,1" + char(10))
    mata: _cert_put(st_local("src") + "/notes.txt", "not a csv" + char(10))
    local cols country(REF_AREA) year(TIME_PERIOD) indicator(INDICATOR) value(OBS_VALUE)
    global dw_verbose "0"
    quietly dw_process_all_csv_files "`src'", `cols' outputpath("`out'")
    _cert_vref, id(`id'_missing) cmd(dw_generate_markdown_report "`src'/absent.csv", `cols' outputpath("`out'"))
    local miss `""missing_refused": `r(refused)', "missing_envelope": `r(envelope)'"'
    _cert_unset dw_verbose
    mata: _cert_rf = sort(dir(st_local("out"), "files", "*"), 1)'; for (_cert_ri = 1; _cert_ri <= cols(_cert_rf); _cert_ri++) _cert_rf[_cert_ri] = _cert_vjs(_cert_rf[_cert_ri]); st_local("j_reports", _cert_vlist(_cert_rf))
    mata: _cert_rp = _cert_rmd(st_local("out") + "/report_input.md"); st_local("j_report", _cert_vdict(("preamble", "headings", "variable_header", "variables", "unique_cases", "variable_rows", "summaries"), _cert_rp))
    mata: _cert_rp = _cert_rmd(st_local("out") + "/second.md"); st_local("j_second", _cert_vdict(("preamble", "headings", "variables"), _cert_rp[(1, 2, 4)]))
    _cert_json, id(`id') body(`"{"reports": `j_reports', "report": `j_report', "second": `j_second', `miss'}"')
end

program define case_markdown_report_noise
    local id markdown_report_noise
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree(st_local("d")); _cert_rmkdirs(st_local("d"))
    copy "$CERT_FIX/report_noise.csv" "`d'/report_noise.csv", replace
    global dw_verbose "0"
    quietly dw_generate_markdown_report "`d'/report_noise.csv", country(REF_AREA) year(TIME_PERIOD) ///
        indicator(INDICATOR) value(OBS_VALUE) outputpath("`d'")
    _cert_unset dw_verbose
    mata: _cert_rp = _cert_rmd(st_local("d") + "/report_noise.md"); st_local("j_rep", _cert_vdict(("variable_rows", "summaries"), _cert_rp[(6, 7)]))
    _cert_json, id(`id') body(`"`j_rep'"')
end

program define case_script_rules
    local id script_rules
    _cert_vcase `id'
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree(st_local("d")); _cert_rmkdirs(st_local("d")); _cert_sscripts(st_local("d"))
    mata: st_local("cr", _cert_srule("custom_rule") + " " + _cert_srule("custom_rule_raw"))
    global dw_verbose "0"
    quietly dw_test_scripts "`d'"
    mata: st_local("j_all", _cert_srows(st_local("d"), 0))
    quietly dw_test_scripts "`d'", norecursive
    mata: st_local("j_nr", _cert_srows(st_local("d"), 0))
    quietly dw_test_scripts "`d'/sub/other.do"
    mata: st_local("j_one", _cert_srows(st_local("d"), 1))
    quietly dw_test_scripts "`d'/bad.do", customrules(`cr')
    mata: st_local("j_custom", _cert_srows(st_local("d"), 1))
    * erroronviolation, but a style rule never fails the audit
    quietly dw_test_scripts "`d'/style", customrules(`cr') erroronviolation
    mata: st_local("j_style", _cert_srows(st_local("d"), 0))
    _cert_vref, id(`id'_fail) cmd(dw_test_scripts "`d'", erroronviolation)
    local fail `""audit_fails": `r(refused)', "audit_fails_envelope": `r(envelope)'"'
    _cert_vref, id(`id'_counts) cmd(dw_test_scripts "`d'", customrules(`cr') erroronviolation)
    mata: st_local("j_counts", ustrregexm(ustrregexra(_cert_bytes("$CERT_WORK/script_rules_counts_try.log"), "\s+", " "), "([0-9]+) io/api violation\(s\) across ([0-9]+) file\(s\)") ? "[" + ustrregexs(1) + ", " + ustrregexs(2) + "]" : "[]")
    _cert_vref, id(`id'_missing) cmd(dw_test_scripts "`d'/absent")
    local miss `""missing_refused": `r(refused)', "missing_envelope": `r(envelope)'"'
    preserve
    quietly dw_test_scripts "`d'/clean.do", clear
    local nclean = r(N)
    quietly ds
    mata: _cert_rc = tokens(st_global("r(varlist)")); for (_cert_ri = 1; _cert_ri <= cols(_cert_rc); _cert_ri++) _cert_rc[_cert_ri] = _cert_vjs(_cert_rc[_cert_ri]); st_local("j_cols", _cert_vlist(_cert_rc))
    restore
    _cert_unset dw_verbose
    _cert_json, id(`id') body(`"{"all": `j_all', "not_recursive": `j_nr', "one_file": `j_one', "custom": `j_custom', "style_only_passes": `j_style', `fail', "audit_counts": `j_counts', `miss', "clean_rows": `nclean', "columns": `j_cols'}"')
end

* ---- Project and sector-script generators -----------------------------------
*
* As driver_python.py: the project cases build a tagged toolkit clone from
* the case's `clone` (the same files, author and commit date, so the same
* commit in every driver) and read the vendored helpers from it through
* toolkitsource(). certify.py runs Stata with USERNAME=certify, so pulled_by
* is certify. The templates come from this working tree (stata/src's clone).
* The sector script is a do-file: its folders are read from the generated
* local input_folder / output_folder lines, and "parses" means it runs to
* the end with $projectFolder set.

mata:
// driver_python.py's _toolkit_clone(): r/DESCRIPTION and stub helpers, one
// commit at the case's date, tagged.
string scalar _cert_pclone(string scalar d)
{
    string scalar cl, tag, stub, date, env, f, out
    real scalar n, i
    string rowvector args
    cl = d + "/clone"
    tag = _cert_vget("clone.tag")
    stub = _cert_vget("clone.stub")
    n = strtoreal(_cert_vget("clone.files"))
    for (i = 1; i <= n; i++) {
        f = _cert_vget("clone.files[" + strofreal(i) + "]")
        _cert_vput(cl, "r/R/" + f, subinstr(subinstr(stub, "{file}", f), "{tag}", tag))
    }
    _cert_vput(cl, "r/DESCRIPTION", _cert_vget("clone.description"))
    date = _cert_vget("clone.date")
    env = "set GIT_AUTHOR_DATE=" + date + "&& set GIT_COMMITTER_DATE=" + date + "&& "
    args = ("init --quiet", "add -- r", "commit --quiet -m stubs", "tag " + tag)
    for (i = 1; i <= cols(args); i++) {
        if (!_cert_vsh(env + "git -C " + _cert_vq(cl) + " -c user.name=certify -c user.email=certify@example.org" +
            " -c core.autocrlf=false -c commit.gpgsign=false -c tag.gpgsign=false " + args[i], out)) {
            errprintf("git %s failed in %s\n", args[i], cl)
            exit(459)
        }
    }
    return(cl)
}
// No file under p (or no folder).
real scalar _cert_pnone(string scalar p)
{
    return(!direxists(p) | rows(_cert_vwalk(p, "")) == 0)
}
// The folder parts after $projectFolder/ on the line "local <which> ...".
string scalar _cert_pparts(string scalar text, string scalar which)
{
    string scalar re
    re = "local " + which + " +" + char(34) + char(92) + char(36) + "projectFolder/([^" + char(34) + "]*)" + char(34)
    if (!ustrregexm(text, re)) return("null")
    return(_cert_vstrs(_cert_vsplit(ustrregexs(1), "/")))
}
end

* {"path", "exists", "input", "output", "names_sector", "parses"} of a sector script.
program define _cert_sinfo, rclass
    args path under name n
    mata: _t = (fileexists(st_local("path")) ? _cert_bytes(st_local("path")) : "")
    mata: st_local("rel", _cert_vjs(ustrregexra(substr(st_local("path"), strlen(st_local("under")) + 2, .), "[.]do$", "")))
    mata: st_local("ex", _cert_vb(fileexists(st_local("path"))))
    mata: st_local("in", _cert_pparts(_t, "input_folder"))
    mata: st_local("out", _cert_pparts(_t, "output_folder"))
    mata: st_local("nm", _cert_vb(strpos(_t, st_local("name") + " Run Script") > 0))
    * Runs to the end with the profile's global set: the do-file is valid Stata.
    local pf "`under'/_pf`n'"
    _cert_mkdirs "`pf'"
    global projectFolder "`pf'"
    global errorOccurred ""
    capture quietly do "`path'"
    local rc = _rc
    mata: st_local("pr", _cert_vb(`rc' == 0 & st_global("errorOccurred") == "0" & direxists(st_local("pf"))))
    capture program drop log_message
    _cert_unset projectFolder errorOccurred
    return local s `"{"path": `rel', "exists": `ex', "input": `in', "output": `out', "names_sector": `nm', "parses": `pr'}"'
end

program define case_sector_scripts
    local id sector_scripts
    _cert_vfresh `id'
    local d "`r(d)'"
    global dw_verbose "0"
    local ws "Water and Sanitation"
    quietly create_dw_sector_script "`ws'" ws, projectroot("`d'/dw")
    local dw "`r(path)'"
    _cert_sinfo "`dw'" "`d'/dw" "`ws'" 1
    local first `"`r(s)'"'
    _cert_vref, id(`id'_again) cmd(create_dw_sector_script "`ws'" ws, projectroot("`d'/dw"))
    local ag_r `r(refused)'
    local ag_e `r(envelope)'
    * A hand edit, so the checks below prove overwrite rewrote the script.
    mata: _cert_put(st_local("dw"), "# edited by hand" + char(10))
    quietly create_dw_sector_script "`ws'" ws, projectroot("`d'/dw") overwrite
    local over "`r(path)'"
    local same = cond("`over'" == "`dw'", "true", "false")
    _cert_sinfo "`over'" "`d'/dw" "`ws'" 2
    local overwritten `"`r(s)'"'
    mata: st_local("repl", _cert_vb(!strpos(_cert_bytes(st_local("over")), "# edited by hand")))
    quietly dw_create_sector_script "Nutrition" nt, basedir("`d'/gen")
    _cert_sinfo "`r(path)'" "`d'/gen" "Nutrition" 3
    local gen `"`r(s)'"'
    quietly dw_create_sector_script "Nutrition" nt, basedir("`d'/custom") inputsubpath(in raw) outputsubpath(out)
    _cert_sinfo "`r(path)'" "`d'/custom" "Nutrition" 4
    local custom `"`r(s)'"'
    _cert_unset dw_verbose
    _cert_json, id(`id') body(`"{"dw": `first', "exists_refused": `ag_r', "exists_envelope": `ag_e', "overwrite_same_path": `same', "overwritten": `overwritten', "overwrite_replaced_the_edit": `repl', "generic": `gen', "custom": `custom'}"')
end

program define case_project_scaffold
    local id project_scaffold
    _cert_vfresh `id'
    local d "`r(d)'"
    _cert_vcase `id'
    mata: st_local("cl", _cert_pclone(st_local("d")))
    tempname fh
    file open `fh' using "$CERT_OUT/`id'.csv", write text replace
    file write `fh' "kind,path,status,sha256" _n
    foreach k in research official-stats {
        local cmd = cond("`k'" == "research", "create_research_project", "create_official_stats_project")
        local root "`d'/`k'/certproj"
        quietly `cmd' "`root'", collaboration(multi-producer) members(ann bob) title(A Title) ///
            vendor toolkitsource("`cl'") workflows
        local n = r(n)
        forvalues i = 1/`n' {
            local p`i' `"`r(path`i')'"'
            local s`i' `"`r(status`i')'"'
        }
        forvalues i = 1/`n' {
            quietly _dw_sha256 using "`root'/`p`i''"
            file write `fh' `"`k',`p`i'',`s`i'',`r(sha256)'"' _n
        }
    }
    file close `fh'
    _cert_unset dw_verbose
end

* The statuses of the last scaffold, as "path=status" words.
program define _cert_pstat, rclass
    local s ""
    forvalues i = 1/`r(n)' {
        local s `"`s' `r(path`i')'=`r(status`i')'"'
    }
    return local s `"`s'"'
end

program define case_project_scaffold_guards
    local id project_scaffold_guards
    _cert_vfresh `id'
    local d "`r(d)'"
    _cert_vcase `id'
    mata: st_local("cl", _cert_pclone(st_local("d")))
    local root "`d'/certproj"
    _cert_vref, id(`id'_1) cmd(create_research_project "`root'")
    local nm_r `r(refused)'
    local nm_e `r(envelope)'
    _cert_vref, id(`id'_2) cmd(create_research_project "`root'", collaboration(solo))
    local bm_r `r(refused)'
    local bm_e `r(envelope)'
    mata: st_local("none", _cert_vb(_cert_pnone(st_local("root"))))
    quietly create_research_project "`root'", collaboration(single-producer)
    _cert_pstat
    local first `"`r(s)'"'
    quietly create_research_project "`root'", collaboration(single-producer)
    _cert_pstat
    local second `"`r(s)'"'
    local allw "true"
    local allu "true"
    local p1 ""
    local p2 ""
    foreach w of local first {
        if substr("`w'", strpos("`w'", "=") + 1, .) != "written" local allw "false"
        local p1 "`p1' `=substr("`w'", 1, strpos("`w'", "=") - 1)'"
    }
    foreach w of local second {
        if substr("`w'", strpos("`w'", "=") + 1, .) != "unchanged" local allu "false"
        local p2 "`p2' `=substr("`w'", 1, strpos("`w'", "=") - 1)'"
    }
    local samef = cond("`p1'" == "`p2'", "true", "false")
    mata: _cert_put(st_local("root") + "/README.md", "# edited by hand" + char(10))
    erase "`root'/CONTRIBUTING.md"
    _cert_vref, id(`id'_3) cmd(create_research_project "`root'", collaboration(single-producer))
    local cf_r `r(refused)'
    local cf_e `r(envelope)'
    capture confirm file "`root'/CONTRIBUTING.md"
    local stopped = cond(_rc, "true", "false")
    quietly create_research_project "`root'", collaboration(single-producer) overwrite
    _cert_pstat
    local ov `"`r(s)'"'
    local readme "null"
    local contrib "null"
    local others "true"
    foreach w of local ov {
        local p = substr("`w'", 1, strpos("`w'", "=") - 1)
        local s = substr("`w'", strpos("`w'", "=") + 1, .)
        if "`p'" == "README.md" local readme `""`s'""'
        else if "`p'" == "CONTRIBUTING.md" local contrib `""`s'""'
        else if "`s'" != "unchanged" local others "false"
    }
    _cert_mkdirs "`d'/not_a_clone"
    _cert_vref, id(`id'_4) cmd(create_official_stats_project "`d'/oc1", collaboration(single-producer) vendor toolkitsource("`d'/not_a_clone"))
    local nc_r `r(refused)'
    local nc_e `r(envelope)'
    _cert_vref, id(`id'_5) cmd(create_official_stats_project "`d'/oc2", collaboration(single-producer) vendor toolkitsource("`cl'") toolkitversion(v0.0.1))
    local nt_r `r(refused)'
    local nt_e `r(envelope)'
    mata: st_local("vnone", _cert_vb(_cert_pnone(st_local("d") + "/oc1") & _cert_pnone(st_local("d") + "/oc2")))
    _cert_unset dw_verbose
    _cert_json, id(`id') body(`"{"no_model_refused": `nm_r', "no_model_envelope": `nm_e', "bad_model_refused": `bm_r', "bad_model_envelope": `bm_e', "refusals_wrote_nothing": `none', "first_all_written": `allw', "second_all_unchanged": `allu', "same_files_both_runs": `samef', "conflict_refused": `cf_r', "conflict_envelope": `cf_e', "conflict_stopped_before_writing": `stopped', "overwrite_readme": `readme', "overwrite_contributing": `contrib', "overwrite_others_unchanged": `others', "vendor_not_a_clone_refused": `nc_r', "vendor_not_a_clone_envelope": `nc_e', "vendor_no_tag_refused": `nt_r', "vendor_no_tag_envelope": `nt_e', "vendor_refusals_wrote_nothing": `vnone'}"')
end

* ---- dw_run: the run plan at each level (#462) ---------------------------

* What a step of the run_plan_levels case does. A step's do-file is one or
* two lines that call these, so each run can say what its steps were given.
*   _cert_rp_mark <name>     add "<name>:<the codes the step was given,
*                            joined by +>" to $cert_trail
*   _cert_rp_file <file> "<codes>"   write the file, two rows a code, kept
*                            to the codes dw_run_indicators asks for
*   _cert_rp_rows <name> <output> "<codes>"   mark, then write the output
*                            under $teamsWrkData
*   _cert_rp_scope           keep dw_run_scope's domains in $cert_scope
*   _cert_rp_finish          mark, then assemble PT_CM from A and B
program define _cert_rp_mark
    args name
    quietly dw_run_indicators
    global cert_trail "$cert_trail `name':`=subinstr("`r(indicators)'", " ", "+", .)'"
end

program define _cert_rp_file
    args file codes
    quietly dw_run_indicators
    local asked `"`r(indicators)'"'
    clear
    local n : word count `codes'
    quietly set obs `=2 * `n''
    gen str12 INDICATOR = word("`codes'", ceil(_n / 2))
    gen str3 REF_AREA = cond(mod(_n, 2) == 1, "AAA", "BBB")
    gen double OBS_VALUE = 1
    if `"`asked'"' != "" quietly keep if strpos(" `asked' ", " " + INDICATOR + " ")
    _cert_mkdirs "`=substr("`file'", 1, strrpos("`file'", "/") - 1)'"
    quietly export delimited using "`file'", replace
end

program define _cert_rp_rows
    args name out codes
    _cert_rp_mark `name'
    _cert_rp_file "$teamsWrkData/`out'" "`codes'"
end

program define _cert_rp_scope
    quietly dw_run_scope
    global cert_scope "`r(domain)'"
end

program define _cert_rp_finish
    _cert_rp_mark cm/finish
    tempfile a
    import delimited using "$teamsWrkData/CPD/cm/A.csv", clear varnames(1) case(preserve) stringcols(1 2)
    quietly save `a'
    import delimited using "$teamsWrkData/CPD/cm/B.csv", clear varnames(1) case(preserve) stringcols(1 2)
    quietly append using `a'
    sort INDICATOR REF_AREA
    quietly export delimited using "$teamsWrkData/CPD/PT_CM.csv", replace
end

* The repository of R's case, with do-files for steps: gn, whose one shared
* step makes GN_A and GN_B and says `selects: indicators`; cpd, with a setup
* and a domain cm with a setup, two per-indicator scripts (B needs A), a
* finish and a compare block; and a deposit that a full run reproduces.
* R sets DW_SCOPE_DOMAINS and DW_SCOPE_INDICATORS in the environment; Stata
* cannot set its own, so they are set as globals of the same names, which
* dw_run_scope reads first.
program define case_run_plan_levels
    local id run_plan_levels
    _cert_fresh `id'
    local d "`r(d)'"
    mata: _cert_rmtree(st_local("d"))
    foreach f in "" /code /code/gn /code/cpd /code/cpd/cm /deposit /sandbox {
        capture mkdir "`d'`f'"
    }
    mata: _cert_put(st_local("d") + "/code/gn/01.do", `"_cert_rp_rows gn/01 gn/dw_gn.csv "GN_A GN_B""' + char(10))
    mata: _cert_put(st_local("d") + "/code/cpd/setup.do", "_cert_rp_mark cpd/setup" + char(10))
    mata: _cert_put(st_local("d") + "/code/cpd/cm/setup.do", "_cert_rp_mark cm/setup" + char(10) + "_cert_rp_scope" + char(10))
    mata: _cert_put(st_local("d") + "/code/cpd/cm/A.do", "_cert_rp_rows cm/A CPD/cm/A.csv A" + char(10))
    mata: _cert_put(st_local("d") + "/code/cpd/cm/B.do", "_cert_rp_rows cm/B CPD/cm/B.csv B" + char(10))
    mata: _cert_put(st_local("d") + "/code/cpd/cm/finish.do", "_cert_rp_finish" + char(10))
    tempname fh
    file open `fh' using "`d'/run_plan.yml", write text replace
    foreach l in "code_root: code" "sectors:" "  gn:" "    selects: indicators" "    steps: [gn/01.do]" "    compare:" ///
        "      - {output: gn/dw_gn.csv, reference: canonical, by: [INDICATOR, REF_AREA]}" ///
        "  cpd:" "    setup: [cpd/setup.do]" "    domains:" "      cm:" "        setup: [cpd/cm/setup.do]" ///
        "        indicators:" ///
        "          - {code: A, script: cpd/cm/A.do, output: CPD/cm/A.csv}" ///
        "          - {code: B, script: cpd/cm/B.do, output: CPD/cm/B.csv, needs: [A]}" ///
        "        finish: [cpd/cm/finish.do]" "        compare:" ///
        "          - {output: CPD/PT_CM.csv, reference: canonical, by: [INDICATOR, REF_AREA]}" {
        file write `fh' `"`l'"' _n
    }
    file close `fh'
    foreach g in projectFolder teamsWrkData teamsWrkDataCanonical dw_mode dw_records_dir dw_run_plan repoBranch repoCommit ///
        DW_SCOPE_DOMAINS DW_SCOPE_INDICATORS {
        local keep_`g' `"${`g'}"'
        global `g' ""
    }
    * The deposit a full run reproduces.
    _cert_rp_file "`d'/deposit/gn/dw_gn.csv" "GN_A GN_B"
    _cert_rp_file "`d'/deposit/CPD/PT_CM.csv" "A B"
    global projectFolder "`d'"
    global teamsWrkData "`d'/sandbox"
    global teamsWrkDataCanonical "`d'/deposit"
    global dw_mode "reviewer"
    foreach run in whole domain one shared {
        local sel ""
        if "`run'" == "domain" local sel "sector(cpd) domain(cm)"
        if "`run'" == "one" local sel "indicator(B)"
        if "`run'" == "shared" local sel "sector(gn) indicator(GN_A)"
        global cert_trail ""
        global cert_scope ""
        quietly dw_run, `sel' on_error(continue) nolog
        local v "`r(verdict)'"
        _cert_jlist $cert_trail
        local `run' `"{"steps": `r(s)', "verdict": "`v'""'
        if "`run'" == "domain" local `run' `"``run'', "scope_domain": "$cert_scope""'
        local `run' `"``run''}"'
    }
    * The plan of a run of B: the kind of each step, and its script without
    * the extension (.do here, .R in R).
    quietly dw_run, indicator(B) action(plan)
    local n = r(n_steps)
    local kinds ""
    local steps ""
    forvalues i = 1/`n' {
        local kinds "`kinds' `r(step`i'_kind)'"
        local steps "`steps' `=regexr("`r(step`i')'", "\.do$", "")'"
    }
    _cert_jlist `kinds'
    local kinds `"`r(s)'"'
    _cert_jlist `steps'
    local steps `"`r(s)'"'
    quietly dw_run, sector(gn) indicator(GN_B) action(load)
    local load_rows = _N
    quietly levelsof INDICATOR, local(codes) clean
    _cert_jlist `codes'
    local codes `"`r(s)'"'
    * GN_A without its sector is not a per-indicator script.
    global cert_trail ""
    _cert_try, id(`id') cmd(dw_run, indicator(GN_A) on_error(continue) nolog)
    local refused = cond(r(rc) != 0 & "$cert_trail" == "", "true", "false")
    local envelope = cond(r(rc) != 0 & r(envelope), "true", "false")
    global DW_SCOPE_DOMAINS "cm, pt"
    global DW_SCOPE_INDICATORS ""
    quietly dw_run_scope
    local sector_null = cond("`r(sector)'" == "", "true", "false")
    local ind_null = cond("`r(indicator)'" == "", "true", "false")
    _cert_jlist `r(domain)'
    local dom `"`r(s)'"'
    quietly dw_run_indicators
    local out_null = cond("`r(indicators)'" == "" & r(n) == 0, "true", "false")
    foreach g in projectFolder teamsWrkData teamsWrkDataCanonical dw_mode dw_records_dir dw_run_plan repoBranch repoCommit ///
        DW_SCOPE_DOMAINS DW_SCOPE_INDICATORS {
        global `g' `"`keep_`g''"'
    }
    _cert_unset cert_trail cert_scope
    capture macro drop DW_SCOPE_SEEN_*
    _cert_json, id(`id') body(`"{"whole": `whole', "domain": `domain', "indicator_own_script": `one', "indicator_shared_steps": `shared', "plan_kinds": `kinds', "plan_steps": `steps', "load_rows": `load_rows', "load_codes": `codes', "unrunnable_refused": `refused', "unrunnable_envelope": `envelope', "scope_outside": {"sector_null": `sector_null', "domain": `dom', "indicator_null": `ind_null'}, "indicators_outside_null": `out_null'}"')
end

* One row of the case download_raw: what the call returned (status
* "refused" when it stopped), and what is in the raw data folder and on Z:
* after it.
program define _cert_dl_post
    args step rel status bytes sha dep z
    local at "$teamsRawData/`rel'"
    local n .
    capture confirm file "`at'.provenance.json"
    if !_rc {
        quietly _dw_json using "`at'.provenance.json", keys(metadata.downloads)
        local n = real("`r(v1)'")
    }
    local zc "false"
    capture confirm file "`at'"
    if !_rc {
        capture confirm file "`z'/raw/`rel'"
        if !_rc {
            quietly _dw_sha256 using "`at'"
            local a "`r(sha256)'"
            quietly _dw_sha256 using "`z'/raw/`rel'"
            if "`a'" == "`r(sha256)'" local zc "true"
        }
    }
    local d = cond("`dep'" == "1", "true", cond("`dep'" == "0", "false", ""))
    if "`bytes'" == "" local bytes .
    frame post _certdl ("`step'") ("`status'") (`bytes') ("`sha'") ("`d'") (`n') ("`zc'")
end

* The files of fixtures/download, read through file:// addresses: a first
* download, the same again, a corrected file without and with replace, a
* file cut short, and a reviewer's download into a sandbox.
program define case_download_raw
    local id download_raw
    local d "$CERT_WORK/`id'"
    mata: _cert_rmtree("`d'")
    foreach r in teams z sandbox {
        _cert_mkdirs "`d'/`r'/raw"
    }
    local fix = subinstr("$CERT_FIX", "\", "/", .)
    if !regexm("`fix'", "^(/|[A-Za-z]:)") local fix = subinstr(c(pwd), "\", "/", .) + "/`fix'"
    local site = "file://" + cond(substr("`fix'", 1, 1) == "/", "", "/") + "`fix'/download"
    local sv "$dw_verbose"
    global dw_verbose "0"
    global dw_mode "producer"
    global teamsFolder "`d'/teams"
    global teamsFolderCanonical "`d'/teams"
    global teamsRawData "`d'/teams/raw"
    global teamsRawDataCanonical "`d'/teams/raw"
    global dwZDrive "`d'/z"
    global dw_z_available "1"
    global dw_url_allowlist `""^file://""'
    local srec "$dw_records_dir"
    global dw_records_dir ""
    capture frame drop _certdl
    frame create _certdl str20 step str10 status double bytes str64 sha256 str5 same_as_deposit double downloads str5 z_copy
    local rel "census/2024/population.csv.gz"
    foreach s in first again {
        quietly dw_download_raw "`site'/population.csv.gz", to("`rel'") vintage(2024)
        _cert_dl_post `s' "`rel'" "`r(status)'" "`r(bytes)'" "`r(sha256)'" "`r(same_as_deposit)'" "`d'/z"
    }
    capture quietly dw_download_raw "`site'/population_corrected.csv.gz", to("`rel'")
    if _rc _cert_dl_post corrected "`rel'" "refused" "" "" "" "`d'/z"
    else _cert_dl_post corrected "`rel'" "`r(status)'" "`r(bytes)'" "`r(sha256)'" "`r(same_as_deposit)'" "`d'/z"
    local cut "census/2024/cut_short.csv.gz"
    capture quietly dw_download_raw "`site'/cut_short.csv.gz", to("`cut'")
    if _rc _cert_dl_post cut_short "`cut'" "refused" "" "" "" "`d'/z"
    else _cert_dl_post cut_short "`cut'" "`r(status)'" "`r(bytes)'" "`r(sha256)'" "`r(same_as_deposit)'" "`d'/z"
    foreach s in members members_cut_short {
        local to "census/2024/two_`s'.csv.gz"
        capture quietly dw_download_raw "`site'/two_`s'.csv.gz", to("`to'")
        if _rc _cert_dl_post `s' "`to'" "refused" "" "" "" "`d'/z"
        else _cert_dl_post `s' "`to'" "`r(status)'" "`r(bytes)'" "`r(sha256)'" "`r(same_as_deposit)'" "`d'/z"
    }
    local nl = char(10)
    mata: _cert_put("`d'/list.csv", "key,url,rel_path`nl'population,`site'/population_corrected.csv.gz,`rel'`nl'codes,`site'/codes.zip,census/2024/codes.zip`nl'")
    capture frame drop _certgot
    quietly dw_download_files using "`d'/list.csv", sector(census) vintage(2024) overwrite(population) frame(_certgot)
    frame _certgot: local ng = _N
    forvalues i = 1/`ng' {
        frame _certgot {
            local k = key[`i']
            local f = file[`i']
            local st = status[`i']
            local b = bytes[`i']
            local s = sha256[`i']
            local dp = cond(missing(same_as_deposit[`i']), "", string(same_as_deposit[`i']))
        }
        _cert_dl_post list_`k' "`f'" "`st'" "`b'" "`s'" "`dp'" "`d'/z"
    }
    frame drop _certgot
    global dw_mode "reviewer"
    global teamsRawData "`d'/sandbox/raw"
    quietly dw_download_raw "`site'/population.csv.gz", to("`rel'")
    _cert_dl_post reviewer "`rel'" "`r(status)'" "`r(bytes)'" "`r(sha256)'" "`r(same_as_deposit)'" "`d'/z"
    _cert_unset dw_mode teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical dwZDrive dw_z_available dw_url_allowlist
    global dw_verbose "`sv'"
    global dw_records_dir "`srec'"
    frame _certdl {
        _cert_export `id'
    }
    frame drop _certdl
end

* The two places of the case download_kept, with the old file in each: rec 1
* writes ana's record too, and blocked names the root where a file takes the
* place of the folder _superseded.
program define _cert_dk_place
    args d rel old sha rec blocked
    foreach root in teams z {
        local f "`d'/`root'/raw/`rel'"
        local dir = substr("`f'", 1, strrpos("`f'", "/") - 1)
        _cert_mkdirs "`dir'"
        quietly copy "`old'" "`f'", replace
        if `rec' mata: _cert_put("`f'.provenance.json", subinstr("{'sha256': '`sha'', 'user': 'ana', 'metadata': {'fetched_at': '2026-12-01T05:31:00Z', 'downloads': []}}", "'", char(34)))
        if "`blocked'" == "`root'" mata: _cert_put("`dir'/_superseded", "x")
    }
end

* One download of the case: r(status), and r(code) of the last finding.
program define _cert_dk_step, rclass
    args url rel overwrite
    quietly dw_warnings, clear
    capture quietly dw_download_raw "`url'", to("`rel'") `overwrite'
    if _rc {
        return local status "refused"
        return local code "refused"
        exit
    }
    return local status "`r(status)'"
    local codes "`r(warning_codes)' `r(note_codes)'"
    local n : word count `codes'
    return local code = cond(`n' == 0, "silent", word("`codes'", `n'))
end

* 1 when the file has this SHA-256.
program define _cert_dk_is, rclass
    args f sha
    quietly _dw_sha256 using "`f'"
    return scalar is = lower("`r(sha256)'") == "`sha'"
end

* A download that replaces a file keeps it (#601): see the case's notes.
program define case_download_kept
    local id download_kept
    local d "$CERT_WORK/`id'"
    mata: _cert_rmtree("`d'")
    foreach r in teams z {
        _cert_mkdirs "`d'/`r'/raw"
    }
    local fix = subinstr("$CERT_FIX", "\", "/", .)
    if !regexm("`fix'", "^(/|[A-Za-z]:)") local fix = subinstr(c(pwd), "\", "/", .) + "/`fix'"
    local old "`fix'/download/population.csv.gz"
    local new "`fix'/download/population_corrected.csv.gz"
    local url = "file://" + cond(substr("`fix'", 1, 1) == "/", "", "/") + "`new'"
    quietly _dw_sha256 using "`old'"
    local sha = lower("`r(sha256)'")
    quietly _dw_sha256 using "`new'"
    local sha_new = lower("`r(sha256)'")
    local sv "$dw_verbose"
    local srec "$dw_records_dir"
    global dw_records_dir ""
    global dw_verbose "0"
    global dw_mode "producer"
    global teamsFolder "`d'/teams"
    global teamsFolderCanonical "`d'/teams"
    global teamsRawData "`d'/teams/raw"
    global teamsRawDataCanonical "`d'/teams/raw"
    global dwZDrive "`d'/z"
    global dw_z_available "1"
    global dw_url_allowlist `""^file://""'
    local raw "`d'/teams/raw"
    local z "`d'/z/raw"

    local rel "census/2024/population.csv.gz"
    _cert_dk_place "`d'" "`rel'" "`old'" "`sha'" 1
    _cert_dk_step "`url'" "`rel'" overwrite
    local code "`r(code)'"
    local kept "`raw'/census/2024/_superseded"
    local names : dir "`kept'" files "*", respectcase
    local names : list sort names
    local on_z : dir "`z'/census/2024/_superseded" files "*", respectcase
    local on_z : list on_z === names
    local first : word 1 of `names'
    local second : word 2 of `names'
    _cert_dk_is "`kept'/`first'" `sha'
    local bytes = r(is)
    quietly _dw_json using "`kept'/`second'", keys(user)
    local by "`r(v1)'"
    quietly _dw_json using "`raw'/`rel'.provenance.json", keys(metadata.downloads[1].replaced_sha256 metadata.downloads[1].kept_as)
    local named = "`r(v1)'" == "`sha'" & "`r(v2)'" == "_superseded/`first'"
    _cert_dk_is "`raw'/`rel'" `sha_new'
    local replaced = r(is)
    _cert_dk_is "`z'/`rel'" `sha_new'
    local replaced = `replaced' & r(is)
    _cert_dk_step "`url'" "`rel'"
    local again "`r(code)'"
    local after : dir "`kept'" files "*", respectcase
    local n_after : word count `after'

    _cert_dk_place "`d'" "hand/a.csv.gz" "`old'" "`sha'" 0
    _cert_dk_step "`url'" "hand/a.csv.gz" overwrite
    local hand : dir "`raw'/hand/_superseded" files "*", respectcase
    local n_hand : word count `hand'
    local hand : word 1 of `hand'
    local hand_ok = ustrregexm("`hand'", "^a__[0-9]{8}T[0-9]{6}Z__c50c3926[.]csv[.]gz$")

    _cert_dk_place "`d'" "z/a.csv.gz" "`old'" "`sha'" 1 z
    _cert_dk_step "`url'" "z/a.csv.gz" overwrite
    local zb "`r(status)'"
    _cert_dk_is "`raw'/z/a.csv.gz" `sha_new'
    local zb_raw = r(is)
    _cert_dk_is "`z'/z/a.csv.gz" `sha'
    local zb_z = r(is)
    _cert_dk_place "`d'" "raw/a.csv.gz" "`old'" "`sha'" 1 teams
    _cert_dk_step "`url'" "raw/a.csv.gz" overwrite
    local rb "`r(status)'"
    _cert_dk_is "`raw'/raw/a.csv.gz" `sha'
    local rb_same = r(is)
    _cert_dk_is "`z'/raw/a.csv.gz" `sha'
    local rb_same = `rb_same' & r(is)

    quietly dw_warnings, clear
    _cert_unset dw_mode teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical dwZDrive dw_z_available dw_url_allowlist
    global dw_verbose "`sv'"
    global dw_records_dir "`srec'"
    _cert_flags kept_on_z `on_z' same_bytes `bytes' record_names_it `named' replaced `replaced' by_hand_name `hand_ok' z_blocked_raw_new `zb_raw' z_blocked_z_untouched `zb_z' raw_blocked_untouched `rb_same'
    local flags `"`r(s)'"'
    _cert_json, id(`id') body(`"{"code": "`code'", "kept": ["`first'", "`second'"], `flags', "kept_record_user": "`by'", "same_again": "`again'", "kept_after_same": `n_after', "by_hand_kept": `n_hand', "z_blocked": "`zb'", "raw_blocked": "`rb'"}"')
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
