#!/usr/bin/env python3
"""
Bidirectional Golden Interoperability Test Suite: Apache Arrow (PyArrow) <-> MoonParquet.

Verifies:
  - Direction A (PyArrow -> MoonParquet): full type matrix, codecs, V1/V2 data pages,
    explicit Parquet encodings (PLAIN, RLE_DICTIONARY, DELTA_BINARY_PACKED,
    DELTA_LENGTH_BYTE_ARRAY, DELTA_BYTE_ARRAY, BYTE_STREAM_SPLIT), edge cases
    (0-row, 1-row, all-null, dense/sparse nulls, multi-page column chunks,
    multi-row-group), column projection, and row-group predicate pushdown.
  - Direction B (MoonParquet -> PyArrow): 36-case codec x encoding x page-version matrix,
    built-in demos (telemetry, ecommerce, quant_ticks), edge cases (0-row, 1-row,
    all-null, 2,000-row multi-RG), plus ParquetFile metadata & column statistics validation.

All temporary files live inside tempfile.TemporaryDirectory() so zero artifacts remain.
"""

from __future__ import annotations

import json
import math
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.parquet as pq

SCRIPT_DIR = Path(__file__).resolve().parent
NODE_CLI = SCRIPT_DIR / "moon_parquet_node.mjs"


@dataclass
class CaseResult:
    direction: str
    name: str
    passed: bool
    detail: str
    elapsed_ms: float


def run_node(args: list[str]) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(
        ["node", str(NODE_CLI), *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"node CLI failed (rc={proc.returncode}): {' '.join(args)}\n"
            f"STDERR: {proc.stderr.strip()}\nSTDOUT: {proc.stdout[:400]}"
        )
    return proc


def moon_inspect(parquet_path: Path) -> dict[str, Any]:
    proc = run_node(["inspect", str(parquet_path)])
    data = json.loads(proc.stdout)
    if not data.get("ok"):
        raise AssertionError(f"inspect_parquet_json error: {data.get('error')}")
    return data


def moon_query(
    parquet_path: Path, query: dict[str, Any] | None = None, tmp_dir: Path | None = None
) -> dict[str, Any]:
    if query is None:
        proc = run_node(["query", str(parquet_path)])
    else:
        q_str = json.dumps(query, ensure_ascii=False)
        if tmp_dir is not None and len(q_str) > 2000:
            q_file = tmp_dir / "_query.json"
            q_file.write_text(q_str, encoding="utf-8")
            proc = run_node(["query", str(parquet_path), str(q_file)])
        else:
            proc = run_node(["query", str(parquet_path), q_str])
    data = json.loads(proc.stdout)
    if not data.get("ok"):
        raise AssertionError(f"query_parquet_json error: {data.get('error')}")
    return data


def moon_write(spec: dict[str, Any], out_path: Path, tmp_dir: Path) -> None:
    spec_file = tmp_dir / f"{out_path.stem}_spec.json"
    spec_file.write_text(json.dumps(spec, ensure_ascii=False), encoding="utf-8")
    run_node(["write", str(spec_file), str(out_path)])


def moon_demo(name: str, out_path: Path) -> None:
    run_node(["demo", name, str(out_path)])


def moon_nested(parquet_path: Path, max_rows: int = 0) -> dict[str, Any]:
    proc = run_node(["nested", str(parquet_path), str(max_rows)])
    data = json.loads(proc.stdout)
    if not data.get("ok"):
        raise AssertionError(f"inspect_nested_parquet_json error: {data.get('error')}")
    return data


def assert_value_equal(
    actual: Any, expected: Any, arrow_type: pa.DataType, ctx: str
) -> None:
    if expected is None:
        if actual is not None:
            raise AssertionError(f"{ctx}: expected None, got {actual!r}")
        return
    if actual is None:
        raise AssertionError(f"{ctx}: expected {expected!r}, got None")

    if pa.types.is_boolean(arrow_type):
        if actual is not expected:
            raise AssertionError(f"{ctx}: expected bool {expected!r}, got {actual!r}")
    elif pa.types.is_int32(arrow_type) or pa.types.is_int64(arrow_type):
        if int(actual) != int(expected):
            raise AssertionError(f"{ctx}: expected int {expected!r}, got {actual!r}")
    elif pa.types.is_float32(arrow_type):
        if not math.isclose(float(actual), float(expected), rel_tol=1e-5, abs_tol=1e-6):
            raise AssertionError(f"{ctx}: expected float32 {expected!r}, got {actual!r}")
    elif pa.types.is_float64(arrow_type):
        if not math.isclose(float(actual), float(expected), rel_tol=1e-12, abs_tol=1e-12):
            raise AssertionError(f"{ctx}: expected float64 {expected!r}, got {actual!r}")
    elif pa.types.is_string(arrow_type) or pa.types.is_large_string(arrow_type):
        if str(actual) != str(expected):
            raise AssertionError(f"{ctx}: expected str {expected!r}, got {actual!r}")
    elif pa.types.is_binary(arrow_type) or pa.types.is_fixed_size_binary(arrow_type):
        expected_hex = "0x" + bytes(expected).hex()
        if actual != expected_hex:
            raise AssertionError(f"{ctx}: expected bytes {expected_hex!r}, got {actual!r}")
    else:
        if actual != expected:
            raise AssertionError(f"{ctx}: expected {expected!r}, got {actual!r}")


def verify_moon_matches_arrow_table(
    parquet_path: Path,
    expected_table: pa.Table,
    *,
    expected_row_groups: int | None = None,
    query: dict[str, Any] | None = None,
    tmp_dir: Path | None = None,
) -> dict[str, Any]:
    if query is None:
        meta = moon_inspect(parquet_path)
        if meta["num_rows"] != expected_table.num_rows:
            raise AssertionError(
                f"inspect num_rows={meta['num_rows']} != expected {expected_table.num_rows}"
            )
        if meta["num_columns"] != expected_table.num_columns:
            raise AssertionError(
                f"inspect num_columns={meta['num_columns']} != expected {expected_table.num_columns}"
            )
        if expected_row_groups is not None and meta["num_row_groups"] != expected_row_groups:
            raise AssertionError(
                f"inspect num_row_groups={meta['num_row_groups']} != expected {expected_row_groups}"
            )

    res = moon_query(parquet_path, query=query, tmp_dir=tmp_dir)
    rows = res["rows"]
    expected_rows = expected_table.to_pylist()
    if len(rows) != len(expected_rows):
        raise AssertionError(
            f"rows_returned={len(rows)} != expected {len(expected_rows)}"
        )

    schema = expected_table.schema
    col_names = [f.name for f in schema]
    actual_cols = [c["name"] for c in res["columns"]]
    if actual_cols != col_names:
        raise AssertionError(f"columns={actual_cols} != expected {col_names}")

    for r_idx, (act_row, exp_row) in enumerate(zip(rows, expected_rows)):
        for field in schema:
            assert_value_equal(
                act_row.get(field.name),
                exp_row.get(field.name),
                field.type,
                f"row={r_idx} col={field.name}",
            )
    return res


def make_full_type_arrow_table(n: int = 80) -> pa.Table:
    utf8_samples = [
        "上海-节点α",
        "北京🚀MoonBit",
        "東京-データ🔥",
        "café naïve résumé",
        "",
        "ascii-plain-value",
        "深圳_量子节点#42",
        "emoji-🌟✨🎯",
    ]
    c_bool: list[bool | None] = []
    c_i32: list[int | None] = []
    c_i64: list[int | None] = []
    c_f32: list[float | None] = []
    c_f64: list[float | None] = []
    c_str: list[str | None] = []
    c_bin: list[bytes | None] = []
    c_fix: list[bytes | None] = []

    for i in range(n):
        c_bool.append(None if i % 11 == 2 else (i % 3 == 0))
        c_i32.append(None if i % 9 == 4 else ((i - 40) * 137))
        c_i64.append(
            None if i % 13 == 5 else (1_700_000_000_000 + (i - 30) * 1_000_003)
        )
        c_f32.append(None if i % 7 == 3 else float(round((i - 25) * 0.25, 4)))
        c_f64.append(None if i % 8 == 6 else ((i - 35) * 1.125 + 0.000125))
        c_str.append(None if i % 10 == 7 else utf8_samples[i % len(utf8_samples)])
        c_bin.append(
            None
            if i % 12 == 8
            else (b"" if i % 24 == 0 else bytes([(i + j) % 256 for j in range((i % 7) + 1)]))
        )
        c_fix.append(
            None
            if i % 15 == 9
            else bytes([((i * 7 + j * 13) % 256) for j in range(16)])
        )

    schema = pa.schema(
        [
            pa.field("f_bool", pa.bool_(), nullable=True),
            pa.field("f_i32", pa.int32(), nullable=True),
            pa.field("f_i64", pa.int64(), nullable=True),
            pa.field("f_f32", pa.float32(), nullable=True),
            pa.field("f_f64", pa.float64(), nullable=True),
            pa.field("f_str", pa.string(), nullable=True),
            pa.field("f_bin", pa.binary(), nullable=True),
            pa.field("f_fix16", pa.binary(16), nullable=True),
        ]
    )
    return pa.table(
        {
            "f_bool": pa.array(c_bool, type=pa.bool_()),
            "f_i32": pa.array(c_i32, type=pa.int32()),
            "f_i64": pa.array(c_i64, type=pa.int64()),
            "f_f32": pa.array(c_f32, type=pa.float32()),
            "f_f64": pa.array(c_f64, type=pa.float64()),
            "f_str": pa.array(c_str, type=pa.string()),
            "f_bin": pa.array(c_bin, type=pa.binary()),
            "f_fix16": pa.array(c_fix, type=pa.binary(16)),
        },
        schema=schema,
    )


def run_direction_a(tmp: Path) -> list[CaseResult]:
    results: list[CaseResult] = []

    def record(name: str, fn) -> None:
        t0 = time.perf_counter()
        try:
            detail = fn()
            results.append(
                CaseResult("A (PyArrow->Moon)", name, True, detail or "OK", (time.perf_counter() - t0) * 1000)
            )
        except Exception as exc:
            results.append(
                CaseResult("A (PyArrow->Moon)", name, False, str(exc), (time.perf_counter() - t0) * 1000)
            )

    full_tbl = make_full_type_arrow_table(80)

    # 1. Full type matrix: 5 codecs (incl. LZ4_RAW & ZSTD) x 2 page versions = 10 cases
    for codec in ["NONE", "SNAPPY", "GZIP", "LZ4_RAW", "ZSTD"]:
        for ver in ["1.0", "2.0"]:
            case_name = f"full_types_{codec.lower()}_v{ver[0]}"

            def _run(c=codec, v=ver, nm=case_name) -> str:
                p = tmp / f"a_{nm}.parquet"
                pq.write_table(
                    full_tbl,
                    p,
                    compression=c,
                    data_page_version=v,
                )
                verify_moon_matches_arrow_table(p, full_tbl, expected_row_groups=1)
                return f"80 rows x 8 cols ({c}, v{v})"

            record(case_name, _run)

    # 2. Explicit PyArrow encodings on both V1 and V2 = 12 cases
    for ver in ["1.0", "2.0"]:
        vtag = f"v{ver[0]}"

        # 2a. PLAIN (all types, use_dictionary=False)
        def _plain(v=ver, vt=vtag) -> str:
            p = tmp / f"a_enc_plain_{vt}.parquet"
            pq.write_table(
                full_tbl,
                p,
                compression="SNAPPY",
                use_dictionary=False,
                column_encoding="PLAIN",
                data_page_version=v,
            )
            verify_moon_matches_arrow_table(p, full_tbl)
            return f"PLAIN 8 cols ({vt})"

        record(f"enc_PLAIN_{vtag}", _plain)

        # 2b. RLE_DICTIONARY (repeated values across types)
        def _dict(v=ver, vt=vtag) -> str:
            tbl = pa.table(
                {
                    "k_i32": pa.array([10, 20, 30, None, 10, 20] * 20, type=pa.int32()),
                    "k_i64": pa.array([100000, -200000, None, 100000] * 30, type=pa.int64()),
                    "k_f32": pa.array([1.5, 2.5, None, 1.5] * 30, type=pa.float32()),
                    "k_f64": pa.array([3.14159, -2.71828, None, 3.14159] * 30, type=pa.float64()),
                    "k_str": pa.array(["上海-节点α", "北京🚀", None, "上海-节点α"] * 30, type=pa.string()),
                    "k_bin": pa.array([b"\xde\xad", b"\xbe\xef", None, b"\xde\xad"] * 30, type=pa.binary()),
                }
            )
            p = tmp / f"a_enc_rle_dict_{vt}.parquet"
            pq.write_table(
                tbl,
                p,
                compression="SNAPPY",
                use_dictionary=True,
                data_page_version=v,
            )
            verify_moon_matches_arrow_table(p, tbl)
            return f"RLE_DICTIONARY 120 rows ({vt})"

        record(f"enc_RLE_DICTIONARY_{vtag}", _dict)

        # 2c. DELTA_BINARY_PACKED (int32 & int64)
        def _dbp(v=ver, vt=vtag) -> str:
            n = 150
            tbl = pa.table(
                {
                    "id32": pa.array(
                        [None if i % 13 == 0 else (-50000 + i * 313 - (i % 7) * 900) for i in range(n)],
                        type=pa.int32(),
                    ),
                    "id64": pa.array(
                        [None if i % 17 == 1 else (9_000_000_000_000 - i * 1_000_007) for i in range(n)],
                        type=pa.int64(),
                    ),
                }
            )
            p = tmp / f"a_enc_dbp_{vt}.parquet"
            pq.write_table(
                tbl,
                p,
                compression="NONE",
                use_dictionary=False,
                column_encoding={"id32": "DELTA_BINARY_PACKED", "id64": "DELTA_BINARY_PACKED"},
                data_page_version=v,
            )
            verify_moon_matches_arrow_table(p, tbl)
            return f"DELTA_BINARY_PACKED i32/i64 ({vt})"

        record(f"enc_DELTA_BINARY_PACKED_{vtag}", _dbp)

        # 2d. DELTA_LENGTH_BYTE_ARRAY (string & binary)
        def _dlba(v=ver, vt=vtag) -> str:
            n = 100
            tbl = pa.table(
                {
                    "s": pa.array(
                        [None if i % 9 == 0 else ("" if i % 15 == 1 else f"上海-节点α-{i:04d}-🚀") for i in range(n)],
                        type=pa.string(),
                    ),
                    "b": pa.array(
                        [None if i % 11 == 2 else bytes([(i + k) % 256 for k in range(i % 12)]) for i in range(n)],
                        type=pa.binary(),
                    ),
                }
            )
            p = tmp / f"a_enc_dlba_{vt}.parquet"
            pq.write_table(
                tbl,
                p,
                compression="SNAPPY",
                use_dictionary=False,
                column_encoding={"s": "DELTA_LENGTH_BYTE_ARRAY", "b": "DELTA_LENGTH_BYTE_ARRAY"},
                data_page_version=v,
            )
            verify_moon_matches_arrow_table(p, tbl)
            return f"DELTA_LENGTH_BYTE_ARRAY str/bin ({vt})"

        record(f"enc_DELTA_LENGTH_BYTE_ARRAY_{vtag}", _dlba)

        # 2e. DELTA_BYTE_ARRAY (string & binary with shared prefixes & empty strings)
        def _dba(v=ver, vt=vtag) -> str:
            n = 100
            prefixes = ["org.apache.parquet.v2.", "上海-节点α/cluster/", "moonbit::pkg::", ""]
            tbl = pa.table(
                {
                    "s": pa.array(
                        [
                            None
                            if i % 10 == 3
                            else ("" if i % 20 == 0 else f"{prefixes[i % len(prefixes)]}item_{i:03d}")
                            for i in range(n)
                        ],
                        type=pa.string(),
                    ),
                    "b": pa.array(
                        [
                            None
                            if i % 12 == 5
                            else (b"" if i % 24 == 0 else b"\xaa\xbb\xcc" + bytes([i % 256, (i * 3) % 256]))
                            for i in range(n)
                        ],
                        type=pa.binary(),
                    ),
                }
            )
            p = tmp / f"a_enc_dba_{vt}.parquet"
            pq.write_table(
                tbl,
                p,
                compression="GZIP",
                use_dictionary=False,
                column_encoding={"s": "DELTA_BYTE_ARRAY", "b": "DELTA_BYTE_ARRAY"},
                data_page_version=v,
            )
            verify_moon_matches_arrow_table(p, tbl)
            return f"DELTA_BYTE_ARRAY str/bin ({vt})"

        record(f"enc_DELTA_BYTE_ARRAY_{vtag}", _dba)

        # 2f. BYTE_STREAM_SPLIT (float32, float64, int32, int64)
        def _bss(v=ver, vt=vtag) -> str:
            n = 120
            tbl = pa.table(
                {
                    "f32": pa.array(
                        [None if i % 9 == 0 else float(round((i - 60) * 0.375, 4)) for i in range(n)],
                        type=pa.float32(),
                    ),
                    "f64": pa.array(
                        [None if i % 11 == 1 else ((i - 60) * 1.625 + 0.00025) for i in range(n)],
                        type=pa.float64(),
                    ),
                    "i32": pa.array(
                        [None if i % 13 == 2 else (-100000 + i * 7919) for i in range(n)],
                        type=pa.int32(),
                    ),
                    "i64": pa.array(
                        [None if i % 15 == 3 else (5_000_000_000 - i * 1234567) for i in range(n)],
                        type=pa.int64(),
                    ),
                }
            )
            p = tmp / f"a_enc_bss_{vt}.parquet"
            pq.write_table(
                tbl,
                p,
                compression="SNAPPY",
                use_dictionary=False,
                column_encoding={
                    "f32": "BYTE_STREAM_SPLIT",
                    "f64": "BYTE_STREAM_SPLIT",
                    "i32": "BYTE_STREAM_SPLIT",
                    "i64": "BYTE_STREAM_SPLIT",
                },
                data_page_version=v,
            )
            verify_moon_matches_arrow_table(p, tbl)
            return f"BYTE_STREAM_SPLIT f32/f64/i32/i64 ({vt})"

        record(f"enc_BYTE_STREAM_SPLIT_{vtag}", _bss)

    # 3. Edge cases = 7 cases
    def _empty_table() -> str:
        tbl = make_full_type_arrow_table(0)
        p = tmp / "a_edge_empty.parquet"
        pq.write_table(tbl, p)
        verify_moon_matches_arrow_table(p, tbl)
        return "0 rows x 8 cols"

    record("edge_0_rows", _empty_table)

    def _one_row() -> str:
        tbl = make_full_type_arrow_table(1)
        p = tmp / "a_edge_one_row.parquet"
        pq.write_table(tbl, p, compression="GZIP", data_page_version="2.0")
        verify_moon_matches_arrow_table(p, tbl, expected_row_groups=1)
        return "1 row x 8 cols"

    record("edge_1_row", _one_row)

    def _all_null() -> str:
        n = 50
        tbl = pa.table(
            {
                "n_bool": pa.array([None] * n, type=pa.bool_()),
                "n_i32": pa.array([None] * n, type=pa.int32()),
                "n_i64": pa.array([None] * n, type=pa.int64()),
                "n_f64": pa.array([None] * n, type=pa.float64()),
                "n_str": pa.array([None] * n, type=pa.string()),
                "n_bin": pa.array([None] * n, type=pa.binary()),
            }
        )
        p = tmp / "a_edge_all_null.parquet"
        pq.write_table(tbl, p, compression="SNAPPY", data_page_version="1.0")
        verify_moon_matches_arrow_table(p, tbl)
        return "50 all-null rows x 6 cols"

    record("edge_all_null_columns", _all_null)

    def _dense_sparse_nulls() -> str:
        n = 200
        # dense nulls (~90% null), sparse nulls (~2% null), alternating nulls, leading/trailing runs
        tbl = pa.table(
            {
                "dense_null": pa.array([i if i % 10 == 0 else None for i in range(n)], type=pa.int32()),
                "sparse_null": pa.array([None if i in (0, 99, 199) else f"val-{i}" for i in range(n)], type=pa.string()),
                "alternating": pa.array([None if i % 2 == 1 else (i % 4 == 0) for i in range(n)], type=pa.bool_()),
                "block_nulls": pa.array([None if (i < 40 or i >= 160) else float(i * 0.5) for i in range(n)], type=pa.float64()),
            }
        )
        p = tmp / "a_edge_null_patterns.parquet"
        pq.write_table(tbl, p, compression="SNAPPY", data_page_version="2.0")
        verify_moon_matches_arrow_table(p, tbl)
        return "200 rows dense/sparse/block null patterns"

    record("edge_dense_sparse_nulls", _dense_sparse_nulls)

    # Multi-page column chunks (data_page_size=256 forcing many pages inside one column chunk)
    for ver in ["1.0", "2.0"]:
        vtag = f"v{ver[0]}"

        def _multipage(v=ver, vt=vtag) -> str:
            n = 600
            tbl = pa.table(
                {
                    "idx": pa.array([i for i in range(n)], type=pa.int64()),
                    "payload": pa.array(
                        [None if i % 13 == 0 else f"page-chunk-上海-{i:04d}-padding-payload" for i in range(n)],
                        type=pa.string(),
                    ),
                    "metric": pa.array(
                        [None if i % 17 == 2 else (i * 0.75 - 100.0) for i in range(n)],
                        type=pa.float64(),
                    ),
                    "flag": pa.array([i % 5 == 0 for i in range(n)], type=pa.bool_()),
                }
            )
            p = tmp / f"a_edge_multipage_{vt}.parquet"
            pq.write_table(
                tbl,
                p,
                compression="SNAPPY",
                use_dictionary=False,
                data_page_size=256,
                data_page_version=v,
                row_group_size=n,
            )
            verify_moon_matches_arrow_table(p, tbl, expected_row_groups=1)
            return f"600 rows, data_page_size=256 ({vt})"

        record(f"edge_multi_page_chunk_{vtag}", _multipage)

    # Multi-row-group table: 5 row groups x 200 rows = 1,000 rows
    multi_rg_path = tmp / "a_multi_rg_1000.parquet"
    n_mrg = 1000
    regions = ["ap-east", "eu-central", "sa-east", "us-east", "us-west"]
    multi_rg_tbl = pa.table(
        {
            "id": pa.array([i for i in range(n_mrg)], type=pa.int64()),
            "rg_bucket": pa.array([i // 200 for i in range(n_mrg)], type=pa.int32()),
            "region": pa.array([regions[i // 200] for i in range(n_mrg)], type=pa.string()),
            "city_cn": pa.array(
                [
                    ["上海-节点α", "法兰克福-节点β", "圣保罗-节点γ", "弗吉尼亚-节点δ", "硅谷-节点ε"][i // 200]
                    for i in range(n_mrg)
                ],
                type=pa.string(),
            ),
            "temp_c": pa.array(
                [
                    None if i % 25 == 7 else float((i // 200) * 20.0 + (i % 200) * 0.05)
                    for i in range(n_mrg)
                ],
                type=pa.float64(),
            ),
            "active": pa.array([(i // 200) >= 3 and (i % 2 == 0) for i in range(n_mrg)], type=pa.bool_()),
        }
    )
    pq.write_table(
        multi_rg_tbl,
        multi_rg_path,
        compression="SNAPPY",
        row_group_size=200,
        write_statistics=True,
    )

    def _multi_rg_full() -> str:
        verify_moon_matches_arrow_table(multi_rg_path, multi_rg_tbl, expected_row_groups=5)
        return "5 row groups x 200 rows = 1,000 rows"

    record("edge_multi_row_group_5x200", _multi_rg_full)

    # 4. Column Projection & Row-Group Statistics Predicate Pushdown = 3 cases
    def _pushdown_numeric() -> str:
        q = {
            "columns": ["id", "temp_c"],
            "predicate": {
                "and": [
                    {"col": "id", "op": "gte", "value": 650},
                    {"col": "id", "op": "lt", "value": 780},
                ]
            },
        }
        mask = pc.and_(
            pc.greater_equal(multi_rg_tbl["id"], 650),
            pc.less(multi_rg_tbl["id"], 780),
        )
        expected = multi_rg_tbl.filter(mask).select(["id", "temp_c"])
        res = verify_moon_matches_arrow_table(multi_rg_path, expected, query=q)
        st = res["stats"]
        if st["row_groups_pruned"] != 4:
            raise AssertionError(f"expected 4 pruned row groups, got {st}")
        if st["columns_projected"] != 2:
            raise AssertionError(f"expected columns_projected=2, got {st}")
        return f"pruned {st['row_groups_pruned']}/5 RGs, projected 2/6 cols, {st['rows_returned']} rows"

    record("pushdown_numeric_range_and_projection", _pushdown_numeric)

    def _pushdown_utf8_eq() -> str:
        q = {
            "columns": ["id", "city_cn", "active"],
            "predicate": {"col": "city_cn", "op": "eq", "value": "上海-节点α"},
        }
        mask = pc.equal(multi_rg_tbl["city_cn"], "上海-节点α")
        expected = multi_rg_tbl.filter(mask).select(["id", "city_cn", "active"])
        res = verify_moon_matches_arrow_table(multi_rg_path, expected, query=q)
        st = res["stats"]
        if st["row_groups_pruned"] < 1:
            raise AssertionError(f"expected row_groups_pruned > 0, got {st}")
        if st["columns_projected"] != 3:
            raise AssertionError(f"expected columns_projected=3, got {st}")
        return f"pruned {st['row_groups_pruned']}/5 RGs, projected 3/6 cols, {st['rows_returned']} rows"

    record("pushdown_utf8_eq_and_projection", _pushdown_utf8_eq)

    def _pushdown_between_compound() -> str:
        q = {
            "columns": ["id", "region", "temp_c"],
            "predicate": {
                "and": [
                    {"col": "temp_c", "op": "between", "value": 82.0, "value2": 88.5},
                    {"col": "active", "op": "eq", "value": True},
                ]
            },
        }
        mask = pc.and_(
            pc.and_(
                pc.greater_equal(multi_rg_tbl["temp_c"], 82.0),
                pc.less_equal(multi_rg_tbl["temp_c"], 88.5),
            ),
            pc.equal(multi_rg_tbl["active"], True),
        )
        expected = multi_rg_tbl.filter(mask).select(["id", "region", "temp_c"])
        res = verify_moon_matches_arrow_table(multi_rg_path, expected, query=q)
        st = res["stats"]
        if st["row_groups_pruned"] != 4:
            raise AssertionError(f"expected 4 pruned row groups, got {st}")
        if st["columns_projected"] != 3:
            raise AssertionError(f"expected columns_projected=3, got {st}")
        return f"pruned {st['row_groups_pruned']}/5 RGs, projected 3/6 cols, {st['rows_returned']} rows"

    record("pushdown_between_compound_and_projection", _pushdown_between_compound)

    # 5. v0.2 Features (PyArrow -> MoonParquet): Page Index skipping, Logical Types,
    #    Dremel Nested Struct/List/Map, and GroupBy+Sort analytics = 4 cases
    def _v02_page_index_skip() -> str:
        n = 500
        tbl = pa.table(
            {
                "seq": pa.array([i * 10 for i in range(n)], type=pa.int64()),
                "tag": pa.array([f"item-{i:04d}-padding-for-multi-page" for i in range(n)], type=pa.string()),
                "val": pa.array([None if i % 25 == 0 else float(i * 0.5) for i in range(n)], type=pa.float64()),
            }
        )
        p = tmp / "a_v02_page_index.parquet"
        pq.write_table(
            tbl,
            p,
            compression="ZSTD",
            use_dictionary=False,
            data_page_size=256,
            write_batch_size=50,
            write_page_index=True,
            row_group_size=n,
        )
        q = {
            "columns": ["seq", "tag", "val"],
            "predicate": {"col": "seq", "op": "between", "value": 2400, "value2": 2550},
        }
        mask = pc.and_(pc.greater_equal(tbl["seq"], 2400), pc.less_equal(tbl["seq"], 2550))
        expected = tbl.filter(mask)
        res = verify_moon_matches_arrow_table(p, expected, query=q)
        st = res["stats"]
        if st.get("pages_skipped", 0) <= 0:
            raise AssertionError(f"expected pages_skipped > 0 from PyArrow Page Index, got {st}")
        return f"ZSTD multi-page PyArrow file: skipped {st['pages_skipped']} pages, {st['rows_returned']} rows exact"

    record("v02_page_index_skipping_zstd", _v02_page_index_skip)

    def _v02_logical_types() -> str:
        import datetime
        from decimal import Decimal

        dates = [datetime.date(1969, 12, 31), datetime.date(1970, 1, 1), datetime.date(2024, 2, 29), None]
        ts_ms = [
            datetime.datetime(2025, 1, 1, 0, 0, 0, tzinfo=datetime.timezone.utc),
            datetime.datetime(2025, 6, 15, 12, 30, 45, 123000, tzinfo=datetime.timezone.utc),
            None,
            datetime.datetime(1969, 12, 31, 23, 59, 59, 500000, tzinfo=datetime.timezone.utc),
        ]
        decs = [Decimal("12345.67"), Decimal("-0.05"), Decimal("0.00"), None]
        tbl = pa.table(
            {
                "d": pa.array(dates, type=pa.date32()),
                "ts": pa.array(ts_ms, type=pa.timestamp("ms", tz="UTC")),
                "amt": pa.array(decs, type=pa.decimal128(12, 2)),
            }
        )
        p = tmp / "a_v02_logical_types.parquet"
        pq.write_table(tbl, p, compression="ZSTD")
        res = moon_query(p)
        rows = res["rows"]
        if rows[0]["d"] != "1969-12-31" or rows[2]["d"] != "2024-02-29" or rows[3]["d"] is not None:
            raise AssertionError(f"DATE mismatch: {rows}")
        if rows[0]["ts"] != "2025-01-01T00:00:00.000Z" or rows[1]["ts"] != "2025-06-15T12:30:45.123Z":
            raise AssertionError(f"TIMESTAMP mismatch: {rows}")
        if rows[0]["amt"] != "12345.67" or rows[1]["amt"] != "-0.05" or rows[2]["amt"] != "0.00":
            raise AssertionError(f"DECIMAL mismatch: {rows}")
        return "DATE32 (pre-1970 + leap), TIMESTAMP(ms,UTC), DECIMAL128(12,2) exact"

    record("v02_logical_types_date_ts_decimal", _v02_logical_types)

    def _v02_nested_dremel() -> str:
        item_type = pa.struct([("sku", pa.string()), ("qty", pa.int32())])
        tbl = pa.table(
            {
                "id": pa.array([1, 2, 3, 4], type=pa.int64()),
                "user": pa.array(
                    [{"name": "Alice", "age": 30}, None, {"name": "Bob", "age": None}, {"name": "Chen", "age": 25}],
                    type=pa.struct([("name", pa.string()), ("age", pa.int32())]),
                ),
                "tags": pa.array([["a", "b"], [], None, ["zstd"]], type=pa.list_(pa.string())),
                "items": pa.array(
                    [
                        [{"sku": "S1", "qty": 2}, {"sku": "S2", "qty": 5}],
                        [],
                        None,
                        [{"sku": "S3", "qty": 1}],
                    ],
                    type=pa.list_(item_type),
                ),
                "meta": pa.array(
                    [[("k1", 10), ("k2", 20)], [], None, [("z", 99)]],
                    type=pa.map_(pa.string(), pa.int64()),
                ),
            }
        )
        p = tmp / "a_v02_nested_dremel.parquet"
        pq.write_table(tbl, p, compression="ZSTD", row_group_size=2)
        res = moon_nested(p)
        rows = res["rows"]
        if len(rows) != 4:
            raise AssertionError(f"expected 4 nested rows, got {len(rows)}")
        if rows[0]["user"]["name"] != "Alice" or rows[1]["user"] is not None:
            raise AssertionError(f"Struct mismatch: {rows}")
        if rows[0]["tags"] != ["a", "b"] or rows[1]["tags"] != [] or rows[2]["tags"] is not None:
            raise AssertionError(f"List empty vs null mismatch: {rows}")
        if len(rows[0]["items"]) != 2 or rows[0]["items"][1]["sku"] != "S2" or rows[1]["items"] != []:
            raise AssertionError(f"List<Struct> mismatch: {rows}")
        if rows[0]["meta"] != {"k1": 10, "k2": 20} or rows[2]["meta"] is not None:
            raise AssertionError(f"Map mismatch: {rows}")
        return "Struct + List<String> + List<Struct> + Map<String,Int64> (ZSTD, 2 RGs) exact"

    record("v02_nested_dremel_struct_list_map", _v02_nested_dremel)

    def _v02_groupby_sort_analytics() -> str:
        q = {
            "group_by": {
                "keys": ["region"],
                "aggs": [
                    {"op": "count", "alias": "cnt"},
                    {"op": "avg", "col": "temp_c", "alias": "avg_temp"},
                ],
            },
            "sort_by": [{"col": "avg_temp", "asc": False}],
        }
        res = moon_query(multi_rg_path, query=q)
        rows = res["rows"]
        if len(rows) != 5:
            raise AssertionError(f"expected 5 region groups, got {len(rows)}")
        if rows[0]["region"] != "us-west" or rows[-1]["region"] != "ap-east":
            raise AssertionError(f"sort_by DESC order wrong: {rows}")
        if rows[0]["cnt"] != 200:
            raise AssertionError(f"expected cnt=200 per region, got {rows[0]}")
        return "GroupBy + Sort DESC on 1,000-row multi-RG table exact"

    record("v02_groupby_and_sort_analytics", _v02_groupby_sort_analytics)

    return results


def make_moon_rich_spec(
    *,
    codec: str,
    encoding: str,
    data_page_v2: bool,
    num_rows: int = 120,
    row_group_size: int = 50,
) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    schema = [
        {"name": "c_bool", "type": "bool", "nullable": True},
        {"name": "c_i32", "type": "int32", "nullable": True},
        {"name": "c_i64", "type": "int64", "nullable": True},
        {"name": "c_f32", "type": "float", "nullable": True},
        {"name": "c_f64", "type": "double", "nullable": True},
        {"name": "c_str", "type": "string", "nullable": True},
        {"name": "c_bin", "type": "binary", "nullable": True},
        {"name": "c_fix8", "type": "fixed_binary", "length": 8, "nullable": True},
    ]
    strings = [
        "上海-节点α",
        "上海-节点β",
        "北京🚀MoonBit",
        "東京-データ🔥",
        "",
        "plain-ascii",
    ]
    rows: list[dict[str, Any]] = []
    for i in range(num_rows):
        rows.append(
            {
                "c_bool": None if i % 11 == 3 else (i % 2 == 0),
                "c_i32": None if i % 9 == 2 else (-10000 + i * 257),
                "c_i64": None if i % 13 == 4 else (-5_000_000_000 + i * 1_000_033),
                "c_f32": None if i % 7 == 1 else float(round((i - 60) * 0.5, 4)),
                "c_f64": None if i % 8 == 5 else ((i - 60) * 1.375 + 0.0005),
                "c_str": None if i % 10 == 6 else strings[i % len(strings)],
                "c_bin": None
                if i % 12 == 7
                else "0x" + bytes([(i + j) % 256 for j in range((i % 5) + 1)]).hex(),
                "c_fix8": None
                if i % 14 == 8
                else "0x" + bytes([((i * 5 + j * 11) % 256) for j in range(8)]).hex(),
            }
        )
    spec = {
        "schema": schema,
        "rows": rows,
        "codec": codec,
        "encoding": encoding,
        "row_group_size": row_group_size,
        "data_page_v2": data_page_v2,
        "write_statistics": True,
    }
    return spec, rows


def verify_pyarrow_reads_moon_file(
    parquet_path: Path,
    schema_spec: list[dict[str, Any]],
    expected_rows: list[dict[str, Any]],
    row_group_size: int,
) -> str:
    with pq.ParquetFile(parquet_path) as pf:
        md = pf.metadata
        table = pf.read()

    expected_num_rows = len(expected_rows)
    if md.num_rows != expected_num_rows:
        raise AssertionError(f"metadata.num_rows={md.num_rows} != {expected_num_rows}")
    if md.num_columns != len(schema_spec):
        raise AssertionError(f"metadata.num_columns={md.num_columns} != {len(schema_spec)}")

    expected_rgs = 0 if expected_num_rows == 0 else math.ceil(expected_num_rows / row_group_size)
    if md.num_row_groups != expected_rgs:
        raise AssertionError(f"metadata.num_row_groups={md.num_row_groups} != {expected_rgs}")

    # Validate row-group statistics metadata
    row_offset = 0
    for rg_idx in range(md.num_row_groups):
        rg_md = md.row_group(rg_idx)
        rg_slice = expected_rows[row_offset : row_offset + rg_md.num_rows]
        row_offset += rg_md.num_rows
        for col_idx, col_def in enumerate(schema_spec):
            cname = col_def["name"]
            ctype = col_def["type"]
            col_md = rg_md.column(col_idx)
            st = col_md.statistics
            if st is None:
                raise AssertionError(f"rg={rg_idx} col={cname}: missing statistics")

            col_vals = [r[cname] for r in rg_slice]
            expected_nulls = sum(1 for v in col_vals if v is None)
            if st.null_count != expected_nulls:
                raise AssertionError(
                    f"rg={rg_idx} col={cname}: statistics.null_count={st.null_count} != {expected_nulls}"
                )

            non_null = [v for v in col_vals if v is not None]
            if len(non_null) > 0:
                if not st.has_min_max:
                    raise AssertionError(f"rg={rg_idx} col={cname}: expected has_min_max=True")
                if ctype in ("binary", "fixed_binary"):
                    raw_vals = [bytes.fromhex(v[2:]) for v in non_null]
                    exp_min, exp_max = min(raw_vals), max(raw_vals)
                    if bytes(st.min) != exp_min or bytes(st.max) != exp_max:
                        raise AssertionError(
                            f"rg={rg_idx} col={cname}: stats min/max=({st.min!r},{st.max!r}) != ({exp_min!r},{exp_max!r})"
                        )
                elif ctype == "float":
                    exp_min, exp_max = min(non_null), max(non_null)
                    if not (
                        math.isclose(st.min, exp_min, rel_tol=1e-5, abs_tol=1e-6)
                        and math.isclose(st.max, exp_max, rel_tol=1e-5, abs_tol=1e-6)
                    ):
                        raise AssertionError(
                            f"rg={rg_idx} col={cname}: float stats ({st.min},{st.max}) != ({exp_min},{exp_max})"
                        )
                elif ctype == "double":
                    exp_min, exp_max = min(non_null), max(non_null)
                    if not (
                        math.isclose(st.min, exp_min, rel_tol=1e-12, abs_tol=1e-12)
                        and math.isclose(st.max, exp_max, rel_tol=1e-12, abs_tol=1e-12)
                    ):
                        raise AssertionError(
                            f"rg={rg_idx} col={cname}: double stats ({st.min},{st.max}) != ({exp_min},{exp_max})"
                        )
                else:
                    exp_min, exp_max = min(non_null), max(non_null)
                    if st.min != exp_min or st.max != exp_max:
                        raise AssertionError(
                            f"rg={rg_idx} col={cname}: stats ({st.min!r},{st.max!r}) != ({exp_min!r},{exp_max!r})"
                        )

    # Validate full decoded table values
    if table.num_rows != expected_num_rows:
        raise AssertionError(f"table.num_rows={table.num_rows} != {expected_num_rows}")
    actual_rows = table.to_pylist()

    for r_idx, (act, exp) in enumerate(zip(actual_rows, expected_rows)):
        for col_def in schema_spec:
            cname = col_def["name"]
            ctype = col_def["type"]
            av = act[cname]
            ev = exp[cname]
            if ev is None:
                if av is not None:
                    raise AssertionError(f"row={r_idx} col={cname}: expected None, got {av!r}")
                continue
            if av is None:
                raise AssertionError(f"row={r_idx} col={cname}: expected {ev!r}, got None")
            if ctype in ("binary", "fixed_binary"):
                eb = bytes.fromhex(ev[2:])
                if bytes(av) != eb:
                    raise AssertionError(f"row={r_idx} col={cname}: {av!r} != {eb!r}")
            elif ctype == "float":
                if not math.isclose(float(av), float(ev), rel_tol=1e-5, abs_tol=1e-6):
                    raise AssertionError(f"row={r_idx} col={cname}: {av!r} != {ev!r}")
            elif ctype == "double":
                if not math.isclose(float(av), float(ev), rel_tol=1e-12, abs_tol=1e-12):
                    raise AssertionError(f"row={r_idx} col={cname}: {av!r} != {ev!r}")
            else:
                if av != ev:
                    raise AssertionError(f"row={r_idx} col={cname}: {av!r} != {ev!r}")

    return f"{expected_num_rows} rows, {md.num_row_groups} RGs, stats+values exact"


def run_direction_b(tmp: Path) -> list[CaseResult]:
    results: list[CaseResult] = []

    def record(name: str, fn) -> None:
        t0 = time.perf_counter()
        try:
            detail = fn()
            results.append(
                CaseResult("B (Moon->PyArrow)", name, True, detail or "OK", (time.perf_counter() - t0) * 1000)
            )
        except Exception as exc:
            results.append(
                CaseResult("B (Moon->PyArrow)", name, False, str(exc), (time.perf_counter() - t0) * 1000)
            )

    # 1. Full 60-case matrix: 5 codecs (incl. LZ4_RAW & ZSTD) x 6 encodings x 2 page versions
    codecs = ["uncompressed", "snappy", "gzip", "lz4_raw", "zstd"]
    encodings = [
        "auto",
        "plain",
        "dictionary",
        "delta_binary_packed",
        "delta_byte_array",
        "byte_stream_split",
    ]
    page_versions = [("v1", False), ("v2", True)]

    for codec in codecs:
        for enc in encodings:
            for vlabel, is_v2 in page_versions:
                cname = f"matrix_{codec}_{enc}_{vlabel}"

                def _run(c=codec, e=enc, v2=is_v2, nm=cname) -> str:
                    spec, rows = make_moon_rich_spec(
                        codec=c,
                        encoding=e,
                        data_page_v2=v2,
                        num_rows=120,
                        row_group_size=50,
                    )
                    p = tmp / f"b_{nm}.parquet"
                    moon_write(spec, p, tmp)
                    return verify_pyarrow_reads_moon_file(p, spec["schema"], rows, 50)

                record(cname, _run)

    # 2. All 5 built-in MoonBit demo datasets (incl. v0.2 analytics & nested_orders)
    demo_expectations = {
        "analytics": {
            "num_rows": 600,
            "num_row_groups": 4,
            "columns": [
                "event_id",
                "customer_id",
                "order_date",
                "created_at",
                "region",
                "service",
                "revenue_usd",
                "latency_ms",
                "trace_uuid",
            ],
        },
        "telemetry": {
            "num_rows": 180,
            "num_row_groups": 3,
            "columns": ["timestamp_ms", "device_id", "region", "temp_c", "voltage", "alert", "firmware_hash"],
        },
        "ecommerce": {
            "num_rows": 150,
            "num_row_groups": 3,
            "columns": ["order_id", "customer_tier", "category", "quantity", "amount_usd", "coupon_code", "expedited"],
        },
        "quant_ticks": {
            "num_rows": 240,
            "num_row_groups": 4,
            "columns": ["seq_id", "symbol", "venue", "bid_price", "ask_price", "volume", "is_trade", "payload"],
        },
    }

    for demo_name, exp in demo_expectations.items():

        def _demo(dn=demo_name, e=exp) -> str:
            p = tmp / f"b_demo_{dn}.parquet"
            moon_demo(dn, p)
            with pq.ParquetFile(p) as pf:
                md = pf.metadata
                if md.num_rows != e["num_rows"]:
                    raise AssertionError(f"num_rows={md.num_rows} != {e['num_rows']}")
                if md.num_row_groups != e["num_row_groups"]:
                    raise AssertionError(f"num_row_groups={md.num_row_groups} != {e['num_row_groups']}")
                tbl = pf.read()
            if tbl.column_names != e["columns"]:
                raise AssertionError(f"columns={tbl.column_names} != {e['columns']}")
            # Check every row group has valid statistics including min/max
            for rg_i in range(md.num_row_groups):
                rg = md.row_group(rg_i)
                for col_i in range(md.num_columns):
                    st = rg.column(col_i).statistics
                    if st is None or st.null_count is None or not st.has_min_max:
                        raise AssertionError(f"missing/incomplete stats at rg={rg_i} col={col_i}")
            return f"{md.num_rows} rows, {md.num_row_groups} RGs, {md.num_columns} cols, stats+min/max valid"

        record(f"demo_{demo_name}", _demo)

    def _demo_nested_orders() -> str:
        p = tmp / "b_demo_nested_orders.parquet"
        moon_demo("nested_orders", p)
        tbl = pq.read_table(p)
        if tbl.num_rows != 24:
            raise AssertionError(f"expected 24 nested order rows, got {tbl.num_rows}")
        if tbl.column_names != ["order_id", "customer", "tags", "items", "attrs"]:
            raise AssertionError(f"unexpected columns: {tbl.column_names}")
        rows = tbl.to_pylist()
        if rows[0]["customer"]["name"] != "Lin Wei" or len(rows[0]["items"]) != 2:
            raise AssertionError(f"unexpected row 0: {rows[0]}")
        if rows[5]["customer"] is not None or rows[2]["tags"] != [] or rows[4]["tags"] is not None:
            raise AssertionError(f"unexpected null/empty list semantics: {rows[2]}, {rows[4]}, {rows[5]}")
        return "24 rows, Struct + List<String> + List<Struct> + Map (ZSTD) read cleanly by PyArrow"

    record("demo_nested_orders", _demo_nested_orders)

    # 2b. v0.2 Bloom Filter + Page Index + Logical Types (MoonParquet -> PyArrow)
    def _v02_bloom_and_page_index() -> str:
        p = tmp / "b_v02_bloom_page_idx.parquet"
        moon_demo("analytics", p)
        with pq.ParquetFile(p) as pf:
            md = pf.metadata
            # Verify PyArrow sees column_index_offset & offset_index_offset & reads exact table
            for rg_i in range(md.num_row_groups):
                rg = md.row_group(rg_i)
                for col_i in range(md.num_columns):
                    cm = rg.column(col_i)
                    if cm.has_column_index is False or cm.has_offset_index is False:
                        raise AssertionError(f"PyArrow missing page index at rg={rg_i} col={col_i}")
            tbl = pf.read()
        if tbl.num_rows != 600:
            raise AssertionError(f"expected 600 rows, got {tbl.num_rows}")
        # Verify MoonParquet prunes 3/4 RGs via Bloom Filter and skips pages via Page Index
        # customer_id = 1000 + 67*60 + 2 = 5022 (only in RG 2, page 1)
        res = moon_query(
            p,
            query={"columns": ["event_id", "customer_id", "region"], "predicate": {"col": "customer_id", "op": "eq", "value": 5022}},
        )
        st = res["stats"]
        if st["row_groups_pruned_by_bloom"] != 3 or st["pages_skipped"] <= 0 or st["rows_returned"] != 1:
            raise AssertionError(f"unexpected bloom/page-index stats: {st}")
        return f"PyArrow verified PageIndex+ZSTD; Bloom pruned 3/4 RGs + skipped {st['pages_skipped']} pages"

    record("v02_bloom_filter_and_page_index", _v02_bloom_and_page_index)

    def _v02_logical_types_moon_to_pyarrow() -> str:
        import datetime
        from decimal import Decimal

        spec = {
            "schema": [
                {"name": "d", "type": "date", "nullable": True},
                {"name": "ts_ms", "type": "timestamp_millis", "nullable": True},
                {"name": "dec", "type": "decimal", "precision": 12, "scale": 2, "nullable": True},
                {"name": "uid", "type": "uuid", "nullable": True},
            ],
            "rows": [
                {"d": "2025-01-01", "ts_ms": 1735689600000, "dec": 123456, "uid": "550e8400-e29b-41d4-a716-446655440000"},
                {"d": "1969-12-31", "ts_ms": 0, "dec": -50, "uid": None},
                {"d": None, "ts_ms": None, "dec": None, "uid": "01234567-89ab-cdef-0123-456789abcdef"},
            ],
            "codec": "zstd",
            "row_group_size": 10,
            "write_statistics": True,
        }
        p = tmp / "b_v02_logical_types.parquet"
        moon_write(spec, p, tmp)
        tbl = pq.read_table(p)
        if not pa.types.is_date32(tbl.schema.field("d").type):
            raise AssertionError(f"expected date32, got {tbl.schema.field('d').type}")
        if not pa.types.is_timestamp(tbl.schema.field("ts_ms").type):
            raise AssertionError(f"expected timestamp, got {tbl.schema.field('ts_ms').type}")
        if not pa.types.is_decimal(tbl.schema.field("dec").type):
            raise AssertionError(f"expected decimal, got {tbl.schema.field('dec').type}")
        d_vals = tbl["d"].to_pylist()
        ts_vals = tbl["ts_ms"].cast(pa.int64()).to_pylist()
        dec_vals = tbl["dec"].to_pylist()
        uid_vals = tbl["uid"].to_pylist()
        if d_vals[0] != datetime.date(2025, 1, 1) or d_vals[1] != datetime.date(1969, 12, 31) or d_vals[2] is not None:
            raise AssertionError(f"date mismatch: {d_vals}")
        if ts_vals != [1735689600000, 0, None]:
            raise AssertionError(f"timestamp mismatch: {ts_vals}")
        if dec_vals[0] != Decimal("1234.56") or dec_vals[1] != Decimal("-0.50") or dec_vals[2] is not None:
            raise AssertionError(f"decimal mismatch: {dec_vals}")
        if (
            uid_vals[1] is not None
            or str(uid_vals[0]) != "550e8400-e29b-41d4-a716-446655440000"
            or str(uid_vals[2]) != "01234567-89ab-cdef-0123-456789abcdef"
        ):
            raise AssertionError(f"uuid mismatch: {uid_vals}")
        return "DATE32 + TIMESTAMP(ms,UTC) + DECIMAL(12,2) + UUID read as native Arrow types"

    record("v02_logical_types_moon_to_pyarrow", _v02_logical_types_moon_to_pyarrow)

    # 3. Edge cases = 4 cases (total Direction B = 36 + 3 + 4 = 43 cases)
    def _edge_0_rows() -> str:
        spec, rows = make_moon_rich_spec(
            codec="snappy", encoding="auto", data_page_v2=False, num_rows=0, row_group_size=50
        )
        p = tmp / "b_edge_0_rows.parquet"
        moon_write(spec, p, tmp)
        return verify_pyarrow_reads_moon_file(p, spec["schema"], rows, 50)

    record("edge_0_rows", _edge_0_rows)

    def _edge_1_row() -> str:
        spec, rows = make_moon_rich_spec(
            codec="gzip", encoding="auto", data_page_v2=True, num_rows=1, row_group_size=50
        )
        p = tmp / "b_edge_1_row.parquet"
        moon_write(spec, p, tmp)
        return verify_pyarrow_reads_moon_file(p, spec["schema"], rows, 50)

    record("edge_1_row", _edge_1_row)

    def _edge_all_null() -> str:
        schema = [
            {"name": "n_bool", "type": "bool", "nullable": True},
            {"name": "n_i32", "type": "int32", "nullable": True},
            {"name": "n_i64", "type": "int64", "nullable": True},
            {"name": "n_f64", "type": "double", "nullable": True},
            {"name": "n_str", "type": "string", "nullable": True},
        ]
        rows = [{c["name"]: None for c in schema} for _ in range(40)]
        spec = {
            "schema": schema,
            "rows": rows,
            "codec": "snappy",
            "encoding": "auto",
            "row_group_size": 40,
            "data_page_v2": False,
            "write_statistics": True,
        }
        p = tmp / "b_edge_all_null.parquet"
        moon_write(spec, p, tmp)
        return verify_pyarrow_reads_moon_file(p, schema, rows, 40)

    record("edge_all_null_columns", _edge_all_null)

    def _edge_2000_rows_multi_rg() -> str:
        spec, rows = make_moon_rich_spec(
            codec="snappy",
            encoding="auto",
            data_page_v2=True,
            num_rows=2000,
            row_group_size=500,
        )
        p = tmp / "b_edge_2000_multi_rg.parquet"
        moon_write(spec, p, tmp)
        return verify_pyarrow_reads_moon_file(p, spec["schema"], rows, 500)

    record("edge_2000_rows_4_row_groups", _edge_2000_rows_multi_rg)

    return results


def main() -> int:
    print(f"MoonParquet <-> Apache Arrow / PyArrow {pa.__version__} Bidirectional Golden Interop Suite")
    print("=" * 92)

    t_start = time.perf_counter()
    with tempfile.TemporaryDirectory(prefix="moon_parquet_interop_") as tmp_str:
        tmp = Path(tmp_str)
        res_a = run_direction_a(tmp)
        res_b = run_direction_b(tmp)

    all_res = res_a + res_b
    total_ms = (time.perf_counter() - t_start) * 1000

    print(f"{'Direction':<20} | {'Case':<40} | {'Status':<6} | {'Time':>7} | Detail")
    print("-" * 115)
    for r in all_res:
        status = "PASS" if r.passed else "FAIL"
        print(f"{r.direction:<20} | {r.name:<40} | {status:<6} | {r.elapsed_ms:6.1f}ms | {r.detail}")

    pass_a = sum(1 for r in res_a if r.passed)
    pass_b = sum(1 for r in res_b if r.passed)
    total_pass = pass_a + pass_b
    total_cases = len(all_res)

    print("=" * 115)
    print(f"Direction A (PyArrow -> MoonParquet): {pass_a}/{len(res_a)} passed")
    print(f"Direction B (MoonParquet -> PyArrow): {pass_b}/{len(res_b)} passed")
    print(f"TOTAL: {total_pass}/{total_cases} passed in {total_ms / 1000:.2f}s")

    if total_pass != total_cases:
        print("\nFAILED CASES:")
        for r in all_res:
            if not r.passed:
                print(f"  - [{r.direction}] {r.name}: {r.detail}")
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
