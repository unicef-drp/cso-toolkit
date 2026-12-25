*! version 1.0 14DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_create_sector_script -- write a prefilled sector run do-file.
*
*   dw_create_sector_script "<sector name>" <code> [, basedir(<folder>)
*       profilename(<global>) profilefile(<file>) inputsubpath(<parts>)
*       outputsubpath(<parts>) overwrite]
*
* Stata's dw_create_sector_script() (r/R/create_sector_script.R,
* python/src/create_sector_script.py). As R writes 00_run_<code>.R and
* Python 00_run_<code>.py, Stata writes <basedir>/<code>/00_run_<code>.do:
* the profile check, a time-stamped log_message, the input and output
* folders under $projectFolder, placeholders, the duration, and an error
* handler that sets $errorOccurred. See help dw_create_sector_script.

cap program drop dw_create_sector_script
program define dw_create_sector_script, rclass
    version 16
    syntax [anything(name=args)] [, BASEdir(string) PROFILEName(string) ///
        PROFILEFile(string) INPUTsubpath(string) OUTPUTsubpath(string) OVERwrite]

    local __fn dw_create_sector_script
    gettoken __name __rest : args
    gettoken __code __rest : __rest
    if `"`__name'"' == "" | `"`__code'"' == "" | `"`__rest'"' != "" {
        di as error `"{phang}[cso_toolkit.`__fn'] Pass the sector's name, then its code: dw_create_sector_script "Water and Sanitation" ws.{p_end}"'
        di as error `"{phang}  Fix: put a name with spaces in double quotes; the code is one word (it names the folder and the file).{p_end}"'
        error 198
    }
    if `"`basedir'"' == "" local basedir "."
    if `"`profilename'"' == "" local profilename "projectFolder"
    if `"`profilefile'"' == "" local profilefile "profile_DW-Production.do"
    if `"`inputsubpath'"' == "" local inputsubpath "01_dw_prep 011_rawdata"
    if `"`outputsubpath'"' == "" local outputsubpath "01_dw_prep 013_wrkdata"
    local basedir = subinstr(`"`basedir'"', "\", "/", .)
    local __verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local __debug = ("$dw_debug" == "1")
    local __user : env USERNAME
    foreach v in LOGNAME USER LNAME {
        if `"`__user'"' == "" local __user : env `v'
    }
    if `"`__user'"' == "" local __user `"`c(username)'"'
    local __stamp = string(date(c(current_date), "DMY"), "%tdCCYY-NN-DD") + " " + substr(c(current_time), 1, 5)

    if `__verbose' {
        di as txt `"[cso_toolkit.`__fn'] generating run script for sector '`__code'' (`__name') under `basedir'"'
    }
    local __dir `"`basedir'/`__code'"'
    local __path `"`__dir'/00_run_`__code'.do"'
    if `__debug' {
        di as txt `"[cso_toolkit.`__fn':debug] script_path=`__path' | profile_name=`profilename' | profile_file=`profilefile'"'
        di as txt `"[cso_toolkit.`__fn':debug] input_subpath=[`inputsubpath'] output_subpath=[`outputsubpath'] overwrite=`=("`overwrite'" != "")'"'
    }
    mata: st_local("__isdir", strofreal(direxists(st_local("__dir"))))
    if !`__isdir' {
        mata: _dwcss_mkdirs(st_local("__dir"))
        mata: st_local("__isdir", strofreal(direxists(st_local("__dir"))))
        if !`__isdir' {
            di as error `"{phang}[cso_toolkit.`__fn'] Cannot create `__dir'.{p_end}"'
            di as error `"{phang}  Fix: check the folder's permissions, or pass a writable basedir().{p_end}"'
            error 603
        }
    }
    capture confirm file `"`__path'"'
    if !_rc & "`overwrite'" == "" {
        di as error `"{phang}[cso_toolkit.`__fn'] File already exists: `__path'{p_end}"'
        di as error `"{phang}  Fix: pass overwrite to replace it, or delete the existing script first.{p_end}"'
        error 602
    }
    mata: _dwcss_write()
    if `__verbose' {
        di as txt `"[cso_toolkit.`__fn'] wrote `__nlines'-line run script: `__path'"'
        di as txt `"[OK] Sector script created: `__path'"'
    }
    return local path `"`__path'"'
end

capture mata: mata drop _dwcss_*()

mata:

void _dwcss_mkdirs(string scalar p)
{
    string scalar acc, rest, part
    real scalar i, first
    rest = subinstr(p, char(92), "/")
    acc = ""
    first = 1
    while (rest != "") {
        i = strpos(rest, "/")
        part = (i ? substr(rest, 1, i - 1) : rest)
        rest = (i ? substr(rest, i + 1, .) : "")
        acc = (first ? part : acc + "/" + part)
        if (first & part == "") acc = ""
        first = 0
        if (part == "" | strpos(part, ":")) continue
        if (!direxists(acc)) (void) _mkdir(acc)
    }
}

// The template's placeholders: @@ a backquote, ~D~ a dollar sign, ~Q~ a
// double quote (written so this file holds none of them).
string scalar _dwcss_t(string scalar s)
{
    return(subinstr(subinstr(subinstr(s, "@@", char(96)), "~D~", char(36)), "~Q~", char(34)))
}

void _dwcss_write()
{
    string scalar name, code, path, user, stamp, pn, pf, ins, outs, outrel, s
    string rowvector L, ip, op
    real scalar fh, i

    name = st_local("__name")
    code = st_local("__code")
    path = st_local("__path")
    user = st_local("__user")
    stamp = st_local("__stamp")
    pn = st_local("profilename")
    pf = st_local("profilefile")
    ip = tokens(subinstr(st_local("inputsubpath"), char(92), "/"))
    op = tokens(subinstr(st_local("outputsubpath"), char(92), "/"))
    ins = ""
    for (i = 1; i <= cols(ip); i++) ins = ins + ip[i] + "/"
    outrel = ""
    for (i = 1; i <= cols(op); i++) outrel = outrel + op[i] + "/"
    ins = ins + code
    outrel = outrel + code

    L = ("*-------------------------------------------------------------",
         "* " + name + " Run Script",
         "*-------------------------------------------------------------",
         "* File     : " + path,
         "* Purpose  : Executes " + name + " data preparation steps",
         "* Author   : " + user,
         "* Created  : " + stamp,
         "*-------------------------------------------------------------",
         "* This do-file is called by the project's top-level runner.",
         "* Required commands must be loaded by " + pf + ".",
         "*-------------------------------------------------------------",
         "",
         "*=======================*",
         "* 0. Profile Verification",
         "*=======================*",
         "if @@~Q~~D~" + pn + "~Q~' == ~Q~~Q~ {",
         "    display as error @@~Q~[X] Project profile not loaded (~Q~" + pn +
             "~Q~ is not set). Please run " + pf + " before running this do-file.~Q~'",
         "    exit 198",
         "}",
         "",
         "* Fallback for log_message if the project profile did not define one.",
         "* A profile can define a richer log_message; this stub lets the",
         "* template run out of the box for projects that have not yet wired",
         "* logging.",
         "capture program list log_message",
         "if _rc {",
         "    program define log_message",
         "        display as text ~Q~[@@c(current_date)' @@c(current_time)'] @@0'~Q~",
         "    end",
         "}",
         "",
         "* Sector-error flag consumed by the top-level runner. Initialised here",
         "* so the error handler below can set it without depending on the",
         "* caller having set the global.",
         "if ~Q~~D~errorOccurred~Q~ == ~Q~~Q~ global errorOccurred 0",
         "",
         "*=======================*",
         "* 1. Start Logging for " + name,
         "*=======================*",
         "",
         "log_message [*] Starting " + name + " module",
         "local start_time = clock(~Q~@@c(current_date)' @@c(current_time)'~Q~, ~Q~DMYhms~Q~)",
         "",
         "*=======================*",
         "* 2. Sector Execution Block",
         "*=======================*",
         "",
         "capture noisily {",
         "",
         "    *-------------------------------------------------------------",
         "    * 2.1 Define input and output paths",
         "    *-------------------------------------------------------------",
         "    local input_folder  ~Q~~D~projectFolder/" + ins + "~Q~",
         "    local output_folder ~Q~~D~projectFolder/" + outrel + "~Q~",
         "    quietly dw_mkdir, parent(~Q~~D~projectFolder~Q~) newfolders(~Q~" + outrel + "~Q~)",
         "",
         "    *-------------------------------------------------------------",
         "    * 2.2 Load and process data (customize below)",
         "    *-------------------------------------------------------------",
         "    * Example:",
         "    * dw_use, filename(input_file.csv) path(~Q~@@input_folder'~Q~)",
         "    * drop if missing(indicator)",
         "    * collapse (mean) value, by(country)",
         "",
         "    *-------------------------------------------------------------",
         "    * 2.3 Export outputs",
         "    *-------------------------------------------------------------",
         "    * dw_save, filename(cleaned_data) path(~Q~@@output_folder'~Q~) idvars(country)",
         "",
         "    *-------------------------------------------------------------",
         "    * 2.4 Wrap up",
         "    *-------------------------------------------------------------",
         "    local duration = round((clock(~Q~@@c(current_date)' @@c(current_time)'~Q~, ~Q~DMYhms~Q~) - @@start_time') / 1000, 0.1)",
         "    log_message [OK] " + name + " module completed | Duration: @@duration' seconds",
         "}",
         "if _rc {",
         "    local rc = _rc",
         "    global errorOccurred 1",
         "    log_message [X] Error in " + name + " module: r(@@rc')",
         "}")
    s = ""
    for (i = 1; i <= cols(L); i++) s = s + _dwcss_t(L[i]) + char(10)
    if (fileexists(path)) unlink(path)
    fh = fopen(path, "w")
    fwrite(fh, s)
    fclose(fh)
    st_local("__nlines", strofreal(cols(L)))
}

end
