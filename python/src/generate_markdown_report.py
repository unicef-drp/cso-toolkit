"""Generate descriptive-statistics Markdown reports from CSV files.

Python port of ``r/R/generate_markdown_report.R``.

* :func:`dw_generate_markdown_report` — process a single CSV.
* :func:`dw_process_all_csv_files` — loop over a folder of CSVs.
"""

from __future__ import annotations

import datetime as _dt
import os
from pathlib import Path
from typing import List, Optional, Union

import numpy as np
import pandas as pd

from .dw_project import _current_user, _report_header
from .dw_warnings import _stop, _warn


def _fmt(x: float) -> str:
    """Two decimals with comma thousands separators; three significant
    digits below 1; blank for a missing value."""
    if pd.isna(x):
        return ""
    if abs(x) >= 1 or x == 0:
        return f"{x:,.2f}"
    return f"{x:.3g}"


def _tidy(mean: float, sd: float, lo: float, hi: float) -> tuple:
    """Floating-point noise as 0: a mean or SD below 1e-9 of the largest
    absolute value.  pandas' and R's arithmetic leave different noise
    (2.18e-15 for the SD of three 12.3s read from a CSV), which printed
    differently; R's .dw_report_tidy() does the same.  The SD of equal
    values is such noise, so it is 0 too; one value's SD stays NaN."""
    if pd.isna(lo):
        return mean, sd, lo, hi
    scale = max(abs(lo), abs(hi))
    if not pd.isna(mean) and abs(mean) < 1e-9 * scale:
        mean = 0.0
    if not pd.isna(sd) and abs(sd) < 1e-9 * scale:
        sd = 0.0
    return mean, sd, lo, hi


def _variable_details(data: pd.DataFrame) -> pd.DataFrame:
    """Build the per-variable summary table."""
    rows: List[List[str]] = []
    for name in data.columns:
        col = data[name]
        if pd.api.types.is_numeric_dtype(col):
            stats = _tidy(col.mean(), col.std(), col.min(), col.max())
            rows.append([name, "Numeric", str(col.nunique(dropna=True)),
                         *(_fmt(v) for v in stats)])
        else:
            rows.append([name, "String", str(col.nunique(dropna=True)),
                         "", "", "", ""])
    return pd.DataFrame(
        rows,
        columns=["Variable Name", "Type", "Unique Cases",
                 "Mean", "SD", "Min", "Max"],
    )


def _summarize(data: pd.DataFrame, group_var: str,
               value_var: str) -> Optional[pd.DataFrame]:
    """Summarise ``value_var`` grouped by ``group_var``."""
    if value_var not in data.columns:
        _warn(
            "REPORT_COLUMN_NOT_FOUND", "dw_generate_markdown_report",
            f"Column '{value_var}' not found in data. Skipping summary statistics for '{group_var}'.",
            why=f"the data have these columns: {', '.join(map(str, data.columns))}.",
            fix="pass value_column as one of the data columns; the preamble and the variable table "
                "are still written.",
        )
        return None
    val = pd.to_numeric(data[value_var], errors="coerce")
    grouped = (
        data.assign(_value=val)
        .groupby(group_var, dropna=False)["_value"]
        .agg(N="count", Mean="mean", SD="std", Min="min", Max="max")
        .reset_index()
    )
    stat_cols = ["Mean", "SD", "Min", "Max"]
    if len(grouped):
        grouped[stat_cols] = [list(_tidy(*row)) for row in
                              grouped[stat_cols].itertuples(index=False, name=None)]
    for col in ("N", "Mean", "SD", "Min", "Max"):
        grouped[col] = grouped[col].apply(_fmt) if col != "N" else grouped[col].astype(str)
    return grouped


def _cell(v: object) -> str:
    """A cell as text: blank for a missing key, a whole number without decimals."""
    if pd.isna(v):
        return ""
    if isinstance(v, float) and v.is_integer() and abs(v) < 1e15:
        return str(int(v))
    return str(v)


def _refresh_ok(fn: str, refresh: object) -> None:
    """Stop unless ``refresh`` is ``True`` or ``False``."""
    if not isinstance(refresh, bool):
        raise ValueError(
            f"[cso_toolkit.{fn}] `refresh` must be `True` or `False`.\n"
            "  Why: it says whether a report that exists is written again.\n"
            "  Fix: leave it out to write the report again, or pass `refresh=False` to keep it."
        )


def _md_table(df: pd.DataFrame) -> str:
    """Render a DataFrame as a GitHub-flavored Markdown table."""
    if df is None or len(df) == 0:
        return ""
    header = "| " + " | ".join(df.columns) + " |"
    sep = "|" + "|".join(["---"] * len(df.columns)) + "|"
    rows = ["| " + " | ".join(_cell(v) for v in row) + " |"
            for row in df.itertuples(index=False, name=None)]
    return "\n".join([header, sep, *rows])


def dw_generate_markdown_report(
    csv_file_path: Union[str, Path],
    country_column: str,
    year_column: str,
    indicator_column: str,
    value_column: str,
    output_path: Optional[Union[str, Path]] = None,
    refresh: bool = True,
) -> None:
    """Generate a descriptive-statistics Markdown report from one CSV.

    Reads the CSV at ``csv_file_path`` and writes a Markdown report
    containing a general preamble (filename, timestamp, user, number of
    observations, unique-country / -year / -indicator counts, number of
    variables), a variable-details table, and optional summary tables by
    country, year, and indicator (only when the corresponding columns
    are present).

    Parameters
    ----------
    csv_file_path
        Path to the input CSV.
    country_column, year_column, indicator_column
        Column names; absent columns are skipped silently.
    value_column
        Numeric column to summarise.
    output_path
        Directory to write ``<basename>.md`` into; a missing folder is
        created.  ``None`` writes to
        the current working directory.
    refresh
        ``True``, the default, writes the report again; ``False`` keeps a
        report that is there, and says so.

    Notes
    -----
    Below the title, a header says who produced the CSV and when, in which
    language and with which version of the toolkit, read from the record
    :func:`dw_save` writes beside the file (``not recorded`` without one);
    in a reviewer's session, who reviewed it and when; and the mode.

    Examples
    --------
    >>> import tempfile
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> d = Path(tempfile.mkdtemp())
    >>> pd.DataFrame({"countrycode": ["AAA", "AAA", "BBB"], "year": [2020, 2021, 2020],
    ...               "indicator": ["X", "X", "X"], "value": [1.0, 2.0, 3.0]}).to_csv(
    ...     d / "input.csv", index=False)
    >>> dw_generate_markdown_report(d / "input.csv", country_column="countrycode",
    ...                          year_column="year", indicator_column="indicator",
    ...                          value_column="value", output_path=d)
    Markdown report saved to ...input.md
    >>> (d / "input.md").exists()
    True
    """
    csv_file_path = Path(csv_file_path)
    if not csv_file_path.exists():
        raise _stop("FILE_NOT_FOUND", FileNotFoundError,
            f"[cso_toolkit.dw_generate_markdown_report] Input CSV not found: "
            f"{csv_file_path}\n"
            "  Fix: confirm the path; relative paths are resolved against "
            f"the current working directory ({os.getcwd()}).", path=csv_file_path
        )
    _refresh_ok("dw_generate_markdown_report", refresh)
    out_name = csv_file_path.stem + ".md"
    out_file = Path(output_path) / out_name if output_path else Path(out_name)
    if not refresh and out_file.is_file():
        print("[cso_toolkit.dw_generate_markdown_report] `refresh` is False: kept the report "
              f"that was there: {out_file}")
        return
    try:
        data = pd.read_csv(csv_file_path)  # cso-allow: io-read-csv
    except pd.errors.ParserError as exc:
        raise RuntimeError(
            f"[cso_toolkit.dw_generate_markdown_report] Could not parse "
            f"{csv_file_path} as CSV.\n"
            f"  Underlying error: {exc}\n"
            "  Fix: open the file and check for stray quotes / "
            "inconsistent delimiters; for TSV use a separate reader."
        ) from exc
    except UnicodeDecodeError as exc:
        raise RuntimeError(
            f"[cso_toolkit.dw_generate_markdown_report] {csv_file_path} is "
            "not UTF-8.\n"
            f"  Underlying error: {exc}\n"
            "  Fix: re-export the CSV as UTF-8 or call pd.read_csv with an "
            "explicit `encoding=` before passing to this helper."
        ) from exc

    time_date = _dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    user = _current_user()
    filename = csv_file_path.name

    n_countries = data[country_column].nunique() if country_column in data.columns else None
    n_years = data[year_column].nunique() if year_column in data.columns else None
    n_indicators = data[indicator_column].nunique() if indicator_column in data.columns else None
    n_variables = len(data.columns)
    n_obs = len(data)

    var_details = _variable_details(data)

    summaries: dict[str, Optional[pd.DataFrame]] = {
        "Country": _summarize(data, country_column, value_column) if country_column in data.columns else None,
        "Year": _summarize(data, year_column, value_column) if year_column in data.columns else None,
        "Indicator": _summarize(data, indicator_column, value_column) if indicator_column in data.columns else None,
    }

    lines = [
        "# Descriptive Statistics Report",
        "",
        *_report_header(csv_file_path),
        "",
        "## General Preamble",
        "",
        f"- **Filename**: {filename}",
        f"- **Date and Time**: {time_date}",
        f"- **User**: {user}",
        f"- **Number of Observations**: {n_obs}",
        f"- **Number of Unique Country Names**: {n_countries if n_countries is not None else 'N/A'}",
        f"- **Number of Unique Years**: {n_years if n_years is not None else 'N/A'}",
        f"- **Number of Unique Indicators**: {n_indicators if n_indicators is not None else 'N/A'}",
        f"- **Number of Variables in the Database**: {n_variables}",
        "",
        "## Variable Details Preamble",
        "",
        _md_table(var_details),
        "",
    ]

    section_labels = [("Country", country_column),
                      ("Year", year_column),
                      ("Indicator", indicator_column)]
    for label, col in section_labels:
        df = summaries[label]
        if df is None:
            continue
        lines.append(f"## Summary by {label}")
        lines.append("")
        lines.append(_md_table(df))
        lines.append("")

    out_file.parent.mkdir(parents=True, exist_ok=True)
    # The same bytes on every system: UTF-8, line feeds.
    out_file.write_bytes("\n".join(lines).encode("utf-8"))
    print(f"Markdown report saved to {out_file}")


def dw_process_all_csv_files(
    folder_path: Union[str, Path],
    country_column: str,
    year_column: str,
    indicator_column: str,
    value_column: str,
    output_path: Optional[Union[str, Path]] = None,
    refresh: bool = True,
) -> None:
    """Generate descriptive-statistics reports for every CSV in a folder.

    Lists every ``.csv`` file in ``folder_path`` (non-recursive) and
    calls :func:`dw_generate_markdown_report` on each.

    Parameters
    ----------
    folder_path
        Directory containing input CSVs.
    country_column, year_column, indicator_column, value_column
        Forwarded to :func:`dw_generate_markdown_report`.
    output_path
        Output directory for ``.md`` files.
    refresh
        Forwarded to :func:`dw_generate_markdown_report`.

    Examples
    --------
    >>> import tempfile
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> d = Path(tempfile.mkdtemp())
    >>> for name in ("ed.csv", "nt.csv"):
    ...     pd.DataFrame({"countrycode": ["AAA"], "year": [2020], "indicator": ["X"],
    ...                   "value": [1.0]}).to_csv(d / name, index=False)
    >>> dw_process_all_csv_files(d, country_column="countrycode", year_column="year",
    ...                       indicator_column="indicator", value_column="value",
    ...                       output_path=d / "reports")
    Processing file: ...ed.csv
    Markdown report saved to ...ed.md
    Processing file: ...nt.csv
    Markdown report saved to ...nt.md
    >>> sorted(p.name for p in (d / "reports").iterdir())
    ['ed.md', 'nt.md']
    """
    _refresh_ok("dw_process_all_csv_files", refresh)
    folder = Path(folder_path)
    for csv_file in sorted(folder.glob("*.csv")):
        print(f"Processing file: {csv_file}")
        dw_generate_markdown_report(
            csv_file, country_column, year_column,
            indicator_column, value_column, output_path, refresh,
        )
