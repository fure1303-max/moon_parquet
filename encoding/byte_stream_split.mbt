///|
/// Encode fixed-length byte arrays (arbitrary width `fixed_len`) using
/// Apache Parquet `BYTE_STREAM_SPLIT`.
///
/// Places byte `k` of all `N` values contiguously in stream `k`.
pub fn encode_byte_stream_split_fixed(
  values : Array[Bytes],
  fixed_len : Int32,
) -> Bytes raise EncodingError {
  if fixed_len < 0 {
    raise InvalidData("negative fixed_len in encode_byte_stream_split_fixed")
  }
  let n = values.length()
  for v in values {
    if v.length() != fixed_len {
      raise LengthMismatch(expected=fixed_len, actual=v.length())
    }
  }
  if n == 0 || fixed_len == 0 {
    return b""
  }
  let out = FixedArray::make(n * fixed_len, b'\x00')
  for i in 0..<n {
    let v = values[i]
    for k in 0..<fixed_len {
      out[k * n + i] = v[k]
    }
  }
  Bytes::from_array(out[:])
}

///|
/// Decode `count` fixed-length byte arrays (width `fixed_len`) from
/// Apache Parquet `BYTE_STREAM_SPLIT`.
pub fn decode_byte_stream_split_fixed(
  data : Bytes,
  fixed_len : Int32,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Bytes] raise EncodingError {
  if fixed_len < 0 {
    raise InvalidData("negative fixed_len in decode_byte_stream_split_fixed")
  }
  if count < 0 {
    raise InvalidData("negative count in decode_byte_stream_split_fixed")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count.to_int64() * fixed_len.to_int64() > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Bytes] = Array(capacity=count)
  if fixed_len == 0 {
    for _ in 0..<count {
      out.push(b"")
    }
    return out
  }
  for i in 0..<count {
    let item = FixedArray::make(fixed_len, b'\x00')
    for k in 0..<fixed_len {
      item[k] = data[start + k * count + i]
    }
    out.push(Bytes::from_array(item[:]))
  }
  out
}

///|
/// Encode 32-bit signed integers (K=4) using Apache Parquet `BYTE_STREAM_SPLIT`.
pub fn encode_byte_stream_split_int32(values : Array[Int32]) -> Bytes {
  let n = values.length()
  if n == 0 {
    return b""
  }
  let out = FixedArray::make(n * 4, b'\x00')
  for i in 0..<n {
    let u = values[i].reinterpret_as_uint()
    out[i] = (u & 0xFFU).to_byte()
    out[n + i] = ((u >> 8) & 0xFFU).to_byte()
    out[2 * n + i] = ((u >> 16) & 0xFFU).to_byte()
    out[3 * n + i] = ((u >> 24) & 0xFFU).to_byte()
  }
  Bytes::from_array(out[:])
}

///|
/// Decode `count` 32-bit signed integers (K=4) from Apache Parquet `BYTE_STREAM_SPLIT`.
pub fn decode_byte_stream_split_int32(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Int32] raise EncodingError {
  if count < 0 {
    raise InvalidData("negative count in decode_byte_stream_split_int32")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count.to_int64() * 4L > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Int32] = Array(capacity=count)
  let s1 = start + count
  let s2 = s1 + count
  let s3 = s2 + count
  for i in 0..<count {
    let u = data[start + i].to_uint() |
      (data[s1 + i].to_uint() << 8) |
      (data[s2 + i].to_uint() << 16) |
      (data[s3 + i].to_uint() << 24)
    out.push(u.reinterpret_as_int())
  }
  out
}

///|
/// Encode 64-bit signed integers (K=8) using Apache Parquet `BYTE_STREAM_SPLIT`.
pub fn encode_byte_stream_split_int64(values : Array[Int64]) -> Bytes {
  let n = values.length()
  if n == 0 {
    return b""
  }
  let out = FixedArray::make(n * 8, b'\x00')
  for i in 0..<n {
    let u = values[i].reinterpret_as_uint64()
    out[i] = (u & 0xFFUL).to_byte()
    out[n + i] = ((u >> 8) & 0xFFUL).to_byte()
    out[2 * n + i] = ((u >> 16) & 0xFFUL).to_byte()
    out[3 * n + i] = ((u >> 24) & 0xFFUL).to_byte()
    out[4 * n + i] = ((u >> 32) & 0xFFUL).to_byte()
    out[5 * n + i] = ((u >> 40) & 0xFFUL).to_byte()
    out[6 * n + i] = ((u >> 48) & 0xFFUL).to_byte()
    out[7 * n + i] = ((u >> 56) & 0xFFUL).to_byte()
  }
  Bytes::from_array(out[:])
}

///|
/// Decode `count` 64-bit signed integers (K=8) from Apache Parquet `BYTE_STREAM_SPLIT`.
pub fn decode_byte_stream_split_int64(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Int64] raise EncodingError {
  if count < 0 {
    raise InvalidData("negative count in decode_byte_stream_split_int64")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count.to_int64() * 8L > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Int64] = Array(capacity=count)
  let s1 = start + count
  let s2 = s1 + count
  let s3 = s2 + count
  let s4 = s3 + count
  let s5 = s4 + count
  let s6 = s5 + count
  let s7 = s6 + count
  for i in 0..<count {
    let u = data[start + i].to_uint64() |
      (data[s1 + i].to_uint64() << 8) |
      (data[s2 + i].to_uint64() << 16) |
      (data[s3 + i].to_uint64() << 24) |
      (data[s4 + i].to_uint64() << 32) |
      (data[s5 + i].to_uint64() << 40) |
      (data[s6 + i].to_uint64() << 48) |
      (data[s7 + i].to_uint64() << 56)
    out.push(u.reinterpret_as_int64())
  }
  out
}

///|
/// Encode IEEE-754 32-bit floats (K=4) using Apache Parquet `BYTE_STREAM_SPLIT`.
pub fn encode_byte_stream_split_float(values : Array[Float]) -> Bytes {
  let n = values.length()
  if n == 0 {
    return b""
  }
  let out = FixedArray::make(n * 4, b'\x00')
  for i in 0..<n {
    let u = values[i].reinterpret_as_uint()
    out[i] = (u & 0xFFU).to_byte()
    out[n + i] = ((u >> 8) & 0xFFU).to_byte()
    out[2 * n + i] = ((u >> 16) & 0xFFU).to_byte()
    out[3 * n + i] = ((u >> 24) & 0xFFU).to_byte()
  }
  Bytes::from_array(out[:])
}

///|
/// Decode `count` IEEE-754 32-bit floats (K=4) from Apache Parquet `BYTE_STREAM_SPLIT`.
pub fn decode_byte_stream_split_float(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Float] raise EncodingError {
  if count < 0 {
    raise InvalidData("negative count in decode_byte_stream_split_float")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count.to_int64() * 4L > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Float] = Array(capacity=count)
  let s1 = start + count
  let s2 = s1 + count
  let s3 = s2 + count
  for i in 0..<count {
    let u = data[start + i].to_uint() |
      (data[s1 + i].to_uint() << 8) |
      (data[s2 + i].to_uint() << 16) |
      (data[s3 + i].to_uint() << 24)
    out.push(Float::reinterpret_from_uint(u))
  }
  out
}

///|
/// Encode IEEE-754 64-bit doubles (K=8) using Apache Parquet `BYTE_STREAM_SPLIT`.
pub fn encode_byte_stream_split_double(values : Array[Double]) -> Bytes {
  let n = values.length()
  if n == 0 {
    return b""
  }
  let out = FixedArray::make(n * 8, b'\x00')
  for i in 0..<n {
    let u = values[i].reinterpret_as_uint64()
    out[i] = (u & 0xFFUL).to_byte()
    out[n + i] = ((u >> 8) & 0xFFUL).to_byte()
    out[2 * n + i] = ((u >> 16) & 0xFFUL).to_byte()
    out[3 * n + i] = ((u >> 24) & 0xFFUL).to_byte()
    out[4 * n + i] = ((u >> 32) & 0xFFUL).to_byte()
    out[5 * n + i] = ((u >> 40) & 0xFFUL).to_byte()
    out[6 * n + i] = ((u >> 48) & 0xFFUL).to_byte()
    out[7 * n + i] = ((u >> 56) & 0xFFUL).to_byte()
  }
  Bytes::from_array(out[:])
}

///|
/// Decode `count` IEEE-754 64-bit doubles (K=8) from Apache Parquet `BYTE_STREAM_SPLIT`.
pub fn decode_byte_stream_split_double(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Double] raise EncodingError {
  if count < 0 {
    raise InvalidData("negative count in decode_byte_stream_split_double")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count.to_int64() * 8L > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Double] = Array(capacity=count)
  let s1 = start + count
  let s2 = s1 + count
  let s3 = s2 + count
  let s4 = s3 + count
  let s5 = s4 + count
  let s6 = s5 + count
  let s7 = s6 + count
  for i in 0..<count {
    let u = data[start + i].to_uint64() |
      (data[s1 + i].to_uint64() << 8) |
      (data[s2 + i].to_uint64() << 16) |
      (data[s3 + i].to_uint64() << 24) |
      (data[s4 + i].to_uint64() << 32) |
      (data[s5 + i].to_uint64() << 40) |
      (data[s6 + i].to_uint64() << 48) |
      (data[s7 + i].to_uint64() << 56)
    out.push(u.reinterpret_as_double())
  }
  out
}
