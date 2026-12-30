*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_sync_places -- bring the places of a file or a folder in step.
*
* For a project whose cso_project.yml sets places (from v0.23.0). The sibling
* of dw_sync_places() in R (r/R/dw_places.R) and Python
* (python/src/dw_places.py): the same questions in the same order; parity case
* places_sync. See the help file.

cap program drop dw_sync_places
program define dw_sync_places, rclass
    version 16
    syntax anything(name=path id="path") [, BYhand(string) TAKEover DRYrun VERBOSE NOVERBOSE DEBUG]
    local path `path'
    local verbose = "`noverbose'" == "" & ("$dw_verbose" != "0" | "$dw_debug" == "1" | "`verbose'`debug'" != "")
    local fn "dw_sync_places"
    if !inlist("`byhand'", "", "repo", "teams", "z") {
        noi di as error "{phang}[cso_toolkit.`fn'] byhand() must be repo, teams or z.{p_end}"
        noi di as error "{phang}  Why: it says where the file was placed, and that file is the one that counts.{p_end}"
        noi di as error "{phang}  Fix: name the place, or leave it out.{p_end}"
        exit 198
    }
    _dw_mode, fn(`fn')
    local other "this one is a $dw_mode's"
    if "$dw_mode" == "" local other "this session has no dw_mode"
    if "$dw_mode" != "producer" _dw_warn WRITE_NOT_ALLOWED, fn(`fn') rc(459) ///
        message(`"Only a producer's session does this, and `other'."') ///
        why("it writes in the places that keep a project's data, or commits their records.") ///
        fix("ask the producer, or run it in a producer session.")

    * The files of the folder in the three places, by their project names.
    _dw_normpath `"`path'"', keepcase
    local path `"`r(path)'"'
    _dw_where `"`path'/x"', fn(`fn')
    if !r(set) {
        noi di as error `"{phang}[cso_toolkit.`fn'] `path' is not in the raw or the working data of a project that sets -places-.{p_end}"'
        noi di as error "{phang}  Why: the block -places- in cso_project.yml says where the original of each data file is kept, and this is for those files.{p_end}"
        noi di as error "{phang}  Fix: give a folder or a file of the raw or the working data; templates/cso_project.yml has an example of the block.{p_end}"
        exit 459
    }
    foreach k in name repo teams z {
        local `k' `"`r(`k')'"'
        local `k' = substr(`"``k''"', 1, max(0, strlen(`"``k''"') - 2))
    }
    local canon = cond(substr(`"`name'/"', 1, 4) == "raw/", `"$teamsRawDataCanonical"', `"$teamsWrkDataCanonical"')
    mata: st_local("on_teams", strofreal(st_local("teams") != "" & direxists(st_local("canon"))))
    if !`on_teams' _dw_warn SAVE_PLACE_NOT_REACHED, fn(`fn') path(`"`path'"') ///
        message("The Teams folder cannot be reached, so nothing was synchronised.") ///
        why("without it nobody can tell which files are missing or different.") ///
        fix("check that the Teams folder is synchronised on this computer and that the profile points to it, and load the profile again.")
    mata: st_local("z_here", strofreal(st_local("z") != "" & direxists(st_global("dwZDrive"))))
    if !`z_here' local z ""
    mata: _dwsy_list(st_local("name"), (st_local("repo"), st_local("teams"), st_local("z")))
    local looked `"`repo'; `teams'"'
    if `"`z'"' != "" local looked `"`looked'; `z'"'
    if "`one'" == "" _dw_warn FILE_NOT_FOUND, fn(`fn') rc(601) path(`"`path'"') ///
        message(`"`name' was not found. Looked in: `looked'."') ///
        fix("check the name, and that the Teams folder is synchronised on this computer.")
    if `"$dwZDrive"' != "" & !`z_here' _dw_warn SAVE_NO_Z_COPY, fn(`fn') path(`"`path'"') ///
        message("Z: is not connected, so nothing was compared with it or copied to it.") ///
        why("Z: may have an earlier version of a file, or none, and dw_publish does not accept a file that Z: lacks.") ///
        fix("connect Z:, load the profile again, and call again.")

    local whys ""
    local size 0
    forvalues i = 1/`n' {
        _dwsy_one `"`f`i''"', one(`one') zhere(`z_here') byhand(`byhand') `takeover' `dryrun'
        foreach k in status record made {
            local `k'`i' "`r(`k')'"
        }
        local bytes`i' = r(bytes)
        local size = `size' + `bytes`i'' * `: word count `made`i'''
        local why `"`r(why)'"'
        if `"`why'"' != "" & `"`whys'"' != "" local whys `"`whys'; "'
        local whys `"`whys'`why'"'
        return scalar bytes`i' = `bytes`i''
        return local made`i' "`made`i''"
        return local record`i' "`record`i''"
        return local status`i' "`status`i''"
        return local file`i' `"`f`i''"'
    }
    return scalar n = `n'

    * Say what was done, and stop when a copy could not be made.
    local counts ""
    foreach s in same copied replaced differs deleted changed failed bare odd {
        local n_`s' 0
        local l_`s' ""
        local p_`s' ""
        forvalues i = 1/`n' {
            local hit = "`status`i''" == "`s'"
            if "`s'" == "bare" local hit = "`record`i''" == "none" & "`status`i''" != "failed"
            if "`s'" == "odd" local hit = inlist("`status`i''", "differs", "changed")
            if !`hit' continue
            local ++n_`s'
            if `n_`s'' == 1 local p_`s' `"`f`i''"'
            if `n_`s'' <= 5 local l_`s' `"`l_`s''`=cond(`n_`s'' == 1, "", ", ")'`f`i''"'
        }
        if `n_`s'' > 5 local l_`s' `"`l_`s'' and `=`n_`s'' - 5' more"'
        if inlist("`s'", "bare", "odd") continue
        return scalar n_`s' = `n_`s''
        if `n_`s'' local counts "`counts'`=cond("`counts'" == "", ": ", ", ")'`n_`s'' `s'"
    }
    if `verbose' noi di as txt `"{pstd}`fn': `n' file(s) in `path'`counts'`=cond(`size' > 0, "; " + strtrim(string(`size' / 1e6, "%20.1f")) + " MB of copies", "")'`=cond("`dryrun'" == "", ".", ". Nothing was written (dryrun).")'{p_end}"'
    if `n_odd' _dw_warn PLACES_DIFFER, fn(`fn') path(`"`p_odd'"') ///
        message(`"`n_odd' file(s) are not the same in every place, or are not the ones their records describe, and were left as they are: `l_odd'."') ///
        why("nothing here says which version is right.") ///
        fix("read the file with dw_use, which brings the deposit's newer version here; or name the one file and where the right version is: dw_sync_places <file>, byhand(teams).")
    if `n_deleted' _dw_warn USE_LOCAL_COPY, fn(`fn') path(`"`p_deleted'"') ///
        message(`"`n_deleted' file(s) were deleted from the deposit since they were last read or saved here, and were not put back: `l_deleted'."') ///
        why("somebody may have meant to delete them.") fix("to put one back, name the file itself: dw_sync_places <file>.")
    if `n_bare' _dw_warn PLACES_NO_RECORD, fn(`fn') path(`"`p_bare'"') ///
        message(`"`n_bare' file(s) have no record of who saved them: `l_bare'."') ///
        why("no function of the toolkit wrote them, so nothing says where they come from, and dw_publish stops on them.") ///
        fix("if you placed them, say where, and their records are written: byhand(teams).")
    if `n_failed' _dw_warn SAVE_COPY_FAILED, fn(`fn') path(`"`p_failed'"') ///
        message(`"`n_failed' file(s) could not be copied to every place, or their record could not be written: `l_failed'."') ///
        why(`"`whys'."') ///
        fix("check that the folder can be written to, that no program has the file open and that the disk has room, then call again: what was done stays.")
end

* Synchronise one file: r(status), r(record), r(made), r(bytes) and r(why).
cap program drop _dwsy_one
program define _dwsy_one, rclass
    version 16
    syntax anything(name=name), ONE(integer) ZHERE(integer) [BYhand(string) TAKEover DRYrun]
    local name `name'
    local ext ".provenance.json"
    local canon = cond(substr(`"`name'"', 1, 4) == "raw/", `"$teamsRawDataCanonical"', `"$teamsWrkDataCanonical"')
    local below = substr(`"`name'"', 5, .)
    _dw_where `"`canon'/`below'"', fn(dw_sync_places)
    foreach k in home root repo teams z {
        local `k' `"`r(`k')'"'
    }
    if !`zhere' local z ""
    local every "repo teams"
    if `"`z'"' != "" local every "repo teams z"
    * The record says where the original is; else the file's folder does.
    foreach p of local every {
        capture quietly _dw_json using `"``p''`ext'"', keys(places.repo places.teams places.z)
        if _rc continue
        if r(ok) != 1 continue
        local own ""
        local i 0
        foreach k in repo teams z {
            local ++i
            if "`r(v`i')'" == "original" local own "`own' `k'"
        }
        if `: word count `own'' != 1 continue
        local home = strtrim("`own'")
        continue, break
    }
    local has ""
    foreach k of local every {
        _dw_base key using `"``k''"'
        local key_`k' "`r(key)'"
        * The data of a file kept on Teams or Z: are not in the repository.
        if "`k'" == "repo" & "`home'" != "repo" & "`byhand'" != "repo" local key_repo ""
        if "`key_`k''" != "" local has "`has' `k'"
    }
    _dw_base get, root(`"`root'"') name(`"`name'"')
    local base "`r(key)'"
    local deposit = cond("`home'" == "z" & `"`z'"' != "", "z", "teams")
    return local record "not checked"
    return scalar bytes = 0
    if "`has'" == "" {
        return local status "deleted"
        exit
    }
    local hand = "`byhand'" != "" & `: list byhand in has'
    if "`byhand'" != "" & !`hand' & `one' _dw_warn FILE_NOT_FOUND, fn(dw_sync_places) rc(601) path(`"`name'"') ///
        message(`"`name' is not in the place that byhand() names (`byhand')."') ///
        fix("name the place where the file is:`has'.")
    * The deposit decides, then the repository, then the other shared place.
    local from "`byhand'"
    if !`hand' {
        local order "`deposit' repo teams z"
        local order : list order & has
        local from : word 1 of `order'
    }
    quietly _dw_files size `"``from''"'
    return scalar bytes = r(size)
    local odd ""
    foreach k of local has {
        if "`key_`k''" != "`key_`from''" local odd "`odd' `k'"
    }
    if "`odd'" != "" & !(`hand' & `one') {
        return local status "differs"
        exit
    }
    if !`hand' & "`key_`deposit''" == "" & "`base'" != "" & !`one' {
        return local status "deleted"
        exit
    }
    local overrode ""
    if `: list deposit in odd' & "`key_`deposit''" != "`base'" {
        if "`takeover'" == "" _dw_warn FILE_DIFFERS, fn(dw_sync_places) path(`"``deposit''"') ///
            message(`"`name' was not replaced: `=cond("`deposit'" == "z", "Z:", "the deposit")' has a file that this copy of the repository has not read."') ///
            why("it may be a colleague's newer version.") ///
            fix("compare the two files; if the one placed by hand is right, pass -takeover-, which the record keeps.")
        local overrode = cond("`base'" == "", "never_read", "deposit_changed")
    }

    * The record that describes the file, the deposit's first.
    quietly _dw_sha256 using `"``from''"'
    local sha = lower("`r(sha256)'")
    tempfile txt
    local record "none"
    local other 0
    local order "`deposit' repo `every'"
    local order : list uniq order
    foreach p of local order {
        capture quietly _dw_json using `"``p''`ext'"', keys(places.z)
        if _rc continue
        if r(ok) != 1 continue
        local had_z "`r(v1)'"
        _dw_fits_record `"``from''"', sha(`sha') record(`"``p''`ext'"')
        * Without a checksum of the content nobody can tell for an Office file.
        if "`r(fits)'" == "no" & r(judged) {
            local other 1
            continue
        }
        quietly copy `"``p''`ext'"' `"`txt'"', replace
        local record "same"
        continue, break
    }
    if "`record'" == "none" & !`hand' & `other' {
        return local status "changed"
        exit
    }

    local want = cond("`home'" == "repo", "`every'", subinstr("`every'", "repo ", "", 1))
    local make ""
    foreach k of local want {
        if "`k'" != "`from'" & (!`: list k in has' | `: list k in odd') local make "`make' `k'"
    }
    local make = strtrim("`make'")
    local status = cond("`odd'" != "", "replaced", cond("`make'" != "", "copied", "same"))
    if "`record'" == "none" & `hand' local record "by hand"
    if "`dryrun'" != "" {
        return local status "`status'"
        return local record "`record'"
        return local made "`make'"
        exit
    }
    if "`home'" == "repo" _dw_save_places git `"`repo'"', root(`"`root'"')

    local failed ""
    local why ""
    foreach k of local make {
        local bad ""
        if `: list k in odd' {
            quietly _dw_sha256 using `"``k''"'
            quietly _dw_download keep `"``k''"' "`=lower("`r(sha256)'")'"
            if `"`r(kept)'"' == "" {
                local bad `"`r(why)'"'
                if c(stata_version) < 17 local bad "the earlier file could not be kept, which needs Stata 17 or later"
            }
        }
        if `"`bad'"' == "" {
            _dw_save_places put `"``from''"' `"``k''"' "`sha'" 0
            if !r(done) local bad "the copy could not be made"
        }
        if `"`bad'"' == "" continue
        local failed "`failed' `k'"
        if `"`why'"' != "" local why `"`why'; "'
        local why `"`why'``k'': `bad'"'
    }
    local good : list has | make
    local good : list good - failed

    local p_repo = cond("`home'" == "repo", "original", "manifest only")
    local p_teams = cond("`home'" == "teams", "original", cond(`: list posof "teams" in good', "copy", "failed"))
    local p_z = cond(`"$dwZDrive"' == "", "not used", cond(!`zhere', "not connected", cond(`: list posof "z" in good', "copy", "failed")))
    if "`home'" == "z" local p_z "original"
    else if "`p_z'" == "not connected" & "`record'" != "none" & inlist("`had_z'", "copy", "original") local p_z "`had_z'"
    if "`record'" == "by hand" {
        local content ""
        if ustrregexm(`"`name'"', "[.]xls[xm]$", 1) {
            quietly _dw_content_sha256 using `"``from''"'
            local content "`r(sha256)'"
        }
        _dw_written_with ww
        quietly _dw_utc
        local now "`r(now)'"
        _dw_current_user me
        quietly _dw_files mtime `"``from''"'
        local mtime "`r(mtime)'"
        quietly _dw_files size `"``from''"'
        local bytes = strofreal(r(size), "%20.0f")
        mata: _dwsy_by_hand(st_local("txt"))
    }
    if "`record'" != "none" {
        foreach k of local every {
            if "`k'" != "repo" & !`: list k in good' continue
            local rec `"``k''`ext'"'
            * The same record keeps its bytes, and on Z: the mark of a reviewer's copy.
            local use `"`txt'"'
            if "`record'" != "by hand" {
                _dw_manifest same `"`rec'"' `"`txt'"'
                if r(same) local use `"`rec'"'
            }
            local folder = substr(`"`rec'"', 1, strrpos(`"`rec'"', "/") - 1)
            capture quietly _dw_files mkdir `"`folder'"'
            local done 0
            capture mata: st_local("done", strofreal(_dwsy_record(st_local("use"), st_local("rec"), st_local("name"), (st_local("p_repo"), st_local("p_teams"), st_local("p_z")))))
            if _rc {
                if !`: list k in failed' local failed "`failed' `k'"
                if `"`why'"' != "" local why `"`why'; "'
                local why `"`why'`rec': the record could not be written"'
            }
            else if `done' & "`record'" == "same" local record "updated"
        }
    }
    if "`failed'" == "" & (`hand' | "`base'" == "" | `: list posof "repo" in good') ///
        _dw_base set, root(`"`root'"') name(`"`name'"') key(`key_`from'')
    local made : list make - failed
    return local status = cond("`failed'" == "", "`status'", "failed")
    return local record "`record'"
    return local made "`made'"
    return local why `"`why'"'
end

capture mata: mata drop _dwsy_get()
capture mata: mata drop _dwsy_put()
capture mata: mata drop _dwsy_q()
capture mata: mata drop _dwsy_walk()
capture mata: mata drop _dwsy_list()
capture mata: mata drop _dwsy_by_hand()
capture mata: mata drop _dwsy_record()
mata:
string scalar _dwsy_get(string scalar f)
{
    real scalar fh
    string scalar s
    string matrix b
    fh = fopen(f, "r")
    s = ""
    while ((b = fread(fh, 65536)) != J(0, 0, "")) s = s + b
    fclose(fh)
    return(s)
}

void _dwsy_put(string scalar f, string scalar s)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, s)
    fclose(fh)
}

/* A string as JSON; null when it is empty. */
string scalar _dwsy_q(string scalar s)
{
    string scalar bs, dq
    if (s == "") return("null")
    bs = char(92)
    dq = char(34)
    return(dq + subinstr(subinstr(s, bs, bs + bs), dq, bs + dq) + dq)
}

/* The files under root/rel, relative, without those that are nobody's data:
   records, kept copies, hidden and unfinished files. */
string colvector _dwsy_walk(string scalar root, string scalar rel)
{
    string colvector out, f, d
    string scalar here
    real scalar i
    here = (rel == "" ? root : root + "/" + rel)
    out = J(0, 1, "")
    f = dir(here, "files", "*", 0)
    for (i = 1; i <= rows(f); i++) {
        if (ustrregexm(f[i], "^([.]|~[$])|[.]provenance[.]json$|[.](tmp|part)$|^(Thumbs[.]db|desktop[.]ini)$", 1)) continue
        out = out \ (rel == "" ? f[i] : rel + "/" + f[i])
    }
    d = dir(here, "dirs", "*", 0)
    for (i = 1; i <= rows(d); i++) {
        if (substr(d[i], 1, 1) == "." | substr(d[i], 1, 2) == "~$" | strlower(d[i]) == "_superseded") continue
        out = out \ _dwsy_walk(root, rel == "" ? d[i] : rel + "/" + d[i])
    }
    return(out)
}

/* The caller's f<i> and n: the project names. one is 1 when the path is one
   file, 0 when it is a folder, and empty when it is in none of the places. */
void _dwsy_list(string scalar name, string rowvector at)
{
    string colvector L
    real scalar i, folder
    st_local("n", "0")
    st_local("one", "")
    L = J(0, 1, "")
    folder = 0
    for (i = 1; i <= cols(at); i++) {
        if (at[i] == "") continue
        if (direxists(at[i])) {
            folder = 1
            L = L \ _dwsy_walk(at[i], "")
        }
        else if (fileexists(at[i])) {
            st_local("f1", name)
            st_local("n", "1")
            st_local("one", "1")
            return
        }
    }
    if (!folder) return
    st_local("one", "0")
    if (rows(L)) L = uniqrows(L)
    for (i = 1; i <= rows(L); i++) st_local("f" + strofreal(i), name + "/" + L[i])
    st_local("n", strofreal(rows(L)))
}

/* The record of a file placed by hand, from the caller's locals. */
void _dwsy_by_hand(string scalar f)
{
    string scalar s, dq, nl, a, name
    dq = char(34)
    nl = "," + char(10)
    a = "  " + dq
    name = st_local("name")
    s = "{" + char(10) + a + "path" + dq + ": " + _dwsy_q(name) + nl
    if (strlower(substr(name, -3, 3)) == ".gz") name = substr(name, 1, strlen(name) - 3)
    name = substr(name, strrpos(name, "/") + 1, .)
    s = s + a + "format" + dq + ": " + dq + (strpos(name, ".") ? strlower(substr(name, strrpos(name, ".") + 1, .)) : "") + dq + nl +
        a + "record_origin" + dq + ": " + dq + "by hand" + dq + nl +
        a + "written_at" + dq + ": " + _dwsy_q(st_local("now")) + nl +
        a + "user" + dq + ": " + _dwsy_q(st_local("me")) + nl +
        a + "dw_mode" + dq + ": " + dq + "producer" + dq + nl +
        a + "written_with" + dq + ": " + st_local("ww") + nl +
        a + "vintage" + dq + ": null" + nl +
        a + "sha256" + dq + ": " + _dwsy_q(st_local("sha")) + nl
    if (st_local("content") != "") s = s + a + "content_sha256" + dq + ": " + _dwsy_q(st_local("content")) + nl
    s = s + a + "places" + dq + ": {}" + nl
    if (st_local("overrode") != "") {
        s = s + a + "takeover" + dq + ": {" + dq + "user" + dq + ": " + _dwsy_q(st_local("me")) + ", " + dq + "at" + dq + ": " +
            _dwsy_q(st_local("now")) + ", " + dq + "overrode" + dq + ": [" + _dwsy_q(st_local("overrode")) + "]}" + nl
    }
    a = "    " + dq
    s = s + "  " + dq + "metadata" + dq + ": {" + char(10) +
        a + "placed_in" + dq + ": " + _dwsy_q(st_local("byhand")) + nl +
        a + "file_time" + dq + ": " + _dwsy_q(st_local("mtime")) + nl +
        a + "bytes" + dq + ": " + st_local("bytes") + char(10) + "  }" + char(10) + "}" + char(10)
    _dwsy_put(f, s)
}

/* A record's text with the file's project name and the block places, written
   when it is not what the file has. Returns whether it was. */
real scalar _dwsy_record(string scalar from, string scalar to, string scalar name, string rowvector P)
{
    string scalar s, q, nl, block, x
    real scalar p, e
    q = char(34)
    nl = char(10)
    s = subinstr(_dwsy_get(from), char(13) + nl, nl)
    if (ustrregexm(s, q + "path" + q + "\s*:\s*" + q + "(\\.|[^" + q + "\\])*" + q)) {
        x = ustrregexs(0)
        p = strpos(s, x)
        s = substr(s, 1, p - 1) + q + "path" + q + ": " + _dwsy_q(name) + substr(s, p + strlen(x), .)
    }
    block = q + "places" + q + ": {" + nl + "    " + q + "repo" + q + ": " + q + P[1] + q + "," + nl +
        "    " + q + "teams" + q + ": " + q + P[2] + q + "," + nl + "    " + q + "z" + q + ": " + q + P[3] + q + nl + "  }"
    p = strpos(s, q + "places" + q + ": {")
    if (p) {
        e = strpos(substr(s, p, .), "}")
        s = substr(s, 1, p - 1) + block + substr(s, p + e, .)
    }
    else {
        e = strrpos(s, "}")
        x = substr(s, 1, e - 1)
        while (strlen(x) & strpos(" " + char(9) + nl, substr(x, -1, 1))) x = substr(x, 1, strlen(x) - 1)
        s = x + (substr(x, -1, 1) == "{" ? "" : ",") + nl + "  " + block + nl + substr(s, e, .)
    }
    if (fileexists(to)) if (_dwsy_get(to) == s) return(0)
    _dwsy_put(to, s)
    return(1)
}
end
