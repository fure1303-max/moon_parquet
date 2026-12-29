///|
/// Streaming / incremental row-group Parquet reader (`ParquetFileReader`) and
/// incremental multi-row-group Parquet writer (`ParquetStreamWriter`).

///|
/// Streaming Parquet reader that parses the file footer once on `open` and
/// decodes row groups on demand with column projection and statistics-based
/// predicate pushdown.
pub struct ParquetFileReader {
  bytes : Bytes
  meta : @format.FileMetaData
  schema : @format.SchemaDescriptor
  mut cursor : Int32
}

///|
/// Open a Parquet binary by parsing only its footer metadata and schema tree
/// (no data pages are decompressed or decoded).
pub fn ParquetFileReader::open(
  bytes : Bytes,
) -> ParquetFileReader raise ParquetError {
  let (meta, schema) = read_metadata(bytes)
  { bytes, meta, schema, cursor: 0, }
}

///|
/// Return the parsed Parquet `FileMetaData`.
pub fn ParquetFileReader::metadata(
  self : ParquetFileReader,
) -> @format.FileMetaData {
  self.meta
}

///|
/// Return the resolved `SchemaDescriptor`.
pub fn ParquetFileReader::schema(
  self : ParquetFileReader,
) -> @format.SchemaDescriptor {
  self.schema
}

///|
/// Return the number of row groups in this Parquet file.
pub fn ParquetFileReader::num_row_groups(self : ParquetFileReader) -> Int32 {
  self.meta.row_groups.length()
}

///|
/// Return the total number of rows reported in the file footer.
pub fn ParquetFileReader::num_rows(self : ParquetFileReader) -> Int64 {
  self.meta.num_rows
}

///|
/// Return the next row-group index that `next_batch` will inspect.
pub fn ParquetFileReader::current_row_group(self : ParquetFileReader) -> Int32 {
  self.cursor
}

///|
/// Reset the `next_batch` iteration cursor back to row group 0.
pub fn ParquetFileReader::reset(self : ParquetFileReader) -> Unit {
  self.cursor = 0
}

///|
/// Read a single row group by index `rg_idx`, applying optional column
/// projection, row-group statistics predicate pushdown, row-level filtering,
/// and `max_rows` limit.
///
/// Returns `None` without decoding any pages if `options.predicate` prunes the
/// row group using its Parquet column statistics.
pub fn ParquetFileReader::read_row_group(
  self : ParquetFileReader,
  rg_idx : Int32,
  options~ : ReadOptions = ReadOptions::default(),
) -> Table? raise ParquetError {
  if rg_idx < 0 || rg_idx >= self.meta.row_groups.length() {
    raise InvalidArgument(
      "row group index out of bounds: " +
      rg_idx.to_string() +
      " (num_row_groups=" +
      self.meta.row_groups.length().to_string() +
      ")",
    )
  }
  let total_cols = self.schema.num_columns()
  // Resolve requested output columns
  let requested_names : Array[String] = []
  let requested_indices : Array[Int32] = []
  match options.columns {
    Some(names) =>
      for name in names {
        match self.schema.find_column(name) {
          Some(idx) => {
            requested_names.push(self.schema.column(idx).dotted_name)
            requested_indices.push(idx)
          }
          None => raise ColumnNotFound(name)
        }
      }
    None =>
      for i in 0..<total_cols {
        requested_names.push(self.schema.column(i).dotted_name)
        requested_indices.push(i)
      }
  }
  // Ensure predicate-referenced columns are validated and scanned
  let scan_indices : Array[Int32] = Array(capacity=requested_indices.length())
  for idx in requested_indices {
    scan_indices.push(idx)
  }
  match options.predicate {
    Some(pred) => {
      let pred_cols : Array[String] = []
      collect_predicate_columns(pred, pred_cols)
      for col_name in pred_cols {
        match self.schema.find_column(col_name) {
          Some(idx) => {
            let mut exists = false
            for s_idx in scan_indices {
              if s_idx == idx {
                exists = true
                break
              }
            }
            if !exists {
              scan_indices.push(idx)
            }
          }
          None => raise ColumnNotFound(col_name)
        }
      }
    }
    None => ()
  }
  let rg = self.meta.row_groups[rg_idx]
  // Statistics + Bloom Filter row-group pruning
  match options.predicate {
    Some(pred) =>
      if can_prune_row_group(rg, self.schema, pred) ||
        can_prune_row_group_with_bloom(self.bytes, rg, self.schema, pred) {
        return None
      }
    None => ()
  }
  let page_ranges_opt : Array[(Int32, Int32)]? = match options.predicate {
    Some(pred) => eval_page_index_ranges(self.bytes, rg, self.schema, pred)
    None => None
  }
  let rg_cols : Array[Column] = Array(capacity=scan_indices.length())
  let rg_total_rows = rg.num_rows.to_int()
  let mut rg_rows = rg_total_rows
  for i in 0..<scan_indices.length() {
    let col_idx = scan_indices[i]
    if col_idx >= rg.columns.length() {
      raise Format("row group missing column chunk at index")
    }
    let desc = self.schema.column(col_idx)
    let data = match page_ranges_opt {
      Some(ranges) => {
        let (d, _) = read_column_chunk_for_ranges(
          self.bytes,
          rg.columns[col_idx],
          desc,
          rg_total_rows,
          ranges,
        )
        d
      }
      None => read_column_chunk(self.bytes, rg.columns[col_idx], desc)
    }
    if i == 0 {
      rg_rows = data.length()
    }
    rg_cols.push(make_column_from_desc(desc, data))
  }
  let rg_table : Table = { columns: rg_cols, num_rows: rg_rows, }
  let filtered = match options.predicate {
    Some(pred) => rg_table.filter(pred)
    None => rg_table
  }
  let limited = match options.max_rows {
    Some(lim) => filtered.slice(0, lim)
    None => filtered
  }
  let projected = if scan_indices.length() != requested_indices.length() {
    limited.select(requested_names)
  } else {
    limited
  }
  Some(projected)
}

///|
/// Advance the streaming cursor and return the next non-pruned row group as a
/// `Table`, or `None` when all row groups have been exhausted.
pub fn ParquetFileReader::next_batch(
  self : ParquetFileReader,
  options~ : ReadOptions = ReadOptions::default(),
) -> Table? raise ParquetError {
  while self.cursor < self.meta.row_groups.length() {
    let rg_idx = self.cursor
    self.cursor += 1
    match self.read_row_group(rg_idx, options~) {
      Some(batch) => return Some(batch)
      None => continue
    }
  }
  None
}

///|
/// Column schema specification for `ParquetStreamWriter`.
#derive(Eq, @debug.Debug)
pub(all) struct ColumnSpec {
  name : String
  nullable : Bool
  physical_type : @format.PhysicalType
  logical_type : @format.LogicalType?
  converted_type : @format.ConvertedType?
  type_length : Int32?
}

///|
/// Create a `BOOLEAN` `ColumnSpec`.
pub fn ColumnSpec::bool(name : String, nullable~ : Bool = true) -> ColumnSpec {
  {
    name,
    nullable,
    physical_type: @format.PhysicalType::Boolean,
    logical_type: None,
    converted_type: None,
    type_length: None,
  }
}

///|
/// Create an `INT32` `ColumnSpec`.
pub fn ColumnSpec::int32(name : String, nullable~ : Bool = true) -> ColumnSpec {
  {
    name,
    nullable,
    physical_type: @format.PhysicalType::Int32,
    logical_type: None,
    converted_type: None,
    type_length: None,
  }
}

///|
/// Create an `INT64` `ColumnSpec`.
pub fn ColumnSpec::int64(name : String, nullable~ : Bool = true) -> ColumnSpec {
  {
    name,
    nullable,
    physical_type: @format.PhysicalType::Int64,
    logical_type: None,
    converted_type: None,
    type_length: None,
  }
}

///|
/// Create a `FLOAT` `ColumnSpec`.
pub fn ColumnSpec::float(name : String, nullable~ : Bool = true) -> ColumnSpec {
  {
    name,
    nullable,
    physical_type: @format.PhysicalType::Float,
    logical_type: None,
    converted_type: None,
    type_length: None,
  }
}

///|
/// Create a `DOUBLE` `ColumnSpec`.
pub fn ColumnSpec::double(name : String, nullable~ : Bool = true) -> ColumnSpec {
  {
    name,
    nullable,
    physical_type: @format.PhysicalType::Double,
    logical_type: None,
    converted_type: None,
    type_length: None,
  }
}

///|
/// Create a UTF-8 `STRING` `ColumnSpec`.
pub fn ColumnSpec::string(name : String, nullable~ : Bool = true) -> ColumnSpec {
  {
    name,
    nullable,
    physical_type: @format.PhysicalType::ByteArray,
    logical_type: Some(@format.LogicalType::String),
    converted_type: Some(@format.ConvertedType::Utf8),
    type_length: None,
  }
}

///|
/// Create a raw `BYTE_ARRAY` binary `ColumnSpec`.
pub fn ColumnSpec::binary(name : String, nullable~ : Bool = true) -> ColumnSpec {
  {
    name,
    nullable,
    physical_type: @format.PhysicalType::ByteArray,
    logical_type: None,
    converted_type: None,
    type_length: None,
  }
}

///|
/// Create a `FIXED_LEN_BYTE_ARRAY(fixed_len)` `ColumnSpec`.
pub fn ColumnSpec::fixed_binary(
  name : String,
  fixed_len : Int32,
  nullable~ : Bool = true,
) -> ColumnSpec {
  {
    name,
    nullable,
    physical_type: @format.PhysicalType::FixedLenByteArray,
    logical_type: None,
    converted_type: None,
    type_length: Some(fixed_len),
  }
}

///|
/// Derive a `ColumnSpec` from an existing `Column`.
pub fn ColumnSpec::from_column(col : Column) -> ColumnSpec {
  let (phys, logical, converted, tlen) = match col.data {
    StringCol(_) =>
      (
        @format.PhysicalType::ByteArray,
        Some(@format.LogicalType::String),
        Some(@format.ConvertedType::Utf8),
        None,
      )
    FixedBinaryCol(flen, _) =>
      (
        @format.PhysicalType::FixedLenByteArray,
        col.logical_type,
        col.converted_type,
        Some(flen),
      )
    _ =>
      (col.physical_type, col.logical_type, col.converted_type, col.type_length)
  }
  {
    name: col.name,
    nullable: col.nullable,
    physical_type: phys,
    logical_type: logical,
    converted_type: converted,
    type_length: tlen,
  }
}

///|
/// Derive a list of `ColumnSpec`s from an existing `Table`'s schema.
pub fn ColumnSpec::from_table(table : Table) -> Array[ColumnSpec] {
  let out : Array[ColumnSpec] = Array(capacity=table.columns.length())
  for col in table.columns {
    out.push(ColumnSpec::from_column(col))
  }
  out
}

///|
fn build_schema_elements_from_specs(
  specs : Array[ColumnSpec],
) -> Array[@format.SchemaElement] {
  let elems : Array[@format.SchemaElement] = Array(capacity=1 + specs.length())
  elems.push({
    physical_type: None,
    type_length: None,
    repetition_type: None,
    name: "schema",
    num_children: Some(specs.length()),
    converted_type: None,
    scale: None,
    precision: None,
    field_id: None,
    logical_type: None,
  })
  for spec in specs {
    let rep = if spec.nullable {
      @format.FieldRepetitionType::Optional
    } else {
      @format.FieldRepetitionType::Required
    }
    let (scale_opt, precision_opt) : (Int32?, Int32?) = match
      spec.logical_type {
      Some(@format.LogicalType::Decimal(scale~, precision~)) =>
        (Some(scale), Some(precision))
      _ => (None, None)
    }
    elems.push({
      physical_type: Some(spec.physical_type),
      type_length: spec.type_length,
      repetition_type: Some(rep),
      name: spec.name,
      num_children: None,
      converted_type: spec.converted_type,
      scale: scale_opt,
      precision: precision_opt,
      field_id: None,
      logical_type: spec.logical_type,
    })
  }
  elems
}

///|
fn validate_batch_against_specs(
  specs : Array[ColumnSpec],
  batch : Table,
) -> Unit raise ParquetError {
  if batch.columns.length() != specs.length() {
    raise SchemaMismatch(
      "batch column count " +
      batch.columns.length().to_string() +
      " does not match writer schema " +
      specs.length().to_string(),
    )
  }
  for i in 0..<specs.length() {
    let spec = specs[i]
    let col = batch.columns[i]
    if col.name != spec.name {
      raise SchemaMismatch(
        "batch column[" +
        i.to_string() +
        "] name '" +
        col.name +
        "' != expected '" +
        spec.name +
        "'",
      )
    }
    if col.data.length() != batch.num_rows {
      raise SchemaMismatch(
        "batch column '" + col.name + "' length does not match batch.num_rows",
      )
    }
    if !spec.nullable && col.data.null_count() > 0 {
      raise SchemaMismatch(
        "non-nullable column '" + spec.name + "' received NULL values in batch",
      )
    }
    let actual_phys = match col.data {
      BoolCol(_) => @format.PhysicalType::Boolean
      Int32Col(_) => @format.PhysicalType::Int32
      Int64Col(_) => @format.PhysicalType::Int64
      FloatCol(_) => @format.PhysicalType::Float
      DoubleCol(_) => @format.PhysicalType::Double
      StringCol(_) | BinaryCol(_) => @format.PhysicalType::ByteArray
      FixedBinaryCol(_, _) => @format.PhysicalType::FixedLenByteArray
    }
    if actual_phys != spec.physical_type {
      raise SchemaMismatch(
        "batch column '" +
        spec.name +
        "' physical type mismatch: expected " +
        spec.physical_type.to_string() +
        ", got " +
        actual_phys.to_string(),
      )
    }
    match (spec.type_length, col.data) {
      (Some(expected_len), FixedBinaryCol(actual_len, _)) =>
        if actual_len != expected_len {
          raise SchemaMismatch(
            "fixed binary length mismatch on column '" +
            spec.name +
            "': expected " +
            expected_len.to_string() +
            ", got " +
            actual_len.to_string(),
          )
        }
      _ => ()
    }
  }
}

///|
/// Incremental multi-row-group Parquet writer.
/// Each call to `write_batch` immediately encodes and streams one or more row
/// groups into the output buffer without retaining previous batches in memory,
/// and `finish()` writes the final Parquet footer + `PAR1` magic.
pub struct ParquetStreamWriter {
  specs : Array[ColumnSpec]
  config : WriterConfig
  file_buf : @buffer.Buffer
  row_groups : Array[@format.RowGroup]
  mut total_rows : Int64
  mut finished : Bool
}

///|
/// Create a new `ParquetStreamWriter` for the given schema columns and writer
/// configuration, immediately emitting the leading `PAR1` magic bytes.
pub fn ParquetStreamWriter::new(
  schema_cols : Array[ColumnSpec],
  config~ : WriterConfig = WriterConfig::default(),
) -> ParquetStreamWriter raise ParquetError {
  if config.row_group_size <= 0 {
    raise InvalidArgument("row_group_size must be > 0")
  }
  let seen : Map[String, Bool] = Map([])
  for spec in schema_cols {
    if spec.name.length() == 0 {
      raise InvalidArgument("column name cannot be empty")
    }
    if seen.contains(spec.name) {
      raise SchemaMismatch("duplicate column name in schema: " + spec.name)
    }
    seen[spec.name] = true
    if spec.physical_type is @format.PhysicalType::FixedLenByteArray {
      match spec.type_length {
        Some(n) if n > 0 => ()
        _ =>
          raise InvalidArgument(
            "FIXED_LEN_BYTE_ARRAY column requires positive type_length: " +
            spec.name,
          )
      }
    }
  }
  let file_buf = @buffer.Buffer()
  file_buf.write_bytesview(@format.PARQUET_MAGIC[:])
  {
    specs: schema_cols,
    config,
    file_buf,
    row_groups: [],
    total_rows: 0L,
    finished: false,
  }
}

///|
/// Create a `ParquetStreamWriter` whose schema is derived from `table`.
pub fn ParquetStreamWriter::from_table_schema(
  table : Table,
  config~ : WriterConfig = WriterConfig::default(),
) -> ParquetStreamWriter raise ParquetError {
  ParquetStreamWriter::new(ColumnSpec::from_table(table), config~)
}

///|
/// Return the cumulative number of rows written across all batches so far.
pub fn ParquetStreamWriter::rows_written(self : ParquetStreamWriter) -> Int64 {
  self.total_rows
}

///|
/// Return the number of row groups flushed so far.
pub fn ParquetStreamWriter::row_groups_written(
  self : ParquetStreamWriter,
) -> Int32 {
  self.row_groups.length()
}

///|
/// Validate and incrementally write a batch `Table` as one or more row groups
/// (automatically split if `batch.num_rows > config.row_group_size`).
pub fn ParquetStreamWriter::write_batch(
  self : ParquetStreamWriter,
  batch : Table,
) -> Unit raise ParquetError {
  if self.finished {
    raise InvalidArgument(
      "cannot write_batch after ParquetStreamWriter::finish",
    )
  }
  validate_batch_against_specs(self.specs, batch)
  if batch.num_rows == 0 {
    return
  }
  let mut rg_start = 0
  while rg_start < batch.num_rows {
    let rg_end = if rg_start + self.config.row_group_size < batch.num_rows {
      rg_start + self.config.row_group_size
    } else {
      batch.num_rows
    }
    let rg_rows = rg_end - rg_start
    let rg_file_offset = self.file_buf.length().to_int64()
    let col_chunks : Array[@format.ColumnChunk] = Array(
      capacity=self.specs.length(),
    )
    let mut rg_total_uncompressed = 0L
    let mut rg_total_compressed = 0L
    for c in 0..<self.specs.length() {
      let spec = self.specs[c]
      let col = batch.columns[c]
      let chunk_start_offset = self.file_buf.length().to_int64()
      let (stats_raw, null_cnt) = compute_chunk_statistics(
        col.data,
        rg_start,
        rg_end,
      )
      let stats_opt : @format.Statistics? = if self.config.write_statistics {
        Some(stats_raw)
      } else {
        None
      }
      let encoded = encode_chunk_values(
        col.data,
        rg_start,
        rg_end,
        self.config.encoding,
      )
      let mut dict_offset : Int64? = None
      let mut chunk_uncompressed = 0L
      let mut chunk_compressed = 0L
      let encodings : Array[@encoding.Encoding] = []
      let encoding_stats : Array[@format.PageEncodingStats] = []
      // Optional dictionary page
      match encoded.dict_payload {
        Some((dict_uncomp, dict_count)) => {
          dict_offset = Some(self.file_buf.length().to_int64())
          let dict_comp = @compression.compress(self.config.codec, dict_uncomp)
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
          self.file_buf.write_bytesview(hdr_bytes[:])
          self.file_buf.write_bytesview(dict_comp[:])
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
      // Data page (V1 or V2)
      let data_page_offset = self.file_buf.length().to_int64()
      if self.config.data_page_v2 {
        let def_bytes = if spec.nullable {
          let defs = build_def_levels(col.data, rg_start, rg_end)
          @encoding.encode_rle_hybrid(defs, 1)
        } else {
          b""
        }
        let val_uncomp = encoded.data_payload
        let is_comp = !(self.config.codec is @compression.Codec::Uncompressed)
        let val_comp = if is_comp {
          @compression.compress(self.config.codec, val_uncomp)
        } else {
          val_uncomp
        }
        let page_uncomp_size = def_bytes.length() + val_uncomp.length()
        let page_comp_size = def_bytes.length() + val_comp.length()
        let data_hdr : @format.PageHeader = {
          page_type: @format.PageType::DataPageV2,
          uncompressed_page_size: page_uncomp_size,
          compressed_page_size: page_comp_size,
          crc: None,
          data_page_header: None,
          dictionary_page_header: None,
          data_page_header_v2: Some({
            num_values: rg_rows,
            num_nulls: null_cnt,
            num_rows: rg_rows,
            encoding: encoded.data_encoding,
            definition_levels_byte_length: def_bytes.length(),
            repetition_levels_byte_length: 0,
            is_compressed: is_comp,
            statistics: stats_opt,
          }),
        }
        let hdr_bytes = @format.encode_page_header(data_hdr)
        self.file_buf.write_bytesview(hdr_bytes[:])
        self.file_buf.write_bytesview(def_bytes[:])
        self.file_buf.write_bytesview(val_comp[:])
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
        if spec.nullable {
          let defs = build_def_levels(col.data, rg_start, rg_end)
          let def_bytes = @encoding.encode_rle_hybrid_with_len(defs, 1)
          body_buf.write_bytesview(def_bytes[:])
        }
        body_buf.write_bytesview(encoded.data_payload[:])
        let body_uncomp = body_buf.to_bytes()
        let body_comp = @compression.compress(self.config.codec, body_uncomp)
        let data_hdr : @format.PageHeader = {
          page_type: @format.PageType::DataPage,
          uncompressed_page_size: body_uncomp.length(),
          compressed_page_size: body_comp.length(),
          crc: None,
          data_page_header: Some({
            num_values: rg_rows,
            encoding: encoded.data_encoding,
            definition_level_encoding: @encoding.Encoding::Rle,
            repetition_level_encoding: @encoding.Encoding::Rle,
            statistics: stats_opt,
          }),
          dictionary_page_header: None,
          data_page_header_v2: None,
        }
        let hdr_bytes = @format.encode_page_header(data_hdr)
        self.file_buf.write_bytesview(hdr_bytes[:])
        self.file_buf.write_bytesview(body_comp[:])
        chunk_uncompressed += hdr_bytes.length().to_int64() +
          body_uncomp.length().to_int64()
        chunk_compressed += hdr_bytes.length().to_int64() +
          body_comp.length().to_int64()
        if spec.nullable {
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
        physical_type: spec.physical_type,
        encodings,
        path_in_schema: [spec.name],
        codec: self.config.codec,
        num_values: rg_rows.to_int64(),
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
    let rg_ordinal = self.row_groups.length()
    self.row_groups.push({
      columns: col_chunks,
      total_byte_size: rg_total_uncompressed,
      num_rows: rg_rows.to_int64(),
      sorting_columns: None,
      file_offset: Some(rg_file_offset),
      total_compressed_size: Some(rg_total_compressed),
      ordinal: Some(rg_ordinal),
    })
    self.total_rows += rg_rows.to_int64()
    rg_start = rg_end
  }
}

///|
/// Finalize the stream by appending the Thrift-encoded `FileMetaData` footer,
/// footer length, and trailing `PAR1` magic bytes, returning the complete
/// Apache Parquet binary.
pub fn ParquetStreamWriter::finish(
  self : ParquetStreamWriter,
) -> Bytes raise ParquetError {
  if self.finished {
    raise InvalidArgument("ParquetStreamWriter::finish already called")
  }
  self.finished = true
  let schema_elems = build_schema_elements_from_specs(self.specs)
  let kv_opt : Array[@format.KeyValue]? = if self.config.key_value_metadata.length() >
    0 {
    Some(self.config.key_value_metadata)
  } else {
    None
  }
  let file_meta : @format.FileMetaData = {
    version: 2,
    schema: schema_elems,
    num_rows: self.total_rows,
    row_groups: self.row_groups,
    key_value_metadata: kv_opt,
    created_by: Some(self.config.created_by),
  }
  let footer_and_magic = @format.encode_footer_and_magic(file_meta)
  self.file_buf.write_bytesview(footer_and_magic[:])
  self.file_buf.to_bytes()
}
