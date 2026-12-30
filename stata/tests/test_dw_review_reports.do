*! test_dw_review_reports.do -- dw_profile_create, dw_profile_review, the
*! Markdown report and dw_test_scripts.
*
* The parity cases review_profile_checks, markdown_report,
* markdown_report_noise and script_rules check the verdicts, the report's
* tables and the flagged lines across languages; this suite checks the rest:
*   the generated profile runs end to end against a synthetic config; the
*   review of a multi-producer project, of an unreadable cso_project.yml, of
*   a profile without the mode block, and requirezdrive; the review leaves
*   the session's collaboration globals as they were; the auditor's block
*   comments, compound strings, prefixes, URL reads, CRLF files, several ids
*   in one cso-allow, pattern(), ignorefiles(), ignoredirs(), clear and the
*   offending files in the failure; the report's number formats, an absent
*   value column, an absent group column, a missing group key, a nested
*   output folder and the data in memory kept; an empty folder and a
*   missing one for dw_process_all_csv_files.
* No test touches the network.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_review_reports.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_verbose dw_debug dw_apis_allowed dw_collaboration_model ///
    dw_project_file dw_session_start rootFolder projectFolder {
    global `g' ""
}
global dw_verbose "0"

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_review_`stamp'"
local lf "`d'/run.log"
foreach s in repo/.git multi/.git bad/.git scripts/sub scripts/vendor/node_modules ///
    scripts/lib csv/in csv/empty {
    _dw_files mkdir "`d'/`s'"
}

mata:
void _t_put(string scalar f, string scalar text)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, text)
    fclose(fh)
}
string scalar _t_get(string scalar f)
{
    real scalar fh
    string scalar s, x
    fh = fopen(f, "r")
    s = ""
    while ((x = fread(fh, 65536)) != J(0, 0, "")) s = s + x
    fclose(fh)
    return(s)
}
end

*------------------------------------------------------------------
* DET-01. dw_profile_create: the file, its refusal, overwrite, the sentinel
*------------------------------------------------------------------
dw_profile_create certproj, outputpath("`d'/repo")
local p "`r(path)'"
confirm file "`p'"
assert substr("`p'", -19, .) == "profile_certproj.do"
_run "`lf'" dw_profile_create certproj, outputpath("`d'/repo")
assert r(rc) == 602
_log_has "`lf'" "[cso_toolkit.dw_profile_create] FILE_EXISTS: File already exists"
assert "`r(found)'" == "1"
dw_profile_create certproj, outputpath("`d'/repo") title("Cert Project") author("someone") overwrite
mata: st_local("ok", strofreal(strpos(_t_get(st_local("p")), "* Project: Cert Project") & strpos(_t_get(st_local("p")), "* Author : someone")))
assert `ok'
_run "`lf'" dw_profile_create certproj, outputpath("`d'/repo") replace
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_profile_create] ARGUMENT_RENAMED: The option replace was renamed overwrite in v0.21.0."
assert "`r(found)'" == "1"
dw_profile_create My-Sector.Proj, outputpath("`d'/new/deep") nodwmode zdrivecheck
local p2 "`r(path)'"
mata: st_local("ok", strofreal(strpos(_t_get(st_local("p2")), "global profile_My_Sector_Proj 1") > 0))
assert `ok'

*------------------------------------------------------------------
* DET-02. The generated profile runs, against a synthetic config
*------------------------------------------------------------------
mata: _t_put(st_local("d") + "/user_config.yml", "tester:" + char(10) + "  dw_mode: " + char(34) + "producer" + char(34) + char(10))
mata: _t_put(st_local("d") + "/repo/run_profile.do", subinstr(_t_get(st_local("p")), "dw_load_config, project(", "dw_load_config, filepath(" + char(34) + st_local("d") + "/user_config.yml" + char(34) + ") user(tester) project("))
global rootFolder "`d'/repo"
run "`d'/repo/run_profile.do"
assert "$profile_certproj" == "1"
assert "$dw_mode" == "producer"
assert "$dw_apis_allowed" == "true"
assert "$repo_name" == "certproj"
assert "$projectFolder" == "`d'/repo"
assert "$dw_collaboration_model" == "single-producer"
foreach g in profile_certproj dw_mode dw_apis_allowed repo_name rootFolder projectFolder ///
    USERNAME dw_collaboration_model dw_project_file dw_session_start {
    global `g' ""
}

*------------------------------------------------------------------
* DET-03. dw_profile_review: the generated profile, the variants, the globals
*------------------------------------------------------------------
dw_profile_review "`p'"
assert r(n) == 10 & r(nfail) == 0 & r(nwarn) == 1
assert "`r(check10)'" == "Packages block" & "`r(status8)'" == "warn"
dw_profile_review "`p'", requirezdrive
assert "`r(status8)'" == "fail"
* The Z: advisory passes; without the mode block the guard is missing.
dw_profile_review "`p2'"
assert "`r(status8)'" == "pass" & "`r(status7)'" == "fail"
dw_profile_review "`p2'", norequiredwmode
assert "`r(status7)'" == "warn"
* A multi-producer project whose profile never calls dw_collaboration.
mata: _t_put(st_local("d") + "/multi/cso_project.yml", "schema: cso_project/1" + char(10) + "collaboration: multi-producer" + char(10))
mata: _t_put(st_local("d") + "/multi/profile_multi.do", ustrregexra(_t_get(st_local("p")), "(?m)^dw_collaboration.*$", ""))
global dw_collaboration_model "kept"
global dw_project_file "kept-file"
global dw_session_start "kept-start"
dw_profile_review "`d'/multi/profile_multi.do"
assert "`r(status9)'" == "warn"
assert strpos("`r(detail9)'", "sets multi-producer") > 0
* The review leaves the session's collaboration state alone.
assert "$dw_collaboration_model" == "kept" & "$dw_project_file" == "kept-file" & "$dw_session_start" == "kept-start"
* An unreadable cso_project.yml.
mata: _t_put(st_local("d") + "/bad/cso_project.yml", "collaboration: many" + char(10))
mata: _t_put(st_local("d") + "/bad/profile_bad.do", ustrregexra(_t_get(st_local("p")), "(?m)^dw_collaboration.*$", ""))
dw_profile_review "`d'/bad/profile_bad.do"
assert "`r(status9)'" == "warn" & strpos("`r(detail9)'", "cannot be read") > 0
foreach g in dw_collaboration_model dw_project_file dw_session_start {
    global `g' ""
}
* ERR-01. dw_profile_review: a file that is not UTF-8 stops with 610
* A file that is not UTF-8.
mata: _t_put(st_local("d") + "/latin1.do", "* caf" + char(233) + char(10))
_run "`lf'" dw_profile_review "`d'/latin1.do"
assert r(rc) == 610
_log_has "`lf'" "is not UTF-8"
assert "`r(found)'" == "1"

*------------------------------------------------------------------
* DET-04. dw_test_scripts: comments, strings, prefixes, URLs, options
*------------------------------------------------------------------
local s "`d'/scripts"
mata: _t_put(st_local("s") + "/a.do", ///
    char(47) + char(42) + " a block comment" + char(10) + ///
    "use " + char(34) + "x.dta" + char(34) + ", clear" + char(10) + ///
    char(42) + char(47) + " save " + char(34) + "y.dta" + char(34) + char(10) + ///
    "local m " + char(96) + char(34) + "use " + char(34) + "a" + char(34) + char(34) + "'" + char(10) + ///
    "quietly use " + char(34) + "x.dta" + char(34) + ", clear" + char(10) + ///
    "capture noisily save " + char(34) + "y.dta" + char(34) + ", replace" + char(10) + ///
    "use " + char(34) + "https://example.org/x.dta" + char(34) + ", clear" + char(10) + ///
    "import excel using " + char(34) + "b.xlsx" + char(34) + ", firstrow" + char(10) + ///
    "shell curl -o x.csv https://example.org/x.csv" + char(10) + ///
    "wbopendata, indicator(SP.POP.TOTL) clear" + char(10) + ///
    "use " + char(34) + "x.dta" + char(34) + " // cso-allow: io-use, api-url-read" + char(10) + ///
    "save " + char(34) + "{x}.dta" + char(34) + " " + char(47) + char(42) + " note " + char(42) + char(47) + char(10))
mata: _t_put(st_local("s") + "/sub/crlf.do", "save " + char(34) + "z.dta" + char(34) + char(13) + char(10) + "export delimited using " + char(34) + "z.csv" + char(34) + char(13) + char(10))
mata: _t_put(st_local("s") + "/vendor/node_modules/n.do", "save " + char(34) + "n.dta" + char(34) + char(10))
mata: _t_put(st_local("s") + "/lib/helper.ado", "save " + char(34) + "h.dta" + char(34) + char(10))
global dw_verbose ""
_run "`lf'" dw_test_scripts "`s'/a.do"
global dw_verbose "0"
assert r(rc) == 0
dw_test_scripts "`s'/a.do"
local got ""
forvalues i = 1/`r(N)' {
    local got "`got' `r(line`i')':`r(rule`i')'"
}
assert "`got'" == " 3:io-save 5:io-use 6:io-save 7:io-use 7:api-url-read 8:io-xlsx 9:api-download 10:api-wbopendata 12:io-save"
* The braces of a snippet print as they are (verbose).
_log_has "`lf'" "Violations : 9"
assert "`r(found)'" == "1"
* CRLF lines; a folder named node_modules below the path is skipped; .ado files count.
dw_test_scripts "`s'"
assert r(N) == 12 & r(nfiles) == 3
dw_test_scripts "`s'", pattern("\.ado$")
assert r(N) == 1 & "`r(rule1)'" == "io-save"
dw_test_scripts "`s'", ignorefiles(a.do) ignoredirs(lib)
assert r(N) == 3
dw_test_scripts "`s'/vendor/node_modules"
assert r(N) == 1
dw_test_scripts "`s'/sub", clear
assert _N == 2 & line[1] == 1 & rule[2] == "io-export-delimited"
confirm string variable file rule family message suggest snippet
confirm numeric variable line
* The commands of #570, one line each; then what is not flagged (~ is written for a double quote).
local t "`d'/more"
_dw_files mkdir "`t'/.h"
mata: _t_put(st_local("t") + "/bad.do", subinstr("merge 1:1 id using ~x~" + char(10) + "qui mer m:1 id using ~x~" + char(10) + ///
    "joinby id using ~x~" + char(10) + "append using ~x~" + char(10) + "import spss using ~x.sav~" + char(10) + ///
    "infile a b using ~x.raw~" + char(10) + "infix a 1-2 using ~x.raw~" + char(10) + "file open fh using ~x~, write" + char(10) + ///
    "global dw_mode producer" + char(10) + "glo dw_mode = ~producer~" + char(10) + "global dw_apis_allowed ~true~" + char(10) + ///
    "use ~// cso-allow: io-use~, clear" + char(10) + "use ~x~ * cso-allow: io-use" + char(10), "~", char(34)))
dw_test_scripts "`t'"
local got ""
forvalues i = 1/`r(N)' {
    local got "`got' `r(line`i')':`r(rule`i')'"
}
assert "`got'" == " 1:io-merge 2:io-merge 3:io-merge 4:io-append 5:io-import-other 6:io-import-other 7:io-import-other 8:io-file-open 9:api-mode 10:api-mode 11:api-mode 12:io-use 13:io-use"
mata: _t_put(st_local("t") + "/bad.do", subinstr("file close fh" + char(10) + "global dw_mode reviewer" + char(10) + "global dw_mode ~reviewer~" + char(10) + ///
    "global dw_apis_allowed ~false~" + char(10) + "global dw_apis_allowed" + char(10) + "display ~global dw_mode producer~" + char(10) + ///
    "local m merge" + char(10) + "mergeall x" + char(10) + "appendix" + char(10) + ///
    "use ~x~ /" + "* cso-allow: io-use *" + "/" + char(10) + "global dw_mode producer // cso-allow: api-mode" + char(10), "~", char(34)))
mata: _t_put(st_local("t") + "/profile_repo.do", "global dw_mode producer" + char(10))
mata: _t_put(st_local("t") + "/.hidden.do", "use x" + char(10))
mata: _t_put(st_local("t") + "/.h/a.do", "use x" + char(10))
dw_test_scripts "`t'"
assert r(N) == 0 & r(nfiles) == 2
* ERR-02. dw_test_scripts: erroronviolation stops with 459 and names the files; a malformed custom rule stops with 198
_run "`lf'" dw_test_scripts "`s'", erroronviolation
assert r(rc) == 459
_log_has "`lf'" "Contract audit failed: 12 io/api violation(s) across 3 file(s)."
assert "`r(found)'" == "1"
_log_has "`lf'" "sub/crlf.do"
assert "`r(found)'" == "1"
_run "`lf'" dw_test_scripts "`s'", customrules(("only-four" "style" "x" "y"))
assert r(rc) == 198
_log_has "`lf'" "A custom rule has 4 word(s)"
assert "`r(found)'" == "1"
_run "`lf'" dw_test_scripts "`s'", customrules(("id" "style" "x" "y" "z" "notraw"))
assert r(rc) == 198

*------------------------------------------------------------------
* META-01. The report: formats, absent columns, a missing key, the data kept
*------------------------------------------------------------------
local c "`d'/csv"
mata: _t_put(st_local("c") + "/in/fmt.csv", "REF_AREA,TIME_PERIOD,OBS_VALUE" + char(10) + ///
    "AAA,2020,0.9996" + char(10) + "AAA,2021,0.00001234" + char(10) + "BBB,2020,1234567.891" + char(10) + ///
    ",2020,-0.004" + char(10))
mata: _t_put(st_local("c") + "/in/notes.txt", "not a csv" + char(10))
sysuse auto, clear
dw_generate_markdown_report "`c'/in/fmt.csv", country(REF_AREA) year(TIME_PERIOD) indicator(INDICATOR) ///
    value(OBS_VALUE) outputpath("`c'/out/a/b")
assert _N == 74
assert r(N) == 4 & r(k) == 3
mata: st_local("md", _t_get(st_local("c") + "/out/a/b/fmt.md"))
foreach t in "| AAA | 2 | 0.5 | 0.707 | 1.23e-05 | 1 |" "| BBB | 1 | 1,234,567.89 |  | 1,234,567.89 | 1,234,567.89 |" ///
    "|  | 1 | -0.004 |  | -0.004 | -0.004 |" "- **Number of Unique Country Names**: 2" ///
    "- **Number of Unique Indicators**: N/A" {
    assert strpos(`"`md'"', `"`t'"') > 0
}
assert strpos(`"`md'"', "## Summary by Indicator") == 0
* An absent value column: a warning, the preamble and the variable table only.
_run "`lf'" dw_generate_markdown_report "`c'/in/fmt.csv", country(REF_AREA) year(TIME_PERIOD) ///
    indicator(INDICATOR) value(NOPE) outputpath("`c'/nv")
assert r(rc) == 0
_log_has "`lf'" "Column 'NOPE' not found in data. Skipping summary statistics for 'REF_AREA'."
assert "`r(found)'" == "1"
mata: st_local("md", _t_get(st_local("c") + "/nv/fmt.md"))
assert strpos(`"`md'"', "## Variable Details Preamble") > 0 & strpos(`"`md'"', "## Summary by") == 0
* No outputpath: the working directory.
local here = c(pwd)
quietly cd "`c'"
dw_generate_markdown_report "in/fmt.csv", country(REF_AREA) year(TIME_PERIOD) indicator(INDICATOR) value(OBS_VALUE)
confirm file "`c'/fmt.md"
quietly cd "`here'"
* META-02. dw_process_all_csv_files: one report per CSV, none for an empty folder, 601 for a missing folder
* dw_process_all_csv_files: the CSVs only; an empty folder; a missing one.
dw_process_all_csv_files "`c'/in", country(REF_AREA) year(TIME_PERIOD) indicator(INDICATOR) ///
    value(OBS_VALUE) outputpath("`c'/all")
assert r(n) == 1
mata: st_local("ok", strofreal(rows(dir(st_local("c") + "/all", "files", "*")) == 1))
assert `ok'
dw_process_all_csv_files "`c'/empty", country(REF_AREA) year(TIME_PERIOD) indicator(INDICATOR) value(OBS_VALUE)
assert r(n) == 0
_run "`lf'" dw_process_all_csv_files "`c'/absent", country(REF_AREA) year(TIME_PERIOD) indicator(INDICATOR) value(OBS_VALUE)
assert r(rc) == 601
_log_has "`lf'" "[cso_toolkit.dw_process_all_csv_files] Folder not found"
assert "`r(found)'" == "1"
assert _N == 74

foreach g in dw_mode dw_verbose dw_apis_allowed {
    global `g' ""
}
display as result "PASS: dw_profile_create, dw_profile_review, the Markdown report and dw_test_scripts."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
