///|
/// Flattened descriptor for a leaf column in a Parquet schema, including
/// Dremel `max_def_level` and `max_rep_level`.
#derive(Eq, @debug.Debug)
pub(all) struct ColumnDescriptor {
  column_index : Int32
  name : String
  path : Array[String]
  dotted_name : String
  physical_type : PhysicalType
  type_length : Int32?
  repetition_type : FieldRepetitionType
  converted_type : ConvertedType?
  logical_type : LogicalType?
  scale : Int32?
  precision : Int32?
  max_def_level : Int32
  max_rep_level : Int32
}

///|
/// Resolved Parquet schema descriptor containing all leaf columns in file order.
#derive(Eq, @debug.Debug)
pub(all) struct SchemaDescriptor {
  root_name : String
  columns : Array[ColumnDescriptor]
}

///|
/// Return the number of leaf columns in this schema.
pub fn SchemaDescriptor::num_columns(self : SchemaDescriptor) -> Int32 {
  self.columns.length()
}

///|
/// Return the leaf `ColumnDescriptor` at `idx`.
pub fn SchemaDescriptor::column(
  self : SchemaDescriptor,
  idx : Int32,
) -> ColumnDescriptor {
  self.columns[idx]
}

///|
/// Find a column index by its dotted path (e.g. `"meta.a"`) or leaf name.
pub fn SchemaDescriptor::find_column(
  self : SchemaDescriptor,
  name : String,
) -> Int32? {
  for i in 0..<self.columns.length() {
    if self.columns[i].dotted_name == name {
      return Some(i)
    }
  }
  for i in 0..<self.columns.length() {
    if self.columns[i].name == name {
      return Some(i)
    }
  }
  None
}

///|
fn join_dot_path(path : Array[String]) -> String {
  let sb = StringBuilder()
  for i in 0..<path.length() {
    if i > 0 {
      sb.write_char('.')
    }
    sb.write_string(path[i])
  }
  sb.to_string()
}

///|
fn copy_path_with(prefix : Array[String], seg : String) -> Array[String] {
  let next : Array[String] = Array(capacity=prefix.length() + 1)
  for s in prefix {
    next.push(s)
  }
  next.push(seg)
  next
}

///|
fn visit_schema_children(
  schema : Array[SchemaElement],
  cursor : Ref[Int32],
  count : Int32,
  prefix : Array[String],
  def_level : Int32,
  rep_level : Int32,
  out : Array[ColumnDescriptor],
) -> Unit raise FormatError {
  for _ in 0..<count {
    if cursor.val >= schema.length() {
      raise InvalidSchema("unexpected end of schema elements")
    }
    let elem = schema[cursor.val]
    cursor.val += 1
    let rep = match elem.repetition_type {
      Some(r) => r
      None =>
        raise InvalidSchema(
          "missing repetition_type on non-root schema element: " + elem.name,
        )
    }
    let (next_def, next_rep) = match rep {
      Required => (def_level, rep_level)
      Optional => (def_level + 1, rep_level)
      Repeated => (def_level + 1, rep_level + 1)
    }
    let cur_path = copy_path_with(prefix, elem.name)
    match (elem.physical_type, elem.num_children) {
      (None, Some(n)) => {
        if n < 0 {
          raise InvalidSchema("negative num_children on group: " + elem.name)
        }
        visit_schema_children(
          schema, cursor, n, cur_path, next_def, next_rep, out,
        )
      }
      (Some(pt), None) => {
        let dotted_name = join_dot_path(cur_path)
        out.push({
          column_index: out.length(),
          name: elem.name,
          path: cur_path,
          dotted_name,
          physical_type: pt,
          type_length: elem.type_length,
          repetition_type: rep,
          converted_type: elem.converted_type,
          logical_type: elem.logical_type,
          scale: elem.scale,
          precision: elem.precision,
          max_def_level: next_def,
          max_rep_level: next_rep,
        })
      }
      (Some(pt), Some(n)) =>
        if n == 0 {
          let dotted_name = join_dot_path(cur_path)
          out.push({
            column_index: out.length(),
            name: elem.name,
            path: cur_path,
            dotted_name,
            physical_type: pt,
            type_length: elem.type_length,
            repetition_type: rep,
            converted_type: elem.converted_type,
            logical_type: elem.logical_type,
            scale: elem.scale,
            precision: elem.precision,
            max_def_level: next_def,
            max_rep_level: next_rep,
          })
        } else {
          raise InvalidSchema(
            "leaf schema element cannot have children: " + elem.name,
          )
        }
      (None, None) => ()
    }
  }
}

///|
/// Build a `SchemaDescriptor` from Parquet's flat pre-order `SchemaElement` list,
/// computing Dremel `max_def_level` and `max_rep_level` for every leaf column.
pub fn build_schema_descriptor(
  schema : Array[SchemaElement],
) -> SchemaDescriptor raise FormatError {
  if schema.length() == 0 {
    raise InvalidSchema("empty schema")
  }
  let root = schema[0]
  if root.physical_type is Some(_) {
    raise InvalidSchema("root schema element must be a group")
  }
  let root_children = match root.num_children {
    Some(n) => {
      if n < 0 {
        raise InvalidSchema("root schema element has negative num_children")
      }
      n
    }
    None => 0
  }
  let cursor : Ref[Int32] = { val: 1, }
  let columns : Array[ColumnDescriptor] = []
  visit_schema_children(schema, cursor, root_children, [], 0, 0, columns)
  if cursor.val != schema.length() {
    raise InvalidSchema("trailing unreferenced schema elements")
  }
  { root_name: root.name, columns, }
}

///|
fn format_logical_type(lt : LogicalType) -> String {
  match lt {
    String => "STRING"
    Map => "MAP"
    List => "LIST"
    Enum => "ENUM"
    Decimal(scale~, precision~) =>
      "DECIMAL(" + precision.to_string() + "," + scale.to_string() + ")"
    Date => "DATE"
    Time(is_adjusted_to_utc~, unit~) => {
      let u = match unit {
        Millis => "MILLIS"
        Micros => "MICROS"
        Nanos => "NANOS"
      }
      "TIME(isAdjustedToUTC=" + is_adjusted_to_utc.to_string() + "," + u + ")"
    }
    Timestamp(is_adjusted_to_utc~, unit~) => {
      let u = match unit {
        Millis => "MILLIS"
        Micros => "MICROS"
        Nanos => "NANOS"
      }
      "TIMESTAMP(isAdjustedToUTC=" +
      is_adjusted_to_utc.to_string() +
      "," +
      u +
      ")"
    }
    Integer(bit_width~, is_signed~) =>
      "INT(" + bit_width.to_string() + "," + is_signed.to_string() + ")"
    Unknown => "UNKNOWN"
    Json => "JSON"
    Bson => "BSON"
    Uuid => "UUID"
    Float16 => "FLOAT16"
  }
}

///|
fn write_indent(sb : StringBuilder, depth : Int32) -> Unit {
  for _ in 0..<depth {
    sb.write_string("  ")
  }
}

///|
fn format_schema_children(
  schema : Array[SchemaElement],
  cursor : Ref[Int32],
  count : Int32,
  depth : Int32,
  sb : StringBuilder,
) -> Unit {
  for _ in 0..<count {
    if cursor.val >= schema.length() {
      return
    }
    let elem = schema[cursor.val]
    cursor.val += 1
    write_indent(sb, depth)
    match elem.repetition_type {
      Some(Required) => sb.write_string("required ")
      Some(Optional) => sb.write_string("optional ")
      Some(Repeated) => sb.write_string("repeated ")
      None => ()
    }
    match elem.physical_type {
      None => {
        sb.write_string("group ")
        sb.write_string(elem.name)
        match elem.logical_type {
          Some(lt) => {
            sb.write_string(" (")
            sb.write_string(format_logical_type(lt))
            sb.write_string(")")
          }
          None => ()
        }
        sb.write_string(" {\n")
        let n = match elem.num_children {
          Some(c) => c
          None => 0
        }
        format_schema_children(schema, cursor, n, depth + 1, sb)
        write_indent(sb, depth)
        sb.write_string("}\n")
      }
      Some(pt) => {
        sb.write_string(pt.to_string())
        match elem.type_length {
          Some(len) => {
            sb.write_char('(')
            sb.write_string(len.to_string())
            sb.write_char(')')
          }
          None => ()
        }
        sb.write_char(' ')
        sb.write_string(elem.name)
        match elem.logical_type {
          Some(lt) => {
            sb.write_string(" (")
            sb.write_string(format_logical_type(lt))
            sb.write_string(")")
          }
          None => ()
        }
        sb.write_string(";\n")
      }
    }
  }
}

///|
/// Format the Parquet schema tree as a human-readable message schema string.
pub fn SchemaDescriptor::format_tree(
  self : SchemaDescriptor,
  meta : FileMetaData,
) -> String {
  let sb = StringBuilder()
  if meta.schema.length() == 0 {
    sb.write_string("message ")
    sb.write_string(self.root_name)
    sb.write_string(" {\n}\n")
    return sb.to_string()
  }
  let root = meta.schema[0]
  sb.write_string("message ")
  sb.write_string(root.name)
  sb.write_string(" {\n")
  let cursor : Ref[Int32] = { val: 1, }
  let root_children = match root.num_children {
    Some(n) => n
    None => 0
  }
  format_schema_children(meta.schema, cursor, root_children, 1, sb)
  sb.write_string("}\n")
  sb.to_string()
}
