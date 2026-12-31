# `dw_pop()` reference: UN and World Bank population

**Status: proposal for v0.25.0, open for comments in
[issue 589](https://github.com/unicef-drp/cso-toolkit/issues/589).** It is not
in a release. The last section says what already works on the branch
`feat/dw-pop-un`.

`dw_pop()` returns the population of each country: a denominator for a rate, or
a weight for a regional average. Up to v0.24.0 it has the World Bank's total
population only. From v0.25.0 it reads the figures of the UN Population
Division by default, by age and sex, as estimates or projections. The World
Bank stays available with `source = "wb"`.

## The call

| Option | Values | Default |
|---|---|---|
| `source` | `"un"`, `"wb"` | `"un"` |
| `type` | `"estimate"`, `"projection"`, or both | `"estimate"` |
| `scenario` | `"medium"`, `"high"`, `"low"` and ten others, listed below; one or several | `"medium"`; only with a projection |
| `year` | one or more years | the year of the latest estimate (2023 today) |
| `age` | a range (`"6-11"`), an open range (`"65+"`), one age (`"5"`), or several of them | all ages |
| `sex` | `"F"`, `"M"`, `"_T"`, or several | `"_T"`, both sexes |
| `countries` | ISO3 codes | every country and area |

```r
dw_pop()                                                   # UN, latest estimate
dw_pop(year = 2023, age = "6-11", sex = c("F", "M"))
dw_pop(year = 2023, age = c("0-4", "15-49", "65+"), countries = "BRA")
dw_pop(year = 2030, type = "projection")                   # medium scenario
dw_pop(year = 2030, type = "projection", scenario = "high")
dw_pop(year = 2020:2030, type = c("estimate", "projection"))
dw_pop(source = "wb")                                      # as up to v0.24.0
```

Python takes the same arguments. In Stata:

```stata
dw_pop, year(2030) type(projection) scenario(high)
```

## What it returns

| Column | Content |
|---|---|
| `REF_AREA` | ISO3 code. Countries and areas only: the regions that the source also has are left out, so nothing is counted twice |
| `TIME_PERIOD` | Year |
| `SEX`, `AGE` | Only when `sex` or `age` is given. `AGE` is the range as you wrote it |
| `OBS_VALUE` | Persons. The UN publishes thousands |
| `TYPE` | `estimate` or `projection`. Only for the UN |
| `SCENARIO` | Only when the call asks for a projection. The rows of an estimate have `estimate`: they are the same in every scenario |

With `source = "wb"` the table is the one of before: `REF_AREA`, `TIME_PERIOD`
and `OBS_VALUE`.

Age ranges are added up from single ages, 0 to 100 and over. The call stops
when an age in the range is missing.

## A projection has to be asked for

A call that needs a projection and does not say so stops:

```text
[cso_toolkit.dw_pop] The UN's last estimate is for 2023; 2030 would be a projection.
  Fix: pass type = "projection" to ask for it, or type = c("estimate", "projection") for a series with both.
```

It also stops in these cases:

| Call | Why |
|---|---|
| `type = "projection"` without `year` | There is no natural default year |
| `scenario` without a projection | It would have no effect |
| `source = "wb"` with `age`, `sex`, `scenario` or a projection | This World Bank series has total population only |
| `indicator` or `fetch_key` without `source = "wb"` | They belong to the World Bank |
| A reviewer's session without a saved copy | A producer has to fetch it. The function never changes source on its own |

## Scenarios

`medium`, `high`, `low`, `constant_fertility`, `instant_replacement`,
`zero_migration`, `constant_mortality`, `no_change`, `momentum`,
`instant_replacement_zero_migration`, `no_fertility_below_18`,
`accelerated_abr_decline` and `accelerated_abr_decline_recovery` (ABR is the
adolescent birth rate). Every one but the medium has totals and totals by sex
only, so a call with `age` and another scenario stops.

The medium scenario comes from the UNICEF Data Warehouse, and the others from
the UN Population Division's own file. That file has the medium scenario too,
so the function compares the two. When they differ for a country it warns, shows
by how much, and returns the figures as published:

```text
Warning: [cso_toolkit.dw_pop] POP_SCENARIOS_DIFFER: The UN's file of scenarios and the warehouse do not have the same medium projection for AAA (2030: file 1,100,000, warehouse 1,000,000: +100,000, +10.0%).
```

## What it tells you

**The options, in every call.** A note, not a warning, lists every option and
marks the ones left at their defaults:

```text
[cso_toolkit.dw_pop] POP_OPTIONS (note): source=un; type=projection; scenario=medium (default); year=2030; age=all ages (default); sex=_T (default); countries=BRA.
```

A program, or a language model, reads the same values:

| Language | Where |
|---|---|
| R | `attr(x, "dw_pop_options")`, and `dw_warnings()` |
| Python | `df.attrs["dw_pop_options"]`, and `dw_warnings()` |
| Stata | `r(source)`, `r(type)`, `r(scenario)`, `r(year)`, `r(age)`, `r(sex)`, `r(countries)`, and `r(defaults)`, the options nobody set |

**Ages that do not add up to the total.** Ages and totals are published in two
datasets, and one can be older than the other. The function compares them for
each country and year. When they differ by more than rounding explains (51
persons), it warns, shows by how much, and returns the figures as published. An
example with an invented country:

```text
Warning: [cso_toolkit.dw_pop] POP_AGES_DIFFER: In 2023 the single ages do not add up to the total for AAA (ages 1,100,000, total 1,000,000: +100,000, +10.0%).
```

**The new default.** When `source` is not given, the warning
`POP_SOURCE_DEFAULT` says that the population is now the UN's. Name the source
and it goes away.

## Weights for regional averages

`dw_aggregate_groupings()` takes its default weights from `dw_pop()`, so they
become the UN's too. Two arguments choose others:

| Argument | Values | Default |
|---|---|---|
| `pop_source` | `"un"`, `"wb"` | `"un"` |
| `pop_type` | `"estimate"`, `"projection"` or both | `"estimate"` |

The rule is the one of `dw_pop()`: a projection has to be asked for. Data for
2024 or later stop the call until `pop_type` is `"projection"`, which is the
medium scenario. Data with years on both sides need both values. The World Bank
has estimates only; there a year without a figure takes each country's latest
population, and the note names that year.

**The figures change.** In 2023, of the 216 countries and areas in both
sources, 148 agree within 0.1%, 38 differ by more than 1%, and 10 by more than
5%. `pop_source = "wb"` gives the averages of before.

## Where the data come from

| Data | Source |
|---|---|
| Totals and totals by sex, 1950 to 2100, medium scenario | UNICEF Data Warehouse, `UNICEF,DM_PROJECTIONS` |
| Single ages by sex, estimates | UNICEF Data Warehouse, `UNPD,UNPD_DEMOGRAPHY` |
| Single ages by sex, projections, medium scenario | UNICEF Data Warehouse, `UNPD,UNPD_DM_PROJECTIONS` |
| The other scenarios, totals by sex | UN Population Division, World Population Prospects |
| World Bank | `SP.POP.TOTL` |

The figures are those of the *World Population Prospects 2024*. Every read goes
through `dw_api_fetch()`: a producer's session saves the answer with its record,
and a reviewer's session reads that copy. Totals are one file of about 14 MB.
Single ages are one file for each year, of about 25 MB.

## Not in the first version

- Scenarios by age. The UN has single ages for the low, high and momentum
  scenarios only, in large files.
- Prediction intervals, urban and rural population, births, fertility and
  dependency ratios.

## What works today

On the branch `feat/dw-pop-un`, on 31 December 2026:

| Part | State |
|---|---|
| `dw_pop()` in R, Python and Stata: every option above | Works, tried on the live data. For all 13 scenarios, 2024 to 2100, women, men and both, the three languages return the same 702,702 rows |
| The weights of `dw_aggregate_groupings()` in R, Python and Stata | Works |
| Tests | One shared case in the three languages, and a test file in each |
| Help pages, handbook, release notes | Written |
