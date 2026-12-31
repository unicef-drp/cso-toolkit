*! test_dw_api_fetch_publish.do -- dw_api_fetch, dw_publish, the URL freeze.
*
* The parity cases publish_dry_run and unicef_allowlist check the payload,
* the refusals and the allowlist across languages; this suite checks the
* rest:
*   dw_api_fetch: the sandbox cache before the canonical one, the reviewer
*     refusal (a miss, and a refresh over a cache), a fetch of a CSV given
*     as a local path (the network path is the same copy), its sidecar
*     metadata, overwrite replacing the cache, and the apis Stata leaves to R
*     and Python;
*   dw_publish: r() and the payload's JSON;
*   the URL freeze in dw_use: a frozen copy read in either mode, the frozen
*     root from $githubFolder, a reviewer's missing copy, a URL outside
*     the allowlist, and the region release file, refused in every form
*     (#552).
* No test touches the network.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_api_fetch_publish.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_verbose dw_debug dw_apis_allowed teamsRawData teamsRawDataCanonical dw_url_allowlist dw_frozen_root githubFolder {
    global `g' ""
}
global dw_verbose "0"

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_fetchpub_`stamp'"
local lf "`d'/run.log"
foreach s in sandbox/_apis/wb canon/_apis/wb src gh/_frozen {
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
end

local nl = char(10)
global teamsRawData "`d'/sandbox"
global teamsRawDataCanonical "`d'/canon"

*------------------------------------------------------------------
* DET-01. dw_api_fetch: the cache tiers and the reviewer refusal
*------------------------------------------------------------------
mata: _t_put("`d'/canon/_apis/wb/pop.csv", "REF_AREA,value`nl'AAA,1`nl'BBB,2`nl'")
global dw_mode "reviewer"
dw_api_fetch wb, fetchkey(pop)
assert "`r(status)'" == "cache" & r(N) == 2 & `"`r(path)'"' == "`d'/canon/_apis/wb/pop.csv"
* A sandbox cache: a producer reads it first; a reviewer's dw_use reads
* the canonical copy first, as in R and Python.
mata: _t_put("`d'/sandbox/_apis/wb/pop.csv", "REF_AREA,value`nl'AAA,9`nl'")
dw_api_fetch wb, fetchkey(pop)
assert r(N) == 2 & `"`r(path)'"' == "`d'/canon/_apis/wb/pop.csv"
global dw_mode "producer"
dw_api_fetch wb, fetchkey(pop)
assert r(N) == 1 & value[1] == 9 & `"`r(path)'"' == "`d'/sandbox/_apis/wb/pop.csv"
* ERR-01. dw_api_fetch: a reviewer's cache miss or overwrite, dw_apis_allowed FALSE, no api and no teamsRawData stop
global dw_mode "reviewer"
_run "`lf'" dw_api_fetch wb, fetchkey(absent)
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_api] NETWORK_NOT_ALLOWED: Reviewer mode forbids live API calls."
assert r(found) == "1"
_log_has "`lf'" "Why: no frozen copy at"
assert r(found) == "1"
_run "`lf'" dw_api_fetch wb, fetchkey(pop) overwrite
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_api_fetch] WRITE_NOT_ALLOWED: A reviewer session does not replace a frozen fetch."
assert r(found) == "1"
* No mode and no dw_apis_allowed: the cache is there, and overwrite would need a producer.
global dw_mode ""
_run "`lf'" dw_api_fetch wb, fetchkey(pop) overwrite
assert r(rc) == 459
_log_has "`lf'" "Why: overwrite requested; the frozen copy at"
assert r(found) == "1"
* ERR-01b. dw_api_fetch: cachekey() and refresh stop with 198 and give the new name
_run "`lf'" dw_api_fetch wb, cachekey(pop)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_api_fetch] ARGUMENT_RENAMED: The option cachekey() was renamed fetchkey() in v0.21.0."
assert r(found) == "1"
_run "`lf'" dw_api_fetch wb, fetchkey(pop) refresh
assert r(rc) == 198
_log_has "`lf'" "Fix: write overwrite in place of refresh."
assert r(found) == "1"
* dw_apis_allowed FALSE, or not set, refuses even a producer.
global dw_mode "producer"
foreach v in "FALSE" "" {
    global dw_apis_allowed "`v'"
    _run "`lf'" dw_api_fetch wb, fetchkey(absent)
    assert r(rc) == 459
    _log_has "`lf'" "A session where dw_apis_allowed is not true forbids live API calls."
    assert r(found) == "1"
}
* An unknown mode is not taken for a producer's.
global dw_mode "producr"
global dw_apis_allowed "true"
_run "`lf'" dw_api_fetch wb, fetchkey(absent)
assert r(rc) == 198
_log_has "`lf'" "Unknown dw_mode"
assert r(found) == "1"
global dw_mode "producer"
* No api: Stata's own "api required" (100).
_run "`lf'" dw_api_fetch, fetchkey(pop)
assert r(rc) == 100
global teamsRawData ""
_run "`lf'" dw_api_fetch wb, fetchkey(pop)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_api] teamsRawData global is not set."
assert r(found) == "1"
global teamsRawData "`d'/sandbox"

*------------------------------------------------------------------
* DET-02. dw_api_fetch: a producer fetch, its sidecar, overwrite
*------------------------------------------------------------------
mata: _t_put("`d'/src/rates.csv", "REF_AREA,rate`nl'AAA,0.5`nl'BBB,0.25`nl'")
dw_api_fetch csv, fetchkey(rates) url("`d'/src/rates.csv")
assert "`r(warning_codes)'" == "" & "`r(note_codes)'" == "FETCH_NEW" & "`r(note1_level)'" == "note" & "`r(note1_fetched_with)'" == "Stata"
assert "`r(status)'" == "fetched" & r(N) == 2 & `"`r(path)'"' == "`d'/sandbox/_apis/csv/rates.csv"
* The file and its record are in the deposit too.
foreach s in sandbox canon {
    confirm file "`d'/`s'/_apis/csv/rates.csv"
    confirm file "`d'/`s'/_apis/csv/rates.csv.provenance.json"
}
quietly _dw_json using "`d'/sandbox/_apis/csv/rates.csv.provenance.json", keys(metadata.api metadata.fetch_key metadata.fetched_at metadata.refresh_flag metadata.fetch_args.url metadata.request.url metadata.request_sha256 metadata.elapsed_secs)
assert "`r(v1)'" == "csv" & "`r(v2)'" == "rates" & "`r(v4)'" == "false"
assert ustrregexm("`r(v3)'", "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")
assert "`r(t4)'" == "false" & "`r(t8)'" == "number"
assert `"`r(v5)'"' == "`d'/src/rates.csv" & `"`r(v6)'"' == "`d'/src/rates.csv"
* The hash of the request: one line, name, tab, value.
local got "`r(v7)'"
mata: _t_put("`d'/request.txt", "url" + char(9) + "`d'/src/rates.csv" + char(10))
_dw_sha256 using "`d'/request.txt"
assert "`r(sha256)'" == "`got'"
* A second call is a cache hit; overwrite fetches again and replaces it.
dw_api_fetch csv, fetchkey(rates) url("`d'/src/rates.csv")
assert "`r(status)'" == "cache"
mata: _t_put("`d'/src/rates.csv", "REF_AREA,rate`nl'AAA,0.75`nl'")
dw_api_fetch csv, fetchkey(rates) url("`d'/src/rates.csv") overwrite
assert "`r(status)'" == "fetched" & r(N) == 1 & "`r(note_codes)'" == "FETCH_REPLACED"
quietly _dw_json using "`d'/sandbox/_apis/csv/rates.csv.provenance.json", keys(metadata.refresh_flag)
assert "`r(v1)'" == "true"
* The replaced cache is in the sandbox.
clear
dw_use, filename(rates.csv) path("`d'/sandbox/_apis/csv")
assert _N == 1 & rate[1] == 0.75
* ERR-02. dw_api_fetch: an api left to R and Python, an unknown api and missing arguments stop with 198
* The apis Stata leaves to R and Python; an unknown api; missing arguments;
* a format only one language reads; the source removed in v0.21.0; an option
* of another source.
_run "`lf'" dw_api_fetch sdmx, fetchkey(flow1)
assert r(rc) == 198
_log_has "`lf'" "Stata fetches from csv and github_raw only; api sdmx is fetched with R or Python."
assert r(found) == "1"
_run "`lf'" dw_api_fetch nosuch, fetchkey(x)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_api_fetch] Unsupported api 'nosuch'."
assert r(found) == "1"
_run "`lf'" dw_api_fetch csv, fetchkey(x)
assert r(rc) == 198
_run "`lf'" dw_api_fetch github_raw, fetchkey(x) ownerrepo(unicef-drp/x)
assert r(rc) == 198
_run "`lf'" dw_api_fetch csv, fetchkey(x) url("`d'/src/rates.csv") ext(pkl)
assert r(rc) == 198
_log_has "`lf'" "only one language can read it"
assert r(found) == "1"
_run "`lf'" dw_api_fetch wb_indicators, fetchkey(x)
assert r(rc) == 198
_log_has "`lf'" "was removed in v0.21.0"
assert r(found) == "1"
_run "`lf'" dw_api_fetch csv, fetchkey(rates) url("`d'/src/rates.csv") ref(main)
assert r(rc) == 198
_log_has "`lf'" "ref() is not an argument of csv."
assert r(found) == "1"
global dw_apis_allowed ""
global dw_mode ""

*------------------------------------------------------------------
* DET-03. dw_publish: r() and the payload's JSON
*------------------------------------------------------------------
mata: _t_put("`d'/src/out.csv", "a,b`nl'1,2`nl'")
dw_publish "`d'/src/out.csv", indicator(U5MR) vintage(2025) sector(hva)
assert "`r(status)'" == "dry_run" & missing(r(submission_id)) & missing(r(idempotent))
assert "`r(sha256)'" == "492d5ea496056f1a6a6592241032fab764c321596317930b4fa0e1e8bc3b7470" & r(bytes) == 8
assert "`r(indicator)'" == "U5MR" & "`r(vintage)'" == "2025" & "`r(sector)'" == "hva" & "`r(endpoint)'" == "helix"
mata: _t_put("`d'/body.json", st_global("r(response_body)"))
quietly _dw_json using "`d'/body.json", keys(path bytes toolkit)
assert `"`r(v1)'"' == "`d'/src/out.csv" & "`r(v2)'" == "8"
local tk "`r(v3)'"
dw_toolkit_version
assert "`tk'" == "`r(version)'"
* ERR-03. dw_publish: live stops outside publisher mode (459). In a publisher's
* session it stops with 498, not yet implemented: test_dw_publish_check.do.
_run "`lf'" dw_publish "`d'/src/out.csv", indicator(U5MR) vintage(2025) sector(hva) live
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_publish] NETWORK_NOT_ALLOWED: Only a publisher session"
assert r(found) == "1"

*------------------------------------------------------------------
* ERR-04. The URL freeze in dw_use
*------------------------------------------------------------------
local u "https://raw.githubusercontent.com/unicef-drp/repo/main/t.csv"
* An empty allowlist reads no URL.
_run "`lf'" dw_use, filename("`u'")
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_use] NETWORK_NOT_ALLOWED: URL not in the dw_url_allowlist global"
assert r(found) == "1"
* DET-04. the default allowlist is set, and a frozen copy of an allowed URL is read in either mode
dw_default_unicef_allowlist, set
assert r(n) == 2 & `"$dw_url_allowlist"' == `"`r(patterns)'"'
* A frozen copy under $githubFolder/_frozen, read in either mode.
global githubFolder "`d'/gh"
_dw_files mkdir "`d'/gh/_frozen/raw.githubusercontent.com/unicef-drp/repo/main"
mata: _t_put("`d'/gh/_frozen/raw.githubusercontent.com/unicef-drp/repo/main/t.csv", "id,v`nl'x,1`nl'y,2`nl'")
dw_use, filename("`u'")
assert _N == 2 & "`r(resolution)'" == "frozen_url"
global dw_mode "reviewer"
clear
dw_use, filename("`u'")
assert _N == 2
* ERR-05. a reviewer's missing frozen copy and a URL outside the allowlist stop with 459
* $dw_frozen_root wins over $githubFolder: no copy there, and a reviewer
* never fetches.
global dw_frozen_root "`d'/elsewhere"
_run "`lf'" dw_use, filename("`u'")
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_use:remote] NETWORK_NOT_ALLOWED: Reviewer mode forbids fetching from the network."
assert r(found) == "1"
_log_has "`lf'" "Missing frozen copy:"
assert r(found) == "1"
* Outside the allowlist: another org, http, a look-alike host.
foreach bad in "https://github.com/other-org/repo/raw/main/t.csv" "http://github.com/unicef-drp/repo/raw/main/t.csv" "https://raw.githubusercontent.com.evil.example/unicef-drp/t.csv" {
    _run "`lf'" dw_use, filename("`bad'")
    assert r(rc) == 459
}
_dw_url_allowed "https://github.com/unicef-drp/repo"
assert r(allowed) == 1 & `"`r(pattern)'"' == "^https://github\.com/unicef-drp/"

* ERR-06. the region release file is refused by dw_use in every form and in either mode (#552)
* The region release file is read with dw_groupings, not dw_use (#552):
* refused in either mode, even with a frozen copy at the path dw_groupings
* reads, and the fix names the commit.
local sha "bcb388cbb101b21ae555e6a2222f6b1fefae6564"
local rr "raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB"
global dw_frozen_root "`d'/rr"
_dw_files mkdir "`d'/rr/`rr'/`sha'"
mata: _t_put("`d'/rr/`rr'/`sha'/country_region.csv", "a,b`nl'1,x`nl'")
foreach m in reviewer producer {
    global dw_mode "`m'"
    _run "`lf'" dw_use, filename("https://`rr'/`sha'/country_region.csv")
    assert r(rc) == 459
    _log_has "`lf'" "[cso_toolkit.dw_use] The region release file is read with dw_groupings, not dw_use"
    assert r(found) == "1"
    _log_has "`lf'" "Fix: dw_groupings, ref(`sha')"
    assert r(found) == "1"
}
* Every GitHub form, before the allowlist (empty here, so a missed form
* stops at the allowlist without a fetch); a ref that is not a hash shows a
* placeholder, and a hash in upper case is shown in lower case.
global dw_url_allowlist ""
local up = upper("`sha'")
foreach u in "https://`rr'/main/country_region.csv" "https://raw.githubusercontent.com/unicef-drp/country-and-region-metadata-api-db/main/country_region.csv" "https://RAW.GITHUBUSERCONTENT.COM/UNICEF-DRP/Country-and-Region-Metadata-API-DB/main/COUNTRY_REGION.CSV" "https://github.com/unicef-drp/Country-and-Region-Metadata-API-DB/raw/main/country_region.csv" "https://github.com/unicef-drp/Country-and-Region-Metadata-API-DB/blob/main/country_region.csv?raw=true" "http://`rr'/refs/heads/staging/country_region.csv#top" "https://`rr'/`up'/country_region.csv" {
    _run "`lf'" dw_use, filename("`u'")
    assert r(rc) == 459
    _log_has "`lf'" "The region release file is read with dw_groupings"
    assert r(found) == "1"
}
_log_has "`lf'" "Fix: dw_groupings, ref(`sha')"
assert r(found) == "1"
_run "`lf'" dw_use, filename("https://`rr'/main/country_region.csv")
_log_has "`lf'" "Fix: dw_groupings, ref(<full commit hash>)"
assert r(found) == "1"
* Other files and other repositories are left to the allowlist.
foreach u in "https://`rr'/main/README.md" "https://`rr'/main/country_region.csv.bak" "https://raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB-fork/main/country_region.csv" "https://raw.githubusercontent.com/other-org/Country-and-Region-Metadata-API-DB/main/country_region.csv" {
    _run "`lf'" dw_use, filename("`u'")
    assert r(rc) == 459
    _log_has "`lf'" "[cso_toolkit.dw_use] NETWORK_NOT_ALLOWED: URL not in the dw_url_allowlist global"
    assert r(found) == "1"
    _log_has "`lf'" "read with dw_groupings"
    assert r(found) == "0"
}

foreach g in dw_mode dw_verbose dw_apis_allowed teamsRawData teamsRawDataCanonical dw_url_allowlist dw_frozen_root githubFolder {
    global `g' ""
}
display as result "PASS: dw_api_fetch, dw_publish, the URL freeze."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
