///|
fn make_all_types_table() -> @moon_parquet.Table raise @moon_parquet.ParquetError {
  @moon_parquet.TableBuilder::new()
  .add_bool(
    "b_req",
    [Some(true), Some(false), Some(true), Some(false)],
    nullable=false,
  )
  .add_bool("b_opt", [Some(true), None, Some(false), Some(true)], nullable=true)
  .add_int32(
    "i32_opt",
    [Some(-2147483648), None, Some(0), Some(2147483647)],
    nullable=true,
  )
  .add_int64(
    "i64_req",
    [Some(-9000000000000L), Some(0L), Some(42L), Some(9000000000000L)],
    nullable=false,
  )
  .add_float(
    "f32_opt",
    [
      Some(Float::from_double(-1.5)),
      None,
      Some(Float::from_double(0.0)),
      Some(Float::from_double(3.25)),
    ],
    nullable=true,
  )
  .add_double(
    "f64_opt",
    [Some(-123.456), Some(0.0), None, Some(987654.321)],
    nullable=true,
  )
  .add_string(
    "str_opt",
    [Some("alpha"), None, Some(""), Some("hello, \"MoonBit\" 中文")],
    nullable=true,
  )
  .add_binary(
    "bin_opt",
    [Some(b"\x00\x01\x02"), Some(b""), None, Some(b"\xff\xfe")],
    nullable=true,
  )
  .add_fixed_binary(
    "fix_opt",
    4,
    [Some(b"\xde\xad\xbe\xef"), None, Some(b"\x00\x00\x00\x00"), Some(b"MOON")],
    nullable=true,
  )
  .build()
}

///|
test "round-trip all 8 physical/logical types across codecs and V1/V2 pages" {
  let table = make_all_types_table()
  let codecs : Array[@compression.Codec] = [
    @compression.Codec::Uncompressed,
    @compression.Codec::Snappy,
    @compression.Codec::Gzip,
  ]
  for codec in codecs {
    for v2 in [false, true] {
      let bytes = @moon_parquet.write_parquet(table, config={
        ..@moon_parquet.WriterConfig::default(),
        codec,
        encoding: @moon_parquet.ColumnEncoding::Plain,
        row_group_size: 2,
        data_page_v2: v2,
      })
      let (meta, schema) = @moon_parquet.read_metadata(bytes)
      assert_eq(meta.num_rows, 4L)
      assert_eq(meta.row_groups.length(), 2)
      assert_eq(schema.num_columns(), 9)
      let decoded = @moon_parquet.read_parquet(bytes)
      assert_eq(decoded, table)
    }
  }
}

///|
test "round-trip all encodings (Auto, Plain, Dictionary, Delta*, ByteStreamSplit)" {
  // Build a 16-row table with repeated strings & numbers so Auto triggers Dictionary
  let n = 16
  let i32s : Array[Int32?] = Array(capacity=n)
  let i64s : Array[Int64?] = Array(capacity=n)
  let f32s : Array[Float?] = Array(capacity=n)
  let f64s : Array[Double?] = Array(capacity=n)
  let strs : Array[String?] = Array(capacity=n)
  let bins : Array[Bytes?] = Array(capacity=n)
  let fixs : Array[Bytes?] = Array(capacity=n)
  let tags = ["us-west", "eu-central", "ap-east"]
  let raw_bins : Array[Bytes] = [b"prefix_aaa", b"prefix_aab", b"prefix_bbc"]
  let raw_fix : Array[Bytes] = [b"ABCD", b"ABCE", b"WXYZ"]
  for i in 0..<n {
    if i % 5 == 2 {
      i32s.push(None)
      f32s.push(None)
      strs.push(None)
      bins.push(None)
      fixs.push(None)
    } else {
      i32s.push(Some(100 + i * 7))
      f32s.push(Some(Float::from_double(1.25 + i.to_double() * 0.5)))
      strs.push(Some(tags[i % 3]))
      bins.push(Some(raw_bins[i % 3]))
      fixs.push(Some(raw_fix[i % 3]))
    }
    i64s.push(Some(1_000_000L + i.to_int64() * 250L))
    f64s.push(Some(50.0 + i.to_double() * 1.125))
  }
  let table = @moon_parquet.TableBuilder::new()
    .add_int32("i32", i32s, nullable=true)
    .add_int64("i64", i64s, nullable=false)
    .add_float("f32", f32s, nullable=true)
    .add_double("f64", f64s, nullable=false)
    .add_string("str", strs, nullable=true)
    .add_binary("bin", bins, nullable=true)
    .add_fixed_binary("fix", 4, fixs, nullable=true)
    .build()
  let encodings : Array[@moon_parquet.ColumnEncoding] = [
    @moon_parquet.ColumnEncoding::Auto,
    @moon_parquet.ColumnEncoding::Plain,
    @moon_parquet.ColumnEncoding::Dictionary,
    @moon_parquet.ColumnEncoding::DeltaBinaryPacked,
    @moon_parquet.ColumnEncoding::DeltaLengthByteArray,
    @moon_parquet.ColumnEncoding::DeltaByteArray,
    @moon_parquet.ColumnEncoding::ByteStreamSplit,
  ]
  for enc in encodings {
    for v2 in [false, true] {
      let bytes = @moon_parquet.write_parquet(table, config={
        ..@moon_parquet.WriterConfig::default(),
        codec: @compression.Codec::Snappy,
        encoding: enc,
        row_group_size: 8,
        data_page_v2: v2,
      })
      let decoded = @moon_parquet.read_parquet(bytes)
      assert_eq(decoded, table)
    }
  }
  // Verify Dictionary encoding actually writes dictionary_page_offset
  let dict_bytes = @moon_parquet.write_parquet(table, config={
    ..@moon_parquet.WriterConfig::default(),
    encoding: @moon_parquet.ColumnEncoding::Dictionary,
    row_group_size: 16,
  })
  let (meta, _) = @moon_parquet.read_metadata(dict_bytes)
  let str_chunk = meta.row_groups[0].columns[4].meta_data.unwrap()
  assert_true(str_chunk.dictionary_page_offset is Some(_))
}

///|
test "empty table and all-null columns round-trip cleanly" {
  // 0-row table
  let empty = @moon_parquet.TableBuilder::new()
    .add_int32("id", [], nullable=false)
    .add_string("label", [], nullable=true)
    .build()
  let empty_bytes = @moon_parquet.write_parquet(empty)
  let (empty_meta, empty_schema) = @moon_parquet.read_metadata(empty_bytes)
  assert_eq(empty_meta.num_rows, 0L)
  assert_eq(empty_meta.row_groups.length(), 0)
  assert_eq(empty_schema.num_columns(), 2)
  let empty_rt = @moon_parquet.read_parquet(empty_bytes)
  assert_eq(empty_rt.num_rows(), 0)
  assert_eq(empty_rt.column_names(), ["id", "label"])

  // All-null columns across both V1 and V2 + Dictionary
  let all_null = @moon_parquet.TableBuilder::new()
    .add_bool("b", [None, None, None], nullable=true)
    .add_int32("i", [None, None, None], nullable=true)
    .add_int64("l", [None, None, None], nullable=true)
    .add_double("d", [None, None, None], nullable=true)
    .add_string("s", [None, None, None], nullable=true)
    .add_binary("bin", [None, None, None], nullable=true)
    .add_fixed_binary("fix", 3, [None, None, None], nullable=true)
    .build()
  for v2 in [false, true] {
    let bytes = @moon_parquet.write_parquet(all_null, config={
      ..@moon_parquet.WriterConfig::default(),
      encoding: @moon_parquet.ColumnEncoding::Dictionary,
      data_page_v2: v2,
    })
    assert_eq(@moon_parquet.read_parquet(bytes), all_null)
  }
}

///|
test "column projection and row-group statistics predicate pushdown" {
  // Construct 4 row groups (5 rows each = 20 rows) with disjoint value bands:
  // RG0: id 0..4,   score 10..14,  region="ap", note=None (all null!)
  // RG1: id 5..9,   score 20..24,  region="eu", note=Some("ok") (no nulls)
  // RG2: id 10..14, score 30..34,  region="na", note=Some/None mixed
  // RG3: id 15..19, score 40..44,  region="sa", note=Some("hi") (no nulls)
  let ids : Array[Int32?] = []
  let scores : Array[Double?] = []
  let regions : Array[String?] = []
  let notes : Array[String?] = []
  let reg_names = ["ap", "eu", "na", "sa"]
  for rg in 0..<4 {
    for j in 0..<5 {
      let id = rg * 5 + j
      ids.push(Some(id))
      scores.push(Some(((rg + 1) * 10 + j).to_double()))
      regions.push(Some(reg_names[rg]))
      if rg == 0 {
        notes.push(None)
      } else if rg == 1 {
        notes.push(Some("ok"))
      } else if rg == 2 {
        notes.push(if j % 2 == 0 { Some("mix") } else { None })
      } else {
        notes.push(Some("hi"))
      }
    }
  }
  let full = @moon_parquet.TableBuilder::new()
    .add_int32("id", ids, nullable=false)
    .add_double("score", scores, nullable=false)
    .add_string("region", regions, nullable=false)
    .add_string("note", notes, nullable=true)
    .build()
  let bytes = @moon_parquet.write_parquet(full, config={
    ..@moon_parquet.WriterConfig::default(),
    row_group_size: 5,
    write_statistics: true,
  })

  // 1. Gt: score > 32.0 -> prunes RG0 (max 14) and RG1 (max 24) => 2 pruned, 2 scanned
  let p_gt = @moon_parquet.Predicate::Gt(
    "score",
    @moon_parquet.Value::Double(32.0),
  )
  let r_gt = @moon_parquet.read_parquet_with_options(bytes, {
    columns: None,
    predicate: Some(p_gt),
    max_rows: None,
  })
  assert_eq(r_gt.stats.total_row_groups, 4)
  assert_eq(r_gt.stats.row_groups_pruned, 2)
  assert_eq(r_gt.stats.row_groups_scanned, 2)
  assert_eq(r_gt.table, full.filter(p_gt))

  // 2. Eq on string + column projection excluding the predicate column!
  let p_eq = @moon_parquet.Predicate::Eq(
    "region",
    @moon_parquet.Value::String("eu"),
  )
  let r_eq = @moon_parquet.read_parquet_with_options(bytes, {
    columns: Some(["id", "score"]),
    predicate: Some(p_eq),
    max_rows: None,
  })
  assert_eq(r_eq.stats.row_groups_pruned, 3)
  assert_eq(r_eq.stats.row_groups_scanned, 1)
  assert_eq(r_eq.stats.columns_projected, 2)
  assert_eq(r_eq.table.column_names(), ["id", "score"])
  assert_eq(r_eq.table, full.filter(p_eq).select(["id", "score"]))

  // 3. Between: id between 6 and 8 -> prunes RG0, RG2, RG3 (3 pruned!)
  let p_bet = @moon_parquet.Predicate::Between(
    "id",
    @moon_parquet.Value::Int32(6),
    @moon_parquet.Value::Int32(8),
  )
  let r_bet = @moon_parquet.read_parquet_with_options(bytes, {
    columns: None,
    predicate: Some(p_bet),
    max_rows: None,
  })
  assert_eq(r_bet.stats.row_groups_pruned, 3)
  assert_eq(r_bet.table, full.filter(p_bet))

  // 4. In: id in [2, 17] -> prunes RG1 and RG2 (2 pruned!)
  let p_in = @moon_parquet.Predicate::In("id", [
    @moon_parquet.Value::Int32(2),
    @moon_parquet.Value::Int32(17),
  ])
  let r_in = @moon_parquet.read_parquet_with_options(bytes, {
    columns: None,
    predicate: Some(p_in),
    max_rows: None,
  })
  assert_eq(r_in.stats.row_groups_pruned, 2)
  assert_eq(r_in.table, full.filter(p_in))

  // 5. IsNull on note: prunes RG1 and RG3 (null_count == 0) => 2 pruned
  let p_null = @moon_parquet.Predicate::IsNull("note")
  let r_null = @moon_parquet.read_parquet_with_options(bytes, {
    columns: None,
    predicate: Some(p_null),
    max_rows: None,
  })
  assert_eq(r_null.stats.row_groups_pruned, 2)
  assert_eq(r_null.table, full.filter(p_null))

  // 6. IsNotNull on note: prunes RG0 (all null!) => 1 pruned
  let p_not_null = @moon_parquet.Predicate::IsNotNull("note")
  let r_not_null = @moon_parquet.read_parquet_with_options(bytes, {
    columns: None,
    predicate: Some(p_not_null),
    max_rows: None,
  })
  assert_eq(r_not_null.stats.row_groups_pruned, 1)
  assert_eq(r_not_null.table, full.filter(p_not_null))

  // 7. NotEq on constant RG: region != "eu" prunes RG1 (min == max == "eu") => 1 pruned
  let p_neq = @moon_parquet.Predicate::NotEq(
    "region",
    @moon_parquet.Value::String("eu"),
  )
  let r_neq = @moon_parquet.read_parquet_with_options(bytes, {
    columns: None,
    predicate: Some(p_neq),
    max_rows: None,
  })
  assert_eq(r_neq.stats.row_groups_pruned, 1)
  assert_eq(r_neq.table, full.filter(p_neq))

  // 8. Compound And / Or / Not + max_rows
  let p_or = @moon_parquet.Predicate::Or(
    @moon_parquet.Predicate::Lt("id", @moon_parquet.Value::Int32(3)),
    @moon_parquet.Predicate::Gte("id", @moon_parquet.Value::Int32(18)),
  )
  let r_or = @moon_parquet.read_parquet_with_options(bytes, {
    columns: None,
    predicate: Some(p_or),
    max_rows: None,
  })
  assert_eq(r_or.stats.row_groups_pruned, 2)
  assert_eq(r_or.table, full.filter(p_or))

  let p_not = @moon_parquet.Predicate::Not(
    @moon_parquet.Predicate::Gt("id", @moon_parquet.Value::Int32(4)),
  )
  let r_not = @moon_parquet.read_parquet_with_options(bytes, {
    columns: None,
    predicate: Some(p_not),
    max_rows: Some(3),
  })
  assert_eq(r_not.stats.row_groups_pruned, 3)
  assert_eq(r_not.table.num_rows(), 3)
  assert_eq(r_not.table, full.filter(p_not).slice(0, 3))
}

///|
test "table formatting utilities: to_json, to_csv, pretty_table, describe, slice" {
  let table = @moon_parquet.TableBuilder::new()
    .add_int32("id", [Some(1), Some(2), Some(3)], nullable=false)
    .add_string(
      "msg",
      [Some("plain"), Some("a,b"), Some("say \"hi\"")],
      nullable=true,
    )
    .add_double("val", [Some(10.0), None, Some(30.0)], nullable=true)
    .build()
  assert_eq(table.num_rows(), 3)
  assert_eq(table.num_columns(), 3)
  assert_eq(table.row(1), [
    @moon_parquet.Value::Int32(2),
    @moon_parquet.Value::String("a,b"),
    @moon_parquet.Value::Null,
  ])
  let sliced = table.slice(1, 2)
  assert_eq(sliced.num_rows(), 2)
  assert_eq(sliced.value_at(0, 0), @moon_parquet.Value::Int32(2))

  let csv = table.to_csv()
  assert_eq(
    csv, "id,msg,val\n1,plain,10\n2,\"a,b\",\n3,\"say \"\"hi\"\"\",30\n",
  )

  let json_str = table.to_json()
  assert_true(json_str.contains("\"id\":1"))
  assert_true(json_str.contains("\"val\":null"))

  let pretty = table.pretty_table(max_rows=2)
  assert_true(pretty.contains("id (INT32)"))
  assert_true(pretty.contains("2 of 3 rows shown"))

  let desc = table.describe()
  assert_true(desc.contains("3 rows x 3 columns"))
  assert_true(desc.contains("nulls=1"))
}

///|
test "validation and error handling" {
  // Mismatched column lengths
  let mismatched : Result[@moon_parquet.Table, @moon_parquet.ParquetError] = Ok(
    @moon_parquet.TableBuilder::new()
    .add_int32("a", [Some(1), Some(2)])
    .add_int32("b", [Some(1)])
    .build(),
  ) catch {
    e => Err(e)
  }
  assert_true(mismatched is Err(@moon_parquet.ParquetError::SchemaMismatch(_)))

  // Duplicate column names
  let dup_col : Result[@moon_parquet.Table, @moon_parquet.ParquetError] = Ok(
    @moon_parquet.TableBuilder::new()
    .add_int32("a", [Some(1)])
    .add_int32("a", [Some(2)])
    .build(),
  ) catch {
    e => Err(e)
  }
  assert_true(dup_col is Err(@moon_parquet.ParquetError::SchemaMismatch(_)))

  // Null in non-nullable column
  let bad_null : Result[@moon_parquet.Table, @moon_parquet.ParquetError] = Ok(
    @moon_parquet.TableBuilder::new()
    .add_int32("a", [Some(1), None], nullable=false)
    .build(),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_null is Err(@moon_parquet.ParquetError::SchemaMismatch(_)))

  // Wrong fixed binary length
  let bad_fix : Result[@moon_parquet.Table, @moon_parquet.ParquetError] = Ok(
    @moon_parquet.TableBuilder::new()
    .add_fixed_binary("f", 4, [Some(b"123")])
    .build(),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_fix is Err(@moon_parquet.ParquetError::SchemaMismatch(_)))

  // ColumnNotFound in select
  let tbl = @moon_parquet.TableBuilder::new().add_int32("a", [Some(1)]).build()
  let missing : Result[@moon_parquet.Table, @moon_parquet.ParquetError] = Ok(
    tbl.select(["nope"]),
  ) catch {
    e => Err(e)
  }
  assert_true(
    missing is Err(@moon_parquet.ParquetError::ColumnNotFound("nope")),
  )

  // Invalid row_group_size
  let bad_rg : Result[Bytes, @moon_parquet.ParquetError] = Ok(
    @moon_parquet.write_parquet(tbl, config={
      ..@moon_parquet.WriterConfig::default(),
      row_group_size: 0,
    }),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_rg is Err(@moon_parquet.ParquetError::InvalidArgument(_)))

  // Invalid Parquet magic
  let bad_magic = Ok(@moon_parquet.read_metadata(b"NOT_A_PARQUET_FILE")) catch {
    e => Err(e)
  }
  assert_true(bad_magic is Err(@moon_parquet.ParquetError::Format(_)))

  // When write_statistics is false, predicate pushdown conservatively never prunes
  let t2 = @moon_parquet.TableBuilder::new()
    .add_int32("x", [Some(1), Some(2), Some(100), Some(200)], nullable=false)
    .build()
  let no_stats_bytes = @moon_parquet.write_parquet(t2, config={
    ..@moon_parquet.WriterConfig::default(),
    row_group_size: 2,
    write_statistics: false,
  })
  let res = @moon_parquet.read_parquet_with_options(no_stats_bytes, {
    columns: None,
    predicate: Some(
      @moon_parquet.Predicate::Gt("x", @moon_parquet.Value::Int32(50)),
    ),
    max_rows: None,
  })
  assert_eq(res.stats.row_groups_pruned, 0)
  assert_eq(res.stats.row_groups_scanned, 2)
  assert_eq(res.table.num_rows(), 2)
}

///|
test "group_by single key with all 6 AggOps and deterministic first-seen order" {
  let table = @moon_parquet.TableBuilder::new()
    .add_string(
      "region",
      [Some("eu"), Some("us"), Some("eu"), Some("ap"), Some("us"), Some("eu")],
      nullable=false,
    )
    .add_int32(
      "hits",
      [Some(10), Some(5), None, Some(20), Some(15), Some(30)],
      nullable=true,
    )
    .add_double(
      "latency",
      [Some(12.5), Some(40.0), Some(27.5), None, Some(60.0), Some(20.0)],
      nullable=true,
    )
    .add_string(
      "tag",
      [Some("beta"), Some("z"), Some("alpha"), None, Some("a"), Some("gamma")],
      nullable=true,
    )
    .build()

  let agg = table.group_by(["region"], [
    @moon_parquet.AggSpec::count("rows"),
    @moon_parquet.AggSpec::count_non_null("hits", "non_null_hits"),
    @moon_parquet.AggSpec::sum("hits", "total_hits"),
    @moon_parquet.AggSpec::avg("latency", "avg_latency"),
    @moon_parquet.AggSpec::min("latency", "min_latency"),
    @moon_parquet.AggSpec::max("latency", "max_latency"),
    @moon_parquet.AggSpec::min("tag", "min_tag"),
    @moon_parquet.AggSpec::max("tag", "max_tag"),
  ])

  // Deterministic first-seen group order: eu, us, ap
  assert_eq(agg.num_rows(), 3)
  assert_eq(agg.column_names(), [
    "region", "rows", "non_null_hits", "total_hits", "avg_latency", "min_latency",
    "max_latency", "min_tag", "max_tag",
  ])

  // Row 0: eu -> rows=3, non_null_hits=2, total_hits=40, avg_latency=20.0, min=12.5, max=27.5, tag alpha..gamma
  assert_eq(agg.row(0), [
    @moon_parquet.Value::String("eu"),
    @moon_parquet.Value::Int64(3L),
    @moon_parquet.Value::Int64(2L),
    @moon_parquet.Value::Int64(40L),
    @moon_parquet.Value::Double(20.0),
    @moon_parquet.Value::Double(12.5),
    @moon_parquet.Value::Double(27.5),
    @moon_parquet.Value::String("alpha"),
    @moon_parquet.Value::String("gamma"),
  ])

  // Row 1: us -> rows=2, non_null_hits=2, total_hits=20, avg_latency=50.0, min=40.0, max=60.0, tag a..z
  assert_eq(agg.row(1), [
    @moon_parquet.Value::String("us"),
    @moon_parquet.Value::Int64(2L),
    @moon_parquet.Value::Int64(2L),
    @moon_parquet.Value::Int64(20L),
    @moon_parquet.Value::Double(50.0),
    @moon_parquet.Value::Double(40.0),
    @moon_parquet.Value::Double(60.0),
    @moon_parquet.Value::String("a"),
    @moon_parquet.Value::String("z"),
  ])

  // Row 2: ap -> all-null latency & tag produce Null, Count=1, CountNonNull(hits)=1
  assert_eq(agg.row(2), [
    @moon_parquet.Value::String("ap"),
    @moon_parquet.Value::Int64(1L),
    @moon_parquet.Value::Int64(1L),
    @moon_parquet.Value::Int64(20L),
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
  ])
}

///|
test "group_by multi-key across Bool/Int32/Int64/String/Null and all-null group" {
  let table = @moon_parquet.TableBuilder::new()
    .add_bool(
      "active",
      [Some(true), Some(true), Some(false), None, None, Some(true)],
      nullable=true,
    )
    .add_int32(
      "bucket",
      [Some(1), Some(1), Some(2), None, None, Some(1)],
      nullable=true,
    )
    .add_int64(
      "tenant",
      [Some(100L), Some(100L), Some(200L), Some(300L), Some(300L), Some(100L)],
      nullable=true,
    )
    .add_string(
      "tag",
      [Some("a;b"), Some("a;b"), Some("NULL"), None, None, Some("a;b")],
      nullable=true,
    )
    .add_int64(
      "amount",
      [Some(10L), Some(25L), None, None, None, Some(15L)],
      nullable=true,
    )
    .add_float(
      "weight",
      [
        Some(Float::from_double(1.5)),
        Some(Float::from_double(2.5)),
        None,
        None,
        None,
        Some(Float::from_double(5.0)),
      ],
      nullable=true,
    )
    .build()

  let grouped = table.group_by(["active", "bucket", "tenant", "tag"], [
    @moon_parquet.AggSpec::count("cnt"),
    @moon_parquet.AggSpec::count_non_null("amount", "amt_nn"),
    @moon_parquet.AggSpec::sum("amount", "amt_sum"),
    @moon_parquet.AggSpec::avg("weight", "avg_w"),
    @moon_parquet.AggSpec::min("weight", "min_w"),
    @moon_parquet.AggSpec::max("weight", "max_w"),
  ])

  assert_eq(grouped.num_rows(), 3)
  // Group 0: (true, 1, 100L, "a;b") -> 3 rows, amount sum=50L, avg_w=3.0, min_w=1.5, max_w=5.0
  assert_eq(grouped.row(0), [
    @moon_parquet.Value::Bool(true),
    @moon_parquet.Value::Int32(1),
    @moon_parquet.Value::Int64(100L),
    @moon_parquet.Value::String("a;b"),
    @moon_parquet.Value::Int64(3L),
    @moon_parquet.Value::Int64(3L),
    @moon_parquet.Value::Int64(50L),
    @moon_parquet.Value::Double(3.0),
    @moon_parquet.Value::Float(Float::from_double(1.5)),
    @moon_parquet.Value::Float(Float::from_double(5.0)),
  ])
  // Group 1: (false, 2, 200L, "NULL") -> 1 row, all nulls
  assert_eq(grouped.row(1), [
    @moon_parquet.Value::Bool(false),
    @moon_parquet.Value::Int32(2),
    @moon_parquet.Value::Int64(200L),
    @moon_parquet.Value::String("NULL"),
    @moon_parquet.Value::Int64(1L),
    @moon_parquet.Value::Int64(0L),
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
  ])
  // Group 2: (Null, Null, 300L, Null) -> 2 rows, all nulls
  assert_eq(grouped.row(2), [
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Int64(300L),
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Int64(2L),
    @moon_parquet.Value::Int64(0L),
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
  ])
}

///|
test "group_by empty table, global aggregation, and validation errors" {
  // Empty table with group_cols -> 0 rows with proper output schema
  let empty = @moon_parquet.TableBuilder::new()
    .add_string("k", [], nullable=true)
    .add_int32("v", [], nullable=true)
    .build()
  let empty_grouped = empty.group_by(["k"], [
    @moon_parquet.AggSpec::count("n"),
    @moon_parquet.AggSpec::sum("v", "s"),
    @moon_parquet.AggSpec::avg("v", "a"),
    @moon_parquet.AggSpec::min("v", "mn"),
    @moon_parquet.AggSpec::max("v", "mx"),
  ])
  assert_eq(empty_grouped.num_rows(), 0)
  assert_eq(empty_grouped.column_names(), ["k", "n", "s", "a", "mn", "mx"])

  // Empty table with global aggregation (group_cols = []) -> 1 row (SQL semantics)
  let empty_global = empty.group_by([], [
    @moon_parquet.AggSpec::count("n"),
    @moon_parquet.AggSpec::count_non_null("v", "nn"),
    @moon_parquet.AggSpec::sum("v", "s"),
    @moon_parquet.AggSpec::avg("v", "a"),
  ])
  assert_eq(empty_global.num_rows(), 1)
  assert_eq(empty_global.row(0), [
    @moon_parquet.Value::Int64(0L),
    @moon_parquet.Value::Int64(0L),
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
  ])

  // Non-empty global aggregation (group_cols = [])
  let sample = @moon_parquet.TableBuilder::new()
    .add_string("k", [Some("x"), Some("y"), Some("x")], nullable=false)
    .add_int32("v", [Some(10), None, Some(30)], nullable=true)
    .build()
  let global_agg = sample.group_by([], [
    @moon_parquet.AggSpec::count("n"),
    @moon_parquet.AggSpec::count_non_null("v", "nn"),
    @moon_parquet.AggSpec::sum("v", "s"),
    @moon_parquet.AggSpec::avg("v", "a"),
    @moon_parquet.AggSpec::min("v", "mn"),
    @moon_parquet.AggSpec::max("v", "mx"),
  ])
  assert_eq(global_agg.num_rows(), 1)
  assert_eq(global_agg.row(0), [
    @moon_parquet.Value::Int64(3L),
    @moon_parquet.Value::Int64(2L),
    @moon_parquet.Value::Int64(40L),
    @moon_parquet.Value::Double(20.0),
    @moon_parquet.Value::Int32(10),
    @moon_parquet.Value::Int32(30),
  ])

  // Error: missing group column
  let err_gcol : Result[@moon_parquet.Table, @moon_parquet.ParquetError] = Ok(
    sample.group_by(["missing"], [@moon_parquet.AggSpec::count("n")]),
  ) catch {
    e => Err(e)
  }
  assert_true(
    err_gcol is Err(@moon_parquet.ParquetError::ColumnNotFound("missing")),
  )

  // Error: Sum on non-numeric column
  let err_sum : Result[@moon_parquet.Table, @moon_parquet.ParquetError] = Ok(
    sample.group_by(["k"], [@moon_parquet.AggSpec::sum("k", "bad_sum")]),
  ) catch {
    e => Err(e)
  }
  assert_true(err_sum is Err(@moon_parquet.ParquetError::InvalidArgument(_)))

  // Error: duplicate alias matching group column
  let err_dup : Result[@moon_parquet.Table, @moon_parquet.ParquetError] = Ok(
    sample.group_by(["k"], [@moon_parquet.AggSpec::count("k")]),
  ) catch {
    e => Err(e)
  }
  assert_true(err_dup is Err(@moon_parquet.ParquetError::SchemaMismatch(_)))

  // Error: empty group_cols and empty aggs
  let err_empty : Result[@moon_parquet.Table, @moon_parquet.ParquetError] = Ok(
    sample.group_by([], []),
  ) catch {
    e => Err(e)
  }
  assert_true(err_empty is Err(@moon_parquet.ParquetError::InvalidArgument(_)))
}

///|
test "end-to-end pipeline: write_parquet -> pushdown+projection -> group_by -> write_parquet" {
  // 3 row groups of 4 rows each with disjoint score ranges so RG0 is pruned
  let regions : Array[String?] = [
    Some("us"),
    Some("eu"),
    Some("us"),
    Some("eu"),
    Some("us"),
    Some("eu"),
    Some("ap"),
    Some("us"),
    Some("eu"),
    Some("ap"),
    Some("ap"),
    Some("us"),
  ]
  let scores : Array[Double?] = [
    Some(10.0),
    Some(12.0),
    Some(15.0),
    Some(18.0),
    Some(60.0),
    Some(70.0),
    Some(80.0),
    Some(90.0),
    Some(100.0),
    Some(110.0),
    Some(120.0),
    Some(130.0),
  ]
  let notes : Array[String?] = [
    Some("n0"),
    Some("n1"),
    Some("n2"),
    Some("n3"),
    Some("n4"),
    Some("n5"),
    Some("n6"),
    Some("n7"),
    Some("n8"),
    Some("n9"),
    Some("n10"),
    Some("n11"),
  ]
  let raw = @moon_parquet.TableBuilder::new()
    .add_string("region", regions, nullable=false)
    .add_double("score", scores, nullable=false)
    .add_string("note", notes, nullable=false)
    .build()

  let raw_bytes = @moon_parquet.write_parquet(raw, config={
    ..@moon_parquet.WriterConfig::default(),
    codec: @compression.Codec::Snappy,
    row_group_size: 4,
    write_statistics: true,
  })

  // Pushdown score >= 50.0 prunes RG0 (max=18.0) and projects only 2 of 3 cols
  let query = @moon_parquet.read_parquet_with_options(raw_bytes, {
    columns: Some(["region", "score"]),
    predicate: Some(
      @moon_parquet.Predicate::Gte("score", @moon_parquet.Value::Double(50.0)),
    ),
    max_rows: None,
  })
  assert_eq(query.stats.row_groups_pruned, 1)
  assert_eq(query.stats.row_groups_scanned, 2)
  assert_eq(query.stats.columns_projected, 2)
  assert_eq(query.table.num_rows(), 8)

  let summary = query.table.group_by(["region"], [
    @moon_parquet.AggSpec::count("n"),
    @moon_parquet.AggSpec::sum("score", "total_score"),
    @moon_parquet.AggSpec::avg("score", "avg_score"),
    @moon_parquet.AggSpec::max("score", "max_score"),
  ])
  assert_eq(summary.num_rows(), 3)
  // First-seen among rows 4..11: us (60,90,130), eu (70,100), ap (80,110,120)
  assert_eq(summary.row(0), [
    @moon_parquet.Value::String("us"),
    @moon_parquet.Value::Int64(3L),
    @moon_parquet.Value::Double(280.0),
    @moon_parquet.Value::Double(280.0 / 3.0),
    @moon_parquet.Value::Double(130.0),
  ])
  assert_eq(summary.row(1), [
    @moon_parquet.Value::String("eu"),
    @moon_parquet.Value::Int64(2L),
    @moon_parquet.Value::Double(170.0),
    @moon_parquet.Value::Double(85.0),
    @moon_parquet.Value::Double(100.0),
  ])
  assert_eq(summary.row(2), [
    @moon_parquet.Value::String("ap"),
    @moon_parquet.Value::Int64(3L),
    @moon_parquet.Value::Double(310.0),
    @moon_parquet.Value::Double(310.0 / 3.0),
    @moon_parquet.Value::Double(120.0),
  ])

  // Verify formatting & Parquet round-trip persistence of aggregated result
  assert_true(summary.pretty_table().contains("total_score (DOUBLE)"))
  assert_true(
    summary.to_csv().contains("region,n,total_score,avg_score,max_score"),
  )
  assert_true(summary.to_json().contains("\"region\":\"eu\""))

  let summary_bytes = @moon_parquet.write_parquet(summary, config={
    ..@moon_parquet.WriterConfig::default(),
    codec: @compression.Codec::Snappy,
    write_statistics: true,
  })
  let roundtrip = @moon_parquet.read_parquet(summary_bytes)
  assert_eq(roundtrip, summary)
}
