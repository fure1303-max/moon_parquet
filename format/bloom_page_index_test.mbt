///|
fn bpi_hex_nibble(c : Byte) -> Int32 {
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
fn bpi_bytes_from_hex(hex : String) -> Bytes {
  let n = hex.length() / 2
  let out = FixedArray::make(n, b'\x00')
  let mut idx = 0
  let mut hi = -1
  for ch in hex {
    let nib = bpi_hex_nibble(ch.to_int().to_byte())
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
fn bpi_slice(data : Bytes, start : Int32, len : Int32) -> Bytes {
  let out = FixedArray::make(len, b'\x00')
  out.blit_from_bytes(0, data, start, len)
  Bytes::from_array(out[:])
}

///|
fn i32_le(v : Int32) -> Bytes {
  let u = v.reinterpret_as_uint()
  Bytes::from_array([
    (u & 0xFFU).to_byte(),
    ((u >> 8) & 0xFFU).to_byte(),
    ((u >> 16) & 0xFFU).to_byte(),
    ((u >> 24) & 0xFFU).to_byte(),
  ])
}

///|
fn i64_le(v : Int64) -> Bytes {
  let u = v.reinterpret_as_uint64()
  Bytes::from_array([
    (u & 0xFFUL).to_byte(),
    ((u >> 8) & 0xFFUL).to_byte(),
    ((u >> 16) & 0xFFUL).to_byte(),
    ((u >> 24) & 0xFFUL).to_byte(),
    ((u >> 32) & 0xFFUL).to_byte(),
    ((u >> 40) & 0xFFUL).to_byte(),
    ((u >> 48) & 0xFFUL).to_byte(),
    ((u >> 56) & 0xFFUL).to_byte(),
  ])
}

///|
fn f32_le(v : Float) -> Bytes {
  let u = v.reinterpret_as_uint()
  Bytes::from_array([
    (u & 0xFFU).to_byte(),
    ((u >> 8) & 0xFFU).to_byte(),
    ((u >> 16) & 0xFFU).to_byte(),
    ((u >> 24) & 0xFFU).to_byte(),
  ])
}

///|
fn f64_le(v : Double) -> Bytes {
  let u = v.reinterpret_as_uint64()
  Bytes::from_array([
    (u & 0xFFUL).to_byte(),
    ((u >> 8) & 0xFFUL).to_byte(),
    ((u >> 16) & 0xFFUL).to_byte(),
    ((u >> 24) & 0xFFUL).to_byte(),
    ((u >> 32) & 0xFFUL).to_byte(),
    ((u >> 40) & 0xFFUL).to_byte(),
    ((u >> 48) & 0xFFUL).to_byte(),
    ((u >> 56) & 0xFFUL).to_byte(),
  ])
}

///|
test "xxhash64_sbbf reference vectors and typed hash consistency" {
  // Official xxHash64 reference vectors (Yann Collet XXH64 test suite)
  assert_eq(@format.xxhash64_sbbf(b""), 0xEF46DB3751D8E999UL)
  assert_eq(@format.xxhash64_sbbf(b"", seed=0x9E3779B1UL), 0xAC75FDA2929B17EFUL)
  assert_eq(@format.xxhash64_sbbf(b"a"), 0xD24EC4F1A98C6E5BUL)
  assert_eq(@format.xxhash64_sbbf(b"abc"), 0x44BC2CF5AD770999UL)
  assert_eq(@format.xxhash64_sbbf(b"hello world"), 0x45AB6734B21E6968UL)
  // 32+ byte input exercising the 4-lane stripe loop
  let long_msg = b"The quick brown fox jumps over the lazy dog"
  assert_eq(@format.xxhash64_sbbf(long_msg), 0x0B242D361FDA71BCUL)

  // Verify typed insert/check matches raw LE byte hashing
  let f = @format.SplitBlockBloomFilter::new(256)
  f.insert_int32(-123456)
  f.insert_int64(987654321012345L)
  f.insert_float(Float::from_double(3.25))
  f.insert_double(-42.125)
  assert_true(f.check_bytes(i32_le(-123456)))
  assert_true(f.check_bytes(i64_le(987654321012345L)))
  assert_true(f.check_bytes(f32_le(Float::from_double(3.25))))
  assert_true(f.check_bytes(f64_le(-42.125)))
}

///|
test "optimal_num_bytes sizing matches Apache Parquet spec and edge cases" {
  // Exact matches verified against PyArrow 27.0.0 BlockSplitBloomFilter
  assert_eq(@format.optimal_num_bytes(1L, fpp=0.01), 32)
  assert_eq(@format.optimal_num_bytes(10L, fpp=0.01), 32)
  assert_eq(@format.optimal_num_bytes(100L, fpp=0.01), 128)
  assert_eq(@format.optimal_num_bytes(1000L, fpp=0.01), 2048)
  assert_eq(@format.optimal_num_bytes(10000L, fpp=0.01), 16384)
  // Edge cases: non-positive ndv, invalid fpp, huge ndv clamped to 128 MiB
  assert_eq(@format.optimal_num_bytes(0L), @format.SBBF_MIN_BYTES)
  assert_eq(@format.optimal_num_bytes(-50L), @format.SBBF_MIN_BYTES)
  assert_eq(@format.optimal_num_bytes(1000L, fpp=1.0), @format.SBBF_MIN_BYTES)
  assert_eq(@format.optimal_num_bytes(1000L, fpp=0.0), @format.SBBF_MAX_BYTES)
  assert_eq(
    @format.optimal_num_bytes(1000000000L, fpp=0.01),
    @format.SBBF_MAX_BYTES,
  )
  assert_eq(
    @format.optimal_num_bytes(1000L, fpp=0.0 / 0.0),
    @format.optimal_num_bytes(1000L, fpp=0.01),
  )
  // SplitBlockBloomFilter::new rounds up to power of 2 and clamps
  assert_eq(@format.SplitBlockBloomFilter::new(0).num_bytes(), 32)
  assert_eq(@format.SplitBlockBloomFilter::new(33).num_bytes(), 64)
  assert_eq(@format.SplitBlockBloomFilter::new(128).num_blocks(), 4)
}

///|
test "SplitBlockBloomFilter FPP bounds: 1000 distinct items at 1% FPP" {
  // Integer keys
  let bf_int = @format.SplitBlockBloomFilter::from_ndv(1000L, fpp=0.01)
  assert_eq(bf_int.num_bytes(), 2048)
  for i in 0..<1000 {
    bf_int.insert_int32(i)
  }
  // 0% false negatives
  for i in 0..<1000 {
    assert_true(bf_int.check_int32(i))
  }
  // Probe 10,000 disjoint keys -> FPP must be strictly < 3%
  let mut fp_int = 0
  for i in 10000..<20000 {
    if bf_int.check_int32(i) {
      fp_int += 1
    }
  }
  assert_true(fp_int < 300)

  // String keys
  let bf_str = @format.SplitBlockBloomFilter::from_ndv(1000L, fpp=0.01)
  for i in 0..<1000 {
    bf_str.insert_string("user_key_" + i.to_string())
  }
  for i in 0..<1000 {
    assert_true(bf_str.check_string("user_key_" + i.to_string()))
  }
  let mut fp_str = 0
  for i in 0..<10000 {
    if bf_str.check_string("other_key_" + i.to_string()) {
      fp_str += 1
    }
  }
  assert_true(fp_str < 300)
}

///|
test "BloomFilterHeader and SplitBlockBloomFilter Thrift roundtrip and errors" {
  let bf = @format.SplitBlockBloomFilter::new(64)
  bf.insert_int32(42)
  bf.insert_string("parquet")
  bf.insert_double(2.718281828)

  let raw_bitset = bf.to_bytes()
  assert_eq(raw_bitset.length(), 64)
  let from_raw = @format.SplitBlockBloomFilter::from_bytes(raw_bitset)
  assert_eq(from_raw, bf)

  let encoded = @format.encode_bloom_filter(bf)
  let (hdr, decoded_bf) = @format.decode_bloom_filter(encoded)
  assert_eq(hdr, {
    num_bytes: 64,
    algorithm: SplitBlock,
    hash: XxHash,
    compression: Uncompressed,
  })
  assert_eq(decoded_bf, bf)
  assert_true(decoded_bf.check_int32(42))
  assert_true(decoded_bf.check_string("parquet"))
  assert_true(decoded_bf.check_double(2.718281828))
  assert_false(decoded_bf.check_string("definitely_not_inserted_xyz"))

  // Decode at non-zero offset
  let prefixed = b"\xAA\xBB\xCC" + encoded
  let (hdr2, decoded_bf2) = @format.decode_bloom_filter(prefixed, offset=3)
  assert_eq(hdr2, hdr)
  assert_eq(decoded_bf2, bf)

  // Error: non-power-of-2 bitset size
  let bad_size = try {
    ignore(@format.SplitBlockBloomFilter::from_bytes(Bytes::make(48, b'\x00')))
    false
  } catch {
    @format.FormatError::Thrift(_) => true
    _ => false
  }
  assert_true(bad_size)

  // Error: too-small bitset size
  let too_small = try {
    ignore(@format.SplitBlockBloomFilter::from_bytes(Bytes::make(16, b'\x00')))
    false
  } catch {
    @format.FormatError::Thrift(_) => true
    _ => false
  }
  assert_true(too_small)

  // Error: truncated bitset after valid header
  let truncated = try {
    ignore(@format.decode_bloom_filter(bpi_slice(encoded, 0, 20)))
    false
  } catch {
    @format.FormatError::Thrift(_) => true
    _ => false
  }
  assert_true(truncated)

  // Error: missing required fields in empty struct (0x00)
  let missing_hdr = try {
    ignore(@format.decode_bloom_filter_header(b"\x00"))
    false
  } catch {
    @format.FormatError::MissingRequiredField("BloomFilterHeader.numBytes") =>
      true
    _ => false
  }
  assert_true(missing_hdr)
}

///|
test "PyArrow 27.0.0 multi-block BloomFilter exact byte-for-byte parity" {
  // Generated by PyArrow 27.0.0 for int32 [0..99] with ndv=100, fpp=0.01 (128 bytes = 4 blocks)
  let pyarrow_bf_bytes = bpi_bytes_from_hex(
    "1580021c1c00001c1c00001c1c000000" +
    "2649cf3365393a4bfa84f1b7e78c953d" +
    "31a98cacf4a3534f183fdc17c82ee397" +
    "ec6f56a3335e2cf104bdd5f72e3b89b3" +
    "ad2f19479d68a4bec9f1f2769fa8fd04" +
    "fba03c00d498b23f603da38b3a17e814" +
    "cc3635ccb9d8ca536a26e6bc539b85cc" +
    "b5c5eb329d569aefeae96da93e5f635e" +
    "ba5a057f3733f9787e176ab7f0dbaaef",
  )
  let (hdr, decoded) = @format.decode_bloom_filter(pyarrow_bf_bytes)
  assert_eq(hdr.num_bytes, 128)
  assert_eq(decoded.num_blocks(), 4)
  for i in 0..<100 {
    assert_true(decoded.check_int32(i))
  }
  // Build from scratch in MoonBit and verify EXACT byte-for-byte identity with PyArrow!
  let moon_bf = @format.SplitBlockBloomFilter::from_ndv(100L, fpp=0.01)
  for i in 0..<100 {
    moon_bf.insert_int32(i)
  }
  assert_eq(moon_bf, decoded)
  assert_eq(@format.encode_bloom_filter(moon_bf), pyarrow_bf_bytes)
}

///|
test "PyArrow 27.0.0 full Parquet file BloomFilter interop across all 5 physical types" {
  // Real 1332-byte Parquet file written by PyArrow 27.0.0 with bloom_filter_options
  // Columns: i32, i64, f32, f64, str (including empty string & 71-byte string > 32B)
  let parquet_bytes = bpi_bytes_from_hex(
    "504152311500153415342c150a1500150615061c1804ffffff7f1804d6ffffff" +
    "16002804ffffff7f1804d6ffffff1111000000020000000a0101000000d6ffff" +
    "ff0000000064000000ffffff7f1500155c155c2c150a1500150615061c180800" +
    "10a5d4e800000018080000000000000080160028080010a5d4e8000000180800" +
    "000000000000801111000000020000000a010010a5d4e8000000fbffffffffff" +
    "ffff0000000000000000e7030000000000000000000000000080150015341534" +
    "2c150a1500150615061c18040000c8421804000010c0160028040000c8421804" +
    "000010c01111000000020000000a010000c03f000010c0000000000000604000" +
    "00c8421500155c155c2c150a1500150615061c18080000000000005940180800" +
    "000000000002c0160028080000000000005940180800000000000002c0111100" +
    "0000020000000a01000000000000f83f00000000000002c00000000000000000" +
    "182d4454fb2109400000000000005940150015e00115e0012c150a1500150615" +
    "061c360028076d6f6f6e62697418001111000000020000000a0105000000616c" +
    "69636503000000626f62000000004700000068656c6c6f20776f726c64212074" +
    "68697320737472696e67206973206c6f6e676572207468616e20333220627974" +
    "657320666f7220787868363420737472697065207061746821070000006d6f6f" +
    "6e62697415401c1c00001c1c00001c1c000000068000221000400c8848000006" +
    "00c800402004061420a000060804028008402415401c1c00001c1c00001c1c00" +
    "0000011600800c00410440340800080012031201880002000438044050001848" +
    "000015401c1c00001c1c00001c1c00000001180420004052082800a004160018" +
    "000a20011090005400408804000020c00315401c1c00001c1c00001c1c000000" +
    "2802000400000c94002340080900400691000800800a00110240428028400009" +
    "15401c1c00001c1c00001c1c0000000114002803a00004008004920042101100" +
    "4081010806500020480030a00001401504196c35001806736368656d61150a00" +
    "150225021803693332001504250218036936340015082502180366333200150a" +
    "2502180366363400150c2502180373747225004c1c000000160a191c195c2600" +
    "1c1502192506001918036933321500160a16920116920126083c1804ffffff7f" +
    "1804d6ffffff16002804ffffff7f1804d6ffffff111100191c15001500150200" +
    "168808155e1c29061926000a00000026001c1504192506001918036936341500" +
    "160a16da0116da01269a013c18080010a5d4e800000018080000000000000080" +
    "160028080010a5d4e800000018080000000000000080111100191c1500150015" +
    "020016e608155e1c29061926000a00000026001c150819250600191803663332" +
    "1500160a16920116920126f4023c18040000c8421804000010c0160028040000" +
    "c8421804000010c0111100191c1500150015020016c409155e1c29061926000a" +
    "00000026001c150a192506001918036636341500160a16da0116da012686043c" +
    "18080000000000005940180800000000000002c0160028080000000000005940" +
    "180800000000000002c0111100191c1500150015020016a20a155e1c29061926" +
    "000a00000026001c150c192506001918037374721500160a16a80216a80226e0" +
    "053c360028076d6f6f6e6269741800111100191c1500150015020016800b155e" +
    "1c16ac0119061926000a000000168008160a2608168008002820706172717565" +
    "742d6370702d6172726f772076657273696f6e2032372e302e30195c1c00001c" +
    "00001c00001c00001c0000003d02000050415231",
  )
  let meta = @format.read_file_metadata(parquet_bytes)
  assert_eq(meta.row_groups.length(), 1)
  let cols = meta.row_groups[0].columns
  assert_eq(cols.length(), 5)

  // Column 0: INT32 [1, -42, 0, 100, 2147483647]
  let c0 = cols[0].meta_data.unwrap()
  let bf0_off = c0.bloom_filter_offset.unwrap().to_int()
  let bf0_len = c0.bloom_filter_length.unwrap()
  let (h0, bf0) = @format.decode_bloom_filter(parquet_bytes, offset=bf0_off)
  assert_eq(h0.num_bytes, 32)
  let expected0 = @format.SplitBlockBloomFilter::new(32)
  for v in [1, -42, 0, 100, 2147483647] {
    assert_true(bf0.check_int32(v))
    expected0.insert_int32(v)
  }
  assert_false(bf0.check_int32(99999))
  assert_eq(
    @format.encode_bloom_filter(expected0),
    bpi_slice(parquet_bytes, bf0_off, bf0_len),
  )

  // Column 1: INT64 [1000000000000, -5, 0, 999, -9223372036854775808]
  let c1 = cols[1].meta_data.unwrap()
  let bf1_off = c1.bloom_filter_offset.unwrap().to_int()
  let bf1_len = c1.bloom_filter_length.unwrap()
  let (_, bf1) = @format.decode_bloom_filter(parquet_bytes, offset=bf1_off)
  let expected1 = @format.SplitBlockBloomFilter::new(32)
  for v in [1000000000000L, -5L, 0L, 999L, -9223372036854775808L] {
    assert_true(bf1.check_int64(v))
    expected1.insert_int64(v)
  }
  assert_eq(
    @format.encode_bloom_filter(expected1),
    bpi_slice(parquet_bytes, bf1_off, bf1_len),
  )

  // Column 2: FLOAT [1.5, -2.25, 0.0, 3.5, 100.0]
  let c2 = cols[2].meta_data.unwrap()
  let bf2_off = c2.bloom_filter_offset.unwrap().to_int()
  let bf2_len = c2.bloom_filter_length.unwrap()
  let (_, bf2) = @format.decode_bloom_filter(parquet_bytes, offset=bf2_off)
  let expected2 = @format.SplitBlockBloomFilter::new(32)
  for v in [1.5, -2.25, 0.0, 3.5, 100.0] {
    let fv = Float::from_double(v)
    assert_true(bf2.check_float(fv))
    expected2.insert_float(fv)
  }
  assert_eq(
    @format.encode_bloom_filter(expected2),
    bpi_slice(parquet_bytes, bf2_off, bf2_len),
  )

  // Column 3: DOUBLE [1.5, -2.25, 0.0, 3.141592653589793, 100.0]
  let c3 = cols[3].meta_data.unwrap()
  let bf3_off = c3.bloom_filter_offset.unwrap().to_int()
  let bf3_len = c3.bloom_filter_length.unwrap()
  let (_, bf3) = @format.decode_bloom_filter(parquet_bytes, offset=bf3_off)
  let expected3 = @format.SplitBlockBloomFilter::new(32)
  for v in [1.5, -2.25, 0.0, 3.141592653589793, 100.0] {
    assert_true(bf3.check_double(v))
    expected3.insert_double(v)
  }
  assert_eq(
    @format.encode_bloom_filter(expected3),
    bpi_slice(parquet_bytes, bf3_off, bf3_len),
  )

  // Column 4: STRING ["alice", "bob", "", <71-byte string>, "moonbit"]
  let c4 = cols[4].meta_data.unwrap()
  let bf4_off = c4.bloom_filter_offset.unwrap().to_int()
  let bf4_len = c4.bloom_filter_length.unwrap()
  let (_, bf4) = @format.decode_bloom_filter(parquet_bytes, offset=bf4_off)
  let expected4 = @format.SplitBlockBloomFilter::new(32)
  let long_str = "hello world! this string is longer than 32 bytes for xxh64 stripe path!"
  for s in ["alice", "bob", "", long_str, "moonbit"] {
    assert_true(bf4.check_string(s))
    expected4.insert_string(s)
  }
  assert_false(bf4.check_string("not_present"))
  assert_eq(
    @format.encode_bloom_filter(expected4),
    bpi_slice(parquet_bytes, bf4_off, bf4_len),
  )
}

///|
test "ColumnIndex and OffsetIndex Thrift roundtrip and error handling" {
  // BoundaryOrder enum roundtrip
  let orders : Array[@format.BoundaryOrder] = [Unordered, Ascending, Descending]
  for i in 0..<orders.length() {
    assert_eq(orders[i].to_thrift_id(), i)
    assert_eq(@format.BoundaryOrder::from_thrift_id(i), orders[i])
  }
  let bad_order = try {
    ignore(@format.BoundaryOrder::from_thrift_id(5))
    false
  } catch {
    @format.FormatError::InvalidEnum("BoundaryOrder", 5) => true
    _ => false
  }
  assert_true(bad_order)

  // ColumnIndex with null_counts
  let ci : @format.ColumnIndex = {
    null_pages: [true, false, false],
    min_values: [b"", i32_le(10), i32_le(20)],
    max_values: [b"", i32_le(19), i32_le(29)],
    boundary_order: Ascending,
    null_counts: Some([100L, 2L, 0L]),
  }
  let ci_bytes = @format.encode_column_index(ci)
  assert_eq(@format.decode_column_index(ci_bytes), ci)

  // ColumnIndex without null_counts, at non-zero offset
  let ci_no_nc : @format.ColumnIndex = {
    null_pages: [false, false],
    min_values: [b"alpha", b"gamma"],
    max_values: [b"beta", b"omega"],
    boundary_order: Unordered,
    null_counts: None,
  }
  let prefixed_ci = b"\x00\x01" + @format.encode_column_index(ci_no_nc)
  assert_eq(@format.decode_column_index(prefixed_ci, offset=2), ci_no_nc)

  // OffsetIndex with unencoded_byte_array_data_bytes
  let oi : @format.OffsetIndex = {
    page_locations: [
      { offset: 4L, compressed_page_size: 120, first_row_index: 0L, },
      { offset: 124L, compressed_page_size: 95, first_row_index: 50L, },
    ],
    unencoded_byte_array_data_bytes: Some([512L, 384L]),
  }
  let oi_bytes = @format.encode_offset_index(oi)
  assert_eq(@format.decode_offset_index(oi_bytes), oi)

  // OffsetIndex without unencoded_byte_array_data_bytes
  let oi_plain : @format.OffsetIndex = {
    page_locations: [
      { offset: 4L, compressed_page_size: 64, first_row_index: 0L, },
    ],
    unencoded_byte_array_data_bytes: None,
  }
  assert_eq(
    @format.decode_offset_index(@format.encode_offset_index(oi_plain)),
    oi_plain,
  )

  // Error: missing required fields
  let bad_ci = try {
    ignore(@format.decode_column_index(b"\x00"))
    false
  } catch {
    @format.FormatError::MissingRequiredField("ColumnIndex.null_pages") => true
    _ => false
  }
  assert_true(bad_ci)

  let bad_oi = try {
    ignore(@format.decode_offset_index(b"\x00"))
    false
  } catch {
    @format.FormatError::MissingRequiredField("OffsetIndex.page_locations") =>
      true
    _ => false
  }
  assert_true(bad_oi)

  // Error: length mismatch between null_pages and min_values
  let mismatch_ci : @format.ColumnIndex = {
    null_pages: [false, false],
    min_values: [i32_le(1)],
    max_values: [i32_le(2), i32_le(3)],
    boundary_order: Ascending,
    null_counts: None,
  }
  let bad_len = try {
    ignore(
      @format.decode_column_index(@format.encode_column_index(mismatch_ci)),
    )
    false
  } catch {
    @format.FormatError::Thrift(_) => true
    _ => false
  }
  assert_true(bad_len)
}

///|
test "PyArrow 27.0.0 write_page_index=True Parquet file ColumnIndex, OffsetIndex & pruning" {
  // Real 1071-byte Parquet file written by PyArrow 27.0.0 (write_page_index=True, max_rows_per_page=4):
  //   col 0 asc_i32   (INT32):  p0=[-10,-5,0,1], p1=[10,15,20,25], p2=[30,35,40,45]
  //   col 1 desc_i64  (INT64):  p0=[1000..700],  p1=[600..300],    p2=[200..-50]
  //   col 2 unord_str (STRING): p0=[null*4],     p1=['m1'..'m4'],  p2=['a1','z9',null,'c3']
  let parquet_bytes = bpi_bytes_from_hex(
    "504152311500152c152c2c15081500150615060000020000000801f6fffffffb" +
    "ffffff00000000010000001500152c152c2c1508150015061506000002000000" +
    "08010a0000000f00000014000000190000001500152c152c2c15081500150615" +
    "0600000200000008011e00000023000000280000002d0000001500154c154c2c" +
    "15081500150615060000020000000801e8030000000000008403000000000000" +
    "2003000000000000bc020000000000001500154c154c2c150815001506150600" +
    "000200000008015802000000000000f40100000000000090010000000000002c" +
    "010000000000001500154c154c2c15081500150615060000020000000801c800" +
    "00000000000064000000000000003200000000000000ceffffffffffffff1500" +
    "150c150c2c150815001506150600000200000008001500153c153c2c15081500" +
    "150615060000020000000801020000006d31020000006d32020000006d330200" +
    "00006d341500153015302c1508150015061506000002000000030b0200000061" +
    "31020000007a390200000063331931020202193804f6ffffff040a000000041e" +
    "000000193804010000000419000000042d000000150219360000002966000800" +
    "080008001931020202193808bc02000000000000082c0100000000000008ceff" +
    "ffffffffffff193808e80300000000000008580200000000000008c800000000" +
    "000000150419360000002966000800080008001931010202193800026d310261" +
    "31193800026d34027a3915001936080002296608000008020600193c1608154e" +
    "1600001656154e16080016a401154e16100000193c16f201156e16000016e002" +
    "156e16080016ce03156e16100000193c16bc04152e16000016ea04155e160800" +
    "16c8051552161000193600100c001504194c35001806736368656d6115060015" +
    "02250218076173635f69333200150425021808646573635f69363400150c2502" +
    "1809756e6f72645f73747225004c1c0000001618191c193c26001c1502192506" +
    "001918076173635f6933321500161816ea0116ea0126083c18042d0000001804" +
    "f6ffffff160028042d0000001804f6ffffff111100191c150015001506003c29" +
    "0619260018000016f4081532169a06156e0026001c1504192506001918086465" +
    "73635f6936341500161816ca0216ca0226f2013c1808e8030000000000001808" +
    "ceffffffffffffff16002808e8030000000000001808ceffffffffffffff1111" +
    "00191c150015001506003c290619260018000016a6091536168807159e010026" +
    "001c150c19250600191809756e6f72645f7374721500161816de0116de0126bc" +
    "043c360a28027a3918026131111100191c150015001506003c161c190619260a" +
    "0e000016dc09154016a608154e00169206161826081692060028207061727175" +
    "65742d6370702d6172726f772076657273696f6e2032372e302e30193c1c0000" +
    "1c00001c0000009901000050415231",
  )
  let meta = @format.read_file_metadata(parquet_bytes)
  assert_eq(meta.row_groups.length(), 1)
  let cols = meta.row_groups[0].columns
  assert_eq(cols.length(), 3)

  // --- Column 0: asc_i32 (Ascending) ---
  let ci0_off = cols[0].column_index_offset.unwrap().to_int()
  let oi0_off = cols[0].offset_index_offset.unwrap().to_int()
  let ci0 = @format.decode_column_index(parquet_bytes, offset=ci0_off)
  let oi0 = @format.decode_offset_index(parquet_bytes, offset=oi0_off)
  assert_eq(ci0.null_pages, [false, false, false])
  assert_eq(ci0.min_values, [i32_le(-10), i32_le(10), i32_le(30)])
  assert_eq(ci0.max_values, [i32_le(1), i32_le(25), i32_le(45)])
  assert_eq(ci0.boundary_order, @format.BoundaryOrder::Ascending)
  assert_eq(ci0.null_counts, Some([0L, 0L, 0L]))
  assert_eq(oi0.page_locations.length(), 3)
  assert_eq(oi0.page_locations[0].first_row_index, 0L)
  assert_eq(oi0.page_locations[1].first_row_index, 4L)
  assert_eq(oi0.page_locations[2].first_row_index, 8L)
  // Every PageLocation.offset must point to a real decodable DataPage header!
  for loc in oi0.page_locations {
    let (ph, _) = @format.decode_page_header(
      parquet_bytes,
      offset=loc.offset.to_int(),
    )
    assert_eq(ph.page_type, @format.PageType::DataPage)
  }
  // Page pruning on asc_i32
  assert_eq(@format.prune_pages_by_column_index(ci0, Int32, Eq(i32_le(15))), [1])
  assert_eq(@format.prune_pages_by_column_index(ci0, Int32, Eq(i32_le(5))), [])
  assert_eq(@format.prune_pages_by_column_index(ci0, Int32, Lt(i32_le(10))), [0])
  assert_eq(@format.prune_pages_by_column_index(ci0, Int32, LtEq(i32_le(10))), [
    0, 1,
  ])
  assert_eq(@format.prune_pages_by_column_index(ci0, Int32, Gt(i32_le(25))), [2])
  assert_eq(@format.prune_pages_by_column_index(ci0, Int32, GtEq(i32_le(25))), [
    1, 2,
  ])
  assert_eq(
    @format.prune_pages_by_column_index(
      ci0,
      Int32,
      Between(i32_le(0), i32_le(12)),
    ),
    [0, 1],
  )
  assert_eq(@format.prune_pages_by_column_index(ci0, Int32, IsNull), [])
  assert_eq(@format.prune_pages_by_column_index(ci0, Int32, IsNotNull), [
    0, 1, 2,
  ])

  // --- Column 1: desc_i64 (Descending) ---
  let ci1 = @format.decode_column_index(
    parquet_bytes,
    offset=cols[1].column_index_offset.unwrap().to_int(),
  )
  let oi1 = @format.decode_offset_index(
    parquet_bytes,
    offset=cols[1].offset_index_offset.unwrap().to_int(),
  )
  assert_eq(ci1.boundary_order, @format.BoundaryOrder::Descending)
  assert_eq(ci1.min_values, [i64_le(700L), i64_le(300L), i64_le(-50L)])
  assert_eq(ci1.max_values, [i64_le(1000L), i64_le(600L), i64_le(200L)])
  assert_eq(oi1.page_locations.length(), 3)
  assert_eq(@format.prune_pages_by_column_index(ci1, Int64, Lt(i64_le(0L))), [2])
  assert_eq(
    @format.prune_pages_by_column_index(
      ci1,
      Int64,
      In([i64_le(950L), i64_le(-10L)]),
    ),
    [0, 2],
  )

  // --- Column 2: unord_str (Unordered, with all-null page 0 and mixed-null page 2) ---
  let ci2 = @format.decode_column_index(
    parquet_bytes,
    offset=cols[2].column_index_offset.unwrap().to_int(),
  )
  let oi2 = @format.decode_offset_index(
    parquet_bytes,
    offset=cols[2].offset_index_offset.unwrap().to_int(),
  )
  assert_eq(ci2.null_pages, [true, false, false])
  assert_eq(ci2.min_values, [b"", b"m1", b"a1"])
  assert_eq(ci2.max_values, [b"", b"m4", b"z9"])
  assert_eq(ci2.boundary_order, @format.BoundaryOrder::Unordered)
  assert_eq(ci2.null_counts, Some([4L, 0L, 1L]))
  assert_eq(oi2.unencoded_byte_array_data_bytes, Some([0L, 8L, 6L]))
  // Page 0 is all null (4 nulls), page 1 has 0 nulls, page 2 has 1 null
  assert_eq(@format.prune_pages_by_column_index(ci2, ByteArray, IsNull), [0, 2])
  assert_eq(@format.prune_pages_by_column_index(ci2, ByteArray, IsNotNull), [
    1, 2,
  ])
  // "m2" falls in page 1 ["m1".."m4"] AND page 2 ["a1".."z9"], skips null page 0
  assert_eq(@format.prune_pages_by_column_index(ci2, ByteArray, Eq(b"m2")), [
    1, 2,
  ])
  // "b5" only falls in page 2 ["a1".."z9"]
  assert_eq(@format.prune_pages_by_column_index(ci2, ByteArray, Eq(b"b5")), [2])
}

///|
test "prune_pages_by_column_index edge cases across all physical types" {
  // Boolean pages: p0=[false,false], p1=[false,true], p2=[true,true]
  let ci_bool : @format.ColumnIndex = {
    null_pages: [false, false, false],
    min_values: [b"\x00", b"\x00", b"\x01"],
    max_values: [b"\x00", b"\x01", b"\x01"],
    boundary_order: Ascending,
    null_counts: None,
  }
  assert_eq(
    @format.prune_pages_by_column_index(ci_bool, Boolean, Eq(b"\x01")),
    [1, 2],
  )
  assert_eq(
    @format.prune_pages_by_column_index(ci_bool, Boolean, NotEq(b"\x00")),
    [1, 2],
  )
  // When null_counts is None, IsNull conservatively keeps all pages
  assert_eq(@format.prune_pages_by_column_index(ci_bool, Boolean, IsNull), [
    0, 1, 2,
  ])

  // Float pages with -0.0/+0.0 and NaN conservative fallback
  let nan_f32 = Float::from_double(0.0 / 0.0)
  let ci_f32 : @format.ColumnIndex = {
    null_pages: [false, false, false],
    min_values: [
      f32_le(Float::from_double(-5.0)),
      f32_le(Float::from_double(0.0)),
      f32_le(nan_f32),
    ],
    max_values: [
      f32_le(Float::from_double(-1.0)),
      f32_le(Float::from_double(2.0)),
      f32_le(Float::from_double(10.0)),
    ],
    boundary_order: Unordered,
    null_counts: None,
  }
  // Page 2 has NaN min -> conservatively kept; page 1 has [0.0, 2.0] matching -0.0; page 0 pruned
  assert_eq(
    @format.prune_pages_by_column_index(
      ci_f32,
      Float,
      Eq(f32_le(Float::from_double(-0.0))),
    ),
    [1, 2],
  )

  // Double pages with NaN target -> conservatively keeps all non-null pages
  let ci_f64 : @format.ColumnIndex = {
    null_pages: [true, false, false],
    min_values: [b"", f64_le(1.0), f64_le(10.0)],
    max_values: [b"", f64_le(5.0), f64_le(20.0)],
    boundary_order: Ascending,
    null_counts: None,
  }
  assert_eq(
    @format.prune_pages_by_column_index(ci_f64, Double, Eq(f64_le(0.0 / 0.0))),
    [1, 2],
  )
  assert_eq(
    @format.prune_pages_by_column_index(
      ci_f64,
      Double,
      Between(f64_le(6.0), f64_le(9.0)),
    ),
    [],
  )
  // Inverted Between [20, 1] -> empty
  assert_eq(
    @format.prune_pages_by_column_index(
      ci_f64,
      Double,
      Between(f64_le(20.0), f64_le(1.0)),
    ),
    [],
  )
  // Empty In -> empty
  assert_eq(@format.prune_pages_by_column_index(ci_f64, Double, In([])), [])

  // Int96 (undefined order) -> conservatively keeps all non-null pages
  let ci_i96 : @format.ColumnIndex = {
    null_pages: [true, false],
    min_values: [b"", Bytes::make(12, b'\x01')],
    max_values: [b"", Bytes::make(12, b'\x02')],
    boundary_order: Unordered,
    null_counts: None,
  }
  assert_eq(
    @format.prune_pages_by_column_index(
      ci_i96,
      Int96,
      Eq(Bytes::make(12, b'\xFF')),
    ),
    [1],
  )

  // FixedLenByteArray unsigned lexicographical pruning
  let ci_flba : @format.ColumnIndex = {
    null_pages: [false, false],
    min_values: [b"\x00\x01", b"\x80\x00"],
    max_values: [b"\x7F\xFF", b"\xFF\xFF"],
    boundary_order: Ascending,
    null_counts: None,
  }
  assert_eq(
    @format.prune_pages_by_column_index(
      ci_flba,
      FixedLenByteArray,
      GtEq(b"\x80\x00"),
    ),
    [1],
  )
  assert_eq(
    @format.prune_pages_by_column_index(
      ci_flba,
      FixedLenByteArray,
      Lt(b"\x80\x00"),
    ),
    [0],
  )

  // Malformed min/max bytes (wrong length for Int32) -> conservatively retained
  let ci_malformed : @format.ColumnIndex = {
    null_pages: [false],
    min_values: [b"\x01\x02"],
    max_values: [b"\x03\x04"],
    boundary_order: Unordered,
    null_counts: None,
  }
  assert_eq(
    @format.prune_pages_by_column_index(ci_malformed, Int32, Eq(i32_le(99))),
    [0],
  )
}

///|
test "corrupt Thrift list lengths in ColumnIndex and OffsetIndex fail cleanly without OOM" {
  // Claims 268,435,456 elements in a 7-byte payload across every list field
  let corrupt_ci_payloads : Array[Bytes] = [
    b"\x19\xF1\x80\x80\x80\x80\x01", // field 1: null_pages
     b"\x29\xF8\x80\x80\x80\x80\x01", // field 2: min_values
     b"\x39\xF8\x80\x80\x80\x80\x01", // field 3: max_values
     b"\x59\xF6\x80\x80\x80\x80\x01", // field 5: null_counts
  ]
  for payload in corrupt_ci_payloads {
    let rejected = try {
      ignore(@format.decode_column_index(payload))
      false
    } catch {
      @format.FormatError::Thrift(_) => true
      _ => false
    }
    assert_true(rejected)
  }

  let corrupt_oi_payloads : Array[Bytes] = [
    b"\x19\xFC\x80\x80\x80\x80\x01", // field 1: page_locations
     b"\x29\xF6\x80\x80\x80\x80\x01", // field 2: unencoded_byte_array_data_bytes
  ]
  for payload in corrupt_oi_payloads {
    let rejected = try {
      ignore(@format.decode_offset_index(payload))
      false
    } catch {
      @format.FormatError::Thrift(_) => true
      _ => false
    }
    assert_true(rejected)
  }
}
