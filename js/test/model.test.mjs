// Checks that need no R: the committed baseline reference, input handling,
// and solver diagnostics.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { readFileSync } from 'node:fs';
import { simulate, zeroDeltas, OUTPUT_COLUMNS, DELTA_KEYS } from '../blsmm-model.js';
import { loadModelData, readRCsv, diffColumns, REPO_DIR } from './helpers.mjs';

const data = loadModelData();

test('baseline matches data/blsmm_v1_8_baseline_solution.csv', () => {
  const ref = readRCsv(path.join(REPO_DIR, 'data', 'blsmm_v1_8_baseline_solution.csv'));
  const { columns } = simulate(data);
  assert.deepEqual(Object.keys(ref), OUTPUT_COLUMNS);
  assert.deepEqual(diffColumns(columns, ref, OUTPUT_COLUMNS), []);
});

test('output has every R column, one value per period', () => {
  const { columns } = simulate(data);
  assert.deepEqual(Object.keys(columns), OUTPUT_COLUMNS);
  for (const c of OUTPUT_COLUMNS) assert.equal(columns[c].length, 10, c);
});

test('baseline converges with negligible residual', () => {
  const { columns, summary } = simulate(data);
  assert.equal(summary.overall_converged, true);
  assert.ok(summary.max_sse < 1e-20, `max_sse ${summary.max_sse}`);
  assert.ok(columns.solver_termcd.every((v) => v === 1));
});

test('explicit zero deltas equal the default baseline exactly', () => {
  const a = simulate(data).columns;
  const b = simulate(data, { deltas: zeroDeltas() }).columns;
  for (const c of OUTPUT_COLUMNS) {
    if (c === 'solver_sse') continue;
    assert.deepEqual(a[c], b[c], c);
  }
});

test('year metadata matches the data arrays', () => {
  const years = data.forecast_exog.year;
  assert.equal(data.first_forecast_year, years[0]);
  assert.equal(data.last_forecast_year, years[years.length - 1]);
  assert.equal(data.history_year, years[0] - 1);
  assert.equal(data.history_year, Math.max(...data.historical.year));
  assert.equal(typeof data.baseline_id, 'string');
});

test('history receipts and outlays tie to the history row', () => {
  const h = data.historical;
  const i = h.year.indexOf(data.history_year);
  const r = data.history_receipts_outlays;
  assert.equal(r.year, data.history_year);
  // Receipts less primary outlays is the history row's primary balance ratio.
  assert.ok(Math.abs(r.rgfr_star - r.rgfop_star - h.rbudp_star[i]) < 1e-9);
  // Display shares use the forecast series' formulas.
  const ratio = h.GDPstar[i] / h.GDP[i];
  assert.equal(r.receipts_pct_gdp, r.rgfr_star * ratio);
  assert.equal(r.primary_outlays_pct_gdp, r.rgfop_star * ratio);
  assert.ok(Math.abs(r.total_outlays_pct_gdp - (r.rgfop_star * ratio + h.NI[i] / h['GDP$'][i] * 100)) < 1e-12);
  // Total outlays less receipts matches the deficit share. In history,
  // GDPstar / GDP differs from GDP$star / GDP$ by about 6e-5, so the two agree
  // to about 2e-4 percentage points rather than exactly.
  assert.ok(Math.abs((r.total_outlays_pct_gdp - r.receipts_pct_gdp) - (-h.BUD[i] / h['GDP$'][i] * 100)) < 1e-3);
});

// Value columns of calibration/inputs/fy<year>_actuals.csv. The first three
// fields (variable, fy, value) hold no commas, so a split on commas reads them
// even though later quoted fields contain commas.
function actualsValue(year, variable, fy) {
  const file = path.join(REPO_DIR, 'calibration', 'inputs', `fy${year}_actuals.csv`);
  const lines = readFileSync(file, 'utf8').trim().split(/\r?\n/);
  assert.deepEqual(lines[0].split(',').slice(0, 3), ['"variable"', '"fy"', '"value"']);
  const hits = lines.slice(1).map((l) => l.split(',')).filter((c) => c[0] === `"${variable}"` && Number(c[1]) === fy);
  assert.equal(hits.length, 1, `${file}: ${variable} ${fy}`);
  return Number(hits[0][2]);
}

test('history-year real GDP growth uses two years of one data vintage', () => {
  const H = data.history_year;
  const g = data.history_growth;
  assert.equal(g.year, H);
  const gdp = actualsValue(H, 'GDP', H);
  const gdpPrev = actualsValue(H, 'GDP', H - 1);
  // The history-year GDP is the history row's GDP, which the first forecast
  // year grows from.
  const h = data.historical;
  assert.ok(Math.abs(gdp - h.GDP[h.year.indexOf(H)]) <= 1e-6);
  assert.ok(Math.abs(g.real_gdp_growth - (gdp / gdpPrev - 1) * 100) < 1e-12);
});

test('history without debt-proxy columns is an error when initializing after 2025', () => {
  const hist = { ...data.historical };
  delete hist.debt_proxy_user;
  delete hist.debt_proxy_base;
  assert.throws(() => simulate({ ...data, historical: hist }), /needed to initialize from 2026/);
});

// The February 2026 CBO baseline (FY2026-FY2035) initializes from 2025, the
// one year with a workbook debt-proxy value.
function februaryData() {
  const dir = path.join(REPO_DIR, 'data', 'baselines', 'cbo_2026_02');
  return {
    ...data,
    forecast_exog: readRCsv(path.join(dir, 'blsmm_v1_8_forecast_exog.csv')),
    forecast_resid: readRCsv(path.join(dir, 'blsmm_v1_8_forecast_resid.csv')),
    historical: readRCsv(path.join(dir, 'blsmm_v1_8_historical.csv')),
  };
}

test('history without debt-proxy columns falls back to the 2025 workbook value', () => {
  const feb = februaryData();
  const hist = { ...feb.historical };
  assert.equal(hist.debt_proxy_user[hist.year.indexOf(2025)], 99.37172136945937);
  delete hist.debt_proxy_user;
  delete hist.debt_proxy_base;
  const a = simulate(feb).columns;
  const b = simulate({ ...feb, historical: hist }).columns;
  assert.deepEqual(b.D_pct_GDP, a.D_pct_GDP);
  assert.deepEqual(b.rfstar, a.rfstar);
});

test('a missing RG_base value is an error, as in R', () => {
  const d = structuredClone(data);
  d.forecast_exog.RG_base[3] = null;
  assert.throws(() => simulate(d), /RG_base is missing for 2030/);
  delete d.forecast_exog.RG_base;
  assert.throws(() => simulate(d), /no RG_base column/);
});

test('rejects unknown delta keys and malformed paths', () => {
  assert.throws(() => simulate(data, { deltas: { user_delta_typo: new Array(10).fill(0) } }), /Unknown user delta/);
  assert.throws(() => simulate(data, { deltas: { user_delta_prod: [1, 2] } }), /length 10/);
  assert.throws(() => simulate(data, { deltas: { user_delta_prod: new Array(10).fill(NaN) } }), /finite/);
});

test('does not mutate its inputs', () => {
  const before = JSON.stringify(data);
  const deltas = zeroDeltas();
  deltas.user_delta_rgfop = new Array(10).fill(1);
  const deltasBefore = JSON.stringify(deltas);
  simulate(data, { deltas, fastExpectations: true });
  assert.equal(JSON.stringify(data), before);
  assert.equal(JSON.stringify(deltas), deltasBefore);
});

test('every delta key moves the solution', () => {
  const base = simulate(data).columns;
  for (const k of DELTA_KEYS) {
    const d = zeroDeltas();
    d[k] = new Array(10).fill(0.5);
    const s = simulate(data, { deltas: d }).columns;
    const moved = OUTPUT_COLUMNS.some((c) =>
      typeof base[c][0] === 'number' && !['solver_sse', 'period', 'year'].includes(c) &&
      s[c].some((v, i) => Math.abs(v - base[c][i]) > 1e-9));
    assert.ok(moved, k);
  }
});
