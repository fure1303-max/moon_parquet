///|
const DELTA_BLOCK_SIZE : Int32 = 128

///|
const DELTA_MINIBLOCKS_PER_BLOCK : Int32 = 4

///|
const DELTA_VALUES_PER_MINIBLOCK : Int32 = 32

///|
/// Return the minimum bit width needed to store unsigned 32-bit value `v`.
fn bit_width_u32(v : UInt32) -> Int32 {
  let mut x = v
  let mut bits = 0
  while x != 0U {
    bits += 1
    x = x >> 1
  }
  bits
}

///|
/// Return the minimum bit width needed to store unsigned 64-bit value `v`.
fn bit_width_u64(v : UInt64) -> Int32 {
  let mut x = v
  let mut bits = 0
  while x != 0UL {
    bits += 1
    x = x >> 1
  }
  bits
}

///|
/// Bit-pack `total_slots` unsigned 32-bit values (`values[start..end)` padded
/// with zeros to `total_slots`) LSB-first at `bit_width` (`1..=32`) bits each.
fn pack_miniblock_u32(
  buf : @buffer.Buffer,
  values : Array[UInt32],
  start : Int32,
  end : Int32,
  total_slots : Int32,
  bit_width : Int32,
) -> Unit {
  if bit_width <= 0 {
    return
  }
  let count = end - start
  let mut cur_byte = 0U
  let mut bit_in_byte = 0
  for i in 0..<total_slots {
    let mut rem = if i < count { values[start + i] } else { 0U }
    let mut bits_left = bit_width
    while bits_left > 0 {
      let space = 8 - bit_in_byte
      let put = if space < bits_left { space } else { bits_left }
      let chunk_mask = (1U << put) - 1U
      let chunk = rem & chunk_mask
      cur_byte = cur_byte | (chunk << bit_in_byte)
      rem = rem >> put
      bits_left -= put
      bit_in_byte += put
      if bit_in_byte == 8 {
        buf.write_byte(cur_byte.to_byte())
        cur_byte = 0U
        bit_in_byte = 0
      }
    }
  }
  if bit_in_byte > 0 {
    buf.write_byte(cur_byte.to_byte())
  }
}

///|
/// Bit-pack `total_slots` unsigned 64-bit values (`values[start..end)` padded
/// with zeros to `total_slots`) LSB-first at `bit_width` (`1..=64`) bits each.
fn pack_miniblock_u64(
  buf : @buffer.Buffer,
  values : Array[UInt64],
  start : Int32,
  end : Int32,
  total_slots : Int32,
  bit_width : Int32,
) -> Unit {
  if bit_width <= 0 {
    return
  }
  let count = end - start
  let mut cur_byte = 0U
  let mut bit_in_byte = 0
  for i in 0..<total_slots {
    let mut rem = if i < count { values[start + i] } else { 0UL }
    let mut bits_left = bit_width
    while bits_left > 0 {
      let space = 8 - bit_in_byte
      let put = if space < bits_left { space } else { bits_left }
      let chunk_mask = (1UL << put) - 1UL
      let chunk = (rem & chunk_mask).to_uint()
      cur_byte = cur_byte | (chunk << bit_in_byte)
      rem = rem >> put
      bits_left -= put
      bit_in_byte += put
      if bit_in_byte == 8 {
        buf.write_byte(cur_byte.to_byte())
        cur_byte = 0U
        bit_in_byte = 0
      }
    }
  }
  if bit_in_byte > 0 {
    buf.write_byte(cur_byte.to_byte())
  }
}

///|
/// Unpack `take` unsigned 32-bit values packed LSB-first at `bit_width` (`1..=32`)
/// starting at `data[pos]`.
fn unpack_miniblock_u32(
  data : Bytes,
  pos : Int32,
  take : Int32,
  bit_width : Int32,
) -> Array[UInt32] {
  let out : Array[UInt32] = Array(capacity=take)
  let mut byte_pos = pos
  let mut bit_in_byte = 0
  for _ in 0..<take {
    let mut val = 0U
    let mut bits_read = 0
    while bits_read < bit_width {
      let cur_byte = data[byte_pos].to_uint()
      let avail = 8 - bit_in_byte
      let need = bit_width - bits_read
      let step = if avail < need { avail } else { need }
      let step_mask = (1U << step) - 1U
      let chunk = (cur_byte >> bit_in_byte) & step_mask
      val = val | (chunk << bits_read)
      bits_read += step
      bit_in_byte += step
      if bit_in_byte == 8 {
        bit_in_byte = 0
        byte_pos += 1
      }
    }
    out.push(val)
  }
  out
}

///|
/// Unpack `take` unsigned 64-bit values packed LSB-first at `bit_width` (`1..=64`)
/// starting at `data[pos]`.
fn unpack_miniblock_u64(
  data : Bytes,
  pos : Int32,
  take : Int32,
  bit_width : Int32,
) -> Array[UInt64] {
  let out : Array[UInt64] = Array(capacity=take)
  let mut byte_pos = pos
  let mut bit_in_byte = 0
  for _ in 0..<take {
    let mut val = 0UL
    let mut bits_read = 0
    while bits_read < bit_width {
      let cur_byte = data[byte_pos].to_uint64()
      let avail = 8 - bit_in_byte
      let need = bit_width - bits_read
      let step = if avail < need { avail } else { need }
      let step_mask = (1UL << step) - 1UL
      let chunk = (cur_byte >> bit_in_byte) & step_mask
      val = val | (chunk << bits_read)
      bits_read += step
      bit_in_byte += step
      if bit_in_byte == 8 {
        bit_in_byte = 0
        byte_pos += 1
      }
    }
    out.push(val)
  }
  out
}

///|
/// Encode 32-bit signed integers using Apache Parquet `DELTA_BINARY_PACKED`.
///
/// Uses modular 32-bit wrapping arithmetic so extreme `Int` values never overflow.
pub fn encode_delta_binary_packed_int32(values : Array[Int32]) -> Bytes {
  let n = values.length()
  let buf = @buffer.Buffer()
  // Header: block_size, miniblocks_per_block, total_value_count, first_value
  write_uleb128_u32(buf, DELTA_BLOCK_SIZE.reinterpret_as_uint())
  write_uleb128_u32(buf, DELTA_MINIBLOCKS_PER_BLOCK.reinterpret_as_uint())
  write_uleb128_u32(buf, n.reinterpret_as_uint())
  if n == 0 {
    write_uleb128_u32(buf, 0U)
    return buf.to_bytes()
  }
  write_uleb128_u32(buf, zigzag_enc_i32(values[0]))
  if n == 1 {
    return buf.to_bytes()
  }
  let mut idx = 1
  while idx < n {
    let block_count = if n - idx < DELTA_BLOCK_SIZE {
      n - idx
    } else {
      DELTA_BLOCK_SIZE
    }
    let deltas : Array[Int32] = Array(capacity=block_count)
    let first_delta = (values[idx].reinterpret_as_uint() -
    values[idx - 1].reinterpret_as_uint()).reinterpret_as_int()
    let mut min_delta = first_delta
    deltas.push(first_delta)
    for j in 1..<block_count {
      let cur = idx + j
      let d = (values[cur].reinterpret_as_uint() -
      values[cur - 1].reinterpret_as_uint()).reinterpret_as_int()
      deltas.push(d)
      if d < min_delta {
        min_delta = d
      }
    }
    idx += block_count
    // Subtract min_delta using modular unsigned arithmetic
    let min_u = min_delta.reinterpret_as_uint()
    let adj : Array[UInt32] = Array(capacity=block_count)
    for d in deltas {
      adj.push(d.reinterpret_as_uint() - min_u)
    }
    // Compute bit_width per miniblock
    let bit_widths = FixedArray::make(DELTA_MINIBLOCKS_PER_BLOCK, 0)
    for m in 0..<DELTA_MINIBLOCKS_PER_BLOCK {
      let mb_start = m * DELTA_VALUES_PER_MINIBLOCK
      if mb_start >= block_count {
        bit_widths[m] = 0
      } else {
        let mb_end = if mb_start + DELTA_VALUES_PER_MINIBLOCK < block_count {
          mb_start + DELTA_VALUES_PER_MINIBLOCK
        } else {
          block_count
        }
        let mut max_adj = 0U
        for k in mb_start..<mb_end {
          if adj[k] > max_adj {
            max_adj = adj[k]
          }
        }
        bit_widths[m] = bit_width_u32(max_adj)
      }
    }
    // Emit block: min_delta (ZigZag), miniblock bit_widths, non-empty miniblocks
    write_uleb128_u32(buf, zigzag_enc_i32(min_delta))
    for m in 0..<DELTA_MINIBLOCKS_PER_BLOCK {
      buf.write_byte(bit_widths[m].to_byte())
    }
    for m in 0..<DELTA_MINIBLOCKS_PER_BLOCK {
      let mb_start = m * DELTA_VALUES_PER_MINIBLOCK
      if mb_start >= block_count {
        break
      }
      let mb_end = if mb_start + DELTA_VALUES_PER_MINIBLOCK < block_count {
        mb_start + DELTA_VALUES_PER_MINIBLOCK
      } else {
        block_count
      }
      pack_miniblock_u32(
        buf,
        adj,
        mb_start,
        mb_end,
        DELTA_VALUES_PER_MINIBLOCK,
        bit_widths[m],
      )
    }
  }
  buf.to_bytes()
}

///|
/// Decode 32-bit signed integers from Apache Parquet `DELTA_BINARY_PACKED`,
/// returning `(values, bytes_consumed)`.
pub fn decode_delta_binary_packed_int32_with_consumed(
  data : Bytes,
  offset~ : Int32 = 0,
  len? : Int32,
) -> (Array[Int32], Int32) raise EncodingError {
  let (start, end) = resolve_slice(data, offset, len)
  let (block_size_u, p1) = read_uleb128_u32(data, start, end)
  let (miniblocks_u, p2) = read_uleb128_u32(data, p1, end)
  let (total_count_u, p3) = read_uleb128_u32(data, p2, end)
  let (first_val_u, p4) = read_uleb128_u64(data, p3, end)
  let block_size = block_size_u.reinterpret_as_int()
  let miniblocks = miniblocks_u.reinterpret_as_int()
  let total_count = total_count_u.reinterpret_as_int()
  if block_size <= 0 || miniblocks <= 0 || block_size % miniblocks != 0 {
    raise InvalidData("invalid DELTA_BINARY_PACKED block geometry")
  }
  if total_count < 0 {
    raise InvalidData("negative total_value_count in DELTA_BINARY_PACKED")
  }
  let values_per_mb = block_size / miniblocks
  let mut pos = p4
  if total_count == 0 {
    return ([], pos - start)
  }
  let first_val = zigzag_dec_i64(first_val_u).to_int()
  let out : Array[Int32] = Array(capacity=total_count)
  out.push(first_val)
  if total_count == 1 {
    return (out, pos - start)
  }
  let mut prev = first_val.reinterpret_as_uint()
  while out.length() < total_count {
    let (min_delta_u, next_pos) = read_uleb128_u64(data, pos, end)
    pos = next_pos
    let min_delta = zigzag_dec_i64(min_delta_u).to_int().reinterpret_as_uint()
    if pos.to_int64() + miniblocks.to_int64() > end.to_int64() {
      raise UnexpectedEof
    }
    let bw_pos = pos
    pos += miniblocks
    for m in 0..<miniblocks {
      if out.length() >= total_count {
        break
      }
      let bw = data[bw_pos + m].to_int()
      if bw < 0 || bw > 32 {
        raise InvalidBitWidth(bw)
      }
      let rem = total_count - out.length()
      let take = if values_per_mb < rem { values_per_mb } else { rem }
      if bw == 0 {
        for _ in 0..<take {
          prev = prev + min_delta
          out.push(prev.reinterpret_as_int())
        }
      } else {
        let mb_bytes_i64 = (values_per_mb.to_int64() * bw.to_int64() + 7L) / 8L
        if pos.to_int64() + mb_bytes_i64 > end.to_int64() {
          raise UnexpectedEof
        }
        let adjs = unpack_miniblock_u32(data, pos, take, bw)
        pos += mb_bytes_i64.to_int()
        for adj in adjs {
          prev = prev + min_delta + adj
          out.push(prev.reinterpret_as_int())
        }
      }
    }
  }
  (out, pos - start)
}

///|
/// Decode 32-bit signed integers from Apache Parquet `DELTA_BINARY_PACKED`.
///
/// If `count` is provided, verifies that the decoded length matches `count`.
pub fn decode_delta_binary_packed_int32(
  data : Bytes,
  count? : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Int32] raise EncodingError {
  let (values, _) = decode_delta_binary_packed_int32_with_consumed(
    data,
    offset~,
    len?,
  )
  match count {
    Some(expected) =>
      if values.length() != expected {
        raise LengthMismatch(expected~, actual=values.length())
      }
    None => ()
  }
  values
}

///|
/// Encode 64-bit signed integers using Apache Parquet `DELTA_BINARY_PACKED`.
///
/// Uses modular 64-bit wrapping arithmetic so extreme `Int64` values never overflow.
pub fn encode_delta_binary_packed_int64(values : Array[Int64]) -> Bytes {
  let n = values.length()
  let buf = @buffer.Buffer()
  write_uleb128_u32(buf, DELTA_BLOCK_SIZE.reinterpret_as_uint())
  write_uleb128_u32(buf, DELTA_MINIBLOCKS_PER_BLOCK.reinterpret_as_uint())
  write_uleb128_u32(buf, n.reinterpret_as_uint())
  if n == 0 {
    write_uleb128_u64(buf, 0UL)
    return buf.to_bytes()
  }
  write_uleb128_u64(buf, zigzag_enc_i64(values[0]))
  if n == 1 {
    return buf.to_bytes()
  }
  let mut idx = 1
  while idx < n {
    let block_count = if n - idx < DELTA_BLOCK_SIZE {
      n - idx
    } else {
      DELTA_BLOCK_SIZE
    }
    let deltas : Array[Int64] = Array(capacity=block_count)
    let first_delta = (values[idx].reinterpret_as_uint64() -
    values[idx - 1].reinterpret_as_uint64()).reinterpret_as_int64()
    let mut min_delta = first_delta
    deltas.push(first_delta)
    for j in 1..<block_count {
      let cur = idx + j
      let d = (values[cur].reinterpret_as_uint64() -
      values[cur - 1].reinterpret_as_uint64()).reinterpret_as_int64()
      deltas.push(d)
      if d < min_delta {
        min_delta = d
      }
    }
    idx += block_count
    let min_u = min_delta.reinterpret_as_uint64()
    let adj : Array[UInt64] = Array(capacity=block_count)
    for d in deltas {
      adj.push(d.reinterpret_as_uint64() - min_u)
    }
    let bit_widths = FixedArray::make(DELTA_MINIBLOCKS_PER_BLOCK, 0)
    for m in 0..<DELTA_MINIBLOCKS_PER_BLOCK {
      let mb_start = m * DELTA_VALUES_PER_MINIBLOCK
      if mb_start >= block_count {
        bit_widths[m] = 0
      } else {
        let mb_end = if mb_start + DELTA_VALUES_PER_MINIBLOCK < block_count {
          mb_start + DELTA_VALUES_PER_MINIBLOCK
        } else {
          block_count
        }
        let mut max_adj = 0UL
        for k in mb_start..<mb_end {
          if adj[k] > max_adj {
            max_adj = adj[k]
          }
        }
        bit_widths[m] = bit_width_u64(max_adj)
      }
    }
    write_uleb128_u64(buf, zigzag_enc_i64(min_delta))
    for m in 0..<DELTA_MINIBLOCKS_PER_BLOCK {
      buf.write_byte(bit_widths[m].to_byte())
    }
    for m in 0..<DELTA_MINIBLOCKS_PER_BLOCK {
      let mb_start = m * DELTA_VALUES_PER_MINIBLOCK
      if mb_start >= block_count {
        break
      }
      let mb_end = if mb_start + DELTA_VALUES_PER_MINIBLOCK < block_count {
        mb_start + DELTA_VALUES_PER_MINIBLOCK
      } else {
        block_count
      }
      pack_miniblock_u64(
        buf,
        adj,
        mb_start,
        mb_end,
        DELTA_VALUES_PER_MINIBLOCK,
        bit_widths[m],
      )
    }
  }
  buf.to_bytes()
}

///|
/// Decode 64-bit signed integers from Apache Parquet `DELTA_BINARY_PACKED`,
/// returning `(values, bytes_consumed)`.
pub fn decode_delta_binary_packed_int64_with_consumed(
  data : Bytes,
  offset~ : Int32 = 0,
  len? : Int32,
) -> (Array[Int64], Int32) raise EncodingError {
  let (start, end) = resolve_slice(data, offset, len)
  let (block_size_u, p1) = read_uleb128_u32(data, start, end)
  let (miniblocks_u, p2) = read_uleb128_u32(data, p1, end)
  let (total_count_u, p3) = read_uleb128_u32(data, p2, end)
  let (first_val_u, p4) = read_uleb128_u64(data, p3, end)
  let block_size = block_size_u.reinterpret_as_int()
  let miniblocks = miniblocks_u.reinterpret_as_int()
  let total_count = total_count_u.reinterpret_as_int()
  if block_size <= 0 || miniblocks <= 0 || block_size % miniblocks != 0 {
    raise InvalidData("invalid DELTA_BINARY_PACKED block geometry")
  }
  if total_count < 0 {
    raise InvalidData("negative total_value_count in DELTA_BINARY_PACKED")
  }
  let values_per_mb = block_size / miniblocks
  let mut pos = p4
  if total_count == 0 {
    return ([], pos - start)
  }
  let first_val = zigzag_dec_i64(first_val_u)
  let out : Array[Int64] = Array(capacity=total_count)
  out.push(first_val)
  if total_count == 1 {
    return (out, pos - start)
  }
  let mut prev = first_val.reinterpret_as_uint64()
  while out.length() < total_count {
    let (min_delta_u, next_pos) = read_uleb128_u64(data, pos, end)
    pos = next_pos
    let min_delta = zigzag_dec_i64(min_delta_u).reinterpret_as_uint64()
    if pos.to_int64() + miniblocks.to_int64() > end.to_int64() {
      raise UnexpectedEof
    }
    let bw_pos = pos
    pos += miniblocks
    for m in 0..<miniblocks {
      if out.length() >= total_count {
        break
      }
      let bw = data[bw_pos + m].to_int()
      if bw < 0 || bw > 64 {
        raise InvalidBitWidth(bw)
      }
      let rem = total_count - out.length()
      let take = if values_per_mb < rem { values_per_mb } else { rem }
      if bw == 0 {
        for _ in 0..<take {
          prev = prev + min_delta
          out.push(prev.reinterpret_as_int64())
        }
      } else {
        let mb_bytes_i64 = (values_per_mb.to_int64() * bw.to_int64() + 7L) / 8L
        if pos.to_int64() + mb_bytes_i64 > end.to_int64() {
          raise UnexpectedEof
        }
        let adjs = unpack_miniblock_u64(data, pos, take, bw)
        pos += mb_bytes_i64.to_int()
        for adj in adjs {
          prev = prev + min_delta + adj
          out.push(prev.reinterpret_as_int64())
        }
      }
    }
  }
  (out, pos - start)
}

///|
/// Decode 64-bit signed integers from Apache Parquet `DELTA_BINARY_PACKED`.
///
/// If `count` is provided, verifies that the decoded length matches `count`.
pub fn decode_delta_binary_packed_int64(
  data : Bytes,
  count? : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Int64] raise EncodingError {
  let (values, _) = decode_delta_binary_packed_int64_with_consumed(
    data,
    offset~,
    len?,
  )
  match count {
    Some(expected) =>
      if values.length() != expected {
        raise LengthMismatch(expected~, actual=values.length())
      }
    None => ()
  }
  values
}

///|
/// Encode `BYTE_ARRAY` values using Apache Parquet `DELTA_LENGTH_BYTE_ARRAY`
/// (`DELTA_BINARY_PACKED` Int32 lengths followed by concatenated payloads).
pub fn encode_delta_length_byte_array(values : Array[Bytes]) -> Bytes {
  let lengths : Array[Int32] = Array(capacity=values.length())
  let mut total_bytes = 0
  for v in values {
    lengths.push(v.length())
    total_bytes += v.length()
  }
  let enc_lens = encode_delta_binary_packed_int32(lengths)
  let buf = @buffer.Buffer(capacity=enc_lens.length() + total_bytes)
  buf.write_bytesview(enc_lens[:])
  for v in values {
    buf.write_bytesview(v[:])
  }
  buf.to_bytes()
}

///|
/// Decode `BYTE_ARRAY` values from Apache Parquet `DELTA_LENGTH_BYTE_ARRAY`,
/// returning `(values, bytes_consumed)`.
pub fn decode_delta_length_byte_array_with_consumed(
  data : Bytes,
  offset~ : Int32 = 0,
  len? : Int32,
) -> (Array[Bytes], Int32) raise EncodingError {
  let (start, end) = resolve_slice(data, offset, len)
  let (lengths, consumed_lens) = decode_delta_binary_packed_int32_with_consumed(
    data,
    offset=start,
    len=end - start,
  )
  let mut pos = start + consumed_lens
  let out : Array[Bytes] = Array(capacity=lengths.length())
  for l in lengths {
    if l < 0 {
      raise InvalidData("negative length in DELTA_LENGTH_BYTE_ARRAY")
    }
    if pos.to_int64() + l.to_int64() > end.to_int64() {
      raise UnexpectedEof
    }
    out.push(copy_bytes_range(data, pos, l))
    pos += l
  }
  (out, pos - start)
}

///|
/// Decode `BYTE_ARRAY` values from Apache Parquet `DELTA_LENGTH_BYTE_ARRAY`.
///
/// If `count` is provided, verifies that the decoded length matches `count`.
pub fn decode_delta_length_byte_array(
  data : Bytes,
  count? : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Bytes] raise EncodingError {
  let (values, _) = decode_delta_length_byte_array_with_consumed(
    data,
    offset~,
    len?,
  )
  match count {
    Some(expected) =>
      if values.length() != expected {
        raise LengthMismatch(expected~, actual=values.length())
      }
    None => ()
  }
  values
}

///|
/// Encode `BYTE_ARRAY` values using Apache Parquet `DELTA_BYTE_ARRAY`
/// (`DELTA_BINARY_PACKED` prefix lengths + `DELTA_LENGTH_BYTE_ARRAY` suffixes).
pub fn encode_delta_byte_array(values : Array[Bytes]) -> Bytes {
  let n = values.length()
  let prefix_lens : Array[Int32] = Array(capacity=n)
  let suffixes : Array[Bytes] = Array(capacity=n)
  let mut prev = b""
  for v in values {
    let min_len = if prev.length() < v.length() {
      prev.length()
    } else {
      v.length()
    }
    let mut plen = 0
    while plen < min_len && prev[plen] == v[plen] {
      plen += 1
    }
    prefix_lens.push(plen)
    suffixes.push(copy_bytes_range(v, plen, v.length() - plen))
    prev = v
  }
  let enc_prefixes = encode_delta_binary_packed_int32(prefix_lens)
  let enc_suffixes = encode_delta_length_byte_array(suffixes)
  let buf = @buffer.Buffer(
    capacity=enc_prefixes.length() + enc_suffixes.length(),
  )
  buf.write_bytesview(enc_prefixes[:])
  buf.write_bytesview(enc_suffixes[:])
  buf.to_bytes()
}

///|
/// Decode `BYTE_ARRAY` values from Apache Parquet `DELTA_BYTE_ARRAY`.
///
/// If `count` is provided, verifies that the decoded length matches `count`.
pub fn decode_delta_byte_array(
  data : Bytes,
  count? : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Bytes] raise EncodingError {
  let (start, end) = resolve_slice(data, offset, len)
  let (prefix_lens, consumed_p) = decode_delta_binary_packed_int32_with_consumed(
    data,
    offset=start,
    len=end - start,
  )
  let (suffixes, _) = decode_delta_length_byte_array_with_consumed(
    data,
    offset=start + consumed_p,
    len=end - start - consumed_p,
  )
  if prefix_lens.length() != suffixes.length() {
    raise LengthMismatch(
      expected=prefix_lens.length(),
      actual=suffixes.length(),
    )
  }
  match count {
    Some(expected) =>
      if prefix_lens.length() != expected {
        raise LengthMismatch(expected~, actual=prefix_lens.length())
      }
    None => ()
  }
  let n = prefix_lens.length()
  let out : Array[Bytes] = Array(capacity=n)
  let mut prev = b""
  for i in 0..<n {
    let plen = prefix_lens[i]
    let suf = suffixes[i]
    if plen < 0 || plen > prev.length() {
      raise InvalidData("invalid prefix length in DELTA_BYTE_ARRAY")
    }
    if plen == 0 {
      out.push(suf)
      prev = suf
    } else if suf.length() == 0 {
      let item = copy_bytes_range(prev, 0, plen)
      out.push(item)
      prev = item
    } else {
      let total = plen + suf.length()
      let arr = FixedArray::make(total, b'\x00')
      for j in 0..<plen {
        arr[j] = prev[j]
      }
      for j in 0..<suf.length() {
        arr[plen + j] = suf[j]
      }
      let item = Bytes::from_array(arr[:])
      out.push(item)
      prev = item
    }
  }
  out
}
