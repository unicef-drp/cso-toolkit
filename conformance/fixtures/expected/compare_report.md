# Comparison report: compare_report

- Key: `REF_AREA`, `INDICATOR`, `TIME_PERIOD`
- Columns compared: 2
- Columns compared as numbers, with a tolerance of 0.00001: `OBS_VALUE`
- Unit column: `REF_AREA`
- Breakdown column: `INDICATOR`

## Counts

| Rows | Count |
|---|---:|
| In the reference | 16 |
| In the current data | 17 |
| Same on both sides | 5 |
| Changed | 7 |
| Added (only in the current data) | 5 |
| Removed (only in the reference) | 4 |

## Columns that differ

| Column | Changed rows |
|---|---:|
| `OBS_VALUE` | 6 |
| `OBS_STATUS` | 1 |

## Size of the changes in `OBS_VALUE`

Relative to the reference value.

| Change | Rows |
|---|---:|
| Under 0.01% | 1 |
| 0.01% to 0.1% | 0 |
| 0.1% to 1% | 0 |
| 1% to 10% | 2 |
| 10% and over | 2 |
| Not measured (the reference is 0 or not a number) | 1 |

## Levels

| Level | Units in the reference | Units in the current data | Same | Changed | Added | Removed |
|---|---:|---:|---:|---:|---:|---:|
| countries | 3 | 4 | 5 | 2 | 2 | 1 |
| aggregates | 3 | 3 | 0 | 5 | 3 | 3 |

## Countries that differ

Units with a row that differs: 4 of 4.

Only in the current data (1): CCC.

The changes are those of `OBS_VALUE`, relative to the reference value.

| REF_AREA | Status | Rows | Median change | Largest change |
|---|---|---:|---:|---:|
| AAA | changed | 1 | n/a | n/a |
| BBB | changed | 1 | n/a | n/a |
| CCC | added | 2 |  |  |
| DDD | removed | 1 |  |  |

### Countries that differ, by `INDICATOR`

| REF_AREA | Status | INDICATOR | Rows | Median change | Largest change |
|---|---|---|---:|---:|---:|
| AAA | changed | RATE | 1 | n/a | n/a |
| BBB | changed | RATE | 1 | n/a | n/a |
| CCC | added | POP | 2 |  |  |
| DDD | removed | POP | 1 |  |  |

## Aggregates that differ

Units with a row that differs: 4 of 4.

Only in the current data (1): REG_NEW.

Only in the reference (1): REG_OLD.

The changes are those of `OBS_VALUE`, relative to the reference value.

| REF_AREA | Status | Rows | Median change | Largest change |
|---|---|---:|---:|---:|
| REG_NEW | added | 2 |  |  |
| REG_OLD | removed | 2 |  |  |
| REG_ONE | changed | 3 | 4.00% | 10.0% |
| REG_TWO | changed | 2 | 953% | 1,900% |
| REG_TWO | added | 1 |  |  |
| REG_TWO | removed | 1 |  |  |

### Aggregates that differ, by `INDICATOR`

| REF_AREA | Status | INDICATOR | Rows | Median change | Largest change |
|---|---|---|---:|---:|---:|
| REG_NEW | added | POP | 2 |  |  |
| REG_OLD | removed | POP | 2 |  |  |
| REG_ONE | changed | POP | 2 | 5.00% | 10.0% |
| REG_ONE | changed | RATE | 1 | 4.00% | 4.00% |
| REG_TWO | changed | POP | 2 | 953% | 1,900% |
| REG_TWO | added | RATE | 1 |  |  |
| REG_TWO | removed | RATE | 1 |  |  |
