///|
/// Real Google Dremel Nested Schema Shredding & Record Reassembly for Apache Parquet.
///
/// Supports arbitrary combinations of:
/// - Optional & required structs (nested to arbitrary depth)
/// - 3-level standard Parquet `LIST` (PyArrow / Spark / DuckDB default),
///   2-level legacy `LIST`, and direct `REPEATED` fields
/// - Standard Parquet `MAP` (`key_value` repeated group)
/// - Exact distinction between `Null` list, empty `List([])`, and `List([Null])`
/// - Multi-level nested lists (`List<List<Int64>>`), `List<Struct<...>>`,
///   `Map<String, Int64>`, `Map<String, List<Struct<...>>>`, etc.

///|
/// Recursive nested record value corresponding to a Parquet Dremel schema tree.
#derive(Eq, @debug.Debug)
pub(all) enum NestedValue {
  Null
  Primitive(Value)
  List(Array[NestedValue])
  Struct(Array[(String, NestedValue)])
  Map(Array[(NestedValue, NestedValue)])
}

///|
/// Convert a `NestedValue` into a structured `Json` value.
pub fn NestedValue::to_json_value(self : NestedValue) -> Json {
  match self {
    Null => Json::null()
    Primitive(v) => value_to_json(v)
    List(items) => {
      let arr : Array[Json] = Array(capacity=items.length())
      for item in items {
        arr.push(item.to_json_value())
      }
      Json::array(arr)
    }
    Struct(fields) => {
      let obj : Map[String, Json] = Map([])
      for pair in fields {
        let (k, v) = pair
        obj[k] = v.to_json_value()
      }
      Json::object(obj)
    }
    Map(entries) => {
      let obj : Map[String, Json] = Map([])
      for pair in entries {
        let (k, v) = pair
        let key_str = match k {
          Primitive(String(s)) => s
          Primitive(pv) => pv.to_display_string()
          Null => "null"
          _ => k.to_json()
        }
        obj[key_str] = v.to_json_value()
      }
      Json::object(obj)
    }
  }
}

///|
/// Serialize a `NestedValue` as a compact JSON string.
pub fn NestedValue::to_json(self : NestedValue) -> String {
  self.to_json_value().stringify()
}

///|
/// A single Dremel-shredded leaf column containing its nullable value array
/// aligned 1:1 with its definition levels and repetition levels.
#derive(Eq, @debug.Debug)
pub(all) struct ShreddedColumn {
  descriptor : @format.ColumnDescriptor
  data : ColumnData
  def_levels : Array[Int32]
  rep_levels : Array[Int32]
}

///|
/// Declarative schema field builder for constructing spec-compliant Parquet
/// nested `Array[@format.SchemaElement]` schemas (3-level LIST, canonical MAP,
/// nested Structs, and typed Primitives).
#derive(Eq, @debug.Debug)
pub(all) enum NestedField {
  Primitive(
    name~ : String,
    physical_type~ : @format.PhysicalType,
    repetition~ : @format.FieldRepetitionType,
    logical_type~ : @format.LogicalType?,
    converted_type~ : @format.ConvertedType?,
    type_length~ : Int32?,
  )
  Struct(
    name~ : String,
    repetition~ : @format.FieldRepetitionType,
    fields~ : Array[NestedField],
  )
  List(
    name~ : String,
    repetition~ : @format.FieldRepetitionType,
    element~ : NestedField,
  )
  Map(
    name~ : String,
    repetition~ : @format.FieldRepetitionType,
    key~ : NestedField,
    value~ : NestedField,
  )
}

///|
fn emit_nested_field_schema(
  field : NestedField,
  out : Array[@format.SchemaElement],
) -> Unit {
  match field {
    Primitive(
      name~,
      physical_type~,
      repetition~,
      logical_type~,
      converted_type~,
      type_length~,
    ) => {
      let (scale_opt, prec_opt) : (Int32?, Int32?) = match logical_type {
        Some(@format.LogicalType::Decimal(scale~, precision~)) =>
          (Some(scale), Some(precision))
        _ => (None, None)
      }
      out.push({
        physical_type: Some(physical_type),
        type_length,
        repetition_type: Some(repetition),
        name,
        num_children: None,
        converted_type,
        scale: scale_opt,
        precision: prec_opt,
        field_id: None,
        logical_type,
      })
    }
    Struct(name~, repetition~, fields~) => {
      out.push({
        physical_type: None,
        type_length: None,
        repetition_type: Some(repetition),
        name,
        num_children: Some(fields.length()),
        converted_type: None,
        scale: None,
        precision: None,
        field_id: None,
        logical_type: None,
      })
      for child in fields {
        emit_nested_field_schema(child, out)
      }
    }
    List(name~, repetition~, element~) => {
      // Standard 3-level Parquet LIST encoding (PyArrow / Spark / DuckDB compatible)
      out.push({
        physical_type: None,
        type_length: None,
        repetition_type: Some(repetition),
        name,
        num_children: Some(1),
        converted_type: Some(@format.ConvertedType::List),
        scale: None,
        precision: None,
        field_id: None,
        logical_type: Some(@format.LogicalType::List),
      })
      out.push({
        physical_type: None,
        type_length: None,
        repetition_type: Some(@format.FieldRepetitionType::Repeated),
        name: "list",
        num_children: Some(1),
        converted_type: None,
        scale: None,
        precision: None,
        field_id: None,
        logical_type: None,
      })
      emit_nested_field_schema(element, out)
    }
    Map(name~, repetition~, key~, value~) => {
      // Standard Parquet MAP encoding
      out.push({
        physical_type: None,
        type_length: None,
        repetition_type: Some(repetition),
        name,
        num_children: Some(1),
        converted_type: Some(@format.ConvertedType::Map),
        scale: None,
        precision: None,
        field_id: None,
        logical_type: Some(@format.LogicalType::Map),
      })
      out.push({
        physical_type: None,
        type_length: None,
        repetition_type: Some(@format.FieldRepetitionType::Repeated),
        name: "key_value",
        num_children: Some(2),
        converted_type: Some(@format.ConvertedType::MapKeyValue),
        scale: None,
        precision: None,
        field_id: None,
        logical_type: None,
      })
      emit_nested_field_schema(key, out)
      emit_nested_field_schema(value, out)
    }
  }
}

///|
/// Build a flat pre-order Parquet `Array[@format.SchemaElement]` from a list of
/// top-level `NestedField` definitions.
pub fn build_nested_schema(
  fields : Array[NestedField],
  root_name~ : String = "schema",
) -> Array[@format.SchemaElement] {
  let out : Array[@format.SchemaElement] = []
  out.push({
    physical_type: None,
    type_length: None,
    repetition_type: None,
    name: root_name,
    num_children: Some(fields.length()),
    converted_type: None,
    scale: None,
    precision: None,
    field_id: None,
    logical_type: None,
  })
  for f in fields {
    emit_nested_field_schema(f, out)
  }
  out
}

///|
priv struct RawSchemaNode {
  elem : @format.SchemaElement
  children : Array[RawSchemaNode]
}

///|
fn parse_raw_schema_node(
  schema : Array[@format.SchemaElement],
  cursor : Ref[Int32],
) -> RawSchemaNode raise ParquetError {
  if cursor.val >= schema.length() {
    raise Format("unexpected end of schema elements")
  }
  let elem = schema[cursor.val]
  cursor.val += 1
  let children : Array[RawSchemaNode] = []
  match (elem.physical_type, elem.num_children) {
    (None, Some(n)) => {
      if n < 0 {
        raise Format("negative num_children on schema group: " + elem.name)
      }
      for _ in 0..<n {
        children.push(parse_raw_schema_node(schema, cursor))
      }
    }
    (Some(_), Some(n)) if n > 0 =>
      raise Format("leaf schema element cannot have children: " + elem.name)
    _ => ()
  }
  { elem, children, }
}

///|
priv enum DremelNodeKind {
  Leaf(Int32, @format.ColumnDescriptor)
  Struct(Array[DremelNode])
  List(DremelNode, Int32, Int32) // (element, repeated_def, repeated_rep)
  Map(DremelNode, DremelNode?, Int32, Int32) // (key, value?, repeated_def, repeated_rep)
}

///|
priv struct DremelNode {
  name : String
  repetition : @format.FieldRepetitionType
  def_level : Int32
  leaf_start : Int32
  leaf_end : Int32
  kind : DremelNodeKind
}

///|
fn is_list_annotation(elem : @format.SchemaElement) -> Bool {
  elem.logical_type is Some(@format.LogicalType::List) ||
  elem.converted_type is Some(@format.ConvertedType::List)
}

///|
fn is_map_annotation(elem : @format.SchemaElement) -> Bool {
  elem.logical_type is Some(@format.LogicalType::Map) ||
  elem.converted_type is Some(@format.ConvertedType::Map) ||
  elem.converted_type is Some(@format.ConvertedType::MapKeyValue)
}

///|
fn build_dremel_inner_node(
  raw : RawSchemaNode,
  desc_list : Array[@format.ColumnDescriptor],
  leaf_cursor : Ref[Int32],
  node_rep_type : @format.FieldRepetitionType,
  node_def : Int32,
  node_rep : Int32,
) -> DremelNode raise ParquetError {
  let elem = raw.elem
  let leaf_start = leaf_cursor.val
  match elem.physical_type {
    Some(_) => {
      if leaf_cursor.val >= desc_list.length() {
        raise Format("leaf column cursor overflow for: " + elem.name)
      }
      let idx = leaf_cursor.val
      let desc = desc_list[idx]
      leaf_cursor.val += 1
      {
        name: elem.name,
        repetition: node_rep_type,
        def_level: node_def,
        leaf_start,
        leaf_end: leaf_cursor.val,
        kind: Leaf(idx, desc),
      }
    }
    None => {
      // Check LIST annotation
      if is_list_annotation(elem) && raw.children.length() == 1 {
        let rep_child = raw.children[0]
        if rep_child.elem.repetition_type
          is Some(@format.FieldRepetitionType::Repeated) {
          let repeated_def = node_def + 1
          let repeated_rep = node_rep + 1
          // Parquet LogicalTypes spec 3-level vs 2-level LIST rule:
          let is_three_level = rep_child.elem.physical_type is None &&
            rep_child.children.length() == 1 &&
            rep_child.elem.name != "array" &&
            rep_child.elem.name != elem.name + "_tuple"
          let element_node = if is_three_level {
            build_dremel_node(
              rep_child.children[0],
              desc_list,
              leaf_cursor,
              repeated_def,
              repeated_rep,
            )
          } else {
            build_dremel_inner_node(
              rep_child,
              desc_list,
              leaf_cursor,
              @format.FieldRepetitionType::Required,
              repeated_def,
              repeated_rep,
            )
          }
          return {
            name: elem.name,
            repetition: node_rep_type,
            def_level: node_def,
            leaf_start,
            leaf_end: leaf_cursor.val,
            kind: List(element_node, repeated_def, repeated_rep),
          }
        }
      }
      // Check MAP annotation
      if is_map_annotation(elem) && raw.children.length() == 1 {
        let kv_child = raw.children[0]
        if kv_child.elem.repetition_type
          is Some(@format.FieldRepetitionType::Repeated) &&
          kv_child.elem.physical_type is None &&
          (kv_child.children.length() == 1 || kv_child.children.length() == 2) {
          let repeated_def = node_def + 1
          let repeated_rep = node_rep + 1
          let key_node = build_dremel_node(
            kv_child.children[0],
            desc_list,
            leaf_cursor,
            repeated_def,
            repeated_rep,
          )
          let val_node : DremelNode? = if kv_child.children.length() == 2 {
            Some(
              build_dremel_node(
                kv_child.children[1],
                desc_list,
                leaf_cursor,
                repeated_def,
                repeated_rep,
              ),
            )
          } else {
            None
          }
          return {
            name: elem.name,
            repetition: node_rep_type,
            def_level: node_def,
            leaf_start,
            leaf_end: leaf_cursor.val,
            kind: Map(key_node, val_node, repeated_def, repeated_rep),
          }
        }
      }
      // Regular Struct group
      let fields : Array[DremelNode] = Array(capacity=raw.children.length())
      for child in raw.children {
        fields.push(
          build_dremel_node(child, desc_list, leaf_cursor, node_def, node_rep),
        )
      }
      {
        name: elem.name,
        repetition: node_rep_type,
        def_level: node_def,
        leaf_start,
        leaf_end: leaf_cursor.val,
        kind: Struct(fields),
      }
    }
  }
}

///|
fn build_dremel_node(
  raw : RawSchemaNode,
  desc_list : Array[@format.ColumnDescriptor],
  leaf_cursor : Ref[Int32],
  parent_def : Int32,
  parent_rep : Int32,
) -> DremelNode raise ParquetError {
  let elem = raw.elem
  let rep = match elem.repetition_type {
    Some(r) => r
    None =>
      raise Format("missing repetition_type on schema element: " + elem.name)
  }
  match rep {
    @format.FieldRepetitionType::Required =>
      build_dremel_inner_node(
        raw, desc_list, leaf_cursor, rep, parent_def, parent_rep,
      )
    @format.FieldRepetitionType::Optional =>
      build_dremel_inner_node(
        raw,
        desc_list,
        leaf_cursor,
        rep,
        parent_def + 1,
        parent_rep,
      )
    @format.FieldRepetitionType::Repeated => {
      // Direct repeated field (not wrapped in a LIST parent group)
      let leaf_start = leaf_cursor.val
      let repeated_def = parent_def + 1
      let repeated_rep = parent_rep + 1
      let inner = build_dremel_inner_node(
        raw,
        desc_list,
        leaf_cursor,
        @format.FieldRepetitionType::Required,
        repeated_def,
        repeated_rep,
      )
      {
        name: elem.name,
        repetition: @format.FieldRepetitionType::Required,
        def_level: parent_def,
        leaf_start,
        leaf_end: leaf_cursor.val,
        kind: List(inner, repeated_def, repeated_rep),
      }
    }
  }
}

///|
fn build_dremel_tree(
  schema : Array[@format.SchemaElement],
) -> (DremelNode, @format.SchemaDescriptor) raise ParquetError {
  let desc = @format.build_schema_descriptor(schema) catch {
    err => raise format_err_to_parquet(err)
  }
  let cursor : Ref[Int32] = { val: 0, }
  let raw_root = parse_raw_schema_node(schema, cursor)
  if cursor.val != schema.length() {
    raise Format("trailing unreferenced schema elements")
  }
  let leaf_cursor : Ref[Int32] = { val: 0, }
  let fields : Array[DremelNode] = Array(capacity=raw_root.children.length())
  for child in raw_root.children {
    fields.push(build_dremel_node(child, desc.columns, leaf_cursor, 0, 0))
  }
  if leaf_cursor.val != desc.columns.length() {
    raise Format("Dremel tree leaf count mismatch with SchemaDescriptor")
  }
  let root : DremelNode = {
    name: raw_root.elem.name,
    repetition: @format.FieldRepetitionType::Required,
    def_level: 0,
    leaf_start: 0,
    leaf_end: desc.columns.length(),
    kind: Struct(fields),
  }
  (root, desc)
}

///|
fn push_null_to_column_data(data : ColumnData) -> Unit {
  match data {
    BoolCol(a) => a.push(None)
    Int32Col(a) => a.push(None)
    Int64Col(a) => a.push(None)
    FloatCol(a) => a.push(None)
    DoubleCol(a) => a.push(None)
    StringCol(a) => a.push(None)
    BinaryCol(a) => a.push(None)
    FixedBinaryCol(_, a) => a.push(None)
  }
}

///|
fn push_value_to_column_data(
  data : ColumnData,
  val : Value,
  col_name : String,
) -> Unit raise ParquetError {
  match (data, val) {
    (BoolCol(a), Bool(v)) => a.push(Some(v))
    (Int32Col(a), Int32(v)) => a.push(Some(v))
    (Int64Col(a), Int64(v)) => a.push(Some(v))
    (Int64Col(a), Int32(v)) => a.push(Some(v.to_int64()))
    (FloatCol(a), Float(v)) => a.push(Some(v))
    (DoubleCol(a), Double(v)) => a.push(Some(v))
    (DoubleCol(a), Float(v)) => a.push(Some(v.to_double()))
    (StringCol(a), String(v)) => a.push(Some(v))
    (StringCol(a), Binary(b)) => a.push(Some(@utf8.decode_lossy(b[:])))
    (BinaryCol(a), Binary(v)) => a.push(Some(v))
    (BinaryCol(a), String(s)) => a.push(Some(@utf8.encode(s[:])))
    (BinaryCol(a), FixedBinary(v)) => a.push(Some(v))
    (FixedBinaryCol(flen, a), FixedBinary(v))
    | (FixedBinaryCol(flen, a), Binary(v)) => {
      if v.length() != flen {
        raise SchemaMismatch(
          "fixed binary length mismatch for '" +
          col_name +
          "': expected " +
          flen.to_string() +
          ", got " +
          v.length().to_string(),
        )
      }
      a.push(Some(v))
    }
    _ =>
      raise SchemaMismatch(
        "value type mismatch while shredding leaf column '" + col_name + "'",
      )
  }
}

///|
fn emit_subtree_null(
  node : DremelNode,
  cols : Array[ShreddedColumn],
  rep_level : Int32,
  def_level : Int32,
) -> Unit {
  for c in node.leaf_start..<node.leaf_end {
    push_null_to_column_data(cols[c].data)
    cols[c].def_levels.push(def_level)
    cols[c].rep_levels.push(rep_level)
  }
}

///|
fn find_struct_field(
  pairs : Array[(String, NestedValue)],
  name : String,
) -> NestedValue? {
  for pair in pairs {
    if pair.0 == name {
      return Some(pair.1)
    }
  }
  None
}

///|
fn shred_node(
  node : DremelNode,
  value : NestedValue,
  cols : Array[ShreddedColumn],
  rep_level : Int32,
  parent_def : Int32,
) -> Unit raise ParquetError {
  match value {
    Null => {
      if node.repetition is @format.FieldRepetitionType::Required {
        raise SchemaMismatch(
          "NULL value provided for required field '" + node.name + "'",
        )
      }
      emit_subtree_null(node, cols, rep_level, parent_def)
      return
    }
    _ => ()
  }
  match node.kind {
    Leaf(col_idx, desc) =>
      match value {
        Primitive(Null) => {
          if node.repetition is @format.FieldRepetitionType::Required {
            raise SchemaMismatch(
              "NULL value provided for required leaf '" + node.name + "'",
            )
          }
          emit_subtree_null(node, cols, rep_level, parent_def)
        }
        Primitive(v) => {
          push_value_to_column_data(cols[col_idx].data, v, desc.dotted_name)
          cols[col_idx].def_levels.push(node.def_level)
          cols[col_idx].rep_levels.push(rep_level)
        }
        _ =>
          raise SchemaMismatch(
            "expected Primitive value for leaf '" + desc.dotted_name + "'",
          )
      }
    Struct(fields) =>
      match value {
        Struct(pairs) =>
          for f in fields {
            let child_val = match find_struct_field(pairs, f.name) {
              Some(v) => v
              None =>
                if f.repetition is @format.FieldRepetitionType::Optional {
                  NestedValue::Null
                } else {
                  match f.kind {
                    List(_, _, _) => NestedValue::List([])
                    Map(_, _, _, _) => NestedValue::Map([])
                    _ =>
                      raise SchemaMismatch(
                        "missing required struct field '" + f.name + "'",
                      )
                  }
                }
            }
            shred_node(f, child_val, cols, rep_level, node.def_level)
          }
        _ =>
          raise SchemaMismatch(
            "expected Struct value for group '" + node.name + "'",
          )
      }
    List(element, repeated_def, repeated_rep) =>
      match value {
        List(items) =>
          if items.length() == 0 {
            emit_subtree_null(node, cols, rep_level, node.def_level)
          } else {
            for i in 0..<items.length() {
              let item_rep = if i == 0 { rep_level } else { repeated_rep }
              shred_node(element, items[i], cols, item_rep, repeated_def)
            }
          }
        _ =>
          raise SchemaMismatch(
            "expected List value for list field '" + node.name + "'",
          )
      }
    Map(key_node, val_node_opt, repeated_def, repeated_rep) =>
      match value {
        Map(entries) =>
          if entries.length() == 0 {
            emit_subtree_null(node, cols, rep_level, node.def_level)
          } else {
            for i in 0..<entries.length() {
              let (k, v) = entries[i]
              let item_rep = if i == 0 { rep_level } else { repeated_rep }
              shred_node(key_node, k, cols, item_rep, repeated_def)
              match val_node_opt {
                Some(vn) => shred_node(vn, v, cols, item_rep, repeated_def)
                None => ()
              }
            }
          }
        _ =>
          raise SchemaMismatch(
            "expected Map value for map field '" + node.name + "'",
          )
      }
  }
}

///|
/// Shred nested records (`Array[NestedValue]`) against a Parquet `SchemaElement`
/// tree into per-leaf `ShreddedColumn`s with exact Dremel `(data, def_levels, rep_levels)`.
pub fn shred_nested_rows(
  schema : Array[@format.SchemaElement],
  rows : Array[NestedValue],
) -> Array[ShreddedColumn] raise ParquetError {
  let (root, desc) = build_dremel_tree(schema)
  let cols : Array[ShreddedColumn] = Array(capacity=desc.columns.length())
  for col_desc in desc.columns {
    cols.push({
      descriptor: col_desc,
      data: make_empty_column_data(col_desc, rows.length()),
      def_levels: [],
      rep_levels: [],
    })
  }
  for row in rows {
    shred_node(root, row, cols, 0, 0)
  }
  cols
}

///|
fn advance_subtree_cursors(
  node : DremelNode,
  cursors : FixedArray[Int32],
  cols : Array[ShreddedColumn],
) -> Unit raise ParquetError {
  for c in node.leaf_start..<node.leaf_end {
    if cursors[c] >= cols[c].def_levels.length() {
      raise Format(
        "unexpected EOF in Dremel stream for column " + c.to_string(),
      )
    }
    cursors[c] += 1
  }
}

///|
fn reassemble_node(
  node : DremelNode,
  cols : Array[ShreddedColumn],
  cursors : FixedArray[Int32],
) -> NestedValue raise ParquetError {
  if node.leaf_start >= node.leaf_end {
    // Empty group with zero leaf columns
    return match node.kind {
      Struct(_) => NestedValue::Struct([])
      List(_, _, _) => NestedValue::List([])
      Map(_, _, _, _) => NestedValue::Map([])
      Leaf(_, _) => NestedValue::Null
    }
  }
  let c0 = node.leaf_start
  let p0 = cursors[c0]
  if p0 >= cols[c0].def_levels.length() {
    raise Format(
      "unexpected end of Dremel definition levels at node '" + node.name + "'",
    )
  }
  let d0 = cols[c0].def_levels[p0]
  // Optional node NULL check: definition level strictly below this node's def_level
  if node.repetition is @format.FieldRepetitionType::Optional &&
    d0 < node.def_level {
    advance_subtree_cursors(node, cursors, cols)
    return NestedValue::Null
  }
  match node.kind {
    Leaf(col_idx, desc) => {
      let pos = cursors[col_idx]
      let d = cols[col_idx].def_levels[pos]
      cursors[col_idx] = pos + 1
      if d < desc.max_def_level {
        NestedValue::Null
      } else {
        NestedValue::Primitive(cols[col_idx].data.value_at(pos))
      }
    }
    Struct(fields) => {
      let pairs : Array[(String, NestedValue)] = Array(capacity=fields.length())
      for f in fields {
        pairs.push((f.name, reassemble_node(f, cols, cursors)))
      }
      NestedValue::Struct(pairs)
    }
    List(element, repeated_def, repeated_rep) => {
      // List is present (d0 >= node.def_level); if d0 < repeated_def, it is empty!
      if d0 < repeated_def {
        advance_subtree_cursors(node, cursors, cols)
        return NestedValue::List([])
      }
      let items : Array[NestedValue] = []
      items.push(reassemble_node(element, cols, cursors))
      let total0 = cols[c0].rep_levels.length()
      while cursors[c0] < total0 &&
            cols[c0].rep_levels[cursors[c0]] == repeated_rep {
        items.push(reassemble_node(element, cols, cursors))
      }
      NestedValue::List(items)
    }
    Map(key_node, val_node_opt, repeated_def, repeated_rep) => {
      if d0 < repeated_def {
        advance_subtree_cursors(node, cursors, cols)
        return NestedValue::Map([])
      }
      let entries : Array[(NestedValue, NestedValue)] = []
      let first_k = reassemble_node(key_node, cols, cursors)
      let first_v = match val_node_opt {
        Some(vn) => reassemble_node(vn, cols, cursors)
        None => NestedValue::Null
      }
      entries.push((first_k, first_v))
      let total0 = cols[c0].rep_levels.length()
      while cursors[c0] < total0 &&
            cols[c0].rep_levels[cursors[c0]] == repeated_rep {
        let k = reassemble_node(key_node, cols, cursors)
        let v = match val_node_opt {
          Some(vn) => reassemble_node(vn, cols, cursors)
          None => NestedValue::Null
        }
        entries.push((k, v))
      }
      NestedValue::Map(entries)
    }
  }
}

///|
/// Reassemble `num_rows` top-level `NestedValue` records from Dremel-shredded
/// leaf columns and the Parquet `SchemaElement` tree.
pub fn reassemble_nested_rows(
  schema : Array[@format.SchemaElement],
  columns : Array[ShreddedColumn],
  num_rows : Int32,
) -> Array[NestedValue] raise ParquetError {
  let (root, desc) = build_dremel_tree(schema)
  if columns.length() != desc.columns.length() {
    raise SchemaMismatch(
      "shredded column count " +
      columns.length().to_string() +
      " != schema leaf count " +
      desc.columns.length().to_string(),
    )
  }
  for c in 0..<columns.length() {
    let col = columns[c]
    if col.def_levels.length() != col.rep_levels.length() ||
      col.def_levels.length() != col.data.length() {
      raise SchemaMismatch(
        "def_levels / rep_levels / data length mismatch on leaf column " +
        col.descriptor.dotted_name,
      )
    }
  }
  let cursors = FixedArray::make(columns.length(), 0)
  let out : Array[NestedValue] = Array(capacity=num_rows)
  for _ in 0..<num_rows {
    out.push(reassemble_node(root, columns, cursors))
  }
  out
}

///|
fn read_leaf_column_chunk_with_levels(
  file_bytes : Bytes,
  chunk : @format.ColumnChunk,
  col : @format.ColumnDescriptor,
) -> ShreddedColumn raise ParquetError {
  let meta = match chunk.meta_data {
    Some(m) => m
    None =>
      raise Format(
        "column chunk missing inline ColumnMetaData: " + col.dotted_name,
      )
  }
  let total_values = meta.num_values.to_int()
  let dest = make_empty_column_data(col, total_values)
  let all_defs : Array[Int32] = Array(capacity=total_values)
  let all_reps : Array[Int32] = Array(capacity=total_values)
  if total_values == 0 {
    return {
      descriptor: col,
      data: dest,
      def_levels: all_defs,
      rep_levels: all_reps,
    }
  }
  let mut dict : DictValues? = None
  match meta.dictionary_page_offset {
    Some(dict_off_i64) if dict_off_i64 > 0L &&
      dict_off_i64 != meta.data_page_offset => {
      let dict_off = dict_off_i64.to_int()
      if dict_off < 0 || dict_off >= file_bytes.length() {
        raise Format("dictionary_page_offset out of bounds")
      }
      let (hdr, consumed) = @format.decode_page_header(
        file_bytes,
        offset=dict_off,
      ) catch {
        err => raise format_err_to_parquet(err)
      }
      let next_pos = dict_off + consumed
      if hdr.compressed_page_size < 0 ||
        next_pos + hdr.compressed_page_size > file_bytes.length() {
        raise Format("truncated dictionary page payload")
      }
      match (hdr.page_type, hdr.dictionary_page_header) {
        (@format.PageType::DictionaryPage, Some(dh)) => {
          let raw = slice_bytes(file_bytes, next_pos, hdr.compressed_page_size)
          dict = Some(
            decode_dictionary_page(
              col,
              meta.codec,
              raw,
              hdr.uncompressed_page_size,
              dh.num_values,
            ),
          )
        }
        _ =>
          raise Format(
            "expected DictionaryPage at dictionary_page_offset for column: " +
            col.dotted_name,
          )
      }
    }
    _ => ()
  }
  let mut pos = meta.data_page_offset.to_int()
  if pos < 0 || pos >= file_bytes.length() {
    raise Format(
      "data_page_offset out of bounds for column: " + col.dotted_name,
    )
  }
  let mut values_read = 0
  while values_read < total_values {
    if pos >= file_bytes.length() {
      raise Format(
        "unexpected EOF while reading pages for column: " + col.dotted_name,
      )
    }
    let (hdr, consumed) = @format.decode_page_header(file_bytes, offset=pos) catch {
      err => raise format_err_to_parquet(err)
    }
    let body_start = pos + consumed
    if hdr.compressed_page_size < 0 ||
      body_start + hdr.compressed_page_size > file_bytes.length() {
      raise Format("truncated page payload for column: " + col.dotted_name)
    }
    let raw_page = slice_bytes(file_bytes, body_start, hdr.compressed_page_size)
    pos = body_start + hdr.compressed_page_size
    match hdr.page_type {
      @format.PageType::DictionaryPage => {
        let dh = match hdr.dictionary_page_header {
          Some(d) => d
          None => raise Format("DictionaryPage missing dictionary_page_header")
        }
        dict = Some(
          decode_dictionary_page(
            col,
            meta.codec,
            raw_page,
            hdr.uncompressed_page_size,
            dh.num_values,
          ),
        )
      }
      @format.PageType::IndexPage => ()
      @format.PageType::DataPage => {
        let d_hdr = match hdr.data_page_header {
          Some(h) => h
          None => raise Format("DataPage missing data_page_header")
        }
        let n = d_hdr.num_values
        if n < 0 {
          raise Format("negative DataPage num_values")
        }
        if n == 0 {
          continue
        }
        let body = @compression.decompress(
          meta.codec,
          raw_page,
          uncompressed_size=hdr.uncompressed_page_size,
        ) catch {
          err => raise compression_err_to_parquet(err)
        }
        let mut cursor = 0
        if col.max_rep_level > 0 {
          let (reps, next_c) = decode_v1_levels(
            body,
            cursor,
            col.max_rep_level,
            d_hdr.repetition_level_encoding,
            n,
          )
          cursor = next_c
          for r in reps {
            all_reps.push(r)
          }
        } else {
          for _ in 0..<n {
            all_reps.push(0)
          }
        }
        let mut def_levels : Array[Int32]? = None
        let mut num_non_null = n
        if col.max_def_level > 0 {
          let (defs, next_c) = decode_v1_levels(
            body,
            cursor,
            col.max_def_level,
            d_hdr.definition_level_encoding,
            n,
          )
          cursor = next_c
          let mut present = 0
          for d in defs {
            all_defs.push(d)
            if d == col.max_def_level {
              present += 1
            }
          }
          num_non_null = present
          def_levels = Some(defs)
        } else {
          for _ in 0..<n {
            all_defs.push(0)
          }
        }
        let batch = decode_values_from_payload(
          col,
          d_hdr.encoding,
          body,
          cursor,
          num_non_null,
          dict,
        )
        append_decoded_page(dest, batch, def_levels, col.max_def_level, n)
        values_read += n
      }
      @format.PageType::DataPageV2 => {
        let v2 = match hdr.data_page_header_v2 {
          Some(h) => h
          None => raise Format("DataPageV2 missing data_page_header_v2")
        }
        let n = v2.num_values
        if n < 0 {
          raise Format("negative DataPageV2 num_values")
        }
        if n == 0 {
          continue
        }
        let rep_len = v2.repetition_levels_byte_length
        let def_len = v2.definition_levels_byte_length
        if rep_len < 0 || def_len < 0 || rep_len + def_len > raw_page.length() {
          raise Format("invalid rep/def level byte lengths in DataPageV2")
        }
        if col.max_rep_level > 0 {
          let bw = @encoding.bit_width_for_max(col.max_rep_level)
          let reps = @encoding.decode_rle_hybrid(
            raw_page,
            bw,
            n,
            offset=0,
            len=rep_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          for r in reps {
            all_reps.push(r)
          }
        } else {
          for _ in 0..<n {
            all_reps.push(0)
          }
        }
        let mut def_levels : Array[Int32]? = None
        let mut num_non_null = n
        if col.max_def_level > 0 {
          let bw = @encoding.bit_width_for_max(col.max_def_level)
          let defs = @encoding.decode_rle_hybrid(
            raw_page,
            bw,
            n,
            offset=rep_len,
            len=def_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          let mut present = 0
          for d in defs {
            all_defs.push(d)
            if d == col.max_def_level {
              present += 1
            }
          }
          num_non_null = present
          def_levels = Some(defs)
        } else {
          for _ in 0..<n {
            all_defs.push(0)
          }
        }
        let val_offset = rep_len + def_len
        let compressed_val_len = raw_page.length() - val_offset
        let uncompressed_val_len = hdr.uncompressed_page_size -
          rep_len -
          def_len
        if uncompressed_val_len < 0 {
          raise Format("invalid DataPageV2 uncompressed value size")
        }
        let raw_vals = slice_bytes(raw_page, val_offset, compressed_val_len)
        let val_payload = if v2.is_compressed &&
          !(meta.codec is @compression.Codec::Uncompressed) {
          @compression.decompress(
            meta.codec,
            raw_vals,
            uncompressed_size=uncompressed_val_len,
          ) catch {
            err => raise compression_err_to_parquet(err)
          }
        } else {
          raw_vals
        }
        let batch = decode_values_from_payload(
          col,
          v2.encoding,
          val_payload,
          0,
          num_non_null,
          dict,
        )
        append_decoded_page(dest, batch, def_levels, col.max_def_level, n)
        values_read += n
      }
    }
  }
  { descriptor: col, data: dest, def_levels: all_defs, rep_levels: all_reps, }
}

///|
/// Read an entire nested Apache Parquet binary (supporting arbitrary Struct,
/// List, Map, and nested combinations) and reassemble all rows into
/// `Array[NestedValue]`.
pub fn read_nested_parquet(
  bytes : Bytes,
) -> Array[NestedValue] raise ParquetError {
  let (meta, schema_desc) = read_metadata(bytes)
  let (root, _) = build_dremel_tree(meta.schema)
  let all_rows : Array[NestedValue] = Array(capacity=meta.num_rows.to_int())
  let num_leaves = schema_desc.num_columns()
  for rg in meta.row_groups {
    let rg_rows = rg.num_rows.to_int()
    if rg_rows == 0 {
      continue
    }
    if rg.columns.length() < num_leaves {
      raise Format("row group has fewer column chunks than schema leaf columns")
    }
    let shredded : Array[ShreddedColumn] = Array(capacity=num_leaves)
    for c in 0..<num_leaves {
      let col_desc = schema_desc.column(c)
      shredded.push(
        read_leaf_column_chunk_with_levels(bytes, rg.columns[c], col_desc),
      )
    }
    let cursors = FixedArray::make(num_leaves, 0)
    for _ in 0..<rg_rows {
      all_rows.push(reassemble_node(root, shredded, cursors))
    }
  }
  all_rows
}

///|
/// Serialize nested records (`Array[NestedValue]`) with an arbitrary Parquet
/// nested schema (`Array[@format.SchemaElement]`) into a spec-compliant Apache
/// Parquet binary (interoperable with PyArrow, Spark, and DuckDB).
pub fn write_nested_parquet(
  schema : Array[@format.SchemaElement],
  rows : Array[NestedValue],
  config~ : WriterConfig = WriterConfig::default(),
) -> Bytes raise ParquetError {
  if config.row_group_size <= 0 {
    raise InvalidArgument("row_group_size must be > 0")
  }
  // Validate schema tree upfront
  let (root, schema_desc) = build_dremel_tree(schema)
  let file_buf = @buffer.Buffer()
  file_buf.write_bytesview(@format.PARQUET_MAGIC[:])
  let row_groups : Array[@format.RowGroup] = []
  let total_rows = rows.length()
  let mut rg_start = 0
  let mut rg_ordinal = 0
  while rg_start < total_rows {
    let rg_end = if rg_start + config.row_group_size < total_rows {
      rg_start + config.row_group_size
    } else {
      total_rows
    }
    let rg_rows = rg_end - rg_start
    // Shred this row group's slice of nested rows
    let shredded : Array[ShreddedColumn] = Array(
      capacity=schema_desc.columns.length(),
    )
    for col_desc in schema_desc.columns {
      shredded.push({
        descriptor: col_desc,
        data: make_empty_column_data(col_desc, rg_rows),
        def_levels: [],
        rep_levels: [],
      })
    }
    for r in rg_start..<rg_end {
      shred_node(root, rows[r], shredded, 0, 0)
    }
    let rg_file_offset = file_buf.length().to_int64()
    let col_chunks : Array[@format.ColumnChunk] = Array(
      capacity=shredded.length(),
    )
    let mut rg_total_uncompressed = 0L
    let mut rg_total_compressed = 0L
    for scol in shredded {
      let desc = scol.descriptor
      let num_vals = scol.def_levels.length()
      let chunk_start_offset = file_buf.length().to_int64()
      let (stats_raw, null_cnt) = compute_chunk_statistics(
        scol.data,
        0,
        num_vals,
      )
      let stats_opt : @format.Statistics? = if config.write_statistics {
        Some(stats_raw)
      } else {
        None
      }
      let encoded = encode_chunk_values(scol.data, 0, num_vals, config.encoding)
      let mut dict_offset : Int64? = None
      let mut chunk_uncompressed = 0L
      let mut chunk_compressed = 0L
      let encodings : Array[@encoding.Encoding] = []
      let encoding_stats : Array[@format.PageEncodingStats] = []
      // Optional dictionary page
      match encoded.dict_payload {
        Some((dict_uncomp, dict_count)) => {
          dict_offset = Some(file_buf.length().to_int64())
          let dict_comp = @compression.compress(config.codec, dict_uncomp)
          let dict_hdr : @format.PageHeader = {
            page_type: @format.PageType::DictionaryPage,
            uncompressed_page_size: dict_uncomp.length(),
            compressed_page_size: dict_comp.length(),
            crc: None,
            data_page_header: None,
            dictionary_page_header: Some({
              num_values: dict_count,
              encoding: @encoding.Encoding::Plain,
              is_sorted: Some(false),
            }),
            data_page_header_v2: None,
          }
          let hdr_bytes = @format.encode_page_header(dict_hdr)
          file_buf.write_bytesview(hdr_bytes[:])
          file_buf.write_bytesview(dict_comp[:])
          chunk_uncompressed += hdr_bytes.length().to_int64() +
            dict_uncomp.length().to_int64()
          chunk_compressed += hdr_bytes.length().to_int64() +
            dict_comp.length().to_int64()
          encodings.push(@encoding.Encoding::Plain)
          encoding_stats.push({
            page_type: @format.PageType::DictionaryPage,
            encoding: @encoding.Encoding::Plain,
            count: 1,
          })
        }
        None => ()
      }
      // Data page (V1 or V2) with exact Dremel repetition & definition levels
      let data_page_offset = file_buf.length().to_int64()
      if config.data_page_v2 {
        let rep_bytes = if desc.max_rep_level > 0 {
          let bw = @encoding.bit_width_for_max(desc.max_rep_level)
          @encoding.encode_rle_hybrid(scol.rep_levels, bw)
        } else {
          b""
        }
        let def_bytes = if desc.max_def_level > 0 {
          let bw = @encoding.bit_width_for_max(desc.max_def_level)
          @encoding.encode_rle_hybrid(scol.def_levels, bw)
        } else {
          b""
        }
        let val_uncomp = encoded.data_payload
        let is_comp = !(config.codec is @compression.Codec::Uncompressed)
        let val_comp = if is_comp {
          @compression.compress(config.codec, val_uncomp)
        } else {
          val_uncomp
        }
        let page_uncomp_size = rep_bytes.length() +
          def_bytes.length() +
          val_uncomp.length()
        let page_comp_size = rep_bytes.length() +
          def_bytes.length() +
          val_comp.length()
        let data_hdr : @format.PageHeader = {
          page_type: @format.PageType::DataPageV2,
          uncompressed_page_size: page_uncomp_size,
          compressed_page_size: page_comp_size,
          crc: None,
          data_page_header: None,
          dictionary_page_header: None,
          data_page_header_v2: Some({
            num_values: num_vals,
            num_nulls: null_cnt,
            num_rows: rg_rows,
            encoding: encoded.data_encoding,
            definition_levels_byte_length: def_bytes.length(),
            repetition_levels_byte_length: rep_bytes.length(),
            is_compressed: is_comp,
            statistics: stats_opt,
          }),
        }
        let hdr_bytes = @format.encode_page_header(data_hdr)
        file_buf.write_bytesview(hdr_bytes[:])
        file_buf.write_bytesview(rep_bytes[:])
        file_buf.write_bytesview(def_bytes[:])
        file_buf.write_bytesview(val_comp[:])
        chunk_uncompressed += hdr_bytes.length().to_int64() +
          page_uncomp_size.to_int64()
        chunk_compressed += hdr_bytes.length().to_int64() +
          page_comp_size.to_int64()
        encodings.push(encoded.data_encoding)
        encoding_stats.push({
          page_type: @format.PageType::DataPageV2,
          encoding: encoded.data_encoding,
          count: 1,
        })
      } else {
        let body_buf = @buffer.Buffer()
        if desc.max_rep_level > 0 {
          let bw = @encoding.bit_width_for_max(desc.max_rep_level)
          let rep_bytes = @encoding.encode_rle_hybrid_with_len(
            scol.rep_levels,
            bw,
          )
          body_buf.write_bytesview(rep_bytes[:])
        }
        if desc.max_def_level > 0 {
          let bw = @encoding.bit_width_for_max(desc.max_def_level)
          let def_bytes = @encoding.encode_rle_hybrid_with_len(
            scol.def_levels,
            bw,
          )
          body_buf.write_bytesview(def_bytes[:])
        }
        body_buf.write_bytesview(encoded.data_payload[:])
        let body_uncomp = body_buf.to_bytes()
        let body_comp = @compression.compress(config.codec, body_uncomp)
        let data_hdr : @format.PageHeader = {
          page_type: @format.PageType::DataPage,
          uncompressed_page_size: body_uncomp.length(),
          compressed_page_size: body_comp.length(),
          crc: None,
          data_page_header: Some({
            num_values: num_vals,
            encoding: encoded.data_encoding,
            definition_level_encoding: @encoding.Encoding::Rle,
            repetition_level_encoding: @encoding.Encoding::Rle,
            statistics: stats_opt,
          }),
          dictionary_page_header: None,
          data_page_header_v2: None,
        }
        let hdr_bytes = @format.encode_page_header(data_hdr)
        file_buf.write_bytesview(hdr_bytes[:])
        file_buf.write_bytesview(body_comp[:])
        chunk_uncompressed += hdr_bytes.length().to_int64() +
          body_uncomp.length().to_int64()
        chunk_compressed += hdr_bytes.length().to_int64() +
          body_comp.length().to_int64()
        if desc.max_rep_level > 0 || desc.max_def_level > 0 {
          encodings.push(@encoding.Encoding::Rle)
        }
        encodings.push(encoded.data_encoding)
        encoding_stats.push({
          page_type: @format.PageType::DataPage,
          encoding: encoded.data_encoding,
          count: 1,
        })
      }
      let col_meta : @format.ColumnMetaData = {
        physical_type: desc.physical_type,
        encodings,
        path_in_schema: desc.path,
        codec: config.codec,
        num_values: num_vals.to_int64(),
        total_uncompressed_size: chunk_uncompressed,
        total_compressed_size: chunk_compressed,
        key_value_metadata: None,
        data_page_offset,
        index_page_offset: None,
        dictionary_page_offset: dict_offset,
        statistics: stats_opt,
        encoding_stats: Some(encoding_stats),
        bloom_filter_offset: None,
        bloom_filter_length: None,
      }
      col_chunks.push({
        file_path: None,
        file_offset: chunk_start_offset,
        meta_data: Some(col_meta),
        offset_index_offset: None,
        offset_index_length: None,
        column_index_offset: None,
        column_index_length: None,
      })
      rg_total_uncompressed += chunk_uncompressed
      rg_total_compressed += chunk_compressed
    }
    row_groups.push({
      columns: col_chunks,
      total_byte_size: rg_total_uncompressed,
      num_rows: rg_rows.to_int64(),
      sorting_columns: None,
      file_offset: Some(rg_file_offset),
      total_compressed_size: Some(rg_total_compressed),
      ordinal: Some(rg_ordinal),
    })
    rg_start = rg_end
    rg_ordinal += 1
  }
  let kv_opt : Array[@format.KeyValue]? = if config.key_value_metadata.length() >
    0 {
    Some(config.key_value_metadata)
  } else {
    None
  }
  let file_meta : @format.FileMetaData = {
    version: 2,
    schema,
    num_rows: total_rows.to_int64(),
    row_groups,
    key_value_metadata: kv_opt,
    created_by: Some(config.created_by),
  }
  let footer_and_magic = @format.encode_footer_and_magic(file_meta)
  file_buf.write_bytesview(footer_and_magic[:])
  file_buf.to_bytes()
}
