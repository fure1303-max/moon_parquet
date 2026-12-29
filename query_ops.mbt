///|
/// Columnar analytics extensions on `Table`: multi-key stable `sort_by`,
/// `distinct`, O(N+M) hash `inner_join` / `left_join`, `limit`, and `head`.

///|
fn compare_col_cells_nulls_last(
  data : ColumnData,
  r1 : Int32,
  r2 : Int32,
  ascending : Bool,
) -> Int32 {
  let raw = match data {
    BoolCol(a) =>
      match (a[r1], a[r2]) {
        (None, None) => return 0
        (None, Some(_)) => return 1
        (Some(_), None) => return -1
        (Some(x), Some(y)) => if x == y { 0 } else if !x && y { -1 } else { 1 }
      }
    Int32Col(a) =>
      match (a[r1], a[r2]) {
        (None, None) => return 0
        (None, Some(_)) => return 1
        (Some(_), None) => return -1
        (Some(x), Some(y)) => if x < y { -1 } else if x > y { 1 } else { 0 }
      }
    Int64Col(a) =>
      match (a[r1], a[r2]) {
        (None, None) => return 0
        (None, Some(_)) => return 1
        (Some(_), None) => return -1
        (Some(x), Some(y)) => if x < y { -1 } else if x > y { 1 } else { 0 }
      }
    FloatCol(a) =>
      match (a[r1], a[r2]) {
        (None, None) => return 0
        (None, Some(_)) => return 1
        (Some(_), None) => return -1
        (Some(x), Some(y)) => {
          let x_nan = x != x
          let y_nan = y != y
          if x_nan && y_nan {
            0
          } else if x_nan {
            1
          } else if y_nan {
            -1
          } else if x < y {
            -1
          } else if x > y {
            1
          } else {
            0
          }
        }
      }
    DoubleCol(a) =>
      match (a[r1], a[r2]) {
        (None, None) => return 0
        (None, Some(_)) => return 1
        (Some(_), None) => return -1
        (Some(x), Some(y)) => {
          let x_nan = x != x
          let y_nan = y != y
          if x_nan && y_nan {
            0
          } else if x_nan {
            1
          } else if y_nan {
            -1
          } else if x < y {
            -1
          } else if x > y {
            1
          } else {
            0
          }
        }
      }
    StringCol(a) =>
      match (a[r1], a[r2]) {
        (None, None) => return 0
        (None, Some(_)) => return 1
        (Some(_), None) => return -1
        (Some(x), Some(y)) =>
          compare_bytes_unsigned(@utf8.encode(x[:]), @utf8.encode(y[:]))
      }
    BinaryCol(a) | FixedBinaryCol(_, a) =>
      match (a[r1], a[r2]) {
        (None, None) => return 0
        (None, Some(_)) => return 1
        (Some(_), None) => return -1
        (Some(x), Some(y)) => compare_bytes_unsigned(x, y)
      }
  }
  if ascending {
    raw
  } else {
    -raw
  }
}

///|
fn compare_rows_by_keys(
  key_cols : Array[ColumnData],
  key_asc : Array[Bool],
  r1 : Int32,
  r2 : Int32,
) -> Int32 {
  for i in 0..<key_cols.length() {
    let cmp = compare_col_cells_nulls_last(key_cols[i], r1, r2, key_asc[i])
    if cmp != 0 {
      return cmp
    }
  }
  0
}

///|
/// Bottom-up iterative stable merge sort on row indices.
fn stable_sort_indices(
  n : Int32,
  key_cols : Array[ColumnData],
  key_asc : Array[Bool],
) -> Array[Int32] {
  let indices : Array[Int32] = Array(capacity=n)
  for i in 0..<n {
    indices.push(i)
  }
  if n <= 1 {
    return indices
  }
  let mut src = FixedArray::make(n, 0)
  let mut dst = FixedArray::make(n, 0)
  for i in 0..<n {
    src[i] = i
  }
  let mut width = 1
  while width < n {
    let mut left = 0
    while left < n {
      let mid = if left + width < n { left + width } else { n }
      let right = if left + width * 2 < n { left + width * 2 } else { n }
      let mut i = left
      let mut j = mid
      let mut k = left
      while i < mid && j < right {
        // <= 0 keeps left element first on ties (guaranteed stability)
        if compare_rows_by_keys(key_cols, key_asc, src[i], src[j]) <= 0 {
          dst[k] = src[i]
          i += 1
        } else {
          dst[k] = src[j]
          j += 1
        }
        k += 1
      }
      while i < mid {
        dst[k] = src[i]
        i += 1
        k += 1
      }
      while j < right {
        dst[k] = src[j]
        j += 1
        k += 1
      }
      left += width * 2
    }
    let tmp = src
    src = dst
    dst = tmp
    width = width * 2
  }
  for i in 0..<n {
    indices[i] = src[i]
  }
  indices
}

///|
/// Sort rows by one or more `(column_name, ascending)` keys using a stable
/// O(N log N) merge sort with `NULLS LAST` semantics for both ascending and
/// descending orders.
pub fn Table::sort_by(
  self : Table,
  keys : Array[(String, Bool)],
) -> Table raise ParquetError {
  if keys.length() == 0 {
    return self.slice(0, self.num_rows)
  }
  let key_cols : Array[ColumnData] = Array(capacity=keys.length())
  let key_asc : Array[Bool] = Array(capacity=keys.length())
  for pair in keys {
    let (name, asc) = pair
    match self.column(name) {
      Some(col) => {
        key_cols.push(col.data)
        key_asc.push(asc)
      }
      None => raise ColumnNotFound(name)
    }
  }
  let order = stable_sort_indices(self.num_rows, key_cols, key_asc)
  let cols : Array[Column] = Array(capacity=self.columns.length())
  for col in self.columns {
    cols.push({ ..col, data: take_column_data(col.data, order), })
  }
  { columns: cols, num_rows: self.num_rows, }
}

///|
/// Return a new `Table` with duplicate rows removed (preserving first-seen row
/// order). When `columns` is `None`, deduplicates across all columns; when
/// `Some(cols)`, deduplicates by the specified subset of columns.
pub fn Table::distinct(
  self : Table,
  columns? : Array[String],
) -> Table raise ParquetError {
  let key_cols : Array[ColumnData] = match columns {
    None => {
      let all : Array[ColumnData] = Array(capacity=self.columns.length())
      for col in self.columns {
        all.push(col.data)
      }
      all
    }
    Some(names) => {
      let chosen : Array[ColumnData] = Array(capacity=names.length())
      for name in names {
        match self.column(name) {
          Some(col) => chosen.push(col.data)
          None => raise ColumnNotFound(name)
        }
      }
      chosen
    }
  }
  let seen : Map[String, Bool] = Map([])
  let kept : Array[Int32] = []
  for r in 0..<self.num_rows {
    let sb = StringBuilder()
    for col_data in key_cols {
      write_group_key_part(sb, col_data, r)
    }
    let key = sb.to_string()
    if !seen.contains(key) {
      seen[key] = true
      kept.push(r)
    }
  }
  let cols : Array[Column] = Array(capacity=self.columns.length())
  for col in self.columns {
    cols.push({ ..col, data: take_column_data(col.data, kept), })
  }
  { columns: cols, num_rows: kept.length(), }
}

///|
fn check_join_key_compatibility(left : Column, right : Column) -> Bool {
  match (left.data, right.data) {
    (BoolCol(_), BoolCol(_)) => true
    (Int32Col(_), Int32Col(_))
    | (Int64Col(_), Int64Col(_))
    | (Int32Col(_), Int64Col(_))
    | (Int64Col(_), Int32Col(_)) => true
    (FloatCol(_), FloatCol(_))
    | (DoubleCol(_), DoubleCol(_))
    | (FloatCol(_), DoubleCol(_))
    | (DoubleCol(_), FloatCol(_)) => true
    (StringCol(_), StringCol(_)) => true
    (BinaryCol(_), BinaryCol(_))
    | (FixedBinaryCol(_, _), FixedBinaryCol(_, _))
    | (BinaryCol(_), FixedBinaryCol(_, _))
    | (FixedBinaryCol(_, _), BinaryCol(_)) => true
    _ => false
  }
}

///|
/// Build a canonical hash key for a non-null join cell (returns `None` for NULL
/// or NaN since SQL/relational joins never match NULL == NULL or NaN == NaN).
fn join_key_at(data : ColumnData, row : Int32) -> String? {
  match data {
    BoolCol(a) =>
      match a[row] {
        None => None
        Some(true) => Some("B1")
        Some(false) => Some("B0")
      }
    Int32Col(a) =>
      match a[row] {
        None => None
        Some(v) => Some("I" + v.to_int64().to_string())
      }
    Int64Col(a) =>
      match a[row] {
        None => None
        Some(v) => Some("I" + v.to_string())
      }
    FloatCol(a) =>
      match a[row] {
        None => None
        Some(v) =>
          if v != v {
            None
          } else {
            let d = v.to_double()
            let bits = if d == 0.0 { 0UL } else { d.reinterpret_as_uint64() }
            Some("D" + bits.to_string())
          }
      }
    DoubleCol(a) =>
      match a[row] {
        None => None
        Some(v) =>
          if v != v {
            None
          } else {
            let bits = if v == 0.0 { 0UL } else { v.reinterpret_as_uint64() }
            Some("D" + bits.to_string())
          }
      }
    StringCol(a) =>
      match a[row] {
        None => None
        Some(s) => Some("S" + s)
      }
    BinaryCol(a) | FixedBinaryCol(_, a) =>
      match a[row] {
        None => None
        Some(b) => Some("X" + bytes_to_hex(b))
      }
  }
}

///|
fn take_column_data_nullable(
  data : ColumnData,
  indices : Array[Int32],
) -> ColumnData {
  let count = indices.length()
  match data {
    BoolCol(a) => {
      let out : Array[Bool?] = Array(capacity=count)
      for idx in indices {
        out.push(if idx < 0 { None } else { a[idx] })
      }
      BoolCol(out)
    }
    Int32Col(a) => {
      let out : Array[Int32?] = Array(capacity=count)
      for idx in indices {
        out.push(if idx < 0 { None } else { a[idx] })
      }
      Int32Col(out)
    }
    Int64Col(a) => {
      let out : Array[Int64?] = Array(capacity=count)
      for idx in indices {
        out.push(if idx < 0 { None } else { a[idx] })
      }
      Int64Col(out)
    }
    FloatCol(a) => {
      let out : Array[Float?] = Array(capacity=count)
      for idx in indices {
        out.push(if idx < 0 { None } else { a[idx] })
      }
      FloatCol(out)
    }
    DoubleCol(a) => {
      let out : Array[Double?] = Array(capacity=count)
      for idx in indices {
        out.push(if idx < 0 { None } else { a[idx] })
      }
      DoubleCol(out)
    }
    StringCol(a) => {
      let out : Array[String?] = Array(capacity=count)
      for idx in indices {
        out.push(if idx < 0 { None } else { a[idx] })
      }
      StringCol(out)
    }
    BinaryCol(a) => {
      let out : Array[Bytes?] = Array(capacity=count)
      for idx in indices {
        out.push(if idx < 0 { None } else { a[idx] })
      }
      BinaryCol(out)
    }
    FixedBinaryCol(flen, a) => {
      let out : Array[Bytes?] = Array(capacity=count)
      for idx in indices {
        out.push(if idx < 0 { None } else { a[idx] })
      }
      FixedBinaryCol(flen, out)
    }
  }
}

///|
fn disambiguate_right_col_name(
  base : String,
  used : Map[String, Bool],
) -> String {
  if !used.contains(base) {
    return base
  }
  let candidate = base + "_right"
  if !used.contains(candidate) {
    return candidate
  }
  let mut k = 2
  while true {
    let numbered = base + "_right_" + k.to_string()
    if !used.contains(numbered) {
      return numbered
    }
    k += 1
  }
  candidate
}

///|
fn hash_join_impl(
  left : Table,
  right : Table,
  left_on : String,
  right_on : String,
  is_left_join : Bool,
) -> Table raise ParquetError {
  let left_key_col = match left.column(left_on) {
    Some(c) => c
    None => raise ColumnNotFound(left_on)
  }
  let right_key_col = match right.column(right_on) {
    Some(c) => c
    None => raise ColumnNotFound(right_on)
  }
  if !check_join_key_compatibility(left_key_col, right_key_col) {
    raise SchemaMismatch(
      "incompatible join key types: left '" +
      left_on +
      "' (" +
      left_key_col.type_label() +
      ") vs right '" +
      right_on +
      "' (" +
      right_key_col.type_label() +
      ")",
    )
  }
  // Build phase: O(M) hash map from canonical key -> list of right row indices
  let right_index : Map[String, Array[Int32]] = Map([])
  for r in 0..<right.num_rows {
    match join_key_at(right_key_col.data, r) {
      Some(key) =>
        match right_index.get(key) {
          Some(bucket) => bucket.push(r)
          None => right_index[key] = [r]
        }
      None => ()
    }
  }
  // Probe phase: O(N + matches)
  let left_rows : Array[Int32] = []
  let right_rows : Array[Int32] = []
  for l in 0..<left.num_rows {
    match join_key_at(left_key_col.data, l) {
      Some(key) =>
        match right_index.get(key) {
          Some(matches) =>
            for r in matches {
              left_rows.push(l)
              right_rows.push(r)
            }
          None =>
            if is_left_join {
              left_rows.push(l)
              right_rows.push(-1)
            }
        }
      None =>
        if is_left_join {
          left_rows.push(l)
          right_rows.push(-1)
        }
    }
  }
  // Assemble output columns (disambiguating any colliding right column names with `_right`)
  let used_names : Map[String, Bool] = Map([])
  let out_cols : Array[Column] = Array(
    capacity=left.columns.length() + right.columns.length(),
  )
  for col in left.columns {
    used_names[col.name] = true
    out_cols.push({ ..col, data: take_column_data(col.data, left_rows), })
  }
  for col in right.columns {
    let out_name = disambiguate_right_col_name(col.name, used_names)
    used_names[out_name] = true
    if is_left_join {
      out_cols.push({
        ..col,
        name: out_name,
        nullable: true,
        data: take_column_data_nullable(col.data, right_rows),
      })
    } else {
      out_cols.push({
        ..col,
        name: out_name,
        data: take_column_data(col.data, right_rows),
      })
    }
  }
  { columns: out_cols, num_rows: left_rows.length(), }
}

///|
/// Perform an O(N + M) hash inner join of `self` with `right` on
/// `self[left_on] == right[right_on]`. Colliding right column names receive a
/// `_right` suffix; `NULL` join keys never match.
pub fn Table::inner_join(
  self : Table,
  right : Table,
  left_on : String,
  right_on : String,
) -> Table raise ParquetError {
  hash_join_impl(self, right, left_on, right_on, false)
}

///|
/// Perform an O(N + M) hash left outer join of `self` with `right` on
/// `self[left_on] == right[right_on]`. Unmatched left rows receive `NULL` in all
/// right columns; colliding right column names receive a `_right` suffix.
pub fn Table::left_join(
  self : Table,
  right : Table,
  left_on : String,
  right_on : String,
) -> Table raise ParquetError {
  hash_join_impl(self, right, left_on, right_on, true)
}

///|
/// Return the first `n` rows of this table (equivalent to `self.slice(0, n)`).
pub fn Table::limit(self : Table, n : Int32) -> Table {
  self.slice(0, n)
}

///|
/// Return the first `n` rows of this table (alias for `Table::limit`).
pub fn Table::head(self : Table, n : Int32) -> Table {
  self.slice(0, n)
}
