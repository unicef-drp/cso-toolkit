# Stata field check (#334)

Since #334, the toolkit's Stata `dw_save` and `dw_collaboration` no
longer use Stata's Python. They call operating-system tools through
`shell`:

- the SHA-256 hasher (`certutil` on Windows), with the Java that ships
  with Stata 17 or later as its fallback;
- the clock (`reg query`, with PowerShell as a fallback);
- `git`.

These were tested on one development laptop only. Before v1.0.0
(#447), someone who uses Stata in a sector team runs
[`field_check.do`](field_check.do) once on their own computer and
sends back the log it writes. It checks that each tool runs there, as
Stata runs it, and then makes one end-to-end guarded `dw_save`.

## For the person running it

1. Get a copy of the repository at the `develop` branch, using git or
   the ZIP download, and note the folder it is in (`<clone>` below).
2. Open Stata (16 or later) as you normally do for project work, on the
   same computer and account.
3. In the Command window, run:

   ```stata
   do "<clone>/stata/field_check/field_check.do" "<clone>/stata/src"
   ```

   It takes under a minute. It writes only to a new folder in Stata's
   temporary folder, which it deletes at the end, and its own log in
   your working folder (or in the temporary folder if the working folder
   is read-only). At the end, even after an error or Break, it puts back
   the data in memory, the ado path, the random-number state and the
   `dw_*` settings, and unloads the toolkit programs it loaded, so your
   project's own copies load again. It does not run `discard`, so stored
   estimates and open graphs are kept.
4. The last lines say `FIELD CHECK: PASS`, `PASS with N warning(s)` or
   `FAIL`, and give the log's path. Send that log file back, whatever
   the result.

The log names your user folder, your working folder and the program
paths on your computer. It contains no data and no passwords. If your
working folder is synced to a team (OneDrive, Teams, a shared drive),
`cd` to a local folder first, or the log is shared with it.

## Reading the result

| Item | Checks | If it fails |
| --- | --- | --- |
| 1a, 1b | Stata 16+; the helpers come from this clone | Upgrade Stata, or fix the `src` path |
| 2a | `shell` runs | Shell is disabled by policy: no hash, UTC time or guards; a multi-producer `dw_save` stops unless `takeover` |
| 3 | `certutil`, `reg`, `powershell`, `git` are on the PATH that `shell` sees | Name the missing tool; `git` is often installed for one account only, or is missing from the PATH Stata inherits |
| 4a–4c | The OS hasher gives the right SHA-256, including for a 2 MB file and folders with spaces or accented letters | Without it, hashing depends on Stata's Java (4e); without both, files over 1 MB get no `sha256` and a guarded save stops (decision 16) |
| 4d | The Mata fallback hasher, for files up to 1 MB | A bug: report it |
| 4e | Stata's own Java gives the right SHA-256 for a 2 MB file and in a folder with accented letters (Stata 17 or later; a note only in Stata 16) | A warning when Java gives no hash: it is used only when the OS hasher fails. A wrong hash is a bug: report it |
| 5a, 5b | The registry time-zone offset; PowerShell's UTC clock | 5b is a warning only when 5a works and `TZ` is unset |
| 5d | `_dw_utc` agrees with an independent UTC clock to within 2 minutes. Where the only second clock is the tool `_dw_utc` itself used (PowerShell when `TZ` is set; `date -u` on macOS and Linux), it checks instead that the offset from local time is plausible, and says so | A wrong `written_at`: report it |
| 6a–6c | git runs from Stata; `_dw_git` reads the branch and commit and tells a committed file from a changed one | The multi-producer guards cannot see git |
| 7a–7c | `dw_collaboration` and two guarded `dw_save` writes in a multi-producer test project | The guarded save is broken on this computer |
| 7d | After the file is changed outside `dw_save`, the next `dw_save` refuses with error 459 (the out-of-band guard) | The guard does not fire: report it |
| 7e | A producer's save in a project that keeps its originals in the repository (`places`, from v0.23.0): the same file and a record in the three places. Teams and Z: are test folders here | Report it, with the log |
| 7f, 7g | A newer file on Teams is not replaced before it is read; the read brings it into the repository and keeps the earlier one. Stata 16 cannot keep it, and stops | 7f: a colleague's work can be lost. Report it |
| 8 | The test folder is gone (deleted through `shell`, or with Stata's own `erase` and `rmdir`) | A warning: delete the folder it names by hand |
| stopped | An error or Break ended the check early; the items after it did not run | Send the log: the error above it says where |

Only Windows has been tried so far. On macOS and Linux the check uses
`shasum` or `sha256sum` and `date -u`, and is untested.
