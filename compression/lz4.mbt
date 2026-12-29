///|
/// Decompress an Apache Parquet `LZ4_RAW` (Thrift ID 7) raw LZ4 block.
///
/// Implements the standard LZ4 block format with strict bounds checks,
/// overlapping RLE-style match copies, and `MAX_DECOMPRESS_SIZE` protection.
pub fn lz4_raw_decompress(input : Bytes) -> Bytes raise CompressionError {
  let n = input.length()
  if n == 0 {
    return b""
  }
  let mut cap = if n < 64 { 64 } else if n > 65536 { n * 2 } else { n * 4 }
  if cap > MAX_DECOMPRESS_SIZE || cap < n {
    cap = MAX_DECOMPRESS_SIZE
  }
  let mut out = FixedArray::make(cap, b'\x00')
  let mut out_len = 0
  let mut pos = 0

  while pos < n {
    let token = input[pos].to_int()
    pos += 1

    // 1. Literal length
    let mut lit_len = (token >> 4) & 0x0F
    if lit_len == 15 {
      while true {
        if pos >= n {
          raise UnexpectedEof
        }
        let extra = input[pos].to_int()
        pos += 1
        if lit_len > MAX_DECOMPRESS_SIZE - extra {
          raise SizeLimitExceeded(MAX_DECOMPRESS_SIZE)
        }
        lit_len += extra
        if extra != 255 {
          break
        }
      }
    }

    // 2. Copy literals
    if lit_len > n - pos {
      raise UnexpectedEof
    }
    if lit_len > MAX_DECOMPRESS_SIZE - out_len {
      raise SizeLimitExceeded(MAX_DECOMPRESS_SIZE)
    }
    if out_len + lit_len > cap {
      let mut new_cap = cap
      while new_cap < out_len + lit_len {
        if new_cap >= MAX_DECOMPRESS_SIZE / 2 {
          new_cap = MAX_DECOMPRESS_SIZE
          break
        }
        new_cap = new_cap * 2
      }
      let next = FixedArray::make(new_cap, b'\x00')
      for i in 0..<out_len {
        next[i] = out[i]
      }
      out = next
      cap = new_cap
    }
    if lit_len > 0 {
      out.blit_from_bytes(out_len, input, pos, lit_len)
      pos += lit_len
      out_len += lit_len
    }

    // Last sequence in an LZ4 block ends right after literals
    if pos == n {
      break
    }

    // 3. 16-bit little-endian match offset
    if pos + 2 > n {
      raise UnexpectedEof
    }
    let offset = input[pos].to_int() | (input[pos + 1].to_int() << 8)
    pos += 2
    if offset <= 0 || offset > out_len {
      raise InvalidOffset(offset)
    }

    // 4. Match length
    let mut match_len = (token & 0x0F) + 4
    if (token & 0x0F) == 15 {
      while true {
        if pos >= n {
          raise UnexpectedEof
        }
        let extra = input[pos].to_int()
        pos += 1
        if match_len > MAX_DECOMPRESS_SIZE - extra {
          raise SizeLimitExceeded(MAX_DECOMPRESS_SIZE)
        }
        match_len += extra
        if extra != 255 {
          break
        }
      }
    }

    // 5. Copy match bytes (supports overlapping RLE copies when offset < match_len)
    if match_len > MAX_DECOMPRESS_SIZE - out_len {
      raise SizeLimitExceeded(MAX_DECOMPRESS_SIZE)
    }
    if out_len + match_len > cap {
      let mut new_cap = cap
      while new_cap < out_len + match_len {
        if new_cap >= MAX_DECOMPRESS_SIZE / 2 {
          new_cap = MAX_DECOMPRESS_SIZE
          break
        }
        new_cap = new_cap * 2
      }
      let next = FixedArray::make(new_cap, b'\x00')
      for i in 0..<out_len {
        next[i] = out[i]
      }
      out = next
      cap = new_cap
    }
    let mut src = out_len - offset
    for _ in 0..<match_len {
      out[out_len] = out[src]
      out_len += 1
      src += 1
    }
  }

  Bytes::from_array(out[:out_len])
}

///|
fn lz4_load_u32_le(data : Bytes, pos : Int32) -> UInt32 {
  data[pos].to_uint() |
  (data[pos + 1].to_uint() << 8) |
  (data[pos + 2].to_uint() << 16) |
  (data[pos + 3].to_uint() << 24)
}

///|
fn lz4_hash4(val : UInt32, shift : Int32) -> Int32 {
  ((val * 2654435761U) >> shift).reinterpret_as_int()
}

///|
fn lz4_write_length_extra(buf : @buffer.Buffer, extra_len : Int32) -> Unit {
  let mut rem = extra_len
  while rem >= 255 {
    buf.write_byte(b'\xFF')
    rem -= 255
  }
  buf.write_byte(rem.to_byte())
}

///|
/// Compress raw bytes into an Apache Parquet `LZ4_RAW` (Thrift ID 7) LZ4 block.
///
/// Follows the official LZ4 block specification (min match 4, max offset 65535,
/// last 5 bytes emitted as literals, MFLIMIT = 12).
pub fn lz4_raw_compress(input : Bytes) -> Bytes {
  let n = input.length()
  if n == 0 {
    return b"\x00"
  }
  let buf = @buffer.Buffer(capacity=if n < 32 { 32 } else { n / 2 + 32 })
  // LZ4 block spec: inputs shorter than 13 bytes are emitted as a single literal run
  if n < 13 {
    let tok = if n >= 15 { 15 << 4 } else { n << 4 }
    buf.write_byte(tok.to_byte())
    if n >= 15 {
      lz4_write_length_extra(buf, n - 15)
    }
    buf.write_bytesview(input[:])
    return buf.to_bytes()
  }

  let mut table_bits = 8
  while table_bits < 14 && 1 << table_bits < n {
    table_bits += 1
  }
  let table_size = 1 << table_bits
  let shift = 32 - table_bits
  let table = FixedArray::make(table_size, -1)

  let mflimit = n - 12
  let match_limit = n - 5
  let mut ip = 0
  let mut anchor = 0

  while ip <= mflimit {
    let cur = lz4_load_u32_le(input, ip)
    let h = lz4_hash4(cur, shift)
    let ref_pos = table[h]
    table[h] = ip

    if ref_pos >= 0 &&
      ip - ref_pos > 0 &&
      ip - ref_pos <= 65535 &&
      lz4_load_u32_le(input, ref_pos) == cur {
      let offset = ip - ref_pos
      let mut match_len = 4
      while ip + match_len < match_limit &&
            input[ref_pos + match_len] == input[ip + match_len] {
        match_len += 1
      }

      let lit_len = ip - anchor
      let ml_code = match_len - 4
      let tok_lit = if lit_len >= 15 { 15 } else { lit_len }
      let tok_ml = if ml_code >= 15 { 15 } else { ml_code }
      buf.write_byte(((tok_lit << 4) | tok_ml).to_byte())
      if lit_len >= 15 {
        lz4_write_length_extra(buf, lit_len - 15)
      }
      if lit_len > 0 {
        buf.write_bytesview(input[anchor:ip])
      }
      buf.write_byte((offset & 0xFF).to_byte())
      buf.write_byte(((offset >> 8) & 0xFF).to_byte())
      if ml_code >= 15 {
        lz4_write_length_extra(buf, ml_code - 15)
      }

      ip += match_len
      anchor = ip
      if ip - 2 <= mflimit && ip >= 2 {
        let h_prev = lz4_hash4(lz4_load_u32_le(input, ip - 2), shift)
        table[h_prev] = ip - 2
      }
    } else {
      ip += 1
    }
  }

  // Emit final literal sequence (no offset / no match)
  let last_lit = n - anchor
  let tok_lit = if last_lit >= 15 { 15 } else { last_lit }
  buf.write_byte((tok_lit << 4).to_byte())
  if last_lit >= 15 {
    lz4_write_length_extra(buf, last_lit - 15)
  }
  if last_lit > 0 {
    buf.write_bytesview(input[anchor:n])
  }
  buf.to_bytes()
}
