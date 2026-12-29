*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_swap_root -- the same place below another root.
*
*   _dw_swap_root "<path>" "<from>" ["<to>"]
*
* Internal. The one rule for "is this path inside that folder", used
* wherever a path is moved from one root to another (the sandbox, the
* deposit, Z:); .dw_rel_under() and .dw_swap_root() in R, _rel_under() and
* _swap_root() in Python. Whole folder names must match, so
* .../deposit-old is not inside .../deposit. The paths go through
* _dw_normpath, so slashes, a trailing slash and (on Windows) letter case do
* not matter. None of them has to exist.
*
* Returns r(under) (1 when the path is <from> or inside it), r(rel) (the
* part below <from>, empty at the root itself), r(path) (the place below
* <to>; empty when the path is not inside <from> or <to> is not given) and
* r(same_root) (1 when <from> and <to> are the same folder).

cap program drop _dw_swap_root
program define _dw_swap_root, rclass
    args path from to
    return scalar under = 0
    return scalar same_root = 0
    return local rel ""
    return local path ""
    if `"`path'"' == "" | strtrim(`"`from'"') == "" exit
    _dw_normpath `"`from'"'
    local fn `"`r(path)'"'
    if strtrim(`"`to'"') != "" {
        _dw_normpath `"`to'"'
        return scalar same_root = `"`r(path)'"' == `"`fn'"'
    }
    _dw_normpath `"`path'"'
    local pn `"`r(path)'"'
    * A drive root (Z:/) already ends in a slash.
    local stem = cond(substr(`"`fn'"', -1, 1) == "/", `"`fn'"', `"`fn'/"')
    if `"`pn'"' != `"`fn'"' & substr(`"`pn'"', 1, length(`"`stem'"')) != `"`stem'"' exit
    return scalar under = 1
    local rel ""
    if `"`pn'"' != `"`fn'"' {
        _dw_normpath `"`path'"', keepcase
        local rel = substr(`"`r(path)'"', length(`"`stem'"') + 1, .)
    }
    return local rel `"`rel'"'
    if strtrim(`"`to'"') == "" exit
    _dw_normpath `"`to'"', keepcase
    local out `"`r(path)'"'
    if `"`rel'"' != "" & substr(`"`out'"', -1, 1) != "/" local out `"`out'/"'
    return local path `"`out'`rel'"'
end
