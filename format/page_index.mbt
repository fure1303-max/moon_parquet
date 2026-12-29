///|
/// Sort order of page min/max values within a `ColumnIndex` (`BoundaryOrder` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) enum BoundaryOrder {
  Unordered
  Ascending
  Descending
}

///|
pub fn BoundaryOrder::to_thrift_id(self : BoundaryOrder) -> Int32 {
  match self {
    Unordered => 0
    Ascending => 1
    Descending => 2
  }
}

///|
pub fn BoundaryOrder::from_thrift_id(
  id : Int32,
) -> BoundaryOrder raise FormatError {
  match id {
    0 => Unordered
    1 => Ascending
    2 => Descending
    _ => raise InvalidEnum("BoundaryOrder", id)
  }
}

///|
/// Page-level statistics index for a column chunk (`ColumnIndex` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct ColumnIndex {
  null_pages : Array[Bool]
  min_values : Array[Bytes]
  max_values : Array[Bytes]
  boundary_order : BoundaryOrder
  null_counts : Array[Int64]?
}

///|
/// Location and row-range metadata of a single data page (`PageLocation` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct PageLocation {
  offset : Int64
  compressed_page_size : Int32
  first_row_index : Int64
}

///|
/// Page offset index for a column chunk (`OffsetIndex` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct OffsetIndex {
  page_locations : Array[PageLocation]
  unencoded_byte_array_data_bytes : Array[Int64]?
}

///|
/// Predicate evaluated against page-level min/max and null metadata in a `ColumnIndex`.
///
/// Bound values use the column's physical Parquet byte encoding:
/// - `Boolean`: 1 byte (`0x00` = false, non-zero = true)
/// - `Int32` / `Float`: 4-byte little-endian
/// - `Int64` / `Double`: 8-byte little-endian
/// - `ByteArray` / `FixedLenByteArray`: raw unsigned bytes (UTF-8 for `STRING`)
#derive(Eq, @debug.Debug)
pub(all) enum PagePredicate {
  Eq(Bytes)
  NotEq(Bytes)
  Lt(Bytes)
  LtEq(Bytes)
  Gt(Bytes)
  GtEq(Bytes)
  Between(Bytes, Bytes)
  In(Array[Bytes])
  IsNull
  IsNotNull
}

///|
/// Encode a Parquet `ColumnIndex` struct using Apache Thrift TCompactProtocol.
pub fn encode_column_index(index : ColumnIndex) -> Bytes {
  let w = @thrift.CompactWriter::new(capacity=128)
  // Field 1: required list<bool> null_pages
  w.write_field_header(@thrift.CompactType::List, 1)
  w.write_list_header(@thrift.CompactType::BoolTrue, index.null_pages.length())
  for is_null in index.null_pages {
    w.write_bool(is_null)
  }
  // Field 2: required list<binary> min_values
  w.write_field_header(@thrift.CompactType::List, 2)
  w.write_list_header(@thrift.CompactType::Binary, index.min_values.length())
  for v in index.min_values {
    w.write_bytes(v)
  }
  // Field 3: required list<binary> max_values
  w.write_field_header(@thrift.CompactType::List, 3)
  w.write_list_header(@thrift.CompactType::Binary, index.max_values.length())
  for v in index.max_values {
    w.write_bytes(v)
  }
  // Field 4: required BoundaryOrder boundary_order
  w.write_field_header(@thrift.CompactType::I32, 4)
  w.write_i32(index.boundary_order.to_thrift_id())
  // Field 5: optional list<i64> null_counts
  match index.null_counts {
    Some(counts) => {
      w.write_field_header(@thrift.CompactType::List, 5)
      w.write_list_header(@thrift.CompactType::I64, counts.length())
      for c in counts {
        w.write_i64(c)
      }
    }
    None => ()
  }
  w.write_struct_stop()
  w.to_bytes()
}

///|
fn read_checked_list_count(
  r : @thrift.CompactReader,
) -> Int32 raise FormatError {
  let (_, count) = read_list_hdr(r)
  if count < 0 || count > r.remaining() {
    raise FormatError::Thrift(
      "list length exceeds remaining input: " + count.to_string(),
    )
  }
  count
}

///|
/// Decode a Parquet `ColumnIndex` struct starting at byte `offset` in `data`.
///
/// Handles both TCompactProtocol `list<bool>` false encodings (`0x00` per Thrift spec
/// and `0x02` emitted by Arrow/C++/parquet-rs), and cleanly skips Parquet 2.10+
/// histogram fields (fields 6 and 7).
pub fn decode_column_index(
  data : Bytes,
  offset~ : Int32 = 0,
) -> ColumnIndex raise FormatError {
  if offset < 0 || offset >= data.length() {
    raise FormatError::Thrift("column index offset out of bounds")
  }
  let r = @thrift.CompactReader::new(data, offset~)
  let mut null_pages : Array[Bool]? = None
  let mut min_values : Array[Bytes]? = None
  let mut max_values : Array[Bytes]? = None
  let mut boundary_order : BoundaryOrder? = None
  let mut null_counts : Array[Int64]? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => {
            let count = read_checked_list_count(r)
            let list : Array[Bool] = Array(capacity=count)
            for _ in 0..<count {
              // In Thrift TCompactProtocol, `true` in a list is always `0x01`,
              // while `false` may be `0x00` (spec) or `0x02` (C++/Arrow/Rust CT_BOOLEAN_FALSE).
              list.push(read_byte_val(r) == b'\x01')
            }
            null_pages = Some(list)
          }
          2 => {
            let count = read_checked_list_count(r)
            let list : Array[Bytes] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_bytes_val(r))
            }
            min_values = Some(list)
          }
          3 => {
            let count = read_checked_list_count(r)
            let list : Array[Bytes] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_bytes_val(r))
            }
            max_values = Some(list)
          }
          4 =>
            boundary_order = Some(
              BoundaryOrder::from_thrift_id(read_i32_val(r)),
            )
          5 => {
            let count = read_checked_list_count(r)
            let list : Array[Int64] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_i64_val(r))
            }
            null_counts = Some(list)
          }
          // Fields 6 (repetition_level_histogram) and 7 (definition_level_histogram) skipped cleanly.
          _ => skip_field(r, typ)
        }
    }
  }
  let np = match null_pages {
    Some(v) => v
    None => raise MissingRequiredField("ColumnIndex.null_pages")
  }
  let mins = match min_values {
    Some(v) => v
    None => raise MissingRequiredField("ColumnIndex.min_values")
  }
  let maxs = match max_values {
    Some(v) => v
    None => raise MissingRequiredField("ColumnIndex.max_values")
  }
  let bo = match boundary_order {
    Some(v) => v
    None => raise MissingRequiredField("ColumnIndex.boundary_order")
  }
  let page_count = np.length()
  if mins.length() != page_count || maxs.length() != page_count {
    raise FormatError::Thrift(
      "ColumnIndex min_values/max_values length mismatch with null_pages",
    )
  }
  match null_counts {
    Some(nc) =>
      if nc.length() != page_count {
        raise FormatError::Thrift(
          "ColumnIndex null_counts length mismatch with null_pages",
        )
      }
    None => ()
  }
  {
    null_pages: np,
    min_values: mins,
    max_values: maxs,
    boundary_order: bo,
    null_counts,
  }
}

///|
fn read_page_location(
  r : @thrift.CompactReader,
) -> PageLocation raise FormatError {
  r.push_struct()
  let mut offset : Int64? = None
  let mut compressed_page_size : Int32? = None
  let mut first_row_index : Int64? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => offset = Some(read_i64_val(r))
          2 => compressed_page_size = Some(read_i32_val(r))
          3 => first_row_index = Some(read_i64_val(r))
          _ => skip_field(r, typ)
        }
    }
  }
  pop_reader_struct(r)
  let off = match offset {
    Some(v) => v
    None => raise MissingRequiredField("PageLocation.offset")
  }
  let cps = match compressed_page_size {
    Some(v) => v
    None => raise MissingRequiredField("PageLocation.compressed_page_size")
  }
  let fri = match first_row_index {
    Some(v) => v
    None => raise MissingRequiredField("PageLocation.first_row_index")
  }
  { offset: off, compressed_page_size: cps, first_row_index: fri, }
}

///|
fn write_page_location(w : @thrift.CompactWriter, loc : PageLocation) -> Unit {
  w.push_struct()
  w.write_field_header(@thrift.CompactType::I64, 1)
  w.write_i64(loc.offset)
  w.write_field_header(@thrift.CompactType::I32, 2)
  w.write_i32(loc.compressed_page_size)
  w.write_field_header(@thrift.CompactType::I64, 3)
  w.write_i64(loc.first_row_index)
  w.write_struct_stop()
  pop_writer_struct(w)
}

///|
/// Encode a Parquet `OffsetIndex` struct using Apache Thrift TCompactProtocol.
pub fn encode_offset_index(index : OffsetIndex) -> Bytes {
  let w = @thrift.CompactWriter::new(capacity=128)
  // Field 1: required list<PageLocation> page_locations
  w.write_field_header(@thrift.CompactType::List, 1)
  w.write_list_header(
    @thrift.CompactType::Struct,
    index.page_locations.length(),
  )
  for loc in index.page_locations {
    write_page_location(w, loc)
  }
  // Field 2: optional list<i64> unencoded_byte_array_data_bytes
  match index.unencoded_byte_array_data_bytes {
    Some(sizes) => {
      w.write_field_header(@thrift.CompactType::List, 2)
      w.write_list_header(@thrift.CompactType::I64, sizes.length())
      for s in sizes {
        w.write_i64(s)
      }
    }
    None => ()
  }
  w.write_struct_stop()
  w.to_bytes()
}

///|
/// Decode a Parquet `OffsetIndex` struct starting at byte `offset` in `data`.
pub fn decode_offset_index(
  data : Bytes,
  offset~ : Int32 = 0,
) -> OffsetIndex raise FormatError {
  if offset < 0 || offset >= data.length() {
    raise FormatError::Thrift("offset index offset out of bounds")
  }
  let r = @thrift.CompactReader::new(data, offset~)
  let mut page_locations : Array[PageLocation]? = None
  let mut unencoded_byte_array_data_bytes : Array[Int64]? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => {
            let count = read_checked_list_count(r)
            let list : Array[PageLocation] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_page_location(r))
            }
            page_locations = Some(list)
          }
          2 => {
            let count = read_checked_list_count(r)
            let list : Array[Int64] = Array(capacity=count)
            for _ in 0..<count {
              list.push(read_i64_val(r))
            }
            unencoded_byte_array_data_bytes = Some(list)
          }
          _ => skip_field(r, typ)
        }
    }
  }
  let locs = match page_locations {
    Some(v) => v
    None => raise MissingRequiredField("OffsetIndex.page_locations")
  }
  match unencoded_byte_array_data_bytes {
    Some(sizes) =>
      if sizes.length() != locs.length() {
        raise FormatError::Thrift(
          "OffsetIndex unencoded_byte_array_data_bytes length mismatch with page_locations",
        )
      }
    None => ()
  }
  { page_locations: locs, unencoded_byte_array_data_bytes, }
}

///|
fn read_i32_le_bytes(b : Bytes) -> Int32? {
  if b.length() != 4 {
    return None
  }
  let u = b[0].to_uint() |
    (b[1].to_uint() << 8) |
    (b[2].to_uint() << 16) |
    (b[3].to_uint() << 24)
  Some(u.reinterpret_as_int())
}

///|
fn read_i64_le_bytes(b : Bytes) -> Int64? {
  if b.length() != 8 {
    return None
  }
  let u = b[0].to_uint64() |
    (b[1].to_uint64() << 8) |
    (b[2].to_uint64() << 16) |
    (b[3].to_uint64() << 24) |
    (b[4].to_uint64() << 32) |
    (b[5].to_uint64() << 40) |
    (b[6].to_uint64() << 48) |
    (b[7].to_uint64() << 56)
  Some(u.reinterpret_as_int64())
}

///|
fn read_f32_le_bytes(b : Bytes) -> Float? {
  if b.length() != 4 {
    return None
  }
  let u = b[0].to_uint() |
    (b[1].to_uint() << 8) |
    (b[2].to_uint() << 16) |
    (b[3].to_uint() << 24)
  Some(Float::reinterpret_from_uint(u))
}

///|
fn read_f64_le_bytes(b : Bytes) -> Double? {
  if b.length() != 8 {
    return None
  }
  let u = b[0].to_uint64() |
    (b[1].to_uint64() << 8) |
    (b[2].to_uint64() << 16) |
    (b[3].to_uint64() << 24) |
    (b[4].to_uint64() << 32) |
    (b[5].to_uint64() << 40) |
    (b[6].to_uint64() << 48) |
    (b[7].to_uint64() << 56)
  Some(u.reinterpret_as_double())
}

///|
fn compare_bytes_unsigned(a : Bytes, b : Bytes) -> Int32 {
  let len_a = a.length()
  let len_b = b.length()
  let min_len = if len_a < len_b { len_a } else { len_b }
  for i in 0..<min_len {
    let ba = a[i].to_int()
    let bb = b[i].to_int()
    if ba < bb {
      return -1
    }
    if ba > bb {
      return 1
    }
  }
  if len_a < len_b {
    -1
  } else if len_a > len_b {
    1
  } else {
    0
  }
}

///|
/// Compare two physical Parquet values according to `physical_type`.
/// Returns `Some(-1 | 0 | 1)` when comparable, or `None` if uncomparable
/// (e.g., `NaN`, `Int96`, or malformed byte lengths), in which case callers
/// must conservatively retain the page.
fn compare_physical_values(
  physical_type : PhysicalType,
  a : Bytes,
  b : Bytes,
) -> Int32? {
  match physical_type {
    Boolean => {
      if a.length() < 1 || b.length() < 1 {
        return None
      }
      let va = if a[0] != b'\x00' { 1 } else { 0 }
      let vb = if b[0] != b'\x00' { 1 } else { 0 }
      Some(if va < vb { -1 } else if va > vb { 1 } else { 0 })
    }
    Int32 =>
      match (read_i32_le_bytes(a), read_i32_le_bytes(b)) {
        (Some(va), Some(vb)) =>
          Some(if va < vb { -1 } else if va > vb { 1 } else { 0 })
        _ => None
      }
    Int64 =>
      match (read_i64_le_bytes(a), read_i64_le_bytes(b)) {
        (Some(va), Some(vb)) =>
          Some(if va < vb { -1 } else if va > vb { 1 } else { 0 })
        _ => None
      }
    Float =>
      match (read_f32_le_bytes(a), read_f32_le_bytes(b)) {
        (Some(va), Some(vb)) =>
          if va.is_nan() || vb.is_nan() {
            None
          } else {
            Some(if va < vb { -1 } else if va > vb { 1 } else { 0 })
          }
        _ => None
      }
    Double =>
      match (read_f64_le_bytes(a), read_f64_le_bytes(b)) {
        (Some(va), Some(vb)) =>
          if va.is_nan() || vb.is_nan() {
            None
          } else {
            Some(if va < vb { -1 } else if va > vb { 1 } else { 0 })
          }
        _ => None
      }
    ByteArray | FixedLenByteArray => Some(compare_bytes_unsigned(a, b))
    Int96 => None
  }
}

///|
fn page_can_match_eq(
  physical_type : PhysicalType,
  page_min : Bytes,
  page_max : Bytes,
  target : Bytes,
) -> Bool {
  match compare_physical_values(physical_type, target, page_min) {
    Some(-1) => return false
    _ => ()
  }
  match compare_physical_values(physical_type, target, page_max) {
    Some(1) => return false
    _ => ()
  }
  true
}

///|
/// Return the 0-based page indices in `index` that may contain rows matching `predicate`.
///
/// Pages that provably cannot match `predicate` are excluded so readers can skip them
/// via the corresponding `OffsetIndex`. Uncomparable bounds (e.g., `NaN`, `Int96`, or
/// malformed min/max bytes) are conservatively kept so false negatives never occur.
pub fn prune_pages_by_column_index(
  index : ColumnIndex,
  physical_type : PhysicalType,
  predicate : PagePredicate,
) -> Array[Int32] {
  let num_pages = index.null_pages.length()
  let surviving : Array[Int32] = []
  if num_pages == 0 {
    return surviving
  }
  // Fast empty-range / empty-set checks
  match predicate {
    Between(lo, hi) =>
      if compare_physical_values(physical_type, lo, hi) is Some(1) {
        return surviving
      }
    In(values) => if values.is_empty() { return surviving }
    _ => ()
  }
  for i in 0..<num_pages {
    let is_null_page = index.null_pages[i]
    let keep = match predicate {
      IsNull =>
        if is_null_page {
          true
        } else {
          match index.null_counts {
            Some(counts) =>
              if i < counts.length() {
                counts[i] > 0L
              } else {
                true
              }
            None => true
          }
        }
      IsNotNull => !is_null_page
      _ =>
        if is_null_page {
          false
        } else if i >= index.min_values.length() ||
          i >= index.max_values.length() {
          true
        } else {
          let pmin = index.min_values[i]
          let pmax = index.max_values[i]
          match predicate {
            Eq(v) => page_can_match_eq(physical_type, pmin, pmax, v)
            NotEq(v) =>
              !(compare_physical_values(physical_type, pmin, v) is Some(0) &&
              compare_physical_values(physical_type, pmax, v) is Some(0))
            Lt(v) =>
              match compare_physical_values(physical_type, pmin, v) {
                Some(0) | Some(1) => false
                _ => true
              }
            LtEq(v) =>
              match compare_physical_values(physical_type, pmin, v) {
                Some(1) => false
                _ => true
              }
            Gt(v) =>
              match compare_physical_values(physical_type, pmax, v) {
                Some(0) | Some(-1) => false
                _ => true
              }
            GtEq(v) =>
              match compare_physical_values(physical_type, pmax, v) {
                Some(-1) => false
                _ => true
              }
            Between(lo, hi) => {
              let above_lo = match
                compare_physical_values(physical_type, pmax, lo) {
                Some(-1) => false
                _ => true
              }
              let below_hi = match
                compare_physical_values(physical_type, pmin, hi) {
                Some(1) => false
                _ => true
              }
              above_lo && below_hi
            }
            In(values) => {
              let mut any_hit = false
              for v in values {
                if page_can_match_eq(physical_type, pmin, pmax, v) {
                  any_hit = true
                  break
                }
              }
              any_hit
            }
            IsNull | IsNotNull => true
          }
        }
    }
    if keep {
      surviving.push(i)
    }
  }
  surviving
}
