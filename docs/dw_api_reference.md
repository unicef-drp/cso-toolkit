# `dw_api.R` — uniform mode-aware API wrapper reference

Detailed per-function reference for the API wrapper shipped in
[`r/R/dw_api.R`](../r/R/dw_api.R). Companion overview lives in the top-level
[README](../README.md); the producer / reviewer mode contract this wrapper
enforces is documented in
[`mode_contract_integration.md`](mode_contract_integration.md).

## `dw_api_fetch(api, fetch_key, ...)`

The companion to `dw_io.R` for **external API calls**. Sector scripts should
stop calling `fromJSON()` / `readSDMX()` / `wbstats::wb_data()` / `httr::GET` /
`httr::POST` directly and use this wrapper instead.

**Behaviour:**

| Session | Frozen copy | Action |
|---|---|---|
| Producer | present, `overwrite = FALSE` | checks it and reads it |
| Producer | none, or `overwrite = TRUE` | calls the live API, freezes the answer (via `dw_save`), reads it back |
| Reviewer | present | checks it and reads it |
| Reviewer | none | **STOPS** with `[cso_toolkit.dw_api] Reviewer mode forbids live API calls`: a Database Manager must fetch it in producer mode |
| Reviewer | `overwrite = TRUE` | **STOPS**: only a producer replaces a frozen fetch |

A live call needs `dw_mode` to be `"producer"` and `dw_apis_allowed` to be
`TRUE`; the profile sets both.

**Where it is** in the deposit:

```
<rawdata>/_apis/
    <api>/
        <fetch_key>.<ext>
        <fetch_key>.<ext>.provenance.json
```

An overwrite keeps the copy it replaces, with its record, as
`_superseded/<fetch_key>__<fetch time>__<start of its SHA-256>.<ext>` in the
same folder, and never deletes it. `dw_api_fetch(api, key, fetched_at =
"2026-12-01")` reads it, in any mode, and never calls the API; a reviewer reads
the deposit's copies when it has any. Two copies of the same second are told
apart by the start of their SHA-256: `"2026-12-01T05:31:00Z__4a7f58ea"`.

A table is a `.csv`; an answer that is not a table is kept as the text that
was sent, `.json` or `.txt`. The record has the request, the fetch time, the
elapsed time, the user, the mode and the SHA-256.

**What is checked before a copy is read:**

| Code | When | Level |
|---|---|---|
| `FETCH_COPY_CHANGED` | the file is not the one its record describes | stop |
| `FETCH_REQUEST_DIFFERS` | the call asks for something other than what was frozen | stop |
| `FETCH_REQUEST_NOT_COMPARED` | the record does not hold the request in a form that can be compared | a note for a producer, a warning for a reviewer |
| `FETCH_NO_RECORD` | the copy has no record | warning |
| `FETCH_NOT_DEPOSITED` | the copy read is in the session's own raw data folder, and the deposit has none or another one | warning |
| `FETCH_OLD_FORMAT` | the copy is an `.rds` of before v0.21.0; a producer's read converts it and keeps the old file | a note for a producer, a warning for a reviewer |

`ignore_args = "end_date"` leaves an argument out of the comparison, for one
that is meant to change from run to run. The handbook's
[chapter on the external-API contract](https://unicef-drp.github.io/cso-toolkit/handbook/chapters/32-external-api.html)
explains each one.

## Supported APIs (`api =` values)

| `api` | Replaces | Args |
|---|---|---|
| `"uis"` | `fromJSON("https://api.uis.unesco.org/...")` | `endpoint`, `params` |
| `"sdmx"` | `rsdmx::readSDMX(providerId = ..., flowRef = ..., key = ...)` | `providerId`, `flowRef`, `key`, `version`, `start`, `end` |
| `"sdmx_codelist"` | `httr::GET("https://sdmx.data.unicef.org/.../codelist/...")` + JSON parse | `agency`, `codelist`, `version` |
| `"wb"` | `wbstats::wb_data(indicator = ...)` | `indicator`, `start_date`, `end_date` |
| `"ilo"` | `rsdmx::readSDMX(providerId = "ILO", ...)` | `flowRef`, `key`, `version`, `start`, `end` |
| `"unsd_sdg"` | `httr::POST("https://unstats.un.org/SDGAPI/v1/sdg/Series/DataCSV", ...)` | `series_codes`, `endpoint` |
| `"github_raw"` | `read_csv("https://raw.githubusercontent.com/...")` | `owner_repo`, `ref`, `path` |
| `"http"` | `httr::GET(url, ...)` returning text | `url`, `headers` |
| `"json_get"` | `jsonlite::fromJSON(url)` | `url` |
| `"csv"` | `read.csv(url)` | `url` |

## Worked example: replace 14 hand-coded SDMX GETs with a loop

**Before** (excerpt from `nt/00_fetch_codebook.R` prior to 2026-05-23):

```r
# --- UNICEF CL_RESIDENCE ---
residence_url <- "https://sdmx.data.unicef.org/ws/public/sdmxapi/rest/codelist/UNICEF/CL_RESIDENCE/1.0?..."
residence_resp <- httr::GET(residence_url)
stop_for_status(residence_resp)
residence_json <- httr::content(residence_resp, as = "parsed", type = "application/json")
residence_codes <- residence_json$data$codelists[[1]]$codes
codebook_residence <- tibble(
  code = vapply(residence_codes, function(x) x$id, character(1)),
  ...
)
# (repeated 14 times for different codelists)
```

**After** (current file, ~50 lines instead of ~290):

```r
codelist_manifest <- tibble::tribble(
  ~sheet,                          ~agency,      ~codelist,                ~version,
  "UNICEF_CL_RESIDENCE",           "UNICEF",     "CL_RESIDENCE",           "1.0",
  # ... 13 more rows
)

codebook_sheets <- lapply(seq_len(nrow(codelist_manifest)), function(i) {
  row <- codelist_manifest[i, ]
  dw_api_fetch(
    api       = "sdmx_codelist",
    agency    = row$agency,
    codelist  = row$codelist,
    version   = row$version,
    fetch_key = sprintf("sdmx_codelist_%s_%s_%s",
                        row$agency, row$codelist,
                        gsub("[^A-Za-z0-9]+", "_", row$version))
  )
})
names(codebook_sheets) <- codelist_manifest$sheet
```

`"wb_indicators"` was removed in v0.21.0: read the list with
`wbstats::wb_indicators()` and keep it with `dw_save()`.

### A source of your own: `fetch` and `request`

```r
dw_api_fetch("my_source", "births_2025",
             fetch   = function() my_download(year = 2025),
             request = list(year = 2025))
```

The function returns a data frame and is called only where a live call is
allowed. `request` says what it asks for; a later call with another request
stops with `FETCH_REQUEST_DIFFERS`.

## `dw_api_cached()`: removed in v0.21.0

Use `dw_api_fetch()` with the same api and key: it reads the frozen copy, and
in a reviewer session it never calls the API.

## `dw_use_fetch(api, fetch_key, ..., script = NULL)`

Reads a saved fetch and never calls the API, in every mode (from v0.23.0). For a
script that only uses a fetch that another one makes. The search, the checks and
the warnings are those of `dw_api_fetch()`. When there is no copy it stops with
`FILE_NOT_FOUND` and names `script`. It is the way to read the copies of
`json_get` and `http`: `dw_use()` returns them in another form.

```r
dw_use_fetch("wb", "wb_lp", indicator = "SE.LPV.PRIM", script = "01_fetch.R")
```

## `dw_api_inventory(api = NULL, history = FALSE)`

Lists every frozen API fetch, optionally filtered to one `api`. Reads the
provenance sidecars and returns a data frame with `api`, `fetch_key`, `ext`,
`size_bytes`, `mtime`, `fetched_at`, `age_days`, `path`. Useful for the Database
Manager to see how old each copy is. `history = TRUE` also lists the earlier copies, with
`fetched_by`, `sha256` and `current`:

```r
dw_api_inventory("wb")[, 1:7]
#   api  fetch_key                     ext  size_bytes  mtime               fetched_at            age_days
# 1 wb   wb_learning_poverty_primary   csv  142136      2026-05-23 16:42    2026-05-23T16:42:31Z       221
```

## Migration checklist for a sector script

1. Identify the API call (`fromJSON` / `readSDMX` / `httr::GET` / etc.).
2. Pick the matching `api =` value from the table above.
3. Choose a stable, descriptive `fetch_key` (snake_case, includes
   distinguishing parameters in the name — e.g., `wb_lp_primary_2000_2025`).
4. Replace the call with `dw_api_fetch(api = ..., fetch_key = ..., ...)`.
5. Run once in producer mode to freeze the answers.
6. Open a PR; the smoke test passes if reviewer mode can run from the frozen
   copies without any network access.
