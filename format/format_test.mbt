///|
fn hex_nibble(c : Byte) -> Int32 {
  let v = c.to_int()
  if v >= 48 && v <= 57 {
    v - 48
  } else if v >= 97 && v <= 102 {
    v - 87
  } else if v >= 65 && v <= 70 {
    v - 55
  } else {
    0
  }
}

///|
fn bytes_from_hex(hex : String) -> Bytes {
  let n = hex.length() / 2
  let out = FixedArray::make(n, b'\x00')
  let mut idx = 0
  let mut hi = -1
  for ch in hex {
    let nib = hex_nibble(ch.to_int().to_byte())
    if hi < 0 {
      hi = nib
    } else {
      out[idx] = ((hi << 4) | nib).to_byte()
      idx += 1
      hi = -1
    }
  }
  Bytes::from_array(out[:])
}

///|
fn leaf_elem(
  name : String,
  physical_type : @format.PhysicalType,
  repetition_type : @format.FieldRepetitionType,
  type_length? : Int32,
  converted_type? : @format.ConvertedType,
  scale? : Int32,
  precision? : Int32,
  field_id? : Int32,
  logical_type? : @format.LogicalType,
) -> @format.SchemaElement {
  {
    physical_type: Some(physical_type),
    type_length,
    repetition_type: Some(repetition_type),
    name,
    num_children: None,
    converted_type,
    scale,
    precision,
    field_id,
    logical_type,
  }
}

///|
fn group_elem(
  name : String,
  num_children : Int32,
  repetition_type? : @format.FieldRepetitionType,
  converted_type? : @format.ConvertedType,
  logical_type? : @format.LogicalType,
) -> @format.SchemaElement {
  {
    physical_type: None,
    type_length: None,
    repetition_type,
    name,
    num_children: Some(num_children),
    converted_type,
    scale: None,
    precision: None,
    field_id: None,
    logical_type,
  }
}

///|
test "enum thrift id round-trips and error handling" {
  let physicals : Array[@format.PhysicalType] = [
    Boolean,
    Int32,
    Int64,
    Int96,
    Float,
    Double,
    ByteArray,
    FixedLenByteArray,
  ]
  for i in 0..<physicals.length() {
    assert_eq(physicals[i].to_thrift_id(), i)
    assert_eq(@format.PhysicalType::from_thrift_id(i), physicals[i])
  }
  let bad_pt = try {
    ignore(@format.PhysicalType::from_thrift_id(99))
    false
  } catch {
    @format.FormatError::InvalidEnum("PhysicalType", 99) => true
    _ => false
  }
  assert_true(bad_pt)

  let converteds : Array[@format.ConvertedType] = [
    Utf8,
    Map,
    MapKeyValue,
    List,
    Enum,
    Decimal,
    Date,
    TimeMillis,
    TimeMicros,
    TimestampMillis,
    TimestampMicros,
    Uint8,
    Uint16,
    Uint32,
    Uint64,
    Int8,
    Int16,
    Int32,
    Int64,
    Json,
    Bson,
    Interval,
  ]
  for i in 0..<converteds.length() {
    assert_eq(converteds[i].to_thrift_id(), i)
    assert_eq(@format.ConvertedType::from_thrift_id(i), converteds[i])
  }
  let bad_ct = try {
    ignore(@format.ConvertedType::from_thrift_id(-1))
    false
  } catch {
    @format.FormatError::InvalidEnum("ConvertedType", -1) => true
    _ => false
  }
  assert_true(bad_ct)

  let reps : Array[@format.FieldRepetitionType] = [Required, Optional, Repeated]
  for i in 0..<reps.length() {
    assert_eq(reps[i].to_thrift_id(), i)
    assert_eq(@format.FieldRepetitionType::from_thrift_id(i), reps[i])
  }
  let bad_rep = try {
    ignore(@format.FieldRepetitionType::from_thrift_id(3))
    false
  } catch {
    @format.FormatError::InvalidEnum("FieldRepetitionType", 3) => true
    _ => false
  }
  assert_true(bad_rep)

  let pages : Array[@format.PageType] = [
    DataPage,
    IndexPage,
    DictionaryPage,
    DataPageV2,
  ]
  for i in 0..<pages.length() {
    assert_eq(pages[i].to_thrift_id(), i)
    assert_eq(@format.PageType::from_thrift_id(i), pages[i])
  }
  let bad_pt2 = try {
    ignore(@format.PageType::from_thrift_id(7))
    false
  } catch {
    @format.FormatError::InvalidEnum("PageType", 7) => true
    _ => false
  }
  assert_true(bad_pt2)
}

///|
test "LogicalType all variants round-trip through FileMetaData" {
  let logical_types : Array[@format.LogicalType] = [
    String,
    Map,
    List,
    Enum,
    Decimal(scale=2, precision=18),
    Date,
    Time(is_adjusted_to_utc=true, unit=Millis),
    Time(is_adjusted_to_utc=false, unit=Micros),
    Time(is_adjusted_to_utc=true, unit=Nanos),
    Timestamp(is_adjusted_to_utc=true, unit=Millis),
    Timestamp(is_adjusted_to_utc=false, unit=Micros),
    Timestamp(is_adjusted_to_utc=true, unit=Nanos),
    Integer(bit_width=8, is_signed=true),
    Integer(bit_width=16, is_signed=false),
    Integer(bit_width=32, is_signed=true),
    Integer(bit_width=64, is_signed=false),
    Unknown,
    Json,
    Bson,
    Uuid,
    Float16,
  ]
  let schema : Array[@format.SchemaElement] = [
    group_elem("root", logical_types.length()),
  ]
  for i in 0..<logical_types.length() {
    schema.push(
      leaf_elem(
        "c" + i.to_string(),
        ByteArray,
        Optional,
        field_id=i + 1,
        logical_type=logical_types[i],
      ),
    )
  }
  let meta : @format.FileMetaData = {
    version: 2,
    schema,
    num_rows: 0L,
    row_groups: [],
    key_value_metadata: Some([
      { key: "k1", value: Some("v1"), },
      { key: "k2", value: None, },
    ]),
    created_by: Some("moon_parquet test"),
  }
  let encoded = @format.encode_file_metadata(meta)
  let decoded = @format.decode_file_metadata(encoded)
  assert_eq(decoded, meta)
}

///|
test "FileMetaData, Statistics, and PAR1 footer round-trip" {
  let stats : @format.Statistics = {
    max: Some(b"\x0a\x00\x00\x00"),
    min: Some(b"\x01\x00\x00\x00"),
    null_count: Some(2L),
    distinct_count: Some(5L),
    max_value: Some(b"\x0a\x00\x00\x00"),
    min_value: Some(b"\x01\x00\x00\x00"),
    is_max_value_exact: Some(true),
    is_min_value_exact: Some(false),
  }
  let col_meta : @format.ColumnMetaData = {
    physical_type: Int32,
    encodings: [Plain, Rle, RleDictionary],
    path_in_schema: ["amount"],
    codec: Snappy,
    num_values: 10L,
    total_uncompressed_size: 256L,
    total_compressed_size: 128L,
    key_value_metadata: Some([{ key: "unit", value: Some("usd"), }]),
    data_page_offset: 64L,
    index_page_offset: Some(192L),
    dictionary_page_offset: Some(4L),
    statistics: Some(stats),
    encoding_stats: Some([
      { page_type: DictionaryPage, encoding: Plain, count: 1, },
      { page_type: DataPage, encoding: RleDictionary, count: 2, },
    ]),
    bloom_filter_offset: Some(300L),
    bloom_filter_length: Some(64),
  }
  let meta : @format.FileMetaData = {
    version: 2,
    schema: [
      group_elem("schema", 1),
      leaf_elem("amount", Int32, Optional, converted_type=Int32),
    ],
    num_rows: 10L,
    row_groups: [
      {
        columns: [
          {
            file_path: None,
            file_offset: 4L,
            meta_data: Some(col_meta),
            offset_index_offset: Some(400L),
            offset_index_length: Some(32),
            column_index_offset: Some(432L),
            column_index_length: Some(48),
          },
        ],
        total_byte_size: 256L,
        num_rows: 10L,
        sorting_columns: Some([
          { column_idx: 0, descending: false, nulls_first: true, },
        ]),
        file_offset: Some(4L),
        total_compressed_size: Some(128L),
        ordinal: Some(0),
      },
    ],
    key_value_metadata: Some([{ key: "engine", value: Some("moon_parquet"), }]),
    created_by: Some("moon_parquet 0.1.0"),
  }
  let footer_and_magic = @format.encode_footer_and_magic(meta)
  let file_buf = @buffer.Buffer(capacity=4 + footer_and_magic.length())
  file_buf.write_bytesview(@format.PARQUET_MAGIC[:])
  file_buf.write_bytesview(footer_and_magic[:])
  let file_bytes = file_buf.to_bytes()
  let decoded = @format.read_file_metadata(file_bytes)
  assert_eq(decoded, meta)

  // Invalid magic and truncated footer error paths
  assert_true(
    try {
      ignore(@format.read_file_metadata(b"PAR1PAR1"))
      false
    } catch {
      @format.FormatError::TruncatedFooter => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(@format.read_file_metadata(b"NOPE0000PAR1"))
      false
    } catch {
      @format.FormatError::InvalidMagic => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(@format.read_file_metadata(b"PAR1\x00\x00\x00\x00PAR1"))
      false
    } catch {
      @format.FormatError::InvalidFooterLength(0) => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(@format.read_file_metadata(b"PAR1\xff\x00\x00\x00PAR1"))
      false
    } catch {
      @format.FormatError::InvalidFooterLength(255) => true
      _ => false
    },
  )
}

///|
test "PageHeader V1, V2 (is_compressed default/true/false), and Dictionary round-trip" {
  let stats : @format.Statistics = {
    max: None,
    min: None,
    null_count: Some(1L),
    distinct_count: None,
    max_value: Some(b"\x2a\x00\x00\x00"),
    min_value: Some(b"\x01\x00\x00\x00"),
    is_max_value_exact: Some(true),
    is_min_value_exact: Some(true),
  }
  let v1 : @format.PageHeader = {
    page_type: DataPage,
    uncompressed_page_size: 100,
    compressed_page_size: 80,
    crc: Some(123456),
    data_page_header: Some({
      num_values: 16,
      encoding: Plain,
      definition_level_encoding: Rle,
      repetition_level_encoding: Rle,
      statistics: Some(stats),
    }),
    dictionary_page_header: None,
    data_page_header_v2: None,
  }
  let dict : @format.PageHeader = {
    page_type: DictionaryPage,
    uncompressed_page_size: 32,
    compressed_page_size: 28,
    crc: None,
    data_page_header: None,
    dictionary_page_header: Some({
      num_values: 4,
      encoding: Plain,
      is_sorted: Some(true),
    }),
    data_page_header_v2: None,
  }
  let v2_comp : @format.PageHeader = {
    page_type: DataPageV2,
    uncompressed_page_size: 64,
    compressed_page_size: 40,
    crc: None,
    data_page_header: None,
    dictionary_page_header: None,
    data_page_header_v2: Some({
      num_values: 10,
      num_nulls: 2,
      num_rows: 10,
      encoding: DeltaBinaryPacked,
      definition_levels_byte_length: 4,
      repetition_levels_byte_length: 0,
      is_compressed: true,
      statistics: Some(stats),
    }),
  }
  let v2_uncomp : @format.PageHeader = {
    page_type: DataPageV2,
    uncompressed_page_size: 64,
    compressed_page_size: 64,
    crc: None,
    data_page_header: None,
    dictionary_page_header: None,
    data_page_header_v2: Some({
      num_values: 10,
      num_nulls: 2,
      num_rows: 10,
      encoding: Plain,
      definition_levels_byte_length: 4,
      repetition_levels_byte_length: 0,
      is_compressed: false,
      statistics: None,
    }),
  }
  for hdr in [v1, dict, v2_comp, v2_uncomp] {
    let encoded = @format.encode_page_header(hdr)
    // Add trailing payload bytes and leading prefix bytes to verify offset & bytes_consumed
    let buf = @buffer.Buffer(capacity=encoded.length() + 10)
    buf.write_bytesview(b"ABCD"[:])
    buf.write_bytesview(encoded[:])
    buf.write_bytesview(b"PAYLOAD"[:])
    let (decoded, consumed) = @format.decode_page_header(
      buf.to_bytes(),
      offset=4,
    )
    assert_eq(decoded, hdr)
    assert_eq(consumed, encoded.length())
  }

  // Explicitly test DataPageHeaderV2 when field 7 (is_compressed) is ABSENT:
  // Per Parquet spec, it MUST default to `true`.
  let w = @thrift.CompactWriter::new()
  w.write_field_header(I32, 1)
  w.write_i32(3) // DATA_PAGE_V2
  w.write_field_header(I32, 2)
  w.write_i32(50)
  w.write_field_header(I32, 3)
  w.write_i32(30)
  w.write_field_header(Struct, 8)
  w.push_struct()
  w.write_field_header(I32, 1)
  w.write_i32(5)
  w.write_field_header(I32, 2)
  w.write_i32(1)
  w.write_field_header(I32, 3)
  w.write_i32(5)
  w.write_field_header(I32, 4)
  w.write_i32(0)
  w.write_field_header(I32, 5)
  w.write_i32(2)
  w.write_field_header(I32, 6)
  w.write_i32(0)
  // Omit field 7 (is_compressed) intentionally!
  w.write_struct_stop()
  w.pop_struct()
  w.write_struct_stop()
  let raw = w.to_bytes()
  let (parsed, consumed) = @format.decode_page_header(raw, offset=0)
  assert_eq(consumed, raw.length())
  match parsed.data_page_header_v2 {
    Some(h2) => assert_eq(h2.is_compressed, true)
    None => fail("expected DataPageHeaderV2")
  }
}

///|
test "schema tree and Dremel definition/repetition levels" {
  let schema : Array[@format.SchemaElement] = [
    group_elem("root", 4),
    leaf_elem("req_id", Int64, Required),
    leaf_elem("opt_score", Double, Optional),
    group_elem("user", 2, repetition_type=Optional),
    leaf_elem("name", ByteArray, Required, logical_type=String),
    leaf_elem("nick", ByteArray, Optional, logical_type=String),
    group_elem("tags", 1, repetition_type=Optional, logical_type=List),
    group_elem("list", 1, repetition_type=Repeated),
    leaf_elem("element", ByteArray, Optional, logical_type=String),
  ]
  let desc = @format.build_schema_descriptor(schema)
  assert_eq(desc.root_name, "root")
  assert_eq(desc.num_columns(), 5)

  assert_eq(desc.column(0).dotted_name, "req_id")
  assert_eq(desc.column(0).max_def_level, 0)
  assert_eq(desc.column(0).max_rep_level, 0)

  assert_eq(desc.column(1).dotted_name, "opt_score")
  assert_eq(desc.column(1).max_def_level, 1)
  assert_eq(desc.column(1).max_rep_level, 0)

  assert_eq(desc.column(2).dotted_name, "user.name")
  assert_eq(desc.column(2).max_def_level, 1)
  assert_eq(desc.column(2).max_rep_level, 0)

  assert_eq(desc.column(3).dotted_name, "user.nick")
  assert_eq(desc.column(3).max_def_level, 2)
  assert_eq(desc.column(3).max_rep_level, 0)

  assert_eq(desc.column(4).dotted_name, "tags.list.element")
  assert_eq(desc.column(4).max_def_level, 3)
  assert_eq(desc.column(4).max_rep_level, 1)

  assert_eq(desc.find_column("user.nick"), Some(3))
  assert_eq(desc.find_column("opt_score"), Some(1))
  assert_eq(desc.find_column("missing"), None)

  let meta : @format.FileMetaData = {
    version: 2,
    schema,
    num_rows: 0L,
    row_groups: [],
    key_value_metadata: None,
    created_by: None,
  }
  let tree = desc.format_tree(meta)
  assert_true(tree.contains("message root {"))
  assert_true(tree.contains("required INT64 req_id;"))
  assert_true(tree.contains("optional group user {"))
  assert_true(tree.contains("repeated group list {"))
}

///|
/// Golden PyArrow 27.0.0 Parquet file (DataPage V1, Snappy, Dictionary, Statistics,
/// LogicalTypes: UTF8/Date/Timestamp/Decimal/Int64/Double/Bool, plus ColumnOrders & SizeStatistics).
const PYARROW_V1_SNAPPY_HEX : String = "504152311500152c15302c15041500150615061c18080200000000000000180801000000000000001600280802000000000000001808010000000000000011110000001654020000000401010000000000000002000000000000001504150a150e4c15021504120000051001000000611500151215162c15041504150615061c3600280161180161111100000009200200000004010104001500151c15202c15041500150615061c1808000000000000f83f1808000000000000f83f16022808000000000000f83f1808000000000000f83f11110000000e34020000000301000000000000f83f1500150e15122c15041500150615061c180101180100160028010118010011110000000718020000000401011500151c15202c15041500150615061c18047a4e00001804794e0000160028047a4e00001804794e000011110000000e34020000000401794e00007a4e00001500151c15202c15041500150615061c180800600cba992a0600180800600cba992a06001602280800600cba992a0600180800600cba992a060011110000000e3402000000030100600cba992a06001500152015242c15041500150615061c1805000000162e180500000004d216002805000000162e180500000004d21111000000103c02000000040100000004d2000000162e1502198c35001806736368656d61150e00150425021802696400150c250218046e616d6525004c1c000000150a2502180573636f726500150025021804666c616700150225021803646179250c4c6c000000150425021802747325144c8c111c2c0000000000150e150a150218057072696365250a150415142c5c150415140000001604191c197c26001c15041925060019180269641502160416aa0116ae0126083c180802000000000000001808010000000000000016002808020000000000000018080100000000000000111100191c150015001502003c29061926000400000026001c150c192504061918046e616d65150216041672167a26e00126b6011c3600280161180161111100192c15041504150200150015041502003c160419061926000400000026001c150a1925060019180573636f726515021604169a01169e0126b0023c1808000000000000f83f1808000000000000f83f16022808000000000000f83f1808000000000000f83f111100191c150015001502003c29061926020200000026001c150019250600191804666c6167150216041654165826ce033c1801011801001600280101180100111100191c150015001502003c29061926000400000026001c15021925060019180364617915021604167a167e26a6043c18047a4e00001804794e0000160028047a4e00001804794e0000111100191c150015001502003c29061926000400000026001c150419250600191802747315021604169a01169e0126a4053c180800600cba992a0600180800600cba992a06001602280800600cba992a0600180800600cba992a0600111100191c150015001502003c29061926020200000026001c150e19250600191805707269636515021604168601168a0126c2063c1805000000162e180500000004d216002805000000162e180500000004d2111100191c150015001502003c29061926000400000016a4071604260816c407002820706172717565742d6370702d6172726f772076657273696f6e2032372e302e30197c1c00001c00001c00001c00001c00001c00001c0000000703000050415231"

///|
/// Golden PyArrow 27.0.0 Parquet file (DataPage V2, Gzip, nullable int32,
/// nested struct with int16 + string, and 3-level list of strings).
const PYARROW_V2_GZIP_HEX : String = "504152311506151415145c150615021506150015041500121c18041e00000018040a000000160228041e00000018040a000000111100000003050a0000001e0000001506151615165c150615021506150015061500121c1804020000001804010000001602280402000000180401000000111100000003220001000000020000001506151215125c150615041506150015061500121c3604280268691802686911110000000312000200000068691506151e151e5c150815041506150015061504121c360428017918017811110000000302034f00010000007801000000791504198c35001806736368656d611506001502250218016b00350218046d6574611504001502250218016125204cac131011000000150c250218016225004c1c0000003502180474616773150215064c3c000000350418046c697374150200150c25021807656c656d656e7425004c1c0000001606191c194c26001c1502192506001918016b15041606167c167c26083c18041e00000018040a000000160228041e00000018040a000000111100191c150015001502003c29061926020400000026001c1502192506001928046d657461016115041606167e167e2684013c1804020000001804010000001602280402000000180401000000111100191c150015001502003c2906193602000400000026001c150c192506001928046d657461016215041606165a165a2682023c36042802686918026869111100191c150015001502003c16041906193602020200000026001c150c1925060019380474616773046c69737407656c656d656e74150416081662166226dc023c3604280179180178111100191c150015001502003c16041926060219460202000400000016b6031606260816b603002820706172717565742d6370702d6172726f772076657273696f6e2032372e302e30194c1c00001c00001c00001c000000da01000050415231"

///|
test "real PyArrow 27.0.0 V1 Snappy Parquet file footer, schema, and page headers" {
  let file = bytes_from_hex(PYARROW_V1_SNAPPY_HEX)
  let meta = @format.read_file_metadata(file)
  assert_eq(meta.version, 1)
  assert_eq(meta.num_rows, 2L)
  assert_eq(meta.created_by, Some("parquet-cpp-arrow version 27.0.0"))
  assert_eq(meta.row_groups.length(), 1)

  let schema = @format.build_schema_descriptor(meta.schema)
  assert_eq(schema.root_name, "schema")
  assert_eq(schema.num_columns(), 7)

  assert_eq(schema.column(0).dotted_name, "id")
  assert_eq(schema.column(0).physical_type, Int64)
  assert_eq(schema.column(0).max_def_level, 1)
  assert_eq(schema.column(0).max_rep_level, 0)

  assert_eq(schema.column(1).dotted_name, "name")
  assert_eq(schema.column(1).physical_type, ByteArray)
  assert_eq(schema.column(1).converted_type, Some(Utf8))
  assert_eq(schema.column(1).logical_type, Some(String))

  assert_eq(schema.column(2).dotted_name, "score")
  assert_eq(schema.column(2).physical_type, Double)

  assert_eq(schema.column(3).dotted_name, "flag")
  assert_eq(schema.column(3).physical_type, Boolean)

  assert_eq(schema.column(4).dotted_name, "day")
  assert_eq(schema.column(4).physical_type, Int32)
  assert_eq(schema.column(4).converted_type, Some(Date))
  assert_eq(schema.column(4).logical_type, Some(Date))

  assert_eq(schema.column(5).dotted_name, "ts")
  assert_eq(schema.column(5).physical_type, Int64)
  assert_eq(schema.column(5).converted_type, Some(TimestampMicros))
  assert_eq(
    schema.column(5).logical_type,
    Some(Timestamp(is_adjusted_to_utc=true, unit=Micros)),
  )

  assert_eq(schema.column(6).dotted_name, "price")
  assert_eq(schema.column(6).physical_type, FixedLenByteArray)
  assert_eq(schema.column(6).type_length, Some(5))
  assert_eq(schema.column(6).converted_type, Some(Decimal))
  assert_eq(schema.column(6).logical_type, Some(Decimal(scale=2, precision=10)))

  let rg = meta.row_groups[0]
  assert_eq(rg.num_rows, 2L)
  assert_eq(rg.total_byte_size, 466L)
  assert_eq(rg.columns.length(), 7)

  // Verify column 1 ("name") dictionary page header & V1 data page header
  let name_meta = match rg.columns[1].meta_data {
    Some(m) => m
    None => fail("missing ColumnMetaData for name")
  }
  assert_eq(name_meta.codec, Snappy)
  assert_eq(name_meta.dictionary_page_offset, Some(91L))
  assert_eq(name_meta.data_page_offset, 112L)

  let (dict_hdr, dict_consumed) = @format.decode_page_header(file, offset=91)
  assert_eq(dict_hdr.page_type, DictionaryPage)
  assert_eq(dict_hdr.uncompressed_page_size, 5)
  assert_eq(dict_hdr.compressed_page_size, 7)
  assert_true(dict_consumed > 0)
  match dict_hdr.dictionary_page_header {
    Some(dh) => {
      assert_eq(dh.num_values, 1)
      assert_eq(dh.encoding, PlainDictionary)
      assert_eq(dh.is_sorted, Some(false))
    }
    None => fail("expected DictionaryPageHeader")
  }

  let (data_hdr, data_consumed) = @format.decode_page_header(file, offset=112)
  assert_eq(data_hdr.page_type, DataPage)
  assert_true(data_consumed > 0)
  match data_hdr.data_page_header {
    Some(dph) => {
      assert_eq(dph.num_values, 2)
      assert_eq(dph.encoding, PlainDictionary)
      assert_eq(dph.definition_level_encoding, Rle)
      assert_eq(dph.repetition_level_encoding, Rle)
      match dph.statistics {
        Some(st) => {
          assert_eq(st.null_count, Some(0L))
          assert_eq(st.min_value, Some(b"a"))
          assert_eq(st.max_value, Some(b"a"))
          assert_eq(st.is_min_value_exact, Some(true))
          assert_eq(st.is_max_value_exact, Some(true))
        }
        None => fail("expected page Statistics")
      }
    }
    None => fail("expected DataPageHeader")
  }

  // Verify column 2 ("score") null count in ColumnMetaData statistics
  let score_meta = match rg.columns[2].meta_data {
    Some(m) => m
    None => fail("missing ColumnMetaData for score")
  }
  match score_meta.statistics {
    Some(st) => assert_eq(st.null_count, Some(1L))
    None => fail("expected Statistics for score")
  }
}

///|
test "real PyArrow 27.0.0 V2 Gzip Parquet file with nested struct and list" {
  let file = bytes_from_hex(PYARROW_V2_GZIP_HEX)
  let meta = @format.read_file_metadata(file)
  assert_eq(meta.version, 2)
  assert_eq(meta.num_rows, 3L)
  assert_eq(meta.created_by, Some("parquet-cpp-arrow version 27.0.0"))
  assert_eq(meta.row_groups.length(), 1)

  let schema = @format.build_schema_descriptor(meta.schema)
  assert_eq(schema.num_columns(), 4)

  assert_eq(schema.column(0).dotted_name, "k")
  assert_eq(schema.column(0).physical_type, Int32)
  assert_eq(schema.column(0).max_def_level, 1)
  assert_eq(schema.column(0).max_rep_level, 0)

  assert_eq(schema.column(1).dotted_name, "meta.a")
  assert_eq(schema.column(1).physical_type, Int32)
  assert_eq(schema.column(1).converted_type, Some(Int16))
  assert_eq(
    schema.column(1).logical_type,
    Some(Integer(bit_width=16, is_signed=true)),
  )
  assert_eq(schema.column(1).max_def_level, 2)
  assert_eq(schema.column(1).max_rep_level, 0)

  assert_eq(schema.column(2).dotted_name, "meta.b")
  assert_eq(schema.column(2).physical_type, ByteArray)
  assert_eq(schema.column(2).logical_type, Some(String))
  assert_eq(schema.column(2).max_def_level, 2)
  assert_eq(schema.column(2).max_rep_level, 0)

  assert_eq(schema.column(3).dotted_name, "tags.list.element")
  assert_eq(schema.column(3).physical_type, ByteArray)
  assert_eq(schema.column(3).logical_type, Some(String))
  assert_eq(schema.column(3).max_def_level, 3)
  assert_eq(schema.column(3).max_rep_level, 1)

  let rg = meta.row_groups[0]
  assert_eq(rg.num_rows, 3L)
  assert_eq(rg.total_byte_size, 219L)

  // Decode all 4 DataPageV2 headers directly from the PyArrow binary
  let expected_offsets : Array[Int32] = [4, 66, 129, 174]
  let expected_nulls : Array[Int32] = [1, 1, 2, 2]
  let expected_vals : Array[Int32] = [3, 3, 3, 4]
  for i in 0..<4 {
    let cm = match rg.columns[i].meta_data {
      Some(m) => m
      None => fail("missing ColumnMetaData")
    }
    assert_eq(cm.codec, Gzip)
    assert_eq(cm.data_page_offset, expected_offsets[i].to_int64())
    let (hdr, consumed) = @format.decode_page_header(
      file,
      offset=expected_offsets[i],
    )
    assert_eq(hdr.page_type, DataPageV2)
    assert_true(consumed > 0)
    match hdr.data_page_header_v2 {
      Some(v2) => {
        assert_eq(v2.num_values, expected_vals[i])
        assert_eq(v2.num_nulls, expected_nulls[i])
        assert_eq(v2.num_rows, 3)
        assert_eq(v2.encoding, Plain)
        assert_eq(v2.is_compressed, false)
      }
      None => fail("expected DataPageHeaderV2")
    }
  }

  // Re-encode the decoded PyArrow FileMetaData and confirm exact round-trip
  let re_footer = @format.encode_footer_and_magic(meta)
  let buf = @buffer.Buffer(capacity=4 + re_footer.length())
  buf.write_bytesview(@format.PARQUET_MAGIC[:])
  buf.write_bytesview(re_footer[:])
  assert_eq(@format.read_file_metadata(buf.to_bytes()), meta)
}

///|
test "forward-compat unknown fields and invalid schema rejection" {
  // Build a PageHeader with IndexPageHeader (field 6) + future field 99
  let w = @thrift.CompactWriter::new()
  w.write_field_header(I32, 1)
  w.write_i32(1) // INDEX_PAGE
  w.write_field_header(I32, 2)
  w.write_i32(16)
  w.write_field_header(I32, 3)
  w.write_i32(16)
  w.write_field_header(Struct, 6)
  w.push_struct()
  w.write_field_header(I32, 1)
  w.write_i32(7)
  w.write_struct_stop()
  w.pop_struct()
  w.write_field_header(Binary, 99)
  w.write_string("future-extension")
  w.write_struct_stop()
  let raw = w.to_bytes()
  let (hdr, consumed) = @format.decode_page_header(raw, offset=0)
  assert_eq(consumed, raw.length())
  assert_eq(hdr.page_type, IndexPage)
  assert_eq(hdr.uncompressed_page_size, 16)
  assert_eq(hdr.compressed_page_size, 16)

  // Invalid schemas raise InvalidSchema
  assert_true(
    try {
      ignore(@format.build_schema_descriptor([]))
      false
    } catch {
      @format.FormatError::InvalidSchema(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(
        @format.build_schema_descriptor([leaf_elem("bad_root", Int32, Required)]),
      )
      false
    } catch {
      @format.FormatError::InvalidSchema(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(@format.build_schema_descriptor([group_elem("root", 2)]))
      false
    } catch {
      @format.FormatError::InvalidSchema(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(
        @format.build_schema_descriptor([
          group_elem("root", 0),
          leaf_elem("orphan", Int32, Optional),
        ]),
      )
      false
    } catch {
      @format.FormatError::InvalidSchema(_) => true
      _ => false
    },
  )
}
