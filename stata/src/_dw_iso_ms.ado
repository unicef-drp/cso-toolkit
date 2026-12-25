*! version 1.0 07DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_iso_ms -- an ISO-8601 time with a zone, in milliseconds UTC.
*
* Internal (#334), for -_dw_preflight-'s concurrent-write guard, which
* compares a sidecar's written_at with $dw_session_start. It reads
* YYYY-MM-DDTHH:MM:SS followed by Z, +HHMM or +HH:MM, as Python's
* strptime("%Y-%m-%dT%H:%M:%S%z") does, and applies the zone.
*
*   _dw_iso_ms "<time>"
*
* Returns r(ms), milliseconds since 1 Jan 1960 UTC (Stata's %tc origin);
* missing when the text does not parse.

cap program drop _dw_iso_ms
program define _dw_iso_ms, rclass
    version 16
    args x
    local ms .
    if ustrregexm(`"`x'"', "^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})(Z|([+-])([0-9]{2}):?([0-9]{2}))$") {
        local t = clock(ustrregexs(1) + "-" + ustrregexs(2) + "-" + ustrregexs(3) + " " + ustrregexs(4) + ":" + ustrregexs(5) + ":" + ustrregexs(6), "YMDhms")
        if ustrregexs(7) == "Z" local off 0
        else local off = cond(ustrregexs(8) == "-", -1, 1) * (real(ustrregexs(9)) * 60 + real(ustrregexs(10))) * 60000
        if !missing(`t') local ms = `t' - `off'
    }
    return scalar ms = `ms'
end
