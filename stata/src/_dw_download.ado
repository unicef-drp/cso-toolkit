*! version 1.1 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_download -- download one source file into the raw data folder.
*
* Internal; dw_download_raw and dw_download_files call it. The Stata sibling
* of R's dw_download_raw() (r/R/dw_download.R) and Python's
* (python/src/dw_download.py): the same checks in the same order, the same
* provenance record, the same statuses.
*
*   _dw_download "url" , to(rel_path) [vintage(string) overwrite]
*
* It never stops with an error of its own: a caller that downloads a list
* goes on with the other files. It returns r(ok) 1 or 0 and
*   when 1: r(file) r(status) (new, same, replaced) r(bytes) r(sha256)
*           r(last_modified) r(same_as_deposit) (1, 0 or empty) r(path)
*           r(warning) (a copy to a shared store that failed)
*   when 0: r(rc) r(what) r(why) r(fix), the parts of the error envelope;
*           r(said) is 1 when they were shown already.
*
* In a project that sets places (from v0.23.0), the original's place comes
* first and the copies are those that dw_save makes; the record has the block
* places. An Excel workbook is compared by its content, since SharePoint
* rewrites the rest of one that is uploaded.
*
*   _dw_download keep "<file>" "<sha256>"
*       Keeps a file that is about to be replaced (dw_unzip): r(kept_as), or
*       r(why) when it could not be kept.
*   _dw_download there "<file>" "<sha256>" ["<content SHA-256>"]
*       r(sha256) of a file that is there, for a comparison with another one:
*       that one's, when both are workbooks with the same content. Empty: no
*       file. r(own) is its own SHA-256.
*
* The download, the server's size and checksum, and the reading of a gzip
* or zip file use Java, which Stata has from version 17. In Stata 16 the
* command refuses to download, because it could not check what it saved.
* The Java lines are single lines without braces, so that Stata 16 can
* still read this file.

cap program drop _dw_download
program define _dw_download, rclass
    version 16
    gettoken sub rest : 0
    if `"`sub'"' == "keep" {
        _dwdl_keep `rest'
        return add
        exit
    }
    if `"`sub'"' == "there" {
        _dwdl_there `rest'
        return add
        exit
    }
    global DWDL_WHAT ""
    global DWDL_WHY ""
    global DWDL_FIX ""
    global DWDL_SAID ""
    capture noisily _dwdl_body `0'
    local rc = _rc
    if `rc' == 0 {
        return add
        return scalar ok = 1
    }
    else {
        if `rc' == 1 {
            global DWDL_WHAT ""
            exit 1
        }
        if `"$DWDL_WHAT"' == "" {
            global DWDL_WHAT "The download stopped with an error that was not expected (r(`rc'))."
            global DWDL_WHY "the lines above say where it stopped."
            global DWDL_FIX "report it at https://github.com/unicef-drp/cso-toolkit/issues, with those lines."
        }
        return local what `"$DWDL_WHAT"'
        return local why `"$DWDL_WHY"'
        return local fix `"$DWDL_FIX"'
        return scalar rc = `rc'
        return scalar said = "$DWDL_SAID" == "1"
        return scalar ok = 0
    }
    global DWDL_SAID ""
    global DWDL_WHAT ""
    global DWDL_WHY ""
    global DWDL_FIX ""
end

* Leave the three parts of the envelope for _dw_download, and stop the body.
cap program drop _dwdl_stop
program define _dwdl_stop
    args rc what why fix
    global DWDL_WHAT `"`macval(what)'"'
    global DWDL_WHY `"`macval(why)'"'
    global DWDL_FIX `"`macval(fix)'"'
    exit `rc'
end

* The same, for a stop that a script can act on: its code is in the message and
* in dw_warnings.
cap program drop _dwdl_coded
program define _dwdl_coded
    args code rc what why fix path
    _dw_warn `code', fn(dw_download_raw) keeponly path(`"`path'"') ///
        message(`"`macval(what)'"') why(`"`macval(why)'"') fix(`"`macval(fix)'"')
    _dwdl_stop `rc' `"`code': `macval(what)'"' `"`macval(why)'"' `"`macval(fix)'"'
end

* The SHA-256 of a file that is there; sha when only SharePoint changed it.
cap program drop _dwdl_there
program define _dwdl_there, rclass
    args file sha content
    capture confirm file `"`file'"'
    if _rc exit
    quietly _dw_sha256 using `"`file'"'
    local own = lower("`r(sha256)'")
    return local own "`own'"
    if "`own'" != "`sha'" & "`content'" != "" {
        quietly _dw_content_sha256 using `"`file'"'
        if "`r(sha256)'" == "`content'" local own "`sha'"
    }
    return local sha256 = cond("`own'" == "", "unreadable", "`own'")
end

* Run a line of _dw_save_places, and pass its stop on in the three parts.
cap program drop _dwdl_places
program define _dwdl_places, rclass
    local before = 0$DW_WARN_N
    capture noisily _dw_save_places `0'
    local rc = _rc
    if !`rc' {
        return add
        exit
    }
    local n = 0$DW_WARN_N
    if `rc' == 1 | `n' == `before' exit `rc'
    global DWDL_SAID 1
    global DWDL_WHAT `"${DW_WARN`n'_code}: ${DW_WARN`n'_message}"'
    global DWDL_WHY `"${DW_WARN`n'_why}"'
    global DWDL_FIX `"${DW_WARN`n'_fix}"'
    exit `rc'
end

* Copy a file beside its target, then give it the target's name, so that a
* copy that stops half way never has the file's name. r(ok) 1 or 0.
cap program drop _dwdl_put
program define _dwdl_put, rclass
    args jfrom jto
    local jok ""
    capture java: java.nio.file.Path _dwdp = java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("jto")); java.nio.file.Files.createDirectories(_dwdp.getParent()); java.nio.file.Path _dwdq = java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("jto") + ".part"); java.nio.file.Files.copy(java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("jfrom")), _dwdq, java.nio.file.StandardCopyOption.REPLACE_EXISTING); java.nio.file.Files.move(_dwdq, _dwdp, java.nio.file.StandardCopyOption.REPLACE_EXISTING); com.stata.sfi.Macro.setLocal("jok", "1");
    if "`jok'" != "1" capture java: if (java.nio.file.Files.isRegularFile(_dwdq)) java.nio.file.Files.delete(_dwdq);
    return scalar ok = ("`jok'" == "1")
end

* Keep the file that a download is about to replace, and its record, in the
* folder _superseded beside it (#601), as dw_api_fetch does. A copy, not a
* move: until the new file takes its place, the file is where it was. The name
* carries the fetch time and the start of the SHA-256, so keeping the same file
* twice changes nothing. r(kept) the copy, r(kept_as) its name from the file's
* folder, r(bytes); or r(why), and nothing else, when it could not be kept.
cap program drop _dwdl_keep
program define _dwdl_keep, rclass
    args file sha
    local cut = strrpos(`"`file'"', "/")
    local dir = substr(`"`file'"', 1, `cut' - 1)
    local name = substr(`"`file'"', `cut' + 1, .)
    * csv.gz stays whole at the end of the name
    local dot = strrpos(`"`name'"', ".")
    local key = substr(`"`name'"', 1, `dot' - 1)
    local stem `"`key'"'
    if ustrregexm(`"`name'"', "^(.+?)([.][A-Za-z][A-Za-z0-9]{0,4})?[.][Gg][Zz]$") local stem = ustrregexs(1)
    local end = substr(`"`name'"', length(`"`stem'"') + 1, .)
    local stamp ""
    quietly _dw_api_versions `"`dir'"', key(`"`key'"')
    forvalues i = 1/`r(n)' {
        if lower(`"`r(path_`i')'"') != lower(`"`file'"') continue
        local stamp "`r(stamp_`i')'"
        continue, break
    }
    if length("`sha'") != 64 | "`stamp'" == "" {
        return local why "it could not be read"
        exit
    }
    local kept_as `"_superseded/`stem'__`stamp'__`=substr("`sha'", 1, 8)'`end'"'
    local kept `"`dir'/`kept_as'"'
    local now ""
    capture confirm file `"`kept'"'
    if !_rc {
        quietly _dw_sha256 using `"`kept'"'
        local now = lower("`r(sha256)'")
    }
    if "`now'" != "`sha'" {
        foreach x in ".provenance.json" "" {
            capture confirm file `"`file'`x'"'
            if _rc continue
            _dwdl_put `"`file'`x'"' `"`kept'`x'"'
            if r(ok) continue
            return local why "cannot write `kept'`x'"
            exit
        }
        quietly _dw_sha256 using `"`kept'"'
        if lower("`r(sha256)'") != "`sha'" {
            return local why "`kept' is not the same as the original"
            exit
        }
    }
    quietly _dw_files size `"`kept'"'
    return local bytes = r(size)
    return local kept `"`kept'"'
    return local kept_as `"`kept_as'"'
end

cap program drop _dwdl_body
program define _dwdl_body, rclass
    version 16
    syntax [anything(name=url everything)] , [ TO(string) VINtage(string) OVERWRITE FILLZ(string) ]
    local url `url'
    local fn "dw_download_raw"
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")

    if !ustrregexm(`"`url'"', "^(https?|file)://[^ ]+$") {
        _dwdl_stop 198 "The address must be one address that starts with http://, https:// or file://." "it is where the file is published." `"pass the full address of one file, in double quotes: dw_download_raw "https://...", to(...)."'
    }
    if strtrim(`"`to'"') == "" {
        _dwdl_stop 198 "to() must be one path." "it says where the file is saved, under the raw data folder (\$teamsRawData)." `"pass a path from the raw data folder, such as to("source/2024/file.csv.gz")."'
    }
    local rel = subinstr(`"`to'"', "\", "/", .)
    if ustrregexm(`"`rel'"', "^([A-Za-z]:|/|~)") | ustrregexm(`"`rel'"', "(^|/)[.][.](/|$)") {
        _dwdl_stop 198 `"The place must be inside the raw data folder: `to'"' `"a path with "..", a drive or a root would save the file somewhere else."' `"give a path from the raw data folder, without ".."."'
    }
    local name = substr(`"`rel'"', strrpos(`"`rel'"', "/") + 1, .)
    local type ""
    if strpos(`"`name'"', ".") local type = lower(substr(`"`name'"', strrpos(`"`name'"', ".") + 1, .))
    if !inlist("`type'", "gz", "zip", "xlsx") {
        _dwdl_coded FORMAT_NOT_SUPPORTED 198 `"`name': a file of this type cannot be checked, so it is not downloaded."' "a download is kept only when its content can be checked: .gz, .zip and .xlsx files." "download the compressed file the source publishes, or place this file by hand."
    }
    quietly _dw_url_allowed `"`url'"'
    if !r(allowed) {
        local allow `"$dw_url_allowlist"'
        if strtrim(`"`allow'"') == "" local allow "<empty>"
        _dwdl_coded NETWORK_NOT_ALLOWED 459 `"This address is not in the global dw_url_allowlist: `url'"' `"the toolkit fetches only from the sites the project profile lists (now: `allow')."' "add the site, as a quoted pattern, to the global dw_url_allowlist in the project profile."
    }
    if strtrim(`"$teamsRawData"') == "" {
        _dwdl_stop 198 "The project profile is not loaded: the global teamsRawData is not set, so nothing was downloaded." "the file is saved under the raw data folder that the profile sets." "run the project profile, then call again."
    }
    local raw = subinstr(strtrim(`"$teamsRawData"'), "\", "/", .)
    while length(`"`raw'"') > 1 & substr(`"`raw'"', -1, 1) == "/" {
        local raw = substr(`"`raw'"', 1, length(`"`raw'"') - 1)
    }
    local dest `"`raw'/`rel'"'
    _dw_mode, fn(dw_download_raw) notpublisher("downloads nothing")
    local mode "$dw_mode"
    if "`mode'" == "" local mode "unknown"
    quietly dw_is_canonical `"`dest'"'
    local iscanon = r(canonical)
    if "`mode'" == "reviewer" & `iscanon' {
        _dwdl_coded WRITE_NOT_ALLOWED 459 `"A reviewer session does not download into the deposit: `dest'"' "only a producer session writes to the deposit and to Z:." "use the profile's reviewer mode, where the raw data folder is your sandbox." `"`dest'"'
    }
    if c(stata_version) < 17 {
        _dwdl_stop 693 `"`name' was not downloaded: this command needs Stata 17 or later."' "a download is kept only when its content is checked, and Stata reads a gzip or zip file through Java, which it has from version 17." "run it in Stata 17 or later, or use dw_download_raw() in R or Python."
    }

    * The places: the raw data folder and, for a producer only, the deposit
    * (when the raw data folder is not the deposit itself) and Z:.
    local np 1
    local place1 `"`dest'"'
    local label1 "the raw data folder"
    local at 0
    if "`mode'" == "producer" {
        _dwdl_places at `"`dest'"', nocompare
        local at = r(set)
        if `at' {
            foreach k in name home root repo teams p_repo p_teams p_z {
                local `k'_at `"`r(`k')'"'
            }
            local dest `"`r(path)'"'
            local place1 `"`dest'"'
            local label1 = cond("`home_at'" == "repo", "the repository", cond("`home_at'" == "teams", "the deposit", "Z:"))
            local m_teams `"`r(teams_copy)'"'
            local m_z `"`r(z_copy)'"'
        }
        else {
            _dw_places `"`dest'"'
            local m_teams `"`r(teams)'"'
            local m_z `"`r(z)'"'
        }
        if `"`m_teams'"' != "" {
            local ++np
            local place`np' `"`m_teams'"'
            local label`np' "the deposit"
        }
        if `"`m_z'"' != "" {
            local ++np
            local place`np' `"`m_z'"'
            local label`np' "Z:"
        }
    }
    * Every record is read before anything is written.
    forvalues i = 1/`np' {
        local side`i' `"`place`i''.provenance.json"'
        mata: st_local("bad", _dwdl_record_problem(st_local("side`i'")))
        if `"`bad'"' != "" {
            _dwdl_coded RECORD_NOT_READABLE 459 `"The provenance file cannot be read: `side`i'' (`bad'). Nothing was saved."' "it holds the record of the earlier downloads of this file, which a new record would replace." "repair it, or move it away to start a new record; then call again." `"`=subinstr(`"`side`i''"', ".provenance.json", "", .)'"'
        }
        if `debug' noi di as txt `"{pstd}[cso_toolkit.`fn'] place `i': `place`i''{p_end}"'
    }

    if `verbose' noi di as txt `"{pstd}[cso_toolkit.`fn'] Downloading `name'{p_end}"'
    tempfile jtmp
    local jurl `"`url'"'
    local jok ""
    local jcode ""
    local jlen ""
    local jmd5 ""
    local jlm ""
    local jenc ""
    capture java: java.net.URLConnection _dwdc = java.net.URI.create(com.stata.sfi.Macro.getLocal("jurl")).toURL().openConnection(); _dwdc.setConnectTimeout(60000); _dwdc.setReadTimeout(1800000); _dwdc.setRequestProperty("User-Agent", "cso-toolkit"); _dwdc.setRequestProperty("Accept-Encoding", "identity"); if (_dwdc instanceof java.net.HttpURLConnection) com.stata.sfi.Macro.setLocal("jcode", Integer.toString(((java.net.HttpURLConnection) _dwdc).getResponseCode())); java.io.InputStream _dwdi = _dwdc.getInputStream(); java.nio.file.Files.copy(_dwdi, java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("jtmp")), java.nio.file.StandardCopyOption.REPLACE_EXISTING); _dwdi.close(); com.stata.sfi.Macro.setLocal("jlen", Long.toString(_dwdc.getContentLengthLong())); com.stata.sfi.Macro.setLocal("jmd5", String.valueOf(_dwdc.getHeaderField("Content-MD5"))); com.stata.sfi.Macro.setLocal("jlm", String.valueOf(_dwdc.getHeaderField("Last-Modified"))); com.stata.sfi.Macro.setLocal("jenc", String.valueOf(_dwdc.getHeaderField("Content-Encoding"))); com.stata.sfi.Macro.setLocal("jok", "1");
    local jrc = _rc
    capture java: _dwdi.close();
    if "`jok'" != "1" | (real("0`jcode'") >= 300) {
        local how "Java could not read the address (r(`jrc'))"
        if "`jcode'" != "" & real("0`jcode'") >= 300 local how "the server answered `jcode'"
        capture erase `"`jtmp'"'
        if substr("`how'", 1, 10) == "the server" _dwdl_coded SOURCE_REFUSED 631 `"`name' could not be downloaded: `how'. Nothing was saved."' `"the address is `url'"' "check the address and the connection, then call again."
        _dwdl_coded SOURCE_NO_ANSWER 631 `"`name' could not be downloaded: `how'. Nothing was saved."' `"the address is `url'"' "check the address and the connection, then call again."
    }
    foreach v in jmd5 jlm jenc {
        if `"``v''"' == "null" local `v' ""
    }
    * A body that the server encoded for the transfer has another size and
    * checksum than the file.
    if `"`jenc'"' != "" | real("`jlen'") < 0 local jlen ""
    if `"`jenc'"' != "" local jmd5 ""

    * Why the download cannot be kept: the size and checksum the server
    * gave, then the content. The first bytes are read first, because an
    * error page saved under the file's name opens as text.
    local problem ""
    quietly _dw_files size `"`jtmp'"'
    local bytes = r(size)
    if missing(`bytes') | `bytes' == 0 local problem "nothing was received"
    if "`problem'" == "" & "`jlen'" != "" {
        if `bytes' != real("`jlen'") local problem "the download is incomplete (`bytes' bytes of `jlen')"
    }
    if "`problem'" == "" & `"`jmd5'"' != "" {
        local jsum ""
        capture java: java.security.MessageDigest _dwdm = java.security.MessageDigest.getInstance("MD5"); java.io.FileInputStream _dwdf = new java.io.FileInputStream(com.stata.sfi.Macro.getLocal("jtmp")); byte[] _dwdb = new byte[1048576]; int _dwdk; while ((_dwdk = _dwdf.read(_dwdb)) > 0) _dwdm.update(_dwdb, 0, _dwdk); _dwdf.close(); com.stata.sfi.Macro.setLocal("jsum", java.util.Base64.getEncoder().encodeToString(_dwdm.digest()));
        capture java: _dwdf.close();
        if `"`jsum'"' != `"`jmd5'"' local problem "the download is damaged (its checksum is not the server's)"
    }
    if "`problem'" == "" {
        mata: st_local("starts", _dwdl_starts(st_local("jtmp")))
        if "`type'" == "gz" {
            if "`starts'" != "31 139" local problem "what the server sent is not a gzip file"
            else {
                * Java reads every member and checks the checksum and the size
                * each one gives, but it takes a file cut in the first bytes of
                * a later member for a whole one. So a member with a known text
                * is added to the end of a copy: it comes back as the last
                * bytes read only when everything before it is whole (#620).
                local jend ""
                tempfile jcopy
                capture java: java.nio.file.Path _dwdp = java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("jcopy")); java.nio.file.Files.copy(java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("jtmp")), _dwdp, java.nio.file.StandardCopyOption.REPLACE_EXISTING); java.util.zip.GZIPOutputStream _dwdo = new java.util.zip.GZIPOutputStream(new java.io.FileOutputStream(_dwdp.toFile(), true)); _dwdo.write("cso-toolkit:end".getBytes("ISO-8859-1")); _dwdo.close(); java.io.FileInputStream _dwdf = new java.io.FileInputStream(_dwdp.toFile()); java.util.zip.GZIPInputStream _dwdg = new java.util.zip.GZIPInputStream(_dwdf); byte[] _dwdb = new byte[1048576]; String _dwds = ""; int _dwdk; while ((_dwdk = _dwdg.read(_dwdb)) > 0) { int _dwdt = Math.min(_dwdk, 15); _dwds = _dwds + new String(_dwdb, _dwdk - _dwdt, _dwdt, "ISO-8859-1"); if (_dwds.length() > 15) _dwds = _dwds.substring(_dwds.length() - 15); } _dwdg.close(); com.stata.sfi.Macro.setLocal("jend", _dwds.equals("cso-toolkit:end") ? "1" : "0");
                capture java: _dwdf.close();
                capture erase `"`jcopy'"'
                if "`jend'" != "1" local problem "the gzip file cannot be read to its end"
            }
        }
        else {
            local what = cond("`type'" == "xlsx", "an Excel file", "a zip file")
            if "`starts'" != "80 75" local problem "what the server sent is not `what'"
            else {
                local jnz ""
                local jct ""
                capture java: java.util.zip.ZipFile _dwdz = new java.util.zip.ZipFile(com.stata.sfi.Macro.getLocal("jtmp")); com.stata.sfi.Macro.setLocal("jnz", Integer.toString(_dwdz.size())); com.stata.sfi.Macro.setLocal("jct", _dwdz.getEntry("[Content_Types].xml") == null ? "0" : "1"); _dwdz.close();
                capture java: _dwdz.close();
                if real("0`jnz'") < 1 local problem = "the " + substr("`what'", strpos("`what'", " ") + 1, .) + " cannot be opened"
                else if "`type'" == "xlsx" & "`jct'" != "1" local problem "what the server sent is not an Excel file"
            }
        }
    }
    if "`problem'" != "" {
        capture erase `"`jtmp'"'
        _dwdl_coded COPY_DAMAGED 459 `"`name': `problem'. Nothing was saved."' "a file that is incomplete or of another type would be read as the source's." "call again; if it happens again, open the address in a browser to see what the site sends."
    }
    quietly _dw_sha256 using `"`jtmp'"'
    local sha = lower("`r(sha256)'")
    if "`sha'" == "" {
        _dwdl_stop 601 `"`name': the downloaded file could not be hashed. Nothing was saved."' "its checksum is what the record keeps and what the files already there are compared with." "call again."
    }

    * Every place is looked at before any of them is written to.
    local content ""
    if "`type'" == "xlsx" {
        quietly _dw_content_sha256 using `"`jtmp'"'
        local content "`r(sha256)'"
    }
    local n_same 0
    local differ ""
    local differ_paths ""
    local replaced_sha ""
    local n_differ 0
    forvalues i = 1/`np' {
        _dwdl_there `"`place`i''"' "`sha'" "`content'"
        local was`i' "`r(sha256)'"
        local its`i' "`r(own)'"
        local same`i' = ("`was`i''" == "`sha'")
        local n_same = `n_same' + `same`i''
        if "`was`i''" != "" & !`same`i'' {
            local ++n_differ
            local differ = cond(`n_differ' == 1, "`label`i''", "`differ' and `label`i''")
            local differ_paths `"`differ_paths' `place`i''"'
            if `n_differ' == 1 local replaced_sha "`was`i''"
        }
    }
    if `n_differ' & "`overwrite'" == "" {
        capture erase `"`jtmp'"'
        local dofix "find out what changed; then call again with the option overwrite."
        if "$dw_mode" == "reviewer" local dofix "find out what changed. A reviewer session does not replace the file: delete the sandbox copy, then call again."
        _dwdl_coded FILE_DIFFERS 459 `"`name' is different from the file already in `differ'. Nothing was saved. (`=strtrim(`"`differ_paths'"')')"' "a file that is there is never replaced unless asked: the source may have corrected it, or the file there may be another one." "`dofix'" `"`dest'"'
    }
    * With places, a file that a colleague already saved is not new.
    local first_same = cond(`at', `n_same' > 0 & !`n_differ', `same1')
    local status = cond(`n_differ', "replaced", cond(`first_same', "same", "new"))

    * Each file that is about to be replaced is kept first, where it is
    * (#601). Where that cannot be done, the file is not replaced: in the raw
    * data folder the command stops, and elsewhere it warns, as for a failed
    * copy.
    local kept_as ""
    local n_seen 0
    forvalues i = 1/`np' {
        local nokeep`i' ""
        local kept_as`i' ""
        if "`was`i''" == "" | `same`i'' continue
        _dwdl_keep `"`place`i''"' "`was`i''"
        local nokeep`i' `"`r(why)'"'
        local kept_as`i' `"`r(kept_as)'"'
        local kbytes`i' "`r(bytes)'"
        local ++n_seen
        if `n_seen' == 1 local kept_as `"`kept_as`i''"'
        if `i' == 1 & `"`nokeep`i''"' != "" {
            capture erase `"`jtmp'"'
            _dwdl_stop 603 `"The file that would be replaced could not be kept: `place`i'' (`nokeep`i''). Nothing was replaced."' "an overwrite never drops a file that a result may have been made from." "check that you can write to the _superseded folder beside it, then call again."
        }
    }

    quietly _dw_utc
    local now "`r(now)'"
    if "`now'" == "" local now = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%tcCCYY-NN-DD!THH:MM:SS")
    _dw_current_user me
    _dw_written_with ww

    * A file that stays is described as it is: a workbook with the same content
    * can have other bytes than the ones that came now.
    local own_sha "`sha'"
    local own_bytes "`bytes'"
    local from `"`jtmp'"'
    local its_sha "`sha'"
    local its_bytes "`bytes'"
    if `first_same' & "`content'" != "" {
        forvalues i = `np'(-1)1 {
            if `same`i'' local k `i'
        }
        local its_sha "`its`k''"
        local its_path `"`place`k''"'
        quietly _dw_files size `"`its_path'"'
        local its_bytes = strofreal(r(size), "%20.0f")
    }
    tempfile side_tmp
    mata: _dwdl_write()
    if "`own_sha'" != "`sha'" local from `"`its_path'"'
    if "`wrote'" != "1" {
        capture erase `"`jtmp'"'
        _dwdl_stop 603 `"`name': the record of the download could not be written. Nothing was saved."' "the record is written to a temporary file first." "check the temporary folder (c(tmpdir)), then call again."
    }

    local warning ""
    forvalues i = 1/`np' {
        local ok 1
        local reason ""
        if `"`nokeep`i''"' != "" {
            local ok 0
            local reason `": the file there could not be kept, `nokeep`i''"'
        }
        if `ok' & !`same`i'' {
            _dwdl_put `"`from'"' `"`place`i''"'
            local ok = r(ok)
        }
        if `ok' {
            _dwdl_put `"`side_tmp'"' `"`side`i''"'
            local ok = r(ok)
        }
        if !`ok' & `i' == 1 {
            capture erase `"`jtmp'"'
            _dwdl_stop 603 `"`name': could not write `place1' or its record."' "the file or its record could not be written in the raw data folder." "close the file if it is open, check the folder, then call again."
        }
        local ok`i' `ok'
        if !`ok' {
            local warning `"`name' is saved in the raw data folder, but the copy to `label`i'' failed (`place`i'')`reason'."'
            _dw_warn DOWNLOAD_COPY_FAILED, fn(`fn') path(`"`place1'"') message(`"`warning'"') ///
                why("`label`i'' has an earlier version of the file, or none, or not its record.") ///
                fix("when `label`i'' can be reached, call again; the call completes the copy.")
            local kept_as`i' ""
        }
    }
    if `at' {
        * What became of the copies, in every record.
        forvalues i = 2/`np' {
            local k = cond("`label`i''" == "Z:", "z", "teams")
            local p_`k'_at = cond(`ok`i'', "copy", "failed")
        }
        _dw_save_places places `"`side_tmp'"', p_repo(`p_repo_at') p_teams(`p_teams_at') p_z(`p_z_at')
        forvalues i = 1/`np' {
            if `ok`i'' _dwdl_put `"`side_tmp'"' `"`side`i''"'
        }
        if "`home_at'" != "repo" _dwdl_put `"`side_tmp'"' `"`repo_at'.provenance.json"'
    }
    capture erase `"`jtmp'"'

    * What was replaced, and where the earlier file is.
    local first 0
    local where ""
    local copies ""
    local n_copies 0
    forvalues i = 1/`np' {
        if `"`kept_as`i''"' == "" continue
        if !`first' local first `i'
        local where = cond("`where'" == "", "`label`i''", "`where' and `label`i''")
        local c 0
        forvalues j = 1/`n_copies' {
            if `"`copy`j''"' == `"`kept_as`i''"' local c `j'
        }
        if `c' local in`c' "`in`c'' and `label`i''"
        else {
            local ++n_copies
            local copy`n_copies' `"`kept_as`i''"'
            local size`n_copies' "`kbytes`i''"
            local in`n_copies' "`label`i''"
        }
    }
    if `first' {
        forvalues j = 1/`n_copies' {
            local copies `"`copies'`=cond(`j' > 1, ", ", "")'`copy`j'' (`size`j'' bytes)`=cond(`n_copies' > 1, " in `in`j''", "")'"'
        }
        _dw_warn DOWNLOAD_REPLACED, fn(`fn') path(`"`place`first''"') ///
            message(`"`name' was replaced in `where' by a file that is different."') ///
            why("overwrite was given, and what the address sends now is not the file that was there.") ///
            fix(`"nothing, if you meant to bring the new file. The earlier one is kept beside it: `copies'."')
    }

    if `verbose' {
        local where = cond(`first', " (in `where')", "")
        noi di as txt `"{pstd}[cso_toolkit.`fn'] `name': `status'`where'{p_end}"'
    }
    _dw_run_list fetch `"`dest'"', fn(`fn') status(`status') url(`"`url'"')
    if `at' {
        _dwdl_places say `"`name'"', fn(`fn') path(`"`dest'"') teams(`"`teams_at'"') p_teams(`p_teams_at') p_z(`p_z_at')
        _dw_base key using `"`dest'"'
        _dw_base set, root(`"`root_at'"') name(`"`name_at'"') key(`r(key)')
    }
    local same_as_deposit ""
    if strtrim(`"$teamsRawDataCanonical"') != "" {
        local canon = subinstr(strtrim(`"$teamsRawDataCanonical"'), "\", "/", .)
        while length(`"`canon'"') > 1 & substr(`"`canon'"', -1, 1) == "/" {
            local canon = substr(`"`canon'"', 1, length(`"`canon'"') - 1)
        }
        capture confirm file `"`canon'/`rel'"'
        if !_rc {
            _dwdl_there `"`canon'/`rel'"' "`sha'" "`content'"
            local same_as_deposit = "`r(sha256)'" == "`sha'"
            local review = cond("`r(own)'" == "`sha'", "same", "same rows")
        }
    }
    * A reviewer's download that gives the deposit's file again also looks at
    * the file's place on Z:.
    local z_status ""
    local z_by ""
    if "$dw_mode" == "reviewer" & "`same_as_deposit'" == "1" {
        if "`fillz'" == "" local fillz "reproduced"
        _dw_z_check check `"`dest'"', fn(`fn') review(`review') sha(`sha') fill(`fillz')
        local z_status "`r(status)'"
        local z_by `"`r(filled_by)'"'
    }
    return local file `"`rel'"'
    return local status "`status'"
    return scalar bytes = `bytes'
    return local sha256 "`sha'"
    return local last_modified `"`jlm'"'
    return local same_as_deposit "`same_as_deposit'"
    return local z "`z_status'"
    return local z_filled_by `"`z_by'"'
    return local path `"`dest'"'
    return local warning `"`warning'"'
end

capture mata: mata drop _dwdl_slash()
capture mata: mata drop _dwdl_read()
capture mata: mata drop _dwdl_trim()
capture mata: mata drop _dwdl_split()
capture mata: mata drop _dwdl_compact()
capture mata: mata drop _dwdl_get()
capture mata: mata drop _dwdl_unq()
capture mata: mata drop _dwdl_downloads()
capture mata: mata drop _dwdl_record_problem()
capture mata: mata drop _dwdl_starts()
capture mata: mata drop _dwdl_js()
capture mata: mata drop _dwdl_jn()
capture mata: mata drop _dwdl_set()
capture mata: mata drop _dwdl_write()

mata:

string scalar _dwdl_slash(string scalar p)
{
    string scalar s
    s = subinstr(strtrim(p), char(92), "/")
    while (strlen(s) > 1 & substr(s, strlen(s), 1) == "/" & !ustrregexm(s, "^[A-Za-z]:/$")) s = substr(s, 1, strlen(s) - 1)
    return(s)
}

// A file's whole text ("" when it cannot be read).
string scalar _dwdl_read(string scalar f)
{
    real scalar fh
    string scalar s, piece
    fh = _fopen(f, "r")
    if (fh < 0) return("")
    s = ""
    while ((piece = fread(fh, 65536)) != J(0, 0, "")) s = s + piece
    fclose(fh)
    return(s)
}

// Without the white space JSON allows around a value.
string scalar _dwdl_trim(string scalar s)
{
    real scalar a, b
    real rowvector c
    c = ascii(s)
    a = 1
    b = cols(c)
    while (a <= b) {
        if (c[a] == 32 | c[a] == 9 | c[a] == 10 | c[a] == 13) a++
        else break
    }
    while (b >= a) {
        if (c[b] == 32 | c[b] == 9 | c[b] == 10 | c[b] == 13) b--
        else break
    }
    return(a > b ? "" : substr(s, a, b - a + 1))
}

// The members of a JSON object or array, as their text in the file: one
// row for each, (key, value); the key is "" in an array. The text is valid
// JSON (_dw_json read it first). Bytes are walked, not characters: the
// bytes of a character outside ASCII are never a quote or a bracket.
string matrix _dwdl_split(string scalar s0)
{
    string scalar s, t, key
    string matrix out
    real rowvector c
    real scalar i, n, depth, q, esc, start, isobj, j, m
    real rowvector k
    s = _dwdl_trim(s0)
    out = J(0, 2, "")
    n = strlen(s)
    if (n < 2) return(out)
    isobj = (substr(s, 1, 1) == "{")
    c = ascii(s)
    depth = q = esc = 0
    start = 2
    for (i = 2; i <= n; i++) {
        if (q) {
            if (esc) esc = 0
            else if (c[i] == 92) esc = 1
            else if (c[i] == 34) q = 0
            continue
        }
        if (c[i] == 34) q = 1
        else if (c[i] == 123 | c[i] == 91) depth++
        else if ((c[i] == 125 | c[i] == 93) & depth > 0) depth--
        else if ((c[i] == 44 & depth == 0) | i == n) {
            t = _dwdl_trim(substr(s, start, i - start))
            start = i + 1
            if (t == "") continue
            key = ""
            if (isobj) {
                // "key" : value -- the key ends at the first quote that is not escaped
                k = ascii(t)
                m = cols(k)
                esc = 0
                for (j = 2; j <= m; j++) {
                    if (esc) esc = 0
                    else if (k[j] == 92) esc = 1
                    else if (k[j] == 34) break
                }
                esc = 0
                key = substr(t, 2, j - 2)
                t = _dwdl_trim(substr(t, j + 1, .))
                t = _dwdl_trim(substr(t, 2, .))
            }
            out = out \ (key, t)
        }
    }
    return(out)
}

// A value's text without the white space outside its strings, so that the
// same entry written two ways compares equal.
string scalar _dwdl_compact(string scalar s)
{
    real rowvector c, keep
    real scalar i, n, q, esc
    c = ascii(s)
    n = cols(c)
    keep = J(1, n, 1)
    q = esc = 0
    for (i = 1; i <= n; i++) {
        if (q) {
            if (esc) esc = 0
            else if (c[i] == 92) esc = 1
            else if (c[i] == 34) q = 0
            continue
        }
        if (c[i] == 34) q = 1
        else if (c[i] == 32 | c[i] == 9 | c[i] == 10 | c[i] == 13) keep[i] = 0
    }
    if (!any(keep)) return("")
    return(char(select(c, keep)))
}

// The text of a member's value ("" when the object has no such member).
string scalar _dwdl_get(string matrix m, string scalar key)
{
    real scalar i
    for (i = 1; i <= rows(m); i++) if (m[i, 1] == key) return(m[i, 2])
    return("")
}

// A JSON string's text without its quotes ("" for null or anything else).
string scalar _dwdl_unq(string scalar v)
{
    if (strlen(v) < 2 | substr(v, 1, 1) != char(34)) return("")
    return(substr(v, 2, strlen(v) - 2))
}

// The downloads a record holds, each as its compact text. One download
// that is not in a list counts as a list of one.
string colvector _dwdl_downloads(string matrix top)
{
    string scalar meta, d
    string matrix el
    string colvector out
    real scalar i
    out = J(0, 1, "")
    meta = _dwdl_get(top, "metadata")
    if (substr(meta, 1, 1) != "{") return(out)
    d = _dwdl_get(_dwdl_split(meta), "downloads")
    if (substr(d, 1, 1) == "{") return(_dwdl_compact(d))
    if (substr(d, 1, 1) != "[") return(out)
    el = _dwdl_split(d)
    for (i = 1; i <= rows(el); i++) out = out \ _dwdl_compact(el[i, 2])
    return(out)
}

// Why a provenance file cannot be used, or "" when it can (or is not
// there): a record of earlier downloads is repaired, not lost.
string scalar _dwdl_record_problem(string scalar side)
{
    string scalar meta, d
    string matrix top, el
    real scalar i
    if (!fileexists(side)) return("")
    st_local("__dwdl_p", side)
    if (_stata("quietly _dw_json using " + char(96) + char(34) + char(96) + "__dwdl_p'" + char(34) + char(39) + ", keys(metadata)", 1)) return("it is not JSON")
    if (st_global("r(top)") == "read") return("")      // a record that a read made is replaced
    if (st_numscalar("r(ok)") != 1) return("it is not JSON")
    if (st_global("r(top)") == "null") return("")
    if (st_global("r(top)") != "object") return("it is not a provenance record")
    top = _dwdl_split(_dwdl_read(side))
    meta = _dwdl_get(top, "metadata")
    if (meta == "" | meta == "null") return("")
    if (substr(meta, 1, 1) != "{") return("it is not a provenance record")
    d = _dwdl_get(_dwdl_split(meta), "downloads")
    if (d == "" | d == "null" | substr(d, 1, 1) == "{") return("")
    if (substr(d, 1, 1) != "[") return("its downloads cannot be read")
    el = _dwdl_split(d)
    for (i = 1; i <= rows(el); i++) if (substr(el[i, 2], 1, 1) != "{") return("its downloads cannot be read")
    return("")
}

// A file's first two bytes, as their numbers ("31 139" for gzip, "80 75"
// for zip); "" when there are fewer.
string scalar _dwdl_starts(string scalar f)
{
    real scalar fh
    string scalar b
    real rowvector c
    fh = _fopen(f, "r")
    if (fh < 0) return("")
    b = fread(fh, 2)
    fclose(fh)
    if (b == J(0, 0, "")) return("")
    c = ascii(b)
    if (cols(c) < 2) return("")
    return(strofreal(c[1]) + " " + strofreal(c[2]))
}

string scalar _dwdl_js(string scalar s)
{
    string scalar t
    t = subinstr(s, char(92), char(92) + char(92))
    t = subinstr(t, char(34), char(92) + char(34))
    t = subinstr(t, char(10), char(92) + "n")
    t = subinstr(t, char(13), char(92) + "r")
    t = subinstr(t, char(9), char(92) + "t")
    return(char(34) + t + char(34))
}

// A JSON string, or null for "".
string scalar _dwdl_jn(string scalar s)
{
    return(s == "" ? "null" : _dwdl_js(s))
}

// Set a member's value in place, or add the member at the end.
string matrix _dwdl_set(string matrix m, string scalar key, string scalar value)
{
    real scalar i
    for (i = 1; i <= rows(m); i++) {
        if (m[i, 1] == key) {
            m[i, 2] = value
            return(m)
        }
    }
    return(m \ (key, value))
}

// Write the record of this download to the temporary file side_tmp: the
// fields dw_save writes, then metadata with every download so far. Fields
// that this command does not set, such as a note added by hand, are kept
// as they are in the file. Reads the body's locals; sets wrote to 1.
void _dwdl_write()
{
    string matrix top, meta, base
    string colvector hist, at, lines, d
    string scalar sha, w_at, w_user, w_mode, w_with, t, nl, entry
    real scalar np, i, j, fh, own
    real colvector o
    np = strtoreal(st_local("np"))
    sha = st_local("sha")

    // The earlier downloads recorded in any place, once each, oldest first.
    // The record of a file that stays is the first that describes it: the one
    // of the repository can be that of an earlier file.
    hist = J(0, 1, "")
    base = J(0, 2, "")
    own = 0
    for (i = 1; i <= np; i++) {
        if (!fileexists(st_local("side" + strofreal(i)))) continue
        top = _dwdl_split(_dwdl_read(st_local("side" + strofreal(i))))
        if (_dwdl_unq(_dwdl_get(top, "record_origin")) == "read") continue
        if (rows(base) == 0 & rows(top) > 0) base = top
        if (!own & st_local("first_same") == "1") {
            t = strlower(_dwdl_unq(_dwdl_get(top, "sha256")))
            own = t != "" & (t == sha | t == st_local("its_sha"))
            if (!own & st_local("content") != "") own = _dwdl_unq(_dwdl_get(top, "content_sha256")) == st_local("content")
            if (own) base = top
        }
        d = _dwdl_downloads(top)
        for (j = 1; j <= rows(d); j++) if (!anyof(hist, d[j])) hist = hist \ d[j]
    }
    if (rows(hist) > 1) {
        at = J(rows(hist), 1, "")
        for (i = 1; i <= rows(hist); i++) at[i] = _dwdl_unq(_dwdl_get(_dwdl_split(hist[i]), "fetched_at"))
        o = order((at, strofreal((1::rows(hist)), "%09.0f")), (1, 2))
        hist = hist[o]
    }

    // Who saved these bytes, and when. Not known for a file placed by hand.
    w_at = w_user = w_mode = w_with = ""
    if (st_local("first_same") != "1") {
        w_at = st_local("now")
        w_user = st_local("me")
        w_mode = st_local("mode")
        w_with = st_local("ww")
    }
    else if (own) {
        w_at = _dwdl_get(base, "written_at")
        w_user = _dwdl_get(base, "user")
        w_mode = _dwdl_get(base, "dw_mode")
        w_with = _dwdl_get(base, "written_with")
    }
    if (st_local("first_same") == "1") {
        t = (own ? strlower(_dwdl_unq(_dwdl_get(base, "sha256"))) : st_local("its_sha"))
        if (t != sha) {
            st_local("own_sha", t)
            st_local("own_bytes", st_local("its_bytes"))
            meta = _dwdl_split(_dwdl_get(base, "metadata"))
            if (t != st_local("its_sha") & strtoreal(_dwdl_get(meta, "bytes")) < .) st_local("own_bytes", _dwdl_get(meta, "bytes"))
        }
        // A copy on Z: that was made before is still there.
        if (own & st_local("p_z_at") == "not connected") {
            if (_dwdl_unq(_dwdl_get(_dwdl_split(_dwdl_get(base, "places")), "z")) == "copy") st_local("p_z_at", "copy")
        }
    }
    // z_copy is the mark of a copy that a review put on Z:, and this is the
    // producer's file; content_sha256 is of the earlier file.
    top = (rows(base) ? select(base, base[., 1] :!= "z_copy" :& base[., 1] :!= "content_sha256" :& base[., 1] :!= "places") : base)
    top = _dwdl_set(top, "path", _dwdl_js(st_local("at") == "1" ? st_local("name_at") : st_local("dest")))
    top = _dwdl_set(top, "format", _dwdl_js(st_local("type")))
    if (st_local("first_same") != "1") {
        top = _dwdl_set(top, "written_at", _dwdl_jn(w_at))
        top = _dwdl_set(top, "user", _dwdl_jn(w_user))
        top = _dwdl_set(top, "dw_mode", _dwdl_jn(w_mode))
    }
    else {
        // kept as the file has them: a string, or null
        top = _dwdl_set(top, "written_at", (substr(w_at, 1, 1) == char(34) ? w_at : "null"))
        top = _dwdl_set(top, "user", (substr(w_user, 1, 1) == char(34) ? w_user : "null"))
        top = _dwdl_set(top, "dw_mode", (substr(w_mode, 1, 1) == char(34) ? w_mode : "null"))
    }
    // What saved them; a record from before v0.21.0 does not say (#600).
    top = _dwdl_set(top, "written_with", (substr(w_with, 1, 1) == "{" ? w_with : "null"))
    top = _dwdl_set(top, "vintage", _dwdl_jn(st_local("vintage")))
    top = _dwdl_set(top, "sha256", _dwdl_js(st_local("own_sha")))
    if (st_local("content") != "") top = _dwdl_set(top, "content_sha256", _dwdl_js(st_local("content")))
    if (st_local("at") == "1") {
        nl = "," + char(10) + "    "
        top = _dwdl_set(top, "places", "{" + substr(nl, 2, .) + _dwdl_js("repo") + ": " + _dwdl_js(st_local("p_repo_at")) +
            nl + _dwdl_js("teams") + ": " + _dwdl_js(st_local("p_teams_at")) + nl + _dwdl_js("z") + ": " + _dwdl_js(st_local("p_z_at")) + char(10) + "  }")
    }

    t = _dwdl_get(base, "metadata")
    meta = (substr(t, 1, 1) == "{" ? _dwdl_split(t) : J(0, 2, ""))
    meta = _dwdl_set(meta, "url", _dwdl_js(st_local("url")))
    meta = _dwdl_set(meta, "bytes", st_local("own_bytes"))
    meta = _dwdl_set(meta, "fetched_at", _dwdl_js(st_local("now")))
    entry = "{" + _dwdl_js("fetched_at") + ":" + _dwdl_js(st_local("now")) + "," +
        _dwdl_js("user") + ":" + _dwdl_js(st_local("me")) + "," +
        _dwdl_js("last_modified") + ":" + _dwdl_jn(st_local("jlm")) + "," +
        _dwdl_js("bytes") + ":" + st_local("bytes") + "," +
        _dwdl_js("sha256") + ":" + _dwdl_js(sha) + "," +
        _dwdl_js("status") + ":" + _dwdl_js(st_local("status")) + "," +
        _dwdl_js("replaced_sha256") + ":" + _dwdl_jn(st_local("replaced_sha")) + "," +
        _dwdl_js("kept_as") + ":" + _dwdl_jn(st_local("kept_as")) + "}"
    hist = hist \ entry
    meta = _dwdl_set(meta, "downloads", "")

    lines = "{"
    for (i = 1; i <= rows(top); i++) {
        if (top[i, 1] == "metadata") continue
        lines = lines \ ("  " + char(34) + top[i, 1] + char(34) + ": " + top[i, 2] + ",")
    }
    lines = lines \ ("  " + _dwdl_js("metadata") + ": {")
    for (i = 1; i <= rows(meta); i++) {
        t = (i < rows(meta) ? "," : "")
        if (meta[i, 1] != "downloads") {
            lines = lines \ ("    " + char(34) + meta[i, 1] + char(34) + ": " + meta[i, 2] + t)
            continue
        }
        lines = lines \ ("    " + _dwdl_js("downloads") + ": [")
        for (j = 1; j <= rows(hist); j++) lines = lines \ ("      " + hist[j] + (j < rows(hist) ? "," : ""))
        lines = lines \ ("    ]" + t)
    }
    lines = lines \ "  }" \ "}"

    nl = char(10)
    t = st_local("side_tmp")
    if (fileexists(t)) (void) _unlink(t)
    fh = _fopen(t, "w")
    if (fh < 0) return
    for (i = 1; i <= rows(lines); i++) fwrite(fh, lines[i] + nl)
    fclose(fh)
    st_local("wrote", "1")
}

end
