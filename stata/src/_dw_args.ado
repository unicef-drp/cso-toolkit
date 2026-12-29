*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_args -- two checks on the options of a command.
*
* Internal. R's .dw_args_renamed() and .dw_reviewer_no_overwrite(), and
* Python's args_renamed() and reviewer_no_overwrite() (#307, #615):
*
*   _dw_args renamed <command> <old option> <new option>
*       stops (198) and names the new option; the caller runs it when the
*       old one was given
*   _dw_args producer <command> "<what would be replaced>"
*       stops (459) in a reviewer or publisher session; the caller runs it when
*       overwrite was given

cap program drop _dw_args
program define   _dw_args
    version 16
    args check cmd a b
    if "`check'" == "renamed" {
        _dw_warn ARGUMENT_RENAMED, fn(`cmd') rc(198) ///
            message("The option `a' was renamed `b' in v0.21.0.") ///
            fix("write `b' in place of `a'.")
    }
    _dw_mode, fn(`cmd')
    if "`check'" == "producer" & inlist("$dw_mode", "reviewer", "publisher") {
        _dw_warn WRITE_NOT_ALLOWED, fn(`cmd') rc(459) ///
            message("A $dw_mode session does not replace `a'.") ///
            why("overwrite is for the producer; a $dw_mode works from what the producer deposited.") ///
            fix("call without overwrite, or ask the producer to replace it.")
    }
end
