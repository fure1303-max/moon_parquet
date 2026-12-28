///|
fn codec_to_str(c : @compression.Codec) -> String {
  match c {
    @compression.Codec::Uncompressed => "UNCOMPRESSED"
    @compression.Codec::Snappy => "SNAPPY"
    @compression.Codec::Gzip => "GZIP"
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
  match col.physical_type {
    @format.PhysicalType::Boolean =>
      if raw.length() >= 1 {
        (raw[0] != b'\x00').to_string()
      } else {
        bytes_hex(raw)
      }
    @format.PhysicalType::Int32 =>
      if raw.length() == 4 {
        let u = raw[0].to_uint() |
          (raw[1].to_uint() << 8) |
          (raw[2].to_uint() << 16) |
          (raw[3].to_uint() << 24)
        u.reinterpret_as_int().to_string()
      } else {
        bytes_hex(raw)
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
        u.reinterpret_as_int64().to_string()
      } else {
        bytes_hex(raw)
      }
    @format.PhysicalType::Float =>
      if raw.length() == 4 {
        let u = raw[0].to_uint() |
          (raw[1].to_uint() << 8) |
          (raw[2].to_uint() << 16) |
          (raw[3].to_uint() << 24)
        Float::reinterpret_from_uint(u).to_string()
      } else {
        bytes_hex(raw)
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
        u.reinterpret_as_double().to_string()
      } else {
        bytes_hex(raw)
      }
    @format.PhysicalType::ByteArray =>
      if col.logical_type is Some(@format.LogicalType::String) ||
        col.converted_type is Some(@format.ConvertedType::Utf8) {
        @utf8.decode_lossy(raw[:])
      } else {
        bytes_hex(raw)
      }
    _ => bytes_hex(raw)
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
fn opt_str_json(v : String?) -> Json {
  match v {
    Some(s) => Json::string(s)
    None => Json::null()
  }
}

///|
/// Inspect Parquet footer metadata, schema tree, and row-group column chunk statistics
/// without decoding page payloads. Returns a JSON string.
#export_name("inspect_parquet_json")
pub fn inspect_parquet_json(bytes : Bytes) -> String {
  try {
    let (meta, schema) = @pq.read_metadata(bytes)
    let cols_json : Array[Json] = Array(capacity=schema.num_columns())
    for col in schema.columns {
      let c : Map[String, Json] = Map([])
      c["index"] = i32_json(col.column_index)
      c["name"] = Json::string(col.name)
      c["dotted_name"] = Json::string(col.dotted_name)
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
          None => cc["name"] = Json::string("col_" + c_idx.to_string())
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
    out["version"] = i32_json(meta.version)
    out["created_by"] = opt_str_json(meta.created_by)
    out["num_rows"] = i64_json(meta.num_rows)
    out["num_columns"] = i32_json(schema.num_columns())
    out["num_row_groups"] = i32_json(meta.row_groups.length())
    out["file_size"] = i32_json(bytes.length())
    out["total_uncompressed_size"] = i64_json(total_uncomp)
    out["total_compressed_size"] = i64_json(total_comp)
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
        Some(desc) =>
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
                desc.converted_type is Some(@format.ConvertedType::Utf8) {
                @pq.Value::String(s)
              } else {
                @pq.Value::Binary(parse_bytes_from_string(s))
              }
            @format.PhysicalType::FixedLenByteArray =>
              @pq.Value::FixedBinary(parse_bytes_from_string(s))
            _ => @pq.Value::String(s)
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
fn table_value_to_json(v : @pq.Value) -> Json {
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
/// Query a Parquet binary with JSON options (`columns`, `predicate`, `max_rows`).
/// Returns JSON containing `stats`, `columns`, `rows`, `csv`, `pretty_table`, and `describe`.
#export_name("query_parquet_json")
pub fn query_parquet_json(bytes : Bytes, query_json : String) -> String {
  try {
    let (_, schema) = @pq.read_metadata(bytes)
    let mut columns_opt : Array[String]? = None
    let mut pred_opt : @pq.Predicate? = None
    let mut max_rows_opt : Int32? = None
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
        }
        _ => ()
      }
    }
    let res = @pq.read_parquet_with_options(bytes, {
      columns: columns_opt,
      predicate: pred_opt,
      max_rows: max_rows_opt,
    })
    let stats_obj : Map[String, Json] = Map([])
    stats_obj["total_row_groups"] = i32_json(res.stats.total_row_groups)
    stats_obj["row_groups_scanned"] = i32_json(res.stats.row_groups_scanned)
    stats_obj["row_groups_pruned"] = i32_json(res.stats.row_groups_pruned)
    stats_obj["total_columns"] = i32_json(res.stats.total_columns)
    stats_obj["columns_projected"] = i32_json(res.stats.columns_projected)
    stats_obj["total_rows_in_file"] = i64_json(res.stats.total_rows_in_file)
    stats_obj["rows_returned"] = i32_json(res.stats.rows_returned)
    let rg_pruned_flags : Array[Json] = Array(
      capacity=res.metadata.row_groups.length(),
    )
    for rg in res.metadata.row_groups {
      let pruned = match pred_opt {
        Some(p) => @pq.can_prune_row_group(rg, res.schema, p)
        None => false
      }
      rg_pruned_flags.push(Json::boolean(pruned))
    }
    stats_obj["row_group_pruned_flags"] = Json::array(rg_pruned_flags)
    let cols_arr : Array[Json] = Array(capacity=res.table.num_columns())
    for col in res.table.columns {
      let c : Map[String, Json] = Map([])
      c["name"] = Json::string(col.name)
      c["type"] = Json::string(col.type_label())
      c["nullable"] = Json::boolean(col.nullable)
      cols_arr.push(Json::object(c))
    }
    let rows_arr : Array[Json] = Array(capacity=res.table.num_rows())
    for r in 0..<res.table.num_rows() {
      let row_obj : Map[String, Json] = Map([])
      for col in res.table.columns {
        row_obj[col.name] = table_value_to_json(col.data.value_at(r))
      }
      rows_arr.push(Json::object(row_obj))
    }
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["stats"] = Json::object(stats_obj)
    out["columns"] = Json::array(cols_arr)
    out["rows"] = Json::array(rows_arr)
    out["csv"] = Json::string(res.table.to_csv())
    out["pretty_table"] = Json::string(res.table.pretty_table(max_rows=50))
    out["describe"] = Json::string(res.table.describe())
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
/// Build and serialize a Parquet binary from a JSON specification containing
/// `schema`, `rows`, and optional writer config (`codec`, `encoding`, `row_group_size`, `data_page_v2`).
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
      codec: @compression.Codec::Snappy,
      encoding: @pq.ColumnEncoding::Auto,
      row_group_size: 60,
      data_page_v2: true,
    })
  } catch {
    _ => b""
  }
}

///|
/// Generate a built-in multi-row-group Parquet binary for interactive browser & CLI demos.
/// Supported dataset names: `"telemetry"`, `"ecommerce"`, `"quant_ticks"`.
#export_name("generate_demo_parquet")
pub fn generate_demo_parquet(name : String) -> Bytes {
  match name {
    "ecommerce" => build_demo_ecommerce_bytes()
    "quant_ticks" => build_demo_quant_ticks_bytes()
    _ => build_demo_telemetry_bytes()
  }
}
