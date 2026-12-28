#!/usr/bin/env node
/**
 * Reproducible Node.js benchmark suite for MoonParquet (JS release build).
 *
 * Measures:
 *   1. Write throughput & compression ratio (10,000 rows x 6 columns across uncompressed/snappy/gzip)
 *   2. Read/Query latency & speedup: Full Scan vs Column Projection (2/6 cols)
 *      vs Row-Group Predicate Pushdown (pruning 9/10 RGs) vs Projection + Pushdown.
 *
 * Outputs Markdown-ready tables to stdout.
 */

import fs from "node:fs";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { fileURLToPath, pathToFileURL } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const modulePath = path.resolve(
  __dirname,
  "..",
  "_build",
  "js",
  "release",
  "build",
  "js_api",
  "js_api.js",
);

if (!fs.existsSync(modulePath)) {
  console.error(
    `Error: MoonParquet JS build not found at ${modulePath}\n` +
      `Run: moon build --target js --release`,
  );
  process.exit(1);
}

const api = await import(pathToFileURL(modulePath).href);

const NUM_ROWS = 10_000;
const ROW_GROUP_SIZE = 1_000; // 10 row groups
const WARMUP_ITERS = 2;
const MEASURE_ITERS = 5;

function buildDataset(numRows) {
  const schema = [
    { name: "id", type: "int64", nullable: false },
    { name: "ts_ms", type: "int64", nullable: false },
    { name: "region", type: "string", nullable: false },
    { name: "category", type: "string", nullable: false },
    { name: "amount", type: "double", nullable: true },
    { name: "active", type: "bool", nullable: false },
  ];
  const regions = [
    "us-west-1",
    "us-east-1",
    "eu-west-1",
    "eu-central-1",
    "ap-east-1",
    "ap-south-1",
    "ap-northeast-1",
    "sa-east-1",
    "ca-central-1",
    "me-south-1",
  ];
  const categories = ["compute", "storage", "network", "database", "analytics", "ml-gpu"];
  const rows = new Array(numRows);
  for (let i = 0; i < numRows; i++) {
    const rg = Math.floor(i / ROW_GROUP_SIZE);
    rows[i] = [
      i,
      1_710_000_000_000 + i * 1_000,
      regions[rg % regions.length],
      categories[i % categories.length],
      i % 25 === 0 ? null : Number(((rg + 1) * 100 + (i % 97) * 0.75).toFixed(2)),
      i % 3 !== 0,
    ];
  }
  return { schema, rows };
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 0
    ? (sorted[mid - 1] + sorted[mid]) / 2
    : sorted[mid];
}

function bench(fn, warmup = WARMUP_ITERS, iters = MEASURE_ITERS) {
  let lastResult = null;
  for (let i = 0; i < warmup; i++) {
    lastResult = fn();
  }
  const samples = [];
  for (let i = 0; i < iters; i++) {
    const t0 = performance.now();
    lastResult = fn();
    samples.push(performance.now() - t0);
  }
  const med = median(samples);
  const avg = samples.reduce((a, b) => a + b, 0) / samples.length;
  return { medianMs: med, meanMs: avg, minMs: Math.min(...samples), lastResult };
}

const dataset = buildDataset(NUM_ROWS);

// 1. Write benchmark across codecs
const codecs = ["uncompressed", "snappy", "gzip"];
const writeResults = [];
const parquetByCodec = {};

for (const codec of codecs) {
  const specJson = JSON.stringify({
    schema: dataset.schema,
    rows: dataset.rows,
    codec,
    encoding: "auto",
    row_group_size: ROW_GROUP_SIZE,
    data_page_v2: false,
    write_statistics: true,
  });

  const res = bench(() => api.write_parquet_from_json(specJson));
  const bytes = res.lastResult;
  if (!bytes || bytes.length === 0) {
    throw new Error(`Write failed for codec=${codec}`);
  }
  parquetByCodec[codec] = bytes;
  writeResults.push({
    codec,
    bytes: bytes.length,
    medianMs: res.medianMs,
    rowsPerSec: Math.round((NUM_ROWS / res.medianMs) * 1000),
  });
}

const uncompressedBytes = parquetByCodec.uncompressed.length;

// 2. Read / Query benchmark on 10,000-row Snappy file (10 row groups x 1,000 rows)
const snappyBytes = parquetByCodec.snappy;

const inspectRes = bench(() => api.inspect_parquet_json(snappyBytes));
const inspectParsed = JSON.parse(inspectRes.lastResult);
if (!inspectParsed.ok) {
  throw new Error(`Inspect failed: ${inspectParsed.error}`);
}

const queryScenarios = [
  {
    name: "Full Scan (6/6 cols, 10/10 RGs)",
    query: {},
  },
  {
    name: "Column Projection (2/6 cols, 10/10 RGs)",
    query: { columns: ["id", "amount"] },
  },
  {
    name: "Predicate Pushdown (6/6 cols, prune 9/10 RGs)",
    query: {
      predicate: {
        and: [
          { col: "id", op: "gte", value: 8200 },
          { col: "id", op: "lt", value: 8800 },
        ],
      },
    },
  },
  {
    name: "Projection + Pushdown (2/6 cols, prune 9/10 RGs)",
    query: {
      columns: ["id", "amount"],
      predicate: {
        and: [
          { col: "id", op: "gte", value: 8200 },
          { col: "id", op: "lt", value: 8800 },
        ],
      },
    },
  },
];

const queryResults = [];
for (const scenario of queryScenarios) {
  const qStr = JSON.stringify(scenario.query);
  const res = bench(() => api.query_parquet_json(snappyBytes, qStr));
  const parsed = JSON.parse(res.lastResult);
  if (!parsed.ok) {
    throw new Error(`Query "${scenario.name}" failed: ${parsed.error}`);
  }
  queryResults.push({
    name: scenario.name,
    medianMs: res.medianMs,
    stats: parsed.stats,
  });
}

const fullScanMs = queryResults[0].medianMs;

console.log(`### MoonParquet Benchmark (Node.js ${process.version}, ${NUM_ROWS.toLocaleString()} rows × 6 cols, ${NUM_ROWS / ROW_GROUP_SIZE} row groups)`);
console.log(`_Warmup: ${WARMUP_ITERS} iters, Measured: ${MEASURE_ITERS} iters (median reported)._`);
console.log();
console.log("#### Write & Compression Performance (via JS Bridge)");
console.log("| Codec | Output Size | Ratio vs Uncompressed | Median Time | Throughput |");
console.log("| :--- | ---: | ---: | ---: | ---: |");
for (const r of writeResults) {
  const kb = (r.bytes / 1024).toFixed(1);
  const ratio = (uncompressedBytes / r.bytes).toFixed(2) + "x";
  console.log(
    `| \`${r.codec.toUpperCase()}\` | ${kb} KB | ${ratio} | ${r.medianMs.toFixed(1)} ms | ${r.rowsPerSec.toLocaleString()} rows/s |`,
  );
}

console.log();
console.log("#### Metadata Inspection & Query Optimization (10,000 rows, Snappy, 10 Row Groups)");
console.log("| Operation | Cols Projected | RGs Pruned | Rows Returned | Median Time | Speedup vs Full Scan |");
console.log("| :--- | ---: | ---: | ---: | ---: | ---: |");
console.log(
  `| Footer Inspect (zero-copy metadata) | 0/6 | 10/10 | 0 | ${inspectRes.medianMs.toFixed(2)} ms | ${(fullScanMs / inspectRes.medianMs).toFixed(1)}x |`,
);
for (const r of queryResults) {
  const st = r.stats;
  const speedup = (fullScanMs / r.medianMs).toFixed(2) + "x";
  console.log(
    `| ${r.name} | ${st.columns_projected}/${st.total_columns} | ${st.row_groups_pruned}/${st.total_row_groups} | ${st.rows_returned.toLocaleString()} | ${r.medianMs.toFixed(2)} ms | ${speedup} |`,
  );
}
