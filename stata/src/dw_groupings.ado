*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_groupings -- the map of groups and member countries every sector uses.
*
*   dw_groupings [, groupings(<codes>) ref(<commit>) noderive]
*
* Stata's dw_groupings() (r/R/dw_groupings.R, python/src/dw_groupings.py).
* It replaces the data in memory with one row per grouping, group and
* member country of the Country and Region Metadata release file
* (country_region.csv) at a pinned commit:
*
*     GROUPING  GROUP  GROUP_NAME  REF_AREA  REF_AREA_NAME  derived
*
* sorted by GROUPING, GROUP and REF_AREA, byte by byte. A group is a region
* or a thematic set of countries; a grouping is one family of groups.
*
* The file is read from the frozen-file store, in the layout of a remote
* file frozen by dw_use (which refuses this file's URL, #552):
*
*   <frozen root>/raw.githubusercontent.com/<repository>/<commit>/country_region.csv
*
* with the frozen root $dw_frozen_root, else $githubFolder/_frozen, else
* _frozen in the working folder (a note says which). Stata does not fetch
* the file: a producer fetches it once with R's or Python's dw_groupings()
* and deposits it with its .provenance.json. The default commit's file must
* have the SHA-256 recorded below; a file of another commit must match the
* sha256 of its .provenance.json, which it must have.
*
* ref() is the full commit hash (40 hexadecimal characters); the default is
* $dw_grouping_ref, else the toolkit's release of 22 December 2026.
* groupings() keeps the groupings named; an unknown one stops. Only the
* rows marked is_latest = True are read. REF_AREA_NAME is the file's
* unicef_country_name, one per country over the whole file (the first in
* byte order, with a warning, when the file gives several).
*
* Unless noderive, three gaps of the release are filled by rule while the
* release leaves them (derived = 1 marks the rows):
*   - ESH joins AU_NORTHERN_AFRICA (the release lists the Sahrawi Republic
*     without an ISO3 code);
*   - AU_AFRICA is the union of the African Union regions;
*   - UNSDG_OCEANIAexAUSNZL is UNSDG_OCEANIA without the members of
*     UNSDG_AUSTRALIANEWZEALAND.
* On error the data are left as they were.
*
* Returns r(N) (memberships), r(n_groups), r(n_groupings), r(n_derived),
* r(path) (the file read) and r(ref).

cap program drop dw_groupings
program define   dw_groupings, rclass
    local n_before = 0$DW_WARN_N
    syntax [, groupings(string asis) ref(string) noderive]
    local fn "dw_groupings"
    local repo "unicef-drp/Country-and-Region-Metadata-API-DB"
    local file "country_region.csv"
    local known_ref "bcb388cbb101b21ae555e6a2222f6b1fefae6564"
    local known_sha "d9934a4bfab107da38fc834dded06f0d70ccadbf79261bdbe178eb85b94037ca"
    local known_date "2026-12-22"
    local cols "is_latest unicef_root_code unicef_aggregate_code country_iso3 native_aggregate_name native_country_name unicef_country_name"

    if `"`ref'"' == "" local ref `"$dw_grouping_ref"'
    if `"`ref'"' == "" local ref "`known_ref'"
    local ref = lower(strtrim(`"`ref'"'))
    if !ustrregexm(`"`ref'"', "^[0-9a-f]{40}$") {
        noi di as error "{phang}[cso_toolkit.`fn'] \`ref\` must be the full commit hash of a release (40 hexadecimal characters).{p_end}"
        noi di as error "{phang}  Fix: pass the full commit hash of a Country and Region Metadata release, not a branch, a tag or a short hash; or leave ref() out to read the toolkit's default release.{p_end}"
        error 198
    }
    local v = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local d = ("$dw_debug" == "1")

    * --- the frozen file ---------------------------------------------------
    if `"$dw_frozen_root"' != "" local root `"$dw_frozen_root"'
    else if `"$githubFolder"' != "" {
        local root `"$githubFolder/_frozen"'
        noi di as txt `"{phang}[dw_use:remote] \`dw_frozen_root\` global not set; falling back to `root' ('githubFolder' tier). Set it in your profile if this is not the canonical location.{p_end}"'
    }
    else {
        local root `"`c(pwd)'/_frozen"'
        _dw_warn USE_FROZEN_ROOT_NOT_SET, fn(dw_use) ///
            message(`"dw_frozen_root global not set; falling back to `root' ('working folder' tier)."') ///
            why("a file frozen from the web would be kept under the working folder, where nobody else finds it.") ///
            fix("set the global dw_frozen_root in your profile.")
    }
    local path `"`root'/raw.githubusercontent.com/`repo'/`ref'/`file'"'
    local path = subinstr(`"`path'"', "\", "/", .)
    if `d' noi di as txt `"{pstd}`fn': frozen file: `path'{p_end}"'
    capture confirm file `"`path'"'
    if _rc {
        if "$dw_mode" == "reviewer" {
            noi di as error `"{phang}[cso_toolkit.`fn'] Reviewer mode forbids fetching from the network.{p_end}"'
            noi di as error `"{phang}  Missing frozen copy: `path'{p_end}"'
            noi di as error "{phang}  Fix: 1. If the path above is wrong, set the global dw_frozen_root to the canonical frozen folder in your profile. 2. Otherwise, a producer must run dw_groupings() once and deposit the frozen file and its .provenance.json.{p_end}"
        }
        else {
            noi di as error `"{phang}[cso_toolkit.`fn'] The region release is not frozen on this computer, and Stata does not fetch it.{p_end}"'
            noi di as error `"{phang}  Missing frozen copy: `path'{p_end}"'
            noi di as error "{phang}  Fix: run dw_groupings() once in R or Python as a producer (it fetches and freezes the file), or copy the frozen file and its .provenance.json from the deposit to the path above.{p_end}"
        }
        error 601
    }

    * --- the file's bytes --------------------------------------------------
    quietly _dw_sha256 using `"`path'"'
    local got = lower(`"`r(sha256)'"')
    if `"`got'"' == "" {
        noi di as error `"{phang}[cso_toolkit.`fn'] Could not compute the SHA-256 of the region file, so it cannot be checked.{p_end}"'
        noi di as error `"{phang}  File: `path'{p_end}"'
        noi di as error "{phang}  Fix: check that the operating system's hasher (certutil, shasum or sha256sum) or Stata's Java runs on this computer.{p_end}"
        error 459
    }
    if "`ref'" == "`known_ref'" {
        if "`got'" != "`known_sha'" {
            noi di as error `"{phang}[cso_toolkit.`fn'] The region file is not the release of `known_date'.{p_end}"'
            noi di as error `"{phang}  File: `path'{p_end}"'
            noi di as error "{phang}  SHA-256 expected: `known_sha'{p_end}"
            noi di as error "{phang}  SHA-256 found:    `got'{p_end}"
            noi di as error "{phang}  Fix: delete the file and its .provenance.json, then fetch it again in producer mode with R or Python, or copy the frozen file from the deposit.{p_end}"
            error 459
        }
    }
    else {
        local recorded ""
        capture confirm file `"`path'.provenance.json"'
        if _rc == 0 {
            capture quietly _dw_json using `"`path'.provenance.json"', keys(sha256)
            if _rc == 0 & "`r(t1)'" == "string" local recorded = lower(`"`r(v1)'"')
        }
        if `"`recorded'"' == "" {
            noi di as error `"{phang}[cso_toolkit.`fn'] The region file has no provenance record to check it against.{p_end}"'
            noi di as error `"{phang}  File: `path'{p_end}"'
            noi di as error "{phang}  The toolkit records the SHA-256 of its default release only. A file of another commit is checked against the sha256 in its .provenance.json, which is missing or cannot be read.{p_end}"
            noi di as error "{phang}  Fix: copy the file together with its .provenance.json from the deposit, or fetch it again in producer mode with R or Python.{p_end}"
            error 459
        }
        if `"`recorded'"' != "`got'" {
            noi di as error `"{phang}[cso_toolkit.`fn'] The region file does not match its provenance record.{p_end}"'
            noi di as error `"{phang}  File: `path'{p_end}"'
            noi di as error "{phang}  SHA-256 recorded: `recorded'{p_end}"
            noi di as error "{phang}  SHA-256 found:    `got'{p_end}"
            noi di as error "{phang}  Fix: delete the file and its .provenance.json, then fetch it again in producer mode with R or Python.{p_end}"
            error 459
        }
    }

    preserve
    quietly import delimited `"`path'"', clear varnames(1) bindquote(strict) stringcols(_all) case(preserve) encoding(utf-8)
    quietly describe, varlist
    local have `"`r(varlist)'"'
    local lacking ""
    foreach c of local cols {
        if !strpos(" `have' ", " `c' ") local lacking "`lacking' `c'"
    }
    if "`lacking'" != "" {
        local got12 ""
        forvalues i = 1/`=min(12, wordcount("`have'"))' {
            local got12 = cond("`got12'" == "", "`: word `i' of `have''", "`got12', `: word `i' of `have''")
        }
        local lacking = subinstr(strtrim("`lacking'"), " ", ", ", .)
        noi di as error "{phang}[cso_toolkit.`fn'] The region file lacks recognised columns: `lacking'{p_end}"
        noi di as error "{phang}  Got: `got12'{p_end}"
        noi di as error "{phang}  Fix: read a commit of the release whose country_region.csv has these columns: `=subinstr("`cols'", " ", ", ", .)'.{p_end}"
        error 198
    }
    local n_rows = _N
    quietly keep if lower(strtrim(is_latest)) == "true"
    local n_current = _N
    keep `cols'

    * --- one UNICEF name per country, over the whole file ------------------
    tempfile names map
    quietly {
        gen long _dw_order = _n
        save `map'
        keep country_iso3 unicef_country_name
        rename (country_iso3 unicef_country_name) (REF_AREA REF_AREA_NAME)
        replace REF_AREA_NAME = strtrim(REF_AREA_NAME)
        keep if REF_AREA != "" & REF_AREA_NAME != ""
        bysort REF_AREA REF_AREA_NAME: keep if _n == 1
        gen long _dw_k = .
        by REF_AREA: replace _dw_k = _N
        count if _dw_k > 1
        local several ""
        local n_several 0
        if r(N) > 0 {
            levelsof REF_AREA if _dw_k > 1, local(several) clean
            local n_several : word count `several'
        }
        by REF_AREA: keep if _n == 1
        drop _dw_k
        save `names'
    }
    if `n_several' > 0 {
        local first10 ""
        forvalues i = 1/`=min(10, `n_several')' {
            local first10 = cond("`first10'" == "", "`: word `i' of `several''", "`first10', `: word `i' of `several''")
        }
        _dw_warn GROUP_SEVERAL_NAMES, fn(`fn') ///
            message("`n_several' country code(s) have more than one UNICEF name in this release: `first10'") ///
            why("one name is needed for each country, so the first in byte order is used.") ///
            fix("read a commit of the release that gives each country one unicef_country_name, or report the rows to the release's maintainers.")
    }

    * --- the map ----------------------------------------------------------
    quietly {
        use `map', clear
        rename (unicef_root_code unicef_aggregate_code native_aggregate_name country_iso3 native_country_name) ///
               (GROUPING GROUP GROUP_NAME REF_AREA _dw_cname)
        keep GROUPING GROUP GROUP_NAME REF_AREA _dw_cname _dw_order
        gen byte derived = 0
        if "`derive'" == "" {
            * 1. ESH: the Sahrawi Republic without an ISO3 code.
            gen byte _dw_esh = GROUPING == "AU_AFRICA" & REF_AREA == "" & GROUP != "" & ///
                ustrregexm(lower(_dw_cname), "sahrawi|western sahara")
            levelsof _dw_order if _dw_esh, local(esh) clean
            foreach o of local esh {
                levelsof GROUP if _dw_order == `o', local(g) clean
                count if GROUP == "`g'" & REF_AREA == "ESH"
                if r(N) == 0 {
                    replace derived = 1 if _dw_order == `o'
                    replace REF_AREA = "ESH" if _dw_order == `o'
                }
            }
            drop _dw_esh
            * 2. AU_AFRICA: every member of the African Union regions.
            count if GROUP == "AU_AFRICA" & REF_AREA != ""
            if r(N) == 0 {
                count if GROUPING == "AU_AFRICA" & REF_AREA != "" & GROUP != ""
                if r(N) > 0 {
                    _dw_groupings_add if GROUPING == "AU_AFRICA" & REF_AREA != "" & GROUP != "", ///
                        grouping("AU_AFRICA") group("AU_AFRICA") name("African Union")
                }
            }
            * 3. Oceania without Australia and New Zealand.
            count if GROUP == "UNSDG_OCEANIAexAUSNZL" & REF_AREA != ""
            if r(N) == 0 {
                gen byte _dw_aus = 0
                levelsof REF_AREA if GROUP == "UNSDG_AUSTRALIANEWZEALAND" & REF_AREA != "", local(ausnzl) clean
                foreach c of local ausnzl {
                    replace _dw_aus = 1 if REF_AREA == "`c'"
                }
                count if GROUP == "UNSDG_OCEANIA" & REF_AREA != "" & !_dw_aus
                local n_rest = r(N)
                if `n_rest' > 0 & `"`ausnzl'"' != "" {
                    levelsof GROUPING if GROUP == "UNSDG_OCEANIA" & REF_AREA != "", local(og)
                    local og : word 1 of `og'
                    _dw_groupings_add if GROUP == "UNSDG_OCEANIA" & REF_AREA != "" & !_dw_aus, ///
                        grouping(`"`og'"') group("UNSDG_OCEANIAexAUSNZL") ///
                        name("Oceania (excluding Australia and New Zealand)")
                }
                drop _dw_aus
            }
        }
        keep if GROUP != "" & REF_AREA != ""
    }
    if _N == 0 {
        noi di as error "{phang}[cso_toolkit.`fn'] The region file has no current membership.{p_end}"
        noi di as error "{phang}  Rows: `n_rows'. Rows with is_latest = True: `n_current'. Of those, rows with a group code and an ISO3 code: 0.{p_end}"
        noi di as error "{phang}  Fix: read a commit of the release whose country_region.csv marks its current rows with is_latest = True and gives them unicef_aggregate_code and country_iso3.{p_end}"
        error 459
    }
    quietly {
        * One name per group: the only one, or the words all its names share.
        mata: _dw_grp_one_name()
        * One row per grouping, group and country, the first in file order.
        sort GROUPING GROUP REF_AREA _dw_order
        by GROUPING GROUP REF_AREA: keep if _n == 1
    }
    if `"`groupings'"' != "" {
        quietly levelsof GROUPING, local(all) clean
        local unknown ""
        foreach g of local groupings {
            if !strpos(" `all' ", " `g' ") local unknown "`unknown' `g'"
        }
        if "`unknown'" != "" {
            local unknown = subinstr(strtrim("`unknown'"), " ", ", ", .)
            noi di as error "{phang}[cso_toolkit.`fn'] Unknown grouping(s): `unknown'{p_end}"
            noi di as error "{phang}  Groupings of this release: `=subinstr("`all'", " ", ", ", .)'{p_end}"
            noi di as error "{phang}  Fix: pass one or more of the groupings listed above, or leave groupings() out for all of them.{p_end}"
            error 198
        }
        tempvar keep
        quietly gen byte `keep' = 0
        foreach g of local groupings {
            quietly replace `keep' = 1 if GROUPING == "`g'"
        }
        quietly keep if `keep'
        drop `keep'
    }
    quietly {
        merge m:1 REF_AREA using `names', keep(master match) nogenerate
        replace REF_AREA_NAME = "" if missing(REF_AREA_NAME)
        sort GROUPING GROUP REF_AREA
        keep GROUPING GROUP GROUP_NAME REF_AREA REF_AREA_NAME derived
        order GROUPING GROUP GROUP_NAME REF_AREA REF_AREA_NAME derived
        tempvar t
        bysort GROUP: gen byte `t' = _n == 1
        count if `t'
        local n_groups = r(N)
        drop `t'
        bysort GROUPING: gen byte `t' = _n == 1
        count if `t'
        local n_groupings = r(N)
        drop `t'
        count if derived
        local n_derived = r(N)
        sort GROUPING GROUP REF_AREA
    }
    restore, not
    if `v' noi di as txt "{pstd}`fn': returned `n_groups' groups in `n_groupings' groupings (`=_N' memberships`=cond(`n_derived' > 0, "; `n_derived' derived by rule", "")'){p_end}"
    quietly dw_warnings, from(`n_before')
    return add
    return scalar N = _N
    return scalar n_groups = `n_groups'
    return scalar n_groupings = `n_groupings'
    return scalar n_derived = `n_derived'
    return local path `"`path'"'
    return local ref "`ref'"
end

* Append one derived row per distinct REF_AREA of the rows selected, in the
* order they first appear.
cap program drop _dw_groupings_add
program define _dw_groupings_add
    syntax if , grouping(string) group(string) name(string)
    tempvar sel first
    quietly {
        gen byte `sel' = 0
        replace `sel' = 1 `if'
        bysort REF_AREA `sel' (_dw_order): gen byte `first' = (_n == 1) & `sel'
        summarize _dw_order, meanonly
        local top = r(max)
        expand 2 if `first', generate(_dw_new)
        replace GROUPING = `"`grouping'"' if _dw_new
        replace GROUP = `"`group'"' if _dw_new
        replace GROUP_NAME = `"`name'"' if _dw_new
        replace _dw_cname = "" if _dw_new
        replace derived = 1 if _dw_new
        sort _dw_new _dw_order
        replace _dw_order = `top' + sum(_dw_new) if _dw_new
        drop _dw_new
    }
end

mata:
// Split on each single space, as R's strsplit(x, " ", fixed = TRUE): two
// spaces in a row give an empty word; a trailing space gives none.
string colvector _dw_grp_words(string scalar s0)
{
    string colvector w
    string scalar s
    real scalar p
    s = s0
    w = J(0, 1, "")
    while ((p = strpos(s, " ")) > 0) {
        w = w \ substr(s, 1, p - 1)
        s = substr(s, p + 1, .)
    }
    if (s != "") w = w \ s
    return(w)
}

// GROUP_NAME: per GROUPING and GROUP, the one non-empty name; with several,
// the leading words they all share (R's .dw_grouping_one_name); "" with none.
void _dw_grp_one_name()
{
    string colvector gg, g, nm, out, names, w1, wi
    string scalar key, prefix
    real scalar i, j, n, k, kmax, same, m
    transmorphic A

    gg = st_sdata(., "GROUPING")
    g  = st_sdata(., "GROUP")
    nm = st_sdata(., "GROUP_NAME")
    n  = rows(g)
    out = J(n, 1, "")
    A = asarray_create()
    for (i = 1; i <= n; i++) {
        key = gg[i] + char(13) + g[i]
        if (!asarray_contains(A, key)) asarray(A, key, J(0, 1, ""))
        if (nm[i] != "") {
            names = asarray(A, key)
            if (!anyof(names, nm[i])) asarray(A, key, names \ nm[i])
        }
    }
    for (i = 1; i <= n; i++) {
        key = gg[i] + char(13) + g[i]
        names = asarray(A, key)
        m = rows(names)
        if (m == 0) out[i] = ""
        else if (m == 1) out[i] = names[1]
        else {
            w1 = _dw_grp_words(names[1])
            kmax = rows(w1)
            for (j = 2; j <= m; j++) {
                wi = _dw_grp_words(names[j])
                if (rows(wi) < kmax) kmax = rows(wi)
            }
            k = 0
            same = 1
            while (k < kmax & same) {
                for (j = 2; j <= m; j++) {
                    wi = _dw_grp_words(names[j])
                    if (wi[k + 1] != w1[k + 1]) same = 0
                }
                if (same) k++
            }
            prefix = ""
            for (j = 1; j <= k; j++) prefix = prefix + (j > 1 ? " " : "") + w1[j]
            out[i] = prefix
        }
    }
    st_sstore(., "GROUP_NAME", out)
}

end
