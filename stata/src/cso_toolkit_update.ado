*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* cso_toolkit_update -- update a consumer's vendored cso-toolkit, up to the commit.
*
*   cso_toolkit_update <tag> [, add(<files>) branch(<name>)
*       testcommand(<program> [<arguments>]) notest dryrun toolkitsource(<clone>)]
*
* Stata's cso_toolkit_update() (r/R/cso_toolkit_sync.R,
* python/src/cso_toolkit_sync.py). It never pushes. See help
* cso_toolkit_update.

cap program drop cso_toolkit_update
program define cso_toolkit_update, rclass
    version 16
    syntax [anything(name=tag)] [, ADD(string) BRanch(string) TESTcommand(string) ///
        noTEST DRYrun TOOLKITsource(string)]
    local tag `tag'
    if "`test'" != "" & `"`testcommand'"' != "" {
        di as error "{phang}[cso_toolkit.cso_toolkit_update] testcommand() and notest were both given.{p_end}"
        di as error "{phang}  Fix: pass one of them: testcommand() runs those tests, notest runs none.{p_end}"
        error 198
    }
    local tests "default"
    if "`test'" != "" local tests "none"
    if `"`testcommand'"' != "" local tests `"`testcommand'"'
    _cso_vendor update, tag(`"`tag'"') toolkitsource(`"`toolkitsource'"') `dryrun' ///
        add(`"`add'"') branch(`"`branch'"') tests(`tests')
    return add
end
