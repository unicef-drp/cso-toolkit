"""Population by country: a denominator for a rate, a weight for an average.

Python port of ``r/R/dw_pop.R``.  :func:`dw_pop` reads the figures of the UN
Population Division, as the UNICEF Data Warehouse serves them, by age and sex,
as estimates or projections; ``source="wb"`` reads the World Bank's total
population (``SP.POP.TOTL``).  Every read goes through
:func:`cso_toolkit.dw_api_fetch`: a producer session fetches and freezes, a
reviewer session reads the frozen copy only.
"""

from __future__ import annotations

import io
import re
from typing import Any, Dict, List, Optional, Sequence, Tuple, Union

import pandas as pd

from . import _state
from ._deprecation import RENAMED_ARG, args_renamed, reviewer_no_overwrite
from .dw_api import _http_call, dw_api_fetch
from .dw_warnings import _warn


class _Default(str):
    """A default value that a call can be told from: R's ``missing()``.

    The signature shows the value itself, and the note of the call can still
    say which options nobody set.
    """


def _named(x: Any) -> Any:
    """``None`` when the call left the option at its default, else its value."""
    return None if isinstance(x, _Default) else x


def dw_pop(
    year: Optional[Union[int, Sequence[int]]] = None,
    indicator: Optional[str] = None,
    countries: Optional[Union[str, Sequence[str]]] = None,
    overwrite: bool = False,
    fetch_key: Optional[str] = None,
    verbose: Optional[bool] = None,
    source: str = _Default("un"),
    age: Optional[Union[str, Sequence[str]]] = None,
    sex: Optional[Union[str, Sequence[str]]] = None,
    type: Union[str, Sequence[str]] = _Default("estimate"),
    scenario: Union[str, Sequence[str]] = _Default("medium"),
    *,
    refresh: Any = RENAMED_ARG,
    cache_key: Any = RENAMED_ARG,
) -> pd.DataFrame:
    """Population by country, from the UN or the World Bank.

    The population of each country: a denominator for a rate, or a weight for
    a regional average.  The default source is the UN Population Division, by
    age and sex, as estimates or projections.  ``source="wb"`` gives the World
    Bank's total population, the only source up to v0.24.0.

    A projection has to be asked for: a year after the latest estimate stops
    unless ``type`` has ``"projection"``.  The scenario is then the medium
    one, unless ``scenario`` names another.

    Every call shows a note, ``POP_OPTIONS``, with all the options it used and
    marks the ones left at their defaults.  The same values are in
    ``df.attrs["dw_pop_options"]`` and in :func:`dw_warnings`.  Three warnings
    can follow:

    * ``POP_SOURCE_DEFAULT``: ``source`` is not given, so the figures are the
      UN's and no longer the World Bank's.
    * ``POP_AGES_DIFFER``: the single ages of a country do not add up to its
      total.  It says by how much; the figures are returned as published.
    * ``POP_SCENARIOS_DIFFER``: the UN's file of scenarios and the warehouse
      do not have the same medium projection for a country.

    The UN figures are those of the World Population Prospects 2024.  The
    medium scenario comes from the UNICEF Data Warehouse, and the others from
    the UN Population Division's own file.  Every read goes through
    :func:`cso_toolkit.dw_api_fetch`: a producer's session fetches and
    freezes, a reviewer's session reads the frozen copy.  The totals are one
    file of about 14 MB; single ages are one file for each year, of about
    25 MB.

    Parameters
    ----------
    year
        Year (or years) to return.  ``None`` (default) is the year of the UN's
        latest estimate, or each country's latest year with ``source="wb"``.
        A projection needs a year.
    indicator
        World Bank indicator code, only with ``source="wb"``.  Default
        ``"SP.POP.TOTL"`` (total population).
    countries
        ISO3 code (or codes) to keep.  ``None`` (default) returns every
        country and area.
    overwrite
        When ``True`` and the session is in producer mode, force a live
        fetch and replace the frozen copy.  Default ``False`` (the frozen copy first).
    fetch_key
        Name of the World Bank's frozen file, without its extension, only with
        ``source="wb"``.  Default ``"wb_population_sp_pop_totl"``.
    verbose
        Print a one-line progress / result message.
        ``None`` (default) follows the session's setting, which
        :func:`dw_verbosity` sets (on when unset); ``True`` / ``False``
        overrides it for this call.
    source
        ``"un"`` (default) or ``"wb"``.
    age
        One or more age ranges: ``"6-11"``, ``"65+"``, ``"5"``.  Single ages
        from 0 to 100 and over are added up.  ``None`` (default) is all ages,
        without a column ``AGE``.
    sex
        ``"F"``, ``"M"``, ``"_T"``, or several of them.  ``None`` (default) is
        both sexes together, without a column ``SEX``.
    type
        ``"estimate"`` (default), ``"projection"``, or both for a series that
        goes from one to the other.
    scenario
        One or more scenarios of a projection.  Default ``"medium"``.  The
        others are ``"high"``, ``"low"``, ``"constant_fertility"``,
        ``"instant_replacement"``, ``"zero_migration"``,
        ``"constant_mortality"``, ``"no_change"``, ``"momentum"``,
        ``"instant_replacement_zero_migration"``, ``"no_fertility_below_18"``,
        ``"accelerated_abr_decline"`` and
        ``"accelerated_abr_decline_recovery"`` (ABR is the adolescent birth
        rate); they have no figures by age.
    refresh, cache_key
        Renamed ``overwrite`` and ``fetch_key`` in v0.21.0; using them
        raises an error.

    Returns
    -------
    pd.DataFrame
        ``REF_AREA``, ``TIME_PERIOD``, ``SEX`` and ``AGE`` when they are asked
        for, ``OBS_VALUE`` in persons, ``TYPE`` (``"estimate"`` or
        ``"projection"``) and, when a projection is asked for, ``SCENARIO``.
        With ``source="wb"``: ``REF_AREA``, ``TIME_PERIOD`` and ``OBS_VALUE``.
        Sorted by country and year, with a fresh ``RangeIndex``.

    Examples
    --------
    Read the frozen UN population; here the copy is written by hand in a
    temporary root, with made-up figures, and the network is off:

    >>> import tempfile, warnings
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> from cso_toolkit import _state
    >>> warnings.simplefilter("ignore")
    >>> root = Path(tempfile.mkdtemp())
    >>> _ = (root / "_apis" / "csv").mkdir(parents=True)
    >>> pd.DataFrame({"REF_AREA": ["BFA"] * 3 + ["MLI"] * 3, "SEX": "_T", "AGE": "_T",
    ...               "TIME_PERIOD": [2022, 2023, 2030] * 2,
    ...               "OBS_VALUE": [22000, 23000, 27000, 22500, 23500, 29000],
    ...               "UNIT_MULTIPLIER": 3, "OBS_STATUS": ["A", "A", "PR"] * 2}).to_csv(
    ...     root / "_apis" / "csv" / "un_population_total.csv", index=False)
    >>> _state.configure(teamsRawData=str(root), teamsRawDataCanonical=str(root),
    ...                  dw_apis_allowed=False)

    The latest estimate, then a projection, which has to be asked for:

    >>> print(dw_pop(source="un", verbose=False).to_string(index=False))
    REF_AREA  TIME_PERIOD  OBS_VALUE     TYPE
         BFA         2023 23000000.0 estimate
         MLI         2023 23500000.0 estimate
    >>> x = dw_pop(source="un", year=2030, type="projection", countries="MLI", verbose=False)
    >>> print(x.to_string(index=False))
    REF_AREA  TIME_PERIOD  OBS_VALUE       TYPE SCENARIO
         MLI         2030 29000000.0 projection   medium
    >>> x.attrs["dw_pop_options"]["defaults"]   # the options that nobody set
    ['scenario', 'age', 'sex']

    In a producer session with ``dw_apis_allowed``, a missing copy is fetched:

    >>> dw_pop(year=2023, age="6-11", sex=["F", "M"])                         # doctest: +SKIP
    >>> dw_pop(year=range(2020, 2031), type=["estimate", "projection"])       # doctest: +SKIP
    >>> dw_pop(year=2030, type="projection", scenario=["low", "high"])        # doctest: +SKIP
    >>> dw_pop(source="wb")                      # as up to v0.24.0           # doctest: +SKIP

    See Also
    --------
    dw_aggregate_groupings : regional averages weighted by this population.
    dw_api_fetch : the frozen copies underneath.
    """
    args_renamed("dw_pop", {"refresh": "overwrite", "cache_key": "fetch_key"},
                 {"refresh": refresh, "cache_key": cache_key})
    reviewer_no_overwrite("dw_pop", "a frozen fetch", overwrite)
    verbose = _state._vd(verbose)[0]
    source, type, scenario = _named(source), _named(type), _named(scenario)
    out = _pop_get("dw_pop", source or "un", year, age, sex, countries, indicator, fetch_key,
                   overwrite, "estimate" if type is None else type, scenario, quiet=not verbose)
    opt = _pop_options(source, type, scenario, year, age, sex, countries, indicator)
    _warn("POP_OPTIONS", "dw_pop", _pop_line(opt) + ".",
          "The figures depend on these options, the ones left at their defaults included.",
          "Nothing to fix. Name an option in the call to choose another value.")
    if source is None:
        _pop_unnamed("dw_pop", "source")
    if verbose:
        print(f"dw_pop(): returned {len(out)} rows")
    out.attrs["dw_pop_options"] = opt
    return out


# The UN figures as the UNICEF Data Warehouse serves them.  The totals of every
# year are one file; single ages are a file for each year, about 25 MB.
_POP_URL = "https://sdmx.data.unicef.org/ws/public/sdmxapi/rest/data/"


def _pop_options(source: Any, type: Any, scenario: Any, year: Any, age: Any, sex: Any,
                 countries: Any, indicator: Any) -> Dict[str, Any]:
    """The options of a call as they were used, and ``defaults``: the ones nobody set."""
    un = (source or "un") == "un"
    given: Dict[str, Any] = {"source": source, "type": type}
    default = {"source": "un", "type": "estimate", "scenario": "medium",
               "year": "latest estimate" if un else "latest", "age": "all ages", "sex": "_T",
               "countries": "all", "indicator": "SP.POP.TOTL"}
    if "projection" in _as_list(type):
        given["scenario"] = scenario
    given["year"] = [int(y) for y in _as_list(year)] if year is not None else None
    if un:
        given.update(age=age, sex=sex)
    given["countries"] = countries
    if not un:
        given["indicator"] = indicator
    opt: Dict[str, Any] = {}
    for k, x in given.items():
        x = default[k] if x is None else x
        x = _as_list(x)
        opt[k] = x[0] if len(x) == 1 else x
    opt["defaults"] = [k for k, x in given.items() if x is None]
    return opt


def _pop_line(opt: Dict[str, Any]) -> str:
    def one(k: str) -> str:
        x = _as_list(opt[k])
        if len(x) > 6:
            text = (f"{min(x)} to {max(x)} ({len(x)} years)" if k == "year" else f"{len(x)} values")
        else:
            text = ",".join(map(str, x))
        return f"{k}={text}" + (" (default)" if k in opt["defaults"] else "")
    return "; ".join(one(k) for k in opt if k != "defaults")


def _pop_unnamed(fn: str, arg: str) -> None:
    _warn("POP_SOURCE_DEFAULT", fn, f"`{arg}` is not given, so the population is the UN's.",
          "Before v0.25.0 it was the World Bank's, and the two differ for some countries.",
          f'Pass {arg} = "un" to confirm, or {arg} = "wb" for the figures of before.')


def _pop_get(fn: str, source: str = "un", year: Any = None, age: Any = None, sex: Any = None,
             countries: Any = None, indicator: Optional[str] = None, fetch_key: Optional[str] = None,
             overwrite: bool = False, type: Any = "estimate", scenario: Any = None,
             quiet: bool = True) -> pd.DataFrame:
    """The work of :func:`dw_pop`, without its note and its warning.

    :func:`dw_aggregate_groupings` follows the same rules through it, and says
    so once.  There the arguments are ``pop_source`` and ``pop_type``, and the
    messages name them so.
    """
    def bad(text: str) -> None:
        raise ValueError(f"[cso_toolkit.{fn}] {text}")

    src, typ = ("pop_source", "pop_type") if fn == "dw_aggregate_groupings" else ("source", "type")
    if source not in ("un", "wb"):
        bad(f'`{src}` must be "un" or "wb".\n  Fix: pass {src} = "un" (UN Population Division) or '
            f'{src} = "wb" (World Bank).')
    if sex is not None and (not _as_list(sex) or not set(_as_list(sex)) <= {"F", "M", "_T"}):
        bad('`sex` must be "F", "M" or "_T", or several of them.\n  Fix: pass, for example, sex = ["F", "M"].')
    types = _as_list(type)
    if not types or not set(types) <= {"estimate", "projection"}:
        bad(f'`{typ}` must be "estimate", "projection" or both.\n  Fix: pass, for example, {typ} = "projection".')
    proj = "projection" in types
    if source == "wb" and proj:
        bad(f'The World Bank source has no projections here.\n  Fix: leave `{typ}` out, or pass {src} = "un".')
    if scenario is not None:
        if not proj:
            bad('`scenario` belongs to a projection, and this call asks for estimates.\n  Fix: pass type = '
                '"projection" with it, or leave it out.')
        wrong = [str(s) for s in _as_list(scenario) if s not in _POP_SCENARIOS]
        if wrong or not _as_list(scenario):
            bad(f"`scenario` must be one or more of {', '.join(_POP_SCENARIOS)}; got {', '.join(wrong)}.\n"
                '  Fix: pass, for example, scenario = "high".')
        if age is not None and any(s != "medium" for s in _as_list(scenario)):
            bad('Only the medium scenario has figures by age here.\n  Fix: leave `age` out, or pass '
                'scenario = "medium".')
    if proj and year is None:
        bad("A projection needs a year.\n  Fix: " + (
            "pass, for example, year = 2030." if typ == "type"
            else 'give the data a TIME_PERIOD with the years, or pass pop_type = "estimate".'))
    if source == "wb" and (age is not None or sex is not None):
        bad('The World Bank source has total population only, without `age` or `sex`.\n  Fix: leave them out, '
            'or pass source = "un".')
    if source == "un" and (indicator is not None or fetch_key is not None):
        bad("`indicator` and `fetch_key` belong to the World Bank source, and the default source is now the "
            'UN.\n  Fix: pass source = "wb" with them, or leave them out.')
    if source == "wb":
        return _pop_wb(year, indicator or "SP.POP.TOTL", countries, overwrite,
                       fetch_key or "wb_population_sp_pop_totl")
    return _pop_un(fn, year, _pop_ages(fn, age), sex, countries, overwrite, types,
                   list(dict.fromkeys(_as_list(scenario))) or ["medium"], typ)


def _pop_ages(fn: str, age: Any) -> Optional[Dict[str, Tuple[int, int]]]:
    """``age`` as first and last ages: ``"6-11"``, ``"15"``, ``"100+"``, ``"0-100+"``."""
    if age is None:
        return None
    out: Dict[str, Tuple[int, int]] = {}
    wrong: List[str] = []
    for a in (str(x).strip() for x in _as_list(age)):
        m = re.fullmatch(r"([0-9]{1,3})(?:-([0-9]{1,3})(\+)?|(\+))?", a)
        first = int(m[1]) if m else 0
        last = 0 if not m else 100 if m[4] else int(m[2]) if m[2] else first
        # The last group is 100 and over, so 100 without a plus is not an age.
        if (not m or last > 100 or first > last or (m[3] and last != 100)
                or (last == 100 and not m[3] and not m[4])):
            wrong.append(a)
        else:
            out[a] = (first, last)
    if wrong or not out:
        raise ValueError(
            f"[cso_toolkit.{fn}] `age` must be ages or ranges from 0 to 100+; got {', '.join(wrong)}.\n"
            '  Fix: pass, for example, age = "5", "6-11", "65+" or ["0-4", "15-49"].')
    return out


def _pop_read(fn: str, key: str, path: str, overwrite: bool) -> pd.DataFrame:
    """One fetch of the warehouse: countries and areas only, in persons."""
    raw = pd.DataFrame(dw_api_fetch(api="csv", fetch_key=key, url=_POP_URL + path, overwrite=overwrite))
    need = ["REF_AREA", "SEX", "AGE", "TIME_PERIOD", "OBS_VALUE", "UNIT_MULTIPLIER", "OBS_STATUS"]
    lacks = [c for c in need if c not in raw.columns]
    if lacks:
        raise RuntimeError(
            f"[cso_toolkit.{fn}] Unexpected answer from the UNICEF Data Warehouse: missing column(s) "
            f"{', '.join(lacks)}.\n  Fix: re-run with `overwrite=True` to fetch it again, or open the frozen file.")
    # A code of three capital letters is a country or an area; the regions and
    # groups that the warehouse also has are longer.
    raw = raw.loc[raw["REF_AREA"].astype("string").str.fullmatch("[A-Z]{3}").fillna(False).astype(bool), need].copy()
    raw["TIME_PERIOD"] = pd.to_numeric(raw["TIME_PERIOD"], errors="coerce")
    # The source has thousands with three decimals: whole persons.
    raw["OBS_VALUE"] = (pd.to_numeric(raw["OBS_VALUE"], errors="coerce")
                        * 10.0 ** pd.to_numeric(raw["UNIT_MULTIPLIER"], errors="coerce")).round()
    raw["TYPE"] = ["projection" if s == "PR" else "estimate" for s in raw["OBS_STATUS"]]
    raw = raw.dropna(subset=["TIME_PERIOD", "OBS_VALUE"])
    raw["TIME_PERIOD"] = raw["TIME_PERIOD"].astype(int)
    return raw


def _pop_un(fn: str, year: Any, ages: Optional[Dict[str, Tuple[int, int]]], sex: Any, countries: Any,
            overwrite: bool, types: List[str], scenarios: List[str], typ: str) -> pd.DataFrame:
    total = _pop_read(fn, "un_population_total",
                      "UNICEF,DM_PROJECTIONS/.DM_POP_TOT._T._T._T?format=csv", overwrite)
    last = int(total.loc[total["TYPE"] == "estimate", "TIME_PERIOD"].max())   # the last year not projected
    lo, hi = int(total["TIME_PERIOD"].min()), int(total["TIME_PERIOD"].max())
    years = [last] if year is None else sorted({int(y) for y in _as_list(year) if not pd.isna(y)})
    covered = [y for y in years if lo <= y <= hi and ("estimate" if y <= last else "projection") in types]
    off = [y for y in years if y not in covered]
    if off:
        def names(x: List[int]) -> str:
            return ", ".join(map(str, x))
        beyond = [y for y in off if not lo <= y <= hi]
        if beyond:
            text = (f"The UN has no population for {names(beyond)}; its years are {lo} to {hi}.\n"
                    "  Fix: pass a year in that range.")
        elif max(off) > last:
            text = (f"The UN's last estimate is for {last}; {names(off)} would be a projection.\n"
                    f'  Fix: pass {typ} = "projection" to ask for it, or {typ} = ["estimate", "projection"] '
                    "for a series with both.")
        else:
            text = (f"The UN has estimates, not projections, up to {last}; the call asks for {names(off)}.\n"
                    f'  Fix: pass {typ} = "estimate", or {typ} = ["estimate", "projection"] for a series with both.')
        raise ValueError(f"[cso_toolkit.{fn}] {text}")
    sexes = ["_T"] if sex is None else _as_list(sex)
    if ages is None:
        x = total
        if any(s != "_T" for s in sexes):
            x = pd.concat([x, _pop_read(fn, "un_population_total_by_sex",
                                        "UNICEF,DM_PROJECTIONS/.DM_POP_TOT._T.F+M._T?format=csv", overwrite)])
        x = x[x["TIME_PERIOD"].isin(covered)]
        ahead = [y for y in covered if y > last]
        if ahead and any(s != "medium" for s in scenarios):
            x = pd.concat([x.assign(SCENARIO=_medium(x)), _pop_other(fn, total, ahead, countries, overwrite)])
            x = x[x["SCENARIO"].isin(["estimate", *scenarios])]
    else:
        x = pd.concat([_pop_sum(fn, _pop_read(
            fn, f"un_population_age_{y}",
            f"UNPD,{'UNPD_DEMOGRAPHY' if y <= last else 'UNPD_DM_PROJECTIONS'}/.DM_POP_TOT_AGE...?format=csv"
            f"&startPeriod={y}&endPeriod={y}", overwrite), y, ages, total, countries)
            for y in covered] or [total.iloc[:0]])
    if countries is not None:
        x = x[x["REF_AREA"].isin(set(_as_list(countries)))]
    x = x[x["SEX"].isin(sexes)]
    if "SCENARIO" not in x.columns:
        x = x.assign(SCENARIO=_medium(x))
    order = {a: i for i, a in enumerate(ages or scenarios)}
    x = (x.assign(_at=[order.get(a, 0) for a in x["AGE" if ages else "SCENARIO"]])
         .sort_values(["REF_AREA", "TIME_PERIOD", "SEX", "_at"]).reset_index(drop=True))
    return x[["REF_AREA", "TIME_PERIOD", *(["SEX"] if sex is not None else []),
              *(["AGE"] if ages is not None else []), "OBS_VALUE", "TYPE",
              *(["SCENARIO"] if "projection" in types else [])]]


def _medium(x: pd.DataFrame) -> List[str]:
    return ["medium" if t == "projection" else "estimate" for t in x["TYPE"]]


# The UN's scenarios, by the names that ``scenario`` takes.  The prediction
# intervals of the same file are not scenarios and are left out.
_POP_SCENARIOS = {
    "medium": "Medium",
    "high": "High",
    "low": "Low",
    "constant_fertility": "Constant fertility",
    "instant_replacement": "Instant replacement",
    "zero_migration": "Zero migration",
    "constant_mortality": "Constant mortality",
    "no_change": "No change",
    "momentum": "Momentum",
    "instant_replacement_zero_migration": "Instant replacement zero migration",
    "no_fertility_below_18": "No fertility below age 18",
    "accelerated_abr_decline": "Accelerated ABR decline",
    "accelerated_abr_decline_recovery": "Accelarated ABR decline w/rec.",
}
_POP_WPP = "WPP2024_TotalPopulationBySex.csv.gz"
_POP_WPP_URL = "https://population.un.org/wpp/assets/Excel%20Files/1_Indicator%20(Standard)/CSV_FILES/"
_POP_WPP_COLUMNS = ["ISO3_code", "Variant", "Time", "PopMale", "PopFemale", "PopTotal"]


def _pop_wpp_file() -> bytes:
    return _http_call("get", _POP_WPP_URL + _POP_WPP, timeout=600).content


def _pop_wpp_table() -> pd.DataFrame:
    """The UN Population Division's own file, about 17 MB.

    The warehouse has the medium scenario only.  The figures stay the text that
    the UN wrote, so that the frozen copy is the same whichever language
    fetched it.
    """
    x = pd.read_csv(io.BytesIO(_pop_wpp_file()), compression="gzip", dtype=str, keep_default_na=False,
                    usecols=_POP_WPP_COLUMNS, encoding="utf-8-sig")
    keep = (x["ISO3_code"] != "") & x["Variant"].isin(list(_POP_SCENARIOS.values()))
    return x.loc[keep, _POP_WPP_COLUMNS].reset_index(drop=True)


def _pop_other(fn: str, total: pd.DataFrame, years: List[int], countries: Any, overwrite: bool) -> pd.DataFrame:
    """The other scenarios, for the countries and areas of the warehouse."""
    w = pd.DataFrame(dw_api_fetch(api="un_wpp", fetch_key="un_population_scenarios", fetch=_pop_wpp_table,
                                  request={"file": _POP_WPP}, overwrite=overwrite))
    lacks = [c for c in _POP_WPP_COLUMNS if c not in w.columns]
    if lacks:
        raise RuntimeError(
            f"[cso_toolkit.{fn}] Unexpected answer from the UN Population Division: missing column(s) "
            f"{', '.join(lacks)}.\n  Fix: re-run with `overwrite=True` to fetch it again, or open the frozen file.")
    w = w.assign(Time=pd.to_numeric(w["Time"], errors="coerce"))
    w = w[w["Time"].isin(years) & w["ISO3_code"].isin(set(total["REF_AREA"]))]
    if countries is not None:
        w = w[w["ISO3_code"].isin(set(_as_list(countries)))]
    w = w.assign(Time=w["Time"].astype(int), **{
        c: (pd.to_numeric(w[c]) * 1000).round() for c in ("PopMale", "PopFemale", "PopTotal")})
    here = total.set_index(["REF_AREA", "TIME_PERIOD"])["OBS_VALUE"].to_dict()
    far: Dict[str, Tuple[int, float, float]] = {}
    for c, y, v in w.loc[w["Variant"] == "Medium", ["ISO3_code", "Time", "PopTotal"]].itertuples(index=False):
        t = here.get((c, y))
        # Both are rounded to one person.  The last year of each country is told.
        if t is not None and abs(v - t) > 2 and (c not in far or y > far[c][0]):
            far[c] = (y, v, t)
    if far:
        said = "; ".join(f"{c} ({y}: file {v:,.0f}, warehouse {t:,.0f}: {'+' if v > t else '-'}{abs(v - t):,.0f}, "
                         f"{100 * (v / t - 1):+.1f}%)" for c, (y, v, t) in sorted(far.items()))
        _warn("POP_SCENARIOS_DIFFER", fn,
              f"The UN's file of scenarios and the warehouse do not have the same medium projection for {said}.",
              "The medium scenario comes from the warehouse and the others from the UN's own file, and one can be "
              "older than the other.",
              "Compare the scenarios of these countries with care; the figures are returned as published.")
    w = w[w["Variant"] != "Medium"]
    name = {b: a for a, b in _POP_SCENARIOS.items()}
    return pd.concat([pd.DataFrame({
        "REF_AREA": w["ISO3_code"], "SEX": s, "AGE": "_T", "TIME_PERIOD": w["Time"], "OBS_VALUE": w[c],
        "TYPE": "projection", "SCENARIO": w["Variant"].map(name)})
        for s, c in (("_T", "PopTotal"), ("F", "PopFemale"), ("M", "PopMale"))])


def _pop_sum(fn: str, x: pd.DataFrame, year: int, ages: Dict[str, Tuple[int, int]], total: pd.DataFrame,
             countries: Any) -> pd.DataFrame:
    """Add single ages up to the ranges asked for, and compare them with the total."""
    n = pd.to_numeric(x["AGE"].astype("string").str.replace(r"^Y(_GE)?", "", regex=True), errors="coerce")
    x = x.assign(_n=n)[n.notna().to_numpy()]
    key = ["REF_AREA", "SEX"]
    first = x.drop_duplicates(key).set_index(key)[["TIME_PERIOD", "TYPE"]]
    parts = []
    for a, (lo, hi) in ages.items():
        g = x[x["_n"].between(lo, hi)].groupby(key)["OBS_VALUE"].agg(["sum", "count"]).reindex(first.index)
        short = first.index[(g["count"].fillna(0) != hi - lo + 1).to_numpy()]
        if len(short):
            who = list(dict.fromkeys(i[0] for i in short))[:5]
            raise ValueError(
                f"[cso_toolkit.{fn}] Single ages are missing for {', '.join(who)} in {year}, so {a} cannot be "
                "added up.\n  Fix: fetch them again with `overwrite=True`, or ask for another range.")
        parts.append(first.assign(AGE=a, OBS_VALUE=g["sum"]).reset_index())
    # Each of the 101 ages and the total is rounded to one person, so rounding
    # alone explains up to 51.  More than that is a real difference.
    every = x[x["SEX"] == "_T"].groupby("REF_AREA", sort=False)["OBS_VALUE"].sum()
    whole = total[total["TIME_PERIOD"] == year].drop_duplicates("REF_AREA").set_index("REF_AREA")["OBS_VALUE"]
    keep = None if countries is None else set(_as_list(countries))
    far = [(c, v, whole[c]) for c, v in every.items()
           if c in whole.index and abs(v - whole[c]) > 51 and (keep is None or c in keep)]
    if far:
        said = "; ".join(f"{c} (ages {v:,.0f}, total {w:,.0f}: {'+' if v > w else '-'}{abs(v - w):,.0f}, "
                         f"{100 * (v / w - 1):+.1f}%)" for c, v, w in far)
        _warn("POP_AGES_DIFFER", fn, f"In {year} the single ages do not add up to the total for {said}.",
              "The warehouse publishes ages and totals in two datasets, and one can be older than the other.",
              "Check these countries before using figures by age; the figures are returned as published.")
    return pd.concat(parts, ignore_index=True)


def _pop_wb(year: Any, indicator: str, countries: Any, overwrite: bool, fetch_key: str) -> pd.DataFrame:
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
