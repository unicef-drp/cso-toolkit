*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _cso_vendor -- the engine of the vendoring commands.
*
* Internal (parity phase E6). cso_toolkit_check, cso_toolkit_diff,
* cso_toolkit_pull, cso_toolkit_sync and cso_toolkit_update parse their
* options and call this program, which does the work in Mata. It mirrors
* r/R/cso_toolkit_sync.R and python/src/cso_toolkit_sync.py: the same
* statuses, actions, written bytes, manifest edits, messages and refusals.
*
*   _cso_vendor check  , [tag(<tag>) quiet(0|1)]
*   _cso_vendor diff   , [tag(<tag>) toolkitsource(<clone>)]
*   _cso_vendor pull   , [tag() toolkitsource() dryrun confirm(0|1) allowdowngrade]
*   _cso_vendor sync   , [tag() toolkitsource() dryrun confirm(0|1)]
*   _cso_vendor update , [tag() toolkitsource() dryrun add() branch() tests(<cmd>|none|default)]
*   _cso_vendor behind <pinned> <target>
*
* The manifest is <dwFunct>/.toolkit_manifest.yml, or
* <working folder>/00_functions/.toolkit_manifest.yml when $dwFunct is not
* set; when that folder has no manifest, its stata/ folder is tried (one
* folder per language). Upstream files come from a release tag, never a working tree: from
* the local clone toolkitsource() (or the CSO_TOOLKIT_ROOT environment
* variable) through git, without fetching or changing it; otherwise from a
* shallow clone of the tag from https://github.com/<source>.git into a
* temporary folder, deleted afterwards. Git runs through -shell- (it is
* already required by the R and Python siblings); the blobs of a release
* are read in one -git cat-file --batch- call. Every file is written with
* Mata's fwrite, so line endings are kept byte for byte.
*
* Stata is never interactive here, as Rscript is not: with confirm(1) a
* pull that would write a file stops before writing (the per-file prompt of
* R and Python is not offered). The latest upstream tag is read with
* -git ls-remote- only (R and Python try the gh CLI and the GitHub API
* first). Results are returned in r(); Mata leaves them in locals, which
* the program returns (r() set from Mata would be replaced when this rclass
* program returns).

cap program drop _cso_vendor
program define _cso_vendor, rclass
    version 16
    gettoken sub 0 : 0, parse(" ,")
    if "`sub'" == "behind" {
        gettoken p 0 : 0
        gettoken t 0 : 0
        local __p `"`p'"'
        local __t `"`t'"'
        mata: st_local("__b", strofreal(_csov_behind(st_local("__p"), st_local("__t"))))
        return scalar behind = `__b'
        exit
    }
    if !inlist("`sub'", "check", "diff", "pull", "sync", "update") {
        di as error `"{phang}[cso_toolkit._cso_vendor] Unknown subcommand "`sub'".{p_end}"'
        error 198
    }
    syntax [, TAG(string) TOOLKITsource(string) DRYrun CONFirm(integer 1) ///
        ALLOWdowngrade QUIet(integer 1) ADD(string) BRanch(string) TESTS(string asis)]

    * The session, read here and handed to Mata in locals.
    local __envroot : env CSO_TOOLKIT_ROOT
    _dw_current_user __user
    if `"`__user'"' == "" local __user "unknown"
    local __allowed = inlist(lower("$dw_apis_allowed"), "true", "1", "yes")
    if "$dw_apis_allowed" == "" local __allowed = ("$dw_mode" == "producer")
    local __verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local __debug = ("$dw_debug" == "1")
    local __funct `"$dwFunct"'
    local __today = string(date(c(current_date), "DMY"), "%tdCCYY-NN-DD")
    local __dry = ("`dryrun'" != "")
    local __down = ("`allowdowngrade'" != "")

    * The SHA-256 written in Mata lives in _dw_sha256.ado: load it once.
    capture mata: mata which _dw_sha_init()
    if _rc {
        quietly findfile _dw_sha256.ado
        quietly run `"`r(fn)'"'
    }

    local __cleanup ""
    local n_before = 0$DW_WARN_N
    capture noisily mata: _csov_main("`sub'")
    local rc = _rc
    if `"`__cleanup'"' != "" {
        if c(os) == "Windows" quietly shell rmdir /s /q "`__cleanup'"
        else quietly shell rm -rf "`__cleanup'"
    }
    if `rc' exit `rc'

    quietly dw_warnings, from(`n_before')
    return add
    foreach k of local __rm {
        return local `k' `"`macval(__m_`k')'"'
    }
    foreach k of local __rs {
        return scalar `k' = `__s_`k''
    }
end

capture mata: mata drop _csov_*()

mata:

// ---- text --------------------------------------------------------------

// Messages are written with @@ for a backquote: a backquote in this file
// would be read as the start of a Stata macro when the file loads.
string scalar _csov_t(string scalar s)
{
    return(subinstr(s, "@@", char(96)))
}

// Text safe to print as SMCL: braces drawn as characters.
string scalar _csov_esc(string scalar s)
{
    string scalar t
    t = subinstr(s, "{", char(1))
    t = subinstr(t, "}", "{c )-}")
    t = subinstr(t, char(1), "{c -(}")
    return(t)
}

// Every part of s between separators, empty parts kept (Python's split).
string rowvector _csov_split(string scalar s, string scalar sep)
{
    string rowvector out
    string scalar t
    real scalar i, L
    out = J(1, 0, "")
    t = s
    L = strlen(sep)
    while ((i = strpos(t, sep)) > 0) {
        out = out, substr(t, 1, i - 1)
        t = substr(t, i + L, .)
    }
    return((out, t))
}

string scalar _csov_join(string vector v, string scalar sep)
{
    string scalar out
    real scalar i
    out = ""
    for (i = 1; i <= length(v); i++) out = out + (i > 1 ? sep : "") + v[i]
    return(out)
}

// The lines of a text: CRLF and LF end a line; a final line end adds none.
string rowvector _csov_lines(string scalar s)
{
    string scalar t
    t = subinstr(s, char(13) + char(10), char(10))
    if (t == "") return(J(1, 0, ""))
    if (substr(t, -1, 1) == char(10)) t = substr(t, 1, strlen(t) - 1)
    return(_csov_split(t, char(10)))
}

// Lines as re.split(r"\r?\n") gives them, the empty part after a final
// line end dropped; ends says whether there was one.
string rowvector _csov_mlines(string scalar s, real scalar ends)
{
    string rowvector L
    L = _csov_split(subinstr(s, char(13) + char(10), char(10)), char(10))
    ends = (substr(s, -1, 1) == char(10))
    if (ends) L = (cols(L) > 1 ? L[1..cols(L) - 1] : J(1, 0, ""))
    return(L)
}

real scalar _csov_blank(string scalar s)
{
    return(ustrregexm(s, "^\s*$"))
}

string scalar _csov_q(string scalar s)
{
    return(char(34) + s + char(34))
}

string scalar _csov_strl(string vector v)
{
    // "a, b" or "none"
    return(length(v) ? _csov_join(v, ", ") : "none")
}

real scalar _csov_in(string scalar x, string vector v)
{
    real scalar i
    for (i = 1; i <= length(v); i++) if (v[i] == x) return(1)
    return(0)
}

string rowvector _csov_uniq(string vector v)
{
    string rowvector out
    real scalar i
    out = J(1, 0, "")
    for (i = 1; i <= length(v); i++) if (!_csov_in(v[i], out)) out = out, v[i]
    return(out)
}

string rowvector _csov_sorted(string vector v)
{
    if (length(v) == 0) return(J(1, 0, ""))
    return(sort(colshape(v, 1), 1)')
}

string rowvector _csov_tail(string rowvector v, real scalar n)
{
    if (cols(v) <= n) return(v)
    return(v[(cols(v) - n + 1)..cols(v)])
}

string scalar _csov_fname(string scalar fn)
{
    return("[cso_toolkit." + fn + "] ")
}

// ---- printing ------------------------------------------------------------

void _csov_say(string scalar s)
{
    string rowvector L
    real scalar i
    L = _csov_split(subinstr(s, char(13), ""), char(10))
    for (i = 1; i <= cols(L); i++) display("{txt}" + _csov_esc(L[i]))
}

// A stop that a script can act on (#602): _csov_fail() with a code, which goes
// after the message's [cso_toolkit.<command>] and to dw_warnings.
void _csov_stop(string scalar code, string scalar fn, string scalar msg, real scalar rc)
{
    string scalar body
    real scalar w, f
    body = substr(msg, strlen(_csov_fname(fn)) + 1, .)
    w = strpos(body, char(10) + "  Why: ")
    f = strpos(body, char(10) + "  Fix: ")
    st_local("w_what", _csov_t(subinstr(substr(body, 1, w - 1), char(10), " ")))
    st_local("w_why", _csov_t(substr(body, w + 8, f - w - 8)))
    st_local("w_fix", _csov_t(substr(body, f + 8, .)))
    stata("_dw_warn " + code + ", keeponly fn(" + fn + ") message(" + _csov_mac("w_what") + ") why(" + _csov_mac("w_why") +
        ") fix(" + _csov_mac("w_fix") + ")")
    _csov_fail(_csov_fname(fn) + code + ": " + body, rc)
}

void _csov_fail(string scalar msg, real scalar rc)
{
    string rowvector L
    real scalar i
    L = _csov_split(subinstr(_csov_t(msg), char(13), ""), char(10))
    for (i = 1; i <= cols(L); i++) display("{err}" + _csov_esc(L[i]))
    exit(rc)
}

// A local macro as a quoted argument, its text not expanded again.
string scalar _csov_mac(string scalar name)
{
    return(char(96) + char(34) + char(96) + "macval(" + name + ")" + char(39) + char(34) + char(39))
}

// A warning, or a note, with a code. Shown always, as in R and Python; a
// warning's text is also returned in r(warning) and r(warning#). In macros,
// and macval(): a text can hold a quote.
void _csov_warn(string scalar code, string scalar fn, string scalar what, string scalar why, string scalar fix)
{
    external string colvector _csov_W
    st_local("w_what", _csov_t(what))
    st_local("w_why", _csov_t(why))
    st_local("w_fix", _csov_t(fix))
    if (code != "SYNC_NEWER_RELEASE") {
        _csov_W = _csov_W \ ("[cso_toolkit." + fn + "] " + code + ": " + st_local("w_what") + char(10) +
            "  Why: " + st_local("w_why") + char(10) + "  Fix: " + st_local("w_fix"))
    }
    stata("_dw_warn " + code + ", fn(" + fn + ") message(" + _csov_mac("w_what") + ") why(" + _csov_mac("w_why") +
        ") fix(" + _csov_mac("w_fix") + ")")
}

void _csov_dbg(string scalar fn, real scalar debug, string scalar msg)
{
    if (debug) _csov_say("[cso_toolkit." + fn + ":debug] " + msg)
}

// ---- results --------------------------------------------------------------

void _csov_ret(string scalar name, string scalar value)
{
    external transmorphic _csov_R
    external string rowvector _csov_RN
    if (!_csov_in(name, _csov_RN)) _csov_RN = _csov_RN, name
    asarray(_csov_R, name, ("m", value))
}

void _csov_rets(string scalar name, real scalar value)
{
    external transmorphic _csov_R
    external string rowvector _csov_RN
    if (!_csov_in(name, _csov_RN)) _csov_RN = _csov_RN, name
    asarray(_csov_R, name, ("s", strofreal(value, "%21.0g")))
}

// A list as one macro: names separated by spaces, a name with a space in
// double quotes.
string scalar _csov_mlist(string vector v)
{
    string scalar out
    real scalar i
    out = ""
    for (i = 1; i <= length(v); i++) {
        out = out + (i > 1 ? " " : "") + (strpos(v[i], " ") ? _csov_q(v[i]) : v[i])
    }
    return(out)
}

void _csov_publish()
{
    external transmorphic _csov_R
    external string rowvector _csov_RN
    external string colvector _csov_W
    string rowvector rm, rs, v
    real scalar i
    if (rows(_csov_W)) {
        _csov_ret("warning", _csov_join(_csov_W, char(10)))
        _csov_rets("nwarnings", rows(_csov_W))
        for (i = 1; i <= rows(_csov_W); i++) _csov_ret("warning" + strofreal(i), _csov_W[i])
    }
    rm = J(1, 0, "")
    rs = J(1, 0, "")
    for (i = 1; i <= cols(_csov_RN); i++) {
        v = asarray(_csov_R, _csov_RN[i])
        if (v[1] == "m") {
            rm = rm, _csov_RN[i]
            st_local("__m_" + _csov_RN[i], v[2])
        }
        else {
            rs = rs, _csov_RN[i]
            st_local("__s_" + _csov_RN[i], v[2])
        }
    }
    st_local("__rm", _csov_join(rm, " "))
    st_local("__rs", _csov_join(rs, " "))
}

// ---- files ------------------------------------------------------------------

real scalar _csov_isfile(string scalar f)
{
    return(fileexists(f) & !direxists(f))
}

// The bytes of a file into s; 0 (s empty) when it cannot be read.
real scalar _csov_readf(string scalar f, string scalar s)
{
    real scalar fh
    string scalar b, buf
    s = ""
    if (!_csov_isfile(f)) return(0)
    fh = _fopen(f, "r")
    if (fh < 0) return(0)
    buf = ""
    while ((b = fread(fh, 1048576)) != J(0, 0, "")) buf = buf + b
    fclose(fh)
    s = buf
    return(1)
}

void _csov_writef(string scalar f, string scalar s)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    if (strlen(s)) fwrite(fh, s)
    fclose(fh)
}

void _csov_mkdirs(string scalar p)
{
    string rowvector parts
    string scalar acc
    real scalar i
    parts = _csov_split(p, "/")
    acc = ""
    for (i = 1; i <= cols(parts); i++) {
        acc = (i == 1 ? parts[1] : acc + "/" + parts[i])
        if (parts[i] == "" | (i == 1 & strpos(parts[1], ":"))) continue
        if (!direxists(acc)) (void) _mkdir(acc)
    }
}

string scalar _csov_parent(string scalar f)
{
    real scalar i
    i = strrpos(f, "/")
    return(i ? substr(f, 1, i - 1) : ".")
}

string scalar _csov_base(string scalar f)
{
    real scalar i
    string scalar t
    t = subinstr(f, char(92), "/")
    i = strrpos(t, "/")
    return(i ? substr(t, i + 1, .) : t)
}

// A temporary file in the same folder, then a copy over the target and the
// temporary file erased (Stata has no rename). Creates the folder when
// missing (a package file new upstream, in a new subfolder).
void _csov_atomic(string scalar s, string scalar dest)
{
    string scalar d, tmp
    d = _csov_parent(dest)
    if (!direxists(d)) _csov_mkdirs(d)
    tmp = d + "/." + _csov_base(dest) + ".cso_tmp"
    _csov_writef(tmp, s)
    stata("quietly copy " + _csov_q(tmp) + " " + _csov_q(dest) + ", replace")
    unlink(tmp)
}

// Every file under root (relative, '/'-separated), recursively.
string colvector _csov_walk(string scalar root, string scalar rel)
{
    string colvector F, D, out
    string scalar base
    real scalar i
    base = (rel == "" ? root : root + "/" + rel)
    F = dir(base, "files", "*")
    D = dir(base, "dirs", "*")
    out = J(0, 1, "")
    for (i = 1; i <= rows(F); i++) out = out \ (rel == "" ? F[i] : rel + "/" + F[i])
    for (i = 1; i <= rows(D); i++) {
        if (D[i] == "." | D[i] == "..") continue
        out = out \ _csov_walk(root, rel == "" ? D[i] : rel + "/" + D[i])
    }
    return(out)
}

string scalar _csov_tmpname()
{
    return(subinstr(st_tempfilename(), char(92), "/"))
}

// ---- the shell ----------------------------------------------------------------

// Run one command line: stdin from infile (when given), stdout to outfile,
// stderr to errfile. 1 when it succeeded, 0 when it failed, . when -shell-
// did not run.
real scalar _csov_run(string scalar cmd, string scalar infile, string scalar outfile,
                      string scalar errfile)
{
    string scalar st, c, s
    real scalar win, i
    st = _csov_tmpname()
    win = (c("os") == "Windows")
    c = (win ? "set GIT_TERMINAL_PROMPT=0&& " :
         "GIT_TERMINAL_PROMPT=0; export GIT_TERMINAL_PROMPT; ") + cmd
    if (infile != "") c = c + " <" + _csov_q(infile)
    c = c + " >" + _csov_q(outfile) + " 2>" + _csov_q(errfile)
    if (win) c = c + " && echo __OK__>" + _csov_q(st) + " || echo __FAIL__>" + _csov_q(st)
    else c = c + " && echo __OK__ >" + _csov_q(st) + " || echo __FAIL__ >" + _csov_q(st)
    // A shell that left no status file did not run: on Windows a shell
    // can fail to start now and then, so try twice more before giving up.
    for (i = 1; i <= 3; i++) {
        stata("quietly shell " + c)
        if (_csov_readf(st, s)) return(strpos(s, "__OK__") > 0)
    }
    return(.)
}

// git -C <dir> <args>: 1 on success, 0 on failure; stdout lines in lines.
real scalar _csov_git(string scalar dir, string scalar args, string rowvector lines)
{
    external string scalar _csov_fn
    string scalar out, err, s
    real scalar ok
    out = _csov_tmpname()
    err = _csov_tmpname()
    ok = _csov_run("git -C " + _csov_q(dir) + " " + args, "", out, err)
    if (ok == .) {
        _csov_fail(_csov_fname(_csov_fn) + "-shell- does not run in this session, so git cannot be called." +
            char(10) + "  Why: the vendoring commands read releases and the repository through git." +
            char(10) + "  Fix: run Stata where -shell- is allowed, or use R or Python for this step.", 459)
    }
    (void) _csov_readf(out, s)
    lines = _csov_lines(s)
    return(ok)
}

// The same, stderr kept (git's own message, for an error).
real scalar _csov_git2(string scalar dir, string scalar args, string rowvector lines,
                       string rowvector errlines)
{
    string scalar out, err, s
    real scalar ok
    out = _csov_tmpname()
    err = _csov_tmpname()
    ok = _csov_run("git" + (dir != "" ? " -C " + _csov_q(dir) : "") + " " + args, "", out, err)
    (void) _csov_readf(out, s)
    lines = _csov_lines(s)
    (void) _csov_readf(err, s)
    errlines = _csov_lines(s)
    return(ok == 1)
}

real scalar _csov_have_git()
{
    string rowvector L, E
    return(_csov_git2("", "--version", L, E))
}

// Whether a program is on the PATH.
real scalar _csov_which(string scalar prog)
{
    string scalar out, err
    out = _csov_tmpname()
    err = _csov_tmpname()
    if (c("os") == "Windows") return(_csov_run("where " + _csov_q(prog), "", out, err) == 1)
    return(_csov_run("command -v " + _csov_q(prog), "", out, err) == 1)
}

// ---- blobs ------------------------------------------------------------------------

// Read every "sha:path" of specs from the clone dir in one git call, into
// the cache: key dir|spec -> ("1", bytes) or ("0", "").
void _csov_prefetch(string scalar dir, string vector specs)
{
    external transmorphic _csov_B
    string rowvector need, H
    string scalar inf, out, err, b, head
    real scalar i, p, e, size, ok
    need = J(1, 0, "")
    for (i = 1; i <= length(specs); i++) {
        if (!asarray_contains(_csov_B, dir + "|" + specs[i]) & !_csov_in(specs[i], need)) {
            need = need, specs[i]
        }
    }
    if (!cols(need)) return
    inf = _csov_tmpname()
    out = _csov_tmpname()
    err = _csov_tmpname()
    _csov_writef(inf, _csov_join(need, char(10)) + char(10))
    ok = _csov_run("git -C " + _csov_q(dir) + " cat-file --batch", inf, out, err)
    (void) _csov_readf(out, b)
    p = 1
    for (i = 1; i <= cols(need); i++) {
        e = strpos(substr(b, p, .), char(10))
        if (ok != 1 | e == 0) {
            asarray(_csov_B, dir + "|" + need[i], ("0", ""))
            continue
        }
        head = substr(b, p, e - 1)
        p = p + e
        H = tokens(head)
        size = (cols(H) == 3 ? strtoreal(H[3]) : .)
        if (size < .) {
            asarray(_csov_B, dir + "|" + need[i], (H[2] == "blob" ? ("1", substr(b, p, size)) : ("0", "")))
            p = p + size + 1
        }
        else asarray(_csov_B, dir + "|" + need[i], ("0", ""))
    }
}

// The bytes of a file at a commit into s: 1, or 0 when absent.
real scalar _csov_blob(string scalar dir, string scalar sha, string scalar path, string scalar s)
{
    external transmorphic _csov_B
    string rowvector v
    _csov_prefetch(dir, (sha + ":" + path))
    v = asarray(_csov_B, dir + "|" + sha + ":" + path)
    s = v[2]
    return(v[1] == "1")
}

// ---- hashing -------------------------------------------------------------------------

// SHA-256 of bytes: Mata's (from _dw_sha256.ado) for a small text, the
// operating system's hasher (through _dw_sha256) for a larger one.
string scalar _csov_sha(string scalar s)
{
    pointer() scalar p
    real rowvector hh, b, rest
    real scalar n
    string scalar f
    if (strlen(s) > 4096) {
        f = _csov_tmpname()
        _csov_writef(f, s)
        stata("quietly _dw_sha256 using " + _csov_q(f))
        return(st_global("r(sha256)"))
    }
    if ((p = findexternal("_csov_BT")) == NULL) {
        p = crexternal("_csov_BT")
        *p = _dw_sha_bits16()
    }
    hh = _dw_sha_init()
    b = (strlen(s) ? ascii(s) : J(1, 0, .))
    n = 64 * floor(cols(b) / 64)
    if (n) hh = _dw_sha_blocks(hh, b[1..n], *p)
    rest = (cols(b) > n ? b[(n + 1)..cols(b)] : J(1, 0, .))
    return(_dw_sha_finish(hh, rest, strlen(s), *p))
}

// Bytes equal, ignoring CRLF vs LF.
real scalar _csov_same(string scalar a, string scalar b)
{
    if (a == b) return(1)
    return(subinstr(a, char(13) + char(10), char(10)) == subinstr(b, char(13) + char(10), char(10)))
}

// ---- versions --------------------------------------------------------------------------

// A toolkit tag as numbers: v dropped, a pre-release or build suffix
// dropped; empty when it is not a dotted version number (e.g. inrepo).
real rowvector _csov_vnorm(string scalar x)
{
    string scalar s
    s = strtrim(x)
    s = subinstr(s, char(9), "")
    if (substr(s, 1, 1) == "v") s = substr(s, 2, .)
    if (ustrregexm(s, "^([^-+]*)[-+]")) s = ustrregexs(1)
    if (!ustrregexm(s, "^[0-9]+(\.[0-9]+)*$")) return(J(1, 0, .))
    return(strtoreal(_csov_split(s, ".")))
}

real scalar _csov_vcmp(real rowvector a, real rowvector b)
{
    real rowvector x, y
    real scalar w, i
    w = max((cols(a), cols(b)))
    x = a, J(1, w - cols(a), 0)
    y = b, J(1, w - cols(b), 0)
    for (i = 1; i <= w; i++) {
        if (x[i] < y[i]) return(-1)
        if (x[i] > y[i]) return(1)
    }
    return(0)
}

// 1 when pinned is older than target, 0 when the same or newer, . when
// either is not a version.
real scalar _csov_behind(string scalar pinned, string scalar target)
{
    real rowvector p, t
    p = _csov_vnorm(pinned)
    t = _csov_vnorm(target)
    if (!cols(p) | !cols(t)) return(.)
    return(_csov_vcmp(p, t) < 0)
}

string scalar _csov_norm_tag(string scalar x)
{
    return(ustrregexm(x, "^[0-9]") ? "v" + x : x)
}

string scalar _csov_tag(string scalar x)
{
    return("v" + (substr(x, 1, 1) == "v" ? substr(x, 2, .) : x))
}

string scalar _csov_box(string vector lines)
{
    string rowvector out
    string scalar bar
    real scalar w, i
    w = 0
    for (i = 1; i <= length(lines); i++) w = max((w, ustrlen(lines[i])))
    w = w + 2
    bar = "+" + (w * "-") + "+"
    out = bar
    for (i = 1; i <= length(lines); i++) {
        out = out, "| " + lines[i] + ((w - 2 - ustrlen(lines[i])) * " ") + " |"
    }
    return(_csov_join((out, bar), char(10)))
}

// ---- the manifest ----------------------------------------------------------------------

string scalar _csov_mpath()
{
    string scalar r
    r = subinstr(st_local("__funct"), char(92), "/")
    if (r == "") r = subinstr(pwd(), char(92), "/") + "00_functions"
    while (strlen(r) > 1 & substr(r, -1, 1) == "/") r = substr(r, 1, strlen(r) - 1)
    // The flat layout first, then one folder per language.
    if (!fileexists(r + "/.toolkit_manifest.yml") & fileexists(r + "/stata/.toolkit_manifest.yml")) {
        return(r + "/stata/.toolkit_manifest.yml")
    }
    return(r + "/.toolkit_manifest.yml")
}

// Warn when the languages' vendored copies (<repo>/00_functions/R/, python/,
// stata/) are pinned to different releases. Offline; a sibling manifest that
// cannot be read, or whose pulled_version is not a version (inrepo), is
// left out.
void _csov_warn_pins(string scalar pinned)
{
    transmorphic M
    string rowvector langs, have, tags
    string scalar mdir, up, own, s, p, list
    real scalar i
    langs = ("R", "python", "stata")
    mdir = _csov_abs(_csov_parent(_csov_mpath()))
    own = _csov_base(mdir)
    if (!_csov_in(own, langs)) return
    up = _csov_parent(mdir)
    have = tags = J(1, 0, "")
    for (i = 1; i <= 3; i++) {
        p = ""
        if (langs[i] == own) p = pinned
        else if (fileexists(up + "/" + langs[i] + "/.toolkit_manifest.yml")) {
            if (_csov_readf(up + "/" + langs[i] + "/.toolkit_manifest.yml", s)) {
                M = _csov_yaml(s)
                p = _csov_mget(M, "pulled_version")
            }
        }
        if (!cols(_csov_vnorm(p))) continue
        have = have, langs[i]
        tags = tags, _csov_tag(p)
    }
    if (cols(_csov_uniq(tags)) < 2) return
    list = _csov_join((have :+ "/ ") :+ tags, ", ")
    _csov_warn("SYNC_PINS_DIFFER", "cso_toolkit_check",
        "The languages' vendored copies are pinned to different cso-toolkit releases: " + list + ".",
        "the toolkit behaves the same in R, Python and Stata only within one release.",
        "in producer mode, update the older copies to the same release (the handbook, " +
        char(34) + "Vendoring and updates" + char(34) + ", One folder per language).")
}

// One YAML scalar: ("s", value) or ("n") for null.
string rowvector _csov_yval(string scalar raw)
{
    string scalar s, out, c
    real scalar i, n
    s = ustrregexra(raw, "^[ \t]+", "")
    if (s == "" | substr(s, 1, 1) == "#") return(("n"))
    c = substr(s, 1, 1)
    if (c == char(34) | c == "'") {
        out = ""
        n = strlen(s)
        for (i = 2; i <= n; i++) {
            if (c == char(34) & substr(s, i, 1) == char(92) & i < n) {
                out = out + substr(s, i + 1, 1)
                i++
                continue
            }
            if (substr(s, i, 1) == c) {
                if (c == "'" & substr(s, i + 1, 1) == "'") {
                    out = out + "'"
                    i++
                    continue
                }
                break
            }
            out = out + substr(s, i, 1)
        }
        return(("s", out))
    }
    if (ustrregexm(s, "^(.*?)[ \t]+#")) s = ustrregexs(1)
    s = ustrregexra(s, "[ \t]+$", "")
    if (s == "" | s == "~" | s == "null" | s == "Null" | s == "NULL") return(("n"))
    return(("s", s))
}

// The manifest's top-level keys: key -> ("s", value), ("n"), ("l", item, ...)
// or ("m") (a mapping, such as files:). A small YAML reader: the manifest
// is flat.
transmorphic _csov_yaml(string scalar text)
{
    transmorphic M
    string rowvector L, items, v, iv, parts
    string scalar ln, key, rest, lj, kind, inner
    real scalar n, i, j, k
    M = asarray_create()
    L = _csov_split(subinstr(text, char(13) + char(10), char(10)), char(10))
    n = cols(L)
    for (i = 1; i <= n; i++) {
        ln = L[i]
        if (!ustrregexm(ln, "^([A-Za-z_][A-Za-z0-9_.-]*)[ \t]*:(.*)$")) continue
        key = ustrregexs(1)
        rest = ustrregexs(2)
        if (rest != "" & !ustrregexm(rest, "^[ \t]")) continue
        if (ustrregexm(rest, "^[ \t]*\[(.*)\][ \t]*(#.*)?$")) {
            inner = ustrregexs(1)
            items = J(1, 0, "")
            if (!_csov_blank(inner)) {
                parts = _csov_split(inner, ",")
                for (k = 1; k <= cols(parts); k++) {
                    iv = _csov_yval(parts[k])
                    items = items, (iv[1] == "s" ? iv[2] : "")
                }
            }
            asarray(M, key, ("l", items))
            continue
        }
        v = _csov_yval(rest)
        if (v[1] == "s") {
            asarray(M, key, v)
            continue
        }
        items = J(1, 0, "")
        kind = "n"
        for (j = i + 1; j <= n; j++) {
            lj = L[j]
            if (ustrregexm(lj, "^[ \t]*(#.*)?$")) continue
            if (ustrregexm(lj, "^[ \t]*-([ \t]+(.*))?$")) {
                iv = _csov_yval(ustrregexs(2))
                items = items, (iv[1] == "s" ? iv[2] : "")
                kind = "l"
                continue
            }
            if (ustrregexm(lj, "^[ \t]")) {
                if (kind == "n") kind = "m"
                continue
            }
            break
        }
        asarray(M, key, (kind == "l" ? ("l", items) : (kind)))
    }
    return(M)
}

// 1 and the manifest in M when the file exists, else 0.
real scalar _csov_load(transmorphic M)
{
    string scalar s
    if (!_csov_readf(_csov_mpath(), s)) return(0)
    M = _csov_yaml(s)
    return(1)
}

// A scalar key's value; "" when absent or null.
string scalar _csov_mget(transmorphic M, string scalar k)
{
    string rowvector v
    if (!asarray_contains(M, k)) return("")
    v = asarray(M, k)
    return(v[1] == "s" ? v[2] : "")
}

real scalar _csov_mhas(transmorphic M, string scalar k)
{
    string rowvector v
    if (!asarray_contains(M, k)) return(0)
    v = asarray(M, k)
    return(v[1] == "s")
}

string rowvector _csov_mitems(transmorphic M, string scalar k)
{
    string rowvector v
    if (!asarray_contains(M, k)) return(J(1, 0, ""))
    v = asarray(M, k)
    if (v[1] == "l") return(cols(v) > 1 ? v[2..cols(v)] : J(1, 0, ""))
    if (v[1] == "s") return(v[2])
    return(J(1, 0, ""))
}

transmorphic _csov_mcopy(transmorphic M)
{
    transmorphic M2
    string colvector K
    real scalar i
    M2 = asarray_create()
    K = asarray_keys(M)
    for (i = 1; i <= rows(K); i++) asarray(M2, K[i], asarray(M, K[i]))
    return(M2)
}

void _csov_require(transmorphic M, string scalar fn)
{
    if (!_csov_load(M)) {
        _csov_fail(_csov_fname(fn) + "No manifest; cannot refresh." + char(10) +
            "  Why: the manifest names the upstream and the vendored files." + char(10) +
            "  Looked under: " + _csov_mpath() + char(10) +
            "  Fix: create a .toolkit_manifest.yml next to the vendored helpers (set " +
            "global dwFunct to their folder). See templates/.toolkit_manifest.yml in " +
            "the toolkit repo for the schema.", 601)
    }
    if (_csov_mget(M, "source") == "") {
        _csov_fail(_csov_fname(fn) + "Manifest has no @@source:@@ key." + char(10) +
            "  Why: the source names the repository to read the release from." + char(10) +
            "  Manifest path: " + _csov_mpath() + char(10) +
            `"  Fix: add @@source: "owner/repo"@@ to the manifest."', 198)
    }
}

// ---- the upstream: clone, tags, tree ------------------------------------------------------

string scalar _csov_alt()
{
    return("or leave toolkitsource() unset (and CSO_TOOLKIT_ROOT empty) to read the tag from GitHub")
}

// toolkitsource(), else CSO_TOOLKIT_ROOT, else "" (= GitHub).
string scalar _csov_local(string scalar arg)
{
    if (arg != "") return(subinstr(arg, char(92), "/"))
    return(subinstr(st_local("__envroot"), char(92), "/"))
}

string scalar _csov_abs(string scalar p)
{
    string scalar s
    s = subinstr(p, char(92), "/")
    if (substr(s, 1, 1) == "/" | ustrregexm(s, "^[A-Za-z]:")) return(s)
    return(subinstr(pwd(), char(92), "/") + s)
}

string scalar _csov_toolkit_source(string scalar src, string scalar fn, string scalar alt)
{
    real scalar ok
    ok = (src != "")
    if (ok) ok = (direxists(src + "/.git") | fileexists(src + "/.git")) & _csov_isfile(src + "/r/DESCRIPTION")
    if (!ok) {
        _csov_fail(_csov_fname(fn) + "No cso-toolkit clone to vendor the helpers from" +
            (src != "" ? " (" + src + " is not a git clone of cso-toolkit)" : "") + "." + char(10) +
            "  Why: vendoring copies the helper files of a release tag from a git clone of " +
            "the toolkit (git history, r/R/); the installed package does not carry them." + char(10) +
            `"  Fix: clone unicef-drp/cso-toolkit (with its tags) and pass toolkitsource("<clone>") "' +
            "(or set CSO_TOOLKIT_ROOT); " + alt + ".", 601)
    }
    if (!_csov_have_git()) {
        _csov_fail(_csov_fname(fn) + "Vendoring reads the helpers from the clone's git history, " +
            "but git is not on the PATH." + char(10) + "  Fix: install git, " + alt + ".", 459)
    }
    return(_csov_abs(src))
}

// The release tag to read and the commit it points to: (tag, sha).
string rowvector _csov_resolve_tag(string scalar src, string scalar tv, string scalar fn,
                                   string scalar arg)
{
    string rowvector L, tags, have
    string scalar tag
    real scalar i, ok
    if (tv == "") {
        (void) _csov_git(src, "tag --list " + _csov_q("v*") + " --sort=-v:refname", L)
        tags = J(1, 0, "")
        for (i = 1; i <= cols(L); i++) if (ustrregexm(L[i], "^v[0-9]+(\.[0-9]+)*$")) tags = tags, L[i]
        if (!cols(tags)) {
            _csov_fail(_csov_fname(fn) + "The clone at " + src + " has no release tag " +
                "(v<major>.<minor>.<patch>)." + char(10) +
                "  Why: vendored helpers come from a release tag, never from a working tree, so " +
                "the manifest names a real release." + char(10) +
                `"  Fix: fetch the tags (git -C ""' + src + `"" fetch --tags), or pass a tag (""' +
                arg + `" "vX.Y.Z")."', 111)
        }
        tag = tags[1]
    }
    else tag = _csov_norm_tag(tv)
    ok = _csov_git(src, "rev-list -n 1 refs/tags/" + tag, L)
    if (!ok | !cols(L) | !ustrregexm(cols(L) ? L[1] : "", "^[0-9a-f]{40}$")) {
        (void) _csov_git(src, "tag --list " + _csov_q("v*") + " --sort=-v:refname", have)
        _csov_fail(_csov_fname(fn) + "Tag " + tag + " does not exist in the clone at " + src + "." + char(10) +
            "  Why: vendored helpers come from a release tag, never from a working tree or a branch." + char(10) +
            "  Fix: pass one of the clone's tags (latest: " +
            (cols(have) ? _csov_join(have[1..min((5, cols(have)))], ", ") : "none") +
            `"), or fetch the tags first (git -C ""' + src + `"" fetch --tags)."', 111)
    }
    return((tag, L[1]))
}

// The highest release tag (vX.Y.Z, no pre-releases), compared numerically.
string scalar _csov_latest_tag(string vector tags)
{
    string scalar best
    real scalar i
    best = ""
    for (i = 1; i <= length(tags); i++) {
        if (!ustrregexm(tags[i], "^v[0-9]+(\.[0-9]+)*$")) continue
        if (best == "") best = tags[i]
        else if (_csov_vcmp(_csov_vnorm(tags[i]), _csov_vnorm(best)) > 0) best = tags[i]
    }
    return(best)
}

// The latest release tag of a GitHub owner/repo (git ls-remote over HTTPS;
// network), or "".
string scalar _csov_upstream_latest(string scalar source)
{
    string rowvector L, E, tags
    real scalar i, k
    if (!_csov_have_git()) return("")
    if (!_csov_git2("", "ls-remote --tags --refs https://github.com/" + source + ".git", L, E)) return("")
    tags = J(1, 0, "")
    for (i = 1; i <= cols(L); i++) {
        k = strpos(L[i], char(9) + "refs/tags/")
        if (k) tags = tags, substr(L[i], k + 11, .)
    }
    return(_csov_latest_tag(tags))
}

string scalar _csov_target_tag(transmorphic M, string scalar tv, string scalar lsrc,
                               string scalar fn)
{
    string scalar src, tag
    if (tv != "") {
        if (!ustrregexm(tv, "^[A-Za-z0-9._-]+$")) {
            _csov_fail(_csov_fname(fn) + `"The tag must be one tag name, e.g. "v0.9.1"."' + char(10) +
                "  Fix: pass a release tag of cso-toolkit, or none for the latest.", 198)
        }
        return(_csov_norm_tag(tv))
    }
    if (lsrc != "") {
        src = _csov_toolkit_source(lsrc, fn, _csov_alt())
        return(_csov_resolve_tag(src, "", fn, "target_version")[1])
    }
    tag = _csov_upstream_latest(_csov_mget(M, "source"))
    if (tag == "") {
        _csov_stop("SOURCE_NO_ANSWER", fn, _csov_fname(fn) + "Could not find the latest release of " + _csov_mget(M, "source") + "." + char(10) +
            "  Why: @@git ls-remote@@ over HTTPS did not reach GitHub." + char(10) +
            "  Fix: check the network, or pass a tag (e.g. v0.16.0), or " +
            `"toolkitsource("<a local cso-toolkit clone>")."', 631)
    }
    return(_csov_norm_tag(tag))
}

// The upstream files at a release tag: (dir, tag, sha, local, base_sha). A
// local clone as it is (no fetch), or a shallow clone of the tag from
// GitHub into a temporary folder (deleted by the program afterwards). base
// (pulled_version) is resolved too when possible; base_commit
// (pulled_commit) is the fallback.
string rowvector _csov_tree(string scalar source, string scalar tag, string scalar lsrc,
                            string scalar fn, string scalar base, string scalar base_commit,
                            real scalar debug)
{
    string rowvector T, rel, L, E
    string scalar src, d, url, btag
    real scalar ok, i
    if (lsrc != "") {
        src = _csov_toolkit_source(lsrc, fn, _csov_alt())
        rel = _csov_resolve_tag(src, tag, fn, "target_version")
        T = (src, rel[1], rel[2], "1", "")
        _csov_dbg(fn, debug, "reading " + rel[1] + " (" + rel[2] + ") from the local clone " + src)
    }
    else {
        if (!_csov_have_git()) {
            _csov_fail(_csov_fname(fn) + "Reading a cso-toolkit release needs git, which is not on the PATH." +
                char(10) + "  Fix: install git.", 459)
        }
        if (!ustrregexm(source, "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")) {
            _csov_fail(_csov_fname(fn) + "The manifest's @@source:@@ (" + (source != "" ? source : "<unset>") +
                ") is not a GitHub owner/repo." + char(10) +
                `"  Fix: set @@source: "unicef-drp/cso-toolkit"@@ in .toolkit_manifest.yml."', 198)
        }
        d = subinstr(c("tmpdir"), char(92), "/")
        if (substr(d, -1, 1) != "/") d = d + "/"
        d = d + "cso_upstream_" + strofreal(floor(runiform(1, 1) * 1e9), "%10.0f")
        st_local("__cleanup", d)
        url = "https://github.com/" + source + ".git"
        _csov_dbg(fn, debug, "git clone --depth 1 --branch " + tag + " --no-checkout " + url)
        ok = _csov_git2("", "clone --quiet --depth 1 --branch " + tag + " --no-checkout " + url +
            " " + _csov_q(d), L, E)
        if (!ok) {
            // git's words for a tag the source does not have; otherwise it was not reached
            _csov_stop(strpos(_csov_join(E, " "), "not found in upstream") ? "SOURCE_REFUSED" : "SOURCE_NO_ANSWER",
                fn, _csov_fname(fn) + "Could not read tag " + tag + " from " + url + "." + char(10) +
                "   git: " + _csov_join(_csov_tail(E, 3), " | ") + char(10) +
                "  Why: the tag does not exist there, or GitHub is not reachable over HTTPS from " +
                "this machine." + char(10) +
                "  Fix: check the tag name (cso_toolkit_check, noquiet shows the latest) and the " +
                `"network; or pass toolkitsource("<a local cso-toolkit clone>") after "' +
                "@@git -C <clone> fetch --tags@@.", 631)
        }
        (void) _csov_git(d, "rev-parse HEAD", L)
        T = (d, tag, (cols(L) ? L[1] : ""), "0", "")
        _csov_dbg(fn, debug, "cloned " + tag + " (" + T[3] + ") into " + d)
    }
    if (base != "" & cols(_csov_vnorm(base))) {
        btag = _csov_norm_tag(base)
        if (btag == T[2]) T[5] = T[3]
        else {
            if (T[4] == "0") (void) _csov_git2(T[1], "fetch --quiet --depth 1 origin tag " + btag, L, E)
            ok = _csov_git(T[1], "rev-list -n 1 refs/tags/" + btag, L)
            if (ok & cols(L)) if (ustrregexm(L[1], "^[0-9a-f]{40}$")) T[5] = L[1]
        }
    }
    if (T[5] == "" & ustrregexm(base_commit, "^[0-9a-f]{40}$")) {
        ok = _csov_git(T[1], "cat-file -t " + base_commit, L)
        if (ok & cols(L) == 1) if (L[1] == "commit") T[5] = base_commit
    }
    _csov_dbg(fn, debug, "base (pulled_version " + base + "): " +
        (T[5] != "" ? T[5] : "not available; local edits cannot be told from upstream changes"))
    return(T)
}

// Where a vendored file lives in the toolkit repository; "" with the
// message in msg when it cannot be told.
string scalar _csov_upath_try(string scalar f, string scalar fn, string vector files,
                              string scalar msg)
{
    real scalar i, has_r, has_py
    msg = ""
    if (substr(f, 1, 12) == "cso_toolkit/" & strlen(f) > 12 & substr(f, -1, 1) != "/") {
        return("python/src/" + substr(f, 13, .))
    }
    if (ustrregexm(f, "\.[Rr]$")) return("r/R/" + f)
    if (substr(f, -3, 3) == ".py" & strlen(f) >= 3) return("python/src/" + f)
    if (f == "README.md") {
        has_r = 0
        has_py = 0
        for (i = 1; i <= length(files); i++) {
            if (strpos(files[i], "/")) continue
            if (ustrregexm(files[i], "\.[Rr]$")) has_r = 1
            if (substr(files[i], -3, 3) == ".py") has_py = 1
        }
        if (has_r & !has_py) return("r/R/README.md")
        if (has_py & !has_r) return("python/src/README.md")
        msg = _csov_fname(fn) + "Cannot tell which README.md the vendored copy follows." + char(10) +
            "  Why: README.md maps to the folder of the other vendored files, r/R/ when they are " +
            "all *.R and python/src/ when they are all *.py; @@vendored:@@ lists " +
            (has_r ? "both" : "neither") + "." + char(10) +
            "  Fix: remove README.md from @@vendored:@@ in .toolkit_manifest.yml and update it by hand."
        return("")
    }
    msg = _csov_fname(fn) + "Cannot tell where the vendored file " + f + " lives in cso-toolkit." + char(10) +
        "  Why: vendored files are mapped by extension: *.R to r/R/, *.py to python/src/ (and " +
        "README.md to the folder of the others); cso_toolkit/<path> maps to python/src/<path>." + char(10) +
        "  Fix: remove " + f + " from @@vendored:@@ in .toolkit_manifest.yml (vendor it by hand), " +
        "or fix the file name."
    return("")
}

string scalar _csov_upath(string scalar f, string scalar fn, string vector files)
{
    string scalar msg, up
    up = _csov_upath_try(f, fn, files, msg)
    if (up == "") _csov_fail(msg, 198)
    return(up)
}

// The files of a vendored package copy, as cso_toolkit/<path>: bytecode
// (__pycache__/, *.pyc, *.pyo) and the pull's temporary files left out.
string rowvector _csov_pkg_local(string scalar pkg)
{
    string colvector F
    string rowvector out, parts
    string scalar nm, suf
    real scalar i, k, skip
    out = J(1, 0, "")
    if (!direxists(pkg)) return(out)
    F = _csov_walk(pkg, "")
    for (i = 1; i <= rows(F); i++) {
        parts = _csov_split(F[i], "/")
        skip = 0
        for (k = 1; k <= cols(parts); k++) if (parts[k] == "__pycache__") skip = 1
        nm = parts[cols(parts)]
        suf = (strrpos(nm, ".") > 1 ? substr(nm, strrpos(nm, "."), .) : "")
        if (suf == ".pyc" | suf == ".pyo" | substr(nm, -8, 8) == ".cso_tmp") skip = 1
        if (!skip) out = out, "cso_toolkit/" + F[i]
    }
    return(out)
}

// The manifest's vendored: list, the folder entry cso_toolkit/ expanded to
// every file under python/src/ at the tag and every file already in the
// local copy; listed files keep their order, the folder's files follow at
// its place, sorted by code point.
string rowvector _csov_vfiles(transmorphic M, string scalar mdir, string rowvector T,
                              string scalar fn)
{
    string rowvector E, out, L, files, loc
    string scalar e
    real scalar i, k
    E = _csov_mitems(M, "vendored")
    out = J(1, 0, "")
    for (i = 1; i <= cols(E); i++) {
        e = E[i]
        if (substr(e, -1, 1) == "/") {
            if (e != "cso_toolkit/") {
                _csov_fail(_csov_fname(fn) + "@@vendored:@@ lists the folder " + e + ", which the sync " +
                    "helpers cannot map." + char(10) +
                    "  Why: the one folder entry is cso_toolkit/, the Python package copy (python/src/ at " +
                    "the tag); every other entry names one file." + char(10) +
                    "  Fix: list the files of " + e + " one by one, or rename the package copy's folder " +
                    "to cso_toolkit/.", 198)
            }
            (void) _csov_git(T[1], "-c core.quotepath=off ls-tree -r --name-only " + T[3] + " -- python/src", L)
            files = J(1, 0, "")
            for (k = 1; k <= cols(L); k++) {
                if (substr(L[k], 1, 11) == "python/src/") files = files, "cso_toolkit/" + substr(L[k], 12, .)
            }
            loc = _csov_pkg_local(mdir + "/cso_toolkit")
            files = _csov_uniq((files, loc))
            files = _csov_sorted(files)
            for (k = 1; k <= cols(files); k++) if (!_csov_in(files[k], out)) out = out, files[k]
        }
        else if (!_csov_in(e, out)) out = out, e
    }
    return(out)
}

// ---- compare ------------------------------------------------------------------------------

// Every vendored file against the tag. Rows: file, status, sha256_local,
// sha256_target, action; TB the target bytes, TF whether the tag has the file.
string matrix _csov_diff_core(transmorphic M, string scalar mdir, string rowvector T,
                              string scalar fn, string colvector TB, real colvector TF)
{
    string rowvector files, up, ed, edits, specs
    string matrix R
    string scalar loc, tgt, base, status
    real scalar n, i, hl, ht, hb
    files = _csov_vfiles(M, mdir, T, fn)
    n = cols(files)
    up = J(1, n, "")
    for (i = 1; i <= n; i++) up[i] = _csov_upath(files[i], fn, files)
    ed = _csov_mitems(M, "local_edits")
    edits = ed
    for (i = 1; i <= cols(ed); i++) edits = edits, _csov_base(ed[i])
    specs = J(1, 0, "")
    for (i = 1; i <= n; i++) {
        specs = specs, T[3] + ":" + up[i]
        if (T[5] != "") specs = specs, T[5] + ":" + up[i]
    }
    _csov_prefetch(T[1], specs)
    R = J(n, 5, "")
    TB = J(n, 1, "")
    TF = J(n, 1, 0)
    for (i = 1; i <= n; i++) {
        hl = _csov_readf(mdir + "/" + files[i], loc)
        ht = _csov_blob(T[1], T[3], up[i], tgt)
        TB[i] = tgt
        TF[i] = ht
        if (!ht) status = "missing_upstream"
        else if (!hl) status = "missing_local"
        else if (_csov_same(loc, tgt)) status = "unchanged"
        else if (_csov_in(files[i], edits)) status = "local_edit"
        else {
            status = "changed"
            if (T[5] != "") {
                hb = _csov_blob(T[1], T[5], up[i], base)
                // The vendored copy is not what pulled_version shipped: edited here.
                if (!hb) status = "local_edit"
                else if (!_csov_same(loc, base)) status = "local_edit"
            }
        }
        R[i, 1] = files[i]
        R[i, 2] = status
        R[i, 3] = (hl ? _csov_sha(loc) : "")
        R[i, 4] = (ht ? _csov_sha(tgt) : "")
        R[i, 5] = "none"
    }
    return(R)
}

void _csov_report(string matrix R, transmorphic M, string rowvector T, string scalar mdir,
                  string scalar fn, real scalar verbose)
{
    string rowvector st, body
    real colvector n
    real scalar i, k
    string scalar pv
    if (!verbose) return
    st = ("changed", "local_edit", "missing_local", "missing_upstream", "unchanged")
    n = J(5, 1, 0)
    for (i = 1; i <= rows(R); i++) for (k = 1; k <= 5; k++) if (R[i, 2] == st[k]) n[k] = n[k] + 1
    pv = _csov_mget(M, "pulled_version")
    body = _csov_fname(fn) + _csov_mget(M, "source") + " " + T[2] + " (" + substr(T[3], 1, 7) +
        ") vs vendored " + _csov_tag(pv != "" ? pv : "?") + " in " + mdir + ": " +
        strofreal(n[1]) + " changed, " + strofreal(n[2]) + " local edit(s), " + strofreal(n[3]) +
        " missing locally, " + strofreal(n[4]) + " missing upstream, " + strofreal(n[5]) + " unchanged"
    for (i = 1; i <= rows(R); i++) {
        if (R[i, 2] != "unchanged") body = body, "   " + R[i, 2] + ((17 - strlen(R[i, 2])) * " ") + " " + R[i, 1]
    }
    _csov_say(_csov_join(body, char(10)))
}

// The frame as r(): r(n), r(file#), r(status#), r(sha256_local#),
// r(sha256_target#) [, r(action#)], r(source), r(pulled_version),
// r(target_version), r(target_commit).
void _csov_frame(string matrix R, transmorphic M, string rowvector T, real scalar action)
{
    real scalar i
    string scalar s
    _csov_rets("n", rows(R))
    for (i = 1; i <= rows(R); i++) {
        s = strofreal(i)
        _csov_ret("file" + s, R[i, 1])
        _csov_ret("status" + s, R[i, 2])
        _csov_ret("sha256_local" + s, R[i, 3])
        _csov_ret("sha256_target" + s, R[i, 4])
        if (action) _csov_ret("action" + s, R[i, 5])
    }
    _csov_ret("source", _csov_mget(M, "source"))
    _csov_ret("pulled_version", _csov_mget(M, "pulled_version"))
    _csov_ret("target_version", T[2])
    _csov_ret("target_commit", T[3])
}

// ---- manifest edits ---------------------------------------------------------------------------

// key: "value", in place (a trailing comment kept) or inserted after line
// `after` (0 = at the top). The line's index.
real scalar _csov_set_key(string rowvector lines, string scalar key, string scalar value,
                          real scalar after)
{
    string scalar nw, rest, cm
    real scalar i
    nw = key + ": " + _csov_q(value)
    for (i = 1; i <= cols(lines); i++) {
        if (substr(lines[i], 1, strlen(key) + 1) == key + ":") {
            rest = ustrregexra(substr(lines[i], strlen(key) + 2, .), "^[ \t]*", "")
            cm = (ustrregexm(rest, "[ \t]+#.*$") ? ustrregexs(0) : "")
            lines[i] = nw + cm
            return(i)
        }
    }
    if (after >= cols(lines)) lines = lines, nw
    else if (after <= 0) lines = nw, lines
    else lines = lines[1..after], nw, lines[(after + 1)..cols(lines)]
    return(after + 1)
}

real scalar _csov_fblock_at(string rowvector lines)
{
    real scalar i
    for (i = 1; i <= cols(lines); i++) if (ustrregexm(lines[i], "^files:[ \t]*(#.*)?$")) return(i)
    return(0)
}

// The first line after a block starting at fb (1-based).
real scalar _csov_block_end(string rowvector lines, real scalar fb)
{
    real scalar i
    i = fb + 1
    while (i <= cols(lines)) {
        if (!(ustrregexm(lines[i], "^[ \t]") | _csov_blank(lines[i]))) break
        i++
    }
    return(i)
}

// One line of a files: block: indent, quote, key, padding, separator, rest.
real scalar _csov_fline(string scalar ln, string rowvector g)
{
    if (!ustrregexm(ln, "^([ \t]+)([" + char(34) + "']?)([^" + char(34) + "':#][^" + char(34) +
        "':]*?)\2([ \t]*):([ \t]*)(.*)$")) return(0)
    g = (ustrregexs(1), ustrregexs(2), ustrregexs(3), ustrregexs(4), ustrregexs(5), ustrregexs(6))
    return(1)
}

// Make a files: block list exactly the files of H (file, sha256), as
// _cso_files_block_set does (the same bytes).
string rowvector _csov_fblock_set(string rowvector lines, real scalar fb, string matrix H)
{
    string rowvector block, kept, seen, add, g, first, nw, keys
    string scalar ln, key, h, indent, sep, q
    real scalar e, i, j, width, at, hasfirst
    e = _csov_block_end(lines, fb)
    block = (e > fb + 1 ? lines[(fb + 1)..(e - 1)] : J(1, 0, ""))
    keys = (rows(H) ? H[., 1]' : J(1, 0, ""))
    kept = J(1, 0, "")
    seen = J(1, 0, "")
    hasfirst = 0
    for (i = 1; i <= cols(block); i++) {
        ln = block[i]
        if (_csov_blank(ln) | ustrregexm(ln, "^[ \t]*#")) {
            kept = kept, ln
            continue
        }
        if (!_csov_fline(ln, g)) {
            kept = kept, ln
            continue
        }
        if (!hasfirst) {
            first = g
            hasfirst = 1
        }
        key = g[3]
        if (!_csov_in(key, keys) | _csov_in(key, seen)) continue
        seen = seen, key
        for (j = 1; j <= rows(H); j++) if (H[j, 1] == key) h = H[j, 2]
        if (ustrregexm(ln, "[0-9a-f]{64}")) kept = kept, ustrregexrf(ln, char(34) + "?[0-9a-f]{64}" + char(34) + "?", _csov_q(h))
        else {
            q = g[2]
            kept = kept, g[1] + q + key + q + g[4] + ":" + (g[5] != "" ? g[5] : " ") + _csov_q(h)
        }
    }
    add = J(1, 0, "")
    for (j = 1; j <= rows(H); j++) if (!_csov_in(H[j, 1], seen)) add = add, H[j, 1]
    if (cols(add)) {
        indent = "  "
        width = 0
        sep = " "
        if (hasfirst) {
            indent = first[1]
            if (first[4] != "") width = strlen(first[2]) * 2 + strlen(first[3]) + strlen(first[4])
            if (first[5] != "") sep = first[5]
        }
        nw = J(1, 0, "")
        for (i = 1; i <= cols(add); i++) {
            for (j = 1; j <= rows(H); j++) if (H[j, 1] == add[i]) h = H[j, 2]
            nw = nw, indent + add[i] + (width > 0 ? max((width - strlen(add[i]), 1)) * " " : "") +
                ":" + sep + _csov_q(h)
        }
        at = 0
        for (i = 1; i <= cols(kept); i++) if (!_csov_blank(kept[i])) at = i
        if (at == 0) kept = nw, kept
        else if (at >= cols(kept)) kept = kept, nw
        else kept = kept[1..at], nw, kept[(at + 1)..cols(kept)]
    }
    return((lines[1..fb], kept, (e <= cols(lines) ? lines[e..cols(lines)] : J(1, 0, ""))))
}

// The entries of a files: block: (file, sha256 or "" when none), the last
// line of a file winning.
string matrix _csov_fblock_read(string rowvector lines, real scalar fb)
{
    string matrix out
    string rowvector g
    real scalar e, i, j, found
    string scalar h
    out = J(0, 2, "")
    e = _csov_block_end(lines, fb)
    for (i = fb + 1; i < e; i++) {
        if (ustrregexm(lines[i], "^[ \t]*#")) continue
        if (!_csov_fline(lines[i], g)) continue
        h = (ustrregexm(g[6], "[0-9a-f]{64}") ? ustrregexs(0) : "")
        found = 0
        for (j = 1; j <= rows(out); j++) {
            if (out[j, 1] == g[3]) {
                out[j, 2] = h
                found = 1
            }
        }
        if (!found) out = out \ (g[3], h)
    }
    return(out)
}

// Two (file, sha256) lists as dictionaries: equal.
real scalar _csov_dict_eq(string matrix A, string matrix B)
{
    real scalar i, j, hit
    if (rows(A) != rows(B)) return(0)
    for (i = 1; i <= rows(A); i++) {
        hit = 0
        for (j = 1; j <= rows(B); j++) if (B[j, 1] == A[i, 1]) hit = (B[j, 2] == A[i, 2] & A[i, 2] != "")
        if (!hit) return(0)
    }
    return(1)
}

// Re-pin the manifest by editing its lines in place (the same bytes as R
// and Python). An existing files: block is made to list exactly the files
// of H; it stops, writing nothing, when the block would not.
void _csov_mupdate(string scalar path, string scalar tag, string scalar sha, string scalar date,
                   string scalar user, string matrix H, string scalar fn)
{
    string scalar s, eol, datekey
    string rowvector lines, miss, extra, wrong
    string matrix got
    real scalar ends, src, at, i, fb, j, k
    (void) _csov_readf(path, s)
    eol = (strpos(s, char(13) + char(10)) ? char(13) + char(10) : char(10))
    lines = _csov_mlines(s, ends)
    src = 0
    for (i = 1; i <= cols(lines); i++) {
        if (substr(lines[i], 1, 7) == "source:") {
            src = i
            break
        }
    }
    at = _csov_set_key(lines, "pulled_version", tag, src)
    at = _csov_set_key(lines, "pulled_commit", sha, at)
    datekey = "pulled_date"
    k = 0
    for (i = 1; i <= cols(lines); i++) if (substr(lines[i], 1, 12) == "pulled_date:") k = 1
    if (!k) for (i = 1; i <= cols(lines); i++) if (substr(lines[i], 1, 10) == "pulled_at:") datekey = "pulled_at"
    at = _csov_set_key(lines, datekey, date, at)
    at = _csov_set_key(lines, "pulled_by", user, at)
    fb = _csov_fblock_at(lines)
    if (fb) {
        lines = _csov_fblock_set(lines, fb, H)
        got = _csov_fblock_read(lines, fb)
        if (!_csov_dict_eq(H, got)) {
            miss = J(1, 0, "")
            extra = J(1, 0, "")
            wrong = J(1, 0, "")
            for (i = 1; i <= rows(H); i++) {
                k = 0
                for (j = 1; j <= rows(got); j++) if (got[j, 1] == H[i, 1]) k = j
                if (!k) miss = miss, H[i, 1]
                else if (got[k, 2] != H[i, 2]) wrong = wrong, H[i, 1]
            }
            for (j = 1; j <= rows(got); j++) if (!_csov_in(got[j, 1], rows(H) ? H[., 1]' : J(1, 0, ""))) extra = extra, got[j, 1]
            _csov_fail(_csov_fname(fn) + "The manifest's files: block would not match the vendored files " +
                "after the update." + char(10) +
                "   no line: " + _csov_join(_csov_sorted(miss), ", ") + char(10) +
                "   not vendored: " + _csov_join(_csov_sorted(extra), ", ") + char(10) +
                "   wrong hash: " + _csov_join(_csov_sorted(wrong), ", ") + char(10) +
                `"  Why: a line of the block could not be read as @@file: "sha256"@@, so the block "' +
                "cannot be made to list exactly the vendored files." + char(10) +
                "  Fix: the vendored files are written but the manifest is not re-pinned: restore " +
                `"the folder with git checkout, write the files: block as one @@file: "sha256"@@ line "' +
                "per vendored file, and run the update again.", 459)
        }
    }
    _csov_atomic(_csov_join(lines, eol) + (ends ? eol : ""), path)
}

// ---- release notes -----------------------------------------------------------------------------

// The NEWS.md sections after frm up to and including to; lines under a
// Breaking/Changed ### heading, or saying BREAKING, get "!! ".
void _csov_news_between(string scalar text, string scalar frm, string scalar to,
                        string rowvector out, string rowvector flagged)
{
    string rowvector lines, sec
    string scalar raw, vs, ln
    real rowvector h, ver, t, f
    real scalar k, start, e, keep, flag, hit, j, ends
    lines = _csov_mlines(text, ends)
    h = J(1, 0, .)
    for (j = 1; j <= cols(lines); j++) if (ustrregexm(lines[j], "^##[ \t]+v?[0-9]")) h = h, j
    t = _csov_vnorm(to)
    f = _csov_vnorm(frm)
    out = J(1, 0, "")
    flagged = J(1, 0, "")
    for (k = 1; k <= cols(h); k++) {
        start = h[k]
        raw = (ustrregexm(lines[start], "^##[ \t]+(v?[0-9][^ \t(]*)") ? ustrregexs(1) : lines[start])
        ver = _csov_vnorm(raw)
        if (!cols(ver) | !cols(t)) continue
        vs = _csov_join(strofreal(ver), ".")
        keep = (_csov_vcmp(ver, t) <= 0)
        if (keep) keep = (!cols(f) ? _csov_vcmp(ver, t) == 0 : _csov_vcmp(ver, f) > 0)
        if (!keep) continue
        e = (k < cols(h) ? h[k + 1] : cols(lines) + 1)
        sec = lines[start..(e - 1)]
        while (cols(sec)) {
            if (!_csov_blank(sec[cols(sec)])) break
            sec = (cols(sec) > 1 ? sec[1..cols(sec) - 1] : J(1, 0, ""))
        }
        flag = 0
        for (j = 1; j <= cols(sec); j++) {
            ln = sec[j]
            if (ustrregexm(ln, "^#{1,3}[ \t]") & substr(ln, 1, 3) != "###") flag = 0
            else if (substr(ln, 1, 3) == "###") {
                flag = ustrregexm(ln, "(?i)breaking|changed")
                if (flag) flagged = flagged, "v" + vs + ": " + ln
            }
            hit = (flag | strpos(ln, "BREAKING") > 0)
            if (!flag & strpos(ln, "BREAKING")) flagged = flagged, "v" + vs + ": " + usubstr(ustrtrim(ln), 1, 70)
            sec[j] = (_csov_blank(ln) ? "" : (hit ? "!! " : "   ") + ln)
        }
        out = out, sec, ""
    }
}

// Print the release notes between two tags (NEWS.md at the target).
void _csov_news_show(string scalar fn, string rowvector T, string scalar pinned, string scalar tag,
                     real scalar verbose, string rowvector out, string rowvector flagged)
{
    string scalar nb
    string rowvector tail
    out = J(1, 0, "")
    flagged = J(1, 0, "")
    if (!_csov_blob(T[1], T[3], "NEWS.md", nb)) {
        if (verbose) _csov_say(_csov_fname(fn) + "no NEWS.md at " + tag)
        return
    }
    _csov_news_between(nb, pinned, tag, out, flagged)
    if (verbose) {
        tail = (cols(flagged) ? ("flagged:", "   " :+ flagged) : ("flagged: none"))
        _csov_say(_csov_join((_csov_fname(fn) + "release notes " + _csov_tag(pinned) + " -> " + tag +
            " (NEWS.md at " + tag + "; !! = Breaking or Changed: read before updating)", "", out, tail), char(10)))
    }
}

// ---- git state of the consumer -------------------------------------------------------------------

// 0 when d is not in a git work tree; else 1 and the porcelain lines.
real scalar _csov_dirty(string scalar d, string rowvector lines)
{
    string rowvector L
    lines = J(1, 0, "")
    if (!_csov_have_git()) return(0)
    if (!_csov_git(d, "rev-parse --is-inside-work-tree", L)) return(0)
    if (cols(L) != 1) return(0)
    if (L[1] != "true") return(0)
    (void) _csov_git(d, "status --porcelain -- .", lines)
    return(1)
}

// ---- check ----------------------------------------------------------------------------------------

void _csov_check()
{
    transmorphic M
    string scalar tv, pinned, target, tsrc, source, upstream, tag, where
    string rowvector box
    real scalar reviewer, quiet, behind, updates
    reviewer = !strtoreal(st_local("__allowed"))
    quiet = strtoreal(st_local("quiet"))
    tv = st_local("tag")
    if (!_csov_load(M)) return
    pinned = _csov_mget(M, "pulled_version")
    if (pinned == "") pinned = "0.0.0"
    _csov_warn_pins(pinned)
    target = (tv != "" ? tv : _csov_mget(M, "target_version"))
    tsrc = (tv != "" ? "argument" : (_csov_mhas(M, "target_version") ? "manifest" : ""))
    behind = (target != "" ? _csov_behind(pinned, target) : .)
    upstream = ""
    updates = .
    source = _csov_mget(M, "source")
    if (reviewer) {
        if (!quiet) _csov_say("cso_toolkit_check: upstream poll skipped (reviewer mode forbids API calls)")
    }
    else if (source == "") {
        if (!quiet) _csov_say("cso_toolkit_check: manifest has no upstream source")
    }
    else {
        upstream = _csov_upstream_latest(source)
        if (upstream == "") {
            if (!quiet) _csov_say("cso_toolkit_check: upstream '" + source + "' not reachable or has no tags.")
        }
        else updates = (_csov_behind(pinned, upstream) == 1)
    }
    if (behind == 1) {
        tag = _csov_tag(target)
        where = (tsrc == "argument" ? "target_version argument" : "manifest target_version")
        if (!quiet) {
            box = ("cso-toolkit is BEHIND its target version", "  vendored : " + _csov_tag(pinned),
                "  target   : " + tag + "  (" + where + ")")
            if (upstream != "") box = box, "  latest   : " + _csov_tag(upstream) + "  (upstream)"
            box = box, "", (reviewer ? "Producer mode is needed to update (reviewer mode only warns):" : "To update:"),
                "  cso_toolkit_diff " + tag, "  cso_toolkit_sync " + tag
            _csov_say(_csov_box(box))
        }
        _csov_warn("SYNC_BEHIND_TARGET", "cso_toolkit_check",
            "The vendored cso-toolkit (" + _csov_tag(pinned) + ") is behind its target version " + tag + " (from the " +
            (tsrc == "argument" ? "target_version argument" : "manifest target_version key") + ").",
            (reviewer ? "a reviewer's session makes no network call and changes nothing; ask the producer to re-vendor." :
            "pipelines run on the older helpers until the re-vendor."),
            "in producer mode, run cso_toolkit_sync " + tag + ": it prints the release notes, then updates the vendored " +
            "copy and re-pins the manifest. (Re-vendoring " + tag + " by hand also means updating pulled_version in " +
            ".toolkit_manifest.yml.)")
    }
    else if (updates == 1 & !quiet) {
        tag = _csov_tag(upstream)
        _csov_warn("SYNC_NEWER_RELEASE", "cso_toolkit_check",
            "A newer cso-toolkit release is available: " + source + " has " + tag + ", and " + _csov_tag(pinned) +
            " is vendored here.",
            "the vendored copy has no target version, or has reached it, so nothing here asks for the newer release.",
            "nothing, to stay. To see the changes and update: cso_toolkit_diff " + tag + ", then cso_toolkit_sync " + tag + ".")
    }
    else if (!quiet & upstream != "") {
        _csov_say("[cso-toolkit] " + source + ": vendored " + _csov_tag(pinned) + ", latest upstream " +
            _csov_tag(upstream) + " (up to date)")
    }
    if (target == "" & (reviewer | upstream == "")) return
    _csov_ret("source", source)
    _csov_ret("pinned_version", pinned)
    _csov_ret("upstream_version", upstream)
    _csov_rets("updates_available", updates)
    _csov_ret("target_version", target)
    _csov_ret("target_source", tsrc)
    _csov_rets("behind_target", behind)
}

// ---- diff ------------------------------------------------------------------------------------------

void _csov_diff()
{
    transmorphic M
    string scalar fn, lsrc, mdir, tag
    string rowvector T
    string matrix R
    string colvector TB
    real colvector TF
    real scalar verbose, debug
    fn = "cso_toolkit_diff"
    verbose = strtoreal(st_local("__verbose"))
    debug = strtoreal(st_local("__debug"))
    if (!_csov_load(M)) {
        if (verbose) _csov_say(_csov_fname(fn) + "no manifest at " + _csov_mpath() + ": nothing to compare.")
        return
    }
    lsrc = _csov_local(st_local("toolkitsource"))
    if (lsrc == "" & !strtoreal(st_local("__allowed"))) {
        _csov_stop("NETWORK_NOT_ALLOWED", fn, _csov_fname(fn) + "Forbidden in reviewer mode without a local clone." + char(10) +
            "  Why: reading a release from GitHub is a network call, which the reviewer-mode contract forbids." + char(10) +
            `"  Fix: pass toolkitsource("<a local cso-toolkit clone>") (read offline), or switch the "' +
            "profile to producer mode (dw_mode: producer in user_config.yml).", 459)
    }
    _csov_require(M, fn)
    mdir = _csov_parent(_csov_mpath())
    tag = _csov_target_tag(M, st_local("tag"), lsrc, fn)
    if (verbose) _csov_say(_csov_fname(fn) + "comparing " + mdir + " with " + _csov_mget(M, "source") + " " + tag)
    T = _csov_tree(_csov_mget(M, "source"), tag, lsrc, fn, _csov_mget(M, "pulled_version"),
        _csov_mget(M, "pulled_commit"), debug)
    R = _csov_diff_core(M, mdir, T, fn, TB, TF)
    _csov_report(R, M, T, mdir, fn, verbose | debug)
    _csov_frame(R, M, T, 0)
}

// ---- pull and sync --------------------------------------------------------------------------------

// The shared body of pull, sync and update. For update: CT the release
// (already read), M the manifest as edited in memory, skip_dirty and drop.
// 0 when sync found nothing to do (nothing returned); else 1 with the
// frame in R.
real scalar _csov_pull(string scalar fn, string scalar tv, real scalar confirm, real scalar dry,
                       string scalar srcarg, real scalar allow_down, real scalar verbose,
                       real scalar debug, real scalar sync, transmorphic M, real scalar ctx,
                       string rowvector CT, real scalar skip_dirty, string rowvector drop,
                       string matrix R, string rowvector news)
{
    string scalar mpath, mdir, lsrc, tag, pinned, pc, frm, f, cur
    string rowvector T, dirty, flagged, kept, declined, keep
    string matrix H, R0
    string colvector TB
    real colvector TF
    real scalar same, isdirty, i, n, add
    real rowvector todo
    if (!strtoreal(st_local("__allowed"))) {
        _csov_stop("WRITE_NOT_ALLOWED", fn, _csov_fname(fn) + "Forbidden in reviewer mode." + char(10) +
            "  Why: an update changes the vendored helpers and re-pins the manifest, a producer's " +
            "decision (and reading a release from GitHub is a network call, which reviewer mode forbids)." + char(10) +
            "  Fix: switch the profile to producer mode (dw_mode: producer in user_config.yml, or " +
            "global dw_apis_allowed true) before re-running; to inspect only, use " +
            `"cso_toolkit_diff, toolkitsource("<a local clone>")."', 459)
    }
    if (!ctx) _csov_require(M, fn)
    mpath = _csov_mpath()
    mdir = _csov_parent(mpath)
    lsrc = _csov_local(srcarg)
    if (!sync & tv == "") {
        _csov_fail(_csov_fname(fn) + "@@target_version@@ is required." + char(10) +
            "  Why: a pull names the release it moves to." + char(10) +
            "  Fix: pass a tag, e.g. cso_toolkit_pull v0.10.0, or run cso_toolkit_sync to update to " +
            "the latest release.", 198)
    }
    tag = _csov_target_tag(M, tv, lsrc, fn)
    pinned = _csov_mget(M, "pulled_version")
    same = (pinned != "" & _csov_norm_tag(pinned) == tag)
    _csov_dbg(fn, debug, "manifest " + mpath + " | pulled_version=" + pinned + " | target=" + tag +
        " | source=" + (lsrc != "" ? lsrc : "GitHub " + _csov_mget(M, "source")) +
        " | confirm=" + strofreal(confirm) + " | dry_run=" + strofreal(dry))
    if (sync & (same | (_csov_behind(pinned, tag) == 0 & tv == ""))) {
        if (verbose) _csov_say(_csov_fname(fn) + "up to date: vendored " + _csov_tag(pinned) + ", " +
            (tv == "" ? "latest release" : "target") + " " + tag)
        return(0)
    }
    if (_csov_behind(tag, pinned) == 1 & !allow_down) {
        _csov_fail(_csov_fname(fn) + tag + " is older than the vendored " + _csov_tag(pinned) +
            " (pulled_version)." + char(10) +
            "  Why: moving back to an older release is a downgrade, which is refused unless asked for." + char(10) +
            "  Fix: pass a tag at or after " + _csov_tag(pinned) + ", or cso_toolkit_pull " + tag +
            ", allowdowngrade if you mean to go back.", 198)
    }
    if (!dry & !skip_dirty) {
        isdirty = _csov_dirty(mdir, dirty)
        if (isdirty & cols(dirty)) {
            _csov_fail(_csov_fname(fn) + mdir + " has uncommitted changes:" + char(10) + "   " +
                _csov_join(dirty[1..min((10, cols(dirty)))], char(10) + "   ") + char(10) +
                "  Why: an update must be one reviewable commit, so it starts from a clean folder." + char(10) +
                "  Fix: commit or stash those changes first, then run it again (or use dryrun to look).", 459)
        }
        if (!isdirty) _csov_dbg(fn, debug, mdir + " is not in a git repository: no uncommitted-change check")
    }
    T = (ctx ? CT : _csov_tree(_csov_mget(M, "source"), tag, lsrc, fn, pinned,
        _csov_mget(M, "pulled_commit"), debug))
    _csov_settree(T)
    news = J(1, 0, "")
    if (sync) _csov_news_show(fn, T, pinned, tag, verbose, news, flagged)
    R = _csov_diff_core(M, mdir, T, fn, TB, TF)
    if (cols(drop)) {
        keep = J(1, 0, "")
        R0 = J(0, 5, "")
        for (i = 1; i <= rows(R); i++) {
            if (!_csov_in(R[i, 1], drop)) {
                R0 = R0 \ R[i, .]
                keep = keep, strofreal(i)
            }
        }
        TB = (cols(keep) ? TB[strtoreal(keep)'] : J(0, 1, ""))
        TF = (cols(keep) ? TF[strtoreal(keep)'] : J(0, 1, .))
        R = R0
    }
    _csov_report(R, M, T, mdir, fn, verbose)
    for (i = 1; i <= rows(R); i++) {
        R[i, 5] = (R[i, 2] == "local_edit" ? "skipped_local_edit" : (R[i, 2] == "missing_upstream" ? "kept" : "none"))
    }
    if (same) {
        pc = _csov_mget(M, "pulled_commit")
        if (pc != "" & pc != T[3]) {
            _csov_warn("SYNC_TAG_MOVED", fn,
                "Tag " + tag + " now points to " + substr(T[3], 1, 7) + ", but the manifest records pulled_commit " +
                substr(pc, 1, 7) + ".",
                "the tag was moved or re-created upstream after this repository vendored it.",
                "compare with cso_toolkit_diff " + tag + " and ask the toolkit maintainers which commit is the release.")
        }
        if (verbose) _csov_say(_csov_fname(fn) + "already at " + tag + ": nothing written")
        return(1)
    }
    todo = J(1, 0, .)
    for (i = 1; i <= rows(R); i++) if (R[i, 2] == "changed" | R[i, 2] == "missing_local") todo = todo, i
    if (cols(todo) & !dry & confirm) {
        _csov_fail(_csov_fname(fn) + "confirm=True needs an interactive session to ask per file, and " +
            "this one is not." + char(10) +
            "  Why: " + strofreal(cols(todo)) + " file(s) would be overwritten without anyone choosing." + char(10) +
            "  Fix: run it again with noconfirm (after cso_toolkit_diff or dryrun); Stata does not ask " +
            "per file, as Rscript does not.", 459)
    }
    for (n = 1; n <= cols(todo); n++) {
        i = todo[n]
        add = (R[i, 2] == "missing_local")
        if (dry) {
            R[i, 5] = (add ? "would_add" : "would_update")
            continue
        }
        _csov_atomic(TB[i], mdir + "/" + R[i, 1])
        R[i, 5] = (add ? "added" : "updated")
    }
    kept = J(1, 0, "")
    for (i = 1; i <= rows(R); i++) if (R[i, 2] == "missing_upstream") kept = kept, R[i, 1]
    if (cols(kept)) {
        _csov_warn("SYNC_FILES_REMOVED", fn,
            "Not in cso-toolkit " + tag + ", kept as vendored: " + _csov_join(kept, ", "),
            "the release no longer has these files (removed or renamed upstream).",
            "read NEWS.md for " + tag + "; delete them and their vendored: entries if nothing uses them.")
    }
    declined = J(1, 0, "")
    if (!dry) {
        H = J(0, 2, "")
        for (i = 1; i <= rows(R); i++) {
            if (_csov_readf(mdir + "/" + R[i, 1], cur)) H = H \ (R[i, 1], _csov_sha(cur))
        }
        _csov_mupdate(mpath, tag, T[3], st_local("__today"), st_local("__user"), H, fn)
    }
    if (verbose) {
        frm = _csov_tag(pinned)
        if (dry) {
            _csov_say(_csov_fname(fn) + "dry run " + frm + " -> " + tag + ": would update " +
                _csov_lst(R, ("would_update")) + ", would add " + _csov_lst(R, ("would_add")) + "; skip " +
                _csov_lst(R, ("skipped_local_edit")) + " local edit(s); keep " + _csov_lst(R, ("kept")) +
                " missing upstream. Nothing written.")
        }
        else {
            _csov_say(_csov_fname(fn) + frm + " -> " + tag + " (" + substr(T[3], 1, 7) + "): updated " +
                _csov_lst(R, ("updated")) + ", added " + _csov_lst(R, ("added")) + "; skipped " +
                _csov_lst(R, ("skipped_local_edit")) + " local edit(s); kept " + _csov_lst(R, ("kept")) +
                " missing upstream; manifest re-pinned.")
            if (!ctx) _csov_say(_csov_fname(fn) + "next: read NEWS, run the checks and the tests, commit " +
                _csov_base(mdir) + `"/ in one commit naming old and new tags ("Update cso-toolkit "' + frm +
                " -> " + tag + `""), or let cso_toolkit_update do all of it."')
        }
    }
    return(1)
}

string scalar _csov_lst(string matrix R, string vector acts)
{
    string rowvector fs
    real scalar i
    fs = J(1, 0, "")
    for (i = 1; i <= rows(R); i++) if (_csov_in(R[i, 5], acts)) fs = fs, R[i, 1]
    return(strofreal(cols(fs)) + (cols(fs) ? " (" + _csov_join(fs, ", ") + ")" : ""))
}

void _csov_pullcmd(real scalar sync)
{
    transmorphic M
    string matrix R
    string rowvector news
    real scalar ok, i
    ok = _csov_pull(sync ? "cso_toolkit_sync" : "cso_toolkit_pull", st_local("tag"),
        strtoreal(st_local("confirm")), strtoreal(st_local("__dry")), st_local("toolkitsource"),
        strtoreal(st_local("__down")), strtoreal(st_local("__verbose")) | strtoreal(st_local("__debug")),
        strtoreal(st_local("__debug")), sync, M, 0, J(1, 0, ""), 0, J(1, 0, ""), R, news)
    if (!ok) {
        _csov_rets("up_to_date", 1)
        return
    }
    _csov_frame(R, M, _csov_lasttree(), 1)
    if (sync) {
        _csov_rets("nnews", cols(news))
        for (i = 1; i <= cols(news); i++) _csov_ret("news" + strofreal(i), news[i])
    }
}

// ---- update ---------------------------------------------------------------------------------------

real scalar _csov_in_edits(string scalar f, string vector edits)
{
    real scalar i
    for (i = 1; i <= length(edits); i++) {
        if (edits[i] == f | _csov_base(edits[i]) == f) return(1)
        if (strlen(edits[i]) > strlen(f)) if (substr(edits[i], -(strlen(f) + 1), .) == "/" + f) return(1)
    }
    return(0)
}

// Drop and add entries of the vendored: list, line by line.
string rowvector _csov_vendored_edit(string rowvector lines, string vector drop, string vector add,
                                     string scalar fn)
{
    string rowvector out, ind, sp, q, nm, newl
    real rowvector items, gone
    real scalar k, j, i, at, nk
    string scalar re
    nk = 0
    for (i = 1; i <= cols(lines); i++) if (ustrregexm(lines[i], "^vendored:[ \t]*(#.*)?$")) {
        nk++
        k = i
    }
    if (nk != 1) {
        _csov_fail(_csov_fname(fn) + "The manifest's @@vendored:@@ list cannot be edited line by line." + char(10) +
            "  Why: the update adds and drops files in place, so it needs one @@vendored:@@ line followed " +
            "by one @@  - file@@ line per file (a block list, not @@vendored: [a.R, b.R]@@)." + char(10) +
            "  Fix: write @@vendored:@@ as a block list, commit, and run the update again.", 198)
    }
    re = "^([ \t]*)-([ \t]+)([" + char(34) + "']?)([^" + char(34) + "'# \t][^" + char(34) +
        "'#]*?)\3[ \t]*(#.*)?$"
    items = J(1, 0, .)
    ind = J(1, 0, "")
    sp = J(1, 0, "")
    q = J(1, 0, "")
    nm = J(1, 0, "")
    for (j = k + 1; j <= cols(lines); j++) {
        if (ustrregexm(lines[j], re)) {
            items = items, j
            ind = ind, ustrregexs(1)
            sp = sp, ustrregexs(2)
            q = q, ustrregexs(3)
            nm = nm, ustrregexs(4)
        }
        else if (!ustrregexm(lines[j], "^[ \t]*(#.*)?$")) break
    }
    gone = J(1, cols(lines), 0)
    for (i = 1; i <= cols(items); i++) if (_csov_in(nm[i], drop)) gone[items[i]] = 1
    out = lines
    if (length(add)) {
        newl = J(1, 0, "")
        for (i = 1; i <= length(add); i++) {
            newl = newl, (cols(items) ? ind[1] + "-" + sp[1] + q[1] + add[i] + q[1] : "  - " + add[i])
        }
        at = (cols(items) ? max(items) : k)
        out = (at >= cols(out) ? (out, newl) : (out[1..at], newl, out[(at + 1)..cols(out)]))
        gone = (at >= cols(gone) ? (gone, J(1, cols(newl), 0)) : (gone[1..at], J(1, cols(newl), 0), gone[(at + 1)..cols(gone)]))
    }
    return(select(out, !gone))
}

// The manifest's bytes with its vendored: list edited, checked to read back
// right. Writes nothing.
string scalar _csov_manifest_vendored(string scalar path, string vector old, string vector drop,
                                      string vector add, string scalar fn)
{
    string scalar s, eol, out
    string rowvector lines, got, want
    transmorphic M2
    real scalar ends, i
    (void) _csov_readf(path, s)
    eol = (strpos(s, char(13) + char(10)) ? char(13) + char(10) : char(10))
    lines = _csov_mlines(s, ends)
    out = _csov_join(_csov_vendored_edit(lines, drop, add, fn), eol) + (ends ? eol : "")
    M2 = _csov_yaml(out)
    got = _csov_mitems(M2, "vendored")
    want = J(1, 0, "")
    for (i = 1; i <= length(old); i++) if (!_csov_in(old[i], drop)) want = want, old[i]
    if (length(add)) want = want, colshape(add, 1)'
    if (_csov_join(got, char(10)) != _csov_join(want, char(10)) | cols(got) != cols(want)) {
        _csov_fail(_csov_fname(fn) + "The manifest's @@vendored:@@ list would not read back as expected " +
            "after the edit." + char(10) +
            "   expected: " + _csov_join(want, ", ") + char(10) +
            "   read: " + _csov_join(got, ", ") + char(10) +
            "  Why: a line of the list could not be read as @@  - file@@." + char(10) +
            "  Fix: nothing is written; write @@vendored:@@ as one @@  - file@@ line per file and run " +
            "the update again.", 459)
    }
    return(out)
}

// Files the release has and pulled_version did not, beside the vendored
// ones; known = 0 when the pulled_version tag cannot be read.
string rowvector _csov_new_upstream(string rowvector T, string vector files, real scalar known)
{
    string rowvector flat, out, A, B, L
    real scalar i, hr, hp, d
    string scalar dd, ext
    known = (T[5] != "")
    if (!known) return(J(1, 0, ""))
    hr = 0
    hp = 0
    for (i = 1; i <= length(files); i++) {
        if (strpos(files[i], "/")) continue
        if (ustrregexm(files[i], "\.[Rr]$")) hr = 1
        if (substr(files[i], -3, 3) == ".py") hp = 1
    }
    out = J(1, 0, "")
    for (d = 1; d <= 2; d++) {
        if (d == 1 & !hr) continue
        if (d == 2 & !hp) continue
        dd = (d == 1 ? "r/R" : "python/src")
        ext = (d == 1 ? "\.[Rr]$" : "\.py$")
        (void) _csov_git(T[1], "-c core.quotepath=off ls-tree --name-only " + T[3] + " " + dd + "/", L)
        A = J(1, 0, "")
        for (i = 1; i <= cols(L); i++) A = A, _csov_base(L[i])
        (void) _csov_git(T[1], "-c core.quotepath=off ls-tree --name-only " + T[5] + " " + dd + "/", L)
        B = J(1, 0, "")
        for (i = 1; i <= cols(L); i++) B = B, _csov_base(L[i])
        for (i = 1; i <= cols(A); i++) if (!_csov_in(A[i], B) & ustrregexm(A[i], ext)) out = out, A[i]
    }
    flat = J(1, 0, "")
    out = _csov_uniq(out)
    for (i = 1; i <= cols(out); i++) if (!_csov_in(out[i], files)) flat = flat, out[i]
    return(_csov_sorted(flat))
}

// Run the consumer's tests from the repository root: the exit status.
real scalar _csov_run_tests(string scalar root, string vector cmd, real scalar verbose)
{
    string scalar bat, st, out, s, line, prog, args, x
    real scalar i, code
    string rowvector L
    prog = cmd[1]
    if (!_csov_which(prog) & _csov_isfile(root + "/" + prog)) prog = root + "/" + prog
    args = ""
    for (i = 2; i <= length(cmd); i++) {
        x = cmd[i]
        args = args + " " + (strpos(x, " ") ? _csov_q(x) : x)
    }
    st = _csov_tmpname()
    out = _csov_tmpname()
    if (c("os") == "Windows") {
        bat = _csov_tmpname() + ".bat"
        line = "@cd /d " + _csov_q(subinstr(root, "/", char(92))) + char(13) + char(10) +
            "@" + (strpos(prog, " ") ? _csov_q(prog) : prog) + subinstr(args, "%", "%%") + " >" + _csov_q(out) + " 2>&1" + char(13) + char(10) +
            "@>" + _csov_q(st) + " echo %ERRORLEVEL%" + char(13) + char(10)
        _csov_writef(bat, line)
        stata("quietly shell call " + _csov_q(bat))
        unlink(bat)
    }
    else {
        stata("quietly shell cd " + _csov_q(root) + " && " + _csov_q(prog) + args + " >" + _csov_q(out) +
            " 2>&1; echo $" + "? >" + _csov_q(st))
    }
    if (verbose & _csov_readf(out, s)) {
        L = _csov_lines(s)
        for (i = 1; i <= cols(L); i++) _csov_say(L[i])
    }
    if (!_csov_readf(st, s)) return(127)
    code = strtoreal(strtrim(subinstr(subinstr(s, char(13), ""), char(10), "")))
    return(code < . ? code : 127)
}

void _csov_update()
{
    transmorphic M, M2, M3
    string scalar fn, tv, lsrc, tag, pinned, frm, top, rel, br, base, root, x, mbytes, s2, s, block
    string scalar tests_s, tests_text, a, up, msg, back, sha, gitdir, body_file, rem, cur, where, j
    string rowvector L, E, problems, dirty, d2, add, tc, news, flagged, pre_files, gone, kept, drop
    string rowvector listed, drop_listed, not_taken, files2, mlines, files, check, bad, remotes, cmds
    string rowvector lt, acts_f, acts_a, tmp, upd, added, skipped, rows_, nn
    string rowvector T
    string matrix pre, R, dummy, want, H
    string colvector TB
    real colvector TF
    real scalar verbose, debug, dry, i, k, known, fb2, fb, st, isdirty, ends, ok, ntc, notest
    fn = "cso_toolkit_update"
    debug = strtoreal(st_local("__debug"))
    verbose = strtoreal(st_local("__verbose")) | debug
    dry = strtoreal(st_local("__dry"))
    tv = st_local("tag")
    if (!strtoreal(st_local("__allowed"))) {
        _csov_stop("WRITE_NOT_ALLOWED", fn, _csov_fname(fn) + "Forbidden in reviewer mode." + char(10) +
            "  Why: an update changes the vendored helpers, makes a branch and commits, a producer's decision." + char(10) +
            "  Fix: switch the profile to producer mode (dw_mode: producer in user_config.yml, or global " +
            "dw_apis_allowed true) before re-running; to inspect only, use " +
            `"cso_toolkit_diff, toolkitsource("<a local clone>")."', 459)
    }
    if (tv == "") {
        _csov_fail(_csov_fname(fn) + "@@target_version@@ is required." + char(10) +
            "  Why: an update names the release it moves to, chosen after reading its notes." + char(10) +
            "  Fix: pass a tag, e.g. cso_toolkit_update v0.16.0; cso_toolkit_check, noquiet shows the latest.", 198)
    }
    add = _csov_uniq(tokens(st_local("add")))
    for (i = 1; i <= cols(add); i++) {
        add[i] = subinstr(add[i], char(34), "")
        if (add[i] == "" | substr(add[i], -1, 1) == "/") {
            _csov_fail(_csov_fname(fn) + "add() must name files, e.g. add(dw_new.R)." + char(10) +
                "  Fix: pass the vendored names of the files to start vendoring (no folders).", 198)
        }
    }
    x = st_local("tests")
    notest = (x == "none")
    tc = (x == "default" | notest ? J(1, 0, "") : tokens(x))
    for (i = 1; i <= cols(tc); i++) tc[i] = subinstr(tc[i], char(34), "")
    _csov_require(M, fn)
    mdir = _csov_parent(_csov_mpath())
    lsrc = _csov_local(st_local("toolkitsource"))
    tag = _csov_target_tag(M, tv, lsrc, fn)
    pinned = _csov_mget(M, "pulled_version")
    frm = (pinned == "" ? "v?" : (ustrregexm(pinned, "^v?[0-9]") ? _csov_tag(pinned) : pinned))
    if (pinned != "" & _csov_norm_tag(pinned) == tag) {
        if (verbose) _csov_say(_csov_fname(fn) + "already at " + tag + ": nothing to update")
        _csov_rets("up_to_date", 1)
        return
    }
    if (_csov_behind(tag, pinned) == 1) {
        _csov_fail(_csov_fname(fn) + tag + " is older than the vendored " + frm + " (pulled_version)." + char(10) +
            "  Why: the update command only moves forward." + char(10) +
            "  Fix: pass a tag after " + frm + "; to go back, use cso_toolkit_pull " + tag +
            ", allowdowngrade noconfirm and commit by hand.", 198)
    }

    // --- the repository: root, branch, cleanliness, tests
    if (!_csov_have_git()) {
        _csov_fail(_csov_fname(fn) + "The update makes a branch and a commit, but git is not on the PATH." + char(10) +
            "  Fix: install git, or use cso_toolkit_sync and commit by hand.", 459)
    }
    ok = _csov_git(mdir, "rev-parse --show-toplevel", L)
    if (!ok | !cols(L)) {
        _csov_fail(_csov_fname(fn) + mdir + " is not in a git repository." + char(10) +
            "  Why: the update ends in a commit on a new branch." + char(10) +
            "  Fix: run it in the consumer's clone, or use cso_toolkit_sync where there is no git.", 459)
    }
    root = L[1]
    (void) _csov_git(mdir, "rev-parse --show-prefix", L)
    rel = (cols(L) ? L[1] : "")
    while (substr(rel, -1, 1) == "/") rel = substr(rel, 1, strlen(rel) - 1)
    if (rel == "") rel = "."
    br = (st_local("branch") != "" ? st_local("branch") : "chore/vendor-cso-toolkit-" + tag)
    if (!_csov_git2(root, "check-ref-format --branch " + _csov_q(br), L, E)) {
        _csov_fail(_csov_fname(fn) + "branch() must be one valid branch name." + char(10) +
            "  Fix: pass e.g. branch(chore/vendor-cso-toolkit-" + tag + "), or leave it out.", 198)
    }
    problems = J(1, 0, "")
    ok = _csov_git(root, "symbolic-ref --quiet --short HEAD", L)
    base = (ok & cols(L) ? L[1] : "")
    if (base == "") {
        _csov_refuse(dry, problems, _csov_fname(fn) + "HEAD is detached in " + root + "." + char(10) +
            "  Why: the update branches from the branch its pull request will go into." + char(10) +
            "  Fix: switch to that branch (e.g. git switch main) and run it again.")
    }
    if (_csov_git(root, "rev-parse --verify --quiet refs/heads/" + br, L)) {
        _csov_refuse(dry, problems, _csov_fname(fn) + "Branch " + br + " already exists." + char(10) +
            "  Why: the update makes its own branch, so an earlier attempt is never mixed in." + char(10) +
            "  Fix: delete or rename that branch if it is an abandoned attempt (git branch -D " + br +
            "), or pass another branch().")
    }
    (void) _csov_git(root, "status --porcelain --untracked-files=no", L)
    (void) _csov_git(mdir, "status --porcelain --untracked-files=all -- .", d2)
    dirty = _csov_uniq((L, d2))
    if (cols(dirty)) {
        _csov_refuse(dry, problems, _csov_fname(fn) + root + " has uncommitted changes:" + char(10) + "   " +
            _csov_join(dirty[1..min((10, cols(dirty)))], char(10) + "   ") + char(10) +
            "  Why: the update is one reviewable commit on a new branch, and the tests run on the working " +
            "tree, so it starts from a clean one (tracked files, and everything in " + rel + "/)." + char(10) +
            "  Fix: commit or stash those changes, then run it again (dryrun to look first).")
    }
    if (notest) {
        ntc = 0
        tests_text = "turned off"
    }
    else if (!cols(tc)) {
        if (_csov_isfile(root + "/tools/check")) {
            tc = ("sh", "tools/check")
            tests_text = ""
        }
        else tests_text = "none found (no tools/check in the repository)"
    }
    else tests_text = ""
    if (cols(tc)) {
        if (!_csov_which(tc[1]) & !_csov_isfile(root + "/" + tc[1])) {
            _csov_refuse(dry, problems, _csov_fname(fn) + "The test command's program, " + tc[1] +
                ", is not on the PATH." + char(10) +
                "  Why: the update runs the tests before it commits." + char(10) +
                "  Fix: put it on the PATH (sh comes with Git for Windows), pass testcommand(<program> ...), " +
                "or notest to commit without tests.")
        }
    }

    // --- the release, its notes and the plan
    T = _csov_tree(_csov_mget(M, "source"), tag, lsrc, fn, pinned, _csov_mget(M, "pulled_commit"), debug)
    _csov_settree(T)
    _csov_news_show(fn, T, pinned, tag, verbose, news, flagged)
    pre = _csov_diff_core(M, mdir, T, fn, TB, TF)
    pre_files = (rows(pre) ? pre[., 1]' : J(1, 0, ""))
    gone = J(1, 0, "")
    for (i = 1; i <= rows(pre); i++) if (pre[i, 2] == "missing_upstream") gone = gone, pre[i, 1]
    kept = J(1, 0, "")
    drop = J(1, 0, "")
    for (i = 1; i <= cols(gone); i++) {
        if (_csov_keep_gone(gone[i], M, T, mdir, fn, pre_files)) kept = kept, gone[i]
        else drop = drop, gone[i]
    }
    listed = _csov_mitems(M, "vendored")
    drop_listed = J(1, 0, "")
    for (i = 1; i <= cols(listed); i++) if (_csov_in(listed[i], drop)) drop_listed = drop_listed, listed[i]
    for (i = 1; i <= cols(add); i++) {
        a = add[i]
        if (_csov_in(a, pre_files) & !_csov_in(a, drop)) {
            _csov_fail(_csov_fname(fn) + a + " is already vendored." + char(10) +
                "  Fix: leave it out of add(); the update refreshes it anyway.", 198)
        }
        tmp = J(1, 0, "")
        for (k = 1; k <= cols(listed); k++) if (!_csov_in(listed[k], drop_listed)) tmp = tmp, listed[k]
        up = _csov_upath_try(a, fn, (tmp, add), msg)
        if (up == "" | !_csov_blob(T[1], T[3], up, cur)) {
            where = (up != "" ? " (looked for " + up + ")" : "")
            _csov_fail(_csov_fname(fn) + a + " is not a file of cso-toolkit " + tag + where + "." + char(10) +
                "  Why: add() takes files of the release (*.R from r/R/, *.py from python/src/)." + char(10) +
                "  Fix: check the name against the release notes; cso_toolkit_diff " + tag +
                " lists what the release has for the files you vendor.", 198)
        }
        if (fileexists(mdir + "/" + a) | direxists(mdir + "/" + a)) {
            _csov_fail(_csov_fname(fn) + a + " is already in " + mdir + ", but not vendored." + char(10) +
                "  Why: the pull would overwrite it with the release's copy." + char(10) +
                "  Fix: move or rename that file first, or list it under @@vendored:@@ by hand if it is the " +
                "release's file.", 198)
        }
    }
    not_taken = _csov_new_upstream(T, (pre_files, add), known)
    M2 = _csov_mcopy(M)
    tmp = J(1, 0, "")
    for (k = 1; k <= cols(listed); k++) if (!_csov_in(listed[k], drop_listed)) tmp = tmp, listed[k]
    asarray(M2, "vendored", ("l", tmp, add))
    mbytes = ""
    if (cols(drop_listed) | cols(add)) mbytes = _csov_manifest_vendored(_csov_mpath(), listed, drop_listed, add, fn)
    files2 = J(1, 0, "")
    tmp = _csov_vfiles(M2, mdir, T, fn)
    for (i = 1; i <= cols(tmp); i++) if (!_csov_in(tmp[i], drop)) files2 = files2, tmp[i]
    for (i = 1; i <= cols(files2); i++) (void) _csov_upath(files2[i], fn, files2)
    if (cols(drop_listed) | cols(add)) s2 = mbytes
    else (void) _csov_readf(_csov_mpath(), s2)
    mlines = _csov_mlines(s2, ends)
    fb2 = _csov_fblock_at(mlines)
    if (fb2) {
        dummy = (cols(files2) ? (files2', J(cols(files2), 1, 64 * "0")) : J(0, 2, ""))
        if (!_csov_dict_eq(dummy, _csov_fblock_read(_csov_fblock_set(mlines, fb2, dummy), fb2))) {
            _csov_fail(_csov_fname(fn) + "The manifest's files: block cannot be rewritten for the update." + char(10) +
                `"  Why: a line of the block cannot be read as @@file: "sha256"@@, so after the pull it "' +
                "would not list exactly the vendored files." + char(10) +
                `"  Fix: write the block as one @@file: "sha256"@@ line per vendored file (or remove it), "' +
                "commit, and run the update again. Nothing was changed.", 459)
        }
    }
    tests_s = (cols(tc) ? _csov_join(tc, " ") : tests_text)
    if (verbose) {
        _csov_say(_csov_join((_csov_fname(fn) + "plan " + frm + " -> " + tag + " in " + root +
            ", on a new branch " + br + " from " + (base != "" ? base : "<detached HEAD>") + ":",
            "   drop (not in " + tag + "): " + _csov_strl(drop),
            "   keep (not in " + tag + "; edited here, or not from " + frm + "): " + _csov_strl(kept),
            "   add (add()): " + _csov_strl(add),
            "   new in " + tag + ", not taken: " + (!known ? "cannot tell (the pulled_version tag is not readable)" :
                _csov_strl(not_taken) + (cols(not_taken) ? " (pass add() to take them)" : "")),
            "   tests: " + tests_s), char(10)))
    }

    if (dry) {
        (void) _csov_pull(fn, tag, 0, 1, st_local("toolkitsource"), 0, verbose, debug, 0, M2, 1, T, 1, drop, R, nn)
        if (verbose) {
            _csov_say(_csov_fname(fn) + "dry run: " + (cols(problems) ? "a real run would stop: " +
                _csov_join(problems, "; ") : "a real run would go ahead. Nothing written, no branch made."))
        }
        _csov_frame(R, M2, T, 1)
        _csov_update_ret(frm, tag, br, base, "", drop, kept, add, not_taken, known, tests_s, news)
        _csov_rets("nproblems", cols(problems))
        for (i = 1; i <= cols(problems); i++) _csov_ret("problem" + strofreal(i), problems[i])
        return
    }

    // --- branch, drops and adds, pull
    if (!_csov_git2(root, "checkout --quiet -b " + _csov_q(br), L, E)) {
        _csov_fail(_csov_fname(fn) + "git could not make the branch " + br + ":" + char(10) + "   " +
            _csov_join(_csov_tail(E, 3), char(10) + "   ") + char(10) +
            "  Fix: resolve what git reports and run it again; nothing was changed.", 459)
    }
    back = "nothing is committed. Inspect with git status on " + br + "; to abandon, run git checkout -f " +
        (base != "" ? base : "<your branch>") + ", then git branch -D " + br + ", and delete any file the " +
        "update added (git status lists them)"
    if (cols(drop_listed) | cols(add)) _csov_atomic(mbytes, _csov_mpath())
    for (i = 1; i <= cols(drop); i++) if (fileexists(mdir + "/" + drop[i])) unlink(mdir + "/" + drop[i])
    (void) _csov_pull(fn, tag, 0, 0, st_local("toolkitsource"), 0, verbose, debug, 0, M2, 1, T, 1, drop, R, nn)

    // --- verify
    if (!_csov_load(M3)) M3 = asarray_create()
    files = _csov_vfiles(M3, mdir, T, fn)
    check = J(1, 0, "")
    for (i = 1; i <= rows(R); i++) if (R[i, 5] != "skipped_local_edit" & R[i, 5] != "kept") check = check, R[i, 1]
    bad = J(1, 0, "")
    for (i = 1; i <= cols(check); i++) {
        up = _csov_upath(check[i], fn, files)
        if (!_csov_readf(mdir + "/" + check[i], cur) | !_csov_blob(T[1], T[3], up, s)) bad = bad, check[i]
        else if (!_csov_same(cur, s)) bad = bad, check[i]
    }
    for (i = 1; i <= cols(files); i++) if (!_csov_in(files[i], R[., 1]')) bad = bad, files[i]
    (void) _csov_readf(_csov_mpath(), s)
    lt = _csov_mlines(s, ends)
    fb = _csov_fblock_at(lt)
    block = "no files: block"
    if (fb) {
        want = J(0, 2, "")
        for (i = 1; i <= cols(files); i++) if (_csov_readf(mdir + "/" + files[i], cur)) want = want \ (files[i], _csov_sha(cur))
        block = (_csov_dict_eq(want, _csov_fblock_read(lt, fb)) ? "the files: block matches the files on disk" :
            "the files: block does NOT match the files on disk")
    }
    if (cols(bad) | strpos(block, "NOT")) {
        _csov_fail(_csov_fname(fn) + "The update did not verify." + char(10) +
            "   files that differ from " + tag + ": " + (cols(bad) ? _csov_join(bad, ", ") : "none") + char(10) +
            "   " + block + char(10) +
            "  Why: after the pull every vendored file (local edits aside) should be the tag's bytes, and " +
            "the files: block should list the files on disk." + char(10) +
            "  Fix: " + back + ".", 459)
    }
    verified = strofreal(cols(check)) + " vendored file(s) match " + tag + ", line endings aside; " + block

    // --- stage, test, commit
    if (!_csov_git2(root, "add -A -- " + _csov_q(rel), L, E)) {
        _csov_fail(_csov_fname(fn) + "git add failed:" + char(10) + "   " +
            _csov_join(_csov_tail(E, 3), char(10) + "   ") + char(10) +
            "  Fix: " + back + ".", 459)
    }
    if (cols(tc)) {
        if (verbose) _csov_say(_csov_fname(fn) + "running the tests: " + tests_s)
        st = _csov_run_tests(root, tc, verbose)
        if (st != 0) {
            _csov_fail(_csov_fname(fn) + "The tests failed (" + tests_s + " exited with " + strofreal(st) + ")." + char(10) +
                "  Why: the update commits only after the consumer's tests pass on it." + char(10) +
                "  Fix: the update is staged on " + br + "; fix the failure there and commit by hand, or " +
                substr(back, strlen("nothing is committed. ") + 1, .) + ".", 459)
        }
        tests_text = "passed: " + tests_s
    }
    upd = J(1, 0, "")
    added = J(1, 0, "")
    skipped = J(1, 0, "")
    for (i = 1; i <= rows(R); i++) {
        if (R[i, 5] == "updated") upd = upd, R[i, 1]
        if (R[i, 5] == "added") added = added, R[i, 1]
        if (R[i, 5] == "skipped_local_edit") skipped = skipped, R[i, 1]
    }
    rows_ = ("Updated: " + _csov_strl(upd), "Added: " + _csov_strl(added), "Dropped: " + _csov_strl(drop),
        "Skipped, local edits: " + _csov_strl(skipped),
        "Kept, not in " + tag + " (edited here, or not from " + frm + "): " + _csov_strl(kept),
        "New in " + tag + ", not taken: " + (!known ? "cannot tell (the pulled_version tag is not readable)" :
            _csov_strl(not_taken)),
        "Verified: " + verified, "Tests: " + tests_text)
    title = "Update cso-toolkit " + frm + " -> " + tag
    message = _csov_join((title, "", "Release: " + _csov_mget(M, "source") + " " + tag + " (" +
        substr(T[3], 1, 7) + ")", rows_), char(10)) + char(10)
    body = _csov_join(("Updates the vendored cso-toolkit from " + frm + " to " + tag + " (" +
        _csov_mget(M, "source") + ", commit " + char(96) + substr(T[3], 1, 7) + char(96) + "), made with " +
        char(96) + "cso_toolkit_update()" + char(96) + ".", "", "- " :+ rows_, "",
        (cols(flagged) ? ("Release notes flagged Breaking or Changed (read them before merging):", "- " :+ flagged) :
        ("Release notes flagged Breaking or Changed: none."))), char(10)) + char(10)
    x = _csov_tmpname()
    _csov_writef(x, message)
    ok = _csov_git2(root, "commit --quiet -F " + _csov_q(x), L, E)
    if (!ok) {
        _csov_fail(_csov_fname(fn) + "git did not commit (a hook may have refused):" + char(10) + "   " +
            _csov_join(_csov_tail((L, E), 5), char(10) + "   ") + char(10) +
            "  Fix: the update is staged on " + br + "; resolve what git reports and commit by hand, or " +
            substr(back, strlen("nothing is committed. ") + 1, .) + ".", 459)
    }
    (void) _csov_git(root, "rev-parse HEAD", L)
    sha = (cols(L) ? L[1] : "")

    // --- the next steps: printed, not run
    ok = _csov_git(root, "rev-parse --absolute-git-dir", L)
    gitdir = (ok & cols(L) ? L[1] : root + "/.git")
    body_file = gitdir + "/CSO_TOOLKIT_UPDATE_PR.md"
    _csov_writef(body_file, body)
    (void) _csov_git(root, "remote", remotes)
    rem = (_csov_in("origin", remotes) ? "origin" : (cols(remotes) ? remotes[1] : "<remote>"))
    cmds = (direxists(root + "/.checks") ? ("sh tools/check --record") : J(1, 0, ""))
    cmds = cmds, "git push -u " + rem + " " + br, "gh pr create --base " + base + " --head " + br +
        " --title " + _csov_q(title) + " --body-file " + _csov_q(body_file)
    if (verbose) {
        _csov_say(_csov_join((_csov_fname(fn) + "committed " + substr(sha, 1, 7) + " on " + br + ": " +
            _csov_q(title) + ". Nothing pushed.", "Read the change (git show --stat), then push and open the pull request:",
            "   " :+ cmds, "", "pull-request body (" + body_file + "):", "", body), char(10)))
    }
    _csov_frame(R, M2, T, 1)
    _csov_update_ret(frm, tag, br, base, sha, drop, kept, add, not_taken, known, tests_text, news)
    _csov_ret("updated", _csov_mlist(upd))
    _csov_ret("added", _csov_mlist(added))
    _csov_ret("skipped", _csov_mlist(skipped))
    _csov_ret("verified", verified)
    _csov_ret("message", message)
    _csov_ret("pr_body", body)
    _csov_ret("pr_body_file", body_file)
    _csov_rets("ncommands", cols(cmds))
    for (i = 1; i <= cols(cmds); i++) _csov_ret("command" + strofreal(i), cmds[i])
}

void _csov_refuse(real scalar dry, string rowvector problems, string scalar text)
{
    string scalar first
    if (!dry) _csov_fail(text, 459)
    first = _csov_split(_csov_t(text), char(10))[1]
    if (ustrregexm(first, "^\[[^\]]*\] ")) first = substr(first, strlen(ustrregexs(0)) + 1, .)
    problems = problems, first
}

real scalar _csov_keep_gone(string scalar f, transmorphic M, string rowvector T, string scalar mdir,
                            string scalar fn, string rowvector pre_files)
{
    string scalar was, cur
    if (_csov_in_edits(f, _csov_mitems(M, "local_edits")) | T[5] == "") return(1)
    if (!_csov_blob(T[1], T[5], _csov_upath(f, fn, pre_files), was)) return(1)
    if (_csov_readf(mdir + "/" + f, cur)) if (!_csov_same(cur, was)) return(1)
    return(0)
}

void _csov_update_ret(string scalar frm, string scalar tag, string scalar br, string scalar base,
                      string scalar commit, string rowvector drop, string rowvector kept,
                      string rowvector add, string rowvector not_taken, real scalar known,
                      string scalar tests, string rowvector news)
{
    real scalar i
    _csov_ret("from", frm)
    _csov_ret("to", tag)
    _csov_ret("branch", br)
    _csov_ret("base", base)
    _csov_ret("commit", commit)
    _csov_ret("dropped", _csov_mlist(drop))
    _csov_ret("kept", _csov_mlist(kept))
    _csov_ret("added", _csov_mlist(add))
    _csov_ret("not_taken", _csov_mlist(not_taken))
    _csov_rets("not_taken_known", known)
    _csov_ret("tests", tests)
    _csov_rets("nnews", cols(news))
    for (i = 1; i <= cols(news); i++) _csov_ret("news" + strofreal(i), news[i])
}

// The release last read (the frame reports its tag and commit).
void _csov_settree(string rowvector T)
{
    external string rowvector _csov_T
    _csov_T = T
}

string rowvector _csov_lasttree()
{
    external string rowvector _csov_T
    return(_csov_T)
}

// ---- entry -------------------------------------------------------------------------------------------

void _csov_main(string scalar sub)
{
    external string scalar _csov_fn
    external transmorphic _csov_B, _csov_R
    external string rowvector _csov_RN, _csov_T
    external string colvector _csov_W
    _csov_fn = "cso_toolkit_" + sub
    _csov_B = asarray_create()
    _csov_R = asarray_create()
    _csov_RN = J(1, 0, "")
    _csov_T = J(1, 5, "")
    _csov_W = J(0, 1, "")
    if (sub == "check") _csov_check()
    else if (sub == "diff") _csov_diff()
    else if (sub == "pull") _csov_pullcmd(0)
    else if (sub == "sync") _csov_pullcmd(1)
    else if (sub == "update") _csov_update()
    _csov_publish()
}

end
