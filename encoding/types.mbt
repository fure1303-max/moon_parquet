///|
/// Errors raised during Apache Parquet value/level encoding or decoding.
#derive(Eq, @debug.Debug)
pub suberror EncodingError {
  UnexpectedEof
  InvalidData(String)
  InvalidBitWidth(Int32)
  LengthMismatch(expected~ : Int32, actual~ : Int32)
  UnsupportedEncoding(Int32)
}

///|
/// Apache Parquet column encodings matching the Thrift `Encoding` enum.
#derive(Eq, @debug.Debug)
pub(all) enum Encoding {
  Plain
  PlainDictionary
  Rle
  BitPacked
  DeltaBinaryPacked
  DeltaLengthByteArray
  DeltaByteArray
  RleDictionary
  ByteStreamSplit
}

///|
/// Convert an `Encoding` to its Apache Parquet Thrift enum ID.
pub fn Encoding::to_thrift_id(self : Encoding) -> Int32 {
  match self {
    Plain => 0
    PlainDictionary => 2
    Rle => 3
    BitPacked => 4
    DeltaBinaryPacked => 5
    DeltaLengthByteArray => 6
    DeltaByteArray => 7
    RleDictionary => 8
    ByteStreamSplit => 9
  }
}

///|
/// Convert an Apache Parquet Thrift `Encoding` enum ID to an `Encoding`.
pub fn Encoding::from_thrift_id(id : Int32) -> Encoding raise EncodingError {
  match id {
    0 => Plain
    2 => PlainDictionary
    3 => Rle
    4 => BitPacked
    5 => DeltaBinaryPacked
    6 => DeltaLengthByteArray
    7 => DeltaByteArray
    8 => RleDictionary
    9 => ByteStreamSplit
    _ => raise UnsupportedEncoding(id)
  }
}

///|
/// Validate and resolve `[offset, offset + len)` against `data`.
fn resolve_slice(
  data : Bytes,
  offset : Int32,
  len : Int32?,
) -> (Int32, Int32) raise EncodingError {
  let total = data.length()
  if offset < 0 || offset > total {
    raise InvalidData("slice offset out of bounds")
  }
  match len {
    None => (offset, total)
    Some(l) => {
      if l < 0 || offset.to_int64() + l.to_int64() > total.to_int64() {
        raise UnexpectedEof
      }
      (offset, offset + l)
    }
  }
}

///|
/// Read a little-endian 32-bit unsigned integer at `pos`.
fn read_u32_le(data : Bytes, pos : Int32) -> UInt32 {
  data[pos].to_uint() |
  (data[pos + 1].to_uint() << 8) |
  (data[pos + 2].to_uint() << 16) |
  (data[pos + 3].to_uint() << 24)
}

///|
/// Read a little-endian 64-bit unsigned integer at `pos`.
fn read_u64_le(data : Bytes, pos : Int32) -> UInt64 {
  data[pos].to_uint64() |
  (data[pos + 1].to_uint64() << 8) |
  (data[pos + 2].to_uint64() << 16) |
  (data[pos + 3].to_uint64() << 24) |
  (data[pos + 4].to_uint64() << 32) |
  (data[pos + 5].to_uint64() << 40) |
  (data[pos + 6].to_uint64() << 48) |
  (data[pos + 7].to_uint64() << 56)
}

///|
/// Write a little-endian 32-bit unsigned integer to `buf`.
fn write_u32_le(buf : @buffer.Buffer, v : UInt32) -> Unit {
  buf.write_byte((v & 0xFFU).to_byte())
  buf.write_byte(((v >> 8) & 0xFFU).to_byte())
  buf.write_byte(((v >> 16) & 0xFFU).to_byte())
  buf.write_byte(((v >> 24) & 0xFFU).to_byte())
}

///|
/// Write a little-endian 64-bit unsigned integer to `buf`.
fn write_u64_le(buf : @buffer.Buffer, v : UInt64) -> Unit {
  buf.write_byte((v & 0xFFUL).to_byte())
  buf.write_byte(((v >> 8) & 0xFFUL).to_byte())
  buf.write_byte(((v >> 16) & 0xFFUL).to_byte())
  buf.write_byte(((v >> 24) & 0xFFUL).to_byte())
  buf.write_byte(((v >> 32) & 0xFFUL).to_byte())
  buf.write_byte(((v >> 40) & 0xFFUL).to_byte())
  buf.write_byte(((v >> 48) & 0xFFUL).to_byte())
  buf.write_byte(((v >> 56) & 0xFFUL).to_byte())
}

///|
/// Copy `len` bytes from `data` starting at `start` into a standalone `Bytes`.
fn copy_bytes_range(data : Bytes, start : Int32, len : Int32) -> Bytes {
  if len <= 0 {
    return b""
  }
  let out = FixedArray::make(len, b'\x00')
  for i in 0..<len {
    out[i] = data[start + i]
  }
  Bytes::from_array(out[:])
}

///|
/// Write an unsigned 32-bit LEB128 varint to `buf`.
fn write_uleb128_u32(buf : @buffer.Buffer, value : UInt32) -> Unit {
  let mut v = value
  while v >= 0x80U {
    buf.write_byte(((v & 0x7FU) | 0x80U).to_byte())
    v = v >> 7
  }
  buf.write_byte(v.to_byte())
}

///|
/// Write an unsigned 64-bit LEB128 varint to `buf`.
fn write_uleb128_u64(buf : @buffer.Buffer, value : UInt64) -> Unit {
  let mut v = value
  while v >= 0x80UL {
    buf.write_byte(((v & 0x7FUL) | 0x80UL).to_byte())
    v = v >> 7
  }
  buf.write_byte(v.to_byte())
}

///|
/// Read an unsigned 32-bit LEB128 varint from `data[pos..end)`.
/// Returns `(value, next_pos)`.
fn read_uleb128_u32(
  data : Bytes,
  pos : Int32,
  end : Int32,
) -> (UInt32, Int32) raise EncodingError {
  let mut p = pos
  let mut result = 0U
  let mut shift = 0
  while true {
    if p >= end {
      raise UnexpectedEof
    }
    let b = data[p].to_uint()
    p += 1
    if shift == 28 && (b & 0xF0U) != 0U {
      raise InvalidData("u32 varint overflow")
    }
    result = result | ((b & 0x7FU) << shift)
    if (b & 0x80U) == 0U {
      return (result, p)
    }
    shift += 7
    if shift > 28 {
      raise InvalidData("u32 varint overflow")
    }
  }
  (result, p)
}

///|
/// Read an unsigned 64-bit LEB128 varint from `data[pos..end)`.
/// Returns `(value, next_pos)`.
fn read_uleb128_u64(
  data : Bytes,
  pos : Int32,
  end : Int32,
) -> (UInt64, Int32) raise EncodingError {
  let mut p = pos
  let mut result = 0UL
  let mut shift = 0
  while true {
    if p >= end {
      raise UnexpectedEof
    }
    let b = data[p].to_uint64()
    p += 1
    if shift == 63 && (b & 0xFEUL) != 0UL {
      raise InvalidData("u64 varint overflow")
    }
    result = result | ((b & 0x7FUL) << shift)
    if (b & 0x80UL) == 0UL {
      return (result, p)
    }
    shift += 7
    if shift > 63 {
      raise InvalidData("u64 varint overflow")
    }
  }
  (result, p)
}

///|
/// ZigZag-encode a signed 32-bit integer to `UInt`.
fn zigzag_enc_i32(n : Int32) -> UInt32 {
  ((n << 1) ^ (n >> 31)).reinterpret_as_uint()
}

///|
/// ZigZag-encode a signed 64-bit integer to `UInt64`.
fn zigzag_enc_i64(n : Int64) -> UInt64 {
  ((n << 1) ^ (n >> 63)).reinterpret_as_uint64()
}

///|
/// ZigZag-decode an unsigned 64-bit integer to signed `Int64`.
fn zigzag_dec_i64(u : UInt64) -> Int64 {
  (u >> 1).reinterpret_as_int64() ^ -(u & 1UL).reinterpret_as_int64()
}
