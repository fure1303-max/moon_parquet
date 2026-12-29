///|
/// Columnar filter predicate supporting both exact row evaluation and
/// row-group statistics pushdown pruning.
#derive(Eq, @debug.Debug)
pub(all) enum Predicate {
  Eq(String, Value)
  NotEq(String, Value)
  Lt(String, Value)
  Lte(String, Value)
  Gt(String, Value)
  Gte(String, Value)
  Between(String, Value, Value)
  In(String, Array[Value])
  IsNull(String)
  IsNotNull(String)
  And(Predicate, Predicate)
  Or(Predicate, Predicate)
  Not(Predicate)
}

///|
fn compare_bytes_unsigned(a : Bytes, b : Bytes) -> Int32 {
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  for i in 0..<n {
    let ba = a[i].to_int()
    let bb = b[i].to_int()
    if ba < bb {
      return -1
    }
    if ba > bb {
      return 1
    }
  }
  if a.length() < b.length() {
    -1
  } else if a.length() > b.length() {
    1
  } else {
    0
  }
}

///|
fn compare_doubles(a : Double, b : Double) -> Int32? {
  if a != a || b != b {
    return None
  }
  if a < b {
    Some(-1)
  } else if a > b {
    Some(1)
  } else {
    Some(0)
  }
}

///|
fn compare_i64(a : Int64, b : Int64) -> Int32 {
  if a < b {
    -1
  } else if a > b {
    1
  } else {
    0
  }
}

///|
/// Compare two `Value` scalars using Parquet's logical ordering.
/// Returns `None` if either value is `Null`, `NaN`, or types are incompatible.
fn compare_values(a : Value, b : Value) -> Int32? {
  match (a, b) {
    (Null, _) | (_, Null) => None
    (Bool(x), Bool(y)) =>
      if x == y {
        Some(0)
      } else if !x && y {
        Some(-1)
      } else {
        Some(1)
      }
    (Int32(x), Int32(y)) => Some(compare_i64(x.to_int64(), y.to_int64()))
    (Int64(x), Int64(y)) => Some(compare_i64(x, y))
    (Int32(x), Int64(y)) => Some(compare_i64(x.to_int64(), y))
    (Int64(x), Int32(y)) => Some(compare_i64(x, y.to_int64()))
    (Float(x), Float(y)) => compare_doubles(x.to_double(), y.to_double())
    (Double(x), Double(y)) => compare_doubles(x, y)
    (Float(x), Double(y)) => compare_doubles(x.to_double(), y)
    (Double(x), Float(y)) => compare_doubles(x, y.to_double())
    (Int32(x), Double(y)) => compare_doubles(x.to_double(), y)
    (Double(x), Int32(y)) => compare_doubles(x, y.to_double())
    (Int32(x), Float(y)) => compare_doubles(x.to_double(), y.to_double())
    (Float(x), Int32(y)) => compare_doubles(x.to_double(), y.to_double())
    (Int64(x), Double(y)) => compare_doubles(x.to_double(), y)
    (Double(x), Int64(y)) => compare_doubles(x, y.to_double())
    (Int64(x), Float(y)) => compare_doubles(x.to_double(), y.to_double())
    (Float(x), Int64(y)) => compare_doubles(x.to_double(), y.to_double())
    (String(x), String(y)) =>
      Some(compare_bytes_unsigned(@utf8.encode(x[:]), @utf8.encode(y[:])))
    (Binary(x), Binary(y))
    | (FixedBinary(x), FixedBinary(y))
    | (Binary(x), FixedBinary(y))
    | (FixedBinary(x), Binary(y)) => Some(compare_bytes_unsigned(x, y))
    (String(x), Binary(y)) =>
      Some(compare_bytes_unsigned(@utf8.encode(x[:]), y))
    (Binary(x), String(y)) =>
      Some(compare_bytes_unsigned(x, @utf8.encode(y[:])))
    _ => None
  }
}

///|
/// Collect all unique column names referenced by `pred`.
fn collect_predicate_columns(pred : Predicate, out : Array[String]) -> Unit {
  fn push_unique(arr : Array[String], name : String) -> Unit {
    for existing in arr {
      if existing == name {
        return
      }
    }
    arr.push(name)
  }

  match pred {
    Eq(c, _)
    | NotEq(c, _)
    | Lt(c, _)
    | Lte(c, _)
    | Gt(c, _)
    | Gte(c, _)
    | Between(c, _, _)
    | In(c, _)
    | IsNull(c)
    | IsNotNull(c) => push_unique(out, c)
    And(a, b) | Or(a, b) => {
      collect_predicate_columns(a, out)
      collect_predicate_columns(b, out)
    }
    Not(inner) => collect_predicate_columns(inner, out)
  }
}

///|
/// Evaluate a `Predicate` against row `row_idx` of `table`.
pub fn eval_predicate(table : Table, row_idx : Int32, pred : Predicate) -> Bool {
  match pred {
    Eq(col_name, target) =>
      match table.column(col_name) {
        Some(col) => {
          let cell = col.data.value_at(row_idx)
          match compare_values(cell, target) {
            Some(0) => true
            _ => false
          }
        }
        None => false
      }
    NotEq(col_name, target) =>
      match table.column(col_name) {
        Some(col) => {
          let cell = col.data.value_at(row_idx)
          match compare_values(cell, target) {
            Some(c) => c != 0
            None => false
          }
        }
        None => false
      }
    Lt(col_name, target) =>
      match table.column(col_name) {
        Some(col) =>
          match compare_values(col.data.value_at(row_idx), target) {
            Some(c) => c < 0
            None => false
          }
        None => false
      }
    Lte(col_name, target) =>
      match table.column(col_name) {
        Some(col) =>
          match compare_values(col.data.value_at(row_idx), target) {
            Some(c) => c <= 0
            None => false
          }
        None => false
      }
    Gt(col_name, target) =>
      match table.column(col_name) {
        Some(col) =>
          match compare_values(col.data.value_at(row_idx), target) {
            Some(c) => c > 0
            None => false
          }
        None => false
      }
    Gte(col_name, target) =>
      match table.column(col_name) {
        Some(col) =>
          match compare_values(col.data.value_at(row_idx), target) {
            Some(c) => c >= 0
            None => false
          }
        None => false
      }
    Between(col_name, lo, hi) =>
      match table.column(col_name) {
        Some(col) => {
          let cell = col.data.value_at(row_idx)
          match (compare_values(cell, lo), compare_values(cell, hi)) {
            (Some(c1), Some(c2)) => c1 >= 0 && c2 <= 0
            _ => false
          }
        }
        None => false
      }
    In(col_name, vals) =>
      match table.column(col_name) {
        Some(col) => {
          let cell = col.data.value_at(row_idx)
          for v in vals {
            if compare_values(cell, v) is Some(0) {
              return true
            }
          }
          false
        }
        None => false
      }
    IsNull(col_name) =>
      match table.column(col_name) {
        Some(col) => col.data.value_at(row_idx) is Null
        None => false
      }
    IsNotNull(col_name) =>
      match table.column(col_name) {
        Some(col) => !(col.data.value_at(row_idx) is Null)
        None => false
      }
    And(a, b) =>
      eval_predicate(table, row_idx, a) && eval_predicate(table, row_idx, b)
    Or(a, b) =>
      eval_predicate(table, row_idx, a) || eval_predicate(table, row_idx, b)
    Not(inner) => !eval_predicate(table, row_idx, inner)
  }
}

///|
fn is_unsigned_int_logical(col : @format.ColumnDescriptor) -> Bool {
  match col.logical_type {
    Some(@format.LogicalType::Integer(is_signed=false, ..)) => return true
    _ => ()
  }
  match col.converted_type {
    Some(@format.ConvertedType::Uint8)
    | Some(@format.ConvertedType::Uint16)
    | Some(@format.ConvertedType::Uint32)
    | Some(@format.ConvertedType::Uint64) => true
    _ => false
  }
}

///|
fn is_utf8_column(col : @format.ColumnDescriptor) -> Bool {
  col.logical_type is Some(@format.LogicalType::String) ||
  col.converted_type is Some(@format.ConvertedType::Utf8)
}

///|
fn read_stat_u32_le(b : Bytes) -> UInt32 {
  b[0].to_uint() |
  (b[1].to_uint() << 8) |
  (b[2].to_uint() << 16) |
  (b[3].to_uint() << 24)
}

///|
fn read_stat_u64_le(b : Bytes) -> UInt64 {
  b[0].to_uint64() |
  (b[1].to_uint64() << 8) |
  (b[2].to_uint64() << 16) |
  (b[3].to_uint64() << 24) |
  (b[4].to_uint64() << 32) |
  (b[5].to_uint64() << 40) |
  (b[6].to_uint64() << 48) |
  (b[7].to_uint64() << 56)
}

///|
fn decode_stat_value(col : @format.ColumnDescriptor, raw : Bytes) -> Value? {
  if is_unsigned_int_logical(col) {
    return None
  }
  match col.physical_type {
    @format.PhysicalType::Boolean =>
      if raw.length() >= 1 {
        Some(Bool(raw[0] != b'\x00'))
      } else {
        None
      }
    @format.PhysicalType::Int32 =>
      if raw.length() == 4 {
        Some(Int32(read_stat_u32_le(raw).reinterpret_as_int()))
      } else {
        None
      }
    @format.PhysicalType::Int64 =>
      if raw.length() == 8 {
        Some(Int64(read_stat_u64_le(raw).reinterpret_as_int64()))
      } else {
        None
      }
    @format.PhysicalType::Float =>
      if raw.length() == 4 {
        let f = Float::reinterpret_from_uint(read_stat_u32_le(raw))
        if f != f {
          None
        } else {
          Some(Float(f))
        }
      } else {
        None
      }
    @format.PhysicalType::Double =>
      if raw.length() == 8 {
        let d = read_stat_u64_le(raw).reinterpret_as_double()
        if d != d {
          None
        } else {
          Some(Double(d))
        }
      } else {
        None
      }
    @format.PhysicalType::ByteArray =>
      if is_utf8_column(col) {
        Some(String(@utf8.decode_lossy(raw[:])))
      } else {
        Some(Binary(raw))
      }
    @format.PhysicalType::FixedLenByteArray => Some(FixedBinary(raw))
    @format.PhysicalType::Int96 => None
  }
}

///|
fn extract_col_stats(
  rg : @format.RowGroup,
  schema : @format.SchemaDescriptor,
  col_name : String,
) -> (@format.ColumnDescriptor, @format.Statistics, Value?, Value?)? {
  let col_idx = match schema.find_column(col_name) {
    Some(i) => i
    None => return None
  }
  if col_idx < 0 || col_idx >= rg.columns.length() {
    return None
  }
  let col_desc = schema.column(col_idx)
  let meta = match rg.columns[col_idx].meta_data {
    Some(m) => m
    None => return None
  }
  let stats = match meta.statistics {
    Some(s) => s
    None => return None
  }
  let can_fallback_legacy = match col_desc.physical_type {
    @format.PhysicalType::Boolean
    | @format.PhysicalType::Int32
    | @format.PhysicalType::Int64
    | @format.PhysicalType::Float
    | @format.PhysicalType::Double => true
    _ => false
  }
  let min_raw = match stats.min_value {
    Some(b) => Some(b)
    None => if can_fallback_legacy { stats.min } else { None }
  }
  let max_raw = match stats.max_value {
    Some(b) => Some(b)
    None => if can_fallback_legacy { stats.max } else { None }
  }
  let min_val = match min_raw {
    Some(b) => decode_stat_value(col_desc, b)
    None => None
  }
  let max_val = match max_raw {
    Some(b) => decode_stat_value(col_desc, b)
    None => None
  }
  Some((col_desc, stats, min_val, max_val))
}

///|
fn row_group_is_all_null(
  rg : @format.RowGroup,
  stats : @format.Statistics,
) -> Bool {
  match stats.null_count {
    Some(nc) => nc >= rg.num_rows
    None => false
  }
}

///|
fn row_group_has_no_nulls(
  col : @format.ColumnDescriptor,
  stats : @format.Statistics,
) -> Bool {
  col.repetition_type is @format.FieldRepetitionType::Required ||
  stats.null_count is Some(0L)
}

///|
/// Return `true` iff row-group statistics mathematically guarantee that NO row
/// in `rg` can satisfy `pred` (safe to skip decoding the entire row group).
///
/// Always conservative when statistics are missing or ambiguous (never false-prunes).
pub fn can_prune_row_group(
  rg : @format.RowGroup,
  schema : @format.SchemaDescriptor,
  pred : Predicate,
) -> Bool {
  if rg.num_rows <= 0L {
    return true
  }
  match pred {
    And(a, b) =>
      can_prune_row_group(rg, schema, a) || can_prune_row_group(rg, schema, b)
    Or(a, b) =>
      can_prune_row_group(rg, schema, a) && can_prune_row_group(rg, schema, b)
    Not(inner) =>
      match inner {
        Not(p) => can_prune_row_group(rg, schema, p)
        And(a, b) => can_prune_row_group(rg, schema, Or(Not(a), Not(b)))
        Or(a, b) => can_prune_row_group(rg, schema, And(Not(a), Not(b)))
        IsNull(c) => can_prune_row_group(rg, schema, IsNotNull(c))
        IsNotNull(c) => can_prune_row_group(rg, schema, IsNull(c))
        Eq(c, v) =>
          match extract_col_stats(rg, schema, c) {
            Some((desc, stats, Some(mn), Some(mx))) =>
              row_group_has_no_nulls(desc, stats) &&
              compare_values(mn, v) is Some(0) &&
              compare_values(mx, v) is Some(0)
            _ => false
          }
        Gt(c, v) =>
          match extract_col_stats(rg, schema, c) {
            Some((desc, stats, Some(mn), _)) =>
              row_group_has_no_nulls(desc, stats) &&
              (match compare_values(mn, v) {
                Some(cmp) => cmp > 0
                None => false
              })
            _ => false
          }
        Gte(c, v) =>
          match extract_col_stats(rg, schema, c) {
            Some((desc, stats, Some(mn), _)) =>
              row_group_has_no_nulls(desc, stats) &&
              (match compare_values(mn, v) {
                Some(cmp) => cmp >= 0
                None => false
              })
            _ => false
          }
        Lt(c, v) =>
          match extract_col_stats(rg, schema, c) {
            Some((desc, stats, _, Some(mx))) =>
              row_group_has_no_nulls(desc, stats) &&
              (match compare_values(mx, v) {
                Some(cmp) => cmp < 0
                None => false
              })
            _ => false
          }
        Lte(c, v) =>
          match extract_col_stats(rg, schema, c) {
            Some((desc, stats, _, Some(mx))) =>
              row_group_has_no_nulls(desc, stats) &&
              (match compare_values(mx, v) {
                Some(cmp) => cmp <= 0
                None => false
              })
            _ => false
          }
        _ => false
      }
    IsNull(c) =>
      match extract_col_stats(rg, schema, c) {
        Some((desc, stats, _, _)) => row_group_has_no_nulls(desc, stats)
        None =>
          match schema.find_column(c) {
            Some(idx) =>
              schema.column(idx).repetition_type
              is @format.FieldRepetitionType::Required
            None => false
          }
      }
    IsNotNull(c) =>
      match extract_col_stats(rg, schema, c) {
        Some((_, stats, _, _)) => row_group_is_all_null(rg, stats)
        None => false
      }
    Eq(c, v) => {
      if v is Null {
        return true
      }
      match extract_col_stats(rg, schema, c) {
        Some((_, stats, min_v, max_v)) => {
          if row_group_is_all_null(rg, stats) {
            return true
          }
          match min_v {
            Some(mn) =>
              if compare_values(v, mn) is Some(cmp) && cmp < 0 {
                return true
              }
            None => ()
          }
          match max_v {
            Some(mx) =>
              if compare_values(v, mx) is Some(cmp) && cmp > 0 {
                return true
              }
            None => ()
          }
          false
        }
        None => false
      }
    }
    NotEq(c, v) => {
      if v is Null {
        return true
      }
      match extract_col_stats(rg, schema, c) {
        Some((_, stats, min_v, max_v)) => {
          if row_group_is_all_null(rg, stats) {
            return true
          }
          match (min_v, max_v) {
            (Some(mn), Some(mx)) =>
              compare_values(mn, v) is Some(0) &&
              compare_values(mx, v) is Some(0)
            _ => false
          }
        }
        None => false
      }
    }
    Lt(c, v) => {
      if v is Null {
        return true
      }
      match extract_col_stats(rg, schema, c) {
        Some((_, stats, min_v, _)) => {
          if row_group_is_all_null(rg, stats) {
            return true
          }
          match min_v {
            Some(mn) =>
              match compare_values(mn, v) {
                Some(cmp) => cmp >= 0
                None => false
              }
            None => false
          }
        }
        None => false
      }
    }
    Lte(c, v) => {
      if v is Null {
        return true
      }
      match extract_col_stats(rg, schema, c) {
        Some((_, stats, min_v, _)) => {
          if row_group_is_all_null(rg, stats) {
            return true
          }
          match min_v {
            Some(mn) =>
              match compare_values(mn, v) {
                Some(cmp) => cmp > 0
                None => false
              }
            None => false
          }
        }
        None => false
      }
    }
    Gt(c, v) => {
      if v is Null {
        return true
      }
      match extract_col_stats(rg, schema, c) {
        Some((_, stats, _, max_v)) => {
          if row_group_is_all_null(rg, stats) {
            return true
          }
          match max_v {
            Some(mx) =>
              match compare_values(mx, v) {
                Some(cmp) => cmp <= 0
                None => false
              }
            None => false
          }
        }
        None => false
      }
    }
    Gte(c, v) => {
      if v is Null {
        return true
      }
      match extract_col_stats(rg, schema, c) {
        Some((_, stats, _, max_v)) => {
          if row_group_is_all_null(rg, stats) {
            return true
          }
          match max_v {
            Some(mx) =>
              match compare_values(mx, v) {
                Some(cmp) => cmp < 0
                None => false
              }
            None => false
          }
        }
        None => false
      }
    }
    Between(c, lo, hi) => {
      if lo is Null || hi is Null {
        return true
      }
      if compare_values(lo, hi) is Some(cmp) && cmp > 0 {
        return true
      }
      match extract_col_stats(rg, schema, c) {
        Some((_, stats, min_v, max_v)) => {
          if row_group_is_all_null(rg, stats) {
            return true
          }
          match max_v {
            Some(mx) =>
              if compare_values(mx, lo) is Some(cmp) && cmp < 0 {
                return true
              }
            None => ()
          }
          match min_v {
            Some(mn) =>
              if compare_values(mn, hi) is Some(cmp) && cmp > 0 {
                return true
              }
            None => ()
          }
          false
        }
        None => false
      }
    }
    In(c, vals) => {
      if vals.length() == 0 {
        return true
      }
      for v in vals {
        if !can_prune_row_group(rg, schema, Eq(c, v)) {
          return false
        }
      }
      true
    }
  }
}

///|
fn bloom_filter_might_contain(
  bf : @format.SplitBlockBloomFilter,
  desc : @format.ColumnDescriptor,
  v : Value,
) -> Bool {
  match (desc.physical_type, v) {
    (@format.PhysicalType::Int32, Int32(n)) => bf.check_int32(n)
    (@format.PhysicalType::Int32, Int64(n)) =>
      if n >= -2147483648L && n <= 2147483647L {
        bf.check_int32(n.to_int())
      } else {
        false
      }
    (@format.PhysicalType::Int64, Int64(n)) => bf.check_int64(n)
    (@format.PhysicalType::Int64, Int32(n)) => bf.check_int64(n.to_int64())
    (@format.PhysicalType::Float, Float(f)) =>
      if f != f {
        true
      } else if f == Float::from_double(0.0) {
        bf.check_float(Float::from_double(0.0)) ||
        bf.check_float(Float::from_double(-0.0))
      } else {
        bf.check_float(f)
      }
    (@format.PhysicalType::Double, Double(d)) =>
      if d != d {
        true
      } else if d == 0.0 {
        bf.check_double(0.0) || bf.check_double(-0.0)
      } else {
        bf.check_double(d)
      }
    (@format.PhysicalType::Double, Float(f)) => {
      let d = f.to_double()
      if d != d {
        true
      } else if d == 0.0 {
        bf.check_double(0.0) || bf.check_double(-0.0)
      } else {
        bf.check_double(d)
      }
    }
    (@format.PhysicalType::ByteArray, String(s)) => bf.check_string(s)
    (@format.PhysicalType::ByteArray, Binary(b))
    | (@format.PhysicalType::ByteArray, FixedBinary(b)) => bf.check_bytes(b)
    (@format.PhysicalType::FixedLenByteArray, Binary(b))
    | (@format.PhysicalType::FixedLenByteArray, FixedBinary(b)) =>
      bf.check_bytes(b)
    (@format.PhysicalType::FixedLenByteArray, String(s)) => bf.check_string(s)
    _ => true
  }
}

///|
fn bloom_prunes_eq(
  file_bytes : Bytes,
  rg : @format.RowGroup,
  schema : @format.SchemaDescriptor,
  col_name : String,
  target : Value,
) -> Bool {
  if target is Null {
    return true
  }
  let col_idx = match schema.find_column(col_name) {
    Some(i) => i
    None => return false
  }
  if col_idx < 0 || col_idx >= rg.columns.length() {
    return false
  }
  let desc = schema.column(col_idx)
  let meta = match rg.columns[col_idx].meta_data {
    Some(m) => m
    None => return false
  }
  let bf_off_i64 = match meta.bloom_filter_offset {
    Some(off) if off >= 0L => off
    _ => return false
  }
  let bf_off = bf_off_i64.to_int()
  if bf_off < 0 || bf_off >= file_bytes.length() {
    return false
  }
  let (_, bf) = @format.decode_bloom_filter(file_bytes, offset=bf_off) catch {
    _ => return false
  }
  !bloom_filter_might_contain(bf, desc, target)
}

///|
/// Return `true` iff a Split-Block Bloom Filter attached to column chunk(s) in
/// `rg` proves that NO row in `rg` can satisfy `pred` (`Eq`, `In`, `And`, `Or`).
///
/// Always conservative when Bloom filters are absent or unreadable (0% false negatives).
pub fn can_prune_row_group_with_bloom(
  file_bytes : Bytes,
  rg : @format.RowGroup,
  schema : @format.SchemaDescriptor,
  pred : Predicate,
) -> Bool {
  if rg.num_rows <= 0L {
    return false
  }
  match pred {
    And(a, b) =>
      can_prune_row_group_with_bloom(file_bytes, rg, schema, a) ||
      can_prune_row_group_with_bloom(file_bytes, rg, schema, b)
    Or(a, b) => {
      let prune_a = can_prune_row_group(rg, schema, a) ||
        can_prune_row_group_with_bloom(file_bytes, rg, schema, a)
      let prune_b = can_prune_row_group(rg, schema, b) ||
        can_prune_row_group_with_bloom(file_bytes, rg, schema, b)
      prune_a && prune_b
    }
    Eq(c, v) => bloom_prunes_eq(file_bytes, rg, schema, c, v)
    In(c, vals) => {
      if vals.length() == 0 {
        return false
      }
      let mut any_bloom_used = false
      for v in vals {
        if can_prune_row_group(rg, schema, Eq(c, v)) {
          continue
        }
        if bloom_prunes_eq(file_bytes, rg, schema, c, v) {
          any_bloom_used = true
          continue
        }
        return false
      }
      any_bloom_used
    }
    _ => false
  }
}

///|
fn value_to_physical_bytes(
  desc : @format.ColumnDescriptor,
  v : Value,
) -> Bytes? {
  if is_unsigned_int_logical(desc) {
    return None
  }
  match (desc.physical_type, v) {
    (@format.PhysicalType::Boolean, Bool(b)) =>
      Some(if b { b"\x01" } else { b"\x00" })
    (@format.PhysicalType::Int32, Int32(n)) =>
      Some(encode_u32_le_bytes(n.reinterpret_as_uint()))
    (@format.PhysicalType::Int32, Int64(n)) =>
      if n >= -2147483648L && n <= 2147483647L {
        Some(encode_u32_le_bytes(n.to_int().reinterpret_as_uint()))
      } else {
        None
      }
    (@format.PhysicalType::Int64, Int64(n)) =>
      Some(encode_u64_le_bytes(n.reinterpret_as_uint64()))
    (@format.PhysicalType::Int64, Int32(n)) =>
      Some(encode_u64_le_bytes(n.to_int64().reinterpret_as_uint64()))
    (@format.PhysicalType::Float, Float(f)) =>
      if f != f {
        None
      } else {
        Some(encode_u32_le_bytes(f.reinterpret_as_uint()))
      }
    (@format.PhysicalType::Float, Double(d)) =>
      if d != d {
        None
      } else {
        let f = Float::from_double(d)
        if f.to_double() == d {
          Some(encode_u32_le_bytes(f.reinterpret_as_uint()))
        } else {
          None
        }
      }
    (@format.PhysicalType::Double, Double(d)) =>
      if d != d {
        None
      } else {
        Some(encode_u64_le_bytes(d.reinterpret_as_uint64()))
      }
    (@format.PhysicalType::Double, Float(f)) => {
      let d = f.to_double()
      if d != d {
        None
      } else {
        Some(encode_u64_le_bytes(d.reinterpret_as_uint64()))
      }
    }
    (@format.PhysicalType::Double, Int32(n)) =>
      Some(encode_u64_le_bytes(n.to_double().reinterpret_as_uint64()))
    (@format.PhysicalType::ByteArray, String(s)) => Some(@utf8.encode(s[:]))
    (@format.PhysicalType::ByteArray, Binary(b))
    | (@format.PhysicalType::ByteArray, FixedBinary(b)) => Some(b)
    (@format.PhysicalType::FixedLenByteArray, Binary(b))
    | (@format.PhysicalType::FixedLenByteArray, FixedBinary(b)) => Some(b)
    (@format.PhysicalType::FixedLenByteArray, String(s)) =>
      Some(@utf8.encode(s[:]))
    _ => None
  }
}

///|
fn merge_row_ranges(ranges : Array[(Int32, Int32)]) -> Array[(Int32, Int32)] {
  if ranges.length() <= 1 {
    return ranges
  }
  let sorted = ranges.copy()
  // Insertion sort (small page counts per RG)
  for i in 1..<sorted.length() {
    let key = sorted[i]
    let mut j = i - 1
    while j >= 0 && sorted[j].0 > key.0 {
      sorted[j + 1] = sorted[j]
      j -= 1
    }
    sorted[j + 1] = key
  }
  let merged : Array[(Int32, Int32)] = []
  for r in sorted {
    if r.1 <= r.0 {
      continue
    }
    if merged.length() == 0 {
      merged.push(r)
    } else {
      let last = merged[merged.length() - 1]
      if r.0 <= last.1 {
        let hi = if r.1 > last.1 { r.1 } else { last.1 }
        merged[merged.length() - 1] = (last.0, hi)
      } else {
        merged.push(r)
      }
    }
  }
  merged
}

///|
fn intersect_row_ranges(
  a : Array[(Int32, Int32)],
  b : Array[(Int32, Int32)],
) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  let mut i = 0
  let mut j = 0
  while i < a.length() && j < b.length() {
    let lo = if a[i].0 > b[j].0 { a[i].0 } else { b[j].0 }
    let hi = if a[i].1 < b[j].1 { a[i].1 } else { b[j].1 }
    if lo < hi {
      out.push((lo, hi))
    }
    if a[i].1 < b[j].1 {
      i += 1
    } else {
      j += 1
    }
  }
  out
}

///|
fn union_row_ranges(
  a : Array[(Int32, Int32)],
  b : Array[(Int32, Int32)],
) -> Array[(Int32, Int32)] {
  let combined : Array[(Int32, Int32)] = Array(capacity=a.length() + b.length())
  for r in a {
    combined.push(r)
  }
  for r in b {
    combined.push(r)
  }
  merge_row_ranges(combined)
}

///|
fn eval_leaf_page_index_ranges(
  file_bytes : Bytes,
  rg : @format.RowGroup,
  schema : @format.SchemaDescriptor,
  col_name : String,
  make_page_pred : (@format.ColumnDescriptor) -> @format.PagePredicate?,
) -> Array[(Int32, Int32)]? {
  let col_idx = match schema.find_column(col_name) {
    Some(i) => i
    None => return None
  }
  if col_idx < 0 || col_idx >= rg.columns.length() {
    return None
  }
  let desc = schema.column(col_idx)
  if desc.max_rep_level > 0 {
    return None
  }
  let chunk = rg.columns[col_idx]
  let (ci_off, oi_off) = match
    (chunk.column_index_offset, chunk.offset_index_offset) {
    (Some(c), Some(o)) if c >= 0L && o >= 0L => (c.to_int(), o.to_int())
    _ => return None
  }
  let page_pred = match make_page_pred(desc) {
    Some(p) => p
    None => return None
  }
  let col_index = @format.decode_column_index(file_bytes, offset=ci_off) catch {
    _ => return None
  }
  let off_index = @format.decode_offset_index(file_bytes, offset=oi_off) catch {
    _ => return None
  }
  let num_pages = off_index.page_locations.length()
  if num_pages == 0 || col_index.null_pages.length() != num_pages {
    return None
  }
  let surviving_pages = @format.prune_pages_by_column_index(
    col_index,
    desc.physical_type,
    page_pred,
  )
  if surviving_pages.length() == num_pages {
    // No pages pruned on this column
    return None
  }
  let rg_rows = rg.num_rows.to_int()
  let ranges : Array[(Int32, Int32)] = Array(capacity=surviving_pages.length())
  for p_idx in surviving_pages {
    if p_idx < 0 || p_idx >= num_pages {
      continue
    }
    let start_row = off_index.page_locations[p_idx].first_row_index.to_int()
    let end_row = if p_idx + 1 < num_pages {
      off_index.page_locations[p_idx + 1].first_row_index.to_int()
    } else {
      rg_rows
    }
    let clamped_start = if start_row < 0 { 0 } else { start_row }
    let clamped_end = if end_row > rg_rows { rg_rows } else { end_row }
    if clamped_start < clamped_end {
      ranges.push((clamped_start, clamped_end))
    }
  }
  Some(merge_row_ranges(ranges))
}

///|
/// Evaluate Parquet Page Index (`ColumnIndex` + `OffsetIndex`) pruning for `rg`
/// against `pred`. Returns `Some(ranges)` of surviving `[start_row, end_row)`
/// intervals within `rg` if at least one page was eliminated, or `None` if no
/// page-level pruning applies.
fn eval_page_index_ranges(
  file_bytes : Bytes,
  rg : @format.RowGroup,
  schema : @format.SchemaDescriptor,
  pred : Predicate,
) -> Array[(Int32, Int32)]? {
  match pred {
    And(a, b) =>
      match
        (
          eval_page_index_ranges(file_bytes, rg, schema, a),
          eval_page_index_ranges(file_bytes, rg, schema, b),
        ) {
        (Some(ra), Some(rb)) => Some(intersect_row_ranges(ra, rb))
        (Some(ra), None) => Some(ra)
        (None, Some(rb)) => Some(rb)
        (None, None) => None
      }
    Or(a, b) =>
      match
        (
          eval_page_index_ranges(file_bytes, rg, schema, a),
          eval_page_index_ranges(file_bytes, rg, schema, b),
        ) {
        (Some(ra), Some(rb)) => Some(union_row_ranges(ra, rb))
        _ => None
      }
    Not(_) => None
    IsNull(c) =>
      eval_leaf_page_index_ranges(file_bytes, rg, schema, c, fn(_) {
        Some(@format.PagePredicate::IsNull)
      })
    IsNotNull(c) =>
      eval_leaf_page_index_ranges(file_bytes, rg, schema, c, fn(_) {
        Some(@format.PagePredicate::IsNotNull)
      })
    Eq(c, v) =>
      eval_leaf_page_index_ranges(file_bytes, rg, schema, c, fn(desc) {
        match value_to_physical_bytes(desc, v) {
          Some(b) => Some(@format.PagePredicate::Eq(b))
          None => None
        }
      })
    NotEq(c, v) =>
      eval_leaf_page_index_ranges(file_bytes, rg, schema, c, fn(desc) {
        match value_to_physical_bytes(desc, v) {
          Some(b) => Some(@format.PagePredicate::NotEq(b))
          None => None
        }
      })
    Lt(c, v) =>
      eval_leaf_page_index_ranges(file_bytes, rg, schema, c, fn(desc) {
        match value_to_physical_bytes(desc, v) {
          Some(b) => Some(@format.PagePredicate::Lt(b))
          None => None
        }
      })
    Lte(c, v) =>
      eval_leaf_page_index_ranges(file_bytes, rg, schema, c, fn(desc) {
        match value_to_physical_bytes(desc, v) {
          Some(b) => Some(@format.PagePredicate::LtEq(b))
          None => None
        }
      })
    Gt(c, v) =>
      eval_leaf_page_index_ranges(file_bytes, rg, schema, c, fn(desc) {
        match value_to_physical_bytes(desc, v) {
          Some(b) => Some(@format.PagePredicate::Gt(b))
          None => None
        }
      })
    Gte(c, v) =>
      eval_leaf_page_index_ranges(file_bytes, rg, schema, c, fn(desc) {
        match value_to_physical_bytes(desc, v) {
          Some(b) => Some(@format.PagePredicate::GtEq(b))
          None => None
        }
      })
    Between(c, lo, hi) =>
      eval_leaf_page_index_ranges(file_bytes, rg, schema, c, fn(desc) {
        match
          (
            value_to_physical_bytes(desc, lo),
            value_to_physical_bytes(desc, hi),
          ) {
          (Some(lb), Some(hb)) => Some(@format.PagePredicate::Between(lb, hb))
          _ => None
        }
      })
    In(c, vals) =>
      eval_leaf_page_index_ranges(file_bytes, rg, schema, c, fn(desc) {
        let encoded : Array[Bytes] = Array(capacity=vals.length())
        for v in vals {
          match value_to_physical_bytes(desc, v) {
            Some(b) => encoded.push(b)
            None => return None
          }
        }
        Some(@format.PagePredicate::In(encoded))
      })
  }
}
