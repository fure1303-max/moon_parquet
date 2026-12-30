///|
/// End-to-end v0.2 integration tests:
///   - Zstd & LZ4_RAW full Parquet roundtrips (V1 & V2)
///   - Split-Block Bloom Filter writer + reader pruning (`row_groups_pruned_by_bloom`)
///   - Multi-page ColumnIndex + OffsetIndex writer + reader page skipping (`pages_skipped`)
///   - Logical Type formatting in `pretty_table` / `to_csv` / `to_json`
///   - Streaming `ParquetFileReader` with Bloom Filter & Page Index pruning

///|
test "v0.2 integration: Zstd and LZ4_RAW Parquet V1/V2 roundtrip" {
  let n = 120
  let ids : Array[Int64?] = Array(capacity=n)
  let tags : Array[String?] = Array(capacity=n)
  let scores : Array[Double?] = Array(capacity=n)
  let flags : Array[Bool?] = Array(capacity=n)
  let palette = ["alpha", "beta", "gamma", "上海-节点"]
  for i in 0..<n {
    ids.push(Some(1000L + i.to_int64()))
    tags.push(if i % 9 == 0 { None } else { Some(palette[i % 4]) })
    scores.push(if i % 11 == 3 { None } else { Some(i.to_double() * 1.25) })
    flags.push(Some(i % 2 == 0))
  }
  let tbl = @moon_parquet.TableBuilder::new()
    .add_int64("id", ids, nullable=false)
    .add_string("tag", tags, nullable=true)
    .add_double("score", scores, nullable=true)
    .add_bool("flag", flags, nullable=false)
    .build()
  for codec in [@compression.Codec::Zstd, @compression.Codec::Lz4Raw] {
    for v2 in [false, true] {
      let bytes = @moon_parquet.write_parquet(tbl, config={
        ..@moon_parquet.WriterConfig::default(),
        codec,
        row_group_size: 40,
        data_page_v2: v2,
        write_statistics: true,
        write_bloom_filter: true,
        write_page_index: true,
        data_page_max_rows: 20,
      })
      let decoded = @moon_parquet.read_parquet(bytes)
      assert_eq(decoded, tbl)
    }
  }
}

///|
test "v0.2 integration: Split-Block Bloom Filter prunes overlapping Min/Max row groups" {
  // 4 row groups of 100 rows each.
  // `cust_id` in RG r has values 1000 + i*40 + r -> EVERY RG spans [1000..4999],
  // so Min/Max stats CANNOT prune `cust_id == 2402`, while Bloom Filters prune 3/4 RGs!
  let n = 400
  let cust_id : Array[Int64?] = Array(capacity=n)
  let sku : Array[String?] = Array(capacity=n)
  let rg_tag : Array[Int32?] = Array(capacity=n)
  for i in 0..<n {
    let rg = i / 100
    let local_i = i % 100
    cust_id.push(Some((1000 + local_i * 40 + rg).to_int64()))
    sku.push(Some("SKU-" + rg.to_string() + "-" + (1000 + local_i).to_string()))
    rg_tag.push(Some(rg))
  }
  let tbl = @moon_parquet.TableBuilder::new()
    .add_int64("cust_id", cust_id, nullable=false)
    .add_string("sku", sku, nullable=false)
    .add_int32("rg_tag", rg_tag, nullable=false)
    .build()
  let bytes = @moon_parquet.write_parquet(tbl, config={
    ..@moon_parquet.WriterConfig::default(),
    codec: @compression.Codec::Zstd,
    row_group_size: 100,
    write_statistics: true,
    write_bloom_filter: true,
    bloom_filter_fpp: 0.005,
  })
  let (meta, schema) = @moon_parquet.read_metadata(bytes)
  // Verify bloom_filter_offset & length recorded in footer
  for rg in meta.row_groups {
    for cc in rg.columns {
      let md = cc.meta_data.unwrap()
      assert_true(md.bloom_filter_offset is Some(_))
      assert_true(md.bloom_filter_length is Some(_))
    }
  }
  // Query target existing ONLY in RG 2 (1000 + 35*40 + 2 = 2402)
  let pred_eq = @moon_parquet.Predicate::Eq(
    "cust_id",
    @moon_parquet.Value::Int64(2402L),
  )
  // Min/Max alone cannot prune ANY row group
  for rg in meta.row_groups {
    assert_false(@moon_parquet.can_prune_row_group(rg, schema, pred_eq))
  }
  let res = @moon_parquet.read_parquet_with_options(bytes, {
    columns: Some(["cust_id", "rg_tag"]),
    predicate: Some(pred_eq),
    max_rows: None,
  })
  assert_eq(res.table.num_rows(), 1)
  assert_eq(res.table.value_at(0, 0), @moon_parquet.Value::Int64(2402L))
  assert_eq(res.table.value_at(0, 1), @moon_parquet.Value::Int32(2))
  assert_eq(res.stats.row_groups_pruned_by_bloom, 3)
  assert_eq(res.stats.row_groups_scanned, 1)

  // Query absent value inside [1000..4999] with `In`: all 4 RGs pruned by Bloom Filter
  let pred_in = @moon_parquet.Predicate::In("cust_id", [
    @moon_parquet.Value::Int64(2405L),
    @moon_parquet.Value::Int64(2406L),
  ])
  let res_in = @moon_parquet.read_parquet_with_options(bytes, {
    columns: None,
    predicate: Some(pred_in),
    max_rows: None,
  })
  assert_eq(res_in.table.num_rows(), 0)
  assert_true(res_in.stats.row_groups_pruned_by_bloom >= 3)

  // Zero false negatives check across multiple sampled existing values
  for check_rg in 0..<4 {
    let target = (1000 + 73 * 40 + check_rg).to_int64()
    let r = @moon_parquet.read_parquet_with_options(bytes, {
      columns: Some(["cust_id"]),
      predicate: Some(
        @moon_parquet.Predicate::Eq(
          "cust_id",
          @moon_parquet.Value::Int64(target),
        ),
      ),
      max_rows: None,
    })
    assert_eq(r.table.num_rows(), 1)
    assert_eq(r.table.value_at(0, 0), @moon_parquet.Value::Int64(target))
  }
}

///|
test "v0.2 integration: Page Index (ColumnIndex + OffsetIndex) skips non-matching pages" {
  // Single row group of 200 rows split into 10 data pages of 20 rows each
  let n = 200
  let seq : Array[Int32?] = Array(capacity=n)
  let label : Array[String?] = Array(capacity=n)
  let val : Array[Double?] = Array(capacity=n)
  for i in 0..<n {
    seq.push(Some(i * 10))
    label.push(Some("row-" + i.to_string()))
    val.push(if i % 25 == 0 { None } else { Some(i.to_double() * 0.5) })
  }
  let tbl = @moon_parquet.TableBuilder::new()
    .add_int32("seq", seq, nullable=false)
    .add_string("label", label, nullable=false)
    .add_double("val", val, nullable=true)
    .build()
  let bytes = @moon_parquet.write_parquet(tbl, config={
    ..@moon_parquet.WriterConfig::default(),
    codec: @compression.Codec::Lz4Raw,
    row_group_size: 200,
    write_statistics: true,
    write_page_index: true,
    data_page_max_rows: 20,
  })
  let (meta, _) = @moon_parquet.read_metadata(bytes)
  assert_eq(meta.row_groups.length(), 1)
  for cc in meta.row_groups[0].columns {
    assert_true(cc.column_index_offset is Some(_))
    assert_true(cc.offset_index_offset is Some(_))
    let oi = @format.decode_offset_index(
      bytes,
      offset=cc.offset_index_offset.unwrap().to_int(),
    )
    assert_eq(oi.page_locations.length(), 10)
    let ci = @format.decode_column_index(
      bytes,
      offset=cc.column_index_offset.unwrap().to_int(),
    )
    assert_eq(ci.null_pages.length(), 10)
  }
  // Query targeting seq in [820..880] -> lives exclusively in page 4 (rows 80..99, seq 800..990)
  // Across 3 projected columns x 9 skipped pages = 27 pages skipped!
  let res = @moon_parquet.read_parquet_with_options(bytes, {
    columns: Some(["seq", "label", "val"]),
    predicate: Some(
      @moon_parquet.Predicate::Between(
        "seq",
        @moon_parquet.Value::Int32(820),
        @moon_parquet.Value::Int32(880),
      ),
    ),
    max_rows: None,
  })
  assert_eq(res.table.num_rows(), 7)
  assert_eq(res.table.value_at(0, 0), @moon_parquet.Value::Int32(820))
  assert_eq(res.table.value_at(0, 1), @moon_parquet.Value::String("row-82"))
  assert_eq(res.table.value_at(6, 0), @moon_parquet.Value::Int32(880))
  assert_eq(res.table.value_at(6, 1), @moon_parquet.Value::String("row-88"))
  assert_eq(res.stats.pages_skipped, 27)

  // Verify streaming ParquetFileReader also returns exact rows with Page Index active
  let sr = @moon_parquet.ParquetFileReader::open(bytes)
  let batch = sr
    .read_row_group(0, options={
      columns: Some(["seq", "label"]),
      predicate: Some(
        @moon_parquet.Predicate::Eq("seq", @moon_parquet.Value::Int32(1450)),
      ),
      max_rows: None,
    })
    .unwrap()
  assert_eq(batch.num_rows(), 1)
  assert_eq(batch.value_at(0, 0), @moon_parquet.Value::Int32(1450))
  assert_eq(batch.value_at(0, 1), @moon_parquet.Value::String("row-145"))
}

///|
test "v0.2 integration: LogicalType formatting in pretty_table, to_csv, and to_json" {
  let uuid_bytes = @moon_parquet.parse_uuid(
    "550e8400-e29b-41d4-a716-446655440000",
  )
  let tbl = @moon_parquet.TableBuilder::new()
    .add_date("d", [Some(20089), None], nullable=true)
    .add_timestamp_millis("ts", [Some(1_735_689_600_000L), None], nullable=true)
    .add_decimal_int64(
      "amt",
      [Some(-12345L), Some(500L)],
      10,
      2,
      nullable=false,
    )
    .add_uuid("uid", [Some(uuid_bytes), None], nullable=true)
    .build()
  let bytes = @moon_parquet.write_parquet(tbl, config={
    ..@moon_parquet.WriterConfig::default(),
    codec: @compression.Codec::Zstd,
  })
  let roundtrip = @moon_parquet.read_parquet(bytes)
  let pretty = roundtrip.pretty_table()
  assert_true(pretty.contains("2025-01-01"))
  assert_true(pretty.contains("2025-01-01T00:00:00.000Z"))
  assert_true(pretty.contains("-123.45"))
  assert_true(pretty.contains("550e8400-e29b-41d4-a716-446655440000"))
  let csv = roundtrip.to_csv()
  assert_true(
    csv.contains(
      "2025-01-01,2025-01-01T00:00:00.000Z,-123.45,550e8400-e29b-41d4-a716-446655440000",
    ),
  )
  let json_str = roundtrip.to_json()
  assert_true(json_str.contains("\"2025-01-01\""))
  assert_true(json_str.contains("\"-123.45\""))
  assert_true(json_str.contains("\"550e8400-e29b-41d4-a716-446655440000\""))
}
