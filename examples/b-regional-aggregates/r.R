# Use case B: regional and global aggregates.
#
# From national values to regional and world aggregates: the latest value
# per country inside a time window, population weights from the frozen
# UN estimates, the regions from the pinned grouping release, the
# weighted means with their coverage, the footnote that goes with them, and
# the saved result. The same aggregates come from dw_aggregate_groupings()
# in one call, which the script checks.
#
# The release, the frozen population and the national values are made-up
# files from conformance/fixtures/use_cases/, set up in a temporary folder,
# so the script runs offline anywhere. Run it from the repository root:
#     Rscript examples/b-regional-aggregates/r.R
# Twin: python.py in this folder. There is no Stata twin yet.

library(csotoolkit)
fixtures <- file.path(Sys.getenv("CSO_FIXTURES", "conformance/fixtures"), "use_cases")

# 1. The session: a producer, quiet, offline, with every root in a temporary
#    folder; the frozen population and a frozen grouping release are put
#    there, each with the record of what it holds
dw_verbosity(verbose = FALSE)
root <- tempfile("use_case_b_")
teamsRawData <- teamsRawDataCanonical <- file.path(root, "raw")
teamsWrkData <- teamsWrkDataCanonical <- file.path(root, "wrk")
dw_mode <- "producer"
dw_apis_allowed <- FALSE
dir.create(file.path(teamsRawData, "_apis", "csv"), recursive = TRUE)
population <- file.path(teamsRawData, "_apis", "csv", "un_population_total.csv")
file.copy(file.path(fixtures, "population.csv"), population)

ref <- strrep("a", 40)  # the release's commit; a real one is a git hash
dw_frozen_root <- file.path(root, "frozen")
release <- file.path(dw_frozen_root, "raw.githubusercontent.com", "unicef-drp",
                     "Country-and-Region-Metadata-API-DB", ref, "country_region.csv")
dir.create(dirname(release), recursive = TRUE)
file.copy(file.path(fixtures, "groupings_release.csv"), release)
for (f in c(population, release)) {
  jsonlite::write_json(list(sha256 = digest::digest(file = f, algo = "sha256")),
                       paste0(f, ".provenance.json"), auto_unbox = TRUE)
}
old <- options(dw.grouping_ref = ref)

# 2. The inputs: population in 2023 and the countries of each region
pop <- dw_pop(source = "un", year = 2023)
names(pop)[names(pop) == "OBS_VALUE"] <- "population"
regions <- dw_groupings("MY_REGIONS")
regions <- data.frame(REF_AREA = regions$REF_AREA, region = regions$GROUP)

# 3. The latest value per country and indicator in 2018-2023. The table
#    holds two indicators, so `by = "INDICATOR"` gives each its own latest
#    year; without it, a country would keep only its latest row of either.
#    CCC's older value is kept on purpose (an exemption). The rest of the
#    example uses XX_EXAMPLE, which FFF has none of in the window.
national <- read.csv(file.path(fixtures, "national.csv"))
latest <- dw_apply_time_window(national, start_year = 2018, end_year = 2023,
                            exemptions = "CCC", by = "INDICATOR")
latest <- latest[latest$INDICATOR == "XX_EXAMPLE", ]
latest$TIME_PERIOD <- 2023L  # reported as the window's last year

# 4. Weights and regions, one row each per country
latest <- dw_merge(latest, pop[, c("REF_AREA", "population")], by = "REF_AREA",
                   how = "1:1")
latest <- dw_merge(latest, regions, by = "REF_AREA", how = "1:1")

# 5. Population-weighted means by region and for the world, with coverage.
#    FFF has a population but no value, so it lowers the coverage.
frame <- merge(regions, pop[, c("REF_AREA", "population")], by = "REF_AREA")
frame <- merge(frame, latest[, c("REF_AREA", "OBS_VALUE")], by = "REF_AREA",
               all.x = TRUE)
agg <- as.data.frame(dw_aggregate_data_v2(frame, value = "OBS_VALUE",
                                       weight = "population", by = "region"))
first <- as.data.frame(dw_aggregate_data(frame, value = "OBS_VALUE",
                                      weight = "population", by = "region",
                                      method = "weighted_mean"))

# 6. The same regional means in one call, from the release and the frozen
#    population
one_call <- dw_aggregate_groupings(latest, value = "OBS_VALUE",
                                   groupings = "MY_REGIONS", pop_source = "un")

# 7. The footnote for the world aggregate
world <- agg[agg$region == "WORLD", ]
footnote <- dw_generate_agg_footnote(country_coverage = world$Country_Coverage,
                                  total_countries = world$Total_Countries,
                                  pop_coverage = world$Pop_Covered,
                                  start_year = 2018, end_year = 2023,
                                  exemptions = "CCC")

# 8. A national value from survey rows: dw_nestweight() moves each stratum's
#    weight onto the rows with an observed value before the weighted mean
survey <- data.frame(stratum = c("s1", "s1", "s1", "s2", "s2"),
                     stunted = c(1, NA, 0, 1, 0),
                     w       = c(2, 1, 1, 1, 3))
survey <- dw_nestweight(survey, value = "stunted", by = "stratum", weight = "w")
ok <- !is.na(survey$stunted)
survey_rate <- sum(survey$stunted[ok] * survey$weight_adj[ok]) / sum(survey$weight_adj[ok])

# 9. Save the aggregates
saved <- dw_save(agg, name = "dw_xx_regions.csv", sector = "xx", kind = "wrk",
                 isid = "region", metadata = list(vintage = "2026-12"))
options(old)

value_of <- function(d, code, col) d[[col]][d[[1]] == code]
result <- data.frame(
  step = c("countries_in_window", "north", "south", "world", "world_pop_covered",
           "world_countries", "north_first_version", "north_one_call",
           "south_one_call", "survey_rate", "footnote", "saved"),
  value = c(nrow(latest),
            format(round(value_of(agg, "NORTH", "Aggregate"), 4), nsmall = 4),
            format(round(value_of(agg, "SOUTH", "Aggregate"), 4), nsmall = 4),
            format(round(world$Aggregate, 4), nsmall = 4),
            format(round(world$Pop_Covered, 4), nsmall = 4),
            paste0(world$Country_Coverage, "/", world$Total_Countries),
            format(round(value_of(first, "NORTH", "Aggregate"), 4), nsmall = 4),
            format(round(one_call$OBS_VALUE[one_call$REF_AREA == "NORTH"], 4), nsmall = 4),
            format(round(one_call$OBS_VALUE[one_call$REF_AREA == "SOUTH"], 4), nsmall = 4),
            format(round(survey_rate, 4), nsmall = 4),
            footnote,
            basename(saved)))
print(result)
if (nzchar(Sys.getenv("CSO_EXAMPLE_RESULT"))) {
  write.csv(result, Sys.getenv("CSO_EXAMPLE_RESULT"), row.names = FALSE)
}
