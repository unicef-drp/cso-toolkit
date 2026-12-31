* Use case H: bring in the files a source publishes.
*
* A source publishes its files at web addresses. A producer downloads one,
* then the whole list of an edition: each file is checked before it is
* saved under the raw data folder, with a record of the download beside it
* and a copy on Z:, and the list leaves a manifest beside the records of
* the runs. Later the source corrects a file: the download stops, because
* a file that is there is never replaced unless asked, and goes through
* once the producer names the file. One of the files is a zip: its files
* are extracted beside it, each with a record. Last, a reviewer downloads
* the same list into a sandbox, to check that the deposit still holds what
* the source publishes.
*
* This twin reports the steps the commands return; it does not open the
* manifest or the records, which R and Python read back.
*
* The "site" is a folder of made-up files read through file:// addresses,
* and every root is in a temporary folder, so the do-file runs offline
* anywhere. It needs Stata 17 or later: the download commands check a file
* with Java. Run it from the repository root:
*     do examples/h-download-source-files/stata.do
* Twins: r.R and python.py in this folder.

version 16
clear all
adopath ++ "`c(pwd)'/stata/src"
if c(stata_version) < 17 {
    display as text "This use case needs Stata 17 or later; nothing was run."
    exit
}
local fixtures : env CSO_FIXTURES
if "`fixtures'" == "" local fixtures "conformance/fixtures"
local fixtures = subinstr("`fixtures'", "\", "/", .)
if !regexm("`fixtures'", "^(/|[A-Za-z]:)") local fixtures = subinstr(c(pwd), "\", "/", .) + "/`fixtures'"

* 1. The session: a producer, with every root in a temporary folder. The
*    profile lists the sites downloads may come from, and says where the
*    records of the runs are kept.
local root = subinstr(c(tmpdir), "\", "/", .)
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local root = regexr("`root'", "/$", "") + "/use_case_h_`stamp'"
mkdir "`root'"
foreach f in teams teams/raw z project sandbox sandbox/raw {
    mkdir "`root'/`f'"
}
global dw_verbose "0"
global dw_mode "producer"
global teamsFolder "`root'/teams"
global teamsFolderCanonical "`root'/teams"
global teamsRawData "`root'/teams/raw"
global teamsRawDataCanonical "`root'/teams/raw"
global dwZDrive "`root'/z"
global dw_z_available "1"
global projectFolder "`root'/project"
global dw_records_dir "records"
global dw_url_allowlist `""^file://""'
local site = "file://" + cond(substr("`fixtures'", 1, 1) == "/", "", "/") + "`fixtures'/download"

* 2. One file: checked, saved as published, recorded
dw_download_raw "`site'/population.csv.gz", to("census/2024/population.csv.gz") vintage(2024)
local first_status "`r(status)'"

* 3. The files of the edition, from a list. The file that is already there
*    is found the same and kept.
tempname fh
file open `fh' using "`root'/census_2024.csv", write text replace
file write `fh' "key,url,rel_path" _n
file write `fh' "population,`site'/population.csv.gz,census/2024/population.csv.gz" _n
file write `fh' "codes,`site'/codes.zip,census/2024/codes.zip" _n
file close `fh'
dw_download_files using "`root'/census_2024.csv", sector(census) vintage(2024)
local list_status = subinstr("`r(status)'", " ", ",", .)
capture confirm file "$dwZDrive/raw/census/2024/codes.zip"
local z_copy = cond(_rc == 0, "true", "false")

* 4. The source corrects the population file. The download stops: nothing
*    is replaced until the producer has looked and names the file.
file open `fh' using "`root'/census_2024.csv", write text replace
file write `fh' "key,url,rel_path" _n
file write `fh' "population,`site'/population_corrected.csv.gz,census/2024/population.csv.gz" _n
file write `fh' "codes,`site'/codes.zip,census/2024/codes.zip" _n
file close `fh'
capture noisily dw_download_files using "`root'/census_2024.csv", sector(census) vintage(2024)
local corrected_stops = cond(_rc == 459, "true", "false")
quietly checksum "$teamsRawData/census/2024/population.csv.gz"
local now = r(checksum)
quietly checksum "`fixtures'/download/population.csv.gz"
local file_kept = cond(`now' == r(checksum), "true", "false")
dw_download_files using "`root'/census_2024.csv", sector(census) vintage(2024) overwrite(population)
local replaced_status = subinstr("`r(status)'", " ", ",", .)

* 5. The codes come in a zip. Its files go to a folder beside it, each with a
*    record that names the zip, and are read as any other file.
dw_unzip "census/2024/codes.zip", files("codes.csv")
local unzipped "`r(file1)' `r(status1)'"
local path "`r(path1)'"
dw_use, filename("`path'")
local codes_read = r(n_rows)

* 6. A reviewer checks the deposit against the source: the files go to the
*    reviewer's sandbox, never to the deposit, and each says whether it
*    equals the deposit's file.
global dw_mode "reviewer"
global teamsRawData "`root'/sandbox/raw"
capture frame drop check
dw_download_files using "`root'/census_2024.csv", sector(census) vintage(2024) frame(check)
local reviewer_status = subinstr("`r(status)'", " ", ",", .)
frame check: local same_as_deposit = cond(same_as_deposit[1] == 1, "true", "false") + "," + cond(same_as_deposit[2] == 1, "true", "false")
frame drop check
local runs : dir "$projectFolder/records/census/runs" dirs "*"
local manifests : word count `runs'

* The result, as the R and Python twins write it (the steps Stata has)
* The test suite names the file in $cso_example_result (Stata cannot set
* an environment variable for itself); a shell can use CSO_EXAMPLE_RESULT.
local out "$cso_example_result"
if "`out'" == "" local out : env CSO_EXAMPLE_RESULT
local steps first_status list_status z_copy corrected_stops file_kept replaced_status unzipped codes_read reviewer_status same_as_deposit manifests
foreach s of local steps {
    display as result "`s': ``s''"
}
if "`out'" != "" {
    file open `fh' using "`out'", write text replace
    file write `fh' `""step","value""' _n
    foreach s of local steps {
        file write `fh' `""`s'","``s''""' _n
    }
    file close `fh'
}
foreach g in dw_verbose dw_mode teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical ///
    dwZDrive dw_z_available projectFolder dw_records_dir dw_url_allowlist {
    global `g' ""
}
