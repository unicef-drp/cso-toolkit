*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_warn -- show and keep a warning, a note or a stop that carries a code (#602).
*
* Internal. R's .dw_warn() and Python's _warn(). The codes are listed in
* conformance/warning_codes.json; conformance/tests/test_warning_codes.py
* compares the table below with it.
*
*   _dw_warn <code>, fn(<command>) message(<one sentence>) why() fix() [path(<file>)]
*
* path() is the file the finding is about: its SHA-256, and when, by whom and
* with which language it was fetched, are read from its record.
*
* A code of the level stop is kept too, and then stops with error 459, or
* with rc(#), the number the command stopped with before it had a code. d1()
* to d3() are more lines of such a message. keeponly keeps the record and
* returns: the command shows the message itself. A text that starts with a
* single quote needs plain double quotes around it, not compound ones.
*
* Shown at once, whatever $dw_verbose is. Kept in the globals $DW_WARN_N and
* $DW_WARN<#>_<field>, which -dw_warnings- returns. When $CSO_RUN_DIR (or the
* environment variable of that name) is a folder, as in a run of dw_run that
* keeps records, one line of JSON is added to its warnings.jsonl.

cap program drop _dw_warn
program define   _dw_warn
    version 16
    syntax name(name=code) , FN(string) MESSage(string asis) FIX(string asis) ///
        [ WHY(string asis) PATH(string) RC(integer 0) D1(string asis) D2(string asis) D3(string asis) KEEPonly ]
    * In Mata, and macval() below: a URL in the text can hold a dollar sign,
    * which another expansion would take for a global.
    foreach k in message why fix d1 d2 d3 {
        mata: st_local("`k'", _dwwarn_bare(st_local("`k'")))
    }

    * code: level in a producer's session, in a reviewer's or a publisher's,
    * about a file
    local AGGREGATE_NO_COUNTRY_COLUMN "warning warning 0"
    local AGGREGATE_ROWS_DROPPED      "warning warning 0"
    local ARGUMENT_RENAMED            "stop    stop    0"
    local COMPARE_CURRENT_EMPTY       "warning warning 0"
    local COMPARE_LOG_DIFFERS         "warning warning 0"
    local COMPARE_REFERENCE_EMPTY     "warning warning 0"
    local COPY_DAMAGED                "stop    stop    1"
    local DOWNLOAD_COPY_FAILED        "warning warning 1"
    local DOWNLOAD_NO_MANIFEST        "warning warning 0"
    local DOWNLOAD_RECORD_NOT_COPIED  "warning warning 0"
    local DOWNLOAD_REPLACED           "note    note    1"
    local DRIVE_NOT_MAPPED            "warning warning 0"
    local FETCH_COPY_CHANGED          "stop    stop    1"
    local FETCH_COPY_NOT_CHECKED      "warning warning 1"
    local FETCH_DATES_MIXED           "warning note    0"
    local FETCH_METADATA_RESERVED     "warning warning 0"
    local FETCH_METADATA_UNNAMED      "warning warning 0"
    local FETCH_NEW                   "note    warning 1"
    local FETCH_NOT_DEPOSITED         "warning warning 1"
    local FETCH_NOT_UTF8              "warning warning 0"
    local FETCH_NO_RECORD             "warning warning 1"
    local FETCH_OLD                   "warning note    1"
    local FETCH_OLD_FORMAT            "note    warning 1"
    local FETCH_REPLACED              "note    note    1"
    local FETCH_REQUEST_DIFFERS       "stop    stop    1"
    local FETCH_REQUEST_NOT_COMPARED  "note    warning 1"
    local FETCH_VERSION_IGNORED       "warning warning 0"
    local FILE_DIFFERS                "stop    stop    1"
    local FILE_EXISTS                 "stop    stop    1"
    local FILE_NOT_FOUND              "stop    stop    1"
    local FORMAT_NOT_SUPPORTED        "stop    stop    1"
    local GROUP_COUNTRY_OUTSIDE       "warning warning 0"
    local GROUP_SEVERAL_NAMES         "warning warning 0"
    local KEYS_NOT_UNIQUE             "stop    stop    0"
    local MANIFEST_NOT_COMMITTED      "stop    stop    0"
    local MANIFEST_NOT_FINISHED       "warning warning 1"
    local MERGE_HOW_DIFFERS           "warning warning 0"
    local NESTWEIGHT_MISSING_STRATUM  "warning warning 0"
    local NETWORK_NOT_ALLOWED         "stop    stop    0"
    local PLACES_DIFFER               "warning warning 1"
    local PLACES_NO_RECORD            "note    note    1"
    local POP_AGES_DIFFER             "warning warning 0"
    local POP_OPTIONS                 "note    note    0"
    local POP_SCENARIOS_DIFFER        "warning warning 0"
    local POP_SOURCE_DEFAULT          "warning warning 0"
    local PROJECT_RECORD_NOT_UPDATED  "warning warning 1"
    local PROVENANCE_OUTPUT_CHANGED   "warning warning 0"
    local PUBLISH_COPIES_DIFFER       "warning stop    1"
    local PUBLISH_FILE_MISSING        "warning stop    1"
    local PUBLISH_MANIFEST_DIFFERS    "warning stop    1"
    local PUBLISH_MANIFEST_MISSING    "warning stop    1"
    local PUBLISH_NOT_CHECKED         "warning stop    1"
    local PUBLISH_RECORD_DIFFERS      "warning stop    1"
    local PUBLISH_RECORD_MISSING      "warning stop    1"
    local RECORD_NOT_READABLE         "stop    stop    1"
    local REGISTER_FINDINGS           "warning warning 0"
    local REPORT_COLUMN_NOT_FOUND     "warning warning 0"
    local REPORT_NOT_WRITTEN          "warning warning 1"
    local REVIEW_CHECK_FAILED         "warning warning 1"
    local REVIEW_MANIFEST_DIFFERS     "warning warning 1"
    local REVIEW_NO_FOLDER            "warning warning 0"
    local REVIEW_Z_DIFFERS            "warning warning 1"
    local REVIEW_Z_FILLED             "warning warning 1"
    local REVIEW_Z_NOT_FILLED         "warning warning 1"
    local REVIEW_Z_NOT_REPLACED       "stop    stop    1"
    local REVIEW_Z_NO_DATE            "stop    stop    1"
    local REVIEW_Z_REPLACED           "note    note    1"
    local RUN_OUTPUT_EMPTY            "warning warning 0"
    local RUN_RECORD_INCOMPLETE       "warning warning 0"
    local SAVE_ARGUMENT_IGNORED       "warning warning 0"
    local SAVE_COPY_FAILED            "stop    stop    1"
    local SAVE_FILE_IN_GIT            "stop    stop    1"
    local SAVE_MIRROR_FAILED          "warning warning 1"
    local SAVE_NO_Z_COPY              "warning warning 1"
    local SAVE_PLACE_NOT_REACHED      "stop    stop    1"
    local SAVE_RECORD_INCOMPLETE      "warning warning 1"
    local SOURCE_NO_ANSWER            "stop    stop    0"
    local SOURCE_REFUSED              "stop    stop    0"
    local STAGE_SOURCE_CHANGED        "warning warning 1"
    local SYNC_BEHIND_TARGET          "warning warning 0"
    local SYNC_FILES_REMOVED          "warning warning 0"
    local SYNC_NAMES_REMOVED          "warning warning 0"
    local SYNC_NEWER_RELEASE          "note    note    0"
    local SYNC_NO_YAML                "warning warning 0"
    local SYNC_PINS_DIFFER            "warning warning 0"
    local SYNC_TAG_MOVED              "warning warning 0"
    local UNZIP_FILES_OLD             "warning warning 0"
    local USE_CELLS_AS_MISSING        "warning warning 1"
    local USE_COLS_NOT_MATCHED        "warning warning 1"
    local USE_COPIES_DIFFER           "warning warning 1"
    local USE_COPY_UPDATED            "note    note    1"
    local USE_FILE_CHANGED            "warning warning 1"
    local USE_FROZEN_ROOT_NOT_SET     "warning warning 0"
    local USE_LOCAL_CHANGED           "warning warning 1"
    local USE_LOCAL_COPY              "warning warning 1"
    local USE_RECORD_NOT_WRITTEN      "warning warning 1"
    local USE_Z_COPY                  "warning warning 1"
    local WRITE_NOT_ALLOWED           "stop    stop    0"
    if `"``code''"' == "" {
        noi di as error "{phang}[cso_toolkit.`fn'] Unknown warning code `code'.{p_end}"
        exit 198
    }
    local level : word `=1 + inlist("$dw_mode", "reviewer", "publisher")' of ``code''
    if `rc' local level "stop"

    * A command that deals itself with what an inner call finds sets
    * $DW_WARN_OFF around it: nothing is shown or kept, and a stop still stops.
    if "$DW_WARN_OFF" == "1" {
        if "`level'" == "stop" exit cond(`rc', `rc', 459)
        exit
    }

    local mode "$dw_mode"
    _dw_current_user user
    local language "Stata"
    quietly dw_toolkit_version
    local toolkit_version "`r(version)'"
    capture quietly _dw_utc
    local at "`r(now)'"
    foreach k in sha256 fetched_at fetched_by fetched_with {
        local `k' ""
    }
    if `"`path'"' != "" {
        local path = subinstr(`"`path'"', "\", "/", .)
        * Off: a record that cannot be read is what the call itself reports.
        global DW_WARN_OFF 1
        capture quietly dw_provenance_read `"`path'"'
        local prc = _rc
        global DW_WARN_OFF ""
        if !`prc' & r(found) == 1 {
            local fetched_at `"`r(written_at)'"'
            local fetched_by `"`r(user)'"'
            local fetched_with "`r(written_with_language)'"
            * A copy converted to an open format was fetched by whoever wrote
            * the old one.
            * No such file when the path is itself a record.
            capture quietly _dw_json using `"`path'.provenance.json"', keys(metadata.converted_from.user metadata.fetched_at)
            if !_rc & `"`r(v1)'"' != "" local fetched_by `"`r(v1)'"'
            if !_rc & "`r(t2)'" == "string" local fetched_at `"`r(v2)'"'
        }
        capture quietly _dw_sha256 using `"`path'"'
        if !_rc local sha256 "`r(sha256)'"
    }

    local n = 1 + 0$DW_WARN_N
    global DW_WARN_N `n'
    local fields code level function mode user language toolkit_version at message why fix path sha256 fetched_at fetched_by fetched_with
    local function = regexr("`fn'", "[:/].*$", "")
    foreach k of local fields {
        mata: st_global("DW_WARN`n'_`k'", st_local("`k'"))
    }

    * No credential of a URL in what is kept: it is written to a file.
    foreach k in message why fix {
        mata: st_global("DW_WARN`n'_`k'", _dwwarn_url(st_local("`k'")))
    }

    local dir `"$CSO_RUN_DIR"'
    if `"`dir'"' == "" local dir : env CSO_RUN_DIR
    if `"`dir'"' != "" capture mata: _dwwarn_line(st_local("dir"), st_local("fields"), "DW_WARN`n'_")

    if "`keeponly'" != "" exit
    local as = cond("`level'" == "note", "text", "error")
    local tag = cond("`level'" == "note", " (note)", "")
    noi di as `as' `"{phang}[cso_toolkit.`fn'] `code'`tag': `macval(message)'{p_end}"'
    * With rc() the message is one the command already had: it says itself
    * which file it is about, in its own lines.
    if `rc' {
        forvalues i = 1/3 {
            if `"`macval(d`i')'"' != "" noi di as error `"{phang}  `macval(d`i')'{p_end}"'
        }
        if `"`macval(why)'"' != "" noi di as error `"{phang}  Why: `macval(why)'{p_end}"'
        noi di as error `"{phang}  Fix: `macval(fix)'{p_end}"'
        exit `rc'
    }
    if `"`path'"' != "" noi di as `as' `"{phang}  File: `path'{p_end}"'
    local known `"`fetched_at'"'
    if `"`fetched_by'"' != "" local known `"`known' by `fetched_by'"'
    if `"`fetched_with'"' != "" local known `"`known' with `fetched_with'"'
    if `"`known'"' != "" noi di as `as' `"{phang}  Fetched: `=strtrim(`"`known'"')'{p_end}"'
    noi di as `as' `"{phang}  Why: `macval(why)'{p_end}"'
    noi di as `as' `"{phang}  Fix: `macval(fix)'{p_end}"'
    if "`level'" == "stop" exit 459
end

version 16
mata:
// An option's text without the quotes around it.
string scalar _dwwarn_bare(string scalar s)
{
    string scalar t
    t = strtrim(s)
    if (substr(t, 1, 2) == char(96) + char(34) & substr(t, -2, 2) == char(34) + char(39)) return(substr(t, 3, strlen(t) - 4))
    if (strlen(t) > 1 & substr(t, 1, 1) == char(34) & substr(t, -1, 1) == char(34)) return(substr(t, 2, strlen(t) - 2))
    return(t)
}

// One JSON string; an empty value is null.
string scalar _dwwarn_js(string scalar s)
{
    string scalar t
    real scalar i
    if (s == "") return("null")
    t = subinstr(s, char(92), char(92) + char(92))
    t = subinstr(t, char(34), char(92) + char(34))
    for (i = 1; i <= 31; i++) t = subinstr(t, char(i), " ")
    return(char(34) + t + char(34))
}

// A text without the credentials of the URLs in it. The regular expression is
// R's and Python's; its dollar sign is written as a character, not a global.
string scalar _dwwarn_url(string scalar s)
{
    string scalar t
    t = ustrregexra(s, "(://)[^/?#\s]*@", char(36) + "1<redacted>@")
    return(ustrregexra(t, "([?&](?:[^=&\s]*(?:key|token|secret|passw|pwd|auth|signature|credential)[^=&\s]*|sig)=)[^&#\s]+",
        char(36) + "1<redacted>", 1))
}

void _dwwarn_line(string scalar dir, string scalar fields, string scalar stub)
{
    string rowvector f
    string scalar s
    real scalar i, fh
    if (!direxists(dir)) return
    f = tokens(fields)
    s = ""
    for (i = 1; i <= cols(f); i++) {
        s = s + (i > 1 ? "," : "") + char(34) + f[i] + char(34) + ":" + _dwwarn_js(st_global(stub + f[i]))
    }
    fh = fopen(dir + "/warnings.jsonl", "a")
    fwrite(fh, "{" + s + "}" + char(10))
    fclose(fh)
}
end
