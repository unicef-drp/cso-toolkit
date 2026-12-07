*! version 0.1.0 06dec2026  ipumsmics: IPUMS MICS extracts into the datalib archive
*! Author: Joao Pedro Azevedo (with Claude Code)
*
* ipumsmics place <SURVEY>, samples(<stems>) from(<extract root>) [vintage(v04) units() createmaster]
*     Puts one survey's IPUMS MICS files in the datalib tree under ${datalib}:
*       <ISO>/<S>/<S>_v01_M/Data/dat/<stem>_<unit>.dat                       (original data)
*       <ISO>/<S>/<S>_v01_M_<v>_A_IPUMS/Programs/ipums_syntax/<stem>_<unit>_mics.do
*     Bytes are copied unchanged and checked (length + CRC). It never overwrites:
*     an identical file already there is left alone, a different one stops (602).
*
* ipumsmics build <SURVEY> [, vintage(v04) units() extract(2026-12-06) generateonly replace]
*     For each unit with .dat files in <S>_v01_M/Data/dat, writes the build file
*       <S>_v01_M_<v>_A_IPUMS/Programs/<S>_v01_M_<v>_A_IPUMS_<unit>.do
*     (+ .provenance.json), checks that every IPUMS section in it reverses to the
*     original syntax byte for byte, then runs it. Running the build file writes
*       <S>_v01_M_<v>_A_IPUMS/Doc/build/<S>_v01_M_<v>_A_IPUMS_<unit>.log
*       <S>_v01_M_<v>_A_IPUMS/Data/Stata/<S>_v01_M_<v>_A_IPUMS_<unit>.dta (+ .provenance.json, cso-toolkit dw_save)
*
* Everything is resolved from the global datalib (the datalib root). The build
* file refers to its inputs as ${datalib}/..., so it runs on any machine where
* datalib is set. It loads the pinned cso-toolkit copy from
* ${datalib}/_reference/ipums_mics/<v>_<extract>/ado.

program define ipumsmics
    version 16
    gettoken sub 0 : 0, parse(" ,")
    if "`sub'" == "place" _ipm_place `0'
    else if "`sub'" == "build" _ipm_build `0'
    else {
        di as error "ipumsmics: the subcommand must be place or build"
        exit 198
    }
end

* ---------------------------------------------------------------- paths
program define _ipm_paths, rclass
    args survey vintage
    if !ustrregexm("`survey'", "^[A-Z]{3}_[0-9]{4}_MICS$") {
        di as error "ipumsmics: the survey must look like BGD_2019_MICS (got `survey')"
        exit 198
    }
    if !ustrregexm("`vintage'", "^v[0-9][0-9]$") {
        di as error "ipumsmics: vintage() must look like v04 (got `vintage')"
        exit 198
    }
    local root = subinstr(`"${datalib}"', "\", "/", .)
    if `"`root'"' == "" {
        di as error "ipumsmics: set the global datalib to the datalib root first"
        exit 198
    }
    while substr(`"`root'"', -1, 1) == "/" {
        local root = substr(`"`root'"', 1, strlen(`"`root'"') - 1)
    }
    mata: st_local("ok", strofreal(direxists(st_local("root"))))
    if !`ok' {
        di as error `"ipumsmics: the datalib root `root' does not exist"'
        exit 601
    }
    local iso = substr("`survey'", 1, 3)
    local adapt "`survey'_v01_M_`vintage'_A_IPUMS"
    return local root   `"`root'"'
    return local iso    "`iso'"
    return local adapt  "`adapt'"
    return local sdir   `"`root'/`iso'/`survey'"'
    return local master `"`root'/`iso'/`survey'/`survey'_v01_M"'
    return local datdir `"`root'/`iso'/`survey'/`survey'_v01_M/Data/dat"'
    return local adir   `"`root'/`iso'/`survey'/`adapt'"'
end

program define _ipm_direxists
    args d
    mata: st_local("ok", strofreal(direxists(st_local("d"))))
    c_local direxists `ok'
end

* ---------------------------------------------------------------- place
program define _ipm_place
    syntax anything(name=survey), SAMPles(string) FROM(string) ///
        [VINtage(string) UNITs(string) CREATEmaster]
    if "`vintage'" == "" local vintage v04
    if "`units'" == "" local units hh hl bh fs mn ch wm
    _ipm_paths `survey' `vintage'
    foreach k in root iso adapt sdir master datdir adir {
        local `k' `"`r(`k')'"'
    }
    local from = subinstr(`"`from'"', "\", "/", .)
    _ipm_need_toolkit

    _ipm_direxists `"`master'"'
    if !`direxists' {
        if "`createmaster'" == "" {
            di as error `"ipumsmics: the master folder `master' does not exist"'
            di as error "  Create it with -datalib create-, or pass -createmaster- to make the path."
            exit 601
        }
        quietly dw_mkdir, parent(`"`root'"') newfolders(`"`iso'/`survey'/`survey'_v01_M/Data/dat"')
    }
    else quietly dw_mkdir, parent(`"`master'"') newfolders("Data/dat")
    quietly dw_mkdir, parent(`"`sdir'"') newfolders(`"`adapt'/Programs/ipums_syntax"')

    local ncopied 0
    local nsame 0
    foreach s of local samples {
        if !ustrregexm("`s'", "^[a-z][a-z][0-9][0-9][0-9][0-9][a-z]$") {
            di as error "ipumsmics: `s' is not an IPUMS MICS sample stem (like bd2019a)"
            exit 198
        }
        if substr("`s'", 3, 4) != substr("`survey'", 5, 4) {
            di as text "  note: sample `s' filed under `survey' (years differ)"
        }
        local found 0
        foreach u of local units {
            capture confirm file `"`from'/`u'/data/`s'_`u'.dat"'
            if _rc continue
            local found 1
            confirm file `"`from'/`u'/syntax/`s'_`u'_mics.do"'
            _ipm_copy `"`from'/`u'/data/`s'_`u'.dat"' `"`datdir'/`s'_`u'.dat"'
            local n`r(action)' = `n`r(action)'' + 1
            _ipm_copy `"`from'/`u'/syntax/`s'_`u'_mics.do"' `"`adir'/Programs/ipums_syntax/`s'_`u'_mics.do"'
            local n`r(action)' = `n`r(action)'' + 1
        }
        if !`found' {
            di as error `"ipumsmics: no files for sample `s' under `from'"'
            exit 601
        }
    }
    di as text "ipumsmics place `survey': `ncopied' files copied, `nsame' already present and identical"
end

program define _ipm_copy, rclass
    args src dst
    quietly checksum `"`src'"'
    local sl = r(filelen)
    local sc = r(checksum)
    capture confirm file `"`dst'"'
    if !_rc {
        quietly checksum `"`dst'"'
        if r(filelen) == `sl' & r(checksum) == `sc' {
            return local action same
            exit
        }
        di as error `"ipumsmics: `dst' already exists and differs from `src'; nothing overwritten"'
        exit 602
    }
    copy `"`src'"' `"`dst'"'
    quietly checksum `"`dst'"'
    if r(filelen) != `sl' | r(checksum) != `sc' {
        di as error `"ipumsmics: the copy of `src' does not match the original"'
        exit 459
    }
    return local action copied
end

program define _ipm_need_toolkit
    capture which dw_mkdir
    local rc1 = _rc
    capture which dw_save
    if `rc1' | _rc {
        di as error "ipumsmics: cso-toolkit (dw_mkdir, dw_save) is not on the adopath"
        di as error "  adopath ++ the pinned copy in ${datalib}/_reference/ipums_mics/<vintage>_<extract>/ado"
        exit 111
    }
end

* ---------------------------------------------------------------- build
program define _ipm_build
    syntax anything(name=survey), [VINtage(string) UNITs(string) EXTract(string) ///
        GENerateonly REPLACE]
    if "`vintage'" == "" local vintage v04
    if "`extract'" == "" local extract 2026-12-06
    _ipm_paths `survey' `vintage'
    foreach k in root iso adapt sdir master datdir adir {
        local `k' `"`r(`k')'"'
    }
    _ipm_direxists `"`datdir'"'
    if !`direxists' {
        di as error `"ipumsmics: no original data folder `datdir'; run ipumsmics place first"'
        exit 601
    }
    local toolkit "_reference/ipums_mics/`vintage'_`extract'/ado"
    capture confirm file `"`root'/`toolkit'/dw_save.ado"'
    if _rc {
        di as error `"ipumsmics: the pinned cso-toolkit copy is missing: `root'/`toolkit'"'
        exit 601
    }
    if "`units'" == "" {
        local files : dir `"`datdir'"' files "*.dat", respectcase
        local found
        foreach f of local files {
            if ustrregexm(`"`f'"', "^[a-z][a-z][0-9][0-9][0-9][0-9][a-z]_([a-z][a-z])\.dat$") {
                local uu = ustrregexs(1)
                local found : list found | uu
            }
        }
        local canon hh hl bh fs mn ch wm
        local units : list canon & found
        local extra : list found - canon
        if "`extra'" != "" {
            di as error "ipumsmics: unknown unit(s) in Data/dat: `extra'"
            exit 198
        }
    }
    if "`units'" == "" {
        di as error `"ipumsmics: no IPUMS .dat files in `datdir'"'
        exit 601
    }
    foreach u of local units {
        _ipm_build1 `survey', unit(`u') vintage(`vintage') extract(`extract') ///
            toolkit(`toolkit') `generateonly' `replace'
    }
end

program define _ipm_build1
    syntax anything(name=survey), unit(string) vintage(string) extract(string) ///
        toolkit(string) [generateonly replace]
    local u `unit'
    local ipmver "0.1.0"
    _ipm_paths `survey' `vintage'
    foreach k in root iso adapt sdir master datdir adir {
        local `k' `"`r(`k')'"'
    }
    * id variables of each IPUMS MICS unit (unique within the appended file)
    if      "`u'" == "hh" local keys "sample serial"
    else if "`u'" == "hl" local keys "sample serial lineno"
    else if "`u'" == "wm" local keys "sample serial linewm"
    else if "`u'" == "ch" local keys "sample serial linech"
    else if "`u'" == "fs" local keys "sample serial linech"
    else if "`u'" == "mn" local keys "sample serial linemn"
    else if "`u'" == "bh" local keys "sample serial linewm linenobh"
    else {
        di as error "ipumsmics: unknown unit `u'"
        exit 198
    }

    local dtaname "`adapt'_`u'"
    local gendo   `"`adir'/Programs/`dtaname'.do"'
    local dta     `"`adir'/Data/Stata/`dtaname'.dta"'
    if "`replace'" == "" {
        foreach f in gendo dta {
            capture confirm file `"``f''"'
            if !_rc {
                di as error `"ipumsmics: ``f'' exists; pass -replace- to rebuild"'
                exit 602
            }
        }
    }

    local dats : dir `"`datdir'"' files "*_`u'.dat", respectcase
    local dats : list sort dats
    local ns 0
    foreach f of local dats {
        local stem = subinstr(`"`f'"', "_`u'.dat", "", 1)
        if !ustrregexm("`stem'", "^[a-z][a-z][0-9][0-9][0-9][0-9][a-z]$") continue
        local ++ns
        local stem_`ns' "`stem'"
        local datn_`ns' "`f'"
        local syn_`ns' `"`adir'/Programs/ipums_syntax/`stem'_`u'_mics.do"'
        confirm file `"`syn_`ns''"'
        quietly checksum `"`datdir'/`f'"'
        local len_`ns' = string(r(filelen), "%20.0f")
        local crc_`ns' = string(r(checksum), "%20.0f")
        quietly infix str1 __ipm 1-1 using `"`datdir'/`f'"', clear
        local rec_`ns' = string(_N, "%20.0f")
        clear
        _ipm_sha256 `"`datdir'/`f'"'
        local shd_`ns' "`r(sha)'"
        _ipm_sha256 `"`syn_`ns''"'
        local shs_`ns' "`r(sha)'"
    }
    if `ns' == 0 {
        di as error "ipumsmics: no `u' samples for `survey'"
        exit 601
    }
    local when = "`c(current_date)' `c(current_time)'"

    mata: _ipm_generate()
    if "`revok'" != "1" {
        di as error `"ipumsmics: `gendo' failed the reverse check"'
        exit 459
    }
    di as text `"ipumsmics build `survey' `u': `ns' sample(s); wrote `gendo' (reverse check passed)"'
    if "`generateonly'" != "" exit

    clear
    capture noisily do `"`gendo'"'
    local rc = _rc
    capture log close ipm_build
    if `rc' {
        di as error `"ipumsmics: `dtaname'.do stopped with r(`rc'); see its log in Doc/build"'
        exit `rc'
    }
    confirm file `"`dta'"'
    di as result `"ipumsmics build `survey' `u': saved `dta'"'
end

program define _ipm_sha256, rclass
    args f
    local sha "unavailable"
    capture python: import hashlib, sfi; sfi.Macro.setLocal("sha", hashlib.sha256(open(sfi.Macro.getLocal("f"), "rb").read()).hexdigest())
    return local sha "`sha'"
end

* ---------------------------------------------------------------- Mata
version 16
mata:
mata set matastrict off

string scalar _ipm_slurp(string scalar fn)
{
    fh = fopen(fn, "r")
    fseek(fh, 0, 1)
    n = ftell(fh)
    fseek(fh, 0, -1)
    s = (n > 0 ? fread(fh, n) : "")
    fclose(fh)
    return(s)
}

void _ipm_spit(string scalar fn, string scalar s)
{
    if (fileexists(fn)) unlink(fn)
    fh = fopen(fn, "w")
    fwrite(fh, s)
    fclose(fh)
}

string scalar _ipm_jesc(string scalar s)
{
    s = subinstr(s, char(92), char(92) + char(92))
    s = subinstr(s, char(34), char(92) + char(34))
    s = subinstr(s, char(9), char(92) + "t")
    s = subinstr(s, char(13), char(92) + "r")
    s = subinstr(s, char(10), char(92) + "n")
    return(s)
}

string scalar _ipm_kv(string scalar k, string scalar v, real scalar comma)
{
    return("  " + char(34) + k + char(34) + ": " + char(34) + _ipm_jesc(v) + char(34) + (comma ? "," : ""))
}

string scalar _ipm_kn(string scalar k, string scalar v, real scalar comma)
{
    return("  " + char(34) + k + char(34) + ": " + v + (comma ? "," : ""))
}

void _ipm_generate()
{
    DL = char(36) + "{datalib}"
    DQ = char(34)
    NL = char(10)
    BT = char(96)
    SQ = char(39)

    S = st_local("survey");    iso = st_local("iso");      adapt = st_local("adapt")
    u = st_local("u");         dtaname = st_local("dtaname")
    gendo = st_local("gendo"); ver = st_local("ipmver");   when = st_local("when")
    extract = st_local("extract"); vint = st_local("vintage")
    keys = st_local("keys");   toolkit = st_local("toolkit")
    ns = strtoreal(st_local("ns"))

    ra = iso + "/" + S + "/" + adapt
    rm = iso + "/" + S + "/" + S + "_v01_M"
    stem = J(ns, 1, "")
    syn = J(ns, 1, "")
    datn = J(ns, 1, "")
    len = J(ns, 1, "")
    crc = J(ns, 1, "")
    rec = J(ns, 1, "")
    shs = J(ns, 1, "")
    shd = J(ns, 1, "")
    oldl = J(ns, 1, "")
    newl = J(ns, 1, "")
    orig = J(ns, 1, "")
    add = J(ns, 1, 0)
    ipver = "unknown"

    for (i = 1; i <= ns; i++) {
        si = strofreal(i)
        stem[i] = st_local("stem_" + si); syn[i] = st_local("syn_" + si)
        datn[i] = st_local("datn_" + si); len[i] = st_local("len_" + si)
        crc[i] = st_local("crc_" + si);   rec[i] = st_local("rec_" + si)
        shs[i] = st_local("shs_" + si);   shd[i] = st_local("shd_" + si)
        orig[i] = _ipm_slurp(syn[i])
        oldl[i] = DQ + "data/" + datn[i] + DQ
        newl[i] = DQ + DL + "/" + rm + "/Data/dat/" + datn[i] + DQ
        p = strpos(orig[i], oldl[i])
        if (p == 0) _error(459, "ipumsmics: " + syn[i] + " has no " + oldl[i])
        if (strpos(substr(orig[i], p + strlen(oldl[i]), .), oldl[i]) > 0) {
            _error(459, "ipumsmics: " + syn[i] + " names its data file more than once")
        }
        add[i] = (substr(orig[i], strlen(orig[i]), 1) != NL)
        if (i == 1 & regexm(orig[i], "ipums-syntax program, Version ([0-9.]+)")) ipver = regexs(1)
    }

    stems = ""
    for (i = 1; i <= ns; i++) stems = stems + (i > 1 ? " " : "") + stem[i]

    // ---- header (datalib, not IPUMS code)
    t = "*! " + dtaname + ".do -- generated by ipumsmics " + ver + " on " + when + NL
    t = t + "*! Do not edit: regenerate with  ipumsmics build " + S + ", vintage(" + vint + ") replace" + NL
    t = t + "/*" + NL
    t = t + "  datalib build file: " + S + ", unit " + u + ", adaptation " + vint + "_A_IPUMS (IPUMS MICS extract " + extract + ")" + NL
    t = t + "  Running it (Stata 16+, with the global datalib set to the datalib root) writes" + NL
    t = t + "    " + DL + "/" + ra + "/Data/Stata/" + dtaname + ".dta  (+ .provenance.json, cso-toolkit dw_save)" + NL
    t = t + "    " + DL + "/" + ra + "/Doc/build/" + dtaname + ".log" + NL
    t = t + "  Each section between BEGIN IPUMS and END IPUMS is the IPUMS syntax file" + NL
    t = t + "    " + ra + "/Programs/ipums_syntax/<stem>_" + u + "_mics.do" + NL
    t = t + "  copied byte for byte, except its one input line:" + NL
    t = t + "    using " + DQ + "data/<stem>_" + u + ".dat" + DQ + "  ->  using " + DQ + DL + "/" + rm + "/Data/dat/<stem>_" + u + ".dat" + DQ + NL
    t = t + "  Samples (ipums-syntax " + ipver + "):" + NL
    for (i = 1; i <= ns; i++) {
        t = t + "    " + stem[i] + ": records " + rec[i] + ", dat bytes " + len[i] + ", dat crc " + crc[i] + NL
        t = t + "      dat sha256    " + shd[i] + NL
        t = t + "      syntax sha256 " + shs[i] + NL
    }
    t = t + "*/" + NL + NL

    // ---- preamble
    t = t + "if " + BT + DQ + DL + DQ + SQ + " == " + DQ + DQ + " {" + NL
    t = t + "    display as error " + DQ + "Set the global datalib to the datalib root first." + DQ + NL
    t = t + "    exit 198" + NL + "}" + NL
    t = t + "adopath ++ " + DQ + DL + "/" + toolkit + DQ + NL
    t = t + "capture which dw_save" + NL
    t = t + "if _rc {" + NL
    t = t + "    display as error " + DQ + "cso-toolkit dw_save not found in " + DL + "/" + toolkit + DQ + NL
    t = t + "    exit 111" + NL + "}" + NL
    t = t + "quietly dw_mkdir, parent(" + DQ + DL + "/" + ra + DQ + ") newfolders(" + DQ + "Doc/build" + DQ + ")" + NL
    t = t + "quietly dw_mkdir, parent(" + DQ + DL + "/" + ra + DQ + ") newfolders(" + DQ + "Data/Stata" + DQ + ")" + NL
    t = t + "capture log close ipm_build" + NL
    t = t + "log using " + DQ + DL + "/" + ra + "/Doc/build/" + dtaname + ".log" + DQ + ", text replace name(ipm_build)" + NL
    t = t + "display " + DQ + "ipumsmics build " + dtaname + " started " + DQ + " c(current_date) " + DQ + " " + DQ + " c(current_time)" + NL
    t = t + "display " + DQ + "datalib root: " + DL + DQ + NL
    t = t + "display " + DQ + "Stata " + DQ + " c(stata_version) " + DQ + " (" + DQ + " c(flavor) " + DQ + "), " + DQ + " c(os)" + NL + NL

    // ---- one section per sample
    for (i = 1; i <= ns; i++) {
        fname = stem[i] + "_" + u + "_mics.do"
        tmp = DQ + BT + "c(tmpdir)" + SQ + "/ipumsmics_" + dtaname + "_" + strofreal(i) + ".dta" + DQ
        dpath = DQ + DL + "/" + rm + "/Data/dat/" + datn[i] + DQ
        t = t + "* ---- sample " + stem[i] + ": check the original data file before reading it" + NL
        t = t + "checksum " + dpath + NL
        t = t + "if r(filelen) != " + len[i] + " | r(checksum) != " + crc[i] + " {" + NL
        t = t + "    display as error " + DQ + datn[i] + " differs from the recorded length and CRC" + DQ + NL
        t = t + "    exit 459" + NL + "}" + NL
        mod = subinstr(orig[i], oldl[i], newl[i], 1)
        t = t + "* ==== BEGIN IPUMS " + fname + " ====" + NL + mod + (add[i] ? NL : "")
        t = t + "* ==== END IPUMS " + fname + " ====" + NL
        t = t + "quietly count" + NL
        t = t + "if r(N) != " + rec[i] + " {" + NL
        t = t + "    display as error " + DQ + stem[i] + ": " + DQ + " r(N) " + DQ + " observations, expected " + rec[i] + DQ + NL
        t = t + "    exit 9" + NL + "}" + NL
        t = t + "quietly save " + tmp + ", replace" + NL + NL
    }

    // ---- combine and save through cso-toolkit
    srcs = ""
    meta = "generator ipumsmics " + ver + "; ipums_syntax_version " + ipver + "; ipums_samples " + stems
    for (i = 1; i <= ns; i++) {
        srcs = srcs + (i > 1 ? ", " : "") + rm + "/Data/dat/" + datn[i]
        meta = meta + "; dat_sha256_" + stem[i] + " " + shd[i] + "; syntax_sha256_" + stem[i] + " " + shs[i]
    }
    t = t + "* ==== datalib: combine the samples and save" + NL
    t = t + "use " + DQ + BT + "c(tmpdir)" + SQ + "/ipumsmics_" + dtaname + "_1.dta" + DQ + ", clear" + NL
    for (i = 2; i <= ns; i++) {
        t = t + "append using " + DQ + BT + "c(tmpdir)" + SQ + "/ipumsmics_" + dtaname + "_" + strofreal(i) + ".dta" + DQ + NL
    }
    for (i = 1; i <= ns; i++) {
        t = t + "erase " + DQ + BT + "c(tmpdir)" + SQ + "/ipumsmics_" + dtaname + "_" + strofreal(i) + ".dta" + DQ + NL
    }
    t = t + "compress" + NL
    t = t + "label data " + DQ + "IPUMS MICS harmonised: " + S + " " + u + " (" + vint + "_A_IPUMS, extract " + extract + ")" + DQ + NL
    t = t + "notes _dta: datalib " + adapt + ", unit " + u + ": built by " + ra + "/Programs/" + dtaname + ".do (ipumsmics " + ver + ") from IPUMS MICS extract " + extract + "; samples " + stems + NL
    t = t + "datasignature set, reset" + NL
    t = t + "dw_save, filename(" + DQ + dtaname + DQ + ") path(" + DQ + DL + "/" + ra + "/Data/Stata" + DQ + ") idvars(" + keys + ") nocompress ///" + NL
    t = t + "    title(" + DQ + "IPUMS MICS harmonised: " + S + ", unit " + u + DQ + ") ///" + NL
    t = t + "    producer(" + DQ + ra + "/Programs/" + dtaname + ".do" + DQ + ") ///" + NL
    t = t + "    sources(" + DQ + "IPUMS MICS extract " + extract + " (mics.ipums.org); original data " + srcs + DQ + ") ///" + NL
    t = t + "    vintage(" + DQ + vint + "_A_IPUMS" + DQ + ") ///" + NL
    t = t + "    metadata(" + DQ + meta + DQ + ")" + NL
    t = t + "display " + DQ + "IPUMSMICS_BUILD_OK " + dtaname + " N=" + DQ + " _N " + DQ + " k=" + DQ + " c(k)" + NL
    t = t + "log close ipm_build" + NL

    _ipm_spit(gendo, t)

    // ---- reverse check, read back from disk
    back = _ipm_slurp(gendo)
    ok = 1
    for (i = 1; i <= ns; i++) {
        fname = stem[i] + "_" + u + "_mics.do"
        b = "* ==== BEGIN IPUMS " + fname + " ====" + NL
        e = NL + "* ==== END IPUMS " + fname + " ====" + NL
        p = strpos(back, b)
        if (p == 0) { ok = 0; continue; }
        rest = substr(back, p + strlen(b), .)
        q = strpos(rest, e)
        if (q == 0) { ok = 0; continue; }
        sec = substr(rest, 1, q)
        if (add[i]) sec = substr(sec, 1, strlen(sec) - 1)
        pp = strpos(sec, newl[i])
        if (pp == 0) { ok = 0; continue; }
        sec = substr(sec, 1, pp - 1) + oldl[i] + substr(sec, pp + strlen(newl[i]), .)
        if (sec != _ipm_slurp(syn[i])) ok = 0
    }
    st_local("revok", strofreal(ok))
    if (!ok) return

    // ---- generator provenance record for the build file
    j = "{" + NL
    j = j + _ipm_kv("schema", "ipumsmics.build-file/1", 1) + NL
    j = j + _ipm_kv("path", ra + "/Programs/" + dtaname + ".do", 1) + NL
    j = j + _ipm_kv("generated_at", when, 1) + NL
    j = j + _ipm_kv("generator", "ipumsmics " + ver, 1) + NL
    j = j + _ipm_kv("survey", S, 1) + NL
    j = j + _ipm_kv("unit", u, 1) + NL
    j = j + _ipm_kv("adaptation", vint + "_A_IPUMS", 1) + NL
    j = j + _ipm_kv("ipums_extract", extract, 1) + NL
    j = j + _ipm_kv("ipums_syntax_version", ipver, 1) + NL
    j = j + _ipm_kv("output", ra + "/Data/Stata/" + dtaname + ".dta", 1) + NL
    j = j + _ipm_kv("log", ra + "/Doc/build/" + dtaname + ".log", 1) + NL
    j = j + _ipm_kv("idvars", keys, 1) + NL
    j = j + _ipm_kv("toolkit", toolkit, 1) + NL
    j = j + _ipm_kv("reverse_check", "passed", 1) + NL
    j = j + "  " + DQ + "samples" + DQ + ": [" + NL
    for (i = 1; i <= ns; i++) {
        j = j + "    {" + NL
        j = j + "  " + _ipm_kv("stem", stem[i], 1) + NL
        j = j + "  " + _ipm_kv("ipums_syntax", ra + "/Programs/ipums_syntax/" + stem[i] + "_" + u + "_mics.do", 1) + NL
        j = j + "  " + _ipm_kv("ipums_syntax_sha256", shs[i], 1) + NL
        j = j + "  " + _ipm_kv("dat", rm + "/Data/dat/" + datn[i], 1) + NL
        j = j + "  " + _ipm_kv("dat_sha256", shd[i], 1) + NL
        j = j + "  " + _ipm_kn("dat_bytes", len[i], 1) + NL
        j = j + "  " + _ipm_kn("dat_crc", crc[i], 1) + NL
        j = j + "  " + _ipm_kn("records", rec[i], 1) + NL
        j = j + "  " + _ipm_kv("changed_line_from", "using " + oldl[i], 1) + NL
        j = j + "  " + _ipm_kv("changed_line_to", "using " + newl[i], 0) + NL
        j = j + "    }" + (i < ns ? "," : "") + NL
    }
    j = j + "  ]" + NL + "}" + NL
    _ipm_spit(gendo + ".provenance.json", j)
}

end
