"""Aggregation helpers (v1 + v2) and time-window utilities.

Python port of ``r/R/aggregate_data.R`` and ``r/R/aggregate_data_v2.R``.

* :func:`dw_aggregate_data` — original v1 signature (mean / weighted_mean,
  optional global aggregate, population + country coverage).  Kept for
  back-compat.
* :func:`dw_aggregate_data_v2` — enhanced cross-sector signature with
  ``weighted_mean`` / ``mean`` / ``sum`` / ``proportion`` / ``total`` methods,
  coverage threshold, metadata columns.
* :func:`dw_generate_agg_footnote` — standardised footnote string for
  aggregated estimates.
* :func:`dw_apply_time_window` — filter data to latest observation within
  a time window, with exemptions.
"""

from __future__ import annotations

from typing import Iterable, Optional, Sequence

import numpy as np
import pandas as pd

from .dw_warnings import _warn


def _as_list(x):
    """A string as a one-element list, as R treats a length-one vector.

    ``by="region"`` and ``exemptions="AAA"`` were iterated character by
    character (#403); None stays None.
    """
    if x is None:
        return None
    if isinstance(x, str):
        return [x]
    return list(x)


def _count_text(x):
    """A whole-number count without a trailing ``.0``, as R prints it (#403)."""
    if isinstance(x, (float, np.floating)) and float(x).is_integer():
        return str(int(x))
    return str(x)


def _weighted_mean(values: pd.Series, weights: pd.Series) -> float:
    """NaN-safe weighted mean.  Returns ``NaN`` when no valid weight."""
    v = pd.to_numeric(values, errors="coerce")
    w = pd.to_numeric(weights, errors="coerce")
    mask = v.notna() & w.notna()
    if not mask.any() or w[mask].sum() == 0:
        return float("nan")
    return float(np.average(v[mask], weights=w[mask]))


# ---------------------------------------------------------------------------
# v1 — kept for back-compat
# ---------------------------------------------------------------------------

def dw_aggregate_data(
    data: pd.DataFrame,
    value: str,
    weight: str,
    by: Sequence[str],
    global_: bool = True,
    method: str = "mean",
    pop_coverage: bool = False,
    country_coverage: bool = False,
) -> pd.DataFrame:
    """Aggregate data with optional weighting and global aggregation.

    Original v1 helper; kept for back-compat with code that does not yet
    use :func:`dw_aggregate_data_v2`.  Calculates coverage of non-NA values
    and supports mean or weighted-mean aggregation.

    Parameters
    ----------
    data
        Input data frame.
    value
        Column name with the values to aggregate.
    weight
        Column name with weights for weighted aggregation.
    by
        Column names to group by.
    global_
        If ``True``, append a global aggregation row with each ``by``
        column set to ``"World"``.
    method
        ``"mean"`` (unweighted) or ``"weighted_mean"``.
    pop_coverage
        Include the ``Pop_Covered`` column.
    country_coverage
        Include the ``Country_Coverage`` column.

    Returns
    -------
    pd.DataFrame
        Aggregated data.

    Examples
    --------
    >>> import pandas as pd
    >>> df = pd.DataFrame({"region": ["North"] * 5 + ["South"] * 5,
    ...                    "value": list(range(1, 11)), "weight": list(range(5, 15))})
    >>> out = dw_aggregate_data(df, value="value", weight="weight", by=["region"],
    ...                      global_=True, method="mean")
    >>> print(out.to_string(index=False))
    region  Aggregate
     North        3.0
     South        8.0
     World        5.5
    """
    by = _as_list(by)
    if method not in ("mean", "weighted_mean"):
        raise ValueError(
            "[cso_toolkit.dw_aggregate_data] `method` must be 'mean' or "
            f"'weighted_mean'; got {method!r}.\n"
            "  Fix: pass method='weighted_mean' (population-weighted, the "
            "common UNICEF default) or method='mean' (unweighted)."
        )

    missing = [c for c in (value, weight, *by) if c not in data.columns]
    if missing:
        present = ", ".join(list(data.columns)[:10]) + (
            "..." if len(data.columns) > 10 else ""
        )
        raise KeyError(
            "[cso_toolkit.dw_aggregate_data] Missing required column(s): "
            f"{', '.join(missing)}.\n"
            f"  Data columns: {present}\n"
            "  Fix: check column spelling / casing; pass the correct names "
            "for `value=`, `weight=`, and each entry of `by=`."
        )

    df = data.dropna(subset=list(by)).copy()
    grp = df.groupby(list(by), dropna=False)

    val_num = pd.to_numeric(df[value], errors="coerce")
    w_num = pd.to_numeric(df[weight], errors="coerce")

    df["_total_weight"] = grp[weight].transform(lambda s: pd.to_numeric(s, errors="coerce").sum())
    df["_weight_non_na"] = np.where(val_num.notna(), w_num, 0)
    df["_non_na_count"] = np.where(val_num.notna(), 1, 0)

    def _agg(g: pd.DataFrame) -> pd.Series:
        v = pd.to_numeric(g[value], errors="coerce")
        w = pd.to_numeric(g[weight], errors="coerce")
        agg = v.mean() if method == "mean" else _weighted_mean(v, w)
        return pd.Series({
            "Aggregate": agg,
            "Pop_Covered": (g["_weight_non_na"].sum() / g["_total_weight"].iloc[0])
                            if g["_total_weight"].iloc[0] else 0.0,
            "Country_Coverage": int(g["_non_na_count"].sum()),
        })

    # `include_groups=` was added in pandas 2.2; fall back gracefully on
    # older 2.x (Copilot finding on PR #7).  Mirrors the same try/except
    # in dw_aggregate_data_v2().
    try:
        out = df.groupby(list(by), dropna=False, as_index=False).apply(
            _agg, include_groups=False,
        ).reset_index(drop=True)
    except TypeError:
        out = df.groupby(list(by), dropna=False, as_index=False).apply(
            _agg,
        ).reset_index(drop=True)

    # Re-attach by columns (apply drops them with as_index=False in some pandas versions)
    if not all(b in out.columns for b in by):
        try:
            out = df.groupby(list(by), dropna=False).apply(
                _agg, include_groups=False
            ).reset_index()
        except TypeError:
            out = df.groupby(list(by), dropna=False).apply(_agg).reset_index()

    if not pop_coverage:
        out = out.drop(columns=["Pop_Covered"], errors="ignore")
    if not country_coverage:
        out = out.drop(columns=["Country_Coverage"], errors="ignore")

    if global_:
        v_all = pd.to_numeric(df[value], errors="coerce")
        w_all = pd.to_numeric(df[weight], errors="coerce")
        agg_all = v_all.mean() if method == "mean" else _weighted_mean(v_all, w_all)
        row = {
            "Aggregate": agg_all,
            "Pop_Covered": df["_weight_non_na"].sum() / w_all.sum() if w_all.sum() else 0.0,
            "Country_Coverage": int(df["_non_na_count"].sum()),
        }
        if not pop_coverage:
            row.pop("Pop_Covered")
        if not country_coverage:
            row.pop("Country_Coverage")
        for b in by:
            row[b] = "World"
            out[b] = out[b].astype(str)
        out = pd.concat([out, pd.DataFrame([row])], ignore_index=True)

    # groupby().apply() turns the whole-number count into a float; R keeps
    # an integer (#403).
    if "Country_Coverage" in out.columns:
        out["Country_Coverage"] = out["Country_Coverage"].astype("int64")
    return out


# ---------------------------------------------------------------------------
# v2 — cross-sector enhanced
# ---------------------------------------------------------------------------

def dw_aggregate_data_v2(
    data: pd.DataFrame,
    value: str,
    weight: str,
    by: Sequence[str],
    *,
    country_id: str = "REF_AREA",
    global_: bool = True,
    method: str = "weighted_mean",
    coverage_threshold: Optional[float] = None,
    pop_coverage: bool = True,
    country_coverage: bool = True,
    total_population: bool = False,
    number_affected: bool = False,
    global_label: str = "WORLD",
    validate: bool = True,
) -> pd.DataFrame:
    """Aggregate data v2 — enhanced for cross-sector use.

    Supports multiple aggregation methods, coverage thresholds, and
    automatic metadata generation.

    Parameters
    ----------
    data
        Input data frame.
    value
        Column name containing values to aggregate.
    weight
        Column name containing population weights.
    by
        Column names to group by.
    country_id
        Column name identifying countries.
    global_
        Include a global aggregation row.
    method
        One of ``"weighted_mean"`` (default), ``"mean"``, ``"sum"``,
        ``"proportion"``, ``"total"``.  ``"sum"`` returns a
        population-weighted rate (``sum(value) / sum(weight) * 100``);
        ``"total"`` returns an additive count or stock total
        (``sum(value)``) for person-count indicators (e.g. refugees,
        displaced persons, births), where the regional value is the sum
        of the country values.  Missing values are dropped, so a group
        with no values totals 0, as in R.
    coverage_threshold
        Minimum population coverage (0–1) to report aggregate.  ``None``
        means no threshold.
    pop_coverage, country_coverage
        Include the corresponding metadata columns.
    total_population, number_affected
        Include the corresponding metadata columns.
    global_label
        Label for the global aggregate row.
    validate
        Perform input validation.

    Returns
    -------
    pd.DataFrame

    Examples
    --------
    >>> import pandas as pd
    >>> df = pd.DataFrame({"REF_AREA": ["AAA", "BBB", "CCC", "DDD"],
    ...                    "region": ["North", "North", "South", "South"],
    ...                    "value": [10.0, 20.0, 30.0, 40.0], "pop": [1.0, 3.0, 2.0, 2.0]})

    Population-weighted mean per region, plus a WORLD row:

    >>> out = dw_aggregate_data_v2(df, value="value", weight="pop", by=["region"])
    >>> print(out[["region", "Aggregate"]].to_string(index=False))
    region  Aggregate
     North      17.50
     South      35.00
     WORLD      26.25

    Plain totals per region, without the WORLD row:

    >>> out = dw_aggregate_data_v2(df, value="value", weight="pop", by=["region"],
    ...                         method="total", global_=False)
    >>> print(out[["region", "Aggregate"]].to_string(index=False))
    region  Aggregate
     North       30.0
     South       70.0
    """
    by = _as_list(by)
    valid_methods = ("weighted_mean", "mean", "sum", "proportion", "total")
    if method not in valid_methods:
        raise ValueError(
            "[cso_toolkit.dw_aggregate_data_v2] `method` must be one of "
            f"{valid_methods}; got {method!r}.\n"
            "  Fix: pick the aggregation method that matches the "
            "indicator semantics — weighted_mean for rates, total for "
            "additive counts (sum returns a population-weighted rate), "
            "proportion for indicators expressed as percentages."
        )

    if validate:
        required = list(dict.fromkeys([value, weight, *by]))
        missing = [c for c in required if c not in data.columns]
        if missing:
            present = ", ".join(list(data.columns)[:10]) + (
                "..." if len(data.columns) > 10 else ""
            )
            raise KeyError(
                "[cso_toolkit.dw_aggregate_data_v2] Missing required "
                f"column(s): {', '.join(missing)}.\n"
                f"  Data columns: {present}\n"
                "  Fix: check column spelling / casing for `value=`, "
                "`weight=`, and each entry of `by=`."
            )
        if country_coverage and country_id not in data.columns:
            _warn(
                "AGGREGATE_NO_COUNTRY_COLUMN", "dw_aggregate_data_v2",
                f"`country_id` column {country_id!r} not found. Country coverage will use row "
                "count instead, which may overcount when a country has multiple rows.",
                why="the countries behind each aggregate are counted from this column.",
                fix="name the column that holds the country codes in `country_id`, or pass country_coverage=False.",
            )
        if coverage_threshold is not None and not (0 <= coverage_threshold <= 1):
            raise ValueError(
                "[cso_toolkit.dw_aggregate_data_v2] `coverage_threshold` must "
                f"be between 0 and 1; got {coverage_threshold!r}.\n"
                "  Fix: pass a fraction in [0, 1]; common UNICEF default "
                "is 0.5 (50% population coverage required)."
            )

    df = data.dropna(subset=list(by)).copy()
    val_num = pd.to_numeric(df[value], errors="coerce")
    w_num = pd.to_numeric(df[weight], errors="coerce")
    df["_weight_non_na"] = np.where(val_num.notna(), w_num, 0.0)
    df["_num_affected"] = np.where(val_num.notna(), (val_num / 100.0) * w_num, np.nan)

    has_country = country_id in df.columns

    def _agg(g: pd.DataFrame) -> pd.Series:
        v = pd.to_numeric(g[value], errors="coerce")
        w = pd.to_numeric(g[weight], errors="coerce")
        if method == "mean":
            agg = v.mean()
        elif method == "weighted_mean":
            agg = _weighted_mean(v, w)
        elif method == "sum":
            denom = w.sum()
            agg = (v.sum() / denom * 100.0) if denom else float("nan")
        elif method == "total":
            agg = v.sum()
        else:  # proportion
            datapop = g["_weight_non_na"].sum()
            popaffected = g["_num_affected"].sum(skipna=True)
            agg = (popaffected / datapop * 100.0) if datapop else float("nan")

        total_w = w.sum()
        pop_cov = (g["_weight_non_na"].sum() / total_w) if total_w else 0.0

        if has_country:
            cov_country = g.loc[v.notna(), country_id].nunique()
            tot_country = g[country_id].nunique()
        else:
            cov_country = len(g)
            tot_country = len(g)

        return pd.Series({
            "Aggregate": agg,
            "Pop_Covered": pop_cov,
            "Country_Coverage": cov_country,
            "Total_Countries": tot_country,
            "Total_Population": total_w,
            "Data_Population": g["_weight_non_na"].sum(),
            "Number_Affected": g["_num_affected"].sum(skipna=True),
        })

    try:
        out = df.groupby(list(by), dropna=False).apply(
            _agg, include_groups=False
        ).reset_index()
    except TypeError:
        # Older pandas (<2.2) doesn't accept include_groups
        out = df.groupby(list(by), dropna=False).apply(_agg).reset_index()

    if coverage_threshold is not None:
        out["Aggregate"] = np.where(
            out["Pop_Covered"] >= coverage_threshold, out["Aggregate"], np.nan,
        )

    if global_:
        v_all = pd.to_numeric(df[value], errors="coerce")
        w_all = pd.to_numeric(df[weight], errors="coerce")
        if method == "mean":
            agg_all = v_all.mean()
        elif method == "weighted_mean":
            agg_all = _weighted_mean(v_all, w_all)
        elif method == "sum":
            denom_all = w_all.sum()
            agg_all = (v_all.sum() / denom_all * 100.0) if denom_all else float("nan")
        elif method == "total":
            agg_all = v_all.sum()
        else:  # proportion
            datapop = df["_weight_non_na"].sum()
            popaffected = df["_num_affected"].sum(skipna=True)
            agg_all = (popaffected / datapop * 100.0) if datapop else float("nan")
        total_w_all = w_all.sum()
        pop_cov_all = (df["_weight_non_na"].sum() / total_w_all) if total_w_all else 0.0
        if has_country:
            cov_country_all = df.loc[v_all.notna(), country_id].nunique()
            tot_country_all = df[country_id].nunique()
        else:
            cov_country_all = len(df)
            tot_country_all = len(df)
        global_row = {
            "Aggregate": agg_all,
            "Pop_Covered": pop_cov_all,
            "Country_Coverage": cov_country_all,
            "Total_Countries": tot_country_all,
            "Total_Population": total_w_all,
            "Data_Population": df["_weight_non_na"].sum(),
            "Number_Affected": df["_num_affected"].sum(skipna=True),
        }
        if coverage_threshold is not None and pop_cov_all < coverage_threshold:
            global_row["Aggregate"] = float("nan")
        for b in by:
            global_row[b] = global_label
            out[b] = out[b].astype(str)
        out = pd.concat([out, pd.DataFrame([global_row])], ignore_index=True)

    # groupby().apply() turns the whole-number counts into floats; R keeps
    # integers (#403).
    for col in ("Country_Coverage", "Total_Countries"):
        out[col] = out[col].astype("int64")

    keep = list(by) + ["Aggregate"]
    if pop_coverage:
        keep.append("Pop_Covered")
    if country_coverage:
        keep += ["Country_Coverage", "Total_Countries"]
    if total_population:
        keep += ["Total_Population", "Data_Population"]
    if number_affected and method == "proportion":
        keep.append("Number_Affected")

    return out[keep]


# ---------------------------------------------------------------------------
# Footnote
# ---------------------------------------------------------------------------

def dw_generate_agg_footnote(
    country_coverage: int,
    total_countries: int,
    pop_coverage: float,
    start_year: Optional[int] = None,
    end_year: Optional[int] = None,
    exemptions: Optional[Sequence[str]] = None,
    exclusions: Optional[Sequence[str]] = None,
) -> str:
    """Generate a standardised footnote for aggregated estimates.

    Parameters
    ----------
    country_coverage, total_countries
        Numerator / denominator for the ``N / M countries`` segment.
    pop_coverage
        Population-coverage fraction (0–1); rendered as an integer
        percent.
    start_year, end_year
        Optional year range prefix.
    exemptions, exclusions
        Optional suffixes for country lists treated specially.

    Returns
    -------
    str

    Examples
    --------
    >>> dw_generate_agg_footnote(country_coverage=42, total_countries=54, pop_coverage=0.87,
    ...                       start_year=2018, end_year=2023)
    'Based on latest estimates from 2018 to 2023. 42/54 countries (87 % population coverage)'

    Name the countries kept outside the window, and those dropped:

    >>> dw_generate_agg_footnote(42, 54, 0.87, 2018, 2023,
    ...                       exemptions=["AAA"], exclusions=["BBB", "CCC"])
    'Based on latest estimates from 2018 to 2023. 42/54 countries (87 % population coverage). Exemptions: AAA. Exclusions: BBB, CCC'
    """
    exemptions = _as_list(exemptions)
    exclusions = _as_list(exclusions)
    text = (
        f"{_count_text(country_coverage)}/{_count_text(total_countries)} countries "
        f"({round(pop_coverage * 100)} % population coverage)"
    )
    if start_year is not None and end_year is not None:
        text = (
            f"Based on latest estimates from {start_year} to {end_year}. " + text
        )
    if exemptions:
        text += f". Exemptions: {', '.join(exemptions)}"
    if exclusions:
        text += f". Exclusions: {', '.join(exclusions)}"
    return text


# ---------------------------------------------------------------------------
# Time-window filter
# ---------------------------------------------------------------------------

def dw_apply_time_window(
    data: pd.DataFrame,
    *,
    country_col: str = "REF_AREA",
    time_col: str = "TIME_PERIOD",
    start_year: int,
    end_year: int,
    exemptions: Optional[Sequence[str]] = None,
    exclusions: Optional[Sequence[str]] = None,
    by: Optional[Sequence[str]] = None,
) -> pd.DataFrame:
    """Filter data to the latest observation within a time window.

    Within each country (``country_col``), keep the row with the latest
    ``time_col`` value if that latest year falls within
    ``[start_year, end_year]``.  Countries in ``exemptions`` keep their
    latest value regardless of the window; countries in ``exclusions``
    are dropped before ranking.

    With ``by``, the latest row is chosen within each country and each
    combination of the ``by`` columns, so a table that holds several series
    per country (indicators, or breakdowns such as sex) keeps one row per
    series.  Exemptions and exclusions still apply by country.

    One row is kept per group, so the function warns when that is likely to
    drop rows of another series: when a group holds more than one value of
    an ``INDICATOR`` column that is not in ``by``, or when a kept group has
    more than one row in its latest year (the first, in data order, is
    kept).  The fix is to name the columns that tell the series apart in
    ``by``.

    Parameters
    ----------
    data
        Input data frame.
    country_col, time_col
        Column names for country identifier and year.
    start_year, end_year
        Inclusive window bounds.
    exemptions
        Countries whose latest observation is kept even when outside the
        window.
    exclusions
        Countries dropped before ranking.
    by
        Columns that, with ``country_col``, identify a series, for example
        ``["INDICATOR", "SEX"]``.  None (default) keeps one row per
        country.  ``by`` cannot name ``time_col``.

    Returns
    -------
    pd.DataFrame
        One row per country, or per country and ``by`` group.

    Examples
    --------
    >>> import pandas as pd
    >>> df = pd.DataFrame({"REF_AREA": ["AAA", "AAA", "BBB", "CCC"],
    ...                    "TIME_PERIOD": [2015, 2021, 2012, 2020],
    ...                    "OBS_VALUE": [1.0, 2.0, 3.0, 4.0]})

    Latest observation per country, if it falls in 2018-2023: BBB drops out.

    >>> print(dw_apply_time_window(df, start_year=2018, end_year=2023).to_string(index=False))
    REF_AREA  TIME_PERIOD  OBS_VALUE
         AAA         2021        2.0
         CCC         2020        4.0

    Keep BBB's latest value although it is older; drop CCC altogether.

    >>> print(dw_apply_time_window(df, start_year=2018, end_year=2023,
    ...                         exemptions=["BBB"], exclusions=["CCC"]).to_string(index=False))
    REF_AREA  TIME_PERIOD  OBS_VALUE
         AAA         2021        2.0
         BBB         2012        3.0

    Two indicators: the latest year of each, not of the country.

    >>> two = pd.DataFrame({"REF_AREA": ["AAA"] * 4,
    ...                     "INDICATOR": ["X", "X", "Y", "Y"],
    ...                     "TIME_PERIOD": [2018, 2021, 2019, 2020],
    ...                     "OBS_VALUE": [1.0, 2.0, 3.0, 4.0]})
    >>> print(dw_apply_time_window(two, start_year=2015, end_year=2023,
    ...                         by="INDICATOR").to_string(index=False))
    REF_AREA INDICATOR  TIME_PERIOD  OBS_VALUE
         AAA         X         2021        2.0
         AAA         Y         2020        4.0
    """
    exemptions = _as_list(exemptions)
    exclusions = _as_list(exclusions)
    by = [b for b in dict.fromkeys(_as_list(by) or []) if b != country_col]
    for arg, cols in (("country_col", [country_col]), ("time_col", [time_col]), ("by", by)):
        missing = [c for c in cols if c not in data.columns]
        if missing:
            raise KeyError(
                "[cso_toolkit.dw_apply_time_window] Column(s) "
                f"{', '.join(repr(c) for c in missing)} (passed as `{arg}`) not found in data.\n"
                f"  Data columns: {' '.join(map(str, data.columns))}\n"
                f"  Fix: check the spelling and case of the column, or pass its name in `{arg}`."
            )
    if time_col in by:
        raise ValueError(
            f"[cso_toolkit.dw_apply_time_window] `by` names the time column {time_col!r}: the "
            "latest row is chosen across years, so the years cannot also be groups.\n"
            f"  Fix: leave {time_col!r} out of `by`."
        )
    keys = [country_col] + by
    df = data.copy()
    if exclusions:
        df = df[~df[country_col].isin(exclusions)].copy()
    if df.empty:
        return df

    # As in R: the window test uses the year rounded down, the ranking uses
    # the year as given (2019.8 beats 2019.2), and a year that is not a
    # number ranks last, so an exempt country whose only year is not a
    # number is still kept.  The old Int64 cast failed on fractional years.
    year_num = pd.to_numeric(df[time_col], errors="coerce").astype("float")
    df["_year_int"] = np.floor(year_num)

    # One id per group (country and `by`), numbered in data order.  A missing
    # key is a group of its own, as in R's group_by() and Stata's bysort.
    key_frame = df[keys].astype(object)
    key_frame = key_frame.where(key_frame.notna(), _MISSING_KEY)
    gid = key_frame.groupby(keys, sort=False).ngroup().to_numpy()

    # Rank (1 = latest) per group, ties broken stably
    df["_year_rank"] = year_num.groupby(gid).rank(method="first", ascending=False,
                                                  na_option="bottom")

    in_window = (df["_year_int"] >= start_year) & (df["_year_int"] <= end_year)
    is_exempt = df[country_col].isin(exemptions or [])
    eligible = (df["_year_rank"] == 1) & (in_window | is_exempt)

    # The rows that share the kept row's year (a missing year matches a
    # missing year): more than one, and data order picked the kept row.
    top = year_num.where(df["_year_rank"] == 1).groupby(gid).transform("max")
    same = (year_num == top) | (year_num.isna() & top.isna())
    tie = (eligible & (same.groupby(gid).transform("sum") > 1)).to_numpy()
    # The INDICATOR column, when there is one and `by` does not hold it: a
    # group with more than one of its values loses all but one series.
    if "INDICATOR" in df.columns and "INDICATOR" not in keys:
        several = (df["INDICATOR"].groupby(gid).transform("nunique") > 1).to_numpy()
    else:
        several = np.zeros(len(df), dtype=bool)

    if several.any() or tie.any():
        def example(i):
            return "/".join(_key_text(df[k].iloc[i]) for k in keys)

        parts = []
        if several.any():
            parts.append(f"{len(set(gid[several]))} group(s) hold more than one INDICATOR "
                         f"(for example {example(int(np.argmax(several)))})")
        if tie.any():
            parts.append(f"{int(tie.sum())} kept group(s) have more than one row in their latest "
                         "year, and only the first in data order was kept "
                         f"(for example {example(int(np.argmax(tie)))})")
        per = keys[0] if len(keys) == 1 else "combination of " + ", ".join(keys)
        _warn(
            "AGGREGATE_ROWS_DROPPED", "dw_apply_time_window",
            f"Only one row is kept per {per}, so rows of other series may have been dropped: {'; '.join(parts)}.",
            why="the window keeps the latest row of each group, and `by` says what a group is.",
            fix='name the columns that tell the series apart in `by`, for example by="INDICATOR" or '
                'by=["INDICATOR", "SEX"].',
        )

    # Drop only the two helper columns: a user column whose name starts with
    # "_" was dropped too (R dropped "." names the same way).
    out = df[eligible].drop(columns=["_year_int", "_year_rank"])
    return out.reset_index(drop=True)


# Stands in for a missing key when the groups are numbered, so that missing
# values form one group, as in R and Stata.
_MISSING_KEY = "\x00cso_toolkit.missing"


def _key_text(v) -> str:
    """A key value as R prints it in a message: NA for missing, 4 for 4.0."""
    if v is None or (not isinstance(v, str) and pd.isna(v)):
        return "NA"
    return _count_text(v)
