#' Create nested folders under an existing parent
#'
#' Creates every missing folder of `newfolders` under `parent`, as Stata's
#' `dw_mkdir`. Folders that already exist are left alone, so a second call
#' does nothing. `parent` must exist: a missing parent usually means a typo,
#' so the call stops with the toolkit's error envelope and creates nothing.
#' `newfolders` may use `/` or `\` between folders.
#'
#' @param parent An existing folder.
#' @param newfolders The folders to create under `parent`, such as
#'   `"a/b/c"` or `"x\\y"`.
#' @param verbose,debug Progress messages and troubleshooting detail. `NULL`
#'   follows the session (see [dw_verbosity()]); debug implies verbose.
#' @return The full path of the last folder, `parent/newfolders` with `/`
#'   between folders, invisibly.
#' @family io
#' @examples
#' root <- tempfile("dw_mkdir_")
#' dir.create(root)
#' dw_mkdir(root, "output/tables/2026")
#' dir.exists(file.path(root, "output", "tables", "2026"))
#' dw_mkdir(root, "output/tables/2026")   # already there: nothing to do
#' unlink(root, recursive = TRUE)
#' @export
dw_mkdir <- function(parent, newfolders, verbose = NULL, debug = NULL) {
	vd <- .dw_vd(verbose, debug)
	if (!is.character(parent) || length(parent) != 1L || is.na(parent) || !nzchar(parent)) {
		stop("[cso_toolkit.dw_mkdir] `parent` must be one folder path.\n",
		     "  Fix: pass an existing folder as a single string.", call. = FALSE)
	}
	if (!is.character(newfolders) || length(newfolders) != 1L || is.na(newfolders)) {
		stop("[cso_toolkit.dw_mkdir] `newfolders` must be one path, such as \"a/b/c\".\n",
		     "  Fix: pass the folders to create under `parent` as a single string.", call. = FALSE)
	}
	parts <- strsplit(newfolders, "[/\\\\]")[[1]]
	parts <- parts[nzchar(parts)]
	if (!length(parts)) {
		stop("[cso_toolkit.dw_mkdir] `newfolders` names no folder.\n",
		     "  Fix: pass the folders to create under `parent`, such as \"a/b/c\".", call. = FALSE)
	}
	if (!dir.exists(parent)) {
		stop("[cso_toolkit.dw_mkdir] Parent folder [", parent, "] does not exist.\n",
		     "  Fix: pass an existing folder as `parent`; dw_mkdir creates only the folders in `newfolders`.",
		     call. = FALSE)
	}
	path <- sub("[/\\\\]+$", "", parent)
	for (p in parts) {
		path <- paste0(path, "/", p)
		.dw_dbg("dw_mkdir", path, if (dir.exists(path)) " exists" else " created", d = vd$d)
		if (!dir.exists(path) && !dir.create(path, showWarnings = FALSE)) {
			stop("[cso_toolkit.dw_mkdir] Cannot create folder [", path, "].\n",
			     "  Why: a file of that name may exist, or the folder may not be writable.\n",
			     "  Fix: remove or rename what is in the way, or choose another `parent`.", call. = FALSE)
		}
	}
	.dw_msg("dw_mkdir", "Folder [", path, "] was created or already existed.", v = vd$v)
	invisible(path)
}
