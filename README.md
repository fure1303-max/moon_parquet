# MoonParquet (`fure1303-max/moon_parquet`) v0.2.1

[![CI](https://github.com/fure1303-max/moon_parquet/actions/workflows/ci.yml/badge.svg)](https://github.com/fure1303-max/moon_parquet/actions/workflows/ci.yml)
[![mooncakes.io](https://img.shields.io/badge/mooncakes.io-fure1303--max%2Fmoon__parquet-F59E0B?style=flat-square)](https://mooncakes.io/docs/fure1303-max/moon_parquet)
[![Live Workbench](https://img.shields.io/badge/Live%20Demo-MoonParquet%20Workbench%20v0.2-1D4ED8?style=flat-square)](https://fure1303-max.github.io/moon_parquet/)
[![MoonBit](https://img.shields.io/badge/MoonBit-v1.0--rc3-1D4ED8?style=flat-square)](https://www.moonbitlang.com/)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-059669?style=flat-square)](LICENSE)
[![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-0F766E?style=flat-square)](moon.mod)
[![PyArrow 27.0.0 Interop](https://img.shields.io/badge/PyArrow%2027.0.0%20Interop-107%2F107%20PASS-059669?style=flat-square)](scripts/verify_pyarrow_interop.py)
[![Targets](https://img.shields.io/badge/Targets-Wasm%20%7C%20JS%20%7C%20Native-334155?style=flat-square)](.github/workflows/ci.yml)

**A pure-MoonBit, zero-dependency Apache Parquet v2 engine — Zstandard (RFC 8878), LZ4_RAW, Snappy & Gzip codecs, Split-Block Bloom Filters (SBBF), Page Index (`ColumnIndex`/`OffsetIndex`), Dremel Nested Types (`Struct`/`List`/`Map`), Rich Logical Types, Streaming I/O, and Columnar Analytics** — running identically across WebAssembly, JavaScript (Browser & Node.js), and Native targets.

> [简体中文说明](#简体中文说明) | [What's New in v0.2](#whats-new-in-v02) | [Architecture](#architecture) | [Feature Matrix](#feature-matrix) | [PyArrow Interop (107/107)](#pyarrow-2700-bidirectional-interoperability-107107-pass) | [Benchmarks](#measured-benchmarks) | [Offline Workbench v0.2](#offline-browser-parquet-workbench-v02)

---

## What's New in v0.2

- **Pure-MoonBit Zstandard (RFC 8878), LZ4_RAW & xxHash64 (`compression`)**: Full RFC 8878 Zstd decoder (1/4-stream Huffman, FSE/RLE/Predefined/Repeat sequences, multi-frame & skippable frames, xxHash64 content checksum verification) + compliant LZ77/FSE encoder + `LZ4_RAW` block codec, achieving **3.28x** (Zstd) and **2.44x** (LZ4_RAW) compression verified bit-for-bit against PyArrow/libzstd/liblz4.
- **Split-Block Bloom Filters (SBBF) & Page Index (`format`)**: Spec-compliant 256-bit SBBF with `XXHASH` (`bloom_filter_offset`/`length`) + Thrift `ColumnIndex` & `OffsetIndex` (`column_index_offset`/`offset_index_offset`) wired directly into both writer and reader for up to **191.22x** point-lookup speedup even when Min/Max statistics overlap across every row group.
- **Google Dremel Nested Schema Engine (`dremel.mbt`)**: Full repetition/definition-level shredding & reassembly for arbitrary `Struct`, `List<T>`, `List<Struct<...>>`, `List<List<T>>`, and `Map<K, V>` (preserving empty lists `[]` vs `null`), verified bidirectionally with PyArrow 27.0.0.
- **Rich Logical Types (`logical_types.mbt`)**: Exact Howard Hinnant `DATE` ISO-8601 formatting (pre-1970 & leap years), `TIMESTAMP` (Millis/Micros/Nanos), `TIME`, arbitrary-precision two's-complement `DECIMAL`, `UUID`, `JSON`, and narrow signed/unsigned integers (`INT8/16`, `UINT8/16/32/64`), integrated into `TableBuilder`, `pretty_table`, `to_csv`, and `to_json`.
- **Streaming Row-Group I/O & Columnar Analytics (`stream.mbt`, `query_ops.mbt`)**: `ParquetFileReader` (footer parsed once, row-group iterator with stats/Bloom/PageIndex pruning), `ParquetStreamWriter` (incremental multi-row-group streaming), plus `Table::sort_by`, `Table::distinct`, `Table::inner_join`, `Table::left_join`, `Table::group_by`, `Table::limit`/`head`.
- **MoonParquet Workbench v0.2 (`web/index.html`)**: 100% offline browser studio with 4 tabs — **Row-Group, Bloom & Page-Index Lab**, **Schema & Dremel Tree**, **Query & GroupBy Analytics (with SVG chart)**, and **Live 5-Codec Benchmark Lab**.

![MoonParquet Workbench v0.2 — Live Split-Block Bloom Filter & Page-Index Pruning](https://raw.githubusercontent.com/fure1303-max/moon_parquet/main/docs/workbench-v2.png)

---

## Architecture

```text
+-----------------------------------------------------------------------------+
|                    User Interfaces & Integration                            |
|   cmd/main (CLI v0.2)   |   js_api (ESM/Node Bridge)   |  web/index.html    |
+-------------------------+------------------------------+--------------------+
                                       |
                                       v
+-----------------------------------------------------------------------------+
|              fure1303-max/moon_parquet (Columnar Query Engine)              |
|  Reader/Writer (V1/V2, Multi-Page, Bloom & PageIdx) | ParquetFileReader     |
|  Dremel Nested Shredder/Reassembler | Logical Types | ParquetStreamWriter   |
|  Predicate Pushdown (Min/Max + SBBF + PageIdx) | GroupBy | Sort | HashJoin  |
+-----------------------------------------------------------------------------+
                                       |
                                       v
+-----------------------------------------------------------------------------+
|                format (Parquet Metadata, Indexes & Schema)                  |
|  PAR1 Footer | Schema Tree | DataPage V1/V2 | Statistics | PARQUET-686      |
|  Split-Block Bloom Filter (SBBF + XXH64) | ColumnIndex & OffsetIndex        |
+-------------------------+------------------------------+--------------------+
            |                             |                        |
            v                             v                        v
+-----------------------+   +--------------------------+  +-------------------+
|        thrift         |   |         encoding         |  |    compression    |
| TCompactProtocol      |   | PLAIN, RLE/BitPack,      |  | UNCOMPRESSED      |
| ZigZag + Varint       |   | RLE_DICTIONARY, DELTA_*, |  | SNAPPY | LZ4_RAW  |
| Struct/List/Field I/O |   | BYTE_STREAM_SPLIT        |  | GZIP | ZSTD       |
+-----------------------+   +--------------------------+  +-------------------+
```

---

## Feature Matrix

| Layer | Capabilities |
| :--- | :--- |
| **Physical Types** | `BOOLEAN`, `INT32`, `INT64`, `FLOAT`, `DOUBLE`, `BYTE_ARRAY`, `FIXED_LEN_BYTE_ARRAY`, `INT96` (read) |
| **Logical & Converted Types** | `STRING`/`UTF8`, `DATE` (ISO-8601), `TIMESTAMP` (ms/us/ns), `TIME`, `DECIMAL` (int32/int64/fixed-len two's complement), `UUID`, `JSON`, `BSON`, `ENUM`, `INTEGER` (signed/unsigned 8–64), `FLOAT16`, `LIST`, `MAP` |
| **Nested Types (Dremel)** | Full repetition/definition-level shredding & reassembly: `Struct`, `List<T>`, `List<List<T>>`, `List<Struct<...>>`, `Map<K,V>`, empty `[]` vs `NULL` distinction |
| **Page Formats** | `DATA_PAGE` (V1), `DATA_PAGE_V2` (V2 with uncompressed levels), `DICTIONARY_PAGE`, multi-page column chunks (`data_page_max_rows`) |
| **Encodings (Read & Write)** | `PLAIN`, `RLE_DICTIONARY` / `PLAIN_DICTIONARY`, `RLE`, `BIT_PACKED`, `DELTA_BINARY_PACKED`, `DELTA_LENGTH_BYTE_ARRAY`, `DELTA_BYTE_ARRAY`, `BYTE_STREAM_SPLIT` + smart `Auto` selector |
| **Compression Codecs** | `UNCOMPRESSED`, `SNAPPY`, `LZ4_RAW`, `GZIP` (DEFLATE + CRC32), `ZSTD` (RFC 8878 + xxHash64) — 100% pure MoonBit |
| **Indexes & Pruning** | Row-Group Min/Max Statistics (`PARQUET-686`), **Split-Block Bloom Filters** (`Eq`/`In` pruning when Min/Max overlaps), **Page Index** (`ColumnIndex` + `OffsetIndex` page-level skipping), Column Projection |
| **Streaming & Analytics** | `ParquetFileReader` (`read_row_group`, `next_batch`), `ParquetStreamWriter` (`write_batch`, `finish`), `Table::group_by`, `Table::sort_by`, `Table::distinct`, `Table::inner_join`, `Table::left_join`, `Table::limit`/`head` |

---

## PyArrow 27.0.0 Bidirectional Interoperability (`107/107 PASS`)

Verified end-to-end against **Apache Arrow / PyArrow 27.0.0** via [`scripts/verify_pyarrow_interop.py`](scripts/verify_pyarrow_interop.py) with **zero failures**:

| Direction | Cases | Coverage | Status |
| :--- | :---: | :--- | :---: |
| **Direction A: PyArrow → MoonParquet** | **36 / 36** | 8 physical types × **5 codecs** (`NONE`/`SNAPPY`/`GZIP`/`LZ4_RAW`/`ZSTD`) × V1/V2 pages; 12 explicit encodings; 7 edge cases; 3 Min/Max pushdown cases; **PyArrow `write_page_index=True` ZSTD page skipping (24 pages skipped)**; **Logical Types (`DATE32`, `TIMESTAMP`, `DECIMAL128`)**; **Nested Dremel (`Struct` + `List<String>` + `List<Struct>` + `Map`)**; GroupBy + Sort | **PASS** |
| **Direction B: MoonParquet → PyArrow** | **71 / 71** | **60-case matrix** (**5 codecs** × 6 encodings × V1/V2 pages); **5 built-in demo datasets** (`analytics`, `nested_orders`, `telemetry`, `ecommerce`, `quant_ticks`); **Bloom Filter + Page Index** PyArrow metadata & read validation; **Logical Types (`DATE`, `TIMESTAMP`, `DECIMAL`, `UUID`)** read as native Arrow types; 4 edge cases | **PASS** |
| **Total** | **107 / 107** | Full bidirectional golden interoperability across v0.1 + v0.2 | **100% PASS** |

Plus **84/84** pure-MoonBit unit, integration & README doc-tests passing across `--target wasm`, `--target wasm-gc`, `--target js`, and `--target native` (debug & release) with `moon check --deny-warn` (0 warnings).

---

## Measured Benchmarks

Reproducible benchmark via `node scripts/bench.mjs` (Node.js v24.24.0, 10,000 rows × 6 columns, 10 row groups × 5 data pages/RG = 50 pages/column, JS release build, median of 5 runs after 2 warmups):

### All 5 Compression Codecs (Pure MoonBit — Write Size, Ratio, Encode & Decode)

| Codec | Output Size | Ratio vs Raw | Write (ms) | Decode (ms) | Decode Throughput |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `UNCOMPRESSED` | 248.4 KB | 1.00x | 284.8 ms | 71.3 ms | 140,340 rows/s |
| `SNAPPY` | 102.5 KB | 2.42x | 260.0 ms | **52.6 ms** | **190,236 rows/s** |
| `LZ4_RAW` | 101.9 KB | **2.44x** | 282.6 ms | **60.6 ms** | **164,897 rows/s** |
| `GZIP` | **73.5 KB** | **3.38x** | 388.4 ms | 85.2 ms | 117,425 rows/s |
| `ZSTD` | **75.7 KB** | **3.28x** | 492.9 ms | 114.3 ms | 87,508 rows/s |

### Query Optimization: Min/Max + Split-Block Bloom Filter + Page Index (10,000 rows, Zstd)

| Operation | Cols | RGs Pruned (Stats / Bloom) | Pages Skipped | Rows | Median Time | Speedup |
| :--- | :---: | :---: | ---: | ---: | ---: | ---: |
| Footer Inspect (zero-copy metadata) | 0/6 | 10/10 (10 / 0) | — | 0 | 15.31 ms | 47.3x |
| Full Scan (6/6 cols, 10/10 RGs) | 6/6 | 0/10 (0 / 0) | 0 | 10,000 | 724.12 ms | 1.00x |
| Column Projection (2/6 cols, 10/10 RGs) | 2/6 | 0/10 (0 / 0) | 0 | 10,000 | 223.79 ms | 3.24x |
| Min/Max Pushdown + Page Index (`id in [8450..8550)`) | 6/6 | 9/10 (9 / 0) | 24 | 100 | 9.72 ms | **74.53x** |
| Bloom Filter + Page Index (`customer_id = 60007`) | 6/6 | 9/10 (**0 / 9**) | 24 | 1 | 10.45 ms | **69.31x** |
| Projection + Min/Max + Page Index (`2/6 cols`) | 2/6 | 9/10 (9 / 0) | 8 | 100 | 6.26 ms | **115.61x** |
| **Projection + Bloom Filter + Page Index (`2/6 cols`)** | **2/6** | **9/10 (0 / 9)** | **8** | **1** | **3.79 ms** | **191.22x** |

---

## Quickstart

### 0. Install from mooncakes.io

```bash
moon add fure1303-max/moon_parquet
```

### 1. MoonBit Library Example (Verified by `moon test` via `README.mbt.md`)

```mbt check
///|
test "quickstart: Zstd + Split-Block Bloom Filter + Page Index point lookup" {
  let table = @moon_parquet.TableBuilder::new()
    .add_int64(
      "customer_id",
      [Some(1001L), Some(5022L), Some(9003L)],
      nullable=false,
    )
    .add_date(
      "order_date",
      [Some(20089), Some(20120), Some(20150)],
      nullable=false,
    )
    .add_string(
      "region",
      [Some("us-west"), Some("ap-east"), Some("eu-central")],
      nullable=false,
    )
    .add_decimal_int64(
      "revenue_usd",
      [Some(12500L), Some(46275L), Some(31050L)],
      12,
      2,
      nullable=false,
    )
    .build()

  // Write Zstd Parquet with Split-Block Bloom Filters & Page Index
  let bytes = @moon_parquet.write_parquet(table, config={
    ..@moon_parquet.WriterConfig::default(),
    codec: @compression.Codec::Zstd,
    row_group_size: 150,
    write_statistics: true,
    write_bloom_filter: true,
    bloom_filter_fpp: 0.01,
    write_page_index: true,
    data_page_max_rows: 50,
  })

  // Point lookup pruned via Split-Block Bloom Filter + Page Index
  let res = @moon_parquet.read_parquet_with_options(bytes, {
    columns: Some(["customer_id", "order_date", "region", "revenue_usd"]),
    predicate: Some(
      @moon_parquet.Predicate::Eq(
        "customer_id",
        @moon_parquet.Value::Int64(5022L),
      ),
    ),
    max_rows: None,
  })
  assert_eq(res.table.num_rows(), 1)
  assert_eq(res.table.value_at(0, 2), @moon_parquet.Value::String("ap-east"))
}
```

### 2. Run Tests, CLI v0.2 & Examples

```bash
# Typecheck with warnings denied (Wasm + JS)
moon check --deny-warn
moon check --target js --deny-warn

# Run all 84 unit, integration & README doc-tests on Wasm, Wasm-GC, and JS targets
moon test --target wasm
moon test --target wasm-gc
moon test --target js

# Run CLI v0.2 (full demo, inspect, query with --group-by/--sort, nested Dremel)
moon run cmd/main --target js
moon run cmd/main --target js -- inspect --codec=zstd
moon run cmd/main --target js -- query --codec=lz4 --group-by=region --sort=avg_temp_c:desc
moon run cmd/main --target js -- nested --codec=zstd

# Run end-to-end v0.2 showcase (Streaming + Bloom Filter + Page Index + HashJoin + Dremel)
moon run examples/v02_showcase --target js
moon run examples/analytics_pipeline --target js
```

### 3. Run PyArrow 27.0.0 Interop Suite & Benchmarks

```bash
# Compile JS release bundle used by scripts & browser workbench
moon build --target js --release

# Run 107-case bidirectional PyArrow 27.0.0 golden interop suite
python scripts/verify_pyarrow_interop.py

# Run reproducible 5-codec + Bloom/PageIndex benchmark suite
node scripts/bench.mjs
```

### 4. Offline Browser Parquet Workbench v0.2

[`web/index.html`](web/index.html) is a single-file, zero-CDN, 100% offline Parquet studio powered directly by MoonBit's compiled ES module (`_build/js/release/build/js_api/js_api.js`):

```bash
moon build --target js --release
python -m http.server 8080
# Open http://localhost:8080/web/index.html
```

---

## 简体中文说明

**MoonParquet (`fure1303-max/moon_parquet`) v0.2.1** 是一个**纯 MoonBit、零第三方依赖**的 Apache Parquet v2 列式存储与分析引擎，原生支持 **WebAssembly / JavaScript（浏览器与 Node.js）/ Native** 全平台运行。

### v0.2 核心能力

1. **五种纯 MoonBit 压缩编解码器（零 C FFI / 零外部依赖）**：
   - 新增纯手写 **Zstandard (RFC 8878)** 编解码器（含 1/4 流 Huffman、FSE/RLE/Predefined/Repeat 序列、xxHash64 帧校验与 LZ77 压缩器）以及 **LZ4_RAW** 块压缩器；
   - 与原有 **Snappy**、**Gzip (DEFLATE+CRC32)**、**Uncompressed** 共同覆盖 Apache Parquet 全主流压缩栈（Zstd 压缩比 **3.28x**，LZ4_RAW 解码吞吐 **164,897 rows/s**）。
2. **Split-Block Bloom Filter（SBBF）+ Page Index 页级跳过（最高 191.22x 加速）**：
   - 严格按 Parquet 规范实现 256-bit 分块布隆过滤器（`XXHASH`）与 `ColumnIndex` / `OffsetIndex` 页级索引读写；
   - 在 10,000 行 × 6 列（10 RG × 5 页/RG，Zstd）基准测试中：当 `customer_id` 跨所有 Row Group 交错分布导致 Min/Max 无法剪枝时，**布隆过滤器精准剪枝 9/10 RG**、**Page Index 页级跳过非匹配数据页**，配合列裁剪实现 **191.22x** 查询加速（`724.12 ms → 3.79 ms`）。
3. **Google Dremel 嵌套数据引擎 + 完整逻辑类型 + 流式读写与分析算子**：
   - 完整实现 Dremel 重复级/定义级（Rep/Def Levels）拆解与重组，支持任意嵌套 `Struct`、`List<T>`、`List<Struct<...>>`、`Map<K, V>`（严格区分空列表 `[]` 与 `NULL`）；
   - 原生支持 `DATE`、`TIMESTAMP`、`TIME`、`DECIMAL`（含任意长度二进制补码）、`UUID`、`JSON` 与窄整型；
   - 提供 `ParquetFileReader` / `ParquetStreamWriter` 流式读写器，以及 `group_by`、`sort_by`、`distinct`、`inner_join`、`left_join` 列式分析算子。
4. **工业级双向互操作验证（PyArrow 27.0.0：107/107 全通过）**：
   - **PyArrow → MoonParquet（36/36 PASS）**：覆盖全部 5 种压缩算法、V1/V2 页、6 种显式编码、Page Index 页级跳过（实测跳过 24 页）、逻辑类型与 Dremel 嵌套表；
   - **MoonParquet → PyArrow（71/71 PASS）**：60 组（5 压缩 × 6 编码 × V1/V2）全矩阵 + 5 套内置演示数据集（含 Zstd+Bloom+PageIdx 与嵌套订单）+ 逻辑类型原生 Arrow 映射。
5. **纯离线浏览器 Parquet Workbench v0.2（`web/index.html`）**：
   - 单文件零外部依赖，集成 4 大交互面板：**行组/布隆/页索引剪枝实验室**、**Schema 与 Dremel 嵌套树检视器**、**GroupBy 聚合分析与 SVG 图表**、**浏览器内 5 压缩算法实时性能对比实验室**。

---

## License

Apache-2.0 — see [LICENSE](LICENSE).
