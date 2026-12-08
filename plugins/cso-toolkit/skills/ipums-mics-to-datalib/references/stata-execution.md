# Running Stata for this workflow

Measured on Windows with Stata 17 MP. Builds run in **batch**, not through an interactive or MCP-held session.

## Batch runs

- **Use `/e`, not `-b`.** With `-b`, Stata finishes on a completion dialog and the process never exits; it looks like a stall and the log can be cut short.
  ```powershell
  $proc = Start-Process -FilePath $stataExe -ArgumentList '/e','do','pilot.do' -WorkingDirectory $runDir -PassThru
  ```
  From Python: `subprocess.Popen([stata_exe, "/e", "do", "shard1.do"], cwd=run_dir)`. PowerShell variables are case-insensitive: `$p` and `$P` are the same variable, so do not name a process and a path alike.
- **The batch log** lands in the working directory, named after the basename of the **last argument** on the command line (`/e do shard1.do` -> `shard1.log`; `/e do x.do 2019` -> `2019.log`). Have every do-file `log using` a fixed name of its own; the generated build files do (`Doc/build/<name>.log`).
- **The exit code means nothing:** a `/e` run returns 0 after an error. Judge a run by a sentinel line its do-file prints last (`IPUMSMICS_BUILD_OK <name>`, `PILOT_DONE`, `SHARD_DONE`) and by status files it writes, and search the log for `^r\([0-9]+\);` (a bare `r;` is not an error). A missing log means "unknown", not "failed".
- **Alive but idle means failed.** A Stata process that has used a few CPU seconds in many minutes has usually stopped at an error. Check accumulated CPU time and search the log for `r(NNN);` before theorising.
- **Kill only the PIDs you started**, recorded when you launched them (`full_build.py` keeps `pids.json`). Never stop Stata by process name: the user may have an interactive Stata or an MCP-held session open.
- **Parallel sessions:** give each `set processors N` with sessions x N <= physical cores (v04: 4 sessions x 2 on 8 cores, 32 GB). Balance shards by estimated time, longest survey first into the lightest shard (`full_build.py prepare`).
- **Do not edit** an ado, a shard do-file or anything under the build root while a run uses it, and do not start a second run into the same root.
- `clear all` keeps globals and do-file arguments, so `global datalib` set before it survives.
- `dir` on a missing folder is r(601); on Windows `dir` lowercases names unless `respectcase` is given (ipumsmics passes it).

## Stata's Python integration

`ipumsmics` (sha256 of each `.dat` and syntax) and `dw_save` (sidecar sha256 and UTC time) call Python from Stata. Stata 17 loads only Python versions it supports (3.11 worked; newer releases did not); point it at one with `python set exec`. Check before a long run: `python: import hashlib` must succeed in the same Stata. Without it, hashes come out `unavailable` and `check_build.py` fails every output.

## Supervising a long build

- Start `full_build.py run` in the background; it launches the shards detached and polls every 30 s.
- Watch with `full_build.py status` (counts and failures from the status files) rather than reading logs.
- A shard that ends without `SHARD_DONE` is reported; read the end of its log for `r(NNN);`.
- After a stop, `prepare` again (it lists only outputs with no sidecar and moves the old round's shard files aside) and `run` again.

## The Stata MCP server (`mcp__stata__*`)

Where it reduces errors:

- inspecting a finished `.dta` interactively: `describe`, `isid sample serial ...`, `duplicates report`, `datasignature confirm`, `codebook, compact` on a few variables;
- reading a build log or `r()` results without opening a multi-megabyte file in full;
- help lookups (`help dw_save`, `help infix`) and trying a one-line fix before writing it into a do-file.

Where not to use it:

- **the builds** (pilot, determinism rerun, full build): use batch. Batch gives one log per run, real parallelism across sessions, and runs that survive the agent's session; earlier agents doing datalib work stalled on MCP-held sessions;
- anything long-running or that writes into the library tree.

The v04 builds did not use the MCP server. Two rules when it is used: never print data rows (inspect structure, counts and checks, not values), and never point it at a root a batch build is writing.
