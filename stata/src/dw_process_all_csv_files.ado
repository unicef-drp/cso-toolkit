*! version 1.1 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_process_all_csv_files -- a Markdown report for every CSV in a folder.
*
* Stata sibling of R/Python dw_process_all_csv_files(). Lists the .csv
* files in the folder (not its subfolders), sorted by name, and runs
* dw_generate_markdown_report on each with the same options.
*
*   dw_process_all_csv_files "<folder>", country() year() indicator()
*       value() [outputpath() norefresh]
*
* Returns r(n) (the reports written or kept) and r(files) (their paths).

cap program drop dw_process_all_csv_files
program define   dw_process_all_csv_files, rclass
    version 16
    syntax anything(name=folder id="folder") , COUNTRY(string) YEAR(string) ///
        INDICATOR(string) VALUE(string) [OUTputpath(string) noREFResh]
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local folder `folder'
    local folder = subinstr(`"`folder'"', "\", "/", .)
    while length(`"`folder'"') > 1 & substr(`"`folder'"', -1, 1) == "/" & substr(`"`folder'"', -2, 1) != ":" {
        local folder = substr(`"`folder'"', 1, length(`"`folder'"') - 1)
    }
    mata: st_local("isdir", strofreal(direxists(st_local("folder"))))
    if !`isdir' {
        noi di as error `"{phang}[cso_toolkit.dw_process_all_csv_files] Folder not found: `folder'{p_end}"'
        noi di as error `"{phang}  Fix: pass an existing folder; relative paths are resolved against `c(pwd)'.{p_end}"'
        error 601
    }
    local fs : dir `"`folder'"' files "*.csv", respectcase
    local fs : list sort fs
    local n 0
    local written ""
    foreach f of local fs {
        if !ustrregexm(`"`f'"', "(?i)\.csv$") continue
        if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_process_all_csv_files] processing `folder'/`f'{p_end}"'
        dw_generate_markdown_report `"`folder'/`f'"', country(`country') year(`year') ///
            indicator(`indicator') value(`value') outputpath(`outputpath') `refresh'
        local ++n
        local written `"`written' `"`r(file)'"'"'
    }
    return scalar n = `n'
    return local files `"`: list clean written'"'
end
