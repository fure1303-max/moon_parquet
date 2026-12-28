///|
/// Apache Thrift TCompactProtocol wire types.
///
/// Matches the Thrift Compact Protocol specification used by Apache Parquet
/// for `FileMetaData`, `PageHeader`, `RowGroup`, `ColumnMetaData`, etc.
#derive(Eq, @debug.Debug)
pub(all) enum CompactType {
  Stop
  BoolTrue
  BoolFalse
  Byte
  I16
  I32
  I64
  Double
  Binary
  List
  Set
  Map
  Struct
}

///|
/// Errors raised during Thrift TCompactProtocol decoding or stack operations.
#derive(Eq, @debug.Debug)
pub suberror ThriftError {
  UnexpectedEof
  InvalidCompactType(Byte)
  VarintOverflow
  NegativeLength(Int32)
  InvalidUtf8(String)
  DepthLimitExceeded
  StackUnderflow
}

///|
const MAX_SKIP_DEPTH : Int32 = 64

///|
pub fn CompactType::to_int(self : CompactType) -> Int32 {
  match self {
    Stop => 0
    BoolTrue => 1
    BoolFalse => 2
    Byte => 3
    I16 => 4
    I32 => 5
    I64 => 6
    Double => 7
    Binary => 8
    List => 9
    Set => 10
    Map => 11
    Struct => 12
  }
}

///|
pub fn CompactType::to_byte(self : CompactType) -> Byte {
  self.to_int().to_byte()
}

///|
pub fn CompactType::from_byte(b : Byte) -> CompactType raise ThriftError {
  match b.to_int() {
    0 => Stop
    1 => BoolTrue
    2 => BoolFalse
    3 => Byte
    4 => I16
    5 => I32
    6 => I64
    7 => Double
    8 => Binary
    9 => List
    10 => Set
    11 => Map
    12 => Struct
    _ => raise InvalidCompactType(b)
  }
}

///|
/// Encode a signed 32-bit integer using ZigZag encoding.
pub fn zigzag_encode_i32(n : Int32) -> UInt32 {
  ((n << 1) ^ (n >> 31)).reinterpret_as_uint()
}

///|
/// Decode an unsigned 32-bit ZigZag-encoded integer into signed Int.
pub fn zigzag_decode_i32(u : UInt32) -> Int32 {
  (u >> 1).reinterpret_as_int() ^ -(u & 1U).reinterpret_as_int()
}

///|
/// Encode a signed 64-bit integer using ZigZag encoding.
pub fn zigzag_encode_i64(n : Int64) -> UInt64 {
  ((n << 1) ^ (n >> 63)).reinterpret_as_uint64()
}

///|
/// Decode an unsigned 64-bit ZigZag-encoded integer into signed Int64.
pub fn zigzag_decode_i64(u : UInt64) -> Int64 {
  (u >> 1).reinterpret_as_int64() ^ -(u & 1UL).reinterpret_as_int64()
}

///|
/// Binary reader implementing Apache Thrift `TCompactProtocol`.
pub struct CompactReader {
  data : Bytes
  mut pos : Int32
  mut last_field_id : Int32
  field_id_stack : Array[Int32]
}

///|
/// Construct a new `CompactReader` positioned at `offset` (default 0).
pub fn CompactReader::new(data : Bytes, offset~ : Int32 = 0) -> CompactReader {
  let start = if offset < 0 {
    0
  } else if offset > data.length() {
    data.length()
  } else {
    offset
  }
  { data, pos: start, last_field_id: 0, field_id_stack: [], }
}

///|
/// Return the current byte offset within the underlying buffer.
pub fn CompactReader::position(self : CompactReader) -> Int32 {
  self.pos
}

///|
/// Return the number of unread bytes remaining.
pub fn CompactReader::remaining(self : CompactReader) -> Int32 {
  self.data.length() - self.pos
}

///|
fn CompactReader::read_raw_byte(self : CompactReader) -> Byte raise ThriftError {
  if self.pos >= self.data.length() {
    raise UnexpectedEof
  }
  let b = self.data[self.pos]
  self.pos += 1
  b
}

///|
/// Read an unsigned 32-bit LEB128 varint.
pub fn CompactReader::read_uvarint32(
  self : CompactReader,
) -> UInt32 raise ThriftError {
  let mut result = 0U
  let mut shift = 0
  while true {
    let b = self.read_raw_byte().to_uint()
    if shift == 28 && (b & 0xF0U) != 0U {
      raise VarintOverflow
    }
    result = result | ((b & 0x7FU) << shift)
    if (b & 0x80U) == 0U {
      return result
    }
    shift += 7
    if shift > 28 {
      raise VarintOverflow
    }
  }
  result
}

///|
/// Read an unsigned 64-bit LEB128 varint.
pub fn CompactReader::read_uvarint64(
  self : CompactReader,
) -> UInt64 raise ThriftError {
  let mut result = 0UL
  let mut shift = 0
  while true {
    let b = self.read_raw_byte().to_uint64()
    if shift == 63 && (b & 0xFEUL) != 0UL {
      raise VarintOverflow
    }
    result = result | ((b & 0x7FUL) << shift)
    if (b & 0x80UL) == 0UL {
      return result
    }
    shift += 7
    if shift > 63 {
      raise VarintOverflow
    }
  }
  result
}

///|
/// Read a ZigZag-encoded 32-bit signed integer.
pub fn CompactReader::read_zigzag32(
  self : CompactReader,
) -> Int32 raise ThriftError {
  zigzag_decode_i32(self.read_uvarint32())
}

///|
/// Read a ZigZag-encoded 64-bit signed integer.
pub fn CompactReader::read_zigzag64(
  self : CompactReader,
) -> Int64 raise ThriftError {
  zigzag_decode_i64(self.read_uvarint64())
}

///|
/// Push the current struct field-id context and reset `last_field_id` to 0
/// before reading a nested struct's fields.
pub fn CompactReader::push_struct(self : CompactReader) -> Unit {
  self.field_id_stack.push(self.last_field_id)
  self.last_field_id = 0
}

///|
/// Restore the enclosing struct's `last_field_id` after reading `STOP`.
pub fn CompactReader::pop_struct(
  self : CompactReader,
) -> Unit raise ThriftError {
  match self.field_id_stack.pop() {
    Some(prev) => self.last_field_id = prev
    None => raise StackUnderflow
  }
}

///|
/// Read the next struct field header.
///
/// Returns `None` on `STOP` (0x00), or `Some((field_type, field_id))`.
/// Note: for boolean fields inside a struct, the value is encoded directly in
/// `field_type` (`BoolTrue` / `BoolFalse`) with no additional payload byte.
pub fn CompactReader::read_field_header(
  self : CompactReader,
) -> (CompactType, Int32)? raise ThriftError {
  let b = self.read_raw_byte().to_int()
  if b == 0 {
    return None
  }
  let type_code = (b & 0x0F).to_byte()
  let typ = CompactType::from_byte(type_code)
  let delta = (b >> 4) & 0x0F
  let field_id = if delta == 0 {
    self.read_zigzag32()
  } else {
    self.last_field_id + delta
  }
  self.last_field_id = field_id
  Some((typ, field_id))
}

///|
/// Read a standalone boolean value (1 byte, used in lists/sets/maps).
pub fn CompactReader::read_bool(self : CompactReader) -> Bool raise ThriftError {
  self.read_raw_byte() != b'\x00'
}

///|
/// Read a single raw byte (`i8`).
pub fn CompactReader::read_byte(self : CompactReader) -> Byte raise ThriftError {
  self.read_raw_byte()
}

///|
/// Read a ZigZag-encoded 16-bit signed integer.
pub fn CompactReader::read_i16(self : CompactReader) -> Int32 raise ThriftError {
  self.read_zigzag32()
}

///|
/// Read a ZigZag-encoded 32-bit signed integer.
pub fn CompactReader::read_i32(self : CompactReader) -> Int32 raise ThriftError {
  self.read_zigzag32()
}

///|
/// Read a ZigZag-encoded 64-bit signed integer.
pub fn CompactReader::read_i64(self : CompactReader) -> Int64 raise ThriftError {
  self.read_zigzag64()
}

///|
/// Read an IEEE-754 little-endian 64-bit floating-point number.
pub fn CompactReader::read_double(
  self : CompactReader,
) -> Double raise ThriftError {
  if self.remaining() < 8 {
    raise UnexpectedEof
  }
  let p = self.pos
  let b0 = self.data[p].to_uint64()
  let b1 = self.data[p + 1].to_uint64()
  let b2 = self.data[p + 2].to_uint64()
  let b3 = self.data[p + 3].to_uint64()
  let b4 = self.data[p + 4].to_uint64()
  let b5 = self.data[p + 5].to_uint64()
  let b6 = self.data[p + 6].to_uint64()
  let b7 = self.data[p + 7].to_uint64()
  self.pos = p + 8
  let bits = b0 |
    (b1 << 8) |
    (b2 << 16) |
    (b3 << 24) |
    (b4 << 32) |
    (b5 << 40) |
    (b6 << 48) |
    (b7 << 56)
  bits.reinterpret_as_double()
}

///|
/// Read a length-prefixed binary byte string.
pub fn CompactReader::read_bytes(
  self : CompactReader,
) -> Bytes raise ThriftError {
  let len = self.read_uvarint32().reinterpret_as_int()
  if len < 0 {
    raise NegativeLength(len)
  }
  if len > self.remaining() {
    raise UnexpectedEof
  }
  if len == 0 {
    return b""
  }
  let out = FixedArray::make(len, b'\x00')
  out.blit_from_bytes(0, self.data, self.pos, len)
  self.pos += len
  Bytes::from_array(out[:])
}

///|
/// Read a length-prefixed UTF-8 string.
pub fn CompactReader::read_string(
  self : CompactReader,
) -> String raise ThriftError {
  let len = self.read_uvarint32().reinterpret_as_int()
  if len < 0 {
    raise NegativeLength(len)
  }
  if len > self.remaining() {
    raise UnexpectedEof
  }
  let view = self.data[self.pos:self.pos + len]
  self.pos += len
  @utf8.decode(view) catch {
    err => raise InvalidUtf8(err.to_string())
  }
}

///|
/// Read a list header returning `(element_type, size)`.
pub fn CompactReader::read_list_header(
  self : CompactReader,
) -> (CompactType, Int32) raise ThriftError {
  let size_and_type = self.read_raw_byte().to_int()
  let elem_type = CompactType::from_byte((size_and_type & 0x0F).to_byte())
  let mut size = (size_and_type >> 4) & 0x0F
  if size == 15 {
    size = self.read_uvarint32().reinterpret_as_int()
    if size < 0 {
      raise NegativeLength(size)
    }
  }
  (elem_type, size)
}

///|
/// Read a set header returning `(element_type, size)`.
pub fn CompactReader::read_set_header(
  self : CompactReader,
) -> (CompactType, Int32) raise ThriftError {
  self.read_list_header()
}

///|
/// Read a map header returning `(key_type, value_type, size)`.
/// When `size == 0`, returns `(Stop, Stop, 0)` without reading a type byte.
pub fn CompactReader::read_map_header(
  self : CompactReader,
) -> (CompactType, CompactType, Int32) raise ThriftError {
  let size = self.read_uvarint32().reinterpret_as_int()
  if size < 0 {
    raise NegativeLength(size)
  }
  if size == 0 {
    return (Stop, Stop, 0)
  }
  let kv = self.read_raw_byte().to_int()
  let key_type = CompactType::from_byte(((kv >> 4) & 0x0F).to_byte())
  let val_type = CompactType::from_byte((kv & 0x0F).to_byte())
  (key_type, val_type, size)
}

///|
fn CompactReader::skip_with_depth(
  self : CompactReader,
  typ : CompactType,
  in_collection : Bool,
  depth : Int32,
) -> Unit raise ThriftError {
  if depth > MAX_SKIP_DEPTH {
    raise DepthLimitExceeded
  }
  match typ {
    Stop => ()
    BoolTrue | BoolFalse => if in_collection { ignore(self.read_raw_byte()) }
    Byte => ignore(self.read_raw_byte())
    I16 | I32 => ignore(self.read_uvarint32())
    I64 => ignore(self.read_uvarint64())
    Double => {
      if self.remaining() < 8 {
        raise UnexpectedEof
      }
      self.pos += 8
    }
    Binary => {
      let len = self.read_uvarint32().reinterpret_as_int()
      if len < 0 {
        raise NegativeLength(len)
      }
      if len > self.remaining() {
        raise UnexpectedEof
      }
      self.pos += len
    }
    List | Set => {
      let (elem_type, size) = self.read_list_header()
      for _ in 0..<size {
        self.skip_with_depth(elem_type, true, depth + 1)
      }
    }
    Map => {
      let (key_type, val_type, size) = self.read_map_header()
      for _ in 0..<size {
        self.skip_with_depth(key_type, true, depth + 1)
        self.skip_with_depth(val_type, true, depth + 1)
      }
    }
    Struct => {
      self.push_struct()
      while true {
        match self.read_field_header() {
          None => break
          Some((field_type, _)) =>
            self.skip_with_depth(field_type, false, depth + 1)
        }
      }
      self.pop_struct()
    }
  }
}

///|
/// Recursively skip a struct field value of the given `CompactType`.
///
/// Properly handles zero-byte inline struct booleans vs 1-byte collection
/// booleans, nested structs, lists, sets, and maps.
pub fn CompactReader::skip(
  self : CompactReader,
  typ : CompactType,
) -> Unit raise ThriftError {
  self.skip_with_depth(typ, false, 0)
}

///|
/// Binary writer implementing Apache Thrift `TCompactProtocol`.
pub struct CompactWriter {
  buf : @buffer.Buffer
  mut last_field_id : Int32
  field_id_stack : Array[Int32]
}

///|
/// Construct a new `CompactWriter`.
pub fn CompactWriter::new(capacity~ : Int32 = 64) -> CompactWriter {
  { buf: @buffer.Buffer(capacity~), last_field_id: 0, field_id_stack: [], }
}

///|
/// Return the number of bytes written so far.
pub fn CompactWriter::length(self : CompactWriter) -> Int32 {
  self.buf.length()
}

///|
/// Finalize and return the written bytes.
pub fn CompactWriter::to_bytes(self : CompactWriter) -> Bytes {
  self.buf.to_bytes()
}

///|
/// Write an unsigned 32-bit LEB128 varint.
pub fn CompactWriter::write_uvarint32(
  self : CompactWriter,
  value : UInt32,
) -> Unit {
  let mut v = value
  while v >= 0x80U {
    self.buf.write_byte(((v & 0x7FU) | 0x80U).to_byte())
    v = v >> 7
  }
  self.buf.write_byte(v.to_byte())
}

///|
/// Write an unsigned 64-bit LEB128 varint.
pub fn CompactWriter::write_uvarint64(
  self : CompactWriter,
  value : UInt64,
) -> Unit {
  let mut v = value
  while v >= 0x80UL {
    self.buf.write_byte(((v & 0x7FUL) | 0x80UL).to_byte())
    v = v >> 7
  }
  self.buf.write_byte(v.to_byte())
}

///|
/// Write a ZigZag-encoded 32-bit signed integer.
pub fn CompactWriter::write_zigzag32(
  self : CompactWriter,
  value : Int32,
) -> Unit {
  self.write_uvarint32(zigzag_encode_i32(value))
}

///|
/// Write a ZigZag-encoded 64-bit signed integer.
pub fn CompactWriter::write_zigzag64(
  self : CompactWriter,
  value : Int64,
) -> Unit {
  self.write_uvarint64(zigzag_encode_i64(value))
}

///|
/// Push the current struct field-id context and reset `last_field_id` to 0
/// before writing a nested struct.
pub fn CompactWriter::push_struct(self : CompactWriter) -> Unit {
  self.field_id_stack.push(self.last_field_id)
  self.last_field_id = 0
}

///|
/// Restore the enclosing struct's `last_field_id` after writing `STOP`.
pub fn CompactWriter::pop_struct(
  self : CompactWriter,
) -> Unit raise ThriftError {
  match self.field_id_stack.pop() {
    Some(prev) => self.last_field_id = prev
    None => raise StackUnderflow
  }
}

///|
/// Write a struct field header using 4-bit delta encoding when `1 <= delta <= 15`,
/// or a zero delta followed by ZigZag `field_id` otherwise.
pub fn CompactWriter::write_field_header(
  self : CompactWriter,
  typ : CompactType,
  field_id : Int32,
) -> Unit {
  let delta = field_id - self.last_field_id
  let type_bits = typ.to_int()
  if delta > 0 && delta <= 15 {
    self.buf.write_byte(((delta << 4) | type_bits).to_byte())
  } else {
    self.buf.write_byte(type_bits.to_byte())
    self.write_zigzag32(field_id)
  }
  self.last_field_id = field_id
}

///|
/// Write the `STOP` (0x00) byte terminating the current struct.
pub fn CompactWriter::write_struct_stop(self : CompactWriter) -> Unit {
  self.buf.write_byte(b'\x00')
}

///|
/// Write a struct boolean field.
///
/// In TCompactProtocol, struct bool fields encode their boolean value directly
/// in the field header type (`BoolTrue=1` / `BoolFalse=2`) with no extra payload byte.
pub fn CompactWriter::write_bool_field(
  self : CompactWriter,
  field_id : Int32,
  value : Bool,
) -> Unit {
  let typ : CompactType = if value { BoolTrue } else { BoolFalse }
  self.write_field_header(typ, field_id)
}

///|
/// Write a standalone boolean value (1 byte, used inside lists/sets/maps).
pub fn CompactWriter::write_bool(self : CompactWriter, value : Bool) -> Unit {
  self.buf.write_byte(if value { b'\x01' } else { b'\x00' })
}

///|
/// Write a single raw byte (`i8`).
pub fn CompactWriter::write_byte(self : CompactWriter, value : Byte) -> Unit {
  self.buf.write_byte(value)
}

///|
/// Write a ZigZag-encoded 16-bit signed integer.
pub fn CompactWriter::write_i16(self : CompactWriter, value : Int32) -> Unit {
  self.write_zigzag32(value)
}

///|
/// Write a ZigZag-encoded 32-bit signed integer.
pub fn CompactWriter::write_i32(self : CompactWriter, value : Int32) -> Unit {
  self.write_zigzag32(value)
}

///|
/// Write a ZigZag-encoded 64-bit signed integer.
pub fn CompactWriter::write_i64(self : CompactWriter, value : Int64) -> Unit {
  self.write_zigzag64(value)
}

///|
/// Write an IEEE-754 little-endian 64-bit floating-point number.
pub fn CompactWriter::write_double(
  self : CompactWriter,
  value : Double,
) -> Unit {
  self.buf.write_double_le(value)
}

///|
/// Write a length-prefixed binary byte string.
pub fn CompactWriter::write_bytes(self : CompactWriter, value : Bytes) -> Unit {
  self.write_uvarint32(value.length().reinterpret_as_uint())
  self.buf.write_bytesview(value[:])
}

///|
/// Write a length-prefixed binary byte slice.
pub fn CompactWriter::write_bytesview(
  self : CompactWriter,
  value : BytesView,
) -> Unit {
  self.write_uvarint32(value.length().reinterpret_as_uint())
  self.buf.write_bytesview(value)
}

///|
/// Write a length-prefixed UTF-8 string.
pub fn CompactWriter::write_string(
  self : CompactWriter,
  value : String,
) -> Unit {
  let encoded = @utf8.encode(value)
  self.write_bytes(encoded)
}

///|
/// Write a list header with element type and element count.
pub fn CompactWriter::write_list_header(
  self : CompactWriter,
  elem_type : CompactType,
  size : Int32,
) -> Unit {
  let elem_bits = elem_type.to_int()
  if size < 15 {
    self.buf.write_byte(((size << 4) | elem_bits).to_byte())
  } else {
    self.buf.write_byte((0xF0 | elem_bits).to_byte())
    self.write_uvarint32(size.reinterpret_as_uint())
  }
}

///|
/// Write a set header with element type and element count.
pub fn CompactWriter::write_set_header(
  self : CompactWriter,
  elem_type : CompactType,
  size : Int32,
) -> Unit {
  self.write_list_header(elem_type, size)
}

///|
/// Write a map header. Empty maps emit a single `0x00` byte with no type byte.
pub fn CompactWriter::write_map_header(
  self : CompactWriter,
  key_type : CompactType,
  val_type : CompactType,
  size : Int32,
) -> Unit {
  if size == 0 {
    self.buf.write_byte(b'\x00')
  } else {
    self.write_uvarint32(size.reinterpret_as_uint())
    self.buf.write_byte(
      ((key_type.to_int() << 4) | val_type.to_int()).to_byte(),
    )
  }
}
