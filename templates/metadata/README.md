# The indicator register

This folder is where your sector's indicators are described: one place for
each indicator's name, status, how DW makes it, how it is defined, and how
it reports on results. It is written for the people who keep it: each
sector's **database manager** and **unit chief**.

You do not need to fill everything in at once. Most fields may stay blank
(`~`), and nothing here stops a run: the check tells you what is missing or
different, so you can fill it in over time.

## What is in the folder

| Folder | What it holds | Who changes it |
|---|---|---|
| `register/` | your sector's files | you, by hand |
| `reference/` | frozen copies of the codelist, the pending list and RDM | a script; never by hand |
| `generated/` | tables made from the two folders above | the toolkit; never by hand |

In `register/`:

- **`<sector>.yml`, the sector master.** One per sector, named after it
  (`wt.yml` for wt). It lists the sector's indicators and says how DW
  makes each one: its name, its status, its domain, the label DW writes,
  and the production details (dataflow, output file, unit, source,
  aggregation). `xx.yml` is an example.
- **`<sector>/<CODE>.yml`, a deep dive.** Optional, one per indicator,
  named after its code. It says how the indicator is defined (definition,
  numerator, denominator and the other RDM fields), how it reports on
  results (SDG and Strategic Plan indicators, type of result) and its
  flags. `xx/XX_EXAMPLE.yml` is an example.
- **`_schema.yml`**, kept by the DW team: what each field means, which of
  the two files it goes in, and which values it can take.
  It can also say where the masters and the deep dives are (`layout:`),
  such as a folder per sector; the check then names the files where they
  are.

## Editing your files

- **Owners.** The top of your master names you: `owners:` with the team
  handles of the database manager and the unit chief.
- **Not known yet?** Leave `~`. It means "not set".
- **Defaults.** Values under `defaults:` apply to every indicator of the
  sector, unless an indicator gives its own. A `~` in an indicator keeps
  the default.
- **Write values as they should read.** `2.2`, `1.10` and `012` are kept as
  written; you do not need quotes. Quotes are fine too.
- **A label by sex.** When the label differs by sex, write it as
  `{_T: ..., F: ..., M: ...}`; otherwise one text.
- **A new code.** Add its entry with `status: pending`, the proposed
  `name`, `requested_on` (`YYYY-MM-DD`), and `replaces` and `note` if
  useful. The check tells you when it reaches the codelist and can become
  `active`.
- **A retired code.** Keep its entry, with `status: retired` and
  `replaced_by:`.
- **Each field in its file.** A field in the wrong file is reported and
  not read; the check says where it belongs.

With the YAML extension of VS Code, the first line of each file
(`# yaml-language-server: ...`) gives you each field's meaning, the
allowed values and an error for a field that is not in the schema, as you
type.

## Checking your changes

In R, with the project profile sourced (it says where the metadata
folder is; otherwise pass the folder, such as
`dw_indicator_register("01_dw_prep/010_metadata")`):

```r
dw_indicator_register()               # check; writes nothing
dw_indicator_register(write = TRUE)   # rebuild the tables in generated/
```

The check gives one warning per kind of finding, with the file and line
of each, why it matters and what to do. Commit `register/` and
`generated/` together, in one pull request that the sector's owners
review.

A run (`dw_run()`) reads the register too, next to the run plan. It also
warns where the plan and the register disagree (`plan_register`): a code
the plan runs under another sector or domain, an active code that no step
of the plan makes, or a domain the plan does not have. For running, the
plan wins: correct whichever of the two is wrong. A run counts these
warnings beside its verdict; they do not change it, and they never stop
a run unless the DW team makes a kind stop.

## The tables in `generated/`

| Table | What it is for |
|---|---|
| `indicator_register.csv` | one row per indicator, for anyone who wants the list (Stata: `import delimited`) |
| `metadata_completeness.csv` | how complete each field is, by sector |
| `downstream_differences.csv` | where RDM or the codelist differ from the register: your list of updates to make in RDM |
| `register.schema.json` | the field hints in the editor |

The register is where these facts are kept and changed. RDM and the
codelist publish copies. When your register and RDM differ, take your
sector's rows of `downstream_differences.csv` and bring RDM up to date.
If your schema's `layout:` has a `compare:` path, your sector also has a
table of its own there, with every compared value, the same or not.

## Starting your deep dives from RDM

You do not need to type your deep dives from scratch. In R:

```r
dw_indicator_register_seed("xx")       # write register/xx/<CODE>.yml from RDM
dw_indicator_register(write = TRUE)    # check, and rebuild generated/
```

The seed writes a deep dive for each code of your master that RDM has.
It copies the RDM values the register compares (the definition,
numerator, flags and the other fields whose `compare:` names `rdm`) as
they are. A definition that RDM cut short (it ends in "...") is not
copied: a comment marks where it goes, for you to fill in. A deep dive
that exists is kept: the seed never changes your files unless you pass
`overwrite = TRUE`. Each file's header says that it was seeded, on which
day and from which RDM record. From then on the files are yours, and
`downstream_differences.csv` shows where they and RDM part.

## Starting a new register

1. Copy this folder into the repository's metadata folder, next to the
   run plan.
2. Replace the files in `reference/` with frozen copies of the real
   codelist, pending list and RDM records, and note where and when each
   came from. Save each as UTF-8: a CSV that a spreadsheet saved in
   another encoding stops the check, naming its first line that is not
   UTF-8.
3. Rename `register/xx.yml` after your sector, replace the example
   indicators with yours, and remove `register/xx/` or rename it too.
4. Seed the deep dives from RDM with `dw_indicator_register_seed()`, as
   above, or write them by hand.
5. Run `dw_indicator_register(write = TRUE)` and commit the folder.

The handbook chapter "The indicator register" explains every rule.
