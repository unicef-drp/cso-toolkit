*! version 1.1 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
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
*      fetched_at, fetched_by, dw_mode and written_with, as R and Python
*      write it.
*      Commit the frozen file and its sidecar so later runs are
*      deterministic.
*   6. When <root> is inside the raw or the working data of a project that sets
*      places (from v0.23.0), a producer's copy is found, read and saved as
*      dw_use and dw_save do it: in the repository, on Teams and on Z:.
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
        _dw_warn NETWORK_NOT_ALLOWED, fn(dw_use) rc(459) ///
            message(`"URL not in the dw_url_allowlist global: `url'"') ///
            d1(`"Configured allowlist: `allow'"') ///
            fix("add a quoted pattern to the global dw_url_allowlist in the consumer's profile; dw_default_unicef_allowlist, set puts the two unicef-drp GitHub patterns there.")
    }

    local root "$dw_frozen_root"
    if `"`root'"' == "" & "$githubFolder" != "" local root "$githubFolder/_frozen"
    if `"`root'"' == "" local root = subinstr("`c(pwd)'", "\", "/", .) + "/_frozen"
    local root = subinstr(`"`root'"', "\", "/", .)
    local root = regexr(`"`root'"', "/+$", "")
    local rel = ustrregexra(`"`url'"', "^[Hh][Tt][Tt][Pp][Ss]?://", "")
    local frozen `"`root'/`rel'"'

    local at 0
    if "$dw_mode" == "producer" {
        _dw_where `"`frozen'"', fn(dw_use)
        local at = r(set)
        if `at' {
            local there 0
            foreach k in repo teams z {
                if `"`r(`k')'"' != "" mata: if (fileexists(st_global("r(`k')"))) st_local("there", "1");;
            }
            if `there' {
                * A copy that Teams did not get when the address was read is
                * made now.
                foreach k in name home root repo teams {
                    local w_`k' `"`r(`k')'"'
                }
                local canon = cond(substr(`"`w_name'"', 1, 4) == "raw/", `"$teamsRawDataCanonical"', `"$teamsWrkDataCanonical"')
                local again 0
                if "`w_home'" == "repo" & `"`w_teams'"' != "" mata: st_local("again", strofreal(fileexists(st_local("w_repo")) & !fileexists(st_local("w_teams")) & direxists(st_local("canon"))))
                if `again' {
                    _dw_base get, root(`"`w_root'"') name(`"`w_name'"')
                    if "`r(key)'" != "" local again 0
                }
                if `again' {
                    capture quietly _dw_json using `"`w_repo'.provenance.json"', keys(places.repo)
                    if _rc | "`r(t1)'" != "string" local again 0
                }
                if `again' {
                    _dw_save_places at `"`frozen'"'
                    _dw_save_places copies `"`r(path)'"', name(`"`r(name)'"') home(`r(home)') root(`"`r(root)'"') repo(`"`r(repo)'"') teams(`"`r(teams)'"') ///
                        p_repo(`r(p_repo)') p_teams(`r(p_teams)') p_z(`r(p_z)') teams_copy(`"`r(teams_copy)'"') z_copy(`"`r(z_copy)'"')
                }
                _dw_use_places `"`frozen'"'
                if r(set) local frozen `"`r(path)'"'
            }
        }
    }
    if inlist("$dw_mode", "reviewer", "publisher") {
        * The deposit's copy: Git has the record only.
        _dw_where `"`frozen'"', fn(dw_use)
        if !r(set) & `"$teamsRawData"' != "" & `"$teamsRawDataCanonical"' != "" {
            _dw_swap_root `"`frozen'"' `"$teamsRawData"' `"$teamsRawDataCanonical"'
            if `"`r(path)'"' != "" _dw_where `"`r(path)'"', fn(dw_use)
        }
        if "`r(set)'" == "1" {
            local d_teams `"`r(teams)'"'
            local d_z `"`r(z)'"'
            local there 0
            mata: st_local("there", strofreal((st_local("d_teams") != "" ? fileexists(st_local("d_teams")) : 0) | (st_local("d_z") != "" ? fileexists(st_local("d_z")) : 0)))
            if `there' {
                _dw_resolve_read `"`d_teams'"' `"`=substr(`"`d_teams'"', strrpos(`"`d_teams'"', "/") + 1, .)'"' 1
                local frozen `"`r(path)'"'
            }
        }
    }
    capture confirm file `"`frozen'"'
    if !_rc {
        if `verbose' noi di as txt `"{phang}[dw_use:remote] Reading frozen: `=subinstr(`"`frozen'"', `"`root'"', "<dw_frozen_root>", 1)'{p_end}"'
        return local status "frozen"
        return local path `"`frozen'"'
        exit
    }
    if inlist("$dw_mode", "reviewer", "publisher") {
        _dw_warn NETWORK_NOT_ALLOWED, fn(dw_use:remote) rc(459) ///
            message("`=strproper("$dw_mode")' mode forbids fetching from the network.") ///
            d1(`"Missing frozen copy: `frozen'"') ///
            d2(`"URL:                 `url'"') ///
            fix(`"a producer must read this URL once with dw_use and commit the frozen file + sidecar before the reviewer pipeline can read it."')
    }

    if `at' {
        _dw_save_places at `"`frozen'"'
        foreach k in name home root repo teams teams_copy z_copy p_repo p_teams p_z {
            local `k'_at `"`r(`k')'"'
        }
        local frozen `"`r(path)'"'
    }
    local dir = substr(`"`frozen'"', 1, strrpos(`"`frozen'"', "/") - 1)
    quietly _dw_files mkdir `"`dir'"'
    if `verbose' noi di as txt `"{phang}[dw_use:remote] Downloading: `url'{p_end}"'
    capture copy `"`url'"' `"`frozen'"', replace
    if _rc {
        local rc = _rc
        capture erase `"`frozen'"'
        * 601 and 672: the server answered, and has or gives no such file
        if inlist(`rc', 601, 672) _dw_warn SOURCE_REFUSED, fn(dw_use:remote) rc(631) ///
            message(`"Could not download `url' (r(`rc'))."') ///
            fix("check the URL, then read it again.")
        _dw_warn SOURCE_NO_ANSWER, fn(dw_use:remote) rc(631) ///
            message(`"Could not download `url' (r(`rc'))."') ///
            fix("check the URL and the network (a proxy may need Stata's set httpproxy), then read it again.")
    }

    quietly _dw_sha256 using `"`frozen'"'
    local sha "`r(sha256)'"
    quietly checksum `"`frozen'"'
    local bytes = r(filelen)
    quietly _dw_utc
    local now "`r(now)'"
    _dw_current_user me
    local mode "$dw_mode"
    if "`mode'" == "" local mode "unknown"
    _dw_written_with ww
    mata: _dwuf_sidecar(st_local("frozen") + ".provenance.json", st_local("url"), st_local("sha"), st_local("bytes"), st_local("now"), st_local("me"), st_local("mode"), st_local("ww"), (st_local("at") == "1" ? (st_local("p_repo_at"), st_local("p_teams_at"), st_local("p_z_at")) : J(1, 0, "")))
    if `verbose' {
        noi di as txt `"{phang}[dw_use:remote] Frozen to: `frozen'{p_end}"'
        if !`at' noi di as txt `"{phang}[dw_use:remote] COMMIT the frozen file + `=substr(`"`frozen'"', strrpos(`"`frozen'"', "/") + 1, .)'.provenance.json so subsequent runs are deterministic.{p_end}"'
    }
    if `at' {
        _dw_save_places copies `"`frozen'"', name(`"`name_at'"') home(`home_at') root(`"`root_at'"') repo(`"`repo_at'"') teams(`"`teams_at'"') ///
            p_repo(`p_repo_at') p_teams(`p_teams_at') p_z(`p_z_at') teams_copy(`"`teams_copy_at'"') z_copy(`"`z_copy_at'"')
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
                   string scalar mode, string scalar ww, string rowvector places)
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
        `"  "dw_mode": "' + _dwuf_j(mode) + "," + nl +
        `"  "written_with": "' + ww
    if (cols(places)) t = t + "," + nl + `"  "places": {"' + nl + `"    "repo": "' + _dwuf_j(places[1]) + "," + nl +
        `"    "teams": "' + _dwuf_j(places[2]) + "," + nl + `"    "z": "' + _dwuf_j(places[3]) + nl + "  }"
    t = t + nl + "}"
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, t)
    fclose(fh)
}
end
