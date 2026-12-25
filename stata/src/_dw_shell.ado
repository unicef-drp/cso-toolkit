*! version 1.0 06DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_shell -- run one operating-system command line and read its output.
*
* Internal (#334). The Stata helpers call operating-system tools (the
* SHA-256 hasher, the clock, git) through -shell- instead of Stata's
* Python: certutil, w32tm and cmd are signed Windows binaries in System32,
* which AppLocker's default rules allow, and git is already required by the
* R and Python siblings.
*
*   _dw_shell, cmd(<command line>)
*   _dw_shell, probe
*
* Output and errors go to a temporary file, read back as r(out1) ...
* r(out<n>) with r(n) lines. r(ok) is 1 when the command succeeded, 0 when
* it failed, and . when -shell- did not run at all (no output file: shell
* disabled by policy). Success is read from a sentinel line that both cmd
* and sh understand:  ( <cmd> ) > out 2>&1 && echo OK >> out || echo FAIL >> out.
*
* -probe- reports whether -shell- works in this session (r(ok) 1 or 0),
* running one -echo- the first time and caching the answer in
* $DW_SHELL_OK. Every call updates that cache.
*
* $DW_TEST_NOSHELL (tests only): when set, behave as if -shell- were
* disabled.
*
* $DW_TEST_SHELLCWD (tests only): start each command in this folder, as
* cmd.exe does in C:\Windows when Stata's working folder is a UNC path.

cap program drop _dw_shell
program define _dw_shell, rclass
    version 16
    syntax , [ Cmd(string asis) PROBE ]

    if "$DW_TEST_NOSHELL" != "" {
        global DW_SHELL_OK 0
        return scalar n = 0
        return scalar ok = cond("`probe'" != "", 0, .)
        exit
    }
    if "`probe'" != "" {
        if inlist("$DW_SHELL_OK", "0", "1") {
            return scalar n = 0
            return scalar ok = $DW_SHELL_OK
            exit
        }
        local cmd "echo cso"
    }
    if `"`cmd'"' == "" {
        di as error "{phang}[cso_toolkit._dw_shell] Nothing to run.{p_end}"
        di as error "{phang}  Fix: pass -cmd()- or -probe-.{p_end}"
        error 198
    }

    tempfile out
    local o = subinstr(`"`out'"', "\", "/", .)
    local pre ""
    if `"$DW_TEST_SHELLCWD"' != "" {
        local pre = cond(c(os) == "Windows", "cd /d", "cd") + `" "$DW_TEST_SHELLCWD" && "'
    }
    if c(os) == "Windows" {
        * No space before >>: cmd's echo would keep it in the line.
        shell (`pre'`cmd') > "`o'" 2>&1 && echo __DW_OK__>>"`o'" || echo __DW_FAIL__>>"`o'"
    }
    else {
        shell (`pre'`cmd') > "`o'" 2>&1 && echo __DW_OK__ >> "`o'" || echo __DW_FAIL__ >> "`o'"
    }

    capture confirm file "`o'"
    if _rc {
        global DW_SHELL_OK 0
        return scalar n = 0
        return scalar ok = cond("`probe'" != "", 0, .)
        exit
    }
    global DW_SHELL_OK 1

    * Read every line; the last non-empty line is the sentinel.
    tempname fh
    local n 0
    local ok .
    file open `fh' using "`o'", read text
    file read `fh' line
    while r(eof) == 0 {
        local line = strtrim(`"`macval(line)'"')
        if `"`macval(line)'"' == "__DW_OK__" local ok 1
        else if `"`macval(line)'"' == "__DW_FAIL__" local ok 0
        else {
            local ++n
            local out`n' `"`macval(line)'"'
        }
        file read `fh' line
    }
    file close `fh'
    if "`probe'" != "" local ok = ("`ok'" == "1")

    forvalues i = `n'(-1)1 {
        return local out`i' `"`macval(out`i')'"'
    }
    return scalar n = `n'
    return scalar ok = `ok'
end
