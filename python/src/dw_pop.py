"""Convenience wrapper for World Bank population indicators.

Python port of ``r/R/dw_pop.R``.  Thin wrapper around
:func:`cso_toolkit.dw_api_fetch` (``api="wb"``) for the World Bank
total-population indicator (``SP.POP.TOTL``).  Every UNICEF sector needs
a population denominator for weighted regional aggregates; pulling it
directly via ``dw_api_fetch`` requires the caller to remember the
indicator code, the fetch key, and the column names.  :func:`dw_pop`
wraps all three and returns a tidy ``(REF_AREA, TIME_PERIOD,
OBS_VALUE)`` frame.

Mode contract: inherits whatever :func:`dw_api_fetch` enforces —
producer sessions can hit the network (and freeze the result via
``dw_save``), reviewer sessions read the frozen deposit only (no live
fetch).
"""

from __future__ import annotations

from typing import Any, Optional, Sequence, Union

import pandas as pd

from . import _state
from ._deprecation import RENAMED_ARG, args_renamed, reviewer_no_overwrite
from .dw_api import dw_api_fetch


def dw_pop(
    year: Optional[Union[int, Sequence[int]]] = None,
    indicator: str = "SP.POP.TOTL",
    countries: Optional[Union[str, Sequence[str]]] = None,
    overwrite: bool = False,
    fetch_key: str = "wb_population_sp_pop_totl",
    verbose: Optional[bool] = None,
    *,
    refresh: Any = RENAMED_ARG,
    cache_key: Any = RENAMED_ARG,
) -> pd.DataFrame:
    """Latest country-level population numbers.

    Convenience wrapper around :func:`cso_toolkit.dw_api_fetch` for the
    World Bank total-population indicator (``SP.POP.TOTL``).  Returns a
    tidy frame suitable for use as a weight column in
    :func:`dw_aggregate_data_v2` or for merging directly into a
    country-level dataset.

    When ``year`` is ``None`` (the default), only the latest available
    year per country is returned.  When a specific year (or sequence of
    years) is supplied, the frame is filtered to that subset.

    Parameters
    ----------
    year
        Year (or years) to keep.  ``None`` (default) returns the latest
        year per country.
    indicator
        World Bank indicator code.  Default ``"SP.POP.TOTL"`` (total
        population).
    countries
        ISO3 / M49 country code (or codes) to keep.  ``None`` (default)
        returns every country in the World Bank response.
    overwrite
        When ``True`` and the session is in producer mode, force a live
        fetch and replace the frozen copy.  Default ``False`` (the frozen copy first).
    fetch_key
        The file name, without its extension, forwarded to :func:`dw_api_fetch`.
        Default ``"wb_population_sp_pop_totl"``.
    verbose
        Print a one-line progress / result message.
        ``None`` (default) follows the session's setting, which
        :func:`dw_verbosity` sets (on when unset); ``True`` / ``False``
        overrides it for this call.
    refresh, cache_key
        Renamed ``overwrite`` and ``fetch_key`` in v0.21.0; using them
        raises an error.

    Returns
    -------
    pd.DataFrame
        A frame with columns ``REF_AREA``, ``TIME_PERIOD``,
        ``OBS_VALUE``.  Sorted by ``REF_AREA``, ``TIME_PERIOD``
        (ascending), with a fresh ``RangeIndex``.

    Examples
    --------
    Read the frozen World Bank population; here the copy is written by hand
    in a temporary root, and the network is off:

    >>> import tempfile
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> from cso_toolkit import _state
    >>> root = Path(tempfile.mkdtemp())
    >>> _ = (root / "_apis" / "wb").mkdir(parents=True)
    >>> pd.DataFrame({"iso3c": ["BFA", "MLI", "BFA"], "date": [2022, 2022, 2023],
    ...               "value": [22e6, 22e6, 23e6]}).to_csv(
    ...     root / "_apis" / "wb" / "wb_population_sp_pop_totl.csv", index=False)
    >>> _state.configure(teamsRawData=str(root), teamsRawDataCanonical=str(root),
    ...                  dw_apis_allowed=False)

    The latest year per country, then one year and one country:

    >>> print(dw_pop(verbose=False).to_string(index=False))
    REF_AREA  TIME_PERIOD  OBS_VALUE
         BFA         2023 23000000.0
         MLI         2022 22000000.0
    >>> print(dw_pop(year=2022, countries=["MLI"], verbose=False).to_string(index=False))
    REF_AREA  TIME_PERIOD  OBS_VALUE
         MLI         2022 22000000.0

    In a producer session with ``dw_apis_allowed``, a missing copy is fetched:

    >>> pop = dw_pop()                                   # doctest: +SKIP
    >>> sahel = dw_pop(countries=["BFA", "MLI", "NER", "TCD"])  # doctest: +SKIP

    See Also
    --------
    dw_api_fetch : the frozen copies underneath.
    """
    args_renamed("dw_pop", {"refresh": "overwrite", "cache_key": "fetch_key"},
                 {"refresh": refresh, "cache_key": cache_key})
    reviewer_no_overwrite("dw_pop", "a frozen fetch", overwrite)
    verbose = _state._vd(verbose)[0]
    if verbose:
        span = "(latest/country)" if year is None else (
            f"year={','.join(str(y) for y in _as_list(year))}"
        )
        print(f"dw_pop(): population indicator={indicator} {span}")

    # Resolve via the frozen API fetches.
    raw = dw_api_fetch(api="wb", fetch_key=fetch_key, overwrite=overwrite,
                       indicator=indicator)

    if not isinstance(raw, pd.DataFrame):
        raw = pd.DataFrame(raw)

    # The wbstats / wbgapi response shape (post-2021) includes an ISO
    # code column, a date column, and a value column.  Some older
    # responses expose ``iso2c`` only, or a value column named after the
    # indicator itself; guard for each alternate.
    col_iso = _first_present(raw, ["iso3c", "iso2c"])
    col_date = _first_present(raw, ["date", "TIME_PERIOD"])
    col_val = _first_present(raw, ["value", "OBS_VALUE", indicator])
    if col_iso is None or col_date is None or col_val is None:
        raise RuntimeError(
            "[cso_toolkit.dw_pop] Unexpected World Bank response shape: "
            "missing one of (iso, date, value) columns.\n"
            f"  Got columns: {', '.join(map(str, raw.columns))}\n"
            "  Fix: re-run with `overwrite=True` to fetch it again, "
            "or open the frozen file."
        )

    tidy = pd.DataFrame({
        "REF_AREA": raw[col_iso],
        "TIME_PERIOD": pd.to_numeric(raw[col_date], errors="coerce"),
        "OBS_VALUE": pd.to_numeric(raw[col_val], errors="coerce"),
    })

    # Drop rows missing the key triplet; WB sometimes returns sparse obs
    # (e.g. regional aggregates with NA for some years).
    tidy = tidy.dropna(subset=["REF_AREA", "TIME_PERIOD", "OBS_VALUE"])
    tidy["TIME_PERIOD"] = tidy["TIME_PERIOD"].astype(int)
    tidy["OBS_VALUE"] = tidy["OBS_VALUE"].astype(float)

    # Country filter
    if countries is not None:
        keep = set(_as_list(countries))
        tidy = tidy[tidy["REF_AREA"].isin(keep)]

    # Year filter (or latest-per-country fallback)
    if year is not None:
        keep_years = {int(y) for y in _as_list(year)}
        tidy = tidy[tidy["TIME_PERIOD"].isin(keep_years)]
    else:
        # Latest year per country.
        tidy = tidy.sort_values(["REF_AREA", "TIME_PERIOD"],
                                ascending=[True, False])
        tidy = tidy.drop_duplicates(subset="REF_AREA", keep="first")

    # Stable sort: country, year ascending.
    tidy = tidy.sort_values(["REF_AREA", "TIME_PERIOD"]).reset_index(drop=True)

    if verbose:
        print(f"  returned {len(tidy)} rows")
    return tidy


def _as_list(x: Union[object, Sequence[object]]) -> list:
    """Normalise a scalar-or-sequence argument to a list."""
    if x is None:
        return []
    if isinstance(x, (str, bytes)):
        return [x]
    # Any list-like, not only a Sequence: a numpy array or a pandas Series
    # (e.g. df["iso3"].unique()) became one unhashable element.  R takes
    # any vector.
    if pd.api.types.is_list_like(x):
        return list(x)
    return [x]


def _first_present(df: pd.DataFrame, candidates: Sequence[str]) -> Optional[str]:
    """Return the first candidate column name present in ``df``."""
    for name in candidates:
        if name in df.columns:
            return name
    return None
