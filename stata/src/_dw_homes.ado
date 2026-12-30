*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_homes -- where each folder's original is kept: the places block of cso_project.yml.
*
* Internal (from v0.23.0). default and the folders under raw/ and wrk/ name a
* home: repo, teams or z. repo_raw and repo_wrk are the repository's own
* folders, from its root. A mistake stops (459): read as something else, it
* would send data to the wrong place. R (.dw_check_places) and Python
* (_check_places) apply the same rules.
*
*   _dw_homes using <cso_project.yml> [, name(<raw/... or wrk/...>)]
*
* Stata has no YAML reader, so the block must have one -folder: home- per
* line, indented, as the template shows; any other form stops.
*
* Returns r(set) (0 when the file has no places block), r(default),
* r(repo_raw), r(repo_wrk) and, with name(), r(home): the home of that file.
* The longest folder that holds it decides, else default. Upper and lower
* case count as the same, as on Teams and Z:.

cap program drop _dw_homes
program define _dw_homes, rclass
    version 16
    syntax using/ [, NAME(string)]
    local bad ""
    local fix ""
    mata: _dwho_read(st_local("using"), st_local("name"))
    if `"`bad'"' != "" {
        noi di as error `"{phang}[cso_toolkit.places] `using': `bad'{p_end}"'
        noi di as error `"{phang}  Fix: `fix'{p_end}"'
        exit 459
    }
    return local home "`home'"
    return local repo_wrk `"`repo_wrk'"'
    return local repo_raw `"`repo_raw'"'
    return local default "`default'"
    return scalar set = `set'
end

mata:
mata set matastrict on
void _dwho_bad(string scalar what, string scalar fix)
{
    st_local("bad", what)
    st_local("fix", fix)
}

// a scalar: its comment and one pair of quotes off
string scalar _dwho_scalar(string scalar v0)
{
    string scalar v, q
    real scalar p
    v = strtrim(subinstr(v0, char(9), " "))
    q = substr(v, 1, 1)
    if (q == char(34) | q == char(39)) {
        p = strpos(substr(v, 2, .), q)
        if (p) return(substr(v, 2, p - 1))
    }
    if (q == "#") return("")
    p = strpos(v, " #")
    return(p ? strtrim(substr(v, 1, p - 1)) : v)
}

string scalar _dwho_noslash(string scalar v0)
{
    string scalar v
    v = subinstr(v0, "\", "/")
    while (substr(v, -1, 1) == "/") v = substr(v, 1, strlen(v) - 1)
    return(v)
}

real scalar _dwho_updir(string scalar v) return(strpos("/" + v + "/", "/../") > 0)

void _dwho_read(string scalar file, string scalar name)
{
    string colvector L, K, V, F, H
    string scalar ln, s, k, v, shape, rawk
    real scalar i, c, in, indent, d, best

    shape = "write one folder per line, indented, as templates/cso_project.yml shows."
    st_local("set", "0"); st_local("home", ""); st_local("default", "")
    st_local("repo_raw", ""); st_local("repo_wrk", "")
    L = cat(file)
    K = V = J(0, 1, "")
    in = 0; indent = 0
    for (i = 1; i <= rows(L); i++) {
        ln = subinstr(L[i], char(13), "")
        s = strtrim(subinstr(ln, char(9), " "))
        if (s == "" | substr(s, 1, 1) == "#") continue
        if (substr(ln, 1, 1) != " " & substr(ln, 1, 1) != char(9)) {
            in = 0
            c = strpos(ln, ":")
            if (c == 0) continue
            if (_dwho_scalar(substr(ln, 1, c - 1)) != "places") continue
            v = _dwho_scalar(substr(ln, c + 1, .))
            if (v == "~" | v == "null") continue
            if (v != "") {
                _dwho_bad("-places- must be a list of folder: home lines.", shape)
                return
            }
            in = 1
            continue
        }
        if (!in) continue
        d = strlen(ln) - strlen(strltrim(ln))
        if (indent == 0) indent = d
        c = strpos(s, ": ")
        if (c == 0 & substr(s, -1, 1) == ":") c = strlen(s)
        if (c == 0 | d != indent | substr(s, 1, 2) == "- ") {
            _dwho_bad("-places- must be a list of folder: home lines.", shape)
            return
        }
        K = K \ _dwho_scalar(substr(s, 1, c - 1))
        V = V \ _dwho_scalar(substr(s, c + 1, .))
    }
    if (rows(K) == 0) return

    F = ("default" \ "repo_raw" \ "repo_wrk")
    H = J(3, 1, "")
    for (i = 1; i <= 3; i++) {
        c = sum(K :== F[i])
        if (c > 1) {
            _dwho_bad("-" + F[i] + "- is there twice.", "keep one line for each folder.")
            return
        }
        if (c) H[i] = select(V, K :== F[i])[1]
        if (H[i] == "") {
            _dwho_bad("-places- has no -" + F[i] + "-.", "add the line; templates/cso_project.yml has an example.")
            return
        }
    }
    for (i = 2; i <= 3; i++) {
        v = subinstr(H[i], "\", "/")
        while (substr(v, 1, 2) == "./") v = substr(v, 3, .)
        v = _dwho_noslash(v)
        if (v == "" | v == "." | regexm(v, "^(/|~|[A-Za-z]:)") | _dwho_updir(v)) {
            _dwho_bad("-" + F[i] + ": " + H[i] + "- is not a folder inside the repository.",
                "give the path from the repository's root, such as 01_dw_prep/011_rawdata.")
            return
        }
        H[i] = v
    }
    k = ustrlower(H[2]) + "/"
    v = ustrlower(H[3]) + "/"
    if (substr(k, 1, strlen(v)) == v | substr(v, 1, strlen(k)) == k) {
        _dwho_bad("-repo_raw- and -repo_wrk- are the same folder, or one is inside the other.",
            "give the raw and the working data a folder each.")
        return
    }
    st_local("default", H[1]); st_local("repo_raw", H[2]); st_local("repo_wrk", H[3])

    F = J(0, 1, "")
    s = ""
    best = 0
    for (i = 1; i <= rows(K); i++) {
        if (K[i] == "repo_raw" | K[i] == "repo_wrk") continue
        if (!anyof(("repo", "teams", "z"), V[i])) {
            _dwho_bad("-" + K[i] + ": " + V[i] + "- is not a home.", "use repo, teams or z.")
            return
        }
    }
    for (i = 1; i <= rows(K); i++) {
        if (anyof(("repo_raw", "repo_wrk", "default"), K[i])) continue
        rawk = _dwho_noslash(K[i])
        if (!regexm(rawk, "^(raw|wrk)/[^/]") | _dwho_updir(rawk)) {
            _dwho_bad("-" + rawk + "- is not a folder of the raw or the working data.",
                "start it with raw/ or wrk/, such as raw/surveys.")
            return
        }
        k = ustrlower(rawk)
        if (anyof(F, k)) {
            _dwho_bad("-" + rawk + "- is there twice.", "keep one line for each folder.")
            return
        }
        F = F \ k
        if (substr(ustrlower(name) + "/", 1, strlen(k) + 1) == k + "/" & strlen(k) > best) {
            best = strlen(k)
            s = V[i]
        }
    }
    st_local("set", "1")
    if (name != "") st_local("home", s != "" ? s : H[1])
}
end
