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
