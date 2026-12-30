*! test_stata_core.do -- the Stata core commands added in v0.16.0, beyond the parity cases.
*
* dw_verbosity, dw_toolkit_version, dw_root, dw_resolve_path,
* dw_is_canonical, dw_isid, dw_merge, dw_verify_z, dw_save's overwrite
* rule and text output, and dw_use's case() and text formats. The parity
* cases (conformance/cases: verbosity_options, toolkit_version_stamp,
* root_resolve_paths, canonical_paths, isid_keys, merge_cardinality,
* verify_z_mirror, save_overwrite_default, save_line_endings) pin what R
* and Python also do; this suite pins the edges. Mirror:
* r/tests/testthat/test-dw_io*.R and python/tests/test_dw_io*.py.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_stata_core.do

version 16
clear all
set more off
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"

local d = subinstr(c(tmpdir), "\", "/", .)
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_core_`stamp'"
capture mkdir "`d'"
foreach g in dw_mode dw_verbose dw_debug teamsWrkData teamsRawData dwMetaData ///
    teamsWrkDataCanonical teamsRawDataCanonical teamsFolderCanonical dwZDrive dw_z_available {
    global `g' ""
}
local win = "`c(os)'" == "Windows"

* DET-01. dw_verbosity: on and off together stop; the globals; quiet saves
capture dw_verbosity, verbose noverbose
assert _rc == 198
dw_verbosity
assert r(verbose) == 1 & r(debug) == 0 & "$dw_verbose" == "" & "$dw_debug" == ""
dw_verbosity, noverbose
assert "$dw_verbose" == "0" & r(verbose) == 0
clear
quietly set obs 1
quietly gen id = 1
_run "`d'/quiet.log" dw_save, filename(quiet) path("`d'") idvars(id) nosidecar
assert r(rc) == 0
_log_has "`d'/quiet.log" "dw_save: wrote"
assert "`r(found)'" == "0"
dw_verbosity, verbose
_run "`d'/loud.log" dw_save, filename(quiet) path("`d'") idvars(id) nosidecar overwrite
_log_has "`d'/loud.log" "dw_save: wrote"
assert "`r(found)'" == "1"

* ENV-01. dw_toolkit_version equals the .pkg's version
dw_toolkit_version
local v "`r(version)'"
local t = fileread("`repo'/stata/cso_toolkit.pkg")
assert strpos(`"`t'"', "d Version: `v'") > 0

* DET-02. dw_root: default kind wrk; an unknown kind stops
global teamsWrkData "`d'/wrk"
dw_root
assert "`r(root)'" == "`d'/wrk" & "`r(kind)'" == "wrk"
capture dw_root tmp
assert _rc == 198

* DET-03. dw_resolve_path: name() wins over path(); backslashes are kept
dw_resolve_path, name(x.csv) path(other/y.csv) sector(ed)
assert "`r(path)'" == "`d'/wrk/ed/x.csv"
dw_resolve_path, path(ed\x.csv)
assert "`r(path)'" == "`d'/wrk/ed\x.csv"
global teamsWrkData ""
capture dw_resolve_path, path(x.csv)
assert _rc == 198

* EDGE-01. dw_is_canonical: a root with a trailing slash, a relative path, case
global teamsWrkDataCanonical "`d'/can/wrk/"
dw_is_canonical "`d'/can/wrk/ed/x.csv"
assert r(canonical) == 1 & "`r(where)'" == "canonical (Teams) deposit"
dw_is_canonical "`d'/can/wrk/../wrk/x.csv"
assert r(canonical) == 1
dw_is_canonical "`d'/can/wrk/../other/x.csv"
assert r(canonical) == 0
if `win' {
    dw_is_canonical "`=upper("`d'")'/CAN/WRK/x.csv"
    assert r(canonical) == 1
}
local here = c(pwd)
quietly cd "`d'"
dw_is_canonical "can/wrk/x.csv"
assert r(canonical) == 1
quietly cd "`here'"
global teamsWrkDataCanonical ""
global dwZDrive "`d'/z"
dw_is_canonical "`d'/z/x.csv"
assert r(canonical) == 1 & "`r(where)'" == "Z: drive"
global dwZDrive ""
capture dw_is_canonical
assert _rc == 198

* DATA-01. dw_isid: one missing key passes; the order is kept; abbreviations
clear
quietly set obs 3
quietly gen key = cond(_n == 1, ., 4 - _n)
quietly gen v = _n
dw_isid key
assert v[1] == 1 & v[2] == 2 & v[3] == 3
dw_isid ke
capture dw_isid key, where("x.csv")
assert _rc == 0
quietly replace key = 1
capture dw_isid key
assert _rc == 459

* TRANS-01. dw_merge: m:m pairs every match in the left order; a CSV using; a
*    shared variable comes back as _x and _y (#614); no _merge; a type clash stops
clear
quietly set obs 3
quietly gen str1 k = cond(_n == 2, "b", "a")
quietly gen v = _n
quietly gen shared = 100
tempfile left
quietly save `left'
clear
quietly set obs 3
quietly gen str1 k = cond(_n == 3, "c", "a")
quietly gen w = _n * 10
quietly gen shared = -1
quietly save "`d'/right.dta", replace
use `left', clear
dw_merge m:m k using "`d'/right.dta"
assert _N == 5
assert v[1] == 1 & w[1] == 10 & v[2] == 1 & w[2] == 20
assert v[3] == 2 & missing(w[3])
assert v[4] == 3 & w[4] == 10 & v[5] == 3 & w[5] == 20
assert shared_x == 100
assert shared_y == cond(_n == 3, ., -1)
capture confirm variable shared
assert _rc != 0
capture confirm variable _merge
assert _rc != 0
assert "`r(warnings)'" == ""
use `left', clear
dw_merge 1:1 k using "`d'/right.dta"
assert "`r(warnings)'" == "left right"
* A name that _x cannot make: it stops, and the data stay as they were.
use `left', clear
quietly gen shared_x = 1
capture dw_merge m:m k using "`d'/right.dta"
assert _rc == 110
assert _N == 3 & shared == 100
use `left', clear
quietly rename shared a_name_of_thirty_two_characters_
quietly save "`d'/long.dta", replace
capture dw_merge m:m k using "`d'/long.dta"
assert _rc == 110
use "`d'/right.dta", clear
quietly drop shared
dw_save, filename(right.csv) path("`d'") idvars(k w) nosidecar
use `left', clear
dw_merge m:m k using "`d'/right.csv"
assert _N == 5 & w[2] == 20
use `left', clear
quietly gen kn = 1
capture dw_merge m:1 kn using "`d'/right.dta"
assert _rc == 111
clear
quietly set obs 1
quietly gen k = 1
capture dw_merge m:1 k using "`d'/right.dta"
assert _rc != 0

* EDGE-02. dw_verify_z: Z: not available, a path that is the root itself
foreach s in teams z {
    capture mkdir "`d'/`s'"
}
global teamsFolderCanonical "`d'/teams"
global dwZDrive "`d'/z"
dw_verify_z "`d'/teams/x.csv"
assert "`r(status)'" == "no_z_mirror"
global dw_z_available "TRUE"
dw_verify_z "`d'/teams"
assert "`r(status)'" == "no_z_mirror"
dw_verify_z "`d'/teams/x.csv"
assert "`r(status)'" == "z_missing" & "`r(z_path)'" == "`d'/z/x.csv"
capture dw_verify_z
assert _rc == 198
foreach g in teamsFolderCanonical dwZDrive dw_z_available {
    global `g' ""
}

* ERR-01. dw_save overwrite: both options stop; nooverwrite and the producer
*    default refuse, writing nothing; a reviewer's sandbox file is replaced
clear
quietly set obs 1
quietly gen id = 1
capture dw_save, filename(ow) path("`d'") idvars(id) overwrite nooverwrite
assert _rc == 198
dw_save, filename(ow) path("`d'") idvars(id) nosidecar
quietly replace id = 2
capture dw_save, filename(ow) path("`d'") idvars(id) nosidecar nooverwrite
assert _rc == 602
global dw_mode "producer"
global teamsWrkDataCanonical "`d'"
capture dw_save, filename(ow) path("`d'") idvars(id) nosidecar
assert _rc == 602
use "`d'/ow.dta", clear
assert id == 1
quietly replace id = 2
dw_save, filename(ow) path("`d'") idvars(id) nosidecar overwrite force
assert r(overwrite) == 1
global teamsWrkDataCanonical ""
global dw_mode "reviewer"
global teamsWrkData "`d'"
quietly replace id = 3
dw_save, filename(ow) path("`d'") idvars(id) nosidecar
use "`d'/ow.dta", clear
assert id == 3
global dw_mode ""
global teamsWrkData ""

* DET-04. dw_save text output: quoting, missing values, a date, a float, TSV
clear
quietly set obs 3
quietly gen str20 s = ""
quietly replace s = `"a,b"' in 1
quietly replace s = `"say "hi""' in 2
quietly gen id = _n
quietly gen double x = cond(_n == 3, ., 1/3)
quietly gen float f = 0.1
quietly gen dt = mdy(1, 2, 2026)
format dt %td
quietly gen double big = -0.5
dw_save, filename(t.csv) path("`d'") idvars(id) nosidecar
assert "`r(format)'" == "csv"
local t = fileread("`d'/t.csv")
local nl = char(10)
local q = char(34)
assert `"`t'"' == `"s,id,x,f,dt,big`nl'`q'a,b`q',1,0.333333333333333,0.1,02jan2026,-0.5`nl'`q'say `q'`q'hi`q'`q'`q',2,0.333333333333333,0.1,02jan2026,-0.5`nl',3,,0.1,02jan2026,-0.5`nl'"'
dw_save, filename(t.tsv) path("`d'") idvars(id) nosidecar
local t = fileread("`d'/t.tsv")
assert strpos(`"`t'"', "s" + char(9) + "id" + char(9) + "x") == 1

* DET-05. dw_save .csv.gz and .tsv.gz read back with dw_use; dw_use's case()
if c(stata_version) >= 17 {
    clear
    quietly set obs 2
    quietly gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")
    quietly gen OBS_VALUE = _n / 4
    foreach f in z.csv.gz z.tsv.gz {
        dw_save, filename(`f') path("`d'") idvars(REF_AREA) nosidecar
        dw_use, filename(`f') path("`d'")
        assert _N == 2 & REF_AREA[2] == "BBB" & OBS_VALUE[2] == 0.5
    }
}
dw_use, filename(t.csv) path("`d'")
confirm variable s id x
clear
quietly set obs 1
quietly gen str1 MixedCase = "a"
dw_save, filename(case.csv) path("`d'") idvars(MixedCase) nosidecar
dw_use, filename(case.csv) path("`d'")
confirm variable MixedCase
dw_use, filename(case.csv) path("`d'") case(lower)
confirm variable mixedcase
capture dw_use, filename(case.csv) path("`d'") case(title)
assert _rc == 198

* DATA-02. A CSV or TSV cell that is exactly NA is missing, as in R and Python
* (#410): a numeric column with an NA stays numeric; NA in a text column
* is missing; a cell that only contains NA is kept.
foreach ext in csv tsv {
    local sep = cond("`ext'" == "csv", ",", char(9))
    tempname fh
    file open `fh' using "`d'/na.`ext'", write text replace
    file write `fh' "id`sep'num`sep'txt" _n
    file write `fh' "1`sep'2.5`sep'a" _n
    file write `fh' "2`sep'NA`sep'NA" _n
    file write `fh' "3`sep'4`sep'NAN" _n
    file close `fh'
    dw_use, filename(na.`ext') path("`d'")
    confirm numeric variable num
    confirm string variable txt
    assert missing(num[2]) & num[3] == 4
    assert txt[2] == "" & txt[3] == "NAN" & txt[1] == "a"
}

* EDGE-03. A CSV cell of whitespace only is missing, quoted or not, as in R and
* Python (#320): spaces, a tab, a no-break space, an ideographic space. A
* numeric column with such a cell stays numeric; a cell with text and
* spaces is kept.
local nb = uchar(160)
local ideo = uchar(12288)
tempname fh
file open `fh' using "`d'/ws.csv", write text replace
file write `fh' "id,s,n" _n
file write `fh' "1,x,1" _n
file write `fh' "2,   ,2" _n
file write `fh' `"3,"   ",3"' _n
file write `fh' "4," _char(9) ",4" _n
file write `fh' "5,`nb',5" _n
file write `fh' "6,`ideo',6" _n
file write `fh' `"7,x,"  ""' _n
file write `fh' "8,a b,8" _n
file close `fh'
dw_use, filename(ws.csv) path("`d'")
confirm numeric variable n
confirm string variable s
forvalues i = 2/6 {
    assert s[`i'] == ""
}
assert s[1] == "x" & s[7] == "x" & s[8] == "a b"
assert n[1] == 1 & n[6] == 6 & missing(n[7]) & n[8] == 8

* EDGE-04. Is a cell None, NULL, N/A or nan text, in a CSV and in an Excel file (#605)?
tempname fh
file open `fh' using "`d'/sp.csv", write text replace
file write `fh' "id,s,n" _n "1,None,1" _n "2,N/A,NULL" _n "3,nan,3" _n "4,NA,4" _n
file close `fh'
dw_use, filename(sp.csv) path("`d'")
assert s[1] == "None" & s[2] == "N/A" & s[3] == "nan" & s[4] == ""
confirm string variable n

* EDGE-05. In an Excel file, are a blank, NA and whitespace missing, and does a
* column of numbers, of dates or of times with such a cell keep its type? A
* column with a code stored as text stays text. The sheet starts at B3.
clear
quietly set obs 4
gen id = _n
gen str6 num = cond(_n == 2, "NA", "")
gen str6 code = cond(_n == 2, "NA", "0" + string(_n))
gen str6 day = cond(_n == 3, "   ", "")
gen str6 time = cond(_n == 3, "NA", "")
gen str6 all = "NA"
export excel using "`d'/cells.xlsx", firstrow(variables) cell(B3) replace
mata:
b = xl()
b.load_book(st_local("d") + "/cells.xlsx")
b.set_mode("open")
b.put_number(4, 3, 1.123456789012345)
b.put_number(6, 3, (3 \ 4.5))
b.put_number(4, 5, (43832 \ 43833))
b.put_number(7, 5, 44259)
b.set_number_format((4, 5), 5, "m/d/yyyy")
b.set_number_format(7, 5, "m/d/yyyy")
b.put_number(4, 6, (43832.5 \ 43833))
b.put_number(7, 6, 44259.25)
b.set_number_format((4, 5), 6, "ddmmmyyyy hh:mm:ss")
b.set_number_format(7, 6, "ddmmmyyyy hh:mm:ss")
b.close_book()
end
quietly _dw_sha256 using "`d'/cells.xlsx"
local sha "`r(sha256)'"
dw_use, filename(cells.xlsx) path("`d'")
quietly _dw_sha256 using "`d'/cells.xlsx"
assert "`r(sha256)'" == "`sha'" & "`sha'" != ""    // reading leaves the file alone
confirm numeric variable num
assert reldif(num[1], 1.123456789012345) < 1e-15 & missing(num[2]) & num[3] == 3 & num[4] == 4.5
assert code[1] == "01" & code[2] == "" & code[4] == "04"
assert day[1] == td(02jan2020) & day[2] == td(03jan2020) & missing(day[3]) & day[4] == td(04mar2021)
assert time[1] == tc(02jan2020 12:00:00) & time[2] == tc(03jan2020 00:00:00) & missing(time[3]) & time[4] == tc(04mar2021 06:00:00)
confirm string variable all
assert all == ""
quietly ds
assert "`r(varlist)'" == "id num code day time all"

* EDGE-06. Does it read a workbook with macros, .xlsm (#358)?
copy "`d'/cells.xlsx" "`d'/cells.xlsm", replace
dw_use, filename(cells.xlsm) path("`d'")
assert _N == 4 & num[4] == 4.5

display as result "PASS: the Stata core (dw_verbosity ... dw_verify_z, dw_save overwrite and text output)."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
