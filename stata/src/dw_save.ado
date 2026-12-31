*! version 1.14 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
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
*! v1.8: -overwrite- and -nooverwrite-, with R and Python's default when
*!       neither is given: a reviewer's sandbox file is replaced; any other
*!       existing file (producer, no dw_mode, a canonical target) stops the
*!       save (#320, step 4 decision 1). It always replaced before. CSV, TSV
*!       and gzipped output from the filename's extension (.csv, .tsv,
*!       .csv.gz, .tsv.gz), LF line endings, as R and Python write them.
*!       The canonical test is the public dw_is_canonical. Progress lines
*!       follow dw_verbosity
*! v1.9: -inputs()- records the input files and their SHA-256 in the
*!       sidecar's metadata, as R and Python's metadata = list(inputs = ...),
*!       so dw_provenance_diff can tell whether a new run reproduced the last
*! v1.10: the keys are checked with dw_isid, as R and Python check them:
*!       one observation with a missing key is accepted (Stata's -isid-
*!       refused it), two with the same missing key are duplicates, and the
*!       message lists up to five duplicates and names the file. -missok-
*!       in idvars() is accepted and changes nothing; -sort- still sorts
*!       by the keys; any other option stops with r(198) (#512)
*! v1.11: in reviewer mode the file is checked against the deposited file of
*!       the same place, as R and Python check it (same, same rows, differs,
*!       not deposited, not checked), with one line and, when the profile
*!       sets $dw_records_dir, an entry in <dw_records_dir>/<folder>/review.yml
*!       that names the producer and the reviewer. -noreview- skips the check.
*!       Returns r(review) and r(review_file)
*! v1.12: -force-: replacing a producer's deposit needs a yes at the prompt,
*!       or -force- in a script, as in R and Python (#614). -overwrite- alone
*!       replaced it before
*! v1.13: in producer mode the file and its record are copied to the deposit
*!       and to Z:, as in R and Python; before, they stayed in path(). A copy
*!       in one of those places counts for -overwrite- and -force- too, and a
*!       producer's save with neither place set stops
*! v1.14: in a project whose cso_project.yml sets places (from v0.23.0) the
*!       original is saved in its folder's home, compared first with what this
*!       clone last had, and copied to the other places (_dw_save_places).
*!       -original(teams|z)- names the home for one call

* dw_save — Stata sibling of the R dw_save() helper.
*
* Behaviour:
*   1. Validate that the target directory exists.
*   2. Refuse to replace an existing file unless overwrite applies (below);
*      a producer's deposit also needs a yes at the prompt, or -force-.
*   3. Enforce row uniqueness on `idvars()` via `dw_isid`, as R and Python
*      do: one missing key is accepted, two are duplicates (#512).
*   4. `compress` the dataset (.dta only).
*   5. Write <path>/<filename>: .csv, .tsv, .csv.gz or .tsv.gz by the
*      filename's extension (_dw_csv_write), otherwise .dta (`save`).
*   6. Write a sibling .provenance.json sidecar with the same shape the
*      R helpers emit, so reviewer-mode integrity checks work across
*      both languages.
*   7. In producer mode, copy both files to the deposit and to Z:
*      (_dw_mirror), whichever the profile sets. A copy that fails warns
*      (SAVE_MIRROR_FAILED). With neither place set the save stops before it
*      writes, and with Z: not connected it warns (SAVE_NO_Z_COPY). In any
*      other mode only a file written into the deposit with
*      -allow_canonical_write- is copied, to Z:.
*   8. In reviewer mode, check the file against the deposit and keep the
*      review file (_dw_review), as R and Python do; -noreview- skips it.
*
* Overwrite (R and Python's rule, step 4 decision 1): -overwrite- replaces
* an existing file and -nooverwrite- refuses to. With neither, a reviewer's
* write to the sandbox replaces the file, and every other write (producer
* mode, no dw_mode, a canonical target even with -allow_canonical_write-)
* refuses to replace one. For a producer an existing file is also a copy in
* the deposit or on Z:.
*
* Mode contract: if `$dw_mode == "reviewer"` and the target path lies under
* a canonical root ($teamsWrkDataCanonical / $teamsRawDataCanonical /
* $teamsFolderCanonical), the Z: drive root ($dwZDrive; v0.4.0 broadening)
* or the OneDrive-synced Teams library (dw_is_canonical), the save is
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

cap program drop dw_save
program define   dw_save, rclass

    * -nooverwrite- is read on a first pass: declared beside -overwrite-,
    * Stata takes it as turning -overwrite- off and sets no macro, so an
    * explicit "no" could not be told from no option at all.
    local zero `"`0'"'
    local n_before = 0$DW_WARN_N
    syntax , [noOVERwrite *]
    local ow_no = ("`overwrite'" == "nooverwrite")
    local 0 `"`zero'"'
    syntax , FILEname(string) Path(string) IDvars(string) ///
        [ METAdata(string asis)              ///
          METAFile(string)                   ///
          INPuts(string asis)                ///
          TItle(string asis)                 ///
          PROducer(string asis)              ///
          SOurces(string asis)               ///
          CONtact(string)                    ///
          VIntage(string)                    ///
          allow_canonical_write              ///
          NOCompress                         ///
          NOSidecar                          ///
          TAKEover                           ///
          ORIGinal(string)                   ///
          OVERwrite                          ///
          FORCE                              ///
          noREView                           ///
          FILLZ(string) ]
    _dw_mode, fn(dw_save) notpublisher("saves no data")
    _dw_z_check setting, fn(dw_save) value(`"`fillz'"')
    local fillz "`r(fill)'"
    local ow_yes = ("`overwrite'" == "overwrite")
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")

    * -asis- keeps the caller's quotes: title("x") arrives as "x" and
    * title(`"say "hi""') with its compound quotes, which the sidecar then
    * wrote as literal quotes or lost. Strip one level of quoting (#190).
    foreach o in metadata title producer sources {
        local `o' ``o''
    }

    * inputs(file sha256 [file sha256 ...]): pairs, a name with spaces in
    * double quotes. Checked before anything is written.
    local n_inputs = 0
    if `"`inputs'"' != "" {
        local rest `"`inputs'"'
        while `"`rest'"' != "" {
            gettoken f rest : rest
            gettoken h rest : rest
            if `"`h'"' == "" {
                noi di as error `"{phang}[cso_toolkit.dw_save] inputs() takes pairs of a file name and its SHA-256; `f' has no SHA-256.{p_end}"'
                noi di as error `"{phang}  Fix: inputs("a.csv" <sha256> "b.csv" <sha256>), as dw_fetch_inputs or _dw_sha256 give them.{p_end}"'
                error 198
            }
            local ++n_inputs
            local in_f`n_inputs' `"`f'"'
            local in_h`n_inputs' `"`h'"'
        }
    }

    *----------------------------------------------------------
    * 1. Mode contract -- block canonical OR Z: writes in reviewer mode
    *
    * v0.4.0 (issue #14) broadens the v0.3.0 canonical-only guard to
    * also cover the Z: drive root, matching the R + Python siblings.
    * Reviewer sessions must keep canonical + Z: deposits read-only.
    *----------------------------------------------------------
    quietly dw_is_canonical `"`path'"'
    local is_canon = ("`r(canonical)'" == "1")
    if "$dw_mode" == "reviewer" & "`allow_canonical_write'" == "" {
        if `is_canon' {
            _dw_warn WRITE_NOT_ALLOWED, fn(dw_save) rc(459) path(`"`path'/`filename'"') ///
                message(`"Reviewer mode forbids writes to the `r(where)' [`r(root)']."') ///
                why("reviewer sessions keep the canonical deposit and its Z: copy read-only; writes go to the sandbox.") ///
                fix("write under the sandbox (your profile's teamsWrkData), or pass -allow_canonical_write- for a deliberate Database Manager bootstrap.")
        }
    }

    * A producer saves in the deposit; Z: is its copy. A file saved straight on
    * Z: would not be in the deposit, or would differ from the one there, and
    * nothing would say so.
    local only_z = 0
    if `is_canon' local only_z = (`"`r(where)'"' == "Z: drive")
    * A project that sets places: the original goes to its home (pl is 1), and
    * a path on Z: or a folder that is not there yet is only a name.
    local pl 0
    if "$dw_mode" == "producer" & "`allow_canonical_write'" == "" {
        _dw_where `"`path'/`filename'"', original(`original')
        local pl = r(set)
    }
    if "$dw_mode" == "producer" & `only_z' & "`allow_canonical_write'" == "" & !`pl' {
        _dw_warn WRITE_NOT_ALLOWED, fn(dw_save) rc(459) path(`"`path'/`filename'"') ///
            message(`"A producer's file is not saved straight on the Z: drive [`r(root)']."') ///
            why("Z: holds the copy of the deposit, which dw_save makes by itself. A file saved only there is missing from the deposit, or differs from the one it has.") ///
            fix("save it at its place in the deposit (under teamsWrkData or teamsRawData), or pass -allow_canonical_write- to write on Z: alone on purpose.")
    }

    *----------------------------------------------------------
    * 2. Validate path
    *----------------------------------------------------------
    mata : st_numscalar("r(dirExist)", direxists("`path'"))
    if `r(dirExist)' == 0 & !`pl' {
        noi di as error "{phang}[cso_toolkit.dw_save] Directory does not exist: `path'.{p_end}"
        noi di as error "{phang}  Why: dw_save writes into an existing folder; it does not create one.{p_end}"
        noi di as error "{phang}  Fix: create it first (dw_mkdir), or correct path().{p_end}"
        error 601
    }

    *----------------------------------------------------------
    * 3. Normalise filename
    *----------------------------------------------------------
    * The format comes from the extension: .csv, .tsv, .csv.gz and .tsv.gz
    * are written as text; anything else is .dta, added when missing.
    * Drop a trailing ".dta" (it is added back below). The test used to be
    * strrpos(...) == length - 3, which also held for a three-letter name
    * with no ".dta" (0 == 0) and cut it to nothing: filename(gdp) wrote
    * <path>/.dta.
    local fname_lc = lower(`"`filename'"')
    local fmt "dta"
    foreach e in csv tsv csv.gz tsv.gz {
        local le = length(".`e'")
        if length(`"`fname_lc'"') > `le' & substr(`"`fname_lc'"', -`le', `le') == ".`e'" local fmt "`e'"
    }
    if "`fmt'" == "dta" {
        if length("`filename'") > 4 & substr("`fname_lc'", -4, 4) == ".dta" {
            local filename = substr("`filename'", 1, length("`filename'") - 4)
        }
        local filename `"`filename'.dta"'
    }
    local fullpath `"`path'/`filename'"'
    if `pl' | ("$dw_mode" == "producer" & "`allow_canonical_write'" == "" & `"`original'"' != "") {
        * This clone's base is compared with the deposit before anything is
        * written.
        _dw_save_places at `"`fullpath'"', original(`original') `takeover'
        foreach k in name home root repo teams deposit teams_copy z_copy p_repo p_teams p_z overrode {
            local at_`k' `"`r(`k')'"'
        }
        local fullpath `"`r(path)'"'
        local path = substr(`"`fullpath'"', 1, strrpos(`"`fullpath'"', "/") - 1)
        local is_canon 0
        if "`nosidecar'" != "" {
            _dw_warn SAVE_ARGUMENT_IGNORED, fn(dw_save) message(`"-nosidecar- is ignored for `at_name'."') ///
                why("the project sets places, and the record is what its repository keeps of a data file.") ///
                fix("drop it from the call.")
            local nosidecar ""
        }
    }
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
    * 3b. Overwrite (step 4, decision 1; #320)
    *----------------------------------------------------------
    * -overwrite- or -nooverwrite- if given; otherwise replace only a
    * reviewer's sandbox file, as R and Python do.
    if `ow_yes' & `ow_no' {
        noi di as error "{phang}[cso_toolkit.dw_save] -overwrite- and -nooverwrite- were both given.{p_end}"
        noi di as error "{phang}  Fix: pass one of them, or neither for the default (a reviewer's sandbox file is replaced; any other existing file is not).{p_end}"
        error 198
    }
    if `ow_yes' local ow 1
    else if `ow_no' local ow 0
    else local ow = ("$dw_mode" == "reviewer" & !`is_canon')
    * A producer's save also writes to the deposit and to Z:. A file that is
    * in neither, and can go to neither, would stay on this computer only.
    local is_prod = "$dw_mode" == "producer"
    * Outside producer mode, a file written into the deposit itself with
    * -allow_canonical_write- goes to Z: too.
    local fan = `is_prod' | (`is_canon' & "`allow_canonical_write'" != "")
    local m_teams ""
    local m_z ""
    if `pl' {
        local m_teams `"`at_teams_copy'"'
        local m_z `"`at_z_copy'"'
    }
    else if `fan' {
        _dw_places `"`fullpath'"'
        local m_teams `"`r(teams)'"'
        local m_z `"`r(z)'"'
        if `"`m_teams'`m_z'"' == "" & !`is_canon' & `is_prod' & "`allow_canonical_write'" == "" {
            noi di as error `"{phang}[cso_toolkit.dw_save] A producer's file must also go to the deposit (Teams) or to Z:, and neither has a place for `fullpath'.{p_end}"'
            noi di as error "{phang}  Why: a producer's output that is only on one computer cannot be reviewed or recovered.{p_end}"
            noi di as error "{phang}  Fix: write under teamsWrkData or teamsRawData, with teamsWrkDataCanonical or teamsRawDataCanonical set, and dwZDrive with dw_z_available for Z:. For a scratch file, use Stata's save.{p_end}"
            error 459
        }
    }
    local there ""
    local n_there 0
    foreach k in fullpath m_teams m_z {
        if `"``k''"' == "" continue
        capture confirm file `"``k''"'
        if _rc continue
        local there `"`there'`=cond(`n_there', ", ", "")'``k''"'
        local ++n_there
    }
    if `n_there' & !`ow' {
        _dw_warn FILE_EXISTS, fn(dw_save) rc(602) path(`"`fullpath'"') ///
            message(`"File exists and overwrite does not apply: `there'."') ///
            why("dw_save replaces a file only when asked (-overwrite-), or by default for a reviewer's write to the sandbox; a producer deposit, a canonical target and a session without dw_mode need the explicit option.") ///
            fix("pass -overwrite- to replace it on purpose, or write to a different filename() or path().")
    }

    *----------------------------------------------------------
    * 4. isid contract: dw_isid, the rule R and Python's dw_save use
    *    (#512). One observation with a missing key is accepted; two
    *    with the same missing key are duplicates. Stata's own -isid-
    *    refused even one missing key unless -missok- was given.
    *----------------------------------------------------------
    * idvars() may carry -isid-'s options after a comma, as before:
    * -missok- is accepted and changes nothing, since dw_isid already
    * accepts one missing key; -sort- still sorts the data by the keys.
    gettoken isid_names isid_opts : idvars, parse(",")
    if `"`isid_opts'"' != "" {
        local isid_zero `"`0'"'
        local 0 `"`isid_opts'"'
        capture syntax [, Sort MISSok]
        local opts_rc = _rc
        local 0 `"`isid_zero'"'
        if `opts_rc' {
            noi di as error `"{phang}[cso_toolkit.dw_save] idvars() takes the id variables and, after a comma, only -missok- or -sort-, as -isid- did; it got: `isid_opts'. No file written.{p_end}"'
            noi di as error "{phang}  Fix: drop the other options from idvars().{p_end}"
            error 198
        }
    }
    * dw_isid's message names the file about to be written, as R's does.
    * Its "OK" line is left out, as R's dw_save leaves it out (verbose =
    * FALSE); $dw_verbose is put back whatever happens.
    local isid_verbose `"$dw_verbose"'
    global dw_verbose 0
    capture noisily dw_isid `isid_names', where(`"`fullpath'"')
    local isid_rc = _rc
    global dw_verbose `"`isid_verbose'"'
    * -exit-, not -error-: dw_isid has printed the message already
    if `isid_rc' exit `isid_rc'
    * The id variables for the sidecar's "isid", abbreviations expanded,
    * here, before anything is written: expanded after the save, an option
    * stopped dw_save with the file written and no sidecar (review of #319).
    unab isid_vars : `isid_names'
    if "`sort'" != "" sort `isid_vars'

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
    _dw_current_user me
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
        quietly _dw_preflight, path(`"`=cond(`pl', `"`at_deposit'"', `"`ospath'"')'"') me(`"`me'"') start("$dw_session_start") `=cond(`is_rev', "reviewer", "")' `=cond(`pl', "based", "")'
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
        noi di as txt "{pstd}dw_save: takeover: writing `filename' without the multi-producer guards (`nog_short').{p_end}"
    }
    else if `multi' {
        local fired `"`dwc_fired'"'
        if "`fired'" != "" & "`takeover'" == "" {
            _dw_warn FILE_DIFFERS, fn(dw_save) rc(459) path(`"`fullpath'"') ///
                message("Multi-producer project: refusing to replace `fullpath'.") ///
                d1(`"`dwc_why1'"') d2(`"`dwc_why2'"') d3(`"`dwc_why3'"') ///
                fix("1. Reconcile first: sync or pull the other change, check the file's history (git log, the sidecar's user and written_at), and re-run, OR 2. if you have checked it and mean to replace it, pass -takeover-; the takeover is recorded in the new sidecar.")
        }
        if "`fired'" != "" {
            noi di as txt "{pstd}dw_save: takeover: replacing `filename' despite `fired' (recorded in the sidecar).{p_end}"
        }
        else if `"`dwc_note'"' != "" {
            noi di as txt `"{pstd}dw_save: note: `dwc_note'{p_end}"'
        }
    }

    * 4c. Replacing a producer's deposit needs a yes at the prompt, or -force-
    * (R's rule, in the three languages since v0.21.0; #614). Batch Stata, and
    * Stata run by another program, cannot be asked, so they stop.
    if `n_there' & `is_prod' & "`force'" == "" {
        if c(mode) != "batch" & "`c(console)'" == "" {
            noi di as text `"{phang}[cso_toolkit.dw_save] About to OVERWRITE an existing deposit: `there'{p_end}"'
            global DW_SAVE_ANSWER ""
            noi di as text "    Overwrite? [y/N]: " _request(DW_SAVE_ANSWER)
            local answer = lower(strtrim(`"$DW_SAVE_ANSWER"'))
            global DW_SAVE_ANSWER ""
            if !inlist(`"`answer'"', "y", "yes") {
                _dw_warn FILE_EXISTS, fn(dw_save) rc(602) path(`"`fullpath'"') ///
                    message("Overwrite declined at the prompt; nothing written.") ///
                    fix("run it again and answer y to overwrite, or write to a different filename() or path().")
            }
        }
        else {
            _dw_warn FILE_EXISTS, fn(dw_save) rc(602) path(`"`fullpath'"') ///
                message(`"Refusing to overwrite an existing producer deposit non-interactively: `there'."') ///
                why("-overwrite- alone replaces a deposit only after a yes at the prompt.") ///
                fix("pass -force- to replace it on purpose in a script, or run it in an interactive session.")
        }
    }

    *----------------------------------------------------------
    * 5. Compress (unless suppressed)
    *----------------------------------------------------------
    if "`nocompress'" == "" & "`fmt'" == "dta" {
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
    if `pl' quietly _dw_files mkdir `"`path'"'
    * What the producer's report compares with (_dw_review produced).
    local produced 0
    local reported = cond(`pl', `"`at_teams'"', `"`fullpath'"')
    if `is_prod' {
        capture quietly _dw_review produced before `"`reported'"'
        if !_rc {
            local produced = r(on)
            local dep_was "`r(was)'"
            local dep_there = cond(`produced', r(there), 0)
        }
        else local not_produced = _rc
    }
    * The record goes first, then the file takes its final name (#607): the
    * file is written to a temporary one, hashed there, and copied over the
    * final one once the record is in place. Cut short, the save leaves a
    * record that does not match the file, which every check reports, and never
    * a file without a record. Without a record there is nothing to order.
    local target `"`fullpath'"'
    if "`nosidecar'" == "" {
        tempfile target before
        capture erase `"`target'"'
    }
    if "`fmt'" == "dta" quietly save `"`target'"', replace
    else {
        local wopts = cond(substr("`fmt'", 1, 3) == "tsv", "tab", "") + cond(strpos("`fmt'", ".gz"), " gzip", "")
        _dw_csv_write using `"`target'"', `wopts'
    }
    if "`nosidecar'" != "" & `verbose' noi di as txt `"{pstd}dw_save: wrote `n_rows' x `n_cols' to `fullpath'{p_end}"'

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
                capture quietly _dw_sha256 using `"`target'"', as(`"`fullpath'"')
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
        _dwsave_jsonesc, string(`"`=cond(`pl', `"`at_name'"', `"`fullpath'"')'"')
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

        capture copy `"`sidecarpath'"' `"`before'"', replace
        local had = (_rc == 0)
        tempname fh
        quietly file open `fh' using `"`sidecarpath'"', write text replace

        file write `fh' "{" _n
        file write `fh' `"  "format": "dw_save.provenance/1","' _n
        file write `fh' `"  "path": "`esc_fullpath'","' _n
        file write `fh' `"  "written_at": "`esc_now'","' _n
        file write `fh' `"  "user": "`esc_user'","' _n
        file write `fh' `"  "dw_mode": "`esc_dwm'","' _n
        _dw_written_with ww
        file write `fh' `"  "written_with": `ww',"' _n
        file write `fh' `"  "datasignature": "`esc_datasig'","' _n
        if "`sha'" != "" file write `fh' `"  "sha256": "`sha'","' _n
        if `pl' {
            file write `fh' `"  "places": {"' _n
            file write `fh' `"    "repo": "`at_p_repo'","' _n
            file write `fh' `"    "teams": "`at_p_teams'","' _n
            file write `fh' `"    "z": "`at_p_z'""' _n
            file write `fh' "  }," _n
        }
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
            if "`takeover'" != "" & "`at_overrode'" == "" {
                local over ""
                foreach f of local fired {
                    if `"`over'"' != "" local over `"`over', "'
                    local over `"`over'"`f'""'
                }
                if !`guard' local over `""unguarded""'
                file write `fh' `"  "takeover": { "user": "`esc_user'", "at": "`esc_now'", "overrode": [`over'] },"' _n
            }
        }
        * With places, every project records what a takeover replaced.
        if "`at_overrode'" != "" {
            local over ""
            foreach f of local at_overrode {
                if `"`over'"' != "" local over `"`over', "'
                local over `"`over'"`f'""'
            }
            file write `fh' `"  "takeover": { "user": "`esc_user'", "at": "`esc_now'", "overrode": [`over'] },"' _n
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
        * The input record, as R and Python write metadata$inputs: an array
        * of objects with "file" and "sha256".
        if `n_inputs' {
            local recs ""
            forvalues k = 1/`n_inputs' {
                _dwsave_jsonesc, string(`"`in_f`k''"')
                local ef `"`r(out)'"'
                _dwsave_jsonesc, string(`"`in_h`k''"')
                local eh `"`r(out)'"'
                if `k' > 1 local recs `"`recs', "'
                local recs `"`recs'{"file": "`ef'", "sha256": "`eh'"}"'
            }
            file write `fh' `"    "inputs": [`recs'],"' _n
        }
        * The part of the record a command of the toolkit writes itself.
        if `"`metafile'"' != "" {
            tempname fm
            file open `fm' using `"`metafile'"', read text
            file read `fm' line
            while !r(eof) {
                file write `fh' `"    `macval(line)',"' _n
                file read `fm' line
            }
            file close `fm'
        }
        file write `fh' `"    "_end": "true""' _n
        file write `fh' "  }" _n
        file write `fh' "}" _n
        file close `fh'
        if `pl' _dw_save_places record `"`sidecarpath'"', before(`"`=cond(`had', `"`before'"', "")'"') overrode(`at_overrode')

        capture copy `"`target'"' `"`fullpath'"', replace
        if _rc {
            local rc = _rc
            if `had' capture copy `"`before'"' `"`sidecarpath'"', replace
            else capture erase `"`sidecarpath'"'
            noi di as error `"{phang}[cso_toolkit.dw_save] Could not write `fullpath' (r(`rc')).{p_end}"'
            noi di as error "{phang}  Fix: make sure the file is not open in another program (Excel locks .xlsx and .csv files), then run it again.{p_end}"
            error `rc'
        }
        if "`fmt'" == "dta" global S_FN `"`fullpath'"'
        if `verbose' noi di as txt `"{pstd}dw_save: wrote `n_rows' x `n_cols' to `fullpath'{p_end}"'
        if `verbose' noi di as txt `"{pstd}dw_save: wrote provenance sidecar -> `sidecarpath'{p_end}"'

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
            _dw_warn SAVE_RECORD_INCOMPLETE, fn(dw_save) path(`"`fullpath'"') ///
                message(`"Could not hash `filename': its record has no sha256. The file itself was written."') ///
                why("no hasher ran on this computer, or another program (antivirus, a sync client) holds the file.") ///
                fix("once the file is free, save it again with overwrite.")
        }
    }

    *----------------------------------------------------------
    * 8a. A producer's copies in the deposit and on Z: (_dw_mirror)
    *----------------------------------------------------------
    if `pl' _dw_save_places copies `"`fullpath'"', name(`"`at_name'"') home(`at_home') root(`"`at_root'"') repo(`"`at_repo'"') ///
        teams(`"`at_teams'"') teams_copy(`"`at_teams_copy'"') z_copy(`"`at_z_copy'"') p_repo(`at_p_repo') p_teams(`at_p_teams') p_z(`at_p_z')
    else if `fan' {
        _dw_mirror `"`fullpath'"' allowed
        * Said only when the profile looked for Z: and did not find it: a
        * project that sets no $dw_z_available has no Z: to miss.
        local za = lower(strtrim("$dw_z_available"))
        if "`za'" != "" & !inlist("`za'", "1", "true", "yes", "on", "t") & !`only_z' & (`is_canon' | `"`m_teams'"' != "") {
            _dw_warn SAVE_NO_Z_COPY, fn(dw_save) path(`"`fullpath'"') ///
                message(`"Z: is not connected, so `filename' was saved without its copy there."') ///
                why("Z: now has an earlier version of the file, or none, and dw_publish does not accept a file that Z: lacks.") ///
                fix("connect Z: and load the profile again, then save the file again with overwrite (and force in a do-file).")
        }
    }
    if `produced' | "`not_produced'" != "" {
        local shaopt ""
        if "`nosidecar'" == "" & "`sha'" != "" local shaopt "sha(`sha')"
        if "`not_produced'" != "" capture error `not_produced'
        else capture noisily _dw_review produced after `"`reported'"', rows(`n_rows') from(`n_before') there(`dep_there') ///
            was(`dep_was') keys(`isid_vars') user(`"`me'"') `shaopt'
        if _rc {
            local rc = _rc
            _dw_warn REPORT_NOT_WRITTEN, fn(dw_save) path(`"`fullpath'"') ///
                message(`"The producer's report could not be brought up to date with `filename' (error `rc'). The file itself was saved."') ///
                why("the folder for records could not be read or written to.") ///
                fix("check the folder dw_records_dir names, then save the file again.")
        }
    }

    *----------------------------------------------------------
    * 8b. The reviewer's check against the deposit (_dw_review)
    *
    * As R and Python's dw_save: a reviewer's write to the sandbox is
    * checked against the deposited file of the same place. It never
    * stops the save: the file is written by now.
    *----------------------------------------------------------
    local review_status ""
    local review_file ""
    local review_z ""
    local review_z_by ""
    if "$dw_mode" == "reviewer" & !`is_canon' & "`review'" != "noreview" {
        local shaopt ""
        if "`nosidecar'" == "" & "`sha'" != "" local shaopt "sha(`sha')"
        capture noisily _dw_review, path(`"`ospath'"') rows(`n_rows') isid(`isid_vars') user(`"`me'"') fmt(`fmt') fill(`fillz') `shaopt'
        if _rc {
            local rc = _rc
            _dw_warn REVIEW_CHECK_FAILED, fn(dw_save) path(`"`fullpath'"') ///
                message(`"The review check of `filename' failed (error `rc'). The file itself was written."') ///
                why("the deposited file, its record or the review file could not be read or written.") ///
                fix("compare the file with the deposit yourself (dw_compare), or save it again.")
        }
        else {
            local review_status "`r(status)'"
            local review_file `"`r(file)'"'
            local review_z "`r(z)'"
            local review_z_by `"`r(z_filled_by)'"'
        }
    }

    *----------------------------------------------------------
    * 9. Returns
    *----------------------------------------------------------
    return local path          `"`fullpath'"'
    return local format        "`fmt'"
    return scalar overwrite    = `ow'
    return local sidecar       `"`sidecarpath'"'
    return scalar n_rows       = `n_rows'
    return scalar n_cols       = `n_cols'
    return local datasignature `"`datasig'"'
    return local review        "`review_status'"
    return local review_file   `"`review_file'"'
    return local z             "`review_z'"
    return local z_filled_by   `"`review_z_by'"'
    quietly dw_warnings, from(`n_before')
    return add
end
