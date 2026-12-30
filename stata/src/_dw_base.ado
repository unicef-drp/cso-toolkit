*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_base -- what this clone last read or saved of a file, and what follows from it.
*
* Internal (from v0.23.0), for a project whose cso_project.yml sets places.
* The base decides; dates never do. R (.dw_base_decide, .dw_base_key,
* .dw_base_get, .dw_base_set) and Python (_base_decide and the others) apply
* the same rules; shared table: conformance/fixtures/places_decisions.csv
* (parity case places_base).
*
*   _dw_base decide [, base(<key>) local(<key>) deposit(<key>) cutoff]
*       r(read): local, local_warn, copy, copy_keep (the local file is kept
*       first), stop_unread, stop_both or none; r(save): save, stop_unread,
*       stop_theirs, stop_both or stop_cut_off. An empty key: no such file.
*       cutoff: the deposit cannot be reached.
*   _dw_base key using <file> [, once]
*       r(key): the file's SHA-256, or for an Excel workbook that of its
*       contents, since SharePoint rewrites the rest. Empty: no file.
*       once: a read takes the SHA-256 this session calculated, when the
*       file's size and time are the same (_dw_read_keep sha).
*   _dw_base get, root(<repository>) name(<raw/... or wrk/...>)
*       r(key): the base, from .dw_base/<name>.sha256. One that cannot be
*       read counts as none: a save then stops instead of replacing.
*   _dw_base set, root(<repository>) name(<...>) key(<key>)

cap program drop _dw_base
program define _dw_base, rclass
    version 16
    gettoken what 0 : 0, parse(" ,")
    if "`what'" == "decide" {
        syntax [, BASE(string) LOCAL(string) DEPOSIT(string) CUTOFF]
        local here = "`local'" != ""
        if "`cutoff'" != "" {
            return local read = cond(`here', "local_warn", "none")
            return local save "stop_cut_off"
            exit
        }
        if `here' & "`local'" == "`deposit'" {
            return local read "local"
            return local save "save"
            exit
        }
        local mine = `here' & "`local'" != "`base'"
        local theirs = "`deposit'" != "`base'"
        if "`deposit'" == "" return local read = cond(`here', "local_warn", "none")
        else if !`here' return local read "copy"
        else if "`base'" == "" return local read "stop_unread"
        else if `mine' & `theirs' return local read "stop_both"
        else return local read = cond(`theirs', "copy_keep", "local_warn")
        if !`theirs' return local save "save"
        else if "`base'" == "" return local save "stop_unread"
        else return local save = cond(`mine', "stop_both", "stop_theirs")
        exit
    }
    if "`what'" == "key" {
        syntax using/ [, ONCE]
        return local key ""
        * A file that another program holds is there, and -confirm- says it is
        * not: the folder's list tells.
        capture confirm file `"`using'"'
        if _rc {
            mata: st_local("there", strofreal(_dwba_listed(st_local("using"))))
            if !`there' exit
        }
        local key ""
        if ustrregexm(`"`using'"', "[.]xls[xm]$", 1) {
            capture quietly _dw_content_sha256 using `"`using'"'
            if _rc == 1 exit 1
            if !_rc local key "`r(sha256)'"
        }
        if "`key'" == "" {
            if "`once'" == "" capture quietly _dw_sha256 using `"`using'"'
            else capture quietly _dw_read_keep sha `"`using'"'
            if _rc == 1 exit 1
            if !_rc local key "`r(sha256)'"
        }
        if "`key'" == "" {
            noi di as error `"{phang}[cso_toolkit.places] `using' cannot be read, so it cannot be compared.{p_end}"'
            noi di as error `"{phang}  Fix: close it in other programs, and run again.{p_end}"'
            exit 603
        }
        return local key = lower("`key'")
        exit
    }
    if "`what'" == "get" {
        syntax , ROOT(string) NAME(string)
        mata: st_local("key", _dwba_get(st_local("root") + "/.dw_base/" + st_local("name") + ".sha256"))
        return local key "`key'"
        exit
    }
    if "`what'" == "set" {
        syntax , ROOT(string) NAME(string) KEY(string)
        local f `"`root'/.dw_base/`name'.sha256"'
        mata: st_local("dir", pathgetparent(st_local("f")))
        capture _dw_files mkdir `"`dir'"'
        mata: st_local("ok", strofreal(_dwba_put(st_local("f"), st_local("key"))))
        if !`ok' {
            noi di as error `"{phang}[cso_toolkit.places] `f' cannot be written.{p_end}"'
            noi di as error `"{phang}  Fix: check that the repository's folder can be written to, and run again.{p_end}"'
            exit 603
        }
        exit
    }
    di as error "_dw_base: unknown subcommand `what'"
    exit 198
end

mata:
mata set matastrict on
real scalar _dwba_listed(string scalar f)
{
    string scalar g, d
    real scalar p
    g = subinstr(f, "\", "/", .)
    if (!(p = strrpos(g, "/"))) return(0)
    d = substr(g, 1, p - 1)
    if (!direxists(d)) return(0)
    return(rows(dir(d, "files", substr(g, p + 1, .))) > 0)
}

string scalar _dwba_get(string scalar f)
{
    real scalar fh
    string scalar x
    if (!fileexists(f)) return("")
    fh = _fopen(f, "r")
    if (fh < 0) return("")
    x = fget(fh)
    fclose(fh)
    if (rows(x) == 0) return("")
    x = strtrim(subinstr(x, char(13), ""))
    return(regexm(x, "^[0-9a-f]+$") & strlen(x) == 64 ? x : "")
}

// Written over in place: Stata has no rename that replaces. One cut short is
// not 64 digits, so it reads as no base.
real scalar _dwba_put(string scalar f, string scalar key)
{
    real scalar fh
    if (fileexists(f)) if (_unlink(f)) return(0)
    fh = _fopen(f, "w")
    if (fh < 0) return(0)
    fwrite(fh, key + char(10))
    fclose(fh)
    return(1)
}
end
