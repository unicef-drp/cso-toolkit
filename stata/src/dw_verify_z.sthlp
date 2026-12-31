{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_verify_z##syntax"}{...}
{viewerjumpto "Description" "dw_verify_z##description"}{...}
{viewerjumpto "Options" "dw_verify_z##options"}{...}
{viewerjumpto "Examples" "dw_verify_z##examples"}{...}
{viewerjumpto "Stored results" "dw_verify_z##stored_results"}{...}
{viewerjumpto "Author" "dw_verify_z##author"}{...}

{title:Title}

{phang}
{bf:dw_verify_z} {hline 2} Does a Teams file match its Z: copy?

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_verify_z} {cmd:"}{it:path}{cmd:"} [{cmd:,} {cmd:compare(size}|{cmd:sha256)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_verify_z} compares a file under {cmd:$teamsFolderCanonical} with its
copy on the Z: drive, the same subpath under {cmd:$dwZDrive}, when
{cmd:$dw_z_available} is set (1 or TRUE). It never stops on a mismatch:
act on {cmd:r(status)}, one of{p_end}

{synoptset 20 tabbed}{...}
{synopt:{cmd:no_z_mirror}}the path is not under the Teams deposit, or Z: is not available{p_end}
{synopt:{cmd:z_missing}}the Z: copy does not exist{p_end}
{synopt:{cmd:match_size}, {cmd:size_mismatch}}compare(size){p_end}
{synopt:{cmd:match_sha256}, {cmd:sha256_mismatch}}compare(sha256){p_end}
{synopt:{cmd:verify_unavailable}}a file could not be hashed{p_end}

{pstd}
Whole folder names must match: a file in a folder beside the deposit whose
name only starts the same has no copy on Z:. A provenance record
({bf:.provenance.json}) that differs only by the block {bf:z_copy}, the mark
of a copy that a review added to Z:, matches, and so does an Excel workbook
with the same content.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:compare(size)}, the default, compares the files' sizes; quick, but blind to a change that keeps the size.{p_end}
{phang}{cmd:compare(sha256)} compares their SHA-256, with the operating system's hasher, Java or (up to 1 MB) Mata.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_verify_z "$teamsFolderCanonical/ed/dw_ed_edu.csv"}{p_end}
{phang}{cmd:. dw_verify_z "$teamsFolderCanonical/ed/dw_ed_edu.csv", compare(sha256)}{p_end}
{phang}{cmd:. if "`r(status)'" == "sha256_mismatch" display as error "the Z: copy differs"}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 20 tabbed}{...}
{synopt:{cmd:r(status)}}see above{p_end}
{synopt:{cmd:r(path)}, {cmd:r(z_path)}}the file and its Z: copy (empty when there is none){p_end}
{synopt:{cmd:r(primary_size)}, {cmd:r(z_size)}}compare(size): the sizes in bytes{p_end}
{synopt:{cmd:r(primary_sha)}, {cmd:r(z_sha)}}compare(sha256): the hashes{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_verify_z()} in {bf:r/R/dw_io.R} and {bf:python/src/dw_io.py}: the same
behaviour, checked by the parity certificate.{p_end}
