///|
fn hex_char_val(c : Int32) -> Int32 {
  if c >= 48 && c <= 57 {
    c - 48
  } else if c >= 97 && c <= 102 {
    c - 97 + 10
  } else if c >= 65 && c <= 70 {
    c - 65 + 10
  } else {
    0
  }
}

///|
fn hex_to_bytes(hex : String) -> Bytes {
  let n = hex.length() / 2
  let out = FixedArray::make(n, b'\x00')
  for i in 0..<n {
    let hi = hex_char_val(hex[i * 2].to_int())
    let lo = hex_char_val(hex[i * 2 + 1].to_int())
    out[i] = ((hi << 4) | lo).to_byte()
  }
  Bytes::from_array(out[:])
}

///|
test "logical_types: calendar date formatting and ISO roundtrip (Hinnant algorithm)" {
  assert_eq(@moon_parquet.days_since_epoch_to_iso(0), "1970-01-01")
  assert_eq(@moon_parquet.days_since_epoch_to_iso(-1), "1969-12-31")
  assert_eq(@moon_parquet.days_since_epoch_to_iso(1), "1970-01-02")
  assert_eq(@moon_parquet.days_since_epoch_to_iso(11016), "2000-02-29")
  assert_eq(@moon_parquet.days_since_epoch_to_iso(19782), "2024-02-29")
  // Century non-leap & 400-year leap boundaries
  let d1900_02_28 = @moon_parquet.iso_to_days_since_epoch("1900-02-28")
  let d1900_03_01 = @moon_parquet.iso_to_days_since_epoch("1900-03-01")
  assert_eq(d1900_03_01 - d1900_02_28, 1)
  let d2000_02_28 = @moon_parquet.iso_to_days_since_epoch("2000-02-28")
  let d2000_03_01 = @moon_parquet.iso_to_days_since_epoch("2000-03-01")
  assert_eq(d2000_03_01 - d2000_02_28, 2)
  let d2100_02_28 = @moon_parquet.iso_to_days_since_epoch("2100-02-28")
  let d2100_03_01 = @moon_parquet.iso_to_days_since_epoch("2100-03-01")
  assert_eq(d2100_03_01 - d2100_02_28, 1)
  let cases = [
    "0001-01-01", "1600-02-29", "1900-03-01", "1968-02-29", "1969-12-31", "1970-01-01",
    "2000-02-29", "2024-02-29", "2026-12-29", "9999-12-31",
  ]
  for iso in cases {
    let days = @moon_parquet.iso_to_days_since_epoch(iso)
    assert_eq(@moon_parquet.days_since_epoch_to_iso(days), iso)
  }
  // Invalid leap day rejected
  let invalid_leap = Some(@moon_parquet.iso_to_days_since_epoch("2023-02-29")) catch {
    _ => None
  }
  assert_true(invalid_leap is None)
  let invalid_month = Some(@moon_parquet.iso_to_days_since_epoch("2024-13-01")) catch {
    _ => None
  }
  assert_true(invalid_month is None)
}

///|
test "logical_types: timestamp, time, decimal, uuid, and narrow ints" {
  // Timestamps (UTC and non-UTC, positive and negative pre-1970)
  assert_eq(
    @moon_parquet.format_timestamp(0L, @format.TimeUnit::Millis, true),
    "1970-01-01T00:00:00.000Z",
  )
  assert_eq(
    @moon_parquet.format_timestamp(-1L, @format.TimeUnit::Millis, true),
    "1969-12-31T23:59:59.999Z",
  )
  assert_eq(
    @moon_parquet.format_timestamp(-500L, @format.TimeUnit::Millis, true),
    "1969-12-31T23:59:59.500Z",
  )
  assert_eq(
    @moon_parquet.format_timestamp(-1L, @format.TimeUnit::Micros, false),
    "1969-12-31T23:59:59.999999",
  )
  assert_eq(
    @moon_parquet.format_timestamp(
      1_718_454_645_123_456_789L,
      @format.TimeUnit::Nanos,
      true,
    ),
    "2024-06-15T12:30:45.123456789Z",
  )
  assert_eq(
    @moon_parquet.format_time(3_661_005L, @format.TimeUnit::Millis, true),
    "01:01:01.005Z",
  )

  // Decimals (Int32, Int64 including Int64::MIN, and arbitrary-length two's-complement bytes)
  assert_eq(@moon_parquet.format_decimal_int32(12345, 2), "123.45")
  assert_eq(@moon_parquet.format_decimal_int32(-5, 2), "-0.05")
  assert_eq(@moon_parquet.format_decimal_int32(0, 3), "0.000")
  assert_eq(@moon_parquet.format_decimal_int32(42, 0), "42")
  assert_eq(@moon_parquet.format_decimal_int32(42, -2), "4200")
  assert_eq(
    @moon_parquet.format_decimal_int64(-9223372036854775808L, 2),
    "-92233720368547758.08",
  )
  // 16-byte big-endian +123456789012345678901234567890 (scale 6)
  // 0x000000018ee90ff6c373e0ee4e3f0ad2 == 123456789012345678901234567890? Let's verify exact hex:
  // 0x00_00_00_00_00_00_00_00_00_00_00_00_00_12_d6_87 == 1234567
  assert_eq(
    @moon_parquet.format_decimal_bytes(
      hex_to_bytes("0000000000000000000000000012d687"),
      2,
    ),
    "12345.67",
  )
  // Two's complement -5 in 5 bytes: 0xffffffffff - 4 = 0xfffffffffb
  assert_eq(
    @moon_parquet.format_decimal_bytes(hex_to_bytes("fffffffffb"), 2),
    "-0.05",
  )
  // 20-byte big-endian +2^128 (= 340282366920938463463374607431768211456)
  assert_eq(
    @moon_parquet.format_decimal_bytes(
      hex_to_bytes("0000000100000000000000000000000000000000"),
      4,
    ),
    "34028236692093846346337460743176821.1456",
  )
  // 20-byte big-endian -2^128
  assert_eq(
    @moon_parquet.format_decimal_bytes(
      hex_to_bytes("ffffffff00000000000000000000000000000000"),
      4,
    ),
    "-34028236692093846346337460743176821.1456",
  )

  // UUID format & parse
  let u_str = "550e8400-e29b-41d4-a716-446655440000"
  let u_bytes = @moon_parquet.parse_uuid(u_str)
  assert_eq(u_bytes.length(), 16)
  assert_eq(@moon_parquet.format_uuid(u_bytes), u_str)
  assert_eq(
    @moon_parquet.parse_uuid("550E8400E29B41D4A716446655440000"),
    u_bytes,
  )
  let bad_uuid = Some(@moon_parquet.parse_uuid("not-a-uuid")) catch {
    _ => None
  }
  assert_true(bad_uuid is None)

  // Narrow integer conversions
  assert_eq(@moon_parquet.as_int8(0xFF), -1)
  assert_eq(@moon_parquet.as_int8(128), -128)
  assert_eq(@moon_parquet.as_int16(0xFFFF), -1)
  assert_eq(@moon_parquet.as_uint8(-1), 255U)
  assert_eq(@moon_parquet.as_uint16(-1), 65535U)
  assert_eq(@moon_parquet.as_uint32(-1), 4294967295U)
  assert_eq(@moon_parquet.as_uint64(-1L), 18446744073709551615UL)

  // Unified format_logical_value
  assert_eq(
    @moon_parquet.format_logical_value(
      @moon_parquet.Value::Int32(19782),
      Some(@format.LogicalType::Date),
      None,
    ),
    "2024-02-29",
  )
  assert_eq(
    @moon_parquet.format_logical_value(
      @moon_parquet.Value::Int32(-1),
      Some(@format.LogicalType::Integer(bit_width=32, is_signed=false)),
      None,
    ),
    "4294967295",
  )
  assert_eq(
    @moon_parquet.format_logical_value(
      @moon_parquet.Value::FixedBinary(u_bytes),
      Some(@format.LogicalType::Uuid),
      None,
    ),
    u_str,
  )
}

///|
test "logical_types: TableBuilder typed builders roundtrip through Parquet" {
  let u1 = @moon_parquet.parse_uuid("550e8400-e29b-41d4-a716-446655440000")
  let u2 = @moon_parquet.parse_uuid("00112233-4455-6677-8899-aabbccddeeff")
  let d1 = @moon_parquet.iso_to_days_since_epoch("2024-02-29")
  let d2 = @moon_parquet.iso_to_days_since_epoch("1969-12-31")
  let table = @moon_parquet.TableBuilder::new()
    .add_date("dt", [Some(d1), Some(d2), None])
    .add_timestamp_millis("ts_ms", [Some(1_718_454_645_123L), None, Some(-500L)])
    .add_timestamp_micros(
      "ts_us",
      [Some(0L), Some(1_000_000_123_456L), None],
      is_adjusted_to_utc=false,
    )
    .add_decimal_int64("amount", [Some(123456L), Some(-50L), None], 10, 2)
    .add_uuid("uid", [Some(u1), Some(u2), None])
    .add_json("payload", [Some("{\"ok\":true}"), None, Some("[1,2,3]")])
    .build()

  let bytes = @moon_parquet.write_parquet(table)
  let decoded = @moon_parquet.read_parquet(bytes)
  assert_eq(decoded, table)

  let dt_col = decoded.column("dt").unwrap()
  assert_eq(
    @moon_parquet.format_logical_value(
      dt_col.data.value_at(0),
      dt_col.logical_type,
      dt_col.converted_type,
    ),
    "2024-02-29",
  )
  assert_eq(
    @moon_parquet.format_logical_value(
      dt_col.data.value_at(1),
      dt_col.logical_type,
      dt_col.converted_type,
    ),
    "1969-12-31",
  )
  let amt_col = decoded.column("amount").unwrap()
  assert_eq(
    @moon_parquet.format_logical_value(
      amt_col.data.value_at(0),
      amt_col.logical_type,
      amt_col.converted_type,
    ),
    "1234.56",
  )
  assert_eq(
    @moon_parquet.format_logical_value(
      amt_col.data.value_at(1),
      amt_col.logical_type,
      amt_col.converted_type,
    ),
    "-0.50",
  )
  let uid_col = decoded.column("uid").unwrap()
  assert_eq(
    @moon_parquet.format_logical_value(
      uid_col.data.value_at(0),
      uid_col.logical_type,
      uid_col.converted_type,
    ),
    "550e8400-e29b-41d4-a716-446655440000",
  )
  let json_col = decoded.column("payload").unwrap()
  assert_eq(json_col.logical_type, Some(@format.LogicalType::Json))
  assert_eq(
    @moon_parquet.format_logical_value(
      json_col.data.value_at(0),
      json_col.logical_type,
      json_col.converted_type,
    ),
    "{\"ok\":true}",
  )
}

///|
test "logical_types: decode real PyArrow 27.0.0 logical-types Parquet file" {
  let bytes = hex_to_bytes(fixture_logical_hex())
  let tbl = @moon_parquet.read_parquet(bytes)
  assert_eq(tbl.num_rows(), 3)
  let fmt = fn(col_name : String, row : Int32) -> String {
    let col = tbl.column(col_name).unwrap()
    @moon_parquet.format_logical_value(
      col.data.value_at(row),
      col.logical_type,
      col.converted_type,
    )
  }
  assert_eq(fmt("dt", 0), "1969-12-31")
  assert_eq(fmt("dt", 1), "2000-02-29")
  assert_eq(fmt("dt", 2), "NULL")
  assert_eq(fmt("ts_ms", 0), "2024-06-15T12:30:45.123Z")
  assert_eq(fmt("ts_ms", 1), "1969-12-31T23:59:59.500Z")
  assert_eq(fmt("ts_us", 0), "2025-01-02T03:04:05.654321")
  assert_eq(fmt("ts_us", 2), "1970-01-01T00:00:00.000000")
  assert_eq(fmt("dec", 0), "12345.67")
  assert_eq(fmt("dec", 1), "-0.05")
  assert_eq(fmt("dec", 2), "NULL")
  assert_eq(fmt("i8", 0), "-128")
  assert_eq(fmt("i8", 1), "127")
  assert_eq(fmt("u8", 1), "255")
  assert_eq(fmt("u32", 1), "4000000000")
  assert_eq(fmt("u64", 1), "18446744073709551615")
  assert_eq(fmt("uid", 0), "550e8400-e29b-41d4-a716-446655440000")
  assert_eq(fmt("uid", 1), "00112233-4455-6677-8899-aabbccddeeff")
}

///|
fn expected_pyarrow_nested_rows() -> Array[@moon_parquet.NestedValue] {
  let s = fn(v : String) {
    @moon_parquet.NestedValue::Primitive(@moon_parquet.Value::String(v))
  }
  let i32 = fn(v : Int32) {
    @moon_parquet.NestedValue::Primitive(@moon_parquet.Value::Int32(v))
  }
  let i64 = fn(v : Int64) {
    @moon_parquet.NestedValue::Primitive(@moon_parquet.Value::Int64(v))
  }
  let nul = @moon_parquet.NestedValue::Null
  [
    @moon_parquet.NestedValue::Struct([
      ("id", i32(1)),
      (
        "profile",
        @moon_parquet.NestedValue::Struct([
          ("name", s("Alice")),
          ("age", i32(30)),
        ]),
      ),
      ("scores", @moon_parquet.NestedValue::List([i32(10), i32(20)])),
      (
        "matrix",
        @moon_parquet.NestedValue::List([
          @moon_parquet.NestedValue::List([i64(1L), i64(2L)]),
          @moon_parquet.NestedValue::List([]),
          nul,
          @moon_parquet.NestedValue::List([i64(3L)]),
        ]),
      ),
      (
        "items",
        @moon_parquet.NestedValue::List([
          @moon_parquet.NestedValue::Struct([("sku", s("A")), ("qty", i32(2))]),
          @moon_parquet.NestedValue::Struct([("sku", s("B")), ("qty", nul)]),
        ]),
      ),
      (
        "attrs",
        @moon_parquet.NestedValue::Map([(s("x"), i64(100L)), (s("y"), nul)]),
      ),
    ]),
    @moon_parquet.NestedValue::Struct([
      ("id", i32(2)),
      ("profile", nul),
      ("scores", @moon_parquet.NestedValue::List([])),
      ("matrix", @moon_parquet.NestedValue::List([])),
      ("items", @moon_parquet.NestedValue::List([])),
      ("attrs", @moon_parquet.NestedValue::Map([])),
    ]),
    @moon_parquet.NestedValue::Struct([
      ("id", i32(3)),
      (
        "profile",
        @moon_parquet.NestedValue::Struct([("name", s("Bob")), ("age", nul)]),
      ),
      ("scores", nul),
      ("matrix", nul),
      ("items", nul),
      ("attrs", nul),
    ]),
    @moon_parquet.NestedValue::Struct([
      ("id", i32(4)),
      (
        "profile",
        @moon_parquet.NestedValue::Struct([("name", nul), ("age", i32(42))]),
      ),
      ("scores", @moon_parquet.NestedValue::List([nul, i32(99)])),
      (
        "matrix",
        @moon_parquet.NestedValue::List([
          @moon_parquet.NestedValue::List([nul]),
          @moon_parquet.NestedValue::List([]),
        ]),
      ),
      (
        "items",
        @moon_parquet.NestedValue::List([
          @moon_parquet.NestedValue::Struct([("sku", s("C")), ("qty", i32(5))]),
        ]),
      ),
      ("attrs", @moon_parquet.NestedValue::Map([(s("z"), i64(-7L))])),
    ]),
  ]
}

///|
test "dremel: decode real PyArrow 27.0.0 nested Parquet (V1 and V2+Dict, multi-RG)" {
  let expected = expected_pyarrow_nested_rows()
  // PyArrow DataPage V1, 2 row groups, Snappy
  let v1_bytes = hex_to_bytes(fixture_nested_v1_hex())
  let rows_v1 = @moon_parquet.read_nested_parquet(v1_bytes)
  assert_eq(rows_v1, expected)
  // PyArrow DataPage V2 + RLE_DICTIONARY, 2 row groups, Snappy
  let v2_bytes = hex_to_bytes(fixture_nested_v2_hex())
  let rows_v2 = @moon_parquet.read_nested_parquet(v2_bytes)
  assert_eq(rows_v2, expected)
  // Verify JSON serialization of complex nested record
  let json0 = rows_v1[0].to_json()
  assert_true(json0.contains("\"name\":\"Alice\""))
  assert_true(json0.contains("\"matrix\":[[1,2],[],null,[3]]"))
  assert_true(json0.contains("\"attrs\":{\"x\":100,\"y\":null}"))
  // Verify exact roundtrip writing back with MoonBit write_nested_parquet
  let (meta, _) = @moon_parquet.read_metadata(v1_bytes)
  let rewritten_v1 = @moon_parquet.write_nested_parquet(meta.schema, rows_v1, config={
    ..@moon_parquet.WriterConfig::default(),
    row_group_size: 2,
    data_page_v2: false,
  })
  assert_eq(@moon_parquet.read_nested_parquet(rewritten_v1), expected)
  let rewritten_v2 = @moon_parquet.write_nested_parquet(meta.schema, rows_v1, config={
    ..@moon_parquet.WriterConfig::default(),
    codec: @compression.Codec::Gzip,
    encoding: @moon_parquet.ColumnEncoding::Dictionary,
    row_group_size: 2,
    data_page_v2: true,
  })
  assert_eq(@moon_parquet.read_nested_parquet(rewritten_v2), expected)
}

///|
test "dremel: exact def/rep levels for List<List<Int64>> and List<Struct<List<Int32>, String>>" {
  let schema = @moon_parquet.build_nested_schema([
    @moon_parquet.NestedField::List(
      name="matrix",
      repetition=@format.FieldRepetitionType::Optional,
      element=@moon_parquet.NestedField::List(
        name="element",
        repetition=@format.FieldRepetitionType::Optional,
        element=@moon_parquet.NestedField::Primitive(
          name="element",
          physical_type=@format.PhysicalType::Int64,
          repetition=@format.FieldRepetitionType::Optional,
          logical_type=None,
          converted_type=None,
          type_length=None,
        ),
      ),
    ),
    @moon_parquet.NestedField::List(
      name="groups",
      repetition=@format.FieldRepetitionType::Optional,
      element=@moon_parquet.NestedField::Struct(
        name="element",
        repetition=@format.FieldRepetitionType::Optional,
        fields=[
          @moon_parquet.NestedField::List(
            name="nums",
            repetition=@format.FieldRepetitionType::Optional,
            element=@moon_parquet.NestedField::Primitive(
              name="element",
              physical_type=@format.PhysicalType::Int32,
              repetition=@format.FieldRepetitionType::Optional,
              logical_type=None,
              converted_type=None,
              type_length=None,
            ),
          ),
          @moon_parquet.NestedField::Primitive(
            name="label",
            physical_type=@format.PhysicalType::ByteArray,
            repetition=@format.FieldRepetitionType::Optional,
            logical_type=Some(@format.LogicalType::String),
            converted_type=Some(@format.ConvertedType::Utf8),
            type_length=None,
          ),
        ],
      ),
    ),
  ])
  let i32 = fn(v : Int32) {
    @moon_parquet.NestedValue::Primitive(@moon_parquet.Value::Int32(v))
  }
  let i64 = fn(v : Int64) {
    @moon_parquet.NestedValue::Primitive(@moon_parquet.Value::Int64(v))
  }
  let s = fn(v : String) {
    @moon_parquet.NestedValue::Primitive(@moon_parquet.Value::String(v))
  }
  let nul = @moon_parquet.NestedValue::Null
  let rows : Array[@moon_parquet.NestedValue] = [
    @moon_parquet.NestedValue::Struct([
      (
        "matrix",
        @moon_parquet.NestedValue::List([
          @moon_parquet.NestedValue::List([i64(1L), i64(2L)]),
          @moon_parquet.NestedValue::List([]),
          nul,
          @moon_parquet.NestedValue::List([i64(3L)]),
        ]),
      ),
      (
        "groups",
        @moon_parquet.NestedValue::List([
          @moon_parquet.NestedValue::Struct([
            ("nums", @moon_parquet.NestedValue::List([i32(10), i32(20)])),
            ("label", s("first")),
          ]),
          @moon_parquet.NestedValue::Struct([
            ("nums", @moon_parquet.NestedValue::List([])),
            ("label", s("second")),
          ]),
        ]),
      ),
    ]),
    @moon_parquet.NestedValue::Struct([
      ("matrix", nul),
      ("groups", @moon_parquet.NestedValue::List([])),
    ]),
  ]
  let shredded = @moon_parquet.shred_nested_rows(schema, rows)
  assert_eq(shredded.length(), 3)
  // Verify exact Dremel def/rep levels on matrix (max_def=5, max_rep=2)
  assert_eq(shredded[0].def_levels, [5, 5, 3, 2, 5, 0])
  assert_eq(shredded[0].rep_levels, [0, 2, 1, 1, 1, 0])
  // Verify groups.nums (max_def=6, max_rep=2) and groups.label (max_def=4, max_rep=1)
  assert_eq(shredded[1].def_levels, [6, 6, 4, 1])
  assert_eq(shredded[1].rep_levels, [0, 2, 1, 0])
  assert_eq(shredded[2].def_levels, [4, 4, 1])
  assert_eq(shredded[2].rep_levels, [0, 1, 0])
  // Exact reassembly from shredded columns
  let reassembled = @moon_parquet.reassemble_nested_rows(schema, shredded, 2)
  assert_eq(reassembled, rows)
  // Full Parquet binary roundtrip
  let pq_bytes = @moon_parquet.write_nested_parquet(schema, rows)
  assert_eq(@moon_parquet.read_nested_parquet(pq_bytes), rows)
}

///|
test "stream: ParquetStreamWriter and ParquetFileReader streaming with predicate pruning" {
  let specs = [
    @moon_parquet.ColumnSpec::int32("id", nullable=false),
    @moon_parquet.ColumnSpec::string("dept", nullable=false),
    @moon_parquet.ColumnSpec::double("salary", nullable=true),
  ]
  let writer = @moon_parquet.ParquetStreamWriter::new(specs, config={
    ..@moon_parquet.WriterConfig::default(),
    row_group_size: 3,
    codec: @compression.Codec::Snappy,
    write_statistics: true,
  })
  // Batch 1 (3 rows -> RG 0: salaries 10..30)
  let b1 = @moon_parquet.TableBuilder::new()
    .add_int32("id", [Some(1), Some(2), Some(3)], nullable=false)
    .add_string(
      "dept",
      [Some("eng"), Some("eng"), Some("sales")],
      nullable=false,
    )
    .add_double("salary", [Some(10.0), Some(20.0), Some(30.0)])
    .build()
  // Empty batch (no-op)
  let b_empty = @moon_parquet.TableBuilder::new()
    .add_int32("id", [], nullable=false)
    .add_string("dept", [], nullable=false)
    .add_double("salary", [])
    .build()
  // Batch 2 (5 rows -> auto-splits into RG 1 [100..300] and RG 2 [400..500])
  let b2 = @moon_parquet.TableBuilder::new()
    .add_int32(
      "id",
      [Some(4), Some(5), Some(6), Some(7), Some(8)],
      nullable=false,
    )
    .add_string(
      "dept",
      [Some("eng"), Some("ops"), Some("sales"), Some("eng"), Some("ops")],
      nullable=false,
    )
    .add_double("salary", [
      Some(100.0),
      Some(200.0),
      Some(300.0),
      Some(400.0),
      Some(500.0),
    ])
    .build()

  writer.write_batch(b1)
  writer.write_batch(b_empty)
  writer.write_batch(b2)
  assert_eq(writer.rows_written(), 8L)
  assert_eq(writer.row_groups_written(), 3)
  let pq_bytes = writer.finish()

  // Write after finish raises InvalidArgument
  let after_finish = try {
    writer.write_batch(b1)
    true
  } catch {
    _ => false
  }
  assert_eq(after_finish, false)

  // Open once with ParquetFileReader
  let reader = @moon_parquet.ParquetFileReader::open(pq_bytes)
  assert_eq(reader.num_row_groups(), 3)
  assert_eq(reader.num_rows(), 8L)
  assert_eq(reader.schema().num_columns(), 3)
  assert_eq(reader.metadata().num_rows, 8L)

  // Predicate salary >= 250.0 MUST prune RG 0 (max=30.0) -> None!
  let opts : @moon_parquet.ReadOptions = {
    columns: Some(["id", "salary"]),
    predicate: Some(
      @moon_parquet.Predicate::Gte("salary", @moon_parquet.Value::Double(250.0)),
    ),
    max_rows: None,
  }
  assert_eq(reader.read_row_group(0, options=opts), None)
  let rg1 = reader.read_row_group(1, options=opts).unwrap()
  assert_eq(rg1.column_names(), ["id", "salary"])
  assert_eq(rg1.num_rows(), 1)
  assert_eq(rg1.row(0), [
    @moon_parquet.Value::Int32(6),
    @moon_parquet.Value::Double(300.0),
  ])

  // Stream through all batches via next_batch(options=opts): skips RG 0 automatically!
  let mut batches_seen = 0
  let mut total_rows = 0
  while reader.next_batch(options=opts) is Some(batch) {
    batches_seen += 1
    total_rows += batch.num_rows()
  }
  assert_eq(batches_seen, 2)
  assert_eq(total_rows, 3) // ids 6, 7, 8
  assert_eq(reader.next_batch(options=opts), None)

  // Reset and stream entire file unfiltered
  reader.reset()
  assert_eq(reader.current_row_group(), 0)
  let mut full_rows = 0
  while reader.next_batch() is Some(batch) {
    full_rows += batch.num_rows()
  }
  assert_eq(full_rows, 8)
}

///|
test "query_ops: multi-key stable sort_by (nulls-last), distinct, limit, head" {
  let table = @moon_parquet.TableBuilder::new()
    .add_int32("row_id", [Some(0), Some(1), Some(2), Some(3), Some(4), Some(5)])
    .add_string("dept", [
      Some("eng"),
      None,
      Some("eng"),
      Some("art"),
      Some("eng"),
      Some("art"),
    ])
    .add_int32("score", [
      Some(90),
      Some(50),
      Some(90),
      Some(70),
      None,
      Some(100),
    ])
    .build()

  // Sort by (dept ASC, score DESC): NULLs last for BOTH asc and desc!
  // art: (row 5, 100), (row 3, 70)
  // eng: (row 0, 90), (row 2, 90) [stable tie order preserved!], (row 4, NULL)
  // NULL: (row 1, 50)
  let sorted = table.sort_by([("dept", true), ("score", false)])
  assert_eq(
    sorted.column("row_id").unwrap().data,
    @moon_parquet.ColumnData::Int32Col([
      Some(5),
      Some(3),
      Some(0),
      Some(2),
      Some(4),
      Some(1),
    ]),
  )

  // Top 3 via limit and head
  let top3 = sorted.limit(3)
  assert_eq(top3.num_rows(), 3)
  assert_eq(top3, sorted.head(3))
  assert_eq(
    top3.column("row_id").unwrap().data,
    @moon_parquet.ColumnData::Int32Col([Some(5), Some(3), Some(0)]),
  )

  // Distinct by subset ["dept"] preserves first-seen order: eng, NULL, art
  let dist_dept = table.distinct(columns=["dept"])
  assert_eq(dist_dept.num_rows(), 3)
  assert_eq(
    dist_dept.column("row_id").unwrap().data,
    @moon_parquet.ColumnData::Int32Col([Some(0), Some(1), Some(3)]),
  )

  // Full-row distinct removes exact duplicates (including duplicate NULL rows)
  let dup_tbl = @moon_parquet.TableBuilder::new()
    .add_string("k", [Some("a"), Some("b"), Some("a"), None, None])
    .add_int32("v", [Some(1), Some(2), Some(1), None, None])
    .build()
  let dist_all = dup_tbl.distinct()
  assert_eq(dist_all.num_rows(), 3)
  assert_eq(dist_all.row(0), [
    @moon_parquet.Value::String("a"),
    @moon_parquet.Value::Int32(1),
  ])
  assert_eq(dist_all.row(1), [
    @moon_parquet.Value::String("b"),
    @moon_parquet.Value::Int32(2),
  ])
  assert_eq(dist_all.row(2), [
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
  ])
}

///|
test "query_ops: O(N+M) hash inner_join and left_join with nulls and column collisions" {
  let employees = @moon_parquet.TableBuilder::new()
    .add_int32("emp_id", [Some(1), Some(2), Some(3), Some(4)])
    .add_string("name", [
      Some("Alice"),
      Some("Bob"),
      Some("Carol"),
      Some("Dave"),
    ])
    .add_int32("dept_id", [Some(10), Some(20), None, Some(99)])
    .build()
  let departments = @moon_parquet.TableBuilder::new()
    .add_int64("id", [Some(10L), Some(20L), Some(20L), None])
    .add_string("name", [
      Some("Engineering"),
      Some("Sales-US"),
      Some("Sales-EU"),
      Some("Ghost"),
    ])
    .build()

  // Cross-type Int32 <-> Int64 inner_join; NULL dept_id never matches NULL id; 1:N expands Bob into 2 rows
  let inner = employees.inner_join(departments, "dept_id", "id")
  assert_eq(inner.column_names(), [
    "emp_id", "name", "dept_id", "id", "name_right",
  ])
  assert_eq(inner.num_rows(), 3)
  assert_eq(inner.row(0), [
    @moon_parquet.Value::Int32(1),
    @moon_parquet.Value::String("Alice"),
    @moon_parquet.Value::Int32(10),
    @moon_parquet.Value::Int64(10L),
    @moon_parquet.Value::String("Engineering"),
  ])
  assert_eq(inner.row(1), [
    @moon_parquet.Value::Int32(2),
    @moon_parquet.Value::String("Bob"),
    @moon_parquet.Value::Int32(20),
    @moon_parquet.Value::Int64(20L),
    @moon_parquet.Value::String("Sales-US"),
  ])
  assert_eq(inner.row(2), [
    @moon_parquet.Value::Int32(2),
    @moon_parquet.Value::String("Bob"),
    @moon_parquet.Value::Int32(20),
    @moon_parquet.Value::Int64(20L),
    @moon_parquet.Value::String("Sales-EU"),
  ])

  // left_join retains Carol (NULL key) and Dave (unmatched 99) with NULL right columns
  let left_res = employees.left_join(departments, "dept_id", "id")
  assert_eq(left_res.num_rows(), 5)
  assert_eq(left_res.row(3), [
    @moon_parquet.Value::Int32(3),
    @moon_parquet.Value::String("Carol"),
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
  ])
  assert_eq(left_res.row(4), [
    @moon_parquet.Value::Int32(4),
    @moon_parquet.Value::String("Dave"),
    @moon_parquet.Value::Int32(99),
    @moon_parquet.Value::Null,
    @moon_parquet.Value::Null,
  ])

  // Incompatible join key types raise SchemaMismatch
  let bad_join = Some(employees.inner_join(departments, "name", "id")) catch {
    _ => None
  }
  assert_true(bad_join is None)
}

///|
test "dremel: direct REPEATED field and 2-level legacy LIST schema roundtrip" {
  // Schema:
  // message legacy {
  //   required int32 id;
  //   repeated int32 direct_tags;
  //   optional group legacy_list (LIST) {
  //     repeated binary element (STRING);
  //   }
  // }
  let schema : Array[@format.SchemaElement] = [
    {
      physical_type: None,
      type_length: None,
      repetition_type: None,
      name: "legacy",
      num_children: Some(3),
      converted_type: None,
      scale: None,
      precision: None,
      field_id: None,
      logical_type: None,
    },
    {
      physical_type: Some(@format.PhysicalType::Int32),
      type_length: None,
      repetition_type: Some(@format.FieldRepetitionType::Required),
      name: "id",
      num_children: None,
      converted_type: None,
      scale: None,
      precision: None,
      field_id: None,
      logical_type: None,
    },
    {
      physical_type: Some(@format.PhysicalType::Int32),
      type_length: None,
      repetition_type: Some(@format.FieldRepetitionType::Repeated),
      name: "direct_tags",
      num_children: None,
      converted_type: None,
      scale: None,
      precision: None,
      field_id: None,
      logical_type: None,
    },
    {
      physical_type: None,
      type_length: None,
      repetition_type: Some(@format.FieldRepetitionType::Optional),
      name: "legacy_list",
      num_children: Some(1),
      converted_type: Some(@format.ConvertedType::List),
      scale: None,
      precision: None,
      field_id: None,
      logical_type: Some(@format.LogicalType::List),
    },
    {
      physical_type: Some(@format.PhysicalType::ByteArray),
      type_length: None,
      repetition_type: Some(@format.FieldRepetitionType::Repeated),
      name: "element",
      num_children: None,
      converted_type: Some(@format.ConvertedType::Utf8),
      scale: None,
      precision: None,
      field_id: None,
      logical_type: Some(@format.LogicalType::String),
    },
  ]
  let i32 = fn(v : Int32) {
    @moon_parquet.NestedValue::Primitive(@moon_parquet.Value::Int32(v))
  }
  let s = fn(v : String) {
    @moon_parquet.NestedValue::Primitive(@moon_parquet.Value::String(v))
  }
  let rows : Array[@moon_parquet.NestedValue] = [
    @moon_parquet.NestedValue::Struct([
      ("id", i32(1)),
      ("direct_tags", @moon_parquet.NestedValue::List([i32(7), i32(8)])),
      ("legacy_list", @moon_parquet.NestedValue::List([s("a"), s("b")])),
    ]),
    @moon_parquet.NestedValue::Struct([
      ("id", i32(2)),
      ("direct_tags", @moon_parquet.NestedValue::List([])),
      ("legacy_list", @moon_parquet.NestedValue::List([])),
    ]),
    @moon_parquet.NestedValue::Struct([
      ("id", i32(3)),
      ("direct_tags", @moon_parquet.NestedValue::List([i32(9)])),
      ("legacy_list", @moon_parquet.NestedValue::Null),
    ]),
  ]
  let bytes = @moon_parquet.write_nested_parquet(schema, rows)
  assert_eq(@moon_parquet.read_nested_parquet(bytes), rows)
}

///|
test "stream: ParquetStreamWriter::from_table_schema and DataPageV2 roundtrip" {
  let batch1 = @moon_parquet.TableBuilder::new()
    .add_int32("k", [Some(1), Some(2)], nullable=false)
    .add_string("v", [Some("x"), None])
    .build()
  let batch2 = @moon_parquet.TableBuilder::new()
    .add_int32("k", [Some(3)], nullable=false)
    .add_string("v", [Some("z")])
    .build()
  let sw = @moon_parquet.ParquetStreamWriter::from_table_schema(batch1, config={
    ..@moon_parquet.WriterConfig::default(),
    data_page_v2: true,
    codec: @compression.Codec::Gzip,
    row_group_size: 2,
  })
  sw.write_batch(batch1)
  sw.write_batch(batch2)
  let pq = sw.finish()
  let r = @moon_parquet.ParquetFileReader::open(pq)
  assert_eq(r.num_row_groups(), 2)
  assert_eq(r.num_rows(), 3L)
  let full = @moon_parquet.read_parquet(pq)
  assert_eq(full.num_rows(), 3)
  assert_eq(full.row(2), [
    @moon_parquet.Value::Int32(3),
    @moon_parquet.Value::String("z"),
  ])
}

///|
fn fixture_nested_v1_hex() -> String {
  "504152311506151415145c150415001504150015041500121c180402000000180401000000160028" +
  "04020000001804010000001111000000040101000000020000001506151815185c15041502150415" +
  "0015061500121c36022805416c6963651805416c696365111100000003020005000000416c696365" +
  "1506150e150e5c150415021504150015061500121c18041e00000018041e000000160228041e0000" +
  "0018041e00000011110000000302001e0000001506151a151a5c150615021504150015061504121c" +
  "18041400000018040a000000160228041400000018040a00000011110000000302031f000a000000" +
  "140000001506153e153c5c150c15061504150015081506111c180803000000000000001808010000" +
  "000000000016062808030000000000000018080100000000000000111100000003580103edd40018" +
  "04010009013c020000000000000003000000000000001506152015205c1506150215041500150815" +
  "04121c36022801421801411111000000030203640000010000004101000000421506151415145c15" +
  "0615041504150015081504121c180402000000180402000000160428040200000018040200000011" +
  "110000000302035c0000020000001506151e151e5c150615021504150015061504121c3602280179" +
  "18017811110000000302031a00010000007801000000791506151a151a5c15061504150415001506" +
  "1504121c180864000000000000001808640000000000000016042808640000000000000018086400" +
  "00000000000011110000000302031b0064000000000000001506151415145c150415001504150015" +
  "041500121c1804040000001804030000001600280404000000180403000000111100000004010300" +
  "0000040000001506151415145c150415021504150015061500121c36022803426f621803426f6211" +
  "1100000003060003000000426f621506150e150e5c150415021504150015061500121c18042a0000" +
  "0018042a000000160228042a00000018042a00000011110000000309002a0000001506151215125c" +
  "150615041504150015061504121c1804630000001804630000001604280463000000180463000000" +
  "11110000000304033800630000001506150e150e5c150615061504150015081506121c3606000000" +
  "03100003e000001506151615165c150415021504150015081504121c360228014318014311110000" +
  "0004000320000001000000431506151415145c150415021504150015081504121c18040500000018" +
  "04050000001602280405000000180405000000111100000004000320000005000000150615141514" +
  "5c150415021504150015061504121c360228017a18017a11110000000400030800010000007a1506" +
  "151a151a5c150415021504150015061504121c1808f9ffffffffffffff1808f9ffffffffffffff16" +
  "022808f9ffffffffffffff1808f9ffffffffffffff11110000000400030c00f9ffffffffffffff15" +
  "0419fc1635001806736368656d61150c001502250218026964003502180770726f66696c65150400" +
  "150c250218046e616d6525004c1c000000150225021803616765003502180673636f726573150215" +
  "064c3c000000350418046c697374150200150225021807656c656d656e7400350218066d61747269" +
  "78150215064c3c000000350418046c69737415020035021807656c656d656e74150215064c3c0000" +
  "00350418046c697374150200150425021807656c656d656e7400350218056974656d73150215064c" +
  "3c000000350418046c69737415020035021807656c656d656e74150400150c25021803736b752500" +
  "4c1c00000015022502180371747900350218056174747273150215024c2c000000350418096b6579" +
  "5f76616c7565150400150c250018036b657925004c1c00000015042502180576616c756500160819" +
  "2c199c26001c150219250600191802696415021604167c167c26083c180402000000180401000000" +
  "1600280402000000180401000000111100191c150015001502003c29061926000400000026001c15" +
  "0c1925060019280770726f66696c65046e616d6515021604166c166c2684013c36022805416c6963" +
  "651805416c696365111100191c150015001502003c160a1906193602000200000026001c15021925" +
  "060019280770726f66696c6503616765150216041676167626f0013c18041e00000018041e000000" +
  "160228041e00000018041e000000111100191c150015001502003c2906193602000200000026001c" +
  "15021925060019380673636f726573046c69737407656c656d656e741502160616820116820126e6" +
  "023c18041400000018040a000000160228041400000018040a000000111100191c15001500150200" +
  "3c2926040219460002000400000026001c1504192506001958066d6174726978046c69737407656c" +
  "656d656e74046c69737407656c656d656e741502160c16c60116c40126e8033c1808030000000000" +
  "00001808010000000000000016062808030000000000000018080100000000000000111100191c15" +
  "0015001502003c2936040602196600020202000600000026001c150c192506001948056974656d73" +
  "046c69737407656c656d656e7403736b75150216061664166426ac053c3602280142180141111100" +
  "191c150015001502003c1604192604021956000200000400000026001c1502192506001948056974" +
  "656d73046c69737407656c656d656e740371747915021606167c167c2690063c1804020000001804" +
  "020000001604280402000000180402000000111100191c150015001502003c292604021956000200" +
  "020200000026001c150c192506001938056174747273096b65795f76616c7565036b657915021606" +
  "16621662268c073c3602280179180178111100191c150015001502003c1604192604021936000204" +
  "00000026001c1504192506001938056174747273096b65795f76616c75650576616c756515021606" +
  "16a20116a20126ee073c180864000000000000001808640000000000000016042808640000000000" +
  "000018086400000000000000111100191c150015001502003c29260402194600020202000000168a" +
  "091604260816880900199c26001c150219250600191802696415021604167c167c2690093c180404" +
  "0000001804030000001600280404000000180403000000111100191c150015001502003c29061926" +
  "000400000026001c150c1925060019280770726f66696c65046e616d651502160416601660268c0a" +
  "3c36022803426f621803426f62111100191c150015001502003c1606190619360002020000002600" +
  "1c15021925060019280770726f66696c6503616765150216041676167626ec0a3c18042a00000018" +
  "042a000000160228042a00000018042a000000111100191c150015001502003c2906193600020200" +
  "000026001c15021925060019380673636f726573046c69737407656c656d656e7415021606167a16" +
  "7a26e20b3c1804630000001804630000001604280463000000180463000000111100191c15001500" +
  "1502003c2926040219460200020200000026001c1504192506001958066d6174726978046c697374" +
  "07656c656d656e74046c69737407656c656d656e74150216061642164226dc0c3c360600191c1500" +
  "15001502003c2936040200196602000002020000000026001c150c192506001948056974656d7304" +
  "6c69737407656c656d656e7403736b7515021604165a165a269e0d3c360228014318014311110019" +
  "1c150015001502003c1602192604001956020000000200000026001c150219250600194805697465" +
  "6d73046c69737407656c656d656e740371747915021604167c167c26f80d3c180405000000180405" +
  "0000001602280405000000180405000000111100191c150015001502003c29260400195602000000" +
  "0200000026001c150c192506001938056174747273096b65795f76616c7565036b65791502160416" +
  "58165826f40e3c360228017a18017a111100191c150015001502003c160219260400193602000200" +
  "000026001c1504192506001938056174747273096b65795f76616c75650576616c75651502160416" +
  "a20116a20126cc0f3c1808f9ffffffffffffff1808f9ffffffffffffff16022808f9ffffffffffff" +
  "ff1808f9ffffffffffffff111100191c150015001502003c2926040019460200000200000016de07" +
  "160426900916de07002820706172717565742d6370702d6172726f772076657273696f6e2032372e" +
  "302e30199c1c00001c00001c00001c00001c00001c00001c00001c00001c000000f2070000504152" +
  "31"
}

///|
fn fixture_nested_v2_hex() -> String {
  "504152311504151015144c15041500120000081c01000000020000001506150a150a5c1504150015" +
  "04151015041500121c18040200000018040100000016002804020000001804010000001111000000" +
  "04010103021504151215164c15021500120000092005000000416c6963651506150c150c5c150415" +
  "021504151015061500121c36022805416c6963651805416c69636511110000000302000102001504" +
  "1508150c4c15021500120000040c1e0000001506150c150c5c150415021504151015061500121c18" +
  "041e00000018041e000000160228041e00000018041e000000111100000003020001020015041510" +
  "15144c15041500120000081c0a000000140000001506151015105c15061502150415101506150412" +
  "1c18041400000018040a000000160228041400000018040a00000011110000000302031f00010302" +
  "15041530152e4c150615001200001804010009013c02000000000000000300000000000000150615" +
  "1615165c150c15061504151015081506121c18080300000000000000180801000000000000001606" +
  "2808030000000000000018080100000000000000111100000003580103edd4000203240015041514" +
  "15184c150415001200000a24010000004101000000421506151215125c1506150215041510150815" +
  "04121c3602280142180141111100000003020364000001030215041508150c4c1502150012000004" +
  "0c020000001506151215125c150615041504151015081504121c1804020000001804020000001604" +
  "28040200000018040200000011110000000302035c00000102001504151415184c15041500120000" +
  "0a24010000007801000000791506151015105c150615021504151015061504121c36022801791801" +
  "7811110000000302031a000103021504151015144c15021500120000081c64000000000000001506" +
  "151015105c150615041504151015061504121c180864000000000000001808640000000000000016" +
  "04280864000000000000001808640000000000000011110000000302031b00010200150415101514" +
  "4c15041500120000081c03000000040000001506150a150a5c150415001504151015041500121c18" +
  "04040000001804030000001600280404000000180403000000111100000004010103021504150e15" +
  "124c15021500120000071803000000426f621506150c150c5c150415021504151015061500121c36" +
  "022803426f621803426f62111100000003060001020015041508150c4c15021500120000040c2a00" +
  "00001506150c150c5c150415021504151015061500121c18042a00000018042a000000160228042a" +
  "00000018042a000000111100000003090001020015041508150c4c15021500120000040c63000000" +
  "1506151015105c150615041504151015061504121c18046300000018046300000016042804630000" +
  "00180463000000111100000003040338000102001504150015024c15001500120000001506151015" +
  "105c150615061504151015081506121c360600000003100003e00000001504150a150e4c15021500" +
  "120000051001000000431506151215125c150415021504151015081504121c360228014318014311" +
  "1100000004000320000001020015041508150c4c15021500120000040c050000001506151215125c" +
  "150415021504151015081504121c1804050000001804050000001602280405000000180405000000" +
  "11110000000400032000000102001504150a150e4c150215001200000510010000007a1506151015" +
  "105c150415021504151015061504121c360228017a18017a11110000000400030800010200150415" +
  "1015144c15021500120000081cf9ffffffffffffff1506151015105c150415021504151015061504" +
  "121c1808f9ffffffffffffff1808f9ffffffffffffff16022808f9ffffffffffffff1808f9ffffff" +
  "ffffffff11110000000400030c00010200150419fc1635001806736368656d61150c001502250218" +
  "026964003502180770726f66696c65150400150c250218046e616d6525004c1c0000001502250218" +
  "03616765003502180673636f726573150215064c3c000000350418046c6973741502001502250218" +
  "07656c656d656e7400350218066d6174726978150215064c3c000000350418046c69737415020035" +
  "021807656c656d656e74150215064c3c000000350418046c697374150200150425021807656c656d" +
  "656e7400350218056974656d73150215064c3c000000350418046c69737415020035021807656c65" +
  "6d656e74150400150c25021803736b7525004c1c0000001502250218037174790035021805617474" +
  "7273150215024c2c000000350418096b65795f76616c7565150400150c250018036b657925004c1c" +
  "00000015042502180576616c7565001608192c199c26001c15021935000610191802696415021604" +
  "169e0116a201263826081c1804020000001804010000001600280402000000180401000000111100" +
  "192c15041500150200150015101502003c29061926000400000026001c150c193500061019280770" +
  "726f66696c65046e616d6515021604168e0116920126dc0126aa011c36022805416c696365180541" +
  "6c696365111100192c15041500150200150015101502003c160a1906193602000200000026001c15" +
  "02193500061019280770726f66696c650361676515021604169801169c0126e40226bc021c18041e" +
  "00000018041e000000160228041e00000018041e000000111100192c150415001502001500151015" +
  "02003c2906193602000200000026001c1502193500061019380673636f726573046c69737407656c" +
  "656d656e741502160616a40116a80126880426d8031c18041400000018040a000000160228041400" +
  "000018040a000000111100192c15041500150200150015101502003c292604021946000200040000" +
  "0026001c150419350006101958066d6174726978046c69737407656c656d656e74046c6973740765" +
  "6c656d656e741502160c16ea0116e80126ca052680051c1808030000000000000018080100000000" +
  "00000016062808030000000000000018080100000000000000111100192c15041500150200150015" +
  "101502003c2936040602196600020202000600000026001c150c19350006101948056974656d7304" +
  "6c69737407656c656d656e7403736b7515021606168601168a01269c0726e8061c36022801421801" +
  "41111100192c15041500150200150015101502003c1604192604021956000200000400000026001c" +
  "150219350006101948056974656d73046c69737407656c656d656e740371747915021606169e0116" +
  "a201269a0826f2071c1804020000001804020000001604280402000000180402000000111100192c" +
  "15041500150200150015101502003c292604021956000200020200000026001c150c193500061019" +
  "38056174747273096b65795f76616c7565036b65791502160616840116880126c8092694091c3602" +
  "280179180178111100192c15041500150200150015101502003c1604192604021936000204000000" +
  "26001c150419350006101938056174747273096b65795f76616c75650576616c75651502160616c4" +
  "0116c80126cc0a269c0a1c1808640000000000000018086400000000000000160428086400000000" +
  "00000018086400000000000000111100192c15041500150200150015101502003c29260402194600" +
  "02020200000016be0b1604260816dc0b00199c26001c15021935000610191802696415021604169e" +
  "0116a20126940c26e40b1c1804040000001804030000001600280404000000180403000000111100" +
  "192c15041500150200150015101502003c29061926000400000026001c150c193500061019280770" +
  "726f66696c65046e616d651502160416820116860126b40d26860d1c36022803426f621803426f62" +
  "111100192c15041500150200150015101502003c16061906193600020200000026001c1502193500" +
  "061019280770726f66696c650361676515021604169801169c0126b40e268c0e1c18042a00000018" +
  "042a000000160228042a00000018042a000000111100192c15041500150200150015101502003c29" +
  "06193600020200000026001c1502193500061019380673636f726573046c69737407656c656d656e" +
  "7415021606169c0116a00126d00f26a80f1c18046300000018046300000016042804630000001804" +
  "63000000111100192c15041500150200150015101502003c2926040219460200020200000026001c" +
  "150419350006101958066d6174726978046c69737407656c656d656e74046c69737407656c656d65" +
  "6e74150216061660166226e61026c8101c360600192c15041500150200150015101502003c293604" +
  "0200196602000002020000000026001c150c19350006101948056974656d73046c69737407656c65" +
  "6d656e7403736b7515021604167c16800126d41126aa111c3602280143180143111100192c150415" +
  "00150200150015101502003c1602192604001956020000000200000026001c150219350006101948" +
  "056974656d73046c69737407656c656d656e740371747915021604169e0116a20126d21226aa121c" +
  "1804050000001804050000001602280405000000180405000000111100192c150415001502001500" +
  "15101502003c292604001956020000000200000026001c150c19350006101938056174747273096b" +
  "65795f76616c7565036b657915021604167a167e26f61326cc131c360228017a18017a111100192c" +
  "15041500150200150015101502003c160219260400193602000200000026001c1504193500061019" +
  "38056174747273096b65795f76616c75650576616c75651502160416c40116c80126fa1426ca141c" +
  "1808f9ffffffffffffff1808f9ffffffffffffff16022808f9ffffffffffffff1808f9ffffffffff" +
  "ffff111100192c15041500150200150015101502003c29260400194602000002000000168c0a1604" +
  "26e40b16ae0a002820706172717565742d6370702d6172726f772076657273696f6e2032372e302e" +
  "30199c1c00001c00001c00001c00001c00001c00001c00001c00001c000000ce08000050415231"
}

///|
fn fixture_logical_hex() -> String {
  "504152311506151415145c150615021506150015041500121c1804082b00001804ffffffff160228" +
  "04082b00001804ffffffff11110000000303ffffffff082b00001506152415245c15061502150615" +
  "0015041500121c180883f1e01b9001000018080cfeffffffffffff1602280883f1e01b9001000018" +
  "080cfeffffffffffff1111000000030383f1e01b900100000cfeffffffffffff1506152415245c15" +
  "0615021506150015041500121c1808310f436ab02a06001808000000000000000016022808310f43" +
  "6ab02a06001808000000000000000011110000000305310f436ab02a060000000000000000001506" +
  "151815185c150615021506150015041500121c1805000012d6871805fffffffffb16022805000012" +
  "d6871805fffffffffb11110000000303000012d687fffffffffb1506151415145c15061502150615" +
  "0015041500121c18047f000000180480ffffff160228047f000000180480ffffff11110000000303" +
  "80ffffff7f0000001506151415145c150615021506150015041500121c36022804ff000000180400" +
  "0000001111000000030300000000ff0000001506151415145c150615021506150015041500121c36" +
  "02280400286bee180400000000111100000003030000000000286bee1506152415245c1506150215" +
  "06150015041500121c36022808ffffffffffffffff18080000000000000000111100000003030000" +
  "000000000000ffffffffffffffff1506154415445c150615021506150015041500121c3602281055" +
  "0e8400e29b41d4a716446655440000181000112233445566778899aabbccddeeff11110000000303" +
  "550e8400e29b41d4a71644665544000000112233445566778899aabbccddeeff150419ac35001806" +
  "736368656d611512001502250218026474250c4c6c00000015042502180574735f6d7325124c8c11" +
  "1c1c000000000015042502180574735f757325144c8c121c2c0000000000150e150a150218036465" +
  "63250a150415142c5c150415140000001502250218026938251e4cac130811000000150225021802" +
  "753825164cac130812000000150225021803753332251a4cac132012000000150425021803753634" +
  "251c4cac134012000000150e1520150218037569646cec0000001606191c199c26001c1502192506" +
  "00191802647415021606167c167c26083c1804082b00001804ffffffff16022804082b00001804ff" +
  "ffffff111100191c150015001502003c29061926020400000026001c15041925060019180574735f" +
  "6d731502160616ac0116ac012684013c180883f1e01b9001000018080cfeffffffffffff16022808" +
  "83f1e01b9001000018080cfeffffffffffff111100191c150015001502003c290619260204000000" +
  "26001c15041925060019180574735f75731502160616ac0116ac0126b0023c1808310f436ab02a06" +
  "001808000000000000000016022808310f436ab02a060018080000000000000000111100191c1500" +
  "15001502003c29061926020400000026001c150e1925060019180364656315021606168801168801" +
  "26dc033c1805000012d6871805fffffffffb16022805000012d6871805fffffffffb111100191c15" +
  "0015001502003c29061926020400000026001c150219250600191802693815021606167c167c26e4" +
  "043c18047f000000180480ffffff160228047f000000180480ffffff111100191c15001500150200" +
  "3c29061926020400000026001c1502192506001918027538150216061664166426e0053c36022804" +
  "ff000000180400000000111100191c150015001502003c29061926020400000026001c1502192506" +
  "00191803753332150216061664166426c4063c3602280400286bee180400000000111100191c1500" +
  "15001502003c29061926020400000026001c15041925060019180375363415021606168401168401" +
  "26a8073c36022808ffffffffffffffff18080000000000000000111100191c150015001502003c29" +
  "061926020400000026001c150e192506001918037569641502160616c40116c40126ac083c360228" +
  "10550e8400e29b41d4a716446655440000181000112233445566778899aabbccddeeff111100191c" +
  "150015001502003c29061926020400000016e8091606260816e809002820706172717565742d6370" +
  "702d6172726f772076657273696f6e2032372e302e30199c1c00001c00001c00001c00001c00001c" +
  "00001c00001c00001c000000d403000050415231"
}
