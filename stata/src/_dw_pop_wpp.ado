*! version 1.0 31DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_pop_wpp -- the UN Population Division's file of population by scenario.
*
* Internal: what dw_api_fetch runs, in a producer's session, for dw_pop. R's
* .dw_pop_wpp_table() and Python's _pop_wpp_table(). The file, about 17 MB, is
* a .csv.gz, which Stata cannot open: Stata's Java unpacks it (Stata 17 and
* later), or gunzip on a Mac or Linux. The figures stay the text that the UN
* wrote, so that the frozen copy is the same whichever language fetched it.
* Prediction intervals are left out: they are not scenarios.
*
* $DW_TEST_WPP (tests only): a local .csv.gz read in place of the UN's.

cap program drop _dw_pop_wpp
program define   _dw_pop_wpp
    version 16
    tempfile gz csv
    local from "https://population.un.org/wpp/assets/Excel%20Files/1_Indicator%20(Standard)/CSV_FILES/WPP2024_TotalPopulationBySex.csv.gz"
    if `"$DW_TEST_WPP"' != "" local from `"$DW_TEST_WPP"'
    quietly copy `"`from'"' `"`gz'"', replace
    local gz  = subinstr(`"`gz'"', "\", "/", .)
    local csv = subinstr(`"`csv'"', "\", "/", .)
    if c(stata_version) >= 17 {
        * One line and no braces, as in _dw_sha256: Stata 16 has no -java:-.
        capture java: java.util.zip.GZIPInputStream _dwgz = new java.util.zip.GZIPInputStream(new java.io.FileInputStream(com.stata.sfi.Macro.getLocal("gz"))); java.nio.file.Files.copy(_dwgz, java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("csv")), java.nio.file.StandardCopyOption.REPLACE_EXISTING); _dwgz.close();
    }
    capture confirm file `"`csv'"'
    if _rc & c(os) != "Windows" _dw_shell, cmd(gunzip -c "`gz'" > "`csv'")
    capture confirm file `"`csv'"'
    if _rc {
        noi di as error "{phang}[cso_toolkit.dw_pop] Stata could not unpack the UN's file of scenarios.{p_end}"
        noi di as error "{phang}  Fix: fetch it once in R or Python, with the same call of dw_pop(); Stata then reads the frozen copy.{p_end}"
        exit 459
    }
    quietly {
        import delimited using `"`csv'"', clear varnames(1) case(preserve) stringcols(_all) encoding("UTF-8")
        keep ISO3_code Variant Time PopMale PopFemale PopTotal
        keep if ISO3_code != "" & !strpos(Variant, " PI")
        order ISO3_code Variant Time PopMale PopFemale PopTotal
    }
end
