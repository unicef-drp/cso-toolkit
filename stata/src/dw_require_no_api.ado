*! version 1.1 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_require_no_api -- Stata sibling of the R / Python no-API gate.
*
* A live call to an API (UIS, ILO, IGME, World Bank, SDMX, ...) needs a
* producer's session: $dw_mode is producer and $dw_apis_allowed is true, as the
* profile sets them. dw_api_fetch follows the same rule (#607). A script that
* makes its own network call asserts it at the call site:
*
*     dw_require_no_api , context("ed/06_pull_uis")
*
* In any other session (a reviewer's, one with no mode set, one where live
* calls are switched off) it stops with error 459 and the message
*
*     [cso_toolkit.dw_require_no_api] Reviewer mode forbids live API
*       calls (context: ed/06_pull_uis).
*       Why: reviewer sessions must read frozen producer caches to
*       preserve vintage permanence; any live API call breaks
*       provenance.
*       Fix: switch the call to dw_use() against the frozen cache,
*       or re-run in producer mode.
*
* An unknown mode stops with 198. Same behaviour as R's and Python's
* dw_require_no_api().

cap program drop dw_require_no_api
program define   dw_require_no_api, rclass

    syntax , [ CONtext(string) ]

    if !inlist("$dw_mode", "", "producer", "reviewer") {
        noi di as error `"{phang}[cso_toolkit.dw_api] Unknown dw_mode "$dw_mode".{p_end}"'
        noi di as error "{phang}  Fix: set dw_mode to producer or reviewer.{p_end}"
        error 198
    }
    local refusal ""
    if "$dw_mode" == "reviewer" local refusal "Reviewer mode"
    else if "$dw_mode" == "" local refusal "A session without dw_mode"
    else if !inlist(lower("$dw_apis_allowed"), "true", "1", "yes") local refusal "A session where dw_apis_allowed is not true"
    if "`refusal'" != "" {
        local ctx_clause ""
        if `"`context'"' != "" {
            local ctx_clause `" (context: `context')"'
        }
        noi di as error ///
            "{phang}[cso_toolkit.dw_require_no_api] `refusal' forbids live API calls`ctx_clause'.{p_end}"
        if "$dw_mode" == "reviewer" {
            noi di as error ///
                "{phang}  Why: reviewer sessions must read frozen producer caches to preserve vintage permanence; any live API call breaks provenance.{p_end}"
            noi di as error ///
                "{phang}  Fix: switch the call to dw_use() against the frozen cache, or re-run in producer mode.{p_end}"
        }
        else {
            noi di as error ///
                "{phang}  Why: a live call needs a producer's session: dw_mode is producer and dw_apis_allowed is true.{p_end}"
            noi di as error ///
                "{phang}  Fix: run the profile, which sets both; or read a frozen copy with dw_api_fetch or dw_use.{p_end}"
        }
        error 459
    }

    return local dw_mode "$dw_mode"
    if `"`context'"' != "" return local context `"`context'"'

end
