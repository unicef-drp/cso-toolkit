*! version 1.0 26DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_run_scope -- the scope a run gives a step: sector, domains, indicators
* (#462).
*
* The Stata sibling of R's dw_run_scope(): the one accessor for the run
* scope, so that a sector conductor written against it works the same
* whether it runs on its own or as a node's step under dw_run.
*
*   dw_run_scope [, verbose debug]
*
*   r(sector):    the sector of the node that is running; empty outside a run
*   r(domain):    the domains that run, separated by spaces; empty for all
*   r(indicator): the indicator codes, separated by spaces; empty for all
*   r(inside):    1 inside a dw_run step, 0 outside
*
* Inside a run, the selection as it applies to the node that is running.
* Outside a run, the bridge for sector conductors: domain and indicator
* come from DW_SCOPE_DOMAINS and DW_SCOPE_INDICATORS (comma-separated;
* empty or unset means all), and the sector is empty (a sector conductor
* knows its own). Each is read from the Stata global of that name when it
* is set, else from the environment variable: Stata cannot set an
* environment variable, so a do-file sets the global. The first time a set
* of values is read in a session, it is said: a value set and forgotten
* would scope a later run of a sector conductor. dw_run itself never reads
* them.

cap program drop dw_run_scope
program define dw_run_scope, rclass
    version 16
    syntax [, VERbose DEBUG]

    local v = ("$dw_verbose" != "0") | ("$dw_debug" == "1") | ("`verbose'" != "") | ("`debug'" != "")
    local d = ("$dw_debug" == "1") | ("`debug'" != "")

    if "$DW_RUN_ACTIVE" == "1" & `"$DW_RUN_NODE"' != "" {
        if `d' di as text `"[cso_toolkit.dw_run_scope] inside dw_run, node $DW_RUN_NODE"'
        local dom `"$DW_RUN_DOMAINS"'
        local ind `"$DW_RUN_INDICATORS"'
        return scalar inside = 1
        return local indicator `"`: list retokenize ind'"'
        return local domain `"`: list retokenize dom'"'
        return local sector `"$DW_RUN_SECTOR"'
        exit
    }

    foreach k in DOMAINS INDICATORS {
        local raw `"${DW_SCOPE_`k'}"'
        if `"`raw'"' == "" local raw : env DW_SCOPE_`k'
        mata: st_local("x_`k'", _dw_run_scope_split(st_local("raw")))
    }
    local key `"`x_DOMAINS'|`x_INDICATORS'"'
    local seen 0
    forvalues i = 1/0$DW_SCOPE_SEEN_N {
        if `"${DW_SCOPE_SEEN_`i'}"' == `"`key'"' local seen 1
    }
    if !`seen' {
        global DW_SCOPE_SEEN_N = 0$DW_SCOPE_SEEN_N + 1
        global DW_SCOPE_SEEN_$DW_SCOPE_SEEN_N `"`key'"'
        if `v' {
            local sd "(empty: everything)"
            local si "(empty: everything)"
            if `"`x_DOMAINS'"' != "" local sd = `"""' + subinstr(`"`x_DOMAINS'"', " ", ",", .) + `"""'
            if `"`x_INDICATORS'"' != "" local si = `"""' + subinstr(`"`x_INDICATORS'"', " ", ",", .) + `"""'
            di as text `"{p 0 4 2}[cso_toolkit.dw_run_scope] Outside a dw_run call, the scope comes from DW_SCOPE_DOMAINS and DW_SCOPE_INDICATORS (the global, else the environment variable): DW_SCOPE_DOMAINS = `sd', DW_SCOPE_INDICATORS = `si'. A value set and forgotten scopes every later run of a sector conductor; dw_run itself never reads them.{p_end}"'
        }
    }
    if `d' di as text "[cso_toolkit.dw_run_scope:debug] from DW_SCOPE_DOMAINS and DW_SCOPE_INDICATORS"
    return scalar inside = 0
    return local indicator `"`x_INDICATORS'"'
    return local domain `"`x_DOMAINS'"'
    return local sector ""
end

capture mata: mata drop _dw_run_scope_split()

mata:

/* "a, b,,a" -> "a b": split on commas, trimmed, empty ones dropped, each once. */
string scalar _dw_run_scope_split(string scalar s)
{
    string rowvector x
    string scalar out, t
    real scalar i
    x = tokens(s, ",")
    out = ""
    for (i = 1; i <= cols(x); i++) {
        t = strtrim(x[i])
        if (t == "," | t == "") continue
        if (strpos(" " + out + " ", " " + t + " ")) continue
        out = out + (out == "" ? "" : " ") + t
    }
    return(out)
}

end
