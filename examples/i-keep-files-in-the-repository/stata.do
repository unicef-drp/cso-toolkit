* Use case I: keep the files in the repository, and commit their records.
*
* A project says in cso_project.yml that the original of each data file is
* kept in the repository, where Git ignores it, with copies on Teams and Z:.
* A producer placed a small table on Teams by hand: dw_sync_places copies it
* to the other places and writes its record. The producer reads the table
* and saves an indicator, which goes to the three places in one call. The
* copy on Z: goes missing, and a second synchronisation puts it back. Last,
* dw_commit_manifests commits the records, and none of the data.
*
* This twin does not read the record back or ask Git what it tracks, which
* R and Python do.
*
* Every root is in a temporary folder, so the do-file runs offline anywhere;
* it needs git. Run it from the repository root:
*     do examples/i-keep-files-in-the-repository/stata.do
* Twins: r.R and python.py in this folder.

version 16
clear all
adopath ++ "`c(pwd)'/stata/src"

* 1. The project: its settings say where the originals are kept, and its
*    .gitignore leaves the data out and lets the records in.
local root = subinstr(c(tmpdir), "\", "/", .)
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local root = regexr("`root'", "/$", "") + "/use_case_i_`stamp'"
mkdir "`root'"
foreach f in teams teams/raw teams/raw/ed teams/wrk z project {
    mkdir "`root'/`f'"
}
tempname fh
file open `fh' using "`root'/project/cso_project.yml", write text
file write `fh' "schema: cso_project/1" _n "places:" _n "  default: repo" _n
file write `fh' "  repo_raw: data/raw" _n "  repo_wrk: data/wrk" _n
file close `fh'
file open `fh' using "`root'/project/.gitignore", write text
file write `fh' "data/**" _n "!data/**/" _n "!data/**/*.provenance.json" _n ".dw_base/" _n
file close `fh'
local git `"git -C "`root'/project""'
shell `git' init -q
shell `git' config user.name Producer
shell `git' config user.email producer@example.org
shell `git' add -A
shell `git' commit -q -m "Start the project"

global dw_verbose "0"
global dw_mode "producer"
global rootFolder "`root'/project"
global teamsFolder "`root'/teams"
global teamsFolderCanonical "`root'/teams"
global teamsRawData "`root'/teams/raw"
global teamsRawDataCanonical "`root'/teams/raw"
global teamsWrkData "`root'/teams/wrk"
global teamsWrkDataCanonical "`root'/teams/wrk"
global dwZDrive "`root'/z"
global dw_z_available "1"

* 2. A table that the producer placed on Teams by hand. A dry run says what
*    would be done; the call copies the table and writes its record.
file open `fh' using "$teamsRawData/ed/targets.csv", write text
file write `fh' "REF_AREA,TARGET" _n "AAA,90" _n "BBB,80" _n
file close `fh'
dw_sync_places "$teamsRawData/ed", byhand(teams) dryrun
local dry_run "`r(status1)'"
capture confirm file "$rootFolder/data/raw/ed/targets.csv"
local copied_by_dry_run = cond(_rc == 0, "true", "false")
dw_sync_places "$teamsRawData/ed", byhand(teams)
local placed "`r(status1)'"
local placed_record "`r(record1)'"
local copied_to "`r(made1)'"
capture confirm file "$rootFolder/data/raw/ed/targets.csv"
local in_repository = cond(_rc == 0, "true", "false")

* 3. Read the table and save an indicator: one call, three places
dw_use, filename("$teamsRawData/ed/targets.csv")
generate MET = _n == 1
dw_save, filename("dw_ed_targets.csv") path("$teamsWrkData/ed") idvars(REF_AREA)
local rel "wrk/ed/dw_ed_targets.csv"
local saved_in ""
foreach p in repo teams z {
    local at = cond("`p'" == "repo", "$rootFolder/data", cond("`p'" == "teams", "$teamsFolder", "$dwZDrive"))
    capture confirm file "`at'/`rel'"
    if !_rc local saved_in = strtrim("`saved_in' `p'")
}

* 4. The copy on Z: goes missing. Synchronise the folder: it is back, and a
*    second call finds nothing to do.
erase "$dwZDrive/`rel'"
dw_sync_places "$teamsWrkData/ed"
local z_missing "`r(status1)'"
local z_back "`r(made1)'"
dw_sync_places "$teamsWrkData/ed"
local then "`r(status1)'"

* 5. Commit the records, and none of the data
dw_commit_manifests, dryrun
local to_commit = r(n)
dw_commit_manifests, message("Manifests of the first round")
local committed = r(n)
dw_commit_manifests, dryrun
local left = r(n)

* The result, as the R and Python twins write it (the steps Stata has)
* The test suite names the file in $cso_example_result (Stata cannot set
* an environment variable for itself); a shell can use CSO_EXAMPLE_RESULT.
local out "$cso_example_result"
if "`out'" == "" local out : env CSO_EXAMPLE_RESULT
local steps dry_run copied_by_dry_run placed placed_record copied_to in_repository saved_in z_missing z_back then to_commit committed left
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
foreach g in dw_verbose dw_mode rootFolder teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical ///
    teamsWrkData teamsWrkDataCanonical dwZDrive dw_z_available {
    global `g' ""
}
