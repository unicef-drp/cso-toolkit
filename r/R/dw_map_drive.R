#' Map the network drive from the user config (Windows)
#'
#' Maps the configured network drive (default `Z:`) with `net use`, as
#' Stata's `dw_map_drive`. The letter and the share come from `letter` and
#' `unc`, else from `dwZDrive` and `dwZDriveUNC` in `user_config.yml` (the
#' user's block first, then the top level, as the profile reads it). Safe by
#' default: a letter that is already there is left alone when it points to
#' the same share or to no share (a local disk); one that points elsewhere is
#' remapped only with `force = TRUE`.
#'
#' @param letter The drive letter, such as `"Z:"` or `"z"`. `NULL` reads
#'   `dwZDrive` from the config, else `"Z:"`.
#' @param unc The share, such as `"\\\\host\\share"`. `NULL` reads
#'   `dwZDriveUNC` from the config.
#' @param config The user config file. `NULL`:
#'   `<USERPROFILE or HOME>/.config/user_config.yml`, if it exists.
#' @param persistent `TRUE` (default) keeps the mapping after a restart.
#' @param force `TRUE` remaps a letter that points to another share.
#' @param dryrun `TRUE` shows the `net use` commands and changes nothing.
#' @param discover `TRUE` only reports the share behind `letter` (default
#'   `"Z:"`), for copying into `dwZDriveUNC`.
#' @param verbose,debug Progress messages and troubleshooting detail. `NULL`
#'   follows the session (see [dw_verbosity()]); debug implies verbose.
#' @return A list: `status` (`"mapped"`, `"already-mapped"`, `"dryrun"`,
#'   `"failed"`, or `"discover"`), `letter` (upper case, with a colon) and
#'   `unc` (for `discover`, the share found, `""` if none).
#' @family io
#' @examples
#' if (.Platform$OS.type == "windows") {
#'   # Show what would be run; nothing is mapped
#'   dw_map_drive(letter = "y", unc = "\\\\host\\share", dryrun = TRUE)
#' }
#' @export
dw_map_drive <- function(letter = NULL, unc = NULL, config = NULL, persistent = TRUE,
                         force = FALSE, dryrun = FALSE, discover = FALSE,
                         verbose = NULL, debug = NULL) {
	vd <- .dw_vd(verbose, debug)
	if (!.dw_is_windows()) {
		stop("[cso_toolkit.dw_map_drive] Maps a Windows network drive; this session is ",
		     Sys.info()[["sysname"]], ".\n",
		     "  Fix: mount the share with your system's own tools.", call. = FALSE)
	}
	if (isTRUE(discover)) {
		letter <- .dw_drive_letter(letter)
		remote <- .dw_drive_remote(letter)
		if (nzchar(remote)) {
			.dw_msg("dw_map_drive", letter, " is mapped to: ", remote,
			        "  -> add to user_config.yml:  dwZDriveUNC: '", remote, "'", v = vd$v)
		} else {
			.dw_msg("dw_map_drive", "No mapping found on ", letter, ".", v = vd$v)
		}
		return(list(status = "discover", letter = letter, unc = remote))
	}
	if (is.null(letter) || is.null(unc)) {
		cfg <- .dw_drive_config(config)
		.dw_dbg("dw_map_drive", "config: dwZDrive=", cfg$dwZDrive %||% "", " | dwZDriveUNC=",
		        cfg$dwZDriveUNC %||% "", d = vd$d)
		if (is.null(letter)) letter <- cfg$dwZDrive
		if (is.null(unc)) unc <- cfg$dwZDriveUNC
	}
	letter <- .dw_drive_letter(letter)
	if (is.null(unc) || !nzchar(unc)) {
		stop("[cso_toolkit.dw_map_drive] No share to map.\n",
		     "  Fix: set 'dwZDriveUNC' in your user_config.yml, or pass `unc`. If ", letter,
		     " is already mapped, run dw_map_drive(discover = TRUE) to read its share.", call. = FALSE)
	}
	result <- function(status) list(status = status, letter = letter, unc = unc)

	avail <- .dw_drive_available(letter)
	current <- .dw_drive_remote(letter)
	.dw_dbg("dw_map_drive", letter, ": available=", avail, " | current share=", current, d = vd$d)
	if (avail) {
		if (identical(current, unc) || !nzchar(current)) {
			.dw_msg("dw_map_drive", letter, " already mapped: nothing to do.", v = vd$v)
			return(result("already-mapped"))
		}
		if (!isTRUE(force)) {
			stop("[cso_toolkit.dw_map_drive] ", letter, " is mapped to a different share (", current, ").\n",
			     "  Fix: pass force = TRUE to remap it to ", unc, ".", call. = FALSE)
		}
	}
	del_args <- c(letter, "/delete", "/y")
	map_args <- c(letter, shQuote(unc, type = "cmd"), paste0("/persistent:", if (isTRUE(persistent)) "yes" else "no"))
	remap <- avail && isTRUE(force)
	if (isTRUE(dryrun)) {
		if (remap) .dw_msg("dw_map_drive", "[dryrun] net use ", paste(del_args, collapse = " "), v = vd$v)
		.dw_msg("dw_map_drive", "[dryrun] net use ", paste(map_args, collapse = " "), v = vd$v)
		return(result("dryrun"))
	}
	if (remap) .dw_net_use(del_args)
	out <- .dw_net_use(map_args)
	# A share just mapped over a slow connection gets longer to answer
	if (.dw_drive_available(letter, timeout = 15)) {
		.dw_msg("dw_map_drive", "Mapped ", letter, " -> ", unc, " (persistent: ", isTRUE(persistent), ").",
		        v = vd$v)
		return(result("mapped"))
	}
	.dw_warn("DRIVE_NOT_MAPPED", "dw_map_drive",
	         paste0("Failed to map ", letter, " -> ", unc, ". net use said:\n  ", paste(out, collapse = "\n  ")),
	         why = "Windows could not reach the share, or was refused.",
	         fix = "check the share name and that you are on the network (VPN), then run again.")
	result("failed")
}

#' Whether this session runs on Windows
#' @return `TRUE` or `FALSE`.
#' @keywords internal
#' @noRd
.dw_is_windows <- function() identical(.Platform$OS.type, "windows")

#' A drive letter, upper case with a colon (`"z"`, `"Z:/"` -> `"Z:"`)
#' @param letter A letter, or `NULL`/`""` for `"Z:"`.
#' @return The letter as `"X:"`.
#' @keywords internal
#' @noRd
.dw_drive_letter <- function(letter) {
	if (is.null(letter) || !nzchar(letter)) letter <- "Z:"
	paste0(toupper(substr(letter, 1L, 1L)), ":")
}

#' Whether a drive letter has a drive behind it, answered within `timeout`
#'
#' `dir.exists()` on a letter that is mapped to a share that cannot be
#' reached (Z: off the VPN) can wait for the whole network timeout, so a
#' drive letter is asked with `vol` in a child process with a time limit
#' (#617). The profile template (`templates/profile/deposit.R`) holds the same
#' function, for a session that does not load the toolkit; keep the two the
#' same, since in a session with both the one defined last is used.
#' @param root `"X:"` or `"X:/"`; any other path is looked up as a folder.
#' @param timeout Seconds to wait for a drive letter.
#' @return `TRUE` or `FALSE`; `FALSE` when there is no answer in time.
#' @keywords internal
#' @noRd
.dw_drive_available <- function(root, timeout = 3) {
  is_drive_letter <- .Platform$OS.type == "windows" &&
    nchar(root) <= 3 && substr(root, 2, 2) == ":"
  if (!is_drive_letter) return(dir.exists(root))
  rc <- tryCatch(
    system2("cmd", c("/c", "vol", substr(root, 1, 2)),
            stdout = FALSE, stderr = FALSE, timeout = timeout),
    error = function(e) 1L, warning = function(w) 1L
  )
  isTRUE(rc == 0L)
}

#' Run `net use` with arguments
#' @param args Arguments after `net use`, already quoted where needed (the share).
#' @return Its output lines (standard output and error).
#' @keywords internal
#' @noRd
.dw_net_use <- function(args) {
	suppressWarnings(system2("net", c("use", args), stdout = TRUE, stderr = TRUE))
}

#' The share behind a drive letter, read from `net use <letter>`
#' @param letter `"X:"`.
#' @return The "Remote name", or `""` when there is none.
#' @keywords internal
#' @noRd
.dw_drive_remote <- function(letter) {
	line <- grep("Remote name", .dw_net_use(letter), value = TRUE, fixed = TRUE)
	if (!length(line)) return("")
	trimws(sub(".*Remote name", "", sub("\r$", "", line[[1L]])))
}

#' `dwZDrive` and `dwZDriveUNC` from the user config
#'
#' Each key is read from the user's block first, then from the top level, as
#' the profile's `user_setting()` does. The user is USERNAME, then LOGNAME,
#' USER, LNAME, then the system user.
#'
#' @param config The file; `NULL` for `<USERPROFILE or HOME>/.config/user_config.yml`,
#'   which may be absent.
#' @return A list with `dwZDrive` and `dwZDriveUNC` (each possibly `NULL`).
#' @keywords internal
#' @noRd
.dw_drive_config <- function(config = NULL) {
	if (is.null(config)) {
		home <- Sys.getenv("USERPROFILE")
		if (!nzchar(home)) home <- Sys.getenv("HOME")
		if (!nzchar(home)) home <- path.expand("~")
		config <- file.path(home, ".config", "user_config.yml")
		if (!file.exists(config)) return(list())
	} else if (!file.exists(config)) {
		stop("[cso_toolkit.dw_map_drive] Config file not found: ", config, "\n",
		     "  Fix: pass the path of your user_config.yml, or pass `letter` and `unc`.", call. = FALSE)
	}
	cfg <- yaml::read_yaml(config)
	if (!is.list(cfg)) cfg <- list()
	user <- ""
	for (v in c("USERNAME", "LOGNAME", "USER", "LNAME")) {
		user <- Sys.getenv(v)
		if (nzchar(user)) break
	}
	if (!nzchar(user)) user <- Sys.info()[["user"]]
	block <- if (is.list(cfg[[user]])) cfg[[user]] else list()
	get <- function(key) {
		x <- if (!is.null(block[[key]])) block[[key]] else cfg[[key]]
		if (is.null(x)) NULL else as.character(x)[[1L]]
	}
	list(dwZDrive = get("dwZDrive"), dwZDriveUNC = get("dwZDriveUNC"))
}
