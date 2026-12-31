*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_download_raw -- download an original source file into the raw data folder.
*
* Stata sibling of R's dw_download_raw() (r/R/dw_download.R) and Python's
* (python/src/dw_download.py). Saves a file that a source publishes at a web
* address, unchanged, under $teamsRawData, with a provenance record beside
* it. For files a project keeps as published, such as a statistical
* office's bulk files. It is called by hand when there is a new edition,
* never by a pipeline run.
*
*   dw_download_raw "url" , to(rel_path) [vintage(string) overwrite]
*
* The download goes to a temporary file first and is checked there: its
* size and checksum, when the server gives them, and its content (a gzip
* file must read to its end; a zip or Excel file must list its contents).
* A file that is already there with the same content is kept, and the
* download is added to its record; one with a different content stops the
* command, unless overwrite is given, which only a producer may do
* (replace before v0.21.0; that name stops). Only an address that matches
* $dw_url_allowlist is downloaded.
*
* The file that overwrite replaces is never lost: it is kept first, with its
* record, in the folder _superseded beside it, in each place that is
* overwritten (#601). The command shows the note DOWNLOAD_REPLACED, which says
* where, and returns it as dw_warnings does.
*
* Mode contract: in a producer session the file is saved in the deposit and
* copied to Z: when it is available. In a reviewer session $teamsRawData is
* the reviewer's sandbox, and the command stops if it is the deposit: a
* reviewer may download, to check that the deposited files are still the
* publisher's, but never into the deposit.
*
* Needs Stata 17 or later: the download and its checks use Java.
* _dw_download does the work. Parity case: conformance/cases/download_raw.json.

cap program drop dw_download_raw
program define   dw_download_raw, rclass
    version 16
    syntax [anything(name=url id="address" everything)] , [ TO(string) VINtage(string) OVERWRITE FILLZ(string) REPLACE ]
    if "`replace'" != "" _dw_args renamed dw_download_raw replace overwrite
    _dw_z_check setting, fn(dw_download_raw) value(`"`fillz'"')
    local fillz "`r(fill)'"
    if "`overwrite'" != "" _dw_args producer dw_download_raw "a downloaded file"
    local n_before = 0$DW_WARN_N
    _dw_download `url' , to(`"`to'"') vintage(`"`vintage'"') fillz(`fillz') `overwrite'
    if !r(ok) {
        local rc = r(rc)
        if r(said) exit `rc'
        noi di as error `"{phang}[cso_toolkit.dw_download_raw] `r(what)'{p_end}"'
        noi di as error `"{phang}  Why: `r(why)'{p_end}"'
        noi di as error `"{phang}  Fix: `r(fix)'{p_end}"'
        exit `rc'
    }
    return scalar bytes = r(bytes)
    return local warning `"`r(warning)'"'
    return local path `"`r(path)'"'
    return local same_as_deposit "`r(same_as_deposit)'"
    return local z "`r(z)'"
    return local z_filled_by `"`r(z_filled_by)'"'
    return local last_modified `"`r(last_modified)'"'
    return local sha256 "`r(sha256)'"
    return local status "`r(status)'"
    return local file `"`r(file)'"'
    quietly dw_warnings, from(`n_before')
    return add
end
