*! test_places_setting.do -- the block places of cso_project.yml: where each folder's original is kept.
*
* The parity case places_setting compares the three languages on 27 settings;
* here is what the message says, Windows line endings, and a project without
* the block. Mirrors: r/tests/testthat/test-places_setting.R,
* python/tests/test_places_setting.py.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_places_setting.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"

mata:
/* A project file of these lines (separated by |) with this line ending. */
void _t_project(string scalar f, string scalar lines, string scalar eol)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, subinstr("schema: cso_project/1|collaboration: single-producer|" + lines, "|", eol))
    fclose(fh)
}
real scalar _t_has(string scalar f, string scalar what) return(strpos(stritrim(subinstr(invtokens(cat(f)'), "> ", "")), what) > 0)
end
tempfile f log
global GOOD "places:|  default: repo|  repo_raw: 01/raw|  repo_wrk: 01/wrk|  raw/big: teams|"

* DET-01. Windows line endings read the same
foreach eol in "char(10)" "char(13) + char(10)" {
    mata: _t_project(st_local("f"), st_global("GOOD"), `eol')
    _dw_homes using "`f'", name(raw/big/a.csv)
    assert r(set) == 1 & "`r(home)'" == "teams" & "`r(repo_raw)'" == "01/raw" & "`r(repo_wrk)'" == "01/wrk"
    _dw_homes using "`f'", name(raw/bigger/a.csv)
    assert "`r(home)'" == "repo"
}

* ERR-01. a mistake stops, and names the mistake and the fix
mata: _t_project(st_local("f"), st_global("GOOD") + "  wrk/ed: sharepoint|", char(10))
local old = c(linesize)
set linesize 255
quietly log using "`log'", text replace name(t)
capture noisily _dw_homes using "`f'"
local rc = _rc
quietly log close t
set linesize `old'
assert `rc' == 459
foreach part in "[cso_toolkit.places]" "wrk/ed: sharepoint" "is not a home" "Fix: use repo, teams or z." {
    mata: st_local("ok", strofreal(_t_has(st_local("log"), st_local("part"))))
    if !`ok' {
        type "`log'"
        di as error `"not in the message: `part'"'
        exit 9
    }
}

* EDGE-01. a project without the block has no places
mata: _t_project(st_local("f"), "", char(10))
_dw_homes using "`f'", name(raw/big/a.csv)
assert r(set) == 0 & "`r(home)'" == ""

global GOOD ""
display as result "PASS: the places setting."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
