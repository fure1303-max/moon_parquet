# MoonParquet (`fure1303/moon_parquet`)

[![CI](https://github.com/fure1303-max/moon_parquet/actions/workflows/ci.yml/badge.svg)](https://github.com/fure1303-max/moon_parquet/actions/workflows/ci.yml)
[![MoonBit](https://img.shields.io/badge/MoonBit-v1.0--rc3-1D4ED8?style=flat-square)](https://www.moonbitlang.com/)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-059669?style=flat-square)](LICENSE)
[![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-0F766E?style=flat-square)](moon.mod)
[![PyArrow 27.0.0 Interop](https://img.shields.io/badge/PyArrow%2027.0.0%20Interop-71%2F71%20PASS-059669?style=flat-square)](scripts/verify_pyarrow_interop.py)
[![Targets](https://img.shields.io/badge/Targets-Wasm%20%7C%20JS%20%7C%20Native-334155?style=flat-square)](.github/workflows/ci.yml)

**A pure-MoonBit, zero-dependency Apache Parquet reader, writer, Thrift Compact codec, Snappy/Gzip compression suite, and columnar query engine** — running identically across WebAssembly, JavaScript (Browser & Node.js), and Native targets.

> [简体中文说明](#简体中文说明) | [Architecture](#architecture) | [Feature Matrix](#feature-matrix) | [PyArrow Interop (71/71)](#pyarrow-2700-bidirectional-interoperability-7171-pass) | [Benchmarks](#measured-benchmarks) | [Offline Browser Inspector](#offline-browser-parquet-inspector)

---

## Overview

`moon_parquet` implements the Apache Parquet binary format from the ground up in pure MoonBit with **zero external dependencies** (no C FFI, no third-party compression crates, no JS shims):

- **From-scratch Apache Thrift Compact Protocol** (`thrift`) for file footers, schemas, column chunk metadata, page headers, and statistics.
- **Pure-MoonBit Snappy & Gzip (RFC 1952 / DEFLATE RFC 1951)** compression & decompression (`compression`).
- **Complete Parquet V1 & V2 Encoding Suite** (`encoding`): `PLAIN`, `RLE_DICTIONARY` / `PLAIN_DICTIONARY`, `RLE` / `BIT_PACKED`, `DELTA_BINARY_PACKED`, `DELTA_LENGTH_BYTE_ARRAY`, `DELTA_BYTE_ARRAY`, and `BYTE_STREAM_SPLIT`.
- **Columnar Query Engine** (`moon_parquet`): true **Column Projection** (only reads requested column chunks) + **Row-Group Statistics Predicate Pushdown** (`can_prune_row_group` with `PARQUET-686` `column_orders` support) for up to **28.41x** query speedup + **Columnar GroupBy Aggregations** (`Table::group_by` with `Count`, `CountNonNull`, `Sum`, `Avg`, `Min`, `Max`).
- **100% Offline Browser Parquet Inspector** (`web/index.html`): drag-and-drop any local `.parquet` file, inspect row-group min/max statistics, toggle live column projection, run predicate pushdown queries, and export CSV directly in the browser via MoonBit's compiled ES module.

![MoonParquet Offline Browser Inspector — Live Column Projection & Row-Group Statistics Pushdown](docs/inspector-pushdown.png)

---

## Architecture

```text
+-------------------------------------------------------------------------+
|                    User Interfaces & Integration                        |
|   cmd/main (CLI Demo)   |   js_api (ESM/Node Bridge)   |  web/index.html|
+-------------------------+------------------------------+----------------+
                                      |
                                      v
+-------------------------------------------------------------------------+
|                   fure1303/moon_parquet (Query Engine)                  |
|  TableBuilder | Table | Writer (V1/V2 + Auto-Encoding) | Reader         |
|  Column Projection | Predicate Pushdown (can_prune_row_group)           |
+-------------------------------------------------------------------------+
                                      |
                                      v
+-------------------------------------------------------------------------+
|                format (Parquet Metadata & Schema Layer)                 |
|  PAR1 Footer | Schema Tree | DataPage V1 & V2 | Statistics | PARQUET-686|
+-------------------------+------------------------------+----------------+
            |                             |                     |
            v                             v                     v
+-----------------------+   +--------------------------+  +---------------+
|        thrift         |   |         encoding         |  |  compression  |
| TCompactProtocol      |   | PLAIN, RLE/BitPack,      |  | UNCOMPRESSED  |
| ZigZag + Varint       |   | RLE_DICTIONARY, DELTA_*, |  | SNAPPY        |
| Struct/List/Field I/O |   | BYTE_STREAM_SPLIT        |  | GZIP/DEFLATE  |
+-----------------------+   +--------------------------+  +---------------+
```

---

## Feature Matrix

| Layer | Capabilities |
| :--- | :--- |
| **Physical Types** | `BOOLEAN`, `INT32`, `INT64`, `FLOAT`, `DOUBLE`, `BYTE_ARRAY`, `FIXED_LEN_BYTE_ARRAY`, `INT96` (read) |
| **Logical & Converted Types** | `STRING`/`UTF8`, `DECIMAL`, `DATE`, `TIME`, `TIMESTAMP`, `INTEGER` (signed/unsigned 8–64), `JSON`, `BSON`, `UUID`, `FLOAT16`, `ENUM`, `LIST`, `MAP` |
| **Page Formats** | `DATA_PAGE` (V1), `DATA_PAGE_V2` (V2 with uncompressed repetition/definition levels), `DICTIONARY_PAGE` |
| **Encodings (Read & Write)** | `PLAIN`, `RLE_DICTIONARY` / `PLAIN_DICTIONARY`, `RLE`, `BIT_PACKED`, `DELTA_BINARY_PACKED`, `DELTA_LENGTH_BYTE_ARRAY`, `DELTA_BYTE_ARRAY`, `BYTE_STREAM_SPLIT` + smart `Auto` selector |
| **Compression Codecs** | `UNCOMPRESSED`, `SNAPPY` (pure MoonBit), `GZIP` (pure MoonBit RFC 1951/1952 DEFLATE + CRC32) |
| **Statistics & Ordering** | Per-column chunk `min_value` / `max_value` / `null_count`, `PARQUET-686` `column_orders` (`TYPE_DEFINED_ORDER`), UTF-8 unsigned byte comparison & NaN-safe float/double stats |
| **Query Optimizations** | **Column Projection** (skip non-projected column chunks), **Row-Group Predicate Pushdown** (`=`, `!=`, `<`, `<=`, `>`, `>=`, `BETWEEN`, `IN`, `IS NULL`, `IS NOT NULL`, `AND`, `OR`, `NOT`), `max_rows` early termination |
| **Columnar Aggregations** | Multi-key `Table::group_by` with deterministic first-seen key ordering, exact SQL `NULL` semantics, and 6 operators (`Count`, `CountNonNull`, `Sum`, `Avg`, `Min`, `Max`) outputting Parquet-writable `Table`s |
| **Output & Inspection** | Zero-copy footer inspection (`read_metadata`), schema tree formatter, `pretty_table`, `describe`, `to_csv`, `to_json` |

---

## PyArrow 27.0.0 Bidirectional Interoperability (`71/71 PASS`)

Verified end-to-end against **Apache Arrow / PyArrow 27.0.0** via [`scripts/verify_pyarrow_interop.py`](scripts/verify_pyarrow_interop.py) with **zero failures**:

| Direction | Cases | Coverage | Status |
| :--- | :---: | :--- | :---: |
| **Direction A: PyArrow → MoonParquet** | **28 / 28** | 8 physical/logical types × 3 codecs (`NONE`/`SNAPPY`/`GZIP`) × V1/V2 pages; explicit `PLAIN`, `RLE_DICTIONARY`, `DELTA_BINARY_PACKED`, `DELTA_LENGTH_BYTE_ARRAY`, `DELTA_BYTE_ARRAY`, `BYTE_STREAM_SPLIT`; edge cases (0-row, 1-row, all-null, dense/sparse/block nulls, multi-page 256B chunks, 5×200 multi-RG); UTF-8 & compound predicate pushdown + column projection | **PASS** |
| **Direction B: MoonParquet → PyArrow** | **43 / 43** | 36-case matrix (3 codecs × 6 encodings × V1/V2 pages); 3 built-in demo datasets (`telemetry`, `ecommerce`, `quant_ticks`); 4 edge cases (0-row, 1-row, all-null, 2,000-row multi-RG); full `ParquetFile` schema, value, and row-group `statistics` (`min`, `max`, `null_count`) verification | **PASS** |
| **Total** | **71 / 71** | Full bidirectional golden interoperability | **100% PASS** |

---

## Measured Benchmarks

Reproducible benchmark via `node scripts/bench.mjs` (10,000 rows × 6 columns, 10 row groups of 1,000 rows, JS release build, median of 5 runs after 2 warmups):

### Write & Compression Performance

| Codec | Output Size | Ratio vs Uncompressed | Median Time | Throughput |
| :--- | ---: | ---: | ---: | ---: |
| `UNCOMPRESSED` | 209.6 KB | 1.00x | 90.4 ms | 110,619 rows/s |
| `SNAPPY` | 91.5 KB | **2.29x** | 93.5 ms | **106,915 rows/s** |
| `GZIP` | 67.4 KB | **3.11x** | 127.6 ms | 78,370 rows/s |

### Metadata Inspection & Query Optimization (10,000 rows, Snappy, 10 Row Groups)

| Operation | Cols Projected | RGs Pruned | Rows Returned | Median Time | Speedup vs Full Scan |
| :--- | ---: | ---: | ---: | ---: | ---: |
| Footer Inspect (zero-copy metadata) | 0/6 | 10/10 | 0 | **3.85 ms** | **24.6x** |
| Full Scan (6/6 cols, 10/10 RGs) | 6/6 | 0/10 | 10,000 | 94.61 ms | 1.00x |
| Column Projection (2/6 cols, 10/10 RGs) | 2/6 | 0/10 | 10,000 | 32.10 ms | 2.95x |
| Predicate Pushdown (6/6 cols, prune 9/10 RGs) | 6/6 | 9/10 | 600 | 10.24 ms | 9.24x |
| **Projection + Pushdown (2/6 cols, prune 9/10 RGs)** | **2/6** | **9/10** | **600** | **3.33 ms** | **28.41x** |

---

## Quickstart

### 1. MoonBit Library Example

```moonbit
fn example() -> Unit raise @pq.ParquetError {
  // Build a typed columnar table
  let table = @pq.TableBuilder::new()
    .add_int64("id", [Some(1L), Some(2L), Some(3L)], nullable=false)
    .add_string("region", [Some("us-west"), Some("eu-central"), Some("ap-east")], nullable=false)
    .add_double("temp_c", [Some(21.5), None, Some(84.2)], nullable=true)
    .build()

  // Write Parquet with Snappy compression, smart Auto encoding, and statistics
  let bytes = @pq.write_parquet(table, config={
    ..@pq.WriterConfig::default(),
    codec: @compression.Codec::Snappy,
    encoding: @pq.ColumnEncoding::Auto,
    row_group_size: 1000,
    write_statistics: true,
  })

  // Query with Column Projection + Row-Group Statistics Predicate Pushdown
  let result = @pq.read_parquet_with_options(bytes, {
    columns: Some(["region", "temp_c"]),
    predicate: Some(@pq.Predicate::Gte("temp_c", @pq.Value::Double(80.0))),
    max_rows: Some(100),
  })

  // Aggregate by region (Count, Avg, Max) and print summary table
  let summary = result.table.group_by(["region"], [
    @pq.AggSpec::count("events"),
    @pq.AggSpec::avg("temp_c", "avg_temp_c"),
    @pq.AggSpec::max("temp_c", "max_temp_c"),
  ])
  println(summary.pretty_table())
}
```

### 2. Run Tests, CLI Demo & Examples

```bash
# Typecheck with warnings denied
moon check --deny-warn

# Run all unit & integration tests on Wasm and JS targets
moon test --target wasm
moon test --target js

# Run built-in CLI telemetry demo (shows Snappy ratio, schema tree, RG pushdown, pretty table)
moon run cmd/main --target js

# Run end-to-end analytics pipeline example (Snappy Parquet -> Pushdown -> Table::group_by -> Parquet)
moon run examples/analytics_pipeline --target js
```

### 3. Run PyArrow Interop Suite & Benchmarks

```bash
# Compile JS release bundle used by scripts & web inspector
moon build --target js --release

# Run 71-case bidirectional PyArrow golden interoperability suite (requires Python + pyarrow)
python scripts/verify_pyarrow_interop.py

# Run reproducible Node.js benchmark suite
node scripts/bench.mjs
```

### 4. Offline Browser Parquet Inspector

[`web/index.html`](web/index.html) is a single-file, zero-dependency, 100% offline Parquet workbench powered directly by MoonBit's compiled ES module (`_build/js/release/build/js_api/js_api.js`):

```bash
# 1. Build MoonParquet's JS ES module
moon build --target js --release

# 2. Serve the repository root locally (required for browser ES module imports)
python -m http.server 8080
# or: npx serve .

# 3. Open in your browser
# http://localhost:8080/web/index.html
```

Features in the browser workbench:
- Switch between 3 built-in multi-row-group Parquet demos (`Telemetry`, `E-Commerce`, `Quant Ticks`) or **drag & drop any local `.parquet` file**.
- Toggle checkboxes in **Schema & Column Projection** to skip decoding unprojected columns live.
- Run **Predicate Pushdown** filters (`=`, `!=`, `>`, `>=`, `<`, `<=`, `IS NULL`, `IS NOT NULL`) and watch individual Row Group cards turn from `SCANNED` to `PRUNED` using MoonBit's real `can_prune_row_group` engine.
- Inspect the Parquet **Schema Tree**, file metadata, and export query results to **CSV** or download `.parquet`.

---

## 简体中文说明

**MoonParquet (`fure1303/moon_parquet`)** 是一个**纯 MoonBit、零第三方依赖**的 Apache Parquet 读写与列式查询引擎，原生支持 **WebAssembly / JavaScript（浏览器与 Node.js）/ Native** 全平台运行。

### 核心亮点

1. **全栈零依赖自研实现**：
   - 从零手写 **Apache Thrift Compact Protocol** 编解码器（`thrift`）；
   - 从零实现纯 MoonBit **Snappy** 与 **Gzip（RFC 1951/1952 DEFLATE + CRC32）** 压缩解压算法（`compression`）；
   - 完整实现 Parquet **DataPage V1 / V2** 与 8 种主流编码：`PLAIN`、`RLE_DICTIONARY`、`RLE` / `BIT_PACKED`、`DELTA_BINARY_PACKED`、`DELTA_LENGTH_BYTE_ARRAY`、`DELTA_BYTE_ARRAY`、`BYTE_STREAM_SPLIT`，并提供智能 `Auto` 编码选择；
   - 遵循 `PARQUET-686` 规范写入 `column_orders` 与列块统计信息（`min_value` / `max_value` / `null_count`）。
2. **工业级双向互操作验证（PyArrow 27.0.0：71/71 全通过）**：
   - **PyArrow → MoonParquet（28/28 PASS）**：覆盖全部物理/逻辑类型、3 种压缩算法、V1/V2 页、全部显式编码、空表/单行/全空列/多页切分/多 Row Group、中文 UTF-8 与复合谓词下推；
   - **MoonParquet → PyArrow（43/43 PASS）**：36 组（压缩 × 编码 × 页版本）全矩阵 + 3 套内置业务数据集 + 4 项极端边界测试，并逐行、逐列块严格校验 PyArrow 解析出的值与统计信息。
3. **实测列裁剪与谓词下推性能（最高 28.41x 加速）**：
   - 在 10,000 行 × 6 列（10 个 Row Group）基准测试中：
     - **Snappy 压缩率 2.29x**，写入吞吐 **106,915 rows/s**；**Gzip 压缩率 3.11x**；
     - **Footer 零拷贝元数据探查仅需 3.85 ms**（相比全表扫描快 **24.6x**）；
     - **列裁剪（2/6 列）+ Row-Group 谓词下推（剪枝 9/10 RG）仅需 3.33 ms**，相对全表扫描提速 **28.41x**。
4. **纯离线浏览器 Parquet 分析工作台（`web/index.html`）**：
   - 单文件零外部 CDN 依赖，直接加载 MoonBit 编译出的原生 ES Module；
   - 支持一键切换 `Telemetry`、`E-Commerce`、`Quant Ticks` 三套内置多 Row Group 数据集，或直接拖拽任意本地 `.parquet` 文件；
   - 实时可视化展示每个 Row Group 的 `SCANNED` / `PRUNED` 剪枝状态、Min/Max 统计信息、动态列裁剪、Schema 树与 CSV 导出。

### 评审快速体验命令

```bash
# 1. 编译检查与 Wasm / JS 全量测试
moon check --deny-warn
moon test --target wasm
moon test --target js

# 2. 运行 CLI 演示程序与端到端聚合分析示例（列裁剪 + 谓词下推 + Table::group_by）
moon run cmd/main --target js
moon run examples/analytics_pipeline --target js

# 3. 构建 JS 产物并运行 PyArrow 71 项双向互操作测试 & 性能基准
moon build --target js --release
python scripts/verify_pyarrow_interop.py
node scripts/bench.mjs

# 4. 启动纯离线浏览器 Parquet Inspector
python -m http.server 8080
# 浏览器打开 http://localhost:8080/web/index.html
```

---

## License

Apache-2.0 — see [LICENSE](LICENSE).
