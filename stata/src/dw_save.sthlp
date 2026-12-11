{smcl}
{* *! version 1.7 07DEC2026}{...}
{viewerjumpto "Syntax" "dw_save##syntax"}{...}
{viewerjumpto "Description" "dw_save##description"}{...}
{viewerjumpto "Options" "dw_save##options"}{...}
{viewerjumpto "Mode contract" "dw_save##mode"}{...}
{viewerjumpto "Provenance sidecar" "dw_save##sidecar"}{...}
{viewerjumpto "Examples" "dw_save##examples"}{...}
{viewerjumpto "Returns" "dw_save##returns"}{...}
{viewerjumpto "Author" "dw_save##author"}{...}

{title:Title}

{phang}
{bf:dw_save} {hline 2} Save a Stata dataset under the cso-toolkit IO contract.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_save} {cmd:,} {cmdab:file:name(}{it:string}{cmd:)} {cmdab:p:ath(}{it:string}{cmd:)} {cmdab:id:vars(}{it:string}{cmd:)}
{break}    [ {cmdab:meta:data(}{it:string asis}{cmd:)} {cmdab:ti:tle(}{it:string asis}{cmd:)} {cmdab:pro:ducer(}{it:string asis}{cmd:)}
{break}      {cmdab:so:urces(}{it:string asis}{cmd:)} {cmdab:con:tact(}{it:string}{cmd:)} {cmdab:vi:ntage(}{it:string}{cmd:)}
{break}      {cmd:allow_canonical_write} {cmd:nocompress} {cmd:nosidecar} {cmdab:take:over} ]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_save} is the Stata sibling of the R {bf:dw_save()} helper. It
enforces a four-step quality contract before writing:{p_end}

{phang}
1. {bf:Mode contract}: if {bf:$dw_mode == "reviewer"} and {it:path}
   resolves under a canonical root ({bf:$teamsWrkDataCanonical} /
   {bf:$teamsRawDataCanonical} / {bf:$teamsFolderCanonical}), under the
   Z: drive root ({bf:$dwZDrive}; v0.4.0 broadening) or in the
   OneDrive-synced Teams library ({it:.../UNICEF/<team> - Documents/060.DW-MASTER/...}),
   the call is BLOCKED (Stata error 459) unless {bf:allow_canonical_write}
   is passed. Slashes, a trailing slash, {it:.} and {it:..}, a relative
   path or root (read from the working folder) and, on Windows, letter
   case do not matter; a root matches whole folder names only (v1.4).{p_end}

{phang}
2. {bf:Path validation}: {it:path} must already exist; create it first
   with {help dw_mkdir:dw_mkdir} if needed.{p_end}

{phang}
3. {bf:Row uniqueness}: {bf:isid `idvars'} is run; the save aborts if
   {it:idvars} do not uniquely identify the dataset or contain
   missings.{p_end}

{phang}
4. {bf:Compress + save}: {bf:compress} (unless {bf:nocompress}) and
   {bf:save, replace} to {it:path}/{it:filename}.dta.{p_end}

{pstd}
After saving, {cmd:dw_save} emits a {bf:.provenance.json} sidecar next
to the {bf:.dta} file recording when, who, mode, schema, idvars, isid
(the id variables as a JSON array of names, the key R and Python write),
and any caller-supplied metadata. It records Stata's native
{bf:datasignature} (a hash of the variables and values) and, when
{help shell} can run, the file's SHA-256 ({bf:sha256}), the key R and
Python compare.{p_end}

{marker options}{...}
{title:Options}

{phang}
{cmdab:filename(}{it:string}{cmd:)} — base filename (with or without
{bf:.dta} extension; if omitted it is added).{p_end}

{phang}
{cmdab:path(}{it:string}{cmd:)} — target directory (must exist).{p_end}

{phang}
{cmdab:idvars(}{it:string}{cmd:)} — variables that uniquely identify a
row. Stata's {bf:isid} runs against these; failure aborts the save.{p_end}

{phang}
{cmdab:metadata(}{it:string asis}{cmd:)} — pass-through key/value pairs,
semicolon-separated. Example: {cmd:metadata("key1 value1; key2 value2")}.
Written verbatim into the {bf:metadata} block of the sidecar.{p_end}

{phang}
{cmdab:title(}{it:string asis}{cmd:)},
{cmdab:producer(}{it:string asis}{cmd:)},
{cmdab:sources(}{it:string asis}{cmd:)},
{cmdab:contact(}{it:string}{cmd:)},
{cmdab:vintage(}{it:string}{cmd:)} — named convenience metadata fields.{p_end}

{phang}
{cmd:allow_canonical_write} — escape hatch for reviewer-mode writes
under canonical roots (DBM bootstraps only; never use in regular
review work).{p_end}

{phang}
{cmd:nocompress} — skip the {bf:compress} step.{p_end}

{phang}
{cmd:nosidecar} — skip writing the {bf:.provenance.json} sidecar (not
recommended; use only for one-off scratch saves).{p_end}

{phang}
{cmdab:take:over} — in a multi-producer project ({bf:cso_project.yml},
see {help dw_collaboration}), replace the output even though its sidecar
shows an out-of-band change (the file's SHA-256 no longer matches) or a
concurrent write (another user wrote it after this session started, and
it did not arrive through git). Without it, {cmd:dw_save} stops with error
459. The takeover is recorded in the new sidecar. Reviewer sessions skip
the guards.{p_end}

{pstd}
{bf:Shell.} The multi-producer guards, the sidecar's {bf:sha256} and its
ISO-8601 UTC {bf:written_at} need no Python (#334). Through {help shell}
they run the operating system's hasher ({bf:certutil} on Windows,
{bf:shasum} on macOS, {bf:sha256sum} on Linux; when the hasher fails,
Stata 17 or later hashes the file with the Java that ships with Stata,
and otherwise a file up to 1 MB is hashed in Mata), read the UTC time
({bf:reg query}
for the time-zone offset on Windows, or PowerShell's UTC clock when the
registry cannot be read or a {bf:TZ} variable is set; {bf:date -u}
elsewhere) and ask git; the
sidecar is read in Mata. They are internal {bf:_dw_*.ado} files, vendored
with the others. Each {help shell} call takes about a second and may
flash a console window on Windows. Where {help shell} cannot run, a
single-producer save still works (no {bf:sha256}; {bf:written_at} in
local time), and a multi-producer save stops unless {cmd:takeover} is
passed. It also stops when the UTC clock cannot be read (the concurrent
guard compares UTC times) or neither the operating system's hasher nor
Java runs (Mata hashes only files up to 1 MB, and the new file's size is
not known before saving). If the new file cannot be hashed after the save (another
program holding it), its data and sidecar are kept, the sidecar without
{bf:sha256}, and a multi-producer save stops with error 459: run it again
once the file is free.{p_end}

{pstd}
Unlike R and Python, Stata gives git no time limit
({bf:CSO_GIT_TIMEOUT} does not apply): {help shell} waits for the
command. The git calls are local and run with {bf:GIT_TERMINAL_PROMPT=0}
and {bf:--no-optional-locks}, so they cannot wait on a remote, a prompt
or a lock.{p_end}

{marker examples}{...}
{title:Examples}

{phang}
Producer-mode save with full metadata:{p_end}
{phang2}
{cmd:. dw_save, filename(dw_ws_water) path("$teamsWrkData/ws") idvars(REF_AREA INDICATOR TIME_PERIOD) ///}
{break}{cmd:    title("WASH indicators - UNICEF DW format") ///}
{break}{cmd:    producer("01_dw_prep/012_codes/ws/02_aggregate.do") ///}
{break}{cmd:    sources("JMP 2024; MICS6 latest") ///}
{break}{cmd:    contact("@karavan88") ///}
{break}{cmd:    vintage("2026-05")}
{p_end}

{phang}
Reviewer-mode bootstrap (rare):{p_end}
{phang2}
{cmd:. dw_save, filename(seed) path("$teamsRawDataCanonical/_apis/bootstrap") ///}
{break}{cmd:    idvars(key) allow_canonical_write}
{p_end}

{marker returns}{...}
{title:Returns}

{pstd}
{cmd:r(path)} — full .dta path written{break}
{cmd:r(sidecar)} — path of the .provenance.json sidecar{break}
{cmd:r(n_rows)} — row count at write time{break}
{cmd:r(n_cols)} — column count at write time{break}
{cmd:r(datasignature)} — content hash from {bf:datasignature}{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (port).{p_end}
{pstd}
Original {bf:edukit_save} / {bf:savemetadata} by Diana Goldemberg,
World Bank EduAnalyticsToolkit
({browse "https://github.com/worldbank/EduAnalyticsToolkit":github.com/worldbank/EduAnalyticsToolkit}).{p_end}
