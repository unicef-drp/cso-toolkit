*! version 1.4 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo
*! v1.4: in a project that sets places, a copy is kept in the repository, on
*!       Teams and on Z:, and read by the rule of dw_use
*! v1.3: fetch() and request(), for a source of the caller's own (#608); a read
*!       says how old the copy is (#603)
*! v1.2: a producer's fetch also writes the copy and its record to the deposit
*!       and to Z:, as in R and Python; it wrote to the sandbox only
*! v1.1: a CSV or TSV is frozen with its cells as the source sent them, as in R
*!       and Python; it was frozen as dw_use had read it, so 01 became 1

* dw_api_fetch -- fetch from an API once (producer), and read the frozen copy
* from then on.
*
* Stata sibling of R/Python dw_api_fetch(), with the same frozen copies and
* the same rules:
*
*   1. Without overwrite, a frozen copy is read with dw_use: the sandbox's
*      $teamsRawData/_apis/<api>/<fetchkey>.<ext> first, then the deposit's
*      $teamsRawDataCanonical/_apis/... . A table reads here whichever
*      language fetched it. First the copy is checked: it must be the file its
*      record describes (FETCH_COPY_CHANGED), and it must answer this request
*      (FETCH_REQUEST_DIFFERS); either stops with 459 (_dw_warn).
*   2. With no copy, or with overwrite, a live fetch needs a producer's
*      session: $dw_mode producer and $dw_apis_allowed true. Otherwise it
*      stops with the [cso_toolkit.dw_api] envelope (459). overwrite always
*      stops in a reviewer session (459).
*   3. Stata fetches two sources itself, with Stata's copy (no shell):
*        csv         url(): a CSV at a URL (SDMX REST-CSV, Data360 files,
*                    ILOSTAT format=.csv)
*        github_raw  ownerrepo() [ref(main)] path(): a .csv or .tsv file
*                    from raw.githubusercontent.com
*      Every other api the R and Python wrappers know (uis, sdmx,
*      sdmx_codelist, wb, ilo, unsd_sdg, http, json_get) stops with 198: fetch
*      it with R or Python, then read the copy here. A copy that is text
*      (http, json_get, a github_raw file that is not a table) stops too:
*      Stata has no form for it.
*   4. The answer is frozen with dw_save in the sandbox, with the record R and
*      Python write (api, fetch_key, fetched_at, elapsed_secs, refresh_flag,
*      fetch_args, request, request_sha256), and the frozen copy is read
*      back: the first run and every later one compute from the same data.
*      The copy and its record then go to the deposit and to Z: (dw_save);
*      a place that cannot be written warns (SAVE_MIRROR_FAILED).
*      overwrite replaces an existing copy (dw_save, overwrite), and keeps it
*      with its record in _superseded/, beside it, in each place (#601). A
*      copy on Z: alone stops a fetch without overwrite (602). When the answer is
*      the same as before, only the record is kept. The new record names the
*      kept copy (previous_fetch), and so does the note FETCH_REPLACED.
*   5. fetchedat() reads the copy of a fetch time, the current one or an
*      earlier one, in any mode, and never calls the API.
*   6. fetch() is for a source the toolkit does not know: a Stata command, or a
*      program of the caller's, that leaves its data in memory. api is then a
*      name of the caller's own. It runs only where a live call is allowed, and
*      the copy follows the same rules as any other. request() says what it
*      asks for, as name=value pairs; it is kept in the record and compared.
*   7. A copy never expires. _dw_fetch_age says when it is older than the
*      project's limit (FETCH_OLD, $dw_fetch_max_age) and, in a run that keeps
*      records, when the copies of a source were fetched far apart
*      (FETCH_DATES_MIXED, $dw_fetch_max_spread).
*   8. In a project that sets places, a producer's copy is kept in the
*      repository, on Teams and on Z:, as dw_save keeps a file, and read by the
*      rule of dw_use: the deposit's newer copy is brought here first, and an
*      overwrite stops, before the API is called, when a colleague's copy was
*      never read here (FILE_DIFFERS; takeover).
*
* dw_use_fetch reads a saved fetch and never calls the API: it runs this
* command with the global CSO_SAVED_FETCH, which is dropped as it starts.
*
*   dw_api_fetch api, fetchkey(string) [ext(string) overwrite
*       url(string) ownerrepo(string) ref(string) path(string)
*       ignoreargs(string) fetchedat(string) idvars(varlist)
*       metadata(string) takeover fetch(command) request(name=value ...)]
*
* ext() defaults to csv (github_raw: the extension of path()). ignoreargs()
* names arguments to leave out of the comparison with the record. idvars()
* names the copy's key for dw_save's isid check; by default every
* variable, so only an exact duplicate row stops the save.
*
* cachekey() and refresh, the names of fetchkey() and overwrite before
* v0.21.0, stop with a message.
*
* Returns r(status) (cache, fetched), r(path) (the file read or written),
* r(api), r(fetch_key), r(N); and the warnings and notes it raised, as
* dw_warnings returns them: r(n_warnings), r(warning_codes), r(warning1_code)...

cap program drop dw_api_fetch
program define   dw_api_fetch, rclass
    version 16
    syntax anything(name=api id="api") , [ FETCHkey(string) EXT(string) OVERWRITE ///
        URL(string) OWNERrepo(string) REF(string) PATH(string) IGNOREargs(string) ///
        FETCHEDat(string) IDvars(string) METAdata(string asis) TAKEover FETCH(string asis) REQuest(string asis) CACHEkey(string) REFRESH ]
    local saved `"$CSO_SAVED_FETCH"'
    global CSO_SAVED_FETCH ""
    local fn = cond(`"`saved'"' == "", "dw_api_fetch", "dw_use_fetch")
    if `"`cachekey'"' != "" _dw_args renamed dw_api_fetch cachekey() fetchkey()
    if "`refresh'" != "" _dw_args renamed dw_api_fetch refresh overwrite
    _dw_mode, fn(dw_api_fetch)
    if `"`fetchkey'"' == "" {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] Pass the key of the frozen fetch: dw_api_fetch <api>, fetchkey().{p_end}"
        error 198
    }
    if `"`fetchedat'"' == "" & ustrregexm(lower(`"`macval(0)'"'), "fetched(a|at)?[ ]*\([ ]*\)") {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] fetchedat() is empty.{p_end}"
        noi di as error "{phang}  Why: read without a time, the call would give the current copy; a macro that is not set gives an empty option.{p_end}"
        noi di as error "{phang}  Fix: pass the fetch time, or leave fetchedat() out.{p_end}"
        error 198
    }
    if "`overwrite'" != "" _dw_args producer dw_api_fetch "a frozen fetch"
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")
    local api `api'
    local known "uis sdmx sdmx_codelist wb ilo unsd_sdg github_raw http json_get csv"
    local own "csv github_raw"
    if `: word count `api'' != 1 {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] Pass one api: dw_api_fetch <api>, fetchkey().{p_end}"
        error 198
    }
    if "$teamsRawData" == "" {
        noi di as error "{phang}[cso_toolkit.dw_api] teamsRawData global is not set.{p_end}"
        noi di as error "{phang}  This means the profile do-file has not run, or it did not set the global.{p_end}"
        noi di as error "{phang}  Fix: run the profile first, OR set the global directly (global teamsRawData /path/to/raw).{p_end}"
        error 198
    }
    if "`api'" == "wb_indicators" {
        noi di as error `"{phang}[cso_toolkit.dw_api_fetch] The source "wb_indicators" was removed in v0.21.0.{p_end}"'
        noi di as error "{phang}  Why: R and Python fetched different lists under the same key.{p_end}"
        noi di as error "{phang}  Fix: read the list in R (wbstats::wb_indicators()) or Python (wbgapi.series.info()) and keep it with dw_save. The api wb, the data of an indicator, is not affected.{p_end}"
        capture _dwaf_find wb_indicators `"`fetchkey'"' "csv rds pkl"
        if !_rc & `"`r(path)'"' != "" noi di as error `"{phang}  The copy frozen before v0.21.0 is still at `r(path)'.{p_end}"'
        error 198
    }

    * A source of the caller's own (#608).
    local is_own = (`"`macval(fetch)'`macval(request)'"' != "")
    if `is_own' {
        if !ustrregexm("`api'", "^[A-Za-z][A-Za-z0-9_-]*$") {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] The api names your source, and the folder of its copies: letters, digits, - and _, with a letter first.{p_end}"
            noi di as error "{phang}  Fix: give it a short name, such as my_source.{p_end}"
            error 198
        }
        * Windows does not look at the letter case of a folder.
        local low = lower("`api'")
        if `: list low in known' {
            local api "`low'"
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] `api' is a source the toolkit fetches itself, so fetch() and request() do not go with it.{p_end}"
            noi di as error "{phang}  Why: a copy under `api' must be what that source sent.{p_end}"
            noi di as error "{phang}  Fix: give your source another name, or drop fetch() and request().{p_end}"
            error 198
        }
        foreach k in url ownerrepo ref path {
            if `"`macval(`k')'"' == "" continue
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] Not an argument of a source of your own: `k'().{p_end}"
            noi di as error "{phang}  Why: what the call asks for goes in request(), and fetch() is the command that brings the data.{p_end}"
            noi di as error "{phang}  Fix: request(`k'=...).{p_end}"
            error 198
        }
    }
    tempfile ownfile
    mata: _dwaf_own(st_local("ownfile"))
    if "`own_bad'" != "" {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] request() must be name=value pairs; this is not one: `own_bad'.{p_end}"
        noi di as error `"{phang}  Fix: request(year=2025), with quotes around a value that holds a space: request(area="Burkina Faso").{p_end}"'
        error 198
    }

    * The arguments, under the names the three languages share.
    local owner_repo `"`ownerrepo'"'
    _dwaf_args `api'
    local names "`r(names)'"
    if `is_own' local names "`own_names'"
    if "`api'" == "github_raw" local d_ref "`r(default_ref)'"
    local given ""
    foreach k in url owner_repo ref path {
        if `"``k''"' == "" continue
        local given "`given' `k'"
        if !`: list k in names' & `: list api in known' {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] `=subinstr("`k'", "_", "", .)'() is not an argument of `api'.{p_end}"
            noi di as error "{phang}  Fix: leave it out; url() goes with csv, http and json_get, and ownerrepo(), ref() and path() with github_raw.{p_end}"
            error 198
        }
    }
    local ignore = subinword("`ignoreargs'", "ownerrepo", "owner_repo", .)
    foreach k of local ignore {
        local base = substr("`k'", 1, strpos("`k'.", ".") - 1)
        * The record of a source of the caller's own can have more names.
        if !`: list base in names' & !`is_own' {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] ignoreargs() names `k', which is not an argument of `api'.{p_end}"
            noi di as error "{phang}  Fix: use the names of request arguments: `names'.{p_end}"
            error 198
        }
    }

    * The format of the copy.
    local usual "csv"
    if "`api'" == "http" local usual "txt"
    if "`api'" == "json_get" local usual "json"
    if "`api'" == "github_raw" {
        local usual "csv tsv json txt"
        if `"`path'"' != "" {
            local usual "txt"
            if ustrregexm(lower(`"`macval(path)'"'), "\.(csv|tsv|json)$") local usual = ustrregexs(1)
        }
    }
    local ext = lower(ustrregexrf("`ext'", "^\.", ""))
    if inlist("`ext'", "rds", "rdata", "rda", "pkl", "pickle") {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] ext(`ext') is not used for a frozen fetch.{p_end}"
        noi di as error "{phang}  Why: only one language can read it, and a frozen fetch is for R, Python and Stata alike.{p_end}"
        noi di as error "{phang}  Fix: drop ext(); `api' is kept as .`: subinstr local usual " " ", .", all'.{p_end}"
        error 198
    }
    local exts "`usual'"
    if "`ext'" != "" {
        local textonly = inlist("`usual'", "txt", "json")
        if !`: list ext in usual' & (`textonly' | ("`api'" == "github_raw" & inlist("`ext'", "json", "txt"))) {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] ext(`ext'): what this call asks `api' for is kept as .`: subinstr local usual " " ", .", all'.{p_end}"
            noi di as error "{phang}  Fix: drop ext().{p_end}"
            error 198
        }
        local exts "`ext'"
    }

    local hit ""
    local old ""
    if `"`fetchedat'"' != "" {
        if "`overwrite'" != "" {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] fetchedat() and overwrite do not go together.{p_end}"
            noi di as error "{phang}  Why: fetchedat() reads a copy that is on file; overwrite brings today's data.{p_end}"
            noi di as error "{phang}  Fix: drop one of them.{p_end}"
            error 198
        }
        _dwaf_earlier `api' `"`fetchkey'"' `"`fetchedat'"' `ext'
        local earlier "`r(stamp)'"
        local rec `"`r(record)'"'
        local rec_current "`r(current)'"
        local hit_ext "`r(ext)'"
        if inlist("`hit_ext'", "rds", "pkl") {
            local old `"`r(path)'"'
            local old_ext "`hit_ext'"
        }
        else local hit `"`r(path)'"'
    }
    else {
        _dwaf_find `api' `"`fetchkey'"' "`exts'"
        local hit `"`r(path)'"'
        local hit_ext "`r(ext)'"
    }
    if `"`hit'`old'"' == "" & "`api'" == "github_raw" & "`ext'" == "" & `: word count `exts'' == 1 {
        * The key of a file of another type is taken: the check then stops, as
        * it does for another path of the same type.
        local others "csv tsv json txt"
        local others : list others - exts
        _dwaf_find github_raw `"`fetchkey'"' "`others'"
        local hit `"`r(path)'"'
        local hit_ext "`r(ext)'"
        if `"`hit'"' != "" & "`overwrite'" != "" {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] github_raw/`fetchkey' is frozen as .`hit_ext', and this call asks for a .`exts'.{p_end}"
            noi di as error "{phang}  Why: one key stands for one request, so the new file cannot replace the old one.{p_end}"
            noi di as error "{phang}  Fix: give the new request a new fetchkey().{p_end}"
            error 198
        }
    }
    if `"`hit'`old'"' == "" {
        _dwaf_find `api' `"`fetchkey'"' "rds pkl"
        local old `"`r(path)'"'
        local old_ext "`r(ext)'"
    }

    if "`overwrite'" == "" & `"`hit'"' != "" {
        local n_before = 0$DW_WARN_N
        * With places, by the rule of dw_use: the repository's copy, after the
        * deposit's was brought there when it is newer.
        if "`earlier'" == "" {
            _dw_use_places `"`hit'"'
            if r(set) local hit `"`r(path)'"'
        }
        * macval(): a URL can hold a dollar sign, which another expansion would
        * take for a global. A command on the same line as its -if- is expanded
        * twice, macval() or not, so such a command goes in braces.
        local asks `"askurl(`"`macval(url)'"') askrepo(`"`macval(owner_repo)'"') askref(`"`macval(ref)'"') askpath(`"`macval(path)'"')"'
        if "`own_names'" != "" local asks `"own(`"`ownfile'"')"'
        if "`earlier'" != "" {
            * Against the record of the copy chosen, whichever file holds the bytes.
            _dwaf_check, file(`"`hit'"') api(`api') key(`"`fetchkey'"') ignore(`ignore') record(`"`rec'"') current(`rec_current') `macval(asks)'
        }
        else if !`: list hit_ext in exts' {
            _dwaf_check, file(`"`hit'"') api(`api') key(`"`fetchkey'"') ignore(`ignore') `macval(asks)'
        }
        if inlist("`hit_ext'", "txt", "json") & inlist("`api'", "http", "json_get", "github_raw") {
            noi di as error `"{phang}[cso_toolkit.dw_api_fetch] The frozen copy of `api'/`fetchkey' is text (.`hit_ext'), and Stata reads tables only.{p_end}"'
            noi di as error `"{phang}  File: `hit'{p_end}"'
            noi di as error "{phang}  Fix: read it with dw_api_fetch() in R or Python and save the table you need with dw_save; or read the text with Stata's fileread().{p_end}"
            error 198
        }
        if `verbose' noi di as txt `"{phang}[cso_toolkit.`fn'] `api'/`fetchkey': frozen copy`=cond("`earlier'" == "", "", " fetched at `earlier'")'{p_end}"'
        if `debug' noi di as txt `"{pstd}dw_api_fetch: copy=`hit'{p_end}"'
        * dw_use's own order applies: a reviewer reads the deposit's copy
        * first, as in R and Python. r(path) is the file read.
        if inlist("$dw_mode", "reviewer", "publisher") & "`earlier'" == "" {
            _dw_api_cache_path `"`api'"' `"`fetchkey'"' `"`hit_ext'"'
            capture confirm file `"`r(path)'"'
            if !_rc local hit `"`r(path)'"'
        }
        if "`earlier'" == "" & `: list hit_ext in exts' {
            _dwaf_check, file(`"`hit'"') api(`api') key(`"`fetchkey'"') ignore(`ignore') `macval(asks)'
        }
        _dwaf_read `"`hit'"'
        local read = subinstr(`"`r(resolved)'"', "\", "/", .)
        if "`earlier'" != "" & `"`read'"' != subinstr(`"`hit'"', "\", "/", .) {
            * A reviewer's session can read a mirror's file of that name.
            _dwaf_check, file(`"`read'"') api(`api') key(`"`fetchkey'"') ignore(`ignore') record(`"`rec'"') current(`rec_current') `macval(asks)'
        }
        local hit `"`read'"'
        _dwaf_deposited `api' `"`fetchkey'"' `"`hit'"' `=("`earlier'" != "")'
        if "`earlier'" == "" _dw_fetch_age note, api(`api') key(`"`fetchkey'"') file(`"`hit'"') fn(`fn')
        else _dw_fetch_age note, api(`api') key(`"`fetchkey'"') file(`"`hit'"') record(`"`rec'"') earlier fn(`fn')
        quietly dw_warnings, from(`n_before')
        return add
        return scalar N = _N
        return local fetch_key "`fetchkey'"
        return local api "`api'"
        return local path `"`hit'"'
        return local status "cache"
        exit
    }
    if "`overwrite'" == "" & `"`old'"' != "" {
        local by = cond("`old_ext'" == "rds", "R", "Python")
        _dw_warn FORMAT_NOT_SUPPORTED, fn(`fn') rc(198) path(`"`old'"') ///
            message(`"The frozen copy of `api'/`fetchkey' is a file of type .`old_ext', the format `by' used before v0.21.0, and Stata cannot read it."') ///
            d1(`"File: `old'"') ///
            fix("call dw_api_fetch() for it once in `by', in a producer's session. That writes the copy in an open format, with its original fetch time.")
    }

    * No copy (or overwrite): only a producer may call the API.
    local ext : word 1 of `exts'
    local cache_path = subinstr(`"$teamsRawData/_apis/`api'/`fetchkey'.`ext'"', "\", "/", .)
    _dw_api_cache_path `"`api'"' `"`fetchkey'"' `"`ext'"'
    local canon_path `"`r(path)'"'
    if `"`saved'"' != "" {
        local script = substr(`"`saved'"', 3, .)
        if `"`script'"' == "" local script "the script that fetches it"
        _dw_warn FILE_NOT_FOUND, fn(dw_use_fetch) rc(601) path(`"`canon_path'"') ///
            message("There is no saved fetch of `api'/`fetchkey'.") ///
            d1(`"Looked for: `canon_path'"') ///
            why("this call only reads a saved fetch, and never calls the API.") ///
            fix(`"check fetchkey(); or, as the producer, run `script' first, which makes the copy with dw_api_fetch."')
    }
    local refusal ""
    if inlist("$dw_mode", "reviewer", "publisher") local refusal "`=strproper("$dw_mode")' mode"
    else if "$dw_mode" == "" local refusal "A session without dw_mode"
    else if !inlist(lower("$dw_apis_allowed"), "true", "1", "yes") local refusal "A session where dw_apis_allowed is not true"
    if "`refusal'" != "" {
        local copy = cond(`"`hit'"' != "", `"`hit'"', `"`old'"')
        if "`overwrite'" != "" & `"`copy'"' != "" local reason `"overwrite requested; the frozen copy at `copy' is read without it"'
        else local reason `"no frozen copy at `canon_path'"'
        _dw_warn NETWORK_NOT_ALLOWED, fn(dw_api) rc(459) ///
            message("`refusal' forbids live API calls.") ///
            d1(`"Call:   dw_api_fetch `api', fetchkey(`fetchkey')"') ///
            why(`"`reason'"') ///
            fix("1. The expected workflow is that a Database Manager has already frozen the answer under teamsRawDataCanonical/_apis/. Verify the file exists at the path above. 2. If you ARE the producer, set dw_mode: producer in user_config.yml, then run the profile again, which also sets dw_apis_allowed.")
    }

    if !`: list api in own' & `"`macval(fetch)'"' == "" {
        if `: list api in known' {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] Stata fetches from csv and github_raw only; api `api' is fetched with R or Python.{p_end}"
            noi di as error `"{phang}  Fix: run dw_api_fetch for `api' (fetch key `fetchkey') in an R or Python producer session; `=cond(inlist("`api'", "http", "json_get"), "its copy is text, which R and Python read", "the copy it writes then reads here with the same call")'.{p_end}"'
        }
        else {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] Unsupported api '`api''.{p_end}"
            noi di as error "{phang}  Supported: `known' (Stata fetches csv and github_raw).{p_end}"
            noi di as error "{phang}  Fix: pass one of the supported names as the api; for another source, pass the command that brings its data as fetch().{p_end}"
        }
        error 198
    }
    if "`api'" == "csv" & `"`url'"' == "" {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] api csv needs url().{p_end}"
        error 198
    }
    if "`api'" == "github_raw" & (`"`ownerrepo'"' == "" | `"`path'"' == "") {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] api github_raw needs ownerrepo() and path().{p_end}"
        error 198
    }
    if !inlist("`ext'", "csv", "tsv") {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] Stata fetches a .csv or a .tsv; this copy would be .`ext'.{p_end}"
        noi di as error "{phang}  Fix: `=cond("`textonly'" == "", "fetch it with R or Python", "drop ext(), or fetch it with R or Python")'.{p_end}"
        error 198
    }
    if `is_own' local src ""
    else if "`api'" == "csv" {
        local src `"`macval(url)'"'
    }
    else {
        if `"`ref'"' == "" local ref "`d_ref'"
        local src `"https://raw.githubusercontent.com/`macval(ownerrepo)'/`macval(ref)'/`macval(path)'"'
    }
    mata: st_local("shown", _dwaf_url(st_local("src")))

    * The places this fetch writes to that have a copy now: the deposit's
    * first, then the sandbox's and the one on Z:. Each place once.
    local dir = substr(`"`cache_path'"', 1, strrpos(`"`cache_path'"', "/") - 1)
    * With places, what can refuse the save does so before the API is called.
    local home_path ""
    if "$dw_mode" == "producer" {
        _dw_save_places at `"`cache_path'"', `takeover'
        if r(set) {
            local home_path `"`r(path)'"'
            local place5 `"`r(repo)'"'
        }
    }
    _dw_places `"`cache_path'"'
    local place1 `"`canon_path'"'
    local place2 `"`cache_path'"'
    local place3 `"`r(teams)'"'
    local place4 `"`r(z)'"'
    local n_places 0
    local seen ""
    forvalues i = 1/5 {
        if `"`place`i''"' == "" continue
        capture confirm file `"`place`i''"'
        if _rc continue
        _dw_normpath `"`place`i''"'
        local form `"`"`r(path)'"'"'
        if `: list form in seen' continue
        local seen `"`seen' `form'"'
        local ++n_places
        local has`n_places' `"`place`i''"'
    }
    * Without overwrite a copy is read, never replaced, and there is none to
    * read here: the one left is on Z: only.
    if "`overwrite'" == "" & `n_places' {
        _dw_warn FILE_EXISTS, fn(dw_api_fetch) rc(602) path(`"`has1'"') ///
            message(`"A copy of `api'/`fetchkey' exists at `has1', but not in the deposit, and overwrite was not given."') ///
            why("the deposit and Z: should hold the same copy, and a fetch replaces one only when asked.") ///
            fix("put that copy and its record in the deposit, and it is read; or pass overwrite to fetch the data again. The copy is then kept.")
    }
    * A copy that cannot be kept stops the overwrite before the API is called.
    forvalues i = 1/`n_places' {
        local at = substr(`"`has`i''"', 1, strrpos(`"`has`i''"', "/") - 1)
        capture quietly _dw_files mkdir `"`at'/_superseded"'
        mata: st_local("has", strofreal(direxists(st_local("at") + "/_superseded")))
        if !`has' _dwaf_keepfail `"`has`i''"' "the folder _superseded cannot be made"
    }

    if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_api_fetch] `api'/`fetchkey': fetching live{p_end}"'
    local t0 = clock("`c(current_date)' `c(current_time)'", "DMYhms")
    tempfile raw
    local tmp `"`raw'.`ext'"'
    if `is_own' {
        * Its own errors are shown as they are, and the data in memory come
        * back when it brings none.
        preserve
        clear
        capture noisily `macval(fetch)'
        if _rc {
            local rc = _rc
            restore
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] The command in fetch() stopped (r(`rc')), so nothing was frozen for `api'/`fetchkey'.{p_end}"
            exit `rc'
        }
        if c(k) == 0 {
            restore
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] The command in fetch() left no data in memory for `api', so nothing was frozen.{p_end}"
            noi di as error "{phang}  Why: a copy is kept as a table that R, Python and Stata read.{p_end}"
            noi di as error "{phang}  Fix: end the command, or your program, with the data in memory.{p_end}"
            error 198
        }
        restore, not
    }
    else capture copy `"`macval(src)'"' `"`tmp'"', replace
    if _rc {
        local rc = _rc
        * 601 and 672: the server answered, and has or gives no such file
        if inlist(`rc', 601, 672) _dw_warn SOURCE_REFUSED, fn(dw_api) rc(631) ///
            message(`"HTTP GET was refused: `macval(shown)' (r(`rc'))."') ///
            fix("check the URL and what the call asks for.")
        _dw_warn SOURCE_NO_ANSWER, fn(dw_api) rc(631) ///
            message(`"HTTP GET could not reach: `macval(shown)' (r(`rc'))."') ///
            fix("check the URL and the network (a proxy may need Stata's set httpproxy).")
    }
    if !`is_own' capture noisily _dwaf_sent `"`tmp'"' `ext'
    if _rc {
        local rc = _rc
        capture erase `"`tmp'"'
        noi di as error `"{phang}[cso_toolkit.dw_api_fetch] Could not read the response from `macval(shown)' as `ext'.{p_end}"'
        noi di as error "{phang}  Fix: check that the URL returns `ext' (some endpoints return an HTML error page instead).{p_end}"
        error `rc'
    }
    capture erase `"`tmp'"'
    local elapsed = (clock("`c(current_date)' `c(current_time)'", "DMYhms") - `t0') / 1000

    quietly _dw_utc
    local now "`r(now)'"
    * Each copy that is about to be replaced is kept first, where it is
    * (#601), and the new record names the deposit's, as in R and Python. A
    * copy of before v0.21.0 stays where it is.
    local prev_kept_as ""
    local others ""
    if "`overwrite'" != "" {
        forvalues i = 1/`n_places' {
            local at = substr(`"`has`i''"', 1, strrpos(`"`has`i''"', "/") - 1)
            _dwaf_previous `"`has`i''"' `"`at'"'
            local kept`i' `"`r(kept)'"'
            local made`i' "`r(made)'"
            local sha`i' "`r(sha256)'"
            if `i' == 1 {
                foreach k in sha256 user fetched_at kept_as kept {
                    local prev_`k' `"`r(`k')'"'
                }
            }
            else if "`sha`i''" != "`sha1'" local others `"`others' The copy in `at' was another one; it is kept there too."'
        }
        if `"`prev_kept_as'"' == "" & `"`old'"' != "" {
            * With places it can be in the repository or on Z: only.
            capture confirm file `"`old'"'
            if _rc {
                _dw_where `"`old'"', fn(dw_api_fetch)
                foreach k in z teams repo {
                    if `"`r(`k')'"' != "" mata: if (fileexists(st_global("r(`k')"))) st_local("old", st_global("r(`k')"));;
                }
            }
            _dwaf_previous `"`old'"'
            foreach k in sha256 user fetched_at kept_as kept {
                local prev_`k' `"`r(`k')'"'
            }
        }
    }
    if "`idvars'" == "" local idvars "_all"

    * The toolkit's own part of the record goes in a file: a URL can hold any
    * character.
    tempfile reqfile metafile
    if `is_own' local reqfile `"`ownfile'"'
    else mata: _dwaf_request(st_local("names"), st_local("reqfile"))
    capture quietly _dw_sha256 using `"`reqfile'"'
    mata: _dwaf_meta(st_local("metafile"), st_local("given"), st_local("names"), "`r(sha256)'")
    local n_before = 0$DW_WARN_N
    local metadata `metadata'
    if `"`metadata'"' != "" {
        local reserved "api fetch_key cache_key fetched_at elapsed_secs refresh_flag fetch_args request request_sha256 previous_fetch converted_from converted_at"
        local rest `"`metadata'"'
        local metadata ""
        while `"`rest'"' != "" {
            gettoken pair rest : rest, parse(";")
            local k : word 1 of `pair'
            if `"`pair'"' == ";" | `"`k'"' == "" continue
            if `: list k in reserved' {
                _dw_warn FETCH_METADATA_RESERVED, fn(dw_api_fetch) ///
                    message("metadata() key `k' is set by the toolkit; the copy's provenance keeps the toolkit's value.") ///
                    why("the toolkit records the fetch under this name.") ///
                    fix("rename your key, e.g. my_`k'.")
            }
            else local metadata `"`metadata'`pair';"'
        }
    }
    quietly _dw_files mkdir `"`dir'"'
    * The copy replaced can be in the deposit or on Z: only, and dw_save asks
    * there too. It writes to both, as every producer's save.
    local ow = cond(`n_places' > 0, "overwrite force", "")
    quietly dw_save, filename("`fetchkey'.`ext'") path(`"`dir'"') idvars(`idvars') ///
        metadata(`"`metadata'"') metafile(`"`metafile'"') `ow' `takeover'
    if `"`home_path'"' != "" local cache_path `"`home_path'"'
    * A place that has the same bytes again: the record is kept, a second copy
    * of the data is not. Without a record, the copy itself stays.
    if "`overwrite'" != "" {
        forvalues i = 1/`n_places' {
            if "`made`i''" != "1" continue
            capture confirm file `"`kept`i''.provenance.json"'
            if _rc continue
            quietly _dw_sha256 using `"`has`i''"'
            if "`r(sha256)'" != "" & "`r(sha256)'" == "`sha`i''" capture erase `"`kept`i''"'
        }
    }
    if `"`prev_kept_as'"' == "" {
        _dw_warn FETCH_NEW, fn(dw_api_fetch) path(`"`cache_path'"') ///
            message("`api'/`fetchkey' had no frozen copy, so the API was called and the answer frozen.") ///
            why("a new source, a new key and a mistyped key all look the same here.") ///
            fix("nothing, if the key is new; if not, correct fetchkey() and delete the new copy.")
    }
    else {
        quietly _dw_sha256 using `"`cache_path'"'
        local same = ("`r(sha256)'" != "" & "`r(sha256)'" == "`prev_sha256'")
        local only_record 0
        if `same' & `"`prev_kept'"' != "" {
            capture confirm file `"`prev_kept'"'
            local only_record = _rc != 0
        }
        local when = cond("`prev_fetched_at'" == "", "", " at `prev_fetched_at'")
        local who = cond(`"`prev_user'"' == "", "", `" by `prev_user'"')
        local what = cond(`same', "the data are the same, byte for byte.", "the data differ.")
        local what `"`what'`others'"'
        if `only_record' local fix "nothing; the record of the earlier fetch is kept."
        else {
            local fix "nothing, if you meant to bring today's data. The earlier copy is kept as `prev_kept_as'; fetchedat() reads it."
        }
        _dw_warn FETCH_REPLACED, fn(dw_api_fetch) path(`"`cache_path'"') ///
            message(`"`api'/`fetchkey' was fetched again, and replaces the copy fetched`when'`who'; `what'"') ///
            why("overwrite asks the API again, and what it answers can change from one day to the next.") ///
            fix("`fix'")
    }
    * The copy, not the answer: the first run and every later one compute from
    * the same data (#607).
    _dwaf_deposited `api' `"`fetchkey'"' `"`cache_path'"' 0
    _dw_fetch_age note, api(`api') key(`"`fetchkey'"') file(`"`cache_path'"') status(fetched)
    _dwaf_read `"`cache_path'"'
    quietly dw_warnings, from(`n_before')
    return add
    return scalar N = _N
    return local fetch_key "`fetchkey'"
    return local api "`api'"
    return local path `"`cache_path'"'
    return local status "fetched"
end

* The table of arguments (R's .dw_fetch_args, Python's _FETCH_ARGS): what
* each source is asked for, with the default the fetcher uses when the call
* leaves one out; "<default>" is one worked out from today's date. The list is
* conformance/fetch_arguments.json, and
* conformance/tests/test_fetch_arguments.py compares the tables.
cap program drop _dwaf_args
program define _dwaf_args, rclass
    args api
    local uis "endpoint=indicators params"
    local sdmx "providerId flowRef key version start end"
    local sdmx_codelist "agency codelist version=1.0"
    local wb "indicator start_date=2000 end_date=<default> country=countries_only"
    local ilo "flowRef key version=1.0 start end"
    local unsd_sdg "series_codes endpoint=https://unstats.un.org/SDGAPI/v1/sdg/Series/DataCSV"
    local github_raw "owner_repo ref=main path"
    local http "url"
    local json_get "url"
    local csv "url"
    foreach a in ``api'' {
        gettoken k default : a, parse("=")
        local names "`names' `k'"
        return local default_`k' = substr("`default'", 2, .)
    }
    return local names = strtrim("`names'")
end

* The frozen copy: the sandbox first, then the deposit. r(path) is empty when
* there is none; more than one (a github_raw key without path()) stops.
cap program drop _dwaf_find
program define _dwaf_find, rclass
    args api key exts
    _dw_api_cache_path `"`api'"' `"`key'"' x
    local canon = substr(`"`r(path)'"', 1, length(`"`r(path)'"') - 2)
    local sandbox = subinstr(`"$teamsRawData/_apis/`api'/`key'"', "\", "/", .)
    foreach place in sandbox canon {
        local here ""
        foreach e of local exts {
            capture confirm file `"``place''.`e'"'
            local there = !_rc
            if !`there' & "$dw_mode" == "producer" {
                * The copy can be in the repository, or on Z:, and not on Teams.
                quietly _dw_where `"``place''.`e'"', fn(dw_api_fetch)
                if r(set) {
                    foreach k in repo teams z {
                        if !`there' & `"`r(`k')'"' != "" mata: st_local("there", strofreal(fileexists(st_global("r(`k')"))))
                    }
                }
            }
            if `there' local here "`here' `e'"
        }
        if `: word count `here'' > 1 {
            local names ""
            foreach e of local here {
                local names "`names', `key'.`e'"
            }
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] `api'/`key' has more than one frozen copy: `=substr("`names'", 3, .)'.{p_end}"
            noi di as error "{phang}  Fix: say which, with ext(`: word 1 of `here'').{p_end}"
            exit 198
        }
        if "`here'" != "" {
            local e = strtrim("`here'")
            return local ext "`e'"
            return local path `"``place''.`e'"'
            * Not -exit-: under version 16 it goes on with the loop.
            continue, break
        }
    }
end

* What an overwrite replaces, for the new record: r(sha256), r(user),
* r(fetched_at) and r(kept_as). With a folder, the copy and its record are first
* copied to its _superseded/, under a name with the fetch time and the start of
* the SHA-256, so that keeping the same copy twice changes nothing; r(kept) is
* that file and r(made) says whether this call wrote it. Without one, it stays
* where it is.
cap program drop _dwaf_previous
program define _dwaf_previous, rclass
    args file dir
    local name = substr(`"`file'"', strrpos(`"`file'"', "/") + 1, .)
    local dot = strrpos(`"`name'"', ".")
    quietly _dw_api_versions `"`=substr(`"`file'"', 1, strrpos(`"`file'"', "/") - 1)'"', key(`"`=substr(`"`name'"', 1, `dot' - 1)'"')
    forvalues i = 1/`r(n)' {
        if lower(`"`r(path_`i')'"') != lower(`"`file'"') continue
        return local user `"`r(user_`i')'"'
        return local fetched_at "`r(fetched_at_`i')'"
        local stamp "`r(stamp_`i')'"
        continue, break
    }
    quietly _dw_sha256 using `"`file'"'
    local sha "`r(sha256)'"
    return local sha256 "`sha'"
    return local kept_as `"`name'"'
    return local made 0
    if `"`dir'"' == "" exit
    * Without a hasher the name has zeros.
    local name = substr(`"`name'"', 1, `dot' - 1) + "__`stamp'__" + cond("`sha'" == "", "00000000", substr("`sha'", 1, 8)) + substr(`"`name'"', `dot', .)
    local kept `"`dir'/_superseded/`name'"'
    return local kept_as `"_superseded/`name'"'
    return local kept `"`kept'"'
    capture confirm file `"`kept'"'
    if !_rc {
        quietly _dw_sha256 using `"`kept'"'
        if "`r(sha256)'" == "`sha'" exit
    }
    return local made 1
    capture confirm file `"`file'.provenance.json"'
    if !_rc {
        capture copy `"`file'.provenance.json"' `"`kept'.provenance.json"', replace
        if _rc _dwaf_keepfail `"`file'"' "its record could not be copied (r(`=_rc'))"
    }
    capture copy `"`file'"' `"`kept'"', replace
    if _rc _dwaf_keepfail `"`file'"' "it could not be copied (r(`=_rc'))"
    quietly _dw_sha256 using `"`kept'"'
    if "`r(sha256)'" != "`sha'" _dwaf_keepfail `"`file'"' "the copy is not the same as the original"
end

* Say when the copy read is not in the deposit (#607): one that was fetched
* before v0.22.0, when Stata wrote to the sandbox only, or whose copy to the
* deposit failed. earlier 1: fetchedat() chose the
* copy, and any of the deposit's will do.
cap program drop _dwaf_deposited
program define _dwaf_deposited
    args api key file earlier
    foreach k in here deposit {
        if "`k'" == "here" local p = subinstr(`"$teamsRawData/_apis/`api'/`key'"', "\", "/", .)
        else {
            _dw_api_cache_path `"`api'"' `"`key'"' x
            local p = substr(`"`r(path)'"', 1, length(`"`r(path)'"') - 2)
        }
        local `k' = subinstr(substr(`"`p'"', 1, strrpos(`"`p'"', "/") - 1), "//", "/", .)
    }
    local stem = substr(`"`p'"', strrpos(`"`p'"', "/") + 1, .)
    local from = subinstr(`"`file'"', "\", "/", .)
    local from = subinstr(substr(`"`from'"', 1, strrpos(`"`from'"', "/") - 1), "//", "/", .)
    if substr(`"`from'"', -12, .) == "/_superseded" local from = substr(`"`from'"', 1, length(`"`from'"') - 12)
    if c(os) == "Windows" & lower(`"`here'"') == lower(`"`deposit'"') exit
    if `"`here'"' == `"`deposit'"' | lower(`"`from'"') != lower(`"`here'"') exit
    quietly _dw_sha256 using `"`file'"'
    local mine "`r(sha256)'"
    if "`mine'" == "" exit
    tempfile eol
    foreach crlf in 0 1 {
        mata: _dwaf_eol(st_local("file"), st_local("eol"), `crlf')
        capture quietly _dw_sha256 using `"`eol'"'
        local mine "`mine' `r(sha256)'"
    }
    quietly _dw_api_versions `"`deposit'"', key(`"`stem'"')
    local n = r(n)
    forvalues i = 1/`n' {
        foreach k in path there current fetched_at user sha256 {
            local `k'`i' `"`r(`k'_`i')'"'
        }
    }
    local other 0
    local found 0
    forvalues i = 1/`n' {
        if !`there`i'' | (!`earlier' & !`current`i'') continue
        * The deposit can be on a slow network drive: its file is read only when
        * its record and its size do not settle it.
        if "`sha256`i''" != "" & `: list posof "`sha256`i''" in mine' {
            mata: st_local("alike", strofreal(_dwaf_size(st_local("path`i'")) == _dwaf_size(st_local("file"))))
            if `alike' {
                local found 1
                continue
            }
        }
        quietly _dw_sha256 using `"`path`i''"'
        * Not -exit- in here: under version 16 it goes on with the loop.
        if "`r(sha256)'" == "" | `: list posof "`r(sha256)'" in mine' local found 1
        if !`other' & !`earlier' local other `i'
    }
    if `found' exit
    local what "the deposit does not have it"
    local fix "."
    if `other' {
        local what "the deposit's is another one"
        if "`fetched_at`other''" != "" local what "`what', fetched at `fetched_at`other''"
        if `"`user`other''"' != "" local what `"`what' by `user`other''"'
        local fix ", with the folder _superseded; or, if the deposit's copy is the right one, delete the one in your raw data folder."
    }
    _dw_warn FETCH_NOT_DEPOSITED, fn(dw_api_fetch) path(`"`file'"') ///
        message(`"The copy of `api'/`key' read here is not in the deposit: `what'."') ///
        why("a reviewer reads the deposit, so nobody else can get this result from the same data.") ///
        fix(`"put the file and its record in `deposit'`fix'"')
end

cap program drop _dwaf_keepfail
program define _dwaf_keepfail
    args file why
    noi di as error `"{phang}[cso_toolkit.dw_api_fetch] The copy that overwrite would replace could not be kept: `file'{p_end}"'
    noi di as error "{phang}  Underlying error: `why'{p_end}"
    noi di as error "{phang}  Why: an overwrite never drops the data a result was made from, so nothing was replaced.{p_end}"
    noi di as error "{phang}  Fix: check that you can write to the _superseded folder beside it, and run the call again.{p_end}"
    error 603
end

* The copy of a given fetch time, the current one or an earlier one: r(path),
* r(ext), r(stamp), and r(record) and r(current) of the copy chosen, whose file
* another copy with the same bytes can stand for. A reviewer's session reads the
* deposit's copies when it has any. Copies of the same second are told apart by
* their SHA-256, which can follow the time after two underscores.
cap program drop _dwaf_earlier
program define _dwaf_earlier, rclass
    args api key at only
    local at = strtrim(`"`at'"')
    if !ustrregexm(`"`at'"', "^([0-9]{4}-?[0-9]{2}-?[0-9]{2}([T ][0-9]{2}(:?[0-9]{2}(:?[0-9]{2})?)?)?)(Z|[+]00:?00)?(__([0-9a-f]{4,64}))?$") {
        noi di as error `"{phang}[cso_toolkit.dw_api_fetch] fetchedat(`at') is not a fetch time.{p_end}"'
        noi di as error "{phang}  Fix: write it as in the record, such as 2026-12-29T05:31:00Z, or its start, such as 2026-12-29. Times are UTC.{p_end}"
        error 198
    }
    local part = ustrregexs(7)
    local asked = ustrregexra(ustrregexs(1), "[^0-9]", "")
    _dw_api_cache_path `"`api'"' `"`key'"' x
    local canon = substr(`"`r(path)'"', 1, strrpos(`"`r(path)'"', "/") - 1)
    local sandbox = subinstr(`"$teamsRawData/_apis/`api'"', "\", "/", .)
    local places = cond(inlist("$dw_mode", "reviewer", "publisher"), "canon sandbox", "sandbox canon")
    if `"`canon'"' == `"`sandbox'"' local places "sandbox"
    if "$dw_mode" == "producer" {
        quietly _dw_where `"$teamsRawData/_apis/`api'/`key'.x"', fn(dw_api_fetch)
        if r(set) {
            local repo = substr(`"`r(repo)'"', 1, strrpos(`"`r(repo)'"', "/") - 1)
            local places "repo `places'"
        }
    }
    local n 0
    local known ""
    foreach place of local places {
        if inlist("$dw_mode", "reviewer", "publisher") & "`place'" == "sandbox" & `n' continue
        quietly _dw_api_versions `"``place''"', key(`"`key'"')
        forvalues i = 1/`r(n)' {
            if !inlist("`only'", "", lower("`r(ext_`i')'")) continue
            local ++n
            foreach k in path there current ext stamp user sha256 origin record {
                local `k'`n' `"`r(`k'_`i')'"'
            }
            local known "`known' `sha256`n''"
        }
    }
    * What tells a copy: the time, and the SHA-256 its record gives (the old
    * file's, for a converted copy) or, without one, the file's. good is 1 for
    * a file that is there and is the one its record describes.
    local ids ""
    local found ""
    forvalues i = 1/`n' {
        local file ""
        if `there`i'' {
            capture quietly _dw_sha256 using `"`path`i''"'
            local file "`r(sha256)'"
        }
        * A staged file has no record, and its time is not a fetch time.
        if !`record`i'' & `there`i'' & "`file'" != "" & `: list file in known' {
            local id`i' ""
            continue
        }
        local id "`origin`i''"
        if "`id'" == "" local id "`sha256`i''"
        if "`id'" == "" local id "`file'"
        local id`i' "`stamp`i''__`id'"
        local good`i' = `there`i'' & ("`sha256`i''" == "" | "`file'" == "" | "`file'" == "`sha256`i''")
        if `there`i'' & !`good`i'' {
            tempfile eol
            foreach crlf in 0 1 {
                mata: _dwaf_eol(st_local("path`i'"), st_local("eol"), `crlf')
                capture quietly _dw_sha256 using `"`eol'"'
                if "`r(sha256)'" == "`sha256`i''" local good`i' 1
            }
        }
        local ids "`ids' `id`i''"
        local hit`i' = (substr(ustrregexra("`stamp`i''", "[^0-9]", ""), 1, length("`asked'")) == "`asked'" & substr("`id'", 1, length("`part'")) == "`part'")
        if `hit`i'' local found "`found' `id`i''"
    }
    local ids : list uniq ids
    local ids : list sort ids
    local found : list uniq found
    if `: word count `found'' != 1 {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] `api'/`key' has `=cond("`found'" == "", "no", "more than one")' frozen copy fetched at `at'.{p_end}"
        if "`ids'" == "" {
            noi di as error "{phang}  There is no copy under this key.{p_end}"
            noi di as error "{phang}  Fix: check the api and fetchkey().{p_end}"
        }
        else {
            noi di as error "{phang}  Copies:{p_end}"
            foreach id of local ids {
                local s = substr("`id'", 1, 16)
                local t = substr("`s'", 1, 4) + "-" + substr("`s'", 5, 2) + "-" + substr("`s'", 7, 5) + ":" + substr("`s'", 12, 2) + ":" + substr("`s'", 14, 3)
                * Two copies of one second: the start of the SHA-256 follows.
                if length("`ids'") - length(subinstr("`ids'", "`s'", "", .)) > 16 local t = "`t'" + substr("`id'", 17, 10)
                local by ""
                local now ""
                forvalues i = 1/`n' {
                    if "`id`i''" != "`id'" continue
                    if `"`by'"' == "" & `"`user`i''"' != "" local by `" by `user`i''"'
                    if `current`i'' local now " (current)"
                }
                noi di as error `"{phang2}`t'`by'`now'{p_end}"'
            }
            noi di as error "{phang}  Fix: pass one of these times in fetchedat(), as it is written here.{p_end}"
        }
        error cond("`found'" == "", 601, 198)
    }
    local found `found'
    * The same fetch can be in two places, in an old format beside the open one,
    * or damaged in one of them: the first good file is read.
    local best 0
    local best_rank 9
    forvalues i = 1/`n' {
        if "`id`i''" != "`found'" continue
        local rank = 4 * !`good`i'' + 2 * !`there`i'' + inlist("`ext`i''", "pkl", "rds")
        if `rank' < `best_rank' {
            local best `i'
            local best_rank `rank'
        }
    }
    return local record `"`path`best''.provenance.json"'
    return local current "`current`best''"
    return local stamp "`stamp`best''"
    if !`there`best'' {
        * A fetch that brought the same bytes as another: read that one's file.
        local same 0
        forvalues i = 1/`n' {
            if "`id`i''" == "" | "`sha256`i''" == "" | "`sha256`i''" != "`sha256`best''" continue
            if !`good`i'' continue
            local same `i'
            continue, break
        }
        if !`same' {
            _dw_warn FILE_NOT_FOUND, fn(dw_api_fetch) rc(601) ///
                message(`"The copy of `api'/`key' fetched at `at' is not on file, only its record: `path`best''.provenance.json"') ///
                fix("ask who keeps the deposit whether a file was removed from it.")
        }
        local best `same'
    }
    return local path `"`path`best''"'
    return local ext "`ext`best''"
end

* Compare a call with the record of the frozen copy it reads. Stops (459)
* when the copy is not the file its record describes, or when the call asks
* for something other than what was frozen. ask*(): the call's arguments.
cap program drop _dwaf_check
program define _dwaf_check
    syntax , FILE(string) API(string) KEY(string) [ IGNORE(string) RECORD(string) CURRENT(integer 1) ASKURL(string) ASKREPO(string) ASKREF(string) ASKPATH(string) OWN(string) ]
    local u_url `"`macval(askurl)'"'
    local u_owner_repo `"`macval(askrepo)'"'
    local u_ref `"`macval(askref)'"'
    local u_path `"`macval(askpath)'"'
    local what "`api'/`key'"
    * record(): the record of the copy fetchedat() chose, when another file
    * holds its bytes.
    local rec `"`file'.provenance.json"'
    if `"`record'"' != "" local rec `"`record'"'
    local there 0
    local ok 0
    capture confirm file `"`rec'"'
    if !_rc {
        local there 1
        quietly _dw_json using `"`rec'"', keys(sha256 written_with.language metadata.request metadata.fetch_args)
        local ok = (r(ok) == 1 & "`r(top)'" == "object")
        if "`r(t1)'" == "string" local sha = lower("`r(v1)'")
        if "`r(t2)'" == "string" local lang = lower("`r(v2)'")
        local t_request "`r(t3)'"
        local t_args "`r(t4)'"
        if "`t_args'" == "string" mata: st_local("args", st_global("r(v4)"))
    }
    if !`ok' {
        _dw_warn FETCH_NO_RECORD, fn(dw_api_fetch) path(`"`file'"') ///
            message("The frozen copy of `what' has no provenance record`=cond(`there', " that can be read", "")'.") ///
            why("nothing says who fetched it, when, or whether it has changed since.") ///
            fix("ask the producer to fetch it again with overwrite, which writes the record.")
        exit
    }
    if "`sha'" != "" {
        capture quietly _dw_sha256 using `"`file'"'
        local now "`r(sha256)'"
        if "`now'" != "" & "`now'" != "`sha'" {
            * A git checkout may have changed the line endings.
            tempfile eol
            foreach crlf in 0 1 {
                mata: _dwaf_eol(st_local("file"), st_local("eol"), `crlf')
                capture quietly _dw_sha256 using `"`eol'"'
                if "`r(sha256)'" == "`sha'" local now "`sha'"
            }
            local fix "put the original file back, or, as the producer, fetch it again with overwrite."
            if !`current' local fix "put the original file back; the deposit or a mirror of it can hold one."
            if "`now'" != "`sha'" _dw_warn FETCH_COPY_CHANGED, fn(dw_api_fetch) path(`"`file'"') ///
                message("The frozen copy of `what' is not the file its record describes: the SHA-256 differs.") ///
                why("the file was edited by hand, damaged, or written only in part, so it is no longer what the source sent.") ///
                fix("`fix'")
        }
        if "`now'" == "" _dw_warn FETCH_COPY_NOT_CHECKED, fn(dw_api_fetch) path(`"`file'"') ///
            message("The SHA-256 of `what' could not be worked out here, so the copy is read without checking it against its record.") ///
            why("no hasher ran on this computer, or another program holds the file.") ///
            fix("call again when the file is free, or check it with dw_api_fetch() in R or Python.")
    }

    if `"`own'"' != "" {
        _dwaf_check_own, file(`"`file'"') record(`"`rec'"') api(`api') key(`"`key'"') ignore(`ignore') own(`"`own'"')
        exit
    }
    if `"`u_url'`u_owner_repo'`u_ref'`u_path'"' == "" exit
    _dwaf_args `api'
    local names "`r(names)'"
    foreach k of local names {
        local d_`k' "`r(default_`k')'"
        local f_`k' ""
        if `"`u_`k''"' == "" local u_`k' "`d_`k''"
        mata: st_local("u_`k'", _dwaf_url(st_local("u_`k'")))
    }

    * The request in the record; before v0.21.0 it has the arguments only,
    * which Stata wrote as one line of text.
    local under ""
    if "`t_request'" == "object" local under "metadata.request"
    else if "`t_args'" == "object" local under "metadata.fetch_args"
    else {
        local ok 0
        if "`t_args'" == "string" {
            if "`api'" == "csv" & ustrregexm(`"`macval(args)'"', "^url=(.*)$") {
                local ok 1
                local f_url = ustrregexs(1)
            }
            if "`api'" == "github_raw" & ustrregexm(`"`macval(args)'"', "^owner_repo=(.*), ref=(.*), path=(.*)$") {
                local ok 1
                local f_owner_repo = ustrregexs(1)
                local f_ref = ustrregexs(2)
                local f_path = ustrregexs(3)
            }
        }
        if !`ok' {
            _dw_warn FETCH_REQUEST_NOT_COMPARED, fn(dw_api_fetch) path(`"`file'"') ///
                message("The record of `what' does not hold the request in a form that can be compared, so the copy is read without the check.") ///
                why("if this call asks for something else than what was frozen, nothing says so.") ///
                fix("check the record's metadata by eye; a copy fetched with v0.21.0 or later holds the request.")
            exit
        }
    }
    local skipped ""
    if "`under'" != "" {
        local keys ""
        foreach k of local names {
            local keys "`keys' `under'.`k'"
        }
        quietly _dw_json using `"`rec'"', keys(`keys') under(`under')
        local i 0
        foreach k of local names {
            local ++i
            mata: st_local("f_`k'", st_global("r(v`i')"))
            if "`r(t`i')'" == "array" local f_`k' "(`r(v`i')' values)"
        }
        * What Stata has no argument for: options of R's or Python's library.
        local more `"`r(under)'"'
        foreach k of local more {
            local k = ustrregexrf(`"`k'"', "^[a-z?]+:", "")
            local base = substr("`k'", 1, strpos("`k'.", ".") - 1)
            mata: st_local("left", strofreal(_dwaf_hit(st_local("k"))))
            if `left' | `: list base in names' | `: list base in ignore' | inlist("`base'", "timeout", "config", "headers") continue
            local skipped "`skipped', `k'"
        }
    }
    local said ""
    local first ""
    local names : list sort names
    foreach k of local names {
        mata: st_local("f_`k'", _dwaf_url(st_local("f_`k'")))
        if `"`f_`k''"' == "" & "`t_request'" != "object" local f_`k' "`d_`k''"
        mata: st_local("same", strofreal(st_local("f_`k'") == st_local("u_`k'")))
        if `: list k in ignore' | `same' continue
        if "`first'" == "" local first "`k'"
        mata: st_local("said", st_local("said") + "; `k': frozen " + _dwaf_show(st_local("f_`k'")) + ", asked " + _dwaf_show(st_local("u_`k'")))
    }
    mata: st_local("said", substr(st_local("said"), 3, .))
    if "`first'" != "" {
        _dw_warn FETCH_REQUEST_DIFFERS, fn(dw_api_fetch) path(`"`file'"') ///
        message(`"The call asks `api' for something other than what is frozen under the key `key'. `macval(said)'."') ///
        why("the copy answers the request it was made with, so reading it here would give the wrong data without a word.") ///
        fix("give the new request a new fetchkey(); or, as the producer, replace the copy with overwrite. An argument that is meant to change from run to run can be left out of the check: ignoreargs(`first').")
    }
    if "`skipped'" != "" _dw_warn FETCH_REQUEST_NOT_COMPARED, fn(dw_api_fetch) path(`"`file'"') ///
        message("Part of the request of `what' was not compared with this call: `=substr("`skipped'", 3, .)'.") ///
        why("an option in a record that another language, or a version before v0.21.0, wrote cannot be compared here.") ///
        fix("check them by eye in the record's metadata; ignoreargs() leaves them out of the check, and this message with them.")
end

* The same for a source of the caller's own: own() is the file _dwaf_own()
* wrote, one line for each value.
cap program drop _dwaf_check_own
program define _dwaf_check_own
    syntax , FILE(string) RECORD(string) API(string) KEY(string) OWN(string) [ IGNORE(string) ]
    quietly _dw_json using `"`record'"', keys(metadata.request) under(metadata.request)
    if "`r(t1)'" != "object" {
        _dw_warn FETCH_REQUEST_NOT_COMPARED, fn(dw_api_fetch) path(`"`file'"') ///
            message("The record of `api'/`key' does not hold the request in a form that can be compared, so the copy is read without the check.") ///
            why("if this call asks for something else than what was frozen, nothing says so.") ///
            fix("check the record's metadata by eye; a copy fetched with v0.21.0 or later holds the request.")
        exit
    }
    * A list in the record is asked for value by value.
    local names `"`r(under)'"'
    local keys ""
    foreach k of local names {
        local keys `"`keys' metadata.request.`k'"'
    }
    local n 0
    if `"`keys'"' != "" {
        quietly _dw_json using `"`record'"', keys(`keys')
        local i 0
        foreach k of local names {
            local ++i
            local type`i' "`r(t`i')'"
            local n`i' = cond("`r(t`i')'" == "array", real("0`r(v`i')'"), 0)
        }
        local i 0
        local keys ""
        foreach k of local names {
            local ++i
            if "`type`i''" != "array" {
                local ++n
                local at`n' "`k'"
                local keys `"`keys' metadata.request.`k'"'
            }
            forvalues j = 1/`n`i'' {
                local ++n
                local at`n' "`k'"
                local keys `"`keys' metadata.request.`k'[`j']"'
            }
        }
        if `n' quietly _dw_json using `"`record'"', keys(`keys')
    }
    mata: _dwaf_differ(st_local("own"), `n', tokens(st_local("ignore")))
    if "`first'" == "" exit
    _dw_warn FETCH_REQUEST_DIFFERS, fn(dw_api_fetch) path(`"`file'"') ///
        message(`"The call asks `api' for something other than what is frozen under the key `key'. `macval(said)'."') ///
        why("the copy answers the request it was made with, so reading it here would give the wrong data without a word.") ///
        fix("give the new request a new fetchkey(); or, as the producer, replace the copy with overwrite. An argument that is meant to change from run to run can be left out of the check: ignoreargs(`first').")
end

* _dwaf_sent <file> <ext>: a fetched CSV or TSV with its cells as they were
* sent. What is frozen is then the source's own text, as in R and Python, and
* the rules of dw_use for types and missing cells apply when the copy is read.
cap program drop _dwaf_sent
program define _dwaf_sent
    args f ext
    if !inlist("`ext'", "csv", "tsv") {
        _dwaf_read `"`f'"'
        exit
    }
    if "`ext'" == "tsv" local delim "delimiters(tab)"
    quietly import delimited `"`f'"', clear varnames(1) bindquote(strict) stringcols(_all) case(preserve) encoding(utf-8) `delim'
end

* Read a copy or a fetched file with dw_use, which dispatches on the
* extension.
cap program drop _dwaf_read
program define _dwaf_read, rclass
    args f
    local f = subinstr(`"`f'"', "\", "/", .)
    local dir = substr(`"`f'"', 1, strrpos(`"`f'"', "/") - 1)
    local name = substr(`"`f'"', strrpos(`"`f'"', "/") + 1, .)
    global CSO_UNLISTED 1
    quietly dw_use, filename(`"`name'"') path(`"`dir'"')
    return local resolved `"`r(resolved)'"'
end

version 16
mata:
/* Does a name look like a credential? R's .dw_redact_hit(). */
real scalar _dwaf_hit(string scalar name)
{
    string rowvector marks
    string scalar s
    real scalar i
    marks = ("token", "auth", "password", "passwd", "secret", "api_key", "apikey",
             "client_secret", "headers", "cookie", "bearer", "private", "credential")
    s = ustrregexra(subinstr(strlower(name), "-", "_"), "author(?!i[sz])", "")
    if ((substr(s, -3, 3) == "key" & s != "key") | substr(s, -9, 9) == "signature") return(1)
    for (i = 1; i <= cols(marks); i++) if (strpos(s, marks[i])) return(1)
    return(0)
}

/* A percent-encoded name, decoded. */
string scalar _dwaf_decode(string scalar s)
{
    string scalar out, two
    real scalar i
    out = ""
    for (i = 1; i <= strlen(s); i++) {
        two = substr(s, i + 1, 2)
        if (substr(s, i, 1) == "%" & ustrregexm(two, "^[0-9A-Fa-f][0-9A-Fa-f]" + char(36))) {
            out = out + char(frombase(16, two))
            i = i + 2
        }
        else out = out + substr(s, i, 1)
    }
    return(out)
}

/* request(): name=value pairs, a name given again making a list. Leaves in the
   caller: own_names, the names that are compared; own_args and own_request, as
   JSON, for the record; own_bad, a text that is no pair. The file has a line
   name<TAB>value for each value, what request_sha256 is the hash of. */
void _dwaf_own(string scalar file)
{
    transmorphic t
    string rowvector p
    string colvector N, V, u
    string scalar s, k, v, out, a, b
    real scalar i, j, cut
    real colvector o, hide
    N = V = J(0, 1, "")
    t = tokeninit(" ", "", (char(34) + char(34), char(96) + char(34) + char(34) + char(39)))
    tokenset(t, st_local("request"))
    p = tokengetall(t)
    for (i = 1; i <= cols(p); i++) {
        s = _dwaf_bare(p[i])
        // area="Burkina Faso" comes as two parts
        if (s == p[i] & substr(s, -1, 1) == "=" & i < cols(p)) {
            if (_dwaf_bare(p[i + 1]) != p[i + 1]) s = s + _dwaf_bare(p[++i])
        }
        cut = strpos(s, "=")
        k = strtrim(substr(s, 1, cut - 1))
        v = strtrim(substr(s, cut + 1, .))
        if (strlen(v) > 2 & substr(v, 1, 1) == char(34) & substr(v, -1, 1) == char(34)) v = substr(v, 2, strlen(v) - 2)
        if (!cut | v == "" | !ustrregexm(k, "^[A-Za-z_][A-Za-z0-9_.-]*" + char(36))) {
            st_local("own_bad", s)
            return
        }
        N = N \ k
        V = V \ _dwaf_query(v)
    }
    a = b = out = ""
    u = J(0, 1, "")
    for (i = 1; i <= rows(N); i++) if (!anyof(u, N[i])) u = u \ N[i]
    for (i = 1; i <= rows(u); i++) a = a + (i > 1 ? ", " : "") + _dwaf_js(u[i]) + ": " + (_dwaf_hit(u[i]) ? _dwaf_js("<redacted>") : _dwaf_list(select(V, N :== u[i])))
    hide = J(rows(N), 1, 0)
    for (i = 1; i <= rows(N); i++) hide[i] = _dwaf_hit(N[i]) | anyof(("timeout", "config", "headers"), N[i])
    if (rows(N)) {
        V = select(V, !hide)
        N = select(N, !hide)
    }
    if (rows(N)) {
        o = order((N, strofreal(1::rows(N), "%08.0f")), (1, 2))
        N = N[o]
        V = V[o]
        u = uniqrows(N)
        for (i = 1; i <= rows(u); i++) b = b + (i > 1 ? ", " : "") + _dwaf_js(u[i]) + ": " + _dwaf_list(select(V, N :== u[i]))
        for (j = 1; j <= rows(N); j++) out = out + N[j] + char(9) + _dwaf_line(V[j]) + char(10)
        st_local("own_names", invtokens(u'))
    }
    st_local("own_args", "{" + a + "}")
    st_local("own_request", "{" + b + "}")
    _dwaf_put(file, out)
}

/* A part of request() without the quotes around it. */
string scalar _dwaf_bare(string scalar s)
{
    if (substr(s, 1, 2) == char(96) + char(34)) return(substr(s, 3, strlen(s) - 4))
    if (substr(s, 1, 1) == char(34)) return(substr(s, 2, strlen(s) - 2))
    return(s)
}

string scalar _dwaf_list(string colvector v)
{
    string scalar s
    real scalar i
    if (rows(v) == 1) return(_dwaf_js(v[1]))
    s = ""
    for (i = 1; i <= rows(v); i++) s = s + (i > 1 ? ", " : "") + _dwaf_js(v[i])
    return("[" + s + "]")
}

/* A value on one line of the request. */
string scalar _dwaf_line(string scalar v)
{
    return(subinstr(subinstr(subinstr(v, char(92), 2 * char(92)), char(9), char(92) + "t"), char(10), char(92) + "n"))
}

/* Compare what is asked (the file of _dwaf_own) with the n values of the
   record that _dw_json has just returned, whose names are the caller's at<i>.
   Leaves said and first, the message and the first name that differs. */
void _dwaf_differ(string scalar file, real scalar n, string rowvector ignore)
{
    string colvector L, AN, AV, FN, FV, u, a, f
    string scalar said, bare
    real scalar i, cut
    L = cat(file)
    AN = AV = FN = FV = J(0, 1, "")
    for (i = 1; i <= rows(L); i++) {
        cut = strpos(L[i], char(9))
        AN = AN \ substr(L[i], 1, cut - 1)
        AV = AV \ substr(L[i], cut + 1, .)
    }
    for (i = 1; i <= n; i++) {
        FN = FN \ st_local("at" + strofreal(i))
        FV = FV \ _dwaf_line(_dwaf_url(st_global("r(v" + strofreal(i) + ")")))
    }
    u = uniqrows(AN \ FN)
    said = ""
    for (i = 1; i <= rows(u); i++) {
        bare = substr(u[i], 1, strpos(u[i] + ".", ".") - 1)
        if (anyof(ignore, u[i]) | anyof(ignore, bare)) continue
        a = select(AV, AN :== u[i])
        f = select(FV, FN :== u[i])
        if (rows(a) == rows(f)) {
            if (a == f) continue
        }
        if (said == "") st_local("first", u[i])
        if (!rows(a)) a = ""
        if (!rows(f)) f = ""
        said = said + (said == "" ? "" : "; ") + u[i] + ": frozen " + _dwaf_show(invtokens(f', ", ")) + ", asked " + _dwaf_show(invtokens(a', ", "))
    }
    st_local("said", said)
}

/* A value of a request, for a message. */
string scalar _dwaf_show(string scalar v)
{
    if (v == "") return("(not given)")
    if (v == "<default>") return("(left to its default)")
    if (v == "<none>") return("(none)")
    return(ustrlen(v) > 80 ? usubstr(v, 1, 77) + "..." : v)
}

/* A URL without the credentials in it: R's .dw_redact_url(). */
/* A value of a request without the credentials in it: a text such as
   year=2025&api_key=... is read as the query of a URL. */
string scalar _dwaf_query(string scalar v)
{
    string scalar mark
    if (!strpos(v, "=") | ustrregexm(v, "^[A-Za-z][A-Za-z0-9+.-]*://")) return(_dwaf_url(v))
    mark = (substr(v, 1, 1) == "?" ? "" : "?")
    return(substr(_dwaf_url("q://" + mark + v), 5 + strlen(mark), .))
}

string scalar _dwaf_url(string scalar url)
{
    string scalar s, base, tail, item, key, name, out
    string rowvector items
    real scalar k, i
    s = url
    if (!ustrregexm(s, "^[A-Za-z][A-Za-z0-9+.-]*://")) return(s)
    if (ustrregexm(s, "^([^/]*://)[^/?#]*@(.*)" + char(36))) s = ustrregexs(1) + "<redacted>@" + ustrregexs(2)
    k = strpos(s, "?")
    if (!k) return(s)
    base = substr(s, 1, k)
    s = substr(s, k + 1, .)
    tail = ""
    k = strpos(s, "#")
    if (k) {
        tail = substr(s, k, .)
        s = substr(s, 1, k - 1)
    }
    items = tokens(s, "&")
    out = ""
    for (i = 1; i <= cols(items); i++) {
        item = items[i]
        k = strpos(item, "=")
        if (k) {
            key = substr(item, 1, k - 1)
            name = _dwaf_decode(key)
            if (_dwaf_hit(name) | anyof(("key", "sig", "pwd"), strlower(name))) item = key + "=<redacted>"
        }
        out = out + item
    }
    return(base + out + tail)
}

string scalar _dwaf_js(string scalar s)
{
    string scalar t, b
    real scalar i
    b = char(92)
    t = subinstr(subinstr(s, b, b + b), char(34), b + char(34))
    for (i = 1; i <= 31; i++) t = subinstr(t, char(i), " ")
    return(char(34) + t + char(34))
}

string scalar _dwaf_text(string scalar file)
{
    real scalar fh
    string scalar s, buf
    fh = fopen(file, "r")
    buf = ""
    while ((s = fread(fh, 1048576)) != J(0, 0, "")) buf = buf + s
    fclose(fh)
    return(buf)
}

void _dwaf_put(string scalar file, string scalar text)
{
    real scalar fh
    if (fileexists(file)) unlink(file)
    fh = fopen(file, "w")
    fwrite(fh, text)
    fclose(fh)
}

/* The file with every line ending as LF, or as CRLF. */
real scalar _dwaf_size(string scalar f)
{
    real scalar fh, n
    fh = _fopen(f, "r")
    if (fh < 0) return(.)
    fseek(fh, 0, 1)
    n = ftell(fh)
    fclose(fh)
    return(n)
}

void _dwaf_eol(string scalar from, string scalar to, real scalar crlf)
{
    string scalar s
    s = subinstr(_dwaf_text(from), char(13) + char(10), char(10))
    if (crlf) s = subinstr(s, char(10), char(13) + char(10))
    _dwaf_put(to, s)
}

/* The request, one line "name<TAB>value" for each argument, in byte order of
   the names: what request_sha256 is the hash of. */
void _dwaf_request(string scalar names, string scalar file)
{
    string rowvector n
    string scalar out, v
    real scalar i
    n = sort(tokens(names)', 1)'
    out = ""
    for (i = 1; i <= cols(n); i++) {
        v = _dwaf_url(st_local(n[i]))
        if (v == "") continue
        out = out + n[i] + char(9) + _dwaf_line(v) + char(10)
    }
    _dwaf_put(file, out)
}

/* The lines of a record's metadata that the toolkit writes. given: the
   arguments of the call; names: those of the source, defaults filled in. */
void _dwaf_meta(string scalar file, string scalar given, string scalar names, string scalar sha)
{
    string scalar out
    string rowvector two
    string rowvector n
    real scalar i, j
    string scalar obj
    two = (given, names)
    out = ""
    out = out + _dwaf_js("api") + ": " + _dwaf_js(st_local("api")) + char(10)
    out = out + _dwaf_js("fetch_key") + ": " + _dwaf_js(st_local("fetchkey")) + char(10)
    out = out + _dwaf_js("fetched_at") + ": " + _dwaf_js(st_local("now")) + char(10)
    out = out + _dwaf_js("elapsed_secs") + ": " + strtrim(strofreal(strtoreal(st_local("elapsed")), "%12.0g")) + char(10)
    out = out + _dwaf_js("refresh_flag") + ": " + (st_local("overwrite") == "" ? "false" : "true") + char(10)
    if (st_local("is_own") == "1") {
        out = out + _dwaf_js("fetch_args") + ": " + st_local("own_args") + char(10)
        out = out + _dwaf_js("request") + ": " + st_local("own_request") + char(10)
    }
    else for (j = 1; j <= 2; j++) {
        n = tokens(two[j])
        if (j == 2) n = sort(n', 1)'
        obj = ""
        for (i = 1; i <= cols(n); i++) {
            if (st_local(n[i]) == "") continue
            obj = obj + (obj == "" ? "" : ", ") + _dwaf_js(n[i]) + ": " + _dwaf_js(_dwaf_url(st_local(n[i])))
        }
        out = out + _dwaf_js(j == 1 ? "fetch_args" : "request") + ": {" + obj + "}" + char(10)
    }
    if (sha != "") out = out + _dwaf_js("request_sha256") + ": " + _dwaf_js(sha) + char(10)
    if (st_local("prev_kept_as") != "") {
        n = ("sha256", "user", "fetched_at", "kept_as")
        obj = ""
        for (i = 1; i <= cols(n); i++) {
            obj = obj + (i == 1 ? "" : ", ") + _dwaf_js(n[i]) + ": "
            obj = obj + (st_local("prev_" + n[i]) == "" ? "null" : _dwaf_js(st_local("prev_" + n[i])))
        }
        out = out + _dwaf_js("previous_fetch") + ": {" + obj + "}" + char(10)
    }
    _dwaf_put(file, out)
}
end
