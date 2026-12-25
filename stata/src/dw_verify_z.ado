*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_verify_z -- does a Teams file match its Z: copy?
*
*   dw_verify_z "<path>" [, compare(size|sha256)]
*
* Stata's dw_verify_z() (r/R/dw_io.R, python/src/dw_io.py). The Z: copy of
* a file under $teamsFolderCanonical is the same subpath under $dwZDrive,
* when $dw_z_available is set (1 or TRUE). compare(size), the default,
* compares the two files' sizes; compare(sha256) their SHA-256 (_dw_sha256:
* the operating system's hasher, Java or Mata). It never stops on a
* mismatch: the caller acts on r(status), one of
*   no_z_mirror        the path is not under the Teams deposit, or Z: is
*                      not available
*   z_missing          the Z: copy does not exist
*   match_size, size_mismatch, match_sha256, sha256_mismatch
*   verify_unavailable a file could not be hashed
* An unknown compare() stops with the envelope.
*
* Returns r(status), r(path), r(z_path) and, by comparison, r(primary_size)
* and r(z_size), or r(primary_sha) and r(z_sha).

cap program drop dw_verify_z
program define   dw_verify_z, rclass
    syntax [anything(name=p everything)] [, COMPare(string)]
    local p `p'
    if `"`p'"' == "" {
        noi di as error "{phang}[cso_toolkit.dw_verify_z] No path given.{p_end}"
        noi di as error `"{phang}  Fix: dw_verify_z "<path>" [, compare(size|sha256)].{p_end}"'
        error 198
    }
    if `"`compare'"' == "" local compare "size"
    if !inlist(`"`compare'"', "size", "sha256") {
        noi di as error `"{phang}[cso_toolkit.dw_verify_z] Unknown compare("`compare'").{p_end}"'
        noi di as error "{phang}  Fix: compare(size), the default, or compare(sha256).{p_end}"
        error 198
    }
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    * The Z: copy: the path's subpath under the Teams root, put under Z:.
    * Compared in _dw_normpath's form (case-folded on Windows), built from
    * the -keepcase- form.
    local z_path ""
    local avail = inlist(lower("$dw_z_available"), "1", "true", "yes")
    if `avail' & `"$teamsFolderCanonical"' != "" & `"$dwZDrive"' != "" {
        _dw_normpath `"$teamsFolderCanonical"'
        local tn `"`r(path)'"'
        _dw_normpath `"`p'"'
        local pn `"`r(path)'"'
        if strpos(`"`pn'/"', `"`tn'/"') == 1 & `"`pn'"' != `"`tn'"' {
            _dw_normpath `"`p'"', keepcase
            local rel = substr(`"`r(path)'"', length(`"`tn'"') + 2, .)
            _dw_normpath `"$dwZDrive"', keepcase
            local z_path `"`r(path)'/`rel'"'
        }
    }
    if `verbose' noi di as txt `"{pstd}dw_verify_z: checking the Z: copy (`compare') of `p'{p_end}"'
    if "$dw_debug" == "1" noi di as txt `"{pstd}dw_verify_z: z_path=`z_path'{p_end}"'
    local status ""
    local ps ""
    local zs ""
    local psha ""
    local zsha ""
    if `"`z_path'"' == "" local status "no_z_mirror"
    else {
        capture confirm file `"`z_path'"'
        if _rc local status "z_missing"
    }
    if "`status'" == "" & "`compare'" == "size" {
        quietly checksum `"`p'"'
        local ps = r(filelen)
        quietly checksum `"`z_path'"'
        local zs = r(filelen)
        local status = cond(`ps' == `zs', "match_size", "size_mismatch")
    }
    else if "`status'" == "" {
        quietly _dw_sha256 using `"`p'"'
        local psha "`r(sha256)'"
        quietly _dw_sha256 using `"`z_path'"'
        local zsha "`r(sha256)'"
        if "`psha'" == "" | "`zsha'" == "" local status "verify_unavailable"
        else local status = cond("`psha'" == "`zsha'", "match_sha256", "sha256_mismatch")
    }
    if `verbose' noi di as txt `"{pstd}dw_verify_z: `status'{p_end}"'
    return local status "`status'"
    return local path `"`p'"'
    return local z_path `"`z_path'"'
    if "`ps'" != "" {
        return scalar primary_size = `ps'
        return scalar z_size = `zs'
    }
    if "`psha'`zsha'" != "" {
        return local primary_sha "`psha'"
        return local z_sha "`zsha'"
    }
    if "`status'" == "verify_unavailable" {
        return local reason "a file could not be hashed (no hasher, no Java, and too large for Mata)"
    }
end
