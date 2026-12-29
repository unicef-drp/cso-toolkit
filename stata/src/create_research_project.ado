*! version 1.0 14DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* create_research_project -- start a new research repository (paper, analysis, replication package).
*
*   create_research_project <path>, collaboration(single-producer|multi-producer)
*       [members(<handles>) title(<text>) vendor vendorfiles(<files>)
*        toolkitsource(<clone>) toolkitversion(<tag>) workflows git overwrite
*        vendorlayout(language|flat)]
*
* Stata's create_research_project() (r/R/create_project.R, python/src/create_project.py):
* the same files with the same bytes. See help create_research_project.

cap program drop create_research_project
program define create_research_project, rclass
    version 16
    local zero `"`0'"'
    syntax [anything(name=path)] [, COLLABoration(string) MEMbers(string asis) ///
        TItle(string) VENDor VENDORFiles(string) TOOLKITSource(string) ///
        TOOLKITVersion(string) WORKflows GIT OVERwrite VENDORLayout(string)]
    _cso_project research `zero'
    return add
end
