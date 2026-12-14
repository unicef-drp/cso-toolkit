# A synthetic region release for the dw_groupings() and dw_aggregate_groupings() tests.
#
# The real release file is private, so no row of it is kept here. The
# fixtures below have its column layout and made-up memberships.

.REGION_RELEASE_COLUMNS <- c(
  "source_agency", "aggregate_type", "aggregate_type_id", "aggregate_version",
  "valid_from", "valid_to", "is_latest", "native_aggregate_name",
  "native_aggregate_code", "native_country_name", "unicef_root_code",
  "unicef_aggregate_code", "unicef_country_name", "country_iso3",
  "country_iso2", "country_m49", "unicef_iso3_ext", "source_of_data",
  "source_of_data_type", "relevant_for"
)

# A made-up commit hash for a synthetic release: one hexadecimal character,
# forty times.
grouping_ref <- function(ch = "a") strrep(ch, 40)

# Where the toolkit keeps the release file of commit `ref` under `frozen_root`.
region_release_path <- function(frozen_root, ref) {
  file.path(frozen_root, "raw.githubusercontent.com", "unicef-drp",
            "Country-and-Region-Metadata-API-DB", ref, "country_region.csv")
}

# A data frame in the release layout from a short description: `map` needs
# REF_AREA and GROUP; GROUPING (default "TEST_GROUPING"), GROUP_NAME,
# COUNTRY (the source's name of the country), UNICEF_NAME (its UNICEF
# name) and is_latest (default "True") are optional.
region_release_frame <- function(map) {
  n <- nrow(map)
  pick <- function(col, default) {
    v <- if (col %in% names(map)) as.character(map[[col]]) else rep(default, n)
    v[is.na(v)] <- ""
    v
  }
  out <- as.data.frame(matrix("", nrow = n, ncol = length(.REGION_RELEASE_COLUMNS),
                              dimnames = list(NULL, .REGION_RELEASE_COLUMNS)),
                       stringsAsFactors = FALSE)
  out$is_latest             <- pick("is_latest", "True")
  out$unicef_root_code      <- pick("GROUPING", "TEST_GROUPING")
  out$aggregate_type_id     <- out$unicef_root_code
  out$unicef_aggregate_code <- pick("GROUP", "")
  out$native_aggregate_name <- if ("GROUP_NAME" %in% names(map)) pick("GROUP_NAME", "") else
    paste("Region", out$unicef_aggregate_code)
  out$country_iso3          <- pick("REF_AREA", "")
  out$native_country_name   <- pick("COUNTRY", "")
  out$unicef_country_name   <- pick("UNICEF_NAME", "")
  out
}

# Freeze a synthetic release for the rest of the calling test: writes the
# file (a release-layout frame built from `map`, or `raw` written as it
# is) with its provenance record, points `dw_frozen_root` at it and makes
# `ref` the session's release. `sidecar = FALSE` leaves the record out.
# Returns the path of the file.
local_region_release <- function(map = NULL, root = NULL, ref = grouping_ref("a"),
                                 raw = NULL, sidecar = TRUE, .frame = parent.frame()) {
  if (is.null(root)) root <- withr::local_tempdir(.local_envir = .frame)
  frozen_root <- file.path(root, "_frozen")
  path <- region_release_path(frozen_root, ref)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  frame <- if (is.null(raw)) region_release_frame(map) else raw
  con <- file(path, open = "wb")
  utils::write.csv(frame, con, row.names = FALSE, na = "")
  close(con)
  if (isTRUE(sidecar)) {
    jsonlite::write_json(list(sha256 = digest::digest(file = path, algo = "sha256")),
                         paste0(path, ".provenance.json"), auto_unbox = TRUE)
  }

  had <- exists("dw_frozen_root", envir = .GlobalEnv, inherits = FALSE)
  old <- if (had) get("dw_frozen_root", envir = .GlobalEnv) else NULL
  assign("dw_frozen_root", frozen_root, envir = .GlobalEnv)
  withr::defer({
    if (had) assign("dw_frozen_root", old, envir = .GlobalEnv)
    else if (exists("dw_frozen_root", envir = .GlobalEnv, inherits = FALSE)) {
      rm("dw_frozen_root", envir = .GlobalEnv)
    }
  }, envir = .frame)
  withr::local_options(list(dw.grouping_ref = ref), .local_envir = .frame)
  path
}
