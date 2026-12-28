*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_files -- list a folder's files and subfolders recursively; a file's size.
*
* Internal (E2: dw_fetch_inputs, dw_check_deposit, dw_stage). Stata's
* -dir- and extended macro functions do not recurse, so this walks the tree
* in Mata.
*
*   _dw_files list <folder> [, pattern(<regex>)]
*       r(files): the files under <folder>, relative, '/'-separated, sorted;
*       a name with spaces in double quotes. pattern() is matched on the file
*       name (ustrregexm), as R's list.files(pattern =) and Python's re.search
*       on the name. A folder placeholder (.gitkeep) and an interrupted fetch
*       (*.dw_fetch.tmp) are never listed. r(n): how many. A folder that does
*       not exist lists nothing.
*   _dw_files dirs <folder>
*       r(dirs): the subfolders, relative, sorted; r(n).
*   _dw_files size <file>
*       r(size): the size in bytes (missing when the file does not exist).
*   _dw_files mtime <file>
*       r(mtime): the file's modification time in local time with the
*       offset, YYYY-MM-DDTHH:MM:SS+HHMM, as R's format(file.mtime(),
*       "%Y-%m-%dT%H:%M:%S%z") and Python's give it (Java, Stata 17 and
*       later; empty otherwise).
*   _dw_files mkdir <folder>
*       creates <folder> and every missing parent (as R's dir.create(...,
*       recursive = TRUE)); no error when it exists.

cap program drop _dw_files
program define _dw_files, rclass
    version 16
    gettoken sub 0 : 0
    if "`sub'" == "list" {
        syntax anything(name=folder) [, PATtern(string asis)]
        local folder `folder'
        local pattern `pattern'
        mata: _dw_files_publish(st_local("folder"), st_local("pattern"), 1)
        return local files `"`macval(__out)'"'
        return scalar n = `__n'
    }
    else if "`sub'" == "dirs" {
        syntax anything(name=folder)
        local folder `folder'
        mata: _dw_files_publish(st_local("folder"), "", 0)
        return local dirs `"`macval(__out)'"'
        return scalar n = `__n'
    }
    else if "`sub'" == "size" {
        syntax anything(name=file)
        local file `file'
        mata: st_local("__size", strofreal(_dw_files_size(st_local("file")), "%20.0f"))
        return scalar size = `__size'
    }
    else if "`sub'" == "mtime" {
        syntax anything(name=file)
        local f `file'
        local mt ""
        if c(stata_version) >= 17 {
            * One line, no braces: Stata 16 must still read this file. The
            * path goes through sfi, never into the code.
            capture java: com.stata.sfi.Macro.setLocal("mt", java.time.ZonedDateTime.ofInstant(java.time.Instant.ofEpochMilli(new java.io.File(com.stata.sfi.Macro.getLocal("f")).lastModified()), java.time.ZoneId.systemDefault()).format(java.time.format.DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ssZ")));
            if _rc local mt ""
        }
        capture confirm file `"`f'"'
        if _rc local mt ""
        return local mtime "`mt'"
    }
    else if "`sub'" == "mkdir" {
        syntax anything(name=folder)
        local folder `folder'
        mata: _dw_files_mkdir(st_local("folder"))
    }
    else {
        di as error "_dw_files: unknown subcommand `sub' (list, dirs, size, mtime, mkdir)"
        error 198
    }
end

capture mata: mata drop _dw_files_walk()
capture mata: mata drop _dw_files_publish()
capture mata: mata drop _dw_files_size()
capture mata: mata drop _dw_files_mkdir()

mata:

/* The files (want_files 1) or subfolders (0) under root/rel, relative. */
string colvector _dw_files_walk(string scalar root, string scalar rel,
                                string scalar pattern, real scalar want_files)
{
    string colvector out, f, d
    string scalar here, r
    real scalar i
    here = (rel == "" ? root : root + "/" + rel)
    out = J(0, 1, "")
    f = dir(here, "files", "*", 0)
    if (want_files) {
        for (i = 1; i <= rows(f); i++) {
            r = (rel == "" ? f[i] : rel + "/" + f[i])
            if (f[i] == ".gitkeep" | ustrregexm(f[i], "\.dw_fetch\.tmp$")) continue
            if (pattern != "" && !ustrregexm(f[i], pattern)) continue
            out = out \ r
        }
    }
    d = dir(here, "dirs", "*", 0)
    for (i = 1; i <= rows(d); i++) {
        if (d[i] == "." | d[i] == "..") continue
        r = (rel == "" ? d[i] : rel + "/" + d[i])
        if (!want_files) out = out \ r
        out = out \ _dw_files_walk(root, r, pattern, want_files)
    }
    return(out)
}

void _dw_files_publish(string scalar folder, string scalar pattern, real scalar want_files)
{
    string colvector v
    string scalar s
    real scalar i
    folder = subinstr(folder, "\", "/", .)
    while (strlen(folder) > 1 & substr(folder, -1, 1) == "/") folder = substr(folder, 1, strlen(folder) - 1)
    v = (direxists(folder) ? _dw_files_walk(folder, "", pattern, want_files) : J(0, 1, ""))
    if (rows(v)) v = sort(v, 1)
    s = ""
    for (i = 1; i <= rows(v); i++) {
        s = s + (i > 1 ? " " : "") + (strpos(v[i], " ") ? char(34) + v[i] + char(34) : v[i])
    }
    st_local("__out", s)
    st_local("__n", strofreal(rows(v)))
}

void _dw_files_mkdir(string scalar folder)
{
    string rowvector parts
    string scalar cur
    real scalar i, start
    folder = subinstr(folder, "\", "/", .)
    if (direxists(folder)) return
    parts = tokens(folder, "/")
    parts = select(parts, parts :!= "/")
    cur = ""
    start = 1
    /* keep a leading "/" (Unix root) or "//server" (UNC) */
    if (substr(folder, 1, 2) == "//") cur = "//"
    else if (substr(folder, 1, 1) == "/") cur = "/"
    for (i = start; i <= cols(parts); i++) {
        cur = cur + (cur == "" | cur == "/" | cur == "//" ? "" : "/") + parts[i]
        if (!direxists(cur)) {
            if (_mkdir(cur) != 0 & !direxists(cur)) {
                errprintf("_dw_files: could not create %s\n", cur)
                exit(693)
            }
        }
    }
}

real scalar _dw_files_size(string scalar f)
{
    real scalar fh, n
    if (!fileexists(f)) return(.)
    fh = fopen(f, "r")
    fseek(fh, 0, 1)
    n = ftell(fh)
    fclose(fh)
    return(n)
}

end
