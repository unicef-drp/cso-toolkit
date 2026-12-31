*! version 1.1 31DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_unzip -- extract a zip of the raw data folder, with a record of each file.
*
* Stata sibling of R's dw_unzip() (r/R/dw_download.R) and Python's
* (python/src/dw_download.py). The files go to a folder beside the zip, with
* its name: raw/x/pop.zip gives the folder raw/x/pop. Each file has a record
* that names the zip and its SHA-256, and unzip_manifest.json lists them.
* dw_use then reads them as any other file. Parity case unzip.
*
* In a project that sets places (from v0.23.0), the zip is read by the rule of
* dw_use, and its files are kept in the repository, on Teams and on Z:, or
* where the folder's home is. An Excel workbook is compared by its content.
*
* The zip is listed in reads.yml as a file that was read, as by dw_use, and gets
* a record when it has none (_dw_read_keep). Parity case unzip_reads.
*
*   dw_unzip "<zip>" [, files("<name>" ...) overwrite]
*
* The zip is read with Java, which Stata has from version 17. The Java lines
* are single lines without braces, so that Stata 16 can still read this file.

cap program drop dw_unzip
program define   dw_unzip, rclass
    version 16
    syntax anything(name=zip id="the zip") [, FILES(string asis) OVERWRITE ]
    local n_before = 0$DW_WARN_N
    _dw_mode, fn(dw_unzip) notpublisher("extracts nothing")
    if "`overwrite'" != "" _dw_args producer dw_unzip "an extracted file"
    _dw_read_keep setting, fn(dw_unzip)
    local keep = r(record)
    _dw_z_check setting, fn(dw_unzip)
    local fillz "`r(fill)'"
    tempfile work
    capture noisily _dwuz_body `zip', work(`"`work'"') keep(`keep') fillz(`fillz') files(`files') `overwrite'
    local rc = _rc
    if !`rc' return add
    * What was extracted to the temporary folder goes, whatever happened.
    mata: _dwuz_clean(st_local("work"))
    capture mata: mata drop _dwuz_M _dwuz_W _dwuz_E
    if `rc' exit `rc'
    quietly dw_warnings, from(`n_before')
    return add
end

* Stop: with a code when a script can act on it.
cap program drop _dwuz_stop
program define   _dwuz_stop
    args code rc what why fix path
    if "`code'" != "" {
        _dw_warn `code', fn(dw_unzip) rc(`rc') path(`"`path'"') message(`"`macval(what)'"') why(`"`macval(why)'"') fix(`"`macval(fix)'"')
    }
    noi di as error `"{phang}[cso_toolkit.dw_unzip] `macval(what)'{p_end}"'
    noi di as error `"{phang}  Why: `macval(why)'{p_end}"'
    noi di as error `"{phang}  Fix: `macval(fix)'{p_end}"'
    exit `rc'
end

cap program drop _dwuz_body
program define   _dwuz_body, rclass
    syntax anything(name=zip), WORK(string) KEEP(integer) FILLZ(string) [ FILES(string asis) OVERWRITE ]
    local zip `zip'
    local fn "dw_unzip"
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local reviewer = "$dw_mode" == "reviewer"
    local mode = cond("$dw_mode" == "", "unknown", "$dw_mode")
    foreach g in raw canon teams zroot {
        local x = cond("`g'" == "raw", "teamsRawData", cond("`g'" == "canon", "teamsRawDataCanonical", cond("`g'" == "teams", "teamsFolderCanonical", "dwZDrive")))
        mata: st_local("`g'", _dwuz_slash(st_global("`x'")))
    }
    if `"`raw'"' == "" {
        _dwuz_stop "" 198 "The project profile is not loaded: the global teamsRawData is not set, so nothing was extracted." "the files are saved under the raw data folder that the profile sets." "run the project profile, then call again."
    }

    * The zip's path from the raw data folder, whichever of its places was given.
    local rel = subinstr(`"`zip'"', "\", "/", .)
    if ustrregexm(`"`rel'"', "^([A-Za-z]:|/|~)") {
        local on_z ""
        if `"`canon'"' != "" & `"`teams'"' != "" & `"`zroot'"' != "" {
            _dw_swap_root `"`canon'"' `"`teams'"' `"`zroot'"'
            local on_z `"`r(path)'"'
        }
        local given `"`rel'"'
        local rel ""
        foreach r in raw canon on_z {
            if `"``r''"' == "" | `"`rel'"' != "" continue
            _dw_swap_root `"`given'"' `"``r''"'
            local rel `"`r(rel)'"'
        }
        if `"`rel'"' == "" & "`mode'" == "producer" {
            * its place in the repository, with places
            _dw_where `"`given'"', fn(`fn')
            if substr(`"`r(name)'"', 1, 4) == "raw/" local rel = substr(`"`r(name)'"', 5, .)
        }
    }
    if `"`rel'"' == "" | ustrregexm(`"`rel'"', "(^|/)[.][.](/|$)") {
        _dwuz_stop "" 198 `"The zip must be inside the raw data folder: `zip'"' "its files are saved beside it, in the raw data folder." `"give a path from the raw data folder, without ".."."'
    }
    local name = substr(`"`rel'"', strrpos(`"`rel'"', "/") + 1, .)
    if lower(substr(`"`name'"', -4, .)) != ".zip" {
        _dwuz_stop FORMAT_NOT_SUPPORTED 198 `"`name' is not a zip file."' "only .zip files are extracted." "read a .csv.gz or an Excel file with dw_use, as it is."
    }
    local stem = substr(`"`rel'"', 1, length(`"`rel'"') - 4)
    local folder `"`raw'/`stem'"'
    quietly dw_is_canonical `"`folder'"'
    if `reviewer' & r(canonical) {
        _dwuz_stop WRITE_NOT_ALLOWED 459 `"A reviewer session does not extract into the deposit: `folder'"' "only a producer session writes to the deposit and to Z:." "use the profile's reviewer mode, where the raw data folder is your sandbox." `"`folder'"'
    }
    if c(stata_version) < 17 {
        _dwuz_stop "" 693 `"`name' was not extracted: this command needs Stata 17 or later."' "Stata reads a zip through Java, which it has from version 17." "run it in Stata 17 or later, or use dw_unzip() in R or Python."
    }
    _dw_use_places `"`raw'/`rel'"'
    if !r(set) _dw_resolve_read `"`raw'/`rel'"' `"`name'"' 1
    local src `"`r(path)'"'
    if "$dw_debug" == "1" noi di as txt `"{pstd}[cso_toolkit.`fn'] zip=`src' folder=`folder'{p_end}"'
    _dw_run_list input `"`src'"', fn(`fn')
    quietly _dw_read_keep sha `"`src'"'
    local zip_sha "`r(sha256)'"
    quietly _dw_files size `"`src'"'
    local zip_bytes = strofreal(r(size), "%20.0f")

    * What is known of the zip. A record of another content says nothing of
    * this one.
    foreach k in z_sha vintage url fetched_at {
        local `k' ""
    }
    local warned ""
    capture quietly _dw_json using `"`src'.provenance.json"', keys(sha256 vintage metadata.url metadata.fetched_at)
    if !_rc {
        local i 0
        foreach k in z_sha vintage url fetched_at {
            local ++i
            if "`r(t`i')'" == "string" mata: st_local("`k'", st_global("r(v`i')"))
        }
        if "`z_sha'" != "" & lower("`z_sha'") != "`zip_sha'" {
            _dw_warn USE_FILE_CHANGED, fn(`fn') path(`"`src'"') ///
                message(`"`name' is not the file its record describes: the SHA-256 differs. Its files were extracted."') ///
                why("the zip was changed after its record was written.") ///
                fix("find out who changed it; the producer can download it again.")
            local warned "warned"
            foreach k in vintage url fetched_at {
                local `k' ""
            }
        }
    }

    * What the zip has: size, checksum and name of each entry, in its order.
    local d_why "a zip that is damaged, or protected with a password, does not give the files the source sent."
    local d_fix "download it again, or extract it by hand to see what is wrong."
    local jok ""
    local jlist `"`work'_list"'
    capture java: java.util.zip.ZipFile _dwuz = new java.util.zip.ZipFile(com.stata.sfi.Macro.getLocal("src")); java.util.List<? extends java.util.zip.ZipEntry> _dwue = java.util.Collections.list(_dwuz.entries()); java.io.PrintWriter _dwuw = new java.io.PrintWriter(com.stata.sfi.Macro.getLocal("jlist"), "UTF-8"); for (java.util.zip.ZipEntry _dwux : _dwue) _dwuw.print(_dwux.getName().replace((char) 92, '/') + "\n"); _dwuw.close(); _dwuz.close(); com.stata.sfi.Macro.setLocal("jok", "1");
    capture java: _dwuz.close();
    if "`jok'" != "1" _dwuz_stop COPY_DAMAGED 459 `"`name': the zip file cannot be opened. Nothing was saved."' "`d_why'" "`d_fix'" `"`src'"'
    * _dwuz_M: the place of each file in the zip, and its name; _dwuz_W: those
    * wanted, in the order of their names.
    local problem ""
    mata: _dwuz_wanted(st_local("jlist"), st_local("files"))
    if !`has' _dwuz_stop COPY_DAMAGED 459 `"`name': the zip file has no files. Nothing was saved."' "`d_why'" "`d_fix'" `"`src'"'
    if `"`macval(absent)'"' != "" {
        _dwuz_stop FILE_NOT_FOUND 601 `"`name' has no file "`macval(absent)'". Nothing was saved."' `"it has: `macval(some)'."' "give the name as the zip has it, folders included." `"`src'"'
    }
    if `"`macval(problem)'"' != "" {
        _dwuz_stop "" 198 `"`name': `macval(problem)'. Nothing was saved."' "each file is saved under the name it has in the zip." "name in files() only the files you need, or extract the zip by hand."
    }
    if `verbose' noi di as txt `"{pstd}[cso_toolkit.`fn'] Extracting `n' of `has' file(s) of `name'{p_end}"'

    * Extract all of them to the temporary folder; each is read to its end and
    * its checksum compared with the zip's.
    local jat 0
    local jbad ""
    mata: _dwuz_put(st_local("jlist"), invtokens((_dwuz_W[., 1] :+ (char(9) + st_local("work") + "_f") :+ strofreal(1::rows(_dwuz_W)))', char(10)))
    capture java: java.util.zip.ZipFile _dwuz = new java.util.zip.ZipFile(com.stata.sfi.Macro.getLocal("src")); java.util.List<? extends java.util.zip.ZipEntry> _dwue = java.util.Collections.list(_dwuz.entries()); String[] _dwul = java.nio.file.Files.readAllLines(java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("jlist"))).toArray(new String[0]); java.util.zip.CRC32[] _dwuc = new java.util.zip.CRC32[_dwul.length]; for (int _dwui = 0; _dwui < _dwul.length; _dwui++) _dwuc[_dwui] = new java.util.zip.CRC32(); for (int _dwui = 0; _dwui < _dwul.length; com.stata.sfi.Macro.setLocal("jat", Integer.toString(++_dwui))) java.nio.file.Files.copy(new java.util.zip.CheckedInputStream(_dwuz.getInputStream(_dwue.get(Integer.parseInt(_dwul[_dwui].split("\t")[0]))), _dwuc[_dwui]), java.nio.file.Paths.get(_dwul[_dwui].split("\t")[1]), java.nio.file.StandardCopyOption.REPLACE_EXISTING); int _dwub = 0; for (int _dwui = 0; _dwui < _dwul.length; _dwui++) if (_dwub == 0 && _dwuc[_dwui].getValue() != _dwue.get(Integer.parseInt(_dwul[_dwui].split("\t")[0])).getCrc()) _dwub = _dwui + 1; _dwuz.close(); com.stata.sfi.Macro.setLocal("jbad", Integer.toString(_dwub));
    capture java: _dwuz.close();
    if "`jbad'" != "0" {
        local bad = cond("`jbad'" == "", `jat' + 1, real("0`jbad'"))
        mata: st_local("bad", _dwuz_W[strtoreal(st_local("bad")), 2])
        _dwuz_stop COPY_DAMAGED 459 `"`name': the file "`bad'" cannot be extracted. Nothing was saved."' "`d_why'" "`d_fix'" `"`src'"'
    }
    forvalues i = 1/`n' {
        mata: st_local("f`i'", _dwuz_W[`i', 2])
        quietly _dw_sha256 using `"`work'_f`i'"'
        local sha`i' = lower("`r(sha256)'")
        quietly _dw_files size `"`work'_f`i'"'
        local bytes`i' = strofreal(r(size), "%20.0f")
        local content`i' ""
        if ustrregexm(`"`f`i''"', "[.]xls[xm]$", 1) {
            quietly _dw_content_sha256 using `"`work'_f`i'"'
            local content`i' "`r(sha256)'"
        }
    }

    * The places of the folder: the raw data folder and, for a producer only,
    * the copies that dw_save also makes. All are looked at before any is
    * written to.
    * With places, the original's place first: the folder's, for all its files.
    local np 1
    local label1 "the raw data folder"
    local at 0
    if "`mode'" == "producer" {
        _dw_where `"`folder'/unzip_manifest.json"', fn(`fn')
        local at = r(set)
        if `at' {
            _dw_save_places at `"`folder'/`f1'"', original(`r(home)') nocompare
            local cut = strlen(`"/`f1'"')
            foreach k in path name repo teams teams_copy z_copy {
                local `k'_at = substr(`"`r(`k')'"', 1, strlen(`"`r(`k')'"') - `cut')
            }
            foreach k in home root p_repo p_teams p_z {
                local `k'_at `"`r(`k')'"'
            }
            local folder `"`path_at'"'
            local label1 = cond("`home_at'" == "repo", "the repository", cond("`home_at'" == "teams", "the deposit", "Z:"))
            if "`home_at'" == "repo" & `n' > 1 {
                * Git ignores every file of the zip, or one of them stops it.
                local jgit `"`work'_g"'
                mata: _dwuz_put(st_local("jgit"), invtokens(((st_local("repo_at") + "/") :+ _dwuz_W[., 2])', char(10)) + char(10))
                quietly _dw_git ignores using `"`jgit'"', root(`"`root_at'"') n(`n')
                if !r(ignores) {
                    forvalues i = 2/`n' {
                        _dw_save_places git `"`repo_at'/`f`i''"', root(`"`root_at'"')
                    }
                }
            }
        }
    }
    local place1 `"`folder'"'
    if "`mode'" == "producer" {
        if !`at' {
            _dw_places `"`folder'"'
            local teams_copy_at `"`r(teams)'"'
            local z_copy_at `"`r(z)'"'
        }
        foreach k in teams z {
            if `"``k'_copy_at'"' == "" continue
            local ++np
            local place`np' `"``k'_copy_at'"'
            local label`np' = cond("`k'" == "teams", "the deposit", "Z:")
        }
    }
    local where ""
    local odd ""
    local n_odd 0
    local at_odd ""
    forvalues i = 1/`n' {
        local odd`i' 0
        local there`i' 0
    }
    forvalues p = 1/`np' {
        local n_swap`p' 0
        forvalues i = 1/`n' {
            _dw_download there `"`place`p''/`f`i''"' "`sha`i''" "`content`i''"
            local was`p'_`i' "`r(sha256)'"
            if "`was`p'_`i''" == "" continue
            * With places, a file that a colleague already saved is not new.
            if `at' | `p' == 1 local there`i' 1
            if "`was`p'_`i''" == "`sha`i''" continue
            local ++n_swap`p'
            if `n_swap`p'' == 1 {
                local swap`p' `"`place`p''/`f`i''"'
                local where = cond("`where'" == "", "`label`p''", "`where' and `label`p''")
                if `"`at_odd'"' == "" local at_odd `"`swap`p''"'
            }
            local odd`i' 1
        }
    }
    forvalues i = 1/`n' {
        if !`odd`i'' continue
        local ++n_odd
        if `n_odd' <= 10 local odd = `"`odd'"' + cond(`n_odd' == 1, "", ", ") + `"`f`i''"'
    }

    * The files of earlier calls, from the folder's manifest: _dwuz_E.
    local m_sha ""
    local m_there 0
    local list `"`folder'/unzip_manifest.json"'
    if `at' {
        forvalues p = `np'(-1)1 {
            mata: if (fileexists(st_local("place`p'") + "/unzip_manifest.json")) st_local("list", st_local("place`p'") + "/unzip_manifest.json");;
        }
    }
    mata: _dwuz_E = J(0, 4, "")
    capture quietly _dw_json using `"`list'"', keys(zip_sha256 url fetched_at files)
    if !_rc {
        if r(ok) & "`r(top)'" == "object" {
            local m_there 1
            local m_sha "`r(v1)'"
            mata: st_local("m_url", st_global("r(v2)"))
            local m_fetched "`r(v3)'"
            local m_n = cond("`r(t4)'" == "array", real("0`r(v4)'"), 0)
            local keys ""
            forvalues i = 1/`m_n' {
                local keys "`keys' files[`i'].file files[`i'].bytes files[`i'].sha256 files[`i'].zip_sha256"
            }
            if `m_n' {
                quietly _dw_json using `"`list'"', keys(`keys')
                mata: _dwuz_earlier(`m_n')
            }
        }
    }
    if `n_odd' & "`overwrite'" == "" {
        local why = cond(`m_there' & "`m_sha'" != "`zip_sha'", "the zip was replaced since they were extracted.", "a file that is there is never replaced unless asked: it may have been changed by hand.")
        local fix = cond(`reviewer', "find out what changed. A reviewer session does not replace the files: delete the sandbox copies, then call again.", "find out what changed; then call again with the option overwrite.")
        _dwuz_stop FILE_DIFFERS 459 `"`n_odd' of the `n' files are different from those already in `where'. Nothing was saved. (`odd')"' "`why'" "`fix'" `"`at_odd'"'
    }

    * The records, in the temporary folder.
    quietly _dw_utc
    local now "`r(now)'"
    _dw_current_user me
    _dw_written_with ww
    quietly _dw_run_list place `"`raw'/`rel'"'
    local zip_name `"`r(place)'"'
    forvalues i = 1/`n' {
        local status`i' = cond(`odd`i'', "replaced", cond(`there`i'', "same", "new"))
        local rec`i' `"`work'_r`i'"'
        local recsha`i' "`sha`i''"
        local recbytes`i' "`bytes`i''"
        local from`i' `"`work'_f`i'"'
        local hadz`i' ""
        quietly _dw_run_list place `"`folder'/`f`i''"'
        local place `"`r(place)'"'
        local format = lower(ustrregexrf(`"`f`i''"', "[.][Gg][Zz]$", ""))
        local format = substr(`"`format'"', strrpos(`"`format'"', "/") + 1, .)
        local format = cond(strpos(`"`format'"', "."), substr(`"`format'"', strrpos(`"`format'"', ".") + 1, .), "")
        local s_at "`now'"
        local s_user `"`me'"'
        local s_mode "`mode'"
        local s_with `"`ww'"'
        if "`status`i''" == "same" {
            * Who saved these bytes. Not known for a file placed by hand.
            foreach k in at user mode with {
                local s_`k' ""
            }
            * A file that stays is described as it is, by the first record that
            * is its own: a workbook with the same content can have other bytes
            * than the zip's, and the record of the repository can be that of an
            * earlier file.
            local stays ""
            forvalues p = `np'(-1)1 {
                if "`was`p'_`i''" != "" & (`at' | `p' == 1) local stays `"`place`p''/`f`i''"'
            }
            local its_sha "`sha`i''"
            if "`content`i''" != "" {
                quietly _dw_sha256 using `"`stays'"'
                local its_sha = lower("`r(sha256)'")
            }
            local known 0
            local asis 0
            forvalues p = 1/`=cond(`at', `np', 1)' {
                if `known' continue
                local had `"`place`p''/`f`i''.provenance.json"'
                capture quietly _dw_json using `"`had'"', keys(sha256 metadata.zip_sha256 written_at user dw_mode written_with.language written_with.version written_with.toolkit places.repo content_sha256 metadata.bytes places.z)
                if _rc continue
                if "`r(t1)'" != "string" continue
                local its_rec = lower("`r(v1)'")
                if !inlist("`its_rec'", "`sha`i''", "`its_sha'") & ("`content`i''" == "" | "`r(v10)'" != "`content`i''") continue
                local known 1
                local hadz`i' "`r(v12)'"
                if "`its_rec'" != "`sha`i''" {
                    local recsha`i' "`its_rec'"
                    if "`its_rec'" != "`its_sha'" & "`r(t11)'" == "number" local recbytes`i' "`r(v11)'"
                    else local recbytes`i' ""
                }
                if "`r(v2)'" == "`zip_sha'" & `at' == ("`r(t9)'" == "string") {
                    * The same file of the same zip: its record stays as it was.
                    local asis 1
                    if `at' quietly copy `"`had'"' `"`rec`i''"', replace
                    else local rec`i' `"`had'"'
                    continue
                }
                if "`r(t3)'" == "string" local s_at "`r(v3)'"
                if "`r(t4)'" == "string" mata: st_local("s_user", st_global("r(v4)"))
                if "`r(t5)'" == "string" local s_mode "`r(v5)'"
                if "`r(t6)'" == "string" local s_with `"{"language": "`r(v6)'", "version": "`r(v7)'", "toolkit": "`r(v8)'"}"'
            }
            if !`known' & "`its_sha'" != "`sha`i''" {
                local recsha`i' "`its_sha'"
                local recbytes`i' ""
            }
            if "`recsha`i''" != "`sha`i''" {
                local from`i' `"`stays'"'
                if "`recbytes`i''" == "" {
                    quietly _dw_files size `"`stays'"'
                    local recbytes`i' = strofreal(r(size), "%20.0f")
                }
            }
            if `asis' continue
        }
        mata: _dwuz_record(st_local("rec`i'"), st_local("f`i'"), st_local("recsha`i'"), st_local("recbytes`i'"), st_local("content`i'"))
    }
    * Files of earlier calls stay in the list, each with the zip it came from.
    local old ""
    local n_old 0
    mata: _dwuz_manifest(st_local("work") + "_m")

    * Every file that is about to be replaced is kept first (#601), then all
    * the files of a place are written, each with its record, and the list.
    forvalues p = 1/`np' {
        local failed ""
        forvalues i = 1/`n' {
            if `"`failed'"' != "" | inlist("`was`p'_`i''", "", "`sha`i''") continue
            _dw_download keep `"`place`p''/`f`i''"' "`was`p'_`i''"
            if `"`r(why)'"' != "" local failed `"`place`p''/`f`i'' could not be kept: `r(why)'"'
        }
        if `"`failed'"' == "" {
            mata: _dwuz_copies(st_local("jlist"), st_local("place`p'"), "`p'")
            local jok ""
            capture java: String[] _dwul = java.nio.file.Files.readAllLines(java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("jlist"))).toArray(new String[0]); for (String _dwus : _dwul) java.nio.file.Files.createDirectories(java.nio.file.Paths.get(_dwus.split("\t")[1]).getParent()); for (String _dwus : _dwul) java.nio.file.Files.copy(java.nio.file.Paths.get(_dwus.split("\t")[0]), java.nio.file.Paths.get(_dwus.split("\t")[1] + ".part"), java.nio.file.StandardCopyOption.REPLACE_EXISTING); for (String _dwus : _dwul) java.nio.file.Files.move(java.nio.file.Paths.get(_dwus.split("\t")[1] + ".part"), java.nio.file.Paths.get(_dwus.split("\t")[1]), java.nio.file.StandardCopyOption.REPLACE_EXISTING); com.stata.sfi.Macro.setLocal("jok", "1");
            if "`jok'" != "1" {
                capture java: for (String _dwus : _dwul) java.nio.file.Files.deleteIfExists(java.nio.file.Paths.get(_dwus.split("\t")[1] + ".part"));
                local failed `"could not write to `place`p''"'
            }
        }
        local ok`p' = `"`failed'"' == ""
        if `"`failed'"' != "" & `p' == 1 {
            _dwuz_stop "" 603 `"`name': `failed'"' "a file, its record or the copy of the file it replaces could not be written in the raw data folder." "close the file if it is open, check the folder, then call again."
        }
        if `"`failed'"' != "" {
            _dw_warn DOWNLOAD_COPY_FAILED, fn(`fn') path(`"`folder'"') ///
                message(`"The files of `name' are saved in the raw data folder, but the copy to `label`p'' failed: `failed'"') ///
                why("`label`p'' has earlier versions of the files, or not all of them.") ///
                fix("when `label`p'' can be reached, call again; the call completes the copy.")
        }
        else if `n_swap`p'' {
            _dw_warn DOWNLOAD_REPLACED, fn(`fn') path(`"`swap`p''"') ///
                message(`"`n_swap`p'' of the files of `name' were replaced in `label`p'' by files that are different."') ///
                why("overwrite was given, and what the zip has now is not what was there.") ///
                fix("nothing, if you meant to bring the new files. The earlier ones are kept beside them, in _superseded.")
        }
    }
    if `at' {
        * What became of the copies, in every record; then the bases.
        forvalues p = 2/`np' {
            local k = cond("`label`p''" == "Z:", "z", "teams")
            local p_`k'_at = cond(`ok`p'', "copy", "failed")
        }
        local to ""
        forvalues p = 1/`np' {
            if `ok`p'' local to `"`to' `"`place`p''"'"'
        }
        if "`home_at'" != "repo" local to `"`to' `"`repo_at'"'"'
        local lacks_z 0
        forvalues i = 1/`n' {
            * A copy on Z: that was made before is still there.
            local p_z = cond("`p_z_at'" == "not connected" & "`hadz`i''" == "copy", "copy", "`p_z_at'")
            if "`p_z'" == "not connected" local lacks_z 1
            _dw_save_places places `"`rec`i''"', p_repo(`p_repo_at') p_teams(`p_teams_at') p_z(`p_z')
        }
        mata: _dwuz_records(st_local("jlist"), tokens(st_local("to")))
        local jok ""
        capture java: String[] _dwul = java.nio.file.Files.readAllLines(java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("jlist"))).toArray(new String[0]); for (String _dwus : _dwul) java.nio.file.Files.createDirectories(java.nio.file.Paths.get(_dwus.split("\t")[1]).getParent()); for (String _dwus : _dwul) java.nio.file.Files.copy(java.nio.file.Paths.get(_dwus.split("\t")[0]), java.nio.file.Paths.get(_dwus.split("\t")[1]), java.nio.file.StandardCopyOption.REPLACE_EXISTING); com.stata.sfi.Macro.setLocal("jok", "1");
        if "`jok'" != "1" _dwuz_stop "" 603 `"`name': the records of its files could not be completed. The files themselves were saved."' "a record says where the original and the copies of its file are." "close the records if they are open, check the folders, then call again."
        _dw_save_places say `"the content of `name'"', fn(`fn') path(`"`folder'/`f1'"') teams(`"`teams_at'/`f1'"') p_teams(`p_teams_at') p_z(`=cond("`p_z_at'" == "not connected" & !`lacks_z', "copy", "`p_z_at'")')
        forvalues i = 1/`n' {
            _dw_base key using `"`folder'/`f`i''"'
            _dw_base set, root(`"`root_at'"') name(`"`name_at'/`f`i''"') key(`r(key)')
        }
    }
    if `n_old' {
        _dw_warn UNZIP_FILES_OLD, fn(`fn') path(`"`folder'"') ///
            message(`"`n_old' file(s) in the folder of `name' are of an earlier zip: `old'."') ///
            why("the zip was replaced since they were extracted, and this call did not extract them again.") ///
            fix("call again with these files, or with none named, and overwrite; or stop reading them if the zip no longer has them.")
    }

    * The zip is a file that was read, as one that dw_use reads.
    if `keep' _dw_read_keep read `"`src'"', fill(`fillz') fn(`fn') `warned'
    else if `reviewer' {
        capture noisily _dw_review reads `"`src'"', fill(`fillz') fn(`fn')
        if _rc {
            local rc = _rc
            _dw_warn REVIEW_CHECK_FAILED, fn(`fn') path(`"`src'"') ///
                message(`"The list of the files only read could not be brought up to date with `name' (error `rc'). The file itself was read."') ///
                why("Z: or the folder for records could not be read or written.") ///
                fix("check the folder dw_records_dir names, then read the file again.")
        }
    }

    local said ""
    foreach s in new same replaced {
        local k 0
        forvalues i = 1/`n' {
            local k = `k' + ("`status`i''" == "`s'")
        }
        if `k' local said = "`said'" + cond("`said'" == "", "", ", ") + "`k' `s'"
    }
    if `verbose' noi di as txt `"{pstd}[cso_toolkit.`fn'] `name': `said', in `folder'{p_end}"'
    forvalues i = `n'(-1)1 {
        local same ""
        if `"`canon'"' != "" {
            capture confirm file `"`canon'/`stem'/`f`i''"'
            if !_rc {
                _dw_download there `"`canon'/`stem'/`f`i''"' "`sha`i''" "`content`i''"
                local same = "`r(sha256)'" == "`sha`i''"
            }
        }
        return local path`i' `"`folder'/`f`i''"'
        return local same_as_deposit`i' "`same'"
        return local sha256`i' "`sha`i''"
        return scalar bytes`i' = `bytes`i''
        return local status`i' "`status`i''"
        return local file`i' `"`stem'/`f`i''"'
    }
    return local folder `"`folder'"'
    return scalar n = `n'
end

capture mata: mata drop _dwuz_slash()
capture mata: mata drop _dwuz_put()
capture mata: mata drop _dwuz_clean()
capture mata: mata drop _dwuz_some()
capture mata: mata drop _dwuz_wanted()
capture mata: mata drop _dwuz_problem()
capture mata: mata drop _dwuz_earlier()
capture mata: mata drop _dwuz_js()
capture mata: mata drop _dwuz_record()
capture mata: mata drop _dwuz_manifest()
capture mata: mata drop _dwuz_copies()
capture mata: mata drop _dwuz_records()

mata:

string scalar _dwuz_slash(string scalar p)
{
    string scalar s
    s = subinstr(strtrim(p), char(92), "/")
    while (strlen(s) > 1 & substr(s, strlen(s), 1) == "/") s = substr(s, 1, strlen(s) - 1)
    return(s)
}

void _dwuz_put(string scalar file, string scalar s)
{
    real scalar fh
    if (fileexists(file)) unlink(file)
    fh = fopen(file, "w")
    fwrite(fh, s)
    fclose(fh)
}

/* Remove the temporary files, whose names all start with work. */
void _dwuz_clean(string scalar work)
{
    string colvector F
    real scalar i
    string scalar folder, name
    folder = subinstr(work, char(92), "/")
    name = substr(folder, strrpos(folder, "/") + 1, .)
    folder = substr(folder, 1, strrpos(folder, "/") - 1)
    F = dir(folder, "files", name + "_*", 1)
    for (i = 1; i <= rows(F); i++) (void) _unlink(F[i])
}

/* The first ten names, and "..." when there are more. */
string scalar _dwuz_some(string colvector x)
{
    if (rows(x) <= 10) return(invtokens(x', ", "))
    return(invtokens(x[|1 \ 10|]', ", ") + ", ...")
}

/* Which files to extract. Sets the caller's has, n, absent, some, problem. */
void _dwuz_wanted(string scalar list, string scalar files)
{
    external string matrix _dwuz_M, _dwuz_W
    string colvector L, want, x
    string rowvector t
    real scalar i, j
    L = J(0, 1, "")
    if (fileexists(list)) L = cat(list)
    _dwuz_M = _dwuz_W = J(0, 2, "")
    for (i = 1; i <= rows(L); i++) {
        if (substr(L[i], strlen(L[i]), 1) != "/") _dwuz_M = _dwuz_M \ (strofreal(i - 1, "%12.0f"), L[i])
    }
    st_local("has", strofreal(rows(_dwuz_M), "%12.0f"))
    st_local("absent", "")
    if (!rows(_dwuz_M)) return
    x = uniqrows(_dwuz_M[., 2])
    st_local("some", _dwuz_some(x))
    want = x
    t = tokens(files)
    if (cols(t)) {
        for (i = 1; i <= cols(t); i++) {
            t[i] = subinstr(t[i], char(92), "/")
            if (substr(t[i], 1, 2) == char(96) + char(34)) t[i] = substr(t[i], 3, strlen(t[i]) - 4)
            if (substr(t[i], 1, 1) == char(34)) t[i] = substr(t[i], 2, strlen(t[i]) - 2)
            if (!anyof(x, t[i])) {
                st_local("absent", t[i])
                return
            }
        }
        want = uniqrows(t')
    }
    for (i = 1; i <= rows(want); i++) {
        for (j = 1; j <= rows(_dwuz_M); j++) if (_dwuz_M[j, 2] == want[i]) _dwuz_W = _dwuz_W \ _dwuz_M[j, .]
    }
    st_local("n", strofreal(rows(_dwuz_W), "%12.0f"))
    st_local("problem", _dwuz_problem(_dwuz_W[., 2]))
}

/* Why the names cannot be used, or "". A name with "..", a drive or a root
   would save the file somewhere else, and two names that differ only in case
   are one file on Windows. */
string scalar _dwuz_problem(string colvector names)
{
    string scalar q, n
    string colvector low
    real scalar i
    q = char(34)
    for (i = 1; i <= rows(names); i++) {
        if (ustrregexm(names[i], "^([A-Za-z]:|/|~)|(^|/)([.][.]?)?(/|$)|[:*?" + q + "<>|]")) {
            return("the name " + q + names[i] + q + " would save it outside the zip's folder, or cannot be a file's name")
        }
    }
    low = J(0, 1, "")
    for (i = 1; i <= rows(names); i++) {
        n = ustrlower(names[i])
        if (anyof(low, n)) return("two files have the same name, " + q + names[i] + q)
        low = low \ n
    }
    for (i = 1; i <= rows(names); i++) {
        n = ustrlower(names[i])
        if (n == "unzip_manifest.json" | substr(n, -20, .) == "/unzip_manifest.json" | substr(n, -16, .) == ".provenance.json" |
            strpos("/" + names[i], "/_superseded/")) return("the toolkit keeps the name " + q + names[i] + q + " for its own files")
        if (strpos(n, char(96)) | strpos(n, char(36))) return("the name " + q + subinstr(subinstr(names[i], char(96), "?"), char(36), "?") + q + " has a character that Stata reads as a macro (extract it in R or Python)")
    }
    return("")
}

/* The files of the manifest that is there, from r(): file, bytes, SHA-256 and
   the SHA-256 of the zip. */
void _dwuz_earlier(real scalar n)
{
    external string matrix _dwuz_E
    string rowvector e
    real scalar i, j
    for (i = 1; i <= n; i++) {
        e = J(1, 4, "")
        for (j = 1; j <= 4; j++) e[j] = st_global("r(v" + strofreal(4 * (i - 1) + j, "%12.0f") + ")")
        if (e[1] != "") _dwuz_E = _dwuz_E \ e
    }
}

/* A string as JSON; an empty one is null. */
string scalar _dwuz_js(string scalar s)
{
    string scalar t
    real scalar i
    if (s == "") return("null")
    t = subinstr(subinstr(s, char(92), 2 * char(92)), char(34), char(92) + char(34))
    for (i = 1; i <= 31; i++) t = subinstr(t, char(i), " ")
    return(char(34) + t + char(34))
}

/* The record of one file, with the fields dw_save writes. */
void _dwuz_record(string scalar to, string scalar f, string scalar sha, string scalar bytes, string scalar content)
{
    string scalar s, a, b
    a = "," + char(10) + "  "
    b = "," + char(10) + "    "
    s = "{" + char(10) + "  " + _dwuz_js("path") + ": " + _dwuz_js(st_local("place"))
    s = s + a + _dwuz_js("format") + ": " + (st_local("format") == "" ? 2 * char(34) : _dwuz_js(st_local("format")))
    s = s + a + _dwuz_js("written_at") + ": " + _dwuz_js(st_local("s_at"))
    s = s + a + _dwuz_js("user") + ": " + _dwuz_js(st_local("s_user"))
    s = s + a + _dwuz_js("dw_mode") + ": " + _dwuz_js(st_local("s_mode"))
    s = s + a + _dwuz_js("written_with") + ": " + (st_local("s_with") == "" ? "null" : st_local("s_with"))
    s = s + a + _dwuz_js("vintage") + ": " + _dwuz_js(st_local("vintage"))
    s = s + a + _dwuz_js("sha256") + ": " + _dwuz_js(sha)
    if (content != "") s = s + a + _dwuz_js("content_sha256") + ": " + _dwuz_js(content)
    if (st_local("at") == "1") {
        s = s + a + _dwuz_js("places") + ": {" + char(10) + "    " + _dwuz_js("repo") + ": " + _dwuz_js(st_local("p_repo_at"))
        s = s + b + _dwuz_js("teams") + ": " + _dwuz_js(st_local("p_teams_at")) + b + _dwuz_js("z") + ": " + _dwuz_js(st_local("p_z_at")) + char(10) + "  }"
    }
    s = s + a + _dwuz_js("metadata") + ": {" + char(10) + "    " + _dwuz_js("zip") + ": " + _dwuz_js(st_local("zip_name"))
    s = s + b + _dwuz_js("zip_sha256") + ": " + _dwuz_js(st_local("zip_sha"))
    s = s + b + _dwuz_js("zip_member") + ": " + _dwuz_js(f)
    s = s + b + _dwuz_js("bytes") + ": " + bytes
    s = s + b + _dwuz_js("url") + ": " + _dwuz_js(st_local("url"))
    s = s + b + _dwuz_js("fetched_at") + ": " + _dwuz_js(st_local("fetched_at"))
    _dwuz_put(to, s + char(10) + "  }" + char(10) + "}" + char(10))
}

/* The list of the folder's files: those of earlier calls, and these. Stays as
   it was when nothing in it changed. Sets the caller's manifest (the file to
   copy), and old and n_old: the files of an earlier zip. */
void _dwuz_manifest(string scalar to)
{
    external string matrix _dwuz_E, _dwuz_W
    string matrix E
    string colvector x
    string scalar s, a
    real scalar i
    E = J(0, 4, "")
    for (i = 1; i <= rows(_dwuz_E); i++) if (!anyof(_dwuz_W[., 2], _dwuz_E[i, 1])) E = E \ _dwuz_E[i, .]
    for (i = 1; i <= rows(_dwuz_W); i++) {
        E = E \ (_dwuz_W[i, 2], st_local("recbytes" + strofreal(i)), st_local("recsha" + strofreal(i)), st_local("zip_sha"))
    }
    E = sort(E, 1)
    x = J(0, 1, "")
    for (i = 1; i <= rows(E); i++) if (E[i, 4] != st_local("zip_sha")) x = x \ E[i, 1]
    st_local("n_old", strofreal(rows(x)))
    if (rows(x)) st_local("old", _dwuz_some(x))
    st_local("manifest", st_local("list"))
    if (st_local("m_there") == "1" & st_local("m_sha") == st_local("zip_sha") & st_local("m_url") == st_local("url") &
        st_local("m_fetched") == st_local("fetched_at") & rows(E) == rows(_dwuz_E)) {
        if (E == sort(_dwuz_E, 1)) return
    }
    a = "," + char(10) + "  "
    s = "{" + char(10) + "  " + _dwuz_js("format") + ": " + _dwuz_js("dw_unzip.manifest/1")
    s = s + a + _dwuz_js("zip") + ": " + _dwuz_js(st_local("zip_name"))
    s = s + a + _dwuz_js("zip_sha256") + ": " + _dwuz_js(st_local("zip_sha"))
    s = s + a + _dwuz_js("zip_bytes") + ": " + st_local("zip_bytes")
    s = s + a + _dwuz_js("url") + ": " + _dwuz_js(st_local("url"))
    s = s + a + _dwuz_js("fetched_at") + ": " + _dwuz_js(st_local("fetched_at"))
    s = s + a + _dwuz_js("unzipped_at") + ": " + _dwuz_js(st_local("now"))
    s = s + a + _dwuz_js("unzipped_by") + ": " + _dwuz_js(st_local("me"))
    s = s + a + _dwuz_js("written_with") + ": " + st_local("ww")
    s = s + a + _dwuz_js("files") + ": ["
    for (i = 1; i <= rows(E); i++) {
        s = s + (i == 1 ? "" : ",") + char(10) + "    {" + _dwuz_js("file") + ": " + _dwuz_js(E[i, 1]) + ", " + _dwuz_js("bytes") + ": " +
            (E[i, 2] == "" ? "null" : E[i, 2]) + ", " + _dwuz_js("sha256") + ": " + _dwuz_js(E[i, 3]) + ", " + _dwuz_js("zip_sha256") + ": " + _dwuz_js(E[i, 4]) + "}"
    }
    _dwuz_put(to, s + char(10) + "  ]" + char(10) + "}" + char(10))
    st_local("manifest", to)
}

/* What is copied to a place, a line each: from, a tab, to. */
void _dwuz_copies(string scalar list, string scalar place, string scalar p)
{
    external string matrix _dwuz_W
    string scalar s, i, to
    real scalar k
    s = ""
    for (k = 1; k <= rows(_dwuz_W); k++) {
        i = strofreal(k)
        to = place + "/" + _dwuz_W[k, 2]
        if (st_local("was" + p + "_" + i) != st_local("sha" + i)) s = s + st_local("from" + i) + char(9) + to + char(10)
        s = s + st_local("rec" + i) + char(9) + to + ".provenance.json" + char(10)
    }
    _dwuz_put(list, s + st_local("manifest") + char(9) + place + "/unzip_manifest.json" + char(10))
}

/* The finished records and where each goes, a line each: from, a tab, to. */
void _dwuz_records(string scalar list, string rowvector places)
{
    external string matrix _dwuz_W
    string scalar s
    real scalar k, p
    s = ""
    for (k = 1; k <= rows(_dwuz_W); k++) {
        for (p = 1; p <= cols(places); p++) s = s + st_local("rec" + strofreal(k)) + char(9) + places[p] + "/" + _dwuz_W[k, 2] + ".provenance.json" + char(10)
    }
    _dwuz_put(list, s)
}

end
