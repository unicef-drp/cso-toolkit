*! test_native_helpers.do -- the native Stata helpers that replace Stata's Python (#334).
*
* _dw_shell runs one operating-system command line; _dw_sha256 hashes a file
* with the OS hasher (certutil, shasum, sha256sum), then with Stata's Java
* (Stata 17+) or, for a small file, a SHA-256 written in Mata; _dw_utc gives the UTC time; _dw_json reads a JSON
* file; _dw_git asks git for a file's branch, commit and whether it is
* settled; _dw_iso_ms reads an ISO-8601 time with its zone. dw_save and
* dw_collaboration use them instead of Python, so the toolkit's Stata side
* needs no second runtime.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_native_helpers.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
global DW_TEST_NOSHELL ""
global DW_TEST_NOCLOCK ""
global DW_TEST_TZ ""
global DW_TEST_HOUR ""
global DW_SHELL_OK ""

local d = subinstr(c(tmpdir), "\", "/", .)
if substr("`d'", -1, 1) != "/" local d "`d'/"
* A fresh folder: Stata's default seed repeats runiform() across sessions.
local root "`d'cso_native_`=string(clock(c(current_date) + " " + c(current_time), "DMYhms"), "%15.0f")'_`=floor(runiform() * 1e6)'"
mkdir "`root'"

*------------------------------------------------------------------
* ENV-01. _dw_shell: output, the sentinel, a failing command, no shell
*------------------------------------------------------------------
_dw_shell, cmd(echo cso-one)
assert r(ok) == 1
assert r(n) == 1
assert `"`r(out1)'"' == "cso-one"

_dw_shell, cmd(git --no-such-option-cso)
assert r(ok) == 0
assert r(n) >= 1                                     // git's own message

_dw_shell, probe
assert r(ok) == 1
assert "$DW_SHELL_OK" == "1"

global DW_TEST_NOSHELL 1
_dw_shell, cmd(echo never)
assert missing(r(ok))
assert r(n) == 0
_dw_shell, probe
assert r(ok) == 0
global DW_TEST_NOSHELL ""
global DW_SHELL_OK ""

capture _dw_shell
assert _rc == 198

*------------------------------------------------------------------
* ENV-02. _dw_sha256: the FIPS 180-4 vectors through Mata; the OS hasher, Java
*    (Stata 17+) and Mata agree; spaces and non-ASCII in the path; the
*    padding boundaries; Mata's 1 MB limit, which Java does not have; the
*    order of the routes; missing file, folder; a path that starts with
*    "~"; on Windows a path the shell would rewrite, and a file another
*    program holds
*------------------------------------------------------------------
* The vectors as files, hashed in Mata (-noos nojava-); Mata in an ado-file
* is private to it, so the tests go through the command. In Stata 17 and
* later -noos- alone gives the Java route, which must agree. 56 bytes is
* the length that needs a second padding block.
local java = (c(stata_version) >= 17)
local v1 "abc"
local h1 "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
local v2 "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
local h2 "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
forvalues k = 1/2 {
    mata: fh = fopen(st_local("root") + "/v`k'.txt", "w"); fwrite(fh, st_local("v`k'")); fclose(fh)
    _dw_sha256 using "`root'/v`k'.txt", noos nojava
    assert "`r(method)'" == "mata"
    assert "`r(sha256)'" == "`h`k''"
    _dw_sha256 using "`root'/v`k'.txt"
    assert "`r(method)'" == "os"
    assert "`r(sha256)'" == "`h`k''"
    if `java' {
        _dw_sha256 using "`root'/v`k'.txt", noos
        assert "`r(method)'" == "java"
        assert "`r(sha256)'" == "`h`k''"
    }
}

* A ~10 KB file with every byte value, written here.
local f "`root'/bytes with space.bin"
mata: fh = fopen(st_local("f"), "w"); for (i = 1; i <= 40; i++) fwrite(fh, char((0..255))); fclose(fh)
_dw_sha256 using "`f'"
assert "`r(method)'" == "os"
local os_sha "`r(sha256)'"
assert ustrregexm("`os_sha'", "^[0-9a-f]{64}$")
_dw_sha256 using "`f'", noos nojava
assert "`r(method)'" == "mata"
assert "`r(sha256)'" == "`os_sha'"

if `java' {
    _dw_sha256 using "`f'", noos
    assert "`r(method)'" == "java"
    assert "`r(sha256)'" == "`os_sha'"
}

* Non-ASCII in the path (the console code page).
local g "`root'/ação_ü.bin"
copy "`f'" "`g'"
_dw_sha256 using "`g'"
assert "`r(method)'" == "os"
assert "`r(sha256)'" == "`os_sha'"
if `java' {
    _dw_sha256 using "`g'", noos
    assert "`r(method)'" == "java"
    assert "`r(sha256)'" == "`os_sha'"
    * Java leaves the file free: it can be replaced at once.
    copy "`f'" "`g'", replace
}

* An empty file.
local e "`root'/empty.csv"
tempname fh
file open `fh' using "`e'", write text replace
file close `fh'
_dw_sha256 using "`e'"
assert "`r(sha256)'" == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
_dw_sha256 using "`e'", noos nojava
assert "`r(method)'" == "mata"
assert "`r(sha256)'" == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
if `java' {
    _dw_sha256 using "`e'", noos
    assert "`r(method)'" == "java"
    assert "`r(sha256)'" == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
}

* Lengths around the padding boundaries (55/56 and 63/64/65 bytes, then the
* same one block on): Mata and the OS hasher agree.
foreach L in 55 56 57 63 64 65 119 120 121 {
    local p "`root'/len`L'.txt"
    mata: fh = fopen(st_local("p"), "w"); fwrite(fh, `L' * "a"); fclose(fh)
    _dw_sha256 using "`p'"
    assert "`r(method)'" == "os"
    local o "`r(sha256)'"
    _dw_sha256 using "`p'", noos nojava
    assert "`r(method)'" == "mata"
    assert "`r(sha256)'" == "`o'"
}

* Mata's limit: a file of exactly 1 MB is hashed, and agrees with the OS
* hasher; one byte more is not hashed in Mata, and is in Java.
local m "`root'/one_mb.bin"
mata: fh = fopen(st_local("m"), "w"); fwrite(fh, char(mod((1..1048576) :* 7919, 256))); fclose(fh)
_dw_sha256 using "`m'"
assert "`r(method)'" == "os"
local o "`r(sha256)'"
_dw_sha256 using "`m'", noos nojava
assert "`r(method)'" == "mata"
assert "`r(sha256)'" == "`o'"
mata: fh = fopen(st_local("m"), "a"); fwrite(fh, "x"); fclose(fh)
_dw_sha256 using "`m'", noos nojava
assert "`r(method)'" == "none"
assert "`r(sha256)'" == ""
if `java' {
    _dw_sha256 using "`m'"
    assert "`r(method)'" == "os"
    local o "`r(sha256)'"
    _dw_sha256 using "`m'", noos
    assert "`r(method)'" == "java"
    assert "`r(sha256)'" == "`o'"
    _dw_sha256 using "`m'", noos nomata
    assert "`r(method)'" == "java"
    assert "`r(sha256)'" == "`o'"
}

* No shell: Java when Stata has it, then Mata for a small file, then
* nothing.
global DW_TEST_NOSHELL 1
_dw_sha256 using "`f'"
assert "`r(method)'" == cond(`java', "java", "mata")
assert "`r(sha256)'" == "`os_sha'"
_dw_sha256 using "`f'", nojava
assert "`r(method)'" == "mata"
assert "`r(sha256)'" == "`os_sha'"
_dw_sha256 using "`f'", nojava nomata
assert "`r(method)'" == "none"
assert "`r(sha256)'" == ""
global DW_TEST_NOSHELL ""

capture _dw_sha256 using "`root'/absent.bin"
assert _rc == 601
capture _dw_sha256 using "`root'"
assert _rc == 601

* A path that starts with Stata's "~" (PERSONAL and PLUS are written that
* way on macOS and Linux): the operating system's hasher and Java are
* given the folder it stands for. The file goes in the home folder for a
* moment and is erased before the results are judged.
local tag = substr("`root'", strlen("`d'") + 1, .)
local t "~/.`tag'.txt"
capture copy "`root'/v1.txt" "`t'"
if _rc display as text "note: the home folder cannot be written, so a path with ~ is not tested here."
else {
    capture noisily {
        _dw_sha256 using "`t'"
        local t_m "`r(method)'"
        local t_s "`r(sha256)'"
        _dw_sha256 using "`t'", noos
        local t_m2 "`r(method)'"
        local t_s2 "`r(sha256)'"
        _dw_sha256 using "`t'", noos nojava
        local t_m3 "`r(method)'"
        local t_s3 "`r(sha256)'"
    }
    local t_rc = _rc
    capture erase "`t'"
    assert `t_rc' == 0
    assert "`t_m'" == "os" & "`t_s'" == "`h1'"
    assert "`t_m2'" == cond(`java', "java", "mata") & "`t_s2'" == "`h1'"
    assert "`t_m3'" == "mata" & "`t_s3'" == "`h1'"
}

if c(os) == "Windows" {
    * cmd reads %OS% in a path as a variable, so certutil would be given
    * the file in the folder named by its value: such a path skips the
    * operating system's hasher, and the hash is that of the file named.
    local osv : environment OS
    assert "`osv'" != ""
    mkdir "`root'/%OS%"
    mkdir "`root'/`osv'"
    copy "`root'/v1.txt" "`root'/%OS%/a.txt"
    copy "`root'/v2.txt" "`root'/`osv'/a.txt"
    _dw_sha256 using "`root'/%OS%/a.txt"
    assert "`r(method)'" == cond(`java', "java", "mata")
    assert "`r(sha256)'" == "`h1'"
    _dw_sha256 using "`root'/`osv'/a.txt"
    assert "`r(method)'" == "os"
    assert "`r(sha256)'" == "`h2'"

    * A file another program holds (antivirus, a sync client): held.bin
    * for its own use, so no route can open it; locked.bin with its bytes
    * locked, so it opens and cannot be read. The hash is empty and
    * nothing is raised; once they are let go the files are hashed, and
    * locked.bin can be erased, so no route kept it open after the failed
    * read. PowerShell holds them until the flag file release.flag
    * appears (30 seconds at most).
    local k "`root'/held.bin"
    local k2 "`root'/locked.bin"
    copy "`root'/v1.txt" "`k'"
    copy "`root'/v1.txt" "`k2'"
    local w = subinstr("`root'", "/", "\", .)
    winexec powershell -NoProfile -WindowStyle Hidden -Command "\$s = [IO.File]::Open('`w'\held.bin', 'Open', 'Read', 'None'); \$r = [IO.File]::Open('`w'\locked.bin', 'Open', 'ReadWrite', 'ReadWrite'); \$r.Lock(0, \$r.Length); Set-Content -LiteralPath '`w'\held.flag' -Value 1; 1..150 | ForEach-Object { if (-not (Test-Path -LiteralPath '`w'\release.flag')) { Start-Sleep -Milliseconds 200 } }; \$s.Close(); \$r.Close(); Set-Content -LiteralPath '`w'\released.flag' -Value 1"
    local held 0
    forvalues i = 1/80 {
        capture confirm file "`root'/held.flag"
        if !_rc {
            local held 1
            continue, break
        }
        sleep 250
    }
    if !`held' display as text "note: PowerShell did not take the file within 20 seconds, so a held file is not tested here."
    else {
        capture noisily {
            _dw_sha256 using "`k'"
            local k_m "`r(method)'"
            local k_s "`r(sha256)'"
            _dw_sha256 using "`k'", noos nojava
            local k_m2 "`r(method)'"
            local k_s2 "`r(sha256)'"
            _dw_sha256 using "`k2'"
            local k_m3 "`r(method)'"
            local k_s3 "`r(sha256)'"
            _dw_sha256 using "`k2'", noos nomata
            local k_m4 "`r(method)'"
            local k_s4 "`r(sha256)'"
            _dw_sha256 using "`k2'", noos nojava
            local k_m5 "`r(method)'"
            local k_s5 "`r(sha256)'"
        }
        local k_rc = _rc
        mata: fh = fopen(st_local("root") + "/release.flag", "w"); fclose(fh)
        forvalues i = 1/80 {
            capture confirm file "`root'/released.flag"
            if !_rc continue, break
            sleep 250
        }
        assert `k_rc' == 0
        assert "`k_m'" == "none" & "`k_s'" == ""
        assert "`k_m2'" == "none" & "`k_s2'" == ""
        assert "`k_m3'" == "none" & "`k_s3'" == ""
        assert "`k_m4'" == "none" & "`k_s4'" == ""
        assert "`k_m5'" == "none" & "`k_s5'" == ""
        capture confirm file "`root'/released.flag"
        assert _rc == 0
        foreach x in k k2 {
            _dw_sha256 using "``x''"
            assert "`r(method)'" == "os"
            assert "`r(sha256)'" == "`h1'"
        }
        erase "`k2'"
    }
}

*------------------------------------------------------------------
* ENV-03. _dw_utc: the format; within 14 hours of the local clock; the cached
*    offset is read again when the hour changes; no shell, no time
*------------------------------------------------------------------
global DW_UTC_BIAS ""
global DW_UTC_HOUR ""
_dw_utc
local now "`r(now)'"
assert ustrregexm("`now'", "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\+0000$")
assert inlist("`r(method)'", "reg", "date", "powershell")
local u = clock(substr("`now'", 1, 10) + " " + substr("`now'", 12, 8), "YMDhms")
local l = clock("`c(current_date)' `c(current_time)'", "DMYhms")
assert abs(`u' - `l') <= 14 * 3600000
if c(os) == "Windows" {
    assert "`r(method)'" == "reg"
    global DW_TEST_HOUR 12                            // a daytime hour: the cache is used
    _dw_utc
    assert "`r(method)'" == "cached"
    global DW_UTC_HOUR "1 Jan 1960 00"                // as if read in another hour
    global DW_UTC_BIAS 999
    _dw_utc
    assert "`r(method)'" == "reg"
    assert "$DW_UTC_BIAS" != "999"
    assert abs(clock(substr("`r(now)'", 1, 10) + " " + substr("`r(now)'", 12, 8), "YMDhms") - `u') < 600000
    * From 23:00 to 03:59 the cache is not used: an hour can repeat when
    * the clocks go back.
    foreach h in 23 0 1 2 3 {
        global DW_TEST_HOUR `h'
        _dw_utc
        assert "`r(method)'" == "reg"
    }
    global DW_TEST_HOUR 4
    _dw_utc
    assert "`r(method)'" == "cached"
    global DW_TEST_HOUR ""
}
global DW_TEST_NOSHELL 1
global DW_UTC_BIAS ""
_dw_utc
assert "`r(now)'" == ""
assert "`r(method)'" == "none"
global DW_TEST_NOSHELL ""
* TZ set on Windows: Stata's local time follows it and the registry's bias
* does not, so the time comes from PowerShell. $DW_TEST_TZ stands in for TZ.
if c(os) == "Windows" {
    global DW_TEST_TZ "UTC"
    _dw_utc
    assert "`r(method)'" == "powershell"
    assert ustrregexm("`r(now)'", "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\+0000$")
    assert abs(clock(substr("`r(now)'", 1, 10) + " " + substr("`r(now)'", 12, 8), "YMDhms") - `u') < 600000
    global DW_TEST_TZ ""
}
* $DW_TEST_NOCLOCK: no time, even with a cached offset.
_dw_utc
global DW_TEST_NOCLOCK 1
_dw_utc
assert "`r(now)'" == ""
assert "`r(method)'" == "none"
global DW_TEST_NOCLOCK ""

*------------------------------------------------------------------
* DET-01. _dw_json: nested objects and arrays, escapes, null, absent keys;
*    invalid documents
*------------------------------------------------------------------
local j "`root'/side.json"
* Backslashes from char(92): Stata reads two in a row in a do-file as one.
local bs = char(92)
file open `fh' using "`j'", write text replace
file write `fh' `"{"format": "dw_save.provenance/1", "user": "ana", "sha256": null,"' _n
file write `fh' `"  "path": "C:`bs'`bs'data`bs'`bs'x.dta", "q": "say \"hi\"\ttab", "u": "\u00e7\u00e3o \ud83d\ude00 \/",  "n": -12.5e3,"' _n
file write `fh' `" "ok": true, "no": false, "takeover": {"user": "bo", "overrode": ["out_of_band", "concurrent"]},"' _n
file write `fh' `" "inputs": [{"path": "a.csv", "sha256": "abc"}, {"path": "b.csv"}], "empty": {}, "none": []}"' _n
file close `fh'
_dw_json using "`j'", keys(user sha256 path q u n ok no takeover.user takeover.overrode[2] inputs[2].path inputs[1].sha256 empty none absent takeover)
assert r(ok) == 1
assert "`r(top)'" == "object"
assert r(nkeys) == 16
assert "`r(t1)'" == "string" & `"`r(v1)'"' == "ana"
assert "`r(t2)'" == "null" & `"`r(v2)'"' == ""
assert `"`r(v3)'"' == "C:\data\x.dta"
assert `"`r(v4)'"' == `"say "hi""' + char(9) + "tab"
assert `"`r(v5)'"' == "ção " + uchar(128512) + " /"
assert "`r(t6)'" == "number" & "`r(v6)'" == "-12.5e3"
assert "`r(t7)'" == "true" & "`r(t8)'" == "false"
assert `"`r(v9)'"' == "bo"
assert `"`r(v10)'"' == "concurrent"
assert `"`r(v11)'"' == "b.csv"
assert `"`r(v12)'"' == "abc"
assert "`r(t13)'" == "object" & "`r(t14)'" == "array" & "`r(v14)'" == "0"
assert "`r(t15)'" == "" & "`r(v15)'" == ""
assert "`r(t16)'" == "object"
* An array's value is its number of elements.
_dw_json using "`j'", keys(inputs takeover.overrode)
assert "`r(t1)'" == "array" & "`r(v1)'" == "2" & "`r(v2)'" == "2"

foreach bad in `"{"a": 1,}"' `"{"a": 1} x"' `"{"a": 01}"' `"{"a": "x"' `"{'a': 1}"' `"{"a": tru}"' `"{"a": "\ud83d"}"' {
    file open `fh' using "`j'", write text replace
    file write `fh' `"`bad'"' _n
    file close `fh'
    _dw_json using "`j'", keys(a)
    assert r(ok) == 0
    assert "`r(top)'" == "invalid" & "`r(t1)'" == ""
}
* A byte-order mark, as Python's json.load(encoding="utf-8") rejects it.
erase "`j'"
mata: fh = fopen(st_local("j"), "w"); fwrite(fh, char((239, 187, 191)) + `"{"a": 1}"'); fclose(fh)
_dw_json using "`j'", keys(a)
assert r(ok) == 0
* A top-level array parses, but is not an object.
file open `fh' using "`j'", write text replace
file write `fh' `"[1, 2]"' _n
file close `fh'
_dw_json using "`j'", keys([2])
assert r(ok) == 1 & "`r(top)'" == "array" & "`r(v1)'" == "2"
capture _dw_json using "`root'/absent.json", keys(a)
assert _rc == 601

*------------------------------------------------------------------
* INT-01. _dw_git: branch and commit; settled, modified, untracked; not a repo
*------------------------------------------------------------------
local r "`root'/repo dir"
mkdir "`r'"
_dw_git info using "`r'/x.dta"
assert "`r(branch)'" == "" & "`r(commit)'" == ""      // not a repository
local gq `"git -C "`r'" -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false"'
_dw_shell, cmd(`gq' init -q -b main)
assert r(ok) == 1
file open `fh' using "`r'/x.dta", write text replace
file write `fh' "data" _n
file close `fh'
file open `fh' using "`r'/x.dta.provenance.json", write text replace
file write `fh' "{}" _n
file close `fh'
_dw_git settled using "`r'/x.dta", sidecar("`r'/x.dta.provenance.json")
assert r(settled) == 0                                // untracked
_dw_shell, cmd(`gq' add x.dta x.dta.provenance.json && `gq' commit -q -m one)
assert r(ok) == 1
_dw_git settled using "`r'/x.dta", sidecar("`r'/x.dta.provenance.json")
assert r(settled) == 1
_dw_git info using "`r'/x.dta"
assert "`r(branch)'" == "main"
assert ustrregexm("`r(commit)'", "^[0-9a-f]{40}$")
file open `fh' using "`r'/x.dta", write text replace
file write `fh' "changed" _n
file close `fh'
_dw_git settled using "`r'/x.dta", sidecar("`r'/x.dta.provenance.json")
assert r(settled) == 0                                // modified
global DW_TEST_NOSHELL 1
_dw_git settled using "`r'/x.dta", sidecar("`r'/x.dta.provenance.json")
assert r(settled) == 0                                // fail closed
_dw_git info using "`r'/x.dta"
assert "`r(branch)'" == "" & "`r(commit)'" == ""
global DW_TEST_NOSHELL ""

*------------------------------------------------------------------
* DET-02. _dw_iso_ms: the zone is applied; what does not parse is missing
*------------------------------------------------------------------
_dw_iso_ms "2026-12-07T10:00:00+0000"
local a = r(ms)
_dw_iso_ms "2026-12-07T11:00:00+01:00"
assert r(ms) == `a'
_dw_iso_ms "2026-12-07T10:00:00Z"
assert r(ms) == `a'
_dw_iso_ms "2026-12-07T05:30:00-0430"
assert r(ms) == `a'
foreach bad in "2026-12-07 10:00:00" "2026-13-07T10:00:00+0000" "2026-12-07T10:00:00" "" {
    _dw_iso_ms "`bad'"
    assert missing(r(ms))
}

*------------------------------------------------------------------
* The suite's folder goes, with all that is in it (about 1 MB a run, and
* a git repository, otherwise). It was made above, under a name of its own.
assert strpos("`root'", "/cso_native_") > 0
if c(os) == "Windows" {
    local w = subinstr("`root'", "/", "\", .)
    quietly _dw_shell, cmd(rmdir /s /q "`w'")
}
else quietly _dw_shell, cmd(rm -rf "`root'")
mata: st_local("left", strofreal(direxists(st_local("root"))))
if `left' display as text "note: could not remove `root'"
display as result "PASS: native helpers (_dw_shell, _dw_sha256, _dw_utc, _dw_json, _dw_git, _dw_iso_ms)."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
