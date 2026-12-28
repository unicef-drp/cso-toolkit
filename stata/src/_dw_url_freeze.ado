*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_url_freeze -- resolve a remote URL to its frozen local copy.
*
* Internal; dw_use calls it for a path that starts with http:// or
* https://. The Stata sibling of R's and Python's remote-URL freeze:
*
*   0. The region release file (country_region.csv of the Country and
*      Region Metadata release, as a raw GitHub URL at any ref, case
*      ignored) stops with the [cso_toolkit.dw_use] envelope (459) in
*      every mode, fetching or reading: dw_groupings reads it, and checks
*      it against its commit, while a copy frozen here would sit
*      unchecked at the path dw_groupings reads (#552). The pattern is
*      R's .dw_is_region_release_url() and Python's
*      _is_region_release_url().
*   1. The URL must match $dw_url_allowlist (_dw_url_allowed); otherwise
*      it stops with the [cso_toolkit.dw_use] envelope (459).
*   2. The frozen copy is <root>/<url without its scheme>, where <root> is
*      $dw_frozen_root, else $githubFolder/_frozen, else <pwd>/_frozen.
*   3. A frozen copy on disk is returned as it is.
*   4. In reviewer mode a missing copy stops (459): nothing is fetched.
*   5. Otherwise the URL is downloaded once (Stata's copy) and a
*      <copy>.provenance.json sidecar records url, sha256, bytes,
*      fetched_at, fetched_by and dw_mode, as R and Python write it.
*      Commit the frozen file and its sidecar so later runs are
*      deterministic.
*
*   _dw_url_freeze "url"      returns r(path), r(status) (frozen, fetched)

cap program drop _dw_url_freeze
program define   _dw_url_freeze, rclass
    version 16
    args url
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")

    if ustrregexm(`"`url'"', "^https?://(raw\.githubusercontent\.com/unicef-drp/country-and-region-metadata-api-db/|github\.com/unicef-drp/country-and-region-metadata-api-db/(raw|blob)/)[^?#]*/country_region\.csv([?#].*)?$", 1) {
        local ref "<full commit hash>"
        if ustrregexm(`"`url'"', "^https?://(raw\.githubusercontent\.com/[^/]+/[^/]+/|github\.com/[^/]+/[^/]+/(raw|blob)/)([0-9a-f]{40})([/?#]|$)", 1) {
            local ref = lower(ustrregexs(3))
        }
        noi di as error `"{phang}[cso_toolkit.dw_use] The region release file is read with dw_groupings, not dw_use: `url'{p_end}"'
        noi di as error "{phang}  dw_groupings checks the file against its commit; dw_use would freeze it unchecked, at the path dw_groupings reads.{p_end}"
        noi di as error `"{phang}  Fix: dw_groupings, ref(`ref'), where ref() is the full commit hash of the release, not a branch or a tag. Stata does not fetch the release: a producer fetches and freezes it once with dw_groupings() in R or Python. For the file itself, read that frozen copy by its local path: <dw_frozen_root>/raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/<commit>/country_region.csv{p_end}"'
        error 459
    }

    quietly _dw_url_allowed `"`url'"'
    if !r(allowed) {
        local allow `"$dw_url_allowlist"'
        if `"`allow'"' == "" local allow "<empty>"
        noi di as error `"{phang}[cso_toolkit.dw_use] URL not in the dw_url_allowlist global: `url'{p_end}"'
        noi di as error `"{phang}  Configured allowlist: `allow'{p_end}"'
        noi di as error "{phang}  Fix: add a quoted pattern to the global dw_url_allowlist in the consumer's profile; dw_default_unicef_allowlist, set puts the two unicef-drp GitHub patterns there.{p_end}"
        error 459
    }

    local root "$dw_frozen_root"
    if `"`root'"' == "" & "$githubFolder" != "" local root "$githubFolder/_frozen"
    if `"`root'"' == "" local root = subinstr("`c(pwd)'", "\", "/", .) + "/_frozen"
    local root = subinstr(`"`root'"', "\", "/", .)
    local root = regexr(`"`root'"', "/+$", "")
    local rel = ustrregexra(`"`url'"', "^[Hh][Tt][Tt][Pp][Ss]?://", "")
    local frozen `"`root'/`rel'"'

    capture confirm file `"`frozen'"'
    if !_rc {
        if `verbose' noi di as txt `"{phang}[dw_use:remote] Reading frozen: `=subinstr(`"`frozen'"', `"`root'"', "<dw_frozen_root>", 1)'{p_end}"'
        return local status "frozen"
        return local path `"`frozen'"'
        exit
    }
    if "$dw_mode" == "reviewer" {
        noi di as error "{phang}[cso_toolkit.dw_use:remote] Reviewer mode forbids fetching from the network.{p_end}"
        noi di as error `"{phang}  Missing frozen copy: `frozen'{p_end}"'
        noi di as error `"{phang}  URL:                 `url'{p_end}"'
        noi di as error `"{phang}  Fix: a producer must read this URL once with dw_use and commit the frozen file + sidecar before the reviewer pipeline can read it.{p_end}"'
        error 459
    }

    local dir = substr(`"`frozen'"', 1, strrpos(`"`frozen'"', "/") - 1)
    quietly _dw_files mkdir `"`dir'"'
    if `verbose' noi di as txt `"{phang}[dw_use:remote] Downloading: `url'{p_end}"'
    capture copy `"`url'"' `"`frozen'"', replace
    if _rc {
        local rc = _rc
        capture erase `"`frozen'"'
        noi di as error `"{phang}[cso_toolkit.dw_use:remote] Could not download `url' (r(`rc')).{p_end}"'
        noi di as error "{phang}  Fix: check the URL and the network (a proxy may need Stata's set httpproxy), then read it again.{p_end}"
        error 631
    }

    quietly _dw_sha256 using `"`frozen'"'
    local sha "`r(sha256)'"
    quietly checksum `"`frozen'"'
    local bytes = r(filelen)
    quietly _dw_utc
    local now "`r(now)'"
    local me : env USERNAME
    foreach v in LOGNAME USER LNAME {
        if `"`me'"' == "" local me : env `v'
    }
    if `"`me'"' == "" local me `"`c(username)'"'
    local mode "$dw_mode"
    if "`mode'" == "" local mode "unknown"
    mata: _dwuf_sidecar(st_local("frozen") + ".provenance.json", st_local("url"), st_local("sha"), st_local("bytes"), st_local("now"), st_local("me"), st_local("mode"))
    if `verbose' {
        noi di as txt `"{phang}[dw_use:remote] Frozen to: `frozen'{p_end}"'
        noi di as txt `"{phang}[dw_use:remote] COMMIT the frozen file + `=substr(`"`frozen'"', strrpos(`"`frozen'"', "/") + 1, .)'.provenance.json so subsequent runs are deterministic.{p_end}"'
    }
    return local status "fetched"
    return local path `"`frozen'"'
end

mata:
string scalar _dwuf_j(string scalar s)
{
    if (s == "") return("null")
    s = subinstr(s, char(92), char(92) + char(92))
    s = subinstr(s, char(34), char(92) + char(34))
    return(char(34) + s + char(34))
}
void _dwuf_sidecar(string scalar f, string scalar url, string scalar sha,
                   string scalar bytes, string scalar now, string scalar me,
                   string scalar mode)
{
    real scalar fh
    string scalar nl, t
    nl = char(10)
    t = "{" + nl +
        `"  "url": "' + _dwuf_j(url) + "," + nl +
        `"  "sha256": "' + _dwuf_j(sha) + "," + nl +
        `"  "bytes": "' + bytes + "," + nl +
        `"  "fetched_at": "' + _dwuf_j(now) + "," + nl +
        `"  "fetched_by": "' + _dwuf_j(me) + "," + nl +
        `"  "dw_mode": "' + _dwuf_j(mode) + nl + "}"
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, t)
    fclose(fh)
}
end
