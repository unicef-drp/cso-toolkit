*! version 1.2 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! v1.2: acknowledge(), and the age of the frozen fetches behind a file (#603).
*! v1.1: publisher mode, and the check of the deposit and Z: (#604).
*! Author: João Pedro Azevedo

* dw_publish -- validate a Helix submission for an existing file; submit nothing yet.
*
* Stata sibling of R/Python dw_publish(). A dry-run stub until live
* submission lands (#15): it checks the arguments and the file, builds the
* payload the live submission will send, and returns it in r() without any
* network call.
*
*   dw_publish "path", indicator() vintage() sector() [endpoint(helix) live
*       acknowledge(FETCH_OLD FETCH_DATES_MIXED)]
*
* acknowledge() names what the publisher accepts for this file: frozen fetches
* behind it that are older than the project's limit, or were made far apart
* (#603). No other code can be accepted.
*
* The checks run in R's and Python's order: reviewer mode (459); a missing
* argument, one that is not a single word, an empty one (198); a path that
* is not an existing file (601); an endpoint other than helix (198); live
* outside publisher mode (459); the check of the two places
* (_dw_publish_check: a publisher's session stops, 459, another is warned);
* live, which is not implemented (498). Each stops with the
* [cso_toolkit.dw_publish] envelope.
*
* Returns r(status) "dry_run", r(submission_id) and r(idempotent) missing
* (scalars), r(response_body) (the payload as one line of JSON, keys in R's
* order) and each payload field: r(path), r(indicator), r(vintage),
* r(sector), r(endpoint), r(sha256), r(bytes), r(built_at) (UTC),
* r(built_by), r(toolkit); and of the check r(decision) (ready, or stopped
* when a publisher's session would stop), r(codes) and r(report) (the
* publisher's report, empty when none was written).

cap program drop dw_publish
program define   dw_publish, rclass
    version 16
    syntax [anything(name=path id="path")] [, INDicator(string asis) VINTage(string asis) ///
        SECtor(string asis) ENDpoint(string) LIVE ACKnowledge(string) ]
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")
    if "`endpoint'" == "" local endpoint "helix"

    local n_before = 0$DW_WARN_N
    _dw_mode, fn(dw_publish)
    local publisher = ("$dw_mode" == "publisher")
    if "$dw_mode" == "reviewer" {
        _dw_warn NETWORK_NOT_ALLOWED, fn(dw_publish) rc(459) ///
            message("Reviewer mode forbids API submissions to '`endpoint''.") ///
            why("publishing is a step of its own, after the review: a publisher session checks what was deposited and submits it.") ///
            fix("run this in a publisher session (set dw_mode to publisher in your user_config.yml).")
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
    * For a publisher, a file with a place in the deposit is looked for
    * there, by the check.
    _dw_publish_check places `"`path'"'
    local source `"`path'"'
    if `publisher' & `"`r(teams)'"' != "" {
        local isfile 1
        local source `"`r(teams)'"'
    }
    if !`isfile' {
        _dw_warn FILE_NOT_FOUND, fn(dw_publish) rc(601) path(`"`path'"') ///
            message(`"Local artifact not found at path: `path'"') ///
            why("dw_publish submits an EXISTING file -- it does not write one. Run dw_save first if the artifact has not been deposited yet.") ///
            fix("confirm the path, OR run dw_save first to produce the file.")
    }
    if "`endpoint'" != "helix" {
        noi di as error "{phang}[cso_toolkit.dw_publish] Unsupported endpoint '`endpoint''.{p_end}"
        noi di as error "{phang}  Supported: 'helix' (only).{p_end}"
        noi di as error "{phang}  Fix: drop the endpoint() option to take the default, or pass endpoint(helix).{p_end}"
        error 198
    }
    if "`live'" != "" & !`publisher' {
        _dw_warn NETWORK_NOT_ALLOWED, fn(dw_publish) rc(459) ///
            message("Only a publisher session submits to '`endpoint''.") ///
            why("publishing is a step of its own, after the review: it checks the deposit and Z: and keeps the record of the publication.") ///
            fix("drop the live option here, or run this in a publisher session (set dw_mode to publisher in your user_config.yml).")
    }

    local accept "FETCH_OLD FETCH_DATES_MIXED"
    local bad : list acknowledge - accept
    if `"`bad'"' != "" {
        noi di as error `"{phang}[cso_toolkit.dw_publish] acknowledge() cannot accept `bad'.{p_end}"'
        noi di as error "{phang}  Why: only the age of a frozen fetch is a matter of judgement; any other problem has to be settled.{p_end}"
        noi di as error "{phang}  Fix: use FETCH_OLD, FETCH_DATES_MIXED.{p_end}"
        error 198
    }

    * The deposit and Z: hold the same file and the same record
    _dw_publish_check check `"`path'"', indicator(`"`indicator'"') vintage(`"`vintage'"') sector(`"`sector'"') ///
        endpoint("`endpoint'") dryrun(`=("`live'" == "")') acknowledge(`acknowledge')
    foreach k in decision codes report {
        local `k' `"`r(`k')'"'
    }

    if `verbose' noi di as txt "{phang}[cso_toolkit.dw_publish] preparing `endpoint' submission for `indicator' (`vintage'){p_end}"
    if `debug' noi di as txt `"{pstd}dw_publish: path=`path' sector=`sector' dry_run=`=cond("`live'" == "", "TRUE", "FALSE")'{p_end}"'

    quietly _dw_sha256 using `"`source'"'
    local sha "`r(sha256)'"
    if "`sha'" == "" {
        noi di as error `"{phang}[cso_toolkit.dw_publish] Could not hash `path'.{p_end}"'
        noi di as error "{phang}  Fix: check that the file is readable and not held open by another program.{p_end}"
        error 693
    }
    quietly checksum `"`source'"'
    local bytes = r(filelen)
    quietly _dw_utc
    local now "`r(now)'"
    _dw_current_user me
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

    quietly dw_warnings, from(`n_before')
    return add
    return local report `"`report'"'
    return local codes "`codes'"
    return local decision "`decision'"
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
