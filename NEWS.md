# NEWS — cso-toolkit

## Unreleased

_Entries land here as PRs merge into `develop`. When the next release
is cut, this header is renamed `## vX.Y.Z (YYYY-MM-DD)` and a fresh
`## Unreleased` section is added back._

## v0.25.2 (2027-01-01)

A fix for Stata: `net install` works again, and one line installs the toolkit.
Nothing to check before you update: no command and no figure changes. If you use
the toolkit in R or Python, or keep the Stata files in your project, you can stay
on v0.25.1.

### Fixed

- **`net install` works again in Stata.** From v0.16.0 to v0.25.1 it stopped
  with "package file too long", r(640): Stata takes at most 100 files in a
  package, and `cso_toolkit` listed up to 171. The files are now three
  packages: `cso_toolkit` (the 62 commands), `cso_toolkit_helpers` (the 47
  internal files they call) and `cso_toolkit_help` (the 62 help files). The new
  do-file `stata/install_cso_toolkit.do` installs all three with one line;
  `stata/README.md`, Option C, has it.
  A copy on the adopath or vendored in a project was never affected. A check
  stops a package that lists more than 100 files, and a new suite installs the
  three packages and compares every file.

## v0.25.1 (2027-01-01)

A fix for R: `dw_use()` stopped in every new project, and `dw_save()` stopped on a
workbook there. Nothing to check before you update: no figure changes, and no
call has to change.

### Fixed

- **`dw_use()` works in a new project again, and `dw_save()` saves a workbook
  there** (R; #737). In v0.22.0 to v0.25.0 `dw_use()` stopped with
  `could not find function ".dw_reads_note"` wherever `dw_review.R` was not
  vendored. That was every project created with `vendor = TRUE`, and every
  repository that keeps the same set of files. `dw_api_fetch()` stopped in the
  same way when a reviewer read a frozen text file, and since v0.23.0
  `dw_save()` stopped on an `.xlsx` file. Now all three need only `zzz.R`,
  `dw_io.R` and, for fetches, `dw_api.R`. Without `dw_review.R` the list of the
  files read (`reads.yml`) is not kept, and in a project that keeps records
  `dw_use()` says so once.
- **New projects get `dw_publish.R` and `dw_review.R`** (R, Python, Stata;
  #737), so that they keep that list, and a reviewer's `dw_save()` checks its
  file against the deposit. To add them to a project that you have:
  `cso_toolkit_update("v0.25.1", add = c("dw_publish.R", "dw_review.R"))`.
- **Four tests hold this.** One saves and reads with the files a new project
  gets, as a producer and as a reviewer. One has a reviewer read a frozen text
  file without `dw_review.R`. One saves and publishes without the files that
  `dw_publish.R` looks for. The fourth finds a call to a function of a
  file that `r/R/README.md` does not list, unless a check for that file controls
  the call.

### Handbook

- **What 1.0 promises is written down,** in chapter 44, with a summary in the
  README: what the promise covers, what it leaves out, and which kind of change
  needs which version number. It takes effect at v1.0.0.
- **Text overtaken by v0.25.0.** Appendix C explains the stop when the years of
  the data need a projection that the call did not ask for. Chapter 44 lists the
  releases that carried the breaking changes, and Appendix A and the README say
  that Stata's `dw_pop` fetches the UN's population. The plan for 1.0 is up to
  date. No function changes.
- **The second repository for 1.0 is chosen:** a separate research repository.
  Chapter 44 says what is left before that gate is met. The handbook and two
  documents no longer name two repositories that will not adopt the toolkit.
- **The roadmap is up to date.** The README and chapter 44 say which gates are
  still open and the earliest date for `v1.0.0`, 28 January 2027. The Python
  and Stata versions of the run and the register come when a user of that
  language asks for them.

### Templates

- **The checklist for a deposit has no list of old issues any more.** Section 2
  of `templates/dbm_submission_template.md` listed issues of 2026 from private
  repositories. It now has blank lines to fill in, and says to report a
  security problem to the repository's owner instead of writing it there.

## v0.25.0 (2026-12-31)

Population by age and sex, from the UN. `dw_pop()` now reads the figures of the
UN Population Division by default, as estimates or projections, and the default
weights of `dw_aggregate_groupings()` come from them. The World Bank's total
population stays available by name. The same in R, Python and Stata.

**Before you update**, check these. Each has its entry below:

1. A script that calls `dw_pop()` without naming the source: it now gets the
   UN's population, in a table with one more column, `TYPE`. Add
   `source = "wb"` for the figures of before.
2. Regional averages from `dw_aggregate_groupings()` with the default weights:
   the weights are now the UN's population, so an average can change a little.
   Add `pop_source = "wb"` for the averages of before. With the UN's population,
   data for 2024 or later now stop the call: add `pop_type = "projection"`, or
   `pop_type = c("estimate", "projection")` when the data also have earlier
   years.
3. A call of `dw_pop()` with `indicator` or `fetch_key`: it now stops unless it
   also has `source = "wb"`.
4. A repository whose reviewers use `dw_pop()` or the default weights: a
   producer has to fetch the UN's population once, so that the frozen copy is
   in the deposit.

### Population

- **`dw_pop()` reads the UN's population by default (#589).** Up to v0.24.0 it
  had the World Bank's total population only. It now gives the figures of the UN
  Population Division, World Population Prospects 2024, by sex (`sex`) and by
  any range of ages (`age = "6-11"`), as estimates or projections.
  `source = "wb"` gives the World Bank's, as before. The same in R, Python and
  Stata, and in Stata the UN's figures are fetched too.
- **A projection has to be asked for**, with `type = "projection"`. A year after
  the latest estimate stops the call otherwise. The scenario is the medium one,
  unless `scenario` names one or more of the UN's twelve others; these have
  totals and figures by sex, not by age.
- **Every call says which options it used.** The note `POP_OPTIONS` lists them
  all and marks the ones left at their defaults. A script reads the same values
  in `attr(x, "dw_pop_options")` (R), `df.attrs["dw_pop_options"]` (Python) and
  `r(source)` to `r(defaults)` (Stata).
- **Three new warnings.** `POP_SOURCE_DEFAULT` says that the source is not named
  and is now the UN. `POP_AGES_DIFFER` names the countries whose single ages do
  not add up to their total, and by how much; the figures are returned as
  published. `POP_SCENARIOS_DIFFER` does the same when the UN's file of
  scenarios and the warehouse have another medium projection.
- **The default weights of `dw_aggregate_groupings()` are the UN's population.**
  `pop_source = "wb"` takes the World Bank's. The weights are estimates unless
  `pop_type` asks for the UN's medium projection, and the call stops when the
  years of the data and `pop_type` do not match, as in `dw_pop()`. In Stata:
  `popsource()` and `poptype()`.
- **Stata: `dw_aggregate_groupings` no longer stops when the World Bank has none
  of the years in the data.** The merge of the weights ended with error 106. Each
  country now takes its latest population, as in R and Python.

## v0.24.0 (2026-12-31)

Old copies on Z:, and zip files among the inputs. A reviewer can replace one
old copy on Z: with the deposit's file, where before only the producer could.
The list of the files a run read now names the zip that `dw_unzip()` extracted.
Both are the same in R, Python and Stata. In R, `dw_isid()` is much faster on
large tables.

**Before you update**, check these. Each has its entry below:

1. A repository that lists its R packages by hand, in a setup script, a lock
   file or a CI step: add `vctrs`. `dplyr` already installs it.
2. Code that reads `reads.yml`: a file taken from a zip by `dw_unzip()` has no
   line of its own any more, unless it was changed afterwards. The zip has one.
3. A script that lists or counts the files of a folder with zips: a producer's
   `dw_unzip()` now writes `<zip>.provenance.json` beside a zip that has no
   record.

### Records

- **`dw_replace_z()` replaces an old copy on Z: (#680).** A producer without Z:
  saves a new version of a file, so Z: still has the old one, and
  `dw_publish()` stops. A reviewer can now replace that copy with the deposit's
  file and record, one file at a time. The copy must be older by the dates in
  the records; when it has no record, the call stops and shows both files, and
  goes on only with `no_record = TRUE`. The old copy is kept in `_superseded`,
  and the record on Z: says who replaced it, when and why. Three new codes:
  `REVIEW_Z_REPLACED`, `REVIEW_Z_NOT_REPLACED` and `REVIEW_Z_NO_DATE`. The same
  in R, Python and Stata.
- **The zip that `dw_unzip()` extracts is listed as an input (#717).**
  `reads.yml` and the section "Files read" of the report had a line for every
  file taken from a zip, and none for the zip itself. Now they have one line,
  for the zip. A file from it keeps a line of its own when somebody changed it
  afterwards, and when the session's role read it without calling `dw_unzip()`.
  A line that an earlier read left goes away with that role's next read.
- **A zip without a record gets one.** As `dw_use()` does for any other file, a
  producer's `dw_unzip()` writes `<zip>.provenance.json` beside the zip, and a
  reviewer's writes in the folder for records. The record says that a read made
  it, so it does not count as the producer's. `dw_record_reads` turns the line
  and the record off, and `dw_fill_z` applies to the zip as to any file read.
  The same in R, Python and Stata.
- **Stata: a read that lists nothing no longer leaves an empty folder** in the
  folder for records. R and Python never did.

### Speed

- **`dw_isid()` in R is much faster on large tables (#708).** It now asks first
  whether any key is repeated, and looks for the rows only then:
  200,000 rows with six keys take a few hundredths of a second instead of one,
  and 2 million rows about a tenth. `dw_save(isid = )` makes the same check. The
  result and the message are as before. The function now needs the package
  `vctrs`, which `dplyr` installs. Python and Stata are unchanged.

### Handbook

- **Chapter 52 showed the collection registry's comments as headings.**
  Since 12 July the chapter has included the vendored
  `config/collections.yml` as plain text, so each of its `#` comment
  lines was rendered as a heading, numbered 22 to 42 on the page. The
  registry is now shown as a YAML block inside a callout, and the
  chapter's own headings run 21.1 to 21.6.
- **Chapter 52's collection table names each module's survey design
  variables.** Three columns, Strata, Cluster (PSU) and Weight (type), give
  the variable names for every HLT and IPUMS module, and say "from
  household" where a module has none of its own. They are not in the
  registry: they were read from the headers of every HLT and IPUMS module
  file in the archive's inventory of 20 December, and from the values in
  every HLT file and every IPUMS v04 file. A paragraph under the table
  lists where a variable is missing or empty, where the PSU differs from
  the cluster, and which weights are not normalised.

## v0.23.0 (2026-12-31)

Files in the repository first. A project can now say where the original of
each data file is kept: in the repository, where Git ignores it, on Teams or
on Z:. The toolkit saves the file there, copies it to the other places and
writes one record that says which is which. The record is what Git keeps. The
same in R, Python and Stata.

**Without the block `places` in `cso_project.yml`, files are kept where they
were.** To turn it on: add the block (`templates/cso_project.yml` has an
example), check that `.gitignore` leaves the data out, run `dw_sync_places()` on
each data folder, and then `dw_commit_manifests()`. The official-statistics
`.gitignore` leaves out the records of the work data until publication; a
private repository can turn on three commented lines to commit them at once.

**Before you update**, check these. Each has its entry below:

1. A script that opens a file from the `path` of its record: in a project that
   sets `places`, `path` is the file's name in the project, such as
   `wrk/ed/t.csv`, and no longer a full path.
2. Code that reads the columns of `dw_api_inventory()` by position: there is
   one more, `path`, after `age_days`.
3. Code that reads `reads.yml`: the copy on Z: can now be `there`, when the
   file was found and nothing was compared.
4. A script that changes a workbook saved with this version, outside the
   toolkit: `dw_use()` now warns, and `dw_publish()` stops, until the producer
   saves it again.

### Stata QA

- **A release needs a green run of the Stata QA.** A pull request into `main`,
  and a push of a version tag, now fail unless `stata/qa/test_history.txt` has
  a green, clean, full run of `stata/qa/run_tests.do` on exactly the release's
  Stata code and version (`tools/stata_qa.py --verify`). It was only a line in
  a checklist, and v0.21.0 and v0.22.0 went out without it: their parity
  certificates ran the same suites, all passing, but the QA had no record.
- **The QA runs again.** Its runner does not start while a check has a wrong
  name, and suites written since v0.20.2 had some. They are named, and
  `sh tools/check` and CI now apply the same rules without Stata.
- **The QA opens one console per suite on Windows, not one per shell command.**
  The certificate has done so since v0.21.0. Without it a run was several times
  slower, and could hang Windows Terminal.

### Releases

- **A release has a test report.** `tools/release_report.py` makes it from the
  parity certificate and the Stata QA run, and runs no test: the result, the
  three languages side by side, every known gap with its reason, every Stata
  suite and every shared case. It is an appendix of the handbook, and a file
  attached to the GitHub release. A pull request into `main` fails when the
  report is missing or is not the report of the release's own records.
- **One version runs through a release.** The check on a pull request into
  `main` now also fails when the version stamps disagree, and when the
  toolkit's code has changed and its version is not higher than `main`'s. The
  Stata QA run had to name the Stata package's version already, but changed
  code under the old number passed.

### Records and comparisons

- **An Excel file that SharePoint repackaged is the same file (#679, #32).**
  SharePoint changes a workbook on upload and leaves its sheets as they are, so
  the copy on Teams had another SHA-256 and size than the one on Z: and than
  its own record. `dw_publish` stopped on it, `dw_use` warned, and a workbook
  that somebody had really changed was not told from one that nobody had. A
  record of an `.xlsx` or `.xlsm` file now has `content_sha256`, a checksum of
  the workbook without its packaging, the same in R, Python and Stata. Two
  workbooks with the same content count as the same file wherever the toolkit
  compares two copies.
- **A changed workbook is now told.** When the content is not the one in the
  record, `dw_use` warns with `USE_FILE_CHANGED`, and the publisher's check
  stops with `PUBLISH_RECORD_DIFFERS`, as for any other file. A record written
  before this version has no `content_sha256`, and nothing changes for it.
- **`reads.yml` says `same` only when the copy on Z: was compared.** It said so
  whenever Z: had the file. It now says `there` when nothing was compared, and
  `differs` when the read found another size or content.
- **A workbook with a part that would be saved elsewhere is not unpacked.** Its
  content has no checksum then, by the rule `dw_unzip()` has for zip files.

### Files in the repository first (#32)

- **A project can say where the original of each data file is kept**, with the
  block `places` in `cso_project.yml`: in the repository, on Teams or on Z:, by
  folder. A mistake in it stops and names the line. **Without the block nothing
  changes.** The same in R, Python and Stata; the handbook has the rules
  (The IO contract, "Where a file lives").
- **`dw_save()` saves the original there and copies it to the other places**,
  checks each copy by SHA-256, and writes the same record in all three. The
  record says where the original and the copies are, and its `path` is the
  file's name in the project. `original` chooses another place for one file.
- **A colleague's file is not replaced unread.** Each clone remembers which
  version of a file it last read or saved. A save stops when the deposit has
  another one, in single-producer projects too, unless you pass `takeover`.
- **`dw_use()` reads the file of the repository, and brings the deposit's newer
  one there first**, keeping the one it replaces in `_superseded`. It warns when
  the file here was changed by another program, and stops when both changed.
  A file that only Z: has is read there, with `USE_Z_COPY`.
- **Data stay out of Git.** Both stop when Git would track the file.
- New codes: `SAVE_COPY_FAILED`, `SAVE_FILE_IN_GIT`, `SAVE_PLACE_NOT_REACHED`,
  `USE_COPY_UPDATED` and `USE_LOCAL_CHANGED`.
- **Fetches, downloads and the files of a zip follow the setting too.**
  `dw_api_fetch()`, `dw_download_raw()`, `dw_download_files()` and `dw_unzip()`
  keep their files, and the ones they replace, in the same three places. An
  overwrite of a fetch stops before the API is called when a colleague's copy
  was never read here.
- **`dw_sync_places()` brings the three places in step (#680)**, for a file or a
  folder: files saved while Z: was not connected, a deposit from before the
  setting, and files placed by hand. It makes the missing copies, checks them
  and brings the record into every place. A file that differs is listed and left
  alone. `by_hand` says where the producer placed a file and writes its record.
- **`dw_commit_manifests()` commits the records and nothing else.** It never
  pushes, and leaves staged work as it is. `dw_run()` says at its end how many
  wait for a commit.
- **The publisher's check looks at Git as well.** In a project that sets
  `places` it stops when the branch has no committed manifest of the file
  (`PUBLISH_MANIFEST_MISSING`) or one of another version
  (`PUBLISH_MANIFEST_DIFFERS`). A reviewer is warned of the second
  (`REVIEW_MANIFEST_DIFFERS`).
- **A ninth worked example**, "Keep the files in the repository", shows the
  whole route in R, Python and Stata (`examples/i-keep-files-in-the-repository`).
- Other new codes: `MANIFEST_NOT_COMMITTED`, `MANIFEST_NOT_FINISHED`,
  `PLACES_DIFFER` and `PLACES_NO_RECORD`.

### Saved fetches

- **`dw_use_fetch()` reads a saved fetch and never calls the API**, in R,
  Python and Stata. It is for a script that only uses a fetch that another one
  makes: the same search, checks and warnings as `dw_api_fetch()`, and when
  there is no copy it stops and names the script to run (`script`). It is the
  way to read the copies of `json_get` and `http`, which are JSON and text:
  `dw_use()` returns them in another form.
- **`dw_api_inventory()` has the column `path`**, the file of each copy. It is
  after `age_days`, so the columns that `history` adds come one place later.
- **A World Bank record says which countries were asked for** when the call
  does not: `country` is `countries_only`, the default. Records written before
  have no `country`, and a call that does not name it still reads them.
- **An argument given several times matches a record from before v0.21.0.**
  `params = list(indicator = "A", indicator = "B")` was kept there as
  `indicator` and `indicator.1`, so the same call stopped with
  `FETCH_REQUEST_DIFFERS`. The values are now compared in order, in R and
  Python. Stata has no such argument.

### Downloads

- **A downloaded workbook that SharePoint repackaged is the same file (#679).**
  `dw_download_raw()` and `dw_unzip()` compare an Excel file by its content, and
  its record has `content_sha256`. A file that stays keeps its record: who saved
  it, its SHA-256 and its size.

### R package

- **A `.csv.gz` read without the package `R.utils` says so**, in the toolkit's
  own message. `R.utils` and `lintr`, which the toolkit used without naming
  them, are now in the suggested packages.

### Stata field check

- **The field check (#334) passes again, and covers a save in the repository
  first.** Three of its items failed on every computer: they expected the form
  of the times before v0.21.0, and a second save without `overwrite`. A Stata
  suite now runs the check, so that it stays up to date.

### Handbook

- **Every chapter names the three session modes.** The README, seven chapters,
  the glossary and the error appendix still spoke of producer and reviewer
  only, and the chapter on starting a repository said that a profile must
  refuse any other mode, although it accepts `publisher` since v0.22.0.

### Templates

- **A private repository can commit the sidecars of its work data.** The
  official-statistics `.gitignore` has three commented lines for it, and
  `tools/check.R` has a setting, `OUTPUT_ALLOW`. Both are off, so nothing
  changes until a repository turns them on; the data stay ignored either way.
- `cso_project.yml` has a commented `places` block (where the original of each
  data file is kept), read from v0.23.0. Both `.gitignore` templates ignore
  `.dw_base/`, which belongs to the same change.

## v0.22.0 (2026-12-30)

The release of the publisher. `dw_mode` can be `publisher`, and in that mode
`dw_publish()` stops unless the deposit and Z: hold the same file with the
same record. Each role keeps a report. A reviewer's run adds a reproduced
file to Z: when it is missing there, and replaces nothing. A producer's Stata
session writes to the deposit and to Z:, as R and Python do. A replaced
download is kept, a source of your own can be fetched and frozen, the age of
a frozen fetch is shown and checked, a run lists every file it read and
fetched, a read leaves a record of a file that has none, a source's zip is
extracted with a record of each file, and every warning, and each error a
script can act on, has a code.
Called with their defaults, R, Python and Stata give the same results.

**Before you update**, check these. Each has its entry below:

1. A do-file that saves or fetches in producer mode: it now writes to the
   deposit and to Z:.
2. A producer's script that saves straight to a path on Z:: save in the
   deposit, or pass `allow_canonical_write`.
3. A reviewer's session with Z: connected: it can add a missing file there.
   Set `dw_fill_z` to `"none"` for a run that must not.
4. A Python script that uses the World Bank's aggregates from
   `dw_api_fetch("wb", ...)`: pass `country = "all"`.
5. `dw_publish(dry_run = FALSE)`: only in publisher mode. A profile generated
   by an earlier version does not accept `publisher`: generate it again.
6. A Stata profile that sets `$dwZDrive` and not `$dw_z_available`: set both,
   or nothing is read from Z:.
7. A script that looks for the words of a warning or an error: look for the
   code.
8. Code that reads the columns of `dw_api_inventory()` by position: there is
   one more, `age_days`.
9. A file made from fetches of one source more than 90 days apart: a
   publisher's `dw_publish()` stops on it, when the file's record names them.
   Accept it with `acknowledge`, or set `dw_fetch_max_spread`.
10. A record of a CSV's SHA-256 kept outside the toolkit: a file saved again
    from R or Python can get another one, once, with the same data.
11. A producer's session that reads files of the deposit: `dw_use()` now writes
    a `.provenance.json` beside a file that has none, and on Z:. Set
    `dw_record_reads` to `FALSE` for a run that must leave no trace.

### `dw_use()` leaves a record of what it reads

- **A file of the deposit that has no record gets one when it is read (R,
  Python, Stata).** It has the file's SHA-256, size and date, its rows and
  columns, and who read it and when. A producer's read writes it beside the
  file, and on Z: when the copy there is the same; a reviewer's or a
  publisher's goes to the project's folder for records, never to the deposit.
  It says `"record_origin": "read"`, and that who saved the file is not known.
  `dw_publish()` still stops on such a file, until the producer saves it.
- **`reads.yml` lists every file of a folder that was read**, with its SHA-256,
  the state of its record and who first read this content as the producer, a
  reviewer and the publisher. Each role's report has a new last section, "Files
  read", and is written if it is not there. Before, `reads.yml` had only the
  files a review read that were not complete on Z:.
- A file that is not the one its record describes is read with the warning
  `USE_FILE_CHANGED`, now in R and Python as well. Office files are left out.
- A record that is there is never changed. What cannot be written warns with
  the new code `USE_RECORD_NOT_WRITTEN`, and the data are returned.
- `record = FALSE` (Stata: `norecord`) turns it off for a call, and the setting
  `dw_record_reads` for the session. The first read of a large file takes
  longer, because its SHA-256 is calculated once in a session.

### `dw_unzip()` extracts a source's zip

- **New: `dw_unzip()` (R, Python, Stata).** It extracts all the files of a zip
  of the raw data folder, or those named in `files`, into a folder beside it.
  The zip stays as the source sent it. Each file has a record that names the
  zip and its SHA-256, `unzip_manifest.json` lists them all, and `dw_use()`
  reads them as any other file.
- When the source replaces the zip, a file that is different stops the call,
  or is replaced with `overwrite` and kept in `_superseded`. The new code
  `UNZIP_FILES_OLD` names the files that are still of the earlier zip.
- Each file is checked against the zip's own checksum before anything is
  saved. A reviewer extracts into the sandbox. In Stata it needs version 17.

### A run lists every file it read and every file it fetched

- **`inputs.jsonl` in the run's folder has every file `dw_use()` read (R,
  Python, Stata).** Each line gives the file's name from the project's folders,
  which is the same for a producer and a reviewer, its full path, size and
  SHA-256, what the record beside it says (its SHA-256, who saved it and when,
  when it was fetched and from where), the node that read it and the time.
  `dw_merge(using = "<file>")` is listed too. The SHA-256 is calculated once in
  a run for each file, so the first read of a large file takes longer.
- **`fetches.jsonl` has every file fetched**: each answer of an API, each
  download, each web address `dw_use()` froze and the region release, with
  whether it was fetched in this run or read from a frozen copy.
- `run.json` has both lists, as `inputs` and `fetches`, and the end of the log
  names each file. Outside a run nothing is listed, and a file that a script
  reads without `dw_use()` is not either. A list that cannot be written stops
  nothing: `RUN_RECORD_INCOMPLETE` names the file, now in Python as well.

### Fetch from a source of your own, and see how old a frozen fetch is

- **`dw_api_fetch()` takes a function of yours (R, Python, Stata; issue
  608).** `fetch` gets the data and `request` says what it asks for, for a
  source the toolkit does not know. The toolkit calls the function only for a
  producer who has no copy, or with `overwrite`; the frozen copy then has the
  same record, the same checks and the same earlier copies as any other. In
  Stata, `fetch()` takes a command or a program that leaves the data in
  memory. The name of a source the toolkit fetches itself is refused.
- **The age of a frozen fetch is shown (R, Python, Stata; issue 603).**
  `dw_api_inventory()` has a new last column, `age_days` (with `history`, before
  `fetched_by`). A run that keeps records lists the copies it read with their
  dates (see below). **Check before you update:** code that reads the columns of
  `dw_api_inventory()` by position, or compares all of them, finds one more.
- **Two new codes say when the dates are a problem.** `FETCH_OLD`: the copy is
  older than the project's limit for its source, which the profile sets in
  `dw_fetch_max_age`; without the setting nothing is said. `FETCH_DATES_MIXED`:
  the copies of one source that one run read were fetched more than
  `dw_fetch_max_spread` days apart, 90 when not set. Both are warnings for a
  producer and notes for a reviewer.
- **`dw_publish()` checks the dates of the frozen fetches behind a file, and a
  publisher can accept them with `acknowledge` (R, Python, Stata; issues 603
  and 604).** It looks at the fetches among the inputs the file's record names.
  Either code stops a publisher unless `acknowledge` names it; no other code
  can be accepted. The kept check and the report say what was accepted and by
  whom, and the report lists the fetches behind each file. When the project's
  raw data folder in the deposit is not there, the dates cannot be looked at,
  and `PUBLISH_NOT_CHECKED` stops a publisher. **Check before you
  update:** the 90 days hold without any setting, so a publisher's
  `dw_publish()` can stop on a file that passed before.
- **A warning in Stata gives the time a copy was fetched.** `Fetched:` showed
  when the record was written; the two differ for a converted copy.
- **Stata writes a CSV from a table that has no rows.** `dw_save` stopped with
  a Mata error (3200) on data with no observations; it now writes the names of
  the variables, as R and Python do.

### A producer's Stata session now writes to the shared stores

- **`dw_save` in Stata copies a producer's file and its record to the
  deposit and to Z:, as in R and Python (part of issue 604).** Before, they
  stayed in the folder of the call. Three things follow. A copy in the
  deposit or on Z: counts as an existing file, so replacing it needs
  `overwrite`, and `force` in a script. A producer's save of a file that has
  no place in either stops and writes nothing; for a scratch file, use
  Stata's `save`. A copy that fails gives the warning `SAVE_MIRROR_FAILED`,
  and the save stands. A reviewer's session, and one without a mode, copy
  nothing. **Check before you update:** a do-file that saves in producer mode
  starts to write to the folders `$teamsWrkDataCanonical`,
  `$teamsRawDataCanonical` and `$dwZDrive` point to.
- **`dw_api_fetch` in Stata writes the frozen copy and its record to the
  deposit and to Z:, as in R and Python (part of issue 604).** Before, it
  wrote to the session's raw data folder only, and somebody had to deposit
  the files. With `overwrite`, the copy each place has is first kept in its
  own `_superseded` folder; before, the deposit's was kept in the sandbox. A
  place that cannot be written gives the warning `SAVE_MIRROR_FAILED`, and
  the fetch goes on. When the only copy is on Z:, a fetch without
  `overwrite` stops with `FILE_EXISTS` before it calls the API. A reviewer's
  session still writes nothing to the deposit or to Z:. **Check before you
  update:** a do-file that fetches in producer mode starts to write to the
  folders `$teamsRawDataCanonical` and `$dwZDrive` point to.

### `dw_use` in Stata looks where R and Python look

- **`dw_use` in Stata finds a file as R and Python do.** Three things change.
  Z: is read and compared only when `$dw_z_available` is set (1 or TRUE);
  before, a session without Z: got the warning `USE_COPIES_DIFFER` for each
  file of the deposit it read. A reviewer who gives a file's path in the
  deposit gets the Z: copy when only Z: has the file; before, the call
  stopped. A producer's read also falls back from `$teamsFolder` to
  `$teamsFolderCanonical`, for a file outside the raw and the working data.
  **Check before you update:** a profile that sets `$dwZDrive` and not
  `$dw_z_available` no longer reads from Z:. The generated profiles set both.

### `dw_save` and `dw_use` say when Z: and the deposit do not hold the same files

- **A producer's save with Z: not connected says so (R, Python, Stata).** The
  save stands and gives the new warning `SAVE_NO_Z_COPY`. Before, nothing was
  said, and `dw_publish()` stopped later. It is given when the profile looked
  for Z: and did not find it (`dw_z_available` is false), also for a fetched
  copy that `dw_api_fetch()` deposits. A project that does not set
  `dw_z_available` sees no change.
- **A reviewer's or a publisher's read from Z: says so (R, Python, Stata).**
  When the deposit does not have the file, `dw_use` reads the copy on Z: and
  gives the new warning `USE_Z_COPY`. Messages of a publisher's read no longer
  call the session a reviewer's.
- **A producer no longer saves straight on Z: (R, Python, Stata).** Such a
  save stops with `WRITE_NOT_ALLOWED`: the file would be missing from the
  deposit, or differ from the one there. Save it in the deposit, and the copy
  on Z: is made from there. **Check before you update:** a script that means
  to write on Z: alone passes `allow_canonical_write`.
- **`allow_canonical_write` outside producer mode copies the file and its
  record to Z: in the three languages.** Before, R copied the file without its
  record, so an earlier record on Z: could stay beside a new file, and Stata
  copied nothing. In Stata a copy that is only on Z: now counts as an existing
  file, as in R and Python.
- **R and Python say why a producer's save outside the working folders
  stops.** The message said that neither Teams nor Z: was available, also when
  both were; it now says that neither has a place for the file, as in Stata.

### Added

- **Publisher mode (R, Python, Stata; part of issue 604).** `dw_mode` can now
  be `publisher`. Such a session reads the deposit and writes no data: saving,
  staging, downloading, live API calls and runs stop. In that mode
  `dw_publish()` checks that the deposit and Z: both hold the file and its
  record, that the two copies are the same, and that the record has the file's
  SHA-256. It does not run the script again and copies nothing. A problem
  stops it, with one of five new codes: `PUBLISH_NOT_CHECKED`,
  `PUBLISH_FILE_MISSING`, `PUBLISH_RECORD_MISSING`, `PUBLISH_COPIES_DIFFER`
  and `PUBLISH_RECORD_DIFFERS`. An Office file (Excel, Word, PowerPoint) with
  another SHA-256 than its record is only listed in the report, because
  SharePoint changes such a file on upload. With `dw_records_dir` set, each
  check is kept in `<folder>/publish/`, and `report_publisher.md` is written
  from them. A
  producer's session gets the same problems as warnings. A project with no
  Z: is checked in the deposit only. Submission itself still waits for
  issue 15.
- **A reviewer's run adds a reproduced file to Z: when it is missing there
  (R, Python, Stata; part of issue 663).** When `dw_save()` in reviewer mode
  finds that the file is the same as the deposit's, or has the same rows, it
  also looks at the file's place on Z:. A file or a record that is not there
  is copied from the deposit, and the record on Z: gets the block `z_copy`:
  who added it, when, why, from what and with which code. Nothing on Z: is
  replaced, and nothing is written to the deposit. Three new codes say what
  happened: `REVIEW_Z_FILLED`, `REVIEW_Z_DIFFERS` and `REVIEW_Z_NOT_FILLED`.
  Each entry of `review.yml` has a new line, `z`. A reviewer's download that
  equals the deposit's file does the same, and `dw_download_raw()` and
  `dw_download_files()` return `z` and `z_filled_by`. **Check before you
  update:** a reviewer's session with Z: connected now writes there. Set
  `dw_fill_z` to `"none"` in the profile, or pass `fill_z = "none"` (Stata:
  `fillz(none)`), for a run that must not.
- **A report for the producer and one for the reviewer (R, Python, Stata; part
  of issue 663).** With `dw_records_dir` set, `dw_save()` keeps
  `<folder>/report_reviewer.md`, made from `review.yml`, and, in producer
  mode, `<folder>/report_producer.md`, made from the new file `produced.yml`:
  one entry per saved file, with who and when, whether it changed since the
  last deposit, whether it is in the deposit and on Z:, the codes of its
  warnings, and its inputs. `dw_run()` copies them into the run's folder. A
  producer's report that cannot be written gives the new code
  `REPORT_NOT_WRITTEN`, and the save stands. In `review.yml`, the line
  `deposited` also gives the time of the deposit, `at`.
- **The files a review only reads are listed when Z: lacks them (R, Python,
  Stata; part of issue 663).** When `dw_use()` in reviewer mode reads a file
  of the deposit that the run does not write itself, and the file or its
  record is not on Z:, the file goes into the new `<folder>/reads.yml`, and
  the reviewer's report names it. With `fill_z = "all"` (Stata: `fillz(all)`),
  or `dw_fill_z` set to `"all"`, the file is added to Z: instead, and the mark
  in its record says `not reproduced`. `dw_use()` has the new argument
  `fill_z`; `dw_run()` copies `reads.yml` into the run's folder. The files are
  written with `dw_records_dir` set.
- **A mode the toolkit does not know now stops every function that depends on
  the mode (R, Python, Stata).** Before, most took a misspelt mode for no
  mode at all. **Check before you update:** `dw_publish(dry_run = FALSE)` is
  refused outside publisher mode, and a profile generated by an earlier
  version does not accept `publisher`: generate it again.
- **`dw_download_raw()` and `dw_download_files()` keep the file they replace
  (R, Python, Stata; the rest of issue 601).** With `overwrite`, the file
  that is there and its record are first copied to the folder `_superseded`
  beside it, in each place that is overwritten, as `dw_api_fetch()` does
  since v0.21.0. Before, only the file's SHA-256 stayed. The call shows the
  note `DOWNLOAD_REPLACED`, which names the kept file and its size, and the
  record of the download names it in the new field `kept_as`. A file that
  cannot be kept is not replaced: in the raw data folder the call stops, and
  in the deposit or on Z: it warns. The toolkit never deletes a kept file, so
  each takes its space until somebody removes it. In Stata the two commands
  also return what `dw_warnings` returns.
- **Codes for the warnings of reading, saving, staging, comparing, merging,
  reviewing and downloading (R, Python, Stata; part of issue 602).** 24 new
  codes, such as `USE_COPIES_DIFFER`, `SAVE_MIRROR_FAILED`,
  `MERGE_HOW_DIFFERS` and `DOWNLOAD_COPY_FAILED`; Appendix C has them all.
  Each of these warnings now has one text in the three languages, with a "Why"
  and a "Fix", is listed by `dw_warnings()`, and is written to the
  `warnings.jsonl` of a run. What raises a warning, and when, does not
  change, but its text does: a script that looks for the old words must look
  for the code. In Stata `dw_compare`, `dw_merge`, `dw_provenance_diff`,
  `dw_save`, `dw_stage` and `dw_use` also return what `dw_warnings` returns. In
  Python, the warning about `mirror_to_z` is a `DwDeprecationWarning`, which
  is still a `DeprecationWarning`. A warning that the toolkit silences in a
  call of its own is not listed.
- **Every other warning has a code too, and a test keeps it so (R, Python,
  Stata; part of issue 602).** 18 more codes, for country groups and
  aggregation, `dw_run()`, the indicator register, the vendored copy, mapped
  drives, project records and Markdown reports: for example
  `GROUP_COUNTRY_OUTSIDE`, `AGGREGATE_ROWS_DROPPED` and `SYNC_BEHIND_TARGET`.
  A test now fails when a warning without a code is added in any of the
  three languages. As above, the texts change: look for the code. With
  `quiet = FALSE`, `cso_toolkit_check()` tells of a newer release in a note,
  `SYNC_NEWER_RELEASE`, not in a box; in Python the box about a target that
  is ahead goes to stderr, as in R, not to the log. In Stata each command
  that can raise a warning returns its codes; `r(warning)` and `r(nwarnings)`
  of the `cso_toolkit_*` commands stay.

- **Codes for the errors a script can act on (R, Python, Stata; part of issue
  602).** 12 codes, the same in the three languages: `ARGUMENT_RENAMED`,
  `COPY_DAMAGED`, `FILE_DIFFERS`, `FILE_EXISTS`, `FILE_NOT_FOUND`,
  `FORMAT_NOT_SUPPORTED`, `KEYS_NOT_UNIQUE`, `NETWORK_NOT_ALLOWED`,
  `RECORD_NOT_READABLE`, `SOURCE_NO_ANSWER`, `SOURCE_REFUSED` and
  `WRITE_NOT_ALLOWED`. The code comes after the function's name in the
  message, whose text is otherwise the same (in Stata, a line "Reason:" is now
  "Why:"), and `dw_warnings()` and a run's `warnings.jsonl` list the error. The
  type of an error stays: in Python it is still the `FileNotFoundError`,
  `PermissionError` or other class it was, and now a `DwError` too; R's classes
  and Stata's error numbers do not change. A script that looks for the words
  right after `[cso_toolkit.<func>]` must now look for the code. What is kept
  of a warning or an error has no password, token or key of a web address in
  it.

- **A check that each function gives the same result by default in the three
  languages.** `conformance/defaults.json` names, for each of the 53 functions
  that R, Python and Stata share, the parity case that calls it with no
  options, and `sh tools/certify --lint` fails when a function has none. Two
  new cases, `defaults_files` and `defaults_analysis`, call the functions that
  had no such call. The handbook chapter "How the three languages stay in
  step" describes the check.

### Changed

- **`dw_compare()` compares number columns as numbers by default in R and
  Python too, as Stata does.** Without `numeric_value_cols`, R and Python
  compared every value as text, so 3 and 3.0000000001 counted as a change.
  They now take each value column that holds numbers on both sides as numbers,
  within `tol` (`1e-5`). `numeric_value_cols = character(0)` (Python: `[]`)
  gives the old comparison. `dw_log_compare()`, `dw_run()` and the check of a
  reviewer's save follow: **the check now reports `same rows` for numbers less
  than 0.00001 apart in R and Python, as it did in Stata.** For values that
  small, pass a smaller `tol` to `dw_compare()`.
- **A CSV holds the same numbers, byte for byte, in the three languages.** Up
  to 15 significant digits, no decimal point after a whole number, and an
  exponent only from 1e15 up and below 0.00001: `2` and `100000`, where Python
  wrote `2.0` and `100000.0`, and R wrote `1e+05`. **A file saved again from R
  or Python can therefore get another SHA-256 once, with the same data;** the
  check of a reviewer's save then says `same rows`. Python wrote up to 17
  digits and now writes 15, and a column of whole numbers now reads back as
  integers (`int64`, not `float64`), as in R. In R, a large table with decimals takes longer to
  save, about 2.5 seconds for each million of them. The settings `quote`,
  `dec` and `scipen` (R), `float_format`, `quoting` and `decimal` (Python) and
  R's `dialect = "base"` still go to the library's own writer.
- **Stata's `dw_compare` calls a comparison `compare` by default**, as R and
  Python do, on the screen and in the report's title. It was `dw_compare`.

### Fixed

- **The World Bank source gives the same table in Python as in R.** By default
  `dw_api_fetch("wb", ...)` returns countries only in Python too, with the
  columns `iso2c`, `unit`, `obs_status`, `footnote` and `last_updated` that R
  has; `country = "all"` adds the aggregates. **A Python script that used the
  aggregates must now pass `country="all"`.** A frozen copy keeps its rows until
  a producer fetches it again. Python asks the World Bank itself, so `wbgapi`
  is no longer needed.
- **An Excel column with a text cell is text in Python too.** `dw_use()` read
  the codes `01` and `02` as the numbers 1 and 2. In R, a column whose first
  1,000 rows are numbers lost the text further down, which became `NA`: every
  row is now looked at. In the three languages the numbers, dates and logical
  values of a text column are written in the same way.
- **`NaN`, `#N/A` and the like are a missing number in the three languages.** In
  a text file, in a column whose other cells are all numbers, Python and Stata
  read the whole column as text. They now read what R's `fread()` reads as
  missing, and all three say so with the new code `USE_CELLS_AS_MISSING`.
- **A fetched CSV is frozen with its cells as the source sent them (R, Python,
  Stata).** Python read `None`, `N/A` and `null` as missing before it froze
  them, and Stata froze `01` as `1`. In R and Python, a copy in a format that
  has types, such as Parquet, gets its types before it is written. The first `overwrite` of an older copy can
  therefore say that the data differ when only the way the cells are written
  does.
- **R's `dw_save(..., mirror_to_z = TRUE)` saves the file again.** The
  argument has had no effect since v0.4.0 and is documented as ignored with a
  warning. In R it was still passed on to the function that writes the file,
  so the save stopped with "unused argument". Python was right.
- **A file's place in the deposit and on Z: is found by one rule (R, Python,
  Stata).** It is the same path below the other root, and whole folder names
  must match. Before, R, Python and Stata's `dw_use` took a folder whose name
  only starts like the root's, such as `060.DW-MASTER-old` beside
  `060.DW-MASTER`, as part of it. In R a `(` or a `+` in the root's name gave
  a wrong place on Z:, or none in the deposit, and nothing was under the root
  of a drive that is not connected. On Windows R and Python now ignore letter
  case in these comparisons, as Windows and Stata do. A path that was right
  stays the same.
- **A provenance record that differs only by a block `z_copy` is the same
  record (R, Python, Stata).** The block is for a copy that a review adds to
  Z: (see Added). `dw_check_deposit()`, `dw_fetch_inputs()`,
  `dw_stage()` and `dw_verify_z()` leave it out when they compare two records,
  and `dw_download_raw()` does not carry it into the producer's record.

### Documentation

- **The codes and the error numbers are in one place (part of issue 602).**
  Appendix C of the handbook lists every code a warning, a note or a stop
  can carry, with its level, its meaning and, new, what to do about it; how
  to read a code in R, Python and Stata; and what each of Stata's error
  numbers means in the toolkit. The list `conformance/warning_codes.json`
  has the new field `fix`.

## v0.21.0 (2026-12-29)

The release of the frozen fetch. What `dw_api_fetch()` gets from a source
is kept in an open format that R, Python and Stata share, with a record of
the request, the time and the person. The copy is checked before it is
read, an overwrite keeps the copy it replaces, and any earlier copy can be
read again. A reviewer's session never calls a source and never replaces
fetched data. Warnings now have codes that a program can read, reports say who
produced the data and who reviewed it, and a repository can keep one copy
of the toolkit per language.

**Before you update**, search your scripts for these. Each has its entry
below, with what to write instead:

1. `cache_key`, `refresh` and `refresh_metadata`, and `replace` in the
   download functions: `fetch_key` and `overwrite`.
2. `dw_api_cached()`: `dw_api_fetch()`.
3. A producer's script that replaces a file in the deposit, in Python or
   Stata: add `force`.
4. In R, an argument with no name after the first ones: name it in full.
5. `.x` and `.y` columns after `dw_merge()` in R: `_x` and `_y`.
6. In Python, text such as `N/A` or `NULL` that `dw_use()` read as missing:
   see the entry on missing cells.
7. A script audit (`dw_test_scripts()`): it can now fail where it passed.

Search for them; do not wait for a script to stop. An old name stops with a
message, but code that catches errors and goes on, for example with a direct
download when `dw_api_fetch()` fails, hides that message and reads data that
nobody froze.

### Breaking

- **In R's `dw_save()`, `dw_use()`, `dw_merge()` and `dw_publish()`,
  `...` comes straight after the arguments that are read by position**
  (R; #610), as in `dw_api_fetch()` since v0.20.1 and as in Python. R
  matches a named argument by abbreviation to anything before `...`, so
  `na =` was taken for `name`: `dw_save(df, "out.csv", na = "NA")` wrote
  the missing cells blank, and `dw_use("in.xlsx", na = "N/A")` read `N/A`
  as text, with no message. `na` now reaches the writer and the reader.
  Python and Stata were not affected.
  - **Migration.** Name every argument after these, in full; one with no
    name now stops with a message that shows how to write it:

    | Function | Read by position |
    |---|---|
    | `dw_save()` | `x`, `path` |
    | `dw_use()` | `path` |
    | `dw_merge()` | `x`, `using`, `by` |
    | `dw_publish()` | `path`, `indicator`, `vintage`, `sector` |

    So `dw_merge(a, b, "id", "1:1")` becomes
    `dw_merge(a, b, "id", how = "1:1")`.
  - An abbreviated argument (`meta =` for `metadata`) is no longer taken
    for the full one; it goes to the writer or reader, which may refuse
    it.
  - **Check your files.** A file saved with `na =` has blank cells where
    the text was asked for. Save it again after updating.
- **Arguments that replace data are called `overwrite`, and the key of a
  frozen fetch is `fetch_key`** (R, Python and Stata; #307, #615). The old
  names stop with a message that gives the new one.

  | Function | Before | Now |
  |---|---|---|
  | `dw_api_fetch()`, `dw_pop()` | `cache_key` (Stata `cachekey()`) | `fetch_key` (Stata `fetchkey()`) |
  | `dw_api_fetch()`, `dw_pop()`, `dw_groupings()` | `refresh` | `overwrite` |
  | `dw_aggregate_groupings()` | `refresh_metadata` | `overwrite` |
  | `dw_download_raw()`, `dw_download_files()` | `replace` | `overwrite` |
  | Stata's `dw_profile_create` | `replace` | `overwrite` |
  | `dw_collaboration()` | `refresh` | `reload` |
  | `dw_api_inventory()` | column `cache_key` | column `fetch_key` (Stata's `r(cache_key)` is `r(fetch_key)`) |

  - **Migration.** Search your scripts for `cache_key`, `cachekey(`,
    `refresh_metadata` and `refresh`, and for `replace` in calls to the
    download functions; write the new name. Nothing is fetched again: the
    files keep their names and places.
  - The record of a new fetch has `fetch_key`. Records written before keep
    `cache_key`, and their fetches read as before.
- **`dw_api_cached()` was removed** (R, Python and Stata; #307). Call
  `dw_api_fetch()` with the same api and key: it reads the frozen copy, and
  in a reviewer session it never calls the API. A call to the old name
  stops and says so. Three differences:
  - in a producer session a missing copy is fetched, not refused;
  - it looks in your own raw data folder before the deposit, and needs both
    `teamsRawData` and `teamsRawDataCanonical` to be set;
  - `ext` defaults to the source's own format instead of `csv`.
- **A reviewer session no longer replaces data** (R, Python and Stata;
  #307, #615). `overwrite` in a reviewer session stops in `dw_api_fetch()`,
  `dw_pop()`, `dw_groupings()`, `dw_aggregate_groupings()`,
  `dw_download_raw()` and `dw_download_files()`. Before, `dw_groupings()`
  ignored it and the downloads replaced the file in the reviewer's
  sandbox. To download a file again there, delete the sandbox copy first.
- In Stata, `dw_pop` without a cache stops with error 459 in a reviewer
  session and 198 in a producer session; before, with 601.
- **`dw_use()` has one rule for a missing cell** (R, Python and Stata;
  #605), in text files and now in Excel files: a blank cell, an empty
  quoted field, a cell of whitespace only and a cell that is exactly `NA`
  are missing. Nothing else is. What changes:

  | Language | File | Before | Now |
  |---|---|---|---|
  | Python | text and Excel | `None`, `NULL`, `nan`, `N/A` and a dozen more read as missing | text; a column of numbers with such a cell is a column of text |
  | Python | Excel | a cell of spaces read as text | missing |
  | R and Stata | Excel | a cell `NA` read as text | missing |
  | R and Stata | Excel | a no-break space read as text (Stata: any whitespace) | missing |

  - **Migration, Python.** For the old list, pass `keep_default_na=True`;
    for spellings of your own, `na_values=[...]`.
  - **Migration, R.** To keep `NA` in an Excel file as text, for example as
    Namibia's two-letter country code, pass `na = ""`. In a text file it was
    already missing.
  - In Excel files, a column of numbers or dates with an `NA` cell is now a
    column of numbers or dates in R and Stata; it was text.
  - R's `fread()` still reads `NaN` and Excel's error values, such as
    `#N/A`, as a missing number when the rest of the column is numbers;
    Python and Stata read that column as text.
- **Four rules that differed between the languages are now one** (#614):
  - **Replacing a producer's deposit needs `force`** (Python and Stata; R
    already asked). In producer mode `overwrite` alone asks at the prompt,
    and in a script it stops: Python raises `FileExistsError`, Stata error
    602. A reviewer's sandbox files are not affected.
    **Migration:** in producer scripts that re-deposit, write
    `overwrite=True, force=True` (Stata: `overwrite force`).
  - **`dw_merge()` names a shared column `_x` and `_y`** (R and Stata;
    Python already did). A column in both inputs that is not a key came
    back as `.x` and `.y` in R, and in Stata only the value in memory was
    kept. **Migration:** use the new names; in R, `suffix = c(".x", ".y")`
    keeps the old ones; in Stata, drop the variable from the using file to
    keep only the value in memory. Stata stops with error 110 when `_x` or
    `_y` gives a name that is taken or longer than 32 characters.
  - **Stata's `dw_compare` and `dw_profile_diff` have the tolerance `1e-5`
    by default**, as R and Python; it was `1e-8`, so a run may now report
    fewer changed cells. Pass `tol(1e-8)` for the old one.
  - **Every time in a record ends in `Z`** (R, Python and Stata), for
    example `2026-12-29T05:00:00Z`: `written_at`, `fetched_at`, `built_at`,
    a takeover's `at` and the `mtime` of a staged file, which was in local
    time. Most ended in `+0000`. Older records are read as before; a script
    of your own that looks for `+0000` needs changing.
- **In R's `dw_log_compare()`, name every argument after `by`** (#614), as
  in the functions above. An argument with no name, or with a name the
  function does not have, now stops.
- **A frozen fetch is in a format the three languages share** (R and Python;
  #307). R froze `github_raw`, `http` and `json_get` as `.rds` and Python as
  `.pkl`, so neither could read the other's copy.

  | Source | Now frozen as |
  |---|---|
  | `json_get`, and a `.json` file of `github_raw` | `.json`, the text that was sent |
  | `http`, and any other text file of `github_raw` | `.txt`, the text that was sent |
  | a `.csv` or `.tsv` file of `github_raw` | `.csv` or `.tsv` |
  | the others | `.csv`, as before |

  - **Old copies are still read, by the language that wrote them.** The
    first time a producer's session reads one, `dw_api_fetch()` writes it in
    the open format, checks that it reads back the same, and keeps the old
    file. The new file goes to the producer's own raw data folder; where
    that folder is the deposit, it appears there beside the old one. The
    record keeps the original fetch time and names the old file. A
    reviewer's session writes nothing. An `.rds` of JSON that holds a
    single value in a list stays an `.rds`: it does not say whether the
    source sent `"a"` or `["a"]`.
  - `ext` refuses `.rds` and `.pkl`. **Migration:** drop `ext = "rds"` and
    `ext = "pkl"` from your calls.
  - Stata stops on a `.json` or `.txt` copy, because it reads tables only.
- **A frozen copy is checked before it is read** (R, Python and Stata; #307,
  #607). The call stops when the file is not the one its record describes
  (`FETCH_COPY_CHANGED`), and when the call asks for something other than
  what was frozen under that key (`FETCH_REQUEST_DIFFERS`). Before, a script
  whose arguments had changed went on reading the old answer, without a word.
  - **Migration.** If a script stops with `FETCH_REQUEST_DIFFERS`, the
    message names the argument. Give the new request a new `fetch_key`, or
    fetch it again as the producer with `overwrite`. For an argument that is
    meant to change, such as an end date of today, pass
    `ignore_args = "end_date"` (Stata: `ignoreargs()`).
  - A call with only the source and the key compares nothing.
- **A live call needs a producer's session in every language** (#607):
  `dw_mode` is `producer` and `dw_apis_allowed` is true. A profile made by
  the toolkit sets both. Before, R and Python looked at `dw_apis_allowed`
  only, and Stata took a producer without the flag as allowed. A mode that
  is neither `producer` nor `reviewer` stops. **Migration:** a script that
  sets them itself, without a profile, has to set both.
  - **`dw_require_no_api()` follows the same rule.** It let through a session
    with no mode, and a producer whose script had switched live calls off with
    `dw_apis_allowed`. Both now stop. **Migration:** run the profile before the
    call, or set both.
- **One `github_raw` key stands for one file.** A call for a file of
  another type under a key that is taken (`b.json` where `a.csv` is frozen)
  stops; it fetched the new file and left two copies under one key.
- **`dw_test_scripts()` has new rules** (R, Python and Stata; #570). A
  contract audit that passed can now fail. The new rules are:
  - R: `io-table` (`read.table`, `read.delim`, `write.table`) and `io-lines`
    (`readLines`, and `writeLines` to a file). `api-download` also catches
    `curl_download()`, `curl_fetch_memory()` and `curl_fetch_disk()` without
    the `curl::` prefix.
  - Python: `io-read-other` and `io-to-other`, for the other pandas readers
    and writers, such as `read_json`, `read_pickle` and `.to_pickle`.
  - Stata: `io-merge` (`merge`, `joinby`, `cross`), `io-append`,
    `io-import-other` (SAS, SPSS and dBase files, `infile`, `infix`) and
    `io-file-open`.
  - All three: `api-mode`, for a script that sets `dw_mode`, or switches live
    calls on with `dw_apis_allowed`. `reviewer` and false are not flagged, and
    a file whose name starts with `profile` is not checked for it.
  - **Migration:** use the wrapper the message names. Where the raw call is
    meant, such as a merge with a tempfile, add `cso-allow: <rule>` in a
    comment on the line. If you keep a copy of the template `tools/check.R`,
    add `# cso-allow: io-lines` to its line `writeLines(lt, con, sep = "\n")`
    if your audit reads that file.
- **An argument the source does not take stops** (Python, and R for
  `json_get` and the text files of `github_raw`; #307). Python's
  fetchers ignored it, so a misspelt `start_dat` fetched every year. In
  Stata, `url()` stops with `github_raw`, and `ownerrepo()`, `ref()` and
  `path()` stop with `csv`.
- **The source `wb_indicators` was removed** (R and Python; #616), because
  the two fetched different lists under the same key. **Migration:** read
  the list with `wbstats::wb_indicators()` in R or
  `wbgapi.series.info()` in Python, and keep it with `dw_save()`. The data
  of an indicator, `api = "wb"`, is not affected.

### Added

- **One folder per language for the vendored toolkit** (R, Python and Stata;
  #454). A repository can keep its copies in `00_functions/R/`, `python/` and
  `stata/`, each with its own `.toolkit_manifest.yml`. This is the layout of a
  new project: `create_research_project()` and
  `create_official_stats_project()` put the helpers in `00_functions/R/`.
  - `vendor_layout = "flat"` (Stata: `vendorlayout(flat)`) puts them in
    `00_functions/`, as before.
  - The `cso_toolkit_*` functions look for the manifest in the folder
    `dwFunct` names and then in its folder for the language, so a repository
    with a flat layout changes nothing.
  - `cso_toolkit_check()` warns when the languages are pinned to different
    releases, and the `vintage` check of `tools/check.R` fails.
  - `TOOLKIT_DIR` in `tools/check.R` can name several folders. **If you copy
    the new `tools/check.R` or `tests/testthat.R` into a repository with a
    flat layout, set `TOOLKIT_DIR` to `"00_functions"` in it**: the templates
    now say `00_functions/R`.
  - The handbook, "Vendoring and updates", section "One folder per language",
    says how to move a copy.
- **An overwrite keeps the frozen copy it replaces** (R, Python and Stata;
  #601). `dw_api_fetch(overwrite = TRUE)` first copies it, with its record,
  to `_superseded/` beside it, in the sandbox, the deposit and the Z: copy
  (Stata: in the sandbox, where it writes, the deposit's copy too; deposit
  the folder with the new file). Before, the data were gone. If the copy
  cannot be kept, nothing is replaced. The toolkit never deletes one.
  - **`dw_api_fetch(..., fetched_at = "2026-12-01")`** (Stata: `fetchedat()`)
    reads the copy of that fetch time, in any mode, and never calls the API.
    A reviewer reads the deposit's copies when it has any. Two copies of the
    same second are told apart by the start of their SHA-256:
    `"2026-12-01T05:31:00Z__4a7f58ea"`.
  - **`dw_api_inventory(history = TRUE)`** lists every copy in the deposit
    with its fetch time, who fetched it and its size.
  - The new record names the kept copy in `metadata.previous_fetch`, which
    was written in multi-producer projects only, and has the new field
    `kept_as`.
  - When the source answers the same as before, only the earlier record is
    kept. Copies replaced before this version cannot be brought back.
  - `dw_fetch_inputs()` leaves the kept copies out: they are never inputs.
  - `dw_pop(overwrite = TRUE)` fetches the same way, so it keeps its copy too.
- **`dw_use()` reads `.xlsm`**, an Excel workbook with macros (R, Python and
  Stata; #358), as it reads `.xlsx`. The macros are ignored. `dw_save()`
  refuses the extension in R and Python, because the writer would drop them.
- **Warnings a program can read** (R, Python and Stata; the first phase of
  #602). A finding with a code is shown when it happens, whatever `verbose`
  is, kept for the session, and returned by the new **`dw_warnings()`** as a
  table (in Stata, in `r()`). In R and Python it is also a warning of its
  own class, so a script can catch it by its code. A run that keeps records
  writes them to `warnings.jsonl` in its folder and counts them in its
  summary. The list is `conformance/warning_codes.json`. The first ones are
  all from `dw_api_fetch()`:
  - `FETCH_NO_RECORD`, a warning: the frozen copy has no provenance record.
    Reading such a copy was silent before. Fetching it again with
    `overwrite` writes the record.
  - `FETCH_NEW`, a note for a producer: there was no frozen copy, so the API
    was called.
  - `FETCH_NOT_DEPOSITED`, a warning: the session read a copy from its own raw
    data folder that the deposit does not have, or has in another version, so a
    reviewer gets other data or none. It is raised on each read, and after a
    fetch whose copy did not reach the deposit. In Stata, which writes to that
    folder only, it stays until somebody deposits the file.
  - `FETCH_REPLACED`, a note: an overwrite replaced a copy; it says when that
    copy was fetched, by whom, and whether the data differ.
  - `FETCH_COPY_CHANGED` and `FETCH_REQUEST_DIFFERS`, which stop the call
    (see above). In R the error has the class of its code and `dw_error`; in
    Python it is a `DwError`, with `.code` and `.dw`; in Stata the return
    code is 459, and `dw_warnings` returns it in `r(stop_codes)`.
  - `FETCH_REQUEST_NOT_COMPARED`: part of the request could not be compared:
    an option in an older record or in one of another language, or an object
    with no text, such as a function.
  - `FETCH_OLD_FORMAT` (R and Python): the copy is an `.rds` or `.pkl` of
    before v0.21.0.
- **The record of a frozen fetch holds the request** (R, Python and Stata;
  #307): `metadata.request`, every argument as text with the defaults
  written out, and `metadata.request_sha256`, one hash that is the same
  whichever language made the call. Passwords, tokens and keys are left out,
  in a URL as well.
- **You can choose the name the toolkit records for you** (R, Python and
  Stata; #261). Set `dw_user_id` in your block of `user_config.yml`, or the
  environment variable `CSO_USER_ID` (in Stata also a global of that name).
  It replaces your login in sidecars, download records, the records of a
  run, the toolkit manifest, reports and generated scripts, and in the
  check record when git has no name. Your login still selects your block
  and builds the paths. Without `dw_user_id` nothing changes.
  - **Migration.** A profile generated before this release does not copy
    `dw_user_id`: generate it again, or set `CSO_USER_ID` yourself.
  - In a multi-producer project the first save over a file you saved under
    your login may stop as another producer's. Check that the file is yours
    and save once with `takeover`.
  - Files written before keep the login, and a path in a record can still
    contain it.
- **`dw_current_user()`** (R, Python and Stata; #261) gives the name in
  use. Stata returns it in `r(user)`.
- **Every sidecar says what wrote it** (R, Python and Stata; #600). The new
  field `written_with` has the `language`, its `version` and the version of
  the `toolkit`. Stata's `dw_provenance_read` returns them in
  `r(written_with_language)`, `r(written_with_version)` and
  `r(written_with_toolkit)`. A record written before has no such field.
- **A Markdown report says who produced the data and who reviewed it**
  (R, Python and Stata; #615): the comparison report of `dw_compare()`,
  `dw_log_compare()` and `dw_run()`, and the summary report of
  `dw_generate_markdown_report()` and `dw_process_all_csv_files()`. A
  header below the title gives the name, the time, the language and the
  toolkit version from the record of the deposited file (`not recorded`
  without one); in a reviewer's session, the reviewer's name and the time;
  and the mode.
  - The rest of the comparison report is the same as before, byte for
    byte. Two report files from the same data now differ in the header, so
    compare them below it; `report$text` in R and Python leaves it out.
  - In Stata, `dw_compare, refsource()` names the file that a `.dta` copy
    of the reference was made from, whose record the header reads.
- **`refresh` says whether a report that exists is written again** (R,
  Python and Stata; #615), in the same functions. The default is on, as
  before, for a producer and for a reviewer. `refresh = FALSE` (Stata:
  `norefresh`; in a run plan: `refresh: false`, beside `report: true`)
  keeps the report and the files beside it, and says so.

### Changed

- **The first call of `dw_api_fetch()` returns the frozen copy, read back**
  (R, Python and Stata; #607), as every later call does. Before, the first
  run computed from the API's answer and the next from the file, and a
  column could differ in type.
- **`dw_save()` writes the record before the file takes its final name** (R,
  Python and Stata; #607). A save that is cut short no longer leaves a new
  file without a record.
- Python decodes a fetched text as R does: by the character set the server
  names, else as UTF-8, else as Latin-1 with a warning.
- Messages, help and the handbook say "frozen copy" where they said "cache".

### Fixed

- **More names are taken for credentials** (R, Python and Stata; #307), as
  an argument and in a URL: any that ends in `key` or `signature`, such as
  `accessKey`, `providerKey` and `X-Amz-Signature`, or contains
  `credential`. Before, such a value could reach the record of a fetch. A
  failed call no longer shows a credential of its URL in the message.
  **Check your records:** if a call of yours passed a credential under such
  a name, or inside a URL, look for it in the `.provenance.json` files under
  `_apis/`, and have it replaced if it is there.
- **`overwrite` replaces a frozen copy that is only in the deposit** (R,
  Python and Stata; #607). The API was called, and then `dw_save()` refused.
- **Stata's `dw_api_fetch` keeps a dollar sign in a URL**, as in
  `$filter=`. It took the word for a global, and fetched the address without
  it.
- **Python's `dw_save()` writes a data frame to `.xlsx` again.** It stopped
  with "Invalid extension for engine", because pandas refuses the temporary
  name the file has while it is written.
- The handbook said that a gzip file of several parts does not pass the
  download check, and that R writes credentials to a fetch's record as
  passed. Both were out of date: v0.20.2 accepts such a file, and R
  redacts credentials as Python does.
- **The summary report is the same in the three languages** (#615), below
  the header and but for the date and the user. R wrote longer separator
  rows, `NA` for a missing key and Windows line endings; Python wrote
  `nan`, and years as `2020.0` in a column with a missing year.
- **A parity certificate no longer opens or leaves consoles** (Windows). Where
  Windows Terminal is the default terminal, each `shell` of a Stata suite
  opened a console in it, over a thousand in a full run, until Terminal
  crashed or stopped answering, and the run with it. The `shell` commands of a
  run now share one console without a window (this needs Stata's Python), and
  `tools/certify` ends what a run started, also when it is itself stopped.
- **`dw_test_scripts()` reports the same in R, Python and Stata** (#570):
  - the message of a failed audit counts `io` and `api` violations only, as
    Stata did. R and Python also counted those of advisory rules, and named
    their files;
  - Python no longer reads files and folders whose name starts with a dot;
  - `cso-allow:` counts in a comment only. In R and Python it also worked
    inside a string, and in Stata after a `*` in the middle of a line;
  - Python's `io-open` no longer flags another function whose name ends in
    `open`, such as `gzip.open()`.

## v0.20.2 (2026-12-29)

A patch with two fixes. The download functions keep a gzip file made of
several parts; before, they refused such a file although it was whole,
as they did with the World Population Prospects 2024 files. And
`dw_map_drive()` no longer holds the session while it waits for a drive
that does not answer. Nothing changes for a file that passed before, and
no call changes.

### Fixed

- **`dw_download_raw()` and `dw_download_files()` keep a gzip file of
  several members** (R, Python, Stata; #620). A gzip file may be several
  compressed parts, one after the other; the United Nations publishes
  the World Population Prospects 2024 files that way. The check of a
  downloaded gzip file compared the bytes it read with the size in the
  file's last four bytes, which is the size of the last part only. So a
  complete file of several parts was refused with "the gzip file cannot
  be read to its end". Such a file now passes when it reads to its end,
  and a file cut short is still refused, whatever its number of parts:
  - Python and Stata (Java) read every part and check the checksum and
    the size each one gives, and stop when the file ends before a part
    does. The comparison with the last four bytes is gone.
  - Java's reader takes a file cut in the first bytes of a later part for
    a whole one. So Stata adds a part with a known text to the end of a
    copy and checks that this text is the last it reads. The copy is in
    the temporary folder, which needs room for it while the check runs.
  - R's `gzfile()` reads a file cut short without complaint, so R keeps
    the comparison for a file of one part and, for a file of several,
    checks that the file's last eight bytes are the checksum and the
    size of the last bytes read.
  - One limit stays, in the three languages: a file cut exactly where
    one part ends and the next begins is a whole gzip file, and only the
    size or the checksum the server gives can show that it is short.
    Both are checked first, when the server gives them.
  - Parity case `download_raw` has two more steps (a file of two parts,
    and the same cut short), with two fixtures. Nothing changes for a
    file that passed before.
- **`dw_map_drive()` no longer waits for a drive that does not answer** (R,
  Python, Stata; #617). A letter that is mapped to a share that cannot be
  reached, for example off the VPN, could hold the session for the whole
  network timeout. The check now gives up after 3 seconds, or 15 for a
  share it has just mapped, and counts the drive as not there. In R, the
  check has the same name and arguments as the one in the profile template,
  so a session that loads both behaves the same whichever comes last.

## v0.20.1 (2026-12-28)

A patch for R's `dw_api_fetch()`. A call that named a ref,
`dw_api_fetch(api = "github_raw", ..., ref = "<sha>")`, fetched `main`
instead: R read `ref` as an abbreviation of `refresh`. The ref now
reaches the fetcher. If your R code fetches from GitHub at a named ref,
update and fetch those copies again; the entry below says how to find
them. One call form now stops: an argument after `cache_key` with no
name. Python and Stata were not affected, and nothing else changes.

### Fixed

- **R's `dw_api_fetch()` passes `ref =` to the fetcher** (R; #606).
  `refresh` and the other optional arguments came before `...`, and R
  matches a supplied argument to one of those by abbreviation. So
  `ref = "<sha>"` was read as `refresh`: the ref never reached the
  `github_raw` fetcher, the file came from `main`, the record held no
  `ref`, and there was no message. `...` now comes straight after
  `cache_key`, so `refresh`, `ext`, `metadata`, `takeover`, `verbose`
  and `debug` are taken only when named in full, as in Python, where
  they are keyword-only. The same matching took any argument that
  abbreviated one of them. Python and Stata were not affected.
  - **Check your copies.** A copy fetched by R with
    `api = "github_raw"` from a call that named a ref other than `main`
    may hold `main`'s file. Its record shows it: `fetch_args` has no
    `ref`. Fetch it again with `refresh = TRUE`.
  - **One call form stops.** An argument after `cache_key` with no name
    (`dw_api_fetch("csv", "k", TRUE, ...)`) now stops and asks for the
    name, since it would otherwise travel to the fetcher. Name it:
    `refresh = TRUE`.

## v0.20.0 (2026-12-28)

The breaking clean-up. The old names of the functions renamed in
v0.16.0 stop, in R and Python: rename the calls before you update.
`cso_toolkit_update()` and `cso_toolkit_check()` list them for you.
Three rules are now the same in R, Python and Stata: a cell of
whitespace only reads as missing, `dw_compare()` folds strings one way,
and only a missing reference file is a first deposit. The release also
adds the records of a run: `dw_run()` keeps each run's log, summary,
comparison reports and review files in a folder of its own (R), a
reviewer's `dw_save()` checks the file it wrote against the deposit and
writes the verdict, and `dw_compare()` writes a detailed report of the
differences. `dw_download_raw()` and `dw_download_files()` save source
files as published, `dw_apply_time_window()` takes `by`, and Stata has
its own `dw_run`. R's `dw_aggregate_data_v2()` is faster when there are
many groups, with the same results. Two changes planned for this
release are not in it and move to a later one: the open formats for the
API caches (#307) and the recorded identity that a project can set
(#261).

### Migration notes

- **The old names of renamed functions now stop** (R, Python; #363).
  The fourteen names renamed in v0.16.0, and `dw_regions()`, which R
  renamed `dw_aggregate_groupings()` in v0.15.0, were removed. In R each
  old name is still exported, but calling it stops with an error of
  class `defunctError` whose message names the function to call. In
  Python the old names are no longer in `cso_toolkit`; using one, as
  `cso_toolkit.aggregate_data_v2` or in
  `from cso_toolkit import aggregate_data_v2`, raises
  `RemovedNameError`, a kind of `ImportError`, with the same message.
  Rename each call; the new name takes the same arguments, except that
  `dw_aggregate_groupings()` takes `groupings` where `dw_regions()` took
  `taxonomy`.

  | Old name | New name |
  |---|---|
  | `aggregate_data()` | `dw_aggregate_data()` |
  | `aggregate_data_v2()` | `dw_aggregate_data_v2()` |
  | `apply_time_window()` | `dw_apply_time_window()` |
  | `generate_agg_footnote()` | `dw_generate_agg_footnote()` |
  | `generate_markdown_report()` | `dw_generate_markdown_report()` |
  | `process_all_csv_files()` | `dw_process_all_csv_files()` |
  | `create_sector_script()` | `dw_create_sector_script()` |
  | `test_scripts()` | `dw_test_scripts()` |
  | `create_profile()` | `dw_profile_create()` |
  | `dw_create_profile()` | `dw_profile_create()` |
  | `review_profile()` | `dw_profile_review()` |
  | `dw_review_profile()` | `dw_profile_review()` |
  | `dw_read_provenance()` | `dw_provenance_read()` |
  | `dw_diff_profile()` | `dw_profile_diff()` |
  | `dw_regions()` | `dw_aggregate_groupings()` |

  In Python, `hasattr(cso_toolkit, name)` now raises that error for ten
  of the old names, where it returned `True`. The other four are also
  the names of modules (`aggregate_data`, `create_sector_script`,
  `generate_markdown_report` and `test_scripts`): `hasattr` still
  returns `True` and importing the module still works, but calling it
  raises the error. Stata never had the old names. To find your calls,
  run `cso_toolkit_update("v0.20.0", dry_run = TRUE)` or
  `cso_toolkit_check(quiet = FALSE)`: both list them, with file and line
  (see Added).
- **A reference file that cannot be read now stops `dw_compare()`**
  (#320). Code that passed a path to a deposit that is damaged, empty
  (zero bytes) or a folder used to get a first-deposit warning and every
  current row reported as added; it now gets an error. A missing file is
  still a first deposit. `dw_log_compare()` does not stop: it records
  the comparison as one that could not be made, as before for a missing
  deposit.
- **Comparisons can change verdict** (#320). `"nan"` and `"None"` are
  text in Python's `dw_compare()`, as in R and Stata, so a value that
  changed from a blank to `"None"` is now a change. A value that differs
  only by a no-break space or another Unicode space is now the same in
  R, as in Python and Stata.
- **Cells of whitespace only now read as missing** (#320). A column
  that held such cells as text holds missing values instead, and a
  number column that `dw_use()` read as text because of one is now a
  number column. Code that tested for `" "` should test for missing.
- **`dw_apply_time_window()` warns when one row per country may drop
  another series** (R, Python, Stata; #456). A table that holds more
  than one `INDICATOR` for a country, or a kept country with more than
  one row in its latest year, now gives a warning; the result is as
  before. Pass the columns that tell the series apart in `by` (below).

### Added

- **`dw_download_raw()` and `dw_download_files()`: source files, as
  published** (R, Python, Stata). `dw_download_raw()` saves a file that a
  source publishes at a web address under the raw data folder, unchanged.
  The download is checked before it is saved: its size and checksum when
  the server gives them, and its content (a gzip file must read to its
  end, a zip or Excel file must list its contents), so only `.gz`, `.zip`
  and `.xlsx` files are downloaded. A file that is already there with the
  same content is kept; a different one stops the call unless `replace`
  is given. The record beside the file has `dw_save`'s fields, so
  `dw_provenance_read()` reads it, and keeps every completed download:
  when, by whom, the checksum, the date of the file on the server, and
  the checksum of a file that was replaced. The address must match
  `dw_url_allowlist`. A producer's file is saved in the deposit and
  copied to Z:; a reviewer's goes to the sandbox, never to the deposit,
  and the result says whether it equals the deposit's file.
  `dw_download_files()` does the same for a list (`key`, `url`,
  `rel_path`): a file that fails does not stop the others, and with
  `dw_records_dir` set the download leaves a manifest, `download.json`,
  in a folder of its own beside the folders of the runs, copied add-only
  to the shared stores for a producer. The functions are called by hand
  when there is a new edition, never from a pipeline run. In Stata they
  need version 17 or later (they use Java) and stop in Stata 16. New:
  the parity case `download_raw`, the worked example
  `examples/h-download-source-files/` in the three languages, and the
  Stata suite `test_dw_download.do`.
- **`dw_run` in Stata** (Stata; #462). Stata has its own `dw_run`,
  `dw_run_indicators` and `dw_run_scope`, written in Stata and Mata, with
  no other package. `dw_run` reads the run plan R reads (`run_plan.yml`),
  takes the same selections (`sector()`, `domain()`, `indicator()`),
  runs the steps in the same order, compares the outputs the plan lists
  with `dw_compare`, and ends with the same verdict per node and for the
  run (`clean`, `differs`, `unverified`, `errors`), returned in
  `r(verdict)` with every step and node. `action(plan)` lists the steps
  and runs nothing; `action(load)` reads the deposited outputs with
  `dw_use`. The log has R's lines, and with `$dw_records_dir` set each
  run keeps R's run folder (`log.txt`, `compare/`, `records/`,
  `run.json` with the same keys, order and formats), copied add-only to
  the shared stores. A plan's problems and a selection it cannot serve
  stop the call before a step runs, in the `[cso_toolkit.dw_run]`
  envelope. From the review of #579 (#581): `steps: []`, `setup: []` and
  `finish: []` are refused, as in R; a `value_cols` or
  `numeric_value_cols` column that one of the two files lacks is left out
  and the rest compared, as in R, where it made the node unverified;
  `action(load)` of several files keeps the plan's order; the plan's
  reader refuses a flow list with an empty item (`[a, , b]`), as R's
  does, and says when a value is on the line below its key; and without
  a UTC clock, `run.json` gives the local time without the `Z` of UTC.
  What differs from R is under "Differences from R" in
  `help dw_run`: a step is a do-file (an R script of a selected node is
  refused, and R refuses a plan that lists a do-file, so a plan serves
  one language); the indicator register is not read, so a code that a
  node's shared steps make needs `sector()`, and `strict` has no effect;
  there is no `quit_on_failure` (a batch Stata exits 0: read
  `r(verdict)`), no `dw_log_output` and no `dw_log_compare` (a node's
  outputs are those its plan entries list); and a `dw_run` inside a step
  is refused. The parity case `run_plan_levels` now runs in R and Stata.
  Tests: `stata/tests/test_dw_run.do`.
- **The Stata suites have one entry point and a history** (Stata). From
  the repository root, `do stata/qa/run_tests.do` runs every
  `stata/tests/test_*.do`, each in a batch Stata of its own, and ends
  with `GATE GREEN` or `GATE RED`; with a suite's name it runs that one,
  with a family's code (`ERR`, `DET`, ...) the suites that hold checks
  of that family, and with `LIST` it prints the suites, what each asks
  and its checks. Every check of a suite now has a name, `FAMILY-NN`, on
  a comment line that says what it asks; the families are the typology
  of the author's other Stata packages (`stata/qa/TESTING_GUIDE.md`). A
  suite with no name, a name twice or an unknown family stops the run,
  and a failed suite is reported with the last name it reached. From the
  review of #576 (#581), so do the numbers of a family not running from
  01 in file order (a skipped number must be in the guide's table of
  retired names), a retired name used again, and a last line of code
  other than `global cert_suite_done 1`, as `sh tools/certify --lint`
  checks; a line that looks like a name and is not one is said, as a
  warning. On macOS the default Stata is the console Stata inside its
  application, and a suite's variables are set with `env`, so a csh
  login shell works too. A full
  run appends one stanza to `stata/qa/test_history.txt`: date, branch,
  commit, the toolkit's version, Stata's, the checks by family, and a
  line per suite, for red runs as well as green. The verdict follows the parity certificate's
  rules (a result file written after the suite, return code 0 and the
  suite's last line reached), and the certificate stays the gate of a
  release. `stata/qa/` also holds `TESTING_GUIDE.md` and
  `test_protocol.md`, the steps for a change and for a release.
- **`dw_compare()` writes a detailed report of the differences** (R,
  Python, Stata). `report = TRUE` (Python `report=True`) adds `report`
  to the result: the counts, the columns that differ, and the changes of
  each numeric column by size. With `unit_col`, a key column such as the
  area, it lists every unit with a changed, added or removed row, with
  the number of rows and the median and largest relative change;
  `base_units` splits the units into two levels, such as countries and
  aggregates, and `group_col` breaks each unit down by a second key
  column, such as the indicator. With `write_report_to` the report is
  written as `<label>_compare.md`. In Stata, `dw_compare, report()`
  writes it, with `unitvar()`, `baseunits()`, `groupvar()`,
  `levelnames()` and `maxlines()`. The three languages write the same
  bytes for the same data (parity case `compare_report`): the file holds
  no date, path or user name, and percentages are rounded by one stated
  rule. Stata's `report()` file used to be a shorter summary with the two
  paths; with `diagnose`, the profile is now written beside the report,
  as `<report>_profile.txt`, and no longer inside it.
- **`dw_run()` keeps the records of every run in a folder of its own**
  (R). When the project profile sets `dw_records_dir` to a folder (a
  relative one is taken from the repository root), a run no longer
  replaces the log of the run before it. It writes into
  `<dw_records_dir>/<sector>/runs/<run>/`, or `<dw_records_dir>/_all/runs/<run>/`
  when it runs more than one sector, where `<run>` is the time the run
  began (UTC), the mode and the user, as in
  `20261226T152937Z_reviewer_alice`. The folder holds `log.txt`, the
  detailed reports of the run's comparisons in `compare/`, the
  `manifest.yml` and `review.yml` of each folder of the working data the
  run writes to, as the run left them, in `records/<folder>/`, and
  `run.json`: who ran what, on which commit, with which verdict, and
  every file of the folder with its SHA-256. A sector that writes into a
  folder of another name keeps that folder's records too. `log_file` still names another file, and
  `FALSE` still writes none; neither makes a folder. A setting that is
  not one folder name stops the call before anything runs. Without the
  setting nothing changes.
- **The records of a producer's run are copied to the shared stores**
  (R). The folder of a producer's finished run is copied to the same path
  under `teamsFolderCanonical`, and under `dwZDrive` when
  `dw_z_available` is `TRUE`. Run folders are only added: a folder that
  a store has is never replaced, and a store that could not be reached
  gets the folders it lacks from the next run that reaches it. The run
  also copies the `manifest.yml` of each folder it writes to, over the
  store's copy. A reviewer's run copies nothing to the stores, as
  `dw_save()` writes nothing there in reviewer mode. `dw_records_mirror <- FALSE` in the profile keeps the
  records in the repository only.
  From the review of #575 and #579 (#581; R and Stata): the manifest goes
  in under another name and is then renamed, so a store never holds half
  of one; a run whose `run.json` a crash cut short is not a finished run
  and is not copied; a copy of a run's folder that another run made
  meanwhile leaves no temporary folder behind; and the plan refuses an
  output that goes up a folder (`..`), a `label` that is a path, and a
  sector named `.` or `..` or with a slash or a backslash in its name,
  each of which put records or reports outside their folder.
- **In reviewer mode `dw_save()` checks the file it wrote against the
  deposit** (R, Python, Stata; new argument `review`, default on; in Stata
  the option `noreview` turns it off). The file in
  the sandbox is compared with the deposited file of the same place: by
  SHA-256, taken from the deposit's provenance record when there is one,
  and by rows (`dw_compare()` on the key columns) when the bytes differ
  and both files are at most 200 MiB. One line says the result: `same`,
  `same rows`, `differs`, `not deposited` or `not checked`. A file with a
  column more or a column less than the deposited one differs, whatever
  its rows. `not checked` says why (#581): the deposit's folder is not on
  this machine, as when its library is not synced (each file then reads
  `not checked`, said whatever the verbosity, not `not deposited`); the
  deposited file has no record and is too large to hash, or cannot be
  read; its record holds no SHA-256 and the file is not there; or, in
  Stata, the file just written could not be hashed, which now writes an
  entry as R and Python do. Stata writes the review file to a temporary
  file and copies it over, so a review file that cannot be replaced keeps
  its entries, with a warning. With
  `dw_records_dir` set, the result is also written into
  `<dw_records_dir>/<folder>/review.yml`, one file per folder of the
  working data and one entry per file, with the name of the producer
  (from the deposit's record) and of the reviewer (the user of the
  session), the two checksums and row counts, and a verdict:
  `reproduces`, `differs` or `incomplete`. The file covers the parts of
  the folder its entries are in (#580): a file's first subfolder, a
  vintage, or `.` for the folder's own files (`covers`). It lists the
  deposited files of those parts that were not rerun (`not_rerun`) and
  the deposit's other parts (`not_covered`), so a review of the latest
  vintage can read `reproduces` and still names the vintages it did not
  review. An entry stays while its file is in the sandbox; one whose file
  is gone (an output renamed or removed) is dropped, and said, and its
  deposited file is listed again under `not_rerun` or `not_covered`.
  The file holds no date and no path, so a rerun with the same result
  leaves it as it was (but for a `.dta`, whose checksum changes with the
  time it holds), and R, Python and Stata write the same bytes (parity
  case `review_file`). The check never stops a save. `review = FALSE`
  leaves it out. Stata reads its settings from `$dw_records_dir`,
  `$dw_review_hash_max` and `$dw_review_compare_max`, and returns the
  status in `r(review)`. The rows of a `.csv`, `.tsv` or `.dta` are
  compared in all three languages (and a `.txt`'s in R and Python): a
  `.dta`'s bytes hold the time it was written.
- **`dw_run()` writes the detailed report of a comparison** (R).
  `report: true` in a `compare:` entry of the run plan, or in a
  per-indicator entry with a `reference`, writes
  `<label>_compare.md`, with the rows that differ in CSV files beside
  it, into the folder `compare` beside the run log, under the output's
  own folder. `unit_col`, `base_units`, `group_col`, `level_names` and
  `max_lines` are the report's settings; `base_units_pattern` gives a
  regular expression in place of the codes, such as `"^[A-Z]{3}$"`.
  `dw_log_compare()` has the same settings, with `report_to` for the
  folder, and its record of a comparison then has `report`, the path of
  the file. The plan is checked before anything runs.
- **`dw_apply_time_window()` keeps the latest row of each series with
  `by`** (R, Python, Stata; #456). With `by = c("INDICATOR", "SEX")`
  (Python `by=["INDICATOR", "SEX"]`, Stata `by(INDICATOR SEX)`), the
  latest year is chosen within each country and each combination of the
  `by` columns, so a table with several indicators or breakdowns keeps
  one row per series. Exemptions and exclusions still apply by country.
  Without `by`, such a table kept each country's single latest row,
  whatever series it belonged to, and nothing said so; the warning above
  now names what is likely to be lost, with an example group. `by`
  cannot name the time column, and a column that is not in the data
  stops with a message in all three languages. Stata returns the
  warning's signals in `r(warnings)`. Use case B's national table now
  holds two indicators and windows them with `by`. Parity cases
  `time_window_by` and `time_window_warnings`.
- **An update lists the calls to the names its release removes** (R,
  Python; #363). Before anything is vendored, `cso_toolkit_update()`
  reads the repository's R and Python code (`.R` and `.py` files and the
  r and python chunks of `.Rmd` and `.qmd` files that git tracks or does
  not ignore, the vendored folder left out) and lists each call to a name
  the target release removes, with file, line, old name and new name: in
  the plan, in the result's `removed_calls` and in the pull-request body.
  Comments and strings are not code, and a name the repository defines
  itself is listed as its own, not flagged. `cso_toolkit_check(quiet =
  FALSE)` lists the same calls for a producer behind its target or the
  latest release. The names come from the target release's
  `conformance/removed_names.json`, so the lists start with v0.20.0.
  Stata's `cso_toolkit_update` does not scan. Parity case
  `removed_names_scan`.

### Changed

- **R's `dw_aggregate_data_v2()` is faster when there are many groups.**
  It computed every method for every group and then kept one; it now
  computes only the method asked for, and only the coverage columns
  asked for, with one base-R call per group. On 3.4 million rows in
  121,200 groups, `method = "total"` with the country counts took 39.9
  seconds and now takes 2.4. The results are the same: 5,120 made-up
  cases (every method, with and without the global row, every
  combination of coverage columns, missing values, factor and grouped
  input) return an object identical to the one before, or stop as
  before. The arguments are unchanged. Python and Stata are not changed.
- **Python's `dw_apply_time_window()` keeps a row whose country is
  missing** (#456). Missing values form a group of their own, as in R
  and Stata; Python dropped them.
- **One rule for a cell of whitespace only** (R, Python, Stata; #320,
  decision D9). `dw_use()` reads a `.csv`, `.tsv` or `.txt` cell of
  whitespace only as missing, quoted or not, in every column: spaces, a
  tab, a no-break space or any other character of Unicode's White_Space
  property, a set each language writes out so that the three agree. A
  number column with such a cell stays a number column. R kept every
  such cell but unquoted spaces, Python kept them all and read a number
  column holding one as text, and Stata kept them in text columns.
  Passing `na.strings` in R, or `na_values`, `keep_default_na`,
  `na_filter`, `dtype` or `converters` in Python, keeps them as the
  reader reads them. Stata's `dw_use` also reads a CSV or TSV as UTF-8,
  as R and Python do; `import delimited` guessed, and in some sessions
  read a no-break space as two Latin-1 characters. Parity case
  `use_whitespace_cell`.
- **One rule for folding strings in `dw_compare()`** (R, Python, Stata;
  #320, decision D9). All three trim every Unicode space from a string
  and read `""`, `"NA"`, `"N/A"`, `"NULL"` and `"."` as one missing
  value, and nothing else. R trimmed only spaces, tabs and line ends;
  Python also read `"nan"` and `"None"` as missing, though `"None"` can
  be a category (a real `NaN` or `None` is still missing). Parity case
  `compare_fold_spaces`.
- **Only a missing reference is a first deposit in `dw_compare()`** (R,
  Python, Stata; #320, decision D9). A reference file that exists but
  cannot be read stops with the envelope: a folder, a zero-byte or
  damaged file and, in R, text that is not UTF-8 (Python cannot read
  such a file). R and Python treated any reference they could not read
  as a first deposit, so a damaged deposit reported every current row as
  added. Stata, which stopped with error 601 on a missing reference,
  compares it as an empty reference with the warning, as R and Python
  do; it stops with error 603 on a folder and with `describe`'s error on
  a file that is not a Stata dataset, on either side. The warning now
  says that no file was found. R's not-found errors from `dw_use()` and
  `dw_stage()` carry the class `cso_toolkit_not_found`. Parity case
  `compare_ref_unreadable`.
- **Questions and reports go through the Issues tab.** The header line
  of each Stata command, which Stata shows with `which`, names
  <https://github.com/unicef-drp/cso-toolkit/issues> instead of a team
  email address. Version numbers and dates are unchanged. The
  maintainer's address in the R, Python and citation metadata is
  corrected.
- **The workflow templates pin every action to a commit SHA**
  (templates; #571, decided 26 December 2026). Each `uses:` in
  `templates/workflows/` named a major tag (`actions/checkout@v4`,
  `r-lib/actions/setup-r@v2`, and so on), which its owner can move to
  other code. Each now names the commit that tag pointed to on
  26 December 2026, with the release in a comment, for example
  `actions/checkout@11d5960… # v4.4.0`; the commented jobs are pinned
  too. What the jobs run is unchanged; updates come only as deliberate
  edits. The toolkit's own workflows in `.github/workflows/` are not
  covered by this decision and keep their tags.

### Removed

- **The old names of renamed functions** (R, Python; #363, decision
  D4): see the migration note. R's help page `?csotoolkit-deprecated`
  is now `?csotoolkit-defunct`, and `dw_regions()` has no page of its
  own. `conformance/removed_names.json` lists the fifteen names, their
  replacements and the release that removed them, and
  `tools/check_names.py` checks that R and Python agree with it. The
  parity case `regions_old_name`, which checked that `dw_regions()`
  returned the rows of `dw_aggregate_groupings()`, is retired.

### Fixed

- **`EXEMPT_PATHS` in the `check-record` workflow matches files in
  subfolders** (templates; #571). The workflow read its patterns
  unquoted with globbing on, so bash first expanded each one against
  the checked-out files. With `docs/handbook/` in the commit,
  `docs/handbook/*` became the names of the files and folders inside
  it, and a changed file one folder further down,
  `docs/handbook/chapters/new.html`, matched none of them: a bot pull
  request that touched it needed a record, and could not merge where
  `check-record` is required. The step now turns globbing off before
  it reads the patterns, so `*` matches across `/`, as the workflow's
  header says. Repositories scaffolded earlier keep the old step:
  copy `.github/workflows/check-record.yml` again, or add `set -f`
  after `set -euo pipefail` in the step "Exempt a pull request that
  only touches EXEMPT_PATHS".
- **The `sidecars` check reads a Stata sidecar's `sha256`**
  (templates; #571). `tools/check.R` required `datasignature` in a
  Stata sidecar (`format` `dw_save.provenance/1`) and never looked at
  its `sha256`, which Stata writes beside it as R and Python do. It
  now checks that `sha256` is a 64-character hex digest whenever the
  key is there. A sidecar without `sha256`, which Stata writes when no
  hasher worked, still passes on `datasignature`, as before.
  Repositories scaffolded earlier keep the old check until
  `tools/check.R` is copied again.
- **`contract-audit` names the Python and Stata files it does not
  read** (templates; #571). The check runs R's `dw_test_scripts()`,
  which reads `.R` files only, and printed PASS over a folder of `.py`,
  `.do` or `.ado` files it had never read. The scaffolders write the
  same `tools/check.R` whichever language runs them, so a Python or
  Stata repository passed the audit unread. Those files are now listed
  in a WARN, with the commands that audit them by hand
  (`cso_toolkit.dw_test_scripts()`, Stata's `dw_test_scripts`); the
  vendored folder is skipped as before. A WARN does not fail the run,
  so a repository that passed still passes. Running the Python and
  Stata auditors from the check is #569.
- **The lintr job runs the local `lint` check, which now runs in an
  unvendored repository** (templates; #571). The job in
  `ci-r-tests.yml` called `lintr::lint_dir()` with its own exclusions
  (`00_functions` written out, not `TOOLKIT_DIR`) and failed on any
  lint, where `sh tools/check --only lint` only warns. It now runs
  `Rscript --no-init-file tools/check.R --only lint`, so CI and the
  local run cannot differ. The check itself stopped with "invalid 'file'
  argument" whenever an excluded folder held nothing lintr would read,
  as `TOOLKIT_DIR` does before any helper is vendored (lintr 3.4.0): it
  now leaves such folders out of the exclusions.
- **The content-hash command is shown exactly** (templates; #571).
  `.checks/README.md` and a comment in `tools/check.R` showed
  `git ls-tree HEAD | grep -v .checks | git mktree`, which drops every
  entry whose name contains "checks" anywhere, `.` matching any
  character. They now show the command the check-record workflow runs,
  `grep -v -P '\t\.checks$'`, and the tab form the pre-push hook uses
  for grep without `-P` (macOS). The chapter "Checks and CI" printed
  the command without `-P`, where grep does not read `\t` as a tab; it
  is corrected too.
- **R's help names the chapter "Checks and CI"** (R; #571). The
  `workflows` argument of `create_research_project()` and
  `create_official_stats_project()` named it by its old title.

## v0.19.4 (2026-12-25)

A patch for `dw_use()`. It refuses the URL of the region release file,
`country_region.csv` of the Country and Region Metadata release, and
names `dw_groupings(ref = )` instead, so that the file is frozen only
after `dw_groupings()` has checked it against its commit. No argument
is added. Code that read that file with `dw_use()` now stops; no
toolkit or DW-Production code did.

### Fixed

- **`dw_use()` refuses the region release file's URL** (R, Python,
  Stata; #552). `country_region.csv` of the Country and Region Metadata
  release is read with `dw_groupings()`, which checks a fetched file
  against its commit before it freezes it. `dw_use()` with the file's
  raw GitHub URL froze it unchecked, at the path `dw_groupings()` reads,
  where a later `dw_groupings()` for an unrecorded commit trusted it.
  Now `dw_use()` stops on that URL in every mode, before the allowlist,
  in any GitHub form (`raw.githubusercontent.com`, or `github.com` with
  `raw` or `blob`), at any ref and in any letter case, and its message
  names `dw_groupings(ref = )` with the URL's commit (Stata:
  `dw_groupings, ref()`). Other files of the repository, and other
  repositories, are not affected. No toolkit or DW-Production code read
  the file with `dw_use()`; the gap would open only once the release
  repository is public. Parity case `use_region_release_url`.

## v0.19.3 (2026-12-25)

A patch for `dw_groupings()`. A release file that R or Python fetch is
checked against the commit that `ref` names before it is frozen; the
examples use `WB_INCOME`, which the default release has; and the help
shows how to pin a release. No argument is added. For a commit whose
SHA-256 the toolkit does not record, a fetch used to freeze the file
unchecked; now it stops when the file is not the commit's, or when
GitHub cannot be asked. For the two releases the toolkit records,
including the default, nothing changes except that the frozen copy's
record gains `git_blob` when GitHub answers.

### Fixed

- **The examples of `dw_groupings()` and `dw_aggregate_groupings()` use
  `WB_INCOME`** (R, Python, Stata). They used `UNICEF_REP_REG_GLOBAL`,
  which the default region release since v0.19.1 (22 December 2026) does
  not have, so with the default release those calls stopped with
  "Unknown grouping(s)". The help pages, the handbook's examples and the
  hint in the error for a `groupings` that is not a character vector now
  name `WB_INCOME`, which every release the function reads has, except
  the release of 28 November 2026. Code that pins the release of 7
  November 2026 can keep `UNICEF_REP_REG_GLOBAL`.
- **`dw_groupings()` checks a fetched region release against its
  commit** (R, Python; #528). A file fetched for a commit whose SHA-256
  the toolkit does not record used to be frozen unchecked, and later
  reads were checked only against the hash written at that fetch. Now a
  fetched file is frozen only when its git blob id, the SHA-1 that names
  the file in the commit's tree, is the one GitHub gives for
  `country_region.csv` at the commit that `ref` names; otherwise the
  call stops and nothing is frozen. The id is written into the
  `.provenance.json` as `git_blob`. GitHub is asked by three routes: the
  API without a token, which answers once the repository is public, the
  GitHub CLI, then a token. While the repository is private, the fetch
  and the check need the same access. When no route gives the id, a release
  whose SHA-256 the toolkit records is still checked against it, and
  any other commit stops, with the ways to give access. No argument is
  added. Reads of a frozen file do not change, and neither does Stata,
  which does not fetch. A new parity case, `region_fetch_commit_check`,
  checks the rules in R and Python; Stata is a registered gap.

### Documentation

- **The help of `dw_groupings()` shows how to pin a release** (R,
  Python, Stata): the call with `ref`, the full commit hash of the
  release of 7 November 2026, and the session setting that pins it for
  every later call (`options(dw.grouping_ref = )` in R,
  `_state.configure(dw_grouping_ref=)` in Python, the global
  `dw_grouping_ref` in Stata). Stata's examples test runs both calls on
  a made-up file frozen at that commit.
- **The handbook lists the region releases there are** (chapter 33;
  #538): each release up to 24 December 2026, oldest first, with the
  commit to pass as `ref`, its tag, and the groupings, groups and
  memberships `dw_groupings()` returns for it, compared with the
  release before.

## v0.19.2 (2026-12-24)

Two options for the indicator register, both in R: the folders the
toolkit reads and writes can sit together in a `_system/` folder, and
`dw_indicator_register(write = TRUE)` can write a comparison table for
each sector. A metadata folder that uses neither gives the same register
and the same generated tables as before, and needs no change.

### Added

- **`dw_indicator_register()`: `register/` and `generated/` can sit in a
  `_system/` folder** (R). A metadata folder that also holds a folder per
  sector can keep what the toolkit reads and writes in one place, so that
  only the sectors' folders are beside it. There is nothing to set: the
  schema is looked for at `register/_schema.yml`, then at
  `_system/register/_schema.yml`, and one in each place stops the call.
  Paths in the schema stay relative to the metadata folder.
  `dw_indicator_register_seed()` and `dw_run()` follow. A register in
  `register/` is read as before.
- **`dw_indicator_register()`: a comparison table for each sector** (R).
  With `compare: "{sector}/compare_with_sources.csv"` under the schema's
  `layout:`, `write = TRUE` also writes one table per sector, with a row
  for each indicator and each published column a field is compared with,
  whatever the result: the register's value, the published one, and whether they agree.
  `downstream_differences.csv` has only the rows that differ, for all
  sectors. Without the key nothing more is written.

## v0.19.1 (2026-12-23)

The toolkit's default region release moves to the one of 22 December
2026. `dw_groupings()` reads it in R, Python and Stata, and a new
parity case checks that the three languages return the same table from
the real release, fetched from GitHub. The new release replaces some
groups, drops others and adds more (158 current groups become 177).
That is the release's one change to what existing code returns: a
project that names a group the new release no longer has must move to
the group that replaces it, or keep the old release, as the migration
note below says. Recording a parity certificate now needs read access
to the private release repository.

### Migration notes

- **Projects that name a region group:** check that each group code
  they use is still in the release of 22 December 2026. If one is not,
  move to the group that replaces it, or keep the release of 7 November
  2026 by pinning its commit, `efc7276f0592ef857caa4b2abd4cea10ff0d8c7f`,
  as the `dw_groupings()` entry under Changed says. In Stata the old
  release also needs its provenance record.

### Added

- **A live parity case for `dw_groupings()`.** Parity case
  `region_map_live` reads the real region release, not a synthetic
  file. R and Python fetch the toolkit's default release from GitHub,
  as `dw_groupings()` does outside reviewer mode; Stata does not fetch,
  so its driver fetches the commit of Stata's own pin, and Stata reads
  it in reviewer mode. All three check the release's SHA-256 and must
  return the same full table, row by row. It is the harness's first
  case that needs the network: recording a certificate now needs read
  access to the private release repository (the parity chapter says
  how). No expected table is committed. If the three languages' pins
  differ, the case fails.

### Changed

- **`dw_groupings()` reads the region release of 22 December 2026 by
  default (PR #526).** R, Python and Stata pin commit `bcb388c` of the
  Country and Region Metadata release in place of the release of
  7 November 2026, and check its SHA-256 on every read; R and Python
  still recognise the old release by its recorded SHA-256. The new
  release changes the groups: some are replaced, some dropped and
  others added (158 current groups become 177), so a group code a
  project uses may no longer exist. Such a project can keep the old
  release by pinning its commit (`options(dw.grouping_ref = ...)` in R,
  `dw_grouping_ref` in Python, `$dw_grouping_ref` in Stata); in Stata
  the old release then needs its provenance record, since Stata records
  only its default release.

## v0.19.0 (2026-12-23)

The register's files can sit where the repository wants them, and
Stata checks its keys as R and Python do. A `layout:` block in the
register's schema gives the paths of the sector masters and the deep
dives, so a repository whose code sits in a folder per sector can keep
each sector's register files in that sector's folder. A register
without it is read and reported as before. It is R only, like the
register. Stata's `dw_save` and `dw_compare` now check their keys with
`dw_isid`: one observation with a missing key is accepted, as in R and
Python. That is the release's one change to what existing code does,
and the migration notes below say what a Stata script must do. The
examples in the source and the templates show the placeholder `jdoe`
where they showed a real login name. The breaking clean-up on the road
to 1.0 moves to v0.20.0.

### Migration notes

- **Stata scripts that save or compare data with a missing key:**
  `dw_save` and `dw_compare` now accept one observation with a missing
  key, as R and Python do (#512). Two with the same missing key are
  still duplicates. A script that counted on Stata stopping at a single
  missing key must now check for it itself, for example with
  `assert !missing(<key>)` before `dw_save`. `idvars(<keys>, missok)`
  is still accepted and changes nothing.
- **Projects that copy the Stata `.ado` files instead of installing the
  package:** `dw_save.ado` and `dw_compare.ado` now call `dw_isid.ado`,
  so copy it with them. Installing the package installs it already.

### Added

- **The register's schema can say where the masters and the deep dives
  are (`layout:`).** By default they are `register/<sector>.yml` and
  `register/<sector>/<CODE>.yml`. A `layout:` block in
  `register/_schema.yml`, with `master:` and `deep_dive:` path templates
  (`{sector}` and `{code}` stand for the sector and the code), puts them
  elsewhere in the metadata folder: a repository whose code sits in a
  folder per sector can mirror it, with `master: "{sector}/register.yml"`
  and `deep_dive: "{sector}/indicators/{code}.yml"`. The schema's own
  path, `reference/` and `generated/` do not move. `dw_indicator_register()`
  and `dw_run()` read the files where the layout says,
  `dw_indicator_register_seed()` writes the deep dives there, and all
  three name the files so in their findings and messages; the seed
  writes the editor's `$schema` line with as many `../` as the file is
  deep. Quote each template: an unquoted `{` starts a YAML map. A
  template must be a relative `.yml` path with `{sector}` once and, for
  a deep dive, `{code}` once, in the file's name and in another part of
  the path than `{sector}`. It must have no character that a file name
  cannot have on every system, and it must not fit `register/_schema.yml`
  or `run_plan.yml`; a deep dive's must not fit a master's path either.
  A template that breaks a rule is a broken schema, which stops the
  call. The names a template fixes, such as `register.yml` or
  `indicators/`, are matched as they are spelled on every file system,
  so the register is the same on Windows, macOS and Linux. A path that
  fits both templates for some sector's name is read as the master, and
  a finding says so. A master whose sector would start with `_` is not
  read, in any layout. Registers without `layout:` are read and
  reported as before.

### Changed

- **Stata's `dw_save` and `dw_compare` check their keys as R and Python do (#512).**
  Both now run `dw_isid` on `idvars()`, as R's and Python's `dw_save()`
  and `dw_compare()` do. One observation with a missing key is accepted
  and, in `dw_compare`, matched with the other side's; two with the same
  missing key are duplicates. Before, they used Stata's own `isid`,
  which stopped on any missing key unless `idvars()` carried `missok`.
  This closes the gap v0.18.0 left for a later release. `dw_save`'s
  refusal is now `dw_isid`'s envelope, which names the file, counts the
  duplicates and lists up to five; `dw_compare` keeps its own messages
  and return codes. `idvars()` still takes `missok` (now a no-op) and
  `sort` after a comma; any other option stops `dw_save` with error 198
  and a message that says so, and writes nothing. `dw_isid`'s message
  no longer puts a space before the first key: `on key (id)`, as R
  writes it. Parity cases `save_isid_missing_key` and
  `compare_missing_key` check all three languages, and example A's
  Stata twin checks its keys with `dw_isid`, as its R and Python twins
  do. The IO chapter, Appendix C and the three help files say so.
- **Examples show a placeholder instead of a real login name (#261).**
  The comment examples in the R, Python and Stata source, the three
  copies of the `cso_project.yml` template, the `members:` example that
  `create_research_project()` writes in all three languages, the help
  for `dw_profile_create()`, two notes in `docs/` and the paths in one R
  test now show `jdoe` where they showed the maintainer's login.
  Projects that vendor the toolkit had copied these lines; projects
  created from now on get the placeholder. What the toolkit records is
  unchanged: sidecars and the manifest still record the login name until
  the settable identity of #261 lands.

## v0.18.0 (2026-12-22)

Comparisons that check their keys, and deep dives seeded from a
reference. `dw_compare()` in R and Python now stops when a `by` column
is missing from either side, or when a key is on more than one row.
Before, it dropped the column or joined the rows many to many, and the
counts were wrong. This is the release's one breaking change, and the
migration notes below say what a script must do.
`dw_indicator_register_seed()` writes a sector's deep dives from a
reference, such as RDM's frozen copy, so that the register's downstream
check starts clean. It is R only, like the register. A CSV reference
that is not UTF-8 now stops the register with the file and line named.
The parity case for blank text cells checks an `NA` cell in all three
languages. DW-Production's pilot re-seeded one sector's deep dives with
the new function. They hold the same values as before, and the sector's
run still reproduces its deposit.

### Migration notes

- **Callers of `dw_compare()` in R and Python:** a `by` column missing
  from either side, or a key on more than one row, now stops the call
  with an error that names the columns or the repeated key (#455).
  Before, a missing column was dropped from the key, and repeated keys
  were joined many to many, so the counts were wrong. A script that
  compares files whose keys may not identify the rows should check them
  first with `dw_isid()`, or add to `by` the columns that tell the rows
  apart. Stata's `dw_compare` refused both already, and
  `dw_log_compare()` already recorded such a comparison as not made.
- **Python's `by` as a string:** `dw_compare(..., by="REF_AREA")` now
  means that one column, as in R. Before, each letter was read as a
  column name, and the call stopped unless one of them was.

### Added

- **`dw_indicator_register_seed()`: a sector's deep dives from a reference
  (R; #500).** It writes `register/<sector>/<CODE>.yml` for each code of
  the sector's master that a reference has, by default RDM's frozen copy
  in `reference/`. It copies the deep-dive fields whose `compare:` names
  that reference, and only those: texts as they are (in double quotes,
  with escapes for line breaks, control characters and the characters YAML
  folds, so `1.10` and `Yes` stay texts and every text reads back the
  same), booleans as true or false, whole numbers in digits, dates as
  `"YYYY-MM-DD"`. A field compared with two columns of the reference is
  copied only when they agree. A text cut
  short (ending in "...") is not copied; a comment marks where it goes. A
  deep dive that exists is kept unless `overwrite = TRUE`. Each file's
  header says that it was seeded, on which day and from which record, and
  that the sector's owners keep it from then on. A value that does not
  read as its field's type stops the call before anything is written. It
  returns what was written, kept and skipped, and each value not copied
  with the reason. After a seed, the register's downstream check finds no
  difference on a value copied. Parity case `indicator_register_seed`;
  Python and Stata follow with the register's ports. The handbook's
  chapter "The indicator register" and `templates/metadata/README.md` say
  how to use it.

### Changed

- **`dw_compare()` stops on a missing or repeated key (R + Python; #455, PR #498).
  Breaking.** Every `by` column must be in both sides, and the keys must
  identify the rows of each side after the folding the comparison
  already does, so `"NA"` and `""` are one key value. One row with an
  empty key is accepted, as `dw_isid()` accepts it. The message names
  the missing columns and both sides' columns, or the side, the number
  of repeated rows and one key with its count. The check is the one
  `dw_log_compare()` ran, moved into `dw_compare()`; `dw_log_compare()`
  still checks first, so a run goes on and records the comparison as
  not made. Parity case `compare_bad_keys` checks all three languages.
  Stata still stops on a single missing key value, which R and Python
  accept; that is left to a later release. The IO chapter, the run chapter and
  Appendix C say so.

### Fixed

- **The parity case for blank text cells checks the `NA` cell too (#478, PR #496).**
  Its note still said Stata reads a cell that is exactly `NA` as the text
  `"NA"`. That has not been true since Stata's `dw_use` 1.4 (#410), and
  the case left the cell out. Its fixture, `blank_text.csv`, now has an
  `NA` row, so one case checks in all three languages that a blank, an
  empty quoted field and an `NA` cell read as missing. No toolkit code
  changes.
- **A CSV reference that is not UTF-8 text names its file and line (R; #503).**
  A reference saved in Latin-1, as a spreadsheet may save it, stopped
  `dw_indicator_register()` and `dw_indicator_register_seed()` with R's
  own "input string ... is invalid UTF-8", which named no file. It now
  stops them with the broken-schema error, like a YAML reference that is
  not UTF-8:
  `` references: `codelist` (reference/codelist.csv): it is not UTF-8 text (line 3); save it as UTF-8 ``.
  A NUL byte counts as not text too. A UTF-8 byte-order mark is still
  read as before.

## v0.17.0 (2026-12-21)

The run, its records and the indicator register, in R. `dw_run()` runs
any part of a repository's pipeline from its run plan, the same way at
every level: the whole of it, a sector, a domain, some indicators or one
indicator. It logs every output and comparison with `dw_log_output()` and
`dw_log_compare()`, and gives a verdict per node and for the run: errors,
differs, unverified or clean. The two log functions are the helpers of
the same names in DW-Production's project profile, moved into the toolkit
with the same arguments and records. `dw_indicator_register()` reads a
sector's indicator metadata from one register and its schema, reports
what is missing, not allowed or out of step with RDM and the codelist,
and writes the generated tables; `dw_run()` reads the register before
anything runs. The three are R only for now: Python and Stata follow
after the DW-Production pilot, which ran `dw_run()` on seven sectors on
20 December and wrote the same 32 files as the project conductor. ILO
fetches no longer warn on every call and keep a version the caller gives,
and a Python fetcher's error no longer prints credentials. The run
summary counts each kind of unverified finding. Every public function
has a parity case again, and a function without one now fails the
checks; a missing Python test dependency fails a full run. The handbook
gains chapters on running the pipeline and on the register, explains how
a run is wired, and is corrected where it had fallen behind the code. No
export is removed or renamed.

### Migration notes

- **Repositories that vendor the toolkit:** nothing is removed or
  renamed. R adds `dw_log.R`, `dw_run.R` and `dw_indicator_register.R`;
  `dw_run.R` needs the other two. Add them to the manifest to use them
  (`vendor = TRUE` in a new project copies none of them). A repository
  that vendors `dw_log.R` can delete its own `dw_log_output()` and
  `dw_log_compare()`. Unlike DW-Production's copy, `dw_log_compare()`
  refuses to compare on missing or duplicated keys (#455).
- **Python's ILO default:** `dw_api_fetch("ilo", ...)` now asks for
  version "1.0" unless the caller gives another; before, no version was
  sent and ILO served its latest. On 20 December 2026 every ILO dataflow
  was at 1.0, so the data is the same (#471).
- **Readers of `dw_run()`'s log:** the run summary's headline changed
  (#476). A script that matched `N UNVERIFIED (missing output / ...)`
  needs `UNVERIFIED: N comparison(s) failed or missing, M output(s) not
  compared`. Verdicts, records and the returned value are unchanged.

### Added

- **`dw_run()`, one function for every level of the pipeline (R; #462, PR #465).**
  It runs any part of a repository's pipeline from its run plan,
  `run_plan.yml`: the whole of it, a sector, a domain of a sector, some
  indicators or one indicator, the same way at each level, in RStudio or
  unattended. The plan lists, per sector and domain, a `setup`, `steps`,
  per-indicator scripts (`indicators`, with `needs`), a `finish` and a
  `compare` block; the template is `templates/metadata/run_plan.yml`.
  Before anything runs, it checks that the project profile is loaded,
  that the checkout has not moved since it was sourced, the plan (missing
  or non-R steps, duplicate names, `needs`, `compare` entries) and that
  the selection can be run (a code made by shared steps needs a node that
  says `selects: indicators`). It logs every per-indicator output and
  every `compare` output itself with `dw_log_output()` and
  `dw_log_compare()`, comparing only the codes a partial run remade, and
  gives a verdict per node and for the run: errors, differs, unverified
  or clean. A node is clean only when every output it logged was compared
  (a per-indicator output counts when its node's assembled file was), so
  a node that logged no output, or an output it did not compare, is
  unverified. A file that is on purpose not compared, such as an input
  or diagnostics table, is logged with `dw_log_output(compare = FALSE)`
  and a `note` that says why: it does not count against its node, and
  the run summary lists it with its note. `on_error = "stop"` (RStudio) raises a failed step's error
  again, `"continue"` (unattended) logs it with its call stack and goes on.
  A run binds its own `log_message()`; whatever way it ends, the
  selection and the log are cleared and the `log_message()` that was there
  before is put back. `action = "plan"` lists what would run;
  `action = "load"` reads the deposited outputs and writes nothing. A run
  of some indicators returns their fresh rows; in producer mode, a code
  made by shared steps is refused, since the filtered steps would write a
  partial file into the deposit. Steps read `dw_run_indicators()`, the
  codes asked for, and `dw_run_scope()`, the run's sector, domains and
  indicators, which outside a run reads `DW_SCOPE_DOMAINS` and
  `DW_SCOPE_INDICATORS` for sector conductors that adopt DW-Production
  #447 first. New handbook chapter: "Running the pipeline with
  `dw_run()`", which "What a run records, and how it ends" moves into.
  DW-Production adopts it after a pilot; `action = "check"` comes in a
  later pull request of #462, and Python and Stata after the pilot.
  With the indicator register (below) next to its plan, `dw_run()` reads
  it before anything runs: each kind of finding warns, a kind the
  schema's `enforcement:` sets to error, or any finding with the new
  `strict = TRUE`, stops the run at the start, and an export counts the
  warnings by kind in its result (`warnings`) and beside its verdict,
  which they do not change. It checks the plan against the register
  (`plan_register`: a code under another sector or domain, an active code
  no node makes, a domain the plan does not have, one output listed by two
  nodes), and finds the node of a code made by shared steps through the
  register, so `dw_run(indicator = "<code>")` needs no sector; in producer
  mode such a code is refused too.
- **`dw_log_output()` and `dw_log_compare()`, the run's records (R; #462, PR #464).**
  A sector conductor calls `dw_log_output()` after a step writes a file,
  and `dw_log_compare()` to compare that file with its canonical
  deposit. Each prints what it found (the file's size and dims; the
  reference, the `dw_compare()` call and the counts of added, removed and
  changed rows) and keeps a record for the run's verdict. Nothing either
  finds stops the run: a missing output, a missing deposit and a
  comparison that cannot be made are printed in a box of `!` rows and
  recorded as unverified, and a difference also warns. Both are the
  helpers of the same names in DW-Production's project profile, moved
  into the toolkit with the same arguments and records, and they keep
  filling the project profile's four globals (`dw_created_files`,
  `dw_compare_log`, `dw_repro_problems`, `dw_output_records`) when the
  project profile has created them, so its project conductor and
  `dw_run_summary()` work unchanged; a repository that vendors this
  version can delete its own copies. Unlike
  the copy it replaces, `dw_log_compare()` refuses to compare on missing
  or duplicated keys; see #455. It also takes `indicators` (and
  `indicator_col`, default `"INDICATOR"`): a run that made only some
  indicators compares their rows only, in both files, so the ones it did
  not make are not reported as removed (DW-Production #447, point 3), and
  the record says how many of the deposit's indicators were compared.
  Python and Stata follow after the DW-Production pilot.
- **`dw_indicator_register()`, the indicator register (R; #462, PR #466).** One
  home for each indicator's metadata in a consumer repository's metadata
  folder: a master per sector (`register/<sector>.yml`: its owners, its
  indicators and how DW makes each one), an optional deep dive per
  indicator (`register/<sector>/<CODE>.yml`: its reference metadata, how
  it reports on results and its flags) and a schema
  (`register/_schema.yml`) that says which file each field lives in, its
  type, whether it is required, its allowed values and the published
  copy it is compared with. `dw_indicator_register()` merges each
  master's defaults field by field (a `~` never erases one), reads every
  value with the schema's type, so `1.10`, `2.2`, `012` and `Yes` stay as
  written, and returns one row per indicator with its findings by kind:
  files that do not parse or put a field in the wrong place, required
  fields not set, values not allowed, codes on which the register and
  the codelist or pending list disagree, fields that differ from RDM or
  the codelist (and published texts cut short), and generated tables out
  of date. Every finding warns; the schema's `enforcement:` or
  `strict = TRUE` makes a kind stop, and a broken schema always stops.
  `domain` is required in a sector that the run plan next to the register
  gives domains (else, where one of the sector's indicators has one).
  With `write = TRUE` it writes `generated/indicator_register.csv`,
  `metadata_completeness.csv`, `downstream_differences.csv` (the list
  each sector's database manager and unit chief bring RDM up to date
  from) and `register.schema.json` (field hints in the editor), UTF-8 and
  LF, the same bytes every time. `templates/metadata/` holds a schema
  with every field, an example master and deep dive, and a README for
  the owners; a new handbook chapter, "The indicator register", explains
  it. Python and Stata follow after the DW-Production pilot.
- **The handbook explains how a run is wired (PR #461).** A new section of
  "Profiles and the mode switch", "Wiring the run: the profile and the
  conductors", describes the four layers of a multi-sector repository
  (project profile, project conductor, sector conductor, step scripts),
  with DW-Production's `run_DW-Production.R` as the reference project
  conductor. It covers how a run starts and the stale-profile check, how
  a commented-out line turns a sector off, how `run_r()` keeps the run's
  records whole when a step script sources the profile again, what is
  lost when a sector conductor runs on its own (as `make run-sector`
  does), the run's records, and the four verdicts
  and the exit status. "Reading the console" gives the meaning of each
  icon the project conductor prints in RStudio,
  the text markers (`[i]`, `[*]`, `[OK]`, `[!]`, `[X]`) the toolkit
  prints in all three languages, and why Python and Stata code should
  use the markers: on Windows, Python stops with `UnicodeEncodeError`
  when it prints an icon to a file or a pipe.

### Changed

- **A missing Python test dependency fails a full run (#474, PR #490).** Three
  test files skipped themselves when `requests` or `yaml` was missing, so
  a "full" local run could pass while CI failed (it let a test through in
  #473). They now call `require_test_dep()`, which still skips in a plain
  run but fails, naming the package to install, when `CSO_STRICT_DEPS=1`.
  CI's Python jobs and `sh tools/check --full` set it. "Contributing" now
  gives the install line for the test dependencies.

- **A public function with no parity case now fails the checks (PR #488).** Each
  public function must have, in each language that has it, a case that
  checks it or a gap that a case registers. `sh tools/docs-tables`, and so
  `sh tools/check`, now stops while one has neither, and names it. The
  function table can no longer show a cell reading **none**. This holds
  the parity gate of #447 on every commit.

- **The parity certificate runs Stata out of sight on Windows (PR #451).** Batch
  Stata opens a window, and each `shell` it runs (the hasher, the clock,
  git) flashes a console window, so a certificate run kept taking the
  screen. `tools/certify` now starts the Stata driver and the suites on a
  desktop of their own, at below-normal priority; their child processes,
  a suite's child Stata included, run there too. Exit codes, logs and
  timeouts are unchanged; if the desktop cannot be made, Stata runs as
  before, and `CSO_CERT_VISIBLE=1` turns the change off. No change on
  macOS or Linux, or for R and Python.
- **The aggregation chapter follows the order of the work (PR #457).** It takes
  the functions in the order a script calls them: the time window, the
  denominators and the map of groups, the core aggregator,
  `dw_aggregate_groupings` (now a section of its own, with an arguments
  table), then the footnote. `dw_nestweight` moves to a section of its
  own as a survey-stage helper. A new section covers `dw_aggregate_data`,
  the first aggregator, which the chapter had never mentioned: its
  default method is the unweighted mean. It also covers the old names.

### Fixed

- **Three functions added in v0.16.0 had no parity case (#447, PR #488).**
  Stata's `dw_api_fetch`, and `dw_require_no_api` in R and Python, were
  checked by no case, because the case `reviewer_refuses_api` still said
  "Stata has no dw_api_fetch" and ran a different function in Stata. It
  now runs `dw_api_fetch` in all three languages, and a new case,
  `reviewer_guard_refuses`, runs `dw_require_no_api` in all three: it
  stops a reviewer session and lets a producer session go on. Also, the
  reason `dw_run(action = "check")` gives for not being available no
  longer says it "comes with the indicator register", which has merged.

- **The handbook is corrected where it had fallen behind, ahead of the
  road to 1.0 (#447, PR #484).** The first step of the plan in
  `docs/road-to-1.0-plan-2026-12-20.md`:
  - ten example lines in three chapters showed a real login name; they
    now show `jdoe`;
  - "Running the pipeline" and "Profiles and the mode switch" said the
    `dw_run()` pilot was still to come, on two sectors; it ran on
    20 December 2026 on seven, and `dw_run()` wrote the same 32 files as
    the project conductor;
  - "Versioning and releases" quoted a plan for `dw_publish()` from
    v0.4.0 and named only the R stub; it now cites #15 and says the stub
    is in all three languages;
  - "Profiles and the mode switch" said "run driver" and "sector
    drivers" where the same chapter defines the sector conductor;
  - the introduction pointed to Part III for the families' chapters,
    which are in Part II, and left two chapters out of Part III;
  - "The indicator register" said the run does not use the register
    yet; it does;
  - "Vendoring and updates" left `dw_run.R` out of the files that need
    other files.

  Also: each entry in this section and the two above now names its pull
  request beside its issue, as "Versioning and releases" asks, and the
  Stata field check's README no longer says "before the next release".
- **`dw_run()`'s run summary could say "0 UNVERIFIED" above "3 output(s)
  ... UNVERIFIED" (R; #476, PR #481).** The headline counted only comparisons
  that failed or were missing, while the lines that close the log also
  call unverified an output that was logged but not compared, and a node
  with no output or no comparison. The headline now counts each kind:
  `...; UNVERIFIED: 0 comparison(s) failed or missing, 3 output(s) not
  compared`, and names the nodes' count when there is one. The closing
  lines repeat the same numbers. A log reader that matched the old
  headline text (`N UNVERIFIED (missing output / ...)`) needs the new
  one; verdicts, records and the returned value are unchanged.
- **ILO fetches warned on every call, and lost a version the caller
  gave (Python and R; #471, PR #473).** In Python, `dw_api_fetch("ilo", ...)`
  passed the version "1.0" on separately, which `sdmx1` cannot send. So
  the warning of #240 came on every call with a short `flowRef`, no
  version was sent (ILO served its latest), and a caller's own `version`
  was replaced by "1.0". In R, a caller's `version` stopped the call
  with R's own error, `formal argument "version" matched by multiple
  actual arguments`. Both languages now ask ILO for "1.0" unless the
  caller gives another version, and send the caller's. Python puts it in
  `flowRef` (`"ILO,<flow>,<version>"`), since the agency is always ILO,
  and nothing warns. Python's default request thus moves from ILO's
  latest to "1.0"; on 20 Dec 2026 every ILO dataflow was at 1.0, so the
  data is the same.
- **A fetcher's error printed credentials (Python; #472, PR #473).** When a
  fetcher raised `TypeError` or `KeyError`, the `RuntimeError` from
  `dw_api_fetch` listed the fetch arguments as given, so a `token`,
  `headers` or `api_key` showed in full. The message now redacts them,
  as the provenance sidecar does.
- **The handbook no longer says Stata lacks commands it has (PR #463).** Prose
  written before Stata gained most of its commands (13–14 Dec) still said
  "Stata has no `dw_isid`", "no fetcher", "no sidecar reader", "R and
  Python only" and the like, in Appendices A–C, a dozen chapters, the
  introduction and the worked-example script headers. Those sentences are
  corrected, or deleted where the generated badges and tables already say
  which languages have a function (the handbook's rule against coverage
  in prose): the Languages table of the worked examples goes, and so does
  the introduction's list of gaps. Behaviour differences that remain are
  stated: Stata's `dw_save` refuses a missing key value where `dw_isid`
  accepts one (unless `idvars()` carries `missok`), R and Python cache `github_raw`, `http`, `json_get` and
  `wb_indicators` as `.rds`/`.pkl`, which Stata cannot read (also in the
  generated API table's footer), and Stata's `dw_merge` keeps the value
  in memory for a shared non-key column.
- **The aggregation chapter's time-window example could drop
  indicators (PR #457).** `dw_apply_time_window` keeps one row per country in
  total, so on a table with several indicators or breakdowns it keeps
  only the latest of them. The chapter now says so, and its example
  windows one indicator at a time; a `by` argument is proposed in #456.
  The chapter also no longer says that the function drops any column of
  yours whose name starts with `.` or `_`, which ended with d2cd2bc. Its
  footnote example now picks the group by its code rather than taking
  the first row.
- **Two appendix sentences about old names were garbled by the rename (PR #459).**
  The function reference ("`dw_aggregate_data_v2` and
  `dw_aggregate_data_v2`") and the coverage matrix ("`dw_aggregate_data`
  is also reachable as `dw_aggregate_data`") still described the two
  names of v0.15.0 and earlier, with both rewritten into the new one.
  They now say what holds since v0.16.0: the old names run the renamed
  function, warn once a session and are left out of the tables.

- **What each R file needs is listed and tested (PR #452).** Every R file calls
  internals in `dw_io.R` and `zzz.R`, and three call functions in other
  files. [`r/R/README.md`](r/R/README.md#what-each-file-needs) now lists
  each file's needs, and the vendoring chapter says the same. A new test
  sources each file into a clean R session with only the files its row
  lists and makes one call with synthetic data. It replaces the test of
  #446 that sourced each file alone and called each old name with no
  arguments, which stopped on the missing argument before reaching the
  function; a narrower test now checks only what #446 added, that an old
  name's warning works from its own file. The v0.16.0 entry for #446 is
  corrected: it said the old names run without `dw_io.R`; only their
  warning does.
- **Part V of the handbook said the microdata archive needs no sidecar,
  and lagged the December governance amendments (PR #479).** Chapters 51 to 53,
  Appendix B and the glossary said datalib records provenance only in
  folder names and has no sidecar to document. The draft Standard for
  promoted vintages (v0.5, not ratified) in `unicef-drp/datalib-unicef`
  proposes one: each file's SHA-256 in a `<file>.provenance.json`
  sidecar and in a version-controlled manifest, re-checked on a schedule
  (rules I1 and I3). The chapters now say that the folder name records
  where a file came from, that contract v1 writes no sidecar, and what
  the Standard proposes. Chapter 51 follows the amended governance
  proposal: gate check 2 covers every vintage promoted, stock or flow;
  the Standards Board alone ratifies the standard; and the flow row, the
  Open-internal tier, the retirement of staging copies and open decision
  3 match its text. It also gains the hold the Standard proposes (rule
  A4). A master vintage is a release as received, not cleaned data, and
  chapter 53 no longer says the values in `Data/Original/` are what
  loads.
- **Part V and Appendices A, C and D described datalib as of v0.7.0;
  they now follow v0.9.33.** The vendored excerpts in
  `book/includes/datalib/` (the folder grammar, the error taxonomy, the
  public surface and the collection registry) are copied again from the
  v0.9.33 release of `unicef-drp/datalib-unicef`, and the version notes
  of chapters 51 to 53 name that release. Statements that no longer
  held, or never did, are corrected. The contract pins nine shared
  semantics, not seven, and the grammar chapter says where the three
  languages still differ. The thirteen functions share their names, but
  not yet all their arguments or return types (`config/surface.yml`).
  A Stata exit code is only a hint, since three codes cover five
  errors. Keys are checked only when two or more modules are merged,
  and a key failure is an invalid-input error. `datalib_create`
  previews by default, and `datalib_browse` keeps no state. The
  conformance suite has four case files, run in CI for R and Python and
  by hand for Stata before a release. The examples are fixed too: the R
  and Python vintage listings show what the functions return,
  `datalib_adaptations` takes no collection, the Stata resolve and load
  examples call `datalib_resolve` and `datalib_load`, and
  `datalib_catalog` gets the `clear` it requires. Chapter 51, the
  ecosystem chapter and the architecture chapter now say where datalib
  looks for its `datalib:` key: in `~/.config/user_config.yml` first,
  then in `~/.config/datalib_config.yml`. The last two said it read
  only its own file.

## v0.16.0 (2026-12-14)

Stata reaches parity with R and Python. It goes from eight public
commands at v0.15.0 to fifty, and every current R and Python function now
has a Stata command of the same name, with the same results and refusals;
only deprecated names have no Stata copy. New in Stata: the paths, keys and
session switches; aggregation and the map of country groups, weighted by
the World Bank population; the API caches, `dw_api_fetch` (CSV and GitHub
sources), `dw_pop` and the `dw_publish` dry run; run-level provenance,
deposit checks and reviewer staging; switching the collaboration model;
the vendoring commands, including `cso_toolkit_update`; profiles, the data
report and the contract auditor; and the project and sector-script
scaffolders. Stata's `dw_save` writes CSV and TSV, gzipped or not, with the
bytes R and Python write, and `net install` installs the commands. The
parity certificate checks 58 cases across the three languages, with no
divergence. Python gains `dw_groupings()`, `dw_aggregate_groupings()`,
`dw_publish()` (dry run) and `dw_verbosity()`, and R and Python gain
`dw_mkdir()`, `dw_map_drive()` and `cso_toolkit_update()`. Every exported
name now follows one scheme (#363): twelve functions are renamed, and their
fourteen old names still work with a warning, also when a file or module
is used on its own. Seven worked examples run in every language. The
README lists every public function and shows unicefData and datalib, the
two UNICEF-supported packages, as tools for provenance and dissemination.
Fixes include Stata `NA` cells, four verbosity defaults, R's mirror
messages and the contract audit of a new project (#410-#413). The field
check of the Stata helpers on a sector laptop (#334) is still to be done.
MINOR: no function is removed, but old names warn, four defaults change,
and Stata's `dw_save` and `dw_use` change behaviour (see the Migration
notes).

### Migration notes

- **Renamed functions (R and Python):** rename the calls listed under
  Changed to their `dw_` names. The old names still work, warn once a
  session, and will be removed in a later minor release.
- **Stata `dw_save`:** add `overwrite` to a `dw_save` that re-runs over
  its own output outside reviewer mode; without it, a producer write over
  an existing file now stops with error 602 (#320).
- **Stata `dw_use`:** a CSV header keeps its case (`REF_AREA`, not
  `ref_area`); pass `case(lower)` where a script relies on lower-case
  names. A CSV or TSV cell that is exactly `NA` is now missing, not the
  text `"NA"` (#410).
- **`verbose` defaults:** `dw_profile_review()` and `dw_test_scripts()`
  (R and Python) and Python's `dw_pop()` and `dw_nestweight()` follow
  `dw_verbosity()` when `verbose` is left out (#411). Pass
  `verbose = TRUE` to keep the old output in a quiet session.
- **Projects made before this release:** take the new
  `tools/check.R` and `tests/testthat/test-project.R` templates to clear
  R's contract-audit findings on them (#413).

### Added

- **Eight Stata commands: the paths, keys and session helpers of R and
  Python.** `dw_root`, `dw_resolve_path`, `dw_is_canonical`,
  `dw_verify_z`, `dw_isid`, `dw_merge`, `dw_verbosity` and
  `dw_toolkit_version` behave as the functions of the same names: the same
  results, refusals with the error envelope, and Stata's stored results in
  place of return values. `dw_isid` counts missing keys as R and Python do
  (one is accepted, two are duplicates), unlike Stata's `isid`. `dw_merge`
  is a left join that keeps the order of the data in memory and warns,
  instead of stopping as `merge` does, when a side's duplicates contradict
  `m:1`, `1:1`, `1:m` or `m:m`. `dw_verbosity` sets `$dw_verbose` and
  `$dw_debug`, and `dw_save` and `dw_use` follow them. Each has a help file
  with examples that `test_examples.do` runs, and `test_stata_core.do`
  covers the edges. The parity cases `root_resolve_paths`,
  `canonical_paths`, `verify_z_mirror`, `isid_keys`, `merge_cardinality`,
  `verbosity_options` and `toolkit_version_stamp` now run in Stata.
- **Stata's `dw_save` writes CSV and TSV, gzipped or not, and `dw_use`
  reads them.** A filename ending in `.csv`, `.tsv`, `.csv.gz` or
  `.tsv.gz` is written as text with the bytes R and Python write: LF line
  endings on every system (Stata's `export delimited` writes CR LF on
  Windows), a field quoted only when it needs it, numbers to 15
  significant digits, and a gzip header with no time or name, so two saves
  of the same data are the same bytes. Gzip needs Java (Stata 17 or
  later). The parity case `save_line_endings` now runs in Stata.
- **`net install` for the Stata commands.**
  `stata/cso_toolkit.pkg` and `stata/stata.toc` let
  `net install cso_toolkit, from(...)` copy every command, from a release
  tag or a local folder. Vendoring stays the production model: a
  `net install`ed copy lives outside the project. `tools/check_names.py`
  fails when the `.pkg` misses a file or a command has no help file, and
  `tools/check_versions.py` checks the `.pkg`'s version and date.
- **Seven Stata commands for aggregation and the map of country
  groups.** `dw_aggregate_data_v2`, `dw_aggregate_data`,
  `dw_apply_time_window`, `dw_generate_agg_footnote`, `dw_nestweight`,
  `dw_groupings` and `dw_aggregate_groupings` give the results of the R
  and Python functions of the same names, with the same refusals and
  warnings. Like `collapse`, the aggregators replace the data in memory,
  and every command leaves the data as they were on error. The footnote
  rounds half to even, as R and Python do. `dw_aggregate_groupings`
  weights by the World Bank population by default (`weight(population)`),
  read from the cache with `dw_pop` as R and Python do: merged on
  `REF_AREA` and `TIME_PERIOD` when the data have `TIME_PERIOD`, with the
  country's latest year where the cache has no figure for that year; a
  missing cache stops with 601. `dw_groupings` reads the frozen release file a producer fetched with R
  or Python: it checks the file's SHA-256 and never fetches. The parity
  cases `time_window_latest`, `agg_footnote`, `aggregate_v1`,
  `aggregate_total`, `aggregate_weighted_mean`, `nestweight_redistribute`,
  `region_map` and `regions_append` now run in Stata. `regions_append`
  agrees in all three languages; its check of a `data` that is not a data
  frame is the new case `regions_not_a_frame`, run in R and Python, as a
  Stata command works on the data in memory. `test_stata_aggregation.do` runs the
  options table of the aggregation fixtures and the edge cases.

  runs them.** Every exported R function has a runnable `@examples`
  section, every public Python function an `Examples` section in its
  docstring, and every Stata help file an Examples section.
  `test-examples.R`, `python/tests/test_examples.py` (doctest) and
  `stata/tests/test_examples.do` run them offline in a temporary folder
  and fail for a function without one. Calls that need the network, the
  Z: drive or a canonical root stay in the help, marked as not run. The
  testing chapter explains the rules.
- **Seven worked examples, tested in every language, and a handbook
  chapter that shows them.** `examples/` holds seven everyday tasks done
  end to end with the toolkit: produce an indicator file, regional and
  global aggregates, review someone's run, start a project, work with
  several producers, keep the vendored toolkit current, and describe and
  publish outputs. Each has the same script in R and Python, and in Stata
  for the first, third and fifth, all offline, reading made-up files from
  the new `conformance/fixtures/use_cases/`. Each folder's `expected.csv`
  holds what every version must find, and `test_use_cases.py`,
  `test-use_cases.R` and `stata/tests/test_use_cases.do` check it. The R
  and Python tests also fail when an exported function is in no use case.
  The new chapter "Worked examples" shows the scripts side by side; its
  code is generated from them by `sh tools/docs-tables`. The Python
  workflow now fetches the release tags, which the vendoring example
  reads.
- **`dw_groupings()` and `dw_aggregate_groupings()` in Python (#339).**
  They read the same pinned region release as R, check its SHA-256,
  fill the same three derived groups and return the same columns;
  `dw_aggregate_groupings()` weights by a column or by the cached World
  Bank population, as R does. `_state.configure(dw_grouping_ref=...)`
  sets the release for a session, like R's `dw.grouping_ref` option.
  Refusals carry the error envelope (`TypeError` for a `data` that is
  not a frame, `PermissionError` for a fetch in reviewer mode,
  `ValueError` otherwise). The deprecated name `dw_regions()` stays in
  R only. The parity cases `region_map` and `regions_append` run in all
  three languages; the new case `regions_old_name` checks `dw_regions()` in
  R.
- **`dw_publish()` in Python, dry run only, as in R.** It checks the
  file and the `indicator`, `vintage` and `sector` it is published
  under, and returns the submission it would send (`status` `"dry_run"`,
  the payload with the file's `sha256`, size, UTC build time, user and
  toolkit version) without contacting any endpoint. Reviewer mode,
  missing or empty arguments, a missing file or a folder, an endpoint
  other than `"helix"` and `dry_run=False` are refused with the error
  envelope. The parity case `publish_dry_run` now runs in R and Python.
- **`dw_mkdir()` and `dw_map_drive()` in R and Python.** Both were Stata
  commands. `dw_mkdir(parent, newfolders)` creates every missing folder
  under an existing parent, accepts `/` or `\`, does nothing the second
  time, and refuses a missing parent with the error envelope, creating
  nothing (`dir.create(recursive = TRUE)` and `os.makedirs` would create
  a mistyped parent too). `dw_map_drive()` maps the network drive with
  `net use` on Windows, from `letter` and `unc` or from `dwZDrive` and
  `dwZDriveUNC` in `user_config.yml` (the user's block, then the top
  level), with `persistent`, `force`, `dryrun` and `discover` as in
  Stata; it returns `status`, `letter` and `unc`. Off Windows it refuses
  with the envelope. The parity cases `mkdir_nested` and
  `map_drive_dryrun` now run in all three languages: R's two gaps and
  two of Python's are closed.
- **`dw_verbosity()` in Python.** The session switch for progress and
  troubleshooting messages, as in R: `dw_verbosity(verbose=, debug=)`
  stores it in `_state.dw_verbose` and `_state.dw_debug` (new
  `configure()` keys) and returns the effective settings, where debug
  implies verbose. `dw_read_provenance`, `dw_provenance_diff`,
  `dw_fetch_inputs` and `dw_check_deposit` follow it when their
  `verbose` or `debug` is left at `None`; before, `None` always meant
  on for `verbose` and off for `debug`, which is still what an unset
  switch gives. The call also sets the `cso_toolkit` logger's level
  (`DEBUG`, `INFO` or `WARNING`). The parity case `verbosity_options`
  now runs in Python; its `returns_invisibly` check, which only R can
  make, moved to R's unit test. Python's gaps fall from six to five.
- **`dw_groupings()` returns each country's name (R, Python and Stata).** A new
  column, `REF_AREA_NAME`, after `REF_AREA`, holds the country's name
  in the release's `unicef_country_name`: one name per ISO3 code, the
  same on every row of the country and on the derived rows, whatever
  `groupings` asks for. The name each source gives a country
  (`native_country_name`) is not used, because sources name some
  countries differently. A code without a UNICEF name has `""` (16
  codes in the default release); no other name is put in its place. A
  release that gives a code two UNICEF names gets a warning, and the
  first name in byte order. `dw_groupings()` now also refuses a release
  file without the `unicef_country_name` column; the default release
  has it. Code that checks the exact column list of `dw_groupings()`,
  or selects its columns by position, sees one more column.
  `dw_aggregate_groupings()` does not change. The parity case
  `region_map` checks the names.
- `cso_toolkit_update(target_version)`, in R and Python: the whole update
  of a repository that vendors the toolkit, from a new branch to the
  commit (#372). It prints the release notes and a plan, makes the branch
  `chore/vendor-cso-toolkit-<tag>`, deletes the files the release drops
  (only those `pulled_version` shipped and nobody edited since; the rest
  are kept and listed), adds the files you name
  in `add`, pulls with `confirm = FALSE`, checks every vendored file and
  the `files:` block against the tag, runs `tools/check` or your
  `test_command`, and commits `Update cso-toolkit <from> -> <to>`. It
  never pushes: it prints the `git push` and `gh pr create` commands and
  writes the pull-request body to the repository's git folder. A file
  new in the release is taken only when named in `add`. `dry_run = TRUE`
  shows the plan and what would stop it. Stata has it too, with the
  other vendoring commands (below). `cso_toolkit_pull()` and `cso_toolkit_sync()` now
  name it in their closing "next:" message.
- **Stata: run-level provenance and the compare profile.** Stata gains
  `dw_provenance_read` and `dw_provenance_diff`, which give the same five
  statuses as R and Python (`reproduced`, `output_changed`,
  `inputs_changed`, `first_run`, `no_input_record`) from the `dw_save`
  sidecars, read in Mata without Python. `dw_save` gains `inputs()`, which
  records the input files and their SHA-256 as `metadata.inputs`, the
  record R and Python write; `dw_provenance_read, saving()` keeps the
  previous sidecar for the next comparison. `dw_compare` gains
  `diagnose`, `numericvars()` and `top()`: the profile R's
  `dw_profile_diff()` gives (the columns that differ, the drift of the
  numeric columns, the key values most affected), printed, added to
  `report()` and returned in `r(diag_*)`; `dw_profile_diff` runs it. The
  parity cases `provenance_diff_status` and `compare_diagnose` now run in
  Stata. The internal JSON reader returns an array's length. Additive:
  no default changes.
- **Stata: inputs kept in the deposit, and reviewer staging.** Stata gains
  `dw_fetch_inputs` and `dw_check_deposit`, which give the manifest and the
  per-file report R and Python give (`match`, `differs`, `missing`,
  `no access`), in `r()` and, with `frame()`, as a frame;
  `dw_fetch_inputs`' `r(inputs)` feeds `dw_save, inputs()`. Stata also
  gains `dw_stage`: a reviewer stages a canonical input into the sandbox,
  with the `.staged.json` sidecar R and Python write, so a file staged in
  one language verifies in the others; a canonical or Z: target stops
  before any I/O. The parity cases `deposit_fetch_inputs`,
  `stage_lifecycle` and `stage_canonical_target` now run in Stata, and the
  help-file examples of the Stata commands for provenance, deposits and
  staging run in `test_examples.do`. Additive.
- **Stata: `dw_set_collaboration`.** Stata can now switch a project
  between single- and multi-producer: it writes the `cso_project.yml`
  bytes R and Python write and adds the same `baseline` object to the
  existing provenance sidecars, once each, keeping every other byte. It is
  refused in reviewer mode. The parity case `collab_project_file` now runs
  in Stata; `certify` starts the Stata driver with `USERNAME=certify`, the
  user the R and Python drivers set for that case. Additive.
- **Stata: cached API fetches and `dw_pop`.** Stata gains
  `dw_api_cached`, which reads `_apis/<api>/<cache_key>.<ext>` under
  `$teamsRawDataCanonical` with `dw_use` in any mode, and
  `dw_api_inventory`, which lists the cache files with the columns R and
  Python give (`api`, `cache_key`, `ext`, `size_bytes`, `mtime`,
  `fetched_at`). `dw_pop` gives population by country and year from the
  cached World Bank fetch, with the same filters and the same dropped rows
  as R and Python; Stata reads the cache only and never fetches. The parity
  cases `api_cached_read`, `api_inventory` and `pop_from_cache` now run in
  Stata. Additive.
- **Stata: `dw_api_fetch`, the URL freeze and `dw_publish`.** Stata's
  `dw_api_fetch` keeps the cache and the mode contract of R and Python:
  the sandbox cache, then the canonical one (any source's CSV cache
  reads), and the `[cso_toolkit.dw_api]` refusal on a miss or a refresh
  outside a producer session. It fetches the `csv` and `github_raw`
  sources itself with Stata's `copy` and writes them with `dw_save` and
  the same metadata keys; the other sources stop with 198 and are fetched
  with R or Python. `dw_use` now reads an `http(s)` URL through the
  remote-URL freeze, as R and Python do: allowlisted URLs only
  (`$dw_url_allowlist`; `dw_default_unicef_allowlist, set` gives the two
  unicef-drp patterns), a frozen copy read as is, one download by a
  producer with the provenance sidecar R and Python write, never a
  download by a reviewer. `dw_publish` is the Helix dry run: the same
  checks in the same order and the payload in `r()`; `live` stops until
  live submission lands (#15). The parity cases `publish_dry_run` and
  `unicef_allowlist` now run in Stata. Additive.
- **Stata: the vendoring commands.** Stata gains `cso_toolkit_check`,
  `cso_toolkit_diff`, `cso_toolkit_pull`, `cso_toolkit_sync` and
  `cso_toolkit_update`, with the statuses, actions, written bytes,
  re-pinned manifest, release notes, commit and refusals of R and Python;
  the results are in `r()`. They manage the same vendored R and Python
  helpers and read the release from a local clone (`toolkitsource()`, or
  `CSO_TOOLKIT_ROOT`); the latest tag is read with `git ls-remote`. They
  are never interactive, as `Rscript` is not: a pull that would write
  needs `noconfirm`. A Stata `.ado` copy is still updated by hand. The
  parity cases `version_compare`, `vendor_check_target`,
  `vendor_package_folder`, `vendor_update_path` and
  `vendor_update_command` now run in Stata. Additive.
- **Stata: profiles, the data report and the contract auditor.** Stata
  gains `dw_profile_create`, which writes `profile_<repo>.do` (the user,
  the seed, `dw_load_config`, the reviewer no-API notice,
  `dw_collaboration` and the sentinel), and `dw_profile_review`, which
  runs the ten checks of R and Python on a profile do-file and returns
  the verdicts in `r()`. `dw_generate_markdown_report` and
  `dw_process_all_csv_files` write the same Markdown report as R and
  Python. `dw_test_scripts` audits `.do` and `.ado` files for direct
  `use`, `save`, `import`/`export delimited`, Excel, `yaml`, `copy` from
  a URL, `sdmxuse`, `wbopendata` and shell downloads, with the rule ids
  and families of R and Python, a `// cso-allow:` escape hatch, custom
  rules and `erroronviolation`; results in `r()`, or as data with
  `clear`. The parity cases `review_profile_checks`, `markdown_report`,
  `markdown_report_noise` and `script_rules` now run in Stata. Additive.
- **Stata: starting a repository and sector scripts.** Stata gains
  `create_research_project` and `create_official_stats_project`, which
  write the files R and Python write, with the same statuses (`written`,
  `overwritten`, `unchanged`), the same refusals before anything is
  written, the same vendored helpers and manifest, the opt-in workflows
  and `git init` with `develop` and the hook path. The templates are read
  from a cso-toolkit clone (the one whose `stata/src` is on the adopath,
  else `toolkitsource()` or `CSO_TOOLKIT_ROOT`), as `net install` cannot
  carry them. Stata also gains `dw_create_sector_script` and
  `create_dw_sector_script`, which write a sector run script as a do-file,
  `00_run_<code>.do`, where R writes `.R` and Python `.py`: the profile
  check, logging, the run time and a `capture noisily` block that sets
  `$errorOccurred`. R's older name `create_sector_script` has no Stata
  copy. The parity cases `project_scaffold`, `project_scaffold_guards` and
  `sector_scripts` now run in Stata. Additive.

### Changed

- **Function names follow one scheme (#363); the old names still work.**
  Every exported function starts with `dw_` (toolkit maintenance with
  `cso_toolkit_`), and a family of functions puts the family first. In R
  and Python:

  | Old name | New name |
  |---|---|
  | `aggregate_data()`, `aggregate_data_v2()`, `apply_time_window()`, `generate_agg_footnote()` | `dw_aggregate_data()`, `dw_aggregate_data_v2()`, `dw_apply_time_window()`, `dw_generate_agg_footnote()` |
  | `generate_markdown_report()`, `process_all_csv_files()` | `dw_generate_markdown_report()`, `dw_process_all_csv_files()` |
  | `create_sector_script()`, `test_scripts()` | `dw_create_sector_script()`, `dw_test_scripts()` |
  | `create_profile()` and `dw_create_profile()` | `dw_profile_create()` |
  | `review_profile()` and `dw_review_profile()` | `dw_profile_review()` |
  | `dw_diff_profile()` | `dw_profile_diff()` |
  | `dw_read_provenance()` | `dw_provenance_read()` |

  Each old name runs the function under its new name, with the same
  arguments, and warns once a session (in Python a `FutureWarning`); it
  will be removed in a later minor release. In R the old names are defined
  in the same file as their functions, so a repository that vendors one
  file keeps them; `?csotoolkit-deprecated` lists them. Error messages now
  carry the new names. Rename the calls in your scripts to silence the
  warnings.
- **Stata's `dw_save` no longer replaces every existing file (#320).**
  It follows R's and Python's rule (step 4, decision 1): `overwrite`
  replaces a file and `nooverwrite` refuses to; with neither, a
  reviewer's sandbox write replaces it, and a producer write, a session
  without `dw_mode`, or a canonical target (even with
  `allow_canonical_write`) stops with error 602 and writes nothing.
  **Migration:** add `overwrite` to a Stata `dw_save` that re-runs over
  its own output outside reviewer mode. The parity case
  `save_overwrite_default` now runs in Stata.
- **Stata's `dw_use` keeps the case of a CSV header**, as R and Python do
  (`REF_AREA` stays `REF_AREA`; it was `ref_area`). **Migration:** pass
  `case(lower)` where a script relies on the lower-case names.
- **The Stata API-surface lock records both `syntax` statements** of a
  command that reads its `no-` options on a first pass (`dw_save`,
  `dw_verbosity`): declared beside `overwrite`, Stata takes `nooverwrite`
  as turning it off and sets no macro.
- **`dw_require_no_api()` in the R and Python packages.** It stops a
  reviewer session before a live API call, with the message and the
  behaviour of the Stata command; until now only a generated profile
  defined it.
- **A name check.** `tools/check_names.py`, run by `sh tools/check` and in
  CI with the Python tests, fails when an exported name breaks the scheme
  without a listed reason, when R and Python disagree on what was renamed,
  when a name is defined in two files, or when a function is missing from a
  language without a note saying why.
- **The README names every public function and shows the wider
  ecosystem.** Its "What's inside" section lists every function by family,
  with what it does and the languages that have it, among them
  `dw_aggregate_data`, `dw_groupings`, `dw_aggregate_groupings`, `dw_pop`,
  `dw_resolve_path`, `dw_verbosity` and the report helpers, which it did
  not list before, and Stata's new commands. Architecture at a glance now
  shows the two UNICEF-supported packages, unicefData and datalib, as
  tools for provenance and dissemination, with other agencies' APIs as a
  main input. Its diagram splits the analysis repositories into the
  pipelines that build the indicator warehouse and analytical pipelines,
  with datalib's microdata an input to both: both run the toolkit's
  contract, turning microdata into country indicators for the warehouse
  and serving other analysis. The roles diagram shows two data sources,
  partner agencies' data warehouses (fetched, producer only) and the
  microdata archive read through datalib. Quality control moves to the end of the README.
  `tools/check_names.py` fails when a public function is not named in the
  README.

### Fixed

- `dw_profile_review()` and `dw_test_scripts()` (R and Python) and Python's
  `dw_pop()` and `dw_nestweight()` follow the session's verbosity when
  `verbose` is left out, as the other functions do (#411). Their default
  was `TRUE`, so they printed after `dw_verbosity(FALSE)`; `verbose = TRUE`
  still overrides the session.
- R's `dw_save()` passes its verbosity to the Teams and Z: mirror copies
  (#412). The "Teams mirror ->" and "Z: mirror ->" lines printed even with
  `verbose = FALSE` or after `dw_verbosity(FALSE)`; a failed copy still
  warns. Python already followed the session through the `cso_toolkit`
  logger's level; both languages now have tests for it.
- R's `dw_test_scripts()` finds nothing in a project that
  `create_research_project()` or `create_official_stats_project()` has
  just made (#413). The template's `tools/check.R` and
  `tests/testthat/test-project.R` read YAML and JSON directly, on purpose,
  since they run without the toolkit; the six lines now carry
  `# cso-allow: io-yaml` or `# cso-allow: io-json-file`, and a test
  creates a project of each kind and audits it in both languages. A
  project made before this release keeps those findings until it takes
  the new templates.
- A correction to the v0.15.0 notes below and the README's v0.15.0 row:
  Stata's `dw_save` and `dw_collaboration` run through seven internal
  `.ado` files, not six. The notes name six; the seventh is `_dw_iso_ms`,
  which reads an ISO-8601 time for `_dw_preflight`'s concurrent-write
  guard.
- Stata's `dw_use` reads a CSV or TSV cell that is exactly `NA` as
  missing, as R and Python do (#410). It was kept as the text `"NA"`, so a
  numeric column with one `NA` came back as text. The Stata conformance
  driver and the aggregation tests no longer need their own workaround.
- Stata's internal JSON reader returned an error for a string value
  holding a backquote; it now returns the value.
- **Python `dw_compare()` matches a float column with an integer or text
  column of the same values, as R does (#399).** It wrote 2020.0 as
  `"2020.0"`, so a `by` key stored as float reported every row as added
  and removed, and an exact `value_cols` column reported equal values as
  changed. Floats are now written with 15 significant digits, as R's
  `as.character()` writes them. New parity case `compare_float_text`.
- Python's aggregation functions now take a single string where R takes
  a length-one vector (#403): `by="region"` in `aggregate_data()` and
  `aggregate_data_v2()` was split into characters, `exemptions="AAA"` in
  `apply_time_window()` raised a pandas error, and in
  `generate_agg_footnote()` it read `A, A, A`. `aggregate_data_v2()`
  returns `Country_Coverage` and `Total_Countries` as integers, as R
  does, and `aggregate_data()` its `Country_Coverage`; a footnote built
  from them read `5.0/6.0 countries`, and now reads `5/6`, as in R. New
  rows in the aggregation options table run the string forms in both
  languages.
- `cso_toolkit_sync()` and `cso_toolkit_pull()` now keep a manifest's
  `files:` block equal to the vendored files, in R and Python (#369).
  A file the update adds gets a hash line, the line of a file no longer
  under `vendored:` is removed, and a renamed file does both. Before,
  only existing lines were updated, so after a release that added or
  dropped a file the block had to be fixed by hand. If the block would
  still not match, the update now stops before re-pinning the manifest.
  A manifest without a `files:` block is unchanged.
- **Fix (Stata): `dw_collaboration` reads the shipped `cso_project.yml`.**
  A `cso_project.yml` whose comments hold a backtick, as the template that
  `create_research_project()` and `create_official_stats_project()` write
  does, stopped Stata's `dw_collaboration` with `invalid syntax` (r(198)),
  and so every `dw_save` in such a project. The file is now read without
  expanding its text. No change for files without a backtick.
- **Old function names warn from the file that defines them, and import
  from their module (R and Python).** The fourteen old names kept by the
  renames (#363) and `dw_regions()` warn once a session. Each R file with
  an old name carries a guarded copy of the warning helper, so the
  warning itself does not need `dw_io.R`, and loading another file later
  keeps the record of which names have warned. The functions still need
  `dw_io.R` and `zzz.R` loaded with them, as every R file always has. In
  Python, `from cso_toolkit.<module> import <old name>` works, as it did
  up to v0.15.0: each old name is also set in the module of its new
  name. Stata never had the old names. Tests import each old name from
  its module (#446).

## v0.15.0 (2026-12-11)

Stata's `dw_save` and `dw_collaboration` no longer need Python. The
file's `sha256`, the UTC `written_at` and the multi-producer guards now
run in Stata itself, through six internal `.ado` files (#334, phase 0 of
three-language parity). The hash comes from the operating system's
hasher, then from the Java that ships with Stata 17 or later, then from a
SHA-256 in Mata for files up to 1 MB. A field check lets a Stata user
confirm on their own computer that these tools run there. The vendoring
manifest can carry the Python package copy as one folder entry, which
`cso_toolkit_sync()` keeps up to date in R and Python (#230). The nightly
dashboard run now fails when a data source's token is refused (#359), and
four small faults from the review of the QA revisit are fixed (#320).
A new R function, `dw_groupings()`, gives every sector one map of
country groups and their members, read from the Country and Region
Metadata release at a pinned commit. `dw_regions()` is renamed
`dw_aggregate_groupings()` and now uses that map (#40, #361, #363).
MINOR: no exported function is removed, and `dw_regions()` stays as a
deprecated name; it changes its default and its source, and two Stata
helper files that projects vendored are removed (see the Migration
notes).

### Migration notes

- **R, `dw_regions()` is now `dw_aggregate_groupings()`:** replace the
  name, and `taxonomy =` with `groupings =`. `dw_regions()` still works:
  it warns once a session and passes `taxonomy` on as `groupings`. It
  will be removed in a later release.
- **R, the default of that function:** a call without `groupings` (or
  `taxonomy`) now returns a row for every group of every grouping, not
  only the UNICEF reporting regions. Pass
  `groupings = "UNICEF_REP_REG_GLOBAL"` to keep those alone; that
  grouping now also carries the all-countries total
  `UNICEF_REPORTING_REGIONS`. The argument takes grouping codes of the
  release, not a file name. The old cache,
  `_apis/github_raw/regions_<taxonomy>.rds`, is no longer read.
- **R, the release file:** `dw_groupings()` and
  `dw_aggregate_groupings()` read `country_region.csv` from the frozen
  folder. The repository that holds it is private. In producer mode the
  first call fetches the file with the GitHub CLI (`gh auth login`) or a
  token in `GH_TOKEN`, `GITHUB_TOKEN` or `GITHUB_PAT`; in reviewer mode
  the file must already be frozen.
- **R, vendored files:** `dw_regions.R` is gone. A project that vendors
  it must replace it in its manifest with `dw_aggregate_groupings.R`
  (which also defines `dw_regions()`) and `dw_groupings.R`, and copy
  both.

- **Stata, vendored files:** delete `dw_stata_helpers.py` and
  `_dw_py.ado` from the project's copy, and copy the six new internal
  files with the others: `_dw_shell.ado`, `_dw_sha256.ado`, `_dw_utc.ado`,
  `_dw_json.ado`, `_dw_git.ado` and `_dw_preflight.ado`. `dw_save` and
  `dw_collaboration` call them.
- **Stata, `dw_save`:** Stata's Python integration is no longer used or
  needed. The sidecar keeps the same keys and values. `shell` must be able
  to run for the `sha256`, the UTC time and the multi-producer guards;
  where it cannot, a single-producer save still works (no `sha256`, local
  time) and a multi-producer save stops unless `takeover`, as before.
- **Stata, `CSO_GIT_TIMEOUT`:** it has no effect in Stata; R and Python
  still apply it.

### Added

- **`dw_groupings()`: one map of groups and member countries for every
  sector (#40, #361, #363; R only).** It returns one row per group and
  member country for every grouping of the Country and Region Metadata
  release: the columns are `GROUPING`, `GROUP`, `GROUP_NAME`, `REF_AREA`
  and `derived`. A group is a geographic region or a thematic set of
  countries (an income group, the small island developing States), hence
  the name. The map is read from `country_region.csv` at a pinned
  commit. The default is the release of 7 November 2026 (157 groups in
  20 groupings); its SHA-256 is recorded in the toolkit and checked on
  every read. The file is kept as a frozen remote file under
  `dw_frozen_root`, with a `.provenance.json`. The repository is
  private: in producer mode a missing file is fetched with the GitHub
  CLI or a token, and in reviewer mode it must already be frozen. The
  fetch follows the rule of a frozen remote file: reviewer mode alone
  forbids it, and `dw_apis_allowed` is not consulted. `ref`, or
  `options(dw.grouping_ref = "<commit>")`, reads another release; it
  must be a full commit hash, and a file of another commit is checked
  against the `sha256` of its `.provenance.json`. `GROUP_NAME` is one
  name per group. A member the release lists without an ISO3 code is
  left out (77 rows of the default release). Three gaps of the release
  are filled by rule and marked `derived`, each only while the release
  gives the group or the member no ISO3 code: `ESH` joins
  `AU_NORTHERN_AFRICA`; `AU_AFRICA` is the union of the African Union
  regions; `UNSDG_OCEANIAexAUSNZL` is `UNSDG_OCEANIA` without
  `UNSDG_AUSTRALIANEWZEALAND`. `derive = FALSE` returns the release as
  published. A new parity case, `region_map`, checks it. Python and
  Stata ports are tracked in #339.

- **Syncing a Python package copy (#230).** The vendoring manifest takes
  one folder entry, `cso_toolkit/`, for the package copy in
  `00_functions/cso_toolkit/`. `cso_toolkit_diff()`, `cso_toolkit_pull()`
  and `cso_toolkit_sync()`, in R and Python, expand it to every file of
  `python/src/` at the tag plus every file already in the copy
  (bytecode aside), so a file new in the release is added and one the
  release dropped is kept and reported. Files are reported, and named in
  `local_edits`, as `cso_toolkit/<path>`; a single package file can be
  listed on its own the same way. Any other folder entry stops the call
  with an envelope. The vintage check in `templates/tools/check.R`
  accepts the folder entry, and a new parity case,
  `vendor_package_folder`, holds R and Python to the same statuses,
  actions and bytes. The scaffolders still vendor only the R helpers.

- **A field check for the native Stata helpers (#334).**
  `stata/field_check/field_check.do` checks, on a user's own computer,
  that Stata's `shell` runs, that `certutil`, `reg`, PowerShell and
  `git` are on the PATH it sees and give the right answers (known
  SHA-256 vectors, a UTC time cross-checked against a second clock, a
  throwaway git repository), and that a guarded `dw_save` works end to
  end and refuses a file changed outside it. It leaves the session as it
  found it, also after an error or Break. It prints PASS, WARN or FAIL
  per item and an overall verdict. A
  pass on a sector Stata user's laptop is a gate for this release.

### Changed

- **`dw_regions()` is now `dw_aggregate_groupings()`, reads the release
  file and aggregates to every grouping (#40, #361, #363). Breaking.**
  The groups it aggregates to are not all regions (income groups, small
  island developing States), so the function is renamed, and `taxonomy`
  becomes `groupings`. `dw_regions()` stays for now as a deprecated
  name: it warns once a session, passes `taxonomy` on as `groupings`,
  and will be removed in a later minor release. The map of groups and
  countries now comes from `dw_groupings()`, not from one taxonomy file
  of `unicef-drp/Country-and-Region-Metadata`. That fetch never worked
  outside a cache: it asked for a path that returns 404 and looked for
  column names the files do not have (#361). What changes for a caller,
  under either name:
  - `groupings` (`taxonomy` in `dw_regions()`) takes grouping codes of
    the release, and its default is `NULL`, every grouping. A call
    without it returns a row for each of the 159 groups (157 in the
    release and two derived), not only the UNICEF reporting regions.
    Pass `groupings = "UNICEF_REP_REG_GLOBAL"` for those alone. Every
    grouping takes several times longer than one on a large table.
  - The old cache, `_apis/github_raw/regions_<taxonomy>.rds`, is no
    longer read. The frozen release file is, as described under
    `dw_groupings()`. Its fetch no longer goes through
    `dw_api_fetch()`, so `dw_apis_allowed` does not gate it; reviewer
    mode does.
  - A new argument, `ref`, names the commit of the release.
  - The warning about unmapped countries now reads "in no group of any
    grouping".
  - Group codes and members are the release's. One code of the old
    files has another name there: `SDGRC_ARAB` is `SDGRC_ESCWA_ARAB`,
    with the same 22 members.

- **Stata's `dw_save` and `dw_collaboration` no longer need Python
  (#334, phase 0 of three-language parity).** The file's `sha256`, the
  ISO-8601 UTC `written_at` and `$dw_session_start`, and the
  multi-producer guards ran in Stata's Python integration through
  `dw_stata_helpers.py`. They now run in Stata, in six internal `.ado`
  files: `_dw_shell` (one command through `shell`), `_dw_sha256` (the
  operating system's hasher: `certutil`, `shasum` or `sha256sum`; when it
  gives no hash, Stata's own Java in Stata 17 or later, then a SHA-256 in
  Mata for files up to 1 MB), `_dw_utc`
  (the time-zone offset from the registry on Windows, or PowerShell's
  UTC clock when a `TZ` variable is set or the registry cannot be read;
  `date -u` elsewhere), `_dw_json` (a JSON reader in Mata), `_dw_git` (branch,
  commit, and whether a write arrived through git) and `_dw_preflight`
  (the guards). The sidecar keeps the same keys and values. Where `shell`
  cannot run, a single-producer save still works (no `sha256`, local
  time) and a multi-producer save stops unless `takeover`, as it did
  without Python; the message now names `shell`. A multi-producer save
  also stops when an existing file cannot be hashed (no hasher, no Java,
  and over 1 MB) or the UTC clock cannot be read, and before saving when
  neither the operating system's hasher nor Java runs. If the new file cannot be
  hashed after the save, the sidecar is written without `sha256` and the
  save stops with error 459 (decision 16). New suite:
  `stata/tests/test_native_helpers.do`.
- **Removed: `stata/src/dw_stata_helpers.py`, `stata/src/_dw_py.ado` and
  `stata/tests/test_dw_stata_helpers.py`.** A project that vendored the
  first two can delete them; copy the new `_dw_*.ado` files with the
  others.
- **Stata gives git no time limit** (decision 15 in
  `docs/qa-audit-2026-12-05/decisions.md`). `CSO_GIT_TIMEOUT` applies to
  R and Python only: Stata's `shell` waits for the command. Its git calls
  are local and run with `GIT_TERMINAL_PROMPT=0` and
  `--no-optional-locks`. A new R test (G4 in `test-dw_git_timeout.R`)
  keeps the docs saying so.
- **`.parquet` and `.rds` in Stata are recorded as a format gap** in the
  coverage tables (`dw_save`, `dw_use`) and the IO chapter: Stata 17 has
  no reader for them, so that step runs in R or Python.

- **The three routes of Stata's file hash (#334, #360).** `_dw_sha256`
  tries the operating system's hasher, then, in Stata 17 or later, the
  Java that ships with Stata (`java.security.MessageDigest`, any file
  size), then Mata (up to 1 MB). With Java a file over 1 MB is still
  hashed when the hasher fails on it. Stata 16 has no `java:` and goes
  from the hasher to Mata. `dw_save`'s check before a guarded save
  passes when either the hasher or Java runs. `r(method)` is `os`,
  `java`, `mata` or `none`; the options `noos`, `nojava` and `nomata`
  skip a route. The field check tests each route on its own (items 4a to
  4c the hasher, 4d Mata, 4e Java). A save where `shell` does not run at
  all gets no `sha256`. The Mata code keeps each 32-bit word as a row of
  bits and computes the message schedule for all blocks at once: about
  11 s per MB, measured on a busy laptop, a quarter of the time of a
  byte-table version. The native-helpers suite checks the three routes
  against each other, the lengths around the padding boundaries and
  Mata's 1 MB limit.

### Fixed

- **Stata's hash helper: a held file, a path with `~`, a path with `%`
  (#334, #360).** Three faults in `_dw_sha256`, found in review and in no
  release. A file that another program holds (antivirus, a sync client)
  made the helper stop with an error, so `dw_save` stopped before
  writing the sidecar; the helper now returns an empty hash, and
  `dw_save` warns, or stops a guarded multi-producer write with error
  459, after writing the sidecar without `sha256`, as documented. A
  path that starts with Stata's `~` (as `PERSONAL` and `PLUS` do on macOS
  and Linux) reached the operating system's hasher and Java unexpanded,
  so neither could hash it; the helper now passes the folder `~` stands
  for. On Windows `cmd` expands `%NAME%` in a path, so `certutil` could
  hash another file; a path with `%` (or, elsewhere, with `$`, a backtick
  or a double quote) now skips the operating system's hasher and goes to
  Java or Mata. The native-helpers suite tests all three (the held file
  and `%` on Windows only) and removes its temporary folder. In the
  field check, item 4e is a warning, not a failure, when Java gives no
  hash for one of its two files.

- **The dashboard run fails when a data source's token is refused.** An
  expired `DW_PROD_READ_TOKEN` left the nightly `dashboard` run green for
  about five months while every DW-Production call returned "Bad
  credentials". `collect.R` now records a refused or rate-limited token
  (HTTP 401/403/429, naming the token to check), a missing
  `DW_PROD_READ_TOKEN`, an unreachable DW-Production and an unreadable
  DW-Production code tree. The dashboard is still built and deployed
  without that data, and a new `data-sources` job then fails the run, with
  the problems as error annotations and on the run's summary page. After
  rotating a token, use *Re-run all jobs*: *Re-run failed jobs* reuses the
  old result. Local runs only warn, as before. Error text from `gh` now
  also masks fine-grained tokens (`github_pat_…`).

Small follow-ups from the review of the QA revisit's step 4 (#320):

- **`generate_markdown_report` prints an infinite value as `inf` and
  `-inf` in R**, as Python does (R printed `Inf`).
- **R's `dw_use` applies the blank-cell and doubled-quote rules to a CSV
  text column read as a factor** (`stringsAsFactors = TRUE`), which kept
  `""` as a level.
- **`dw_api_fetch` warns about `metadata=` entries without a name** and
  leaves them out, in both languages. R dropped them without a word;
  Python stopped on a list. R's reserved-key warning now indents `Fix:`
  by two spaces.
- **Python's current user falls back to `os.getlogin()`**, as R falls
  back to the operating system's user. Python recorded `""` on Windows when
  no user variable was set.
- Tests: a parity case for `dw_save`'s `overwrite` default
  (`save_overwrite_default`), `compare_fold_strings` now reaches R's own
  trim and compares `.` with a blank, a missing current path in
  `dw_compare` is pinned as an error, and Stata compares two empty files.
  Under `sh tools/certify` the Stata suites get the running Stata as
  `STATA_EXE`, and the config suite's child-Stata check fails rather than
  skips.

### Documentation

- **Plugin skill `ipums-mics-to-datalib`.** Files an IPUMS MICS extract into
  the datalib archive as a new `vNN_A_IPUMS` adaptation: verify and unzip
  the extract, place the original `.dat` files, generate one Stata build
  file per survey and unit, build locally in parallel batch sessions with
  `dw_save` sidecars from a vendored, checksum-pinned toolkit copy, check,
  and hand over to a separate, approved transfer. The canonical copy lives
  in datalib-dev (`.claude/skills/ipums-mics-to-datalib/`); the plugin
  carries an identical mirror. No helper code changes.

## v0.14.0 (2026-12-06)

The QA revisit is complete: the three languages' unit tests line up, and
the fourteen behaviour differences it found were settled and carried out
(#309–#319; the decisions are in `docs/qa-audit-2026-12-05/decisions.md`).
Every public function now has a parity case in each language that has it,
or a registered gap. Where the languages disagreed, one now follows the
other: Python's reviewer re-save, R's blank text cells, one order for the
current user, R's HTTP errors in the envelope, Python's `dw_compare()` on
an empty side, Stata's `dw_compare` row count and its sidecar's `isid`,
the auditor's rule names, and R's report statistics. `dw_stage()` no
longer writes into the canonical deposit when the target does not map to
a sandbox (#226), and thirty-six smaller faults found by the revisit are
fixed. MINOR: no function is removed and no argument renamed, but several
defaults and outputs change (see the Migration notes).

### Migration notes

- **R, `dw_use()`:** a blank cell in a text column reads as `NA`, not
  `""`. Code that tests text cells with `== ""` should use `is.na()`;
  `na.strings = NULL` restores `fread()`'s own handling.
- **Python, `dw_save()`:** in reviewer mode a sandbox file is replaced
  without `overwrite`, as in R. A canonical or Z: target still needs an
  explicit `overwrite` in both languages.
- **Recorded user:** every place now reads `USERNAME`, `LOGNAME`, `USER`,
  `LNAME`, then the operating system's user. On a system where `LOGNAME`
  and `USER` differ and `USERNAME` is unset, the user written into new
  sidecars and profiles may change once.
- **`dw_api_fetch(metadata = )`:** a key that collides with one the
  toolkit sets is dropped with a warning in the envelope. Python used to
  let it win.
- **R, API fetchers:** HTTP status, timeout and connection failures come
  back in the envelope; a nested UIS body is refused (use
  `api = "json_get"`). Installing the R package now requires `httr`
  (moved from Suggests to Imports).
- **R, `generate_markdown_report()`:** numbers print as Python prints
  them (`,.2f`, three significant digits below 1), `NA` is not a unique
  case, N counts non-missing values and the SD of one value is blank. A
  regenerated report differs from an older one.
- **Python, `test_scripts()`:** the rule `io-open-write` is now `io-open`;
  `cso-allow: io-open-write` still works.
- **Stata:** `dw_compare` adds `r(n_changed_rows)` (`r(n_changed)` still
  counts cells) and folds `""`, `NA`, `N/A`, `NULL` and `.` together;
  `dw_save`'s sidecar adds `isid`.
- **`dw_stage()`:** a target inside the canonical deposit or its Z: copy
  now stops. The standard profiles never reach it.

### Changed

- **Python's `dw_save()` replaces a reviewer's sandbox file without
  `overwrite`, as R's does.** The default is now `overwrite=None`: `True`
  for a reviewer's sandbox target, `False` in producer mode or with no
  mode set. A reviewer re-running a script used to get `FileExistsError`
  on the second save. Producer saves are unchanged. In both languages a
  canonical or Z: target needs an explicit `overwrite`, even with
  `allow_canonical_write`: R's default replaced it in reviewer mode. Step
  4, decision 1 (`docs/qa-audit-2026-12-05/decisions.md`). Tests:
  `test_dw_io_mode_contract.py`, `test-dw_io-mode-contract.R`.

- **R's `dw_use()` reads a blank cell in a text column as `NA`, as
  Python and Stata do.** A `.csv`, `.tsv` or `.txt` field that is empty,
  or an empty quoted field `""`, read as `""` in R and as missing in
  Python. R's `dw_save()` writes `NA` as a blank, so an R round trip
  turned `NA` into `""`; it now keeps `NA`. Code that tests text cells
  with `== ""` should use `is.na()`. Pass `na.strings` (for example
  `na.strings = NULL`) to keep `fread()`'s own handling. Step 4, decision
  2 (`docs/qa-audit-2026-12-05/decisions.md`). Tests:
  `test-dw_io-csv-blank.R`; parity case `use_blank_text_cell`.

- **One order for the current user, in every language and every place.**
  `USERNAME`, then `LOGNAME`, `USER`, `LNAME`, then the operating
  system's user. The sidecars already used it. These did not:
  - the generated R and Python profiles and the project template's
    profile, and Stata's `dw_load_config`, which picked the user block by
    `USERNAME` then `USER`;
  - `pulled_by` (R and Python) and R's publish payload: `USERNAME` then
    `USER`;
  - R's report preamble, frozen-URL sidecar, and the default author of
    `create_profile()` and `create_sector_script()`, which took the
    system user directly or after `USERNAME` only;
  - Python's report preamble and the header of `create_sector_script()`:
    `USERNAME`, then `getpass.getuser()`, which raises when nothing is
    set;
  - the project template's `tools/check.R` when git has no `user.name`:
    the check record's `user` was `USERNAME` then `USER`. The user-block
    hint in `_config_template/user_config.yml` names the order.

  Python's frozen-URL sidecar, report preamble and sector-script header no
  longer fail when no user can be found; they record `""`. Stata's
  `dw_save` already used the order (with `c(username)` last); the Python
  helper's `current_user()`, which no Stata command calls, now falls back
  to the operating system's user as well. Step 4, decision 3
  (`docs/qa-audit-2026-12-05/decisions.md`). Tests:
  `test-current-user-order.R`, `test-create-profile-user-block.R`,
  `test-check-records.R`, `test_current_user_order.py`,
  `test_profile_user_block.py`, `test_config_user_block.do` (check 9) and
  `test_dw_stata_helpers.py`.

- **`dw_api_fetch(metadata = )` cannot replace a key the toolkit sets.**
  For `api`, `cache_key`, `fetched_at`, `elapsed_secs`, `refresh_flag`,
  `fetch_args` and `previous_fetch`, the cache's provenance keeps the
  toolkit's value, and a warning in the envelope names the keys dropped.
  Python let the caller's value win; R kept both copies in the list and
  wrote the toolkit's, silently. The caller's other keys are kept. Step 4,
  decision 4 (`docs/qa-audit-2026-12-05/decisions.md`). Tests:
  `test-dw_api-metadata.R`, `test_dw_api_cache.py`.

- **R's fetchers give the envelope for HTTP failures, as Python's do.**
  Every R fetcher that reads a URL (`uis`, `sdmx_codelist`, `unsd_sdg`,
  `github_raw`, `http`, `json_get`, `csv`) goes through one helper. A
  timeout, an unreachable host or an HTTP status of 400 or more stops
  with `[cso_toolkit.dw_api]`, the method, the URL and a fix. The status
  error adds the first 300 characters of the body. R showed `httr`'s,
  curl's or `jsonlite`'s own message. Only curl's errors count as network
  failures; an error in the arguments is shown as it is. The timeout
  advice names `config = httr::timeout(600)`, which must be named. `csv`
  still reads a local path directly; `json_get`, as in Python, now
  refuses one with the envelope (R read local `.json` files before).
- **R decodes a fetched body without losing it.** R reads the body by the
  charset the server declares; without one, as UTF-8 when it is valid
  UTF-8 and otherwise as Latin-1, with a warning. Before, one byte that
  was not valid UTF-8 (a `ô` in a cp1252 file) made `csv`, `github_raw`
  and `unsd_sdg` return, and `dw_api_fetch` cache, an empty table.
- **R's `httr` moves from Suggests to Imports.** Every R fetcher that
  reads a URL needs it now, including `uis`, `json_get`, `github_raw`
  and `csv`, which needed only `jsonlite` and `readr`.
- **R's `uis` fetcher returns a table or refuses, as Python's does.** It
  returns the `records` member, any top-level array (`[]` is an empty
  table), or an object of scalars as one row (a null reads as missing). Any other body is refused with the envelope, pointing to
  `api = "json_get"`; R returned it as parsed, which the CSV cache could
  not hold. A body that is not JSON is refused with its first 300
  characters. Step 4, decision 5
  (`docs/qa-audit-2026-12-05/decisions.md`). Tests:
  `test-dw_api-http-errors.R`, `test-dw_api-fetchers.R`.

- **Python's `dw_compare()` handles an empty or missing side as R's
  does.**
  - An empty side warns: an empty current reports every reference row
    as removed, an empty reference every current row as added.
  - A missing or unreadable reference path is a first deposit, with a
    warning that says why. It raised from `dw_use()` before.
  - `None` counts as empty, and both sides absent stops with the
    envelope.
  - In R and Python a frame with no columns (`data.frame()`,
    `pd.DataFrame()`) counts as absent, like `NULL` / `None`: it takes
    the other side's columns. It warned and then stopped on "no `by`
    column".

  Python compared an empty side silently. **Stata's `dw_compare` warns
  on an empty side too** (v1.4) and still stops with 601 on a missing
  file. Step 4, decision 6 (`docs/qa-audit-2026-12-05/decisions.md`).
  Tests: `test_dw_compare_degenerate.py`,
  `test-dw_io-compare-degenerate.R`, `test_dw_compare.do` (check 9).

- **Stata's `dw_compare` counts changed rows and compares strings as R
  and Python do.**
  - `r(n_changed_rows)` is new: the common rows with at least one
    changed value, the count R and Python report. `r(n_changed)` stays
    the changed cells. The console summary and the `report()` file show
    both.
  - String value columns are trimmed, and `""`, `"NA"`, `"N/A"`,
    `"NULL"` and `"."` read as one value. Stata compared strings exactly,
    so `"NA"` against a blank was a change. Key columns still differ:
    R and Python trim and fold the `by` columns too, while Stata merges
    on the `idvars()` values as stored.

  The parity case `compare_counts` now reads Stata's row count, and the
  new case `compare_fold_strings` checks both in the three languages.
  The tolerance still differs: R and Python apply `tol` to
  `numeric_value_cols` only, Stata to every numeric variable. Step 4,
  decision 7 (`docs/qa-audit-2026-12-05/decisions.md`). Tests:
  `test_dw_compare.do` (check 10).

- **Stata's `dw_save` sidecar writes `isid`, as R and Python do.** It is
  the id variables as a JSON array of names, with abbreviations
  expanded. `idvars` (the string as passed) and `datasignature` are
  kept, so a reader that used them is unaffected. An `isid` option in
  `idvars()`, such as `idvars(id, missok)`, still goes to `isid` and is
  not part of the names. The parity case `provenance_sidecar` saves with a
  key in all three languages and compares the `isid` each writes. Step 4,
  decision 8 (`docs/qa-audit-2026-12-05/decisions.md`). Tests:
  `test_dw_save_contract.do` (checks 5 and 6).
- **R writes a one-column `isid` as a JSON array**, as Python and Stata
  do. It wrote `isid = "id"` as the string `"id"`. Test:
  `test-dw_provenance.R`.

- **The Python auditor's `io-open-write` rule is now `io-open`.** It
  flags `open()` with any mode, read or write: lines are matched after
  string literals are blanked, so it cannot see the mode. A script that
  reads `test_scripts()`'s `rule` column sees the new id;
  `# cso-allow: io-open-write` still silences the rule. Step 4,
  decision 9 (`docs/qa-audit-2026-12-05/decisions.md`). Tests:
  `test_test_scripts_open.py`, `test_test_scripts.py`.

- **Python's `test_scripts()` custom rules take `raw=True`, as R's
  do.** Such a rule is matched against the line before its string
  literals are blanked, so it can look inside a string (comments are
  still removed, and `# cso-allow:` still applies). Python ignored the
  key. `raw` is optional on a dict rule and a new field, default
  `False`, on `_Rule`; only `True` makes a rule raw, as R's `isTRUE()`
  (`"false"` or `1` does not). The `script_rules` parity case now
  applies a raw rule to a URL in a string, in R and Python. Step 4,
  decision 10 (`docs/qa-audit-2026-12-05/decisions.md`). Tests:
  `test_test_scripts_custom_rules.py`.

- **R's `generate_markdown_report()` prints its statistics as Python's
  does.** The parity case `markdown_report` now compares them.
  - The format: two decimals with a thousands separator (`1,234.25`),
    three significant digits below 1 (`0.004`). R printed about two
    significant digits (`1,234`).
  - A missing value is not counted as a unique case, in the variable
    table or the preamble.
  - A summary's N counts the non-missing values; it was the row count.
  - The SD of one value is blank; it was `NA`. A group with no value has
    N 0 and blank statistics, without R's `Inf` warnings.
  - Text in the value column (`"<5"`) is missing in the summaries, as in
    Python; R counted it in N and gave no statistics.

  Step 4, decision 11 (`docs/qa-audit-2026-12-05/decisions.md`). Tests:
  `test-generate_markdown_report-stats.R`.
- **The report prints floating-point noise as zero, in R and Python.** A
  mean or SD below 1e-9 of the column's largest absolute value is 0, so a
  constant column's SD and a zero mean print `0.00` in both languages; they
  printed two different noises (`2.18e-15` against `0.00`, `1.85e-17`
  against `9.25e-18`). New parity case `markdown_report_noise`. Tests:
  `test-generate_markdown_report-stats.R`,
  `test_generate_markdown_report.py`.

### Fixed

- **`dw_stage()` stops when the target is still the canonical deposit or
  its Z: copy (#226, R and Python).** In a reviewer session that does not
  redirect `teamsFolder` to the sandbox, a path under
  `teamsFolderCanonical` but outside the Raw/Wrk roots did not map to a
  sandbox, and a Z: path never does. Staging then wrote into the deposit:
  R overwrote the Teams file with Z:'s bytes when the two differed and
  `overwrite = TRUE`; Python copied the Teams file onto itself when Z:
  lacked it; both left a `.staged.json` beside it. It now stops with an
  envelope before any I/O, and a source that is the target itself is
  dropped. The standard profiles redirect `teamsFolder`, so they never
  reached it. Tests: `test-dw_stage.R`, `test_dw_stage.py`; parity case
  `stage_canonical_target`.
- **Stata's `dw_compare` compares the columns both files share**, as its
  help says. A column in the reference only stopped it with r(111); such
  columns are now listed and returned in `r(col_only_ref)` and
  `r(col_only_cur)`. Test: `test_dw_compare.do`.
- **Stata's `dw_compare, report()` writes the paths and idvars.** The
  Reference, Current and ID vars lines were blank. Test:
  `test_dw_compare.do`.
- **Stata's `dw_compare` refusals use the envelope.** A missing file, a
  missing id or `valuevars()` column, ids that are not unique and no value
  column each say what to fix. An id variable missing on one side was
  reported as "not unique" with r(111); it is now named, with the side,
  r(198). Test: `test_dw_compare.do`.
- **R's UIS fetcher sends each value of a vector parameter under its own
  key.** `params = list(indicator = c("a", "b"), q = "z")` sent
  `indicator=a&q=b&indicator=z`, so `b` went out as `q`. It now sends
  `indicator=a&indicator=b&q=z`, as Python does. Test:
  `test-dw_api-fetchers.R`.
- **R's fetchers refuse bad input with the envelope, as Python's do.**
  `unsd_sdg` refuses empty `series_codes` (it posted an empty request);
  `github_raw` refuses a missing `path`; `json_get` wraps a body that is
  not JSON; `sdmx_codelist` refuses a body without codelists. Test:
  `test-dw_api-fetchers.R`.
- **Python's refusal of a non-tabular UIS body gives advice that works.**
  It said to pass `ext="pkl"`, which cannot help: the fetcher refuses
  before `ext` is used. It now points to `api="json_get"`. Test:
  `test_dw_api_fetchers.py`.
- **R's `generate_markdown_report()` creates a missing output folder.**
  It failed with "cannot open the connection"; Python already created
  it. Test: `test-generate_markdown_report.R`.
- **`generate_markdown_report()`'s warning for an absent value column
  uses the envelope in both languages.** Python's lacked the
  `[cso_toolkit.generate_markdown_report]` prefix, and both lacked a
  `Fix:` line. Both now list the data columns and say the same words.
  Tests: `test-generate_markdown_report.R`,
  `test_generate_markdown_report.py`.
- **Python's `dw_pop()` takes `countries` and `year` as any list-like.** A
  numpy array or a pandas Series (for example `df["iso3"].unique()`)
  failed with "unhashable type". R already took any vector. Test:
  `test_dw_pop.py`.
- **R's `dw_pop()` no longer warns "NAs introduced by coercion"** when a
  year or value in the cache is not a number. The row is still dropped,
  as in Python. Test: `test-dw_pop.R`.
- **R's `dw_regions()` warning about countries missing from the taxonomy
  has a `Fix:` line**, completing the envelope. Test:
  `test-dw_regions.R`.
- **`test_scripts()` no longer skips a project that sits under a folder
  named like an ignored one.** `ignore_dirs` was matched against every
  folder of a file's full path, so a project under `renv/` (R) or `env/`
  / `venv/` (Python) was skipped entirely and reported clean. Only the
  folders below the scanned one count now. Test: `test-test_scripts.R` /
  `test_test_scripts.py`.
- **R's `test_scripts()` refuses a custom rule lacking a key with the
  envelope.** It failed inside `grepl()` with "invalid 'pattern'
  argument"; it now names the missing keys, as Python does.
- **Python's `# cso-allow:` stops at the last id, as R's does.** A reason
  after the ids (`# cso-allow: io-yaml -- the profile config`) was read
  as part of the id, so nothing was silenced.
- **`apply_time_window()` keeps user columns named like its helpers.** R
  dropped every column whose name starts with `.` and Python every column
  whose name starts with `_`, to remove the helper columns they add. Both
  now drop only their own helpers. Test: `test-apply_time_window.R` /
  `test_apply_time_window.py`.
- **R's weighted mean leaves out a row whose weight is NA, as Python's
  does.** `aggregate_data()` and `aggregate_data_v2()` used
  `weighted.mean(na.rm = TRUE)`, which drops an NA value but gives NA for
  an NA weight, so one missing population blanked the group and the world
  row. Values 5 and 8 with weights 2 and NA now give 5 in both languages
  (the first divergence listed in #280).
- **Python's `apply_time_window()` handles fractional and non-numeric
  years as R does** (the second divergence listed in #280). A fractional
  year such as 2019.5 stopped it with a `TypeError`, and an exempt
  country whose only year is not a number was dropped. The window test
  uses the year rounded down; the ranking uses the year as given (2019.8
  beats 2019.2), with a non-numeric year last.
- **R's `aggregate_data()` and `aggregate_data_v2()` refuse a bad method,
  and v1 a missing column, with the envelope.** They gave a bare
  `match.arg()` error and a tidyselect error; the messages now match
  Python's.
- **Python's `dw_nestweight()` NA-stratum warning carries the
  `[cso_toolkit.dw_nestweight]` prefix**, like every other toolkit
  message.
- **R's `dw_api_fetch()` no longer writes credentials to provenance.** The
  fetch arguments went into the cache's `.provenance.json` as given, so a
  token, an `Authorization` header or an `api_key` passed to an R fetch
  was written to the deposit. Values whose name contains one of Python's
  credential words (token, auth, password, passwd, secret, api_key,
  apikey, client_secret, headers, cookie, bearer, private) are now
  replaced with `"<redacted>"`, at any depth, as Python already did.
  **If an R fetch was given a credential, its cache's sidecar holds it:
  rotate the credential and refresh the cache.** Test:
  `r/tests/testthat/test-dw_api-redact.R`.
- **Python's `dw_save(compress=True)` gives the Teams mirror the `.gz`
  name.** The mirror paths were worked out before `.gz` was added, so a
  compressed producer save wrote gzip bytes to the mirror as `out.csv`,
  and the overwrite check missed an existing `out.csv.gz` there. R fixed
  the same order in #25. Test: `python/tests/test_dw_save_gz_mirror.py`.
- **Stata's `dw_save` reviewer guard covers what R's and Python's cover.**
  It compared the folder with the canonical roots as plain prefixes: a
  root with a trailing slash or backslashes was missed, letter case
  counted on Windows, `$teamsFolderCanonical` and the OneDrive-synced
  Teams library were not checked, and a sibling such as `.../wrk-canary`
  was refused as if under `.../wrk`. It now follows `dw_is_canonical()`
  (v1.4): the folder and every root are made absolute from the working
  folder, with `.` and `..` resolved, before they are compared. Test: `stata/tests/test_reviewer_guard.do`, a new suite.
- **Stata's `dw_save` accepts `allow_canonical_write`.** The option was
  declared as `ALLOW_CANONICAL_write`; Stata rejects a capitalised
  abbreviation with underscores, so the documented escape hatch always
  stopped with r(198). Same test.
- **Stata's `dw_use, nofallback_canonical` turns the fallback off.** The
  option was declared beside `fallback_canonical`, and Stata read
  `nofallback_canonical` as switching that one off, leaving both empty:
  the fallback always ran. In producer mode a missing local file was read
  from the canonical root, and in reviewer mode a missing canonical file
  from the local copy. It is now declared as `noFALLBACK_canonical`, which
  accepts both spellings. Test: `stata/tests/test_dw_use_guards.do`, a new
  suite.
- **Stata's `dw_use` Z: size check no longer stops the read.** It called
  `filesize()`, which Stata does not have, so every read of a canonical
  file with a Z: copy stopped with r(133) under the default
  `verify_z(size)`, where the check is meant to warn and let the read
  finish. It now takes the sizes from `checksum`. Same test.
- **Stata's `dw_save` keeps a three-letter file name.** Its test for a
  trailing `.dta` also held for any three-letter name without one, which
  it cut to nothing: `dw_save, filename(gdp)` wrote `<path>/.dta`. Test:
  `stata/tests/test_dw_save_contract.do`, a new suite.
- **`dw_save()`'s git calls give up after one timeout in all three
  languages.** Under multi-producer, `dw_save()` asks git whether an
  output arrived through git (#178) and records the branch and commit.
  R's calls had no timeout, Python gave up after 10 s and Stata's helper
  after 15 s. With little free memory, the Stata helper's 15 s running out
  is the likely cause of a refused save in the first v0.13.0 certificate
  run (`test_collab_guards`, r(459); it passed on rerun). Each call now
  gets 60 s, or `CSO_GIT_TIMEOUT` seconds when that environment variable
  is a positive number, rounded up to a whole second (R's `system2()`
  ignores fractions and treats 0 as no timeout). A call that runs out of time still counts as "not
  settled", so the concurrent-write check runs (fail closed). Documented
  in ch21. Tests: `r/tests/testthat/test-dw_git_timeout.R`,
  `python/tests/test_git_timeout.py`, `stata/tests/test_dw_stata_helpers.py`.
- **R's `aggregate_data()` (v1) works without dplyr and tidyr attached.**
  It called `group_by()`, `ungroup()`, `summarise()`, `select()`,
  `bind_rows()` and `drop_na()` unqualified while the package imports
  only `%>%`, so it stopped with `could not find function "ungroup"`
  unless the caller had run `library(dplyr)` and `library(tidyr)`. No R
  test called it; the new parity case `aggregate_v1` found it. Test:
  `r/tests/testthat/test-aggregate_data.R`.
- **Python's `dw_is_canonical()` follows R's rules.** R also counts a
  path under `dwZDrive` (the Z: copy of the deposit) and a path in the
  OneDrive-synced Teams library (`.../UNICEF/<team> - Documents/
  060.DW-MASTER/...`, #54) as canonical; Python checked only the three
  Teams roots. So in Python a reviewer's explicit Z: read fell through to
  the repo-local fallback, with its "provenance is unverified" warning (or
  stopped when the fallback was off), and a reviewer write through the
  OneDrive-synced library was not refused unless that path was also under
  `teamsFolderCanonical`. Writes under Z: were already refused. This is
  classification only: `dw_verify_z()` compares a Teams path with its Z:
  copy, so an explicit Z: path is not compared with Teams (R's comment
  claiming otherwise is corrected). Test: `python/tests/test_dw_is_canonical.py`.
- **R's `generate_markdown_report()` prints a numeric year as the year.**
  The summary tables formatted every numeric column with a thousands
  separator, the grouping column included, so the summary by year listed
  2019 as "2,019" (Python prints 2019). Only the statistics are formatted
  now. Test: `r/tests/testthat/test-generate_markdown_report.R`.
- **R's `generate_markdown_report()` stops with the envelope on a missing
  CSV.** It let readr's "does not exist" error through; it now stops with
  `[cso_toolkit.generate_markdown_report] Input CSV not found`, as Python
  does. Same test file.
- **Python's `test_scripts()` takes custom rules as dicts.** R's
  `custom_rules` is a list of named lists; Python accepted only instances
  of its private `_Rule` class, so a dict with the same keys failed with an
  AttributeError. A dict with `id`, `family`, `pattern`, `message` and
  `suggest` now works; one missing a key stops with the envelope. Test:
  `python/tests/test_test_scripts_custom_rules.py`.
- **Python's sector scripts read `011_rawdata` and write `013_wrkdata`.**
  `create_sector_script()` and `create_dw_sector_script()` still defaulted
  to `011_input` and `013_output`, the paths #28 corrected in R: the
  deposit has no such folders. Both defaults now follow R, and the
  handbook drops its warning that the languages differ. Explicit
  `input_subpath` and `output_subpath` are unchanged. Tests:
  `python/tests/test_create_sector_script_dw_paths.py`,
  `python/tests/test_profile_sector_script.py`.
- **Python's `dw_api_inventory()` gives the key `dw_api_cached()` reads.**
  It built `cache_key` by removing ".csv" and ".pkl" anywhere in the file
  name, so `un.csv.v2.csv` was listed as `un.v2`, a key that does not read
  back. The key is now the name without its last extension, as in R, and a
  dotfile such as `.gitkeep` is no longer listed as a cache file. Test:
  `python/tests/test_dw_api_inventory.py`.
- **R's `dw_pop()` drops a row with a blank country code.** A blank cell in
  the cached World Bank CSV reads back as "" in R, which the complete-case
  filter kept, so a code-less row came back as country "". Python reads it
  as missing and drops it; R now does too. Test:
  `r/tests/testthat/test-dw_pop.R`.
- **Stata's `dw_mkdir` refuses a missing parent with the envelope.** Its
  error (r(601)) lacked the `[cso_toolkit.dw_mkdir]` prefix every other
  toolkit error carries. The parity case `mkdir_nested` checks it.

### Checks

- **Stata's `dw_compare` has a unit suite**, `test_dw_compare.do`: the
  counts, `r(col_changed)` and `r(col_identical)`, `tol()`, missing
  values, a column on one side only, `valuevars()`, the `report()` file,
  the data in memory kept, and each refusal with its return code.
- **The per-API fetchers' tests line up in R and Python**, with the HTTP
  layer mocked (`test-dw_api-fetchers.R`, `test_dw_api_fetchers.py`).
  Both check:
  - UIS URL encoding and vector parameters, and the `records` unwrap;
  - `sdmx_codelist`'s URL, columns, description variants and shape
    refusal;
  - `unsd_sdg`'s form body and its empty-codes refusal;
  - `github_raw`'s URL, extension dispatch and `path` refusal;
  - `json_get`'s refusal of a body that is not JSON;
  - `ilo`'s fixed provider and version, and `wb_indicators`.
  Python also checks `_http_call`'s timeout, connection and status
  envelopes.
- **`generate_markdown_report()`'s tests line up in R and Python.**
  Python gains its first report test file. Both check:
  - the preamble counts, the variable names and types, and the three
    summary sections;
  - an absent country, year or indicator column: N/A, and no section;
  - an absent value column: the warning, and no summaries;
  - the default and missing output folders;
  - `process_all_csv_files()`: one report per `.csv` in the folder, not
    below it.
  The statistics' format, NA in unique counts, the summary N and the SD
  of one value still differ and await a decision; the tests avoid them.
- **`dw_pop()`'s tests line up in R and Python.** Both read the same CSV
  text and check:
  - the sort order;
  - scalar and other vector filters;
  - rows with non-numeric years or values dropped;
  - a value column named after the indicator, and `iso2c` codes;
  - an unexpected cache shape refused;
  - the arguments passed on to `dw_api_fetch`.
- **R's `dw_regions()` has the tests the audit asked for.**
  `test-dw_regions.R` now checks:
  - the refusals of a non-frame and of a taxonomy without recognised
    columns;
  - alternate taxonomy column names, and rows without a region dropped;
  - the unmapped-country warning;
  - country rows returned unchanged and first;
  - the latest-year population fill, and the merge without `TIME_PERIOD`;
  - years given as text, and a value column other than `OBS_VALUE`;
  - `method` passed on.
- **The `test_scripts` auditor's tests line up in R and Python.**
  `test-test_scripts.R` and the new `test_test_scripts.py` check:
  - the output columns;
  - every built-in rule on its own call, with a check that no rule is
    left out of the table;
  - that look-alikes, string literals and comments are not flagged;
  - `cso-allow` with several ids and with a reason after them;
  - the ignore lists, `recursive = FALSE` and a single file;
  - `error_on_violation`, and custom rules.

  They found the three bugs listed under Fixed above.
- **The vendoring helpers' tests line up in R and Python.**
  `test-cso_toolkit_pull.R` / `test_cso_toolkit_pull.py` and
  `test-cso-toolkit-check-target.R` / `test_cso_toolkit_check_target.py`
  now both check:
  - that a pull without `target_version`, a manifest without `source:`
    and a sync whose latest release cannot be found are refused;
  - that a sync writes the release and re-pins the manifest, and stops at
    an explicit `target_version`;
  - that `cso_toolkit_diff` reports an edited file as `changed` when
    `pulled_version` cannot be read;
  - that `dry_run` skips the uncommitted-changes check;
  - that `cso_toolkit_check` returns nothing when the upstream is
    unreachable, does not poll a manifest without `source:`, and prints
    nothing with `quiet = TRUE`.

  Python also gained the tests only R had: no manifest, temporary clones
  deleted, the box border, and reviewer silence. Every test passed at
  once.
- **The aggregation helpers have twin tests in R and Python.**
  `test-apply_time_window.R` / `test_apply_time_window.py`,
  `test-aggregate_data_v2.R` / `test_aggregate_data_v2.py`,
  `test-aggregate_data.R` / `test_aggregate_data.py` and
  `test-dw_nestweight.R` / `test_dw_nestweight.py` check the same
  hand-computed examples in both languages:
  - `apply_time_window`: the latest year inside an inclusive window, the
    first of tied rows, exemptions and exclusions, user columns kept, and
    fractional and non-numeric years;
  - `aggregate_data_v2`: every method's value by group and for the world,
    `Pop_Covered`, `Country_Coverage` and `Total_Countries`, the coverage
    threshold (the world row too), `global = FALSE`, the column flags,
    the fallback without `country_id`, and the refusals;
  - `aggregate_data` (v1): values and coverage by group and for the world,
    a multi-column `by`, rows without a group dropped, and the refusals;
  - `dw_nestweight`: stratum totals kept, unobserved rows and NA strata or
    weights at 0, unit weights, the `only` mask and the refusals.

  They found the bugs and differences listed under Fixed above.
- **The API helpers have twin tests in R and Python.**
  `r/tests/testthat/test-dw_api-cache.R` and
  `python/tests/test_dw_api_cache.py` check, with the sandbox and
  canonical roots in different folders:
  - a reviewer reads the canonical cache when the sandbox has none,
    without fetching or writing;
  - unset roots, an unsupported api and (Python) a fetcher's `TypeError`
    or `KeyError` are refused with the envelope;
  - credentials are redacted in Python's provenance too;
  - `metadata=`, `refresh_flag`, `fetched_at` and `ext=` reach the
    provenance and the cache name, and `takeover` reaches `dw_save`;
  - `dw_api_cached` reads in reviewer mode and refuses a missing cache, a
    wrong `ext` or an unset root;
  - `dw_api_inventory` behaves the same in both, now tested in R.

  `stata/tests/test_dw_require_no_api.do` checks that Stata's gate stops
  reviewers with the envelope and lets producers through. Every test
  passed at once.
- **Stata's I/O guards have the tests R and Python have.**
  `test_dw_use_guards.do` checks `dw_use`'s read order in both modes
  (Teams before a stale local copy, then Z:, then the local copy with a
  note, then r(601)), `nofallback_canonical`, an invalid `verify_z()`,
  `cols()`, and each result of the Z: check. `test_dw_save_contract.do`
  checks that duplicated or missing ids write no file and no sidecar, and
  that quotes, backslashes, a tab and a newline in `title()`, `sources()`
  and `metadata()` read back from the sidecar unchanged.
  `test_collab_guards.do` now also reads the lineage back (null on a first
  write; after a takeover, the replaced file's hash and the takeover's
  user and time), runs the guards with `$dw_mode producer`, and checks
  that a session without Stata's Python cannot write to a multi-producer
  project except by `takeover`.
- **R's `dw_stage` has the unit tests Python has.** R tested the staging
  lifecycle but not its refusals, its failed copy or its sidecar format.
  `r/tests/testthat/test-dw_stage.R` now tests, as
  `python/tests/test_dw_stage.py` does:
  - the three refusals: a file missing from the sandbox, Z: and Teams; a
    sandbox copy with no sidecar; a sidecar of another type;
  - a failed copy, retried once, then stopped with COPY INTEGRITY, leaving
    no temporary file, sandbox copy or sidecar;
  - Teams as the source when Z: lacks the file;
  - the sidecar's eight keys and its `mtime` and `staged_at` formats;
  - an unchanged source is not hashed again on a later run;
  - a sidecar written by Python verifies without a warning;
  - `dw_use(stage = TRUE)`, `dw_autostage`, `stage = FALSE` overriding it,
    and no staging by default.

  `dw_autostage` joins the R test helper's state keys, as in Python's
  `_state`. Every ported test passed at once: R already behaved as Python.
- **Python's I/O guards have unit tests, ported from R.** Python's
  `dw_save` and `dw_use` guards were checked only by parity cases, or not
  at all. `python/tests/test_dw_io_mode_contract.py` now tests:
  - reviewer writes to canonical and Z: are refused, and
    `allow_canonical_write` lets one through;
  - the producer pre-flight and the writes to Teams and Z:;
  - the overwrite gate, which leaves every existing copy byte for byte;
  - a duplicate-key save writes nothing;
  - reviewer reads prefer Teams, warn on the local fallback, and stop when
    the file is missing;
  - the URL allowlist and the frozen cache;
  - a failed sidecar write keeps the primary.

  `test_dw_isid.py` ports R's `dw_isid` tests. R and Python both now check
  that two missing keys count as duplicates, and the sidecar's `written_at`
  format. Every ported test passed at once: Python already behaved as R.
- **Stata's weak tests now fail when the behaviour breaks.**
  `test_collab_guards.do` checked return codes only. It now runs refused
  and noted writes under a text log and checks which guard fired, with its
  envelope, reason and Fix; that a follow-on write prints its note and
  lands; that reviewer mode skips the guards but still records the lineage;
  and that a single-producer sidecar has exactly its ten keys. In
  `test_config_user_block.do` the default project is checked to be the name
  of the folder that holds `.git`, not only non-empty.
- **Python's weak tests now fail when the behaviour breaks, and no longer
  share state.** `conftest.py` saves the session state (`_state`) before
  each test and restores it after, so a test that configures reviewer mode
  or a root no longer leaves it set for the tests after it; the suite gives
  the same result in reverse order. The weak tests the QA audit listed now
  check the behaviour itself:
  - the csv dispatch reaches the fetcher;
  - the reviewer refusal, the `dw_stage` stops and the drift warning, and
    the project-schema error carry their envelope and Fix line;
  - D8b pins that the pattern keeps a folder README.md out of the inputs;
  - a same-user re-write lands;
  - the sector script's input and output folders are told apart;
  - the profile keeps a `rootFolder` set first, and the scaffolded script
    builds its paths from the repository.
- **R's weak tests now fail when the behaviour breaks.** The R tests the QA
  audit listed as weak (they would pass with the behaviour broken) now check
  the behaviour itself:
  - refused overwrites leave every copy of a deposit byte for byte, and a
    duplicate-key refusal writes nothing;
  - errors are matched by their reason and envelope, not by any error;
  - `dw_regions` checks the population and births weighting;
  - the pipe guards, the alias exports and the footnote text are read from
    the source;
  - `dw_stage`'s Z:-first source, its no-re-copy check (with a control)
    and its refusal envelopes are pinned;
  - `cso_toolkit_check`'s quiet and reviewer contracts are checked;
  - a timed-out git counts as "not settled" on Windows too, through a stub;
  - a profile is run to show it keeps a `rootFolder` set first.

  Each new check was seen to fail on a mutated copy of the code where it
  could be. The audit README records the rows left as they are, and why.
- **Every function has a parity case.** `api_inventory` and
  `pop_from_cache` check `dw_api_inventory` and `dw_pop` in R and Python,
  from cache files, so nothing is fetched. `verbosity_options`,
  `publish_dry_run` and `regions_append` check R's `dw_verbosity`,
  `dw_publish` (dry run only) and `dw_regions`. `mkdir_nested` and
  `map_drive_dryrun` check Stata's `dw_mkdir` and `dw_map_drive` (dry runs
  and discover only). R now has a case for all 44 of its functions,
  Python for all 41 and Stata for all 8.
- **Parity cases for twenty-seven more functions.** `dw_isid`, `dw_merge`,
  `aggregate_data`, `apply_time_window`, `generate_agg_footnote`,
  `dw_nestweight`, `dw_toolkit_version` and `dw_default_unicef_allowlist`;
  then `dw_root`, `dw_resolve_path`, `dw_is_canonical`, `dw_verify_z`,
  `dw_set_collaboration`, `dw_collaboration`, `review_profile` and
  `dw_api_cached`; then `cso_toolkit_check`, `cso_toolkit_diff`,
  `cso_toolkit_pull`, `cso_toolkit_sync` (against an offline upstream
  repository the case builds), `test_scripts`, `generate_markdown_report`
  and `process_all_csv_files`; then `create_research_project`,
  `create_official_stats_project` (the same files, byte for byte),
  `create_sector_script` and `create_dw_sector_script`, each in a case in
  `conformance/cases/` (R and Python; Stata has none of them except
  `dw_collaboration`, which `collab_out_of_band` already checks). R now has
  a case for 39 of its 44 functions and Python for 39 of 41.

- **A per-function view of the parity cases.** Each case's `surface` now
  names public functions only, by their exported names: a list, or an
  object keyed by language when the languages test different functions,
  with any prose in a new `surface_detail`. Five cases carried prose or
  internal helper names there. `sh tools/docs-tables` builds
  `book/_generated/parity-functions.md` from them, shown in *How the three
  languages stay in step*: for each public function, the cases that check
  it in each language. Today R has a case for 12 of its 44 functions,
  Python for 12 of 41 and Stata for 6 of 8. `--check` fails when a
  `surface` names a function a language the case runs does not export.
  A `dw_` alias counts under the function it aliases, and a cell lists a
  case's registered gap next to the cases that check the function.
  Tests in `book/_scripts/test_gen_tables.py`.

### Documentation

- **The QA revisit's step-4 decisions are recorded** in
  `docs/qa-audit-2026-12-05/decisions.md`: for each of 14 behaviour
  differences between R, Python and Stata, which behaviour holds.
  - Eleven change code, in the pull requests that follow.
  - R's `force` in `dw_save()` is documented as R-only.
  - The `dw_merge` suffixes (`.x`/`.y` in R, `_x`/`_y` in Python) are
    documented in both languages' help.
  - The language-specific API cache files are left to #307.

- **A QA audit of the three languages' unit tests.**
  `docs/qa-audit-2026-12-05/` lists, per function, the behaviours each
  language's unit tests check, with `file:line`, so the gaps show (664
  behaviours), with ranked gaps, contradictions and weak tests. It starts
  the second part of the v1.0.0 condition: the three suites line up. The
  four fixes above came out of it.
- **Every option and setting the toolkit reads is now in the handbook.**
  An audit of the code against the handbook found settings documented
  only in help pages, or nowhere:
  - *Profiles and the mode switch* gains a reference of every session
    global (who sets it, which helpers read it, the Stata equivalent), the
    R options `dw.verbose`, `dw.debug` and `dw.sha256_read_max`, and the
    environment variables the helpers read; a section for Stata's
    `dw_map_drive`; and a note that `zDrive` and `dwZDrive` differ, with
    Stata reading `dwZDrive` straight from `user_config.yml`.
  - *Roles and the mode contract* says what the session start is, that a
    session keeps its cached collaboration model until the profile is
    re-sourced, that Stata's `dw_collaboration` starts from `root()` or the
    working directory rather than `rootFolder`, which outputs get the
    line-ending note, what `dw_set_collaboration()`'s `members` and
    `baseline` do, and the cases the multi-producer guards cannot see (no
    usable sidecar, missing fields, a shared user name, clock skew,
    mirrors).
  - `dw_provenance_diff()`'s `inputs_key` and `warn`, `dw_diff_profile()`'s
    `top_n`, and how each language hashes a file.
  - `dw_verbosity()`, `generate_markdown_report()` and
    `process_all_csv_files()` now have an owning chapter, so no public
    function is documented by its help page alone.
  - Python's `_state.configure()` docstring lists all 20 keys it accepts.

## v0.13.0 (2026-12-05)

Saved files and their hashes no longer depend on the system or the save.
`dw_save()` ends CSV, TSV and TXT lines with LF on every system, in R and
Python (#266), and Python's gzipped CSVs hash the same on every save
(#269). Hashing a file on Z: (Azure Files) no longer warns or takes twice
as long in R (#262). The three languages' file hashes are held to each
other by a new parity case (#263), the Python suites run in CI on Windows,
macOS and Linux (#264). The parity certificate runs Stata's own test
suites and the version stamps are checked (#256), and one local check,
`sh tools/check`, runs before every push (#257). MINOR: no function's
signature changes, but on
Windows a CSV re-saved after the update has new bytes and a new
`sha256` once (see the Migration notes).

### Changed

- **`dw_save()` writes CSV, TSV and TXT with LF line endings on every
  system (R and Python).** `data.table::fwrite` and pandas end lines with
  CR LF on Windows and LF elsewhere, so the same data saved on two systems
  had different bytes and a different `sha256` in its sidecar. Lines now
  end with LF everywhere, gzipped or not. R and Python write the same bytes
  for the same table: the new parity case `save_line_endings` re-saves a
  file and must get it back byte for byte. To keep CR LF, pass
  `eol = "\r\n"` (R) or `lineterminator = "\r\n"` (Python).
  `dialect = "base"` (R) still reproduces `utils::write.csv()`, CR LF on
  Windows included. Stata's `dw_save` writes `.dta` only, so it is
  unaffected.
  - **Migration:** nothing to change in code. On Windows, the first
    re-save of an existing CSV after the update has new bytes and so a new
    `sha256`, though its values are the same. `dw_provenance_diff()` then
    reports the output as changed once. The multi-producer guard already
    treats a difference in line endings alone as no change (#178). A
    tracked CSV in a repository with `* text=auto` stores LF in git
    already, so git shows no change.

### Fixed

- **A gzipped CSV saved by Python has the same `sha256` on every save.**
  `dw_save()` gzipped through pandas, whose gzip header records the save
  time and the temporary file's name, so two saves of the same table gave
  different `.gz` bytes and a different `sha256` in the sidecar. It now
  writes through `gzip.GzipFile` with no time and no name in the header,
  as R's `fwrite` already did. The decompressed bytes are unchanged. The
  parity case `save_line_endings` checks the header and two saves in both
  languages.
  - **Migration:** nothing to change in code. The first re-save of an
    existing `.csv.gz` after the update has a new `sha256`, once.

- **Hashing a file on the Z: drive no longer warns (R).**
  `digest::digest(file = )` checks the path with `file.info()`, which on
  Windows also looks up the file's owner. On Z: (Azure Files) that lookup
  fails, so every hash of a Z: file raised "cannot resolve owner of file"
  and took longer; a deposit check over many files ended in "There were 50
  or more warnings". The digest itself was right, and local and Teams
  files did not warn.
  - One internal helper, `.dw_sha256_file()`, now reads the bytes and
    hashes them. Every R helper that hashes a file calls it:
    `dw_check_deposit()`, `dw_fetch_inputs()`, `dw_verify_z()`,
    `dw_stage()`, `dw_save()` (the sidecar and the multi-producer guards),
    `dw_use()` when it freezes a remote file, and `dw_publish()`. The
    digests are unchanged.
  - `digest(file = )` still handles a path that is missing or is a folder
    (it raises the error) and a file of 1 GB or more, which is not loaded
    into memory (`options(dw.sha256_read_max = )` moves that line). A file
    that large still warns on Z:.
  - A bare `file.info()` had the same fault. `dw_verify_z(compare =
    "size")`, the check `dw_use()` runs on a canonical read, warned on the
    Z: copy; it and the other callers now use `file.size()` or
    `extra_cols = FALSE`.
  - Python and Stata hash with `hashlib` and never had the fault.
  - A consumer needs no change beyond a sync. Its own code that calls
    `digest::digest(file = )` on a Z: path keeps warning.

### Checks

- **The Python suites run in CI on Windows, macOS and Linux.** A new
  workflow, `python-tests.yml`, runs the Python suites of
  `sh tools/check --full` (the package, the Python helpers Stata's
  `dw_save` calls, the parity harness, the tools and the handbook
  scripts) with Python 3.11 on each system. Until now only R's tests ran in
  CI, and Python's had run on Windows alone. Every change starts it except
  one confined to `docs/` (the handbook bot's pull requests), because the
  suites read most of the repository. pytest no longer imports the scripts
  under `python/tests/manual/`, which run their checks at module scope.
  Stata still runs only locally (#133).
- **The three languages' file hashes are held to each other.** The new
  parity case `file_sha256` runs each language's own hashing helper (R
  `.dw_sha256_file()`, Python `_sha256_file()`, and for Stata
  `dw_stata_helpers.sha256_file()`) on byte-exact fixtures: all 256 byte
  values, CRLF text, the same text with LF, and an empty file. All three
  must give the known SHA-256 of each and must raise an error for a missing
  file or a folder. Python's two copies of `_sha256_file()` are now one, in
  `dw_project.py`. Python and the Stata helper gained the unit tests R
  already had. Stata has no SHA-256 of its own: its hashes come from
  Python's `hashlib` through Stata's Python integration (Stata 16+).
- **The parity certificate now runs Stata's own test suites.** With Stata
  available, `sh tools/certify` runs every `stata/tests/test_*.do` in its
  own batch Stata. A wrapper runs each suite under `capture` and writes its
  return code to a result file, because batch Stata always exits 0 and its
  log echoes source lines, so a "PASS" string in the log proves nothing; a
  missing result file is a failure. Each suite ends with
  `global cert_suite_done 1`, so one that `exit`s part way, which also
  returns 0, fails too. `stata/tests` joins the certified paths,
  so a certificate now also proves the Stata suites passed on that tree
  (schema `cso_toolkit.parity/2`, with `stata_suites` and `suites_summary`).
  `--record` refuses `--cases`, since a certificate covers every case.
  `--verify` reads the certificate from git rather than the working tree,
  and `--verify --rev <commit>` checks another commit; `--record`,
  `--verify` and `--lint` can no longer be combined.
- **Version stamps are checked.** `python3 tools/check_versions.py` fails
  when any of the stamps a release writes by hand (in `r/`, `python/`,
  `CITATION.cff`, `.zenodo.json`, `README.md`, `NEWS.md` and the handbook)
  names another version or date than `r/DESCRIPTION` and its `NEWS.md`
  heading. The `Conformance` workflow runs it. `r/DESCRIPTION`'s `Date:`,
  left at 2026-06-28 since v0.5.1, now carries the release date.
- **Parity case ids are permanent.** `sh tools/certify --lint` checks the
  case files (the checks `conformance/tests` already made, now in
  `certify.py`, plus the fields each kind needs). It fails when a case
  reuses an id listed in `conformance/retired_ids.txt`, or when a case a
  committed certificate records has gone without its id being retired. The
  `Conformance` workflow runs it.
- **One local check before pushing: `sh tools/check`.** It runs the version,
  case-file, handbook-table and certificate checks in seconds
  (`--full` adds the R and Python suites; `--release` makes a missing
  certificate, or a dirty tree, fail; `--rev <commit>` and
  `--release-rev <commit>` check other commits' certificates).
  `.githooks/pre-push` runs it before every push and checks the certificate
  of each commit being pushed: a commit pushed to `main` or as a `v*` tag
  must have one and be the clean checkout, other commits only warn. Enable
  it with `git config core.hooksPath .githooks`.
- **CI skips changes that cannot affect it.** `R CMD check` no longer runs
  for changes only in `docs/`, `book/`, `.parity/`, `conformance/`,
  `NEWS.md` or `README.md`, and `Conformance` for changes only in `docs/` or
  `.parity/`, so the handbook bot's pull requests run neither (their runs
  had been ending as "workflow file issue" failures). A newer
  push cancels a running `Parity certificate` check.
- **`tools/certify` and `tools/docs-tables` find a Python that runs.** They
  had taken Windows' Microsoft Store placeholder for `python3`, which exits
  with "Python was not found", unless `CSO_PYTHON` was set.

### Process

- **A bug is fixed when its test has failed.** The test for a bug fix must
  fail on the code before the fix and pass after it, and the pull request
  shows the failure (handbook chapter "Contributing"). A pull request
  template lists what the body should cover.

## v0.12.1 (2026-11-24)

A patch: three bug fixes and a restructured handbook. Scaffolded sector
scripts now run against a `create_profile()` profile (#236); the
contract auditor's R `fromJSON` URL rule fires and its Python patterns
stop flagging look-alike names (#237); a World Bank cache written by
Python is readable by `dw_pop()`, Python's API fetchers take a
`timeout`, and several messages say what actually happened (#240). The
handbook was rebuilt so each fact has one home, with language coverage
generated from the code. PRs #234, #238, #241, #243, #245, #247, #248,
#250, #252. PATCH: no change to any function's signature except
optional new `timeout` arguments on Python's API fetchers.

### Fixed

- **`create_profile()` output works with scaffolded sector scripts
  (#236).** Scripts from `create_sector_script()` build their paths from
  `projectFolder`, which `create_profile()` never set, so they stopped
  with "Project profile not loaded" (R) or "missing required exports"
  (Python). The profile now sets `rootFolder` (the working directory,
  unless set before the profile is sourced) and `projectFolder`, in R
  and Python.
- **Contract auditor patterns (#237).** R's `api-fromjson-url` rule
  could never fire, because the URL it looks for is a string literal and
  lines are matched with strings blanked; it is now matched against the
  raw line (a custom rule can do the same with `raw = TRUE`). Python's
  call patterns now start at a name boundary, as R's do, so
  `my_read_csv(` and `pl.read_csv(` (polars) are no longer flagged as
  pandas calls.
- **External APIs and survey weights (#240).**
  - A World Bank (`wb`) cache written by Python now has the layout R's
    `wbstats` gives (one row per country and year), so `dw_pop()` reads
    it; before, Python wrote one wide row per country, which neither
    language could read.
  - Python's HTTP fetchers take `timeout=` through `dw_api_fetch()`, as
    the timeout message has long advised.
  - In reviewer mode, a refresh refused while a cache exists says so,
    instead of "cache missing" (R and Python).
  - Python's `sdmx` fetcher warns when `version` is given outside
    `flowRef` (`"AGENCY,FLOW,VERSION"`), instead of dropping it.
  - Python's `dw_nestweight()` stops on a non-numeric weight column, as
    R does, instead of coercing it to missing.
  - `dw_publish()` and the `mirror_to_z` deprecation no longer promise
    a v0.5.0.

### Documentation

- **The handbook's reference tables are generated from the code.**
  `sh tools/docs-tables` (`book/_scripts/gen_tables.py`, standard-library
  Python) reads which functions exist in R, Python and Stata, the
  `api =` dispatch tables, the auditor rule registries and the parity
  cases, and writes `book/_generated/`: the coverage matrix, one
  "which languages" line per function for the chapters, the API keys,
  the auditor rules and the parity cases. Notes live in
  `book/_data/coverage.json`. `--check` fails when a public function has
  no row, a note contradicts the code, or the tables are stale; the
  `Conformance` workflow runs it on every pull request. Appendices A and
  G now include the generated tables. First step of the handbook
  restructure.
- **Handbook Part III restructured: eight chapters become four.**
  "Starting a repository", "Profiles and the mode switch", "Vendoring
  and updates" and "Checks and CI" replace chapters 22, 34, 35, 41, 42,
  43 and 45 (and rewrite 40), each fact in one place, with language
  coverage shown by the generated line under each function. The book's
  parts are now: I The Contract, II Using the Helpers, III Setting Up
  and Running a Repository, IV Maintaining the Toolkit. Old chapter URLs
  redirect to the new pages. Bugs found while rewriting: #236
  (`create_profile()` output lacks `projectFolder`), #237 (two auditor
  pattern gaps).
- **Handbook Parts I and II trimmed to what they own.** Chapters 11 and
  12 become one opening chapter, "Why a toolkit, and how it fits
  together"; the roles, provenance, IO, external-API and aggregation
  chapters drop restated material (now in Part III and the appendices)
  and show language coverage with the generated line under each
  function. Parts I and II go from 25,007 to 18,936 words. Faults found
  in the code are filed in #240.
- **Handbook Part IV, "Maintaining the Toolkit", completed.** Appendix G
  becomes the chapter "How the three languages stay in step"; a new
  "Contributing" chapter covers branches, worktrees, stacked pull
  requests, tests per language, the handbook rules and CI; "Versioning
  and releases" keeps the maintainer's procedure, now as a numbered
  release sequence. The old appendix URL redirects.
- **Handbook appendices D and E rebuilt.** Appendix D is a directory
  built on a generated function index: one row per public function
  with its help-page title, the languages that have it and the chapter
  that explains it (`sh tools/docs-tables --check` now also fails on a
  function without a description). The glossary keeps every term as a
  short definition linking to the chapter or appendix that owns it.
  Together they go from 7,760 to 3,057 words.
- **Code, templates and the Claude plugin cite handbook chapters by
  title.** The last step of the handbook restructure: comments, messages
  and generated-profile text no longer name chapters by number or by
  retired titles, the plugin skills link the new pages, and the stale
  Python and Stata package READMEs are corrected. Across the
  restructure the handbook went from 22 chapters to 19 and from 7
  appendices to 6, every function's language coverage is generated from
  the code, and old chapter URLs redirect.

## v0.12.0 (2026-11-24)

Python catches up with R. Three things that were R-only now work in
Python too: `aggregate_data_v2(method = "total")`,
`dw_api_fetch(api = "csv")`, and the reviewer helper `dw_stage()` with
`dw_use(stage =)`. That leaves three R exports without a Python
sibling: `dw_regions()`, `dw_publish()` (a dry-run placeholder in R)
and `dw_verbosity()` (R's message switch; Python uses `logging`).
Python also finds Z: again when it is a mapped network drive, and two
smaller Python faults found while checking the handbook against the
code are fixed. Two new parity cases cover the new code; the
certificate for this release passes 44 checks, with 7 gaps, all in
Stata. The handbook and READMEs were checked line by line against the
code, and appendix G now explains in full how the three languages are
certified. PRs #221, #222, #223, #227. MINOR: new
functions and options in Python; nothing changes for R or Stata users.

### Added

- **`aggregate_data_v2(method = "total")` in Python.** The additive
  total (the sum of the country values, for person counts such as
  refugees or births) was R-only; Python now matches it, per group and
  for the global row. Missing values are dropped, so a group with no
  values totals 0, as in R; `coverage_threshold` still blanks groups
  below it. New parity case `aggregate_total` (Stata: gap, no
  `aggregate_data_v2`). Handbook chapters 12 and 33 updated.
- **`dw_api_fetch(api = "csv")` in Python.** The flat CSV-at-a-URL
  source (SDMX REST-CSV, Data360 file URLs, ILOSTAT `format=.csv`) was
  R-only; R and Python now share all eleven `api =` keys. An `http(s)`
  URL goes through the toolkit's HTTP wrapper, so network errors get
  the usual envelope; extra arguments reach `pandas.read_csv`, as R's
  reach `readr::read_csv`. Handbook chapters 12 and 32 and appendices A,
  D and E updated.
- **`dw_stage()` and `dw_use(stage =)` in Python.** The reviewer
  helper that copies a canonical input into the sandbox, checks its
  hash and keeps it in a `.staged.json` sidecar was R-only; Python now
  has it, with the same five states (first stage, clean re-run, sandbox
  drift, forced re-stage, upstream changed) and the same error and
  warning text. Its progress notes ("staged from Z:", "verified") go to
  the `cso_toolkit.dw_io` logger, as elsewhere in the Python package, where R
  prints them; Python's warning filter shows a repeated UPSTREAM
  CHANGED warning once per call site, where R repeats it.
  `dw_use(stage = True)`, or `dw_autostage = True` in the session state,
  turns it on; reading in place stays the default. Both languages write
  the same sidecar, so a file staged in R verifies in Python and the
  other way round; a test checks Python against a sidecar laid out as
  R writes it. New parity case `stage_lifecycle` (Stata: gap).
  Handbook chapter 31 and appendices A and D updated; appendix D no
  longer says `dw_root` is R-only.

### Fixed

- **Python finds Z: on a mapped network drive (#225).** On Windows the
  path normaliser turns a mapped drive (`Z:/`) into its UNC form
  (`//server/share`), and the Z: and Teams mirror helpers then
  collapsed every `//`, leaving `/server/share/...`, a folder on the
  current drive. So `dw_save()` never wrote its Z: mirror and
  `dw_verify_z()` never found the Z: copy. The helpers now join the
  root and the relative path without touching the root. R was not
  affected.
- **The Python auditor's `io-open-write` rule now fires.**
  `test_scripts()` blanks string literals before matching, and the rule
  looked for a quoted file mode, so it could never match. It now flags
  `open()` called with an explicit mode (`open(p, "w")`,
  `open(p, mode="wb")`); `open(p)` alone is still left alone. First
  Python tests for the rule.
- **Python `dw_api_fetch()` no longer warns on every live fetch.** It
  passed `dw_save()` the `mirror_to_z` keyword that was removed in
  v0.4.0, so each fetch raised a DeprecationWarning; `dw_save()`
  mirrors to Z: on its own. R stopped passing it in v0.6.0.

### Documentation

- **Appendix G, "Cross-language parity", rewritten** as a full account
  of how R, Python and Stata are certified: the two layers (the CI
  round trip and the parity certificate), how a run works driver by
  driver, the comparison rules, every status, the 17 cases with their
  status per language, the certificate's fields and content hash, how
  to add a case, and the release gate.
- **Handbook, README and conformance README checked against the code.**
  A line-by-line pass compared every chapter and appendix with the R,
  Python and Stata sources and corrected what had drifted: examples
  that no longer ran (missing `cache_key`, a string where a list is
  needed, the README quick starts and Stata `dw_save` syntax), helpers
  still called R-only after their Python ports, Stata's sha256 and UTC
  sidecar fields, the `inrepo` pin (only a plain `inrepo` is exempt),
  the pre-push hook (it requires a check record), datalib's repository
  being public, the coverage matrix and function reference (every
  export now has a row), and the release chapter's stamp list. The
  Python vendoring example now uses the package layout; syncing a
  package copy is not supported yet (#230).

## v0.11.1 (2026-11-22)

A patch: `cso_toolkit_check()` now tells a producer to update with
`cso_toolkit_sync()`, which prints the release notes first, and no
longer asks for a manual re-pin after a pull. No API change; only
messages and docs differ. PR #214.

### Fixed

- **`cso_toolkit_check()` suggests `cso_toolkit_sync()` (R + Python;
  #213).** Its behind-target warning and both boxed notices named
  `cso_toolkit_pull()`, which skips the release notes, and the warning
  said to update `pulled_version` by hand, which `cso_toolkit_pull()` and
  `cso_toolkit_sync()` already do. They now give
  `cso_toolkit_sync(target_version = ...)`; the manual step is kept only
  for a re-vendor by hand. The vintage check in `templates/tools/check.R`
  says the same. Handbook chapters 34 and 44 and appendix C updated;
  chapter 44 no longer calls the sync helpers R-first.

## v0.11.0 (2026-11-22)

R, Python and Stata are now checked against each other. `sh tools/certify`
runs shared cases in all three languages and commits a parity certificate
when they agree; its first runs found four Stata bugs and an R CSV bug,
all fixed here. Stata reads the user's block of `user_config.yml` and
gains the multi-producer guards; Python gains the deposit and provenance
helpers; `dw_compare(diagnose = TRUE)` profiles where a mismatch comes
from. New repositories get check records (local checks that a pull request
verifies in seconds) and the AI-agent files, and the repository is a
Claude Code plugin marketplace. MINOR: new functions, arguments and
options. The behaviour a consumer may notice is listed under Changed. PRs
#175, #176, #188, #189, #193, #196, #198, #199, #201, #203, #205 and #208.

### Changed

- **R `dw_use()` reads a doubled quote in a quoted CSV field as one
  quote** (see Fixed, #192). A file written by `dw_save()` that holds `"`
  in a character column now reads back as written; values read earlier
  had `""`.
- **`dw_compare()` stops when both arguments resolve to the same file**
  (see Fixed, #111). It used to report a false "0 changed" for
  `dw_compare(sandbox_path, canonical_path)` in reviewer mode; pass the
  new data in memory.
- **Stata `dw_save` in a multi-producer project stops on an out-of-band
  change or a concurrent write unless `takeover`, and stops every such
  write without Stata's Python integration** (see Added, #168). Stata
  sidecars now record `sha256` and an ISO-8601 UTC `written_at`, and
  `user` follows R's order.
- **Python `dw_save()` writes a DataFrame in `metadata` as an array of
  records**, as R does (see Added, #152); it used to write its `str()`.

### Added

- **New repositories get the AI-agent files (#173, part C).**
  `create_research_project()` and `create_official_stats_project()` (R and
  Python, same bytes) now also write `AGENTS.md` (from
  `templates/agents/`, the project name filled in; official statistics add
  the embargo section), `CLAUDE.md` (`@AGENTS.md`), `decisions.md`, and
  `.claude/settings.json`: the cso-toolkit plugin, and a deny rule,
  `Edit(**/00_functions/**)`, so Claude Code cannot edit the vendored
  copy. Generated profiles (the scaffolders' and `create_profile()`'s, R
  and Python) print a notice when a Claude Code session
  (`CLAUDE_CODE_CHILD_SESSION=1`) runs as producer; nothing is blocked.
  Handbook chapters 46 (shared settings, the notice) and 40 (layout)
  updated.

- **Claude Code plugin with five skills (#173).** The repository is now a
  Claude Code marketplace (`.claude-plugin/marketplace.json`, name
  `unicef-cso`) with one plugin, `plugins/cso-toolkit/`: `new-project`,
  `provenance`, `check`, `review` and `update-toolkit`. Each skill is a short
  procedure that links to the handbook chapter holding the rules. Install
  with `claude plugin marketplace add unicef-drp/cso-toolkit` and
  `claude plugin install cso-toolkit@unicef-cso`; the plugin README has a
  test prompt per skill. `update-toolkit` runs `cso_toolkit_sync()` (a dry
  run first); `check` ends with `sh tools/check --record` (#174). The plugin
  is MIT-licensed: `LICENSE` now names `plugins/`, `.claude-plugin/`,
  `conformance/` and `tools/` in its code section.

- **Working with AI coding agents (handbook chapter 46 and templates; no
  helper code changes; #173).** The chapter sets out the instructions file
  every toolkit repository carries, what an agent may do (reviewer by
  default; no `takeover = TRUE`, deposits or releases without a person), what
  it may see (no microdata rows; no pre-release official figures), where
  project knowledge lives (`decisions.md`, not personal agent memory), how
  agent output is checked, parallel sessions in worktrees, and recording and
  disclosing AI use. Templates in `templates/agents/`: `AGENTS.md`
  (tool-neutral; the chapter includes it verbatim, so the two cannot drift),
  `AGENTS-official-stats.md` (the embargo section), `CLAUDE.md`
  (`@AGENTS.md`) and `decisions.md` (decisions and an AI-use table). Both
  `.gitignore` templates now ignore personal agent settings
  (`.claude/settings.local.json`, `CLAUDE.local.md`) in their shared secrets
  block.

- **Parity certificate: one local command that checks R, Python and Stata
  agree (#190).**
  - `sh tools/certify` runs the cases in `conformance/cases/` through a
    driver per language and compares the outputs:
    - values within a tolerance, against the fixture for round trips and
      against R otherwise;
    - for the other cases, a small record of what happened, against the
      answer the case expects.
  - The register in each case lists the languages that do not implement
    it (`gaps`) or are known to disagree (`divergences`), with the issue.
    A gap that closes or a divergence that resolves fails the run until
    the register is updated.
  - `--record` writes and commits `.parity/<content-hash>.json` when all
    three languages pass; the hash covers the implementations and the
    harness, not the docs. `--verify` checks for one without running any
    language. A new `Parity certificate` workflow runs it on pull
    requests into `main` and on demand.
  - Ten cases to start:
    - round trips through CSV and `.dta`, and edge values;
    - the `isid` refusal and the reviewer-mode API refusal;
    - the provenance sidecar and `dw_compare` counts;
    - `aggregate_data_v2`, version comparison and the multi-producer
      guard (R and Python).
  - Stata runs locally in batch, so #133's CI licence is not needed.
  - New handbook appendix *Cross-language parity*; chapter 44 adds the
    certificate to the release checklist.

- **Stata `dw_load_config` reads the user's block of `user_config.yml`
  (#180).** It reads the block named after the user first (`user()`, else
  `USERNAME`, `USER`, `c(username)`) and top-level keys as the fallback,
  as the R and Python profiles do. `dw_mode` resolves as
  `dw_mode_by_project` for the project (`project()`, else the repository
  folder's name), then `dw_mode`, with no default. A missing or invalid
  mode stops with error 459 and the YAML to add. Other blocks, such as
  `datalib:`, are still skipped. New parity case `config_user_block`: six
  configurations, the same mode in R, Python and Stata. New local test
  `stata/tests/test_config_user_block.do`.

- **Stata: the collaboration model and the multi-producer guards (#168).**
  New `dw_collaboration.ado` finds and validates `cso_project.yml` (walking
  up to the repository root) and caches `$dw_collaboration_model`,
  `$dw_project_file` and `$dw_session_start`. In a multi-producer project,
  outside reviewer mode, `dw_save` stops on an out-of-band change or a
  concurrent write unless the new `takeover` option, does not count a
  committed, unmodified write as concurrent (#178), prints a note on a
  follow-on write, and records the lineage fields (`collaboration`,
  `previous_*`, `git_branch`, `git_commit`, `takeover`), as R and Python
  do. The hashing, timestamps, sidecar reading and git checks run through
  Stata's Python integration (Stata 16+), in `dw_stata_helpers.py` shipped
  next to the `.ado` files (vendor it with them). Without Python a
  multi-producer write stops unless `takeover`. With Python every Stata
  sidecar now records `sha256` and an ISO-8601 UTC `written_at` (#191),
  and `user` follows R's order (`USERNAME`, `LOGNAME`, `USER`, `LNAME`).
  `dw_set_collaboration` stays R and Python. Tests:
  `stata/tests/test_collab_guards.do`, `stata/tests/test_dw_stata_helpers.py`;
  the parity cases `collab_out_of_band` and `provenance_sidecar` now pass
  in Stata.

- **Python: `dw_fetch_inputs()`, `dw_check_deposit()`,
  `dw_read_provenance()` and `dw_provenance_diff()` (#152).** Ports of the R
  helpers, with the same arguments, statuses and envelopes; they return
  DataFrames (the manifest, the report) and dicts (the sidecar, the diff).
  `dw_save()` now writes a DataFrame in `metadata` as an array of records,
  as R does, so the manifest can be recorded as `metadata={"inputs": ...}`;
  `dw_read_provenance()` reads arrays of records back as DataFrames. Tests
  mirror R's D1-D14 and P1-P9. Stata routes via R or Python, recorded in the
  coverage matrix. New parity cases `deposit_fetch_inputs` and
  `provenance_diff_status` (R and Python agree; Stata a listed gap).

- **`dw_compare(diagnose = TRUE)` and `dw_diff_profile()` (R + Python;
  #111).** A profile of where a mismatch comes from:
  - which value columns differ;
  - the absolute and relative quantiles of each numeric column's drift;
  - the top key values of the changed, added and removed rows.

  It is printed, attached as `$profile`, and written as
  `<label>_profile.txt` with `write_report_to`. Lifted from DW-Production's
  `.dw_diff_profile()`, which can now be dropped. Parity case
  `compare_diagnose`; Stata keeps `r(col_changed)`.

- **Check records: local checks verified on GitHub at almost no Actions
  cost (#174).** The templates gain:
  - `sh tools/check --record` (new wrapper `templates/tools/check`, which
    also starts R without Git Bash's `HOME` on Windows): on a clean tree, a
    run in which nothing fails commits `.checks/<content-hash>.json`, the
    hash being git's tree ID without `.checks/`;
  - a pre-push hook that verifies the record by default (`MODE=verify`, no
    R) or runs the checks (`MODE=run`);
  - `check-record.yml`, the one workflow on by default: pull requests into
    `develop` and `main`, about 10 seconds, no R, with `EXEMPT_PATHS` for
    bot pull requests that only touch generated files;
  - `.checks/README.md`, a `.gitignore` re-include for `.checks/*.json`
    and `tools/check` pinned to LF in `.gitattributes`.

  `create_research_project()` and `create_official_stats_project()` write
  them all and print the branch-protection steps. The project READMEs and
  CONTRIBUTING files now say `sh tools/check --record`. Handbook chapter 45
  gains a "Check records" section with the branch-protection settings and
  the Windows note. cso-toolkit itself keeps its parity certificate.

### Fixed

- **`dw_compare()` no longer compares a file with itself (R, Python,
  Stata; #111).** In reviewer mode `dw_use()` reads a sandbox path
  network-first from the canonical deposit, so
  `dw_compare(sandbox_path, canonical_path)` read the deposit twice and
  reported a false "0 changed". When both arguments resolve to the same
  file it now stops with a `[cso_toolkit.dw_compare]` envelope that says to
  pass the new data in memory; Stata checks the literal paths. Parity case
  `compare_same_file`.
- **R `dw_use()` read a doubled quote in a quoted CSV field as two quotes
  (#192).** `data.table::fread()` keeps `""` as two characters (data.table
  #1109, #4779, open upstream since 2015), so `"say ""hi"""` read as
  `say ""hi""`, and every `dw_save()` / `dw_use()` round trip doubled the
  quotes again. Python and Stata read `say "hi"`. `dw_use()` now turns each
  `""` in a character column back into `"` (CSV, TSV, TXT; skipped with
  `quote = ""`). Found by the parity certificate; its R divergence on
  `io_edge_values` is gone.
- **Stata `dw_compare` stopped on every call** with "code follows on the
  same line as close brace": a `} else {` on one line, there since the
  command was added in May 2026. Found by the parity certificate.
- **Stata `dw_save` stopped on every call that wrote a sidecar (the
  default), after writing the `.dta`.**
  - The JSON escaping expanded to `subinstr(..., """, ...)`, which is
    invalid syntax.
  - The sidecar's `file write` lines used a `_q` directive that does not
    exist, so `"path"` held other text.
  - Quoted `title()`, `producer()`, `sources()` and `metadata()` values
    were written with their quotes or lost.

  Sidecars are now valid JSON. The `isid` and missing-folder errors carry
  the `[cso_toolkit.dw_save]` envelope. Found by the parity certificate.
- **R `dw_api_fetch()` in reviewer mode, on a cache miss, stopped without
  the envelope.** It called `dw_require_no_api(api_name =, reason =)`,
  which only a generated profile defines, as `function(context = NULL)`:
  "could not find function" without a profile, "unused arguments" with
  one. It refused the network call either way. An internal
  `.dw_require_no_api()` now raises the `[cso_toolkit.dw_api]` envelope,
  as Python does.
- **`cso_toolkit_diff()`, `cso_toolkit_pull()` and `cso_toolkit_sync()`
  can update a vendored `README.md` (R + Python).** Listed under
  `vendored:`, it follows the other files: `r/R/README.md` when they are
  all `*.R`, `python/src/README.md` when they are all `*.py`; a list with
  both stops with an envelope. It used to stop the call ("Cannot tell
  where the vendored file README.md lives"), so the first sync of
  DW-Production left its README at v0.9.1. A README the manifest does not
  list is left alone, as before: scaffolded repositories keep their own.

## v0.10.0 (2026-11-21)

The first release a consumer repository can update *to* in one call,
and the first that can start one. `cso_toolkit_sync()`, with working
`cso_toolkit_diff()` and `cso_toolkit_pull()`, updates a vendored copy
from a release tag; `create_research_project()` and
`create_official_stats_project()` write a new repository's floor; a
project can declare itself multi-producer in `cso_project.yml`, and
`dw_save()` then guards against out-of-band and concurrent writes;
templates and guidance cover repository hygiene and local-first CI; and
`cso_toolkit_check()` warns when the vendored copy is behind a target
version. MINOR: new functions, arguments and optional files. The
behaviour a consumer may notice is listed under Changed. The v0.10.0
section prepared on 2026-11-19 was never tagged; it is folded in here.
PRs #163, #165, #167, #169, #172, #181 and #182.

### Changed

- **Python: `cso_toolkit.cso_toolkit_sync` is now the function**, not the
  module (see Fixed, `cso_toolkit_diff()` and `cso_toolkit_pull()`).
  Import the module with
  `importlib.import_module("cso_toolkit.cso_toolkit_sync")`.
- **Generated profiles read the user's block of `user_config.yml`, and
  the R profile no longer calls `install.packages()`**: a missing package
  stops the session with the list to install (see Fixed,
  `create_profile()`). Profiles generated earlier keep the old behaviour
  until regenerated.
- **`official-stats.gitignore` ignores `**/013_wrkdata/**` outright and
  keeps only the provenance of `**/011_rawdata/**`** (see Added, the
  repository scaffolders). Files a repository already tracks there stay
  tracked; new ones are ignored.

### Added

- **Repository hygiene and CI guidance for consumer repos (docs and
  templates only; no helper code changes).**
  `docs/gitignore_guidelines.md` sets the rule (data never enter git; their
  `.provenance.json` sidecars always do; sidecars of microdata kept outside
  the repo go under `data/provenance/<path>/`), explains the
  `data/**` + `!data/**/` re-include pattern, and shows how to verify
  (`git check-ignore -v`, `git ls-files -i -c --exclude-standard`,
  `git rm --cached`). Templates: `templates/gitignore/research-project.gitignore`
  (git is the canonical store for results: small tables and figures tracked
  with sidecars) and `official-stats.gitignore` (DW sector pipelines, SDMX /
  data.unicef.org publication, survey processing: pre-release figures are
  embargoed, so output folders are ignored outright, sidecars included, and
  the release PR commits `releases/<vintage>/output_manifest.csv` plus the
  deposited files' sidecars after publication). Both ignore reviewer
  artefacts (`sandbox/`, `*.staged.json`); their shared blocks are tagged
  `[shared]` and `r/tests/testthat/test-gitignore-templates.R` keeps them
  identical. `docs/ci_cd_guidelines.md` sets ten design
  principles, local first (checks run locally with one command; CI never
  needs real data; merges gated by the check record, required status
  checks opt-in; a regression test per bug fix; least privilege; Linux by
  default) and a tiered menu. `templates/tools/check.R` runs every check
  with `Rscript --no-init-file tools/check.R` (tracked data, secrets and
  embargoed outputs; files over 50 MB; gitleaks secret scan when
  installed; sidecar validation; `test_scripts()` contract audit and the
  `.toolkit_manifest.yml` / `cso_toolkit_check()` vintage check from the
  vendored `00_functions/`; testthat; opt-in lintr and manuscript build),
  with PASS / FAIL lines and a non-zero exit on failure;
  `templates/hooks/pre-push` runs it before every push. The workflows in
  `templates/workflows/` (`ci-hygiene.yml`, `ci-contract-audit.yml`,
  `ci-r-tests.yml` with an R CMD check variant, `ci-manuscript.yml`) call
  the same script and are opt-in: by default they run on manual dispatch
  and on pull requests into `main` only, with the block that switches every
  push and pull request back on. `templates/testthat/` is a runnable
  testthat skeleton for non-package projects (reviewer-mode runner, helpers,
  an example regression test, a synthetic fixture). New handbook chapter
  45, *Continuous integration and repository hygiene*.

- **Project-level collaboration setting: single- or multi-producer (R +
  Python)** — session modes stay per person (`dw_mode: producer | reviewer`);
  how many people may produce is now a property of the project, committed
  as `cso_project.yml` at the repository root (`schema: cso_project/1`,
  `collaboration: single-producer | multi-producer`, `collaboration_since`,
  optional `members`; template in `templates/cso_project.yml`). No file means
  `single-producer`: existing projects and their sidecars are unchanged.
  - `dw_collaboration()` resolves the model once per session (walking up
    from `rootFolder` / the working directory to the repository root) and
    caches `dw_collaboration_model`, `dw_project_file` and
    `dw_session_start`.
  - In a `multi-producer` project, `dw_save()` (non-reviewer sessions) stops
    with a `[cso_toolkit.dw_save]` envelope before replacing an output whose
    bytes no longer match its sidecar (out-of-band change) or that another
    user wrote after the session started (concurrent write), unless the new
    `takeover = TRUE`. A write that follows another producer's only prints a
    note. Sidecars gain `collaboration`, `previous_sha256`, `previous_user`,
    `previous_written_at`, `git_branch`, `git_commit` and, when used,
    `takeover`.
  - `dw_set_collaboration(model, root, members, baseline = TRUE)` writes the
    file and adds a `baseline` object to every existing `*.provenance.json`
    without changing `sha256` or any other field, so switching midway raises
    no alarms and leaves no lineage gap. Idempotent; refused in reviewer
    mode. Commit its result as one reviewed PR.
  - `dw_api_fetch()`: in a multi-producer project, a refresh over another
    user's cache says so and keeps `metadata.previous_fetch`; new `takeover`
    argument forwarded to `dw_save()`.
  - `create_profile()` emits a block that resolves and prints the model;
    `review_profile()` warns when a multi-producer repository's profile lacks
    it.
  - `dw_collaboration()` and the guards live in `dw_io.R`, so consumers that
    vendor only `dw_io.R` honour a multi-producer project;
    `dw_set_collaboration()` is in the new optional `dw_project.R`.
  - Stata: not yet; `dw_save.ado` ignores `cso_project.yml`
    ([#168](https://github.com/unicef-drp/cso-toolkit/issues/168)).
  - Docs: handbook chapter "Roles and the mode contract" (new section
    "Collaboration model"), Appendices A–D, `docs/mode_contract_integration.md`,
    `docs/dw_io_reference.md`, README.

- **Start a new repository: `create_research_project()` and
  `create_official_stats_project()` (R + Python, same files byte for
  byte).** One call writes the toolkit's floor for a new repository from
  the shipped templates: the matching `.gitignore` (template bytes), a
  `.gitattributes` that keeps the hook, the vendored helpers and the
  provenance sidecars LF in every clone,
  `tools/check.R` and `.githooks/pre-push`, `tests/testthat.R` with the
  helper and a starter `test-project.R` (cso_project.yml parses; every
  input manifest row has a sidecar with the same sha256; reviewer mode),
  `cso_project.yml` (`collaboration` is required, with no default, as
  `dw_mode` has none; optional `members`), `profile_<project>.R` (from
  `templates/profile/`: reads the user's block of `user_config.yml`,
  resolves `dw_mode` as `dw_mode_by_project[[<project>]]` then `dw_mode`
  with no default, sources the vendored helpers with `zzz.R` first, never
  installs packages, sets the sentinel; the official-statistics profile
  also derives the deposit paths from `dw_mode` and checks the Z: mirror;
  `review_profile()` passes both), README and CONTRIBUTING
  skeletons with the first-clone steps, and the provenance policy
  (`data/README.md` + `data/input_manifest.csv` for research,
  `inputs/README.md` + `inputs/input_manifest.csv` for official
  statistics). Research layout: `R/`, `data/provenance/`, `output/`,
  `paper/`, `references/`, `docs/`. Official-statistics layout, aligned
  with DW-Production and the deposit's stage numbering:
  `00_documentation/`, `00_functions/`, `01_dw_prep/` (`010_metadata/`
  committed, `011_rawdata/` ignored but for READMEs, sidecars and
  manifests, `012_codes/`, `013_wrkdata/` ignored outright), `inputs/`,
  `releases/`, `_config_template/user_config.yml`, with `OUTPUT_DIRS`
  (embargo, `013_wrkdata` included), `DATA_DIRS` (`011_rawdata` added)
  and `AUDIT_PATHS` set in `tools/check.R`. `official-stats.gitignore`
  now ignores `**/013_wrkdata/**` with the other output folders and keeps
  only the provenance of `**/011_rawdata/**`, the folders where
  `create_sector_script()` drivers read and write. `tools/check.R` gains
  `AUDIT_MODE`: `"blocking"` (the template default, kept for official
  statistics) fails the run on a contract-audit violation, `"advisory"`
  (set for research projects, whose first scripts read data directly)
  reports the violations as `[WARN]` without failing. Options: `vendor = TRUE` copies
  the helpers into `00_functions/` from a release tag of a git clone of
  cso-toolkit (`toolkit_source`, or `CSO_TOOLKIT_ROOT`; the tag is
  `toolkit_version`, by default the clone's latest `vX.Y.Z` tag), reading
  them from the tag's commit with `git cat-file`, never from the working
  tree, and writes `.toolkit_manifest.yml` with the tag as
  `pulled_version` and its commit as `pulled_commit`; a missing tag stops
  the call before anything is written (without vendoring, `tools/check.R`
  leaves out `contract-audit` and `vintage` until the helpers are
  vendored);
  `workflows = TRUE` adds the opt-in GitHub Actions workflows (default
  off); `git = TRUE` runs `git init` with `develop` as the first branch,
  sets `core.hooksPath` and stages the hook as executable (no commit,
  remote or push). Nothing is written if a target file exists with
  different content unless `overwrite = TRUE`; identical files are left
  alone. Returns the files with their status. The skeleton files live in
  `templates/project/`; the R and Python packages ship copies
  (`r/inst/templates/`, `python/src/templates/`), refreshed by
  `python tools/sync_templates.py`, and both test suites fail while a
  copy differs. Stata: none (run R or Python once). New handbook chapter
  *Starting a new repository*.

- **`cso_toolkit_sync()`: update the vendored toolkit in one call (R +
  Python).** Resolves the target (the latest release, or `target_version`);
  says "up to date" and stops when `pulled_version` is already there;
  otherwise prints the upstream `NEWS.md` sections, read from the target
  tag, for every version after `pulled_version` up to the target, marking
  with `!!` the entries under Breaking or Changed headings; then compares
  and pulls as `cso_toolkit_pull()` does. It is the call the docs point
  to. Stata: none.

- **Latest-tag lookup falls back to `git ls-remote` (R + Python).** After
  the gh CLI and the GitHub API, the lookup used by `cso_toolkit_check()`
  and the sync helpers runs `git ls-remote --tags --refs
  https://github.com/<source>.git` and takes the highest `vX.Y.Z` (no
  pre-releases; compared numerically, so `v0.10.0` > `v0.9.1`). Git over
  HTTPS works where UNICEF proxies block `api.github.com`.

- **`cso_toolkit_check()` warns loudly when the vendored copy is behind a
  target version (R + Python)** — new `target_version` argument and optional
  manifest key `target_version:`. The comparison is offline, so it runs in
  producer **and** reviewer mode. When the pinned `pulled_version` is behind
  the target, it raises a `[cso_toolkit.cso_toolkit_check]` warning carrying
  the exact `cso_toolkit_pull(target_version = "...")` command (even with
  `quiet = TRUE`) and, with `quiet = FALSE`, prints a boxed alert. Reviewer
  mode only warns: no network call, no file change. A newer upstream tag
  (producer mode) now also shows a boxed notice with the commands, but does
  not warn. The result gains `target_version`, `target_source` and
  `behind_target`. Documented in the manifest template, the vintage-sync
  chapter and the error taxonomy.
  ([#106](https://github.com/unicef-drp/cso-toolkit/issues/106), item 4)

### Fixed

- **`cso_toolkit_diff()` and `cso_toolkit_pull()` are implemented (R +
  Python)** — both were stubs that printed "not yet implemented" /
  "implementation TBD". They read a release tag, never a working tree:
  from a local clone given as `toolkit_source` (or `CSO_TOOLKIT_ROOT`)
  with `git cat-file`, without fetching or changing it, or else from a
  shallow `--no-checkout` clone of the tag from GitHub into a temporary
  folder. `*.R` files map to `r/R/`, `*.py` to `python/src/`.
  `cso_toolkit_diff()` returns one row per vendored file with status
  `unchanged` / `changed` / `local_edit` / `missing_upstream` /
  `missing_local` and both sha256s (CRLF-only differences are not
  changes; a file that differs from what `pulled_version` shipped is a
  local edit); with a local clone it also runs in reviewer mode.
  `cso_toolkit_pull()` gains `toolkit_source` and `allow_downgrade`;
  refuses uncommitted changes in the vendored folder, a downgrade, and
  `confirm = TRUE` in a non-interactive session; reports "already at" for
  the same tag (warning when the tag moved from `pulled_commit`); skips
  local edits, keeps files gone upstream (warning), writes the rest
  atomically, asking per file; and re-pins the manifest by editing lines
  in place (`pulled_version`, `pulled_commit`, the existing `pulled_date`
  or `pulled_at`, `pulled_by`, hashes of an existing `files:` block), so
  comments and other keys survive. The git and release-tag helpers moved
  from `create_project.R` / `.py` into `cso_toolkit_sync.R` / `.py`, which
  consumers vendor on their own. In Python, `cso_toolkit.cso_toolkit_sync`
  is now the exported function; import the module with
  `importlib.import_module("cso_toolkit.cso_toolkit_sync")`.

- **Multi-producer guards: two false alarms and an empty user (R + Python;
  #178).** `dw_save()` in a multi-producer project no longer stops on:
  - a text output that differs from its sidecar only in line endings (a
    CRLF checkout of an LF file, or the reverse, from `core.autocrlf` or
    from R writing CRLF on Windows). It prints a note instead. A real
    change is still an out-of-band change;
  - a newer write by a co-author whose output and sidecar are committed
    and unmodified in git. That write reached the session through a pull,
    so the session builds on it. Untracked or modified outputs, such as
    deposits and shared folders, keep the concurrent-write check.

  R now records the user from `USERNAME`, then `LOGNAME`, `USER`, `LNAME`
  and the system user, the same order as Python. On macOS and Linux, R
  sidecars used to record `"user": ""`, so the concurrent-write check
  never fired there. Scaffolded repositories' `.gitattributes` adds
  `output/** -text`, so tracked outputs keep the bytes their sidecars
  hash.

- **`create_profile()` reads the user block of `user_config.yml` (R +
  Python)** — the generated profile read `user_config$dw_mode` at the top
  level, while DW-Production's `_config_template/user_config.yml` (the
  file every CSO project shares) nests each person's settings under their
  user name, so a profile generated for a new project stopped with "must
  set dw_mode" for a correctly configured user. The profile now reads
  `user_config[[USERNAME]]` first and top-level keys as a fallback,
  resolves `dw_mode` as `dw_mode_by_project[[<repo>]]`, then `dw_mode`
  (mirroring DW-Production's `dw_mode_by_sector` precedence; still no
  default), sets `dw_apis_allowed`, and stops with an error that shows the
  exact YAML to add, user name filled in. The R profile no longer calls
  `install.packages()`: a missing package (yaml included) stops the session
  with the list to install. `review_profile()` gains a check, "User block
  in user_config.yml", that warns on a profile reading top-level keys only.
  Tests run generated profiles in a child process against user-block,
  per-project, flat and missing configurations. Handbook chapters 22 and
  35 updated (chapter 22 had documented the flat layout).

- **`dw_api_fetch(refresh = TRUE)` replaces an existing cache (R + Python)** —
  the refresh reached `dw_save()` with the default overwrite setting and
  stopped at the overwrite gate in producer mode, so the documented refresh
  never replaced an existing cache. A refresh now passes `overwrite = TRUE`
  (and `force = TRUE` in R) when the cache exists. Without `refresh` an
  existing cache is still read and never replaced.

- **`tools/check.R` template: header in a repository without commits** —
  the header line printed git's "fatal: Needed a single revision" in place
  of the commit; it now says `(none yet)`.

- **`cso_toolkit_check()` compares versions numerically (R + Python)** — tags
  were compared as strings for inequality, so `0.10.0` vs `0.9.1` and a
  vendored copy *ahead* of the latest tag were both reported as "newer tag
  available". Versions now compare as dotted numbers (leading `v` and
  pre-release suffix stripped); `inrepo` pins are never behind. The R alert
  no longer prints `pinned vv0.9.0`.
- **Reviewer mode no longer skips the whole check** — it skips only the
  upstream poll. Without a target version it still returns `NULL`, as before.

## v0.9.1 (2026-11-19)

Patch: generated profiles no longer risk hanging on a dead-mapped Z:
drive, and the vendored package READMEs keep working links.

### Fixed

- **Generated profiles no longer risk hanging on a dead-mapped Z: drive (R +
  Python)** — `create_profile(include_z_drive_check = TRUE)` emitted
  `dir.exists("Z:/")` (R) / `Path("Z:/").is_dir()` (Python), which on Windows
  blocks for the full SMB timeout (tens of seconds to minutes) when the
  drive letter is mapped but unreachable, e.g. off VPN. The generated profile
  now defines a timeout-bounded probe (`.dw_drive_available()` /
  `_dw_drive_available()`: `vol` in a child process capped at 3 s for drive
  letters, a plain directory check otherwise), mirroring DW-Production's
  profile. New tests: `test-create-profile-z-probe.R` (Z1–Z4) and
  `test_profile_z_probe.py`.
  ([#106](https://github.com/unicef-drp/cso-toolkit/issues/106), item 3)
- **Vendored package READMEs no longer carry broken links (R, Python,
  Stata)** — `r/R/README.md`, `python/src/README.md` and
  `stata/src/README.md` linked to the rest of the repo with relative paths
  (`../../NEWS.md`, `../../templates/.toolkit_manifest.yml`, …) that do not
  exist once the folder is vendored into a consumer's `00_functions/`. The
  19 links now point at the same files on GitHub (`main`), so they resolve
  both upstream and in a vendored copy.
  ([#106](https://github.com/unicef-drp/cso-toolkit/issues/106), item 2)

## v0.9.0 (2026-11-19)

Inputs kept out of Git, verified against the deposit; runs compared from
their provenance sidecars.

### Added

- **`dw_fetch_inputs()` and `dw_check_deposit()` (R only)** — for pipelines
  whose raw inputs are kept out of Git in a local folder that mirrors a
  folder of the canonical deposit (Teams `060.DW-MASTER` and its Z: mirror).
  `dw_fetch_inputs()` copies deposit-only inputs into the local folder
  (Z: preferred, each copy SHA-256-verified, atomic rename as in
  `dw_stage()`), or reads them in place with `copy = FALSE`; stops when Teams
  and Z: disagree; by default (`gitkeep = TRUE`) mirrors the folder layout
  locally with a `.gitkeep` in every folder so it stays visible; and returns
  an input manifest (file, path, SHA-256, origin) to pass to `dw_save()`'s
  `metadata`. `dw_check_deposit()` proves every local input has an identical
  copy on Teams or Z:. Both only read the deposit, so they behave the same in
  producer and reviewer sessions. Python and Stata siblings are planned
  ([#152](https://github.com/unicef-drp/cso-toolkit/issues/152)).
- **`dw_read_provenance()` and `dw_provenance_diff()` (R only)** — read the
  `.provenance.json` sidecar that `dw_save()` writes, and compare two runs of
  the same output from their sidecars alone: `reproduced` (same inputs and a
  byte-identical output), `output_changed` (same inputs, different output;
  warns), `inputs_changed` (lists added / removed / changed inputs),
  `first_run`, or `no_input_record`. Inputs are compared through a
  `metadata$inputs` record (file + SHA-256), such as the manifest returned by
  `dw_fetch_inputs()`. Use `dw_compare()` next for the record-level diff.
  Python and Stata siblings are planned
  ([#152](https://github.com/unicef-drp/cso-toolkit/issues/152)).
  ([#153](https://github.com/unicef-drp/cso-toolkit/pull/153))

### Documentation

- **The four functions are documented wherever their IO-contract siblings
  are** — the IO contract chapter (with R / Python / Stata tabs), the error
  taxonomy (each envelope and its Fix), the provenance schema (the
  `metadata.inputs` record), the glossary (new "Deposit check" and "Input
  manifest" entries), the roles tables, the README and the DBM submission
  template. ([#155](https://github.com/unicef-drp/cso-toolkit/pull/155))

### Fixed

- **`dw_toolkit_version()` reported `"0.6.0"` in v0.7.0 and v0.8.0** — the
  R (`r/R/dw_io.R` header, docstring, return value) and Python
  (`python/src/dw_io.py` `_TOOLKIT_VERSION`) stamps were not bumped in those
  two releases, so `dw_stage()`'s `.staged.json` sidecars and `dw_publish()`
  payloads written under them record `0.6.0` (`dw_save()`'s
  `.provenance.json` does not carry the toolkit version). Both now report
  `0.9.0`; a `0.6.0` stamp written after 2026-07-12 means "v0.6.0, v0.7.0 or
  v0.8.0".

## v0.8.0 (2026-07-13)

Python parity: the canonical `dw_*` surface now resolves in Python.

### Added

- **Python `dw_*` aliases + `dw_root` + `dw_default_unicef_allowlist`** — closes
  the no-behavior parity gap where the canonical `dw_`-prefixed spellings raised
  `ImportError` in Python. Python now exports a `dw_`-prefixed alias for every
  dual-named helper (`dw_aggregate_data`, `dw_test_scripts`, …), plus `dw_root()`
  (the mode-aware `wrk`/`raw`/`meta` root) and `dw_default_unicef_allowlist()`
  (the remote-URL freeze patterns) — so the canonical spelling resolves
  identically in R and Python.

### Fixed

- **Dashboard workflow deploys from `develop` only** — deploys triggered from
  `main` failed the `github-pages` environment branch policy (which allows only
  `develop`); the `main` trigger is removed so the nightly dashboard deploy no
  longer fails after a release lands on `main`.
  ([#142](https://github.com/unicef-drp/cso-toolkit/pull/142))

## v0.7.0 (2026-07-12)

Handbook, ecosystem, and the executed conformance gate.

### Added

- **The handbook became _The CSO Handbook_** — the DW-Production manual is now the
  umbrella for the three-tier CSO analytics ecosystem. Two new parts: **Part V —
  The Microdata Archive (datalib)** (the archive/catalogue/tool model, the IHSN
  folder grammar, and the `datalib_*` API + conformance) and **Part VI — The
  Ecosystem** (the three-tier taxonomy + membership gate, plus a `unicefData`
  chapter). Adds Appendix F (curated third-party functions); appendices A/C/D/E
  amended; vendored pinned partials under `book/includes/`.
- **Cross-language conformance harness** (`conformance/`, CI-gated): the R and
  Python siblings round-trip a shared fixture and a comparator asserts
  value-equality within `1e-9` — parity is now **executed**, not just asserted.
  (The Stata leg awaits a `STATA_LIC` runner, issue #133.)
- **`dw_map_drive`** — maps the team network drive (default `Z:`) from the new
  `dwZDrive` / `dwZDriveUNC` config keys via `dw_load_config`, using `net use`
  (Windows-only; safe by default, with `force` / `dryrun` / `discover`). The
  toolkit port of datalib's `mapzdrive` — the drive-mapping half of the
  onboarding-migration story, now under the `dw_*` prefix.

### Fixed

- **`dw_load_config`** — an **indent guard** so a shared
  `~/.config/user_config.yml` can carry a `datalib:` block alongside the
  toolkit's flat keys without the parser mis-adopting a nested key (e.g. a
  `datalib` block's `sandboxRoot`) as a toolkit global; and a **pre-existing
  crash** (`r(133)`) on any double-quoted value — the `teamsWrkData: "C:/…"`
  form the schema documents (#138).

## v0.6.0 (2026-07-01)

Feature + robustness release for the `dw_api_fetch` / `dw_save` producer path:
a new `api = "csv"` fetcher plus two producer-path bug fixes.

- **`dw_api_fetch()` cache write fixed** — dropped the removed `mirror_to_z`
  argument from the internal `dw_save()` call. `dw_save`'s `...` is forwarded to
  the writers, so `mirror_to_z = TRUE` reached `.write_csv` / `saveRDS` and raised
  `unused argument`, crashing **every** producer cache write _after_ the live
  fetch — so nothing was cached and reviewer-mode reproducibility silently
  degraded to live reads. (Producer-mode Z: mirroring has been automatic since
  v0.4.0.)
- **`dw_api_fetch(api = "csv")`** — new fetcher for flat CSV-at-a-URL endpoints
  that `github_raw` (GitHub-only) and `http` (raw text, no round-trip) don't
  cover: SDMX REST-CSV, World Bank Data360 file URLs, ILOSTAT rplumber
  `format=.csv`. Caches as a parsed frame (`.dw_api_default_ext("csv") == "csv"`).
  Usage: `dw_api_fetch(api = "csv", cache_key = "...", url = "...")`.
- **`dw_save()` atomic-rename resilience** — the primary `file.rename(tmp, path)`
  now retries up to 5× with exponential backoff (0.25 / 0.5 / 1 / 2 s) before the
  terminal `stop()`. On Windows the same-directory rename can fail transiently
  while OneDrive sync or an AV scan briefly holds the destination locked; a single
  attempt turned that transient lock into a hard write failure.

## v0.5.1 (2026-06-28)

Documentation release — no code changes to the R / Python / Stata helpers.

- **The CSO Toolkit Handbook** — a 20-chapter Quarto book documenting the
  cross-language contract (R · Python · Stata), published to GitHub Pages
  (<https://unicef-drp.github.io/cso-toolkit/handbook/>).
- **Flow diagrams reoriented** wide → long (`flowchart LR` → `flowchart TD`)
  in the README and `docs/` for narrow-context readability.
- **Citation + Zenodo registration** — `CITATION.cff`, `.zenodo.json`, and a
  "How to cite this work" page crediting 12 authors + 9 editors; a Zenodo DOI
  is reserved on this release tag.
- **Handbook cover** added under `book/images/`.
- **LICENSE** — CC BY 4.0 scope extended to include `book/` (the handbook source).
- **Versions aligned** to 0.5.1 across `r/DESCRIPTION`, `python/pyproject.toml`
  (previously lagging at 0.4.0), `CITATION.cff`, and `.zenodo.json`.

## v0.5.0 (2026-06-21)

- **`dw_use(sheet = NULL)` reads every sheet of an `.xlsx`** into a named
  list of data frames (read-all-sheets). The default `sheet = 1` is
  unchanged, so single-sheet callers are unaffected. Multi-sheet reference
  workbooks now resolve in one mode-aware `dw_use` call instead of a
  `getSheetNames()` + per-sheet loop.
- **`dw_is_canonical()` now recognises the `dwZDrive` (Z:) root.** The Z:
  drive is an exact carbon-copy mirror of the Teams canonical deposit, so an
  explicit Z: path short-circuits the reviewer read resolver and runs the Z:
  integrity check (previously it fell through to the repo-local fallback
  branch with a spurious provenance warning, and skipped the Z: check).
- **`test_scripts()` `io-xlsx` rule extended** to also flag `getSheetNames`,
  `excel_sheets`, and `loadWorkbook` (sheet-enumeration that bypasses
  `dw_use`); the suggestion points at `dw_use(sheet = NULL)`.
- **`dw_compare()` handles degenerate sides gracefully.** A missing/unreadable
  `reference` (e.g. a first producer deposit with nothing in Teams/Z) is now
  treated as empty **with a warning** instead of `stop()`ping; an empty/0-row
  `current` (no data loaded in memory) and an empty `reference` each emit a
  warning so an all-removed / all-added delta isn't reported silently. Both
  sides empty still stops. Roxygen documents the reviewer-mode caveat that
  `current` should be passed in memory (a wrk-rooted path is canonical-redirected).
- **`dw_save()` confirms before overwriting a producer deposit.** Overwriting an
  EXISTING producer deposit now requires confirmation: interactively `dw_save()`
  prompts `[y/N]`; a non-interactive run stops unless `force = TRUE` is passed
  (a deliberate automated re-deposit). Reviewer-mode sandbox writes are
  unchanged. **Migration:** non-interactive producer pipelines that re-deposit
  must add `force = TRUE` (or run interactively).

## v0.4.11 (2026-06-14)

**Verbose/debug convention extended to every worker function.** The `verbose` /
`debug` controls introduced in v0.4.10 (for the `dw_*` I/O helpers) now cover the
remaining exported workers: `aggregate_data`, `aggregate_data_v2`,
`apply_time_window`, `generate_agg_footnote`, `create_profile`,
`create_sector_script`, `create_dw_sector_script`, `cso_toolkit_check`,
`cso_toolkit_diff`, `cso_toolkit_pull`, `generate_markdown_report`,
`process_all_csv_files` — each gains `verbose = NULL` / `debug = NULL` with
start/result messages (`[cso_toolkit.<fn>]`) and debug traces. `review_profile()`
and `test_scripts()` keep their existing `verbose` and gain `debug`. The `dw_*`
aliases inherit it automatically, so **every exported function now honours the
convention**.

## v0.4.10 (2026-06-14)

**`aggregate_data_v2()` gains a `"total"` method** for additive count /
stock indicators (refugees, displaced persons, births): the regional and
global value is the additive sum of the country values (`sum(value)`),
distinct from `"sum"` which returns a population-weighted rate
(`sum(value) / sum(weight) * 100`). (#98)

**Toolkit-wide `verbose` / `debug` convention.** Every public `dw_*` helper now
takes optional `verbose` and `debug` arguments so a database manager, reviewer,
or publisher can quiet a run, narrate progress, or open up internals when
troubleshooting — without editing toolkit code.

- New foundation in `dw_io.R`: `.dw_v()` / `.dw_d()` / `.dw_vd()` resolve a
  per-call `NULL` against `options(dw.verbose, dw.debug)` (defaults `TRUE` /
  `FALSE`; `debug` implies `verbose`); `.dw_msg()` / `.dw_dbg()` emit to
  `stderr` with `[cso_toolkit.<fn>]` / `[cso_toolkit.<fn>:debug]` prefixes.
- New exported setter `dw_verbosity(verbose = , debug = )` flips the session
  options for a whole session.
- Entry-point helpers (`dw_save`, `dw_use`, `dw_stage`, `dw_compare`,
  `dw_merge`, `dw_isid`, `dw_verify_z`, `dw_api_fetch`, `dw_api_cached`,
  `dw_api_inventory`, `dw_pop`, `dw_regions`, `dw_nestweight`, `dw_publish`)
  gain `verbose = NULL` + `debug = NULL`, with start/result messages and debug
  traces; internal calls thread the settings down so one control governs a whole
  call tree. Pure lookups (`dw_root`, `dw_resolve_path`, `dw_is_canonical`,
  `dw_toolkit_version`, `dw_default_unicef_allowlist`) gain `debug` only.
- `dw_nestweight()`'s diagnostics now emit via `message()` (was `cat()`), so they
  no longer contaminate captured `stdout`.

Backward-compatible: the new arguments are trailing and optional, and at their
defaults the on-screen behaviour is unchanged. Mirrors DW-Production PR #263.

## v0.4.9.1 (2026-06-02)

Bug fix: `dw_stage()` now handles **canonical-rooted input paths**. A
sector script that reads `dw_use(file.path(inputdir, "x.csv"))` where the
conductor sets `inputdir <- file.path(teamsRawDataCanonical, ...)` was
passing `dw_stage` a path under the canonical Teams root. `dw_stage`
assumed the input already pointed at the sandbox, so it wrote the
`.staged.json` sidecar next to the **Teams** source and tested the Teams
file for "present in sandbox" — and `.dw_remote_mirrors` flagged the path
canonical (`teams = NA`), leaving no source to copy from. Result:
`dw_autostage` silently failed for the common conductor pattern.

Fix: new internal `.dw_canonical_to_sandbox()` (inverse of the
sandbox-to-canonical mapping) normalises the input to a sandbox target before
deriving mirrors + sidecar. Sandbox-rooted inputs pass through unchanged
(no behaviour change for already-working callers); canonical-rooted inputs
now stage correctly. Found by the 2026-06-02 DW-Production reviewer-mode
sector reproduction (nt).

## v0.4.9 (2026-06-01)

Headline feature: `dw_stage()` — reviewer-mode auto-stage with hash-
guard. Reviewer pipelines that read canonical inputs which live on
Teams or Z: but not yet in the reviewer's local sandbox can now opt
into automatic, integrity-checked staging via `dw_use(stage = TRUE)`
(per-call) or a session-level `dw_autostage <- TRUE` global. Producer-
mode is a deliberate no-op; the v0.4.0 producer write contract is
unchanged. RFC + spec at `DW-Production/docs/proposals/reviewer-
autostage-rfc.md`.

PR [#91](https://github.com/unicef-drp/cso-toolkit/pull/91).

### Five-state lifecycle (plus cross-mirror integrity branch)

`dw_stage(path, overwrite = FALSE)`:

- **First stage**: file missing → copy from first available source
  (Z: > Teams) via atomic `<path>.dw_stage.tmp` → `file.rename()` →
  re-hash the staged copy against the source hash (retry once, then
  STOP with the `[cso_toolkit.dw_stage] COPY INTEGRITY` envelope) →
  archive the hash in a `<path>.staged.json` sidecar.
- **Second run** (`overwrite = FALSE`): sandbox + sidecar both exist
  and the sandbox sha matches the archived sha → no-op, returns the
  sandbox path. The sandbox file is NEVER re-copied without an
  explicit `overwrite = TRUE`.
- **Tampered sandbox**: sandbox sha differs from archived sha →
  `[cso_toolkit.dw_stage] SANDBOX DRIFT` STOP with explicit
  `Fix: re-stage with overwrite = TRUE` guidance.
- **Forced re-stage** (`overwrite = TRUE`): unconditionally re-copy,
  re-verify, and re-archive, even if a sandbox copy already exists.
  On Windows, the existing sandbox file is removed before
  `file.rename()` so the atomic-rename pattern works cross-platform.
- **Upstream changed**: sandbox matches its archive, but the upstream
  Z:/Teams source no longer matches the archived hash (detected via
  a size+mtime fast-path with sha-only-on-change) → WARN. The
  sandbox is NOT auto-refreshed — re-stage is the reviewer's
  explicit decision.

**Cross-mirror integrity**: when both Z: and Teams hold the file,
they are sha-compared before either is used as source. Disagreement
is an envelope-shaped `[cso_toolkit.dw_stage] CANONICAL INTEGRITY`
STOP, and neither the sandbox copy nor the sidecar is written.

### Sidecar format + collision-safety

The sidecar at `<path>.staged.json` carries a `type: "dw_stage"`
discriminator field. The read path refuses to interpret sidecars
with a wrong `type` — so a sandbox file written by `dw_save()`
(which writes a `.provenance.json` sidecar with a different schema)
and later staged by `dw_stage()` keeps the two metadata blocks
side-by-side rather than overwriting each other. Sidecar I/O uses
`jsonlite::write_json` / `jsonlite::fromJSON` consistently with
`dw_save()`'s `.write_provenance`.

### `dw_use()` opt-in

Two new params, both default OFF — existing `dw_use()` callers see
no behaviour change:

- `stage = NULL`: when `TRUE`, the canonical input is staged via
  `dw_stage()` and the verified sandbox copy is read. When `NULL`,
  falls back to the session global `dw_autostage` (set via the
  profile); when that is also unset, staging is OFF. Only applies in
  reviewer mode and only to local (non-`http(s)://`) paths.
- `overwrite = FALSE`: forwarded to `dw_stage()` when `stage = TRUE`
  — forces a re-copy of the sandbox file from the canonical source
  and re-archives the hash sidecar. No effect when `stage` is not
  active.

### Test coverage

New `r/tests/testthat/test-dw_stage.R` pins the full T1–T6 lifecycle
(plus a producer-mode no-op assertion) against self-contained
sandbox/Z:/Teams tempdir fixtures per test. No real Teams sync or
Z: mount is touched.

### Origin

Prototyped on DW-Production `feat/dw_root-and-dw_stage` (commits
`88d986d` core + `67b1598` dw_use wiring + `1426f2c` hardening) and
ported here on PR #91 with code-review uplift — Windows file.rename
overwrite path, `[cso_toolkit.<func>]` envelope conformance across 6
stop/warning sites + explicit `Fix:` guidance lines.

## v0.4.8 (2026-06-01)

Same-day dashboard-hardening micro-release. Two issues land, both
exposed by the v0.4.7 dashboard refresh that failed at 13:56 UTC on
the v0.4.7 develop tip and blocked the public site from picking up
the v0.4.7 release. No R-package code or public API touched — the
substantive changes are confined to `.github/workflows/dashboard.yml`,
`docs/dashboard/collect.R`, and `docs/dashboard/render.R`.

### Leak-guard `OneDrive` over-match (issue [#85](https://github.com/unicef-drp/cso-toolkit/issues/85))

PRs [#86](https://github.com/unicef-drp/cso-toolkit/pull/86) (diagnostic uplift) + [#87](https://github.com/unicef-drp/cso-toolkit/pull/87) (substantive fix).

The 2026-06-01 dashboard refresh failed because the SOFT leak-guard
matched the bare word `OneDrive` in cso-toolkit's own public issue-#82
title (`"dw_is_canonical: derive OneDrive pattern from
teamsFolderCanonical at call time (#61.1 follow-up)"`). The workflow
comment had already anticipated this — "cso-toolkit's own public
issue/PR titles may legitimately mention them" — but the SOFT regex
still listed bare `OneDrive` while its scope still included
`docs/dashboard/index.html`.

The actually-sensitive content is the full personal OneDrive-mounted
Teams path of the form `C:\Users\<u>\UNICEF\<library> - Documents\
060.DW-MASTER\...`, which the HARD pattern `C:[\\/]Users` + the more
specific `060\.DW-MASTER` token already catch. Dropping bare
`OneDrive` from SOFT eliminates the false-positive without losing
any defensive coverage.

Discovery was unblocked by the diagnostic uplift shipped in #86:
`run_check()` now runs a second `grep -rhoE` after any match and
prints the deduplicated matched-token list inside a GHA `::group::`
(short and uncorrupted by log-line truncation), and a new
`if: failure()` step archives the regenerated `index.html` and
`state.json` as a 14-day artifact. Without #86 the original failure's
matched-line was truncated at ~23 KB in the GH Actions log (line 365
of the regenerated `index.html` is one 78 KB line), so the actual
matched token could not be identified.

### `prs_closed` semantic collision (issue [#74](https://github.com/unicef-drp/cso-toolkit/issues/74))

PR [#88](https://github.com/unicef-drp/cso-toolkit/pull/88).

`collect.R::dw_production` used `prs_closed` with two different
meanings: overall `counts$prs_closed` was closed-unmerged only
(since `counts$prs_merged` is tracked separately), but per-sector
`by_sector[..]$prs_closed` counted all non-open PRs (merged +
closed-unmerged together). Copilot's PR #72 review flagged the
collision as easy-to-misuse on a future refactor.

Fix (Option 2 from the issue body — the cheaper of the two): rename
the per-sector field to `prs_closed_total`. The renderer reads the
new field via `b$prs_closed_total %||% b$prs_closed %||% 0L` so a
stale `state.json` (rendered without re-running `collect.R`) still
surfaces the legacy field's value rather than silently showing 0.
The dashboard table column header changes from `Closed PRs` to
`Non-open PRs (merged + closed)` so the data matches the label.

### Verification

A `workflow_dispatch` against the post-merge develop tip confirms the
dashboard `refresh + leak-guard + deploy` jobs all pass cleanly. The
public site is unblocked.

## v0.4.7 (2026-06-01)

Backlog-clearing quality release. Lands all four v0.4.2-deferred
correctness bugs (issues
[#25](https://github.com/unicef-drp/cso-toolkit/issues/25),
[#26](https://github.com/unicef-drp/cso-toolkit/issues/26),
[#27](https://github.com/unicef-drp/cso-toolkit/issues/27),
[#28](https://github.com/unicef-drp/cso-toolkit/issues/28))
that had been carrying since v0.4.2 (2026-05-27), plus the two
queued v0.4.7 follow-up trackers
([#61](https://github.com/unicef-drp/cso-toolkit/issues/61),
[#63](https://github.com/unicef-drp/cso-toolkit/issues/63))
from PR #60 / PR #62 Copilot reviews. No public API breaks. Six
PRs (#75–#81) land into develop in this cycle; one deferred concern
(`dw_is_canonical` literal-regex robustness) is tracked separately
as [#82](https://github.com/unicef-drp/cso-toolkit/issues/82).

### `dw_save` mirror paths honour `.gz` suffix (issue [#25](https://github.com/unicef-drp/cso-toolkit/issues/25))

PR [#75](https://github.com/unicef-drp/cso-toolkit/pull/75).
`dw_save()` resolved the `.gz` suffix AFTER computing remote mirror
destinations via `.dw_remote_mirrors(path)`. When `compress = TRUE`
(or the path already ended in `.gz`), this caused two downstream
problems:

- Compressed bytes copied to mirror filenames WITHOUT the `.gz`
  extension (misleading filename relative to file contents).
- The overwrite check looked for the un-suffixed mirror name and
  missed any existing `.gz` mirror at the destination — overwrite
  protection silently bypassed.

Fix: move the `.gz` suffix block to BEFORE the mirrors computation
so every downstream reference to `path` / `teams_mirror` /
`z_mirror` carries the same final extension. Bug B from the
original #25 (the `mirror_to_z` keyword leaking through `dots`)
was already fixed in v0.4.0; this release closes Bug A.

New regression file `r/tests/testthat/test-dw_io-compress-mirror.R`
pins three cases — `compress = TRUE` mirror suffix, path-ends-in-
`.gz` mirror suffix, and the overwrite-check collision detection.

### `dw_save` no self-mirror when primary is canonical (issue [#26](https://github.com/unicef-drp/cso-toolkit/issues/26))

PR [#76](https://github.com/unicef-drp/cso-toolkit/pull/76).
Producer-mode `dw_save()` emitted a false `[cso_toolkit.dw_save]
Teams mirror FAILED` warning when the profile resolved `teamsWrkData`
(or any sibling local global) directly to `teamsFolderCanonical` —
the common bootstrap pattern. `.dw_remote_mirrors()` was returning
the primary path AS the Teams mirror destination, then
`.dw_mirror_to_teams(primary, primary)` ran a `file.copy()` onto
itself which on Windows triggers a tryCatch-trapped warning that
got re-emitted as the false-fail alarm. Nothing actually failed.

Fix: `.dw_remote_mirrors()` now returns `teams = NA_character_`
when the primary path is canonical. The Z: mirror behaviour is
unchanged (still derived from the canonical path).

### `dw_regions` renames `Aggregate` to caller's `value` (issue [#27](https://github.com/unicef-drp/cso-toolkit/issues/27))

PR [#77](https://github.com/unicef-drp/cso-toolkit/pull/77).
`aggregate_data_v2()` hard-codes its output value column as
`Aggregate`. `dw_regions()` renamed `REGION → REF_AREA` to make
regional rows shape-compatible with country-level rows, but never
renamed `Aggregate` back to the caller's `value` arg. Consequence:
`bind_rows(data, regional)` produced rows where country-level
rows had the value in the caller's value column and regional rows
had `NA` in that column (with the regional value stashed in a
parallel `Aggregate` column).

Fix: after the `REGION → REF_AREA` rename, also rename `Aggregate
→ value`. Guarded with an upstream check for value-arg collision
with `aggregate_data_v2`'s metadata column names (`Pop_Covered`,
`Country_Coverage`, etc.) so the conflict surfaces an envelope-
shaped error BEFORE the aggregator runs.

### `create_sector_script` DW wrapper paths + sentinel (issue [#28](https://github.com/unicef-drp/cso-toolkit/issues/28))

PR [#78](https://github.com/unicef-drp/cso-toolkit/pull/78). Two
bugs in the DW-Production wrapper inside `create_sector_script.R`:

- Wrong subpath defaults: hard-coded `c("01_dw_prep", "011_input")`
  / `c("01_dw_prep", "013_output")`, but the canonical DW layout
  uses `011_rawdata` / `013_wrkdata`. Generated sector scripts
  pointed at non-existent directories.
- Non-existent profile sentinel: generated scripts checked
  `if (!exists("profile_DW_Production") || is.null(...))`, but
  `profile_DW-Production.R` defines no global by that name.

Fix: both the generic `create_sector_script()` defaults AND the
`create_dw_sector_script()` wrapper now use `011_rawdata` /
`013_wrkdata`. Default `profile_name` switched from
`"profile_DW_Production"` to `"projectFolder"` (always set by the
profile). Roxygen + `r/man/*.Rd` files updated to match.

### `dw_is_canonical` regression coverage on canon_roots branch (issue [#61](https://github.com/unicef-drp/cso-toolkit/issues/61) — finding #61.2)

PR [#81](https://github.com/unicef-drp/cso-toolkit/pull/81). Pre-
v0.4.7 `test-dw-is-canonical.R` only exercised the OneDrive UNC
literal-regex branch (positive, both slash variants) and a generic
repo-local negative. A regression in the canon_roots loop (the
runtime-resolved `teams{Wrk,Raw,Folder}Canonical` globals) could
have shipped silently. Added six new test cases pinning the
canon_roots branch + the sibling-spoof negative + the
no-canonical-globals-set case.

Finding #61.1 (replace literal regex with a runtime-derived pattern)
is intentionally deferred — the v0.4.6 fix was empirically-driven
by the 2026-05-30 HVA + ED audit. Tracked at
[#82](https://github.com/unicef-drp/cso-toolkit/issues/82).
Finding #61.4 (pipeline phases 3-vs-4 columns) verified
self-consistent in current `render.R` and `dashboard/README.md`.

### Dashboard `dashboard.yml` paths-ignore (issue [#61](https://github.com/unicef-drp/cso-toolkit/issues/61) — finding #61.3)

PR [#80](https://github.com/unicef-drp/cso-toolkit/pull/80). Pre-
fix, the dashboard workflow's push trigger restricted refresh to
commits touching `docs/dashboard/**` or the workflow itself, but
the published payload also reflects top-level NEWS.md, README,
LICENSE, and operator snapshots elsewhere. Switched from narrow
`paths:` allow-list to `paths-ignore:` covering the three language-
package trees (`r/`, `python/`, `stata/`) that have their own
check workflows.

### Dashboard `collect.R` reachable + alias overmatch (issue [#63](https://github.com/unicef-drp/cso-toolkit/issues/63))

PR [#79](https://github.com/unicef-drp/cso-toolkit/pull/79). Two
Copilot findings from PR #62 review:

- `reachable = TRUE` was set unconditionally once the token was
  present. Captured each `gh_api()` return BEFORE `%||%` so we
  can distinguish "API failed" from "endpoint empty"; reachable is
  now true iff at least one of the four endpoints returned data.
- Sector aliases over-matched: `wt`'s `women` caught generic
  women's-health titles; `cme`'s `\bcm\b` caught `scm` and other
  bare "cm" tokens. Dropped both. Added a header comment about the
  first-hit precedence semantics.

## v0.4.6 (2026-05-30)

Quality release. Four issues land in one cycle — one HIGH-severity
canonical-recognition fix that would have allowed reviewer-mode
overwrites of canonical Teams artefacts, plus three cleanups
(re-exported `dw_root()` wrapper, uniform `.cso_require` envelope on
standalone-source `%>%` gate, and an `r/.gitattributes` pin so the R
subtree checks out with LF endings on Windows). No public API
breaks.

### `dw_is_canonical` recognises OneDrive-mounted Teams Documents path (issue [#54](https://github.com/unicef-drp/cso-toolkit/issues/54)) — **HIGH severity**

Pre-fix, `dw_is_canonical()` matched canonical paths against
`teamsFolderCanonical` and the Z: drive root only. On UNICEF laptops
where the Teams "Documents" library is mounted via OneDrive
(`C:/Users/<user>/UNICEF/<team> - Documents/...`), the canonical
prefix the helper saw at runtime did not match the literal path the
sector profile assembled when writing — so `dw_is_canonical()`
returned `FALSE` for paths that were, in fact, canonical Teams
deposits.

Combined with the v0.4.0 reviewer-mode write-refusal contract
(`dw_save` refuses canonical writes in reviewer mode unless
`allow_canonical_write = TRUE`), the false-negative meant a reviewer-
mode `dw_save()` call would have silently overwritten the canonical
Teams artefact instead of hard-stopping.

Surfaced empirically by the 2026-05-30 HVA + ED reviewer-mode
fanout runs (DW-Production): the canonical path through the
OneDrive-mounted Documents folder passed the
`!dw_is_canonical(path)` precondition and would have written to the
canonical artefact had the runs not been halted by the audit. The
fix extends `dw_is_canonical()` to also recognise the OneDrive-
mounted Documents form, so the canonical-write refusal contract
fires correctly on UNICEF-laptop reviewer sessions.

Tests in `r/tests/testthat/test-dw-is-canonical.R` extended to cover
the OneDrive-mounted form alongside the existing Z: and
`teamsFolderCanonical` cases.

### `dw_root()` public wrapper re-exported (issue [#53](https://github.com/unicef-drp/cso-toolkit/issues/53))

Several DW-Production sector scripts (carried forward from the v0.3
era) call `dw_root()` directly to derive the sector-folder anchor
for relative path resolution. `dw_root()` was never an exported entry
in the v0.4.x NAMESPACE — sector scripts that vendored v0.4.x copies
of the toolkit hit `Error: could not find function "dw_root"` the
first time they sourced the profile.

The internal helper is re-exported as a public wrapper in v0.4.6;
the existing implementation is unchanged. NAMESPACE gains an
`export(dw_root)` entry and `man/dw_root.Rd` is generated. The
helper joins `Other io:` in the family cross-references so it
surfaces in pkgdown alongside `dw_save`, `dw_use`, and friends.

### Uniform `.cso_require` envelope on `%>%` standalone-source gate (issue [#51](https://github.com/unicef-drp/cso-toolkit/issues/51))

v0.4.5's #46 fix added a local `%>%` binding gated by `exists()`. The
gate worked, but it raised a bare base-R error if `magrittr` itself
wasn't installed — without the `[cso_toolkit.<func>] WHAT / Why /
Fix` envelope the rest of the toolkit follows.

v0.4.6 wraps the local-binding fallback in `.cso_require("magrittr")`
so the envelope shape is uniform. Consumers who source the file
standalone without `magrittr` installed now see the same actionable
three-part message as every other toolkit raise.

### `r/.gitattributes` pins LF endings on the R subtree (issue [#52](https://github.com/unicef-drp/cso-toolkit/issues/52))

On Windows checkouts under default git `autocrlf` settings, R source
files in the package subtree (`*.R`, `*.Rd`, `NAMESPACE`,
`DESCRIPTION`, `*.yml`, `*.yaml`, `*.md`) were rewritten with CRLF
endings on checkout. That made local working-tree SHA-256 hashes
diverge from the LF-computed Git blob hashes — a recurring source
of spurious "drift" complaints from Windows consumers comparing
working-tree hashes against manifest entries computed on Linux.

A new `r/.gitattributes` pins LF endings on the R subtree's source
files so Windows checkouts of the package subtree are byte-identical
to Linux/macOS. This is scoped to `r/` — the rest of the repo
inherits the platform default. Per-file hash drift detection in
`cso_toolkit_check()` itself is **not** part of this release; today
the function only compares the pinned manifest version against the
upstream latest tag. The richer drift logic is planned for the
`cso_toolkit_diff()` / `cso_toolkit_pull()` work (stubbed in v0.4.6).

### Docs: third role renamed INGESTOR → PUBLISHER (DBM / DBR / DBP)

The third data-warehouse role is now **PUBLISHER** (was _INGESTOR_),
aligning the role label with the verb the code already uses
(`dw_publish()`; there is no `dw_ingest()`). **Docs-only** — no code,
no exported-API change, and no mode-contract value changed: the
contract still exposes `producer` / `reviewer`, and wiring a
`publisher` mode remains future scope (issue
[#15](https://github.com/unicef-drp/cso-toolkit/issues/15)). The role
acronyms are now spelled out across the docs — **DBM** = Database
Manager (PRODUCER), **DBR** = Database Reviewer (REVIEWER), **DBP** =
Database Publisher (PUBLISHER). Touches `docs/roles_and_workflow.md`,
`README.md`, `r/DESCRIPTION`, `templates/dbm_submission_template.md`,
`docs/git_workflow.md`, `docs/toolkit_strategy.md`.

## v0.4.5 (2026-05-29)

Closes the v0.4.5 milestone with two deliverables — standalone-source
`%>%` binding (issue [#46](https://github.com/unicef-drp/cso-toolkit/issues/46),
PR [#47](https://github.com/unicef-drp/cso-toolkit/pull/47)) and 8 new
`dw_`-prefixed aliases (issue [#42](https://github.com/unicef-drp/cso-toolkit/issues/42),
PR [#48](https://github.com/unicef-drp/cso-toolkit/pull/48)). A companion
declaration of `magrittr` as a first-class Import (with `importFrom`
in NAMESPACE) makes the dependency surface honest. No public API
breaks; both names remain exported throughout v0.4.x.

### Standalone-source `%>%` binding (issue [#46](https://github.com/unicef-drp/cso-toolkit/issues/46))

v0.4.4's #36 fix made `aggregate_data_v2.R` partially safe to source standalone by adding a local `.cso_require()` fallback. But the file still used the unqualified `%>%` operator without a binding — `.cso_require()` calls `requireNamespace()`, which loads but does NOT attach package exports, so `source("aggregate_data_v2.R")` errored at the first pipe call with `Error: could not find function "%>%"` even when magrittr was installed.

Same one-line gate pattern resolves it. Applied to both files that use `%>%` standalone:

```r
if (!exists("%>%", mode = "function", inherits = TRUE)) {
  `%>%` <- magrittr::`%>%`
}
```

In the installed-package context the local binding is a no-op (NAMESPACE's `importFrom(magrittr, "%>%")` wins). In standalone-source mode the local binding provides the same `%>%` symbol via `magrittr`'s namespace, so consumers don't have to `library(magrittr)` first.

To make this fully honest: `magrittr` is now declared in `DESCRIPTION::Imports` (previously it came in transitively via dplyr), and `zzz.R::.cso_require` carries an `@importFrom magrittr %>%` roxygen tag so `NAMESPACE` gains the explicit `importFrom(magrittr, "%>%")` entry. Both belong to the principled fix: the package's dependency declaration now matches the comments and the test claims about the installed-package no-op path.

Also corrected a misleading comment in `zzz.R::globalVariables` that referred to a non-existent `apply_time_window.R` file (`apply_time_window()` is defined inside `aggregate_data_v2.R`).

Surfaced empirically by Copilot review of DW-Production PR [#144](https://github.com/unicef-drp/DW-Production/pull/144) (WS v0.4.4 install) on 2026-05-29; Copilot review of cso-toolkit PR [#47](https://github.com/unicef-drp/cso-toolkit/pull/47) then flagged that the comment claims about NAMESPACE were aspirational, prompting the principled `magrittr` import declaration.

### `dw_`-prefixed canonical aliases for the remaining un-prefixed exports (issue [#42](https://github.com/unicef-drp/cso-toolkit/issues/42))

v0.4.4 added `dw_` aliases for `aggregate_data_v2` and `create_sector_script` (the two exports touched by #36). v0.4.5 extends the program to the remaining 8 un-prefixed exports so the toolkit's public surface consistently uses the `dw_` namespace:

| Un-prefixed | `dw_`-prefixed alias |
|---|---|
| `aggregate_data` | `dw_aggregate_data` |
| `generate_agg_footnote` | `dw_generate_agg_footnote` |
| `apply_time_window` | `dw_apply_time_window` |
| `generate_markdown_report` | `dw_generate_markdown_report` |
| `process_all_csv_files` | `dw_process_all_csv_files` |
| `create_profile` | `dw_create_profile` |
| `review_profile` | `dw_review_profile` |
| `test_scripts` | `dw_test_scripts` |

Both names continue to work and share the same `\link{}` man page via roxygen `@rdname`. **No breaking change**: consumers using the un-prefixed names see no behaviour change. The un-prefixed names remain exported and will continue to work indefinitely in v0.4.x; a future v0.5.x cycle may emit a `lifecycle::deprecate_soft()` warning on the un-prefixed forms to nudge migration, but only after sector leads confirm the migration is complete.

`create_dw_sector_script` was intentionally NOT aliased: it already carries a `dw` infix (it's a DW-Production-specific wrapper of `create_sector_script`), and `create_sector_script` got `dw_create_sector_script` in v0.4.4 anyway. The dual-naming is historical and won't be cleaned up under #42.

The `test_scripts` → `dw_test_scripts` alias also got a roxygen note: a future v0.5.x rename to `dw_audit_scripts` (to surface the audit intent and avoid the testthat-name collision) is on the design horizon. For now the prefix-only alias keeps the cleanup additive.

### Forward look

_v0.5.0 will land the live `dw_publish()` submission branch (issue
[#15](https://github.com/unicef-drp/cso-toolkit/issues/15)) and the
`dw_regions()` API redesign against the Country-and-Region-Metadata-API
package (issue [#40](https://github.com/unicef-drp/cso-toolkit/issues/40))
once sector leads finalise the Helix endpoint contract and the regions
API output schema._

## v0.4.4 (2026-05-29)

Quality release. Three v0.4.4 milestone issues land in one cycle (PRs
[#39](https://github.com/unicef-drp/cso-toolkit/pull/39),
[#41](https://github.com/unicef-drp/cso-toolkit/pull/41),
[#43](https://github.com/unicef-drp/cso-toolkit/pull/43)). All three
surfaced empirically during the DW-Production v0.4.3.1 fanout audit
(IM / WS / HVA install + reviewer-mode runs on 2026-05-28). No public
API breaks; the bumped-default behaviour stays backwards-compatible
for v0.4.3.1 consumers.

Follow-up issue [#42](https://github.com/unicef-drp/cso-toolkit/issues/42)
tracks the remaining un-prefixed exports for a single naming-cleanup
PR (proposed v0.4.5).

### Three carry-forward bugs + `dw_`-prefix aliases (issue [#36](https://github.com/unicef-drp/cso-toolkit/issues/36))

Closes two of the three sub-fixes flagged on #36 during the HVA
scaffold-install Copilot review on 2026-05-28. The third (a value-arg
propagation bug in `dw_regions.R`) is moot — `dw_regions` is being
redesigned to consume the new `unicef-drp/Country-and-Region-Metadata-API`
package in [#40](https://github.com/unicef-drp/cso-toolkit/issues/40) (v0.5.0); the affected code path is removed.

#### Sub-fix 1: `aggregate_data_v2.R` is now safe to source standalone

Pre-fix, `aggregate_data_v2.R` called `.cso_require()` from `zzz.R`.
Sourcing `aggregate_data_v2.R` directly (without sourcing `zzz.R`
first) left `.cso_require` undefined; the first call to
`aggregate_data_v2(...)` errored with `could not find function .cso_require`.

The file now defines a local fallback for `.cso_require()` at source
time, gated by `exists(".cso_require", mode = "function", inherits = TRUE)`.
When `zzz.R` has already been sourced into `.GlobalEnv`, the shared
helper wins and nothing is redefined; when only `aggregate_data_v2.R`
is sourced, the local fallback provides the same behaviour.

#### Sub-fix 2: `create_sector_script()` profile sentinel check relaxed (and aligned with `create_profile()`)

Pre-fix, the generated `00_run_<sector>.R` template checked
`isTRUE(profile_DW_Production)`. The DW-Production profile
(`profile_DW-Production.R`) does not set `profile_DW_Production`, so
the generated script errored at the sentinel check even after the
profile was sourced successfully.

The check is now relaxed from `isTRUE(<name>)` to `!is.null(<name>)`,
which accepts any non-null value — character paths, numeric values,
or the boolean sentinel that `create_profile("DW-Production")` emits
(`profile_DW_Production <- TRUE`). The default `profile_name` stays at
`"profile_DW_Production"` so the documented scaffold flow
(`create_profile()` → `create_dw_sector_script()`) works out of the
box without additional configuration.

The new error message names the missing variable so future
profile-vs-template mismatches surface a concrete fix. The roxygen
`@param` doc also clarifies that the generated template uses
`projectFolder` directly for input/output paths, so the profile MUST
set `projectFolder` for the runner to do useful work — the sentinel
check only confirms the profile was sourced.

For DW-Production consumers (whose existing `profile_DW-Production.R`
doesn't set the sentinel), the one-line `profile_DW_Production <- TRUE`
must be added to the profile. Tracked as a separate DW-Production-side
follow-up PR.

#### `dw_`-prefixed canonical aliases for the two touched exports

Toolkit-export naming consolidates around the `dw_` prefix in v0.4.x;
the non-prefixed names predate that convention. While in this PR's
files anyway, added:

- `dw_aggregate_data_v2` (alias for `aggregate_data_v2`)
- `dw_create_sector_script` (alias for `create_sector_script`)

Both names point to the same function and share the same `\\code{\\link{}}` man page (via roxygen `@rdname`). The non-prefixed names continue to work — no breaking change. Follow-up issue tracks the rest of the un-prefixed exports (`aggregate_data`, `generate_markdown_report`, `apply_time_window`, `generate_agg_footnote`, `create_profile`, `review_profile`, `test_scripts`, `create_dw_sector_script`) as a single cleanup PR.

### `dw_default_unicef_allowlist()` helper for consumers (issue [#37](https://github.com/unicef-drp/cso-toolkit/issues/37))

New exported helper returns a character vector of `^...`-anchored
regex patterns covering UNICEF DRP GitHub-raw and repository URLs.
Consumers seed `dw_url_allowlist` from this constant instead of
re-deriving the patterns per project:

```r
# In profile_<consumer>.R
dw_url_allowlist <- c(
  dw_default_unicef_allowlist(),
  # Project-specific extras:
  "^https://yourorg\\.github\\.io/"
)
```

Surfaced empirically by the DW-Production reviewer-mode audit on
2026-05-28 (IM `01_immunization.R`): every URL-using sector script
hand-wrote the same `^https://raw\\.githubusercontent\\.com/unicef-drp/`
pattern. The helper consolidates the duplication and lets future
UNICEF-DRP additions land in one place upstream rather than in each
consumer's profile.

Purely additive — consumers must opt in by composing the helper into
their `dw_url_allowlist`. The URL-freeze safety contract is unchanged
(no URL is fetchable without explicit ratification).

### `.dw_frozen_root()` resolution is now discoverable (issue [#38](https://github.com/unicef-drp/cso-toolkit/issues/38))

`.dw_frozen_root()` falls through a 3-tier resolution chain when
locating the URL-freeze cache root:

1. `dw_frozen_root` global (opt-in; preferred)
2. `<githubFolder>/_frozen` (fallback)
3. `<getwd()>/_frozen` (last-resort fallback)

Pre-v0.4.4 the helper resolved silently — consumers whose project
layout didn't match the fallback heuristic had to grep `dw_io.R` to
discover why `dw_use("https://...")` couldn't find their frozen file.

v0.4.4 adds two discoverability improvements:

- A new internal helper `.dw_frozen_root_resolved()` returns a
  `(path, source)` pair so downstream callers can surface the chosen
  tier in messages and error envelopes.
- `.dw_frozen_root_notify_once()` emits a session-scoped notice the
  first time the helper falls back beyond tier #1:
  `message()` for tier #2 (`<githubFolder>/_frozen`),
  `warning()` for tier #3 (`<getwd()>/_frozen`).
  Consumers that explicitly set `dw_frozen_root` get no notice.

The missing-frozen-copy error envelope in `.resolve_remote_url()`
now includes the resolution tier so consumers see which fallback
fired (or that the explicit global picked the path that's wrong):

```text
[cso_toolkit.dw_use:remote] Reviewer mode forbids fetching from the network.
 Missing frozen copy: <path>
 URL: <url>
 Frozen-root resolution: <chosen-root> (<tier-name>)
 Fix:
   1. If the path above is wrong, set `dw_frozen_root <- '<your-canonical-frozen-path>'` in your profile.
   2. Otherwise, a producer must call dw_use(...) once and commit the frozen file + sidecar.
```

Surfaced empirically by the DW-Production IM reviewer-mode audit on
2026-05-28: the fallback resolved to `<githubFolder>/_frozen` instead
of DW-Production's convention of `<projectFolder>/01_dw_prep/011_rawdata/_frozen/`.
Three runs (75+ min of slow Teams network) were needed to diagnose
what a single message could have surfaced at session start.

No public-API changes. The internal `.dw_frozen_root()` (path-only)
is preserved for backward compatibility with v0.4.3.1 callers.

## v0.4.3.1 (2026-05-28)

Patch release. v0.4.3 (cut earlier today) bumped `DESCRIPTION::Version`
and `NEWS.md` but missed three version stamps inside `r/R/dw_io.R`:

- header banner (`# Toolkit version: 0.4.2`)
- `dw_toolkit_version()` docstring (`Currently "0.4.2"`)
- `dw_toolkit_version()` return value (`"0.4.2"`)

Caught by Copilot review on DW-Production install PRs (#134 + #136):
`dw_toolkit_version()` was returning `"0.4.2"` while consumers had
`manifest::pulled_version = "v0.4.3"` — an inconsistency that would
have polluted `dw_publish()` provenance sidecars with the wrong
toolkit version. This patch bumps all three stamps to `0.4.3.1` so
they agree with `DESCRIPTION` and the manifest pin.

The release-cut checklist for the next minor (v0.5.0) should include
a `grep -rn '0\.[0-9]\.[0-9]' r/R/` step to catch any future stamp
drift before tagging.

No behavioural changes; safe to install as a drop-in replacement for
v0.4.3.

## v0.4.3 (2026-05-28)

Integrity release. Two `dw_use()` fixes (issues
[#30](https://github.com/unicef-drp/cso-toolkit/issues/30) +
[#31](https://github.com/unicef-drp/cso-toolkit/issues/31)) ported from
the DW-Production NT reviewer-mode reproducibility audit on 2026-05-27
(PR [#33](https://github.com/unicef-drp/cso-toolkit/pull/33); DW-Production
PR [#133](https://github.com/unicef-drp/DW-Production/pull/133)). Both
landed first on the DW-Production vendored copy as `local_edits`; this
release lets the next `cso_toolkit_pull(target_version = "v0.4.3")` drop
those local edits.

Issue [#32](https://github.com/unicef-drp/cso-toolkit/issues/32)
(provenance sidecars) is the design-foundation companion in the same
milestone; implementation ships in a follow-up PR.

### `dw_use()` — parquet / dta `col_select = NULL` conditional dispatch (issue [#30](https://github.com/unicef-drp/cso-toolkit/issues/30))

The v0.4.2 parquet branch unconditionally passed `col_select = cols`
to `arrow::read_parquet()`. When a caller invoked `dw_use(path)` without
explicit columns, `cols` defaulted to `NULL`, and
`arrow::read_parquet(path, col_select = NULL)` returned a zero-column
schema rather than all columns. The same pattern affected
`haven::read_dta(col_select = NULL)`. Both branches now use conditional
dispatch: pass `col_select` only when `cols` is non-NULL.

Surfaced empirically by DW-Production Run #6 (NT pipeline): 13+ stages
downstream of `1b_cmrs_series_import.R` failed with "object 'COLUMN'
not found" because the upstream `dw_use(out_dw_nut_*.parquet)` returned
an empty tibble. After the fix (Run #7): 24/25 stages OK.

### `dw_use(cols_lenient = FALSE)` — new flag for `any_of()`-style schema intersect (issue [#31](https://github.com/unicef-drp/cso-toolkit/issues/31))

Sector scripts that wanted "select these columns if present, ignore
the absent" semantics passed `dw_use(cols = dplyr::any_of(c(...)))`.
`any_of()` errors fatally outside a tidyselect selecting context
(tidyselect >= 1.2.0); R evaluates the helper before the call to
`dw_use`, so no lazy-eval trick inside the toolkit can save it.

New `cols_lenient = FALSE` parameter (default off for backwards compat).
When `TRUE`, dw_use introspects the file schema cheaply (parquet
metadata, csv / tsv / xlsx zero-row read, dta header) and intersects
the requested `cols` with the actual columns before the data read.
Empty intersection → warning + read all columns (forward-progress
guarantee). New internal helper `.dw_schema_cols(path, fmt)` performs
the schema-only read.

Migration:

- `dw_use(cols = dplyr::any_of(c(...)))` → `dw_use(cols = c(...), cols_lenient = TRUE)`
- `dw_use(cols = dplyr::all_of(c(...)))` → `dw_use(cols = c(...))` (strict; `all_of()` at top level is deprecated in tidyselect 1.2.0 anyway)

### Companion issue: provenance sidecars (issue [#32](https://github.com/unicef-drp/cso-toolkit/issues/32))

Issue #32 sketches the producer → reviewer → ingestor integrity chain
that `.write_remote_provenance` (v0.4.0, URL-freeze sidecars) is the
seed of. Foundational design captured; implementation deferred to a
follow-up PR within the v0.4.3 milestone.

## v0.4.2 (2026-05-27)

Patch release. Fixes a Copilot-flagged silent-CSV bug in v0.4.1's
new `dialect = "base"` dispatch on `dw_save()`. Surfaced by Copilot
review of DW-Production PR #128 (the v0.4.1 cleanup pull) before
any sector pipeline could write a corrupted `.tsv`.

### `dw_save(dialect = "base")` now honours the dispatched separator

v0.4.1 dispatched `dialect = "base"` through `utils::write.csv(x,
file = path)`, which hardcodes a comma separator. That meant
`dw_save(x, "out.tsv", dialect = "base")` silently produced
CSV-formatted content with a `.tsv` extension -- indistinguishable
from a real TSV at the filename level, but with wrong delimiters
inside.

v0.4.2 switches the dispatch to the equivalent underlying call:
`utils::write.table(x, file = path, sep = sep, col.names = NA,
qmethod = "double")`. `write.csv` is itself a wrapper around
`write.table` with those exact args plus an enforced `sep = ","`,
so:

- For `.csv` (sep = `,`) the byte output is **identical** to
  `utils::write.csv(x, file = path)`. The byte-parity guarantee
  v0.4.1 introduced for legacy callers (e.g. DW-Production NT
  `2[bcfg]_agg_*` scripts) is preserved.
- For `.tsv` / `.txt` (sep = `\t`) the file now contains actual
  **tab** separators with the same `row.names` / quoted-string
  defaults.

### Test coverage

New regression test file `r/tests/testthat/test-dw_io-dialect.R`
exercises four cases:

- `dialect = "base"` on `.csv` produces byte-identical output to
  `utils::write.csv()`.
- `dialect = "base"` on `.tsv` produces tab-separated output (the
  v0.4.2 fix).
- `dialect = "base"` with `compress = TRUE` raises the envelope-
  shaped error explaining the gzip-is-fwrite-only constraint.
- An unrecognised `dialect` value raises a base R error from
  `match.arg(dialect)` (which fires before the toolkit envelope
  wrapping kicks in -- `match.arg` is the cheap validation gate
  by design).

Existing version-stamp assertions in `test-dw_io-mode-contract.R`
and `test-dw_publish.R` updated from `"0.4.1"` to `"0.4.2"`.

### No public-API change

`dw_save()`'s signature is unchanged. Callers using `dialect =
"base"` on `.csv` see no behavioural difference. Callers passing
`.tsv` / `.txt` with `dialect = "base"` get correct tab output
instead of silent comma output (which was the bug).

## v0.4.1 (2026-05-27)

Two regressions in v0.4.0 surfaced by Copilot review of the
DW-Production pull ([DW-Production#127](https://github.com/unicef-drp/DW-Production/pull/127)).
Patches validated on the NT branch in DW-Production before backport;
see DW-Production `tests/test_v041_nt.R` for the focused harness
(tests 1-4 all PASS against this v0.4.1 head).

### `dw_save(..., dialect = ...)` parameter restored (BACKWARD COMPAT)

v0.4.0 silently dropped the `dialect` parameter that v0.3.x exposed
for byte-parity with `utils::write.csv()`. DW-Production NT scripts
(`nt/2b_agg_iod.R`, `nt/2c_agg_vas_series.R`, `nt/2f_agg_bw.R`,
`nt/2g_agg_iycf.R`) depend on `dialect = "base"` for legacy CSV byte
parity. Under v0.4.0 those calls silently lost byte parity (the arg
was forwarded via `...` into `data.table::fwrite` which doesn't
accept it).

v0.4.1 restores `dialect` as an explicit parameter on `dw_save()`:

- `dialect = "fwrite"` (default) — `data.table::fwrite` path
  (existing behaviour; row.names = FALSE, fast)
- `dialect = "base"` — `utils::write.csv(x, file = path)` (preserves
  row.names = TRUE + default-quoted strings; byte-parity with
  legacy `write.csv()`)
- `dialect = "base"` with `compress = TRUE` raises an explanatory
  error (gzip is fwrite-only).

Plumbed through CSV/TSV/TXT dispatch lines in `dw_save()` body.

### `dw_save(..., overwrite = NULL)` -- mode-aware default (DESIGN ALIGNMENT)

v0.4.0 shipped `overwrite = FALSE` uniformly across both modes
(strict). The mode-contract design discussion in issue
[#14](https://github.com/unicef-drp/cso-toolkit/issues/14) preferred
**lenient** for reviewer mode: producer-mode keeps explicit-required;
reviewer-mode keeps default-TRUE for scratch writes under
`013_wrkdata/_local/` (already gitignored; safe to re-run).

v0.4.1 changes `dw_save()` signature: `overwrite = FALSE` ->
`overwrite = NULL` (sentinel). After mode detection, the sentinel
resolves to:

- reviewer mode -> `TRUE`  (scratch is safe to re-run)
- producer mode -> `FALSE` (must be explicit)
- mode unset    -> `FALSE` (safe default; matches v0.4.0 strict)

Explicit `overwrite = TRUE` / `overwrite = FALSE` overrides the
sentinel as before.

### Migration

- **Reviewer-mode pipelines**: no action required. Default behaviour
  reverts to the pre-v0.4.0 lenient overwrite-on-re-run for scratch
  paths.
- **Producer-mode pipelines**: no change from v0.4.0 — still must
  pass `overwrite = TRUE` explicitly to re-run against existing
  artifacts.
- **Sector scripts using `dialect = "base"`**: no action; the
  argument now works again with the documented v0.3.x semantics.

### Other Copilot findings (deferred to v0.4.2)

Four canonical-side bugs surfaced by the same review but deferred
because they have zero blast radius on current DW-Production
pipelines (no sector currently calls `dw_regions()` / `dw_publish()`
/ `dw_pop()`):

- `dw_save` flow ordering: mirror destinations + `mirror_to_z` dots
  leak (issues to be filed).
- `dw_save` producer self-mirror when `teamsWrkData ==
  teamsFolderCanonical`.
- `dw_regions()` does not rename `Aggregate` -> `value` on regional
  rows.
- `create_sector_script` DW wrapper: wrong default paths + missing
  profile sentinel.

## v0.4.0 (2026-05-26)

### Issue #15 — `dw_publish()` STUB (dry-run only)

Ships `r/R/dw_publish.R` as a deliberate STUB so DW-Production sector
scripts can wire the canonical call site today and have the live
branch light up automatically when v0.5.0 lands.

What's in:

- Public signature matching the final v0.5.0 contract:
  `dw_publish(path, indicator, vintage, sector, endpoint = "helix",
   dry_run = TRUE, ...)`.
- **Producer-only mode contract** -- reviewer-mode calls raise
  BEFORE any I/O via the same envelope shape as `dw_api_fetch()`.
- **Argument validation** -- empty / missing `path` / `indicator` /
  `vintage` / `sector` raises the envelope; `path` must exist on
  disk and not be a directory; `endpoint` must be `"helix"` (the
  only recognised value in v0.4.0).
- **`dry_run = TRUE` returns a validated payload** with `sha256`,
  `bytes`, `built_at`, `built_by`, and the toolkit-version stamp.
  Caller scripts can assert the payload shape today without ever
  hitting the network.

What's deliberately deferred:

- **Live submission (`dry_run = FALSE`) raises** with the
  envelope-shaped *"Live submission not yet implemented"* message
  and a pointer to GitHub issue #15.  Real Helix endpoint
  integration ships in **v0.5.0** once sector leads (@karavan88,
  @sbrar29, @laurenfrancis1202) finalise the submission contract.

Scope boundary -- folded into the helper's roxygen + docstring so
the long-running DW-Production confusion is finally resolved:

- `dw_save()` -- filesystem (Teams + Z: drive mirror).
- `dw_publish()` -- API (Helix submission).

Tested: 6 new asserts in
`r/tests/testthat/test-dw_publish.R` (cover the mode lockout,
argument validation, missing path, endpoint allowlist, dry-run
payload shape, and the v0.5.0-not-yet envelope).  Total R test
suite is now 235 / 0; `devtools::check()` remains 0 / 0 / 0.

### Issues #17 + #18 — `dw_pop()` and `dw_regions()` (R only)

Two convenience wrappers that almost every sector pipeline needs but
that v0.3.0 made users write themselves.  Both ship R-only in v0.4.0;
Python and Stata parity are tracked at the same GitHub issues for a
future minor.

- **`r/R/dw_pop.R`** -- `dw_pop()` wraps `dw_api_fetch(api = "wb")`
  for the World Bank total-population indicator (`SP.POP.TOTL`) and
  returns a tidy `(REF_AREA, TIME_PERIOD, OBS_VALUE)` tibble.  When
  `year` is `NULL` (default), only the latest available year per
  country is returned; pass a year (or vector of years) to subset.
  Optional `countries` filter, `refresh` to force a live fetch, and
  `cache_key` override.
- **`r/R/dw_regions.R`** -- `dw_regions()` fetches the UNICEF region
  taxonomy from `unicef-drp/Country-and-Region-Metadata`
  (default `UNICEF_REP_REG_GLOBAL.csv`) via
  `dw_api_fetch(api = "github_raw")`, joins the country -> region map
  into the caller's tibble, calls `aggregate_data_v2()` per region
  with the supplied `value` + `by` + `method`, and appends the
  regional rows to the original.  When `weight = "population"` (the
  default), denominators come from `dw_pop()` and are merged in on
  REF_AREA + TIME_PERIOD; otherwise the named column is used
  directly.

New pkgdown reference section: **Demographics**.  Both helpers are
registered with `@family demographics` and exported.

Tested: 11 new asserts for `dw_pop` + 19 for `dw_regions` (total R
suite now 191 / 0); `devtools::check()` stays at 0 / 0 / 0.

### Issue #5 — Stata helpers reaching mode-contract parity

Ships the three Stata helpers that completed the v0.4.0 producer /
reviewer contract on the Stata side, closing the gaps surfaced when
v0.3.0 landed Stata-as-a-supported-target with read + API parity still
deferred:

- **`stata/src/dw_use.ado`** + `.sthlp` — uniform Stata read wrapper
  with auto-dispatch on `.dta` / `.csv` / `.xlsx`. Implements the v0.4.0
  mode-branched resolver (producer = local-first, reviewer =
  network-first), parses sibling `.provenance.json` for the recorded
  `datasignature`, and runs a non-blocking Z: drive integrity check
  (size by default; `datasignature` deep check via
  `verify_z(sha256)`).
- **`stata/src/dw_require_no_api.ado`** + `.sthlp` — preflight gate
  that aborts (Stata error 459) when `$dw_mode == "reviewer"`. Mirrors
  the R `r/R/profile_helpers.R::dw_require_no_api` shape.
- **`stata/src/dw_load_config.ado`** + `.sthlp` — hand-rolled YAML
  reader for `~/.config/user_config.yml`. No external dependency
  (AppLocker-safe). Populates `$dw_mode` + the `teams*` and
  `sandboxRoot` globals; hard-stops with the envelope-shaped error
  when `dw_mode` is missing or set to anything other than
  `producer` | `reviewer`.

Stata-side `dw_api_fetch` and Parquet / RDS read support remain out of
scope by design (route through R or Python and `dw_save` to `.dta`).

### Issue #14 — Producer / reviewer mode contract tightening (**BREAKING**)

Refines the producer / reviewer split so that producer outputs are
provably redundant and reviewer reads are provably canonical.  R +
Python siblings ship in lock-step.

- **Producer-mode writes are now redundant.**  Every primary write
  fans out to BOTH the Teams canonical mirror AND the Z: drive mirror
  (whichever are available).  `dw_save` hard-stops with the standard
  envelope when neither mirror is configured / reachable — producer
  outputs cannot live only on the producer's laptop.
- **Reviewer-mode writes broadened.**  In addition to refusing writes
  under canonical (v0.3.0), `dw_save` now also refuses writes under
  the configured Z: drive root.  Bypass with `allow_canonical_write =
  TRUE` for deliberate DBM bootstraps as before.
- **Reviewer-mode reads are network-first.**  `dw_use` now tries
  Teams → Z: → repo-local in reviewer sessions.  When the network
  mirrors are unavailable and a local copy exists, the read still
  succeeds but emits an envelope-shaped warning flagging the
  provenance gap.  Hard-stops when the file is missing everywhere.
  Producer-mode read order is unchanged (local-first; v0.3.0
  preserved).
- **`overwrite` default flipped TRUE → FALSE.**  This is the only
  source-incompatible change in v0.4.0.  The overwrite check now
  examines ALL three destinations (primary, Teams, Z:); the helper
  refuses if any of them already exists.  Pass `overwrite = TRUE`
  explicitly to restore v0.3.0 behaviour.  (Python: same flip on the
  `overwrite: bool` argument; the legacy `mirror_to_z` keyword is
  silently dropped with a `DeprecationWarning`.)
- **New `dw_toolkit_version()`** (R + Python).  Returns the toolkit
  semver as a single string (`"0.4.0"`).  Useful for stamping logs
  and asserting minimum-version requirements in consumer profiles.

**Migration guide.**  Existing producer-mode callers that relied on
the v0.3.0 silent re-write semantics must either:

1. Set `overwrite = TRUE` explicitly when overwriting an existing
   deposit.  This is the common path for daily re-runs of the same
   vintage.
2. Or sequence the write under a fresh vintage subfolder so no prior
   deposit collides.  This is the recommended pattern for archival
   work.

Reviewer-mode callers do not need changes — the new network-first
read order is transparent when Teams/Z: are reachable; the new
warning surfaces when they are not (which used to be a silent
provenance gap).

**Regression coverage.**  9 new testthat assertions in
`r/tests/testthat/test-dw_io-mode-contract.R` (161 total R asserts;
0/0/0 from `devtools::check`) and 9 new smoke checks in
`python/tests/manual/smoke_test.py` (34 total).  Error-envelope test
file extended to keep `[cso_toolkit.<func>] WHAT / Why / Fix` shape
on every new raise.

### DW-Production backports (v0.3.0.9000 development line)

**Landed via PR adopting the four undeclared local edits found by
`docs/dw-production-alignment-2026-05-25.md`:**

- **B1 (new feature):** `dw_use("https://...")` is now a first-class
  call site.  R: new `.is_allowlisted_url()`, `.dw_frozen_root()`,
  `.url_to_frozen_path()`, `.write_remote_provenance()`,
  `.download_and_freeze()`, `.resolve_remote_url()` in `r/R/dw_io.R`,
  with `dw_use()`'s read resolver dispatching on
  `^https?://`.  Python: same shape in `python/src/dw_io.py`.
  Allowlist is **empty by default** so the toolkit ships
  consumer-neutral; the consumer's profile populates
  `dw_url_allowlist` (R global) / `_state.dw_url_allowlist` (Python).
  Reviewer mode refuses to fetch new URLs; producer mode downloads
  once and writes a `.provenance.json` with `sha256` + `bytes` +
  `fetched_at` + `fetched_by` + `dw_mode`.  Three new `_state` keys:
  `dw_url_allowlist`, `dw_frozen_root`, `githubFolder`.

- **B2 (QoL fix):** `dw_save` auto-detects gzip when the path already
  ends in `.gz` (was previously a foot-gun: passing
  `compress = FALSE` and a `.gz` path would write the file
  uncompressed under the misleading name).

- **B3 (robustness fix):** `.provenance.json` sidecar write is now
  wrapped in `tryCatch` (R) / `try/except` (Python) so a
  non-serialisable metadata value warns rather than rolling back the
  primary file.  Sidecars are metadata; the asset is what matters.

- **B4 (bug fix):** `dw_api.R` UIS-fetcher URL-encodes query keys +
  values via `utils::URLencode(reserved = TRUE)`; previously param
  values containing `&` / `=` / spaces / non-ASCII would corrupt the
  query.  Default cache extension for `http` and `github_raw` APIs
  bumped from `csv` to `rds` (R) / `pkl` (Python) so text and binary
  payloads round-trip correctly.

**Regression tests:** `python/tests/manual/smoke_test.py` now exercises
5 new B1–B4 invariants (20 total).  `R CMD check` remains 0/0/0.

## v0.3.0 (2026-05-25)

First release with full **Python parity** for every R helper, plus the
**R Roxygen-complete reference** (NAMESPACE + 26 Rd files + pkgdown
config), and a **three-part error envelope** (`[cso_toolkit.<func>]
WHAT / Why / Fix`) standardised across R and Python.

**Python helpers (new):**

- `python/src/` — full Python port of every R helper.  Same behaviour
  contract; mode-aware path routing, Z: drive mirror, provenance
  sidecars, version-drift detection.  Imports via
  `from cso_toolkit import dw_save, dw_use, dw_api_fetch, ...`.  10
  modules + foundation (`_state.py`, `__init__.py`); 26 public entries.
- `python/pyproject.toml` — optional `pip install -e python/` for
  local development; vendoring remains the production model.
- `python/src/py.typed` — PEP 561 marker so type-checkers see the
  type hints when consumers vendor the package.
- `python/tests/manual/smoke_test.py` — bootstraps `python/src/` under
  the name `cso_toolkit`, then exercises 15 invariants end-to-end
  (`dw_save` → `dw_use` roundtrip + provenance sidecar; `dw_isid`
  duplicate detection; `aggregate_data_v2` with coverage threshold;
  `dw_nestweight` preserves stratum totals; `create_profile` +
  `review_profile` pass all required checks; `test_scripts` catches a
  raw `pd.read_csv`; `cso_toolkit_check` returns `None` on missing
  manifest; plus 3 regression checks for path-prefix matching,
  secrets-redaction, and `_get` falsy-value handling).
- `python/tests/manual/error_envelope_test.py` — 30-path contract test
  asserting every public Python raise emits the
  `[cso_toolkit.<func>]` prefix + `Fix:` guidance.
- `docs/dw_io_python_reference.md` + `docs/dw_api_python_reference.md`
  — per-function references mirroring the existing R-side docs.
- Every public Python function carries a `Raises:` section enumerating
  the typed exceptions it can raise.  Every raise site emits a
  three-part **WHAT / WHY / HOW** message prefixed
  `[cso_toolkit.<func>]` so callers can grep and so library messages
  stand out from upstream traceback noise.
- HTTP, JSON-parse, CSV-parse, and YAML failures in `dw_api.py` and
  `generate_markdown_report.py` are wrapped with the same envelope —
  no bare `requests.HTTPError` / `KeyError` / `pd.errors.ParserError`
  bubbles up uncaught.
- Sensitive keys (`token`, `headers`, `api_key`, `password`, …) in
  `dw_api_fetch` kwargs are redacted before they reach the
  `.provenance.json` sidecar (`_redact_sensitive` walker in
  `dw_api.py`).
- `dw_is_canonical` now uses a path-aware descendant check so
  `/data/wrk-canary/...` no longer false-matches a root of
  `/data/wrk-can`.

**R helpers (documentation):**

- Roxygen pass across `dw_io.R`, `dw_api.R`, `cso_toolkit_sync.R`,
  `generate_markdown_report.R`, and `aggregate_data.R`. Every exported
  function now has `@param` / `@return` / `@export`; every internal
  helper carries `@keywords internal` + `@noRd`. The package now ships
  a generated `NAMESPACE` exporting 26 functions and a `man/` directory
  with one `.Rd` per export. No behaviour change.
- `@seealso` + `@family` Roxygen tags added on every export, grouped
  into eight families (`io`, `api`, `sync`, `aggregate`,
  `survey-weights`, `reporting`, `scaffolding`, `audit`).
- `r/_pkgdown.yml` — pkgdown reference site config with the eight
  grouped sections; UNICEF cyan/navy bootstrap theme.
- `r/LICENSE` — CRAN-style 2-line MIT pointer so `License: MIT + file
  LICENSE` resolves under `R CMD check`.
- `r/R/zzz.R` — single shared `.cso_require()` helper plus
  `utils::globalVariables()` declarations for dplyr / tidyr NSE
  references. Previous duplicate `.cso_require()` definitions in
  `aggregate_data_v2.R` and `generate_markdown_report.R` removed; calls
  moved into public function bodies to avoid source-time side effects.
- Every R `stop()` / `warning()` now follows the same three-part
  envelope as Python: `[cso_toolkit.<func>] WHAT.\n  Why: ...\n  Fix:
  ...` with `call. = FALSE`.
- `r/DESCRIPTION` — version bumped to `0.2.1.9000` (dev) ahead of the
  next release. `Imports:` now lists `dplyr`, `tidyr`, `tibble`,
  `rlang` (previously only `data.table` / `digest` / `jsonlite` /
  `yaml` / `readr`). `Suggests:` adds `readxl` and `writexl`.
- `R CMD check` now passes 0 errors / 0 warnings / 1 environmental
  note (was 1 error / 4 warnings / 3 notes).

**Sync / vendoring infrastructure:**

- `templates/.toolkit_manifest.yml` — header expanded with a field-by-field
  reference; `pulled_version` bumped to `v0.2.0`; sample `vendored:` list
  now mentions the seven optional helpers as commented-out entries so
  consumers can opt in without re-deriving the file list.
- `r/tests/manual/check_consumer_side.R` — manual smoke test that
  simulates a consumer repo, drops a manifest into it, sources the
  vendored helpers, and calls `cso_toolkit_check()` end-to-end against
  the live GitHub API. Use as a release-eve verification.

**Documentation:**

- `r/README.md`, `python/README.md`, `stata/README.md` — new
  per-language top-level READMEs with install paths, layout, quick
  start, mode contract, error envelope, testing.
- Top-level `README.md` Status + Versioning bullets refreshed to
  reflect the v0.2.0 / v0.3.0 release window (previously frozen on
  v0.1.0-rc1).
- `r/R/README.md` — added link to Python siblings; manifest example
  bumped `v0.1.0-rc1 → v0.2.0`.

## v0.2.0 (2026-05-24)

Stata helpers shipped; R analytical helpers expanded; rebrand as the
UNICEF Chief Statistician Office (CSO) toolkit.

**Stata helpers (new):**

- `stata/src/dw_save.ado` — uniform Stata `save` wrapper with `isid` +
  `compress` + sibling `.provenance.json` sidecar matching the R-side
  shape. Honours producer / reviewer mode via `$dw_mode`; canonical
  writes blocked in reviewer mode unless `allow_canonical_write` is
  passed. Lineage: `edukit_save` (Diana Goldemberg).
- `stata/src/dw_compare.ado` — merges two `.dta` files on `idvars` and
  classifies each value column as identical / numerically-equivalent /
  different. Lineage: `comparefiles` (Kristoffer Bjärkefur).
- `stata/src/dw_mkdir.ado` — recursive `mkdir` for Stata. Lineage:
  `rmkdir` (Kristoffer Bjärkefur).

**R helpers (additions):**

- `aggregate_data.R` — original `aggregate_data()` (mean / weighted_mean,
  optional global aggregate, population + country coverage). Lifted from
  `DW-Production/00_functions/`. Kept for back-compat.
- `aggregate_data_v2.R` — `aggregate_data_v2()` with `weighted_mean`, `mean`,
  `sum`, `proportion`; coverage threshold; metadata columns. Ships
  `generate_agg_footnote()`, `apply_time_window()`, and a v1-compatible
  wrapper that delegates the v1 signature to v2.
- `dw_nestweight.R` — port of World Bank EduAnalyticsToolkit
  `edukit_nestweight` (Diana Goldemberg). Redistributes survey weights
  from missing nested observations so per-stratum totals are
  preserved.
- `generate_markdown_report.R` — `generate_markdown_report()` +
  `process_all_csv_files()`. Descriptive-stats Markdown reports from CSV
  files; handles missing country / year / indicator columns gracefully.
- `create_sector_script.R` — `create_sector_script(sector_name, sector_code,
  base_dir = ".", ...)` scaffolds a `<base_dir>/<code>/00_run_<code>.R`
  template with profile verification, logging, runtime tracking, and
  try-catch. **Generalized over the DW-Production original**: `base_dir`,
  `profile_name`, `profile_file`, `input_subpath`, `output_subpath` are
  parameters. DW-Production consumers get the original behaviour via the
  convenience wrapper `create_dw_sector_script()`.
- `profile_helpers.R` — `create_profile(repo_name, ...)` scaffolds a
  `profile_<repo>.R` template with the standard CSO building blocks
  (cross-platform user identification, YAML config load, optional
  producer / reviewer `dw_mode` block, optional Z: drive advisory,
  packages block, profile sentinel). `review_profile(path, ...)` audits an
  existing profile for the same blocks and reports `pass` / `warn` /
  `fail` per check.
- `test_scripts.R` — `test_scripts(path, ...)` recursively scans a
  directory of `.R` scripts and flags any direct call to a raw file-IO or
  external-API command that `dw_io.R` / `dw_api.R` is meant to wrap.
  Built-in rule registry covers `read_csv` / `write_csv`, `fread` /
  `fwrite`, `saveRDS` / `readRDS`, `save` / `load`, `read_dta` /
  `write_dta`, `read_xlsx` / `write_xlsx`, `read_parquet` /
  `write_parquet`, `read_json` / `write_json`, `read_yaml` / `write_yaml`
  (IO family), plus `httr::GET/POST`, `fromJSON(url)`, `readSDMX`,
  `wbstats::wb_data`, `get_ilostat`, and `download.file` (API family).
  Per-line escape hatch via `# cso-allow: <rule-id>` trailing comment;
  CI mode via `error_on_violation = TRUE`.

**Documentation (additions / changes):**

- README — rebranded as the **UNICEF Chief Statistician Office (CSO)
  toolkit** and added an **Objective and motivation** section spelling out
  that the repo exists to facilitate the reproducibility and scalability
  of analytics developed by the UNICEF Chief Statistician Office (CSO),
  within the Office of Strategy and Evidence (OSE). Citation block
  updated to match.
- `docs/dw_io_reference.md` — per-function reference for `dw_io.R` lifted
  out of the DW-Production `00_functions/README.md`.
- `docs/dw_api_reference.md` — per-function reference for `dw_api.R` (same
  lift; behaviour matrix, supported APIs, worked SDMX example, sector
  migration checklist).
- Workflow diagrams (`docs/workflow_*.svg`) added.

## v0.1.0-rc1 (2026-05-24)

First release candidate. Extracted from `unicef-drp/DW-Production` PR #89.

**R helpers (feature-complete):**
- `dw_io.R` — `dw_save`, `dw_use`, `dw_compare`, `dw_merge`, `dw_isid`,
  `dw_verify_z`, `dw_resolve_path`, `dw_is_canonical`. Auto-dispatch by
  extension. `.provenance.json` sidecars with sha256.
- `dw_api.R` — `dw_api_fetch`, `dw_api_cached`, `dw_api_inventory`. Supports
  `uis`, `sdmx`, `sdmx_codelist`, `wb`, `wb_indicators`, `ilo`, `unsd_sdg`,
  `github_raw`, `http`, `json_get`. Per-api default extension picker.
  Reviewer-mode hard-stop via `dw_require_no_api()`.
- `cso_toolkit_sync.R` — `cso_toolkit_check`, `cso_toolkit_diff`,
  `cso_toolkit_pull`. Gracefully no-ops when upstream is unreachable.

**Stata helpers (scaffolded, empty):**
- `stata/src/` placeholder. Ships in v0.2.

**Python helpers (scaffolded, empty):**
- `python/src/` placeholder. Ships in v0.2.

**Docs:**
- `docs/roles_and_workflow.md` — PRODUCER / REVIEWER / INGESTOR three-role
  model; folder layout; per-role workflow; forbidden boundaries.
- `docs/toolkit_strategy.md` — vendoring rationale; version-drift workflow;
  three-phase rollout.
- `docs/mode_contract_integration.md` — how to wire `dw_mode` into a sector
  profile (new in this repo).

**Templates:**
- `templates/dbm_submission_template.md` — eight-section pre-deposit checklist
  with the 2026-05-24 ed pilot as a worked example.

**Known limitations:**
- Stata / Python implementations not yet shipped.
- HIV and WASH sectors in DW-Production still write Stata `save` commands to
  canonical paths; mode-routing in Stata depends on v0.2.
- `cso_toolkit_pull()` does not yet patch sector-specific overrides; a vendor
  with local edits will see them reverted.
