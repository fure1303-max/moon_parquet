///|
/// Scalar cell value in a `Table`.
#derive(Eq, @debug.Debug)
pub(all) enum Value {
  Null
  Bool(Bool)
  Int32(Int32)
  Int64(Int64)
  Float(Float)
  Double(Double)
  String(String)
  Binary(Bytes)
  FixedBinary(Bytes)
}

///|
fn hex_nibble(n : Int32) -> Char {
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
fn bytes_to_hex(bytes : Bytes) -> String {
  let sb = StringBuilder()
  sb.write_string("0x")
  for i in 0..<bytes.length() {
    let b = bytes[i].to_int()
    sb.write_char(hex_nibble((b >> 4) & 0xF))
    sb.write_char(hex_nibble(b & 0xF))
  }
  sb.to_string()
}

///|
/// Format a `Value` into a human-readable display string.
pub fn Value::to_display_string(self : Value) -> String {
  match self {
    Null => "NULL"
    Bool(b) => b.to_string()
    Int32(v) => v.to_string()
    Int64(v) => v.to_string()
    Float(v) => v.to_string()
    Double(v) => v.to_string()
    String(s) => s
    Binary(b) => bytes_to_hex(b)
    FixedBinary(b) => bytes_to_hex(b)
  }
}

///|
fn is_finite_double(d : Double) -> Bool {
  if d != d {
    return false
  }
  let pos_inf = 1.0 / 0.0
  let neg_inf = -1.0 / 0.0
  d != pos_inf && d != neg_inf
}

///|
fn value_to_json(v : Value) -> Json {
  match v {
    Null => Json::null()
    Bool(b) => Json::boolean(b)
    Int32(n) => Json::number(n.to_double(), repr=n.to_string())
    Int64(n) => Json::number(n.to_double(), repr=n.to_string())
    Float(f) => {
      let d = f.to_double()
      if is_finite_double(d) {
        Json::number(d)
      } else {
        Json::null()
      }
    }
    Double(d) =>
      if is_finite_double(d) {
        Json::number(d)
      } else {
        Json::null()
      }
    String(s) => Json::string(s)
    Binary(b) => Json::string(bytes_to_hex(b))
    FixedBinary(b) => Json::string(bytes_to_hex(b))
  }
}

///|
/// Typed nullable column storage backing a `Column`.
#derive(Eq, @debug.Debug)
pub(all) enum ColumnData {
  BoolCol(Array[Bool?])
  Int32Col(Array[Int32?])
  Int64Col(Array[Int64?])
  FloatCol(Array[Float?])
  DoubleCol(Array[Double?])
  StringCol(Array[String?])
  BinaryCol(Array[Bytes?])
  FixedBinaryCol(Int32, Array[Bytes?])
}

///|
/// Return the number of elements in this `ColumnData`.
pub fn ColumnData::length(self : ColumnData) -> Int32 {
  match self {
    BoolCol(a) => a.length()
    Int32Col(a) => a.length()
    Int64Col(a) => a.length()
    FloatCol(a) => a.length()
    DoubleCol(a) => a.length()
    StringCol(a) => a.length()
    BinaryCol(a) => a.length()
    FixedBinaryCol(_, a) => a.length()
  }
}

///|
/// Return the `Value` at `row` within this `ColumnData`.
pub fn ColumnData::value_at(self : ColumnData, row : Int32) -> Value {
  match self {
    BoolCol(a) =>
      match a[row] {
        Some(v) => Bool(v)
        None => Null
      }
    Int32Col(a) =>
      match a[row] {
        Some(v) => Int32(v)
        None => Null
      }
    Int64Col(a) =>
      match a[row] {
        Some(v) => Int64(v)
        None => Null
      }
    FloatCol(a) =>
      match a[row] {
        Some(v) => Float(v)
        None => Null
      }
    DoubleCol(a) =>
      match a[row] {
        Some(v) => Double(v)
        None => Null
      }
    StringCol(a) =>
      match a[row] {
        Some(v) => String(v)
        None => Null
      }
    BinaryCol(a) =>
      match a[row] {
        Some(v) => Binary(v)
        None => Null
      }
    FixedBinaryCol(_, a) =>
      match a[row] {
        Some(v) => FixedBinary(v)
        None => Null
      }
  }
}

///|
/// Return the count of `None` entries in this `ColumnData`.
pub fn ColumnData::null_count(self : ColumnData) -> Int32 {
  let mut cnt = 0
  match self {
    BoolCol(a) =>
      for x in a {
        if x is None {
          cnt += 1
        }
      }
    Int32Col(a) =>
      for x in a {
        if x is None {
          cnt += 1
        }
      }
    Int64Col(a) =>
      for x in a {
        if x is None {
          cnt += 1
        }
      }
    FloatCol(a) =>
      for x in a {
        if x is None {
          cnt += 1
        }
      }
    DoubleCol(a) =>
      for x in a {
        if x is None {
          cnt += 1
        }
      }
    StringCol(a) =>
      for x in a {
        if x is None {
          cnt += 1
        }
      }
    BinaryCol(a) =>
      for x in a {
        if x is None {
          cnt += 1
        }
      }
    FixedBinaryCol(_, a) =>
      for x in a {
        if x is None {
          cnt += 1
        }
      }
  }
  cnt
}

///|
fn slice_column_data(
  data : ColumnData,
  start : Int32,
  end : Int32,
) -> ColumnData {
  let count = if end > start { end - start } else { 0 }
  match data {
    BoolCol(a) => {
      let out : Array[Bool?] = Array(capacity=count)
      for i in start..<end {
        out.push(a[i])
      }
      BoolCol(out)
    }
    Int32Col(a) => {
      let out : Array[Int32?] = Array(capacity=count)
      for i in start..<end {
        out.push(a[i])
      }
      Int32Col(out)
    }
    Int64Col(a) => {
      let out : Array[Int64?] = Array(capacity=count)
      for i in start..<end {
        out.push(a[i])
      }
      Int64Col(out)
    }
    FloatCol(a) => {
      let out : Array[Float?] = Array(capacity=count)
      for i in start..<end {
        out.push(a[i])
      }
      FloatCol(out)
    }
    DoubleCol(a) => {
      let out : Array[Double?] = Array(capacity=count)
      for i in start..<end {
        out.push(a[i])
      }
      DoubleCol(out)
    }
    StringCol(a) => {
      let out : Array[String?] = Array(capacity=count)
      for i in start..<end {
        out.push(a[i])
      }
      StringCol(out)
    }
    BinaryCol(a) => {
      let out : Array[Bytes?] = Array(capacity=count)
      for i in start..<end {
        out.push(a[i])
      }
      BinaryCol(out)
    }
    FixedBinaryCol(flen, a) => {
      let out : Array[Bytes?] = Array(capacity=count)
      for i in start..<end {
        out.push(a[i])
      }
      FixedBinaryCol(flen, out)
    }
  }
}

///|
fn take_column_data(data : ColumnData, indices : Array[Int32]) -> ColumnData {
  let count = indices.length()
  match data {
    BoolCol(a) => {
      let out : Array[Bool?] = Array(capacity=count)
      for idx in indices {
        out.push(a[idx])
      }
      BoolCol(out)
    }
    Int32Col(a) => {
      let out : Array[Int32?] = Array(capacity=count)
      for idx in indices {
        out.push(a[idx])
      }
      Int32Col(out)
    }
    Int64Col(a) => {
      let out : Array[Int64?] = Array(capacity=count)
      for idx in indices {
        out.push(a[idx])
      }
      Int64Col(out)
    }
    FloatCol(a) => {
      let out : Array[Float?] = Array(capacity=count)
      for idx in indices {
        out.push(a[idx])
      }
      FloatCol(out)
    }
    DoubleCol(a) => {
      let out : Array[Double?] = Array(capacity=count)
      for idx in indices {
        out.push(a[idx])
      }
      DoubleCol(out)
    }
    StringCol(a) => {
      let out : Array[String?] = Array(capacity=count)
      for idx in indices {
        out.push(a[idx])
      }
      StringCol(out)
    }
    BinaryCol(a) => {
      let out : Array[Bytes?] = Array(capacity=count)
      for idx in indices {
        out.push(a[idx])
      }
      BinaryCol(out)
    }
    FixedBinaryCol(flen, a) => {
      let out : Array[Bytes?] = Array(capacity=count)
      for idx in indices {
        out.push(a[idx])
      }
      FixedBinaryCol(flen, out)
    }
  }
}

///|
/// A single named column in a `Table` along with its Parquet schema metadata.
#derive(Eq, @debug.Debug)
pub(all) struct Column {
  name : String
  nullable : Bool
  physical_type : @format.PhysicalType
  logical_type : @format.LogicalType?
  converted_type : @format.ConvertedType?
  type_length : Int32?
  data : ColumnData
}

///|
/// Return a short display type label for this column (e.g. `"STRING"`, `"INT32"`, `"DATE"`, `"DECIMAL(10,2)"`).
pub fn Column::type_label(self : Column) -> String {
  match self.logical_type {
    Some(@format.LogicalType::Date) => return "DATE"
    Some(@format.LogicalType::Timestamp(..)) => return "TIMESTAMP"
    Some(@format.LogicalType::Time(..)) => return "TIME"
    Some(@format.LogicalType::Decimal(scale~, precision~)) =>
      return "DECIMAL(" + precision.to_string() + "," + scale.to_string() + ")"
    Some(@format.LogicalType::Uuid) => return "UUID"
    Some(@format.LogicalType::Json) => return "JSON"
    _ => ()
  }
  match self.converted_type {
    Some(@format.ConvertedType::Date) => return "DATE"
    Some(
      @format.ConvertedType::TimestampMillis
      | @format.ConvertedType::TimestampMicros,
    ) => return "TIMESTAMP"
    Some(@format.ConvertedType::TimeMillis | @format.ConvertedType::TimeMicros) =>
      return "TIME"
    Some(@format.ConvertedType::Json) => return "JSON"
    _ => ()
  }
  match self.data {
    BoolCol(_) => "BOOL"
    Int32Col(_) => "INT32"
    Int64Col(_) => "INT64"
    FloatCol(_) => "FLOAT"
    DoubleCol(_) => "DOUBLE"
    StringCol(_) => "STRING"
    BinaryCol(_) => "BINARY"
    FixedBinaryCol(n, _) => "FIXED(" + n.to_string() + ")"
  }
}

///|
/// In-memory columnar table backed by typed `Column` arrays.
#derive(Eq, @debug.Debug)
pub(all) struct Table {
  columns : Array[Column]
  num_rows : Int32
}

///|
/// Return the number of rows in this table.
pub fn Table::num_rows(self : Table) -> Int32 {
  self.num_rows
}

///|
/// Return the number of columns in this table.
pub fn Table::num_columns(self : Table) -> Int32 {
  self.columns.length()
}

///|
/// Return the ordered list of column names.
pub fn Table::column_names(self : Table) -> Array[String] {
  let out : Array[String] = Array(capacity=self.columns.length())
  for col in self.columns {
    out.push(col.name)
  }
  out
}

///|
/// Look up a column by exact name.
pub fn Table::column(self : Table, name : String) -> Column? {
  for col in self.columns {
    if col.name == name {
      return Some(col)
    }
  }
  None
}

///|
/// Return the cell value at `(row, col)`.
pub fn Table::value_at(self : Table, row : Int32, col : Int32) -> Value {
  self.columns[col].data.value_at(row)
}

///|
/// Materialize row `idx` as an array of `Value` in column order.
pub fn Table::row(self : Table, idx : Int32) -> Array[Value] {
  let out : Array[Value] = Array(capacity=self.columns.length())
  for col in self.columns {
    out.push(col.data.value_at(idx))
  }
  out
}

///|
/// Project a subset of columns by name in the requested order.
pub fn Table::select(
  self : Table,
  col_names : Array[String],
) -> Table raise ParquetError {
  let cols : Array[Column] = Array(capacity=col_names.length())
  for name in col_names {
    match self.column(name) {
      Some(c) => cols.push(c)
      None => raise ColumnNotFound(name)
    }
  }
  { columns: cols, num_rows: self.num_rows, }
}

///|
/// Filter rows matching `pred`, preserving column order and metadata.
pub fn Table::filter(self : Table, pred : Predicate) -> Table {
  let kept : Array[Int32] = []
  for r in 0..<self.num_rows {
    if eval_predicate(self, r, pred) {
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
/// Return a contiguous row slice starting at `offset` with at most `limit` rows.
pub fn Table::slice(self : Table, offset : Int32, limit : Int32) -> Table {
  let start = if offset < 0 {
    0
  } else if offset > self.num_rows {
    self.num_rows
  } else {
    offset
  }
  let max_take = if limit < 0 { 0 } else { limit }
  let end = if start + max_take > self.num_rows {
    self.num_rows
  } else {
    start + max_take
  }
  let cols : Array[Column] = Array(capacity=self.columns.length())
  for col in self.columns {
    cols.push({ ..col, data: slice_column_data(col.data, start, end), })
  }
  { columns: cols, num_rows: end - start, }
}

///|
fn col_has_formatted_logical_type(col : Column) -> Bool {
  match col.logical_type {
    Some(
      @format.LogicalType::Date
      | @format.LogicalType::Timestamp(..)
      | @format.LogicalType::Time(..)
      | @format.LogicalType::Decimal(..)
      | @format.LogicalType::Uuid,
    ) => return true
    _ => ()
  }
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

///|
fn column_value_to_json(col : Column, v : Value) -> Json {
  if v is Null {
    return Json::null()
  }
  if col_has_formatted_logical_type(col) {
    return Json::string(
      format_logical_value(v, col.logical_type, col.converted_type),
    )
  }
  match col.logical_type {
    Some(@format.LogicalType::Integer(bit_width~, is_signed=false)) =>
      match (v, bit_width) {
        (Int32(n), 8) => {
          let u = as_uint8(n)
          return Json::number(u.to_double(), repr=u.to_string())
        }
        (Int32(n), 16) => {
          let u = as_uint16(n)
          return Json::number(u.to_double(), repr=u.to_string())
        }
        (Int32(n), 32) => {
          let u = as_uint32(n)
          return Json::number(u.to_double(), repr=u.to_string())
        }
        (Int64(n), 64) => {
          let u = as_uint64(n)
          return Json::number(u.to_double(), repr=u.to_string())
        }
        _ => ()
      }
    _ => ()
  }
  value_to_json(v)
}

///|
/// Serialize this table as a JSON array of row objects (`[{"col": val, ...}]`).
pub fn Table::to_json(self : Table) -> String {
  let rows : Array[Json] = Array(capacity=self.num_rows)
  for r in 0..<self.num_rows {
    let obj : Map[String, Json] = Map([])
    for col in self.columns {
      obj[col.name] = column_value_to_json(col, col.data.value_at(r))
    }
    rows.push(Json::object(obj))
  }
  Json::array(rows).stringify()
}

///|
fn write_csv_cell(sb : StringBuilder, s : String) -> Unit {
  let mut needs_quote = false
  for ch in s {
    if ch == ',' || ch == '"' || ch == '\n' || ch == '\r' {
      needs_quote = true
      break
    }
  }
  if !needs_quote {
    sb.write_string(s)
    return
  }
  sb.write_char('"')
  for ch in s {
    if ch == '"' {
      sb.write_string("\"\"")
    } else {
      sb.write_char(ch)
    }
  }
  sb.write_char('"')
}

///|
/// Serialize this table as RFC 4180 CSV with a header row.
pub fn Table::to_csv(self : Table) -> String {
  let sb = StringBuilder()
  for c in 0..<self.columns.length() {
    if c > 0 {
      sb.write_char(',')
    }
    write_csv_cell(sb, self.columns[c].name)
  }
  sb.write_char('\n')
  for r in 0..<self.num_rows {
    for c in 0..<self.columns.length() {
      if c > 0 {
        sb.write_char(',')
      }
      let col = self.columns[c]
      let v = col.data.value_at(r)
      match v {
        Null => ()
        _ =>
          write_csv_cell(
            sb,
            format_logical_value(v, col.logical_type, col.converted_type),
          )
      }
    }
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
fn write_padded(
  sb : StringBuilder,
  text : String,
  width : Int32,
  right_align : Bool,
) -> Unit {
  let len = text.length()
  let pad = if width > len { width - len } else { 0 }
  if right_align {
    for _ in 0..<pad {
      sb.write_char(' ')
    }
    sb.write_string(text)
  } else {
    sb.write_string(text)
    for _ in 0..<pad {
      sb.write_char(' ')
    }
  }
}

///|
fn write_sep_line(sb : StringBuilder, widths : Array[Int32]) -> Unit {
  sb.write_char('+')
  for w in widths {
    for _ in 0..<(w + 2) {
      sb.write_char('-')
    }
    sb.write_char('+')
  }
  sb.write_char('\n')
}

///|
fn is_numeric_column(data : ColumnData) -> Bool {
  match data {
    Int32Col(_) | Int64Col(_) | FloatCol(_) | DoubleCol(_) => true
    _ => false
  }
}

///|
/// Render this table as an aligned ASCII table (up to `max_rows` rows).
pub fn Table::pretty_table(self : Table, max_rows~ : Int32 = 20) -> String {
  let ncols = self.columns.length()
  if ncols == 0 {
    return "(empty table: 0 columns, " + self.num_rows.to_string() + " rows)\n"
  }
  let show_rows = if max_rows < 0 {
    0
  } else if max_rows < self.num_rows {
    max_rows
  } else {
    self.num_rows
  }
  let headers : Array[String] = Array(capacity=ncols)
  let widths : Array[Int32] = Array(capacity=ncols)
  for col in self.columns {
    let h = col.name + " (" + col.type_label() + ")"
    headers.push(h)
    widths.push(h.length())
  }
  let cells : Array[Array[String]] = Array(capacity=show_rows)
  for r in 0..<show_rows {
    let row_cells : Array[String] = Array(capacity=ncols)
    for c in 0..<ncols {
      let col = self.columns[c]
      let txt = format_logical_value(
        col.data.value_at(r),
        col.logical_type,
        col.converted_type,
      )
      if txt.length() > widths[c] {
        widths[c] = txt.length()
      }
      row_cells.push(txt)
    }
    cells.push(row_cells)
  }
  let sb = StringBuilder()
  write_sep_line(sb, widths)
  sb.write_char('|')
  for c in 0..<ncols {
    sb.write_char(' ')
    write_padded(sb, headers[c], widths[c], false)
    sb.write_string(" |")
  }
  sb.write_char('\n')
  write_sep_line(sb, widths)
  for r in 0..<show_rows {
    sb.write_char('|')
    for c in 0..<ncols {
      sb.write_char(' ')
      let right = is_numeric_column(self.columns[c].data)
      write_padded(sb, cells[r][c], widths[c], right)
      sb.write_string(" |")
    }
    sb.write_char('\n')
  }
  write_sep_line(sb, widths)
  if self.num_rows > show_rows {
    sb.write_string(
      "... (" +
      show_rows.to_string() +
      " of " +
      self.num_rows.to_string() +
      " rows shown)\n",
    )
  }
  sb.to_string()
}

///|
/// Produce a column-wise statistical summary of this table (count, nulls, min, max, mean).
pub fn Table::describe(self : Table) -> String {
  let sb = StringBuilder()
  sb.write_string(
    "Table: " +
    self.num_rows.to_string() +
    " rows x " +
    self.columns.length().to_string() +
    " columns\n",
  )
  for col in self.columns {
    let nulls = col.data.null_count()
    let non_null = self.num_rows - nulls
    sb.write_string("  - " + col.name + " : " + col.type_label())
    if col.nullable {
      sb.write_string("?")
    }
    sb.write_string(
      " | non_null=" + non_null.to_string() + ", nulls=" + nulls.to_string(),
    )
    match col.data {
      Int32Col(a) => {
        let mut has = false
        let mut mn = 0
        let mut mx = 0
        let mut sum = 0.0
        for item in a {
          match item {
            Some(v) => {
              if !has {
                mn = v
                mx = v
                has = true
              } else {
                if v < mn {
                  mn = v
                }
                if v > mx {
                  mx = v
                }
              }
              sum += v.to_double()
            }
            None => ()
          }
        }
        if has {
          let mean = sum / non_null.to_double()
          sb.write_string(
            ", min=" +
            mn.to_string() +
            ", max=" +
            mx.to_string() +
            ", mean=" +
            mean.to_string(),
          )
        }
      }
      Int64Col(a) => {
        let mut has = false
        let mut mn = 0L
        let mut mx = 0L
        let mut sum = 0.0
        for item in a {
          match item {
            Some(v) => {
              if !has {
                mn = v
                mx = v
                has = true
              } else {
                if v < mn {
                  mn = v
                }
                if v > mx {
                  mx = v
                }
              }
              sum += v.to_double()
            }
            None => ()
          }
        }
        if has {
          let mean = sum / non_null.to_double()
          sb.write_string(
            ", min=" +
            mn.to_string() +
            ", max=" +
            mx.to_string() +
            ", mean=" +
            mean.to_string(),
          )
        }
      }
      FloatCol(a) => {
        let mut has = false
        let mut mn = 0.0
        let mut mx = 0.0
        let mut sum = 0.0
        let mut valid_cnt = 0
        for item in a {
          match item {
            Some(v) => {
              let d = v.to_double()
              if d == d {
                if !has {
                  mn = d
                  mx = d
                  has = true
                } else {
                  if d < mn {
                    mn = d
                  }
                  if d > mx {
                    mx = d
                  }
                }
                sum += d
                valid_cnt += 1
              }
            }
            None => ()
          }
        }
        if has && valid_cnt > 0 {
          let mean = sum / valid_cnt.to_double()
          sb.write_string(
            ", min=" +
            mn.to_string() +
            ", max=" +
            mx.to_string() +
            ", mean=" +
            mean.to_string(),
          )
        }
      }
      DoubleCol(a) => {
        let mut has = false
        let mut mn = 0.0
        let mut mx = 0.0
        let mut sum = 0.0
        let mut valid_cnt = 0
        for item in a {
          match item {
            Some(d) =>
              if d == d {
                if !has {
                  mn = d
                  mx = d
                  has = true
                } else {
                  if d < mn {
                    mn = d
                  }
                  if d > mx {
                    mx = d
                  }
                }
                sum += d
                valid_cnt += 1
              }
            None => ()
          }
        }
        if has && valid_cnt > 0 {
          let mean = sum / valid_cnt.to_double()
          sb.write_string(
            ", min=" +
            mn.to_string() +
            ", max=" +
            mx.to_string() +
            ", mean=" +
            mean.to_string(),
          )
        }
      }
      StringCol(a) => {
        let mut has = false
        let mut mn = ""
        let mut mx = ""
        for item in a {
          match item {
            Some(s) =>
              if !has {
                mn = s
                mx = s
                has = true
              } else {
                if s < mn {
                  mn = s
                }
                if s > mx {
                  mx = s
                }
              }
            None => ()
          }
        }
        if has {
          sb.write_string(", min=\"" + mn + "\", max=\"" + mx + "\"")
        }
      }
      BoolCol(a) => {
        let mut trues = 0
        for item in a {
          if item is Some(true) {
            trues += 1
          }
        }
        sb.write_string(", true=" + trues.to_string())
      }
      BinaryCol(_) | FixedBinaryCol(_, _) => ()
    }
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
/// Fluent builder for constructing validated `Table` instances.
pub struct TableBuilder {
  columns : Array[Column]
}

///|
/// Create an empty `TableBuilder`.
pub fn TableBuilder::new() -> TableBuilder {
  { columns: [], }
}

///|
/// Add a `BOOLEAN` column to the builder.
pub fn TableBuilder::add_bool(
  self : TableBuilder,
  name : String,
  values : Array[Bool?],
  nullable~ : Bool = true,
) -> TableBuilder {
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::Boolean,
    logical_type: None,
    converted_type: None,
    type_length: None,
    data: BoolCol(values),
  })
  self
}

///|
/// Add an `INT32` column to the builder.
pub fn TableBuilder::add_int32(
  self : TableBuilder,
  name : String,
  values : Array[Int32?],
  nullable~ : Bool = true,
) -> TableBuilder {
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::Int32,
    logical_type: None,
    converted_type: None,
    type_length: None,
    data: Int32Col(values),
  })
  self
}

///|
/// Add an `INT64` column to the builder.
pub fn TableBuilder::add_int64(
  self : TableBuilder,
  name : String,
  values : Array[Int64?],
  nullable~ : Bool = true,
) -> TableBuilder {
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::Int64,
    logical_type: None,
    converted_type: None,
    type_length: None,
    data: Int64Col(values),
  })
  self
}

///|
/// Add a `FLOAT` (IEEE-754 f32) column to the builder.
pub fn TableBuilder::add_float(
  self : TableBuilder,
  name : String,
  values : Array[Float?],
  nullable~ : Bool = true,
) -> TableBuilder {
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::Float,
    logical_type: None,
    converted_type: None,
    type_length: None,
    data: FloatCol(values),
  })
  self
}

///|
/// Add a `DOUBLE` (IEEE-754 f64) column to the builder.
pub fn TableBuilder::add_double(
  self : TableBuilder,
  name : String,
  values : Array[Double?],
  nullable~ : Bool = true,
) -> TableBuilder {
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::Double,
    logical_type: None,
    converted_type: None,
    type_length: None,
    data: DoubleCol(values),
  })
  self
}

///|
/// Add a UTF-8 `STRING` (`BYTE_ARRAY` + `STRING` logical / `UTF8` converted) column.
pub fn TableBuilder::add_string(
  self : TableBuilder,
  name : String,
  values : Array[String?],
  nullable~ : Bool = true,
) -> TableBuilder {
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::ByteArray,
    logical_type: Some(@format.LogicalType::String),
    converted_type: Some(@format.ConvertedType::Utf8),
    type_length: None,
    data: StringCol(values),
  })
  self
}

///|
/// Add a raw `BYTE_ARRAY` binary column.
pub fn TableBuilder::add_binary(
  self : TableBuilder,
  name : String,
  values : Array[Bytes?],
  nullable~ : Bool = true,
) -> TableBuilder {
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::ByteArray,
    logical_type: None,
    converted_type: None,
    type_length: None,
    data: BinaryCol(values),
  })
  self
}

///|
/// Add a `FIXED_LEN_BYTE_ARRAY` column with fixed byte width `fixed_len`.
pub fn TableBuilder::add_fixed_binary(
  self : TableBuilder,
  name : String,
  fixed_len : Int32,
  values : Array[Bytes?],
  nullable~ : Bool = true,
) -> TableBuilder {
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::FixedLenByteArray,
    logical_type: None,
    converted_type: None,
    type_length: Some(fixed_len),
    data: FixedBinaryCol(fixed_len, values),
  })
  self
}

///|
/// Validate all columns (equal row counts, non-nullability, unique names,
/// and fixed binary widths) and construct a `Table`.
pub fn TableBuilder::build(self : TableBuilder) -> Table raise ParquetError {
  let seen : Map[String, Bool] = Map([])
  let mut expected_rows = 0
  for i in 0..<self.columns.length() {
    let col = self.columns[i]
    if col.name.length() == 0 {
      raise InvalidArgument("column name cannot be empty")
    }
    if seen.contains(col.name) {
      raise SchemaMismatch("duplicate column name: " + col.name)
    }
    seen[col.name] = true
    let len = col.data.length()
    if i == 0 {
      expected_rows = len
    } else if len != expected_rows {
      raise SchemaMismatch(
        "column '" +
        col.name +
        "' has " +
        len.to_string() +
        " rows, expected " +
        expected_rows.to_string(),
      )
    }
    if !col.nullable && col.data.null_count() > 0 {
      raise SchemaMismatch(
        "non-nullable column '" + col.name + "' contains NULL values",
      )
    }
    match col.data {
      FixedBinaryCol(flen, arr) => {
        if flen <= 0 {
          raise InvalidArgument(
            "fixed_len must be > 0 for column '" + col.name + "'",
          )
        }
        for item in arr {
          match item {
            Some(b) =>
              if b.length() != flen {
                raise SchemaMismatch(
                  "fixed binary column '" +
                  col.name +
                  "' value length " +
                  b.length().to_string() +
                  " != " +
                  flen.to_string(),
                )
              }
            None => ()
          }
        }
      }
      _ => ()
    }
  }
  { columns: self.columns, num_rows: expected_rows, }
}
