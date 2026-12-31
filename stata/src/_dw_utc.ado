*! version 1.1 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_utc -- the current UTC time, as R and Python write it in a sidecar.
*
* Internal (#334). Stata's clock is local time with no zone, so the offset
* comes from the operating system through -_dw_shell-:
*
*     Windows   reg query ...\TimeZoneInformation /v ActiveTimeBias: the
*               minutes to add to local time to get UTC, daylight saving
*               included (reg.exe is a signed System32 binary). Fallback:
*               PowerShell [DateTime]::UtcNow, used directly when a TZ
*               environment variable is set: Stata's local time comes from
*               the C runtime, which follows TZ, and the registry's bias
*               does not, so local + bias would be off.
*     macOS,    date -u +%Y-%m-%dT%H:%M:%SZ
*     Linux
*
* On Windows the offset is cached in $DW_UTC_BIAS with the local date and
* hour it was read ($DW_UTC_HOUR) and read again when the hour changes, so
* a session makes about one shell call an hour. From 23:00 to 03:59 local
* time it is read on every call: when the clocks go back an hour repeats
* (02 in central Europe, 01 in the UK and North America, 03 in eastern
* Europe, 23 or 00 where the change is at midnight or 01:00), and a bias
* cached in the first pass would make the second an hour early. (When the
* clocks go forward the hour jumps, so the key changes.) The local time is
* read date-time-date and read again if the date changed in between
* (midnight).
*
*   _dw_utc
*
* Returns r(now) as YYYY-MM-DDTHH:MM:SSZ (empty when no route works; until
* v0.21.0 it ended in +0000, #614)
* and r(method) ("reg", "powershell", "date", "cached" or "none").
*
* $DW_TEST_NOCLOCK (tests only): when set, no route gives the time.
* $DW_TEST_TZ (tests only): stands in for the TZ environment variable.
* $DW_TEST_HOUR (tests only): stands in for the local hour (0-23) when
* deciding whether the cached bias may be used.

cap program drop _dw_utc
program define _dw_utc, rclass
    version 16

    if "$DW_TEST_NOCLOCK" != "" {
        return local now ""
        return local method "none"
        exit
    }
    if c(os) != "Windows" {
        quietly _dw_shell, cmd(date -u +%Y-%m-%dT%H:%M:%SZ)
        if r(ok) == 1 & ustrregexm(`"`r(out1)'"', "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$") {
            return local now `"`r(out1)'"'
            return local method "date"
        }
        else {
            return local now ""
            return local method "none"
        }
        exit
    }

    * Local time, read twice around the date so midnight cannot split it.
    forvalues try = 1/3 {
        local d1 "`c(current_date)'"
        local t "`c(current_time)'"
        local d2 "`c(current_date)'"
        if "`d1'" == "`d2'" continue, break
    }
    local loc = clock("`d1' `t'", "DMYhms")
    local hourkey = "`d1' " + substr("`t'", 1, 2)

    * TZ set: the C runtime's local time (c(current_time)) follows it, the
    * registry's bias does not; go to PowerShell's UTC clock below.
    local tz : env TZ
    if `"$DW_TEST_TZ"' != "" local tz `"$DW_TEST_TZ"'
    if `"`tz'"' == "" {
        local hh = real(substr("`t'", 1, 2))
        if "$DW_TEST_HOUR" != "" local hh = $DW_TEST_HOUR
        local method "cached"
        if "$DW_UTC_HOUR" != "`hourkey'" | "$DW_UTC_BIAS" == "" | inlist(`hh', 23, 0, 1, 2, 3) {
            local method "none"
            global DW_UTC_BIAS ""
            quietly _dw_shell, cmd(reg query "HKLM\SYSTEM\CurrentControlSet\Control\TimeZoneInformation" /v ActiveTimeBias)
            if r(ok) == 1 {
                forvalues i = 1/`r(n)' {
                    if ustrregexm(`"`r(out`i')'"', "ActiveTimeBias\s+REG_DWORD\s+0x([0-9a-fA-F]+)") {
                        local hex = lower(ustrregexs(1))
                        mata: st_local("b", strofreal(_dw_utc_hex(st_local("hex")), "%12.0f"))
                        * A DWORD: two's complement for a zone east of UTC.
                        if `b' >= 2^31 local b = `b' - 2^32
                        global DW_UTC_BIAS `b'
                        global DW_UTC_HOUR "`hourkey'"
                        local method "reg"
                        continue, break
                    }
                }
            }
        }
        if "$DW_UTC_BIAS" != "" {
            local now = string(`loc' + $DW_UTC_BIAS * 60000, "%tcCCYY-NN-DD!THH:MM:SS") + "Z"
            return local now "`now'"
            return local method "`method'"
            exit
        }
    }

    * Fallback: PowerShell's UTC clock (slow to start; not cached). The
    * sortable format "s" with the invariant culture: yyyy-MM-ddTHH:mm:ss
    * with a literal ":" and the Gregorian calendar, whatever the locale.
    quietly _dw_shell, cmd(powershell -NoProfile -NonInteractive -Command "[DateTime]::UtcNow.ToString('s', [Globalization.CultureInfo]::InvariantCulture)")
    if r(ok) == 1 & ustrregexm(`"`r(out1)'"', "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$") {
        return local now `"`r(out1)'Z"'
        return local method "powershell"
        exit
    }
    return local now ""
    return local method "none"
end

capture mata: mata drop _dw_utc_hex()
mata:
real scalar _dw_utc_hex(string scalar h)
{
    real scalar v, i
    v = 0
    for (i = 1; i <= strlen(h); i++) v = v * 16 + strpos("0123456789abcdef", substr(h, i, 1)) - 1
    return(v)
}
end
