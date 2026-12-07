*! test_native_helpers.do -- the native Stata helpers that replace Stata's Python (#334).
*
* _dw_shell runs one operating-system command line; _dw_sha256 hashes a file
* with the OS hasher (certutil, shasum, sha256sum) or, for a small file, a
* SHA-256 written in Mata; _dw_utc gives the UTC time; _dw_json reads a JSON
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
global DW_SHELL_OK ""

local d = subinstr(c(tmpdir), "\", "/", .)
if substr("`d'", -1, 1) != "/" local d "`d'/"
* A fresh folder: Stata's default seed repeats runiform() across sessions.
local root "`d'cso_native_`=string(clock(c(current_date) + " " + c(current_time), "DMYhms"), "%15.0f")'_`=floor(runiform() * 1e6)'"
mkdir "`root'"

*------------------------------------------------------------------
* 1. _dw_shell: output, the sentinel, a failing command, no shell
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
* 2. _dw_sha256: the FIPS 180-4 vectors through Mata; the OS hasher and
*    Mata agree; spaces and non-ASCII in the path; missing file, folder
*------------------------------------------------------------------
* The vectors as files, hashed in Mata (-noos-); Mata in an ado-file is
* private to it, so the tests go through the command. 56 bytes is the
* length that needs a second padding block.
local v1 "abc"
local h1 "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
local v2 "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
local h2 "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
forvalues k = 1/2 {
    mata: fh = fopen(st_local("root") + "/v`k'.txt", "w"); fwrite(fh, st_local("v`k'")); fclose(fh)
    _dw_sha256 using "`root'/v`k'.txt", noos
    assert "`r(method)'" == "mata"
    assert "`r(sha256)'" == "`h`k''"
    _dw_sha256 using "`root'/v`k'.txt"
    assert "`r(method)'" == "os"
    assert "`r(sha256)'" == "`h`k''"
}

* A ~10 KB file with every byte value, written here.
local f "`root'/bytes with space.bin"
mata: fh = fopen(st_local("f"), "w"); for (i = 1; i <= 40; i++) fwrite(fh, char((0..255))); fclose(fh)
_dw_sha256 using "`f'"
assert "`r(method)'" == "os"
local os_sha "`r(sha256)'"
assert ustrregexm("`os_sha'", "^[0-9a-f]{64}$")
_dw_sha256 using "`f'", noos
assert "`r(method)'" == "mata"
assert "`r(sha256)'" == "`os_sha'"

* Non-ASCII in the path (the console code page).
local g "`root'/ação_ü.bin"
copy "`f'" "`g'"
_dw_sha256 using "`g'"
assert "`r(method)'" == "os"
assert "`r(sha256)'" == "`os_sha'"

* An empty file.
local e "`root'/empty.csv"
tempname fh
file open `fh' using "`e'", write text replace
file close `fh'
_dw_sha256 using "`e'"
assert "`r(sha256)'" == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
_dw_sha256 using "`e'", noos
assert "`r(method)'" == "mata"
assert "`r(sha256)'" == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

* No shell: Mata for a small file, nothing for a large one.
global DW_TEST_NOSHELL 1
_dw_sha256 using "`f'"
assert "`r(method)'" == "mata"
assert "`r(sha256)'" == "`os_sha'"
_dw_sha256 using "`f'", nomata
assert "`r(method)'" == "none"
assert "`r(sha256)'" == ""
global DW_TEST_NOSHELL ""

capture _dw_sha256 using "`root'/absent.bin"
assert _rc == 601
capture _dw_sha256 using "`root'"
assert _rc != 0

*------------------------------------------------------------------
* 3. _dw_utc: the format; within 14 hours of the local clock; the cached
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
    _dw_utc
    assert "`r(method)'" == "cached"
    global DW_UTC_HOUR "1 Jan 1960 00"                // as if read in another hour
    global DW_UTC_BIAS 999
    _dw_utc
    assert "`r(method)'" == "reg"
    assert "$DW_UTC_BIAS" != "999"
    assert abs(clock(substr("`r(now)'", 1, 10) + " " + substr("`r(now)'", 12, 8), "YMDhms") - `u') < 600000
}
global DW_TEST_NOSHELL 1
global DW_UTC_BIAS ""
_dw_utc
assert "`r(now)'" == ""
assert "`r(method)'" == "none"
global DW_TEST_NOSHELL ""

*------------------------------------------------------------------
cap erase "`f'"
cap erase "`g'"
cap erase "`e'"
cap erase "`j'"
display as result "PASS: native helpers (_dw_shell, _dw_sha256, _dw_utc)."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
