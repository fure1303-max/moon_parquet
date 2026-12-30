///|
/// Preferred column value encoding strategy for `write_parquet`.
#derive(Eq, @debug.Debug)
pub(all) enum ColumnEncoding {
  Auto
  Plain
  Dictionary
  DeltaBinaryPacked
  DeltaLengthByteArray
  DeltaByteArray
  ByteStreamSplit
}

///|
/// Configuration for `write_parquet`.
#derive(Eq, @debug.Debug)
pub(all) struct WriterConfig {
  codec : @compression.Codec
  encoding : ColumnEncoding
  row_group_size : Int32
  data_page_v2 : Bool
  write_statistics : Bool
  write_bloom_filter : Bool
  bloom_filter_fpp : Double
  write_page_index : Bool
  data_page_max_rows : Int32
  created_by : String
  key_value_metadata : Array[@format.KeyValue]
}

///|
/// Default writer configuration: Snappy compression, Auto encoding, 65,536 rows
/// per row group, DataPage V1, and full column statistics enabled.
pub fn WriterConfig::default() -> WriterConfig {
  {
    codec: @compression.Codec::Snappy,
    encoding: Auto,
    row_group_size: 65536,
    data_page_v2: false,
    write_statistics: true,
    write_bloom_filter: false,
    bloom_filter_fpp: 0.01,
    write_page_index: false,
    data_page_max_rows: 0,
    created_by: "fure1303-max/moon_parquet version 0.2.1",
    key_value_metadata: [],
  }
}

///|
fn encode_u32_le_bytes(v : UInt32) -> Bytes {
  let out = FixedArray::make(4, b'\x00')
  out[0] = (v & 0xFFU).to_byte()
  out[1] = ((v >> 8) & 0xFFU).to_byte()
  out[2] = ((v >> 16) & 0xFFU).to_byte()
  out[3] = ((v >> 24) & 0xFFU).to_byte()
  Bytes::from_array(out[:])
}

///|
fn encode_u64_le_bytes(v : UInt64) -> Bytes {
  let out = FixedArray::make(8, b'\x00')
  out[0] = (v & 0xFFUL).to_byte()
  out[1] = ((v >> 8) & 0xFFUL).to_byte()
  out[2] = ((v >> 16) & 0xFFUL).to_byte()
  out[3] = ((v >> 24) & 0xFFUL).to_byte()
  out[4] = ((v >> 32) & 0xFFUL).to_byte()
  out[5] = ((v >> 40) & 0xFFUL).to_byte()
  out[6] = ((v >> 48) & 0xFFUL).to_byte()
  out[7] = ((v >> 56) & 0xFFUL).to_byte()
  Bytes::from_array(out[:])
}

///|
fn compute_chunk_statistics(
  data : ColumnData,
  start : Int32,
  end : Int32,
) -> (@format.Statistics, Int32) {
  let mut null_count = 0
  let mut min_bytes : Bytes? = None
  let mut max_bytes : Bytes? = None
  match data {
    BoolCol(a) => {
      let mut has = false
      let mut mn = false
      let mut mx = false
      for i in start..<end {
        match a[i] {
          None => null_count += 1
          Some(v) =>
            if !has {
              mn = v
              mx = v
              has = true
            } else {
              if !v && mn {
                mn = v
              }
              if v && !mx {
                mx = v
              }
            }
        }
      }
      if has {
        min_bytes = Some(if mn { b"\x01" } else { b"\x00" })
        max_bytes = Some(if mx { b"\x01" } else { b"\x00" })
      }
    }
    Int32Col(a) => {
      let mut has = false
      let mut mn = 0
      let mut mx = 0
      for i in start..<end {
        match a[i] {
          None => null_count += 1
          Some(v) =>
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
        }
      }
      if has {
        min_bytes = Some(encode_u32_le_bytes(mn.reinterpret_as_uint()))
        max_bytes = Some(encode_u32_le_bytes(mx.reinterpret_as_uint()))
      }
    }
    Int64Col(a) => {
      let mut has = false
      let mut mn = 0L
      let mut mx = 0L
      for i in start..<end {
        match a[i] {
          None => null_count += 1
          Some(v) =>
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
        }
      }
      if has {
        min_bytes = Some(encode_u64_le_bytes(mn.reinterpret_as_uint64()))
        max_bytes = Some(encode_u64_le_bytes(mx.reinterpret_as_uint64()))
      }
    }
    FloatCol(a) => {
      let mut has = false
      let mut mn : Float = 0.0
      let mut mx : Float = 0.0
      for i in start..<end {
        match a[i] {
          None => null_count += 1
          Some(v) =>
            if v == v {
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
            }
        }
      }
      if has {
        // Parquet spec: normalize -0.0 / +0.0 for min/max bounds
        let mn_bits = if mn == 0.0 {
          0x8000_0000U
        } else {
          mn.reinterpret_as_uint()
        }
        let mx_bits = if mx == 0.0 {
          0x0000_0000U
        } else {
          mx.reinterpret_as_uint()
        }
        min_bytes = Some(encode_u32_le_bytes(mn_bits))
        max_bytes = Some(encode_u32_le_bytes(mx_bits))
      }
    }
    DoubleCol(a) => {
      let mut has = false
      let mut mn = 0.0
      let mut mx = 0.0
      for i in start..<end {
        match a[i] {
          None => null_count += 1
          Some(v) =>
            if v == v {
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
            }
        }
      }
      if has {
        let mn_bits = if mn == 0.0 {
          0x8000_0000_0000_0000UL
        } else {
          mn.reinterpret_as_uint64()
        }
        let mx_bits = if mx == 0.0 {
          0x0000_0000_0000_0000UL
        } else {
          mx.reinterpret_as_uint64()
        }
        min_bytes = Some(encode_u64_le_bytes(mn_bits))
        max_bytes = Some(encode_u64_le_bytes(mx_bits))
      }
    }
    StringCol(a) => {
      let mut has = false
      let mut mn : Bytes = b""
      let mut mx : Bytes = b""
      for i in start..<end {
        match a[i] {
          None => null_count += 1
          Some(s) => {
            let b = @utf8.encode(s[:])
            if !has {
              mn = b
              mx = b
              has = true
            } else {
              if compare_bytes_unsigned(b, mn) < 0 {
                mn = b
              }
              if compare_bytes_unsigned(b, mx) > 0 {
                mx = b
              }
            }
          }
        }
      }
      if has {
        min_bytes = Some(mn)
        max_bytes = Some(mx)
      }
    }
    BinaryCol(a) | FixedBinaryCol(_, a) => {
      let mut has = false
      let mut mn : Bytes = b""
      let mut mx : Bytes = b""
      for i in start..<end {
        match a[i] {
          None => null_count += 1
          Some(b) =>
            if !has {
              mn = b
              mx = b
              has = true
            } else {
              if compare_bytes_unsigned(b, mn) < 0 {
                mn = b
              }
              if compare_bytes_unsigned(b, mx) > 0 {
                mx = b
              }
            }
        }
      }
      if has {
        min_bytes = Some(mn)
        max_bytes = Some(mx)
      }
    }
  }
  let exact = match min_bytes {
    Some(_) => Some(true)
    None => None
  }
  let stats : @format.Statistics = {
    max: max_bytes,
    min: min_bytes,
    null_count: Some(null_count.to_int64()),
    distinct_count: None,
    max_value: max_bytes,
    min_value: min_bytes,
    is_max_value_exact: exact,
    is_min_value_exact: exact,
  }
  (stats, null_count)
}

///|
priv struct EncodedColumnValues {
  dict_payload : (Bytes, Int32)?
  data_payload : Bytes
  data_encoding : @encoding.Encoding
}

///|
/// Encode dictionary indices for Parquet `RLE_DICTIONARY` pages.
/// When a dictionary has only 1 entry (`max_idx == 0`), uses `bit_width = 1`
/// (matching PyArrow / parquet-cpp, which rejects empty 0-bit RLE streams).
fn encode_parquet_dict_indices(indices : Array[Int32]) -> Bytes {
  if indices.length() == 0 {
    return b"\x00"
  }
  let mut max_val = 0
  for idx in indices {
    if idx > max_val {
      max_val = idx
    }
  }
  if max_val == 0 {
    let payload = @encoding.encode_rle_hybrid(indices, 1)
    let buf = @buffer.Buffer(capacity=1 + payload.length())
    buf.write_byte(b'\x01')
    buf.write_bytesview(payload[:])
    return buf.to_bytes()
  }
  @encoding.encode_rle_dict_indices(indices)
}

///|
fn encode_chunk_values(
  data : ColumnData,
  start : Int32,
  end : Int32,
  requested : ColumnEncoding,
) -> EncodedColumnValues raise ParquetError {
  match data {
    BoolCol(a) => {
      let vals : Array[Bool] = []
      for i in start..<end {
        if a[i] is Some(v) {
          vals.push(v)
        }
      }
      {
        dict_payload: None,
        data_payload: @encoding.encode_plain_bool(vals),
        data_encoding: @encoding.Encoding::Plain,
      }
    }
    Int32Col(a) => {
      let vals : Array[Int32] = []
      for i in start..<end {
        if a[i] is Some(v) {
          vals.push(v)
        }
      }
      if vals.length() == 0 {
        return {
          dict_payload: None,
          data_payload: b"",
          data_encoding: @encoding.Encoding::Plain,
        }
      }
      match requested {
        Dictionary => {
          let dict : Array[Int32] = []
          let map : Map[Int32, Int32] = Map([])
          let indices : Array[Int32] = Array(capacity=vals.length())
          for v in vals {
            match map.get(v) {
              Some(idx) => indices.push(idx)
              None => {
                let idx = dict.length()
                dict.push(v)
                map[v] = idx
                indices.push(idx)
              }
            }
          }
          {
            dict_payload: Some(
              (@encoding.encode_plain_int32(dict), dict.length()),
            ),
            data_payload: encode_parquet_dict_indices(indices),
            data_encoding: @encoding.Encoding::RleDictionary,
          }
        }
        DeltaBinaryPacked =>
          {
            dict_payload: None,
            data_payload: @encoding.encode_delta_binary_packed_int32(vals),
            data_encoding: @encoding.Encoding::DeltaBinaryPacked,
          }
        ByteStreamSplit =>
          {
            dict_payload: None,
            data_payload: @encoding.encode_byte_stream_split_int32(vals),
            data_encoding: @encoding.Encoding::ByteStreamSplit,
          }
        _ =>
          {
            dict_payload: None,
            data_payload: @encoding.encode_plain_int32(vals),
            data_encoding: @encoding.Encoding::Plain,
          }
      }
    }
    Int64Col(a) => {
      let vals : Array[Int64] = []
      for i in start..<end {
        if a[i] is Some(v) {
          vals.push(v)
        }
      }
      if vals.length() == 0 {
        return {
          dict_payload: None,
          data_payload: b"",
          data_encoding: @encoding.Encoding::Plain,
        }
      }
      match requested {
        Dictionary => {
          let dict : Array[Int64] = []
          let map : Map[Int64, Int32] = Map([])
          let indices : Array[Int32] = Array(capacity=vals.length())
          for v in vals {
            match map.get(v) {
              Some(idx) => indices.push(idx)
              None => {
                let idx = dict.length()
                dict.push(v)
                map[v] = idx
                indices.push(idx)
              }
            }
          }
          {
            dict_payload: Some(
              (@encoding.encode_plain_int64(dict), dict.length()),
            ),
            data_payload: encode_parquet_dict_indices(indices),
            data_encoding: @encoding.Encoding::RleDictionary,
          }
        }
        DeltaBinaryPacked =>
          {
            dict_payload: None,
            data_payload: @encoding.encode_delta_binary_packed_int64(vals),
            data_encoding: @encoding.Encoding::DeltaBinaryPacked,
          }
        ByteStreamSplit =>
          {
            dict_payload: None,
            data_payload: @encoding.encode_byte_stream_split_int64(vals),
            data_encoding: @encoding.Encoding::ByteStreamSplit,
          }
        _ =>
          {
            dict_payload: None,
            data_payload: @encoding.encode_plain_int64(vals),
            data_encoding: @encoding.Encoding::Plain,
          }
      }
    }
    FloatCol(a) => {
      let vals : Array[Float] = []
      for i in start..<end {
        if a[i] is Some(v) {
          vals.push(v)
        }
      }
      if vals.length() == 0 {
        return {
          dict_payload: None,
          data_payload: b"",
          data_encoding: @encoding.Encoding::Plain,
        }
      }
      match requested {
        Dictionary => {
          let dict : Array[Float] = []
          let map : Map[UInt32, Int32] = Map([])
          let indices : Array[Int32] = Array(capacity=vals.length())
          for v in vals {
            let bits = v.reinterpret_as_uint()
            match map.get(bits) {
              Some(idx) => indices.push(idx)
              None => {
                let idx = dict.length()
                dict.push(v)
                map[bits] = idx
                indices.push(idx)
              }
            }
          }
          {
            dict_payload: Some(
              (@encoding.encode_plain_float(dict), dict.length()),
            ),
            data_payload: encode_parquet_dict_indices(indices),
            data_encoding: @encoding.Encoding::RleDictionary,
          }
        }
        ByteStreamSplit =>
          {
            dict_payload: None,
            data_payload: @encoding.encode_byte_stream_split_float(vals),
            data_encoding: @encoding.Encoding::ByteStreamSplit,
          }
        _ =>
          {
            dict_payload: None,
            data_payload: @encoding.encode_plain_float(vals),
            data_encoding: @encoding.Encoding::Plain,
          }
      }
    }
    DoubleCol(a) => {
      let vals : Array[Double] = []
      for i in start..<end {
        if a[i] is Some(v) {
          vals.push(v)
        }
      }
      if vals.length() == 0 {
        return {
          dict_payload: None,
          data_payload: b"",
          data_encoding: @encoding.Encoding::Plain,
        }
      }
      match requested {
        Dictionary => {
          let dict : Array[Double] = []
          let map : Map[UInt64, Int32] = Map([])
          let indices : Array[Int32] = Array(capacity=vals.length())
          for v in vals {
            let bits = v.reinterpret_as_uint64()
            match map.get(bits) {
              Some(idx) => indices.push(idx)
              None => {
                let idx = dict.length()
                dict.push(v)
                map[bits] = idx
                indices.push(idx)
              }
            }
          }
          {
            dict_payload: Some(
              (@encoding.encode_plain_double(dict), dict.length()),
            ),
            data_payload: encode_parquet_dict_indices(indices),
            data_encoding: @encoding.Encoding::RleDictionary,
          }
        }
        ByteStreamSplit =>
          {
            dict_payload: None,
            data_payload: @encoding.encode_byte_stream_split_double(vals),
            data_encoding: @encoding.Encoding::ByteStreamSplit,
          }
        _ =>
          {
            dict_payload: None,
            data_payload: @encoding.encode_plain_double(vals),
            data_encoding: @encoding.Encoding::Plain,
          }
      }
    }
    StringCol(a) => {
      let vals : Array[Bytes] = []
      for i in start..<end {
        if a[i] is Some(s) {
          vals.push(@utf8.encode(s[:]))
        }
      }
      encode_byte_array_values(vals, requested)
    }
    BinaryCol(a) => {
      let vals : Array[Bytes] = []
      for i in start..<end {
        if a[i] is Some(b) {
          vals.push(b)
        }
      }
      encode_byte_array_values(vals, requested)
    }
    FixedBinaryCol(flen, a) => {
      let vals : Array[Bytes] = []
      for i in start..<end {
        if a[i] is Some(b) {
          if b.length() != flen {
            raise SchemaMismatch(
              "fixed binary value length mismatch: expected " +
              flen.to_string() +
              ", got " +
              b.length().to_string(),
            )
          }
          vals.push(b)
        }
      }
      if vals.length() == 0 {
        return {
          dict_payload: None,
          data_payload: b"",
          data_encoding: @encoding.Encoding::Plain,
        }
      }
      match requested {
        Dictionary => {
          let dict : Array[Bytes] = []
          let map : Map[Bytes, Int32] = Map([])
          let indices : Array[Int32] = Array(capacity=vals.length())
          for v in vals {
            match map.get(v) {
              Some(idx) => indices.push(idx)
              None => {
                let idx = dict.length()
                dict.push(v)
                map[v] = idx
                indices.push(idx)
              }
            }
          }
          let dict_bytes = @encoding.encode_plain_fixed_len_byte_array(
            dict, flen,
          ) catch {
            err => raise encoding_err_to_parquet(err)
          }
          {
            dict_payload: Some((dict_bytes, dict.length())),
            data_payload: encode_parquet_dict_indices(indices),
            data_encoding: @encoding.Encoding::RleDictionary,
          }
        }
        ByteStreamSplit => {
          let payload = @encoding.encode_byte_stream_split_fixed(vals, flen) catch {
            err => raise encoding_err_to_parquet(err)
          }
          {
            dict_payload: None,
            data_payload: payload,
            data_encoding: @encoding.Encoding::ByteStreamSplit,
          }
        }
        DeltaByteArray =>
          {
            dict_payload: None,
            data_payload: @encoding.encode_delta_byte_array(vals),
            data_encoding: @encoding.Encoding::DeltaByteArray,
          }
        _ => {
          let payload = @encoding.encode_plain_fixed_len_byte_array(vals, flen) catch {
            err => raise encoding_err_to_parquet(err)
          }
          {
            dict_payload: None,
            data_payload: payload,
            data_encoding: @encoding.Encoding::Plain,
          }
        }
      }
    }
  }
}

///|
fn encode_byte_array_values(
  vals : Array[Bytes],
  requested : ColumnEncoding,
) -> EncodedColumnValues {
  if vals.length() == 0 {
    return {
      dict_payload: None,
      data_payload: b"",
      data_encoding: @encoding.Encoding::Plain,
    }
  }
  let use_dict = match requested {
    Dictionary => true
    Auto =>
      if vals.length() >= 4 {
        let unique : Map[Bytes, Bool] = Map([])
        for v in vals {
          unique[v] = true
        }
        unique.length() * 2 <= vals.length()
      } else {
        false
      }
    _ => false
  }
  if use_dict {
    let dict : Array[Bytes] = []
    let map : Map[Bytes, Int32] = Map([])
    let indices : Array[Int32] = Array(capacity=vals.length())
    for v in vals {
      match map.get(v) {
        Some(idx) => indices.push(idx)
        None => {
          let idx = dict.length()
          dict.push(v)
          map[v] = idx
          indices.push(idx)
        }
      }
    }
    return {
      dict_payload: Some(
        (@encoding.encode_plain_byte_array(dict), dict.length()),
      ),
      data_payload: encode_parquet_dict_indices(indices),
      data_encoding: @encoding.Encoding::RleDictionary,
    }
  }
  match requested {
    DeltaLengthByteArray =>
      {
        dict_payload: None,
        data_payload: @encoding.encode_delta_length_byte_array(vals),
        data_encoding: @encoding.Encoding::DeltaLengthByteArray,
      }
    DeltaByteArray =>
      {
        dict_payload: None,
        data_payload: @encoding.encode_delta_byte_array(vals),
        data_encoding: @encoding.Encoding::DeltaByteArray,
      }
    _ =>
      {
        dict_payload: None,
        data_payload: @encoding.encode_plain_byte_array(vals),
        data_encoding: @encoding.Encoding::Plain,
      }
  }
}

///|
fn build_def_levels(
  data : ColumnData,
  start : Int32,
  end : Int32,
) -> Array[Int32] {
  let out : Array[Int32] = Array(capacity=end - start)
  match data {
    BoolCol(a) =>
      for i in start..<end {
        out.push(if a[i] is Some(_) { 1 } else { 0 })
      }
    Int32Col(a) =>
      for i in start..<end {
        out.push(if a[i] is Some(_) { 1 } else { 0 })
      }
    Int64Col(a) =>
      for i in start..<end {
        out.push(if a[i] is Some(_) { 1 } else { 0 })
      }
    FloatCol(a) =>
      for i in start..<end {
        out.push(if a[i] is Some(_) { 1 } else { 0 })
      }
    DoubleCol(a) =>
      for i in start..<end {
        out.push(if a[i] is Some(_) { 1 } else { 0 })
      }
    StringCol(a) =>
      for i in start..<end {
        out.push(if a[i] is Some(_) { 1 } else { 0 })
      }
    BinaryCol(a) | FixedBinaryCol(_, a) =>
      for i in start..<end {
        out.push(if a[i] is Some(_) { 1 } else { 0 })
      }
  }
  out
}

///|
fn build_schema_elements(table : Table) -> Array[@format.SchemaElement] {
  let elems : Array[@format.SchemaElement] = Array(
    capacity=1 + table.num_columns(),
  )
  elems.push({
    physical_type: None,
    type_length: None,
    repetition_type: None,
    name: "schema",
    num_children: Some(table.num_columns()),
    converted_type: None,
    scale: None,
    precision: None,
    field_id: None,
    logical_type: None,
  })
  for col in table.columns {
    let rep = if col.nullable {
      @format.FieldRepetitionType::Optional
    } else {
      @format.FieldRepetitionType::Required
    }
    let (phys, logical, converted, tlen) = match col.data {
      StringCol(_) => {
        let lt = match col.logical_type {
          Some(x) => Some(x)
          None => Some(@format.LogicalType::String)
        }
        let ct = match col.converted_type {
          Some(x) => Some(x)
          None => Some(@format.ConvertedType::Utf8)
        }
        (@format.PhysicalType::ByteArray, lt, ct, None)
      }
      FixedBinaryCol(flen, _) =>
        (
          @format.PhysicalType::FixedLenByteArray,
          col.logical_type,
          col.converted_type,
          Some(flen),
        )
      _ =>
        (
          col.physical_type,
          col.logical_type,
          col.converted_type,
          col.type_length,
        )
    }
    let (scale_opt, precision_opt) : (Int32?, Int32?) = match logical {
      Some(@format.LogicalType::Decimal(scale~, precision~)) =>
        (Some(scale), Some(precision))
      _ => (None, None)
    }
    elems.push({
      physical_type: Some(phys),
      type_length: tlen,
      repetition_type: Some(rep),
      name: col.name,
      num_children: None,
      converted_type: converted,
      scale: scale_opt,
      precision: precision_opt,
      field_id: None,
      logical_type: logical,
    })
  }
  elems
}

///|
fn build_bloom_filter_for_chunk(
  data : ColumnData,
  start : Int32,
  end : Int32,
  fpp : Double,
) -> Bytes? {
  match data {
    BoolCol(_) => None
    Int32Col(a) => {
      let uniq : Map[Int32, Bool] = Map([])
      for i in start..<end {
        if a[i] is Some(v) {
          uniq[v] = true
        }
      }
      if uniq.length() == 0 {
        return None
      }
      let bf = @format.SplitBlockBloomFilter::from_ndv(
        uniq.length().to_int64(),
        fpp~,
      )
      for i in start..<end {
        if a[i] is Some(v) {
          bf.insert_int32(v)
        }
      }
      Some(@format.encode_bloom_filter(bf))
    }
    Int64Col(a) => {
      let uniq : Map[Int64, Bool] = Map([])
      for i in start..<end {
        if a[i] is Some(v) {
          uniq[v] = true
        }
      }
      if uniq.length() == 0 {
        return None
      }
      let bf = @format.SplitBlockBloomFilter::from_ndv(
        uniq.length().to_int64(),
        fpp~,
      )
      for i in start..<end {
        if a[i] is Some(v) {
          bf.insert_int64(v)
        }
      }
      Some(@format.encode_bloom_filter(bf))
    }
    FloatCol(a) => {
      let uniq : Map[UInt32, Bool] = Map([])
      for i in start..<end {
        if a[i] is Some(v) {
          uniq[v.reinterpret_as_uint()] = true
        }
      }
      if uniq.length() == 0 {
        return None
      }
      let bf = @format.SplitBlockBloomFilter::from_ndv(
        uniq.length().to_int64(),
        fpp~,
      )
      for i in start..<end {
        if a[i] is Some(v) {
          bf.insert_float(v)
        }
      }
      Some(@format.encode_bloom_filter(bf))
    }
    DoubleCol(a) => {
      let uniq : Map[UInt64, Bool] = Map([])
      for i in start..<end {
        if a[i] is Some(v) {
          uniq[v.reinterpret_as_uint64()] = true
        }
      }
      if uniq.length() == 0 {
        return None
      }
      let bf = @format.SplitBlockBloomFilter::from_ndv(
        uniq.length().to_int64(),
        fpp~,
      )
      for i in start..<end {
        if a[i] is Some(v) {
          bf.insert_double(v)
        }
      }
      Some(@format.encode_bloom_filter(bf))
    }
    StringCol(a) => {
      let uniq : Map[String, Bool] = Map([])
      for i in start..<end {
        if a[i] is Some(v) {
          uniq[v] = true
        }
      }
      if uniq.length() == 0 {
        return None
      }
      let bf = @format.SplitBlockBloomFilter::from_ndv(
        uniq.length().to_int64(),
        fpp~,
      )
      for i in start..<end {
        if a[i] is Some(v) {
          bf.insert_string(v)
        }
      }
      Some(@format.encode_bloom_filter(bf))
    }
    BinaryCol(a) | FixedBinaryCol(_, a) => {
      let uniq : Map[Bytes, Bool] = Map([])
      for i in start..<end {
        if a[i] is Some(v) {
          uniq[v] = true
        }
      }
      if uniq.length() == 0 {
        return None
      }
      let bf = @format.SplitBlockBloomFilter::from_ndv(
        uniq.length().to_int64(),
        fpp~,
      )
      for i in start..<end {
        if a[i] is Some(v) {
          bf.insert_bytes(v)
        }
      }
      Some(@format.encode_bloom_filter(bf))
    }
  }
}

///|
fn compare_physical_stat_bytes(
  phys : @format.PhysicalType,
  a : Bytes,
  b : Bytes,
) -> Int32? {
  match phys {
    @format.PhysicalType::Boolean =>
      if a.length() >= 1 && b.length() >= 1 {
        let va = if a[0] != b'\x00' { 1 } else { 0 }
        let vb = if b[0] != b'\x00' { 1 } else { 0 }
        Some(if va < vb { -1 } else if va > vb { 1 } else { 0 })
      } else {
        None
      }
    @format.PhysicalType::Int32 =>
      if a.length() == 4 && b.length() == 4 {
        let va = read_stat_u32_le(a).reinterpret_as_int()
        let vb = read_stat_u32_le(b).reinterpret_as_int()
        Some(if va < vb { -1 } else if va > vb { 1 } else { 0 })
      } else {
        None
      }
    @format.PhysicalType::Int64 =>
      if a.length() == 8 && b.length() == 8 {
        let va = read_stat_u64_le(a).reinterpret_as_int64()
        let vb = read_stat_u64_le(b).reinterpret_as_int64()
        Some(if va < vb { -1 } else if va > vb { 1 } else { 0 })
      } else {
        None
      }
    @format.PhysicalType::Float =>
      if a.length() == 4 && b.length() == 4 {
        let va = Float::reinterpret_from_uint(read_stat_u32_le(a))
        let vb = Float::reinterpret_from_uint(read_stat_u32_le(b))
        if va != va || vb != vb {
          None
        } else {
          Some(if va < vb { -1 } else if va > vb { 1 } else { 0 })
        }
      } else {
        None
      }
    @format.PhysicalType::Double =>
      if a.length() == 8 && b.length() == 8 {
        let va = read_stat_u64_le(a).reinterpret_as_double()
        let vb = read_stat_u64_le(b).reinterpret_as_double()
        if va != va || vb != vb {
          None
        } else {
          Some(if va < vb { -1 } else if va > vb { 1 } else { 0 })
        }
      } else {
        None
      }
    @format.PhysicalType::ByteArray | @format.PhysicalType::FixedLenByteArray =>
      Some(compare_bytes_unsigned(a, b))
    @format.PhysicalType::Int96 => None
  }
}

///|
fn compute_boundary_order(
  phys : @format.PhysicalType,
  null_pages : Array[Bool],
  min_values : Array[Bytes],
  max_values : Array[Bytes],
) -> @format.BoundaryOrder {
  let non_null_indices : Array[Int32] = []
  for i in 0..<null_pages.length() {
    if !null_pages[i] {
      non_null_indices.push(i)
    }
  }
  if non_null_indices.length() <= 1 {
    return @format.BoundaryOrder::Unordered
  }
  let mut asc = true
  let mut desc = true
  for k in 1..<non_null_indices.length() {
    let prev = non_null_indices[k - 1]
    let curr = non_null_indices[k]
    match
      (
        compare_physical_stat_bytes(phys, min_values[prev], min_values[curr]),
        compare_physical_stat_bytes(phys, max_values[prev], max_values[curr]),
      ) {
      (Some(c_min), Some(c_max)) => {
        if c_min > 0 || c_max > 0 {
          asc = false
        }
        if c_min < 0 || c_max < 0 {
          desc = false
        }
      }
      _ => return @format.BoundaryOrder::Unordered
    }
  }
  if asc {
    @format.BoundaryOrder::Ascending
  } else if desc {
    @format.BoundaryOrder::Descending
  } else {
    @format.BoundaryOrder::Unordered
  }
}

///|
priv struct MultiPageEncoding {
  dict_payload : (Bytes, Int32)?
  page_payloads : Array[Bytes]
  data_encoding : @encoding.Encoding
}

///|
fn encode_chunk_multi_page(
  data : ColumnData,
  rg_start : Int32,
  rg_end : Int32,
  page_max_rows : Int32,
  requested : ColumnEncoding,
) -> MultiPageEncoding raise ParquetError {
  let rg_rows = rg_end - rg_start
  if page_max_rows <= 0 || page_max_rows >= rg_rows {
    let single = encode_chunk_values(data, rg_start, rg_end, requested)
    return {
      dict_payload: single.dict_payload,
      page_payloads: [single.data_payload],
      data_encoding: single.data_encoding,
    }
  }
  // Determine whether dictionary encoding should be shared across pages of this chunk
  let use_dict = match requested {
    Dictionary => !(data is BoolCol(_))
    Auto =>
      match data {
        StringCol(a) => {
          let uniq : Map[String, Bool] = Map([])
          let mut non_null = 0
          for i in rg_start..<rg_end {
            if a[i] is Some(v) {
              uniq[v] = true
              non_null += 1
            }
          }
          non_null >= 4 && uniq.length() * 2 <= non_null
        }
        BinaryCol(a) => {
          let uniq : Map[Bytes, Bool] = Map([])
          let mut non_null = 0
          for i in rg_start..<rg_end {
            if a[i] is Some(v) {
              uniq[v] = true
              non_null += 1
            }
          }
          non_null >= 4 && uniq.length() * 2 <= non_null
        }
        _ => false
      }
    _ => false
  }
  let page_payloads : Array[Bytes] = []
  if use_dict {
    match data {
      Int32Col(a) => {
        let dict : Array[Int32] = []
        let map : Map[Int32, Int32] = Map([])
        for i in rg_start..<rg_end {
          if a[i] is Some(v) && !map.contains(v) {
            map[v] = dict.length()
            dict.push(v)
          }
        }
        let mut p = rg_start
        while p < rg_end {
          let pe = if p + page_max_rows < rg_end {
            p + page_max_rows
          } else {
            rg_end
          }
          let idxs : Array[Int32] = []
          for i in p..<pe {
            if a[i] is Some(v) {
              idxs.push(map[v])
            }
          }
          page_payloads.push(
            if idxs.length() == 0 {
              b""
            } else {
              encode_parquet_dict_indices(idxs)
            },
          )
          p = pe
        }
        if dict.length() == 0 {
          return {
            dict_payload: None,
            page_payloads,
            data_encoding: @encoding.Encoding::Plain,
          }
        }
        return {
          dict_payload: Some(
            (@encoding.encode_plain_int32(dict), dict.length()),
          ),
          page_payloads,
          data_encoding: @encoding.Encoding::RleDictionary,
        }
      }
      Int64Col(a) => {
        let dict : Array[Int64] = []
        let map : Map[Int64, Int32] = Map([])
        for i in rg_start..<rg_end {
          if a[i] is Some(v) && !map.contains(v) {
            map[v] = dict.length()
            dict.push(v)
          }
        }
        let mut p = rg_start
        while p < rg_end {
          let pe = if p + page_max_rows < rg_end {
            p + page_max_rows
          } else {
            rg_end
          }
          let idxs : Array[Int32] = []
          for i in p..<pe {
            if a[i] is Some(v) {
              idxs.push(map[v])
            }
          }
          page_payloads.push(
            if idxs.length() == 0 {
              b""
            } else {
              encode_parquet_dict_indices(idxs)
            },
          )
          p = pe
        }
        if dict.length() == 0 {
          return {
            dict_payload: None,
            page_payloads,
            data_encoding: @encoding.Encoding::Plain,
          }
        }
        return {
          dict_payload: Some(
            (@encoding.encode_plain_int64(dict), dict.length()),
          ),
          page_payloads,
          data_encoding: @encoding.Encoding::RleDictionary,
        }
      }
      FloatCol(a) => {
        let dict : Array[Float] = []
        let map : Map[UInt32, Int32] = Map([])
        for i in rg_start..<rg_end {
          if a[i] is Some(v) {
            let bits = v.reinterpret_as_uint()
            if !map.contains(bits) {
              map[bits] = dict.length()
              dict.push(v)
            }
          }
        }
        let mut p = rg_start
        while p < rg_end {
          let pe = if p + page_max_rows < rg_end {
            p + page_max_rows
          } else {
            rg_end
          }
          let idxs : Array[Int32] = []
          for i in p..<pe {
            if a[i] is Some(v) {
              idxs.push(map[v.reinterpret_as_uint()])
            }
          }
          page_payloads.push(
            if idxs.length() == 0 {
              b""
            } else {
              encode_parquet_dict_indices(idxs)
            },
          )
          p = pe
        }
        if dict.length() == 0 {
          return {
            dict_payload: None,
            page_payloads,
            data_encoding: @encoding.Encoding::Plain,
          }
        }
        return {
          dict_payload: Some(
            (@encoding.encode_plain_float(dict), dict.length()),
          ),
          page_payloads,
          data_encoding: @encoding.Encoding::RleDictionary,
        }
      }
      DoubleCol(a) => {
        let dict : Array[Double] = []
        let map : Map[UInt64, Int32] = Map([])
        for i in rg_start..<rg_end {
          if a[i] is Some(v) {
            let bits = v.reinterpret_as_uint64()
            if !map.contains(bits) {
              map[bits] = dict.length()
              dict.push(v)
            }
          }
        }
        let mut p = rg_start
        while p < rg_end {
          let pe = if p + page_max_rows < rg_end {
            p + page_max_rows
          } else {
            rg_end
          }
          let idxs : Array[Int32] = []
          for i in p..<pe {
            if a[i] is Some(v) {
              idxs.push(map[v.reinterpret_as_uint64()])
            }
          }
          page_payloads.push(
            if idxs.length() == 0 {
              b""
            } else {
              encode_parquet_dict_indices(idxs)
            },
          )
          p = pe
        }
        if dict.length() == 0 {
          return {
            dict_payload: None,
            page_payloads,
            data_encoding: @encoding.Encoding::Plain,
          }
        }
        return {
          dict_payload: Some(
            (@encoding.encode_plain_double(dict), dict.length()),
          ),
          page_payloads,
          data_encoding: @encoding.Encoding::RleDictionary,
        }
      }
      StringCol(a) => {
        let dict : Array[Bytes] = []
        let map : Map[String, Int32] = Map([])
        for i in rg_start..<rg_end {
          if a[i] is Some(s) && !map.contains(s) {
            map[s] = dict.length()
            dict.push(@utf8.encode(s[:]))
          }
        }
        let mut p = rg_start
        while p < rg_end {
          let pe = if p + page_max_rows < rg_end {
            p + page_max_rows
          } else {
            rg_end
          }
          let idxs : Array[Int32] = []
          for i in p..<pe {
            if a[i] is Some(s) {
              idxs.push(map[s])
            }
          }
          page_payloads.push(
            if idxs.length() == 0 {
              b""
            } else {
              encode_parquet_dict_indices(idxs)
            },
          )
          p = pe
        }
        if dict.length() == 0 {
          return {
            dict_payload: None,
            page_payloads,
            data_encoding: @encoding.Encoding::Plain,
          }
        }
        return {
          dict_payload: Some(
            (@encoding.encode_plain_byte_array(dict), dict.length()),
          ),
          page_payloads,
          data_encoding: @encoding.Encoding::RleDictionary,
        }
      }
      BinaryCol(a) => {
        let dict : Array[Bytes] = []
        let map : Map[Bytes, Int32] = Map([])
        for i in rg_start..<rg_end {
          if a[i] is Some(b) && !map.contains(b) {
            map[b] = dict.length()
            dict.push(b)
          }
        }
        let mut p = rg_start
        while p < rg_end {
          let pe = if p + page_max_rows < rg_end {
            p + page_max_rows
          } else {
            rg_end
          }
          let idxs : Array[Int32] = []
          for i in p..<pe {
            if a[i] is Some(b) {
              idxs.push(map[b])
            }
          }
          page_payloads.push(
            if idxs.length() == 0 {
              b""
            } else {
              encode_parquet_dict_indices(idxs)
            },
          )
          p = pe
        }
        if dict.length() == 0 {
          return {
            dict_payload: None,
            page_payloads,
            data_encoding: @encoding.Encoding::Plain,
          }
        }
        return {
          dict_payload: Some(
            (@encoding.encode_plain_byte_array(dict), dict.length()),
          ),
          page_payloads,
          data_encoding: @encoding.Encoding::RleDictionary,
        }
      }
      FixedBinaryCol(flen, a) => {
        let dict : Array[Bytes] = []
        let map : Map[Bytes, Int32] = Map([])
        for i in rg_start..<rg_end {
          if a[i] is Some(b) {
            if b.length() != flen {
              raise SchemaMismatch(
                "fixed binary value length mismatch: expected " +
                flen.to_string() +
                ", got " +
                b.length().to_string(),
              )
            }
            if !map.contains(b) {
              map[b] = dict.length()
              dict.push(b)
            }
          }
        }
        let mut p = rg_start
        while p < rg_end {
          let pe = if p + page_max_rows < rg_end {
            p + page_max_rows
          } else {
            rg_end
          }
          let idxs : Array[Int32] = []
          for i in p..<pe {
            if a[i] is Some(b) {
              idxs.push(map[b])
            }
          }
          page_payloads.push(
            if idxs.length() == 0 {
              b""
            } else {
              encode_parquet_dict_indices(idxs)
            },
          )
          p = pe
        }
        if dict.length() == 0 {
          return {
            dict_payload: None,
            page_payloads,
            data_encoding: @encoding.Encoding::Plain,
          }
        }
        let dict_bytes = @encoding.encode_plain_fixed_len_byte_array(dict, flen) catch {
          err => raise encoding_err_to_parquet(err)
        }
        return {
          dict_payload: Some((dict_bytes, dict.length())),
          page_payloads,
          data_encoding: @encoding.Encoding::RleDictionary,
        }
      }
      BoolCol(_) => ()
    }
  }
  // Non-dictionary multi-page encoding
  let non_dict_req = match requested {
    Auto | Dictionary => ColumnEncoding::Plain
    other => other
  }
  let mut enc = @encoding.Encoding::Plain
  let mut p = rg_start
  while p < rg_end {
    let pe = if p + page_max_rows < rg_end { p + page_max_rows } else { rg_end }
    let single = encode_chunk_values(data, p, pe, non_dict_req)
    if single.data_payload.length() > 0 {
      enc = single.data_encoding
    }
    page_payloads.push(single.data_payload)
    p = pe
  }
  { dict_payload: None, page_payloads, data_encoding: enc, }
}

///|
/// Serialize an in-memory `Table` into a spec-compliant Apache Parquet binary.
pub fn write_parquet(
  table : Table,
  config~ : WriterConfig = WriterConfig::default(),
) -> Bytes raise ParquetError {
  if config.row_group_size <= 0 {
    raise InvalidArgument("row_group_size must be > 0")
  }
  for col in table.columns {
    if col.data.length() != table.num_rows {
      raise SchemaMismatch(
        "column '" + col.name + "' length does not match table.num_rows",
      )
    }
  }
  let file_buf = @buffer.Buffer()
  file_buf.write_bytesview(@format.PARQUET_MAGIC[:])
  let schema_elems = build_schema_elements(table)
  let row_groups : Array[@format.RowGroup] = []
  let pending_blooms : Array[(Int32, Int32, Bytes)] = []
  let pending_page_indexes : Array[
    (Int32, Int32, @format.ColumnIndex, @format.OffsetIndex),
  ] = []
  let mut rg_start = 0
  let mut rg_ordinal = 0
  while rg_start < table.num_rows {
    let rg_end = if rg_start + config.row_group_size < table.num_rows {
      rg_start + config.row_group_size
    } else {
      table.num_rows
    }
    let rg_rows = rg_end - rg_start
    let rg_file_offset = file_buf.length().to_int64()
    let col_chunks : Array[@format.ColumnChunk] = Array(
      capacity=table.num_columns(),
    )
    let mut rg_total_uncompressed = 0L
    let mut rg_total_compressed = 0L
    let eff_page_rows = if config.data_page_max_rows > 0 &&
      config.data_page_max_rows < rg_rows {
      config.data_page_max_rows
    } else {
      rg_rows
    }
    for col_idx in 0..<table.columns.length() {
      let col = table.columns[col_idx]
      let chunk_start_offset = file_buf.length().to_int64()
      let (stats_raw, _) = compute_chunk_statistics(col.data, rg_start, rg_end)
      let stats_opt : @format.Statistics? = if config.write_statistics {
        Some(stats_raw)
      } else {
        None
      }
      let encoded = encode_chunk_multi_page(
        col.data,
        rg_start,
        rg_end,
        eff_page_rows,
        config.encoding,
      )
      let mut dict_offset : Int64? = None
      let mut chunk_uncompressed = 0L
      let mut chunk_compressed = 0L
      let encodings : Array[@encoding.Encoding] = []
      let encoding_stats : Array[@format.PageEncodingStats] = []
      // Write optional DictionaryPage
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
      // Write 1 or more DataPages (V1 or V2)
      let data_page_offset = file_buf.length().to_int64()
      let num_pages = encoded.page_payloads.length()
      let pi_null_pages : Array[Bool] = Array(capacity=num_pages)
      let pi_min_values : Array[Bytes] = Array(capacity=num_pages)
      let pi_max_values : Array[Bytes] = Array(capacity=num_pages)
      let pi_null_counts : Array[Int64] = Array(capacity=num_pages)
      let pi_locations : Array[@format.PageLocation] = Array(capacity=num_pages)
      let mut p_idx = 0
      let mut p_start = rg_start
      while p_start < rg_end {
        let p_end = if p_start + eff_page_rows < rg_end {
          p_start + eff_page_rows
        } else {
          rg_end
        }
        let p_rows = p_end - p_start
        let page_offset = file_buf.length().to_int64()
        let (p_stats_raw, p_nulls) = compute_chunk_statistics(
          col.data,
          p_start,
          p_end,
        )
        let p_stats_opt : @format.Statistics? = if config.write_statistics {
          Some(p_stats_raw)
        } else {
          None
        }
        let page_val_payload = encoded.page_payloads[p_idx]
        let page_enc = if page_val_payload.length() == 0 &&
          p_nulls == p_rows &&
          encoded.dict_payload is None {
          @encoding.Encoding::Plain
        } else {
          encoded.data_encoding
        }
        if config.data_page_v2 {
          let def_bytes = if col.nullable {
            let defs = build_def_levels(col.data, p_start, p_end)
            @encoding.encode_rle_hybrid(defs, 1)
          } else {
            b""
          }
          let val_uncomp = page_val_payload
          let is_comp = !(config.codec is @compression.Codec::Uncompressed)
          let val_comp = if is_comp {
            @compression.compress(config.codec, val_uncomp)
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
              num_values: p_rows,
              num_nulls: p_nulls,
              num_rows: p_rows,
              encoding: page_enc,
              definition_levels_byte_length: def_bytes.length(),
              repetition_levels_byte_length: 0,
              is_compressed: is_comp,
              statistics: p_stats_opt,
            }),
          }
          let hdr_bytes = @format.encode_page_header(data_hdr)
          file_buf.write_bytesview(hdr_bytes[:])
          file_buf.write_bytesview(def_bytes[:])
          file_buf.write_bytesview(val_comp[:])
          chunk_uncompressed += hdr_bytes.length().to_int64() +
            page_uncomp_size.to_int64()
          chunk_compressed += hdr_bytes.length().to_int64() +
            page_comp_size.to_int64()
        } else {
          let body_buf = @buffer.Buffer()
          if col.nullable {
            let defs = build_def_levels(col.data, p_start, p_end)
            let def_bytes = @encoding.encode_rle_hybrid_with_len(defs, 1)
            body_buf.write_bytesview(def_bytes[:])
          }
          body_buf.write_bytesview(page_val_payload[:])
          let body_uncomp = body_buf.to_bytes()
          let body_comp = @compression.compress(config.codec, body_uncomp)
          let data_hdr : @format.PageHeader = {
            page_type: @format.PageType::DataPage,
            uncompressed_page_size: body_uncomp.length(),
            compressed_page_size: body_comp.length(),
            crc: None,
            data_page_header: Some({
              num_values: p_rows,
              encoding: page_enc,
              definition_level_encoding: @encoding.Encoding::Rle,
              repetition_level_encoding: @encoding.Encoding::Rle,
              statistics: p_stats_opt,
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
        }
        if config.write_page_index {
          let page_disk_size = (file_buf.length().to_int64() - page_offset).to_int()
          pi_locations.push({
            offset: page_offset,
            compressed_page_size: page_disk_size,
            first_row_index: (p_start - rg_start).to_int64(),
          })
          let is_null_page = p_nulls == p_rows
          pi_null_pages.push(is_null_page)
          pi_min_values.push(
            if is_null_page {
              b""
            } else {
              p_stats_raw.min_value.unwrap_or(b"")
            },
          )
          pi_max_values.push(
            if is_null_page {
              b""
            } else {
              p_stats_raw.max_value.unwrap_or(b"")
            },
          )
          pi_null_counts.push(p_nulls.to_int64())
        }
        p_idx += 1
        p_start = p_end
      }
      if !config.data_page_v2 && col.nullable {
        encodings.push(@encoding.Encoding::Rle)
      }
      encodings.push(encoded.data_encoding)
      encoding_stats.push({
        page_type: if config.data_page_v2 {
          @format.PageType::DataPageV2
        } else {
          @format.PageType::DataPage
        },
        encoding: encoded.data_encoding,
        count: p_idx,
      })
      let phys = match col.data {
        StringCol(_) => @format.PhysicalType::ByteArray
        FixedBinaryCol(_, _) => @format.PhysicalType::FixedLenByteArray
        _ => col.physical_type
      }
      if config.write_bloom_filter {
        match
          build_bloom_filter_for_chunk(
            col.data,
            rg_start,
            rg_end,
            config.bloom_filter_fpp,
          ) {
          Some(bf_bytes) => pending_blooms.push((rg_ordinal, col_idx, bf_bytes))
          None => ()
        }
      }
      if config.write_page_index && pi_locations.length() > 0 {
        let boundary_order = compute_boundary_order(
          phys, pi_null_pages, pi_min_values, pi_max_values,
        )
        let col_index : @format.ColumnIndex = {
          null_pages: pi_null_pages,
          min_values: pi_min_values,
          max_values: pi_max_values,
          boundary_order,
          null_counts: Some(pi_null_counts),
        }
        let off_index : @format.OffsetIndex = {
          page_locations: pi_locations,
          unencoded_byte_array_data_bytes: None,
        }
        pending_page_indexes.push((rg_ordinal, col_idx, col_index, off_index))
      }
      let col_meta : @format.ColumnMetaData = {
        physical_type: phys,
        encodings,
        path_in_schema: [col.name],
        codec: config.codec,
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
  // Emit Split-Block Bloom Filters (before Page Indexes & Footer)
  for item in pending_blooms {
    let (rg_i, col_i, bf_bytes) = item
    let bf_offset = file_buf.length().to_int64()
    file_buf.write_bytesview(bf_bytes[:])
    let cc = row_groups[rg_i].columns[col_i]
    match cc.meta_data {
      Some(md) => {
        let updated_md : @format.ColumnMetaData = {
          ..md,
          bloom_filter_offset: Some(bf_offset),
          bloom_filter_length: Some(bf_bytes.length()),
        }
        row_groups[rg_i].columns[col_i] = { ..cc, meta_data: Some(updated_md), }
      }
      None => ()
    }
  }
  // Emit Page Indexes (ColumnIndex + OffsetIndex) right before FileMetaData
  for item in pending_page_indexes {
    let (rg_i, col_i, col_index, off_index) = item
    let ci_bytes = @format.encode_column_index(col_index)
    let ci_offset = file_buf.length().to_int64()
    file_buf.write_bytesview(ci_bytes[:])
    let oi_bytes = @format.encode_offset_index(off_index)
    let oi_offset = file_buf.length().to_int64()
    file_buf.write_bytesview(oi_bytes[:])
    let cc = row_groups[rg_i].columns[col_i]
    row_groups[rg_i].columns[col_i] = {
      ..cc,
      column_index_offset: Some(ci_offset),
      column_index_length: Some(ci_bytes.length()),
      offset_index_offset: Some(oi_offset),
      offset_index_length: Some(oi_bytes.length()),
    }
  }
  let kv_opt : Array[@format.KeyValue]? = if config.key_value_metadata.length() >
    0 {
    Some(config.key_value_metadata)
  } else {
    None
  }
  let file_meta : @format.FileMetaData = {
    version: 2,
    schema: schema_elems,
    num_rows: table.num_rows.to_int64(),
    row_groups,
    key_value_metadata: kv_opt,
    created_by: Some(config.created_by),
  }
  let footer_and_magic = @format.encode_footer_and_magic(file_meta)
  file_buf.write_bytesview(footer_and_magic[:])
  file_buf.to_bytes()
}
