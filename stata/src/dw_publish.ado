*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_publish -- validate a Helix submission for an existing file; submit nothing yet.
*
* Stata sibling of R/Python dw_publish(). A dry-run stub until live
* submission lands (#15): it checks the arguments and the file, builds the
* payload the live submission will send, and returns it in r() without any
* network call.
*
*   dw_publish "path", indicator() vintage() sector() [endpoint(helix) live]
*
* The checks run in R's and Python's order: reviewer mode (459); a missing
* argument, one that is not a single word, an empty one (198); a path that
* is not an existing file (601); an endpoint other than helix (198); live,
* which is not implemented (498). Each stops with the [cso_toolkit.dw_publish]
* envelope.
*
* Returns r(status) "dry_run", r(submission_id) and r(idempotent) missing
* (scalars), r(response_body) (the payload as one line of JSON, keys in R's
* order) and each payload field: r(path), r(indicator), r(vintage),
* r(sector), r(endpoint), r(sha256), r(bytes), r(built_at) (UTC),
* r(built_by), r(toolkit).

cap program drop dw_publish
program define   dw_publish, rclass
    version 16
    syntax [anything(name=path id="path")] [, INDicator(string asis) VINTage(string asis) ///
        SECtor(string asis) ENDpoint(string) LIVE ]
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")
    if "`endpoint'" == "" local endpoint "helix"

    if "$dw_mode" == "reviewer" {
        noi di as error "{phang}[cso_toolkit.dw_publish] Reviewer mode forbids API submissions to '`endpoint''.{p_end}"
        noi di as error "{phang}  Why: only producer sessions hold Helix credentials and may submit deposits; reviewer sessions read frozen caches and publish nothing.{p_end}"
        noi di as error `"{phang}  Fix: re-run this do-file in producer mode (global dw_mode "producer" in your profile), or ask the producer to publish.{p_end}"'
        error 459
    }

    * Missing (option absent), not a single word, empty ("").
    local missing ""
    local shape ""
    local empty ""
    foreach a in path indicator vintage sector {
        local x `"``a''"'
        if `"`x'"' == "" {
            local missing "`missing' `a'"
            continue
        }
        local n : word count `x'
        if `n' > 1 {
            local shape "`shape' `a'"
            continue
        }
        local x `x'
        if `"`x'"' == "" local empty "`empty' `a'"
        local `a' `"`x'"'
    }
    local missing = strtrim("`missing'")
    local shape = strtrim("`shape'")
    local empty = strtrim("`empty'")
    if "`missing'" != "" {
        noi di as error "{phang}[cso_toolkit.dw_publish] Missing required argument(s): `=subinstr("`missing'", " ", ", ", .)'{p_end}"
        noi di as error "{phang}  Fix: pass non-empty single-word values for path, indicator(), vintage() and sector().{p_end}"
        error 198
    }
    if "`shape'" != "" {
        noi di as error "{phang}[cso_toolkit.dw_publish] Argument(s) must be single words: `=subinstr("`shape'", " ", ", ", .)'{p_end}"
        noi di as error "{phang}  Fix: pass one value for each of path, indicator(), vintage() and sector() -- not a list.{p_end}"
        error 198
    }
    if "`empty'" != "" {
        noi di as error "{phang}[cso_toolkit.dw_publish] Empty required argument(s): `=subinstr("`empty'", " ", ", ", .)'{p_end}"
        noi di as error "{phang}  Fix: pass non-empty single-word values for path, indicator(), vintage() and sector().{p_end}"
        error 198
    }
    mata: st_local("isfile", strofreal(fileexists(st_local("path")) & !direxists(st_local("path"))))
    if !`isfile' {
        noi di as error `"{phang}[cso_toolkit.dw_publish] Local artifact not found at path: `path'{p_end}"'
        noi di as error "{phang}  Why: dw_publish submits an EXISTING file -- it does not write one. Run dw_save first if the artifact has not been deposited yet.{p_end}"
        noi di as error "{phang}  Fix: confirm the path, OR run dw_save first to produce the file.{p_end}"
        error 601
    }
    if "`endpoint'" != "helix" {
        noi di as error "{phang}[cso_toolkit.dw_publish] Unsupported endpoint '`endpoint''.{p_end}"
        noi di as error "{phang}  Supported: 'helix' (only).{p_end}"
        noi di as error "{phang}  Fix: drop the endpoint() option to take the default, or pass endpoint(helix).{p_end}"
        error 198
    }

    if `verbose' noi di as txt "{phang}[cso_toolkit.dw_publish] preparing `endpoint' submission for `indicator' (`vintage'){p_end}"
    if `debug' noi di as txt `"{pstd}dw_publish: path=`path' sector=`sector' dry_run=`=cond("`live'" == "", "TRUE", "FALSE")'{p_end}"'

    quietly _dw_sha256 using `"`path'"'
    local sha "`r(sha256)'"
    if "`sha'" == "" {
        noi di as error `"{phang}[cso_toolkit.dw_publish] Could not hash `path'.{p_end}"'
        noi di as error "{phang}  Fix: check that the file is readable and not held open by another program.{p_end}"
        error 693
    }
    quietly checksum `"`path'"'
    local bytes = r(filelen)
    quietly _dw_utc
    local now "`r(now)'"
    local me : env USERNAME
    foreach v in LOGNAME USER LNAME {
        if `"`me'"' == "" local me : env `v'
    }
    if `"`me'"' == "" local me `"`c(username)'"'
    quietly dw_toolkit_version
    local tk "`r(version)'"

    local body "{"
    local sep ""
    foreach k in path indicator vintage sector endpoint sha256 {
        local v = cond("`k'" == "sha256", "`sha'", `"``k''"')
        mata: st_local("j", _dwpub_jstr(st_local("v")))
        local body `"`body'`sep'"`k'": `j'"'
        local sep ", "
    }
    local body `"`body', "bytes": `bytes'"'
    foreach k in built_at built_by toolkit {
        local v = cond("`k'" == "built_at", "`now'", cond("`k'" == "built_by", `"`me'"', "`tk'"))
        if `"`v'"' == "" local j "null"
        else mata: st_local("j", _dwpub_jstr(st_local("v")))
        local body `"`body', "`k'": `j'"'
    }
    local body `"`body'}"'

    if "`live'" != "" {
        noi di as error "{phang}[cso_toolkit.dw_publish] Live submission not yet implemented (endpoint = '`endpoint'').{p_end}"
        noi di as error "{phang}  Why: the Helix endpoint contract is still being negotiated with sector leads (see issue #15). dw_publish is a dry-run stub until then, so call sites can be wired today and the live branch lights up when #15 lands.{p_end}"
        noi di as error "{phang}  Fix: drop the live option to validate the payload now. Track live-submission progress at https://github.com/unicef-drp/cso-toolkit/issues/15.{p_end}"
        error 498
    }
    if `verbose' noi di as txt "{phang}[cso_toolkit.dw_publish] DRY RUN -- payload validated, nothing submitted (sha256 `=substr("`sha'", 1, 12)'){p_end}"

    return local toolkit "`tk'"
    return local built_by `"`me'"'
    return local built_at "`now'"
    return scalar bytes = `bytes'
    return local sha256 "`sha'"
    return local endpoint "`endpoint'"
    return local sector `"`sector'"'
    return local vintage `"`vintage'"'
    return local indicator `"`indicator'"'
    return local path `"`path'"'
    return local response_body `"`body'"'
    return scalar idempotent = .
    return local status "dry_run"
    return scalar submission_id = .
end

mata:
string scalar _dwpub_jstr(string scalar s)
{
    s = subinstr(s, char(92), char(92) + char(92))
    s = subinstr(s, char(34), char(92) + char(34))
    return(char(34) + s + char(34))
}
end
