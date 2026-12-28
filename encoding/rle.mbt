///|
/// Return the minimum bit width needed to represent unsigned values in `0..=max_val`.
///
/// Returns `0` for `max_val <= 0`, `1` for `max_val == 1`, `2` for `2..=3`, etc.
pub fn bit_width_for_max(max_val : Int32) -> Int32 {
  if max_val <= 0 {
    return 0
  }
  let mut v = max_val.reinterpret_as_uint()
  let mut bits = 0
  while v != 0U {
    bits += 1
    v = v >> 1
  }
  bits
}

///|
/// Return a 32-bit bitmask with the lowest `bit_width` bits set (`0..=32`).
fn mask_u32(bit_width : Int32) -> UInt32 {
  if bit_width <= 0 {
    0U
  } else if bit_width >= 32 {
    0xFFFF_FFFFU
  } else {
    (1U << bit_width) - 1U
  }
}

///|
/// Write a single RLE run of `run_len` copies of `val` at `bit_width` bits.
fn write_rle_run(
  buf : @buffer.Buffer,
  val : UInt32,
  run_len : Int32,
  bit_width : Int32,
) -> Unit {
  write_uleb128_u32(buf, run_len.reinterpret_as_uint() << 1)
  let byte_width = (bit_width + 7) / 8
  let masked = val & mask_u32(bit_width)
  for b in 0..<byte_width {
    buf.write_byte(((masked >> (b * 8)) & 0xFFU).to_byte())
  }
}

///|
/// Write a bit-packed run of values in `values[start..end)` (padded with 0s to
/// a multiple of 8 values) in LSB-first order at `bit_width` bits per value.
fn write_bit_packed_run(
  buf : @buffer.Buffer,
  values : Array[Int32],
  start : Int32,
  end : Int32,
  bit_width : Int32,
) -> Unit {
  let count = end - start
  if count <= 0 {
    return
  }
  let num_groups = (count + 7) / 8
  let padded = num_groups * 8
  write_uleb128_u32(buf, (num_groups.reinterpret_as_uint() << 1) | 1U)
  let m = mask_u32(bit_width)
  let mut cur_byte = 0U
  let mut bit_in_byte = 0
  for i in 0..<padded {
    let mut rem = if i < count {
      values[start + i].reinterpret_as_uint() & m
    } else {
      0U
    }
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
/// Encode `values` using Apache Parquet's Hybrid RLE / Bit-Packing format
/// without a 4-byte length prefix or 1-byte bit-width header.
///
/// For `bit_width <= 0` or empty `values`, returns empty `Bytes`.
pub fn encode_rle_hybrid(values : Array[Int32], bit_width : Int32) -> Bytes {
  let n = values.length()
  if n == 0 || bit_width <= 0 {
    return b""
  }
  let bw = if bit_width > 32 { 32 } else { bit_width }
  let buf = @buffer.Buffer()
  let mut i = 0
  while i < n {
    // Measure consecutive repeated values starting at i
    let v = values[i]
    let mut rep = 1
    while i + rep < n && values[i + rep] == v {
      rep += 1
    }
    if rep >= 8 {
      write_rle_run(buf, v.reinterpret_as_uint(), rep, bw)
      i += rep
    } else {
      // Collect whole 8-value groups (up to 63 groups = 504 values) into a
      // bit-packed run. Only the final run at the end of `values` may have a
      // partial group; breaking to an RLE run is only valid on a multiple-of-8
      // boundary so no mid-stream padding zeros are ever inserted.
      let bp_start = i
      let max_end = if i + 504 < n { i + 504 } else { n }
      i = if i + 8 < max_end { i + 8 } else { max_end }
      while i < max_end {
        let cur = values[i]
        let mut r = 1
        while i + r < n && values[i + r] == cur {
          r += 1
        }
        if r >= 8 {
          break
        }
        i = if i + 8 < max_end { i + 8 } else { max_end }
      }
      write_bit_packed_run(buf, values, bp_start, i, bw)
    }
  }
  buf.to_bytes()
}

///|
/// Decode `count` unsigned integer values from a raw Apache Parquet Hybrid
/// RLE / Bit-Packing stream (`bit_width` in `0..=32`).
///
/// When `bit_width == 0`, returns `count` zeros without reading payload bytes.
pub fn decode_rle_hybrid(
  data : Bytes,
  bit_width : Int32,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Int32] raise EncodingError {
  if bit_width < 0 || bit_width > 32 {
    raise InvalidBitWidth(bit_width)
  }
  if count < 0 {
    raise InvalidData("negative count in decode_rle_hybrid")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count == 0 {
    return []
  }
  if bit_width == 0 {
    return Array::make(count, 0)
  }
  let out : Array[Int32] = Array(capacity=count)
  let mut pos = start
  let m = mask_u32(bit_width)
  let rle_byte_width = (bit_width + 7) / 8
  while out.length() < count {
    let (header, next_pos) = read_uleb128_u32(data, pos, end)
    pos = next_pos
    if (header & 1U) == 0U {
      // RLE run
      let run_len = (header >> 1).reinterpret_as_int()
      if run_len <= 0 {
        raise InvalidData("zero-length RLE run")
      }
      if pos.to_int64() + rle_byte_width.to_int64() > end.to_int64() {
        raise UnexpectedEof
      }
      let mut val_u = 0U
      for b in 0..<rle_byte_width {
        val_u = val_u | (data[pos + b].to_uint() << (b * 8))
      }
      pos += rle_byte_width
      let val = (val_u & m).reinterpret_as_int()
      let rem = count - out.length()
      let take = if run_len < rem { run_len } else { rem }
      for _ in 0..<take {
        out.push(val)
      }
    } else {
      // Bit-packed run: (header >> 1) groups of 8 values
      let num_groups = (header >> 1).reinterpret_as_int()
      if num_groups <= 0 {
        raise InvalidData("zero-length bit-packed run")
      }
      let total_vals_i64 = num_groups.to_int64() * 8L
      let byte_len_i64 = num_groups.to_int64() * bit_width.to_int64()
      if pos.to_int64() + byte_len_i64 > end.to_int64() {
        raise UnexpectedEof
      }
      let byte_len = byte_len_i64.to_int()
      let rem = count - out.length()
      let take = if total_vals_i64 < rem.to_int64() {
        total_vals_i64.to_int()
      } else {
        rem
      }
      let mut byte_pos = pos
      let mut bit_in_byte = 0
      for _ in 0..<take {
        let mut val_u = 0U
        let mut bits_read = 0
        while bits_read < bit_width {
          let cur_byte = data[byte_pos].to_uint()
          let avail = 8 - bit_in_byte
          let need = bit_width - bits_read
          let step = if avail < need { avail } else { need }
          let step_mask = (1U << step) - 1U
          let chunk = (cur_byte >> bit_in_byte) & step_mask
          val_u = val_u | (chunk << bits_read)
          bits_read += step
          bit_in_byte += step
          if bit_in_byte == 8 {
            bit_in_byte = 0
            byte_pos += 1
          }
        }
        out.push(val_u.reinterpret_as_int())
      }
      pos += byte_len
    }
  }
  out
}

///|
/// Encode `values` using Hybrid RLE / Bit-Packing prefixed with a 4-byte LE
/// byte length header (as used for DataPage V1 definition & repetition levels).
pub fn encode_rle_hybrid_with_len(
  values : Array[Int32],
  bit_width : Int32,
) -> Bytes {
  let payload = encode_rle_hybrid(values, bit_width)
  let buf = @buffer.Buffer(capacity=4 + payload.length())
  write_u32_le(buf, payload.length().reinterpret_as_uint())
  buf.write_bytesview(payload[:])
  buf.to_bytes()
}

///|
/// Decode a 4-byte LE length-prefixed Hybrid RLE / Bit-Packing stream
/// (DataPage V1 definition & repetition levels).
///
/// Returns `(values, bytes_consumed)` where `bytes_consumed` includes the
/// 4-byte length header.
pub fn decode_rle_hybrid_with_len(
  data : Bytes,
  bit_width : Int32,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> (Array[Int32], Int32) raise EncodingError {
  if bit_width < 0 || bit_width > 32 {
    raise InvalidBitWidth(bit_width)
  }
  if count < 0 {
    raise InvalidData("negative count in decode_rle_hybrid_with_len")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if start.to_int64() + 4L > end.to_int64() {
    raise UnexpectedEof
  }
  let byte_len = read_u32_le(data, start).reinterpret_as_int()
  if byte_len < 0 {
    raise InvalidData("negative RLE length prefix")
  }
  if start.to_int64() + 4L + byte_len.to_int64() > end.to_int64() {
    raise UnexpectedEof
  }
  let values = decode_rle_hybrid(
    data,
    bit_width,
    count,
    offset=start + 4,
    len=byte_len,
  )
  (values, 4 + byte_len)
}

///|
/// Encode dictionary indices in Apache Parquet `RLE_DICTIONARY` format:
/// 1-byte `bit_width` header followed by a raw Hybrid RLE / Bit-Packing stream.
pub fn encode_rle_dict_indices(indices : Array[Int32]) -> Bytes {
  let mut max_val = 0
  for idx in indices {
    if idx > max_val {
      max_val = idx
    }
  }
  let bw = bit_width_for_max(max_val)
  let payload = encode_rle_hybrid(indices, bw)
  let buf = @buffer.Buffer(capacity=1 + payload.length())
  buf.write_byte(bw.to_byte())
  buf.write_bytesview(payload[:])
  buf.to_bytes()
}

///|
/// Decode `count` dictionary indices from Apache Parquet `RLE_DICTIONARY` format
/// (1-byte `bit_width` header followed by raw Hybrid RLE / Bit-Packing stream).
///
/// Gracefully handles `count == 0` and `bit_width == 0`.
pub fn decode_rle_dict_indices(
  data : Bytes,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Int32] raise EncodingError {
  if count < 0 {
    raise InvalidData("negative count in decode_rle_dict_indices")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count == 0 {
    return []
  }
  if start >= end {
    raise UnexpectedEof
  }
  let bw = data[start].to_int()
  if bw < 0 || bw > 32 {
    raise InvalidBitWidth(bw)
  }
  decode_rle_hybrid(data, bw, count, offset=start + 1, len=end - start - 1)
}

///|
/// Decode `count` values from the deprecated Parquet v1 `BIT_PACKED` encoding
/// (MSB-first bit packing within each byte).
pub fn decode_bit_packed_v1(
  data : Bytes,
  bit_width : Int32,
  count : Int32,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Array[Int32] raise EncodingError {
  if bit_width < 0 || bit_width > 32 {
    raise InvalidBitWidth(bit_width)
  }
  if count < 0 {
    raise InvalidData("negative count in decode_bit_packed_v1")
  }
  let (start, end) = resolve_slice(data, offset, len)
  if count == 0 {
    return []
  }
  if bit_width == 0 {
    return Array::make(count, 0)
  }
  let total_bits = count.to_int64() * bit_width.to_int64()
  let needed_bytes = (total_bits + 7L) / 8L
  if needed_bytes > (end - start).to_int64() {
    raise UnexpectedEof
  }
  let out : Array[Int32] = Array(capacity=count)
  let mut byte_pos = start
  let mut bit_in_byte = 0 // 0 = MSB (bit 7), 7 = LSB (bit 0)
  for _ in 0..<count {
    let mut val = 0U
    let mut bits_left = bit_width
    while bits_left > 0 {
      let avail = 8 - bit_in_byte
      let step = if avail < bits_left { avail } else { bits_left }
      let shift_right = avail - step
      let step_mask = (1U << step) - 1U
      let chunk = (data[byte_pos].to_uint() >> shift_right) & step_mask
      val = (val << step) | chunk
      bits_left -= step
      bit_in_byte += step
      if bit_in_byte == 8 {
        bit_in_byte = 0
        byte_pos += 1
      }
    }
    out.push(val.reinterpret_as_int())
  }
  out
}
