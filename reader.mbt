///|
/// Options controlling Parquet reads (column projection, predicate pushdown, row limit).
#derive(Eq, @debug.Debug)
pub(all) struct ReadOptions {
  columns : Array[String]?
  predicate : Predicate?
  max_rows : Int32?
}

///|
/// Default `ReadOptions`: read all columns, all rows, no filter.
pub fn ReadOptions::default() -> ReadOptions {
  { columns: None, predicate: None, max_rows: None, }
}

///|
/// Execution statistics collected during a Parquet read.
#derive(Eq, @debug.Debug)
pub(all) struct ReadStats {
  total_row_groups : Int32
  row_groups_scanned : Int32
  row_groups_pruned : Int32
  row_groups_pruned_by_bloom : Int32
  pages_skipped : Int32
  total_columns : Int32
  columns_projected : Int32
  total_rows_in_file : Int64
  rows_returned : Int32
}

///|
/// Full result of `read_parquet_with_options`, including data, metadata, schema, and scan stats.
#derive(Eq, @debug.Debug)
pub(all) struct ReadResult {
  table : Table
  metadata : @format.FileMetaData
  schema : @format.SchemaDescriptor
  stats : ReadStats
}

///|
/// Read and validate only the Parquet footer metadata and resolved schema tree
/// without decompressing or decoding any row-group data pages.
pub fn read_metadata(
  bytes : Bytes,
) -> (@format.FileMetaData, @format.SchemaDescriptor) raise ParquetError {
  let meta = @format.read_file_metadata(bytes) catch {
    err => raise format_err_to_parquet(err)
  }
  let schema = @format.build_schema_descriptor(meta.schema) catch {
    err => raise format_err_to_parquet(err)
  }
  (meta, schema)
}

///|
fn slice_bytes(data : Bytes, start : Int32, length : Int32) -> Bytes {
  if length <= 0 {
    return b""
  }
  let out = FixedArray::make(length, b'\x00')
  out.blit_from_bytes(0, data, start, length)
  Bytes::from_array(out[:])
}

///|
priv enum DictValues {
  BoolDict(Array[Bool])
  Int32Dict(Array[Int32])
  Int64Dict(Array[Int64])
  FloatDict(Array[Float])
  DoubleDict(Array[Double])
  ByteArrayDict(Array[Bytes])
  FixedBinaryDict(Array[Bytes])
}

///|
priv enum DecodedBatch {
  BoolBatch(Array[Bool])
  Int32Batch(Array[Int32])
  Int64Batch(Array[Int64])
  FloatBatch(Array[Float])
  DoubleBatch(Array[Double])
  ByteArrayBatch(Array[Bytes])
  FixedBinaryBatch(Array[Bytes])
}

///|
fn get_fixed_len(col : @format.ColumnDescriptor) -> Int32 raise ParquetError {
  match col.physical_type {
    @format.PhysicalType::Int96 => 12
    @format.PhysicalType::FixedLenByteArray =>
      match col.type_length {
        Some(n) if n > 0 => n
        _ =>
          raise Format(
            "missing or invalid type_length on FIXED_LEN_BYTE_ARRAY column: " +
            col.name,
          )
      }
    _ => 0
  }
}

///|
fn decode_dictionary_page(
  col : @format.ColumnDescriptor,
  codec : @compression.Codec,
  raw_page : Bytes,
  uncompressed_size : Int32,
  num_values : Int32,
) -> DictValues raise ParquetError {
  if num_values < 0 {
    raise Format("negative dictionary num_values")
  }
  let body = @compression.decompress(codec, raw_page, uncompressed_size~) catch {
    err => raise compression_err_to_parquet(err)
  }
  match col.physical_type {
    @format.PhysicalType::Boolean => {
      let vals = @encoding.decode_plain_bool(body, num_values) catch {
        err => raise encoding_err_to_parquet(err)
      }
      BoolDict(vals)
    }
    @format.PhysicalType::Int32 => {
      let vals = @encoding.decode_plain_int32(body, num_values) catch {
        err => raise encoding_err_to_parquet(err)
      }
      Int32Dict(vals)
    }
    @format.PhysicalType::Int64 => {
      let vals = @encoding.decode_plain_int64(body, num_values) catch {
        err => raise encoding_err_to_parquet(err)
      }
      Int64Dict(vals)
    }
    @format.PhysicalType::Float => {
      let vals = @encoding.decode_plain_float(body, num_values) catch {
        err => raise encoding_err_to_parquet(err)
      }
      FloatDict(vals)
    }
    @format.PhysicalType::Double => {
      let vals = @encoding.decode_plain_double(body, num_values) catch {
        err => raise encoding_err_to_parquet(err)
      }
      DoubleDict(vals)
    }
    @format.PhysicalType::ByteArray => {
      let vals = @encoding.decode_plain_byte_array(body, num_values) catch {
        err => raise encoding_err_to_parquet(err)
      }
      ByteArrayDict(vals)
    }
    @format.PhysicalType::FixedLenByteArray | @format.PhysicalType::Int96 => {
      let flen = get_fixed_len(col)
      let vals = @encoding.decode_plain_fixed_len_byte_array(
        body, flen, num_values,
      ) catch {
        err => raise encoding_err_to_parquet(err)
      }
      FixedBinaryDict(vals)
    }
  }
}

///|
fn decode_values_from_payload(
  col : @format.ColumnDescriptor,
  enc : @encoding.Encoding,
  payload : Bytes,
  offset : Int32,
  num_non_null : Int32,
  dict : DictValues?,
) -> DecodedBatch raise ParquetError {
  let rem_len = payload.length() - offset
  if num_non_null == 0 {
    return match col.physical_type {
      @format.PhysicalType::Boolean => BoolBatch([])
      @format.PhysicalType::Int32 => Int32Batch([])
      @format.PhysicalType::Int64 => Int64Batch([])
      @format.PhysicalType::Float => FloatBatch([])
      @format.PhysicalType::Double => DoubleBatch([])
      @format.PhysicalType::ByteArray => ByteArrayBatch([])
      @format.PhysicalType::FixedLenByteArray | @format.PhysicalType::Int96 =>
        FixedBinaryBatch([])
    }
  }
  match enc {
    @encoding.Encoding::PlainDictionary | @encoding.Encoding::RleDictionary => {
      let d = match dict {
        Some(v) => v
        None =>
          raise Encoding(
            "dictionary-encoded page encountered without dictionary page for column: " +
            col.name,
          )
      }
      let indices = @encoding.decode_rle_dict_indices(
        payload,
        num_non_null,
        offset~,
        len=rem_len,
      ) catch {
        err => raise encoding_err_to_parquet(err)
      }
      match d {
        BoolDict(tbl) => {
          let out : Array[Bool] = Array(capacity=num_non_null)
          for idx in indices {
            if idx < 0 || idx >= tbl.length() {
              raise Encoding("dictionary index out of bounds")
            }
            out.push(tbl[idx])
          }
          BoolBatch(out)
        }
        Int32Dict(tbl) => {
          let out : Array[Int32] = Array(capacity=num_non_null)
          for idx in indices {
            if idx < 0 || idx >= tbl.length() {
              raise Encoding("dictionary index out of bounds")
            }
            out.push(tbl[idx])
          }
          Int32Batch(out)
        }
        Int64Dict(tbl) => {
          let out : Array[Int64] = Array(capacity=num_non_null)
          for idx in indices {
            if idx < 0 || idx >= tbl.length() {
              raise Encoding("dictionary index out of bounds")
            }
            out.push(tbl[idx])
          }
          Int64Batch(out)
        }
        FloatDict(tbl) => {
          let out : Array[Float] = Array(capacity=num_non_null)
          for idx in indices {
            if idx < 0 || idx >= tbl.length() {
              raise Encoding("dictionary index out of bounds")
            }
            out.push(tbl[idx])
          }
          FloatBatch(out)
        }
        DoubleDict(tbl) => {
          let out : Array[Double] = Array(capacity=num_non_null)
          for idx in indices {
            if idx < 0 || idx >= tbl.length() {
              raise Encoding("dictionary index out of bounds")
            }
            out.push(tbl[idx])
          }
          DoubleBatch(out)
        }
        ByteArrayDict(tbl) => {
          let out : Array[Bytes] = Array(capacity=num_non_null)
          for idx in indices {
            if idx < 0 || idx >= tbl.length() {
              raise Encoding("dictionary index out of bounds")
            }
            out.push(tbl[idx])
          }
          ByteArrayBatch(out)
        }
        FixedBinaryDict(tbl) => {
          let out : Array[Bytes] = Array(capacity=num_non_null)
          for idx in indices {
            if idx < 0 || idx >= tbl.length() {
              raise Encoding("dictionary index out of bounds")
            }
            out.push(tbl[idx])
          }
          FixedBinaryBatch(out)
        }
      }
    }
    @encoding.Encoding::Plain =>
      match col.physical_type {
        @format.PhysicalType::Boolean => {
          let vals = @encoding.decode_plain_bool(
            payload,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          BoolBatch(vals)
        }
        @format.PhysicalType::Int32 => {
          let vals = @encoding.decode_plain_int32(
            payload,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          Int32Batch(vals)
        }
        @format.PhysicalType::Int64 => {
          let vals = @encoding.decode_plain_int64(
            payload,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          Int64Batch(vals)
        }
        @format.PhysicalType::Float => {
          let vals = @encoding.decode_plain_float(
            payload,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          FloatBatch(vals)
        }
        @format.PhysicalType::Double => {
          let vals = @encoding.decode_plain_double(
            payload,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          DoubleBatch(vals)
        }
        @format.PhysicalType::ByteArray => {
          let vals = @encoding.decode_plain_byte_array(
            payload,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          ByteArrayBatch(vals)
        }
        @format.PhysicalType::FixedLenByteArray | @format.PhysicalType::Int96 => {
          let flen = get_fixed_len(col)
          let vals = @encoding.decode_plain_fixed_len_byte_array(
            payload,
            flen,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          FixedBinaryBatch(vals)
        }
      }
    @encoding.Encoding::Rle =>
      match col.physical_type {
        @format.PhysicalType::Boolean => {
          // Parquet spec & PyArrow use a 4-byte LE byte length prefix for RLE booleans
          // in both DataPage V1 and DataPage V2.
          let (raw_ints, _) = @encoding.decode_rle_hybrid_with_len(
            payload,
            1,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          let out : Array[Bool] = Array(capacity=num_non_null)
          for v in raw_ints {
            out.push(v != 0)
          }
          BoolBatch(out)
        }
        _ =>
          raise UnsupportedFeature(
            "RLE value encoding is only valid for BOOLEAN columns",
          )
      }
    @encoding.Encoding::BitPacked =>
      match col.physical_type {
        @format.PhysicalType::Boolean => {
          let raw_ints = @encoding.decode_bit_packed_v1(
            payload,
            1,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          let out : Array[Bool] = Array(capacity=num_non_null)
          for v in raw_ints {
            out.push(v != 0)
          }
          BoolBatch(out)
        }
        _ =>
          raise UnsupportedFeature(
            "BIT_PACKED value encoding is only valid for BOOLEAN columns",
          )
      }
    @encoding.Encoding::DeltaBinaryPacked =>
      match col.physical_type {
        @format.PhysicalType::Int32 => {
          let vals = @encoding.decode_delta_binary_packed_int32(
            payload,
            count=num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          Int32Batch(vals)
        }
        @format.PhysicalType::Int64 => {
          let vals = @encoding.decode_delta_binary_packed_int64(
            payload,
            count=num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          Int64Batch(vals)
        }
        _ =>
          raise UnsupportedFeature(
            "DELTA_BINARY_PACKED is only valid for INT32/INT64 columns",
          )
      }
    @encoding.Encoding::DeltaLengthByteArray =>
      match col.physical_type {
        @format.PhysicalType::ByteArray => {
          let vals = @encoding.decode_delta_length_byte_array(
            payload,
            count=num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          ByteArrayBatch(vals)
        }
        _ =>
          raise UnsupportedFeature(
            "DELTA_LENGTH_BYTE_ARRAY is only valid for BYTE_ARRAY columns",
          )
      }
    @encoding.Encoding::DeltaByteArray =>
      match col.physical_type {
        @format.PhysicalType::ByteArray => {
          let vals = @encoding.decode_delta_byte_array(
            payload,
            count=num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          ByteArrayBatch(vals)
        }
        @format.PhysicalType::FixedLenByteArray => {
          let vals = @encoding.decode_delta_byte_array(
            payload,
            count=num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          FixedBinaryBatch(vals)
        }
        _ =>
          raise UnsupportedFeature(
            "DELTA_BYTE_ARRAY is only valid for BYTE_ARRAY/FIXED_LEN_BYTE_ARRAY",
          )
      }
    @encoding.Encoding::ByteStreamSplit =>
      match col.physical_type {
        @format.PhysicalType::Float => {
          let vals = @encoding.decode_byte_stream_split_float(
            payload,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          FloatBatch(vals)
        }
        @format.PhysicalType::Double => {
          let vals = @encoding.decode_byte_stream_split_double(
            payload,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          DoubleBatch(vals)
        }
        @format.PhysicalType::Int32 => {
          let vals = @encoding.decode_byte_stream_split_int32(
            payload,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          Int32Batch(vals)
        }
        @format.PhysicalType::Int64 => {
          let vals = @encoding.decode_byte_stream_split_int64(
            payload,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          Int64Batch(vals)
        }
        @format.PhysicalType::FixedLenByteArray | @format.PhysicalType::Int96 => {
          let flen = get_fixed_len(col)
          let vals = @encoding.decode_byte_stream_split_fixed(
            payload,
            flen,
            num_non_null,
            offset~,
            len=rem_len,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          FixedBinaryBatch(vals)
        }
        _ =>
          raise UnsupportedFeature(
            "BYTE_STREAM_SPLIT is not supported for this physical type",
          )
      }
  }
}

///|
fn make_empty_column_data(
  col : @format.ColumnDescriptor,
  capacity : Int32,
) -> ColumnData raise ParquetError {
  match col.physical_type {
    @format.PhysicalType::Boolean => BoolCol(Array(capacity~))
    @format.PhysicalType::Int32 => Int32Col(Array(capacity~))
    @format.PhysicalType::Int64 => Int64Col(Array(capacity~))
    @format.PhysicalType::Float => FloatCol(Array(capacity~))
    @format.PhysicalType::Double => DoubleCol(Array(capacity~))
    @format.PhysicalType::ByteArray =>
      if is_utf8_column(col) {
        StringCol(Array(capacity~))
      } else {
        BinaryCol(Array(capacity~))
      }
    @format.PhysicalType::FixedLenByteArray | @format.PhysicalType::Int96 => {
      let flen = get_fixed_len(col)
      FixedBinaryCol(flen, Array(capacity~))
    }
  }
}

///|
fn append_decoded_page(
  dest : ColumnData,
  batch : DecodedBatch,
  def_levels : Array[Int32]?,
  max_def_level : Int32,
  num_values : Int32,
) -> Unit raise ParquetError {
  match (dest, batch) {
    (BoolCol(out), BoolBatch(vals)) =>
      match def_levels {
        None =>
          for v in vals {
            out.push(Some(v))
          }
        Some(defs) => {
          let mut vi = 0
          for i in 0..<num_values {
            if defs[i] == max_def_level {
              out.push(Some(vals[vi]))
              vi += 1
            } else {
              out.push(None)
            }
          }
        }
      }
    (Int32Col(out), Int32Batch(vals)) =>
      match def_levels {
        None =>
          for v in vals {
            out.push(Some(v))
          }
        Some(defs) => {
          let mut vi = 0
          for i in 0..<num_values {
            if defs[i] == max_def_level {
              out.push(Some(vals[vi]))
              vi += 1
            } else {
              out.push(None)
            }
          }
        }
      }
    (Int64Col(out), Int64Batch(vals)) =>
      match def_levels {
        None =>
          for v in vals {
            out.push(Some(v))
          }
        Some(defs) => {
          let mut vi = 0
          for i in 0..<num_values {
            if defs[i] == max_def_level {
              out.push(Some(vals[vi]))
              vi += 1
            } else {
              out.push(None)
            }
          }
        }
      }
    (FloatCol(out), FloatBatch(vals)) =>
      match def_levels {
        None =>
          for v in vals {
            out.push(Some(v))
          }
        Some(defs) => {
          let mut vi = 0
          for i in 0..<num_values {
            if defs[i] == max_def_level {
              out.push(Some(vals[vi]))
              vi += 1
            } else {
              out.push(None)
            }
          }
        }
      }
    (DoubleCol(out), DoubleBatch(vals)) =>
      match def_levels {
        None =>
          for v in vals {
            out.push(Some(v))
          }
        Some(defs) => {
          let mut vi = 0
          for i in 0..<num_values {
            if defs[i] == max_def_level {
              out.push(Some(vals[vi]))
              vi += 1
            } else {
              out.push(None)
            }
          }
        }
      }
    (StringCol(out), ByteArrayBatch(vals)) =>
      match def_levels {
        None =>
          for v in vals {
            out.push(Some(@utf8.decode_lossy(v[:])))
          }
        Some(defs) => {
          let mut vi = 0
          for i in 0..<num_values {
            if defs[i] == max_def_level {
              out.push(Some(@utf8.decode_lossy(vals[vi][:])))
              vi += 1
            } else {
              out.push(None)
            }
          }
        }
      }
    (BinaryCol(out), ByteArrayBatch(vals)) =>
      match def_levels {
        None =>
          for v in vals {
            out.push(Some(v))
          }
        Some(defs) => {
          let mut vi = 0
          for i in 0..<num_values {
            if defs[i] == max_def_level {
              out.push(Some(vals[vi]))
              vi += 1
            } else {
              out.push(None)
            }
          }
        }
      }
    (FixedBinaryCol(_, out), FixedBinaryBatch(vals)) =>
      match def_levels {
        None =>
          for v in vals {
            out.push(Some(v))
          }
        Some(defs) => {
          let mut vi = 0
          for i in 0..<num_values {
            if defs[i] == max_def_level {
              out.push(Some(vals[vi]))
              vi += 1
            } else {
              out.push(None)
            }
          }
        }
      }
    _ => raise SchemaMismatch("mismatched decoded batch and column data type")
  }
}

///|
fn decode_v1_levels(
  body : Bytes,
  cursor : Int32,
  max_level : Int32,
  enc : @encoding.Encoding,
  num_values : Int32,
) -> (Array[Int32], Int32) raise ParquetError {
  let bw = @encoding.bit_width_for_max(max_level)
  match enc {
    @encoding.Encoding::Rle => {
      let (levels, consumed) = @encoding.decode_rle_hybrid_with_len(
        body,
        bw,
        num_values,
        offset=cursor,
      ) catch {
        err => raise encoding_err_to_parquet(err)
      }
      (levels, cursor + consumed)
    }
    @encoding.Encoding::BitPacked => {
      let total_bits = num_values.to_int64() * bw.to_int64()
      let byte_len = ((total_bits + 7L) / 8L).to_int()
      let levels = @encoding.decode_bit_packed_v1(
        body,
        bw,
        num_values,
        offset=cursor,
        len=byte_len,
      ) catch {
        err => raise encoding_err_to_parquet(err)
      }
      (levels, cursor + byte_len)
    }
    _ => raise UnsupportedFeature("unsupported level encoding in DataPage V1")
  }
}

///|
fn read_column_chunk(
  file_bytes : Bytes,
  chunk : @format.ColumnChunk,
  col : @format.ColumnDescriptor,
) -> ColumnData raise ParquetError {
  let meta = match chunk.meta_data {
    Some(m) => m
    None =>
      raise Format("column chunk missing inline ColumnMetaData: " + col.name)
  }
  let total_values = meta.num_values.to_int()
  let dest = make_empty_column_data(col, total_values)
  if total_values == 0 {
    return dest
  }
  let mut dict : DictValues? = None
  // If dictionary_page_offset points to a separate offset before data_page_offset, decode it first.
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
            col.name,
          )
      }
    }
    _ => ()
  }
  let mut pos = meta.data_page_offset.to_int()
  if pos < 0 || pos >= file_bytes.length() {
    raise Format("data_page_offset out of bounds for column: " + col.name)
  }
  let mut values_read = 0
  while values_read < total_values {
    if pos >= file_bytes.length() {
      raise Format("unexpected EOF while reading pages for column: " + col.name)
    }
    let (hdr, consumed) = @format.decode_page_header(file_bytes, offset=pos) catch {
      err => raise format_err_to_parquet(err)
    }
    let body_start = pos + consumed
    if hdr.compressed_page_size < 0 ||
      body_start + hdr.compressed_page_size > file_bytes.length() {
      raise Format("truncated page payload for column: " + col.name)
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
          let (_, next_c) = decode_v1_levels(
            body,
            cursor,
            col.max_rep_level,
            d_hdr.repetition_level_encoding,
            n,
          )
          cursor = next_c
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
            if d == col.max_def_level {
              present += 1
            }
          }
          num_non_null = present
          def_levels = Some(defs)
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
        // In DataPageV2, repetition and definition levels are UNCOMPRESSED raw RLE streams.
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
            if d == col.max_def_level {
              present += 1
            }
          }
          num_non_null = present
          def_levels = Some(defs)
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
  dest
}

///|
fn append_column_data(
  dest : ColumnData,
  src : ColumnData,
  take_rows : Int32,
) -> Unit raise ParquetError {
  match (dest, src) {
    (BoolCol(d), BoolCol(s)) =>
      for i in 0..<take_rows {
        d.push(s[i])
      }
    (Int32Col(d), Int32Col(s)) =>
      for i in 0..<take_rows {
        d.push(s[i])
      }
    (Int64Col(d), Int64Col(s)) =>
      for i in 0..<take_rows {
        d.push(s[i])
      }
    (FloatCol(d), FloatCol(s)) =>
      for i in 0..<take_rows {
        d.push(s[i])
      }
    (DoubleCol(d), DoubleCol(s)) =>
      for i in 0..<take_rows {
        d.push(s[i])
      }
    (StringCol(d), StringCol(s)) =>
      for i in 0..<take_rows {
        d.push(s[i])
      }
    (BinaryCol(d), BinaryCol(s)) =>
      for i in 0..<take_rows {
        d.push(s[i])
      }
    (FixedBinaryCol(_, d), FixedBinaryCol(_, s)) =>
      for i in 0..<take_rows {
        d.push(s[i])
      }
    _ => raise SchemaMismatch("column type mismatch across row groups")
  }
}

///|
fn make_column_from_desc(
  desc : @format.ColumnDescriptor,
  data : ColumnData,
) -> Column {
  let type_length = match desc.physical_type {
    @format.PhysicalType::Int96 => Some(12)
    _ => desc.type_length
  }
  {
    name: desc.dotted_name,
    nullable: !(desc.repetition_type is @format.FieldRepetitionType::Required),
    physical_type: desc.physical_type,
    logical_type: desc.logical_type,
    converted_type: desc.converted_type,
    type_length,
    data,
  }
}

///|
fn append_column_slice(
  dest : ColumnData,
  src : ColumnData,
  start : Int32,
  end : Int32,
) -> Unit raise ParquetError {
  if end <= start {
    return
  }
  match (dest, src) {
    (BoolCol(d), BoolCol(s)) =>
      for i in start..<end {
        d.push(s[i])
      }
    (Int32Col(d), Int32Col(s)) =>
      for i in start..<end {
        d.push(s[i])
      }
    (Int64Col(d), Int64Col(s)) =>
      for i in start..<end {
        d.push(s[i])
      }
    (FloatCol(d), FloatCol(s)) =>
      for i in start..<end {
        d.push(s[i])
      }
    (DoubleCol(d), DoubleCol(s)) =>
      for i in start..<end {
        d.push(s[i])
      }
    (StringCol(d), StringCol(s)) =>
      for i in start..<end {
        d.push(s[i])
      }
    (BinaryCol(d), BinaryCol(s)) =>
      for i in start..<end {
        d.push(s[i])
      }
    (FixedBinaryCol(_, d), FixedBinaryCol(_, s)) =>
      for i in start..<end {
        d.push(s[i])
      }
    _ => raise SchemaMismatch("column type mismatch during range slice")
  }
}

///|
fn extract_ranges_from_column_data(
  src : ColumnData,
  col : @format.ColumnDescriptor,
  ranges : Array[(Int32, Int32)],
) -> ColumnData raise ParquetError {
  let mut cap = 0
  for r in ranges {
    if r.1 > r.0 {
      cap += r.1 - r.0
    }
  }
  let dest = make_empty_column_data(col, cap)
  let n = src.length()
  for r in ranges {
    let s = if r.0 < 0 { 0 } else if r.0 > n { n } else { r.0 }
    let e = if r.1 < s { s } else if r.1 > n { n } else { r.1 }
    append_column_slice(dest, src, s, e)
  }
  dest
}

///|
fn decode_data_page_into(
  dest : ColumnData,
  col : @format.ColumnDescriptor,
  codec : @compression.Codec,
  hdr : @format.PageHeader,
  raw_page : Bytes,
  dict : DictValues?,
) -> Int32 raise ParquetError {
  match hdr.page_type {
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
        return 0
      }
      let body = @compression.decompress(
        codec,
        raw_page,
        uncompressed_size=hdr.uncompressed_page_size,
      ) catch {
        err => raise compression_err_to_parquet(err)
      }
      let mut cursor = 0
      if col.max_rep_level > 0 {
        let (_, next_c) = decode_v1_levels(
          body,
          cursor,
          col.max_rep_level,
          d_hdr.repetition_level_encoding,
          n,
        )
        cursor = next_c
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
          if d == col.max_def_level {
            present += 1
          }
        }
        num_non_null = present
        def_levels = Some(defs)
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
      n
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
        return 0
      }
      let rep_len = v2.repetition_levels_byte_length
      let def_len = v2.definition_levels_byte_length
      if rep_len < 0 || def_len < 0 || rep_len + def_len > raw_page.length() {
        raise Format("invalid rep/def level byte lengths in DataPageV2")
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
          if d == col.max_def_level {
            present += 1
          }
        }
        num_non_null = present
        def_levels = Some(defs)
      }
      let val_offset = rep_len + def_len
      let compressed_val_len = raw_page.length() - val_offset
      let uncompressed_val_len = hdr.uncompressed_page_size - rep_len - def_len
      if uncompressed_val_len < 0 {
        raise Format("invalid DataPageV2 uncompressed value size")
      }
      let raw_vals = slice_bytes(raw_page, val_offset, compressed_val_len)
      let val_payload = if v2.is_compressed &&
        !(codec is @compression.Codec::Uncompressed) {
        @compression.decompress(
          codec,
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
      n
    }
    _ => 0
  }
}

///|
fn read_column_chunk_for_ranges(
  file_bytes : Bytes,
  chunk : @format.ColumnChunk,
  col : @format.ColumnDescriptor,
  rg_rows : Int32,
  ranges : Array[(Int32, Int32)],
) -> (ColumnData, Int32) raise ParquetError {
  let meta = match chunk.meta_data {
    Some(m) => m
    None =>
      raise Format("column chunk missing inline ColumnMetaData: " + col.name)
  }
  if col.max_rep_level > 0 {
    let full = read_column_chunk(file_bytes, chunk, col)
    return (extract_ranges_from_column_data(full, col, ranges), 0)
  }
  let oi_off_opt : Int32? = match chunk.offset_index_offset {
    Some(o) if o >= 0L => Some(o.to_int())
    _ => None
  }
  match oi_off_opt {
    None => {
      let full = read_column_chunk(file_bytes, chunk, col)
      (extract_ranges_from_column_data(full, col, ranges), 0)
    }
    Some(oi_off) => {
      let off_index = @format.decode_offset_index(file_bytes, offset=oi_off) catch {
        _ => {
          let full = read_column_chunk(file_bytes, chunk, col)
          return (extract_ranges_from_column_data(full, col, ranges), 0)
        }
      }
      let locs = off_index.page_locations
      let num_pages = locs.length()
      if num_pages == 0 {
        return (make_empty_column_data(col, 0), 0)
      }
      if ranges.length() == 0 {
        return (make_empty_column_data(col, 0), num_pages)
      }
      // Decode optional dictionary page once
      let mut dict : DictValues? = None
      match meta.dictionary_page_offset {
        Some(dict_off_i64) if dict_off_i64 >= 0L => {
          let dict_off = dict_off_i64.to_int()
          if dict_off >= 0 && dict_off < file_bytes.length() {
            let (hdr, consumed) = @format.decode_page_header(
              file_bytes,
              offset=dict_off,
            ) catch {
              err => raise format_err_to_parquet(err)
            }
            let next_pos = dict_off + consumed
            if hdr.compressed_page_size >= 0 &&
              next_pos + hdr.compressed_page_size <= file_bytes.length() {
              match (hdr.page_type, hdr.dictionary_page_header) {
                (@format.PageType::DictionaryPage, Some(dh)) => {
                  let raw = slice_bytes(
                    file_bytes,
                    next_pos,
                    hdr.compressed_page_size,
                  )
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
                _ => ()
              }
            }
          }
        }
        _ => ()
      }
      let mut cap = 0
      for r in ranges {
        if r.1 > r.0 {
          cap += r.1 - r.0
        }
      }
      let dest = make_empty_column_data(col, cap)
      let mut skipped = 0
      for p_idx in 0..<num_pages {
        let loc = locs[p_idx]
        let p_start = loc.first_row_index.to_int()
        let p_end = if p_idx + 1 < num_pages {
          locs[p_idx + 1].first_row_index.to_int()
        } else {
          rg_rows
        }
        // Collect overlapping sub-ranges within [p_start, p_end)
        let overlaps : Array[(Int32, Int32)] = []
        for r in ranges {
          let lo = if r.0 > p_start { r.0 } else { p_start }
          let hi = if r.1 < p_end { r.1 } else { p_end }
          if lo < hi {
            overlaps.push((lo - p_start, hi - p_start))
          }
        }
        if overlaps.length() == 0 {
          skipped += 1
          continue
        }
        let page_pos = loc.offset.to_int()
        if page_pos < 0 || page_pos >= file_bytes.length() {
          raise Format("OffsetIndex page offset out of bounds")
        }
        let (hdr, consumed) = @format.decode_page_header(
          file_bytes,
          offset=page_pos,
        ) catch {
          err => raise format_err_to_parquet(err)
        }
        let body_start = page_pos + consumed
        if hdr.compressed_page_size < 0 ||
          body_start + hdr.compressed_page_size > file_bytes.length() {
          raise Format("truncated page payload at OffsetIndex location")
        }
        let raw_page = slice_bytes(
          file_bytes,
          body_start,
          hdr.compressed_page_size,
        )
        let page_len = p_end - p_start
        if overlaps.length() == 1 &&
          overlaps[0].0 == 0 &&
          overlaps[0].1 == page_len {
          ignore(
            decode_data_page_into(dest, col, meta.codec, hdr, raw_page, dict),
          )
        } else {
          let page_buf = make_empty_column_data(col, page_len)
          ignore(
            decode_data_page_into(
              page_buf,
              col,
              meta.codec,
              hdr,
              raw_page,
              dict,
            ),
          )
          let p_actual = page_buf.length()
          for ov in overlaps {
            let s = if ov.0 < 0 {
              0
            } else if ov.0 > p_actual {
              p_actual
            } else {
              ov.0
            }
            let e = if ov.1 < s {
              s
            } else if ov.1 > p_actual {
              p_actual
            } else {
              ov.1
            }
            append_column_slice(dest, page_buf, s, e)
          }
        }
      }
      (dest, skipped)
    }
  }
}

///|
/// Read a Parquet file with optional column projection, row-group statistics &
/// Bloom Filter predicate pushdown, Page Index page skipping, row-level
/// filtering, and row limit.
pub fn read_parquet_with_options(
  bytes : Bytes,
  options : ReadOptions,
) -> ReadResult raise ParquetError {
  let (meta, schema) = read_metadata(bytes)
  let total_cols = schema.num_columns()
  // Resolve requested output columns
  let requested_names : Array[String] = []
  let requested_indices : Array[Int32] = []
  match options.columns {
    Some(names) =>
      for name in names {
        match schema.find_column(name) {
          Some(idx) => {
            requested_names.push(schema.column(idx).dotted_name)
            requested_indices.push(idx)
          }
          None => raise ColumnNotFound(name)
        }
      }
    None =>
      for i in 0..<total_cols {
        requested_names.push(schema.column(i).dotted_name)
        requested_indices.push(i)
      }
  }
  // Ensure predicate-referenced columns are also scanned for row-level filtering
  let scan_indices : Array[Int32] = Array(capacity=requested_indices.length())
  for idx in requested_indices {
    scan_indices.push(idx)
  }
  match options.predicate {
    Some(pred) => {
      let pred_cols : Array[String] = []
      collect_predicate_columns(pred, pred_cols)
      for col_name in pred_cols {
        match schema.find_column(col_name) {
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
  // Prepare accumulated column buffers
  let accum_data : Array[ColumnData] = Array(capacity=scan_indices.length())
  for idx in scan_indices {
    accum_data.push(make_empty_column_data(schema.column(idx), 0))
  }
  let total_rgs = meta.row_groups.length()
  let mut rgs_scanned = 0
  let mut rgs_pruned = 0
  let mut rgs_pruned_by_bloom = 0
  let mut pages_skipped = 0
  let mut total_kept = 0
  let limit_opt = options.max_rows
  for rg in meta.row_groups {
    match options.predicate {
      Some(pred) =>
        if can_prune_row_group(rg, schema, pred) {
          rgs_pruned += 1
          continue
        } else if can_prune_row_group_with_bloom(bytes, rg, schema, pred) {
          rgs_pruned += 1
          rgs_pruned_by_bloom += 1
          continue
        }
      None => ()
    }
    match limit_opt {
      Some(limit) if total_kept >= limit => break
      _ => ()
    }
    let page_ranges_opt : Array[(Int32, Int32)]? = match options.predicate {
      Some(pred) => eval_page_index_ranges(bytes, rg, schema, pred)
      None => None
    }
    rgs_scanned += 1
    let rg_cols : Array[Column] = Array(capacity=scan_indices.length())
    let rg_total_rows = rg.num_rows.to_int()
    let mut rg_rows = rg_total_rows
    for i in 0..<scan_indices.length() {
      let col_idx = scan_indices[i]
      if col_idx >= rg.columns.length() {
        raise Format("row group missing column chunk at index")
      }
      let desc = schema.column(col_idx)
      let data = match page_ranges_opt {
        Some(ranges) => {
          let (d, skipped) = read_column_chunk_for_ranges(
            bytes,
            rg.columns[col_idx],
            desc,
            rg_total_rows,
            ranges,
          )
          pages_skipped += skipped
          d
        }
        None => read_column_chunk(bytes, rg.columns[col_idx], desc)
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
    let take_n = match limit_opt {
      Some(limit) => {
        let rem = limit - total_kept
        if rem <= 0 {
          0
        } else if filtered.num_rows < rem {
          filtered.num_rows
        } else {
          rem
        }
      }
      None => filtered.num_rows
    }
    if take_n > 0 {
      for i in 0..<scan_indices.length() {
        append_column_data(accum_data[i], filtered.columns[i].data, take_n)
      }
      total_kept += take_n
    }
  }
  let full_cols : Array[Column] = Array(capacity=scan_indices.length())
  for i in 0..<scan_indices.length() {
    full_cols.push(
      make_column_from_desc(schema.column(scan_indices[i]), accum_data[i]),
    )
  }
  let full_table : Table = { columns: full_cols, num_rows: total_kept, }
  let final_table = if scan_indices.length() != requested_indices.length() {
    full_table.select(requested_names)
  } else {
    full_table
  }
  let stats : ReadStats = {
    total_row_groups: total_rgs,
    row_groups_scanned: rgs_scanned,
    row_groups_pruned: rgs_pruned,
    row_groups_pruned_by_bloom: rgs_pruned_by_bloom,
    pages_skipped,
    total_columns: total_cols,
    columns_projected: requested_names.length(),
    total_rows_in_file: meta.num_rows,
    rows_returned: final_table.num_rows,
  }
  { table: final_table, metadata: meta, schema, stats, }
}

///|
/// Read an entire Apache Parquet binary into an in-memory `Table`.
pub fn read_parquet(bytes : Bytes) -> Table raise ParquetError {
  read_parquet_with_options(bytes, ReadOptions::default()).table
}
