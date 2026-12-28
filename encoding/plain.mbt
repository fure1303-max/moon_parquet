///|
/// Encode booleans in Apache Parquet `PLAIN` format (LSB-first bit-packed).
pub fn encode_plain_bool(values : Array[Bool]) -> Bytes {
  let n = values.length()
  if n == 0 {
    return b""
  }
  let byte_len = (n + 7) / 8
  let out = FixedArray::make(byte_len, b'\x00')
  for i in 0..<n {
    if values[i] {
      let idx = i >> 3
      let bit = 1 << (i & 7)
      out[idx] = (out[idx].to_int() | bit).to_byte()
    }
  }
  Bytes::from_array(out[:])
}

///|
/// Decode `count` booleans from Apache Parquet `PLAIN` format (LSB-first bit-packed).
pub fn decode_plain_bool(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Bool] raise EncodingError {
  if count < 0 {
    raise InvalidData("negative count in decode_plain_bool")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count == 0 {
    return []
  }
  let needed = (count.to_int64() + 7L) / 8L
  if needed > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Bool] = Array(capacity=count)
  for i in 0..<count {
    let b = data[start + (i >> 3)].to_int()
    out.push(((b >> (i & 7)) & 1) != 0)
  }
  out
}

///|
/// Encode 32-bit signed integers in Apache Parquet `PLAIN` format (4-byte LE).
pub fn encode_plain_int32(values : Array[Int32]) -> Bytes {
  let n = values.length()
  if n == 0 {
    return b""
  }
  let buf = @buffer.Buffer(capacity=n * 4)
  for v in values {
    write_u32_le(buf, v.reinterpret_as_uint())
  }
  buf.to_bytes()
}

///|
/// Decode `count` 32-bit signed integers from Apache Parquet `PLAIN` format (4-byte LE).
pub fn decode_plain_int32(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Int32] raise EncodingError {
  if count < 0 {
    raise InvalidData("negative count in decode_plain_int32")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count.to_int64() * 4L > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Int32] = Array(capacity=count)
  let mut pos = start
  for _ in 0..<count {
    out.push(read_u32_le(data, pos).reinterpret_as_int())
    pos += 4
  }
  out
}

///|
/// Encode 64-bit signed integers in Apache Parquet `PLAIN` format (8-byte LE).
pub fn encode_plain_int64(values : Array[Int64]) -> Bytes {
  let n = values.length()
  if n == 0 {
    return b""
  }
  let buf = @buffer.Buffer(capacity=n * 8)
  for v in values {
    write_u64_le(buf, v.reinterpret_as_uint64())
  }
  buf.to_bytes()
}

///|
/// Decode `count` 64-bit signed integers from Apache Parquet `PLAIN` format (8-byte LE).
pub fn decode_plain_int64(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Int64] raise EncodingError {
  if count < 0 {
    raise InvalidData("negative count in decode_plain_int64")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count.to_int64() * 8L > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Int64] = Array(capacity=count)
  let mut pos = start
  for _ in 0..<count {
    out.push(read_u64_le(data, pos).reinterpret_as_int64())
    pos += 8
  }
  out
}

///|
/// Encode legacy `INT96` values (each exactly 12 bytes) in Apache Parquet `PLAIN` format.
pub fn encode_plain_int96(values : Array[Bytes]) -> Bytes raise EncodingError {
  encode_plain_fixed_len_byte_array(values, 12)
}

///|
/// Decode `count` legacy `INT96` values (each 12 bytes) from Apache Parquet `PLAIN` format.
pub fn decode_plain_int96(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Bytes] raise EncodingError {
  decode_plain_fixed_len_byte_array(data, 12, count, offset~, len?)
}

///|
/// Encode IEEE-754 32-bit floats in Apache Parquet `PLAIN` format (4-byte LE).
pub fn encode_plain_float(values : Array[Float]) -> Bytes {
  let n = values.length()
  if n == 0 {
    return b""
  }
  let buf = @buffer.Buffer(capacity=n * 4)
  for v in values {
    write_u32_le(buf, v.reinterpret_as_uint())
  }
  buf.to_bytes()
}

///|
/// Decode `count` IEEE-754 32-bit floats from Apache Parquet `PLAIN` format (4-byte LE).
pub fn decode_plain_float(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Float] raise EncodingError {
  if count < 0 {
    raise InvalidData("negative count in decode_plain_float")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count.to_int64() * 4L > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Float] = Array(capacity=count)
  let mut pos = start
  for _ in 0..<count {
    out.push(Float::reinterpret_from_uint(read_u32_le(data, pos)))
    pos += 4
  }
  out
}

///|
/// Encode IEEE-754 64-bit doubles in Apache Parquet `PLAIN` format (8-byte LE).
pub fn encode_plain_double(values : Array[Double]) -> Bytes {
  let n = values.length()
  if n == 0 {
    return b""
  }
  let buf = @buffer.Buffer(capacity=n * 8)
  for v in values {
    write_u64_le(buf, v.reinterpret_as_uint64())
  }
  buf.to_bytes()
}

///|
/// Decode `count` IEEE-754 64-bit doubles from Apache Parquet `PLAIN` format (8-byte LE).
pub fn decode_plain_double(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Double] raise EncodingError {
  if count < 0 {
    raise InvalidData("negative count in decode_plain_double")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count.to_int64() * 8L > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Double] = Array(capacity=count)
  let mut pos = start
  for _ in 0..<count {
    out.push(read_u64_le(data, pos).reinterpret_as_double())
    pos += 8
  }
  out
}

///|
/// Encode variable-length `BYTE_ARRAY` values in Apache Parquet `PLAIN` format
/// (4-byte LE length prefix followed by raw bytes for each value).
pub fn encode_plain_byte_array(values : Array[Bytes]) -> Bytes {
  let buf = @buffer.Buffer()
  for v in values {
    write_u32_le(buf, v.length().reinterpret_as_uint())
    buf.write_bytesview(v[:])
  }
  buf.to_bytes()
}

///|
/// Decode `count` variable-length `BYTE_ARRAY` values from Apache Parquet `PLAIN` format.
pub fn decode_plain_byte_array(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Bytes] raise EncodingError {
  if count < 0 {
    raise InvalidData("negative count in decode_plain_byte_array")
  }
  let (start, end) = resolve_slice(data, offset, len)
  let out : Array[Bytes] = Array(capacity=count)
  let mut pos = start
  for _ in 0..<count {
    if pos.to_int64() + 4L > end.to_int64() {
      raise UnexpectedEof
    }
    let item_len = read_u32_le(data, pos).reinterpret_as_int()
    pos += 4
    if item_len < 0 {
      raise InvalidData("negative byte array length in PLAIN stream")
    }
    if pos.to_int64() + item_len.to_int64() > end.to_int64() {
      raise UnexpectedEof
    }
    out.push(copy_bytes_range(data, pos, item_len))
    pos += item_len
  }
  out
}

///|
/// Encode `FIXED_LEN_BYTE_ARRAY` values (each exactly `fixed_len` bytes)
/// in Apache Parquet `PLAIN` format.
pub fn encode_plain_fixed_len_byte_array(
  values : Array[Bytes],
  fixed_len : Int32,
) -> Bytes raise EncodingError {
  if fixed_len < 0 {
    raise InvalidData("negative fixed_len in encode_plain_fixed_len_byte_array")
  }
  let buf = @buffer.Buffer(capacity=values.length() * fixed_len)
  for v in values {
    if v.length() != fixed_len {
      raise LengthMismatch(expected=fixed_len, actual=v.length())
    }
    buf.write_bytesview(v[:])
  }
  buf.to_bytes()
}

///|
/// Decode `count` `FIXED_LEN_BYTE_ARRAY` values (each `fixed_len` bytes)
/// from Apache Parquet `PLAIN` format.
pub fn decode_plain_fixed_len_byte_array(
  data : Bytes,
  fixed_len : Int32,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Bytes] raise EncodingError {
  if fixed_len < 0 {
    raise InvalidData("negative fixed_len in decode_plain_fixed_len_byte_array")
  }
  if count < 0 {
    raise InvalidData("negative count in decode_plain_fixed_len_byte_array")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count.to_int64() * fixed_len.to_int64() > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Bytes] = Array(capacity=count)
  let mut pos = start
  for _ in 0..<count {
    out.push(copy_bytes_range(data, pos, fixed_len))
    pos += fixed_len
  }
  out
}
