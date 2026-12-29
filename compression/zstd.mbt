///|
/// RFC 8878 Zstandard magic numbers and limits.
const ZSTD_MAGIC : UInt32 = 0xFD2FB528U

///|
const ZSTD_SKIPPABLE_MASK : UInt32 = 0xFFFFFFF0U

///|
const ZSTD_SKIPPABLE_MAGIC : UInt32 = 0x184D2A50U

///|
const ZSTD_MAX_BLOCK_SIZE : Int32 = 131072

///|
const ZSTD_MAX_HUFF_LOG : Int32 = 11

///|
/// RFC 8878 Section 3.1.1.3.2.1 Literals Length base values (codes 0..35).
let zstd_ll_base : FixedArray[Int32] = [
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28, 32,
  40, 48, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768, 65536,
]

///|
/// RFC 8878 Section 3.1.1.3.2.1 Literals Length extra bit counts (codes 0..35).
let zstd_ll_extra : FixedArray[Int32] = [
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7,
  8, 9, 10, 11, 12, 13, 14, 15, 16,
]

///|
/// RFC 8878 Section 3.1.1.3.2.1 Match Length base values (codes 0..52).
let zstd_ml_base : FixedArray[Int32] = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24,
  25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 37, 39, 41, 43, 47, 51, 59, 67, 83,
  99, 131, 259, 515, 1027, 2051, 4099, 8195, 16387, 32771, 65539,
]

///|
/// RFC 8878 Section 3.1.1.3.2.1 Match Length extra bit counts (codes 0..52).
let zstd_ml_extra : FixedArray[Int32] = [
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15,
  16,
]

///|
/// RFC 8878 Section 3.1.1.3.2.2 Predefined FSE distributions.
let zstd_ll_default_norm : FixedArray[Int32] = [
  4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2,
  1, 1, 1, 1, 1, -1, -1, -1, -1,
]

///|
let zstd_ml_default_norm : FixedArray[Int32] = [
  1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1,
  -1,
]

///|
let zstd_of_default_norm : FixedArray[Int32] = [
  1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1,
  -1, -1, -1,
]

///|
fn zstd_highbit32(val : UInt32) -> Int32 {
  let mut v = val
  let mut b = 0
  if (v & 0xFFFF0000U) != 0U {
    v = v >> 16
    b += 16
  }
  if (v & 0xFF00U) != 0U {
    v = v >> 8
    b += 8
  }
  if (v & 0xF0U) != 0U {
    v = v >> 4
    b += 4
  }
  if (v & 0xCU) != 0U {
    v = v >> 2
    b += 2
  }
  if (v & 0x2U) != 0U {
    b += 1
  }
  b
}

///|
fn zstd_read_u16_le(data : Bytes, pos : Int32) -> Int32 {
  data[pos].to_int() | (data[pos + 1].to_int() << 8)
}

///|
fn zstd_read_u32_le(data : Bytes, pos : Int32) -> UInt32 {
  data[pos].to_uint() |
  (data[pos + 1].to_uint() << 8) |
  (data[pos + 2].to_uint() << 16) |
  (data[pos + 3].to_uint() << 24)
}

///|
fn zstd_read_u64_le(data : Bytes, pos : Int32) -> UInt64 {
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
/// FSE decoding table.
priv struct FseTable {
  accuracy_log : Int32
  symbol : FixedArray[Int32]
  nb_bits : FixedArray[Int32]
  baseline : FixedArray[Int32]
}

///|
fn FseTable::build(
  norm : FixedArray[Int32],
  num_symbols : Int32,
  accuracy_log : Int32,
) -> FseTable raise CompressionError {
  let table_size = 1 << accuracy_log
  let symbol = FixedArray::make(table_size, 0)
  let nb_bits = FixedArray::make(table_size, 0)
  let baseline = FixedArray::make(table_size, 0)
  let symbol_next = FixedArray::make(num_symbols, 0)

  let mut high_threshold = table_size - 1
  for s in 0..<num_symbols {
    if norm[s] == -1 {
      if high_threshold < 0 {
        raise CorruptData("zstd fse table overflow placing -1 symbol")
      }
      symbol[high_threshold] = s
      high_threshold -= 1
      symbol_next[s] = 1
    } else if norm[s] > 0 {
      symbol_next[s] = norm[s]
    }
  }

  let step = (table_size >> 1) + (table_size >> 3) + 3
  let mask = table_size - 1
  let mut position = 0
  for s in 0..<num_symbols {
    let count = norm[s]
    if count > 0 {
      for _ in 0..<count {
        symbol[position] = s
        position = (position + step) & mask
        while position > high_threshold {
          position = (position + step) & mask
        }
      }
    }
  }
  if position != 0 {
    raise CorruptData("zstd fse table spread did not close cleanly")
  }

  for i in 0..<table_size {
    let s = symbol[i]
    let next_state = symbol_next[s]
    symbol_next[s] = next_state + 1
    let nb = accuracy_log - zstd_highbit32(next_state.reinterpret_as_uint())
    nb_bits[i] = nb
    baseline[i] = (next_state << nb) - table_size
  }

  { accuracy_log, symbol, nb_bits, baseline, }
}

///|
fn FseTable::rle(sym : Int32) -> FseTable {
  { accuracy_log: 0, symbol: [sym], nb_bits: [0], baseline: [0], }
}

///|
fn FseTable::build_unchecked(
  norm : FixedArray[Int32],
  accuracy_log : Int32,
) -> FseTable {
  let num_symbols = norm.length()
  let table_size = 1 << accuracy_log
  let symbol = FixedArray::make(table_size, 0)
  let nb_bits = FixedArray::make(table_size, 0)
  let baseline = FixedArray::make(table_size, 0)
  let symbol_next = FixedArray::make(num_symbols, 0)

  let mut high_threshold = table_size - 1
  for s in 0..<num_symbols {
    if norm[s] == -1 {
      symbol[high_threshold] = s
      high_threshold -= 1
      symbol_next[s] = 1
    } else if norm[s] > 0 {
      symbol_next[s] = norm[s]
    }
  }
  let step = (table_size >> 1) + (table_size >> 3) + 3
  let mask = table_size - 1
  let mut position = 0
  for s in 0..<num_symbols {
    let count = norm[s]
    if count > 0 {
      for _ in 0..<count {
        symbol[position] = s
        position = (position + step) & mask
        while position > high_threshold {
          position = (position + step) & mask
        }
      }
    }
  }
  for i in 0..<table_size {
    let s = symbol[i]
    let next_state = symbol_next[s]
    symbol_next[s] = next_state + 1
    let nb = accuracy_log - zstd_highbit32(next_state.reinterpret_as_uint())
    nb_bits[i] = nb
    baseline[i] = (next_state << nb) - table_size
  }
  { accuracy_log, symbol, nb_bits, baseline, }
}

///|
let zstd_ll_default_table : FseTable = FseTable::build_unchecked(
  zstd_ll_default_norm, 6,
)

///|
let zstd_ml_default_table : FseTable = FseTable::build_unchecked(
  zstd_ml_default_norm, 6,
)

///|
let zstd_of_default_table : FseTable = FseTable::build_unchecked(
  zstd_of_default_norm, 5,
)

///|
/// Forward LSB-first bit reader for FSE table descriptions.
priv struct ZstdFwdBitReader {
  data : Bytes
  end : Int32
  mut pos : Int32
  mut bit_buf : UInt64
  mut bit_count : Int32
  mut total_bits : Int32
}

///|
fn ZstdFwdBitReader::new(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> ZstdFwdBitReader {
  { data, end, pos: start, bit_buf: 0UL, bit_count: 0, total_bits: 0, }
}

///|
fn ZstdFwdBitReader::ensure(
  self : ZstdFwdBitReader,
  n : Int32,
) -> Unit raise CompressionError {
  while self.bit_count < n {
    if self.pos >= self.end {
      raise UnexpectedEof
    }
    self.bit_buf = self.bit_buf |
      (self.data[self.pos].to_uint64() << self.bit_count)
    self.pos += 1
    self.bit_count += 8
  }
}

///|
fn ZstdFwdBitReader::peek(
  self : ZstdFwdBitReader,
  n : Int32,
) -> Int32 raise CompressionError {
  if n == 0 {
    return 0
  }
  self.ensure(n)
  let mask = (1UL << n) - 1UL
  (self.bit_buf & mask).to_int()
}

///|
fn ZstdFwdBitReader::consume(self : ZstdFwdBitReader, n : Int32) -> Unit {
  if n > 0 {
    self.bit_buf = self.bit_buf >> n
    self.bit_count -= n
    self.total_bits += n
  }
}

///|
fn ZstdFwdBitReader::read_bits(
  self : ZstdFwdBitReader,
  n : Int32,
) -> Int32 raise CompressionError {
  let v = self.peek(n)
  self.consume(n)
  v
}

///|
fn ZstdFwdBitReader::bytes_consumed(self : ZstdFwdBitReader) -> Int32 {
  (self.total_bits + 7) / 8
}

///|
/// Read an FSE-compressed probability table description (RFC 8878 Section 4.1.1).
/// Returns `(table, bytes_consumed)`.
fn read_fse_table(
  data : Bytes,
  start : Int32,
  end : Int32,
  max_symbol : Int32,
  max_accuracy_log : Int32,
) -> (FseTable, Int32) raise CompressionError {
  if start >= end {
    raise UnexpectedEof
  }
  let br = ZstdFwdBitReader::new(data, start, end)
  let accuracy_log = br.read_bits(4) + 5
  if accuracy_log > max_accuracy_log {
    raise CorruptData("zstd fse accuracy_log exceeds limit")
  }
  let norm = FixedArray::make(max_symbol + 1, 0)
  let mut remaining = (1 << accuracy_log) + 1
  let mut threshold = 1 << accuracy_log
  let mut nb_bits = accuracy_log + 1
  let mut symbol = 0
  let mut prev_is_zero = false

  while remaining > 1 && symbol <= max_symbol {
    if prev_is_zero {
      let mut repeat_flag = br.read_bits(2)
      while repeat_flag == 3 {
        symbol += 3
        if symbol > max_symbol {
          raise CorruptData("zstd fse zero-run exceeds max_symbol")
        }
        repeat_flag = br.read_bits(2)
      }
      symbol += repeat_flag
      if symbol > max_symbol {
        raise CorruptData("zstd fse zero-run exceeds max_symbol")
      }
      prev_is_zero = false
    }

    let max_val = 2 * threshold - 1 - remaining
    let small = br.peek(nb_bits - 1)
    let raw_count = if small < max_val {
      br.consume(nb_bits - 1)
      small
    } else {
      let full = br.peek(nb_bits)
      br.consume(nb_bits)
      if full >= threshold {
        full - max_val
      } else {
        full
      }
    }
    let prob = raw_count - 1
    if prob == -1 {
      remaining -= 1
    } else {
      remaining -= prob
    }
    if remaining < 1 {
      raise CorruptData("zstd fse probability sum overflow")
    }
    norm[symbol] = prob
    symbol += 1
    prev_is_zero = prob == 0
    while remaining < threshold {
      nb_bits -= 1
      threshold = threshold >> 1
    }
  }

  if remaining != 1 {
    raise CorruptData("zstd fse table probabilities did not sum to table size")
  }
  let table = FseTable::build(norm, symbol, accuracy_log)
  (table, br.bytes_consumed())
}

///|
/// Backward MSB-first bit reader (RFC 8878 Section 4.1 / 4.2).
priv struct ZstdBackBitReader {
  data : Bytes
  start : Int32
  mut byte_pos : Int32
  mut bit_buf : UInt64
  mut buf_bits : Int32
  mut bits_remaining : Int32
}

///|
fn ZstdBackBitReader::new(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> ZstdBackBitReader raise CompressionError {
  if end <= start {
    raise UnexpectedEof
  }
  let last = data[end - 1].to_int()
  if last == 0 {
    raise CorruptData("zstd backward bitstream missing sentinel bit")
  }
  let sentinel = zstd_highbit32(last.reinterpret_as_uint())
  let init_buf = (last & ((1 << sentinel) - 1)).to_uint64()
  let total_bits = (end - start - 1) * 8 + sentinel
  let reader : ZstdBackBitReader = {
    data,
    start,
    byte_pos: end - 2,
    bit_buf: init_buf,
    buf_bits: sentinel,
    bits_remaining: total_bits,
  }
  reader.refill()
  reader
}

///|
fn ZstdBackBitReader::refill(self : ZstdBackBitReader) -> Unit {
  while self.buf_bits <= 56 && self.byte_pos >= self.start {
    self.bit_buf = (self.bit_buf << 8) | self.data[self.byte_pos].to_uint64()
    self.buf_bits += 8
    self.byte_pos -= 1
  }
}

///|
fn ZstdBackBitReader::read_bits_u32(
  self : ZstdBackBitReader,
  n : Int32,
) -> UInt32 raise CompressionError {
  if n == 0 {
    return 0U
  }
  if n > self.bits_remaining {
    raise CorruptData("zstd backward bitstream underflow")
  }
  if self.buf_bits < n {
    self.refill()
  }
  let shift = self.buf_bits - n
  let mask = (1UL << n) - 1UL
  let val = ((self.bit_buf >> shift) & mask).to_uint()
  self.buf_bits = shift
  self.bits_remaining -= n
  if shift < 64 {
    self.bit_buf = self.bit_buf & ((1UL << shift) - 1UL)
  }
  val
}

///|
fn ZstdBackBitReader::read_bits(
  self : ZstdBackBitReader,
  n : Int32,
) -> Int32 raise CompressionError {
  self.read_bits_u32(n).reinterpret_as_int()
}

///|
/// Peek `n` bits (n <= 11) for Huffman decoding, zero-padding on the right
/// when fewer than `n` bits remain in the stream.
fn ZstdBackBitReader::peek_huff(self : ZstdBackBitReader, n : Int32) -> Int32 {
  if self.buf_bits < n && self.byte_pos >= self.start {
    self.refill()
  }
  if self.buf_bits >= n {
    (self.bit_buf >> (self.buf_bits - n)).to_int()
  } else {
    (self.bit_buf << (n - self.buf_bits)).to_int()
  }
}

///|
fn ZstdBackBitReader::consume_huff(
  self : ZstdBackBitReader,
  n : Int32,
) -> Unit raise CompressionError {
  if n > self.bits_remaining {
    raise CorruptData("zstd huffman bitstream underflow")
  }
  self.buf_bits -= n
  self.bits_remaining -= n
  if self.buf_bits < 64 {
    self.bit_buf = self.bit_buf & ((1UL << self.buf_bits) - 1UL)
  }
}

///|
/// Canonical Huffman decode table for Zstd literals (max 11 bits).
priv struct HuffTable {
  max_bits : Int32
  symbols : FixedArray[Byte]
  nb_bits : FixedArray[Int32]
}

///|
/// Decode a Huffman tree description (RFC 8878 Section 4.2.1).
/// Returns `(HuffTable, bytes_consumed)`.
fn read_huffman_table(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> (HuffTable, Int32) raise CompressionError {
  if start >= end {
    raise UnexpectedEof
  }
  let header = data[start].to_int()
  let weights : Array[Int32] = []
  let bytes_consumed = if header >= 128 {
    // Direct 4-bit weights
    let num_weights = header - 127
    let num_bytes = (num_weights + 1) / 2
    if start + 1 + num_bytes > end {
      raise UnexpectedEof
    }
    for i in 0..<num_weights {
      let b = data[start + 1 + i / 2].to_int()
      let w = if (i & 1) == 0 { (b >> 4) & 0x0F } else { b & 0x0F }
      if w > ZSTD_MAX_HUFF_LOG {
        raise CorruptData("zstd huffman direct weight > 11")
      }
      weights.push(w)
    }
    1 + num_bytes
  } else {
    // FSE-compressed weights
    let comp_size = header
    if comp_size == 0 || start + 1 + comp_size > end {
      raise CorruptData("zstd invalid fse huffman weights size")
    }
    let slice_start = start + 1
    let slice_end = slice_start + comp_size
    let (fse, hdr_bytes) = read_fse_table(data, slice_start, slice_end, 12, 6)
    let stream_start = slice_start + hdr_bytes
    if stream_start >= slice_end {
      raise CorruptData("zstd empty fse huffman weights stream")
    }
    let br = ZstdBackBitReader::new(data, stream_start, slice_end)
    let mut state1 = br.read_bits(fse.accuracy_log)
    let mut state2 = br.read_bits(fse.accuracy_log)
    while true {
      if weights.length() >= 255 {
        raise CorruptData("zstd huffman weights count exceeds 255")
      }
      weights.push(fse.symbol[state1])
      let nb1 = fse.nb_bits[state1]
      if nb1 > br.bits_remaining {
        if weights.length() >= 255 {
          raise CorruptData("zstd huffman weights count exceeds 255")
        }
        weights.push(fse.symbol[state2])
        break
      }
      state1 = fse.baseline[state1] + br.read_bits(nb1)

      if weights.length() >= 255 {
        raise CorruptData("zstd huffman weights count exceeds 255")
      }
      weights.push(fse.symbol[state2])
      let nb2 = fse.nb_bits[state2]
      if nb2 > br.bits_remaining {
        if weights.length() >= 255 {
          raise CorruptData("zstd huffman weights count exceeds 255")
        }
        weights.push(fse.symbol[state1])
        break
      }
      state2 = fse.baseline[state2] + br.read_bits(nb2)
    }
    1 + comp_size
  }

  let num_read = weights.length()
  if num_read == 0 || num_read > 255 {
    raise CorruptData("zstd invalid huffman weights length")
  }
  let mut weight_sum = 0
  for i in 0..<num_read {
    let w = weights[i]
    if w < 0 || w > ZSTD_MAX_HUFF_LOG {
      raise CorruptData("zstd huffman weight out of range")
    }
    if w > 0 {
      weight_sum += 1 << (w - 1)
    }
  }
  if weight_sum <= 0 {
    raise CorruptData("zstd huffman weight sum is zero")
  }
  let max_bits = zstd_highbit32(weight_sum.reinterpret_as_uint()) + 1
  if max_bits > ZSTD_MAX_HUFF_LOG {
    raise CorruptData("zstd huffman max_bits > 11")
  }
  let total = 1 << max_bits
  let rest = total - weight_sum
  if rest <= 0 || (rest & (rest - 1)) != 0 {
    raise CorruptData("zstd huffman remaining weight is not a power of 2")
  }
  let last_weight = zstd_highbit32(rest.reinterpret_as_uint()) + 1
  weights.push(last_weight)
  let total_syms = weights.length()
  if total_syms > 256 {
    raise CorruptData("zstd huffman symbol count > 256")
  }

  // Build canonical decoding table (RFC 8878 Section 4.2.2)
  let rank_count = FixedArray::make(ZSTD_MAX_HUFF_LOG + 2, 0)
  for s in 0..<total_syms {
    let w = weights[s]
    if w > 0 {
      rank_count[w] += 1
    }
  }
  let rank_idx = FixedArray::make(ZSTD_MAX_HUFF_LOG + 2, 0)
  let mut idx = 0
  for w in 1..<=max_bits {
    rank_idx[w] = idx
    idx += rank_count[w] * (1 << (w - 1))
  }
  if idx != total {
    raise CorruptData("zstd huffman table size mismatch")
  }
  let symbols = FixedArray::make(total, b'\x00')
  let nb_bits = FixedArray::make(total, 0)
  for s in 0..<total_syms {
    let w = weights[s]
    if w > 0 {
      let span = 1 << (w - 1)
      let nb = max_bits + 1 - w
      let base_i = rank_idx[w]
      let sym_b = s.to_byte()
      for k in 0..<span {
        symbols[base_i + k] = sym_b
        nb_bits[base_i + k] = nb
      }
      rank_idx[w] = base_i + span
    }
  }

  ({ max_bits, symbols, nb_bits, }, bytes_consumed)
}

///|
fn decode_huff_stream(
  table : HuffTable,
  data : Bytes,
  start : Int32,
  end : Int32,
  out : FixedArray[Byte],
  out_start : Int32,
  out_len : Int32,
) -> Unit raise CompressionError {
  if out_len == 0 {
    return
  }
  let br = ZstdBackBitReader::new(data, start, end)
  let mb = table.max_bits
  for i in 0..<out_len {
    let idx = br.peek_huff(mb)
    out[out_start + i] = table.symbols[idx]
    br.consume_huff(table.nb_bits[idx])
  }
  if br.bits_remaining != 0 {
    raise CorruptData("zstd huffman stream has trailing bits")
  }
}

///|
/// Per-frame decoder state (persists across blocks within one Zstd frame).
priv struct ZstdFrameState {
  repeat_offsets : FixedArray[Int32]
  mut huff_table : HuffTable?
  mut ll_table : FseTable?
  mut of_table : FseTable?
  mut ml_table : FseTable?
}

///|
fn ZstdFrameState::new() -> ZstdFrameState {
  {
    repeat_offsets: [1, 4, 8],
    huff_table: None,
    ll_table: None,
    of_table: None,
    ml_table: None,
  }
}

///|
/// Growable byte buffer for Zstd frame output with `MAX_DECOMPRESS_SIZE` cap.
priv struct ZstdOutBuf {
  mut data : FixedArray[Byte]
  mut len : Int32
  mut cap : Int32
}

///|
fn ZstdOutBuf::new(initial_cap : Int32) -> ZstdOutBuf {
  let c = if initial_cap < 64 {
    64
  } else if initial_cap > MAX_DECOMPRESS_SIZE {
    MAX_DECOMPRESS_SIZE
  } else {
    initial_cap
  }
  { data: FixedArray::make(c, b'\x00'), len: 0, cap: c, }
}

///|
fn ZstdOutBuf::ensure(
  self : ZstdOutBuf,
  extra : Int32,
) -> Unit raise CompressionError {
  if extra < 0 || extra > MAX_DECOMPRESS_SIZE - self.len {
    raise SizeLimitExceeded(MAX_DECOMPRESS_SIZE)
  }
  let needed = self.len + extra
  if needed <= self.cap {
    return
  }
  let mut new_cap = self.cap
  while new_cap < needed {
    if new_cap >= MAX_DECOMPRESS_SIZE / 2 {
      new_cap = MAX_DECOMPRESS_SIZE
      break
    }
    new_cap = new_cap * 2
  }
  let next = FixedArray::make(new_cap, b'\x00')
  for i in 0..<self.len {
    next[i] = self.data[i]
  }
  self.data = next
  self.cap = new_cap
}

///|
fn ZstdOutBuf::append_bytes(
  self : ZstdOutBuf,
  src : Bytes,
  src_pos : Int32,
  count : Int32,
) -> Unit raise CompressionError {
  if count == 0 {
    return
  }
  self.ensure(count)
  self.data.blit_from_bytes(self.len, src, src_pos, count)
  self.len += count
}

///|
fn ZstdOutBuf::append_array_slice(
  self : ZstdOutBuf,
  src : FixedArray[Byte],
  src_pos : Int32,
  count : Int32,
) -> Unit raise CompressionError {
  if count == 0 {
    return
  }
  self.ensure(count)
  for i in 0..<count {
    self.data[self.len + i] = src[src_pos + i]
  }
  self.len += count
}

///|
fn ZstdOutBuf::append_repeat(
  self : ZstdOutBuf,
  b : Byte,
  count : Int32,
) -> Unit raise CompressionError {
  if count == 0 {
    return
  }
  self.ensure(count)
  for i in 0..<count {
    self.data[self.len + i] = b
  }
  self.len += count
}

///|
fn ZstdOutBuf::copy_match(
  self : ZstdOutBuf,
  offset : Int32,
  match_len : Int32,
) -> Unit raise CompressionError {
  if offset <= 0 || offset > self.len {
    raise InvalidOffset(offset)
  }
  self.ensure(match_len)
  let mut src = self.len - offset
  let mut dst = self.len
  for _ in 0..<match_len {
    self.data[dst] = self.data[src]
    dst += 1
    src += 1
  }
  self.len = dst
}

///|
fn ZstdOutBuf::to_bytes(self : ZstdOutBuf) -> Bytes {
  Bytes::from_array(self.data[:self.len])
}

///|
fn decode_compressed_block(
  input : Bytes,
  block_start : Int32,
  block_end : Int32,
  state : ZstdFrameState,
  window_size : UInt64,
  frame_out : ZstdOutBuf,
) -> Unit raise CompressionError {
  let mut pos = block_start
  if pos >= block_end {
    raise UnexpectedEof
  }
  let block_out_start = frame_out.len

  // --- 1. Literals_Section (RFC 8878 Section 3.1.1.3.1) ---
  let b0 = input[pos].to_int()
  let lit_type = b0 & 3
  let size_fmt = (b0 >> 2) & 3

  let literals : FixedArray[Byte] = if lit_type == 0 || lit_type == 1 {
    // Raw_Literals_Block (0) or RLE_Literals_Block (1)
    let regen_size = if (size_fmt & 1) == 0 {
      pos += 1
      b0 >> 3
    } else if size_fmt == 1 {
      if pos + 2 > block_end {
        raise UnexpectedEof
      }
      let b1 = input[pos + 1].to_int()
      pos += 2
      (b0 >> 4) | (b1 << 4)
    } else {
      // size_fmt == 3
      if pos + 3 > block_end {
        raise UnexpectedEof
      }
      let b1 = input[pos + 1].to_int()
      let b2 = input[pos + 2].to_int()
      pos += 3
      (b0 >> 4) | (b1 << 4) | (b2 << 12)
    }
    if regen_size > ZSTD_MAX_BLOCK_SIZE {
      raise CorruptData("zstd raw/rle literals exceed max block size")
    }
    if lit_type == 0 {
      if pos + regen_size > block_end {
        raise UnexpectedEof
      }
      let arr = FixedArray::make(regen_size, b'\x00')
      if regen_size > 0 {
        arr.blit_from_bytes(0, input, pos, regen_size)
      }
      pos += regen_size
      arr
    } else {
      if pos >= block_end {
        raise UnexpectedEof
      }
      let rle_b = input[pos]
      pos += 1
      FixedArray::make(regen_size, rle_b)
    }
  } else {
    // Compressed_Literals_Block (2) or Treeless_Literals_Block (3)
    let (num_streams, regen_size, comp_size) = if size_fmt == 0 || size_fmt == 1 {
      if pos + 3 > block_end {
        raise UnexpectedEof
      }
      let val = b0 |
        (input[pos + 1].to_int() << 8) |
        (input[pos + 2].to_int() << 16)
      pos += 3
      let ns = if size_fmt == 0 { 1 } else { 4 }
      (ns, (val >> 4) & 0x3FF, (val >> 14) & 0x3FF)
    } else if size_fmt == 2 {
      if pos + 4 > block_end {
        raise UnexpectedEof
      }
      let val = zstd_read_u32_le(input, pos)
      pos += 4
      (
        4,
        ((val >> 4) & 0x3FFFU).reinterpret_as_int(),
        ((val >> 18) & 0x3FFFU).reinterpret_as_int(),
      )
    } else {
      // size_fmt == 3
      if pos + 5 > block_end {
        raise UnexpectedEof
      }
      let lo = zstd_read_u32_le(input, pos).to_uint64()
      let hi = input[pos + 4].to_uint64() << 32
      let val = lo | hi
      pos += 5
      (4, ((val >> 4) & 0x3FFFFUL).to_int(), ((val >> 22) & 0x3FFFFUL).to_int())
    }
    if regen_size > ZSTD_MAX_BLOCK_SIZE {
      raise CorruptData("zstd compressed literals exceed max block size")
    }
    if pos + comp_size > block_end {
      raise UnexpectedEof
    }
    let lit_payload_end = pos + comp_size

    let huff = if lit_type == 2 {
      let (tbl, tree_bytes) = read_huffman_table(input, pos, lit_payload_end)
      pos += tree_bytes
      state.huff_table = Some(tbl)
      tbl
    } else {
      match state.huff_table {
        Some(tbl) => tbl
        None => raise CorruptData("zstd treeless literals with no prior table")
      }
    }

    let out_lits = FixedArray::make(regen_size, b'\x00')
    if num_streams == 1 {
      decode_huff_stream(
        huff, input, pos, lit_payload_end, out_lits, 0, regen_size,
      )
    } else {
      let streams_bytes = lit_payload_end - pos
      if streams_bytes < 6 {
        raise CorruptData("zstd 4-stream literals missing jump table")
      }
      let s1 = zstd_read_u16_le(input, pos)
      let s2 = zstd_read_u16_le(input, pos + 2)
      let s3 = zstd_read_u16_le(input, pos + 4)
      pos += 6
      if s1 + s2 + s3 > lit_payload_end - pos {
        raise CorruptData("zstd 4-stream literals jump table overflow")
      }
      let p1 = pos
      let p2 = p1 + s1
      let p3 = p2 + s2
      let p4 = p3 + s3
      let r_each = (regen_size + 3) / 4
      if r_each * 3 > regen_size {
        raise CorruptData("zstd 4-stream literals regen_size too small")
      }
      let r4 = regen_size - 3 * r_each
      decode_huff_stream(huff, input, p1, p2, out_lits, 0, r_each)
      decode_huff_stream(huff, input, p2, p3, out_lits, r_each, r_each)
      decode_huff_stream(huff, input, p3, p4, out_lits, r_each * 2, r_each)
      decode_huff_stream(
        huff,
        input,
        p4,
        lit_payload_end,
        out_lits,
        r_each * 3,
        r4,
      )
    }
    pos = lit_payload_end
    out_lits
  }

  // --- 2. Sequences_Section (RFC 8878 Section 3.1.1.3.2) ---
  if pos >= block_end {
    raise UnexpectedEof
  }
  let nb_b0 = input[pos].to_int()
  pos += 1
  let num_seq = if nb_b0 == 0 {
    0
  } else if nb_b0 < 128 {
    nb_b0
  } else if nb_b0 < 255 {
    if pos >= block_end {
      raise UnexpectedEof
    }
    let nb_b1 = input[pos].to_int()
    pos += 1
    ((nb_b0 - 128) << 8) + nb_b1
  } else {
    if pos + 2 > block_end {
      raise UnexpectedEof
    }
    let nb_b1 = input[pos].to_int()
    let nb_b2 = input[pos + 1].to_int()
    pos += 2
    nb_b1 + (nb_b2 << 8) + 0x7F00
  }

  if num_seq == 0 {
    if pos != block_end {
      raise CorruptData("zstd trailing bytes in 0-sequence block")
    }
    frame_out.append_array_slice(literals, 0, literals.length())
    return
  }

  if pos >= block_end {
    raise UnexpectedEof
  }
  let modes = input[pos].to_int()
  pos += 1
  if (modes & 3) != 0 {
    raise CorruptData("zstd reserved bits set in symbol compression modes")
  }
  let ll_mode = (modes >> 6) & 3
  let of_mode = (modes >> 4) & 3
  let ml_mode = (modes >> 2) & 3

  // Resolve LL, OF, ML FSE tables (in exact order LL -> OF -> ML)
  let ll_table = match ll_mode {
    0 => zstd_ll_default_table
    1 => {
      if pos >= block_end {
        raise UnexpectedEof
      }
      let sym = input[pos].to_int()
      pos += 1
      if sym > 35 {
        raise CorruptData("zstd rle ll symbol > 35")
      }
      FseTable::rle(sym)
    }
    2 => {
      let (tbl, consumed) = read_fse_table(input, pos, block_end, 35, 9)
      pos += consumed
      tbl
    }
    _ =>
      match state.ll_table {
        Some(tbl) => tbl
        None => raise CorruptData("zstd repeat ll table with no prior table")
      }
  }
  state.ll_table = Some(ll_table)

  let of_table = match of_mode {
    0 => zstd_of_default_table
    1 => {
      if pos >= block_end {
        raise UnexpectedEof
      }
      let sym = input[pos].to_int()
      pos += 1
      if sym > 31 {
        raise CorruptData("zstd rle of symbol > 31")
      }
      FseTable::rle(sym)
    }
    2 => {
      let (tbl, consumed) = read_fse_table(input, pos, block_end, 31, 8)
      pos += consumed
      tbl
    }
    _ =>
      match state.of_table {
        Some(tbl) => tbl
        None => raise CorruptData("zstd repeat of table with no prior table")
      }
  }
  state.of_table = Some(of_table)

  let ml_table = match ml_mode {
    0 => zstd_ml_default_table
    1 => {
      if pos >= block_end {
        raise UnexpectedEof
      }
      let sym = input[pos].to_int()
      pos += 1
      if sym > 52 {
        raise CorruptData("zstd rle ml symbol > 52")
      }
      FseTable::rle(sym)
    }
    2 => {
      let (tbl, consumed) = read_fse_table(input, pos, block_end, 52, 9)
      pos += consumed
      tbl
    }
    _ =>
      match state.ml_table {
        Some(tbl) => tbl
        None => raise CorruptData("zstd repeat ml table with no prior table")
      }
  }
  state.ml_table = Some(ml_table)

  // --- 3. Decode Sequence Bitstream & Execute ---
  let br = ZstdBackBitReader::new(input, pos, block_end)
  // Initial states order: LL, OF, ML
  let mut ll_state = br.read_bits(ll_table.accuracy_log)
  let mut of_state = br.read_bits(of_table.accuracy_log)
  let mut ml_state = br.read_bits(ml_table.accuracy_log)

  let rep = state.repeat_offsets
  let mut lit_pos = 0
  let total_lits = literals.length()

  for seq_idx in 0..<num_seq {
    let ll_code = ll_table.symbol[ll_state]
    let of_code = of_table.symbol[of_state]
    let ml_code = ml_table.symbol[ml_state]
    if ll_code > 35 || of_code > 31 || ml_code > 52 {
      raise CorruptData("zstd sequence code out of range")
    }

    // Extra bits order: Offset -> Match Length -> Literals Length
    let offset_val = (1U << of_code) + br.read_bits_u32(of_code)
    let ml = zstd_ml_base[ml_code] + br.read_bits(zstd_ml_extra[ml_code])
    let ll = zstd_ll_base[ll_code] + br.read_bits(zstd_ll_extra[ll_code])

    // Update FSE states for all sequences except the last: LL -> ML -> OF
    if seq_idx < num_seq - 1 {
      ll_state = ll_table.baseline[ll_state] +
        br.read_bits(ll_table.nb_bits[ll_state])
      ml_state = ml_table.baseline[ml_state] +
        br.read_bits(ml_table.nb_bits[ml_state])
      of_state = of_table.baseline[of_state] +
        br.read_bits(of_table.nb_bits[of_state])
    }

    // Repeat offset resolution (RFC 8878 Section 3.1.1.5)
    let actual_offset : Int32 = if offset_val > 3U {
      let off_u = offset_val - 3U
      if off_u.to_uint64() >
        MAX_DECOMPRESS_SIZE.reinterpret_as_uint().to_uint64() {
        raise InvalidOffset(MAX_DECOMPRESS_SIZE)
      }
      let off = off_u.reinterpret_as_int()
      rep[2] = rep[1]
      rep[1] = rep[0]
      rep[0] = off
      off
    } else if ll == 0 {
      if offset_val == 1U {
        let off = rep[1]
        rep[1] = rep[0]
        rep[0] = off
        off
      } else if offset_val == 2U {
        let off = rep[2]
        rep[2] = rep[1]
        rep[1] = rep[0]
        rep[0] = off
        off
      } else {
        // offset_val == 3U
        let off = rep[0] - 1
        if off <= 0 {
          raise InvalidOffset(off)
        }
        rep[2] = rep[1]
        rep[1] = rep[0]
        rep[0] = off
        off
      }
    } else if offset_val == 1U {
      rep[0]
    } else if offset_val == 2U {
      let off = rep[1]
      rep[1] = rep[0]
      rep[0] = off
      off
    } else {
      // offset_val == 3U
      let off = rep[2]
      rep[2] = rep[1]
      rep[1] = rep[0]
      rep[0] = off
      off
    }

    // Execute literals + match copy
    if ll < 0 || ll > total_lits - lit_pos {
      raise CorruptData(
        "zstd sequence literal length exceeds available literals",
      )
    }
    if frame_out.len - block_out_start + ll + ml > ZSTD_MAX_BLOCK_SIZE {
      raise CorruptData("zstd decoded block exceeds 128 KiB limit")
    }
    if ll > 0 {
      frame_out.append_array_slice(literals, lit_pos, ll)
      lit_pos += ll
    }
    if actual_offset <= 0 ||
      actual_offset > frame_out.len ||
      actual_offset.reinterpret_as_uint().to_uint64() > window_size {
      raise InvalidOffset(actual_offset)
    }
    frame_out.copy_match(actual_offset, ml)
  }

  if br.bits_remaining != 0 {
    raise CorruptData("zstd sequence bitstream has trailing bits")
  }

  // Copy remaining literals
  let rem_lits = total_lits - lit_pos
  if rem_lits > 0 {
    if frame_out.len - block_out_start + rem_lits > ZSTD_MAX_BLOCK_SIZE {
      raise CorruptData("zstd decoded block exceeds 128 KiB limit")
    }
    frame_out.append_array_slice(literals, lit_pos, rem_lits)
  }
}

///|
/// Decompress an RFC 8878 Zstandard byte stream (single-frame, multi-frame,
/// and skippable frames).
pub fn zstd_decompress(input : Bytes) -> Bytes raise CompressionError {
  let n = input.length()
  if n == 0 {
    raise UnexpectedEof
  }
  let mut pos = 0
  let frames : Array[Bytes] = []
  let mut total_out_len = 0

  while pos < n {
    if pos + 4 > n {
      raise UnexpectedEof
    }
    let magic = zstd_read_u32_le(input, pos)
    pos += 4

    // Skippable Frame (RFC 8878 Section 3.1.2)
    if (magic & ZSTD_SKIPPABLE_MASK) == ZSTD_SKIPPABLE_MAGIC {
      if pos + 4 > n {
        raise UnexpectedEof
      }
      let skip_size = zstd_read_u32_le(input, pos)
      pos += 4
      let rem_u = (n - pos).reinterpret_as_uint()
      if skip_size > rem_u {
        raise UnexpectedEof
      }
      pos += skip_size.reinterpret_as_int()
      continue
    }

    if magic != ZSTD_MAGIC {
      raise CorruptData("invalid zstd frame magic number")
    }

    // Frame_Header (RFC 8878 Section 3.1.1.1)
    if pos >= n {
      raise UnexpectedEof
    }
    let fhd = input[pos].to_int()
    pos += 1
    let fcs_flag = (fhd >> 6) & 3
    let single_segment = ((fhd >> 5) & 1) != 0
    if ((fhd >> 3) & 1) != 0 {
      raise CorruptData("zstd frame header reserved bit is set")
    }
    let has_checksum = ((fhd >> 2) & 1) != 0
    let dict_id_flag = fhd & 3

    let mut window_size = 0UL
    if !single_segment {
      if pos >= n {
        raise UnexpectedEof
      }
      let wd = input[pos].to_int()
      pos += 1
      let exponent = wd >> 3
      let mantissa = wd & 7
      let window_log = 10 + exponent
      if window_log > 41 {
        raise SizeLimitExceeded(MAX_DECOMPRESS_SIZE)
      }
      let window_base = 1UL << window_log
      let window_add = (window_base >> 3) * mantissa.to_uint64()
      window_size = window_base + window_add
      if window_size > MAX_DECOMPRESS_SIZE.reinterpret_as_uint().to_uint64() {
        raise SizeLimitExceeded(MAX_DECOMPRESS_SIZE)
      }
    }

    // Dictionary_ID
    let dict_id : UInt32 = match dict_id_flag {
      0 => 0U
      1 => {
        if pos >= n {
          raise UnexpectedEof
        }
        let v = input[pos].to_uint()
        pos += 1
        v
      }
      2 => {
        if pos + 2 > n {
          raise UnexpectedEof
        }
        let v = zstd_read_u16_le(input, pos).reinterpret_as_uint()
        pos += 2
        v
      }
      _ => {
        if pos + 4 > n {
          raise UnexpectedEof
        }
        let v = zstd_read_u32_le(input, pos)
        pos += 4
        v
      }
    }
    if dict_id != 0U {
      raise CorruptData("zstd dictionary frames are not supported")
    }

    // Frame_Content_Size
    let fcs : UInt64? = if fcs_flag == 0 {
      if single_segment {
        if pos >= n {
          raise UnexpectedEof
        }
        let v = input[pos].to_uint64()
        pos += 1
        Some(v)
      } else {
        None
      }
    } else if fcs_flag == 1 {
      if pos + 2 > n {
        raise UnexpectedEof
      }
      let v = zstd_read_u16_le(input, pos).to_uint64() + 256UL
      pos += 2
      Some(v)
    } else if fcs_flag == 2 {
      if pos + 4 > n {
        raise UnexpectedEof
      }
      let v = zstd_read_u32_le(input, pos).to_uint64()
      pos += 4
      Some(v)
    } else {
      if pos + 8 > n {
        raise UnexpectedEof
      }
      let v = zstd_read_u64_le(input, pos)
      pos += 8
      Some(v)
    }

    let max_u64 = MAX_DECOMPRESS_SIZE.reinterpret_as_uint().to_uint64()
    let init_cap = match fcs {
      Some(expected) => {
        if expected > max_u64 {
          raise SizeLimitExceeded(MAX_DECOMPRESS_SIZE)
        }
        if single_segment {
          window_size = expected
        }
        // Cap upfront allocation so a tiny corrupt frame claiming a huge FCS
        // cannot trigger an OOM trap before real bytes are decoded.
        let exp_i = expected.to_int()
        let soft_cap = if n > 131072 {
          1048576
        } else if n * 8 > 65536 {
          n * 8
        } else {
          65536
        }
        if exp_i < soft_cap {
          exp_i
        } else {
          soft_cap
        }
      }
      None => 256
    }

    let frame_out = ZstdOutBuf::new(init_cap)
    let state = ZstdFrameState::new()

    // Data Blocks loop
    let mut last_block = false
    while !last_block {
      if pos + 3 > n {
        raise UnexpectedEof
      }
      let bh = input[pos].to_int() |
        (input[pos + 1].to_int() << 8) |
        (input[pos + 2].to_int() << 16)
      pos += 3
      last_block = (bh & 1) != 0
      let block_type = (bh >> 1) & 3
      let block_size = bh >> 3

      if block_type == 0 {
        // Raw_Block
        if block_size > ZSTD_MAX_BLOCK_SIZE {
          raise CorruptData("zstd raw block exceeds 128 KiB")
        }
        if pos + block_size > n {
          raise UnexpectedEof
        }
        frame_out.append_bytes(input, pos, block_size)
        pos += block_size
      } else if block_type == 1 {
        // RLE_Block
        if block_size > ZSTD_MAX_BLOCK_SIZE {
          raise CorruptData("zstd rle block exceeds 128 KiB")
        }
        if pos >= n {
          raise UnexpectedEof
        }
        let b = input[pos]
        pos += 1
        frame_out.append_repeat(b, block_size)
      } else if block_type == 2 {
        // Compressed_Block
        if block_size > ZSTD_MAX_BLOCK_SIZE {
          raise CorruptData("zstd compressed block size exceeds 128 KiB")
        }
        if pos + block_size > n {
          raise UnexpectedEof
        }
        decode_compressed_block(
          input,
          pos,
          pos + block_size,
          state,
          window_size,
          frame_out,
        )
        pos += block_size
      } else {
        raise CorruptData("zstd reserved block type 3")
      }
    }

    let frame_bytes = frame_out.to_bytes()
    match fcs {
      Some(expected) =>
        if frame_bytes.length().reinterpret_as_uint().to_uint64() != expected {
          raise SizeMismatch(
            expected=expected.to_int(),
            actual=frame_bytes.length(),
          )
        }
      None => ()
    }

    if has_checksum {
      if pos + 4 > n {
        raise UnexpectedEof
      }
      let expected_cksum = zstd_read_u32_le(input, pos)
      pos += 4
      let actual_cksum = (xxhash64(frame_bytes) & 0xFFFFFFFFUL).to_uint()
      if actual_cksum != expected_cksum {
        raise CrcMismatch(expected=expected_cksum, actual=actual_cksum)
      }
    }

    if frame_bytes.length() > MAX_DECOMPRESS_SIZE - total_out_len {
      raise SizeLimitExceeded(MAX_DECOMPRESS_SIZE)
    }
    total_out_len += frame_bytes.length()
    frames.push(frame_bytes)
  }

  if frames.length() == 0 {
    b""
  } else if frames.length() == 1 {
    frames[0]
  } else {
    let buf = @buffer.Buffer(capacity=total_out_len)
    for f in frames {
      buf.write_bytesview(f[:])
    }
    buf.to_bytes()
  }
}

// ============================================================================
// RFC 8878 Zstandard Encoder (Predefined FSE + LZ77 Hash-Chain + xxHash64)
// ============================================================================

///|
/// Inverted FSE encoding table built directly from a decoding `FseTable`.
/// For any `(symbol, next_state)`, provides the unique `(prev_state, nb_bits, bits)`
/// such that decoding `prev_state` with `bits` transitions to `next_state`.
priv struct FseEncTable {
  accuracy_log : Int32
  table_size : Int32
  first_state : FixedArray[Int32]
  prev_state : FixedArray[Int32]
  nb_bits : FixedArray[Int32]
  bits_val : FixedArray[Int32]
}

///|
fn FseEncTable::from_decode(dec : FseTable, num_symbols : Int32) -> FseEncTable {
  let ts = 1 << dec.accuracy_log
  let first_state = FixedArray::make(num_symbols, -1)
  let total = num_symbols * ts
  let prev_state = FixedArray::make(total, 0)
  let nb_bits = FixedArray::make(total, 0)
  let bits_val = FixedArray::make(total, 0)

  for s in 0..<ts {
    let sym = dec.symbol[s]
    if first_state[sym] < 0 {
      first_state[sym] = s
    }
    let nb = dec.nb_bits[s]
    let base = dec.baseline[s]
    let span = 1 << nb
    let row = sym * ts
    for b in 0..<span {
      let next_s = base + b
      prev_state[row + next_s] = s
      nb_bits[row + next_s] = nb
      bits_val[row + next_s] = b
    }
  }
  {
    accuracy_log: dec.accuracy_log,
    table_size: ts,
    first_state,
    prev_state,
    nb_bits,
    bits_val,
  }
}

///|
let zstd_ll_enc_table : FseEncTable = FseEncTable::from_decode(
  zstd_ll_default_table, 36,
)

///|
let zstd_ml_enc_table : FseEncTable = FseEncTable::from_decode(
  zstd_ml_default_table, 53,
)

///|
let zstd_of_enc_table : FseEncTable = FseEncTable::from_decode(
  zstd_of_default_table, 29,
)

///|
/// Forward LSB-first bit writer producing RFC 8878 backward bitstreams when
/// fed in reverse chronological order and finalized with a sentinel `1` bit.
priv struct ZstdBitWriter {
  buf : @buffer.Buffer
  mut bit_buf : UInt64
  mut bit_count : Int32
}

///|
fn ZstdBitWriter::new(capacity : Int32) -> ZstdBitWriter {
  { buf: @buffer.Buffer(capacity~), bit_buf: 0UL, bit_count: 0, }
}

///|
fn ZstdBitWriter::write_bits(
  self : ZstdBitWriter,
  val : UInt32,
  nb : Int32,
) -> Unit {
  if nb == 0 {
    return
  }
  let mask = (1UL << nb) - 1UL
  self.bit_buf = self.bit_buf | ((val.to_uint64() & mask) << self.bit_count)
  self.bit_count += nb
  while self.bit_count >= 8 {
    self.buf.write_byte((self.bit_buf & 0xFFUL).to_int().to_byte())
    self.bit_buf = self.bit_buf >> 8
    self.bit_count -= 8
  }
}

///|
fn ZstdBitWriter::finish_with_sentinel(self : ZstdBitWriter) -> Bytes {
  self.write_bits(1U, 1)
  if self.bit_count > 0 {
    self.buf.write_byte((self.bit_buf & 0xFFUL).to_int().to_byte())
    self.bit_buf = 0UL
    self.bit_count = 0
  }
  self.buf.to_bytes()
}

///|
fn zstd_encode_ll(ll : Int32) -> (Int32, Int32, UInt32) {
  if ll < 16 {
    return (ll, 0, 0U)
  }
  let mut code = 16
  while code < 35 && zstd_ll_base[code + 1] <= ll {
    code += 1
  }
  (code, zstd_ll_extra[code], (ll - zstd_ll_base[code]).reinterpret_as_uint())
}

///|
fn zstd_encode_ml(ml : Int32) -> (Int32, Int32, UInt32) {
  if ml < 35 {
    return (ml - 3, 0, 0U)
  }
  let mut code = 32
  while code < 52 && zstd_ml_base[code + 1] <= ml {
    code += 1
  }
  (code, zstd_ml_extra[code], (ml - zstd_ml_base[code]).reinterpret_as_uint())
}

///|
fn zstd_encode_of(offset_val : UInt32) -> (Int32, UInt32) {
  let code = zstd_highbit32(offset_val)
  let extra = offset_val - (1U << code)
  (code, extra)
}

///|
fn zstd_write_block_header(
  out : @buffer.Buffer,
  is_last : Bool,
  block_type : Int32,
  block_size : Int32,
) -> Unit {
  let last_bit = if is_last { 1 } else { 0 }
  let hdr = last_bit | (block_type << 1) | (block_size << 3)
  out.write_byte((hdr & 0xFF).to_byte())
  out.write_byte(((hdr >> 8) & 0xFF).to_byte())
  out.write_byte(((hdr >> 16) & 0xFF).to_byte())
}

///|
fn zstd_write_raw_or_rle_literals(buf : @buffer.Buffer, lits : Bytes) -> Unit {
  let n = lits.length()
  // Check if all literals are identical (RLE_Literals_Block saves space for n >= 4)
  let mut is_rle = n >= 4
  if is_rle {
    let first = lits[0]
    for i in 1..<n {
      if lits[i] != first {
        is_rle = false
        break
      }
    }
  }
  let lit_type = if is_rle { 1 } else { 0 }
  if n < 32 {
    // 1-byte header (size_format bit 2 = 0)
    buf.write_byte((lit_type | (n << 3)).to_byte())
  } else if n < 4096 {
    // 2-byte header (size_format = 1)
    let hdr = lit_type | (1 << 2) | (n << 4)
    buf.write_byte((hdr & 0xFF).to_byte())
    buf.write_byte(((hdr >> 8) & 0xFF).to_byte())
  } else {
    // 3-byte header (size_format = 3)
    let hdr = lit_type | (3 << 2) | (n << 4)
    buf.write_byte((hdr & 0xFF).to_byte())
    buf.write_byte(((hdr >> 8) & 0xFF).to_byte())
    buf.write_byte(((hdr >> 16) & 0xFF).to_byte())
  }
  if is_rle {
    buf.write_byte(lits[0])
  } else if n > 0 {
    buf.write_bytesview(lits[:])
  }
}

///|
fn zstd_hash4(data : Bytes, pos : Int32) -> Int32 {
  let v = zstd_read_u32_le(data, pos)
  ((v * 2654435761U) >> 18).reinterpret_as_int() // 14-bit hash (16384 buckets)
}

///|
/// Compress a single block using LZ77 hash-chain match finding and predefined FSE
/// sequence encoding. Falls back to RLE_Block or Raw_Block when smaller.
fn zstd_compress_block(
  input : Bytes,
  block_start : Int32,
  block_end : Int32,
  is_last : Bool,
  head : FixedArray[Int32],
  prev : FixedArray[Int32],
  repeat_offsets : FixedArray[Int32],
  out : @buffer.Buffer,
) -> Unit {
  let block_len = block_end - block_start
  if block_len == 0 {
    zstd_write_block_header(out, is_last, 0, 0)
    return
  }

  // Fast check: uniform block -> RLE_Block (4 bytes total for up to 128 KiB!)
  let first_b = input[block_start]
  let mut all_same = block_len >= 4
  if all_same {
    for i in (block_start + 1)..<block_end {
      if input[i] != first_b {
        all_same = false
        break
      }
    }
  }
  if all_same {
    // Update hash chain lightly at block end so next block can still reference
    let tail_start = if block_end - 8 > block_start {
      block_end - 8
    } else {
      block_start
    }
    for p in tail_start..<(block_end - 3) {
      let h = zstd_hash4(input, p)
      prev[p & 131071] = head[h]
      head[h] = p
    }
    zstd_write_block_header(out, is_last, 1, block_len)
    out.write_byte(first_b)
    return
  }

  // Save repeat offsets in case we fall back to Raw_Block
  let rep0_saved = repeat_offsets[0]
  let rep1_saved = repeat_offsets[1]
  let rep2_saved = repeat_offsets[2]
  let rep = [rep0_saved, rep1_saved, rep2_saved]

  let seq_ll : Array[Int32] = []
  let seq_ml : Array[Int32] = []
  let seq_offval : Array[UInt32] = []
  let lit_buf = @buffer.Buffer(capacity=block_len / 2 + 16)

  let max_window = 131072
  let mut anchor = block_start
  let mut ip = block_start
  let limit = block_end - 4

  while ip <= limit {
    let cur = zstd_read_u32_le(input, ip)
    let h = zstd_hash4(input, ip)
    let mut cand = head[h]
    prev[ip & 131071] = cand
    head[h] = ip

    let mut best_len = 0
    let mut best_off = 0

    // Check repeat offsets first for 3+ byte matches (huge win on structured data)
    let ll_cur = ip - anchor
    let rep_cand = if ll_cur > 0 { rep[0] } else { rep[1] }
    if rep_cand > 0 && rep_cand <= ip && ip + 3 <= block_end {
      let rp = ip - rep_cand
      if input[rp] == input[ip] &&
        input[rp + 1] == input[ip + 1] &&
        input[rp + 2] == input[ip + 2] {
        let mut ml = 3
        while ip + ml < block_end && input[rp + ml] == input[ip + ml] {
          ml += 1
        }
        best_len = ml
        best_off = rep_cand
      }
    }

    // Walk hash chain (max depth 12) for 4+ byte matches
    let mut depth = 0
    while cand >= 0 && ip - cand < max_window && depth < 12 {
      if zstd_read_u32_le(input, cand) == cur {
        let mut ml = 4
        while ip + ml < block_end && input[cand + ml] == input[ip + ml] {
          ml += 1
        }
        if ml > best_len + 1 || (best_len == 0 && ml >= 4) {
          best_len = ml
          best_off = ip - cand
          if ml >= 128 {
            break
          }
        }
      }
      let next_cand = prev[cand & 131071]
      if next_cand >= cand {
        break
      }
      cand = next_cand
      depth += 1
    }

    if best_len >= 4 || (best_len >= 3 && best_off == rep_cand) {
      let ll = ip - anchor
      if ll > 0 {
        lit_buf.write_bytesview(input[anchor:ip])
      }
      // Compute RFC 8878 Offset_Value and update repeat offsets
      let offset_val : UInt32 = if ll > 0 {
        if best_off == rep[0] {
          1U
        } else if best_off == rep[1] {
          let tmp = rep[1]
          rep[1] = rep[0]
          rep[0] = tmp
          2U
        } else if best_off == rep[2] {
          let tmp = rep[2]
          rep[2] = rep[1]
          rep[1] = rep[0]
          rep[0] = tmp
          3U
        } else {
          rep[2] = rep[1]
          rep[1] = rep[0]
          rep[0] = best_off
          (best_off + 3).reinterpret_as_uint()
        }
      } else if best_off == rep[1] {
        let tmp = rep[1]
        rep[1] = rep[0]
        rep[0] = tmp
        1U
      } else if best_off == rep[2] {
        let tmp = rep[2]
        rep[2] = rep[1]
        rep[1] = rep[0]
        rep[0] = tmp
        2U
      } else if best_off == rep[0] - 1 && best_off > 0 {
        rep[2] = rep[1]
        rep[1] = rep[0]
        rep[0] = best_off
        3U
      } else {
        rep[2] = rep[1]
        rep[1] = rep[0]
        rep[0] = best_off
        (best_off + 3).reinterpret_as_uint()
      }

      seq_ll.push(ll)
      seq_ml.push(best_len)
      seq_offval.push(offset_val)

      // Insert skipped positions into hash chain (capped at 16 for speed)
      let insert_end = if best_len < 16 { best_len } else { 16 }
      for step in 1..<insert_end {
        let p = ip + step
        if p <= limit {
          let hp = zstd_hash4(input, p)
          prev[p & 131071] = head[hp]
          head[hp] = p
        }
      }

      ip += best_len
      anchor = ip
    } else {
      ip += 1
    }
  }

  let num_seq = seq_ll.length()
  if num_seq == 0 {
    // Incompressible block -> emit Raw_Block
    zstd_write_block_header(out, is_last, 0, block_len)
    out.write_bytesview(input[block_start:block_end])
    return
  }

  // Trailing literals
  if anchor < block_end {
    lit_buf.write_bytesview(input[anchor:block_end])
  }
  let lit_bytes = lit_buf.to_bytes()

  // Assemble compressed block payload
  let blk = @buffer.Buffer(capacity=lit_bytes.length() + num_seq * 4 + 32)
  zstd_write_raw_or_rle_literals(blk, lit_bytes)

  // Number_of_Sequences header
  if num_seq < 128 {
    blk.write_byte(num_seq.to_byte())
  } else if num_seq < 0x7F00 {
    blk.write_byte(((num_seq >> 8) + 128).to_byte())
    blk.write_byte((num_seq & 0xFF).to_byte())
  } else {
    blk.write_byte(b'\xFF')
    let adj = num_seq - 0x7F00
    blk.write_byte((adj & 0xFF).to_byte())
    blk.write_byte(((adj >> 8) & 0xFF).to_byte())
  }

  // Symbol_Compression_Modes = 0x00 (LL=Predefined, OF=Predefined, ML=Predefined)
  blk.write_byte(b'\x00')

  // Encode sequences backward into ZstdBitWriter
  let bw = ZstdBitWriter::new(num_seq * 4 + 16)
  let last = num_seq - 1
  let (ll_c_last, ll_eb_last, ll_ev_last) = zstd_encode_ll(seq_ll[last])
  let (ml_c_last, ml_eb_last, ml_ev_last) = zstd_encode_ml(seq_ml[last])
  let (of_c_last, of_ev_last) = zstd_encode_of(seq_offval[last])

  let mut ll_state = zstd_ll_enc_table.first_state[ll_c_last]
  let mut of_state = zstd_of_enc_table.first_state[of_c_last]
  let mut ml_state = zstd_ml_enc_table.first_state[ml_c_last]

  // Write extra bits for last sequence in reverse of decoder order (LL -> ML -> OF)
  bw.write_bits(ll_ev_last, ll_eb_last)
  bw.write_bits(ml_ev_last, ml_eb_last)
  bw.write_bits(of_ev_last, of_c_last)

  let ll_ts = zstd_ll_enc_table.table_size
  let ml_ts = zstd_ml_enc_table.table_size
  let of_ts = zstd_of_enc_table.table_size

  let mut i = last - 1
  while i >= 0 {
    let (ll_c, ll_eb, ll_ev) = zstd_encode_ll(seq_ll[i])
    let (ml_c, ml_eb, ml_ev) = zstd_encode_ml(seq_ml[i])
    let (of_c, of_ev) = zstd_encode_of(seq_offval[i])

    let of_idx = of_c * of_ts + of_state
    let of_bits = zstd_of_enc_table.bits_val[of_idx].reinterpret_as_uint()
    let of_nb = zstd_of_enc_table.nb_bits[of_idx]
    of_state = zstd_of_enc_table.prev_state[of_idx]

    let ml_idx = ml_c * ml_ts + ml_state
    let ml_bits = zstd_ml_enc_table.bits_val[ml_idx].reinterpret_as_uint()
    let ml_nb = zstd_ml_enc_table.nb_bits[ml_idx]
    ml_state = zstd_ml_enc_table.prev_state[ml_idx]

    let ll_idx = ll_c * ll_ts + ll_state
    let ll_bits = zstd_ll_enc_table.bits_val[ll_idx].reinterpret_as_uint()
    let ll_nb = zstd_ll_enc_table.nb_bits[ll_idx]
    ll_state = zstd_ll_enc_table.prev_state[ll_idx]

    // Reverse of decoder state-update order (LL -> ML -> OF becomes OF -> ML -> LL)
    bw.write_bits(of_bits, of_nb)
    bw.write_bits(ml_bits, ml_nb)
    bw.write_bits(ll_bits, ll_nb)

    // Reverse of decoder extra-bits order (OF -> ML -> LL becomes LL -> ML -> OF)
    bw.write_bits(ll_ev, ll_eb)
    bw.write_bits(ml_ev, ml_eb)
    bw.write_bits(of_ev, of_c)
    i -= 1
  }

  // Flush initial decoder states in reverse of decoder init order (LL -> OF -> ML becomes ML -> OF -> LL)
  bw.write_bits(ml_state.reinterpret_as_uint(), zstd_ml_enc_table.accuracy_log)
  bw.write_bits(of_state.reinterpret_as_uint(), zstd_of_enc_table.accuracy_log)
  bw.write_bits(ll_state.reinterpret_as_uint(), zstd_ll_enc_table.accuracy_log)

  let seq_stream = bw.finish_with_sentinel()
  blk.write_bytesview(seq_stream[:])
  let comp_payload = blk.to_bytes()

  if comp_payload.length() >= block_len {
    // Compressed block didn't shrink -> emit Raw_Block and keep saved repeat offsets
    zstd_write_block_header(out, is_last, 0, block_len)
    out.write_bytesview(input[block_start:block_end])
  } else {
    // Commit updated repeat offsets and emit Compressed_Block
    repeat_offsets[0] = rep[0]
    repeat_offsets[1] = rep[1]
    repeat_offsets[2] = rep[2]
    zstd_write_block_header(out, is_last, 2, comp_payload.length())
    out.write_bytesview(comp_payload[:])
  }
}

///|
/// Compress raw bytes into an RFC 8878 compliant Zstandard frame with
/// Frame_Content_Size, LZ77 + predefined FSE compressed blocks (or RLE/Raw
/// when smaller), and 32-bit xxHash64 Content_Checksum.
pub fn zstd_compress(input : Bytes) -> Bytes {
  let n = input.length()
  let out = @buffer.Buffer(capacity=if n < 64 { 64 } else { n / 2 + 32 })

  // 1. Magic Number
  out.write_uint_le(ZSTD_MAGIC)

  // 2. Frame_Header (Single_Segment = 1, Content_Checksum = 1)
  if n <= 255 {
    // fcs_flag = 0 (1-byte FCS), single_segment = 1, checksum = 1 -> 0x24
    out.write_byte(b'\x24')
    out.write_byte(n.to_byte())
  } else if n <= 65791 {
    // fcs_flag = 1 (2-byte FCS + 256), single_segment = 1, checksum = 1 -> 0x64
    out.write_byte(b'\x64')
    let adj = n - 256
    out.write_byte((adj & 0xFF).to_byte())
    out.write_byte(((adj >> 8) & 0xFF).to_byte())
  } else {
    // fcs_flag = 2 (4-byte FCS), single_segment = 1, checksum = 1 -> 0xA4
    out.write_byte(b'\xA4')
    out.write_uint_le(n.reinterpret_as_uint())
  }

  // 3. Data Blocks (max 128 KiB per block)
  if n == 0 {
    zstd_write_block_header(out, true, 0, 0)
  } else {
    let head = FixedArray::make(16384, -1)
    let prev = FixedArray::make(131072, -1)
    let repeat_offsets : FixedArray[Int32] = [1, 4, 8]
    let mut pos = 0
    while pos < n {
      let block_end = if pos + ZSTD_MAX_BLOCK_SIZE < n {
        pos + ZSTD_MAX_BLOCK_SIZE
      } else {
        n
      }
      let is_last = block_end == n
      zstd_compress_block(
        input, pos, block_end, is_last, head, prev, repeat_offsets, out,
      )
      pos = block_end
    }
  }

  // 4. Content_Checksum (low 32 bits of xxHash64(input, seed=0))
  let cksum = (xxhash64(input) & 0xFFFFFFFFUL).to_uint()
  out.write_uint_le(cksum)
  out.to_bytes()
}
