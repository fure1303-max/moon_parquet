#!/usr/bin/env node
/**
 * Reproducible Node.js benchmark suite for MoonParquet v0.2 (JS release build).
 *
 * Measures:
 *   1. All 5 codecs (UNCOMPRESSED, SNAPPY, LZ4_RAW, GZIP, ZSTD) write size,
 *      compression ratio, encode latency, and decode latency (10,000 rows x 6 cols).
 *   2. Query & Pruning Optimizations (10,000 rows, 10 Row Groups x 5 Pages/RG = 50 pages,
 *      Zstd + Split-Block Bloom Filters + Page Index):
 *      - Footer Inspect (zero-copy metadata)
 *      - Full Scan (6/6 cols, 10/10 RGs)
 *      - Column Projection (2/6 cols, 10/10 RGs)
 *      - Min/Max Row-Group Pushdown (prune 9/10 RGs)
 *      - Bloom Filter Pruning (interleaved customer_id: 0 pruned by Min/Max, 9/10 pruned by Bloom + Page Index skip!)
 *      - Page Index Skipping (within 1 surviving RG: skip 4/5 data pages)
 *      - Projection + Pushdown (2/6 cols, prune 9/10 RGs + Page Index skip)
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
const DATA_PAGE_MAX_ROWS = 200; // 5 pages per row group
const WARMUP_ITERS = 2;
const MEASURE_ITERS = 5;

function buildDataset(numRows) {
  const schema = [
    { name: "id", type: "int64", nullable: false },
    { name: "customer_id", type: "int64", nullable: false },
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
    const localIdx = i % ROW_GROUP_SIZE;
    // customer_id spans [10000..109999] in EVERY row group (ordered within RG),
    // but with unique residue mod 10 = rg! So Min/Max CANNOT prune customer_id = X,
    // while Split-Block Bloom Filter prunes 9/10 RGs and Page Index skips 4/5 pages!
    const customerId = 10_000 + localIdx * 100 + rg;
    rows[i] = [
      i,
      customerId,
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

// 1. All 5 codecs write + decode benchmark
const codecs = ["uncompressed", "snappy", "lz4_raw", "gzip", "zstd"];
const codecResults = [];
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

  const writeRes = bench(() => api.write_parquet_from_json(specJson));
  const bytes = writeRes.lastResult;
  if (!bytes || bytes.length === 0) {
    throw new Error(`Write failed for codec=${codec}`);
  }
  const decodeRes = bench(() => api.decode_parquet_row_count(bytes));
  if (decodeRes.lastResult !== NUM_ROWS) {
    throw new Error(`Decode failed for codec=${codec}: got ${decodeRes.lastResult}`);
  }
  parquetByCodec[codec] = bytes;
  codecResults.push({
    codec,
    bytes: bytes.length,
    writeMs: writeRes.medianMs,
    decodeMs: decodeRes.medianMs,
    writeRowsPerSec: Math.round((NUM_ROWS / writeRes.medianMs) * 1000),
    decodeRowsPerSec: Math.round((NUM_ROWS / decodeRes.medianMs) * 1000),
  });
}

const uncompressedBytes = parquetByCodec.uncompressed.length;

// 2. Build indexed Zstd Parquet (10 RGs x 5 pages/RG, Bloom Filters + Page Index)
const indexedSpecJson = JSON.stringify({
  schema: dataset.schema,
  rows: dataset.rows,
  codec: "zstd",
  encoding: "auto",
  row_group_size: ROW_GROUP_SIZE,
  data_page_v2: false,
  write_statistics: true,
  write_bloom_filter: true,
  bloom_filter_fpp: 0.01,
  write_page_index: true,
  data_page_max_rows: DATA_PAGE_MAX_ROWS,
});
const indexedBytes = api.write_parquet_from_json(indexedSpecJson);
if (!indexedBytes || indexedBytes.length === 0) {
  throw new Error("Failed to build indexed Zstd Parquet");
}

const inspectRes = bench(() => api.inspect_parquet_json(indexedBytes));
const inspectParsed = JSON.parse(inspectRes.lastResult);
if (!inspectParsed.ok) {
  throw new Error(`Inspect failed: ${inspectParsed.error}`);
}

// Target customer_id = 10_000 + 500 * 100 + 7 = 60_007 (exists ONLY in RG 7, Page 2 [rows 400..600))
const targetCustomerId = 60_007;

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
    name: "Min/Max Pushdown + Page Index (id in [8450..8550))",
    query: {
      predicate: {
        and: [
          { col: "id", op: "gte", value: 8450 },
          { col: "id", op: "lt", value: 8550 },
        ],
      },
    },
  },
  {
    name: "Bloom Filter + Page Index (customer_id = 60007)",
    query: {
      predicate: { col: "customer_id", op: "eq", value: targetCustomerId },
    },
  },
  {
    name: "Projection + Bloom + Page Index (2/6 cols, customer_id = 60007)",
    query: {
      columns: ["customer_id", "amount"],
      predicate: { col: "customer_id", op: "eq", value: targetCustomerId },
    },
  },
  {
    name: "Projection + Min/Max + Page Index (2/6 cols, id in [8450..8550))",
    query: {
      columns: ["id", "amount"],
      predicate: {
        and: [
          { col: "id", op: "gte", value: 8450 },
          { col: "id", op: "lt", value: 8550 },
        ],
      },
    },
  },
];

const queryResults = [];
for (const scenario of queryScenarios) {
  const qStr = JSON.stringify(scenario.query);
  const res = bench(() => api.query_parquet_json(indexedBytes, qStr));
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

console.log(
  `### MoonParquet v0.2 Benchmark (Node.js ${process.version}, ${NUM_ROWS.toLocaleString()} rows × 6 cols, ${NUM_ROWS / ROW_GROUP_SIZE} row groups × ${ROW_GROUP_SIZE / DATA_PAGE_MAX_ROWS} pages/RG)`,
);
console.log(`_Warmup: ${WARMUP_ITERS} iters, Measured: ${MEASURE_ITERS} iters (median reported)._`);
console.log();
console.log("#### All 5 Compression Codecs (Pure MoonBit — Write Size, Ratio, Encode & Decode Latency)");
console.log("| Codec | Output Size | Ratio vs Raw | Write (ms) | Decode (ms) | Decode Throughput |");
console.log("| :--- | ---: | ---: | ---: | ---: | ---: |");
for (const r of codecResults) {
  const kb = (r.bytes / 1024).toFixed(1);
  const ratio = (uncompressedBytes / r.bytes).toFixed(2) + "x";
  console.log(
    `| \`${r.codec.toUpperCase()}\` | ${kb} KB | ${ratio} | ${r.writeMs.toFixed(1)} ms | ${r.decodeMs.toFixed(1)} ms | ${r.decodeRowsPerSec.toLocaleString()} rows/s |`,
  );
}

console.log();
console.log("#### Query Optimization: Min/Max Pushdown + Split-Block Bloom Filter + Page Index (10,000 rows, Zstd)");
console.log("| Operation | Cols | RGs Pruned (Stats / Bloom) | Pages Skipped | Rows | Median Time | Speedup |");
console.log("| :--- | :---: | :---: | ---: | ---: | ---: | ---: |");
console.log(
  `| Footer Inspect (zero-copy metadata) | 0/6 | 10/10 (10 / 0) | — | 0 | ${inspectRes.medianMs.toFixed(2)} ms | ${(fullScanMs / inspectRes.medianMs).toFixed(1)}x |`,
);
for (const r of queryResults) {
  const st = r.stats;
  const speedup = (fullScanMs / r.medianMs).toFixed(2) + "x";
  const rgDetail = `${st.row_groups_pruned}/${st.total_row_groups} (${st.row_groups_pruned_by_stats} / ${st.row_groups_pruned_by_bloom})`;
  console.log(
    `| ${r.name} | ${st.columns_projected}/${st.total_columns} | ${rgDetail} | ${st.pages_skipped} | ${st.rows_returned.toLocaleString()} | ${r.medianMs.toFixed(2)} ms | ${speedup} |`,
  );
}
