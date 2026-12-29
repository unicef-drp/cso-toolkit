*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_written_with -- what wrote a file: the written_with field of every
* sidecar (#600), as R and Python write it. Internal.
*
*   _dw_written_with <macname>
*
* Puts the JSON object in the caller's local macro <macname>:
*   {"language": "Stata", "version": "17", "toolkit": "0.21.0"}

cap program drop _dw_written_with
program define   _dw_written_with
    version 16
    syntax name(name=target)
    local sv = strofreal(c(stata_version))
    quietly dw_toolkit_version
    c_local `target' `"{"language": "Stata", "version": "`sv'", "toolkit": "`r(version)'"}"'
end
