*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_mode -- the session's mode is one of the three, or none (#604).
*
*   _dw_mode, fn(<command>) [notpublisher("<what the command does>")]
*
* Internal: .dw_mode() and .dw_not_publisher() in R, _state._mode() and
* not_publisher() in Python. A command that asks for $dw_mode runs this
* first, so that a mode that is none of producer, reviewer and publisher
* stops (198), and is not taken for one that is allowed more. An empty
* $dw_mode is a session that sets no mode.
*
* With notpublisher() it also stops (459) in a publisher's session, which
* checks what was deposited and writes the record of the publication,
* nothing else. The text says what the command does, as in "saves no data".
*
* It returns nothing, and leaves r() as it was when it does not stop.

cap program drop _dw_mode
program define   _dw_mode
    version 16
    syntax , FN(string) [ NOTPUBlisher(string) ]
    if !inlist(`"$dw_mode"', "", "producer", "reviewer", "publisher") {
        noi di as error `"{phang}[cso_toolkit.`fn'] Unknown dw_mode "$dw_mode".{p_end}"'
        noi di as error "{phang}  Why: the mode decides what a session may read and write, so another word is not guessed at.{p_end}"
        noi di as error "{phang}  Fix: set dw_mode to producer, reviewer or publisher.{p_end}"
        error 198
    }
    if `"`notpublisher'"' != "" & "$dw_mode" == "publisher" {
        _dw_warn WRITE_NOT_ALLOWED, fn(`fn') rc(459) ///
            message(`"A publisher session `notpublisher'."') ///
            why("publishing checks what the producer deposited and a reviewer confirmed; the one thing it writes is the record of the publication (dw_publish).") ///
            fix("run this in a producer or a reviewer session (set dw_mode).")
    }
end
