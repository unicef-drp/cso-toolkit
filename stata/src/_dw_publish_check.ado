*! version 1.1 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_publish_check -- may this file be published? (#604)
*
* Internal (dw_publish). The same in R (r/R/dw_publish.R) and Python
* (python/src/dw_publish.py); parity cases publish_check and publish_report.
*
* A file may be published when the deposit and Z: both have it and its record
* (<file>.provenance.json), and the two copies are the same: the files byte
* for byte, the records apart from the mark of a copy that a review added to
* Z: (z_copy). The record must be the file's own: the same SHA-256. The script
* that made the file is not run again. Nothing is copied. In a publisher's session each check is kept in
* <dw_records_dir>/<folder>/publish/<file>.json, also when it stops, and
* <dw_records_dir>/<folder>/report_publisher.md is made from those files.
*
*   _dw_publish_check places "<path>"
*       where the file is: r(teams) and r(z), its places in the deposit and
*       on Z: (empty when it has none); r(folder), the first folder under the
*       working or the raw data, or _root, and r(key), the path under it;
*       r(wrk), 1 for the working data; r(deposit), 1 when the deposit's
*       folder is on this machine; r(z_state): none when the profile names no
*       Z:, unreachable, or here.
*   _dw_publish_check check "<path>", indicator() vintage() sector() endpoint() dryrun(0|1) [acknowledge()]
*       makes the check. A publisher's session keeps it and stops (459) on a
*       problem; another session gets a warning for each code. Returns
*       r(decision) (ready or stopped), r(codes) and r(report).

cap program drop _dw_publish_check
program define   _dw_publish_check, rclass
    version 16
    gettoken sub 0 : 0
    if "`sub'" == "places" {
        _dw_publish_places `0'
        return add
        exit
    }
    syntax anything(name=path id="path"), INDicator(string) VINTage(string) SECtor(string) ENDpoint(string) DRYrun(integer) [ACKnowledge(string)]
    local path `path'
    local publisher = ("$dw_mode" == "publisher")

    _dw_publish_places `"`path'"'
    foreach k in teams z folder key z_state {
        local `k' `"`r(`k')'"'
    }
    local wrk = r(wrk)
    local deposit = r(deposit)
    local file = cond("`folder'" == "_root", `"`key'"', `"`folder'/`key'"')

    * The problems: p<i>_code, p<i>_text, p<i>_who (who can settle it).
    local np 0
    local producer "the producer"
    local connect "whoever publishes: connect it and call again"
    local busy "whoever publishes: call again when the file is free"
    local on_z "a reviewer's run, or the producer"

    foreach s in teams z {
        foreach x in file record {
            local `s'_`x' "not checked"
            if "`s'" == "z" & "`z_state'" == "none" local `s'_`x' "no Z:"
        }
    }
    if `"`teams'"' == "" {
        local ++np
        local p`np' `"PUBLISH_NOT_CHECKED|`file' has no place in the deposit|`producer'"'
    }
    else if !`deposit' {
        local ++np
        local p`np' `"PUBLISH_NOT_CHECKED|the deposit's folder is not on this computer|`connect'"'
    }
    else {
        _dwpc_there `"`teams'"' teams_file teams_record
    }
    if `"`teams'"' != "" & "`z_state'" != "none" {
        if "`z_state'" == "unreachable" {
            local ++np
            local p`np' `"PUBLISH_NOT_CHECKED|Z: cannot be reached|`connect'"'
        }
        else if `"`z'"' == "" {
            local ++np
            local p`np' `"PUBLISH_NOT_CHECKED|`file' has no place on Z:|`producer'"'
        }
        else _dwpc_there `"`z'"' z_file z_record
    }
    if "`teams_file'" == "missing" {
        local ++np
        local p`np' `"PUBLISH_FILE_MISSING|`file' is not in the deposit|`producer'"'
    }
    if "`z_file'" == "missing" {
        local ++np
        local p`np' `"PUBLISH_FILE_MISSING|`file' is not on Z:|`on_z'"'
    }
    if "`teams_record'" == "missing" {
        local ++np
        local p`np' `"PUBLISH_RECORD_MISSING|the record of `file' is not in the deposit|`producer'"'
    }
    if "`z_record'" == "missing" {
        local ++np
        local p`np' `"PUBLISH_RECORD_MISSING|the record of `file' is not on Z:|`on_z'"'
    }
    if "`teams_record'" == "made by a read" | "`z_record'" == "made by a read" {
        local ++np
        local p`np' `"PUBLISH_RECORD_MISSING|the record of `file' was made by a read, so nothing says who saved the file|`producer'"'
    }

    local sha ""
    if "`teams_file'" == "found" {
        _dwpc_hash `"`teams'"' sha
        if "`sha'" == "" {
            local ++np
            local p`np' `"PUBLISH_NOT_CHECKED|`file' could not be read in the deposit|`busy'"'
        }
    }
    local same = cond("`z_state'" == "none", "no Z:", "not checked")
    if "`teams_file'" == "found" & "`z_file'" == "found" & "`sha'" != "" {
        _dwpc_hash `"`z'"' other
        if "`other'" == "" {
            local ++np
            local p`np' `"PUBLISH_NOT_CHECKED|`file' could not be read on Z:|`busy'"'
        }
        else {
            local same = cond("`sha'" == "`other'", "yes", "no")
            if "`same'" == "no" {
                _dw_same_record `"`teams'"' `"`z'"'
                if r(same) local same "yes"
            }
            if "`same'" == "no" {
                local ++np
                local p`np' `"PUBLISH_COPIES_DIFFER|the deposit and Z: hold different versions of `file'|`producer'"'
            }
        }
    }
    if "`teams_record'" == "found" & "`z_record'" == "found" {
        _dwpc_hash `"`teams'.provenance.json"' ha
        _dwpc_hash `"`z'.provenance.json"' hb
        local eq = "`ha'" == "`hb'" & "`ha'" != ""
        if !`eq' {
            _dw_same_record `"`teams'.provenance.json"' `"`z'.provenance.json"'
            local eq = r(same)
        }
        if !`eq' {
            if "`same'" == "yes" local same "no"
            local ++np
            local p`np' `"PUBLISH_COPIES_DIFFER|the deposit and Z: hold different records of `file'|`producer'"'
        }
    }
    else if "`same'" == "yes" local same "not checked"

    * What the record says, and the review.
    foreach k in produced_by produced_at produced_with rec_sha review reviewed_by {
        local `k' ""
    }
    if "`teams_record'" == "found" {
        quietly _dw_json using `"`teams'.provenance.json"', ///
            keys(user written_at sha256 written_with.language written_with.version written_with.toolkit)
        if r(ok) {
            forvalues i = 1/6 {
                local r`i' ""
                if "`r(t`i')'" == "string" mata: st_local("r`i'", st_global("r(v`i')"))
            }
            local produced_by `"`macval(r1)'"'
            local rec_sha = lower(`"`r3'"')
            local produced_with = strtrim(`"`r4' `r5'"')
            if `"`r6'"' != "" local produced_with = `"`produced_with'"' + cond(`"`produced_with'"' == "", "", ", ") + `"cso-toolkit `r6'"'
            local produced_at `"`r2'"'
            quietly _dw_iso_ms `"`r2'"'
            if !missing(r(ms)) local produced_at = string(r(ms), "%tcCCYY-NN-DD!THH:MM:SS") + "Z"
        }
    }
    * SharePoint changes an Office file when it is uploaded, with no change to
    * its data, so another SHA-256 than the record's says nothing about it. Of
    * an Excel file, the record may have the checksum of the content.
    local describes "not known"
    local judged 0
    if "`sha'" != "" & "`rec_sha'" != "" {
        _dw_fits_record `"`teams'"', sha(`sha') record(`"`teams'.provenance.json"')
        local describes "`r(fits)'"
        local judged = r(judged)
    }
    if "`describes'" == "no" & `judged' {
        local ++np
        local p`np' `"PUBLISH_RECORD_DIFFERS|`file' is not the file its record describes: the record has another SHA-256|`producer'"'
    }

    * In a project that sets places, Git has the record as well.
    _dw_manifest state `"`path'"'
    local m_status "`r(status)'"
    local m_branch `"`r(branch)'"'
    local m_commit "`r(commit)'"
    local pull "the producer (dw_commit_manifests, then push) or whoever publishes (pull the branch)"
    if "`m_status'" == "not known" {
        local ++np
        local p`np' `"PUBLISH_NOT_CHECKED|git does not answer, so nothing says whether the manifest of `file' is committed|whoever publishes (check that git is installed and that the project is a Git repository)"'
    }
    if "`m_status'" == "missing" {
        local ++np
        local p`np' `"PUBLISH_MANIFEST_MISSING|this branch has no manifest of `file'|`pull'"'
    }
    if "`m_status'" == "not committed" {
        local ++np
        local p`np' `"PUBLISH_MANIFEST_MISSING|the manifest of `file' is not committed|`pull'"'
    }
    if "`m_status'" == "differs" {
        local ++np
        local p`np' `"PUBLISH_MANIFEST_DIFFERS|the manifest of `file' in this branch describes another version than the deposit has|`pull'"'
    }

    * How old the frozen fetches are that the record names as inputs (#603).
    * What acknowledge() accepts: a<i>, code|text.
    local na 0
    local nf 0
    local named 0
    local judge "the producer (with a new fetch) or whoever publishes (with acknowledge)"
    if "`teams_record'" == "found" {
        _dw_fetch_age behind `"`teams'.provenance.json"'
        local named = r(named)
        local nf = r(n)
        local state "`r(state)'"
        forvalues i = 1/`nf' {
            foreach k in api key at age {
                local f`i'_`k' `"`r(`k'`i')'"'
            }
        }
    }
    if "`state'" == "unreachable" {
        local ++np
        local p`np' `"PUBLISH_NOT_CHECKED|the deposit's raw data folder was not found, so the age of the frozen fetches behind `file' is not known|`connect'"'
    }
    local sources ""
    forvalues i = 1/`nf' {
        local a `"`f`i'_api'"'
        local sources : list sources | a
        _dw_fetch_age limits `a', fn(dw_publish)
        local limit "`r(max_age)'"
        local spread "`r(spread)'"
        if "`limit'" == "" | "`f`i'_age'" == "" continue
        if `f`i'_age' <= `limit' continue
        local t `"FETCH_OLD|the frozen fetch `a'/`f`i'_key' behind `file' is `f`i'_age' days old, and the project's limit for `a' is `limit'"'
        if `: list posof "FETCH_OLD" in acknowledge' {
            local ++na
            local a`na' `"`t'|"'
        }
        else {
            local ++np
            local p`np' `"`t'|`judge'"'
        }
    }
    foreach a of local sources {
        local times ""
        forvalues i = 1/`nf' {
            if `"`f`i'_api'"' == `"`a'"' local times `"`times' `"`f`i'_key'|`f`i'_at'"'"'
        }
        _dw_fetch_age apart `times'
        if missing(r(days)) continue
        if r(days) <= `spread' continue
        local t `"FETCH_DATES_MIXED|the frozen fetches of `a' behind `file' were made `r(days)' days apart (`r(text)')"'
        if `: list posof "FETCH_DATES_MIXED" in acknowledge' {
            local ++na
            local a`na' `"`t'|"'
        }
        else {
            local ++np
            local p`np' `"`t'|`judge'"'
        }
    }

    local rdir = strtrim(`"$dw_records_dir"')
    if `"`rdir'"' != "" {
        if !ustrregexm(`"`rdir'"', "^([A-Za-z]:|[/\\~])") {
            if `"$projectFolder"' == "" {
                if `publisher' _dw_warn REVIEW_NO_FOLDER, fn(dw_publish) ///
                    message("The global dw_records_dir is a relative folder and the global projectFolder is not set; no publication record was written.") ///
                    why("the publication record goes to the project's folder for records.") ///
                    fix("run the project profile, or give dw_records_dir as a full path.")
                local rdir ""
            }
            else local rdir `"$projectFolder/`rdir'"'
        }
    }
    local rdir = subinstr(`"`rdir'"', "\", "/", .)
    if `"`rdir'"' != "" & `wrk' mata: _dwpc_review(st_local("rdir") + "/" + st_local("folder") + "/review.yml")
    if "`review'" == "" local review "no review found"

    * The codes, in the order they stop: each once.
    local codes ""
    foreach c in PUBLISH_NOT_CHECKED PUBLISH_FILE_MISSING PUBLISH_RECORD_MISSING PUBLISH_COPIES_DIFFER PUBLISH_RECORD_DIFFERS ///
        PUBLISH_MANIFEST_MISSING PUBLISH_MANIFEST_DIFFERS FETCH_OLD FETCH_DATES_MIXED {
        forvalues i = 1/`np' {
            if strpos(`"`p`i''"', "`c'|") == 1 & !`: list c in codes' local codes "`codes' `c'"
        }
    }
    local codes = strtrim("`codes'")
    local decision = cond(`np', "stopped", "ready")

    * Keep the check, and write the folder's report from all that are kept.
    local report ""
    if `publisher' & `"`rdir'"' != "" {
        local base `"`rdir'/`folder'"'
        local out `"`base'/publish/`key'.json"'
        quietly _dw_files mkdir `"`=substr(`"`out'"', 1, strrpos(`"`out'"', "/") - 1)'"'
        _dw_current_user me
        quietly _dw_utc
        local now "`r(now)'"
        _dw_written_with ww
        mata: _dwpc_record(st_local("out"))
        quietly _dw_files list `"`base'/publish"', pattern("[.]json$")
        local kept `"`r(files)'"'
        mata: _dwpc_R = J(0, 26, "")
        mata: _dwpc_P = _dwpc_F = _dwpc_A = _dwpc_M = J(0, 1, "")
        foreach f of local kept {
            quietly _dw_json using `"`base'/publish/`f'"', keys(format file decision indicator vintage sector ///
                endpoint submitted checked_by checked_at sha256 record_describes_file produced_by produced_at ///
                produced_with review reviewed_by teams.file teams.record z.file z.record same codes problems ok ///
                inputs_named fetches acknowledged)
            if !r(ok) continue
            if `"`r(v1)'"' != "dw_publish.record/1" continue
            local nprob = cond("`r(t24)'" == "array", real("0`r(v24)'"), 0)
            local nfetch = cond("`r(t27)'" == "array", real("0`r(v27)'"), 0)
            local nack = cond("`r(t28)'" == "array", real("0`r(v28)'"), 0)
            mata: _dwpc_R = _dwpc_R \ _dwpc_row(26)
            if !`nfetch' mata: _dwpc_F = _dwpc_F \ ("- " + st_global("r(v2)") + ": " + (st_global("r(t26)") != "true" ? "not known, its record names no inputs." : (st_global("r(t27)") == "array" ? "none among the inputs its record names." : "not known, the deposit's raw data folder was not found.")))
            quietly _dw_json using `"`base'/publish/`f'"', keys(manifest.status manifest.branch manifest.commit)
            if "`r(v1)'" != "" mata: _dwpc_M = _dwpc_M \ ("- " + _dwpc_R[rows(_dwpc_R), 2] + ": " + st_global("r(v1)") + (st_global("r(v2)") == "" ? "" : ", branch " + st_global("r(v2)")) + (st_global("r(v3)") == "" ? "" : ", commit " + substr(st_global("r(v3)"), 1, 8)) + ".")
            forvalues i = 1/`nfetch' {
                quietly _dw_json using `"`base'/publish/`f'"', keys(fetches[`i'].api fetches[`i'].fetch_key fetches[`i'].fetched_at fetches[`i'].age_days)
                mata: _dwpc_F = _dwpc_F \ ("- " + _dwpc_R[rows(_dwpc_R), 2] + ": " + st_global("r(v1)") + "/" + st_global("r(v2)") + ", " + (st_global("r(v4)") == "" ? "fetch time not known" : "fetched at " + st_global("r(v3)") + ", " + st_global("r(v4)") + " days old") + ".")
            }
            forvalues i = 1/`nack' {
                quietly _dw_json using `"`base'/publish/`f'"', keys(acknowledged[`i'].code acknowledged[`i'].text)
                mata: _dwpc_A = _dwpc_A \ ("- " + st_global("r(v1)") + ": " + st_global("r(v2)") + ". Accepted by " + _dwpc_R[rows(_dwpc_R), 9] + ", " + _dwpc_R[rows(_dwpc_R), 10] + ".")
            }
            forvalues i = 1/`nprob' {
                quietly _dw_json using `"`base'/publish/`f'"', keys(problems[`i'].code problems[`i'].text problems[`i'].who)
                mata: _dwpc_P = _dwpc_P \ ("- " + st_global("r(v1)") + ": " + st_global("r(v2)") + ". Who can settle it: " + st_global("r(v3)") + ".")
                mata: _dwpc_R[rows(_dwpc_R), 23] = _dwpc_R[rows(_dwpc_R), 23] + " " + st_global("r(v1)")
            }
        }
        local report `"`base'/report_publisher.md"'
        mata: _dwpc_report(st_local("report"), st_local("folder"), _dwpc_R, _dwpc_P, _dwpc_F, _dwpc_A, _dwpc_M)
        mata: mata drop _dwpc_R _dwpc_P _dwpc_F _dwpc_A _dwpc_M
        _dw_review filesread `"`base'"', folder(`"`folder'"') role(publisher)
    }

    * Say it: a stop for a publisher, warnings for a producer.
    foreach c of local codes {
        local text ""
        local who ""
        forvalues i = 1/`np' {
            * A publisher's stop names everything, so that one call is enough.
            if !`publisher' & strpos(`"`p`i''"', "`c'|") != 1 continue
            mata: _dwpc_part(st_local("p`i'"))
            local text = cond(`"`text'"' == "", `"`part2'"', `"`text'; `part2'"')
            if strpos(`"; `who'; "', `"; `part3'; "') == 0 local who = cond(`"`who'"' == "", `"`part3'"', `"`who'; `part3'"')
        }
        local lead = cond(`publisher', "Not published:", "A publisher's session would stop here:")
        local tail ""
        local why "a file is published only when the deposit and Z: hold the same file and the same record, and the record is that file's."
        if inlist("`c'", "FETCH_OLD", "FETCH_DATES_MIXED") {
            local why "a frozen fetch never expires, so whether data of that age can go out is for a person to say."
            if `publisher' local tail " To accept it: acknowledge(`codes')."
        }
        if `"`report'"' != "" local tail `"`tail' The report is `report'."'
        _dw_warn `c', fn(dw_publish) `=cond(`publisher', "rc(459)", "")' path(`"`path'"') message(`"`lead' `text'."') ///
            why("`why'") ///
            fix(`"`who' can settle it.`tail'"')
    }
    return local report `"`report'"'
    return local codes "`codes'"
    return local decision "`decision'"
end

* Where the file is; see above.
cap program drop _dw_publish_places
program define   _dw_publish_places, rclass
    version 16
    args path
    local path = subinstr(`"`path'"', "\", "/", .)
    local teams ""
    local z ""
    * A producer's file of the repository, in a project that sets places: a
    * reviewer's sandbox may be a folder of the repository.
    if "$dw_mode" == "producer" & strtrim(`"$rootFolder"') != "" {
        _dw_swap_root `"`path'"' `"$rootFolder"'
        if r(under) {
            capture quietly _dw_where `"`path'"', fn(dw_use)
            if !_rc {
                if r(set) & `"`r(teams)'"' != "" local path `"`r(teams)'"'
            }
        }
    }
    if strtrim(`"$dwZDrive"') != "" & strtrim(`"$teamsFolderCanonical"') != "" {
        _dw_swap_root `"`path'"' `"$dwZDrive"' `"$teamsFolderCanonical"'
        local teams `"`r(path)'"'
    }
    if `"`teams'"' == "" {
        quietly dw_is_canonical `"`path'"'
        if r(canonical) {
            _dw_normpath `"`path'"', keepcase
            local teams `"`r(path)'"'
        }
        else {
            _dw_places `"`path'"'
            local teams `"`r(teams)'"'
        }
    }
    if `"`teams'"' != "" {
        _dw_swap_root `"`teams'"' `"$teamsFolderCanonical"' `"$dwZDrive"'
        local z `"`r(path)'"'
    }
    * A profile that says whether Z: is there names one.
    local z_state "unreachable"
    if strtrim(`"$dwZDrive$network_root$zDrive$dw_z_available"') == "" local z_state "none"
    else if strtrim(`"$dwZDrive"') != "" & inlist(lower(strtrim("$dw_z_available")), "1", "true", "yes", "on", "t") {
        mata: st_local("there", strofreal(direxists(st_global("dwZDrive"))))
        if `there' local z_state "here"
    }
    local folder "_root"
    local key = substr(`"`path'"', strrpos(`"`path'"', "/") + 1, .)
    local wrk 0
    local deposit 0
    if `"`teams'"' != "" {
        foreach g in teamsWrkDataCanonical teamsRawDataCanonical teamsFolderCanonical {
            _dw_swap_root `"`teams'"' `"${`g'}"'
            local rel `"`r(rel)'"'
            if `"`rel'"' == "" continue
            local cut = strpos(`"`rel'"', "/")
            if `cut' {
                local folder = substr(`"`rel'"', 1, `cut' - 1)
                local key = substr(`"`rel'"', `cut' + 1, .)
            }
            else local key `"`rel'"'
            local wrk = ("`g'" == "teamsWrkDataCanonical")
            mata: st_local("deposit", strofreal(direxists(st_global(st_local("g")))))
            continue, break
        }
    }
    return scalar deposit = `deposit'
    return scalar wrk = `wrk'
    return local z_state "`z_state'"
    return local key `"`key'"'
    return local folder `"`folder'"'
    return local z `"`z'"'
    return local teams `"`teams'"'
end

* found or missing: the file and the record beside it. A record that a read made
* is not the producer's: nobody recorded who saved the file.
cap program drop _dwpc_there
program define   _dwpc_there
    args f a b
    mata: st_local("x", fileexists(st_local("f")) ? "found" : "missing")
    mata: st_local("y", fileexists(st_local("f") + ".provenance.json") ? "found" : "missing")
    if "`y'" == "found" {
        capture quietly _dw_json using `"`f'.provenance.json"'
        if "`r(top)'" == "read" local y "made by a read"
    }
    c_local `a' "`x'"
    c_local `b' "`y'"
end

* The SHA-256 of a file, empty when it cannot be read.
cap program drop _dwpc_hash
program define   _dwpc_hash
    args f a
    capture quietly _dw_sha256 using `"`f'"'
    c_local `a' "`=cond(_rc, "", lower("`r(sha256)'"))'"
end

capture mata: mata drop _dwpc_part()
capture mata: mata drop _dwpc_row()
capture mata: mata drop _dwpc_q()
capture mata: mata drop _dwpc_nq()
capture mata: mata drop _dwpc_put()
capture mata: mata drop _dwpc_review()
capture mata: mata drop _dwpc_record()
capture mata: mata drop _dwpc_some()
capture mata: mata drop _dwpc_who()
capture mata: mata drop _dwpc_report()

mata:

/* code|text|who into the caller's part1, part2 and part3. */
void _dwpc_part(string scalar p)
{
    real scalar a, b
    a = strpos(p, "|")
    b = strrpos(p, "|")
    st_local("part1", substr(p, 1, a - 1))
    st_local("part2", substr(p, a + 1, b - a - 1))
    st_local("part3", substr(p, b + 1, .))
}

/* The values _dw_json has just returned: strings, and true or false. */
string rowvector _dwpc_row(real scalar n)
{
    string rowvector v
    string scalar t
    real scalar i
    v = J(1, n, "")
    for (i = 1; i <= n; i++) {
        t = st_global("r(t" + strofreal(i) + ")")
        if (t == "string" | t == "true" | t == "false") v[i] = (t == "string" ? st_global("r(v" + strofreal(i) + ")") : t)
    }
    return(v)
}

/* A string as JSON. */
string scalar _dwpc_q(string scalar s)
{
    string scalar bs, dq, t
    bs = char(92)
    dq = char(34)
    t = subinstr(subinstr(s, bs, bs + bs), dq, bs + dq)
    t = subinstr(subinstr(subinstr(t, char(10), bs + "n"), char(13), bs + "r"), char(9), bs + "t")
    return(dq + t + dq)
}
string scalar _dwpc_nq(string scalar s) return(s == "" ? "null" : _dwpc_q(s))

void _dwpc_put(string scalar file, string colvector L)
{
    real scalar fh, i
    if (fileexists(file)) unlink(file)
    fh = fopen(file, "w")
    for (i = 1; i <= rows(L); i++) fwrite(fh, L[i] + char(10))
    fclose(fh)
}

/* What the review file (dw_save in reviewer mode) says about the file: into
   the caller's review and reviewed_by. */
void _dwpc_review(string scalar file)
{
    string colvector L
    string scalar key, t, status, who, was, bs, dq
    real scalar i, in

    if (!fileexists(file)) return
    bs = char(92)
    dq = char(34)
    L = cat(file)
    key = "  " + _dwpc_q(st_local("key")) + ":"
    in = 0
    status = who = was = ""
    for (i = 1; i <= rows(L); i++) {
        t = subinstr(L[i], char(13), "")
        if (substr(t, 1, 4) != "    ") {
            in = (t == key)
            continue
        }
        if (!in) continue
        t = strtrim(t)
        if (substr(t, 1, 8) == "status: ") status = subinstr(substr(t, 9, .), dq, "")
        else if (substr(t, 1, 10) == "reviewer: " & t != "reviewer: null") {
            who = substr(t, 12, strlen(t) - 12)
            who = subinstr(subinstr(subinstr(who, bs + bs, char(1)), bs + dq, dq), char(1), bs)
        }
        else if (substr(t, 1, 11) == "deposited: " & ustrregexm(t, "sha256: .([0-9a-fA-F]{64})")) was = strlower(ustrregexs(1))
    }
    if (!anyof(("same", "same rows", "differs", "not deposited", "not checked"), status)) return
    st_local("review", st_local("sha") != "" & was != st_local("sha") ? "of another version" : status)
    st_local("reviewed_by", who)
}

/* The publication record of one file. Reads the caller's locals. */
void _dwpc_record(string scalar file)
{
    string colvector L, P
    string rowvector c
    string scalar s, comma, w
    real scalar i, np, n

    c = tokens(st_local("codes"))
    s = ""
    for (i = 1; i <= cols(c); i++) s = s + (i > 1 ? ", " : "") + _dwpc_q(c[i])
    np = strtoreal(st_local("np"))
    P = J(0, 1, "")
    for (i = 1; i <= np; i++) {
        _dwpc_part(st_local("p" + strofreal(i)))
        comma = (i < np ? "," : "")
        P = P \ "    {" + _dwpc_q("code") + ": " + _dwpc_q(st_local("part1")) + ", " + _dwpc_q("text") + ": " +
            _dwpc_q(st_local("part2")) + ", " + _dwpc_q("who") + ": " + _dwpc_q(st_local("part3")) + "}" + comma
    }
    L = (`"  "format": "dw_publish.record/1","') \
        (`"  "file": "' + _dwpc_q(st_local("key")) + ",") \
        (`"  "folder": "' + _dwpc_q(st_local("folder")) + ",") \
        (`"  "decision": "' + _dwpc_q(st_local("decision")) + ",") \
        (`"  "codes": ["' + s + "],") \
        (`"  "indicator": "' + _dwpc_q(st_local("indicator")) + ",") \
        (`"  "vintage": "' + _dwpc_q(st_local("vintage")) + ",") \
        (`"  "sector": "' + _dwpc_q(st_local("sector")) + ",") \
        (`"  "endpoint": "' + _dwpc_q(st_local("endpoint")) + ",") \
        (`"  "dry_run": "' + (st_local("dryrun") == "1" ? "true" : "false") + ",") \
        (`"  "submitted": false,"') \
        (`"  "checked_by": "' + _dwpc_q(st_local("me")) + ",") \
        (`"  "checked_at": "' + _dwpc_q(st_local("now")) + ",") \
        (`"  "written_with": "' + st_local("ww") + ",") \
        (`"  "sha256": "' + _dwpc_nq(st_local("sha")) + ",") \
        (`"  "record_describes_file": "' + _dwpc_q(st_local("describes")) + ",") \
        (`"  "produced_by": "' + _dwpc_nq(st_local("produced_by")) + ",") \
        (`"  "produced_at": "' + _dwpc_nq(st_local("produced_at")) + ",") \
        (`"  "produced_with": "' + _dwpc_nq(st_local("produced_with")) + ",") \
        (`"  "review": "' + _dwpc_q(st_local("review")) + ",") \
        (`"  "reviewed_by": "' + _dwpc_nq(st_local("reviewed_by")) + ",") \
        (`"  "teams": {"file": "' + _dwpc_q(st_local("teams_file")) + `", "record": "' + _dwpc_q(st_local("teams_record")) + "},") \
        (`"  "z": {"file": "' + _dwpc_q(st_local("z_file")) + `", "record": "' + _dwpc_q(st_local("z_record")) + "},") \
        (`"  "same": "' + _dwpc_q(st_local("same")) + ",") \
        (`"  "inputs_named": "' + (st_local("named") == "1" ? "true" : "false") + ",")
    n = strtoreal(st_local("nf"))
    if (n) L = L \ (`"  "fetches": ["')
    else L = L \ (`"  "fetches": "' + (anyof(("unknown", "unreachable"), st_local("state")) ? "null," : "[],"))
    for (i = 1; i <= n; i++) {
        w = "f" + strofreal(i) + "_"
        s = "    {" + _dwpc_q("api") + ": " + _dwpc_q(st_local(w + "api")) + ", " + _dwpc_q("fetch_key") + ": " + _dwpc_q(st_local(w + "key"))
        if (st_local(w + "at") != "") s = s + ", " + _dwpc_q("fetched_at") + ": " + _dwpc_q(st_local(w + "at"))
        if (st_local(w + "age") != "") s = s + ", " + _dwpc_q("age_days") + ": " + st_local(w + "age")
        L = L \ (s + "}" + (i < n ? "," : ""))
    }
    if (n) L = L \ "  ],"
    n = strtoreal(st_local("na"))
    if (n) L = L \ (`"  "acknowledged": ["')
    else L = L \ (`"  "acknowledged": [],"')
    for (i = 1; i <= n; i++) {
        _dwpc_part(st_local("a" + strofreal(i)))
        L = L \ ("    {" + _dwpc_q("code") + ": " + _dwpc_q(st_local("part1")) + ", " + _dwpc_q("text") + ": " + _dwpc_q(st_local("part2")) + "}" + (i < n ? "," : ""))
    }
    if (n) L = L \ "  ],"
    s = (st_local("m_status") != "" ? "," : "")
    if (np) L = L \ (`"  "problems": ["') \ P \ ("  ]" + s)
    else L = L \ (`"  "problems": []"' + s)
    if (s != "") L = L \ (`"  "manifest": {"status": "' + _dwpc_q(st_local("m_status")) + `", "branch": "' + _dwpc_nq(st_local("m_branch")) + `", "commit": "' + _dwpc_nq(st_local("m_commit")) + "}")
    _dwpc_put(file, "{" \ L \ "}")
}

/* The values that are not empty, each once, in byte order. */
string colvector _dwpc_some(string colvector x)
{
    string colvector y
    y = J(0, 1, "")
    if (rows(x)) y = select(x, x :!= "")
    return(rows(y) ? uniqrows(y) : J(0, 1, ""))
}
string scalar _dwpc_who(string colvector names, string colvector times, string scalar none)
{
    string colvector n, t
    n = _dwpc_some(names)
    if (!rows(n)) return(none)
    t = _dwpc_some(times)
    return(invtokens(n', ", ") + (rows(t) ? ", " + t[rows(t)] : ""))
}

/* The publisher's report, from the publication records of a folder and
   nothing else. The columns of R are the keys asked of _dw_json, in order. */
void _dwpc_report(string scalar file, string scalar folder, string matrix R, string colvector P, string colvector F, string colvector A, string colvector M)
{
    string colvector out, w
    string rowvector order
    string scalar all, stopped, t
    real scalar i, any

    all = invtokens(R[., 23]')
    order = ("PUBLISH_NOT_CHECKED", "PUBLISH_FILE_MISSING", "PUBLISH_RECORD_MISSING", "PUBLISH_COPIES_DIFFER", "PUBLISH_RECORD_DIFFERS",
             "PUBLISH_MANIFEST_MISSING", "PUBLISH_MANIFEST_DIFFERS", "FETCH_OLD", "FETCH_DATES_MIXED")
    stopped = ""
    for (i = 1; i <= cols(order); i++) {
        if (strpos(all, order[i])) stopped = stopped + (stopped == "" ? "" : ", ") + order[i]
    }
    w = _dwpc_some(R[., 15])
    t = _dwpc_who(R[., 13], R[., 14], "not recorded")
    if (rows(w)) t = t + ", " + invtokens(w', ", ")
    out = ("# Publisher's report: " + folder) \ "" \
        ("> - **Produced by:** " + t) \
        ("> - **Reviewed by:** " + _dwpc_who(R[., 17], J(0, 1, ""), "no review found")) \
        ("> - **Checked by:** " + _dwpc_who(R[., 9], R[., 10], "not recorded")) \
        "> - **Mode:** publisher" \ "" \
        ("**Decision:** " + (stopped == "" ? "ready" : "stopped: " + stopped)) \ "" \
        "**Script rerun:** no (the check reads the two places)" \ "" \
        "| File | Checksum | File on Teams | Record on Teams | File on Z: | Record on Z: | Same |" \
        "|---|---|---|---|---|---|---|"
    for (i = 1; i <= rows(R); i++) {
        out = out \ ("| " + subinstr(R[i, 2], "|", char(92) + "|") + " | " + (R[i, 11] == "" ? "not known" : substr(R[i, 11], 1, 12)) +
            " | " + R[i, 18] + " | " + R[i, 19] + " | " + R[i, 20] + " | " + R[i, 21] + " | " + R[i, 22] + " |")
    }
    out = out \ "" \ "## Review" \ ""
    for (i = 1; i <= rows(R); i++) out = out \ ("- " + R[i, 2] + ": " + R[i, 16] + (R[i, 17] == "" ? "" : ", by " + R[i, 17]))
    any = 0
    for (i = 1; i <= rows(R); i++) {
        if (R[i, 12] != "no") continue
        if (!any) out = out \ "" \ "## Records that do not describe their file" \ ""
        any = 1
        out = out \ ("- " + R[i, 2] + ": its record has another SHA-256" +
            (ustrregexm(R[i, 2], "[.](xls[xmb]?|doc[xm]?|ppt[xm]?)$", 1) & !strpos(R[i, 23], "PUBLISH_RECORD_DIFFERS") ?
             "; SharePoint changes an Office file on upload, so this does not stop it." : ", so the file was changed after it was saved."))
    }
    if (rows(M)) out = out \ "" \ "## Manifests in Git" \ "" \ M
    out = out \ "" \ "## Frozen fetches behind the files" \ "" \ F
    if (rows(A)) out = out \ "" \ "## Accepted by the publisher" \ "" \ A
    out = out \ "" \ "## Submitted" \ ""
    for (i = 1; i <= rows(R); i++) {
        t = (R[i, 8] == "true" ? "submitted" : (R[i, 3] == "ready" ? "not submitted (dry run)" : "not submitted (stopped)"))
        out = out \ ("- " + R[i, 2] + ": " + t + "; indicator " + R[i, 4] + ", vintage " + R[i, 5] + ", sector " + R[i, 6] + ", endpoint " + R[i, 7])
    }
    out = out \ "" \ "## What stops it, and who can settle it" \ ""
    _dwpc_put(file, out \ (rows(P) ? P : "Nothing."))
}

end
