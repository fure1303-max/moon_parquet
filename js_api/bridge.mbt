///|
fn codec_to_str(c : @compression.Codec) -> String {
  match c {
    @compression.Codec::Uncompressed => "UNCOMPRESSED"
    @compression.Codec::Snappy => "SNAPPY"
    @compression.Codec::Gzip => "GZIP"
    @compression.Codec::Zstd => "ZSTD"
    @compression.Codec::Lz4Raw => "LZ4_RAW"
  }
}

///|
fn encoding_to_str(e : @encoding.Encoding) -> String {
  match e {
    @encoding.Encoding::Plain => "PLAIN"
    @encoding.Encoding::PlainDictionary => "PLAIN_DICTIONARY"
    @encoding.Encoding::Rle => "RLE"
    @encoding.Encoding::BitPacked => "BIT_PACKED"
    @encoding.Encoding::DeltaBinaryPacked => "DELTA_BINARY_PACKED"
    @encoding.Encoding::DeltaLengthByteArray => "DELTA_LENGTH_BYTE_ARRAY"
    @encoding.Encoding::DeltaByteArray => "DELTA_BYTE_ARRAY"
    @encoding.Encoding::RleDictionary => "RLE_DICTIONARY"
    @encoding.Encoding::ByteStreamSplit => "BYTE_STREAM_SPLIT"
  }
}

///|
fn boundary_order_to_str(b : @format.BoundaryOrder) -> String {
  match b {
    @format.BoundaryOrder::Unordered => "UNORDERED"
    @format.BoundaryOrder::Ascending => "ASCENDING"
    @format.BoundaryOrder::Descending => "DESCENDING"
  }
}

///|
fn logical_type_to_str(lt : @format.LogicalType) -> String {
  match lt {
    @format.LogicalType::String => "STRING"
    @format.LogicalType::Map => "MAP"
    @format.LogicalType::List => "LIST"
    @format.LogicalType::Enum => "ENUM"
    @format.LogicalType::Decimal(scale~, precision~) =>
      "DECIMAL(" + precision.to_string() + "," + scale.to_string() + ")"
    @format.LogicalType::Date => "DATE"
    @format.LogicalType::Time(is_adjusted_to_utc~, unit~) => {
      let u = match unit {
        @format.TimeUnit::Millis => "MILLIS"
        @format.TimeUnit::Micros => "MICROS"
        @format.TimeUnit::Nanos => "NANOS"
      }
      "TIME(utc=" + is_adjusted_to_utc.to_string() + "," + u + ")"
    }
    @format.LogicalType::Timestamp(is_adjusted_to_utc~, unit~) => {
      let u = match unit {
        @format.TimeUnit::Millis => "MILLIS"
        @format.TimeUnit::Micros => "MICROS"
        @format.TimeUnit::Nanos => "NANOS"
      }
      "TIMESTAMP(utc=" + is_adjusted_to_utc.to_string() + "," + u + ")"
    }
    @format.LogicalType::Integer(bit_width~, is_signed~) =>
      "INT(" + bit_width.to_string() + "," + is_signed.to_string() + ")"
    @format.LogicalType::Unknown => "UNKNOWN"
    @format.LogicalType::Json => "JSON"
    @format.LogicalType::Bson => "BSON"
    @format.LogicalType::Uuid => "UUID"
    @format.LogicalType::Float16 => "FLOAT16"
  }
}

///|
fn converted_type_to_str(ct : @format.ConvertedType) -> String {
  match ct {
    @format.ConvertedType::Utf8 => "UTF8"
    @format.ConvertedType::Map => "MAP"
    @format.ConvertedType::MapKeyValue => "MAP_KEY_VALUE"
    @format.ConvertedType::List => "LIST"
    @format.ConvertedType::Enum => "ENUM"
    @format.ConvertedType::Decimal => "DECIMAL"
    @format.ConvertedType::Date => "DATE"
    @format.ConvertedType::TimeMillis => "TIME_MILLIS"
    @format.ConvertedType::TimeMicros => "TIME_MICROS"
    @format.ConvertedType::TimestampMillis => "TIMESTAMP_MILLIS"
    @format.ConvertedType::TimestampMicros => "TIMESTAMP_MICROS"
    @format.ConvertedType::Uint8 => "UINT_8"
    @format.ConvertedType::Uint16 => "UINT_16"
    @format.ConvertedType::Uint32 => "UINT_32"
    @format.ConvertedType::Uint64 => "UINT_64"
    @format.ConvertedType::Int8 => "INT_8"
    @format.ConvertedType::Int16 => "INT_16"
    @format.ConvertedType::Int32 => "INT_32"
    @format.ConvertedType::Int64 => "INT_64"
    @format.ConvertedType::Json => "JSON"
    @format.ConvertedType::Bson => "BSON"
    @format.ConvertedType::Interval => "INTERVAL"
  }
}

///|
fn hex_char(n : Int32) -> Char {
  match n {
    0 => '0'
    1 => '1'
    2 => '2'
    3 => '3'
    4 => '4'
    5 => '5'
    6 => '6'
    7 => '7'
    8 => '8'
    9 => '9'
    10 => 'a'
    11 => 'b'
    12 => 'c'
    13 => 'd'
    14 => 'e'
    _ => 'f'
  }
}

///|
fn bytes_hex(bytes : Bytes) -> String {
  let sb = StringBuilder()
  sb.write_string("0x")
  for i in 0..<bytes.length() {
    let b = bytes[i].to_int()
    sb.write_char(hex_char((b >> 4) & 0xF))
    sb.write_char(hex_char(b & 0xF))
  }
  sb.to_string()
}

///|
fn stat_bytes_to_display(col : @format.ColumnDescriptor, raw : Bytes) -> String {
  let val_opt : @pq.Value? = match col.physical_type {
    @format.PhysicalType::Boolean =>
      if raw.length() >= 1 {
        Some(@pq.Value::Bool(raw[0] != b'\x00'))
      } else {
        None
      }
    @format.PhysicalType::Int32 =>
      if raw.length() == 4 {
        let u = raw[0].to_uint() |
          (raw[1].to_uint() << 8) |
          (raw[2].to_uint() << 16) |
          (raw[3].to_uint() << 24)
        Some(@pq.Value::Int32(u.reinterpret_as_int()))
      } else {
        None
      }
    @format.PhysicalType::Int64 =>
      if raw.length() == 8 {
        let u = raw[0].to_uint64() |
          (raw[1].to_uint64() << 8) |
          (raw[2].to_uint64() << 16) |
          (raw[3].to_uint64() << 24) |
          (raw[4].to_uint64() << 32) |
          (raw[5].to_uint64() << 40) |
          (raw[6].to_uint64() << 48) |
          (raw[7].to_uint64() << 56)
        Some(@pq.Value::Int64(u.reinterpret_as_int64()))
      } else {
        None
      }
    @format.PhysicalType::Float =>
      if raw.length() == 4 {
        let u = raw[0].to_uint() |
          (raw[1].to_uint() << 8) |
          (raw[2].to_uint() << 16) |
          (raw[3].to_uint() << 24)
        Some(@pq.Value::Float(Float::reinterpret_from_uint(u)))
      } else {
        None
      }
    @format.PhysicalType::Double =>
      if raw.length() == 8 {
        let u = raw[0].to_uint64() |
          (raw[1].to_uint64() << 8) |
          (raw[2].to_uint64() << 16) |
          (raw[3].to_uint64() << 24) |
          (raw[4].to_uint64() << 32) |
          (raw[5].to_uint64() << 40) |
          (raw[6].to_uint64() << 48) |
          (raw[7].to_uint64() << 56)
        Some(@pq.Value::Double(u.reinterpret_as_double()))
      } else {
        None
      }
    @format.PhysicalType::ByteArray =>
      if col.logical_type is Some(@format.LogicalType::String) ||
        col.logical_type is Some(@format.LogicalType::Json) ||
        col.converted_type is Some(@format.ConvertedType::Utf8) {
        Some(@pq.Value::String(@utf8.decode_lossy(raw[:])))
      } else {
        Some(@pq.Value::Binary(raw))
      }
    @format.PhysicalType::FixedLenByteArray => Some(@pq.Value::FixedBinary(raw))
    @format.PhysicalType::Int96 => None
  }
  match val_opt {
    Some(v) => @pq.format_logical_value(v, col.logical_type, col.converted_type)
    None => bytes_hex(raw)
  }
}

///|
fn json_error(msg : String) -> String {
  let obj : Map[String, Json] = Map([])
  obj["ok"] = Json::boolean(false)
  obj["error"] = Json::string(msg)
  Json::object(obj).stringify()
}

///|
fn i64_json(v : Int64) -> Json {
  Json::number(v.to_double(), repr=v.to_string())
}

///|
fn i32_json(v : Int32) -> Json {
  Json::number(v.to_double(), repr=v.to_string())
}

///|
fn opt_i64_json(v : Int64?) -> Json {
  match v {
    Some(x) => i64_json(x)
    None => Json::null()
  }
}

///|
fn opt_i32_json(v : Int32?) -> Json {
  match v {
    Some(x) => i32_json(x)
    None => Json::null()
  }
}

///|
fn opt_str_json(v : String?) -> Json {
  match v {
    Some(s) => Json::string(s)
    None => Json::null()
  }
}

///|
fn decode_page_index_json(
  bytes : Bytes,
  ch : @format.ColumnChunk,
  desc_opt : @format.ColumnDescriptor?,
) -> Json {
  let (ci_off, oi_off) = match
    (ch.column_index_offset, ch.offset_index_offset) {
    (Some(c), Some(o)) if c >= 0L && o >= 0L => (c.to_int(), o.to_int())
    _ => return Json::null()
  }
  let col_index = @format.decode_column_index(bytes, offset=ci_off) catch {
    _ => return Json::null()
  }
  let off_index = @format.decode_offset_index(bytes, offset=oi_off) catch {
    _ => return Json::null()
  }
  let n = off_index.page_locations.length()
  let pages_arr : Array[Json] = Array(capacity=n)
  for i in 0..<n {
    let loc = off_index.page_locations[i]
    let p_obj : Map[String, Json] = Map([])
    p_obj["page_index"] = i32_json(i)
    p_obj["offset"] = i64_json(loc.offset)
    p_obj["compressed_page_size"] = i32_json(loc.compressed_page_size)
    p_obj["first_row_index"] = i64_json(loc.first_row_index)
    let is_null_page = if i < col_index.null_pages.length() {
      col_index.null_pages[i]
    } else {
      false
    }
    p_obj["null_page"] = Json::boolean(is_null_page)
    p_obj["min"] = if is_null_page || i >= col_index.min_values.length() {
      Json::null()
    } else {
      match desc_opt {
        Some(d) =>
          Json::string(stat_bytes_to_display(d, col_index.min_values[i]))
        None => Json::string(bytes_hex(col_index.min_values[i]))
      }
    }
    p_obj["max"] = if is_null_page || i >= col_index.max_values.length() {
      Json::null()
    } else {
      match desc_opt {
        Some(d) =>
          Json::string(stat_bytes_to_display(d, col_index.max_values[i]))
        None => Json::string(bytes_hex(col_index.max_values[i]))
      }
    }
    p_obj["null_count"] = match col_index.null_counts {
      Some(ncs) if i < ncs.length() => i64_json(ncs[i])
      _ => Json::null()
    }
    pages_arr.push(Json::object(p_obj))
  }
  let pi : Map[String, Json] = Map([])
  pi["num_pages"] = i32_json(n)
  pi["boundary_order"] = Json::string(
    boundary_order_to_str(col_index.boundary_order),
  )
  pi["pages"] = Json::array(pages_arr)
  Json::object(pi)
}

///|
/// Inspect Parquet footer metadata, schema tree, Bloom Filter metadata,
/// Page Index metadata, and row-group column chunk statistics without
/// decoding page payloads. Returns a JSON string.
#export_name("inspect_parquet_json")
pub fn inspect_parquet_json(bytes : Bytes) -> String {
  try {
    let (meta, schema) = @pq.read_metadata(bytes)
    let mut has_nested_schema = false
    let cols_json : Array[Json] = Array(capacity=schema.num_columns())
    for col in schema.columns {
      if col.max_rep_level > 0 || col.path.length() > 1 {
        has_nested_schema = true
      }
      let c : Map[String, Json] = Map([])
      c["index"] = i32_json(col.column_index)
      c["name"] = Json::string(col.name)
      c["dotted_name"] = Json::string(col.dotted_name)
      let path_arr : Array[Json] = Array(capacity=col.path.length())
      for seg in col.path {
        path_arr.push(Json::string(seg))
      }
      c["path"] = Json::array(path_arr)
      c["physical_type"] = Json::string(col.physical_type.to_string())
      c["logical_type"] = match col.logical_type {
        Some(lt) => Json::string(logical_type_to_str(lt))
        None => Json::null()
      }
      c["converted_type"] = match col.converted_type {
        Some(ct) => Json::string(converted_type_to_str(ct))
        None => Json::null()
      }
      c["repetition"] = Json::string(col.repetition_type.to_string())
      c["nullable"] = Json::boolean(
        !(col.repetition_type is @format.FieldRepetitionType::Required),
      )
      c["type_length"] = match col.type_length {
        Some(n) => i32_json(n)
        None => Json::null()
      }
      c["max_def_level"] = i32_json(col.max_def_level)
      c["max_rep_level"] = i32_json(col.max_rep_level)
      cols_json.push(Json::object(c))
    }
    let mut total_uncomp = 0L
    let mut total_comp = 0L
    let mut bloom_filter_chunks = 0
    let mut page_index_chunks = 0
    let rgs_json : Array[Json] = Array(capacity=meta.row_groups.length())
    for rg_idx in 0..<meta.row_groups.length() {
      let rg = meta.row_groups[rg_idx]
      total_uncomp += rg.total_byte_size
      let rg_comp = match rg.total_compressed_size {
        Some(c) => c
        None => {
          let mut sum = 0L
          for ch in rg.columns {
            if ch.meta_data is Some(m) {
              sum += m.total_compressed_size
            }
          }
          sum
        }
      }
      total_comp += rg_comp
      let rg_cols_json : Array[Json] = Array(capacity=rg.columns.length())
      for c_idx in 0..<rg.columns.length() {
        let ch = rg.columns[c_idx]
        let desc_opt : @format.ColumnDescriptor? = if c_idx <
          schema.num_columns() {
          Some(schema.column(c_idx))
        } else {
          None
        }
        let cc : Map[String, Json] = Map([])
        let has_page_idx = ch.column_index_offset is Some(_) &&
          ch.offset_index_offset is Some(_)
        if has_page_idx {
          page_index_chunks += 1
        }
        cc["has_page_index"] = Json::boolean(has_page_idx)
        cc["column_index_offset"] = opt_i64_json(ch.column_index_offset)
        cc["column_index_length"] = opt_i32_json(ch.column_index_length)
        cc["offset_index_offset"] = opt_i64_json(ch.offset_index_offset)
        cc["offset_index_length"] = opt_i32_json(ch.offset_index_length)
        cc["page_index"] = if has_page_idx {
          decode_page_index_json(bytes, ch, desc_opt)
        } else {
          Json::null()
        }
        match ch.meta_data {
          Some(m) => {
            let cname = match desc_opt {
              Some(d) => d.dotted_name
              None =>
                if m.path_in_schema.length() > 0 {
                  m.path_in_schema[m.path_in_schema.length() - 1]
                } else {
                  "col_" + c_idx.to_string()
                }
            }
            let has_bf = m.bloom_filter_offset is Some(_)
            if has_bf {
              bloom_filter_chunks += 1
            }
            cc["name"] = Json::string(cname)
            cc["physical_type"] = Json::string(m.physical_type.to_string())
            cc["codec"] = Json::string(codec_to_str(m.codec))
            let encs : Array[Json] = Array(capacity=m.encodings.length())
            for e in m.encodings {
              encs.push(Json::string(encoding_to_str(e)))
            }
            cc["encodings"] = Json::array(encs)
            cc["num_values"] = i64_json(m.num_values)
            cc["total_uncompressed_size"] = i64_json(m.total_uncompressed_size)
            cc["total_compressed_size"] = i64_json(m.total_compressed_size)
            cc["data_page_offset"] = i64_json(m.data_page_offset)
            cc["dictionary_page_offset"] = opt_i64_json(
              m.dictionary_page_offset,
            )
            cc["has_bloom_filter"] = Json::boolean(has_bf)
            cc["bloom_filter_offset"] = opt_i64_json(m.bloom_filter_offset)
            cc["bloom_filter_length"] = opt_i32_json(m.bloom_filter_length)
            cc["statistics"] = match (m.statistics, desc_opt) {
              (Some(st), Some(d)) => {
                let s_obj : Map[String, Json] = Map([])
                s_obj["null_count"] = opt_i64_json(st.null_count)
                s_obj["distinct_count"] = opt_i64_json(st.distinct_count)
                let min_raw = match st.min_value {
                  Some(b) => Some(b)
                  None => st.min
                }
                let max_raw = match st.max_value {
                  Some(b) => Some(b)
                  None => st.max
                }
                s_obj["min"] = match min_raw {
                  Some(b) => Json::string(stat_bytes_to_display(d, b))
                  None => Json::null()
                }
                s_obj["max"] = match max_raw {
                  Some(b) => Json::string(stat_bytes_to_display(d, b))
                  None => Json::null()
                }
                Json::object(s_obj)
              }
              _ => Json::null()
            }
          }
          None => {
            cc["name"] = Json::string("col_" + c_idx.to_string())
            cc["has_bloom_filter"] = Json::boolean(false)
          }
        }
        rg_cols_json.push(Json::object(cc))
      }
      let rg_obj : Map[String, Json] = Map([])
      rg_obj["ordinal"] = match rg.ordinal {
        Some(o) => i32_json(o)
        None => i32_json(rg_idx)
      }
      rg_obj["num_rows"] = i64_json(rg.num_rows)
      rg_obj["total_byte_size"] = i64_json(rg.total_byte_size)
      rg_obj["total_compressed_size"] = i64_json(rg_comp)
      rg_obj["file_offset"] = opt_i64_json(rg.file_offset)
      rg_obj["columns"] = Json::array(rg_cols_json)
      rgs_json.push(Json::object(rg_obj))
    }
    let kv_json : Array[Json] = []
    match meta.key_value_metadata {
      Some(kvs) =>
        for kv in kvs {
          let item : Map[String, Json] = Map([])
          item["key"] = Json::string(kv.key)
          item["value"] = opt_str_json(kv.value)
          kv_json.push(Json::object(item))
        }
      None => ()
    }
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["engine_version"] = Json::string(@pq.VERSION)
    out["version"] = i32_json(meta.version)
    out["created_by"] = opt_str_json(meta.created_by)
    out["num_rows"] = i64_json(meta.num_rows)
    out["num_columns"] = i32_json(schema.num_columns())
    out["num_row_groups"] = i32_json(meta.row_groups.length())
    out["file_size"] = i32_json(bytes.length())
    out["total_uncompressed_size"] = i64_json(total_uncomp)
    out["total_compressed_size"] = i64_json(total_comp)
    out["has_nested_schema"] = Json::boolean(has_nested_schema)
    out["bloom_filter_chunks"] = i32_json(bloom_filter_chunks)
    out["page_index_chunks"] = i32_json(page_index_chunks)
    out["schema_tree"] = Json::string(schema.format_tree(meta))
    out["key_value_metadata"] = Json::array(kv_json)
    out["columns"] = Json::array(cols_json)
    out["row_groups"] = Json::array(rgs_json)
    Json::object(out).stringify()
  } catch {
    err => json_error(err.to_string())
  }
}

///|
/// Decode a nested Parquet file (Struct/List/Map) using Dremel reassembly and
/// return its structured JSON records + schema tree.
#export_name("inspect_nested_parquet_json")
pub fn inspect_nested_parquet_json(bytes : Bytes, max_rows : Int32) -> String {
  try {
    let (meta, schema) = @pq.read_metadata(bytes)
    let nested_rows = @pq.read_nested_parquet(bytes)
    let limit = if max_rows <= 0 || max_rows > nested_rows.length() {
      nested_rows.length()
    } else {
      max_rows
    }
    let rows_json : Array[Json] = Array(capacity=limit)
    for i in 0..<limit {
      rows_json.push(nested_rows[i].to_json_value())
    }
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["total_rows"] = i32_json(nested_rows.length())
    out["returned_rows"] = i32_json(limit)
    out["schema_tree"] = Json::string(schema.format_tree(meta))
    out["rows"] = Json::array(rows_json)
    Json::object(out).stringify()
  } catch {
    err => json_error(err.to_string())
  }
}

///|
fn parse_hex_nibble(ch : Char) -> Int32? {
  if ch >= '0' && ch <= '9' {
    Some(ch.to_int() - '0'.to_int())
  } else if ch >= 'a' && ch <= 'f' {
    Some(10 + ch.to_int() - 'a'.to_int())
  } else if ch >= 'A' && ch <= 'F' {
    Some(10 + ch.to_int() - 'A'.to_int())
  } else {
    None
  }
}

///|
fn parse_bytes_from_string(s : String) -> Bytes {
  if s.length() >= 2 &&
    s[0] == '0'.to_int().to_uint16() &&
    (s[1] == 'x'.to_int().to_uint16() || s[1] == 'X'.to_int().to_uint16()) {
    let hex_len = s.length() - 2
    if hex_len % 2 == 0 {
      let byte_len = hex_len / 2
      let arr = FixedArray::make(byte_len, b'\x00')
      let mut ok = true
      for i in 0..<byte_len {
        let hi_c = Int32::unsafe_to_char(s[2 + i * 2].to_int())
        let lo_c = Int32::unsafe_to_char(s[2 + i * 2 + 1].to_int())
        match (parse_hex_nibble(hi_c), parse_hex_nibble(lo_c)) {
          (Some(h), Some(l)) => arr[i] = ((h << 4) | l).to_byte()
          _ => {
            ok = false
            break
          }
        }
      }
      if ok {
        return Bytes::from_array(arr[:])
      }
    }
  }
  @utf8.encode(s[:])
}

///|
fn parse_i64_str(s : String) -> Int64? {
  if s.length() == 0 {
    return None
  }
  let mut idx = 0
  let mut neg = false
  if s[0] == '-'.to_int().to_uint16() {
    neg = true
    idx = 1
  } else if s[0] == '+'.to_int().to_uint16() {
    idx = 1
  }
  if idx >= s.length() {
    return None
  }
  let mut acc = 0L
  for i in idx..<s.length() {
    let c = s[i].to_int()
    if c < '0'.to_int() || c > '9'.to_int() {
      return None
    }
    let d = (c - '0'.to_int()).to_int64()
    acc = acc * 10L + d
  }
  Some(if neg { -acc } else { acc })
}

///|
fn json_to_value_for_col(
  j : Json,
  desc_opt : @format.ColumnDescriptor?,
) -> @pq.Value {
  match j {
    Json::Null => @pq.Value::Null
    Json::True => @pq.Value::Bool(true)
    Json::False => @pq.Value::Bool(false)
    Json::Number(d, repr~) =>
      match desc_opt {
        Some(desc) =>
          match desc.physical_type {
            @format.PhysicalType::Int32 => @pq.Value::Int32(d.to_int())
            @format.PhysicalType::Int64 =>
              match repr {
                Some(r) =>
                  match parse_i64_str(r) {
                    Some(v) => @pq.Value::Int64(v)
                    None => @pq.Value::Int64(d.to_int64())
                  }
                None => @pq.Value::Int64(d.to_int64())
              }
            @format.PhysicalType::Float =>
              @pq.Value::Float(Float::from_double(d))
            _ => @pq.Value::Double(d)
          }
        None => @pq.Value::Double(d)
      }
    Json::String(s) =>
      match desc_opt {
        Some(desc) => {
          // Support ISO date string filters on DATE columns
          if desc.logical_type is Some(@format.LogicalType::Date) ||
            desc.converted_type is Some(@format.ConvertedType::Date) {
            let parsed_date = @pq.iso_to_days_since_epoch(s) catch {
              _ => -999999999
            }
            if parsed_date != -999999999 {
              return @pq.Value::Int32(parsed_date)
            }
          }
          // Support UUID string filters on UUID columns
          if desc.logical_type is Some(@format.LogicalType::Uuid) {
            let parsed_uuid = @pq.parse_uuid(s) catch { _ => b"" }
            if parsed_uuid.length() == 16 {
              return @pq.Value::FixedBinary(parsed_uuid)
            }
          }
          match desc.physical_type {
            @format.PhysicalType::Int32 =>
              match parse_i64_str(s) {
                Some(v) => @pq.Value::Int32(v.to_int())
                None => @pq.Value::String(s)
              }
            @format.PhysicalType::Int64 =>
              match parse_i64_str(s) {
                Some(v) => @pq.Value::Int64(v)
                None => @pq.Value::String(s)
              }
            @format.PhysicalType::ByteArray =>
              if desc.logical_type is Some(@format.LogicalType::String) ||
                desc.logical_type is Some(@format.LogicalType::Json) ||
                desc.converted_type is Some(@format.ConvertedType::Utf8) {
                @pq.Value::String(s)
              } else {
                @pq.Value::Binary(parse_bytes_from_string(s))
              }
            @format.PhysicalType::FixedLenByteArray =>
              @pq.Value::FixedBinary(parse_bytes_from_string(s))
            _ => @pq.Value::String(s)
          }
        }
        None => @pq.Value::String(s)
      }
    _ => @pq.Value::Null
  }
}

///|
priv suberror BridgeError {
  InvalidQuery(String)
}

///|
fn parse_predicate_json(
  j : Json,
  schema : @format.SchemaDescriptor,
) -> @pq.Predicate raise BridgeError {
  let obj = match j {
    Json::Object(m) => m
    _ => raise InvalidQuery("predicate must be a JSON object")
  }
  match obj.get("and") {
    Some(Json::Array(items)) => {
      if items.length() == 0 {
        raise InvalidQuery("empty 'and' predicate array")
      }
      let mut acc = parse_predicate_json(items[0], schema)
      for i in 1..<items.length() {
        acc = @pq.Predicate::And(acc, parse_predicate_json(items[i], schema))
      }
      return acc
    }
    _ => ()
  }
  match obj.get("or") {
    Some(Json::Array(items)) => {
      if items.length() == 0 {
        raise InvalidQuery("empty 'or' predicate array")
      }
      let mut acc = parse_predicate_json(items[0], schema)
      for i in 1..<items.length() {
        acc = @pq.Predicate::Or(acc, parse_predicate_json(items[i], schema))
      }
      return acc
    }
    _ => ()
  }
  match obj.get("not") {
    Some(inner) =>
      return @pq.Predicate::Not(parse_predicate_json(inner, schema))
    None => ()
  }
  let col = match obj.get("col") {
    Some(Json::String(s)) => s
    _ => raise InvalidQuery("predicate object requires string field 'col'")
  }
  let op = match obj.get("op") {
    Some(Json::String(s)) => s
    _ => raise InvalidQuery("predicate object requires string field 'op'")
  }
  let desc_opt : @format.ColumnDescriptor? = match schema.find_column(col) {
    Some(idx) => Some(schema.column(idx))
    None => None
  }
  let val_json = match obj.get("value") {
    Some(v) => v
    None => Json::null()
  }
  match op {
    "eq" | "=" | "==" =>
      @pq.Predicate::Eq(col, json_to_value_for_col(val_json, desc_opt))
    "neq" | "!=" | "not_eq" =>
      @pq.Predicate::NotEq(col, json_to_value_for_col(val_json, desc_opt))
    "lt" | "<" =>
      @pq.Predicate::Lt(col, json_to_value_for_col(val_json, desc_opt))
    "lte" | "<=" =>
      @pq.Predicate::Lte(col, json_to_value_for_col(val_json, desc_opt))
    "gt" | ">" =>
      @pq.Predicate::Gt(col, json_to_value_for_col(val_json, desc_opt))
    "gte" | ">=" =>
      @pq.Predicate::Gte(col, json_to_value_for_col(val_json, desc_opt))
    "between" => {
      let val2_json = match obj.get("value2") {
        Some(v) => v
        None => raise InvalidQuery("'between' predicate requires 'value2'")
      }
      @pq.Predicate::Between(
        col,
        json_to_value_for_col(val_json, desc_opt),
        json_to_value_for_col(val2_json, desc_opt),
      )
    }
    "in" => {
      let list_json = match obj.get("values") {
        Some(Json::Array(a)) => a
        _ =>
          match val_json {
            Json::Array(a) => a
            _ =>
              raise InvalidQuery(
                "'in' predicate requires an array in 'values' or 'value'",
              )
          }
      }
      let vals : Array[@pq.Value] = Array(capacity=list_json.length())
      for item in list_json {
        vals.push(json_to_value_for_col(item, desc_opt))
      }
      @pq.Predicate::In(col, vals)
    }
    "is_null" => @pq.Predicate::IsNull(col)
    "is_not_null" => @pq.Predicate::IsNotNull(col)
    _ => raise InvalidQuery("unknown predicate op: " + op)
  }
}

///|
fn table_col_value_to_json(col : @pq.Column, v : @pq.Value) -> Json {
  if v is @pq.Value::Null {
    return Json::null()
  }
  let has_formatted_logical = match col.logical_type {
    Some(
      @format.LogicalType::Date
      | @format.LogicalType::Timestamp(..)
      | @format.LogicalType::Time(..)
      | @format.LogicalType::Decimal(..)
      | @format.LogicalType::Uuid,
    ) => true
    _ =>
      match col.converted_type {
        Some(
          @format.ConvertedType::Date
          | @format.ConvertedType::TimestampMillis
          | @format.ConvertedType::TimestampMicros
          | @format.ConvertedType::TimeMillis
          | @format.ConvertedType::TimeMicros,
        ) => true
        _ => false
      }
  }
  if has_formatted_logical {
    return Json::string(
      @pq.format_logical_value(v, col.logical_type, col.converted_type),
    )
  }
  match v {
    @pq.Value::Null => Json::null()
    @pq.Value::Bool(b) => Json::boolean(b)
    @pq.Value::Int32(n) => i32_json(n)
    @pq.Value::Int64(n) => i64_json(n)
    @pq.Value::Float(f) => {
      let d = f.to_double()
      if d == d && d != 1.0 / 0.0 && d != -1.0 / 0.0 {
        Json::number(d)
      } else {
        Json::null()
      }
    }
    @pq.Value::Double(d) =>
      if d == d && d != 1.0 / 0.0 && d != -1.0 / 0.0 {
        Json::number(d)
      } else {
        Json::null()
      }
    @pq.Value::String(s) => Json::string(s)
    @pq.Value::Binary(b) | @pq.Value::FixedBinary(b) =>
      Json::string(bytes_hex(b))
  }
}

///|
fn parse_group_by_json(
  j : Json,
) -> (Array[String], Array[@pq.AggSpec]) raise BridgeError {
  let obj = match j {
    Json::Object(m) => m
    _ => raise InvalidQuery("group_by must be a JSON object")
  }
  let keys : Array[String] = []
  match obj.get("keys") {
    Some(Json::Array(arr)) =>
      for item in arr {
        if item is Json::String(s) {
          keys.push(s)
        }
      }
    _ => ()
  }
  let aggs : Array[@pq.AggSpec] = []
  match obj.get("aggs") {
    Some(Json::Array(arr)) =>
      for item in arr {
        match item {
          Json::Object(ao) => {
            let op_str = match ao.get("op") {
              Some(Json::String(s)) => s
              _ => raise InvalidQuery("group_by agg requires string 'op'")
            }
            let col = match ao.get("col") {
              Some(Json::String(s)) => s
              _ => "*"
            }
            let alias_name = match ao.get("alias") {
              Some(Json::String(s)) if s.length() > 0 => s
              _ => op_str + "_" + col
            }
            let spec = match op_str {
              "count" | "COUNT" => @pq.AggSpec::count(alias_name)
              "count_non_null" | "COUNT_NON_NULL" =>
                @pq.AggSpec::count_non_null(col, alias_name)
              "sum" | "SUM" => @pq.AggSpec::sum(col, alias_name)
              "avg" | "AVG" => @pq.AggSpec::avg(col, alias_name)
              "min" | "MIN" => @pq.AggSpec::min(col, alias_name)
              "max" | "MAX" => @pq.AggSpec::max(col, alias_name)
              _ => raise InvalidQuery("unknown group_by op: " + op_str)
            }
            aggs.push(spec)
          }
          _ => raise InvalidQuery("group_by agg entry must be an object")
        }
      }
    _ => ()
  }
  (keys, aggs)
}

///|
fn parse_sort_by_json(j : Json) -> Array[(String, Bool)] raise BridgeError {
  let arr = match j {
    Json::Array(a) => a
    _ => raise InvalidQuery("sort_by must be a JSON array")
  }
  let specs : Array[(String, Bool)] = Array(capacity=arr.length())
  for item in arr {
    match item {
      Json::Object(m) => {
        let col = match m.get("col") {
          Some(Json::String(s)) => s
          _ => raise InvalidQuery("sort_by item requires string 'col'")
        }
        let asc = match m.get("asc") {
          Some(Json::False) => false
          _ => true
        }
        specs.push((col, asc))
      }
      Json::String(s) => specs.push((s, true))
      _ => raise InvalidQuery("invalid sort_by entry")
    }
  }
  specs
}

///|
/// Query a Parquet binary with JSON options (`columns`, `predicate`, `max_rows`,
/// `group_by`, `sort_by`, `distinct`).
/// Returns JSON containing `stats` (including Bloom Filter & Page Index pruning
/// metrics), `columns`, `rows`, `csv`, `json`, `pretty_table`, and `describe`.
#export_name("query_parquet_json")
pub fn query_parquet_json(bytes : Bytes, query_json : String) -> String {
  try {
    let (_, schema) = @pq.read_metadata(bytes)
    let mut columns_opt : Array[String]? = None
    let mut pred_opt : @pq.Predicate? = None
    let mut max_rows_opt : Int32? = None
    let mut group_by_opt : (Array[String], Array[@pq.AggSpec])? = None
    let mut sort_by_opt : Array[(String, Bool)]? = None
    let mut distinct_opt : (Bool, Array[String]?) = (false, None)
    if query_json.length() > 0 {
      let parsed = @json.parse(query_json[:]) catch {
        err => return json_error("invalid query JSON: " + err.to_string())
      }
      match parsed {
        Json::Object(obj) => {
          match obj.get("columns") {
            Some(Json::Array(arr)) if arr.length() > 0 => {
              let cols : Array[String] = Array(capacity=arr.length())
              for item in arr {
                if item is Json::String(s) {
                  cols.push(s)
                }
              }
              if cols.length() > 0 {
                columns_opt = Some(cols)
              }
            }
            _ => ()
          }
          match obj.get("max_rows") {
            Some(Json::Number(d, ..)) => max_rows_opt = Some(d.to_int())
            _ => ()
          }
          match obj.get("predicate") {
            Some(Json::Null) | None => ()
            Some(p_json) => {
              let p = parse_predicate_json(p_json, schema) catch {
                BridgeError::InvalidQuery(msg) => return json_error(msg)
              }
              pred_opt = Some(p)
            }
          }
          match obj.get("group_by") {
            Some(Json::Null) | None => ()
            Some(gb_json) => {
              let gb = parse_group_by_json(gb_json) catch {
                BridgeError::InvalidQuery(msg) => return json_error(msg)
              }
              group_by_opt = Some(gb)
            }
          }
          match obj.get("sort_by") {
            Some(Json::Null) | None => ()
            Some(sb_json) => {
              let sb = parse_sort_by_json(sb_json) catch {
                BridgeError::InvalidQuery(msg) => return json_error(msg)
              }
              if sb.length() > 0 {
                sort_by_opt = Some(sb)
              }
            }
          }
          match obj.get("distinct") {
            Some(Json::True) => distinct_opt = (true, None)
            Some(Json::Array(arr)) => {
              let dcols : Array[String] = []
              for item in arr {
                if item is Json::String(s) {
                  dcols.push(s)
                }
              }
              distinct_opt = (true, Some(dcols))
            }
            _ => ()
          }
        }
        _ => ()
      }
    }
    // If post-processing (group_by, sort_by, distinct) is requested, defer max_rows until after
    let has_post_ops = group_by_opt is Some(_) ||
      sort_by_opt is Some(_) ||
      distinct_opt.0
    let read_max_rows = if has_post_ops { None } else { max_rows_opt }
    let res = @pq.read_parquet_with_options(bytes, {
      columns: columns_opt,
      predicate: pred_opt,
      max_rows: read_max_rows,
    })
    let mut table = res.table
    if distinct_opt.0 {
      table = match distinct_opt.1 {
        Some(cols) => table.distinct(columns=cols)
        None => table.distinct()
      }
    }
    match group_by_opt {
      Some((keys, aggs)) => table = table.group_by(keys, aggs)
      None => ()
    }
    match sort_by_opt {
      Some(specs) => table = table.sort_by(specs)
      None => ()
    }
    if has_post_ops {
      match max_rows_opt {
        Some(lim) => table = table.limit(lim)
        None => ()
      }
    }
    let stats_obj : Map[String, Json] = Map([])
    let pruned_by_stats = res.stats.row_groups_pruned -
      res.stats.row_groups_pruned_by_bloom
    stats_obj["total_row_groups"] = i32_json(res.stats.total_row_groups)
    stats_obj["row_groups_scanned"] = i32_json(res.stats.row_groups_scanned)
    stats_obj["row_groups_pruned"] = i32_json(res.stats.row_groups_pruned)
    stats_obj["row_groups_pruned_by_stats"] = i32_json(pruned_by_stats)
    stats_obj["row_groups_pruned_by_bloom"] = i32_json(
      res.stats.row_groups_pruned_by_bloom,
    )
    stats_obj["pages_skipped"] = i32_json(res.stats.pages_skipped)
    stats_obj["total_columns"] = i32_json(res.stats.total_columns)
    stats_obj["columns_projected"] = i32_json(res.stats.columns_projected)
    stats_obj["total_rows_in_file"] = i64_json(res.stats.total_rows_in_file)
    stats_obj["rows_returned"] = i32_json(table.num_rows())
    let rg_pruned_flags : Array[Json] = Array(
      capacity=res.metadata.row_groups.length(),
    )
    let rg_prune_reasons : Array[Json] = Array(
      capacity=res.metadata.row_groups.length(),
    )
    for rg in res.metadata.row_groups {
      let (pruned, reason) = match pred_opt {
        Some(p) =>
          if @pq.can_prune_row_group(rg, res.schema, p) {
            (true, "STATS")
          } else if @pq.can_prune_row_group_with_bloom(bytes, rg, res.schema, p) {
            (true, "BLOOM")
          } else {
            (false, "SCANNED")
          }
        None => (false, "SCANNED")
      }
      rg_pruned_flags.push(Json::boolean(pruned))
      rg_prune_reasons.push(Json::string(reason))
    }
    stats_obj["row_group_pruned_flags"] = Json::array(rg_pruned_flags)
    stats_obj["row_group_prune_reasons"] = Json::array(rg_prune_reasons)
    let cols_arr : Array[Json] = Array(capacity=table.num_columns())
    for col in table.columns {
      let c : Map[String, Json] = Map([])
      c["name"] = Json::string(col.name)
      c["type"] = Json::string(col.type_label())
      c["nullable"] = Json::boolean(col.nullable)
      cols_arr.push(Json::object(c))
    }
    let rows_arr : Array[Json] = Array(capacity=table.num_rows())
    for r in 0..<table.num_rows() {
      let row_obj : Map[String, Json] = Map([])
      for col in table.columns {
        row_obj[col.name] = table_col_value_to_json(col, col.data.value_at(r))
      }
      rows_arr.push(Json::object(row_obj))
    }
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["stats"] = Json::object(stats_obj)
    out["columns"] = Json::array(cols_arr)
    out["rows"] = Json::array(rows_arr)
    out["csv"] = Json::string(table.to_csv())
    out["json"] = Json::string(table.to_json())
    out["pretty_table"] = Json::string(table.pretty_table(max_rows=50))
    out["describe"] = Json::string(table.describe())
    Json::object(out).stringify()
  } catch {
    err => json_error(err.to_string())
  }
}

///|
fn parse_codec_name(s : String) -> @compression.Codec {
  match s {
    "none" | "NONE" | "uncompressed" | "UNCOMPRESSED" =>
      @compression.Codec::Uncompressed
    "gzip" | "GZIP" => @compression.Codec::Gzip
    "zstd" | "ZSTD" => @compression.Codec::Zstd
    "lz4" | "LZ4" | "lz4_raw" | "LZ4_RAW" => @compression.Codec::Lz4Raw
    _ => @compression.Codec::Snappy
  }
}

///|
fn parse_encoding_name(s : String) -> @pq.ColumnEncoding {
  match s {
    "plain" | "PLAIN" => @pq.ColumnEncoding::Plain
    "dictionary" | "DICTIONARY" | "rle_dictionary" | "RLE_DICTIONARY" =>
      @pq.ColumnEncoding::Dictionary
    "delta_binary_packed" | "DELTA_BINARY_PACKED" =>
      @pq.ColumnEncoding::DeltaBinaryPacked
    "delta_length_byte_array" | "DELTA_LENGTH_BYTE_ARRAY" =>
      @pq.ColumnEncoding::DeltaLengthByteArray
    "delta_byte_array" | "DELTA_BYTE_ARRAY" =>
      @pq.ColumnEncoding::DeltaByteArray
    "byte_stream_split" | "BYTE_STREAM_SPLIT" =>
      @pq.ColumnEncoding::ByteStreamSplit
    _ => @pq.ColumnEncoding::Auto
  }
}

///|
fn json_cell_to_bytes(cell : Json) -> Bytes? {
  match cell {
    Json::Null => None
    Json::String(s) => Some(parse_bytes_from_string(s))
    Json::Array(arr) => {
      let buf = FixedArray::make(arr.length(), b'\x00')
      for i in 0..<arr.length() {
        if arr[i] is Json::Number(d, ..) {
          buf[i] = (d.to_int() & 0xFF).to_byte()
        }
      }
      Some(Bytes::from_array(buf[:]))
    }
    _ => None
  }
}

///|
/// Re-encode an existing flat Parquet binary using a target compression codec
/// (`"uncompressed"`, `"snappy"`, `"gzip"`, `"lz4_raw"`, `"zstd"`).
/// Useful for interactive browser and CLI codec comparison benchmarks.
#export_name("reencode_parquet_codec")
pub fn reencode_parquet_codec(bytes : Bytes, codec_name : String) -> Bytes {
  try {
    let (meta, _) = @pq.read_metadata(bytes)
    let table = @pq.read_parquet(bytes)
    let rg_size = if meta.row_groups.length() > 0 &&
      meta.row_groups[0].num_rows > 0L {
      meta.row_groups[0].num_rows.to_int()
    } else {
      65536
    }
    @pq.write_parquet(table, config={
      ..@pq.WriterConfig::default(),
      codec: parse_codec_name(codec_name),
      encoding: @pq.ColumnEncoding::Auto,
      row_group_size: rg_size,
      write_statistics: true,
    })
  } catch {
    _ => b""
  }
}

///|
/// Decode a Parquet binary and return its row count (`-1` on error).
/// Used to measure pure decode throughput across codecs.
#export_name("decode_parquet_row_count")
pub fn decode_parquet_row_count(bytes : Bytes) -> Int32 {
  @pq.read_parquet(bytes).num_rows() catch {
    _ => -1
  }
}

///|
/// Build and serialize a Parquet binary from a JSON specification containing
/// `schema`, `rows`, and optional writer config (`codec`, `encoding`,
/// `row_group_size`, `data_page_v2`, `write_statistics`, `write_bloom_filter`,
/// `bloom_filter_fpp`, `write_page_index`, `data_page_max_rows`).
/// Returns empty `Bytes` if the input JSON or schema is invalid.
#export_name("write_parquet_from_json")
pub fn write_parquet_from_json(spec_json : String) -> Bytes {
  let parsed = @json.parse(spec_json[:]) catch { _ => return b"" }
  let obj = match parsed {
    Json::Object(m) => m
    _ => return b""
  }
  let schema_arr = match obj.get("schema") {
    Some(Json::Array(a)) => a
    _ => return b""
  }
  let rows_arr = match obj.get("rows") {
    Some(Json::Array(a)) => a
    _ => []
  }
  let mut cfg = @pq.WriterConfig::default()
  match obj.get("codec") {
    Some(Json::String(s)) => cfg = { ..cfg, codec: parse_codec_name(s), }
    _ => ()
  }
  match obj.get("encoding") {
    Some(Json::String(s)) => cfg = { ..cfg, encoding: parse_encoding_name(s), }
    _ => ()
  }
  match obj.get("row_group_size") {
    Some(Json::Number(d, ..)) if d.to_int() > 0 =>
      cfg = { ..cfg, row_group_size: d.to_int(), }
    _ => ()
  }
  match obj.get("data_page_v2") {
    Some(Json::True) => cfg = { ..cfg, data_page_v2: true, }
    Some(Json::False) => cfg = { ..cfg, data_page_v2: false, }
    _ => ()
  }
  match obj.get("write_statistics") {
    Some(Json::True) => cfg = { ..cfg, write_statistics: true, }
    Some(Json::False) => cfg = { ..cfg, write_statistics: false, }
    _ => ()
  }
  match obj.get("write_bloom_filter") {
    Some(Json::True) => cfg = { ..cfg, write_bloom_filter: true, }
    Some(Json::False) => cfg = { ..cfg, write_bloom_filter: false, }
    _ => ()
  }
  match obj.get("bloom_filter_fpp") {
    Some(Json::Number(d, ..)) if d > 0.0 && d < 1.0 =>
      cfg = { ..cfg, bloom_filter_fpp: d, }
    _ => ()
  }
  match obj.get("write_page_index") {
    Some(Json::True) => cfg = { ..cfg, write_page_index: true, }
    Some(Json::False) => cfg = { ..cfg, write_page_index: false, }
    _ => ()
  }
  match obj.get("data_page_max_rows") {
    Some(Json::Number(d, ..)) if d.to_int() > 0 =>
      cfg = { ..cfg, data_page_max_rows: d.to_int(), }
    _ => ()
  }
  match obj.get("created_by") {
    Some(Json::String(s)) => cfg = { ..cfg, created_by: s, }
    _ => ()
  }
  let builder = @pq.TableBuilder::new()
  let num_rows = rows_arr.length()
  for col_idx in 0..<schema_arr.length() {
    let col_spec = match schema_arr[col_idx] {
      Json::Object(m) => m
      _ => return b""
    }
    let name = match col_spec.get("name") {
      Some(Json::String(s)) => s
      _ => return b""
    }
    let typ = match col_spec.get("type") {
      Some(Json::String(s)) => s
      _ => return b""
    }
    let nullable = match col_spec.get("nullable") {
      Some(Json::False) => false
      _ => true
    }
    fn get_cell(row_j : Json) -> Json {
      match row_j {
        Json::Object(rm) =>
          match rm.get(name) {
            Some(v) => v
            None => Json::null()
          }
        Json::Array(ra) =>
          if col_idx < ra.length() {
            ra[col_idx]
          } else {
            Json::null()
          }
        _ => Json::null()
      }
    }

    match typ {
      "bool" | "BOOL" | "boolean" | "BOOLEAN" => {
        let vals : Array[Bool?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::True => vals.push(Some(true))
            Json::False => vals.push(Some(false))
            _ => vals.push(None)
          }
        }
        ignore(builder.add_bool(name, vals, nullable~))
      }
      "int32" | "INT32" | "i32" | "int" => {
        let vals : Array[Int32?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::Number(d, ..) => vals.push(Some(d.to_int()))
            Json::String(s) =>
              match parse_i64_str(s) {
                Some(v) => vals.push(Some(v.to_int()))
                None => vals.push(None)
              }
            _ => vals.push(None)
          }
        }
        ignore(builder.add_int32(name, vals, nullable~))
      }
      "int64" | "INT64" | "i64" => {
        let vals : Array[Int64?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::Number(d, repr~) =>
              match repr {
                Some(rs) =>
                  match parse_i64_str(rs) {
                    Some(v) => vals.push(Some(v))
                    None => vals.push(Some(d.to_int64()))
                  }
                None => vals.push(Some(d.to_int64()))
              }
            Json::String(s) => vals.push(parse_i64_str(s))
            _ => vals.push(None)
          }
        }
        ignore(builder.add_int64(name, vals, nullable~))
      }
      "float" | "FLOAT" | "f32" => {
        let vals : Array[Float?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::Number(d, ..) => vals.push(Some(Float::from_double(d)))
            _ => vals.push(None)
          }
        }
        ignore(builder.add_float(name, vals, nullable~))
      }
      "double" | "DOUBLE" | "f64" => {
        let vals : Array[Double?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::Number(d, ..) => vals.push(Some(d))
            _ => vals.push(None)
          }
        }
        ignore(builder.add_double(name, vals, nullable~))
      }
      "string" | "STRING" | "utf8" | "UTF8" => {
        let vals : Array[String?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::String(s) => vals.push(Some(s))
            _ => vals.push(None)
          }
        }
        ignore(builder.add_string(name, vals, nullable~))
      }
      "json" | "JSON" => {
        let vals : Array[String?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::String(s) => vals.push(Some(s))
            _ => vals.push(None)
          }
        }
        ignore(builder.add_json(name, vals, nullable~))
      }
      "date" | "DATE" => {
        let vals : Array[Int32?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::Number(d, ..) => vals.push(Some(d.to_int()))
            Json::String(s) => {
              let days = @pq.iso_to_days_since_epoch(s) catch {
                _ => -999999999
              }
              vals.push(if days == -999999999 { None } else { Some(days) })
            }
            _ => vals.push(None)
          }
        }
        ignore(builder.add_date(name, vals, nullable~))
      }
      "timestamp_millis" | "TIMESTAMP_MILLIS" => {
        let vals : Array[Int64?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::Number(d, repr~) =>
              match repr {
                Some(rs) =>
                  match parse_i64_str(rs) {
                    Some(v) => vals.push(Some(v))
                    None => vals.push(Some(d.to_int64()))
                  }
                None => vals.push(Some(d.to_int64()))
              }
            Json::String(s) => vals.push(parse_i64_str(s))
            _ => vals.push(None)
          }
        }
        ignore(builder.add_timestamp_millis(name, vals, nullable~))
      }
      "timestamp_micros" | "TIMESTAMP_MICROS" => {
        let vals : Array[Int64?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::Number(d, repr~) =>
              match repr {
                Some(rs) =>
                  match parse_i64_str(rs) {
                    Some(v) => vals.push(Some(v))
                    None => vals.push(Some(d.to_int64()))
                  }
                None => vals.push(Some(d.to_int64()))
              }
            Json::String(s) => vals.push(parse_i64_str(s))
            _ => vals.push(None)
          }
        }
        ignore(builder.add_timestamp_micros(name, vals, nullable~))
      }
      "decimal" | "DECIMAL" => {
        let precision = match col_spec.get("precision") {
          Some(Json::Number(d, ..)) => d.to_int()
          _ => 12
        }
        let scale = match col_spec.get("scale") {
          Some(Json::Number(d, ..)) => d.to_int()
          _ => 2
        }
        let vals : Array[Int64?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::Number(d, repr~) =>
              match repr {
                Some(rs) =>
                  match parse_i64_str(rs) {
                    Some(v) => vals.push(Some(v))
                    None => vals.push(Some(d.to_int64()))
                  }
                None => vals.push(Some(d.to_int64()))
              }
            Json::String(s) => vals.push(parse_i64_str(s))
            _ => vals.push(None)
          }
        }
        ignore(
          builder.add_decimal_int64(name, vals, precision, scale, nullable~),
        )
      }
      "uuid" | "UUID" => {
        let vals : Array[Bytes?] = Array(capacity=num_rows)
        for r in rows_arr {
          match get_cell(r) {
            Json::String(s) => {
              let u = @pq.parse_uuid(s) catch { _ => b"" }
              vals.push(if u.length() == 16 { Some(u) } else { None })
            }
            other => vals.push(json_cell_to_bytes(other))
          }
        }
        ignore(builder.add_uuid(name, vals, nullable~))
      }
      "binary" | "BINARY" | "byte_array" | "BYTE_ARRAY" => {
        let vals : Array[Bytes?] = Array(capacity=num_rows)
        for r in rows_arr {
          vals.push(json_cell_to_bytes(get_cell(r)))
        }
        ignore(builder.add_binary(name, vals, nullable~))
      }
      "fixed_binary"
      | "FIXED_BINARY"
      | "fixed_len_byte_array"
      | "FIXED_LEN_BYTE_ARRAY" => {
        let flen = match col_spec.get("length") {
          Some(Json::Number(d, ..)) => d.to_int()
          _ => return b""
        }
        let vals : Array[Bytes?] = Array(capacity=num_rows)
        for r in rows_arr {
          vals.push(json_cell_to_bytes(get_cell(r)))
        }
        ignore(builder.add_fixed_binary(name, flen, vals, nullable~))
      }
      _ => return b""
    }
  }
  try {
    let table = builder.build()
    @pq.write_parquet(table, config=cfg)
  } catch {
    _ => b""
  }
}

///|
fn make_demo_uuid_bytes(seed : Int32) -> Bytes {
  let arr = FixedArray::make(16, b'\x00')
  let s = seed + 1
  for j in 0..<16 {
    arr[j] = ((s * 37 + j * 19 + 0x5A) & 0xFF).to_byte()
  }
  arr[6] = ((arr[6].to_int() & 0x0F) | 0x40).to_byte()
  arr[8] = ((arr[8].to_int() & 0x3F) | 0x80).to_byte()
  Bytes::from_array(arr[:])
}

///|
/// Flagship v0.2 demo: 600 rows across 4 Row Groups (150 rows/RG, 50 rows/page =
/// 3 data pages/RG), Zstd compressed, with Split-Block Bloom Filters, Page Index
/// (ColumnIndex + OffsetIndex), and rich Logical Types (DATE, TIMESTAMP, DECIMAL, UUID).
///
/// `customer_id` values are interleaved mod 4 across RGs (`1000..9999`) so every
/// RG has overlapping Min/Max `[1000..9999]` — proving Bloom Filter pruning when
/// querying `customer_id = 5002` (0 pruned by Min/Max, 3/4 pruned by Bloom Filter,
/// and 2/3 pages skipped inside the surviving RG via Page Index!).
fn build_demo_analytics_v2_bytes() -> Bytes {
  let n = 600
  let event_id : Array[Int64?] = Array(capacity=n)
  let customer_id : Array[Int64?] = Array(capacity=n)
  let order_date : Array[Int32?] = Array(capacity=n)
  let created_at : Array[Int64?] = Array(capacity=n)
  let region : Array[String?] = Array(capacity=n)
  let service : Array[String?] = Array(capacity=n)
  let revenue_cents : Array[Int64?] = Array(capacity=n)
  let latency_ms : Array[Double?] = Array(capacity=n)
  let trace_uuid : Array[Bytes?] = Array(capacity=n)
  let regions = ["us-west", "eu-central", "ap-east", "sa-east"]
  let services = ["checkout", "search", "billing", "stream-ingest", "ml-rank"]
  // 2025-01-01 is 20089 days since 1970-01-01
  let base_date = 20089
  let base_ts_ms = 1_735_689_600_000L
  for i in 0..<n {
    let rg = i / 150
    let local_idx = i % 150
    event_id.push(Some(100_000L + i.to_int64()))
    // Every RG spans ~1000..9999 in ascending order within RG, but with unique residue mod 4!
    // In RG 2 (rg == 2): local_idx = 66 -> 1000 + 66*60 + 2 = 4962; local_idx = 67 -> 5022.
    // Let's make exact predictable values: 1000 + local_idx * 60 + rg.
    // Specifically for local_idx == 67, rg == 2 -> 1000 + 4020 + 2 = 5022!
    customer_id.push(Some((1000 + local_idx * 60 + rg).to_int64()))
    order_date.push(Some(base_date + rg * 30 + local_idx / 5))
    created_at.push(Some(base_ts_ms + i.to_int64() * 600_000L))
    region.push(Some(regions[rg]))
    service.push(Some(services[i % services.length()]))
    if i % 23 == 7 {
      revenue_cents.push(None)
    } else {
      let base_rev = (rg + 1) * 12500 + local_idx % 40 * 325
      revenue_cents.push(Some(base_rev.to_int64()))
    }
    if i % 19 == 5 {
      latency_ms.push(None)
    } else {
      let base_lat = match rg {
        0 => 14.0
        1 => 42.0
        2 => 88.0
        _ => 155.0
      }
      latency_ms.push(
        Some(
          base_lat +
          (local_idx / 50).to_double() * 12.0 +
          (local_idx % 17).to_double() * 0.5,
        ),
      )
    }
    trace_uuid.push(Some(make_demo_uuid_bytes(i)))
  }
  try {
    let tbl = @pq.TableBuilder::new()
      .add_int64("event_id", event_id, nullable=false)
      .add_int64("customer_id", customer_id, nullable=false)
      .add_date("order_date", order_date, nullable=false)
      .add_timestamp_millis("created_at", created_at, nullable=false)
      .add_string("region", region, nullable=false)
      .add_string("service", service, nullable=false)
      .add_decimal_int64("revenue_usd", revenue_cents, 12, 2, nullable=true)
      .add_double("latency_ms", latency_ms, nullable=true)
      .add_uuid("trace_uuid", trace_uuid, nullable=false)
      .build()
    @pq.write_parquet(tbl, config={
      ..@pq.WriterConfig::default(),
      codec: @compression.Codec::Zstd,
      encoding: @pq.ColumnEncoding::Auto,
      row_group_size: 150,
      data_page_v2: false,
      write_statistics: true,
      write_bloom_filter: true,
      bloom_filter_fpp: 0.01,
      write_page_index: true,
      data_page_max_rows: 50,
    })
  } catch {
    _ => b""
  }
}

///|
/// Real Dremel nested Parquet demo: Struct + List<String> + List<Struct<...>> + Map<String, String>,
/// including null structs, empty lists vs null lists, compressed with pure-MoonBit Zstd.
fn build_demo_nested_orders_bytes() -> Bytes {
  let schema = @pq.build_nested_schema([
    @pq.NestedField::Primitive(
      name="order_id",
      physical_type=@format.PhysicalType::Int64,
      repetition=@format.FieldRepetitionType::Required,
      logical_type=None,
      converted_type=None,
      type_length=None,
    ),
    @pq.NestedField::Struct(
      name="customer",
      repetition=@format.FieldRepetitionType::Optional,
      fields=[
        @pq.NestedField::Primitive(
          name="name",
          physical_type=@format.PhysicalType::ByteArray,
          repetition=@format.FieldRepetitionType::Required,
          logical_type=Some(@format.LogicalType::String),
          converted_type=Some(@format.ConvertedType::Utf8),
          type_length=None,
        ),
        @pq.NestedField::Primitive(
          name="tier",
          physical_type=@format.PhysicalType::ByteArray,
          repetition=@format.FieldRepetitionType::Optional,
          logical_type=Some(@format.LogicalType::String),
          converted_type=Some(@format.ConvertedType::Utf8),
          type_length=None,
        ),
      ],
    ),
    @pq.NestedField::List(
      name="tags",
      repetition=@format.FieldRepetitionType::Optional,
      element=@pq.NestedField::Primitive(
        name="element",
        physical_type=@format.PhysicalType::ByteArray,
        repetition=@format.FieldRepetitionType::Optional,
        logical_type=Some(@format.LogicalType::String),
        converted_type=Some(@format.ConvertedType::Utf8),
        type_length=None,
      ),
    ),
    @pq.NestedField::List(
      name="items",
      repetition=@format.FieldRepetitionType::Optional,
      element=@pq.NestedField::Struct(
        name="element",
        repetition=@format.FieldRepetitionType::Optional,
        fields=[
          @pq.NestedField::Primitive(
            name="sku",
            physical_type=@format.PhysicalType::ByteArray,
            repetition=@format.FieldRepetitionType::Required,
            logical_type=Some(@format.LogicalType::String),
            converted_type=Some(@format.ConvertedType::Utf8),
            type_length=None,
          ),
          @pq.NestedField::Primitive(
            name="qty",
            physical_type=@format.PhysicalType::Int32,
            repetition=@format.FieldRepetitionType::Required,
            logical_type=None,
            converted_type=None,
            type_length=None,
          ),
          @pq.NestedField::Primitive(
            name="unit_price",
            physical_type=@format.PhysicalType::Double,
            repetition=@format.FieldRepetitionType::Required,
            logical_type=None,
            converted_type=None,
            type_length=None,
          ),
        ],
      ),
    ),
    @pq.NestedField::Map(
      name="attrs",
      repetition=@format.FieldRepetitionType::Optional,
      key=@pq.NestedField::Primitive(
        name="key",
        physical_type=@format.PhysicalType::ByteArray,
        repetition=@format.FieldRepetitionType::Required,
        logical_type=Some(@format.LogicalType::String),
        converted_type=Some(@format.ConvertedType::Utf8),
        type_length=None,
      ),
      value=@pq.NestedField::Primitive(
        name="value",
        physical_type=@format.PhysicalType::ByteArray,
        repetition=@format.FieldRepetitionType::Optional,
        logical_type=Some(@format.LogicalType::String),
        converted_type=Some(@format.ConvertedType::Utf8),
        type_length=None,
      ),
    ),
  ])
  let names = [
    "Lin Wei", "Elena Rostova", "Kenji Sato", "Aisha Khan", "Marcus Chen", "Sofia Morales",
  ]
  let tiers = ["enterprise", "pro", "starter"]
  let skus = [
    "MB-WASM-01", "PQ-ZSTD-09", "SBBF-IDX-42", "DREMEL-99", "LZ4-EDGE-07",
  ]
  let rows : Array[@pq.NestedValue] = []
  for i in 0..<24 {
    let customer : @pq.NestedValue = if i % 7 == 5 {
      @pq.NestedValue::Null
    } else {
      @pq.NestedValue::Struct([
        ("name", @pq.NestedValue::Primitive(@pq.Value::String(names[i % 6]))),
        (
          "tier",
          if i % 5 == 3 {
            @pq.NestedValue::Null
          } else {
            @pq.NestedValue::Primitive(@pq.Value::String(tiers[i % 3]))
          },
        ),
      ])
    }
    let tags : @pq.NestedValue = if i % 6 == 4 {
      @pq.NestedValue::Null
    } else if i % 6 == 2 {
      @pq.NestedValue::List([])
    } else {
      @pq.NestedValue::List([
        @pq.NestedValue::Primitive(@pq.Value::String("priority")),
        @pq.NestedValue::Primitive(
          @pq.Value::String(if i % 2 == 0 { "zstd" } else { "bloom" }),
        ),
      ])
    }
    let items : @pq.NestedValue = if i % 8 == 6 {
      @pq.NestedValue::List([])
    } else {
      let item_list : Array[@pq.NestedValue] = [
        @pq.NestedValue::Struct([
          ("sku", @pq.NestedValue::Primitive(@pq.Value::String(skus[i % 5]))),
          ("qty", @pq.NestedValue::Primitive(@pq.Value::Int32(1 + i % 4))),
          (
            "unit_price",
            @pq.NestedValue::Primitive(
              @pq.Value::Double(29.5 + (i % 5).to_double() * 15.0),
            ),
          ),
        ]),
      ]
      if i % 2 == 0 {
        item_list.push(
          @pq.NestedValue::Struct([
            (
              "sku",
              @pq.NestedValue::Primitive(@pq.Value::String(skus[(i + 2) % 5])),
            ),
            ("qty", @pq.NestedValue::Primitive(@pq.Value::Int32(2 + i % 3))),
            (
              "unit_price",
              @pq.NestedValue::Primitive(
                @pq.Value::Double(49.0 + (i % 4).to_double() * 12.5),
              ),
            ),
          ]),
        )
      }
      @pq.NestedValue::List(item_list)
    }
    let attrs : @pq.NestedValue = if i % 5 == 4 {
      @pq.NestedValue::Null
    } else {
      @pq.NestedValue::Map([
        (
          @pq.NestedValue::Primitive(@pq.Value::String("channel")),
          @pq.NestedValue::Primitive(
            @pq.Value::String(if i % 2 == 0 { "web" } else { "api" }),
          ),
        ),
        (
          @pq.NestedValue::Primitive(@pq.Value::String("region")),
          @pq.NestedValue::Primitive(
            @pq.Value::String(
              match i % 3 {
                0 => "us-west"
                1 => "eu-central"
                _ => "ap-east"
              },
            ),
          ),
        ),
      ])
    }
    rows.push(
      @pq.NestedValue::Struct([
        (
          "order_id",
          @pq.NestedValue::Primitive(@pq.Value::Int64(50_001L + i.to_int64())),
        ),
        ("customer", customer),
        ("tags", tags),
        ("items", items),
        ("attrs", attrs),
      ]),
    )
  }
  @pq.write_nested_parquet(schema, rows, config={
    ..@pq.WriterConfig::default(),
    codec: @compression.Codec::Zstd,
    row_group_size: 12,
    write_statistics: true,
  }) catch {
    _ => b""
  }
}

///|
fn build_demo_telemetry_bytes() -> Bytes {
  let n = 180
  let ts : Array[Int64?] = Array(capacity=n)
  let dev : Array[String?] = Array(capacity=n)
  let reg : Array[String?] = Array(capacity=n)
  let temp : Array[Double?] = Array(capacity=n)
  let volt : Array[Float?] = Array(capacity=n)
  let alert : Array[Bool?] = Array(capacity=n)
  let fw : Array[Bytes?] = Array(capacity=n)
  let regions = ["us-west", "eu-central", "ap-east"]
  let fws : Array[Bytes] = [
    b"\x01\x02\x0a\xff", b"\x01\x03\x0b\xee", b"\x02\x00\x0c\xdd",
  ]
  for i in 0..<n {
    let rg = i / 60
    ts.push(Some(1_710_000_000_000L + i.to_int64() * 5000L))
    dev.push(Some("sensor-0" + (i % 8 + 1).to_string()))
    reg.push(Some(regions[rg]))
    if i % 17 == 4 {
      temp.push(None)
    } else {
      let base = match rg {
        0 => 18.0
        1 => 46.0
        _ => 78.0
      }
      temp.push(Some(base + (i % 30).to_double() * 0.5))
    }
    if i % 19 == 3 {
      volt.push(None)
    } else {
      volt.push(Some(Float::from_double(3.15 + (i % 7).to_double() * 0.04)))
    }
    alert.push(Some(rg == 2 && i % 4 == 0))
    if i % 23 == 5 {
      fw.push(None)
    } else {
      fw.push(Some(fws[rg]))
    }
  }
  try {
    let tbl = @pq.TableBuilder::new()
      .add_int64("timestamp_ms", ts, nullable=false)
      .add_string("device_id", dev, nullable=false)
      .add_string("region", reg, nullable=false)
      .add_double("temp_c", temp, nullable=true)
      .add_float("voltage", volt, nullable=true)
      .add_bool("alert", alert, nullable=false)
      .add_fixed_binary("firmware_hash", 4, fw, nullable=true)
      .build()
    @pq.write_parquet(tbl, config={
      ..@pq.WriterConfig::default(),
      codec: @compression.Codec::Snappy,
      encoding: @pq.ColumnEncoding::Auto,
      row_group_size: 60,
      data_page_v2: false,
      write_bloom_filter: true,
      write_page_index: true,
      data_page_max_rows: 30,
    })
  } catch {
    _ => b""
  }
}

///|
fn build_demo_ecommerce_bytes() -> Bytes {
  let n = 150
  let order_id : Array[Int64?] = Array(capacity=n)
  let tier : Array[String?] = Array(capacity=n)
  let cat : Array[String?] = Array(capacity=n)
  let qty : Array[Int32?] = Array(capacity=n)
  let amount : Array[Double?] = Array(capacity=n)
  let coupon : Array[String?] = Array(capacity=n)
  let expedited : Array[Bool?] = Array(capacity=n)
  let tiers = ["bronze", "silver", "gold"]
  let cats = ["electronics", "books", "home", "apparel", "sports"]
  for i in 0..<n {
    let rg = i / 50
    order_id.push(Some(100_001L + i.to_int64()))
    tier.push(Some(tiers[rg]))
    cat.push(Some(cats[i % 5]))
    qty.push(Some(1 + i % 6))
    if i % 20 == 9 {
      amount.push(None)
    } else {
      let base = match rg {
        0 => 15.0
        1 => 120.0
        _ => 450.0
      }
      amount.push(Some(base + (i % 25).to_double() * 4.5))
    }
    if i % 3 == 0 {
      coupon.push(Some("SAVE" + ((rg + 1) * 10).to_string()))
    } else {
      coupon.push(None)
    }
    expedited.push(Some(rg >= 1 && i % 2 == 0))
  }
  try {
    let tbl = @pq.TableBuilder::new()
      .add_int64("order_id", order_id, nullable=false)
      .add_string("customer_tier", tier, nullable=false)
      .add_string("category", cat, nullable=false)
      .add_int32("quantity", qty, nullable=false)
      .add_double("amount_usd", amount, nullable=true)
      .add_string("coupon_code", coupon, nullable=true)
      .add_bool("expedited", expedited, nullable=false)
      .build()
    @pq.write_parquet(tbl, config={
      ..@pq.WriterConfig::default(),
      codec: @compression.Codec::Gzip,
      encoding: @pq.ColumnEncoding::Auto,
      row_group_size: 50,
      data_page_v2: false,
      write_bloom_filter: true,
    })
  } catch {
    _ => b""
  }
}

///|
fn build_demo_quant_ticks_bytes() -> Bytes {
  let n = 240
  let seq : Array[Int64?] = Array(capacity=n)
  let sym : Array[String?] = Array(capacity=n)
  let venue : Array[String?] = Array(capacity=n)
  let bid : Array[Double?] = Array(capacity=n)
  let ask : Array[Double?] = Array(capacity=n)
  let vol : Array[Int32?] = Array(capacity=n)
  let is_trade : Array[Bool?] = Array(capacity=n)
  let payload : Array[Bytes?] = Array(capacity=n)
  let syms = ["AAPL", "NVDA", "MSFT", "TSLA"]
  let venues = ["NASDAQ", "NYSE", "ARCA", "BATS"]
  for i in 0..<n {
    let rg = i / 60
    seq.push(Some(9_000_000L + i.to_int64()))
    sym.push(Some(syms[rg]))
    venue.push(Some(venues[i % 4]))
    let base_px = match rg {
      0 => 188.0
      1 => 875.0
      2 => 415.0
      _ => 242.0
    }
    let spread = 0.02 + (i % 5).to_double() * 0.01
    let b = base_px + (i % 30).to_double() * 0.15
    bid.push(Some(b))
    ask.push(Some(b + spread))
    vol.push(Some(100 * (1 + i % 15)))
    is_trade.push(Some(i % 3 == 0))
    if i % 10 == 0 {
      payload.push(Some(b"\xde\xad\xbe\xef"))
    } else {
      payload.push(None)
    }
  }
  try {
    let tbl = @pq.TableBuilder::new()
      .add_int64("seq_id", seq, nullable=false)
      .add_string("symbol", sym, nullable=false)
      .add_string("venue", venue, nullable=false)
      .add_double("bid_price", bid, nullable=false)
      .add_double("ask_price", ask, nullable=false)
      .add_int32("volume", vol, nullable=false)
      .add_bool("is_trade", is_trade, nullable=false)
      .add_binary("payload", payload, nullable=true)
      .build()
    @pq.write_parquet(tbl, config={
      ..@pq.WriterConfig::default(),
      codec: @compression.Codec::Lz4Raw,
      encoding: @pq.ColumnEncoding::Auto,
      row_group_size: 60,
      data_page_v2: true,
      write_bloom_filter: true,
      write_page_index: true,
      data_page_max_rows: 30,
    })
  } catch {
    _ => b""
  }
}

///|
/// Generate a built-in multi-row-group Parquet binary for interactive browser & CLI demos.
/// Supported dataset names: `"analytics"`, `"nested_orders"`, `"telemetry"`,
/// `"ecommerce"`, `"quant_ticks"`.
#export_name("generate_demo_parquet")
pub fn generate_demo_parquet(name : String) -> Bytes {
  match name {
    "analytics" => build_demo_analytics_v2_bytes()
    "nested_orders" => build_demo_nested_orders_bytes()
    "ecommerce" => build_demo_ecommerce_bytes()
    "quant_ticks" => build_demo_quant_ticks_bytes()
    _ => build_demo_telemetry_bytes()
  }
}
