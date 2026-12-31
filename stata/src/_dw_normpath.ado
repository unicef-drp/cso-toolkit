*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo
*! v1.0: moved out of dw_save.ado (_dwsave_normpath), so dw_is_canonical
*!       and dw_verify_z share it; -keepcase- added

* _dw_normpath -- an absolute path in one form, for comparing paths.
*
*   _dw_normpath "<path>" [, keepcase]
*
* Forward slashes; a relative path read from the working folder; "." and
* ".." resolved; no trailing slash; lower case on Windows, where paths
* ignore case, unless -keepcase-. A drive (C:) or UNC (//server) prefix is
* kept. Returns r(path).

cap program drop _dw_normpath
program define   _dw_normpath, rclass
    syntax anything(name=p everything) [, keepcase]
    * One level of quotes off, if the caller quoted the path.
    local p `p'
    local p = subinstr(`"`p'"', "\", "/", .)
    if !(substr(`"`p'"', 1, 1) == "/" | substr(`"`p'"', 2, 1) == ":") {
        local p = subinstr(c(pwd), "\", "/", .) + "/" + `"`p'"'
    }
    if substr(`"`p'"', 1, 2) == "//" {
        local pre "//"
        local p = substr(`"`p'"', 3, .)
    }
    else if substr(`"`p'"', 2, 1) == ":" {
        local pre = substr(`"`p'"', 1, 2) + "/"
        local p = substr(`"`p'"', 3, .)
    }
    else local pre "/"
    local n 0
    while `"`p'"' != "" {
        local k = strpos(`"`p'"', "/")
        if `k' == 0 {
            local seg `"`p'"'
            local p ""
        }
        else {
            local seg = substr(`"`p'"', 1, `k' - 1)
            local p = substr(`"`p'"', `k' + 1, .)
        }
        if `"`seg'"' == "" | `"`seg'"' == "." continue
        if `"`seg'"' == ".." {
            if `n' > 0 local --n
            continue
        }
        local ++n
        local s`n' `"`seg'"'
    }
    local out `"`pre'"'
    forvalues i = 1/`n' {
        local out = cond(`i' == 1, `"`out'`s`i''"', `"`out'/`s`i''"')
    }
    if "`c(os)'" == "Windows" & "`keepcase'" == "" local out = lower(`"`out'"')
    return local path `"`out'"'
end
