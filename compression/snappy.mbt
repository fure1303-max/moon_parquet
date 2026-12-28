///|
/// Decompress a Google Snappy block-format byte stream.
///
/// Implements the complete Snappy block specification:
/// - Varint uncompressed length header
/// - Literal tags (1..60 inline and 1/2/3/4-byte extended lengths)
/// - Copy-1 (11-bit offset, length 4..11)
/// - Copy-2 (16-bit offset, length 1..64)
/// - Copy-4 (32-bit offset, length 1..64)
/// - Overlapping RLE-style copies and full bounds validation.
pub fn snappy_decompress(input : Bytes) -> Bytes raise CompressionError {
  let n = input.length()
  if n == 0 {
    raise UnexpectedEof
  }
  // Read varint uncompressed length
  let mut pos = 0
  let mut ulen_u = 0U
  let mut shift = 0
  while true {
    if pos >= n {
      raise UnexpectedEof
    }
    let b = input[pos].to_uint()
    pos += 1
    if shift == 28 && (b & 0xF0U) != 0U {
      raise CorruptData("snappy uncompressed length varint overflow")
    }
    ulen_u = ulen_u | ((b & 0x7FU) << shift)
    if (b & 0x80U) == 0U {
      break
    }
    shift += 7
    if shift > 28 {
      raise CorruptData("snappy uncompressed length varint overflow")
    }
  }
  if ulen_u > MAX_DECOMPRESS_SIZE.reinterpret_as_uint() {
    raise SizeLimitExceeded(ulen_u.reinterpret_as_int())
  }
  let ulen = ulen_u.reinterpret_as_int()
  if ulen == 0 {
    if pos != n {
      raise CorruptData("trailing bytes after empty snappy stream")
    }
    return b""
  }
  let out = FixedArray::make(ulen, b'\x00')
  let mut out_pos = 0
  while pos < n {
    let tag = input[pos].to_int()
    pos += 1
    let tag_type = tag & 0x03
    if tag_type == 0 {
      // Literal
      let len_code = (tag >> 2) & 0x3F
      let lit_len = if len_code < 60 {
        len_code + 1
      } else {
        let extra = len_code - 59
        if pos + extra > n {
          raise UnexpectedEof
        }
        let mut raw_u = 0U
        for i in 0..<extra {
          raw_u = raw_u | (input[pos + i].to_uint() << (i * 8))
        }
        pos += extra
        if raw_u >= MAX_DECOMPRESS_SIZE.reinterpret_as_uint() {
          raise SizeLimitExceeded(raw_u.reinterpret_as_int())
        }
        raw_u.reinterpret_as_int() + 1
      }
      if lit_len <= 0 || pos + lit_len > n {
        raise UnexpectedEof
      }
      if out_pos + lit_len > ulen {
        raise CorruptData("snappy literal overflows uncompressed length")
      }
      out.blit_from_bytes(out_pos, input, pos, lit_len)
      pos += lit_len
      out_pos += lit_len
    } else if tag_type == 1 {
      // Copy with 1-byte offset (11-bit offset, length 4..11)
      if pos >= n {
        raise UnexpectedEof
      }
      let length = ((tag >> 2) & 0x07) + 4
      let offset = ((tag & 0xE0) << 3) | input[pos].to_int()
      pos += 1
      if offset <= 0 || offset > out_pos {
        raise InvalidOffset(offset)
      }
      if out_pos + length > ulen {
        raise CorruptData("snappy copy-1 overflows uncompressed length")
      }
      let mut src = out_pos - offset
      for _ in 0..<length {
        out[out_pos] = out[src]
        out_pos += 1
        src += 1
      }
    } else if tag_type == 2 {
      // Copy with 2-byte offset (16-bit offset, length 1..64)
      if pos + 2 > n {
        raise UnexpectedEof
      }
      let length = ((tag >> 2) & 0x3F) + 1
      let offset = input[pos].to_int() | (input[pos + 1].to_int() << 8)
      pos += 2
      if offset <= 0 || offset > out_pos {
        raise InvalidOffset(offset)
      }
      if out_pos + length > ulen {
        raise CorruptData("snappy copy-2 overflows uncompressed length")
      }
      let mut src = out_pos - offset
      for _ in 0..<length {
        out[out_pos] = out[src]
        out_pos += 1
        src += 1
      }
    } else {
      // Copy with 4-byte offset (32-bit offset, length 1..64)
      if pos + 4 > n {
        raise UnexpectedEof
      }
      let length = ((tag >> 2) & 0x3F) + 1
      let offset_u = input[pos].to_uint() |
        (input[pos + 1].to_uint() << 8) |
        (input[pos + 2].to_uint() << 16) |
        (input[pos + 3].to_uint() << 24)
      pos += 4
      if offset_u == 0U || offset_u > out_pos.reinterpret_as_uint() {
        raise InvalidOffset(offset_u.reinterpret_as_int())
      }
      let offset = offset_u.reinterpret_as_int()
      if out_pos + length > ulen {
        raise CorruptData("snappy copy-4 overflows uncompressed length")
      }
      let mut src = out_pos - offset
      for _ in 0..<length {
        out[out_pos] = out[src]
        out_pos += 1
        src += 1
      }
    }
  }
  if out_pos != ulen {
    raise SizeMismatch(expected=ulen, actual=out_pos)
  }
  Bytes::from_array(out[:])
}

///|
fn snappy_write_varint(buf : @buffer.Buffer, value : UInt32) -> Unit {
  let mut v = value
  while v >= 0x80U {
    buf.write_byte(((v & 0x7FU) | 0x80U).to_byte())
    v = v >> 7
  }
  buf.write_byte(v.to_byte())
}

///|
fn snappy_emit_literal(
  buf : @buffer.Buffer,
  input : Bytes,
  start : Int32,
  len : Int32,
) -> Unit {
  if len <= 0 {
    return
  }
  let n = len - 1
  if n < 60 {
    buf.write_byte((n << 2).to_byte())
  } else if n < 256 {
    buf.write_byte((60 << 2).to_byte())
    buf.write_byte(n.to_byte())
  } else if n < 65536 {
    buf.write_byte((61 << 2).to_byte())
    buf.write_byte((n & 0xFF).to_byte())
    buf.write_byte(((n >> 8) & 0xFF).to_byte())
  } else if n < 16777216 {
    buf.write_byte((62 << 2).to_byte())
    buf.write_byte((n & 0xFF).to_byte())
    buf.write_byte(((n >> 8) & 0xFF).to_byte())
    buf.write_byte(((n >> 16) & 0xFF).to_byte())
  } else {
    buf.write_byte((63 << 2).to_byte())
    buf.write_byte((n & 0xFF).to_byte())
    buf.write_byte(((n >> 8) & 0xFF).to_byte())
    buf.write_byte(((n >> 16) & 0xFF).to_byte())
    buf.write_byte(((n >> 24) & 0xFF).to_byte())
  }
  buf.write_bytesview(input[start:start + len])
}

///|
fn snappy_emit_copy(
  buf : @buffer.Buffer,
  offset : Int32,
  length : Int32,
) -> Unit {
  let mut rem = length
  while rem > 0 {
    if offset < 2048 && rem >= 4 && rem <= 11 {
      // Copy-1: 2 bytes
      let tag = 1 | ((rem - 4) << 2) | (offset >> 8 << 5)
      buf.write_byte(tag.to_byte())
      buf.write_byte((offset & 0xFF).to_byte())
      rem = 0
    } else if offset <= 65535 {
      // Copy-2: 3 bytes, emits up to 64 bytes
      let chunk = if rem > 64 { 64 } else { rem }
      let tag = 2 | ((chunk - 1) << 2)
      buf.write_byte(tag.to_byte())
      buf.write_byte((offset & 0xFF).to_byte())
      buf.write_byte(((offset >> 8) & 0xFF).to_byte())
      rem -= chunk
    } else {
      // Copy-4: 5 bytes, emits up to 64 bytes
      let chunk = if rem > 64 { 64 } else { rem }
      let tag = 3 | ((chunk - 1) << 2)
      buf.write_byte(tag.to_byte())
      buf.write_byte((offset & 0xFF).to_byte())
      buf.write_byte(((offset >> 8) & 0xFF).to_byte())
      buf.write_byte(((offset >> 16) & 0xFF).to_byte())
      buf.write_byte(((offset >> 24) & 0xFF).to_byte())
      rem -= chunk
    }
  }
}

///|
fn snappy_load_u32_le(data : Bytes, pos : Int32) -> UInt32 {
  data[pos].to_uint() |
  (data[pos + 1].to_uint() << 8) |
  (data[pos + 2].to_uint() << 16) |
  (data[pos + 3].to_uint() << 24)
}

///|
fn snappy_hash4(val : UInt32, shift : Int32) -> Int32 {
  ((val * 0x1e35a7bdU) >> shift).reinterpret_as_int()
}

///|
/// Compress bytes into Google Snappy block format using an LZ77 4-byte hash table.
pub fn snappy_compress(input : Bytes) -> Bytes {
  let n = input.length()
  let buf = @buffer.Buffer(capacity=if n < 32 { 32 } else { n / 2 + 32 })
  snappy_write_varint(buf, n.reinterpret_as_uint())
  if n == 0 {
    return buf.to_bytes()
  }
  if n < 15 {
    snappy_emit_literal(buf, input, 0, n)
    return buf.to_bytes()
  }
  // Choose hash table size (256..16384) proportional to input size
  let mut table_bits = 8
  while table_bits < 14 && 1 << table_bits < n {
    table_bits += 1
  }
  let table_size = 1 << table_bits
  let shift = 32 - table_bits
  let table = FixedArray::make(table_size, -1)

  let limit = n - 4
  let mut ip = 0
  let mut next_emit = 0

  while ip <= limit {
    let cur_u32 = snappy_load_u32_le(input, ip)
    let h = snappy_hash4(cur_u32, shift)
    let candidate = table[h]
    table[h] = ip
    if candidate >= 0 &&
      ip - candidate > 0 &&
      snappy_load_u32_le(input, candidate) == cur_u32 {
      // Emit pending literal bytes before this match
      if ip > next_emit {
        snappy_emit_literal(buf, input, next_emit, ip - next_emit)
      }
      // Extend match greedily (supports overlapping RLE matches!)
      let offset = ip - candidate
      let mut match_len = 4
      while ip + match_len < n &&
            input[candidate + match_len] == input[ip + match_len] {
        match_len += 1
      }
      snappy_emit_copy(buf, offset, match_len)
      // Update hash table near the end of the match for better chained matches
      let match_end = ip + match_len
      if match_end - 2 <= limit && match_end - 2 > ip {
        let h2 = snappy_hash4(snappy_load_u32_le(input, match_end - 2), shift)
        table[h2] = match_end - 2
      }
      if match_end - 1 <= limit && match_end - 1 > ip {
        let h1 = snappy_hash4(snappy_load_u32_le(input, match_end - 1), shift)
        table[h1] = match_end - 1
      }
      ip = match_end
      next_emit = ip
    } else {
      ip += 1
    }
  }
  if next_emit < n {
    snappy_emit_literal(buf, input, next_emit, n - next_emit)
  }
  buf.to_bytes()
}
