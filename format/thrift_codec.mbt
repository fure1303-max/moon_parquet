///|
fn thrift_err_msg(err : @thrift.ThriftError) -> String {
  match err {
    @thrift.ThriftError::UnexpectedEof => "UnexpectedEof"
    @thrift.ThriftError::InvalidCompactType(b) =>
      "InvalidCompactType(" + b.to_int().to_string() + ")"
    @thrift.ThriftError::VarintOverflow => "VarintOverflow"
    @thrift.ThriftError::NegativeLength(n) =>
      "NegativeLength(" + n.to_string() + ")"
    @thrift.ThriftError::InvalidUtf8(msg) => "InvalidUtf8(" + msg + ")"
    @thrift.ThriftError::DepthLimitExceeded => "DepthLimitExceeded"
    @thrift.ThriftError::StackUnderflow => "StackUnderflow"
  }
}

///|
fn compression_err_msg(err : @compression.CompressionError) -> String {
  match err {
    @compression.CompressionError::UnsupportedCodec(id) =>
      "UnsupportedCodec(" + id.to_string() + ")"
    @compression.CompressionError::UnexpectedEof => "UnexpectedEof"
    @compression.CompressionError::CorruptData(msg) =>
      "CorruptData(" + msg + ")"
    @compression.CompressionError::InvalidOffset(off) =>
      "InvalidOffset(" + off.to_string() + ")"
    @compression.CompressionError::SizeMismatch(expected~, actual~) =>
      "SizeMismatch(expected=" +
      expected.to_string() +
      ", actual=" +
      actual.to_string() +
      ")"
    @compression.CompressionError::CrcMismatch(expected~, actual~) =>
      "CrcMismatch(expected=" +
      expected.to_string() +
      ", actual=" +
      actual.to_string() +
      ")"
    @compression.CompressionError::SizeLimitExceeded(n) =>
      "SizeLimitExceeded(" + n.to_string() + ")"
  }
}

///|
fn encoding_err_msg(err : @encoding.EncodingError) -> String {
  match err {
    @encoding.EncodingError::UnexpectedEof => "UnexpectedEof"
    @encoding.EncodingError::InvalidData(msg) => "InvalidData(" + msg + ")"
    @encoding.EncodingError::InvalidBitWidth(bw) =>
      "InvalidBitWidth(" + bw.to_string() + ")"
    @encoding.EncodingError::LengthMismatch(expected~, actual~) =>
      "LengthMismatch(expected=" +
      expected.to_string() +
      ", actual=" +
      actual.to_string() +
      ")"
    @encoding.EncodingError::UnsupportedEncoding(id) =>
      "UnsupportedEncoding(" + id.to_string() + ")"
  }
}

///|
fn read_field_hdr(
  r : @thrift.CompactReader,
) -> (@thrift.CompactType, Int32)? raise FormatError {
  r.read_field_header() catch {
    err => raise FormatError::Thrift(thrift_err_msg(err))
  }
}

///|
fn skip_field(
  r : @thrift.CompactReader,
  typ : @thrift.CompactType,
) -> Unit raise FormatError {
  r.skip(typ) catch {
    err => raise FormatError::Thrift(thrift_err_msg(err))
  }
}

///|
fn pop_reader_struct(r : @thrift.CompactReader) -> Unit raise FormatError {
  r.pop_struct() catch {
    err => raise FormatError::Thrift(thrift_err_msg(err))
  }
}

///|
fn pop_writer_struct(w : @thrift.CompactWriter) -> Unit {
  w.pop_struct() catch {
    _ => ()
  }
}

///|
fn read_i16_val(r : @thrift.CompactReader) -> Int32 raise FormatError {
  r.read_i16() catch {
    err => raise FormatError::Thrift(thrift_err_msg(err))
  }
}

///|
fn read_i32_val(r : @thrift.CompactReader) -> Int32 raise FormatError {
  r.read_i32() catch {
    err => raise FormatError::Thrift(thrift_err_msg(err))
  }
}

///|
fn read_i64_val(r : @thrift.CompactReader) -> Int64 raise FormatError {
  r.read_i64() catch {
    err => raise FormatError::Thrift(thrift_err_msg(err))
  }
}

///|
fn read_byte_val(r : @thrift.CompactReader) -> Byte raise FormatError {
  r.read_byte() catch {
    err => raise FormatError::Thrift(thrift_err_msg(err))
  }
}

///|
fn read_bytes_val(r : @thrift.CompactReader) -> Bytes raise FormatError {
  r.read_bytes() catch {
    err => raise FormatError::Thrift(thrift_err_msg(err))
  }
}

///|
fn read_string_val(r : @thrift.CompactReader) -> String raise FormatError {
  r.read_string() catch {
    err => raise FormatError::Thrift(thrift_err_msg(err))
  }
}

///|
fn read_list_hdr(
  r : @thrift.CompactReader,
) -> (@thrift.CompactType, Int32) raise FormatError {
  r.read_list_header() catch {
    err => raise FormatError::Thrift(thrift_err_msg(err))
  }
}

///|
fn decode_struct_bool(typ : @thrift.CompactType) -> Bool raise FormatError {
  match typ {
    @thrift.CompactType::BoolTrue => true
    @thrift.CompactType::BoolFalse => false
    _ => raise FormatError::Thrift("expected compact bool field type")
  }
}

///|
fn decode_encoding_id(id : Int32) -> @encoding.Encoding raise FormatError {
  @encoding.Encoding::from_thrift_id(id) catch {
    err => raise FormatError::Encoding(encoding_err_msg(err))
  }
}

///|
fn decode_codec_id(id : Int32) -> @compression.Codec raise FormatError {
  @compression.Codec::from_thrift_id(id) catch {
    err => raise FormatError::Compression(compression_err_msg(err))
  }
}

///|
fn write_empty_struct_field(
  w : @thrift.CompactWriter,
  field_id : Int32,
) -> Unit {
  w.write_field_header(@thrift.CompactType::Struct, field_id)
  w.push_struct()
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_time_unit(r : @thrift.CompactReader) -> TimeUnit raise FormatError {
  r.push_struct()
  let mut unit : TimeUnit? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => {
            skip_field(r, typ)
            unit = Some(Millis)
          }
          2 => {
            skip_field(r, typ)
            unit = Some(Micros)
          }
          3 => {
            skip_field(r, typ)
            unit = Some(Nanos)
          }
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  match unit {
    Some(u) => u
    None => raise MissingRequiredField("TimeUnit")
  }
}

///|
fn write_time_unit(w : @thrift.CompactWriter, unit : TimeUnit) -> Unit {
  w.push_struct()
  match unit {
    Millis => write_empty_struct_field(w, 1)
    Micros => write_empty_struct_field(w, 2)
    Nanos => write_empty_struct_field(w, 3)
  }
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_decimal_type(
  r : @thrift.CompactReader,
) -> (Int32, Int32) raise FormatError {
  r.push_struct()
  let mut scale : Int32? = None
  let mut precision : Int32? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => scale = Some(read_i32_val(r))
          2 => precision = Some(read_i32_val(r))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let s = match scale {
    Some(v) => v
    None => raise MissingRequiredField("DecimalType.scale")
  }
  let p = match precision {
    Some(v) => v
    None => raise MissingRequiredField("DecimalType.precision")
  }
  (s, p)
}

///|
fn read_time_or_timestamp_type(
  r : @thrift.CompactReader,
  struct_name : String,
) -> (Bool, TimeUnit) raise FormatError {
  r.push_struct()
  let mut is_adjusted_to_utc : Bool? = None
  let mut unit : TimeUnit? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => is_adjusted_to_utc = Some(decode_struct_bool(typ))
          2 => unit = Some(read_time_unit(r))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let utc = match is_adjusted_to_utc {
    Some(v) => v
    None => raise MissingRequiredField(struct_name + ".isAdjustedToUTC")
  }
  let u = match unit {
    Some(v) => v
    None => raise MissingRequiredField(struct_name + ".unit")
  }
  (utc, u)
}

///|
fn read_int_type(r : @thrift.CompactReader) -> (Int32, Bool) raise FormatError {
  r.push_struct()
  let mut bit_width : Int32? = None
  let mut is_signed : Bool? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => bit_width = Some(read_byte_val(r).to_int())
          2 => is_signed = Some(decode_struct_bool(typ))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let bw = match bit_width {
    Some(v) => v
    None => raise MissingRequiredField("IntType.bitWidth")
  }
  let signed = match is_signed {
    Some(v) => v
    None => raise MissingRequiredField("IntType.isSigned")
  }
  (bw, signed)
}

///|
fn read_logical_type(
  r : @thrift.CompactReader,
) -> LogicalType? raise FormatError {
  r.push_struct()
  let mut result : LogicalType? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => {
            skip_field(r, typ)
            result = Some(LogicalType::String)
          }
          2 => {
            skip_field(r, typ)
            result = Some(LogicalType::Map)
          }
          3 => {
            skip_field(r, typ)
            result = Some(LogicalType::List)
          }
          4 => {
            skip_field(r, typ)
            result = Some(LogicalType::Enum)
          }
          5 => {
            let (scale, precision) = read_decimal_type(r)
            result = Some(LogicalType::Decimal(scale~, precision~))
          }
          6 => {
            skip_field(r, typ)
            result = Some(LogicalType::Date)
          }
          7 => {
            let (is_adjusted_to_utc, unit) = read_time_or_timestamp_type(
              r, "TimeType",
            )
            result = Some(LogicalType::Time(is_adjusted_to_utc~, unit~))
          }
          8 => {
            let (is_adjusted_to_utc, unit) = read_time_or_timestamp_type(
              r, "TimestampType",
            )
            result = Some(LogicalType::Timestamp(is_adjusted_to_utc~, unit~))
          }
          10 => {
            let (bit_width, is_signed) = read_int_type(r)
            result = Some(LogicalType::Integer(bit_width~, is_signed~))
          }
          11 => {
            skip_field(r, typ)
            result = Some(LogicalType::Unknown)
          }
          12 => {
            skip_field(r, typ)
            result = Some(LogicalType::Json)
          }
          13 => {
            skip_field(r, typ)
            result = Some(LogicalType::Bson)
          }
          14 => {
            skip_field(r, typ)
            result = Some(LogicalType::Uuid)
          }
          15 => {
            skip_field(r, typ)
            result = Some(LogicalType::Float16)
          }
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  result
}

///|
fn write_logical_type(w : @thrift.CompactWriter, lt : LogicalType) -> Unit {
  w.push_struct()
  match lt {
    String => write_empty_struct_field(w, 1)
    Map => write_empty_struct_field(w, 2)
    List => write_empty_struct_field(w, 3)
    Enum => write_empty_struct_field(w, 4)
    Decimal(scale~, precision~) => {
      w.write_field_header(@thrift.CompactType::Struct, 5)
      w.push_struct()
      w.write_field_header(@thrift.CompactType::I32, 1)
      w.write_i32(scale)
      w.write_field_header(@thrift.CompactType::I32, 2)
      w.write_i32(precision)
      w.write_struct_stop()
      pop_writer_struct(w)
    }
    Date => write_empty_struct_field(w, 6)
    Time(is_adjusted_to_utc~, unit~) => {
      w.write_field_header(@thrift.CompactType::Struct, 7)
      w.push_struct()
      w.write_bool_field(1, is_adjusted_to_utc)
      w.write_field_header(@thrift.CompactType::Struct, 2)
      write_time_unit(w, unit)
      w.write_struct_stop()
      pop_writer_struct(w)
    }
    Timestamp(is_adjusted_to_utc~, unit~) => {
      w.write_field_header(@thrift.CompactType::Struct, 8)
      w.push_struct()
      w.write_bool_field(1, is_adjusted_to_utc)
      w.write_field_header(@thrift.CompactType::Struct, 2)
      write_time_unit(w, unit)
      w.write_struct_stop()
      pop_writer_struct(w)
    }
    Integer(bit_width~, is_signed~) => {
      w.write_field_header(@thrift.CompactType::Struct, 10)
      w.push_struct()
      w.write_field_header(@thrift.CompactType::Byte, 1)
      w.write_byte(bit_width.to_byte())
      w.write_bool_field(2, is_signed)
      w.write_struct_stop()
      pop_writer_struct(w)
    }
    Unknown => write_empty_struct_field(w, 11)
    Json => write_empty_struct_field(w, 12)
    Bson => write_empty_struct_field(w, 13)
    Uuid => write_empty_struct_field(w, 14)
    Float16 => write_empty_struct_field(w, 15)
  }
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_statistics(r : @thrift.CompactReader) -> Statistics raise FormatError {
  r.push_struct()
  let mut max : Bytes? = None
  let mut min : Bytes? = None
  let mut null_count : Int64? = None
  let mut distinct_count : Int64? = None
  let mut max_value : Bytes? = None
  let mut min_value : Bytes? = None
  let mut is_max_value_exact : Bool? = None
  let mut is_min_value_exact : Bool? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => max = Some(read_bytes_val(r))
          2 => min = Some(read_bytes_val(r))
          3 => null_count = Some(read_i64_val(r))
          4 => distinct_count = Some(read_i64_val(r))
          5 => max_value = Some(read_bytes_val(r))
          6 => min_value = Some(read_bytes_val(r))
          7 => is_max_value_exact = Some(decode_struct_bool(typ))
          8 => is_min_value_exact = Some(decode_struct_bool(typ))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  {
    max,
    min,
    null_count,
    distinct_count,
    max_value,
    min_value,
    is_max_value_exact,
    is_min_value_exact,
  }
}

///|
fn write_statistics(w : @thrift.CompactWriter, s : Statistics) -> Unit {
  w.push_struct()
  match s.max {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::Binary, 1)
      w.write_bytes(v)
    }
    None => ()
  }
  match s.min {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::Binary, 2)
      w.write_bytes(v)
    }
    None => ()
  }
  match s.null_count {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I64, 3)
      w.write_i64(v)
    }
    None => ()
  }
  match s.distinct_count {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I64, 4)
      w.write_i64(v)
    }
    None => ()
  }
  match s.max_value {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::Binary, 5)
      w.write_bytes(v)
    }
    None => ()
  }
  match s.min_value {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::Binary, 6)
      w.write_bytes(v)
    }
    None => ()
  }
  match s.is_max_value_exact {
    Some(v) => w.write_bool_field(7, v)
    None => ()
  }
  match s.is_min_value_exact {
    Some(v) => w.write_bool_field(8, v)
    None => ()
  }
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_schema_element(
  r : @thrift.CompactReader,
) -> SchemaElement raise FormatError {
  r.push_struct()
  let mut physical_type : PhysicalType? = None
  let mut type_length : Int32? = None
  let mut repetition_type : FieldRepetitionType? = None
  let mut name : String? = None
  let mut num_children : Int32? = None
  let mut converted_type : ConvertedType? = None
  let mut scale : Int32? = None
  let mut precision : Int32? = None
  let mut field_id : Int32? = None
  let mut logical_type : LogicalType? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 =>
            physical_type = Some(PhysicalType::from_thrift_id(read_i32_val(r)))
          2 => type_length = Some(read_i32_val(r))
          3 =>
            repetition_type = Some(
              FieldRepetitionType::from_thrift_id(read_i32_val(r)),
            )
          4 => name = Some(read_string_val(r))
          5 => num_children = Some(read_i32_val(r))
          6 =>
            converted_type = Some(
              ConvertedType::from_thrift_id(read_i32_val(r)),
            )
          7 => scale = Some(read_i32_val(r))
          8 => precision = Some(read_i32_val(r))
          9 => field_id = Some(read_i32_val(r))
          10 => logical_type = read_logical_type(r)
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let elem_name = match name {
    Some(n) => n
    None => raise MissingRequiredField("SchemaElement.name")
  }
  {
    physical_type,
    type_length,
    repetition_type,
    name: elem_name,
    num_children,
    converted_type,
    scale,
    precision,
    field_id,
    logical_type,
  }
}

///|
fn write_schema_element(
  w : @thrift.CompactWriter,
  elem : SchemaElement,
) -> Unit {
  w.push_struct()
  match elem.physical_type {
    Some(pt) => {
      w.write_field_header(@thrift.CompactType::I32, 1)
      w.write_i32(pt.to_thrift_id())
    }
    None => ()
  }
  match elem.type_length {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I32, 2)
      w.write_i32(v)
    }
    None => ()
  }
  match elem.repetition_type {
    Some(rt) => {
      w.write_field_header(@thrift.CompactType::I32, 3)
      w.write_i32(rt.to_thrift_id())
    }
    None => ()
  }
  w.write_field_header(@thrift.CompactType::Binary, 4)
  w.write_string(elem.name)
  match elem.num_children {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I32, 5)
      w.write_i32(v)
    }
    None => ()
  }
  match elem.converted_type {
    Some(ct) => {
      w.write_field_header(@thrift.CompactType::I32, 6)
      w.write_i32(ct.to_thrift_id())
    }
    None => ()
  }
  match elem.scale {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I32, 7)
      w.write_i32(v)
    }
    None => ()
  }
  match elem.precision {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I32, 8)
      w.write_i32(v)
    }
    None => ()
  }
  match elem.field_id {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I32, 9)
      w.write_i32(v)
    }
    None => ()
  }
  match elem.logical_type {
    Some(lt) => {
      w.write_field_header(@thrift.CompactType::Struct, 10)
      write_logical_type(w, lt)
    }
    None => ()
  }
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_key_value(r : @thrift.CompactReader) -> KeyValue raise FormatError {
  r.push_struct()
  let mut key : String? = None
  let mut value : String? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => key = Some(read_string_val(r))
          2 => value = Some(read_string_val(r))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let k = match key {
    Some(v) => v
    None => raise MissingRequiredField("KeyValue.key")
  }
  { key: k, value, }
}

///|
fn write_key_value(w : @thrift.CompactWriter, kv : KeyValue) -> Unit {
  w.push_struct()
  w.write_field_header(@thrift.CompactType::Binary, 1)
  w.write_string(kv.key)
  match kv.value {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::Binary, 2)
      w.write_string(v)
    }
    None => ()
  }
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_sorting_column(
  r : @thrift.CompactReader,
) -> SortingColumn raise FormatError {
  r.push_struct()
  let mut column_idx : Int32? = None
  let mut descending : Bool? = None
  let mut nulls_first : Bool? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => column_idx = Some(read_i32_val(r))
          2 => descending = Some(decode_struct_bool(typ))
          3 => nulls_first = Some(decode_struct_bool(typ))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let idx = match column_idx {
    Some(v) => v
    None => raise MissingRequiredField("SortingColumn.column_idx")
  }
  let desc = match descending {
    Some(v) => v
    None => raise MissingRequiredField("SortingColumn.descending")
  }
  let nf = match nulls_first {
    Some(v) => v
    None => raise MissingRequiredField("SortingColumn.nulls_first")
  }
  { column_idx: idx, descending: desc, nulls_first: nf, }
}

///|
fn write_sorting_column(w : @thrift.CompactWriter, sc : SortingColumn) -> Unit {
  w.push_struct()
  w.write_field_header(@thrift.CompactType::I32, 1)
  w.write_i32(sc.column_idx)
  w.write_bool_field(2, sc.descending)
  w.write_bool_field(3, sc.nulls_first)
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_page_encoding_stats(
  r : @thrift.CompactReader,
) -> PageEncodingStats raise FormatError {
  r.push_struct()
  let mut page_type : PageType? = None
  let mut encoding : @encoding.Encoding? = None
  let mut count : Int32? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => page_type = Some(PageType::from_thrift_id(read_i32_val(r)))
          2 => encoding = Some(decode_encoding_id(read_i32_val(r)))
          3 => count = Some(read_i32_val(r))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let pt = match page_type {
    Some(v) => v
    None => raise MissingRequiredField("PageEncodingStats.page_type")
  }
  let enc = match encoding {
    Some(v) => v
    None => raise MissingRequiredField("PageEncodingStats.encoding")
  }
  let cnt = match count {
    Some(v) => v
    None => raise MissingRequiredField("PageEncodingStats.count")
  }
  { page_type: pt, encoding: enc, count: cnt, }
}

///|
fn write_page_encoding_stats(
  w : @thrift.CompactWriter,
  pes : PageEncodingStats,
) -> Unit {
  w.push_struct()
  w.write_field_header(@thrift.CompactType::I32, 1)
  w.write_i32(pes.page_type.to_thrift_id())
  w.write_field_header(@thrift.CompactType::I32, 2)
  w.write_i32(pes.encoding.to_thrift_id())
  w.write_field_header(@thrift.CompactType::I32, 3)
  w.write_i32(pes.count)
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_column_metadata(
  r : @thrift.CompactReader,
) -> ColumnMetaData raise FormatError {
  r.push_struct()
  let mut physical_type : PhysicalType? = None
  let mut encodings : Array[@encoding.Encoding]? = None
  let mut path_in_schema : Array[String]? = None
  let mut codec : @compression.Codec? = None
  let mut num_values : Int64? = None
  let mut total_uncompressed_size : Int64? = None
  let mut total_compressed_size : Int64? = None
  let mut key_value_metadata : Array[KeyValue]? = None
  let mut data_page_offset : Int64? = None
  let mut index_page_offset : Int64? = None
  let mut dictionary_page_offset : Int64? = None
  let mut statistics : Statistics? = None
  let mut encoding_stats : Array[PageEncodingStats]? = None
  let mut bloom_filter_offset : Int64? = None
  let mut bloom_filter_length : Int32? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 =>
            physical_type = Some(PhysicalType::from_thrift_id(read_i32_val(r)))
          2 => {
            let (_, count) = read_list_hdr(r)
            let list : Array[@encoding.Encoding] = Array(capacity=count)
            for _ in 0..<count {
              list.push(decode_encoding_id(read_i32_val(r)))
            }
            encodings = Some(list)
          }
          3 => {
            let (_, count) = read_list_hdr(r)
            let list : Array[String] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_string_val(r))
            }
            path_in_schema = Some(list)
          }
          4 => codec = Some(decode_codec_id(read_i32_val(r)))
          5 => num_values = Some(read_i64_val(r))
          6 => total_uncompressed_size = Some(read_i64_val(r))
          7 => total_compressed_size = Some(read_i64_val(r))
          8 => {
            let (_, count) = read_list_hdr(r)
            let list : Array[KeyValue] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_key_value(r))
            }
            key_value_metadata = Some(list)
          }
          9 => data_page_offset = Some(read_i64_val(r))
          10 => index_page_offset = Some(read_i64_val(r))
          11 => dictionary_page_offset = Some(read_i64_val(r))
          12 => statistics = Some(read_statistics(r))
          13 => {
            let (_, count) = read_list_hdr(r)
            let list : Array[PageEncodingStats] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_page_encoding_stats(r))
            }
            encoding_stats = Some(list)
          }
          14 => bloom_filter_offset = Some(read_i64_val(r))
          15 => bloom_filter_length = Some(read_i32_val(r))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let pt = match physical_type {
    Some(v) => v
    None => raise MissingRequiredField("ColumnMetaData.type")
  }
  let encs = match encodings {
    Some(v) => v
    None => raise MissingRequiredField("ColumnMetaData.encodings")
  }
  let path = match path_in_schema {
    Some(v) => v
    None => raise MissingRequiredField("ColumnMetaData.path_in_schema")
  }
  let c = match codec {
    Some(v) => v
    None => raise MissingRequiredField("ColumnMetaData.codec")
  }
  let nv = match num_values {
    Some(v) => v
    None => raise MissingRequiredField("ColumnMetaData.num_values")
  }
  let tus = match total_uncompressed_size {
    Some(v) => v
    None => raise MissingRequiredField("ColumnMetaData.total_uncompressed_size")
  }
  let tcs = match total_compressed_size {
    Some(v) => v
    None => raise MissingRequiredField("ColumnMetaData.total_compressed_size")
  }
  let dpo = match data_page_offset {
    Some(v) => v
    None => raise MissingRequiredField("ColumnMetaData.data_page_offset")
  }
  {
    physical_type: pt,
    encodings: encs,
    path_in_schema: path,
    codec: c,
    num_values: nv,
    total_uncompressed_size: tus,
    total_compressed_size: tcs,
    key_value_metadata,
    data_page_offset: dpo,
    index_page_offset,
    dictionary_page_offset,
    statistics,
    encoding_stats,
    bloom_filter_offset,
    bloom_filter_length,
  }
}

///|
fn write_column_metadata(
  w : @thrift.CompactWriter,
  cm : ColumnMetaData,
) -> Unit {
  w.push_struct()
  w.write_field_header(@thrift.CompactType::I32, 1)
  w.write_i32(cm.physical_type.to_thrift_id())
  w.write_field_header(@thrift.CompactType::List, 2)
  w.write_list_header(@thrift.CompactType::I32, cm.encodings.length())
  for enc in cm.encodings {
    w.write_i32(enc.to_thrift_id())
  }
  w.write_field_header(@thrift.CompactType::List, 3)
  w.write_list_header(@thrift.CompactType::Binary, cm.path_in_schema.length())
  for seg in cm.path_in_schema {
    w.write_string(seg)
  }
  w.write_field_header(@thrift.CompactType::I32, 4)
  w.write_i32(cm.codec.to_thrift_id())
  w.write_field_header(@thrift.CompactType::I64, 5)
  w.write_i64(cm.num_values)
  w.write_field_header(@thrift.CompactType::I64, 6)
  w.write_i64(cm.total_uncompressed_size)
  w.write_field_header(@thrift.CompactType::I64, 7)
  w.write_i64(cm.total_compressed_size)
  match cm.key_value_metadata {
    Some(kvs) => {
      w.write_field_header(@thrift.CompactType::List, 8)
      w.write_list_header(@thrift.CompactType::Struct, kvs.length())
      for kv in kvs {
        write_key_value(w, kv)
      }
    }
    None => ()
  }
  w.write_field_header(@thrift.CompactType::I64, 9)
  w.write_i64(cm.data_page_offset)
  match cm.index_page_offset {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I64, 10)
      w.write_i64(v)
    }
    None => ()
  }
  match cm.dictionary_page_offset {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I64, 11)
      w.write_i64(v)
    }
    None => ()
  }
  match cm.statistics {
    Some(st) => {
      w.write_field_header(@thrift.CompactType::Struct, 12)
      write_statistics(w, st)
    }
    None => ()
  }
  match cm.encoding_stats {
    Some(stats) => {
      w.write_field_header(@thrift.CompactType::List, 13)
      w.write_list_header(@thrift.CompactType::Struct, stats.length())
      for pes in stats {
        write_page_encoding_stats(w, pes)
      }
    }
    None => ()
  }
  match cm.bloom_filter_offset {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I64, 14)
      w.write_i64(v)
    }
    None => ()
  }
  match cm.bloom_filter_length {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I32, 15)
      w.write_i32(v)
    }
    None => ()
  }
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_column_chunk(
  r : @thrift.CompactReader,
) -> ColumnChunk raise FormatError {
  r.push_struct()
  let mut file_path : String? = None
  let mut file_offset : Int64? = None
  let mut meta_data : ColumnMetaData? = None
  let mut offset_index_offset : Int64? = None
  let mut offset_index_length : Int32? = None
  let mut column_index_offset : Int64? = None
  let mut column_index_length : Int32? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => file_path = Some(read_string_val(r))
          2 => file_offset = Some(read_i64_val(r))
          3 => meta_data = Some(read_column_metadata(r))
          4 => offset_index_offset = Some(read_i64_val(r))
          5 => offset_index_length = Some(read_i32_val(r))
          6 => column_index_offset = Some(read_i64_val(r))
          7 => column_index_length = Some(read_i32_val(r))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let off = match file_offset {
    Some(v) => v
    None => raise MissingRequiredField("ColumnChunk.file_offset")
  }
  {
    file_path,
    file_offset: off,
    meta_data,
    offset_index_offset,
    offset_index_length,
    column_index_offset,
    column_index_length,
  }
}

///|
fn write_column_chunk(w : @thrift.CompactWriter, cc : ColumnChunk) -> Unit {
  w.push_struct()
  match cc.file_path {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::Binary, 1)
      w.write_string(v)
    }
    None => ()
  }
  w.write_field_header(@thrift.CompactType::I64, 2)
  w.write_i64(cc.file_offset)
  match cc.meta_data {
    Some(md) => {
      w.write_field_header(@thrift.CompactType::Struct, 3)
      write_column_metadata(w, md)
    }
    None => ()
  }
  match cc.offset_index_offset {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I64, 4)
      w.write_i64(v)
    }
    None => ()
  }
  match cc.offset_index_length {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I32, 5)
      w.write_i32(v)
    }
    None => ()
  }
  match cc.column_index_offset {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I64, 6)
      w.write_i64(v)
    }
    None => ()
  }
  match cc.column_index_length {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I32, 7)
      w.write_i32(v)
    }
    None => ()
  }
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_row_group(r : @thrift.CompactReader) -> RowGroup raise FormatError {
  r.push_struct()
  let mut columns : Array[ColumnChunk]? = None
  let mut total_byte_size : Int64? = None
  let mut num_rows : Int64? = None
  let mut sorting_columns : Array[SortingColumn]? = None
  let mut file_offset : Int64? = None
  let mut total_compressed_size : Int64? = None
  let mut ordinal : Int32? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => {
            let (_, count) = read_list_hdr(r)
            let list : Array[ColumnChunk] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_column_chunk(r))
            }
            columns = Some(list)
          }
          2 => total_byte_size = Some(read_i64_val(r))
          3 => num_rows = Some(read_i64_val(r))
          4 => {
            let (_, count) = read_list_hdr(r)
            let list : Array[SortingColumn] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_sorting_column(r))
            }
            sorting_columns = Some(list)
          }
          5 => file_offset = Some(read_i64_val(r))
          6 => total_compressed_size = Some(read_i64_val(r))
          7 => ordinal = Some(read_i16_val(r))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let cols = match columns {
    Some(v) => v
    None => raise MissingRequiredField("RowGroup.columns")
  }
  let tbs = match total_byte_size {
    Some(v) => v
    None => raise MissingRequiredField("RowGroup.total_byte_size")
  }
  let nr = match num_rows {
    Some(v) => v
    None => raise MissingRequiredField("RowGroup.num_rows")
  }
  {
    columns: cols,
    total_byte_size: tbs,
    num_rows: nr,
    sorting_columns,
    file_offset,
    total_compressed_size,
    ordinal,
  }
}

///|
fn write_row_group(w : @thrift.CompactWriter, rg : RowGroup) -> Unit {
  w.push_struct()
  w.write_field_header(@thrift.CompactType::List, 1)
  w.write_list_header(@thrift.CompactType::Struct, rg.columns.length())
  for col in rg.columns {
    write_column_chunk(w, col)
  }
  w.write_field_header(@thrift.CompactType::I64, 2)
  w.write_i64(rg.total_byte_size)
  w.write_field_header(@thrift.CompactType::I64, 3)
  w.write_i64(rg.num_rows)
  match rg.sorting_columns {
    Some(scs) => {
      w.write_field_header(@thrift.CompactType::List, 4)
      w.write_list_header(@thrift.CompactType::Struct, scs.length())
      for sc in scs {
        write_sorting_column(w, sc)
      }
    }
    None => ()
  }
  match rg.file_offset {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I64, 5)
      w.write_i64(v)
    }
    None => ()
  }
  match rg.total_compressed_size {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I64, 6)
      w.write_i64(v)
    }
    None => ()
  }
  match rg.ordinal {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I16, 7)
      w.write_i16(v)
    }
    None => ()
  }
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_data_page_header(
  r : @thrift.CompactReader,
) -> DataPageHeader raise FormatError {
  r.push_struct()
  let mut num_values : Int32? = None
  let mut encoding : @encoding.Encoding? = None
  let mut definition_level_encoding : @encoding.Encoding? = None
  let mut repetition_level_encoding : @encoding.Encoding? = None
  let mut statistics : Statistics? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => num_values = Some(read_i32_val(r))
          2 => encoding = Some(decode_encoding_id(read_i32_val(r)))
          3 =>
            definition_level_encoding = Some(
              decode_encoding_id(read_i32_val(r)),
            )
          4 =>
            repetition_level_encoding = Some(
              decode_encoding_id(read_i32_val(r)),
            )
          5 => statistics = Some(read_statistics(r))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let nv = match num_values {
    Some(v) => v
    None => raise MissingRequiredField("DataPageHeader.num_values")
  }
  let enc = match encoding {
    Some(v) => v
    None => raise MissingRequiredField("DataPageHeader.encoding")
  }
  let dle = match definition_level_encoding {
    Some(v) => v
    None =>
      raise MissingRequiredField("DataPageHeader.definition_level_encoding")
  }
  let rle = match repetition_level_encoding {
    Some(v) => v
    None =>
      raise MissingRequiredField("DataPageHeader.repetition_level_encoding")
  }
  {
    num_values: nv,
    encoding: enc,
    definition_level_encoding: dle,
    repetition_level_encoding: rle,
    statistics,
  }
}

///|
fn write_data_page_header(
  w : @thrift.CompactWriter,
  h : DataPageHeader,
) -> Unit {
  w.push_struct()
  w.write_field_header(@thrift.CompactType::I32, 1)
  w.write_i32(h.num_values)
  w.write_field_header(@thrift.CompactType::I32, 2)
  w.write_i32(h.encoding.to_thrift_id())
  w.write_field_header(@thrift.CompactType::I32, 3)
  w.write_i32(h.definition_level_encoding.to_thrift_id())
  w.write_field_header(@thrift.CompactType::I32, 4)
  w.write_i32(h.repetition_level_encoding.to_thrift_id())
  match h.statistics {
    Some(st) => {
      w.write_field_header(@thrift.CompactType::Struct, 5)
      write_statistics(w, st)
    }
    None => ()
  }
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_data_page_header_v2(
  r : @thrift.CompactReader,
) -> DataPageHeaderV2 raise FormatError {
  r.push_struct()
  let mut num_values : Int32? = None
  let mut num_nulls : Int32? = None
  let mut num_rows : Int32? = None
  let mut encoding : @encoding.Encoding? = None
  let mut definition_levels_byte_length : Int32? = None
  let mut repetition_levels_byte_length : Int32? = None
  // Parquet spec: DataPageHeaderV2.is_compressed defaults to true when omitted.
  let mut is_compressed = true
  let mut statistics : Statistics? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => num_values = Some(read_i32_val(r))
          2 => num_nulls = Some(read_i32_val(r))
          3 => num_rows = Some(read_i32_val(r))
          4 => encoding = Some(decode_encoding_id(read_i32_val(r)))
          5 => definition_levels_byte_length = Some(read_i32_val(r))
          6 => repetition_levels_byte_length = Some(read_i32_val(r))
          7 => is_compressed = decode_struct_bool(typ)
          8 => statistics = Some(read_statistics(r))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let nv = match num_values {
    Some(v) => v
    None => raise MissingRequiredField("DataPageHeaderV2.num_values")
  }
  let nn = match num_nulls {
    Some(v) => v
    None => raise MissingRequiredField("DataPageHeaderV2.num_nulls")
  }
  let nr = match num_rows {
    Some(v) => v
    None => raise MissingRequiredField("DataPageHeaderV2.num_rows")
  }
  let enc = match encoding {
    Some(v) => v
    None => raise MissingRequiredField("DataPageHeaderV2.encoding")
  }
  let dlen = match definition_levels_byte_length {
    Some(v) => v
    None =>
      raise MissingRequiredField(
        "DataPageHeaderV2.definition_levels_byte_length",
      )
  }
  let rlen = match repetition_levels_byte_length {
    Some(v) => v
    None =>
      raise MissingRequiredField(
        "DataPageHeaderV2.repetition_levels_byte_length",
      )
  }
  {
    num_values: nv,
    num_nulls: nn,
    num_rows: nr,
    encoding: enc,
    definition_levels_byte_length: dlen,
    repetition_levels_byte_length: rlen,
    is_compressed,
    statistics,
  }
}

///|
fn write_data_page_header_v2(
  w : @thrift.CompactWriter,
  h : DataPageHeaderV2,
) -> Unit {
  w.push_struct()
  w.write_field_header(@thrift.CompactType::I32, 1)
  w.write_i32(h.num_values)
  w.write_field_header(@thrift.CompactType::I32, 2)
  w.write_i32(h.num_nulls)
  w.write_field_header(@thrift.CompactType::I32, 3)
  w.write_i32(h.num_rows)
  w.write_field_header(@thrift.CompactType::I32, 4)
  w.write_i32(h.encoding.to_thrift_id())
  w.write_field_header(@thrift.CompactType::I32, 5)
  w.write_i32(h.definition_levels_byte_length)
  w.write_field_header(@thrift.CompactType::I32, 6)
  w.write_i32(h.repetition_levels_byte_length)
  w.write_bool_field(7, h.is_compressed)
  match h.statistics {
    Some(st) => {
      w.write_field_header(@thrift.CompactType::Struct, 8)
      write_statistics(w, st)
    }
    None => ()
  }
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
fn read_dictionary_page_header(
  r : @thrift.CompactReader,
) -> DictionaryPageHeader raise FormatError {
  r.push_struct()
  let mut num_values : Int32? = None
  let mut encoding : @encoding.Encoding? = None
  let mut is_sorted : Bool? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => num_values = Some(read_i32_val(r))
          2 => encoding = Some(decode_encoding_id(read_i32_val(r)))
          3 => is_sorted = Some(decode_struct_bool(typ))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let nv = match num_values {
    Some(v) => v
    None => raise MissingRequiredField("DictionaryPageHeader.num_values")
  }
  let enc = match encoding {
    Some(v) => v
    None => raise MissingRequiredField("DictionaryPageHeader.encoding")
  }
  { num_values: nv, encoding: enc, is_sorted, }
}

///|
fn write_dictionary_page_header(
  w : @thrift.CompactWriter,
  h : DictionaryPageHeader,
) -> Unit {
  w.push_struct()
  w.write_field_header(@thrift.CompactType::I32, 1)
  w.write_i32(h.num_values)
  w.write_field_header(@thrift.CompactType::I32, 2)
  w.write_i32(h.encoding.to_thrift_id())
  match h.is_sorted {
    Some(v) => w.write_bool_field(3, v)
    None => ()
  }
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
/// Decode a Parquet `PageHeader` at byte `offset` in `data`.
///
/// Returns `(header, bytes_consumed)` so callers can jump straight to the page payload.
pub fn decode_page_header(
  data : Bytes,
  offset~ : Int32 = 0,
) -> (PageHeader, Int32) raise FormatError {
  if offset < 0 || offset >= data.length() {
    raise FormatError::Thrift("page header offset out of bounds")
  }
  let r = @thrift.CompactReader::new(data, offset~)
  let mut page_type : PageType? = None
  let mut uncompressed_page_size : Int32? = None
  let mut compressed_page_size : Int32? = None
  let mut crc : Int32? = None
  let mut data_page_header : DataPageHeader? = None
  let mut dictionary_page_header : DictionaryPageHeader? = None
  let mut data_page_header_v2 : DataPageHeaderV2? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => page_type = Some(PageType::from_thrift_id(read_i32_val(r)))
          2 => uncompressed_page_size = Some(read_i32_val(r))
          3 => compressed_page_size = Some(read_i32_val(r))
          4 => crc = Some(read_i32_val(r))
          5 => data_page_header = Some(read_data_page_header(r))
          // Field 6 is IndexPageHeader in parquet.thrift -> skipped cleanly.
          7 => dictionary_page_header = Some(read_dictionary_page_header(r))
          8 => data_page_header_v2 = Some(read_data_page_header_v2(r))
          _ => skip_field(r, typ)
        }
    }
  }
  let pt = match page_type {
    Some(v) => v
    None => raise MissingRequiredField("PageHeader.type")
  }
  let ups = match uncompressed_page_size {
    Some(v) => v
    None => raise MissingRequiredField("PageHeader.uncompressed_page_size")
  }
  let cps = match compressed_page_size {
    Some(v) => v
    None => raise MissingRequiredField("PageHeader.compressed_page_size")
  }
  let header : PageHeader = {
    page_type: pt,
    uncompressed_page_size: ups,
    compressed_page_size: cps,
    crc,
    data_page_header,
    dictionary_page_header,
    data_page_header_v2,
  }
  (header, r.position() - offset)
}

///|
/// Encode a Parquet `PageHeader` using Apache Thrift TCompactProtocol.
pub fn encode_page_header(header : PageHeader) -> Bytes {
  let w = @thrift.CompactWriter::new()
  w.write_field_header(@thrift.CompactType::I32, 1)
  w.write_i32(header.page_type.to_thrift_id())
  w.write_field_header(@thrift.CompactType::I32, 2)
  w.write_i32(header.uncompressed_page_size)
  w.write_field_header(@thrift.CompactType::I32, 3)
  w.write_i32(header.compressed_page_size)
  match header.crc {
    Some(v) => {
      w.write_field_header(@thrift.CompactType::I32, 4)
      w.write_i32(v)
    }
    None => ()
  }
  match header.data_page_header {
    Some(h) => {
      w.write_field_header(@thrift.CompactType::Struct, 5)
      write_data_page_header(w, h)
    }
    None => ()
  }
  match header.dictionary_page_header {
    Some(h) => {
      w.write_field_header(@thrift.CompactType::Struct, 7)
      write_dictionary_page_header(w, h)
    }
    None => ()
  }
  match header.data_page_header_v2 {
    Some(h) => {
      w.write_field_header(@thrift.CompactType::Struct, 8)
      write_data_page_header_v2(w, h)
    }
    None => ()
  }
  w.write_struct_stop()
  w.to_bytes()
}

///|
/// Decode a Thrift-compact-encoded `FileMetaData` starting at `offset` (default 0).
pub fn decode_file_metadata(
  data : Bytes,
  offset~ : Int32 = 0,
) -> FileMetaData raise FormatError {
  if offset < 0 || offset >= data.length() {
    raise FormatError::Thrift("file metadata offset out of bounds")
  }
  let r = @thrift.CompactReader::new(data, offset~)
  let mut version : Int32? = None
  let mut schema : Array[SchemaElement]? = None
  let mut num_rows : Int64? = None
  let mut row_groups : Array[RowGroup]? = None
  let mut key_value_metadata : Array[KeyValue]? = None
  let mut created_by : String? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => version = Some(read_i32_val(r))
          2 => {
            let (_, count) = read_list_hdr(r)
            let list : Array[SchemaElement] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_schema_element(r))
            }
            schema = Some(list)
          }
          3 => num_rows = Some(read_i64_val(r))
          4 => {
            let (_, count) = read_list_hdr(r)
            let list : Array[RowGroup] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_row_group(r))
            }
            row_groups = Some(list)
          }
          5 => {
            let (_, count) = read_list_hdr(r)
            let list : Array[KeyValue] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_key_value(r))
            }
            key_value_metadata = Some(list)
          }
          6 => created_by = Some(read_string_val(r))
          // Fields 7 (column_orders), 8 (encryption_algorithm), 9+ skipped cleanly.
          _ => skip_field(r, typ)
        }
    }
  }
  let v = match version {
    Some(x) => x
    None => raise MissingRequiredField("FileMetaData.version")
  }
  let s = match schema {
    Some(x) => x
    None => raise MissingRequiredField("FileMetaData.schema")
  }
  let nr = match num_rows {
    Some(x) => x
    None => raise MissingRequiredField("FileMetaData.num_rows")
  }
  let rgs = match row_groups {
    Some(x) => x
    None => raise MissingRequiredField("FileMetaData.row_groups")
  }
  {
    version: v,
    schema: s,
    num_rows: nr,
    row_groups: rgs,
    key_value_metadata,
    created_by,
  }
}

///|
/// Encode a `FileMetaData` struct using Apache Thrift TCompactProtocol.
pub fn encode_file_metadata(meta : FileMetaData) -> Bytes {
  let w = @thrift.CompactWriter::new(capacity=256)
  w.write_field_header(@thrift.CompactType::I32, 1)
  w.write_i32(meta.version)
  w.write_field_header(@thrift.CompactType::List, 2)
  w.write_list_header(@thrift.CompactType::Struct, meta.schema.length())
  for elem in meta.schema {
    write_schema_element(w, elem)
  }
  w.write_field_header(@thrift.CompactType::I64, 3)
  w.write_i64(meta.num_rows)
  w.write_field_header(@thrift.CompactType::List, 4)
  w.write_list_header(@thrift.CompactType::Struct, meta.row_groups.length())
  for rg in meta.row_groups {
    write_row_group(w, rg)
  }
  match meta.key_value_metadata {
    Some(kvs) => {
      w.write_field_header(@thrift.CompactType::List, 5)
      w.write_list_header(@thrift.CompactType::Struct, kvs.length())
      for kv in kvs {
        write_key_value(w, kv)
      }
    }
    None => ()
  }
  match meta.created_by {
    Some(cb) => {
      w.write_field_header(@thrift.CompactType::Binary, 6)
      w.write_string(cb)
    }
    None => ()
  }
  // Field 7: column_orders (list<ColumnOrder> with TYPE_ORDER per leaf column).
  // Enables spec-compliant min_value/max_value statistics in PyArrow/Spark/DuckDB
  // for BYTE_ARRAY, STRING, and FIXED_LEN_BYTE_ARRAY columns (PARQUET-686).
  let mut leaf_count = 0
  for elem in meta.schema {
    if elem.physical_type is Some(_) {
      leaf_count += 1
    }
  }
  if leaf_count > 0 {
    w.write_field_header(@thrift.CompactType::List, 7)
    w.write_list_header(@thrift.CompactType::Struct, leaf_count)
    for _ in 0..<leaf_count {
      w.push_struct()
      write_empty_struct_field(w, 1)
      w.write_struct_stop()
      pop_writer_struct(w)
    }
  }
  w.write_struct_stop()
  w.to_bytes()
}
