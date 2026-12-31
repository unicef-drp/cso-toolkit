*! field_check.do -- does this computer run what the toolkit's Stata helpers need? (#334)
*
* Since #334, dw_save and dw_collaboration call operating-system tools
* through -shell- instead of Stata's Python: the SHA-256 hasher (certutil on
* Windows), the clock (reg query, with PowerShell as a fallback) and git. They
* were tested on one development laptop. Before the next release, a sector
* Stata user runs this file once on their own computer and sends back the log
* it writes. See README.md in this folder.
*
* Usage, in Stata 16 or later, from the root of a cso-toolkit clone:
*     do stata/field_check/field_check.do
* or from anywhere, giving the clone's stata/src folder:
*     do "<clone>/stata/field_check/field_check.do" "<clone>/stata/src"
*
* What it changes: nothing outside one new folder under Stata's temporary
* folder, which it deletes at the end, and its own log file. At the end, also
* after an error or Break, it restores the data in memory, the ado path, the
* random-number state and the dw_* settings, and drops the toolkit programs
* it loaded, so that the project's own copies load again on next use.

args src

* The log first, so that even an early stop is recorded --------------------
capture log close cso_fc
local stamp = subinstr(subinstr("`c(current_date)'_`c(current_time)'", ":", "", .), " ", "", .)
local logf = subinstr(c(pwd), "\", "/", .) + "/cso_field_check_`stamp'.log"
capture log using "`logf'", text replace name(cso_fc)
if _rc {
    local t = subinstr(c(tmpdir), "\", "/", .)
    if substr("`t'", -1, 1) != "/" local t "`t'/"
    local logf "`t'cso_field_check_`stamp'.log"
    log using "`logf'", text replace name(cso_fc)
}

di as txt _n "{hline 72}" _n "cso-toolkit field check (#334)" _n "{hline 72}"
di as txt "Date         : `c(current_date)' `c(current_time)' (local)"
di as txt "Stata        : `c(stata_version)' " cond(c(MP), "MP", cond(c(SE), "SE", "BE")) ", born `c(born_date)'"
di as txt "OS           : `c(os)' / `c(osdtl)' / `c(machine_type)'"
di as txt "Working dir  : `c(pwd)'"
di as txt "Temp dir     : `c(tmpdir)'"

if c(stata_version) < 16 {
    di as error _n "FIELD CHECK: FAIL -- the toolkit's Stata commands need Stata 16 or later."
    log close cso_fc
    exit
}
version 16

* Where the helpers are -----------------------------------------------------
if `"`src'"' == "" local src = subinstr(c(pwd), "\", "/", .) + "/stata/src"
local src = subinstr(`"`src'"', "\", "/", .)
if substr(`"`src'"', -1, 1) == "/" local src = substr(`"`src'"', 1, length(`"`src'"') - 1)
capture confirm file `"`src'/_dw_shell.ado"'
if _rc {
    di as error _n "Cannot find the toolkit's Stata helpers in `src'."
    di as error "Run this file from the root of a cso-toolkit clone, or pass the clone's"
    di as error `"stata/src folder:  do "<clone>/stata/field_check/field_check.do" "<clone>/stata/src""'
    di as error _n "FIELD CHECK: NOT RUN"
    log close cso_fc
    exit
}

* Keep the session's state; everything below is undone at the end ---------
* The ado path, copied without expanding its compound quotes.
local ado_was : copy global S_ADO
local keep dw_mode dw_collaboration_model dw_project_file dw_session_start ///
    DW_SHELL_OK DW_UTC_BIAS DW_UTC_HOUR DW_OSHASH_OK DW_TEST_NOSHELL      ///
    DW_TEST_NOCLOCK DW_TEST_TZ DW_TEST_HOUR DW_TEST_FAILHASH DW_TEST_SHELLCWD ///
    rootFolder teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical ///
    teamsWrkData teamsWrkDataCanonical dwZDrive dw_z_available dw_records_dir  ///
    dw_record_reads projectFolder CSO_RUN_DIR
foreach g of local keep {
    local was_`g' : copy global `g'
    global `g' ""
}
* The toolkit's programs, by ado-file name. Copies already in memory (say, a
* project's vendored ones) are dropped, so that this clone's load; they are
* dropped again at the end, so that the project's load again. Subroutines of
* an ado-file go with its main program, and each helper redefines its own
* Mata functions when it loads. No -discard-: it would also clear stored
* estimates, close graphs and drop every other loaded program.
local tk : dir `"`src'"' files "*.ado"
local tkprogs ""
foreach f of local tk {
    local p = substr(`"`f'"', 1, length(`"`f'"') - 4)
    local tkprogs `tkprogs' `p'
    capture program drop `p'
}
adopath ++ `"`src'"'
preserve

*===========================================================================
* Programs
*===========================================================================
capture program drop _fc_rec
program define _fc_rec
    * _fc_rec <id> <PASS|FAIL|WARN|INFO|SKIP> <detail>
    args id status detail
    global FC_N = $FC_N + 1
    global FC_ID$FC_N `"`id'"'
    global FC_ST$FC_N `"`status'"'
    global FC_DT$FC_N `"`macval(detail)'"'
    if "`status'" == "FAIL" di as error `"  [`status'] `id': `macval(detail)'"'
    else di as result `"  [`status'] `id': `macval(detail)'"'
end

capture program drop _fc_show
program define _fc_show
    * Print every output line of the last _dw_shell call.
    forvalues i = 1/`r(n)' {
        di as txt `"      | `r(out`i')'"'
    }
end

capture program drop _fc_rmtree
program define _fc_rmtree
    * _fc_rmtree <folder>: delete a folder and its contents with Stata's own
    * -erase- and -rmdir-, for when -shell- does not run.
    args d
    local fs : dir `"`d'"' files "*", respectcase
    foreach f of local fs {
        capture erase `"`d'/`f'"'
    }
    local ds : dir `"`d'"' dirs "*", respectcase
    foreach s of local ds {
        _fc_rmtree `"`d'/`s'"'
    }
    capture rmdir `"`d'"'
end

capture program drop _fc_main
program define _fc_main
    * _fc_main <src> <root> <win>: sections 1 to 7. An error that escapes a
    * section ends this program only; the caller then restores the session.
    args src root win

    capture mkdir "`root'"
    if _rc {
        _fc_rec "0 test folder" FAIL "could not create `root' in Stata's temporary folder"
        exit
    }

    *=======================================================================
    di as txt _n "1. Stata and the helpers"
    *=======================================================================
    _fc_rec "1a Stata version" PASS "Stata `c(stata_version)' (16 or later is needed)"
    quietly findfile _dw_shell.ado
    local found = subinstr(`"`r(fn)'"', "\", "/", .)
    if strpos(`"`found'"', `"`src'"') == 1 _fc_rec "1b helpers" PASS `"loaded from `src'"'
    else _fc_rec "1b helpers" FAIL `"_dw_shell.ado found at `found', not in `src'"'
    foreach a in _dw_shell _dw_sha256 _dw_utc _dw_git _dw_json _dw_preflight dw_save dw_use dw_collaboration _dw_where _dw_base {
        capture quietly findfile `a'.ado
        if _rc {
            _fc_rec "1b helpers" FAIL "`a'.ado is missing from `src'"
            continue
        }
        tempname fh
        file open `fh' using `"`r(fn)'"', read text
        file read `fh' line
        file close `fh'
        di as txt `"      `a': `macval(line)'"'
    }
    local pwd = subinstr(c(pwd), "\", "/", .)
    if substr(`"`pwd'"', 1, 2) == "//" _fc_rec "1c working folder" INFO "a network (UNC) path: the helpers pass absolute paths to the OS tools, so this is supported"
    else _fc_rec "1c working folder" INFO "a local or mapped-drive path"

    *=======================================================================
    di as txt _n "2. Stata's -shell-"
    *=======================================================================
    quietly _dw_shell, probe
    local shell_ok = r(ok) == 1
    global FC_SHELLOK `shell_ok'
    if `shell_ok' _fc_rec "2a shell" PASS "-shell- runs commands in this session"
    else _fc_rec "2a shell" FAIL "-shell- does not run (disabled by policy?): dw_save cannot hash, time or guard its writes"

    *=======================================================================
    di as txt _n "3. The operating-system tools on the PATH that -shell- sees"
    *=======================================================================
    if `win' local tools certutil reg powershell git
    else if c(os) == "MacOSX" local tools shasum date git
    else local tools sha256sum date git
    foreach x of local tools {
        if !`shell_ok' {
            _fc_rec "3 `x'" SKIP "no -shell-"
            continue
        }
        if `win' quietly _dw_shell, cmd(where `x')
        else quietly _dw_shell, cmd(command -v `x')
        if r(ok) == 1 _fc_rec "3 `x'" PASS `"`r(out1)'"'
        else if "`x'" == "powershell" _fc_rec "3 `x'" WARN "not found (needed only as a clock fallback; see 5b)"
        else _fc_rec "3 `x'" FAIL "not found on the PATH that -shell- uses"
    }

    *=======================================================================
    di as txt _n "4. SHA-256 (the operating system's hasher, Stata's Java and Mata)"
    *=======================================================================
    * Test files in folders with a space and with accented letters in the
    * name, as in a user name or a shared-drive folder.
    local abc_ref "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    local big_ref "9e5c630590af086d064e518b3c1d1cf98e9f4bc9df4fa7cfa32879079a250f62"
    local d1 "`root'/folder with spaces"
    local d2 = "`root'/pasta_" + uchar(231) + uchar(227) + "o"
    capture noisily {
        mkdir "`d1'"
        mkdir "`d2'"
        foreach d in "`d1'" "`d2'" {
            tempname fh
            file open `fh' using "`d'/abc file.txt", write binary replace
            file write `fh' %3s "abc"
            file close `fh'
        }
        * 2 MB, over Mata's 1 MB limit: only the OS hasher or Java can hash it.
        tempname fh
        file open `fh' using "`d1'/big file.bin", write binary replace
        forvalues i = 1/131072 {
            file write `fh' %16s "0123456789abcdef"
        }
        file close `fh'

        if `shell_ok' {
            * -nojava nomata-: 4a to 4c test the OS hasher alone.
            _dw_sha256 using "`d1'/abc file.txt", nojava nomata
            if "`r(sha256)'" == "`abc_ref'" & "`r(method)'" == "os" _fc_rec "4a OS hasher" PASS "correct hash of a 3-byte file (path with spaces)"
            else _fc_rec "4a OS hasher" FAIL "got '`r(sha256)'' by '`r(method)''"
            if "`r(sha256)'" != "`abc_ref'" & `win' {
                quietly _dw_shell, cmd(certutil -hashfile "`d1'/abc file.txt" SHA256)
                _fc_show
            }
            _dw_sha256 using "`d1'/big file.bin", nojava nomata
            if "`r(sha256)'" == "`big_ref'" _fc_rec "4b OS hasher, 2 MB" PASS "correct hash of a file over Mata's 1 MB limit"
            else _fc_rec "4b OS hasher, 2 MB" FAIL "got '`r(sha256)'' by '`r(method)''"
            _dw_sha256 using "`d2'/abc file.txt", nojava nomata
            * No hash is a WARN: dw_save then falls back to Java or Mata, or
            * stops.
            * A wrong hash is a FAIL: dw_save would record it as the file's.
            if "`r(sha256)'" == "`abc_ref'" _fc_rec "4c OS hasher, accents" PASS "correct hash in a folder with accented letters"
            else if "`r(sha256)'" == "" _fc_rec "4c OS hasher, accents" WARN "no hash in a folder with accented letters (dw_save falls back to Java in Stata 17+, see 4e, or to Mata up to 1 MB, then stops loudly)"
            else _fc_rec "4c OS hasher, accents" FAIL "wrong hash in a folder with accented letters: got '`r(sha256)'' by '`r(method)''; dw_save would record it"
        }
        else {
            _fc_rec "4a OS hasher" SKIP "no -shell-"
            _fc_rec "4b OS hasher, 2 MB" SKIP "no -shell-"
            _fc_rec "4c OS hasher, accents" SKIP "no -shell-"
        }
        _dw_sha256 using "`d1'/abc file.txt", noos nojava
        if "`r(sha256)'" == "`abc_ref'" & "`r(method)'" == "mata" _fc_rec "4d Mata hasher" PASS "correct hash (the last fallback, for files up to 1 MB)"
        else _fc_rec "4d Mata hasher" FAIL "got '`r(sha256)'' by '`r(method)''"
        * 4e. Java, the fallback when the OS hasher gives no hash (Stata
        * 17+). No hash is a WARN: it matters only when the OS hasher fails
        * too. A wrong hash is a FAIL: dw_save would record it.
        if c(stata_version) >= 17 {
            _dw_sha256 using "`d1'/big file.bin", noos nomata
            local j1 "`r(sha256)'"
            _dw_sha256 using "`d2'/abc file.txt", noos nomata
            local j2 "`r(sha256)'"
            if "`j1'" == "`big_ref'" & "`j2'" == "`abc_ref'" _fc_rec "4e Java hasher" PASS "correct hash of a 2 MB file and in a folder with accented letters (the fallback when the OS hasher gives no hash)"
            else if inlist("`j1'", "", "`big_ref'") & inlist("`j2'", "", "`abc_ref'") _fc_rec "4e Java hasher" WARN "Stata's Java gave no hash for the 2 MB file, for the folder with accented letters, or for both; if the OS hasher fails there, only files up to 1 MB are hashed (in Mata)"
            else _fc_rec "4e Java hasher" FAIL "got '`j1'' for the 2 MB file and '`j2'' in the folder with accented letters; dw_save would record it"
        }
        else _fc_rec "4e Java hasher" INFO "Stata `c(stata_version)' has no -java:-; if the OS hasher fails, only files up to 1 MB are hashed (in Mata)"
    }
    if _rc _fc_rec "4 SHA-256" FAIL "stopped with error r(`=_rc')"

    *=======================================================================
    di as txt _n "5. The UTC clock"
    *=======================================================================
    local tz : env TZ
    local reg_ok 0
    local ps_ok 0
    local ps_now ""
    capture noisily {
        if `win' & `shell_ok' {
            quietly _dw_shell, cmd(reg query "HKLM\SYSTEM\CurrentControlSet\Control\TimeZoneInformation" /v ActiveTimeBias)
            _fc_show
            forvalues i = 1/`r(n)' {
                if ustrregexm(`"`r(out`i')'"', "ActiveTimeBias\s+REG_DWORD\s+0x[0-9a-fA-F]+") local reg_ok 1
            }
            if `reg_ok' _fc_rec "5a reg query" PASS "the time-zone offset is readable"
            else _fc_rec "5a reg query" FAIL "the time-zone offset could not be read"

            quietly _dw_shell, cmd(powershell -NoProfile -NonInteractive -Command "[DateTime]::UtcNow.ToString('s', [Globalization.CultureInfo]::InvariantCulture)")
            _fc_show
            if r(ok) == 1 & ustrregexm(`"`r(out1)'"', "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$") {
                local ps_ok 1
                local ps_now `"`r(out1)'"'
                _fc_rec "5b PowerShell" PASS "UTC `ps_now'"
            }
            else if `reg_ok' & `"`tz'"' == "" _fc_rec "5b PowerShell" WARN "PowerShell gave no UTC time; not needed here (reg query works, TZ unset)"
            else _fc_rec "5b PowerShell" FAIL "PowerShell gave no UTC time, and it is needed here (reg query failed or TZ is set)"
        }
        else if `shell_ok' {
            quietly _dw_shell, cmd(date -u +%Y-%m-%dT%H:%M:%S)
            _fc_show
            if r(ok) == 1 {
                local ps_ok 1
                local ps_now `"`r(out1)'"'
                _fc_rec "5a date -u" PASS "UTC `ps_now'"
            }
            else _fc_rec "5a date -u" FAIL "date -u failed"
        }
        else _fc_rec "5a clock" SKIP "no -shell-"

        if `"`tz'"' == "" _fc_rec "5c TZ variable" INFO "not set (the usual case)"
        else _fc_rec "5c TZ variable" INFO `"set to `tz': the UTC time then comes from PowerShell"'
        _dw_utc
        local now `"`r(now)'"'
        local how "`r(method)'"
        * The second clock is independent of _dw_utc only when _dw_utc read
        * another source: on Windows it is PowerShell, which _dw_utc also
        * uses when TZ is set; elsewhere both use date -u.
        local same = (`win' & "`how'" == "powershell") | (!`win' & "`how'" == "date")
        if !ustrregexm(`"`now'"', "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$") {
            _fc_rec "5d _dw_utc" FAIL `"no UTC time (r(now) '`now'', method `how')"'
        }
        else {
            local u = clock(subinstr(substr(`"`now'"', 1, 19), "T", " ", 1), "YMDhms")
            local l = clock("`c(current_date)' `c(current_time)'", "DMYhms")
            local off = (`l' - `u') / 60000
            local plaus = abs(`off') <= 14 * 60 & mod(round(`off'), 15) == 0
            if `ps_ok' {
                local p = clock(subinstr(`"`ps_now'"', "T", " ", 1), "YMDhms")
                local gap = abs(`u' - `p') / 1000
            }
            if `ps_ok' & !`same' {
                if `gap' <= 120 _fc_rec "5d _dw_utc" PASS `"`now' by `how'; `=round(`gap')' s from the independent UTC clock"'
                else _fc_rec "5d _dw_utc" FAIL `"`now' by `how' is `=round(`gap')' s away from the independent UTC clock (`ps_now')"'
            }
            else if `ps_ok' & `same' {
                if `gap' > 120 _fc_rec "5d _dw_utc" FAIL `"`now' by `how' is `=round(`gap')' s away from a second call of the same tool (`ps_now')"'
                else if `plaus' _fc_rec "5d _dw_utc" PASS `"`now' by `how', `=round(`off')' min from local time, a plausible offset (no independent clock here: the cross-check uses the same tool)"'
                else _fc_rec "5d _dw_utc" FAIL `"`now' by `how' is `=round(`off')' min from local time"'
            }
            else {
                if `plaus' _fc_rec "5d _dw_utc" WARN `"`now' by `how', a plausible offset of `=round(`off')' min; not cross-checked"'
                else _fc_rec "5d _dw_utc" FAIL `"`now' by `how' is `=round(`off')' min from local time"'
            }
            quietly _dw_utc
            di as txt "      a second call: `r(now)' by `r(method)'"
        }
    }
    if _rc _fc_rec "5 clock" FAIL "stopped with error r(`=_rc')"

    *=======================================================================
    di as txt _n "6. git, run by Stata"
    *=======================================================================
    global FC_GITOK 0
    if `shell_ok' {
        capture noisily _fc_git "`root'"
        if _rc _fc_rec "6 git" FAIL "stopped with error r(`=_rc')"
    }
    else _fc_rec "6 git" SKIP "no -shell-"

    *=======================================================================
    di as txt _n "7. dw_save end to end, in a multi-producer project"
    *=======================================================================
    capture noisily _fc_save "`root'"
    if _rc _fc_rec "7 dw_save" FAIL "stopped with error r(`=_rc')"
    capture noisily _fc_places "`root'"
    if _rc _fc_rec "7e repository first" FAIL "stopped with error r(`=_rc')"
end

* Sections 6 and 7 are programs of their own, so that -exit- ends only the
* section.
capture program drop _fc_git
program define _fc_git
    * _fc_git <root>: git through _dw_shell and _dw_git; sets $FC_GITOK.
    args root
    global FC_GITOK 0
    quietly _dw_shell, cmd(git --version)
    if r(ok) != 1 {
        _fc_rec "6a git --version" FAIL "git does not run from Stata"
        exit
    }
    global FC_GITOK 1
    _fc_rec "6a git --version" PASS `"`r(out1)'"'

    * A throwaway repository; the user's own hooks and line-ending settings
    * do not apply.
    local repo "`root'/repo with spaces"
    mkdir "`repo'"
    foreach f in "x.dta" "x.dta.provenance.json" {
        tempname fh
        file open `fh' using "`repo'/`f'", write text replace
        file write `fh' "field check" _n
        file close `fh'
    }
    local g `"git -C "`repo'" -c init.defaultBranch=main -c user.name=cso-field-check -c user.email=field-check@example.invalid -c commit.gpgsign=false -c core.autocrlf=false -c core.safecrlf=false -c core.hooksPath="`root'/no-hooks""'
    quietly _dw_shell, cmd(`g' init -q && `g' add -- x.dta x.dta.provenance.json && `g' commit -q -m "field check")
    if r(ok) != 1 {
        _fc_show
        _fc_rec "6b git repository" FAIL "could not create a test repository"
        exit
    }
    * git before 2.28 ignores init.defaultBranch and names the branch master.
    _dw_git info using "`repo'/x.dta"
    if !inlist("`r(branch)'", "", "HEAD") & ustrregexm("`r(commit)'", "^[0-9a-f]{40}$") {
        _fc_rec "6b _dw_git info" PASS "branch `r(branch)', commit `=substr("`r(commit)'", 1, 12)'"
    }
    else _fc_rec "6b _dw_git info" FAIL "branch '`r(branch)'', commit '`r(commit)''"
    _dw_git settled using "`repo'/x.dta", sidecar("`repo'/x.dta.provenance.json")
    local s1 = r(settled)
    tempname fh
    file open `fh' using "`repo'/x.dta", write text append
    file write `fh' "changed" _n
    file close `fh'
    _dw_git settled using "`repo'/x.dta", sidecar("`repo'/x.dta.provenance.json")
    local s2 = r(settled)
    if `s1' == 1 & `s2' == 0 _fc_rec "6c _dw_git settled" PASS "a committed file is settled; a changed one is not"
    else _fc_rec "6c _dw_git settled" FAIL "settled gave `s1' (committed) and `s2' (changed); expected 1 and 0"
end

capture program drop _fc_save
program define _fc_save
    * _fc_save <root>: dw_save's guarded write in a multi-producer project.
    args root
    local proj "`root'/project"
    mkdir "`proj'"
    if "$FC_GITOK" == "1" quietly _dw_shell, cmd(git -C "`proj'" init -q)
    else mkdir "`proj'/.git"
    tempname fh
    file open `fh' using "`proj'/cso_project.yml", write text replace
    file write `fh' "schema: cso_project/1" _n "collaboration: multi-producer" _n "collaboration_since: 2026-11-20" _n
    file close `fh'
    dw_collaboration, root("`proj'") reload
    if "`r(model)'" != "multi-producer" {
        _fc_rec "7a dw_collaboration" FAIL "read model '`r(model)'' from the test project"
        exit
    }
    if "`r(session_start)'" == "" _fc_rec "7a dw_collaboration" FAIL "no session start (the UTC clock did not answer)"
    else _fc_rec "7a dw_collaboration" PASS "multi-producer; session start `r(session_start)'"

    clear
    set obs 5
    gen id = _n
    gen v = 10 * _n
    capture noisily dw_save, filename(fc) path("`proj'") idvars(id)
    if _rc {
        _fc_rec "7b dw_save" FAIL "the guarded write stopped with error r(`=_rc') (see the message above)"
        exit
    }
    _dw_json using "`proj'/fc.dta.provenance.json", keys(sha256 written_at)
    local side_sha `"`r(v1)'"'
    local side_at `"`r(v2)'"'
    _dw_sha256 using "`proj'/fc.dta"
    if "`side_sha'" == "`r(sha256)'" & "`side_sha'" != "" & ustrregexm(`"`side_at'"', "Z$") {
        _fc_rec "7b dw_save" PASS "the sidecar has the file's sha256 and a UTC written_at (`side_at')"
    }
    else _fc_rec "7b dw_save" FAIL "sidecar sha256 '`side_sha'' (file '`r(sha256)''), written_at '`side_at''"
    replace v = v + 1
    capture noisily dw_save, filename(fc) path("`proj'") idvars(id) overwrite force
    if _rc {
        _fc_rec "7c dw_save again" FAIL "a second write in the same session stopped with error r(`=_rc')"
        exit
    }
    _fc_rec "7c dw_save again" PASS "a second write in the same session goes through"

    * The out-of-band guard: the file is changed without dw_save, so its
    * hash no longer matches the sidecar's, and the next dw_save must refuse.
    replace v = v + 1
    quietly save "`proj'/fc.dta", replace
    capture dw_save, filename(fc) path("`proj'") idvars(id) overwrite force
    if _rc == 459 _fc_rec "7d out-of-band guard" PASS "a file changed outside dw_save is not replaced (error 459, as expected)"
    else if _rc _fc_rec "7d out-of-band guard" FAIL "dw_save stopped with error r(`=_rc'), not the guard's 459"
    else _fc_rec "7d out-of-band guard" FAIL "dw_save replaced a file changed outside it: the guard did not fire"
end

capture program drop _fc_places
program define _fc_places
    * _fc_places <root>: a file kept in the repository, with its copies.
    args root
    if "$FC_GITOK" != "1" {
        _fc_rec "7e repository first" INFO "not checked: git does not run"
        exit
    }
    local d "`root'/places"
    foreach x in "" /repo /repo/wrk /teams /teams/wrk /teams/raw /z {
        mkdir "`d'`x'"
    }
    quietly _dw_shell, cmd(git -C "`d'/repo" init -q)
    tempname fh
    file open `fh' using "`d'/repo/cso_project.yml", write text replace
    file write `fh' "schema: cso_project/1" _n "places:" _n "  default: repo" _n "  repo_raw: raw" _n "  repo_wrk: wrk" _n
    file close `fh'
    file open `fh' using "`d'/repo/.gitignore", write text replace
    file write `fh' "/wrk/**" _n "!/wrk/**/*.provenance.json" _n ".dw_base/" _n
    file close `fh'
    global rootFolder "`d'/repo"
    global teamsFolder "`d'/teams"
    global teamsFolderCanonical "`d'/teams"
    global teamsRawData "`d'/teams/raw"
    global teamsRawDataCanonical "`d'/teams/raw"
    global teamsWrkData "`d'/teams/wrk"
    global teamsWrkDataCanonical "`d'/teams/wrk"
    global dwZDrive "`d'/z"
    global dw_z_available "1"
    global dw_mode "producer"

    clear
    set obs 5
    gen id = _n
    gen v = 10 * _n
    capture noisily dw_save, filename(fc) path("`d'/teams/wrk") idvars(id)
    if _rc {
        _fc_rec "7e repository first" FAIL "the save stopped with error r(`=_rc') (see the message above)"
        exit
    }
    local all ""
    local n 0
    foreach x in repo teams z {
        capture confirm file "`d'/`x'/wrk/fc.dta.provenance.json"
        if !_rc local ++n
        capture quietly _dw_sha256 using "`d'/`x'/wrk/fc.dta"
        if !_rc local all "`all' `r(sha256)'"
    }
    local same : list uniq all
    if `n' == 3 & `: word count `all'' == 3 & `: word count `same'' == 1 _fc_rec "7e repository first" PASS "the same file, with its record, in the repository, on Teams and on Z: (test folders)"
    else _fc_rec "7e repository first" FAIL "`: word count `all'' of 3 files (`: word count `same'' different), `n' of 3 records"

    * A colleague's newer file on Teams: a save stops, a read brings it here.
    replace v = v + 1
    quietly save "`d'/teams/wrk/fc.dta", replace
    local now = v[1]
    replace v = v + 1
    capture dw_save, filename(fc) path("`d'/teams/wrk") idvars(id) overwrite force
    if _rc == 459 _fc_rec "7f a colleague's file" PASS "a newer file on Teams is not replaced before it is read (error 459, as expected)"
    else _fc_rec "7f a colleague's file" FAIL "the save gave r(`=_rc'), not 459: a colleague's file can be replaced"
    capture noisily dw_use, filename(fc.dta) path("`d'/teams/wrk")
    local rc = _rc
    if c(stata_version) < 17 {
        if `rc' == 459 _fc_rec "7g the newer file" INFO "Stata 16 cannot keep the earlier file, so the read stopped, as expected"
        else _fc_rec "7g the newer file" FAIL "the read gave r(`rc'), not the 459 expected in Stata 16"
        exit
    }
    if `rc' {
        _fc_rec "7g the newer file" FAIL "the read stopped with error r(`rc') (see the message above)"
        exit
    }
    local got = v[1]
    capture local kept : dir "`d'/repo/wrk/_superseded" files "fc__*.dta"
    if `got' == `now' & `: word count `kept'' == 1 _fc_rec "7g the newer file" PASS "the read brought it into the repository, and kept the earlier one"
    else _fc_rec "7g the newer file" FAIL "read `got' (expected `now'), and `: word count `kept'' earlier file(s) kept (expected 1)"
end

*===========================================================================
* Run
*===========================================================================
global FC_N 0
global FC_SHELLOK 0
global FC_GITOK 0
local win = c(os) == "Windows"
* A random folder suffix, with the user's random-number state put back.
local rng_was = c(rngstate)
local seed = floor(1e6 * runiform())
set rngstate `rng_was'
local t = subinstr(c(tmpdir), "\", "/", .)
if substr("`t'", -1, 1) != "/" local t "`t'/"
local root "`t'cso_field_check_`stamp'_`seed'"

capture noisily _fc_main "`src'" "`root'" `win'
if _rc == 1 _fc_rec "stopped" FAIL "the check was stopped with Break; the items after this point did not run"
else if _rc _fc_rec "stopped" FAIL "the check stopped early with error r(`=_rc'); the items after this point did not run"

*===========================================================================
* Clean up and restore (also after an error or Break above)
*===========================================================================
if strpos("`root'", "cso_field_check_") {
    mata: st_local("left", strofreal(direxists(st_local("root"))))
    if `left' & "$FC_SHELLOK" == "1" {
        if `win' {
            local rw = subinstr("`root'", "/", "\", .)
            capture quietly _dw_shell, cmd(rmdir /s /q "`rw'")
        }
        else capture quietly _dw_shell, cmd(rm -rf "`root'")
        mata: st_local("left", strofreal(direxists(st_local("root"))))
    }
    if `left' {
        capture _fc_rmtree "`root'"
        mata: st_local("left", strofreal(direxists(st_local("root"))))
    }
    if `left' _fc_rec "8 clean-up" WARN "could not delete the test folder `root'; please delete it by hand"
    else _fc_rec "8 clean-up" PASS "no test folder is left behind"
}
foreach g of local keep {
    global `g' : copy local was_`g'
}
global S_ADO : copy local ado_was
foreach p of local tkprogs {
    capture program drop `p'
}
restore

*===========================================================================
* Summary
*===========================================================================
local nfail 0
local nwarn 0
di as txt _n "{hline 72}" _n "Summary" _n "{hline 72}"
forvalues i = 1/$FC_N {
    local st : copy global FC_ST`i'
    local id : copy global FC_ID`i'
    local dt : copy global FC_DT`i'
    if "`st'" == "FAIL" local ++nfail
    if "`st'" == "WARN" local ++nwarn
    di as txt %-6s "`st'" `"`macval(id)': `macval(dt)'"'
}
if `nfail' di as error _n "FIELD CHECK: FAIL (`nfail' failed, `nwarn' warnings)"
else if `nwarn' di as result _n "FIELD CHECK: PASS with `nwarn' warning(s)"
else di as result _n "FIELD CHECK: PASS"
di as txt _n "Please send this log file to the cso-toolkit maintainers:"
di as txt "  `logf'"
forvalues i = 1/$FC_N {
    macro drop FC_ID`i' FC_ST`i' FC_DT`i'
}
macro drop FC_N FC_GITOK FC_SHELLOK
capture program drop _fc_rec _fc_show _fc_rmtree _fc_main _fc_git _fc_save _fc_places
log close cso_fc
