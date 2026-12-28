///|
fn hex_nibble(c : Byte) -> Int32 {
  let v = c.to_int()
  if v >= 48 && v <= 57 {
    v - 48
  } else if v >= 97 && v <= 102 {
    v - 87
  } else if v >= 65 && v <= 70 {
    v - 55
  } else {
    0
  }
}

///|
fn from_hex(hex : String) -> Bytes {
  let n = hex.length() / 2
  let out = FixedArray::make(n, b'\x00')
  let mut idx = 0
  let mut hi = -1
  for ch in hex {
    let nib = hex_nibble(ch.to_int().to_byte())
    if hi < 0 {
      hi = nib
    } else {
      out[idx] = ((hi << 4) | nib).to_byte()
      idx += 1
      hi = -1
    }
  }
  Bytes::from_array(out[:])
}

///|
test "encoding thrift id round-trip" {
  let pairs : Array[(@encoding.Encoding, Int32)] = [
    (@encoding.Encoding::Plain, 0),
    (@encoding.Encoding::PlainDictionary, 2),
    (@encoding.Encoding::Rle, 3),
    (@encoding.Encoding::BitPacked, 4),
    (@encoding.Encoding::DeltaBinaryPacked, 5),
    (@encoding.Encoding::DeltaLengthByteArray, 6),
    (@encoding.Encoding::DeltaByteArray, 7),
    (@encoding.Encoding::RleDictionary, 8),
    (@encoding.Encoding::ByteStreamSplit, 9),
  ]
  for pair in pairs {
    let (enc, id) = pair
    assert_eq(enc.to_thrift_id(), id)
    assert_eq(@encoding.Encoding::from_thrift_id(id), enc)
  }
  let bad1 : Result[@encoding.Encoding, @encoding.EncodingError] = Ok(
    @encoding.Encoding::from_thrift_id(1),
  ) catch {
    e => Err(e)
  }
  assert_true(bad1 is Err(@encoding.UnsupportedEncoding(1)))
  let bad99 : Result[@encoding.Encoding, @encoding.EncodingError] = Ok(
    @encoding.Encoding::from_thrift_id(99),
  ) catch {
    e => Err(e)
  }
  assert_true(bad99 is Err(@encoding.UnsupportedEncoding(99)))
}

///|
test "plain bool round-trip and pyarrow golden vector" {
  // Real PyArrow 27.0.0 PLAIN bool page: [T, F, T, T, F, F, F, T, T, F] -> 0x8d 0x01
  let py_vec = from_hex("8d01")
  let expected : Array[Bool] = [
    true, false, true, true, false, false, false, true, true, false,
  ]
  assert_eq(@encoding.encode_plain_bool(expected), py_vec)
  assert_eq(@encoding.decode_plain_bool(py_vec, 10), expected)
  // Edge sizes: 0, 1, 7, 8, 9, 65
  for n in [0, 1, 7, 8, 9, 65] {
    let arr : Array[Bool] = []
    for i in 0..<n {
      arr.push(i % 3 == 0 || i % 5 == 1)
    }
    let enc = @encoding.encode_plain_bool(arr)
    assert_eq(@encoding.decode_plain_bool(enc, n), arr)
  }
  // Offset / len slicing
  let padded = b"\xff\xff" + py_vec + b"\xaa"
  assert_eq(@encoding.decode_plain_bool(padded, 10, offset=2, len=2), expected)
  // EOF check
  let eof : Result[Array[Bool], @encoding.EncodingError] = Ok(
    @encoding.decode_plain_bool(b"\x01", 9),
  ) catch {
    e => Err(e)
  }
  assert_true(eof is Err(@encoding.UnexpectedEof))
}

///|
test "plain int32, int64, int96 round-trip" {
  let i32s : Array[Int32] = [0, 1, -1, 42, -99999, -2147483648, 2147483647]
  let enc32 = @encoding.encode_plain_int32(i32s)
  assert_eq(enc32.length(), i32s.length() * 4)
  assert_eq(@encoding.decode_plain_int32(enc32, i32s.length()), i32s)
  assert_eq(@encoding.decode_plain_int32(enc32, 2, offset=8, len=8), [-1, 42])
  assert_eq(@encoding.decode_plain_int32(b"", 0), [])

  let i64s : Array[Int64] = [
    0L, 1L, -1L, 123456789012345L, -9223372036854775808L, 9223372036854775807L,
  ]
  let enc64 = @encoding.encode_plain_int64(i64s)
  assert_eq(enc64.length(), i64s.length() * 8)
  assert_eq(@encoding.decode_plain_int64(enc64, i64s.length()), i64s)
  assert_eq(@encoding.decode_plain_int64(b"", 0), [])

  let i96s : Array[Bytes] = [
    b"\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0a\x0b", b"\xff\xee\xdd\xcc\xbb\xaa\x99\x88\x77\x66\x55\x44",
  ]
  let enc96 = @encoding.encode_plain_int96(i96s)
  assert_eq(enc96.length(), 24)
  assert_eq(@encoding.decode_plain_int96(enc96, 2), i96s)
  let bad96 : Result[Bytes, @encoding.EncodingError] = Ok(
    @encoding.encode_plain_int96([b"\x01\x02\x03"]),
  ) catch {
    e => Err(e)
  }
  assert_true(bad96 is Err(@encoding.LengthMismatch(expected=12, actual=3)))
}

///|
test "plain float and double round-trip including special IEEE-754 values" {
  let nan_f = Float::reinterpret_from_uint(0x7FC0_0000U)
  let neg_zero_f = Float::reinterpret_from_uint(0x8000_0000U)
  let pos_inf_f = Float::reinterpret_from_uint(0x7F80_0000U)
  let neg_inf_f = Float::reinterpret_from_uint(0xFF80_0000U)
  let fs : Array[Float] = [
    (0.0 : Float),
    neg_zero_f,
    (1.0 : Float),
    (-2.5 : Float),
    (3.25 : Float),
    pos_inf_f,
    neg_inf_f,
    nan_f,
  ]
  let enc_f = @encoding.encode_plain_float(fs)
  let dec_f = @encoding.decode_plain_float(enc_f, fs.length())
  assert_eq(dec_f.length(), fs.length())
  for i in 0..<fs.length() {
    assert_eq(dec_f[i].reinterpret_as_uint(), fs[i].reinterpret_as_uint())
  }

  let nan_d = 0x7FF8_0000_0000_0000UL.reinterpret_as_double()
  let neg_zero_d = 0x8000_0000_0000_0000UL.reinterpret_as_double()
  let pos_inf_d = 0x7FF0_0000_0000_0000UL.reinterpret_as_double()
  let neg_inf_d = 0xFFF0_0000_0000_0000UL.reinterpret_as_double()
  let ds : Array[Double] = [
    0.0, neg_zero_d, 1.5, -2.25, 3.141592653589793, pos_inf_d, neg_inf_d, nan_d,
  ]
  let enc_d = @encoding.encode_plain_double(ds)
  let dec_d = @encoding.decode_plain_double(enc_d, ds.length())
  assert_eq(dec_d.length(), ds.length())
  for i in 0..<ds.length() {
    assert_eq(dec_d[i].reinterpret_as_uint64(), ds[i].reinterpret_as_uint64())
  }
}

///|
test "plain byte_array and fixed_len_byte_array" {
  // Real PyArrow 27.0.0 DictionaryPage PLAIN ByteArray: ["alpha", "beta", "gamma"]
  let dict_hex = from_hex(
    "05000000616c70686104000000626574610500000067616d6d61",
  )
  let expected : Array[Bytes] = [b"alpha", b"beta", b"gamma"]
  assert_eq(@encoding.encode_plain_byte_array(expected), dict_hex)
  assert_eq(@encoding.decode_plain_byte_array(dict_hex, 3), expected)

  let with_empty : Array[Bytes] = [b"", b"x", b"", b"\x00\xff\x7f"]
  let enc_ba = @encoding.encode_plain_byte_array(with_empty)
  assert_eq(@encoding.decode_plain_byte_array(enc_ba, 4), with_empty)

  let fixed : Array[Bytes] = [b"abcde", b"12345", b"\x00\x01\x02\x03\x04"]
  let enc_fl = @encoding.encode_plain_fixed_len_byte_array(fixed, 5)
  assert_eq(enc_fl.length(), 15)
  assert_eq(@encoding.decode_plain_fixed_len_byte_array(enc_fl, 5, 3), fixed)
  assert_eq(@encoding.decode_plain_fixed_len_byte_array(b"", 0, 3), [
    b"", b"", b"",
  ])
}

///|
test "bit_width_for_max boundaries" {
  assert_eq(@encoding.bit_width_for_max(-5), 0)
  assert_eq(@encoding.bit_width_for_max(0), 0)
  assert_eq(@encoding.bit_width_for_max(1), 1)
  assert_eq(@encoding.bit_width_for_max(2), 2)
  assert_eq(@encoding.bit_width_for_max(3), 2)
  assert_eq(@encoding.bit_width_for_max(4), 3)
  assert_eq(@encoding.bit_width_for_max(7), 3)
  assert_eq(@encoding.bit_width_for_max(8), 4)
  assert_eq(@encoding.bit_width_for_max(255), 8)
  assert_eq(@encoding.bit_width_for_max(256), 9)
  assert_eq(@encoding.bit_width_for_max(2147483647), 31)
}

///|
test "rle hybrid round-trip across bit widths 0..20 and sizes" {
  // bit_width == 0
  let z = @encoding.encode_rle_hybrid([0, 0, 0, 0, 0], 0)
  assert_eq(@encoding.decode_rle_hybrid(z, 0, 5), [0, 0, 0, 0, 0])
  assert_eq(@encoding.decode_rle_hybrid(b"", 0, 0), [])

  // Exhaustive bit widths 1..=20 with mixed runs (bit-packed + RLE >=8 + bit-packed)
  for bw in 1..<=20 {
    let max_v = (1 << bw) - 1
    let vals : Array[Int32] = []
    // 11 varying values -> bit-packed
    for i in 0..<11 {
      vals.push((i * 7 + 3) % (max_v + 1))
    }
    // 25 identical values -> RLE
    let rep_val = max_v / 2
    for _ in 0..<25 {
      vals.push(rep_val)
    }
    // 9 varying values -> bit-packed
    for i in 0..<9 {
      vals.push((max_v - i % (max_v + 1)) & max_v)
    }
    let enc = @encoding.encode_rle_hybrid(vals, bw)
    assert_eq(@encoding.decode_rle_hybrid(enc, bw, vals.length()), vals)
  }

  // Edge sizes including >504 to exercise multi-chunk bit-packed splitting
  for n in [0, 1, 7, 8, 9, 128, 129, 300, 600] {
    let vals : Array[Int32] = []
    for i in 0..<n {
      vals.push((i * 13 + 5) & 0x1F)
    }
    let enc = @encoding.encode_rle_hybrid(vals, 5)
    assert_eq(@encoding.decode_rle_hybrid(enc, 5, n), vals)
  }

  // bit_width == 32 (full unsigned 32-bit patterns)
  let bw32 : Array[Int32] = [0, 1, -1, 2147483647, -2147483648, 0x12345678]
  let enc32 = @encoding.encode_rle_hybrid(bw32, 32)
  assert_eq(@encoding.decode_rle_hybrid(enc32, 32, bw32.length()), bw32)
}

///|
test "rle hybrid with_len and pyarrow DataPage V1 def levels golden vector" {
  // Real PyArrow 27.0.0 DataPage V1 for [10, None, 20, 30, None x8, 40]:
  // 4-byte LE len (3) + RLE (05 0d 10) + 4 PLAIN int32 values
  let v1_page = from_hex("03000000050d100a000000140000001e00000028000000")
  let (def_levels, consumed) = @encoding.decode_rle_hybrid_with_len(
    v1_page, 1, 13,
  )
  assert_eq(consumed, 7)
  assert_eq(def_levels, [1, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1])
  let vals = @encoding.decode_plain_int32(v1_page, 4, offset=consumed)
  assert_eq(vals, [10, 20, 30, 40])

  // Round-trip encode_rle_hybrid_with_len (matches PyArrow bytes exact!)
  let enc = @encoding.encode_rle_hybrid_with_len(def_levels, 1)
  assert_eq(enc, from_hex("03000000050d10"))
  let (rt, rt_consumed) = @encoding.decode_rle_hybrid_with_len(enc, 1, 13)
  assert_eq(rt, def_levels)
  assert_eq(rt_consumed, enc.length())
}

///|
test "rle dictionary indices and pyarrow golden vectors" {
  // Real PyArrow 27.0.0 RLE_DICTIONARY data page:
  // ["alpha", "beta", "alpha", "gamma", "beta" x9, "alpha"] -> indices [0,1,0,2,1..1,0]
  let py_dict_idx = from_hex("020584555501")
  let expected : Array[Int32] = [0, 1, 0, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0]
  assert_eq(@encoding.decode_rle_dict_indices(py_dict_idx, 14), expected)

  // Real PyArrow 27.0.0 single-value dictionary (12x index 0): hex 011800
  let py_single = from_hex("011800")
  assert_eq(
    @encoding.decode_rle_dict_indices(py_single, 12),
    Array::make(12, 0),
  )

  // bit_width == 0 and count == 0
  assert_eq(@encoding.decode_rle_dict_indices(b"\x00", 5), [0, 0, 0, 0, 0])
  assert_eq(@encoding.decode_rle_dict_indices(b"", 0), [])
  let enc_zeros = @encoding.encode_rle_dict_indices([0, 0, 0, 0])
  assert_eq(enc_zeros, b"\x00")
  assert_eq(@encoding.decode_rle_dict_indices(enc_zeros, 4), [0, 0, 0, 0])

  // Round-trip larger indices (matches PyArrow RLE_DICTIONARY bytes exact!)
  let idx_rt = @encoding.encode_rle_dict_indices(expected)
  assert_eq(idx_rt, py_dict_idx)
  assert_eq(@encoding.decode_rle_dict_indices(idx_rt, 14), expected)
  let large : Array[Int32] = []
  for i in 0..<200 {
    large.push(if i >= 50 && i < 120 { 3000 } else { i * 17 % 4095 })
  }
  let enc_large = @encoding.encode_rle_dict_indices(large)
  assert_eq(@encoding.decode_rle_dict_indices(enc_large, 200), large)
}

///|
test "legacy bit_packed_v1 MSB-first decoder" {
  // 1-bit MSB-first: 0b10110001 = 0xB1 -> [1, 0, 1, 1, 0, 0, 0, 1]
  assert_eq(@encoding.decode_bit_packed_v1(b"\xb1", 1, 8), [
    1, 0, 1, 1, 0, 0, 0, 1,
  ])
  // 3-bit MSB-first: [5 (101), 2 (010), 7 (111), 1 (001)]
  // bits: 101_010_11 1_001_0000 = 0xAB, 0x90
  assert_eq(@encoding.decode_bit_packed_v1(b"\xab\x90", 3, 4), [5, 2, 7, 1])
  assert_eq(@encoding.decode_bit_packed_v1(b"", 0, 4), [0, 0, 0, 0])
}

///|
test "delta_binary_packed int32 pyarrow golden vectors and edge cases" {
  // Real PyArrow 27.0.0 DELTA_BINARY_PACKED int32 with extreme wrapping deltas:
  // [10, 12, 15, 11, 11, 11, -5, 100, 0, -2147483648, 2147483647]
  let py_i32 = from_hex(
    "8001040b14ffffffff0f200000000200008003000080fcffff7f0000008000000080f0ffff7f690000809cffff7f00000000ffffff7f00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000",
  )
  let expected_i32 : Array[Int32] = [
    10, 12, 15, 11, 11, 11, -5, 100, 0, -2147483648, 2147483647,
  ]
  assert_eq(
    @encoding.decode_delta_binary_packed_int32(py_i32, count=11),
    expected_i32,
  )
  // Our encoder matches PyArrow byte-for-byte on this vector!
  assert_eq(@encoding.encode_delta_binary_packed_int32(expected_i32), py_i32)

  // Real PyArrow single value [42]
  let py_single = from_hex("8001040154")
  assert_eq(@encoding.decode_delta_binary_packed_int32(py_single), [42])
  assert_eq(@encoding.encode_delta_binary_packed_int32([42]), py_single)

  // Real PyArrow constant sequence [7] * 40
  let py_const = from_hex("800104280e0000000000")
  let const40 = Array::make(40, 7)
  assert_eq(@encoding.decode_delta_binary_packed_int32(py_const), const40)
  assert_eq(@encoding.encode_delta_binary_packed_int32(const40), py_const)

  // Real PyArrow multi-block (135 values)
  let py_135 = from_hex(
    "8001048701000403030303005000280014000a000580024001a0005000280014000a000580024001a0005000280014000a000580024001a00050000403000000280000000000000000000000",
  )
  let expected_135 : Array[Int32] = []
  for i in 0..<135 {
    expected_135.push(i * 3 - i % 5)
  }
  assert_eq(
    @encoding.decode_delta_binary_packed_int32(py_135, count=135),
    expected_135,
  )
  assert_eq(@encoding.encode_delta_binary_packed_int32(expected_135), py_135)

  // Round-trip edge sizes: 0, 1, 7, 8, 9, 128, 129, 300 + extreme wrap-around
  for n in [0, 1, 7, 8, 9, 128, 129, 300] {
    let vals : Array[Int32] = []
    for i in 0..<n {
      vals.push(if i % 2 == 0 { i * 100 - 500 } else { -(i * 37) })
    }
    let enc = @encoding.encode_delta_binary_packed_int32(vals)
    let (dec, consumed) = @encoding.decode_delta_binary_packed_int32_with_consumed(
      enc,
    )
    assert_eq(dec, vals)
    assert_eq(consumed, enc.length())
  }
  let extremes : Array[Int32] = [
    -2147483648, 2147483647, -2147483648, 2147483647,
  ]
  let enc_ext = @encoding.encode_delta_binary_packed_int32(extremes)
  assert_eq(@encoding.decode_delta_binary_packed_int32(enc_ext), extremes)
}

///|
test "delta_binary_packed int64 pyarrow golden vector and extremes" {
  // Real PyArrow 27.0.0 DELTA_BINARY_PACKED int64 (block_size=256, bw=43):
  // [1000000000000, 1000000000010, 999999999990, 0, -5000000000000]
  let py_i64 = from_hex(
    "8002040580c0a8ca9a3affbfcaf384a3022b0000000a5039278c647fca3961a40210a5d4e800000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000",
  )
  let expected_i64 : Array[Int64] = [
    1000000000000L, 1000000000010L, 999999999990L, 0L, -5000000000000L,
  ]
  assert_eq(
    @encoding.decode_delta_binary_packed_int64(py_i64, count=5),
    expected_i64,
  )

  // Extreme Int64 wrapping (tests bit_width 63 & 64!)
  let extremes64 : Array[Int64] = [
    -9223372036854775808L, 9223372036854775807L, -9223372036854775808L, 0L, 9223372036854775807L,
    -1L, 1L,
  ]
  let enc64 = @encoding.encode_delta_binary_packed_int64(extremes64)
  assert_eq(
    @encoding.decode_delta_binary_packed_int64(enc64, count=7),
    extremes64,
  )
  // Empty and single Int64
  assert_eq(
    @encoding.decode_delta_binary_packed_int64(
      @encoding.encode_delta_binary_packed_int64([]),
    ),
    [],
  )
  assert_eq(
    @encoding.decode_delta_binary_packed_int64(
      @encoding.encode_delta_binary_packed_int64([-999999999999L]),
    ),
    [-999999999999L],
  )
}

///|
test "delta_length_byte_array and delta_byte_array pyarrow golden vectors" {
  // Real PyArrow 27.0.0 DELTA_LENGTH_BYTE_ARRAY:
  // ["", "a", "hello", "parquet", "", "moonbit!"]
  let py_dlba = from_hex(
    "80010406000d04000000b8090f000000000000000000000000006168656c6c6f706172717565746d6f6f6e62697421",
  )
  let expected_dlba : Array[Bytes] = [
    b"", b"a", b"hello", b"parquet", b"", b"moonbit!",
  ]
  assert_eq(
    @encoding.decode_delta_length_byte_array(py_dlba, count=6),
    expected_dlba,
  )
  assert_eq(@encoding.encode_delta_length_byte_array(expected_dlba), py_dlba)

  // Real PyArrow 27.0.0 DELTA_BYTE_ARRAY:
  // ["apple", "application", "apply", "banana", "band", "", "bandana"]
  let py_dba = from_hex(
    "8001040700070400000048704100000000000000000000000000800104070a0b04000000081bd5000000000000000000000000006170706c6569636174696f6e7962616e616e616462616e64616e61",
  )
  let expected_dba : Array[Bytes] = [
    b"apple", b"application", b"apply", b"banana", b"band", b"", b"bandana",
  ]
  assert_eq(@encoding.decode_delta_byte_array(py_dba, count=7), expected_dba)
  assert_eq(@encoding.encode_delta_byte_array(expected_dba), py_dba)

  // Empty and 150-element multi-block round-trip
  assert_eq(
    @encoding.decode_delta_byte_array(@encoding.encode_delta_byte_array([])),
    [],
  )
  let many : Array[Bytes] = []
  for i in 0..<150 {
    if i % 10 == 0 {
      many.push(b"")
    } else if i % 3 == 0 {
      many.push(b"prefix_common_alpha_" + Bytes::make(i % 7, b'x'))
    } else {
      many.push(b"prefix_common_beta_" + Bytes::make(i % 5, b'y'))
    }
  }
  let enc_many = @encoding.encode_delta_byte_array(many)
  assert_eq(@encoding.decode_delta_byte_array(enc_many, count=150), many)
  let enc_dl_many = @encoding.encode_delta_length_byte_array(many)
  assert_eq(
    @encoding.decode_delta_length_byte_array(enc_dl_many, count=150),
    many,
  )
}

///|
test "byte_stream_split pyarrow golden vectors and generic fixed_len" {
  // Real PyArrow 27.0.0 BYTE_STREAM_SPLIT float32: [1.0, -2.5, 3.25, 0.0]
  let py_f32 = from_hex("0000000000000000802050003fc04000")
  let f32s : Array[Float] = [
    (1.0 : Float),
    (-2.5 : Float),
    (3.25 : Float),
    (0.0 : Float),
  ]
  assert_eq(@encoding.encode_byte_stream_split_float(f32s), py_f32)
  assert_eq(@encoding.decode_byte_stream_split_float(py_f32, 4), f32s)

  // Real PyArrow 27.0.0 BYTE_STREAM_SPLIT float64: [1.5, -2.25, 0.0, 3.141592653589793]
  let py_f64 = from_hex(
    "000000180000002d0000004400000054000000fb00000021f80200093fc00040",
  )
  let f64s : Array[Double] = [1.5, -2.25, 0.0, 3.141592653589793]
  assert_eq(@encoding.encode_byte_stream_split_double(f64s), py_f64)
  assert_eq(@encoding.decode_byte_stream_split_double(py_f64, 4), f64s)

  // Real PyArrow 27.0.0 BYTE_STREAM_SPLIT int32: [0x01020304, 0x11121314, -1]
  let py_i32 = from_hex("0414ff0313ff0212ff0111ff")
  let i32s : Array[Int32] = [0x01020304, 0x11121314, -1]
  assert_eq(@encoding.encode_byte_stream_split_int32(i32s), py_i32)
  assert_eq(@encoding.decode_byte_stream_split_int32(py_i32, 3), i32s)

  // Real PyArrow 27.0.0 BYTE_STREAM_SPLIT int64: [0x0102030405060708, -2]
  let py_i64 = from_hex("08fe07ff06ff05ff04ff03ff02ff01ff")
  let i64s : Array[Int64] = [0x0102030405060708L, -2L]
  assert_eq(@encoding.encode_byte_stream_split_int64(i64s), py_i64)
  assert_eq(@encoding.decode_byte_stream_split_int64(py_i64, 2), i64s)

  // Generic FixedLenByteArray (K=3)
  let fixed : Array[Bytes] = [b"ABC", b"123", b"xyz", b"\x00\x7f\xff"]
  let enc_fixed = @encoding.encode_byte_stream_split_fixed(fixed, 3)
  assert_eq(enc_fixed, b"A1x\x00B2y\x7fC3z\xff")
  assert_eq(@encoding.decode_byte_stream_split_fixed(enc_fixed, 3, 4), fixed)

  // Offset / len slicing and empty arrays
  let padded = b"\xde\xad" + py_i32 + b"\xbe\xef"
  assert_eq(
    @encoding.decode_byte_stream_split_int32(padded, 3, offset=2, len=12),
    i32s,
  )
  assert_eq(@encoding.encode_byte_stream_split_float([]), b"")
  assert_eq(@encoding.decode_byte_stream_split_float(b"", 0), [])
  assert_eq(@encoding.encode_byte_stream_split_double([]), b"")
  assert_eq(@encoding.decode_byte_stream_split_double(b"", 0), [])
}

///|
test "error handling across codecs" {
  let bad_bw : Result[Array[Int32], @encoding.EncodingError] = Ok(
    @encoding.decode_rle_hybrid(b"\x00", 33, 1),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_bw is Err(@encoding.InvalidBitWidth(33)))

  let bad_len : Result[Array[Int32], @encoding.EncodingError] = Ok(
    @encoding.decode_delta_binary_packed_int32(
      @encoding.encode_delta_binary_packed_int32([1, 2, 3]),
      count=5,
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_len is Err(@encoding.LengthMismatch(expected=5, actual=3)))

  let bad_bss : Result[Bytes, @encoding.EncodingError] = Ok(
    @encoding.encode_byte_stream_split_fixed([b"ab", b"cde"], 2),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_bss is Err(@encoding.LengthMismatch(expected=2, actual=3)))

  let eof_bss : Result[Array[Double], @encoding.EncodingError] = Ok(
    @encoding.decode_byte_stream_split_double(b"\x00\x01\x02", 1),
  ) catch {
    e => Err(e)
  }
  assert_true(eof_bss is Err(@encoding.UnexpectedEof))
}
