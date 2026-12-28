///|
/// Four-byte Apache Parquet magic header and footer sentinel (`"PAR1"`).
pub const PARQUET_MAGIC : Bytes = b"PAR1"

///|
fn has_magic_at(data : Bytes, pos : Int32) -> Bool {
  data[pos] == PARQUET_MAGIC[0] &&
  data[pos + 1] == PARQUET_MAGIC[1] &&
  data[pos + 2] == PARQUET_MAGIC[2] &&
  data[pos + 3] == PARQUET_MAGIC[3]
}

///|
fn read_i32_le_footer(data : Bytes, pos : Int32) -> Int32 {
  let u = data[pos].to_uint() |
    (data[pos + 1].to_uint() << 8) |
    (data[pos + 2].to_uint() << 16) |
    (data[pos + 3].to_uint() << 24)
  u.reinterpret_as_int()
}

///|
fn write_i32_le_footer(buf : @buffer.Buffer, v : Int32) -> Unit {
  let u = v.reinterpret_as_uint()
  buf.write_byte((u & 0xFFU).to_byte())
  buf.write_byte(((u >> 8) & 0xFFU).to_byte())
  buf.write_byte(((u >> 16) & 0xFFU).to_byte())
  buf.write_byte(((u >> 24) & 0xFFU).to_byte())
}

///|
/// Validate the leading/trailing `PAR1` magic bytes and decode `FileMetaData`
/// from the Parquet file footer.
pub fn read_file_metadata(file_bytes : Bytes) -> FileMetaData raise FormatError {
  let total_len = file_bytes.length()
  if total_len < 12 {
    raise TruncatedFooter
  }
  if !has_magic_at(file_bytes, 0) || !has_magic_at(file_bytes, total_len - 4) {
    raise InvalidMagic
  }
  let footer_len = read_i32_le_footer(file_bytes, total_len - 8)
  if footer_len <= 0 || 4L + footer_len.to_int64() + 8L > total_len.to_int64() {
    raise InvalidFooterLength(footer_len)
  }
  let footer_start = total_len - 8 - footer_len
  let footer_slice = FixedArray::make(footer_len, b'\x00')
  footer_slice.blit_from_bytes(0, file_bytes, footer_start, footer_len)
  decode_file_metadata(Bytes::from_array(footer_slice[:]))
}

///|
/// Encode `FileMetaData`, its 4-byte little-endian byte length, and the trailing `PAR1` magic.
pub fn encode_footer_and_magic(meta : FileMetaData) -> Bytes {
  let footer = encode_file_metadata(meta)
  let buf = @buffer.Buffer(capacity=footer.length() + 8)
  buf.write_bytesview(footer[:])
  write_i32_le_footer(buf, footer.length())
  buf.write_bytesview(PARQUET_MAGIC[:])
  buf.to_bytes()
}
