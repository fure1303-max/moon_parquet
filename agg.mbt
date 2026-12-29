///|
/// Aggregation operation supported by `Table::group_by`.
#derive(Eq, @debug.Debug)
pub(all) enum AggOp {
  Count
  CountNonNull
  Sum
  Avg
  Min
  Max
}

///|
/// Specification for a single aggregated output column in `Table::group_by`.
#derive(Eq, @debug.Debug)
pub(all) struct AggSpec {
  column : String
  op : AggOp
  alias_name : String
}

///|
/// Count all rows in each group (including `NULL` values).
pub fn AggSpec::count(alias_name : String) -> AggSpec {
  { column: "*", op: Count, alias_name, }
}

///|
/// Count non-`NULL` values in `col` for each group.
pub fn AggSpec::count_non_null(col : String, alias_name : String) -> AggSpec {
  { column: col, op: CountNonNull, alias_name, }
}

///|
/// Sum non-`NULL` numeric values in `col` for each group.
pub fn AggSpec::sum(col : String, alias_name : String) -> AggSpec {
  { column: col, op: Sum, alias_name, }
}

///|
/// Compute the arithmetic mean of non-`NULL` numeric values in `col` for each group.
pub fn AggSpec::avg(col : String, alias_name : String) -> AggSpec {
  { column: col, op: Avg, alias_name, }
}

///|
/// Compute the minimum non-`NULL` value in `col` for each group.
pub fn AggSpec::min(col : String, alias_name : String) -> AggSpec {
  { column: col, op: Min, alias_name, }
}

///|
/// Compute the maximum non-`NULL` value in `col` for each group.
pub fn AggSpec::max(col : String, alias_name : String) -> AggSpec {
  { column: col, op: Max, alias_name, }
}

///|
fn write_group_key_part(
  sb : StringBuilder,
  data : ColumnData,
  row : Int32,
) -> Unit {
  match data {
    BoolCol(a) =>
      match a[row] {
        None => sb.write_string("N;")
        Some(true) => sb.write_string("B1;")
        Some(false) => sb.write_string("B0;")
      }
    Int32Col(a) =>
      match a[row] {
        None => sb.write_string("N;")
        Some(v) => {
          sb.write_char('I')
          sb.write_string(v.to_string())
          sb.write_char(';')
        }
      }
    Int64Col(a) =>
      match a[row] {
        None => sb.write_string("N;")
        Some(v) => {
          sb.write_char('L')
          sb.write_string(v.to_string())
          sb.write_char(';')
        }
      }
    FloatCol(a) =>
      match a[row] {
        None => sb.write_string("N;")
        Some(v) =>
          if v != v {
            sb.write_string("FNaN;")
          } else {
            let bits = if v == Float::from_double(0.0) {
              0U
            } else {
              v.reinterpret_as_uint()
            }
            sb.write_char('F')
            sb.write_string(bits.to_string())
            sb.write_char(';')
          }
      }
    DoubleCol(a) =>
      match a[row] {
        None => sb.write_string("N;")
        Some(v) =>
          if v != v {
            sb.write_string("DNaN;")
          } else {
            let bits = if v == 0.0 { 0UL } else { v.reinterpret_as_uint64() }
            sb.write_char('D')
            sb.write_string(bits.to_string())
            sb.write_char(';')
          }
      }
    StringCol(a) =>
      match a[row] {
        None => sb.write_string("N;")
        Some(s) => {
          sb.write_char('S')
          sb.write_string(s.length().to_string())
          sb.write_char(':')
          sb.write_string(s)
          sb.write_char(';')
        }
      }
    BinaryCol(a) | FixedBinaryCol(_, a) =>
      match a[row] {
        None => sb.write_string("N;")
        Some(b) => {
          sb.write_char('X')
          sb.write_string(b.length().to_string())
          sb.write_char(':')
          sb.write_string(bytes_to_hex(b))
          sb.write_char(';')
        }
      }
  }
}

///|
fn count_non_null_rows(data : ColumnData, rows : Array[Int32]) -> Int64 {
  let mut cnt = 0L
  match data {
    BoolCol(a) =>
      for r in rows {
        if a[r] is Some(_) {
          cnt += 1L
        }
      }
    Int32Col(a) =>
      for r in rows {
        if a[r] is Some(_) {
          cnt += 1L
        }
      }
    Int64Col(a) =>
      for r in rows {
        if a[r] is Some(_) {
          cnt += 1L
        }
      }
    FloatCol(a) =>
      for r in rows {
        if a[r] is Some(_) {
          cnt += 1L
        }
      }
    DoubleCol(a) =>
      for r in rows {
        if a[r] is Some(_) {
          cnt += 1L
        }
      }
    StringCol(a) =>
      for r in rows {
        if a[r] is Some(_) {
          cnt += 1L
        }
      }
    BinaryCol(a) =>
      for r in rows {
        if a[r] is Some(_) {
          cnt += 1L
        }
      }
    FixedBinaryCol(_, a) =>
      for r in rows {
        if a[r] is Some(_) {
          cnt += 1L
        }
      }
  }
  cnt
}

///|
fn compute_sum_column(
  col : Column,
  alias_name : String,
  group_rows : Array[Array[Int32]],
) -> Column raise ParquetError {
  let ng = group_rows.length()
  match col.data {
    Int32Col(a) => {
      let out : Array[Int64?] = Array(capacity=ng)
      for rows in group_rows {
        let mut has = false
        let mut acc = 0L
        for r in rows {
          match a[r] {
            Some(v) => {
              acc += v.to_int64()
              has = true
            }
            None => ()
          }
        }
        out.push(if has { Some(acc) } else { None })
      }
      {
        name: alias_name,
        nullable: true,
        physical_type: @format.PhysicalType::Int64,
        logical_type: None,
        converted_type: None,
        type_length: None,
        data: Int64Col(out),
      }
    }
    Int64Col(a) => {
      let out : Array[Int64?] = Array(capacity=ng)
      for rows in group_rows {
        let mut has = false
        let mut acc = 0L
        for r in rows {
          match a[r] {
            Some(v) => {
              acc += v
              has = true
            }
            None => ()
          }
        }
        out.push(if has { Some(acc) } else { None })
      }
      {
        name: alias_name,
        nullable: true,
        physical_type: @format.PhysicalType::Int64,
        logical_type: None,
        converted_type: None,
        type_length: None,
        data: Int64Col(out),
      }
    }
    FloatCol(a) => {
      let out : Array[Double?] = Array(capacity=ng)
      for rows in group_rows {
        let mut has = false
        let mut acc = 0.0
        for r in rows {
          match a[r] {
            Some(v) => {
              acc += v.to_double()
              has = true
            }
            None => ()
          }
        }
        out.push(if has { Some(acc) } else { None })
      }
      {
        name: alias_name,
        nullable: true,
        physical_type: @format.PhysicalType::Double,
        logical_type: None,
        converted_type: None,
        type_length: None,
        data: DoubleCol(out),
      }
    }
    DoubleCol(a) => {
      let out : Array[Double?] = Array(capacity=ng)
      for rows in group_rows {
        let mut has = false
        let mut acc = 0.0
        for r in rows {
          match a[r] {
            Some(v) => {
              acc += v
              has = true
            }
            None => ()
          }
        }
        out.push(if has { Some(acc) } else { None })
      }
      {
        name: alias_name,
        nullable: true,
        physical_type: @format.PhysicalType::Double,
        logical_type: None,
        converted_type: None,
        type_length: None,
        data: DoubleCol(out),
      }
    }
    _ =>
      raise InvalidArgument(
        "AggOp::Sum requires a numeric column, got " +
        col.type_label() +
        " for '" +
        col.name +
        "'",
      )
  }
}

///|
fn compute_avg_column(
  col : Column,
  alias_name : String,
  group_rows : Array[Array[Int32]],
) -> Column raise ParquetError {
  let ng = group_rows.length()
  let out : Array[Double?] = Array(capacity=ng)
  match col.data {
    Int32Col(a) =>
      for rows in group_rows {
        let mut cnt = 0
        let mut acc = 0.0
        for r in rows {
          match a[r] {
            Some(v) => {
              acc += v.to_double()
              cnt += 1
            }
            None => ()
          }
        }
        out.push(if cnt > 0 { Some(acc / cnt.to_double()) } else { None })
      }
    Int64Col(a) =>
      for rows in group_rows {
        let mut cnt = 0
        let mut acc = 0.0
        for r in rows {
          match a[r] {
            Some(v) => {
              acc += v.to_double()
              cnt += 1
            }
            None => ()
          }
        }
        out.push(if cnt > 0 { Some(acc / cnt.to_double()) } else { None })
      }
    FloatCol(a) =>
      for rows in group_rows {
        let mut cnt = 0
        let mut acc = 0.0
        for r in rows {
          match a[r] {
            Some(v) => {
              acc += v.to_double()
              cnt += 1
            }
            None => ()
          }
        }
        out.push(if cnt > 0 { Some(acc / cnt.to_double()) } else { None })
      }
    DoubleCol(a) =>
      for rows in group_rows {
        let mut cnt = 0
        let mut acc = 0.0
        for r in rows {
          match a[r] {
            Some(v) => {
              acc += v
              cnt += 1
            }
            None => ()
          }
        }
        out.push(if cnt > 0 { Some(acc / cnt.to_double()) } else { None })
      }
    _ =>
      raise InvalidArgument(
        "AggOp::Avg requires a numeric column, got " +
        col.type_label() +
        " for '" +
        col.name +
        "'",
      )
  }
  {
    name: alias_name,
    nullable: true,
    physical_type: @format.PhysicalType::Double,
    logical_type: None,
    converted_type: None,
    type_length: None,
    data: DoubleCol(out),
  }
}

///|
fn compute_minmax_column(
  col : Column,
  alias_name : String,
  group_rows : Array[Array[Int32]],
  is_max : Bool,
) -> Column {
  let ng = group_rows.length()
  let out_data : ColumnData = match col.data {
    BoolCol(a) => {
      let out : Array[Bool?] = Array(capacity=ng)
      for rows in group_rows {
        let mut best : Bool? = None
        for r in rows {
          match a[r] {
            Some(v) =>
              match best {
                None => best = Some(v)
                Some(b) =>
                  if (is_max && v && !b) || (!is_max && !v && b) {
                    best = Some(v)
                  }
              }
            None => ()
          }
        }
        out.push(best)
      }
      BoolCol(out)
    }
    Int32Col(a) => {
      let out : Array[Int32?] = Array(capacity=ng)
      for rows in group_rows {
        let mut best : Int32? = None
        for r in rows {
          match a[r] {
            Some(v) =>
              match best {
                None => best = Some(v)
                Some(b) =>
                  if (is_max && v > b) || (!is_max && v < b) {
                    best = Some(v)
                  }
              }
            None => ()
          }
        }
        out.push(best)
      }
      Int32Col(out)
    }
    Int64Col(a) => {
      let out : Array[Int64?] = Array(capacity=ng)
      for rows in group_rows {
        let mut best : Int64? = None
        for r in rows {
          match a[r] {
            Some(v) =>
              match best {
                None => best = Some(v)
                Some(b) =>
                  if (is_max && v > b) || (!is_max && v < b) {
                    best = Some(v)
                  }
              }
            None => ()
          }
        }
        out.push(best)
      }
      Int64Col(out)
    }
    FloatCol(a) => {
      let out : Array[Float?] = Array(capacity=ng)
      for rows in group_rows {
        let mut best : Float? = None
        for r in rows {
          match a[r] {
            Some(v) =>
              if v == v {
                match best {
                  None => best = Some(v)
                  Some(b) =>
                    if (is_max && v > b) || (!is_max && v < b) {
                      best = Some(v)
                    }
                }
              }
            None => ()
          }
        }
        out.push(best)
      }
      FloatCol(out)
    }
    DoubleCol(a) => {
      let out : Array[Double?] = Array(capacity=ng)
      for rows in group_rows {
        let mut best : Double? = None
        for r in rows {
          match a[r] {
            Some(v) =>
              if v == v {
                match best {
                  None => best = Some(v)
                  Some(b) =>
                    if (is_max && v > b) || (!is_max && v < b) {
                      best = Some(v)
                    }
                }
              }
            None => ()
          }
        }
        out.push(best)
      }
      DoubleCol(out)
    }
    StringCol(a) => {
      let out : Array[String?] = Array(capacity=ng)
      for rows in group_rows {
        let mut best : String? = None
        let mut best_bytes : Bytes = b""
        for r in rows {
          match a[r] {
            Some(v) => {
              let v_bytes = @utf8.encode(v[:])
              match best {
                None => {
                  best = Some(v)
                  best_bytes = v_bytes
                }
                Some(_) => {
                  let cmp = compare_bytes_unsigned(v_bytes, best_bytes)
                  if (is_max && cmp > 0) || (!is_max && cmp < 0) {
                    best = Some(v)
                    best_bytes = v_bytes
                  }
                }
              }
            }
            None => ()
          }
        }
        out.push(best)
      }
      StringCol(out)
    }
    BinaryCol(a) => {
      let out : Array[Bytes?] = Array(capacity=ng)
      for rows in group_rows {
        let mut best : Bytes? = None
        for r in rows {
          match a[r] {
            Some(v) =>
              match best {
                None => best = Some(v)
                Some(b) => {
                  let cmp = compare_bytes_unsigned(v, b)
                  if (is_max && cmp > 0) || (!is_max && cmp < 0) {
                    best = Some(v)
                  }
                }
              }
            None => ()
          }
        }
        out.push(best)
      }
      BinaryCol(out)
    }
    FixedBinaryCol(flen, a) => {
      let out : Array[Bytes?] = Array(capacity=ng)
      for rows in group_rows {
        let mut best : Bytes? = None
        for r in rows {
          match a[r] {
            Some(v) =>
              match best {
                None => best = Some(v)
                Some(b) => {
                  let cmp = compare_bytes_unsigned(v, b)
                  if (is_max && cmp > 0) || (!is_max && cmp < 0) {
                    best = Some(v)
                  }
                }
              }
            None => ()
          }
        }
        out.push(best)
      }
      FixedBinaryCol(flen, out)
    }
  }
  { ..col, name: alias_name, nullable: true, data: out_data, }
}

///|
/// Group rows by `group_cols` (preserving deterministic first-seen group key
/// ordering) and compute columnar aggregations specified in `aggs`.
///
/// - Multi-column group keys are supported across all column types (`Bool`,
///   `Int32`, `Int64`, `Float`, `Double`, `String`, `Binary`, `FixedBinary`,
///   and `Null`).
/// - `Null` values are skipped in `CountNonNull`, `Sum`, `Avg`, `Min`, and
///   `Max`; if all values in a group are `Null`, `Sum`/`Avg`/`Min`/`Max`
///   produce `Null`. `Count` counts all rows in the group.
/// - When `group_cols` is empty, performs a global aggregation over the entire
///   table (returning 1 summary row even for an empty table, matching SQL).
/// - The returned `Table` carries complete Parquet schema metadata and can be
///   formatted with `pretty_table`/`to_csv`/`to_json` or written directly via
///   `write_parquet`.
pub fn Table::group_by(
  self : Table,
  group_cols : Array[String],
  aggs : Array[AggSpec],
) -> Table raise ParquetError {
  if group_cols.length() == 0 && aggs.length() == 0 {
    raise InvalidArgument(
      "group_by requires at least one group column or aggregation",
    )
  }
  // 1. Validate group columns & output column name uniqueness
  let out_names : Map[String, Bool] = Map([])
  let resolved_group_cols : Array[Column] = Array(capacity=group_cols.length())
  for name in group_cols {
    match self.column(name) {
      Some(col) => {
        if out_names.contains(name) {
          raise SchemaMismatch("duplicate output column name: " + name)
        }
        out_names[name] = true
        resolved_group_cols.push(col)
      }
      None => raise ColumnNotFound(name)
    }
  }
  // 2. Validate aggregation specs & resolve target columns
  let resolved_agg_cols : Array[Column?] = Array(capacity=aggs.length())
  for spec in aggs {
    if spec.alias_name.length() == 0 {
      raise InvalidArgument("aggregation alias_name cannot be empty")
    }
    if out_names.contains(spec.alias_name) {
      raise SchemaMismatch("duplicate output column name: " + spec.alias_name)
    }
    out_names[spec.alias_name] = true
    match spec.op {
      Count =>
        if spec.column != "" && spec.column != "*" {
          match self.column(spec.column) {
            Some(c) => resolved_agg_cols.push(Some(c))
            None => raise ColumnNotFound(spec.column)
          }
        } else {
          resolved_agg_cols.push(None)
        }
      CountNonNull | Sum | Avg | Min | Max =>
        match self.column(spec.column) {
          Some(c) => {
            if spec.op is (Sum | Avg) && !is_numeric_column(c.data) {
              raise InvalidArgument(
                "Sum/Avg requires a numeric column, got " +
                c.type_label() +
                " for '" +
                c.name +
                "'",
              )
            }
            resolved_agg_cols.push(Some(c))
          }
          None => raise ColumnNotFound(spec.column)
        }
    }
  }
  // 3. Partition rows into deterministic first-seen groups
  let first_rows : Array[Int32] = []
  let group_rows : Array[Array[Int32]] = []
  if resolved_group_cols.length() == 0 {
    let all_rows : Array[Int32] = Array(capacity=self.num_rows)
    for r in 0..<self.num_rows {
      all_rows.push(r)
    }
    group_rows.push(all_rows)
  } else {
    let key_to_group : Map[String, Int32] = Map([])
    for r in 0..<self.num_rows {
      let sb = StringBuilder()
      for gcol in resolved_group_cols {
        write_group_key_part(sb, gcol.data, r)
      }
      let key = sb.to_string()
      match key_to_group.get(key) {
        Some(gid) => group_rows[gid].push(r)
        None => {
          let gid = group_rows.length()
          key_to_group[key] = gid
          first_rows.push(r)
          group_rows.push([r])
        }
      }
    }
  }
  // 4. Materialize output group key columns + aggregated columns
  let out_cols : Array[Column] = Array(
    capacity=resolved_group_cols.length() + aggs.length(),
  )
  for gcol in resolved_group_cols {
    out_cols.push({ ..gcol, data: take_column_data(gcol.data, first_rows), })
  }
  for i in 0..<aggs.length() {
    let spec = aggs[i]
    let agg_col = match spec.op {
      Count => {
        let out : Array[Int64?] = Array(capacity=group_rows.length())
        for rows in group_rows {
          out.push(Some(rows.length().to_int64()))
        }
        {
          name: spec.alias_name,
          nullable: false,
          physical_type: @format.PhysicalType::Int64,
          logical_type: None,
          converted_type: None,
          type_length: None,
          data: Int64Col(out),
        }
      }
      CountNonNull => {
        let src = resolved_agg_cols[i].unwrap()
        let out : Array[Int64?] = Array(capacity=group_rows.length())
        for rows in group_rows {
          out.push(Some(count_non_null_rows(src.data, rows)))
        }
        {
          name: spec.alias_name,
          nullable: false,
          physical_type: @format.PhysicalType::Int64,
          logical_type: None,
          converted_type: None,
          type_length: None,
          data: Int64Col(out),
        }
      }
      Sum =>
        compute_sum_column(
          resolved_agg_cols[i].unwrap(),
          spec.alias_name,
          group_rows,
        )
      Avg =>
        compute_avg_column(
          resolved_agg_cols[i].unwrap(),
          spec.alias_name,
          group_rows,
        )
      Min =>
        compute_minmax_column(
          resolved_agg_cols[i].unwrap(),
          spec.alias_name,
          group_rows,
          false,
        )
      Max =>
        compute_minmax_column(
          resolved_agg_cols[i].unwrap(),
          spec.alias_name,
          group_rows,
          true,
        )
    }
    out_cols.push(agg_col)
  }
  { columns: out_cols, num_rows: group_rows.length(), }
}
