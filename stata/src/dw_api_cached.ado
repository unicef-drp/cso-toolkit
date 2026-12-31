*! version 2.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_api_cached -- removed in v0.21.0; use dw_api_fetch.
*
* dw_api_fetch <api>, fetchkey(<key>) reads the frozen copy, and in a
* reviewer session it never calls the API. This file only says so, as the
* stub in R and the error in Python do (conformance/removed_names.json).

cap program drop dw_api_cached
program define   dw_api_cached
    version 16
    syntax [anything(everything)] [, * ]
    noi di as error "{phang}[cso_toolkit.dw_api_cached] dw_api_cached was removed in v0.21.0; use dw_api_fetch.{p_end}"
    noi di as error "{phang}  Fix: write dw_api_fetch <api>, fetchkey(<key>): it reads the frozen copy, and in a reviewer session it never calls the API.{p_end}"
    exit 199
end
