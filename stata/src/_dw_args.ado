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
*       stops (459) in a reviewer session; the caller runs it when
*       overwrite was given

cap program drop _dw_args
program define   _dw_args
    version 16
    args check cmd a b
    if "`check'" == "renamed" {
        noi di as error "{phang}[cso_toolkit.`cmd'] The option `a' was renamed `b' in v0.21.0.{p_end}"
        noi di as error "{phang}  Fix: write `b' in place of `a'.{p_end}"
        exit 198
    }
    if "`check'" == "producer" & "$dw_mode" == "reviewer" {
        noi di as error "{phang}[cso_toolkit.`cmd'] A reviewer session does not replace `a'.{p_end}"
        noi di as error "{phang}  Reason: overwrite is for the producer; a reviewer works from what the producer deposited.{p_end}"
        noi di as error "{phang}  Fix: call without overwrite, or ask the producer to replace it.{p_end}"
        exit 459
    }
end
