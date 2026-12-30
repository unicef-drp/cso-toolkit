*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_content_sha256 -- SHA-256 of what an Excel workbook says, without its packaging.
*
* Internal (issue 679). SharePoint rewrites a workbook that is uploaded: it
* adds properties of the library and changes the lists of parts, so the file's
* SHA-256 changes and its sheets do not. This checksum is taken over the parts
* under xl/ (sheets, shared texts, styles, the workbook) without the .rels
* files, in the order of their names: for each, its name, its length and its
* bytes. R (.dw_content_sha256) and Python (_content_sha256) agree.
*
*   _dw_content_sha256 using <file>
*
* Returns r(sha256): 64 lower-case hex digits, or empty for a file that is not
* a workbook.

cap program drop _dw_content_sha256
program define _dw_content_sha256, rclass
    version 16
    syntax using/
    return local sha256 ""
    local here `"`c(pwd)'"'
    tempfile stem
    local src = subinstr(`"`using'"', "\", "/", .)
    if !regexm(`"`src'"', "^(/|[A-Za-z]:|~)") local src = subinstr(`"`here'"', "\", "/", .) + "/" + `"`src'"'
    local dir = subinstr("`stem'", "\", "/", .) + "_x"
    local all "`dir'.bin"
    local ok 0
    nobreak {
        capture noisily break {
            quietly _dw_files mkdir "`dir'"
            quietly copy `"`src'"' "`dir'.zip", replace
            quietly cd "`dir'"
            capture quietly unzipfile "`dir'.zip", replace
            local rc = _rc
            quietly cd `"`here'"'
            if !`rc' {
                mata: st_local("there", strofreal(fileexists(st_local("dir") + "/xl/workbook.xml")))
                if `there' {
                    quietly _dw_files list "`dir'/xl"
                    local files `"`r(files)'"'
                    mata: _dwcs_join(st_local("dir"), tokens(st_local("files")), st_local("all"))
                    quietly _dw_sha256 using "`all'"
                    local ok 1
                    return local sha256 "`r(sha256)'"
                }
            }
        }
        local rc = _rc
        quietly cd `"`here'"'
        capture mata: _dwcs_drop(st_local("dir"))
        capture erase "`dir'.zip"
        capture erase "`all'"
    }
    if `rc' == 1 exit 1
end

mata:
mata set matastrict on
// name, length and bytes of each part, in the order of the names
void _dwcs_join(string scalar dir, string rowvector files, string scalar out)
{
    string colvector n
    string matrix x
    string scalar b
    real scalar i, fh, fo, size

    n = sort("xl/" :+ files', 1)
    if (fileexists(out)) unlink(out)
    fo = fopen(out, "w")
    for (i = 1; i <= rows(n); i++) {
        if (substr(n[i], -5, 5) == ".rels") continue
        fh = fopen(dir + "/" + n[i], "r")
        fseek(fh, 0, 1)
        size = ftell(fh)
        fseek(fh, 0, -1)
        fwrite(fo, n[i] + char(10) + strofreal(size, "%18.0f") + char(10))
        while ((x = fread(fh, 1048576)) != J(0, 0, "")) {
            b = x
            fwrite(fo, b)
        }
        fclose(fh)
    }
    fclose(fo)
}
// a folder made here, and what is in it
void _dwcs_drop(string scalar dir)
{
    string colvector f
    real scalar i

    f = dir(dir, "files", "*", 1)
    for (i = 1; i <= rows(f); i++) unlink(f[i])
    f = dir(dir, "dirs", "*", 1)
    for (i = 1; i <= rows(f); i++) _dwcs_drop(f[i])
    rmdir(dir)
}
end
