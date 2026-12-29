* Use case E: work with several producers.
*
* A project switches from one producer to several. From then on dw_save
* guards each output: it refuses to replace a file that was changed outside
* dw_save (or written by another producer since this session started),
* until the producer has looked and says so with -takeover-, which the new
* provenance sidecar records. The do-file writes the project's
* cso_project.yml itself instead of calling dw_set_collaboration.
*
* The project is a temporary folder, so the do-file runs offline anywhere.
* Run it from the repository root:
*     do examples/e-several-producers/stata.do
* Twins: r.R and python.py in this folder.

version 16
clear all
local repo "`c(pwd)'"
adopath ++ "`repo'/stata/src"
global dw_mode ""

* 1. A project folder; the session works inside it
local root = subinstr(c(tmpdir), "\", "/", .)
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local root = regexr("`root'", "/$", "") + "/use_case_e_`stamp'"
mkdir "`root'"
dw_mkdir, parent("`root'") newfolders("output")
dw_collaboration, root("`root'")
local model_before "`r(model)'"

* 2. Two producers from now on. Each is recorded under a name: the login, or
*    the one in $CSO_USER_ID, which the profile sets from dw_user_id
local old_id `"$CSO_USER_ID"'
global CSO_USER_ID "alice"
dw_current_user
local producer_name "`r(user)'"
tempname fh
file open `fh' using "`root'/cso_project.yml", write text replace
file write `fh' "schema: cso_project/1" _n "collaboration: multi-producer" _n
file write `fh' "members: [alice, bob]" _n
file close `fh'
dw_collaboration, root("`root'") reload
local model_after "`r(model)'"

* 3. A first write, then a change made outside dw_save
cd "`root'"
clear
input str3 REF_AREA OBS_VALUE
"AAA" 1
"BBB" 2
end
dw_save, filename(totals) path("`root'/output") idvars(REF_AREA)
quietly replace OBS_VALUE = 3 in 2
quietly save "`root'/output/totals.dta", replace

* 4. The next write is refused: nobody recorded that change
quietly replace OBS_VALUE = 5 in 2
capture dw_save, filename(totals) path("`root'/output") idvars(REF_AREA) overwrite
local out_of_band_write_refused = cond(_rc == 459, "true", "false")

* 5. After checking the file, the producer takes it over; the sidecar says so
dw_save, filename(totals) path("`root'/output") idvars(REF_AREA) overwrite takeover
local sidecar = fileread("`root'/output/totals.dta.provenance.json")
local takeover_recorded = cond(ustrregexm(`"`sidecar'"', `""takeover" *:"'), "true", "false")
local takeover_overrode = cond(ustrregexm(`"`sidecar'"', `""overrode" *: *\[ *"out_of_band" *\]"'), "out_of_band", "")
local sidecar_collaboration = cond(ustrregexm(`"`sidecar'"', `""collaboration" *: *"multi-producer""'), "multi-producer", "")
dw_provenance_read "`root'/output/totals.dta"
local sidecar_user "`r(user)'"
global CSO_USER_ID `"`old_id'"'
cd "`repo'"

* The result, as the R and Python twins write it
* The test suite names the file in $cso_example_result (Stata cannot set
* an environment variable for itself); a shell can use CSO_EXAMPLE_RESULT.
local out "$cso_example_result"
if "`out'" == "" local out : env CSO_EXAMPLE_RESULT
local steps model_before model_after out_of_band_write_refused takeover_recorded ///
    takeover_overrode sidecar_collaboration producer_name sidecar_user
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
