*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_download_files -- download a list of source files, and keep a manifest.
*
* Stata sibling of R's dw_download_files() (r/R/dw_download.R) and Python's
* (python/src/dw_download.py). Downloads each file of a list as
* dw_download_raw does, such as the files of one edition of a source. A
* file that fails does not stop the others: the errors come together at
* the end.
*
*   dw_download_files [using list.csv] , sector(name) [vintage(string)
*       overwrite(keys) frame(name)]
*
* The list has one row per file and the columns key (a short name,
* different for each file), url and rel_path: a CSV file named with using,
* or the data in memory.
*
* When the project profile sets $dw_records_dir, the download leaves
* download.json in a folder of its own beside the folders of the runs,
* <dw_records_dir>/<sector>/runs/<run>/, where <run> is the time the
* download began (UTC), the mode and the user, as dw_run names a run. It
* has one entry for every file of the list, also for one that failed, and
* is written before the errors stop the command. A producer's download
* copies the folder to the shared stores, where it is added and never
* replaced; a reviewer's stays on the reviewer's computer.
*
* overwrite() names the files that may be replaced; only a producer may use
* it. It was replace() before v0.21.0; that name stops.
*
* Needs Stata 17 or later, as dw_download_raw does.

cap program drop dw_download_files
program define   dw_download_files, rclass
    version 16
    syntax [using/] , [ SECtor(string) VINtage(string) OVERWRITE(string) FRAME(name) FILLZ(string) REPLACE(string) ]
    local fn "dw_download_files"
    if `"`replace'"' != "" _dw_args renamed `fn' replace() overwrite()
    _dw_z_check setting, fn(`fn') value(`"`fillz'"')
    local fillz "`r(fill)'"
    if `"`overwrite'"' != "" _dw_args producer `fn' "a downloaded file"
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")

    * The list, read without touching the data in memory.
    local n 0
    local listok 1
    if `"`using'"' != "" {
        tempname lf
        capture confirm file `"`using'"'
        if _rc local listok 0
        else {
            capture frame create `lf'
            capture frame `lf': import delimited using `"`using'"', varnames(1) stringcols(_all) encoding("utf-8") clear
            if _rc local listok 0
        }
        local from "`lf'"
    }
    else local from "`c(frame)'"
    if `listok' {
        frame `from' {
            foreach v in key url rel_path {
                capture confirm string variable `v'
                if _rc local listok 0
            }
            if `listok' {
                local n = _N
                forvalues i = 1/`n' {
                    local key`i' = strtrim(key[`i'])
                    local url`i' = strtrim(url[`i'])
                    local rel`i' = strtrim(rel_path[`i'])
                }
            }
        }
    }
    if `"`using'"' != "" capture frame drop `lf'
    if !`listok' | `n' == 0 {
        noi di as error "{phang}[cso_toolkit.`fn'] The list must have at least one row and the columns key, url and rel_path.{p_end}"
        noi di as error "{phang}  Why: it lists the files to download: a short name, the address and the place of each.{p_end}"
        noi di as error "{phang}  Fix: name a CSV file with using, for example one kept with the project's metadata, or have the list as the data in memory, its three columns as text.{p_end}"
        exit 198
    }
    local bad 0
    forvalues i = 1/`n' {
        if `"`key`i''"' == "" | `"`url`i''"' == "" | `"`rel`i''"' == "" local bad 1
        if ustrregexm(`"`key`i''"', "[ " + char(34) + "]") local bad 1
        forvalues j = 1/`=`i' - 1' {
            if `"`key`i''"' == `"`key`j''"' | `"`rel`i''"' == `"`rel`j''"' local bad 1
        }
    }
    if `bad' {
        noi di as error "{phang}[cso_toolkit.`fn'] The list has an empty value, a key with a space, or the same key or rel_path twice.{p_end}"
        noi di as error "{phang}  Why: each file is named by its key and saved in a place of its own.{p_end}"
        noi di as error "{phang}  Fix: give every row a key, an address and a place, each key and place once.{p_end}"
        exit 198
    }
    if !ustrregexm(`"`sector'"', "^[A-Za-z0-9._-]+$") | ustrregexm(`"`sector'"', "^-|-$") {
        noi di as error "{phang}[cso_toolkit.`fn'] sector() must be one name, of letters, digits, dots, dashes and underscores.{p_end}"
        noi di as error "{phang}  Why: the manifest of the download goes to the sector's folder of the records.{p_end}"
        noi di as error "{phang}  Fix: pass the sector's short name, such as sector(census).{p_end}"
        exit 198
    }
    local keys ""
    forvalues i = 1/`n' {
        local keys `"`keys' `key`i''"'
    }
    local unknown : list overwrite - keys
    if `"`unknown'"' != "" {
        noi di as error `"{phang}[cso_toolkit.`fn'] overwrite() names a file that is not in the list: `unknown'{p_end}"'
        noi di as error `"{phang}  Why: it takes the keys of the files that may replace a different file (the keys are:`keys').{p_end}"'
        noi di as error "{phang}  Fix: name the files by their key.{p_end}"
        exit 198
    }

    * The folder of this download in the records of the runs, when the
    * profile says where they are.
    _dw_mode, fn(dw_download_files) notpublisher("downloads nothing")
    local mode "$dw_mode"
    if "`mode'" == "" local mode "local"
    _dw_current_user me, session
    quietly _dw_utc
    local started "`r(now)'"
    if "`started'" == "" local started = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%tcCCYY-NN-DD!THH:MM:SS")
    mata: _dwdf_folder()
    if `"`run_dir'"' == "" & `verbose' noi di as txt "{pstd}[cso_toolkit.`fn'] No manifest of this download is written: the project profile does not set the global dw_records_dir.{p_end}"

    local n_failed 0
    local n_before = 0$DW_WARN_N
    forvalues i = 1/`n' {
        local rep : list posof `"`key`i''"' in overwrite
        local opt = cond(`rep', "overwrite", "")
        _dw_download `"`url`i''"' , to(`"`rel`i''"') vintage(`"`vintage'"') fillz(`fillz') `opt'
        local file`i' = subinstr(`"`rel`i''"', "\", "/", .)
        if r(ok) {
            local status`i' "`r(status)'"
            local bytes`i' = r(bytes)
            local sha`i' "`r(sha256)'"
            local lm`i' `"`r(last_modified)'"'
            local dep`i' "`r(same_as_deposit)'"
            local z`i' "`r(z)'"
            local zby`i' `"`r(z_filled_by)'"'
            local err`i' ""
        }
        else {
            local ++n_failed
            local status`i' "failed"
            local bytes`i' ""
            local sha`i' ""
            local lm`i' ""
            local dep`i' ""
            local what`i' `"`r(what)'"'
            local why`i' `"`r(why)'"'
            local fix`i' `"`r(fix)'"'
        }
    }

    local record ""
    if `"`run_dir'"' != "" {
        quietly _dw_utc
        local finished "`r(now)'"
        if "`finished'" == "" local finished = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%tcCCYY-NN-DD!THH:MM:SS")
        capture quietly dw_toolkit_version
        local toolkit "`r(version)'"
        local branch `"$repoBranch"'
        local commit `"$repoCommit"'
        if `"`branch'"' == "" | `"`commit'"' == "" {
            capture quietly _dw_git using `"`root'/.git"'
            if !_rc {
                if `"`branch'"' == "" local branch `"`r(branch)'"'
                if `"`commit'"' == "" local commit = substr(`"`r(commit)'"', 1, 7)
            }
        }
        mata: _dwdf_manifest()
        if "`wrote'" == "1" {
            local record `"`run_dir'/download.json"'
            if `verbose' noi di as txt `"{pstd}[cso_toolkit.`fn'] Manifest: `record'{p_end}"'
            local n_nocopy 0
            if "`mode'" == "producer" mata: _dwdf_mirror()
            forvalues i = 1/`n_nocopy' {
                _dw_warn DOWNLOAD_RECORD_NOT_COPIED, fn(`fn') ///
                    message(`"The record of this download was not copied to `nocopy`i''."') ///
                    why("the folder for records there cannot be written to; the download itself is not affected.") ///
                    fix(`"copy the folder `run_dir' there by hand."')
            }
        }
        else {
            _dw_warn DOWNLOAD_NO_MANIFEST, fn(`fn') ///
                message(`"The manifest of this download could not be written in `run_dir'."') ///
                why("the records folder cannot be written to; the files themselves are not affected.") ///
                fix("check the records folder, then call again.")
        }
    }

    if "`frame'" != "" {
        capture frame drop `frame'
        frame create `frame' str244 key strL file str10 status double bytes str64 sha256 str40 last_modified byte same_as_deposit str11 z str80 z_filled_by
        forvalues i = 1/`n' {
            if "`status`i''" == "failed" continue
            local d = cond("`dep`i''" == "", ".", "`dep`i''")
            frame post `frame' (`"`key`i''"') (`"`file`i''"') ("`status`i''") (`bytes`i'') ("`sha`i''") (`"`lm`i''"') (`d') ("`z`i''") (`"`zby`i''"')
        }
    }
    local statuses ""
    local shas ""
    forvalues i = 1/`n' {
        local statuses "`statuses' `status`i''"
        local shas `"`shas' "`sha`i''""'
    }
    return scalar n = `n'
    return scalar n_failed = `n_failed'
    return local keys `"`=strtrim(`"`keys'"')'"'
    return local status "`=strtrim("`statuses'")'"
    return local sha256 `"`=strtrim(`"`shas'"')'"'
    return local record `"`record'"'
    quietly dw_warnings, from(`n_before')
    return add

    if `n_failed' {
        noi di as error "{phang}[cso_toolkit.`fn'] `n_failed' of `n' files failed:{p_end}"
        forvalues i = 1/`n' {
            if "`status`i''" != "failed" continue
            noi di as error `"{phang2}`key`i'': [cso_toolkit.dw_download_raw] `what`i''{p_end}"'
            noi di as error `"{phang3}Why: `why`i''{p_end}"'
            noi di as error `"{phang3}Fix: `fix`i''{p_end}"'
        }
        if `"`record'"' != "" noi di as error `"{phang}  Manifest: `record'{p_end}"'
        noi di as error "{phang}  Why: the other files were downloaded; each error above says what stopped its file.{p_end}"
        noi di as error "{phang}  Fix: deal with each error, then call again: a file that is already there is kept.{p_end}"
        exit 459
    }
end

capture mata: mata drop _dwdf_slash()
capture mata: mata drop _dwdf_isabs()
capture mata: mata drop _dwdf_safe()
capture mata: mata drop _dwdf_mkdirs()
capture mata: mata drop _dwdf_norm()
capture mata: mata drop _dwdf_folder()
capture mata: mata drop _dwdf_js()
capture mata: mata drop _dwdf_jn()
capture mata: mata drop _dwdf_manifest()
capture mata: mata drop _dwdf_mirror()

mata:

string scalar _dwdf_slash(string scalar p)
{
    string scalar s
    s = subinstr(strtrim(p), char(92), "/")
    while (strlen(s) > 1 & substr(s, strlen(s), 1) == "/" & !ustrregexm(s, "^[A-Za-z]:/$")) s = substr(s, 1, strlen(s) - 1)
    return(s)
}

real scalar _dwdf_isabs(string scalar p)
{
    return(ustrregexm(p, "^([A-Za-z]:|/|\\|~)") > 0)
}

string scalar _dwdf_safe(string scalar s)
{
    string scalar t
    t = ustrregexra(s, "[^A-Za-z0-9._-]+", "-")
    t = ustrregexra(t, "^-+|-+$", "")
    return(t == "" ? "unknown" : t)
}

// A folder and every missing parent; 1 when it is there at the end.
real scalar _dwdf_mkdirs(string scalar path)
{
    string scalar p, parent
    real scalar i
    p = _dwdf_slash(path)
    if (p == "" | direxists(p)) return(1)
    i = strrpos(p, "/")
    parent = (i > 1 ? substr(p, 1, i - 1) : "")
    if (parent != "" & parent != p & !direxists(parent)) (void) _dwdf_mkdirs(parent)
    (void) _mkdir(p, 1)
    return(direxists(p))
}

// A path for comparison: _dw_normpath's form.
string scalar _dwdf_norm(string scalar p)
{
    st_local("__dwdf_p", p)
    if (_stata("quietly _dw_normpath " + char(96) + char(34) + char(96) + "__dwdf_p'" + char(34) + char(39), 1)) return(_dwdf_slash(p))
    return(st_global("r(path)"))
}

// The folder of this download: <records>/<sector>/runs/<time>_<mode>_<user>,
// as dw_run names a run's folder; _2, _3 when it is taken. Leaves root,
// recdir and run_dir in the caller's locals ("" without a records folder).
void _dwdf_folder()
{
    string scalar root, rec, stem, f, base
    real scalar k
    st_local("root", "")
    st_local("recdir", "")
    st_local("run_dir", "")
    root = strtrim(st_global("projectFolder"))
    if (root == "" | !direxists(root)) return
    if (!_dwdf_isabs(root)) root = st_global("c(pwd)") + "/" + root
    root = _dwdf_slash(root)
    rec = strtrim(st_global("dw_records_dir"))
    if (rec == "") return
    rec = (_dwdf_isabs(rec) ? _dwdf_slash(rec) : root + "/" + _dwdf_slash(rec))
    stem = subinstr(subinstr(substr(st_local("started"), 1, 19), "-", ""), ":", "") + "Z_" + _dwdf_safe(st_local("mode")) + "_" + _dwdf_safe(st_local("me"))
    base = rec + "/" + _dwdf_safe(st_local("sector")) + "/runs/"
    f = base + stem
    k = 1
    while (direxists(f) | fileexists(f)) {
        k++
        f = base + stem + "_" + strofreal(k)
    }
    st_local("root", root)
    st_local("recdir", rec)
    st_local("run_dir", f)
}

string scalar _dwdf_js(string scalar s)
{
    string scalar t
    t = subinstr(s, char(92), char(92) + char(92))
    t = subinstr(t, char(34), char(92) + char(34))
    t = subinstr(t, char(10), char(92) + "n")
    t = subinstr(t, char(13), char(92) + "r")
    t = subinstr(t, char(9), char(92) + "t")
    return(char(34) + t + char(34))
}

string scalar _dwdf_jn(string scalar s)
{
    return(s == "" ? "null" : _dwdf_js(s))
}

// Write download.json in the folder of this download, from the caller's
// locals; sets wrote to 1.
void _dwdf_manifest()
{
    string colvector L
    string scalar dir, i_, dep, nl, err
    real scalar n, i, fh
    dir = st_local("run_dir")
    n = strtoreal(st_local("n"))
    L = "{"
    L = L \ ("  " + _dwdf_js("format") + ": " + _dwdf_js("dw_download.record/1") + ",")
    L = L \ ("  " + _dwdf_js("run") + ": " + _dwdf_js(substr(dir, strrpos(dir, "/") + 1, .)) + ",")
    L = L \ ("  " + _dwdf_js("started") + ": " + _dwdf_js(st_local("started")) + ",")
    L = L \ ("  " + _dwdf_js("finished") + ": " + _dwdf_js(st_local("finished")) + ",")
    L = L \ ("  " + _dwdf_js("sector") + ": " + _dwdf_js(st_local("sector")) + ",")
    L = L \ ("  " + _dwdf_js("vintage") + ": " + _dwdf_jn(st_local("vintage")) + ",")
    L = L \ ("  " + _dwdf_js("mode") + ": " + _dwdf_js(st_local("mode")) + ",")
    L = L \ ("  " + _dwdf_js("user") + ": " + _dwdf_js(st_local("me")) + ",")
    L = L \ ("  " + _dwdf_js("branch") + ": " + _dwdf_jn(st_local("branch")) + ",")
    L = L \ ("  " + _dwdf_js("commit") + ": " + _dwdf_jn(st_local("commit")) + ",")
    L = L \ ("  " + _dwdf_js("toolkit") + ": " + _dwdf_jn(st_local("toolkit")) + ",")
    L = L \ ("  " + _dwdf_js("files_listed") + ": " + strofreal(n) + ",")
    L = L \ ("  " + _dwdf_js("files_failed") + ": " + st_local("n_failed") + ",")
    L = L \ ("  " + _dwdf_js("files") + ": [")
    for (i = 1; i <= n; i++) {
        i_ = strofreal(i)
        L = L \ "    {"
        L = L \ ("      " + _dwdf_js("key") + ": " + _dwdf_js(st_local("key" + i_)) + ",")
        L = L \ ("      " + _dwdf_js("file") + ": " + _dwdf_js(st_local("file" + i_)) + ",")
        L = L \ ("      " + _dwdf_js("url") + ": " + _dwdf_js(st_local("url" + i_)) + ",")
        if (st_local("status" + i_) == "failed") {
            err = "[cso_toolkit.dw_download_raw] " + st_local("what" + i_) + char(10) + "  Why: " + st_local("why" + i_) + char(10) + "  Fix: " + st_local("fix" + i_)
            L = L \ ("      " + _dwdf_js("status") + ": " + _dwdf_js("failed") + ",")
            L = L \ ("      " + _dwdf_js("error") + ": " + _dwdf_js(err))
        }
        else {
            dep = st_local("dep" + i_)
            L = L \ ("      " + _dwdf_js("status") + ": " + _dwdf_js(st_local("status" + i_)) + ",")
            L = L \ ("      " + _dwdf_js("bytes") + ": " + st_local("bytes" + i_) + ",")
            L = L \ ("      " + _dwdf_js("sha256") + ": " + _dwdf_js(st_local("sha" + i_)) + ",")
            L = L \ ("      " + _dwdf_js("last_modified") + ": " + _dwdf_jn(st_local("lm" + i_)) + ",")
            L = L \ ("      " + _dwdf_js("same_as_deposit") + ": " + (dep == "" ? "null" : (dep == "1" ? "true" : "false")) + ",")
            L = L \ ("      " + _dwdf_js("z") + ": " + _dwdf_jn(st_local("z" + i_)) + ",")
            L = L \ ("      " + _dwdf_js("z_filled_by") + ": " + _dwdf_jn(st_local("zby" + i_)))
        }
        L = L \ ("    }" + (i < n ? "," : ""))
    }
    L = L \ "  ]" \ "}"
    if (!_dwdf_mkdirs(dir)) return
    nl = char(10)
    fh = _fopen(dir + "/download.json", "w")
    if (fh < 0) return
    for (i = 1; i <= rows(L); i++) fwrite(fh, L[i] + nl)
    fclose(fh)
    st_local("wrote", "1")
}

// Copy the folder of a producer's download to the shared stores, if they
// lack it: the same path from their own root as the records folder has
// from the project's. Add-only: a folder that a store has is never written
// into. A copy that fails warns and stops nothing.
void _dwdf_mirror()
{
    string scalar root, rec, dir, rn, dn, rel, run, sector, dest, tmp
    string colvector roots
    real scalar m, v, ok, n
    if (anyof(("0", "false", "no", "off", "f"), strlower(strtrim(st_global("dw_records_mirror"))))) return
    root = st_local("root")
    rec = st_local("recdir")
    dir = st_local("run_dir")
    v = (st_local("verbose") == "1")
    rn = _dwdf_norm(root)
    dn = _dwdf_norm(rec)
    if (substr(dn, 1, strlen(rn) + 1) != rn + "/") return
    rel = substr(_dwdf_slash(rec), strlen(_dwdf_slash(rec)) - (strlen(dn) - strlen(rn) - 1) + 1, .)
    run = substr(dir, strrpos(dir, "/") + 1, .)
    sector = _dwdf_safe(st_local("sector"))
    roots = J(0, 1, "")
    if (strtrim(st_global("teamsFolderCanonical")) != "") roots = roots \ _dwdf_slash(st_global("teamsFolderCanonical"))
    if (anyof(("1", "true", "yes", "on", "t"), strlower(strtrim(st_global("dw_z_available")))) & strtrim(st_global("dwZDrive")) != "") roots = roots \ _dwdf_slash(st_global("dwZDrive"))
    for (m = 1; m <= rows(roots); m++) {
        if (_dwdf_norm(roots[m]) == rn) continue
        dest = roots[m] + "/" + rel + "/" + sector + "/runs/" + run
        if (direxists(dest)) continue
        // Under another name first, so a copy that stops half way is not
        // taken for the folder of a download.
        tmp = roots[m] + "/" + rel + "/" + sector + "/runs/." + run + ".copying"
        ok = _dwdf_mkdirs(tmp)
        if (ok) {
            st_local("__dwdf_from", dir + "/download.json")
            st_local("__dwdf_to", tmp + "/download.json")
            st_local("__dwdf_tmp", tmp)
            st_local("__dwdf_dest", dest)
            st_local("__dwdf_ok", "")
            (void) _stata("capture java: java.nio.file.Files.copy(java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal(" + char(34) + "__dwdf_from" + char(34) + ")), java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal(" + char(34) + "__dwdf_to" + char(34) + ")), java.nio.file.StandardCopyOption.REPLACE_EXISTING); java.nio.file.Files.move(java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal(" + char(34) + "__dwdf_tmp" + char(34) + ")), java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal(" + char(34) + "__dwdf_dest" + char(34) + "))); com.stata.sfi.Macro.setLocal(" + char(34) + "__dwdf_ok" + char(34) + ", " + char(34) + "1" + char(34) + ");", 1)
            ok = (st_local("__dwdf_ok") == "1")
        }
        if (!ok) {
            if (fileexists(tmp + "/download.json")) (void) _unlink(tmp + "/download.json")
            if (direxists(tmp)) (void) _rmdir(tmp)
            if (direxists(dest)) continue
            n = strtoreal(st_local("n_nocopy")) + 1
            st_local("n_nocopy", strofreal(n))
            st_local("nocopy" + strofreal(n), roots[m] + "/" + rel)
            continue
        }
        if (v) printf("{txt}{pstd}[cso_toolkit.dw_download_files] Record copied to %s{p_end}\n", dest)
    }
}

end
