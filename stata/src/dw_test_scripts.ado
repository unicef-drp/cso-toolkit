*! version 1.0 14DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_test_scripts -- the contract auditor for Stata do-files and ado-files.
*
* Stata sibling of R/Python dw_test_scripts(). Scans .do and .ado files for
* direct calls to the raw file-IO and network commands the toolkit wraps
* (use, save, merge, append, joinby, cross, import/export delimited,
* import/export excel, other imports, infile, infix, file open, yaml read,
* copy from a URL, a file read from a URL, sdmxuse, wbopendata, a shell
* download), and for setting $dw_mode or switching live API calls on,
* and reports one row per violation. Scripts should call dw_use / dw_save
* for file IO and dw_api_fetch for external data.
*
*   dw_test_scripts <path> [, pattern() norecursive ignorefiles() ignoredirs()
*       customrules() erroronviolation clear]
*
* <path> is a folder (scanned for files matching pattern(), default
* \.(do|ado)$, case ignored) or one file. Each line is matched after its
* string literals ("..." and compound `"..."') are blanked to "" and its
* comments (* at the start of a line, // and block comments) are removed, so a
* string or a comment never matches; a rule marked raw sees the strings.
* A comment // cso-allow: <id>[, <id>] (or in /* */) on a line silences those
* rules on it; in a string it does nothing. Files and folders whose name
* starts with a dot are not read.
* Only io and api violations fail the audit (erroronviolation, error 459).
*
* Returns r(N) (violations), r(nfiles) (files scanned) and the frame as
* r(file#), r(line#), r(rule#), r(family#), r(message#), r(suggest#),
* r(snippet#); clear replaces the data in memory with it (variables file,
* line, rule, family, message, suggest, snippet).

cap program drop dw_test_scripts
program define   dw_test_scripts, rclass
    version 16
    syntax anything(name=path id="path") [, PATtern(string) noRECursive ///
        IGNOREFiles(string asis) IGNOREDirs(string asis) CUSTOMrules(string asis) ///
        ERRORonviolation CLEAR]
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")
    local path `path'
    local path = subinstr(`"`path'"', "\", "/", .)
    while length(`"`path'"') > 1 & substr(`"`path'"', -1, 1) == "/" & substr(`"`path'"', -2, 1) != ":" {
        local path = substr(`"`path'"', 1, length(`"`path'"') - 1)
    }
    mata: st_local("isdir", strofreal(direxists(st_local("path"))))
    mata: st_local("isfile", strofreal(fileexists(st_local("path"))))
    if !`isdir' & !`isfile' {
        noi di as error `"{phang}[cso_toolkit.dw_test_scripts] Path not found: `path'{p_end}"'
        noi di as error `"{phang}  Fix: pass an existing file or folder. Relative paths resolve against `c(pwd)'.{p_end}"'
        error 601
    }
    if `"`pattern'"' == "" local pattern "\.(do|ado)$"
    if `"`ignorefiles'"' == "" {
        local ignorefiles dw_use.ado dw_save.ado dw_stage.ado dw_fetch_inputs.ado ///
            dw_check_deposit.ado dw_api_fetch.ado dw_load_config.ado ///
            dw_test_scripts.ado dw_generate_markdown_report.ado dw_profile_create.ado ///
            dw_profile_review.ado _dw_url_freeze.ado _dw_csv_write.ado _cso_vendor.ado
    }
    if `"`ignoredirs'"' == "" local ignoredirs .git node_modules
    if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_test_scripts] auditing scripts under `path'{p_end}"'
    if `debug' noi di as txt `"{pstd}dw_test_scripts: pattern=`pattern' recursive=`=("`recursive'" == "")'{p_end}"'

    * The files, relative to path, walked in Stata (Mata has no directory listing).
    local files ""
    local nf 0
    if `isdir' {
        local nd 1
        local dir1 ""
        local id 0
        while `id' < `nd' {
            local ++id
            local rel `"`dir`id''"'
            local here = cond(`"`rel'"' == "", `"`path'"', `"`path'/`rel'"')
            local fs : dir `"`here'"' files "*", respectcase
            local fs : list sort fs
            foreach f of local fs {
                if substr(`"`f'"', 1, 1) == "." continue
                if !ustrregexm(`"`f'"', `"(?i)`pattern'"') continue
                if `:list f in ignorefiles' continue
                local ++nf
                local file`nf' = cond(`"`rel'"' == "", `"`path'/`f'"', `"`path'/`rel'/`f'"')
            }
            if "`recursive'" == "" {
                local ds : dir `"`here'"' dirs "*", respectcase
                local ds : list sort ds
                foreach s of local ds {
                    if substr(`"`s'"', 1, 1) == "." continue
                    if `:list s in ignoredirs' continue
                    local ++nd
                    local dir`nd' = cond(`"`rel'"' == "", `"`s'"', `"`rel'/`s'"')
                }
            }
        }
    }
    else {
        local nf 1
        local file1 `"`path'"'
    }
    if `debug' noi di as txt `"{pstd}dw_test_scripts: files=`nf'{p_end}"'

    * Mata scans, leaving the frame in locals (r() set from Mata would be
    * replaced when this rclass program returns).
    local __n 0
    local __err ""
    mata: _dwts_run(`nf', st_local("customrules"))
    if `"`__err'"' != "" {
        noi di as error `"{phang}[cso_toolkit.dw_test_scripts] `__err'{p_end}"'
        noi di as error `"{phang}  Why: every rule needs an id, a family, a pattern, a message and a suggestion.{p_end}"'
        noi di as error `"{phang}  Fix: pass customrules(("id" "family" "pattern" "message" "suggest") ...), adding "raw" as a sixth word for a rule that sees string literals.{p_end}"'
        error 198
    }

    if `verbose' {
        noi di as txt _n "cso-toolkit contract audit"
        noi di as txt "{hline 72}"
        noi di as txt "Files scanned : `nf'"
        noi di as txt "Violations    : `__n'"
        if `__n' > 0 {
            noi di ""
            forvalues i = 1/`__n' {
                noi di as txt `"[`__rule`i''] `__file`i'':`__line`i''"'
                noi di as txt `"  `__message`i''"'
                noi mata: printf("{txt}  > %s\n", _dwts_smcl(st_local("__snippet`i'")))
                noi di as txt `"  -> `__suggest`i''"' _n
            }
        }
        else noi di as txt "[OK] Clean."
        noi di as txt "{hline 72}"
    }

    if "`erroronviolation'" != "" & `__nfail' > 0 {
        noi di as error `"{phang}[cso_toolkit.dw_test_scripts] Contract audit failed: `__nfail' io/api violation(s) across `__nfailfiles' file(s).{p_end}"'
        noi di as error `"{phang}  Offending files`__more':{p_end}"'
        forvalues i = 1/`__noff' {
            noi di as error `"{phang2}`__off`i''{p_end}"'
        }
        noi di as error `"{phang}  Fix: replace the raw IO and network commands with their cso-toolkit equivalents (dw_use / dw_save / dw_api_fetch). For the rare legitimate exception, append // cso-allow: <rule-id> to the line.{p_end}"'
        error 459
    }

    if "`clear'" != "" {
        clear
        quietly set obs `__n'
        foreach v in file rule family message suggest snippet {
            quietly gen strL `v' = ""
        }
        quietly gen long line = .
        order file line rule family message suggest snippet
        mata: for (_dwts_i = 1; _dwts_i <= `__n'; _dwts_i++) { ///
            st_sstore(_dwts_i, ("file", "rule", "family", "message", "suggest", "snippet"), ///
                (st_local("__file" + strofreal(_dwts_i)), st_local("__rule" + strofreal(_dwts_i)), ///
                 st_local("__family" + strofreal(_dwts_i)), st_local("__message" + strofreal(_dwts_i)), ///
                 st_local("__suggest" + strofreal(_dwts_i)), st_local("__snippet" + strofreal(_dwts_i)))); ///
            st_store(_dwts_i, "line", strtoreal(st_local("__line" + strofreal(_dwts_i)))); }
        quietly compress
    }

    if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_test_scripts] done: `__n' violation(s) across `__nvfiles' file(s){p_end}"'
    return scalar N = `__n'
    return scalar nfiles = `nf'
    forvalues i = `__n'(-1)1 {
        foreach v in file rule family message suggest snippet {
            return local `v'`i' : copy local __`v'`i'
        }
        return scalar line`i' = `__line`i''
    }
end

capture mata: mata drop _dwts_run()
capture mata: mata drop _dwts_rules()
capture mata: mata drop _dwts_custom()
capture mata: mata drop _dwts_code()
capture mata: mata drop _dwts_blank()
capture mata: mata drop _dwts_lines()
capture mata: mata drop _dwts_smcl()

mata:

// Text shown as it is in SMCL output: braces escaped.
string scalar _dwts_smcl(string scalar s)
{
    s = subinstr(s, "{", char(1))
    s = subinstr(s, "}", "{c )-}")
    return(subinstr(s, char(1), "{c -(}"))
}

// The built-in rules: id, family, pattern, message, suggest, raw ("1").
// A command is the first word of a line, after quietly / noisily / capture.
string matrix _dwts_rules()
{
    string scalar p, q
    string matrix R
    p = "^\s*(?:(?:quietly|quiet|qui|noisily|noi|capture|cap)\b\s*:?\s*)*"
    R = J(0, 6, "")
    R = R \ ("io-use", "io", p + "use\b",
        "Direct .dta read.", "dw_use, filename(...) path(...)", "")
    R = R \ ("io-save", "io", p + "(?:save|saveold)\b",
        "Direct .dta write.", "dw_save, filename(...) path(...) idvars(...)", "")
    R = R \ ("io-merge", "io", p + "(?:mer(?:ge?)?|joinby|cross)\b",
        "Direct read of the other file of a merge.",
        "dw_merge, or dw_use the other file and merge from a tempfile with // cso-allow: io-merge.", "")
    R = R \ ("io-append", "io", p + "app(?:e(?:nd?)?)?\b",
        "Direct read of the file to append.",
        "dw_use the other file, and append it from a tempfile with // cso-allow: io-append.", "")
    R = R \ ("io-import-delimited", "io", p + "(?:import\s+delim(?:ited)?|insheet)\b",
        "Direct CSV read.", "dw_use, filename(...) path(...)", "")
    R = R \ ("io-export-delimited", "io", p + "(?:export\s+delim(?:ited)?|outsheet)\b",
        "Direct CSV write.", "dw_save, filename(....csv) path(...) idvars(...)", "")
    R = R \ ("io-xlsx", "io", p + "(?:import|export)\s+exc(?:el)?\b",
        "Direct Excel read / write.", "dw_use / dw_save -- they dispatch on .xlsx.", "")
    R = R \ ("io-import-other", "io",
        p + "(?:(?:import|export)\s+(?:sas|sasxport5|sasxport8|spss|dbase)|infile|infix)\b",
        "Direct read / write of a SAS, SPSS, dBase or fixed-format file.",
        "dw_use on a .dta or .csv copy, or mark the import with // cso-allow: io-import-other.", "")
    R = R \ ("io-file-open", "io", p + "file\s+open\b",
        "Raw file open.",
        "dw_use / dw_save for data; for a log or a scratch file, add // cso-allow: io-file-open.", "")
    R = R \ ("io-yaml", "io", "(?<![A-Za-z0-9_.])yaml\s+(?:read|write)\b",
        "Direct YAML read / write.",
        "dw_load_config for user_config.yml (a profile may add // cso-allow: io-yaml).", "")
    R = R \ ("api-copy-url", "api", p + "copy\s+[" + char(96) + char(34) + "']*(?:https?|ftp)://",
        "copy from a URL bypasses the cache.",
        "dw_api_fetch <api>, fetchkey(...) url(...), or dw_use on an allowlisted URL (frozen once).", "1")
    R = R \ ("api-url-read", "api",
        p + "(?:use|import\s+\w+|insheet|infile|infix)\b.*[" + char(96) + char(34) + "'](?:https?|ftp)://",
        "File read from a URL bypasses the frozen copy.",
        "dw_use on an allowlisted URL (dw_default_unicef_allowlist), or dw_api_fetch.", "1")
    R = R \ ("api-sdmx", "api", "(?<![A-Za-z0-9_.])sdmxuse\b",
        "Direct sdmxuse call.", "dw_api_fetch in R or Python (api sdmx); the same call then reads the cache here.", "")
    R = R \ ("api-wbopendata", "api", "(?<![A-Za-z0-9_.])wbopendata\b",
        "Direct wbopendata call.", "dw_api_fetch in R or Python (api wb); the same call then reads the cache here.", "")
    R = R \ ("api-download", "api",
        p + "(?:shell|winexec|!)\s*.*\b(?:curl|wget|Invoke-WebRequest|iwr)\b",
        "A shell download bypasses the cache.",
        "dw_api_fetch csv, fetchkey(...) url(...), and read the cached file.", "")
    // $dw_mode and $dw_apis_allowed; "reviewer" and false only take away.
    q = "\s*=?\s*[" + char(96) + char(34) + "]*"
    R = R \ ("api-mode", "api",
        p + "gl(?:o(?:b(?:al?)?)?)?\s+(?:dw_mode\b(?!" + q + "reviewer\b)|dw_apis_allowed\b(?!\s*$|" + q + "(?:false|0)\b))",
        "A script sets the session's mode, or switches live API calls on.",
        "leave both to the profile, which reads user_config.yml.", "1")
    return(R)
}

// customrules(("id" "family" "pattern" "message" "suggest" ["raw"]) ...):
// the rules, or one row ("!", message) when one is malformed.
string matrix _dwts_custom(string scalar s)
{
    string matrix R
    string rowvector w
    string scalar c, tok
    real scalar i, n, depth, q
    R = J(0, 6, "")
    n = strlen(s)
    i = 1
    depth = 0
    w = J(1, 0, "")
    while (i <= n) {
        c = substr(s, i, 1)
        if (c == "(") {
            if (depth) return(("!", "A custom rule holds a nested parenthesis outside quotes.", "", "", "", ""))
            depth = 1
            w = J(1, 0, "")
            i++
        }
        else if (c == ")") {
            if (!depth) return(("!", "A custom rule closes a parenthesis it did not open.", "", "", "", ""))
            depth = 0
            if (cols(w) < 5 | cols(w) > 6) {
                return(("!", "A custom rule has " + strofreal(cols(w)) +
                    " word(s), not five or six (id, family, pattern, message, suggest[, raw]).", "", "", "", ""))
            }
            if (cols(w) == 6) {
                if (w[6] != "raw") return(("!", "A custom rule's sixth word is " + w[6] + ", not raw.", "", "", "", ""))
                w[6] = "1"
            }
            else w = w, ""
            if (anyof(w[1..5], "")) return(("!", "A custom rule has an empty id, family, pattern, message or suggestion.", "", "", "", ""))
            R = R \ w
            i++
        }
        else if (c == " " | c == char(9)) i++
        else if (substr(s, i, 2) == char(96) + char(34)) {
            q = strpos(substr(s, i + 2, .), char(34) + "'")
            if (!q) return(("!", "A custom rule has an unclosed compound quote.", "", "", "", ""))
            tok = substr(s, i + 2, q - 1)
            i = i + 2 + q + 1
            if (!depth) return(("!", "A custom rule must be written in parentheses.", "", "", "", ""))
            w = w, tok
        }
        else if (c == char(34)) {
            q = strpos(substr(s, i + 1, .), char(34))
            if (!q) return(("!", "A custom rule has an unclosed quote.", "", "", "", ""))
            tok = substr(s, i + 1, q - 1)
            i = i + q + 1
            if (!depth) return(("!", "A custom rule must be written in parentheses.", "", "", "", ""))
            w = w, tok
        }
        else {
            q = i
            while (q <= n & !anyof((" ", char(9), "(", ")"), substr(s, q, 1))) q++
            tok = substr(s, i, q - i)
            i = q
            if (!depth) return(("!", "A custom rule must be written in parentheses.", "", "", "", ""))
            w = w, tok
        }
    }
    if (depth) return(("!", "A custom rule is not closed.", "", "", "", ""))
    return(R)
}

// A file's lines, without their line endings; empty when it cannot be read.
string colvector _dwts_lines(string scalar f)
{
    real scalar fh, n
    string scalar b
    string colvector L
    real scalar i
    fh = _fopen(f, "r")
    if (fh < 0) return(J(0, 1, ""))
    fseek(fh, 0, 1)
    n = ftell(fh)
    fseek(fh, 0, -1)
    b = (n > 0 ? fread(fh, n) : "")
    fclose(fh)
    if (b == "") return(J(0, 1, ""))
    b = subinstr(b, char(13) + char(10), char(10))
    b = subinstr(b, char(13), char(10))
    if (substr(b, -1, 1) == char(10)) b = substr(b, 1, strlen(b) - 1)
    L = J(0, 1, "")
    while ((i = strpos(b, char(10))) > 0) {
        L = L \ substr(b, 1, i - 1)
        b = substr(b, i + 1, .)
    }
    L = L \ b
    return(L)
}

// The code of a line with its comments removed (strings intact), and the
// comments in com; inblock carries an open block comment (Stata nests them)
// to the next line.
string scalar _dwts_code(string scalar line, real scalar inblock, string scalar com)
{
    string scalar out, c, c2
    real scalar i, n, st, cq
    out = ""
    n = strlen(line)
    i = 1
    st = 0                      // 0 code, 1 "...", 2 `"..."' (depth in cq)
    cq = 0
    com = ""
    if (!inblock & ustrregexm(line, "^\s*\*")) return("")
    while (i <= n) {
        c = substr(line, i, 1)
        c2 = substr(line, i, 2)
        if (inblock) {
            if (c2 == "/" + "*") { inblock++; com = com + c2; i = i + 2; continue; }
            if (c2 == "*" + "/") { inblock--; com = com + c2; i = i + 2; continue; }
            com = com + c
            i++
            continue
        }
        if (st == 1) {
            out = out + c
            if (c == char(34)) st = 0
            i++
            continue
        }
        if (st == 2) {
            if (c2 == char(96) + char(34)) { cq++; out = out + c2; i = i + 2; continue; }
            if (c2 == char(34) + "'") {
                cq--
                out = out + c2
                i = i + 2
                if (!cq) st = 0
                continue
            }
            out = out + c
            i++
            continue
        }
        if (c2 == char(96) + char(34)) { st = 2; cq = 1; out = out + c2; i = i + 2; continue; }
        if (c == char(34)) { st = 1; out = out + c; i++; continue; }
        if (c2 == "/" + "*") { inblock = 1; com = com + c2; i = i + 2; continue; }
        if (c2 == "//" & (i == 1 | anyof((" ", char(9)), substr(line, i - 1, 1)))) {
            com = com + substr(line, i, .)
            break
        }
        out = out + c
        i++
    }
    return(out)
}

// Each string literal of code ("..." and `"..."') blanked to "".
string scalar _dwts_blank(string scalar code)
{
    string scalar out, c, c2
    real scalar i, n, cq
    out = ""
    n = strlen(code)
    i = 1
    while (i <= n) {
        c = substr(code, i, 1)
        c2 = substr(code, i, 2)
        if (c2 == char(96) + char(34)) {
            cq = 1
            i = i + 2
            while (i <= n & cq) {
                if (substr(code, i, 2) == char(96) + char(34)) { cq++; i = i + 2; }
                else if (substr(code, i, 2) == char(34) + "'") { cq--; i = i + 2; }
                else i++
            }
            out = out + char(34) + char(34)
            continue
        }
        if (c == char(34)) {
            i++
            while (i <= n & substr(code, i, 1) != char(34)) i++
            i++
            out = out + char(34) + char(34)
            continue
        }
        out = out + c
        i++
    }
    return(out)
}

void _dwts_run(real scalar nf, string scalar custom)
{
    string matrix R, C
    string colvector L
    string scalar f, raw, code, com, blank, target, allow, snip
    string rowvector ids, failfiles, vfiles
    real scalar k, i, j, n, inblock, nfail, m
    R = _dwts_rules()
    if (strtrim(custom) != "") {
        C = _dwts_custom(custom)
        if (rows(C) & C[1, 1] == "!") {
            st_local("__err", C[1, 2])
            return
        }
        R = R \ C
    }
    n = 0
    nfail = 0
    failfiles = J(1, 0, "")
    vfiles = J(1, 0, "")
    for (k = 1; k <= nf; k++) {
        f = st_local("file" + strofreal(k))
        L = _dwts_lines(f)
        inblock = 0
        for (i = 1; i <= rows(L); i++) {
            raw = L[i]
            ids = J(1, 0, "")
            code = _dwts_code(raw, inblock, com)
            if (ustrregexm(com, "(?://|/[*])\s*cso-allow:\s*([A-Za-z0-9_-]+(?:\s*,\s*[A-Za-z0-9_-]+)*)")) {
                allow = ustrregexs(1)
                ids = tokens(subinstr(allow, ",", " "))
            }
            blank = _dwts_blank(code)
            for (j = 1; j <= rows(R); j++) {
                if (cols(ids) & anyof(ids, R[j, 1])) continue
                // The profile is where the session's mode is set.
                if (R[j, 1] == "api-mode" & ustrregexm(f, "(?i)(?:^|/)profile[^/]*$")) continue
                target = (R[j, 6] == "1" ? code : blank)
                if (!ustrregexm(target, R[j, 3])) continue
                n++
                snip = strtrim(raw)
                st_local("__file" + strofreal(n), f)
                st_local("__line" + strofreal(n), strofreal(i))
                st_local("__rule" + strofreal(n), R[j, 1])
                st_local("__family" + strofreal(n), R[j, 2])
                st_local("__message" + strofreal(n), R[j, 4])
                st_local("__suggest" + strofreal(n), R[j, 5])
                st_local("__snippet" + strofreal(n), snip)
                if (!anyof(vfiles, f)) vfiles = vfiles, f
                if (R[j, 2] == "io" | R[j, 2] == "api") {
                    nfail++
                    if (!anyof(failfiles, f)) failfiles = failfiles, f
                }
            }
        }
    }
    st_local("__n", strofreal(n))
    st_local("__nvfiles", strofreal(cols(vfiles)))
    st_local("__nfail", strofreal(nfail))
    st_local("__nfailfiles", strofreal(cols(failfiles)))
    m = min((5, cols(failfiles)))
    st_local("__noff", strofreal(m))
    for (i = 1; i <= m; i++) st_local("__off" + strofreal(i), failfiles[i])
    st_local("__more", cols(failfiles) > 5 ? " (and " + strofreal(cols(failfiles) - 5) + " more)" : "")
}

end
