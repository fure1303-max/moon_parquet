///|
/// IEEE 802.3 CRC-32 lookup table (polynomial 0xEDB88320).
let crc32_table : FixedArray[UInt32] = {
  let tbl = FixedArray::make(256, 0U)
  for i in 0..<256 {
    let mut c = i.reinterpret_as_uint()
    for _ in 0..<8 {
      if (c & 1U) != 0U {
        c = 0xEDB88320U ^ (c >> 1)
      } else {
        c = c >> 1
      }
    }
    tbl[i] = c
  }
  tbl
}

///|
/// Compute the IEEE 802.3 CRC-32 checksum used by Gzip (RFC 1952).
pub fn crc32(data : Bytes) -> UInt32 {
  let mut crc = 0xFFFFFFFFU
  let n = data.length()
  for i in 0..<n {
    let idx = ((crc ^ data[i].to_uint()) & 0xFFU).reinterpret_as_int()
    crc = crc32_table[idx] ^ (crc >> 8)
  }
  crc ^ 0xFFFFFFFFU
}

///|
/// RFC 1951 length base values for symbols 257..285.
let len_base : FixedArray[Int32] = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83,
  99, 115, 131, 163, 195, 227, 258,
]

///|
/// RFC 1951 length extra bits for symbols 257..285.
let len_extra : FixedArray[Int32] = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5,
  5, 0,
]

///|
/// RFC 1951 distance base values for symbols 0..29.
let dist_base : FixedArray[Int32] = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
  1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
]

///|
/// RFC 1951 distance extra bits for symbols 0..29.
let dist_extra : FixedArray[Int32] = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11,
  12, 12, 13, 13,
]

///|
/// RFC 1951 code-length alphabet permutation order for dynamic Huffman headers.
let codelen_order : FixedArray[Int32] = [
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
]

///|
priv struct DeflateBitReader {
  data : Bytes
  mut pos : Int32
  end : Int32
  mut bit_buf : UInt32
  mut bit_count : Int32
}

///|
fn DeflateBitReader::new(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> DeflateBitReader {
  { data, pos: start, end, bit_buf: 0U, bit_count: 0, }
}

///|
fn DeflateBitReader::ensure_bits(
  self : DeflateBitReader,
  n : Int32,
) -> Unit raise CompressionError {
  while self.bit_count < n {
    if self.pos >= self.end {
      raise UnexpectedEof
    }
    self.bit_buf = self.bit_buf |
      (self.data[self.pos].to_uint() << self.bit_count)
    self.pos += 1
    self.bit_count += 8
  }
}

///|
fn DeflateBitReader::read_bits(
  self : DeflateBitReader,
  n : Int32,
) -> Int32 raise CompressionError {
  if n == 0 {
    return 0
  }
  self.ensure_bits(n)
  let mask = (1U << n) - 1U
  let val = (self.bit_buf & mask).reinterpret_as_int()
  self.bit_buf = self.bit_buf >> n
  self.bit_count -= n
  val
}

///|
fn DeflateBitReader::read_bit(
  self : DeflateBitReader,
) -> Int32 raise CompressionError {
  if self.bit_count == 0 {
    if self.pos >= self.end {
      raise UnexpectedEof
    }
    self.bit_buf = self.data[self.pos].to_uint()
    self.pos += 1
    self.bit_count = 8
  }
  let bit = (self.bit_buf & 1U).reinterpret_as_int()
  self.bit_buf = self.bit_buf >> 1
  self.bit_count -= 1
  bit
}

///|
fn DeflateBitReader::align_to_byte(self : DeflateBitReader) -> Unit {
  let discard = self.bit_count & 7
  self.bit_buf = self.bit_buf >> discard
  self.bit_count -= discard
  let whole_bytes = self.bit_count >> 3
  self.pos -= whole_bytes
  self.bit_buf = 0U
  self.bit_count = 0
}

///|
fn DeflateBitReader::read_aligned_u16_le(
  self : DeflateBitReader,
) -> Int32 raise CompressionError {
  if self.pos + 2 > self.end {
    raise UnexpectedEof
  }
  let v = self.data[self.pos].to_int() | (self.data[self.pos + 1].to_int() << 8)
  self.pos += 2
  v
}

///|
priv struct HuffmanTable {
  counts : FixedArray[Int32]
  symbols : FixedArray[Int32]
  max_bits : Int32
}

///|
fn HuffmanTable::build(
  lengths : FixedArray[Int32],
  start : Int32,
  count : Int32,
) -> HuffmanTable raise CompressionError {
  let counts = FixedArray::make(16, 0)
  let mut max_bits = 0
  for i in 0..<count {
    let len = lengths[start + i]
    if len < 0 || len > 15 {
      raise CorruptData("huffman code length out of range")
    }
    if len > 0 {
      counts[len] += 1
      if len > max_bits {
        max_bits = len
      }
    }
  }
  if max_bits == 0 {
    return { counts, symbols: [], max_bits: 0, }
  }
  // Verify canonical tree is not over-subscribed
  let mut left = 1
  for len in 1..<=max_bits {
    left = (left << 1) - counts[len]
    if left < 0 {
      raise CorruptData("over-subscribed huffman tree")
    }
  }
  let offsets = FixedArray::make(16, 0)
  let mut total = 0
  for len in 1..<=max_bits {
    offsets[len] = total
    total += counts[len]
  }
  let symbols = FixedArray::make(total, 0)
  for i in 0..<count {
    let len = lengths[start + i]
    if len > 0 {
      symbols[offsets[len]] = i
      offsets[len] += 1
    }
  }
  { counts, symbols, max_bits, }
}

///|
fn HuffmanTable::decode(
  self : HuffmanTable,
  br : DeflateBitReader,
) -> Int32 raise CompressionError {
  if self.max_bits == 0 {
    raise CorruptData("cannot decode from empty huffman table")
  }
  let mut code = 0
  let mut first = 0
  let mut index = 0
  for len in 1..<=self.max_bits {
    code = (code << 1) | br.read_bit()
    let cnt = self.counts[len]
    if code - cnt < first {
      return self.symbols[index + (code - first)]
    }
    index += cnt
    first = (first + cnt) << 1
  }
  raise CorruptData("invalid huffman code")
}

///|
fn build_fixed_tables() -> (HuffmanTable, HuffmanTable) raise CompressionError {
  let lit_lens = FixedArray::make(288, 0)
  for i in 0..<=143 {
    lit_lens[i] = 8
  }
  for i in 144..<=255 {
    lit_lens[i] = 9
  }
  for i in 256..<=279 {
    lit_lens[i] = 7
  }
  for i in 280..<=287 {
    lit_lens[i] = 8
  }
  let dist_lens = FixedArray::make(32, 5)
  (HuffmanTable::build(lit_lens, 0, 288), HuffmanTable::build(dist_lens, 0, 32))
}

///|
fn read_dynamic_tables(
  br : DeflateBitReader,
) -> (HuffmanTable, HuffmanTable) raise CompressionError {
  let hlit = br.read_bits(5) + 257
  let hdist = br.read_bits(5) + 1
  let hclen = br.read_bits(4) + 4
  if hlit > 286 || hdist > 32 {
    raise CorruptData("invalid HLIT/HDIST in dynamic huffman block")
  }
  let cl_lens = FixedArray::make(19, 0)
  for i in 0..<hclen {
    cl_lens[codelen_order[i]] = br.read_bits(3)
  }
  let cl_table = HuffmanTable::build(cl_lens, 0, 19)
  let total = hlit + hdist
  let all_lens = FixedArray::make(total, 0)
  let mut idx = 0
  while idx < total {
    let sym = cl_table.decode(br)
    if sym < 16 {
      all_lens[idx] = sym
      idx += 1
    } else if sym == 16 {
      if idx == 0 {
        raise CorruptData("repeat previous code length at start of table")
      }
      let prev = all_lens[idx - 1]
      let repeat = 3 + br.read_bits(2)
      if idx + repeat > total {
        raise CorruptData("code length repeat overflows table")
      }
      for _ in 0..<repeat {
        all_lens[idx] = prev
        idx += 1
      }
    } else if sym == 17 {
      let repeat = 3 + br.read_bits(3)
      if idx + repeat > total {
        raise CorruptData("zero code length repeat overflows table")
      }
      for _ in 0..<repeat {
        all_lens[idx] = 0
        idx += 1
      }
    } else if sym == 18 {
      let repeat = 11 + br.read_bits(7)
      if idx + repeat > total {
        raise CorruptData("long zero code length repeat overflows table")
      }
      for _ in 0..<repeat {
        all_lens[idx] = 0
        idx += 1
      }
    } else {
      raise CorruptData("invalid code-length symbol")
    }
  }
  let lit_table = HuffmanTable::build(all_lens, 0, hlit)
  let dist_table = HuffmanTable::build(all_lens, hlit, hdist)
  (lit_table, dist_table)
}

///|
fn inflate_raw_range(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> (Bytes, Int32) raise CompressionError {
  let br = DeflateBitReader::new(data, start, end)
  let out : Array[Byte] = []
  let mut is_final = false
  while !is_final {
    is_final = br.read_bit() == 1
    let btype = br.read_bits(2)
    if btype == 0 {
      // Stored (uncompressed) block
      br.align_to_byte()
      let len = br.read_aligned_u16_le()
      let nlen = br.read_aligned_u16_le()
      if (len ^ nlen) != 0xFFFF {
        raise CorruptData("stored deflate block LEN/NLEN mismatch")
      }
      if br.pos + len > end {
        raise UnexpectedEof
      }
      if out.length() + len > MAX_DECOMPRESS_SIZE {
        raise SizeLimitExceeded(out.length() + len)
      }
      for i in 0..<len {
        out.push(data[br.pos + i])
      }
      br.pos += len
    } else if btype == 1 || btype == 2 {
      let (lit_table, dist_table) = if btype == 1 {
        build_fixed_tables()
      } else {
        read_dynamic_tables(br)
      }
      while true {
        let sym = lit_table.decode(br)
        if sym < 256 {
          if out.length() >= MAX_DECOMPRESS_SIZE {
            raise SizeLimitExceeded(out.length() + 1)
          }
          out.push(sym.to_byte())
        } else if sym == 256 {
          break
        } else if sym <= 285 {
          let lidx = sym - 257
          let length = len_base[lidx] + br.read_bits(len_extra[lidx])
          let dsym = dist_table.decode(br)
          if dsym < 0 || dsym >= 30 {
            raise CorruptData("invalid deflate distance symbol")
          }
          let dist = dist_base[dsym] + br.read_bits(dist_extra[dsym])
          let cur_len = out.length()
          if dist <= 0 || dist > cur_len {
            raise InvalidOffset(dist)
          }
          if cur_len + length > MAX_DECOMPRESS_SIZE {
            raise SizeLimitExceeded(cur_len + length)
          }
          let mut src = cur_len - dist
          for _ in 0..<length {
            out.push(out[src])
            src += 1
          }
        } else {
          raise CorruptData("invalid deflate literal/length symbol")
        }
      }
    } else {
      raise CorruptData("invalid deflate block type 3")
    }
  }
  br.align_to_byte()
  (Bytes::from_array(out[:]), br.pos)
}

///|
/// Decompress a raw RFC 1951 DEFLATE byte stream.
pub fn inflate_raw(input : Bytes) -> Bytes raise CompressionError {
  let (out, _) = inflate_raw_range(input, 0, input.length())
  out
}

///|
fn read_u32_le_at(data : Bytes, pos : Int32) -> UInt32 {
  data[pos].to_uint() |
  (data[pos + 1].to_uint() << 8) |
  (data[pos + 2].to_uint() << 16) |
  (data[pos + 3].to_uint() << 24)
}

///|
/// Decompress an RFC 1952 Gzip byte stream (supports all header flags,
/// concatenated members, and full CRC32 + ISIZE trailer verification).
pub fn gzip_decompress(input : Bytes) -> Bytes raise CompressionError {
  let n = input.length()
  if n < 18 {
    raise UnexpectedEof
  }
  let combined = @buffer.Buffer(capacity=n * 2)
  let mut pos = 0
  while pos < n {
    if pos + 10 > n {
      raise UnexpectedEof
    }
    if input[pos] != b'\x1F' || input[pos + 1] != b'\x8B' {
      raise CorruptData("invalid gzip magic header")
    }
    if input[pos + 2] != b'\x08' {
      raise CorruptData("unsupported gzip compression method")
    }
    let flg = input[pos + 3].to_int()
    if (flg & 0xE0) != 0 {
      raise CorruptData("reserved gzip header flags set")
    }
    pos += 10
    // FEXTRA (0x04)
    if (flg & 0x04) != 0 {
      if pos + 2 > n {
        raise UnexpectedEof
      }
      let xlen = input[pos].to_int() | (input[pos + 1].to_int() << 8)
      pos += 2
      if pos + xlen > n {
        raise UnexpectedEof
      }
      pos += xlen
    }
    // FNAME (0x08)
    if (flg & 0x08) != 0 {
      while pos < n && input[pos] != b'\x00' {
        pos += 1
      }
      if pos >= n {
        raise UnexpectedEof
      }
      pos += 1
    }
    // FCOMMENT (0x10)
    if (flg & 0x10) != 0 {
      while pos < n && input[pos] != b'\x00' {
        pos += 1
      }
      if pos >= n {
        raise UnexpectedEof
      }
      pos += 1
    }
    // FHCRC (0x02)
    if (flg & 0x02) != 0 {
      if pos + 2 > n {
        raise UnexpectedEof
      }
      pos += 2
    }
    if pos + 8 > n {
      raise UnexpectedEof
    }
    let (member_out, next_pos) = inflate_raw_range(input, pos, n - 8)
    if next_pos + 8 > n {
      raise UnexpectedEof
    }
    let expected_crc = read_u32_le_at(input, next_pos)
    let expected_isize = read_u32_le_at(input, next_pos + 4)
    let actual_crc = crc32(member_out)
    if actual_crc != expected_crc {
      raise CrcMismatch(expected=expected_crc, actual=actual_crc)
    }
    let actual_isize = member_out.length().reinterpret_as_uint()
    if actual_isize != expected_isize {
      raise SizeMismatch(
        expected=expected_isize.reinterpret_as_int(),
        actual=member_out.length(),
      )
    }
    combined.write_bytesview(member_out[:])
    pos = next_pos + 8
  }
  combined.to_bytes()
}

///|
priv struct DeflateBitWriter {
  buf : @buffer.Buffer
  mut bit_buf : UInt32
  mut bit_count : Int32
}

///|
fn DeflateBitWriter::new(capacity : Int32) -> DeflateBitWriter {
  { buf: @buffer.Buffer(capacity~), bit_buf: 0U, bit_count: 0, }
}

///|
fn DeflateBitWriter::write_bits(
  self : DeflateBitWriter,
  value : UInt32,
  n : Int32,
) -> Unit {
  if n == 0 {
    return
  }
  self.bit_buf = self.bit_buf | (value << self.bit_count)
  self.bit_count += n
  while self.bit_count >= 8 {
    self.buf.write_byte((self.bit_buf & 0xFFU).to_byte())
    self.bit_buf = self.bit_buf >> 8
    self.bit_count -= 8
  }
}

///|
fn reverse_bits(code : UInt32, n : Int32) -> UInt32 {
  let mut src = code
  let mut dst = 0U
  for _ in 0..<n {
    dst = (dst << 1) | (src & 1U)
    src = src >> 1
  }
  dst
}

///|
fn DeflateBitWriter::write_fixed_litlen(
  self : DeflateBitWriter,
  sym : Int32,
) -> Unit {
  if sym <= 143 {
    self.write_bits(reverse_bits((48 + sym).reinterpret_as_uint(), 8), 8)
  } else if sym <= 255 {
    self.write_bits(
      reverse_bits((400 + (sym - 144)).reinterpret_as_uint(), 9),
      9,
    )
  } else if sym <= 279 {
    self.write_bits(reverse_bits((sym - 256).reinterpret_as_uint(), 7), 7)
  } else {
    self.write_bits(
      reverse_bits((192 + (sym - 280)).reinterpret_as_uint(), 8),
      8,
    )
  }
}

///|
fn DeflateBitWriter::write_fixed_dist(
  self : DeflateBitWriter,
  sym : Int32,
) -> Unit {
  self.write_bits(reverse_bits(sym.reinterpret_as_uint(), 5), 5)
}

///|
fn DeflateBitWriter::flush(self : DeflateBitWriter) -> Unit {
  if self.bit_count > 0 {
    self.buf.write_byte((self.bit_buf & 0xFFU).to_byte())
    self.bit_buf = 0U
    self.bit_count = 0
  }
}

///|
fn encode_length_symbol(length : Int32) -> (Int32, Int32, Int32) {
  if length == 258 {
    return (285, 0, 0)
  }
  let mut i = 0
  while i < 28 {
    let next_base = len_base[i + 1]
    if length < next_base {
      return (257 + i, len_extra[i], length - len_base[i])
    }
    i += 1
  }
  (285, 0, 0)
}

///|
fn encode_dist_symbol(dist : Int32) -> (Int32, Int32, Int32) {
  let mut i = 0
  while i < 29 {
    if dist < dist_base[i + 1] {
      return (i, dist_extra[i], dist - dist_base[i])
    }
    i += 1
  }
  (29, dist_extra[29], dist - dist_base[29])
}

///|
fn deflate_hash3(data : Bytes, pos : Int32) -> Int32 {
  let v = data[pos].to_uint() |
    (data[pos + 1].to_uint() << 8) |
    (data[pos + 2].to_uint() << 16)
  ((v * 0x1e35a7bdU) >> 17).reinterpret_as_int()
}

///|
fn deflate_stored(input : Bytes) -> Bytes {
  let n = input.length()
  let buf = @buffer.Buffer(capacity=n + 16)
  if n == 0 {
    buf.write_byte(b'\x01') // BFINAL=1, BTYPE=00
    buf.write_uint16_le(0)
    buf.write_uint16_le(0xFFFF)
    return buf.to_bytes()
  }
  let mut pos = 0
  while pos < n {
    let rem = n - pos
    let chunk = if rem > 65535 { 65535 } else { rem }
    let is_final = pos + chunk == n
    buf.write_byte(if is_final { b'\x01' } else { b'\x00' })
    buf.write_uint16_le(chunk.to_uint16())
    buf.write_uint16_le((chunk ^ 0xFFFF).to_uint16())
    buf.write_bytesview(input[pos:pos + chunk])
    pos += chunk
  }
  buf.to_bytes()
}

///|
/// Compress bytes into a raw RFC 1951 DEFLATE stream using LZ77 + Fixed Huffman
/// (with automatic stored-block fallback if incompressible).
pub fn deflate_raw(input : Bytes) -> Bytes {
  let n = input.length()
  let bw = DeflateBitWriter::new(if n < 32 { 32 } else { n / 2 + 32 })
  // BFINAL = 1, BTYPE = 01 (Fixed Huffman)
  bw.write_bits(1U, 1)
  bw.write_bits(1U, 2)
  if n == 0 {
    bw.write_fixed_litlen(256)
    bw.flush()
    return bw.buf.to_bytes()
  }
  let head = FixedArray::make(32768, -1)
  let prev = FixedArray::make(32768, -1)
  let mut ip = 0
  while ip < n {
    let mut best_len = 0
    let mut best_dist = 0
    if ip + 2 < n {
      let h = deflate_hash3(input, ip)
      let mut cand = head[h]
      prev[ip & 32767] = cand
      head[h] = ip
      let mut chain = 0
      let max_len = if n - ip < 258 { n - ip } else { 258 }
      while cand >= 0 && chain < 16 {
        let dist = ip - cand
        if dist <= 0 || dist > 32768 {
          break
        }
        if input[cand] == input[ip] &&
          input[cand + 1] == input[ip + 1] &&
          input[cand + 2] == input[ip + 2] {
          let mut mlen = 3
          while mlen < max_len && input[cand + mlen] == input[ip + mlen] {
            mlen += 1
          }
          if mlen > best_len {
            best_len = mlen
            best_dist = dist
            if best_len == max_len {
              break
            }
          }
        }
        let next_cand = prev[cand & 32767]
        if next_cand >= cand {
          break
        }
        cand = next_cand
        chain += 1
      }
    }
    if best_len >= 3 {
      let (lsym, lextra_bits, lextra_val) = encode_length_symbol(best_len)
      bw.write_fixed_litlen(lsym)
      if lextra_bits > 0 {
        bw.write_bits(lextra_val.reinterpret_as_uint(), lextra_bits)
      }
      let (dsym, dextra_bits, dextra_val) = encode_dist_symbol(best_dist)
      bw.write_fixed_dist(dsym)
      if dextra_bits > 0 {
        bw.write_bits(dextra_val.reinterpret_as_uint(), dextra_bits)
      }
      // Insert skipped positions into hash chain for stronger compression
      let mut step = 1
      let insert_limit = if best_len < 32 { best_len } else { 32 }
      while step < insert_limit && ip + step + 2 < n {
        let pos_i = ip + step
        let hi = deflate_hash3(input, pos_i)
        prev[pos_i & 32767] = head[hi]
        head[hi] = pos_i
        step += 1
      }
      ip += best_len
    } else {
      bw.write_fixed_litlen(input[ip].to_int())
      ip += 1
    }
  }
  bw.write_fixed_litlen(256) // End-of-block
  bw.flush()
  let fixed_bytes = bw.buf.to_bytes()
  // Fall back to stored blocks if incompressible data expanded
  let stored_est = n + (n / 65535 + 1) * 5
  if fixed_bytes.length() > stored_est {
    deflate_stored(input)
  } else {
    fixed_bytes
  }
}

///|
/// Compress bytes into an RFC 1952 Gzip stream (10-byte header + RFC 1951
/// DEFLATE body + CRC32 + ISIZE trailer).
pub fn gzip_compress(input : Bytes) -> Bytes {
  let deflated = deflate_raw(input)
  let out = @buffer.Buffer(capacity=deflated.length() + 18)
  // Standard 10-byte RFC 1952 header
  out.write_byte(b'\x1F')
  out.write_byte(b'\x8B')
  out.write_byte(b'\x08') // CM = DEFLATE
  out.write_byte(b'\x00') // FLG = 0
  out.write_uint_le(0U) // MTIME = 0
  out.write_byte(b'\x00') // XFL = 0
  out.write_byte(b'\xFF') // OS = unknown
  out.write_bytesview(deflated[:])
  out.write_uint_le(crc32(input))
  out.write_uint_le(input.length().reinterpret_as_uint())
  out.to_bytes()
}
