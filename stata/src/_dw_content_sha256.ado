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
* a workbook, or has a part whose name dw_unzip would refuse: unpacked, it would
* be saved somewhere else.

cap program drop _dw_content_sha256
program define _dw_content_sha256, rclass
    version 16
    syntax using/
    return local sha256 ""
    local here `"`c(pwd)'"'
    tempfile stem
    local src = subinstr(`"`using'"', "\", "/", .)
    if !regexm(`"`src'"', "^(/|[A-Za-z]:|~)") local src = subinstr(`"`here'"', "\", "/", .) + "/" + `"`src'"'
    capture confirm file `"`src'"'
    if _rc exit
    mata: st_local("good", strofreal(_dwcs_good(st_local("src"))))
    if !`good' exit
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
// Whether the names in the zip file can be used: the rule of dw_unzip. The
// names are read from the list at the end of the file, before anything is
// unpacked, and without Java, which Stata 16 lacks. 0 also when there is none.
real scalar _dwcs_good(string scalar file)
{
    real scalar fh, size, from, i, p, k, at, len
    string scalar s, n
    string colvector low
    fh = fopen(file, "r")
    fseek(fh, 0, 1)
    size = ftell(fh)
    from = max((0, size - 65557))
    fseek(fh, from, -1)
    s = _dwcs_read(fh, size - from)
    p = strrpos(s, "PK" + char(5) + char(6))
    if (p == 0 | strlen(s) - p < 21) {
        fclose(fh)
        return(0)
    }
    k = _dwcs_num(s, p + 10, 2)
    len = _dwcs_num(s, p + 12, 4)
    at = _dwcs_num(s, p + 16, 4)
    if (k == 0 | k == 65535 | at + len > size) {
        fclose(fh)
        return(0)
    }
    fseek(fh, at, -1)
    s = _dwcs_read(fh, len)
    fclose(fh)
    low = J(k, 1, "")
    p = 1
    for (i = 1; i <= k; i++) {
        if (substr(s, p, 4) != "PK" + char(1) + char(2)) return(0)
        len = _dwcs_num(s, p + 28, 2)
        n = subinstr(substr(s, p + 46, len), char(92), "/")
        if (substr(n, -1, 1) == "/") n = substr(n, 1, strlen(n) - 1)
        if (ustrregexm(n, "^([A-Za-z]:|/|~)|(^|/)([.][.]?)?(/|$)|[:*?" + char(34) + "<>|]")) return(0)
        if (ustrregexm(ustrlower(n), "(^|/)_superseded(/|$)|[.]provenance[.]json$|(^|/)unzip_manifest[.]json$")) return(0)
        low[i] = ustrlower(n)
        p = p + 46 + len + _dwcs_num(s, p + 30, 2) + _dwcs_num(s, p + 32, 2)
    }
    return(rows(uniqrows(low)) == k)
}
// so many bytes of an open file
string scalar _dwcs_read(real scalar fh, real scalar bytes)
{
    string scalar s
    string matrix x
    s = ""
    while (strlen(s) < bytes) {
        x = fread(fh, bytes - strlen(s))
        if (x == J(0, 0, "")) break
        s = s + x
    }
    return(s)
}
// a number of so many bytes, the smallest first
real scalar _dwcs_num(string scalar s, real scalar p, real scalar bytes)
{
    real scalar i, x
    x = 0
    for (i = bytes; i >= 1; i--) x = x * 256 + ascii(substr(s, p + i - 1, 1))
    return(x)
}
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
