# What the v04 pilot and verification found

Pilot (6 December 2026): BGD_2019 (one sample), KEN_2013 (three counties), PAK_2019 (two provinces) and KAZ_2024 (new to IPUMS), all units, 25 outputs, into a local root with the datalib layout.

## Results that are now gates

- **Rows:** every output's row count equals the sum of its `.dat` record counts (KEN_2013 hh: 1,500 + 1,500 + 1,680 = 4,680).
- **Reverse check:** passed for every build file.
- **Idempotence:** placing KEN_2013 a second time copied nothing ("0 files copied, 30 already present and identical"); building again without `replace` refused with r(602).
- **Determinism:** rebuilding BGD_2019 hh, KEN_2013 wm and PAK_2019 hl gave the same `datasignature` as the first build (e.g. `64400:204(79059):90087780:3112901919` both times) and a different sha256 (Stata stamps the save time). Gate on `datasignature`.

## Differences from v03 that are expected, not errors

- **v03 held one sub-sample of multi-sample surveys.** KEN_2013 v03 hh has 1,680 rows: one county (the `ke2013d` count). v04 has 4,680, three counties. More rows than the previous vintage in a multi-sample survey is the fix, not a fault; explain each case from the sample map.
- **v03 carried the pooled union of variables.** Its files held every variable of the whole IPUMS extract, many of them constant or empty for a given survey. v04 keeps only each sample's own variables (the syntax file's final `keep`). So "variables dropped" against v03 is large and expected; a variable dropped that the sample's syntax does keep would be a fault.
- Row counts can also differ because IPUMS revised a sample between releases. Any change is flagged for review with a reason, not treated as failure.

## Practical lessons

- **The "sha256[:12]" in the IPUMS-side verification notes is not a zip hash.** It is a variable-list fingerprint: `sha256(",".join(sorted(lower(union of the final keep lists))))`. The first verification run compared it with the zips' sha256 and failed all seven zips; counts, pairs and CRCs were fine. `verify_extract.py` computes the fingerprint, and records the whole-zip sha256 separately as the new baseline.
- **Logs are large.** The syntax echoes every `replace`, so a small survey's build log runs to megabytes and the pilot's batch log to about 690,000 lines. Search logs for sentinels and `r(NNN);`; never read them whole into an agent's context.
- **Runtime model** (pilot): about 5 s per output plus about 0.9 s per MB of `.dat`. `full_build.py` uses it to balance shards (`--fixed-s`, `--s-per-mb`). Re-estimate from the pilot of each new extract.
- **Disk:** the v04 extract unzips to 6.9 GB; the pilot root for four surveys took about 0.8 GB, mostly `.dat` copies and logs. Check free space before the full build.
- **Trailing columns:** 499 v04 `.dat` files carry columns the syntax never reads; they are kept, which is why `.dat` byte counts exceed what the layout needs.
- **Sidecar paths:** the `dw_save` sidecar's `path` is the build machine's absolute path; the deposit step must rewrite it (see `build-file.md`).
