# BLSMM calibration workflow

The calibration layer supports forced solves, implied-residual backout, and
unforced re-solves for annual fiscal-year baselines. The canonical baseline in
this document is the February 2026 CBO baseline (FY2026–2035), frozen in
`data/baselines/cbo_2026_02/`: its three input files, its solution file, and
its scenario result `scenario_results_baseline.csv`. Every calibration config,
script, and test that needs February values reads that directory. A separate
LTBO builder extends it through FY2056 without replacing those inputs.

The repository's default baseline in `data/` is the 2026 Q4 SPF package built
by `R/pgpf_tables.R` with `config/spf_2026q4.yaml` and installed by
`R/install_default_baseline.R`, which stops unless a zero-delta solve on the
installed files reproduces the calibrated solution within the gate P1
tolerances. `golden/spf_2026q4_solution.csv` is that calibrated solution, and
`tests/calibration/test_default_baseline_install.R` checks the installed files
against a fresh build.

## Model and calibration

`model/v1_8/solver.R` evaluates structural equations through
`compute_structural_values_v1_8()`. With `diagnostics = TRUE`,
`simulate_blsmm_v1_8()` and `run_baseline_v1_8()` also return eight
structural-value columns (`*_struct`), eight implied-residual columns
(`eps*_final`), and `growth_contrib`, the growth contribution to the neutral
rate. The default output keeps the published columns, which the baseline
solution in `data/`, the scenario results, and the JavaScript port's parity test use.
The κ contribution uses `min(year_index/10, 1)`, with `growth_contrib` equal to
`gradual_growth`. The timing of this growth pass-through is under review and may
change in a later version.

`model/v1_8/calibration.R` exposes `calibrate_residuals_v1_8()`. It solves a forced
path, backs out residuals, removes any user residual shocks from those inputs,
and solves again without forcing. Its round-trip diagnostics cover all nine
endogenous variables. This round trip tests the residual accounting; frozen
Excel fixtures provide a separate comparison.

`simulate_blsmm_v1_8()` defaults to the row count of `baseline_exog` and takes
its initial conditions from the `hist_data` row for the year before the first
baseline year. It stops if that row is missing or the baseline years are not
consecutive. `year_index` counts from the first simulated year, so on a baseline
that starts in FY2027 the κ ramp, the debt-proxy growth phase-in, and the
cumulative fiscal feedback also start in FY2027. `run_scenario()` accepts optional `baseline_exog`, `baseline_resid`,
`hist_data`, and `n_periods`. A scenario that passes `baseline_exog` must also
pass `baseline_resid` and `hist_data`, and a requested horizon longer than either
input frame stops. A scenario can instead name a frozen baseline folder under
`data/baselines/` in its `baseline` field; `scenarios/README.md` describes the
rule. The app runs the default baseline in `data/`.

## Public sources in the repository

`source_manifest.csv` pins the public workbooks in `sources/` by SHA-256.
Each reader verifies a workbook's hash before reading its saved values. The
workbooks are published by CBO and the Federal Reserve Bank of Philadelphia
and are redistributed unmodified.

| Source | Vintage and use |
|---|---|
| `51135-2026-02-Economic-Projections.xlsx` | CBO, February 11, 2026 detailed economic projections. Calendar-year federal funds rate in `2. Calendar Year`, row 105, through 2036, and the fiscal-year output gap for the extension year. |
| `57054-2026-02-LTBO-econ.xlsx` | CBO, February 25, 2026 long-term economic projections. Annual economic rates and levels through 2056. |
| `51119-2026-02-11-LTBO-Budget.xlsx` | CBO, February 11, 2026 extended-baseline budget workbook, reposted February 26 with the Supplemental Table 1 M20 correction. Fiscal-year budget ratios and GDP. |
| `51118-2026-02-Budget-Projections.xlsx` | CBO, February 2026 Budget Projections (publication 61882), Table 1-1, "In billions of dollars" section. FY2027–2036 customs duties weight the tariff allocation; FY2025 net interest checks the Treasury value. |
| `spf_medianLevel_20261014.xlsx`, `spf_medianGrowth_20261014.xlsx` | Philadelphia Fed Survey of Professional Forecasters median levels and median quarterly growth, downloaded October 14, 2026, surveys through 2026Q3. Read by the Q1 and Q3 configs. |
| `spf_medianLevel_20261116.xlsx`, `spf_medianGrowth_20261116.xlsx` | The same files downloaded November 16, 2026, surveys through 2026Q4. Rows for surveys through 2026Q3 are identical to the October files. Read by the Q4 config and `config/spf_2026q1_fall_rules.yaml`. |

`R/build_calibration_inputs.R` reads `config/cbo_ltbo_2026.yaml` and splices the
canonical FY2026–2035 paths with the LTBO extension. It carries the configured
inflation target and term premium, holds the baseline's terminal neutral-rate
anchors, and decays the output gap toward zero under the configured rule.
The config's `forcing_mask.forced` lists `xgap`, `U`, `PI`, `RF`, `MPE10`, and
`TP`; `build_ltbo_forcing_spec()` forces those, and the rest, here `PIE` and `RG`,
remain structural.

The calendar-year FFR follows the detailed CBO forecast through 2036. From 2037,
`ffr(t) = ffr(t-1) + nominal_r10_ltbo(t) - nominal_r10_ltbo(t-1)`.
The builder applies this rule before converting to fiscal years with
`FY(t) = 0.75*CY(t) + 0.25*CY(t-1)`. Other economic rates and levels use the same
conversion. Budget series remain fiscal-year values. The fiscal-ratio adapter
uses the same-year calendar output gap to approximate the conversion from
actual to potential GDP. `RG_base`, the baseline effective rate on debt that sets the debt-proxy
interest rate, is net interest divided by average current and prior debt, a
different denominator from CBO's published debt rate. The structural `RG`
equation uses lagged `RG`, `RF`, and `R10`.

No Macro-Projections output is a calibration input. Rebuilt from the public
workbooks, the calendar-year FFR is within 0.001 percentage point of
Macro-Projections v3/2026031112 in every year 2026–2056. Macro-Projections reads
CBO's annual calendar-year data file rather than the published workbook, which
reports three decimals.

## Frozen fixtures and tests

`golden/` contains the frozen original v1.8, SPF calibration and construction,
and public LTBO comparisons. The historical `R/extract_excel_goldens.R` recipe
documents the model fixtures; `R/extract_spf_construction_golden.R` documents
the Q1 construction fixture.
Its Excel inputs, the original v1.8 workbook and two SPF calibration workbooks,
are not distributed with this repository; their rows in `source_manifest.csv`
record the SHA-256 hashes of the files the goldens were extracted from. Do not
run the recipe or regenerate the goldens as part of this workflow.

From the repository root, run every test file:

```sh
export TMPDIR=/tmp UV_CACHE_DIR=/tmp/uv-cache
timeout 1800 Rscript --vanilla tests/run_all.R
```

To run only the calibration tests, each in a separate R process:

```sh
export TMPDIR=/tmp UV_CACHE_DIR=/tmp/uv-cache
for test_file in tests/calibration/test_*.R; do
  timeout 300 Rscript --vanilla -e 'source(commandArgs(TRUE)[1])' "$test_file" || exit
done
```

The tests compare the R solution with the frozen original v1.8 and SPF Excel
fixtures, check the forced, backed-out, and unforced round trip, and check the
LTBO-centered baseline's overlap with the canonical baseline, its terminal
stability, and its debt/GDP path against CBO's extended baseline. The SPF
fixture was solved in Excel with immediate κ, so its test asserts the exact
difference the capped ramp makes to the implied `epsrf`, `epsmpe`, and
`epsxgap` residuals; the other residuals match within `1e-5`.

## SPF construction and calibration

`R/spf_construction.R` constructs SPF paths by calendar or fiscal year. Inputs
contain named annual series, a fiscal-year window, CBO growth paths, history
growth ratios, rule switches, and parameters. Each series retains its year
keys. Survey/window mismatches, absent years, nonfinite values, invalid mapping
suffixes, and incompatible wedge lengths stop with the input name.
`load_spf_config(path)` requires an explicit path. Workbook cell addresses are
an export for the frozen Q1 comparison; source observations are placed by year.

| Config | Survey, window, and boundary | Rules |
|---|---|---|
| `config/spf_2026q1.yaml` | 2026Q1; FY2026–2035; `annual_weights` | `typed` rules reproduce the April construction workbook. The FY2025 history anchor and 0.11 inflation delta are typed. `fiscal_rule` is `current_block`. |
| `config/spf_2026q3.yaml` | 2026Q3; FY2027–2036; `quarterly_chain` | `productivity` is `decay_spf`; `labor_force` and the other four construction switches are `derived`; `pce_fy_conversion` is `quarterly_levels`; `rate_tail` is `hold`; `pgdp_first_year` is `pce_wedge`. FY2026 is a complete history row built from actuals. |
| `config/spf_2026q4.yaml` | 2026Q4; FY2027–2036; `quarterly_chain` | The Q3 rules, except `rate_tail: converge_neutral` and `pgdp_first_year: spf_quarterly`, plus a `cpi_actual` block. It reads the November 16 median files and keeps the 2026Q3 survey for UBAR, which the Q4 survey does not ask. This config builds the default baseline. |
| `config/spf_2026q1_fall_rules.yaml` | 2026Q1; FY2026–2036; `quarterly_chain` | The spring reference for `R/whats_changed.R`: the Q1 survey under the Q4 config's rules, including `rate_tail: converge_neutral` and `rate_convergence_years: 4`, with tariffs disabled, spring-vintage history through FY2025, and FY2026 as a forecast year with one actual quarter. |

The rest of this document describes the Q3 config's rules; they apply to the
Q4 config except where the text names `rate_tail`, `pgdp_first_year`, or
`cpi_actual`. Values quoted from a build's outputs come from the Q3 build;
the Q4 build writes its own values to the same files.

### Scenario-baseline acceptance checks

The scenario baseline must preserve the Q3 forced paths, retain the existing
ten-year growth check, and reproduce the calibrated solution without user
deltas. Inputs retain the manifest-pinned vintages.
All years are U.S. fiscal years. Dollar flows are billions of current dollars;
debt is end-year debt held by the public; rates and growth are percent;
debt/GDP divides public debt by nominal fiscal-year GDP. FY2026 is history,
and the projection covers FY2027–2036.

Required blocks:

- natural_rate
- package
- rate_analyses
- pgpf_tables

| Block | Gate | Statement | Type | Subtype | Reference | Status |
|---|---|---|---|---|---|---|
| natural_rate | N1 | U, PI, RF, MPE10, TP, and xgap unchanged within 1e-12 (both runs carry the zero labor-force increment). Under `labor_force: solve`, xgap is excluded and holding the CBO run's increment must reproduce its xgap within 1e-12 | regression | builder's own run | CBO-natural-rate run of the same builder | Pass |
| natural_rate | N2 | Mean FY2026–2035 real growth compared with RGDP10. Reported in `natural_rate_settings.csv` and `summary.csv`, not gated, under `labor_force: derived`; gated within 1e-5 under `solve`, where it is an identity | independent check | growth | SPF 2026Q1 2.1% | Reported |
| package | P1 | No-delta scenario reproduces calibration; forced variables 1e-6 absolute, fiscal quantities 1e-5 relative | regression | builder's own run | Calibrated solution from the same builder | Pass |
| package | P2 | Forced/unforced round trip of the packaged solve within 2e-8 absolute | identity | | Calibrated forced solution at the solved labor-force increment | Pass |
| package | P3 | A +0.1 productivity delta in every year changes RG, NI, D/GDP, and rfstar by the same amounts on the package as on the unpackaged inputs with the delta added to the Q3 deltas, within 1e-5 | independent | invariant | Unpackaged calibration inputs, which bypass the folding code | Pass |
| rate_analyses | R1 | Higher rates raise net interest and deficits with macro paths fixed | independent | sign check | Rate-equation sign | Pass |
| pgpf_tables | T1 | Every requested concept has values or an explicit reason | identity | | PGPF outline | Pass; the FY2026 CPI-U actual is blank with a reason under configs without a `cpi_actual` block |
| pgpf_tables | T2 | FY2026 revenues and outlays equal the staged actuals the table copies | identity | construction | MBR September 2026, 5,403 and 7,396 billion | Pass |

The Q1 typed construction also retains its independent frozen-Excel benchmark
of 1e-10 absolute. No model, canonical data, scenario, input, or golden file
may change. Before examining rate results, higher (lower) rates are expected
to raise (lower) net interest and deficits immediately and debt cumulatively;
CBO's rule of thumb is a scale comparison, not a calibration target. The
February rate swap's sign follows its rate difference from SPF. Deficit
effects of the 1-point runs should be on the trillion-dollar scale over ten
years, within half to double CBO's 0.1-point rule of thumb scaled tenfold.
These are expectations, not fit targets. A failed invariant stops downstream packaging.

### Natural-rate switch

The Q3 calibration requires `natural_rate: cbo` or `natural_rate: spf`.
`cbo` retains the canonical forecast `UN` path and its FY2026 anchor.
`spf`, selected in the Q3 config, sets `UN` to survey `UBAR` (4.25%) in
FY2026 history and every forecast year. `presim_block.R:120` reads history
`UN` into `UN_lag`; lines 36–38 use the current and lagged natural rates in
potential growth. The typed Q1 construction keeps its frozen config and
does not use this Q3 calibration switch.

Under the Q3 config's `labor_force: derived`, the labor-force increment is
zero with either natural rate, so the switch leaves every forced path, xgap
included, unchanged. It moves potential growth through the natural-rate
ratio described below, and so the RGDP10 window mean. Under `solve`, the
solver reads the selected natural-rate path, so changing that path also
changes the increment and the constructed output gap, while U, PI, RF, MPE10,
and TP remain unchanged and holding the previous increment reproduces the
previous xgap path.

At the old labor-force increment, a separate product calculation predicts the
FY2035 potential-output ratio after switching to constant UBAR as
`(1 - UN_2026_CBO/100)/(1 - UN_2035_CBO/100)`.
The CBO path's 4.40% and 4.20% endpoints give `0.956/0.958 = 0.9979123173`,
because the growth equation telescopes over the natural-rate ratios.
The model's fixed-increment run gives the same ratio. Under `solve`, the
diagnostics also report the SPF run held at the CBO run's increment; that run
is a diagnostic, not a packaged baseline.

| FY2026 level | Calibration | Outside anchor | Ratio |
|---|---|---|---|
| Net interest, billions current dollars | 1,051.75396931111 | MTS function 900, 1,051.75396931111 | 1 |
| Debt held by public, billions current dollars | 32,425.0125463906 | Treasury September 30, 32,425.0125463906 | 1 |

These level comparisons are anchoring identities. Q1 typed parity is an
independent benchmark; the round trip is an accounting identity. No check
is normalized to match a benchmark. Under `labor_force: derived` the N1
check requires every forced path, xgap included, to be unchanged; under
`solve` it isolates the increment's effect on xgap instead.

### Scenario baseline package

`build_spf_baseline_package(result, output_dir)` in `R/spf_baseline_package.R`
returns `baseline_exog`, `baseline_resid`, and `hist_data` for `run_scenario()`.
Its CSVs contain FY2027–2036 exogenous paths and residuals plus the complete
history ending in FY2026. `package_provenance.csv` records a rule and source
for every exogenous column. A scenario's new deltas are deviations from these
PGPF paths, with spending feedback accumulated from zero in FY2027.

The package folds the calibration's user additions and their dependent
channels into the exogenous paths before recalibrating residuals. In the
table, `original` means the calibration's exogenous inputs before user deltas,
`t` is the forecast-period index, and `GR_LR` is
`kappa_1*user_delta_lf + kappa_2*user_delta_prod`.

| Exogenous column | Folding rule | Computing model lines under `model/v1_8/` |
|---|---|---|
| `glqstar`, `glfstar` | Original plus productivity or labor-force delta | `user_deltas.R:59–60` |
| `rgfr_star` | Original plus revenue delta, zero in this calibration | `user_deltas.R:65` |
| `rgfop_star` | Original plus cumulative LF and productivity feedback and direct outlay delta | `user_deltas.R:78–92` |
| `rbudp_star` | Folded receipts share minus folded primary-outlay share | `user_deltas.R:100–108` |
| `pistar` | Original plus inflation-target delta | `user_deltas.R:123` |
| `UN` | Selected natural-rate path | `user_deltas.R:118` |
| `gstar` | Solved potential growth from folded labor, productivity, and natural-rate paths | `presim_block.R:36–38` |
| `RG_base` | Original plus `(1-delta_1)*min(1/(1-delta_1),t)*GR_LR` | `debt_proxy.R:43–64,100–109` |
| `rfstar` | Original plus the calibrated debt-proxy contribution, gradual growth contribution, and direct delta | `neutral_rate.R:39–70` |
| `rbar10` | Original plus the rfstar gap, term-premium gap, and `theta_sigma_ratio` times the primary-share gap | `neutral_rate.R:125–155` |

Other exogenous columns retain the calibrated inputs. `RG_base` preserves the
calibration's growth-adjusted CHI recursion. Both packaged debt proxies then
follow the calibration's user proxy; their former difference has already
entered folded `rfstar`. This prevents that contribution from disappearing
or entering twice. The history anchor is unchanged and both history proxies
must be equal. Unsupported primary-share overrides or a channel mismatch
stop by name.

`calibrate_residuals_v1_8()` reruns the same forcing specification on the
folded paths with zero user deltas. `baseline_resid.csv` is its residual
backout. The no-delta, unforced scenario has zero maximum difference from
the calibrated solution for every variable gate P1 compares. The package round trip
is 1.207220e-8 against 2e-8. `checks/reproduction_checks.csv` reports each
absolute and relative maximum for the in-memory package, and
`checks/csv_reproduction_checks.csv` repeats the comparison after reloading
the package CSVs and solving the full window. These are software regressions
and accounting checks; they do not establish an external economic benchmark
for the baseline. The incremental-equivalence test (P3) checks the folding
itself: a +0.1 productivity delta gives FY2036 increments of 0.0111 points
in RG, −13.57 billion in NI, and −2.20 points in debt/GDP on both paths, with
gaps of at most 1.6e-6.

### Interest-rate analyses and PGPF tables

`run_spf_rate_analysis(package, config, output_dir)` in `R/spf_rate_analysis.R` fixes
xgap, unemployment, and GDP-price inflation to baseline paths in each year.
Only RF, MPE10, and TP targets change. The February CBO comparison reads
FY2027–2035 from `data/baselines/cbo_2026_02/scenario_results_baseline.csv` and FY2036 from the existing
LTBO extension. The reported difference is SPF minus February CBO rates.
The sensitivity runs add or subtract 1 percentage point from RF and MPE10,
leaving TP unchanged, so R10 moves by the same amount.

`analysis/rate_analysis.csv` has one row per comparison (`spf_minus_feb_cbo`,
`plus_1pp`, `minus_1pp`) and measure (net interest, deficit, debt, debt/GDP,
and the effective rate RG), with FY2027–FY2036 across. The deficit row is the
positive deficit change, the negative of the model's balance change. The
`FY2027-2036 cumulative` column sums net interest and deficit only; it is
blank for debt, debt/GDP, and RG, whose FY2036 column is the end-of-window
change. SPF minus February CBO adds 48.050 billion to ten-year deficits. The
increase of 1 percentage point adds 3,166.767 billion; the decrease subtracts
2,991.830 billion.

The benchmark is CBO's April 2026 rule of thumb (publication 62257, *How
Changes in Economic Conditions Might Affect the Federal Budget: 2026 to
2036*, page 1). With all interest rates 0.1 percentage point higher each year
and other variables unchanged, deficits are 379 billion larger over
FY2027–2036 and 60 billion larger in 2036. Scaled linearly by ten to the
1-point shift, those are about 3,790 billion and 600 billion. BLSMM's
`plus_1pp` run gives 0.84 times the scaled cumulative amount and 0.995 times
the scaled 2036 amount, inside the half-to-double screen. The cumulative
shortfall reflects the gradual pass-through to the effective rate on debt,
which rises 0.167 points in FY2027 and 0.838494 points by FY2036; a separate
rate recurrence confirms that path, and the debt-service recursion reproduces
the fiscal amounts. CBO's September 24, 2026 letter to Senator Merkley
(publication 62758) is not comparable, because its average rate on debt rises
gradually until it is 1 point higher and its estimate includes macroeconomic
effects. The CBO figures and citation are in the `rate_benchmark` section of
`config/spf_2026q3.yaml`; `analysis/rate_analysis_notes.csv` reports them,
the scaling, and the ratios computed from the run. No adjustment or
acceptance gate is tied to CBO's amounts.

`build_pgpf_tables(result, package, output_dir)` in `R/pgpf_tables.R` writes
`pgpf_concept_table.csv` and `pgpf_baseline_data.xlsx`. The CSV has one row
per concept and unit, with columns `concept`, `unit`, `FY2026 actual`,
`FY2027` through `FY2036`, `status`, and `note`. Rows follow PGPF's outline:
budget concepts in billions and percent of GDP, a running cumulative deficit
from FY2027 whose FY2036 value is the ten-year total, then economic concepts,
then each not-modeled concept once with its reason. The derived bill rate and
CPI-U rows have status `derived`. The workbook's sheets are Budget, Economy,
Not modeled, and Notes. Dollar cells show no decimals and percentages two;
the header row and the concept and unit columns are frozen. The Notes sheet
reads the data cutoff, vintages, sources, bill spread, UBAR, and inflation
anchor from the config and the run. All modeled values are finite. Fiscal amounts use billions of current dollars and percent
of GDP. Positive total and primary deficits are negative BUD and BUDP.
Net interest uses Treasury function 900, not the MBR agency-interest line.

FY2026 values use staged actuals and explicitly derived history quantities.
The historical bill rate is the observed actual; forecast bills are RF less
the configured spread. PCE inflation is growth of four-quarter fiscal-year
mean levels. Productivity is the NFB output-per-hour path used by construction,
before the GDP-per-worker wedge. Forecast CPI is labelled derived and uses
the same `spf_cpi_line()` as `q3_cpi_derived.csv`. The FY2026 CPI-U actual
comes from the config's `cpi_actual` block, described below, which the Q4
config has. Under a config without the block, such as Q3, the FY2026 CPI-U
cell is blank with an explicit reason, and no forecast or fixed wedge
replaces the missing actual.
Disaggregated revenues and spending, gross debt, and the requested demographic
concepts have explicit `not modeled` rows. The cumulative deficit excludes
FY2026 and sums FY2027–2036 only.

To build all outputs, run `R/pgpf_tables.R` from the repository root with
three explicit arguments: the config (`config/spf_2026q4.yaml` for the default
baseline), the calibration output directory, and the output directory for
the package, tables, and checks. `write_pgpf_outputs()` fills four
subdirectories of the latter:

| Folder | Files |
|---|---|
| `deliverable/` | `pgpf_baseline_data.xlsx`, `pgpf_concept_table.csv` |
| `analysis/` | `rate_analysis.csv`, `rate_analysis_notes.csv` |
| `package/` | `baseline_exog.csv`, `baseline_resid.csv`, `hist_data.csv`, `package_provenance.csv` |
| `checks/` | `reproduction_checks.csv`, `csv_reproduction_checks.csv`, `natural_rate_*.csv` |

The `natural_rate_*` files come from `R/spf_natural_rate_diagnostics.R`,
which recalibrates the same inputs with `natural_rate: cbo` and with the SPF
path held at the CBO run's labor-force increment, then reports SPF minus CBO
forced paths, residuals, and fiscal quantities; it stops if gate N1 or N2
fails. For example, after setting the two output-directory shell variables:

```sh
Rscript --vanilla calibration/R/pgpf_tables.R calibration/config/spf_2026q4.yaml "${calibration_output_dir:?}" "${output_dir:?}"
```

The calibration output directory receives the files listed under "Run and
outputs" below. Output file names keep the `q3_` prefix under every config
with a quarterly boundary, so under the Q4 config `q3_solution.csv` holds the
Q4 survey's solution.

`R/install_default_baseline.R` installs a built package as the repository's
default baseline. Its third argument is the baseline identifier (`spf_2026q4`
for the Q4 config):

```sh
Rscript --vanilla calibration/R/install_default_baseline.R "${output_dir:?}/package" "${calibration_output_dir:?}/q3_solution.csv" spf_2026q4
```

It writes the three default input files under `data/` and
`data/blsmm_v1_8_baseline_provenance.csv`, solves the baseline on them with no
deltas or forcing, stops unless that solve reproduces the calibrated solution
within the gate P1 tolerances, and then writes
`data/blsmm_v1_8_baseline_solution.csv` and the identifier to
`data/blsmm_v1_8_baseline_id.txt`. It does not touch
`data/baselines/cbo_2026_02/`.

`tests/calibration/test_spf_baseline_package.R` checks a three-period
no-delta scenario, full-window channel folding and incremental equivalence,
rate signs, CSV reloads, the effective-rate recurrence, fiscal accounting,
concept coverage, the wide tables, the CBO benchmark arithmetic, and the
four-folder layout. Tests use tracked inputs and create only temporary output
files.

`R/read_spf_medians.R` verifies both median workbooks before reading their saved
values. Annual UNEMP, TBILL, and TBOND medians cover CY2026–2029; PCE covers
CY2026–2028 and measures Q4/Q4 inflation. The Q3 and Q4 annual GDP growth
medians come from page 1 of each release. Ratios of median RGDP levels are reported
separately because they are not medians of growth. RGDP10 and PROD10 use the
explicitly configured Q1 survey. Q3 and Q4 UBAR use Q3; the typed Q1 convention uses
2025Q3 because UBAR is absent from 2026Q1.

Before the quarterly boundary is used, survey suffix 1 must fit the matching
quarter of the history year's actuals more closely than the adjacent
quarters. For the Q3 survey suffix 1 is CY2026 Q2, and both PCE and
unemployment are checked; for the Q4 survey it is CY2026 Q3, and PCE is
checked. FY2027 rates and unemployment average the survey suffixes that span
CY2026 Q4–2027 Q3, 3–6 for a third-quarter survey and 2–5 for a
fourth-quarter one. Real GDP and the PCE price index chain
quarterly annualized growth from the actual CY2026 Q3 level, then average the
four projected quarters relative to the FY2026 actual mean. Quarterly PGDP
growth supplies a separate boundary cross-check. From FY2028, detailed annual
observations other than PCE use `0.75*CY(t) + 0.25*CY(t-1)`.

The required `pce_fy_conversion` switch accepts `typed` and `quarterly_levels`.
Q1 uses `typed`, which retains the workbook's 0.75/0.25 weighting of annual
PCE medians and its direct fiscal-year tail. Q3 uses `quarterly_levels`.
The actual CY2026 Q3 PCE index and actual Q1–Q3 growth summaries reconstruct
CY2025 Q4–2026 Q3 levels; their mean must match the pinned FY2026 actual mean
within 1e-12. PCE3–PCE6 chain CY2026 Q4–2027 Q3 from that last actual level.
CY2027 Q4 closes the CY2027 Q4/Q4 median without changing those four quarters.
CY2028 and each later year grow at a constant quarterly rate to meet the
year's Q4 endpoint relative to the preceding Q4. FY inflation is the percent
change in the mean of Q4 of the preceding year through Q3 of the named year.
The historical PCE-to-PGDP wedge phases out on these fiscal-year rates.

In `quarterly_levels` mode the tail generates calendar-year Q4/Q4 rates
`asymptote + amplitude*exp(-decay*(CY-2028))` from CY2029. The index origin is
`tail.pce_index_origin`, so CY2029 has index 1. S64 uses the resulting FY2029–2035
rates for its two mean penalties and the FY2028-to-FY2029 transition penalty;
the long-run and back-end-average targets retain their existing definitions.
Three unbounded multistart fits check identification. When objectives coincide
within 1e-10 with different parameters, decay uses stored Q1 R66. At fixed
decay an unbounded numerical amplitude fit minimizes the fiscal-year S64,
which is nonlinear because levels compound. Optimizer coordinate scales
avoid a degenerate simplex without changing starts or convergence tolerances.
The path extends through one calendar year beyond the latest forced year,
diagnostic year, ten-year forward horizon, or tail-average year.

| Construction switch | Rule |
|---|---|
| `output_gap` | After the last survey FY L, `xgap(t) = xgap(L)*r^((t-L)/n)`. The LTBO config supplies n and r. |
| `labor_force` | A constant increment is added to CBO potential labor-force growth in every forecast year (row 49 = row 48 + increment, the workbook's R48). `typed` reads `parameters.lf_increment`; `derived` sets it to zero. Q3 uses `derived` and reports mean real growth against RGDP10; `solve` finds the increment at which that mean equals RGDP10. Both are described below. |
| `productivity` | Q3 uses `decay_spf`; `decay` is retained. Both are described below. `derived` solves a linear plateau so the forecast-window mean of NFB productivity growth equals PROD10. `typed` uses the configured plateau. Both plateau modes require `tail.productivity_plateau_year` equal to the history year plus four, with three intermediate years weighted 3/4, 1/2, and 1/4 on history growth. |
| `pce_tail` | PCE05YF05 sets the asymptote. Three unbounded fits minimize S64 with different starts. If objectives differ by at most 1e-10 while parameters differ, fix decay at the stored Q1 R66 convention and fit amplitude. The typed conversion has a quadratic closed form; quarterly levels require numerical minimization. The fit uses first-tail-year addition and decay as equivalent numerical coordinates. |
| `inflation_anchor` | Survey PCE05YF05 less the canonical inflation anchor, by year. |
| `potential_anchor` | History gap is `-(actual U_H - survey UBAR)/constants.okun`; real potential is actual history-year real GDP divided by `1+xgap_H/100`. Each survey year F through L then sets `xgap(y) = 100*((1+xgap(y-1)/100)*(1+r52(y)/100)/(1+r51(y)/100) - 1)`, so model real growth under `GDP = GDPstar*(1+xgap/100)` equals SPF growth r52 = r41 from the first forecast year; the Okun gap r45 is diagnostic in those years. Q1 uses canonical FY2025 U; Q3 uses extracted FY2026 U. Typed mode retains the workbook rule: first-year gap r45, additive steps through L, and backward-step C50. |

Survey provenance includes `reference_period`, `basis`, `survey_date`, and
`source_note` for both survey records. Suffix 1 denotes the quarter before the
survey, 2 the survey quarter, and 3–6 the next four quarters. A–D denote the
survey calendar year through three years later. Annual PCE is Q4/Q4 growth;
annual RGDP is a level, and quarterly RGDP, PGDP, and PCE are annualized q/q
growth. UNEMP, TBILL, and TBOND are period-average levels in percent.
Long-run horizons follow the releases' printed tables. Q1 page 19 supplies
RGDP10, PROD10, BILL10, and BOND10 for CY2026–2035. Page 18 of the Q1 and Q3
releases and page 17 of the Q4 release supply PCE10 (2026–2035), PCE5YR
(2026–2030), and PCE05YF05 (2031–2035).
Q3 page 7 supplies long-run UBAR, including the Q1 convention's 2025Q3 value.
Q1 page 8 documents the March 2 response deadline; Q3 page 10 says all responses
arrived by August 11; Q4 page 9 says responses were received on or before
November 11. The 2025Q3 deadline is unavailable in the supplied
releases and is recorded explicitly as unavailable. Source notes identify
the Philadelphia Fed file, sheet, and column, with PDF pages for long-run inputs.
Each config's `survey_metadata` records the quarter, response deadline or its
unavailability, release page, and long-run variable citations by survey ID.
Missing metadata or a missing long-run citation stops with the survey and
variable named; there is no citation default for another survey.

The unemployment tail is linear to UBAR at its configured endpoint. The real
GDP growth tail retains the workbook's back-end-average rule using the
CY2026–2035 question window and extends that line through FY2036. After the
survey's last rate year L (CY2029), the bill and bond rates follow
`rules.rate_tail`, described below, including in the years required for
forward averages. Funds equal bills plus the configured 0.21 percentage
point spread. MPE10 averages funds from t+1 through t+10; TP is R10 less MPE10.
The typed Q1 configuration retains the workbook's linear rate tails.

### Post-survey rate path (`rules.rate_tail`)

`rules.rate_tail` is required under the quarterly boundary and stops the
config load if set under another boundary. It accepts two values.

- `hold` (Q3) keeps the survey's CY2029 bill and 10-year rates in every
  later year.
- `converge_neutral` (Q4 and the spring reference) blends the funds rate
  from the held level toward BLSMM's neutral nominal rate, exogenous `rfstar` plus the calibration's
  inflation anchor (PCE05YF05 under `inflation_anchor: derived`). In fiscal
  year L+j the funds rate is `(1-w)*held + w*neutral(L+j)` with
  `w = min(j/parameters.rate_convergence_years, 1)`; the bill rate is the
  funds rate less `funds_bill_spread`. With `rate_convergence_years: 4` the
  funds rate reaches the neutral rate in FY2033 and follows it after. Because
  `rfstar` rises through the κ ramp, the path is not a straight line. The
  10-year yield stays held, MPE10 follows the funds-rate path, and TP is R10
  less MPE10. `rate_convergence_years` must be a positive whole number.

`tests/calibration/test_spf_rate_tail.R` checks both rules against the Q4
inputs.

### First-year GDP prices (`rules.pgdp_first_year`)

`rules.pgdp_first_year` is also required under the quarterly boundary. It sets
GDP-price inflation (construction row 65) in the first forecast year.

- `pce_wedge` (Q3) carries the history year's PCE-minus-PGDP inflation gap
  into the first `constants.interpolation_years` forecast years with
  `constants.wedge_weights`.
- `spf_quarterly` (Q4 and the spring reference) sets the first forecast year
  to SPF's own GDP price index forecast, `pgdp_boundary_crosscheck`, which
  chains quarterly GDP price levels from the last actual quarter with the
  survey's quarterly growth medians and takes the percent change of their
  fiscal-year mean over the history-year mean. It
  then carries that year's PCE-minus-PGDP gap into the following
  `interpolation_years` years with the same weights. The survey's GDP price
  horizon covers only the first forecast year, so later years use the wedge.

`tests/calibration/test_spf_pgdp_first_year.R` checks both rules.

`fit_spf_parameters()` retains the typed workbook objective comparisons. They
start at the stored point and do not demonstrate parameter identification.
`spf_q1_attribution()` compares a public-input derived Q1 construction with
all golden forced paths and user deltas. A sequential bridge first replaces rounded inputs with public medians, then changes each rule switch and records which rule moves each output. It also reports the history-gap change separately.

## FY2026 history and staged actuals

`R/extract_fy2026_actuals.R` verifies the staged source hashes, extracts actuals,
and writes `inputs/fy2026_actuals.csv`. Its required `project_root` argument names the parent of the canonical clone. Private manifest paths are relative to that clone; extraction strips the first `../` and resolves the remainder against `project_root`, checking each source hash. Normal runs and tests verify and read only the saved extraction, configs, goldens, and pinned public workbooks. The Q3 and Q4 config boundary summaries pin the actual 2026Q3 levels (real GDP, PCE and GDP price indexes, nominal GDP), prior-calendar GDP mean, and quarterly suffix diagnostics; private re-extraction verifies these against the original series. Release PDFs appear only as config comments and manifest citations.

`R/extract_fy2025_history_actuals.R` writes the two FY2024–2025 history files
that `config/spf_2026q1_fall_rules.yaml` and `R/whats_changed.R` read, in the
schema of `fy2026_actuals.csv`. `inputs/fy2025_actuals_spring.csv` is the
spring 2026 vintage. Its quarterly BEA and BLS series come from the spring
construction workbook, where they were retrieved through Haver Analytics, and
its fiscal-year levels from `data/baselines/cbo_2026_02/blsmm_v1_8_historical.csv`.
`inputs/fy2025_actuals_current.csv` is the November 2026 vintage from the
same staged sources as `fy2026_actuals.csv`. `R/extract_fy2026_cpi_actual.R`
writes `inputs/fy2026_cpi_actual.csv`, described under "FY2026 CPI-U actual"
below. Each extraction recomputes from the hash-verified sources and stops if
the stored file differs.

| Source | History use |
|---|---|
| BEA NIPA, BLS, Federal Reserve Board H.15, and Treasury series retrieved through Haver Analytics, staged November 5 | BEA quarterly real GDP and GDP and PCE chain price indexes; BLS Productivity and Costs nonfarm business output per hour and total economy and armed forces employment; the BLS monthly unemployment rate; H.15 monthly federal funds, 10-year Treasury, and 3-month bill rates; Treasury fiscal-year-to-date interest on the public debt. FY means use four quarters or twelve months. Unemployment uses eleven published months because October 2025 is absent; any other missing month stops. Gross interest is reported only. |
| BEA 2026Q3 advance GDP.csv | FY nominal GDP, mean of quarterly SAAR levels. The 2026Q3 level anchors the nominal GDP cross-check only. |
| Treasury Debt to the Penny | End-of-September publicly held debt for FY2025 and FY2026, converted from dollars to billions. |
| CBO September 2026 Monthly Budget Review | Receipts 5,403, outlays 7,396, and deficit 1,993 billion dollars; text lines 23–25. The agency line "Net Interest on the Public Debt", 1,143 billion, is retained as `mbr_agency_net_interest_reported`. It is a different concept from function 900 and does not set NI. |
| Treasury September 2026 Monthly Treasury Statement, Table 9 | Function-900 net interest is 1,051.75396931111 billion in FY2026 and 970.35888699432 billion in FY2025. FY2026 outlays 7,395.79998331323 and receipts 5,403.32675896081 reconcile with the rounded MBR totals within 0.5 billion. Treasury totals are reconciliation values only. |
| CBO February 2026 Budget Projections, Table 1-1 | Published FY2025 net interest of 969.938 billion independently checks Treasury within 0.5 billion. The dollar section also supplies the FY2027–2036 customs allocation weights. |
| BLS CPI-U, all items, seasonally adjusted (FRED series CPIAUCSL), retrieved November 20 | Fiscal-year mean index levels for FY2025 and FY2026, Q4 config only. October 2025 was not published and is the geometric mean of September and November 2025. |

`R/spf_history_row.R` starts with the canonical FY2026 solution and replaces
actuals and dependent fields. It calculates the effective debt rate from net
interest from MTS Table 9 over average Treasury debt, the primary balance from BUD + NI, real
potential from the constructed history gap, and actual-price nominal potential
from real potential times PGDP/100. It scales LQstar with the real-potential
re-anchor while keeping the canonical labor-force level. The natural-rate
switch sets history UN as described above. The model
accumulates GDPstar, LQstar, and CEstar separately, so their canonical scale
relationship is preserved.

At the history anchor, `GDP$star2 = GDP$star` and both debt proxies equal
`100*D/GDP$`, following the canonical FY2025 row. The target-deflator tracker
then accumulates from that anchor in `model/v1_8/presim_block.R:73–86`.
History MPE10 is the forward average of the next ten years' funds rates,
excluding the history year's actual RF, as in workbook row 93. Actual RF
initializes the structural rate equations. The field table records each rule.
FY2026 NI is 1,051.75396931111 billion, BUDP is -941.24603068889 billion,
RG is 3.35472840694%, and rbudp_star is -2.91817846225% of nominal potential.

The solver reads seven years of distributed lags for R10, PIE, rbar10, and
rbudp_star through `build_lag_vector_8` in `model/v1_8/solver.R:30–55`.
Its loop is `for (i in 1:7)` and its history lookup is
`hist_year <- sim_results$year[1] - 1 + lag_period` (lines 36 and 45).
A FY2027 start therefore reads FY2020–FY2026. FY2025 R10 uses its staged
Treasury-yield mean; PIE, rbar10, and rbudp_star retain their canonical values.
FY2025 debt supplies the FY2026 net-interest identity. `prior_year_reads.csv`
records the preceding year's fields; earlier distributed lags remain canonical.
Treasury debt changes and the MBR deficit need not coincide because the debt
stock includes financing adjustments outside the reported deficit.

## Run and outputs

From the repository root, supply the output directory as the first argument
of this shell example, which runs the calibration for the default baseline's
config. Any other config runs the same way. The solve needs no private source
access.

```sh
export TMPDIR=/tmp UV_CACHE_DIR=/tmp/uv-cache
output_dir=${1:?Supply an output directory}
timeout 300 Rscript --vanilla calibration/R/spf_history_row.R calibration/config/spf_2026q4.yaml "$output_dir"
```

Re-extracting the staged actuals reads source files that are not distributed
with the repository, some of them licensed. With those files in place,
supply their project folder as the first argument of this shell example.

```sh
export TMPDIR=/tmp UV_CACHE_DIR=/tmp/uv-cache
project_root=${1:?Supply the parent of the canonical clone}
timeout 300 Rscript --vanilla calibration/R/extract_fy2026_actuals.R calibration/config/spf_2026q4.yaml "$project_root"
timeout 300 Rscript --vanilla calibration/R/extract_fy2026_cpi_actual.R calibration/config/spf_2026q4.yaml "$project_root"
timeout 300 Rscript --vanilla calibration/R/extract_fy2025_history_actuals.R calibration/config/spf_2026q1_fall_rules.yaml "$project_root"
```

`run_spf_calibration()` extends exogenous inputs and residuals with
`build_ltbo_calibration_inputs(end_year=2036)`. FY2026–2035 exogenous values
must equal the canonical input exactly; FY2036 residuals start at zero. It
forces xgap, U, PI, RF, MPE10, and TP in every projected year, leaves RG and PIE
structural, and stops on nonconvergence. The final calibration also stops on
a round-trip error of 2e-8 or more or on an unforced path that misses its
forced target by 2e-8 or more. Under `labor_force: solve`, trials inside the
labor-force solve stop only on nonconvergence and record both errors in
`q3_lf_solve_trials.csv`.

| Output in the requested output directory | Contents |
|---|---|
| `q3_solution.csv` | All unforced-rerun solution columns for FY2027–2036. |
| `q3_lf_solve_trials.csv` | Written under `labor_force: solve` only. Each labor-force solve trial: increment, mean growth less RGDP10, maximum round-trip error, and maximum unforced miss of a forced path. Reported only; the gates apply to the solve at the root. |
| `q3_forced_paths.csv`, `q3_user_deltas.csv`, `q3_residuals.csv` | Calibration targets, user additions, and backed-out residuals. |
| `fy2026_history_row.csv`, `prior_year_reads.csv` | Every history field with value, rule, and source; preceding-year read status. |
| `q1_survey_inputs.csv`, `q3_survey_inputs.csv` | Median observations with workbook, survey, sheet, cell, reference period, basis, survey response date, and source note. Both are written by `run_spf_calibration()`. |
| `q3_pce_parameters.csv` | Final asymptote, amplitude, and decay for the typed conversion (`before`) and configured conversion (`after`). |
| `q1_pce_trials.csv`, `q3_pce_trials.csv` | Identification trials from distinct optimizer starts, not final parameters. |
| `q1_attribution.csv`, `q3_construction.csv` | Q1 derived-versus-typed attribution and all Q3 construction rows. |
| `annual_level_growth.csv`, `suffix_alignment.csv`, `summary.csv` | Published versus level-implied annual GDP growth, quarterly suffix diagnostics, and calibration summary metrics. |
| `q3_pce_quarterly_path.csv` | Quarter, PCE price level (2017=100), annualized q/q growth (percent), and source: actual, SPF quarterly, SPF annual Q4/Q4, or tail. The first growth value is absent because the preceding actual quarter is outside the path. Written for `quarterly_levels`. |
| `q3_potential_split.csv` | CBO and SPF real and nominal potential, their ratio, the constant history re-anchor factor, and the remaining behavioral factor. |
| `q3_fiscal_shares.csv`, `q3_tariff_adjustment.csv` | CBO and SPF exogenous fiscal shares; customs duties, annual tariff adjustment in billions and percent of CBO nominal GDP, and the receipts-share reduction in percentage points of nominal potential. |
| `effect_fiscal_rule_effects.csv`, `effect_fiscal_rule_cumulative.csv`, `effect_fiscal_rule_residual_changes.csv` | Fiscal-rule comparison. Before is `current_block`; after is `R4_O1`. Tariffs are disabled in both runs. Annual solved flows, cumulative primary balance and deficit, and residual changes retain the before/after column conventions. |
| `effect_tariff_effects.csv`, `effect_tariff_cumulative.csv`, `effect_tariff_residual_changes.csv` | Tariff comparison under `R4_O1`. Before has tariffs disabled; after has tariffs enabled. Columns match the fiscal-rule comparison. |
| `q3_cpi_derived.csv` | Derived FY2027–2036 CPI inflation: `year`, `pce_fy` (construction row 64), `cpi_pce_gap`, `cpi_fy = pce_fy + cpi_pce_gap`, and `gap_source` naming the survey columns and weights. Reported only. |
| `q3_ngdp_crosscheck.csv` | SPF nominal GDP growth against the solved nominal GDP for FY2027 and CY2027: levels, base levels, growth, `difference_pp` (model less SPF), and both methods. Reported only; no gate or tolerance. |
| `effect_fiscal_rule_psi_difference.csv`, `effect_fiscal_rule_static_comparison.csv`, `effect_tariff_psi_difference.csv`, `effect_tariff_static_comparison.csv` | Accounting diagnostics for each comparison's after run. Psi differences compare model outlays with dividing the entire outlay share by q; static comparisons reconcile that difference and include before/after net interest. |

When tariffs are enabled, the output workflow solves both comparison runs,
writes and lists these effect files, then removes obsolete effect CSVs whose
names begin with `step4c_`. All comparisons use the same history and forced
paths. With tariffs disabled, `q3_tariff_adjustment.csv` retains the same
columns and customs observations, with zero allocation, zero adjustment as
a percent of CBO GDP, and zero receipts-share reduction. Reading customs
requires the allocation source, sheet, and label even when tariffs are disabled.

The potential comparison uses canonical CBO-centered model potential through
FY2035. FY2036 extends potential with the LTBO builder's deterministic model
inputs and compounds its FY GDP-price inflation onto the canonical deflator.
The nominal columns use each path's actual-price deflator.

### Derived CPI line and nominal GDP cross-check

BLSMM has no CPI. `spf_cpi_line()` adds an SPF CPI-minus-PCE gap to the
construction's fiscal-year PCE inflation. Calendar-year gaps come from the
survey: CPIA–CPIC less PCEA–PCEC (Q4/Q4) for CY2026–2028, CPI5YR less PCE5YR
for CY2029–2030, and CPI05YF05 less PCE05YF05 from CY2031, held for CY2036
beyond its 2031–2035 horizon. FY y takes 10/16 of the CY y-1 gap and 6/16 of
the CY y gap (`spf_fy_weights_q4q4()`). These are the weights the
quarterly-levels PCE conversion places on calendar-year Q4/Q4 rates spread
evenly over their quarters, exact in log growth. Applied to the PCE path's own
calendar-year rates, they reproduce row 64 within 3e-5 percentage point in
FY2029–2033. CPI and its long-run medians are recorded in `q3_survey_inputs.csv`
(release p. 9 for annual CPI, p. 18 for CPI5YR and CPI05YF05).

`spf_ngdp_crosscheck()` compares SPF nominal GDP (sheet NGDP) with solved
`GDP$`. FY2027 applies SPF's NGDP3–NGDP6 levels relative to NGDP2 (its 2026Q3
estimate) to the BEA 2026Q3 advance level, averages 2026Q4–2027Q3, and takes
growth over the FY2026 actual; the model side is FY2027 `GDP$` over the same
actual. CY2027 compares NGDPB/NGDPA with a model calendar-year level
approximated as `fy_weight` times FY y plus `1 - fy_weight` times FY y+1, the
calendar year's three quarters in FY y and its fourth quarter in FY y+1.
Neither output enters the calibration; the test suite perturbs every CPI and
nominal GDP input and requires an identical solution.

### FY2026 CPI-U actual (`cpi_actual`)

The optional `cpi_actual` block supplies the history-year CPI-U row of the
PGPF concept table and does not enter the solve. Its fields are listed below.

- `file`, the extracted CSV (`inputs/fy2026_cpi_actual.csv`).
- `source`, the manifest id of the pinned monthly series (`fy_actuals_cpiu`,
  BLS CPI-U retrieved through FRED as CPIAUCSL).
- `extracted_source`, the manifest id that pins the extracted CSV.
- `interpolated_months`, months that BLS did not publish (`2025-Oct`).
- `unit`, the index unit written to the CSV.

`R/extract_fy2026_cpi_actual.R` averages the twelve monthly index values of
each of the history year and the year before it. Each listed month must be
missing from the source and takes the geometric mean of its two neighbouring
months, BEA's treatment of October 2025 PCE prices; any other missing month
stops the extraction. The CSV records each year's rule. `R/pgpf_tables.R`
reads the CSV after checking its path against the manifest and reports the
growth of the fiscal-year mean as the FY2026 CPI-U actual, 3.178 percent in
the Q4 build. `tests/calibration/test_fy_cpi_actual.R` checks the
interpolation, the stops, and the pinned Q4 extraction.

### What changed since spring (`R/whats_changed.R`)

`R/whats_changed.R` attributes the difference between the spring reference S
(`config/spf_2026q1_fall_rules.yaml`) and the fall baseline F
(`config/spf_2026q4.yaml`) to five swap units, listed below.

- D, data since spring: history revisions and the FY2026 outcome. Spring
  uses spring-vintage history through FY2025 with FY2026 a forecast year from
  the Q1 survey; fall uses the current history with FY2026 actuals as the
  history row.
- T, the tariff revenue loss (`tariff_adjustment.enabled`).
- G, the growth and unemployment outlook, with the NAIRU, RGDP10, PROD10, and
  annual growth medians.
- P, the inflation outlook, with the long-run inflation medians.
- R, the rate outlook: the bill and 10-year rows of the survey's own
  construction, extended after CY2029 by the post-2029 rate rule that S and
  F share (`rate_tail: converge_neutral`, `rate_convergence_years: 4`).

A state is a five-character code such as `10111` (1 = fall) in the order D T
G P R. `wc_context()` loads both configs, checks that they agree in every rule
and parameter and in the other keys the units do not cover, and builds S and
F. `wc_build_state()` builds any state
through `spf_calibrate()`, replacing the G, P, and R survey-derived paths from
FY2027 on with the other survey's through `construct_spf()`'s
`survey_overrides`. The reported attribution uses three blocks, E (D, G, and P
together), T, and R, over the eight states in which D, G, and P switch
together, with sequential (`wc_sequential()`) and Shapley (`wc_shapley()`)
decompositions. The file also provides a check that every primitive input
that differs between states is assigned to a unit or to the settings common to every state (`wc_w3()`), a check
that an overridden survey read cannot reach the solve
(`wc_dead_read_check()`), the tariff allocation in dollars, a FY2026 debt/GDP
split by level accounting, a productivity-start diagnostic, rate
counterfactual runs on F's economy, and a comparison with the frozen Q1
Excel solution. It has no command-line entry point.
`tests/calibration/test_whats_changed_endpoints.R` checks that the all-fall and
all-spring states reproduce F and S, block swaps, the input assignment, the
survey-read check, and the productivity-start diagnostic.

## Fiscal shares

The required top-level `fiscal_rule` switch accepts `current_block` or `R4_O1`.
Q1 uses `current_block`, which passes CBO shares through unchanged. Q3 and Q4 use
`R4_O1` for forecast years only. `validate_spf_config()` validates this switch
and the required `tariff_adjustment.enabled` boolean at config load, rather
than repeating the fiscal-switch check at every construction-rule lookup.
A missing or unknown switch stops both config loading and direct calls to
`apply_spf_fiscal_rule()`. Enabled tariffs require R4_O1,
the total and its citation, the fiscal-year window, and the allocation source,
sheet, row label, and units. Q1 has tariffs disabled.
Shares are percent of nominal potential GDP and dollar flows are billions of
current dollars, for the US federal budget by fiscal year.

With `R4_O1`, receipts use
`(rgfr_star_CBO - 100*a/GDP$star_CBO) * (1+xgap_SPF/100)/(1+xgap_CBO/100)`.
The tariff adjustment is `a(t) = 700*customs(t)/sum(customs(2027:2036))`, in
billions of current dollars. CBO publication 62704, August 20, 2026, page 1,
reports the 700 billion increase in primary deficits relative to February
over FY2027–2036. The calibration allocates that total as a receipts reduction using
the February 2026 Budget Projections, Table 1-1, "Customs duties" in the
"In billions of dollars" section. The pinned public workbook is read by label
and year. The tests independently check that its FY2027 and FY2036 values
equal 421.103 and 402.356 within 1e-6 absolute; production allocation uses
the configured source and forecast years. Annual adjustments range from
66.355913 to 73.659042 billion.
The CBO nominal-potential denominator uses canonical model potential through
FY2035 and the same LTBO extension as the potential split for FY2036. Thus
solved receipts divided by nominal GDP equal `(CBO receipts - a)/CBO GDP$`.
FY2026 receives no tariff adjustment, and debt service follows from the model.
With tariffs disabled, a is zero and receipts follow the unadjusted R4 formula.
The SPF gap is the forced
path. CBO gaps come from `data/baselines/cbo_2026_02/scenario_results_baseline.csv` in overlap years and
the pinned detailed economic workbook's fiscal-year output-gap series in the
extension year. Primary outlays use `rgfop_star_CBO/q`, where q is the constant
history-year SPF/CBO real-potential ratio. The builder computes q directly
from the FY2026 history row and canonical FY2026 real potential before
residual calibration, then solves once with the adjusted exogenous shares. It sets
`rbudp_star = rgfr_star - rgfop_star` before passing those shares to the model.
The CBO source paths, history actuals, forcing, user deltas, and calibration
settings are unchanged.

The model adds `LF_fb + PROD_fb` (psi feedback) to the adjusted outlay share.
Psi is therefore not divided by q. Against a static rule that divides the
entire outlay share by q, the difference is `psi*(1-1/q)` percentage points
of nominal potential.

The re-level changes the primary-balance share of potential read by the
output-gap equation (`model/v1_8/equations.R:52`). Because the output gap is
forced, the backed-out `epsxgap` absorbs that change. Fiscal-rule comparison
outputs compare `current_block` with `R4_O1`, with tariffs disabled in both.
Separate tariff-effect outputs compare `R4_O1` with tariffs disabled and enabled.
Whether demand transmission should read the pre-re-level share is decided
with the cyclical fiscal extension. Invariance of demand transmission under
a change in potential's definition remains unestablished.

`q3_fiscal_shares.csv` reports year, CBO and adjusted SPF shares for receipts,
primary outlays and primary balance, q, and both output gaps. These SPF shares
are exogenous inputs before the model adds psi. `q3_solution.csv` reports the
shares after feedback. No model code, canonical data, or goldens change.

The expected accounting effect is lower primary outlays from removing the
positive definitional factor, with receipts moving according to the two gap
paths and the tariff reduction. The static reference before tariffs, a separate spreadsheet calculation that
is not distributed with the repository, puts the cumulative FY2027–2036 R4 + O1
primary balance at approximately -7,362 billion dollars.
Its full-share division by q differs from the model's treatment of psi;
the tariff adjustment reduces the primary balance further, and interest and
debt feedback also affect the solved deficit. This comparison
is reported, not an acceptance target.

The two-run invariance test constructs `current_block` and `R4_O1` from
tracked inputs. Forced paths, forcing specifications, user deltas, history,
and every non-fiscal exogenous column must be identical. Passing canonical
CBO shares through under `current_block` and applying the R4 and O1 formulas
are construction identities. The Q1 parity tests provide the prior-release
regression against repository goldens.

## Rules and checks

Q3 and Q4 use `labor_force: derived`, under which labor-force growth is
CBO's potential labor-force growth with no increment, and SPF's ten-year real
GDP growth is a check rather than a target. RGDP10 is a 2026Q1 survey value
whose window is CY2026–2035, so enforcing it on a later survey would push
any upward revision to the survey's near-term forecasts into the outyears.
Mean real GDP growth over FY2026–2035 is written to `summary.csv`
(`q3_rgdp10_window_growth_forced`, `_unforced`, and `q3_rgdp10_target`).
FY2026 enters as the actual growth of FY mean real GDP (row 41); FY2027–2035
are the model's forced-solution growth rates, which do not depend on the
fiscal rule or tariff switches. The window is `tail.lf_solve_first_year`
(the history year) through `tail.lf_solve_end_year` and spans
`constants.term_horizon` years.

The retained `solve` rule treats the increment as SPF's implied labor input
above CBO's potential labor force. `uniroot` finds the constant increment at
which the same window mean equals RGDP10 (2.1 percent, release p. 19). The
search bracket is `parameters.lf_increment_bracket`, −1 to 1 percentage point;
the solve stops with `lf_increment_no_root` if the difference has the same
sign at both ends. Each trial reruns construction and residual calibration
and records its round-trip error without stopping on it. The solved value is
returned as `derived$lf_increment`. `solve` is tested only with
`productivity: decay`; with `decay_spf` on the Q3 inputs its final calibration
stops on the 2e-8 round-trip gate (2.07e-8). Under either rule, the user addition to
CBO labor-force growth carries the increment into potential, LF_fb, and the O1
outlay share.

Both decay rules set annual nonfarm-business productivity growth to
`g(t) = g_LR + (g_H - g_LR)*exp(-lambda*(t-H))`. The history endpoint g_H is
the percent change in the pinned BLS NFB productivity index between FY2025
and FY2026 means in `inputs/fy2026_actuals.csv`.

Q3 and Q4 use `productivity: decay_spf`. The long-run endpoint
g_LR is SPF 2026Q1's PROD10, 1.8 percent (release p. 19), and lambda is
`log(2)/parameters.productivity_half_life`. The half-life is typed at
1.7560479346873765 years (lambda 0.394719965707168), the value the `decay`
rule solves for the Q3 inputs. With g_H = 2.39418101620155 percent, mean
growth over FY2027–2036 is about 1.92 percent; PROD10 is the endpoint, not
the mean. The rule stops by name if the half-life is missing, nonpositive, or
nonfinite.

The retained `decay` rule takes g_LR from CBO's published 2031–2035 average
NFB productivity growth, 1.649 percent (construction workbook C30), stored as
`parameters.productivity_long_run`, and solves lambda as below. Under both
rules, rows 57 and 59 convert NFB productivity with CBO's wedge: CBO's
GDP-per-employed-worker growth is 1.33 percent (C29), stored as
`parameters.productivity_gdp_per_employed_long_run`; validation requires the
configured wedge to equal C29 minus C30, −0.319 percentage points.
These growth rates cover the US economy and use percent per fiscal year;
the wedge and user additions use percentage points. No dollar price basis
applies to these growth inputs.

Under `decay`, a positive lambda is solved by `uniroot` so the arithmetic
mean over FY2027–2036 equals SPF 2026Q1's PROD10 of 1.8 percent.
For the pinned FY2026 history growth of 2.39418101620155 percent,
lambda is 0.394719965707168 per year and the half-life is
1.75604793468738 years. They are returned as
`derived$productivity_decay` and `derived$productivity_half_life`.
The solve stops with `productivity_decay_no_solution` unless PROD10 lies
strictly between g_H and g_LR. Neither decay rule reads or requires
`tail.productivity_plateau_year`. Row 60 retains its four-year interpolation
using `constants.interpolation_years`. Rows 57 and 59 retain their wedge and
CBO subtraction, and row 56's workbook-cell export retains the annual path.

The productivity-change invariants are (9) only row 56 and its dependent
rows change, with history unchanged, (10) growth remains strictly monotone
between its endpoints, (11) under `decay_spf` the path equals the closed form
with endpoint PROD10 and the typed lambda within 1e-13, and the typed
half-life equals the `decay` rule's Q3 solution within 1e-12; under `decay`
the forecast-window mean equals PROD10 within 1e-10, and (12) the `decay`
rule, both legacy plateau modes, and typed Q1 parity remain available.
An independent polynomial calculation sets `x = exp(-lambda)` and solves
`sum(x^(1:10)) = 10*(PROD10-g_LR)/(g_H-g_LR)`, selecting the real root
strictly between zero and one. It agrees with the numerical lambda within
1.2e-16. Relative to the solved linear plateau, this calculation predicts
lower growth in FY2027–2028, higher growth in FY2029–2033, and lower growth
in FY2034–2036; the regenerated row 56 has those signs.
The forced gap retains its geometric tail rule but can move because
the last detailed-year gap depends on potential growth. The debt/GDP change
has no pre-specified sign because growth timing changes both fiscal flows
and the denominator. Q1's frozen Excel cells provide an independent benchmark;
the productivity closed form and forced/unforced round trip are construction
identities.

The observation population and geography are the US economy. Dollar levels
are billions, real GDP uses chained 2017 dollars, price indexes have 2017=100,
and debt is publicly held debt at fiscal year end. NI is function-900 net interest, and RG
uses average current/prior debt. Rates, unemployment, gaps, and annual growth
are percent. Quarterly growth is annualized quarter-over-quarter percent;
user additions are percentage points. FY t spans October t-1 to September t.

Numbered invariants are (1) every typed Q1 computed cell agrees within 1e-10,
(2) model, canonical data, and goldens are unchanged, (3) all history columns
are finite and satisfy the specified identities within 1e-9, (4) exactly the
six named paths are forced in all ten years, (5) external inputs are pinned
and canonical data are read directly, and (6) construction and history code
contain no literal calendar years, (7) repository files contain no absolute personal paths, and (8) tests never read private sources or invoke extraction. The first-year quarterly boundary, the
positive rate levels, and the gap's geometric decay follow the source units
and specified rules. Under `labor_force: derived` the window GDP-growth
average is an independent check against RGDP10, reported and not gated; under
`solve` it is calibrated to RGDP10. The potential split is not calibrated to
an expected result.

For `quarterly_levels`, annual SPF PCE is Q4/Q4 growth, and FY PCE is growth
of four-quarter mean levels. Additional invariants require FY2027 PCE and PI
and every non-PI forced path to remain unchanged within 1e-12, and require
CY2027 and CY2028 Q4/Q4 growth to match their medians within 1e-12.

Required blocks:

- construction
- public_inputs
- actuals
- history
- calibration
- potential_split
- fiscal_rule

| block | gate | statement | type | subtype | reference |
|---|---|---|---|---|---|
| construction | q1-parity | All 394 computed cells agree within 1e-10 | independent | benchmark | Frozen Excel caches in spf_construction_q1.csv |
| construction | productivity-mean | Decay's FY2027–2036 mean equals PROD10 within 1e-10 | identity | construction | SPF 2026Q1 PROD10, 1.8 percent |
| construction | productivity-shape | Growth is strictly monotone and strictly between history and long-run endpoints | identity | functional form | Exponential rule with positive lambda |
| construction | productivity-unchanged | All construction rows outside row 56 and its dependents, including row 60 and history, are unchanged | independent | invariant | Legacy derived mode from the same tracked inputs |
| construction | pce-boundary | FY2027 PCE and PI and all non-PI forced paths unchanged within 1e-12 | regression | unchanged boundary | Typed Q3 conversion from the same tracked inputs |
| construction | pce-endpoints | Annual Q4/Q4 growth equals each used SPF annual median within 1e-12 | identity | construction | SPF annual PCE medians |
| construction | pce-fiscal-means | Fiscal inflation equals growth of four-quarter means within 1e-12 | identity | construction | Quarterly PCE levels |
| public_inputs | survey-periods | Q1/Q3 suffix mapping and long-run horizons match release tables | independent | benchmark | Both releases pp. 11, 13, 18; Q1 p. 19; Q3 p. 7 |
| public_inputs | provenance-fields | Every survey input has a reference period, basis, survey date, and source note | identity | presence | Survey provenance record |
| public_inputs | suffix | Suffix 1 fits Q2 better than the specified adjacent quarters | independent | source alignment | Staged PCE and BLS unemployment actuals |
| actuals | levels | Named GDP, PGDP, and debt benchmarks agree within 0.005; MBR totals and the agency reference exactly | independent | benchmark | SOURCES.md and MBR lines 23–25,155 |
| actuals | MTS-prior-interest | Treasury FY2025 function-900 NI agrees with CBO's 969.938 within 0.5 billion | independent | benchmark | February 2026 Table 1-1 Net interest dollar row |
| actuals | MTS-totals | Treasury FY2026 outlays and receipts agree with MBR's 7396 and 5403 within 0.5 billion | independent | accounting | September 2026 MBR totals |
| history | identities | Finite full row; NI, BUDP, real potential, nominal potential, anchor tracker and debt-proxy definitions, LQstar scaling, and forward MPE10 | identity | construction | Model identities and canonical anchor conventions |
| history | published-fields | Actual history fields match staged published levels | independent | benchmark | BEA, BLS, Federal Reserve Board H.15, Treasury, and MBR |
| calibration | roundtrip | Converged forced/backout/unforced maximum endogenous error below 2e-8 in the solve at the solved labor-force increment; labor-force solve trials record it without stopping | identity | residual accounting | calibrate_residuals_v1_8 |
| calibration | q1-solution | Existing Q1 solution comparisons retain tolerance 2e-6 | independent | benchmark | Frozen SPF calibration solution |
| construction | lf-solve | Mean of FY2026 actual and model forced and unforced FY2027–2035 real GDP growth equals RGDP10 within 1e-5; row 49 less row 48 equals the increment; no root in the bracket stops with `lf_increment_no_root` | identity | construction | SPF 2026Q1 RGDP10, 2.1 percent |
| construction | derived-rules | Boundary weighting, zero LF delta under `derived`, PROD10 mean, gap decay, PCE asymptote and prescribed decay, and rate holds | identity | construction | Config rules and pinned inputs |
| actuals | re-extraction | Saved FY actuals are byte-identical after private re-extraction | identity | repeatability | Current pinned FY actuals CSV |
| history | anchor-convention | FY2025 debt proxy equals 100*D/GDP$ within 1e-5 | independent | canonical benchmark | data/baselines/cbo_2026_02/blsmm_v1_8_historical.csv FY2025 |
| potential_split | decomposition | Ratio equals definitional times behavioral factor | identity | decomposition | History anchor and solved potential |
| fiscal_rule | R4 | Solved receipts / nominal GDP equal (CBO receipts minus tariff allocation) / CBO nominal GDP within 1e-9 in every forecast year | identity | construction | Gap-ratio re-expression; FY2036 CBO nominal GDP uses potential split and detailed FY gap |
| fiscal_rule | customs-endpoints | Published FY2027 and FY2036 customs duties agree within 1e-6 | independent | benchmark | February 2026 Table 1-1 dollar row, 421.103 and 402.356 |
| fiscal_rule | tariff-allocation | Allocation sums to 700 within 1e-9 and follows the customs shares | identity | construction | August 2026 primary-deficit total and the customs-share allocation rule |
| fiscal_rule | tariff-disabled | R4 with tariffs disabled reproduces the unadjusted gap-ratio formula | identity | construction | R4 without a receipts reduction |
| fiscal_rule | O1 | Solved primary-outlay share less LF_fb + PROD_fb equals CBO share / q within 1e-9 | identity | construction | Definitional re-expression before psi feedback |
| fiscal_rule | current-block | CBO fiscal shares pass through unchanged | identity | construction | Canonical CBO exogenous shares |
| fiscal_rule | unchanged-inputs | Two-run invariance of forced paths, forcing spec, user deltas, history, and all non-fiscal exogenous columns | independent | invariant | Regression across current_block and R4_O1 from tracked inputs |

The potential split has no independent economic benchmark and is reported,
not an acceptance gate. History identities, the round trip, and decomposition
check wiring; the source and Excel comparisons supply independent evidence.
