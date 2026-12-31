*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_current_user -- the name the toolkit records in the files it writes.
* Internal; the public command is dw_current_user.
*
*   _dw_current_user <macname> [, SESSion LOGin]
*
* Puts the name in the caller's local macro <macname>:
*   1. the identity the user chose (#261): the global CSO_USER_ID, else the
*      environment variable CSO_USER_ID, trimmed. dw_load_config sets the
*      global from dw_user_id in the user's block of user_config.yml;
*   2. the login: with -session-, the profile's $USERNAME first; then the
*      environment variables USERNAME, LOGNAME, USER and LNAME; then
*      c(username). The order of R and Python.
* -login- skips step 1: a user's block in user_config.yml and every path
* use the login.

cap program drop _dw_current_user
program define   _dw_current_user
    version 16
    syntax name(name=target) [, SESSion LOGin]
    local u ""
    if "`login'" == "" {
        local u = strtrim(`"$CSO_USER_ID"')
        if `"`u'"' == "" {
            local u : env CSO_USER_ID
            local u = strtrim(`"`u'"')
        }
    }
    if `"`u'"' == "" & "`session'" != "" local u `"$USERNAME"'
    foreach v in USERNAME LOGNAME USER LNAME {
        if `"`u'"' == "" local u : env `v'
    }
    if `"`u'"' == "" local u `"`c(username)'"'
    c_local `target' `"`u'"'
end
