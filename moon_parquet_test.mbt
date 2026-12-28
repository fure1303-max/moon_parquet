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
