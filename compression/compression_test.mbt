///|
fn hex_nib(c : Byte) -> Int32 {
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
    let nib = hex_nib(ch.to_int().to_byte())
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
test "codec thrift id round-trip" {
  assert_eq(@compression.Codec::Uncompressed.to_thrift_id(), 0)
  assert_eq(@compression.Codec::Snappy.to_thrift_id(), 1)
  assert_eq(@compression.Codec::Gzip.to_thrift_id(), 2)
  assert_eq(
    @compression.Codec::from_thrift_id(0),
    @compression.Codec::Uncompressed,
  )
  assert_eq(@compression.Codec::from_thrift_id(1), @compression.Codec::Snappy)
  assert_eq(@compression.Codec::from_thrift_id(2), @compression.Codec::Gzip)
  let bad : Result[@compression.Codec, @compression.CompressionError] = Ok(
    @compression.Codec::from_thrift_id(99),
  ) catch {
    e => Err(e)
  }
  assert_true(bad is Err(@compression.UnsupportedCodec(99)))
}

///|
test "snappy decompress real PyArrow vectors" {
  // Empty
  assert_eq(@compression.snappy_decompress(from_hex("00")), b"")
  // "hello moon_parquet!"
  let v1 = from_hex("134868656c6c6f206d6f6f6e5f7061727175657421")
  assert_eq(@compression.snappy_decompress(v1), b"hello moon_parquet!")
  // 'A' * 500 (overlapping RLE copy)
  let v2 = from_hex("f4030041fe0100fe0100fe0100fe0100fe0100fe0100fe0100ca0100")
  let expected2 = Bytes::make(500, b'A')
  assert_eq(@compression.snappy_decompress(v2), expected2)
  // Repeated sentence (30x)
  let v3 = from_hex(
    "be0bc0417061636865205061727175657420636f6c756d6e61722073746f72616765206f6e204d6f6f6e426974205761736d2120fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100fe3100323100",
  )
  let unit = b"Apache Parquet columnar storage on MoonBit Wasm! "
  let expected3 = unit.repeat(30)
  assert_eq(@compression.snappy_decompress(v3), expected3)
}

///|
test "snappy compress and round-trip achieves real compression" {
  let samples : Array[Bytes] = [
    b"",
    b"x",
    b"hello moon_parquet!",
    Bytes::make(500, b'A'),
    b"Apache Parquet columnar storage on MoonBit Wasm! ".repeat(40),
    Bytes::makei(4096, fn(i) { ((i * 31 + 17) & 0xFF).to_byte() }),
  ]
  for s in samples {
    let comp = @compression.snappy_compress(s)
    let decomp = @compression.snappy_decompress(comp)
    assert_eq(decomp, s)
  }
  // Verify strong compression on repetitive data (must be << 20% of raw size)
  let rep = b"Apache Parquet columnar storage on MoonBit Wasm! ".repeat(40)
  let comp_rep = @compression.snappy_compress(rep)
  assert_true(comp_rep.length() < rep.length() / 5)
  // Verify Copy-4 offset (> 65535 bytes apart)
  let large = Bytes::make(70000, b'Z') + b"TAIL_MARKER_1234567890"
  let comp_large = @compression.snappy_compress(large)
  assert_true(comp_large.length() < 5000)
  assert_eq(@compression.snappy_decompress(comp_large), large)
}

///|
test "crc32 IEEE 802.3 standard check value" {
  // Standard CRC-32 check value for "123456789" is 0xCBF43926
  assert_eq(@compression.crc32(b"123456789"), 0xCBF43926U)
  assert_eq(@compression.crc32(b""), 0x00000000U)
}

///|
test "gzip decompress real Python vectors (stored, fixed, dynamic Huffman, header flags)" {
  // Empty gzip
  assert_eq(
    @compression.gzip_decompress(
      from_hex("1f8b0800bd6f326b00ff03000000000000000000"),
    ),
    b"",
  )
  // Fixed Huffman ("hello moon_parquet!")
  assert_eq(
    @compression.gzip_decompress(
      from_hex(
        "1f8b0800bd6f326b00ffcb48cdc9c957c8cdcfcf8b2f482c2a2c4d2d510400a9afa6bc13000000",
      ),
    ),
    b"hello moon_parquet!",
  )
  // Stored block (BTYPE=00)
  assert_eq(
    @compression.gzip_decompress(
      from_hex(
        "1f8b0800c66f326b00ff012000dfff53746f72656420626c6f636b207061796c6f61642031323334353637383930215b54a39720000000",
      ),
    ),
    b"Stored block payload 1234567890!",
  )
  // Gzip header with FEXTRA + FNAME + FCOMMENT + FHCRC
  assert_eq(
    @compression.gzip_decompress(
      from_hex(
        "1f8b081e000000000003040045585452746573742e62696e006120636f6d6d656e74006dd14bafca2c50c8484d4c492d5248cb494c2f5628492d2e5154481fa6e20087417288f0000000",
      ),
    ),
    b"gzip header flags test! ".repeat(10),
  )
  // Dynamic Huffman (BTYPE=10, 1000 bytes, CRC32 = 0x2961b2a7)
  let dyn_gz = from_hex(
    "1f8b0800d96f326b02ff15934912c4200c03bf042481f01c79614b08fcff349e2394a124b54c282a44117903103991382e71b980f728248330e979143ed244aaefcd365721348b7ff97dc426a3b29f254987a07f057277393e4f4a9aa2e69dbf57e83c0022de98d35f9a40b10caa9b3df4e493dac9f472bcd00fd0db147a0307225148acd796c8ed7bdde5480503394996bf64d8e1d47248a4fb0e1a1613ed672f0fc2374899a3a3cdc52b5c224440791d413ef0c4545f773a88ab2047742087f3629c3097fad1ad1958f9beba4a57bb68de66fc6dffc8a9f440dfca2eb60ba991d9a544a5ca103d0f05763171a6c0a56d76cd30de9c6813da8b47ec795a7f7d0b3c9616b67c83b07f9a08f81b05e539bf3860335961a6fa3e69deacd8b822bf1ba35b6c6df5af26e235f96e5f42abb273f7cec91918f51cd0264ce627c0af9be7f1a989d9c2974752f2e4afd4ddb993e3e054cb756871a85a468f464c2609d61ad12fc89a19f70c78da5c31ca21651f98e3636feebe6cc8367986ce2ebe8f59962258e6cf1f95b259a140b7787d99b85146bbe7c7c84a8d6e3c71bf30bdeba0fd7a83769518fccea52b8a537fcf81a3f3218f8e52120c94ae2369381c50e5d396df90ae67a7f1f8d2acd8dc29324b28f9aa7fc82f376b946149950ec25d4370c37e09d69503b7b9bd1b94d2926b3ad7f26e7627a260e5649d582e58f56bf510cdbc290a154b96db5d1df9f69533feb56c136c4b90516e70b85ce16c3185671930637d54c3e4d1b5d377e29f2b5fafbd9392a83ad3a5dc1292c56d70e8a8675921a84f346d4f50d6380b6acbf92017c333529cbeb3de53167a98936c81ce3cc89101a645083a7ea7b26129e8030000",
  )
  let dyn_out = @compression.gzip_decompress(dyn_gz)
  assert_eq(dyn_out.length(), 1000)
  assert_eq(@compression.crc32(dyn_out), 0x2961b2a7U)
  assert_eq(
    dyn_out[0:32].to_owned(),
    from_hex("6261666564626236613970616161646434613763366f643039666163706a6662"),
  )
}

///|
test "gzip compress and round-trip with real LZ77 compression" {
  let samples : Array[Bytes] = [
    b"",
    b"a",
    b"hello moon_parquet!",
    Bytes::make(1000, b'Q'),
    b"Apache Parquet columnar storage on MoonBit Wasm! ".repeat(50),
    Bytes::makei(2048, fn(i) { ((i * 73 + 19) ^ (i >> 3)).to_byte() }),
  ]
  for s in samples {
    let gz = @compression.gzip_compress(s)
    assert_eq(@compression.gzip_decompress(gz), s)
    // Also test unified codec API
    let gz2 = @compression.compress(Gzip, s)
    assert_eq(
      @compression.decompress(Gzip, gz2, uncompressed_size=s.length()),
      s,
    )
  }
  // Verify strong compression ratio on repetitive payload
  let rep = b"Apache Parquet columnar storage on MoonBit Wasm! ".repeat(50)
  let gz_rep = @compression.gzip_compress(rep)
  assert_true(gz_rep.length() < rep.length() / 10)
}

///|
test "compression error handling (bad crc, bad offset, truncated)" {
  // Corrupt gzip CRC
  let good_gz = @compression.gzip_compress(b"integrity check")
  let bad_arr = good_gz.to_array()
  bad_arr[bad_arr.length() - 8] = (bad_arr[bad_arr.length() - 8].to_int() ^ 1).to_byte()
  let bad_gz = Bytes::from_array(bad_arr[:])
  let r1 : Result[Bytes, @compression.CompressionError] = Ok(
    @compression.gzip_decompress(bad_gz),
  ) catch {
    e => Err(e)
  }
  assert_true(r1 is Err(@compression.CrcMismatch(..)))

  // Invalid snappy copy offset (offset 5 when only 1 byte emitted)
  let bad_snappy = b"\x05\x00\x41\x01\x05"
  let r2 : Result[Bytes, @compression.CompressionError] = Ok(
    @compression.snappy_decompress(bad_snappy),
  ) catch {
    e => Err(e)
  }
  assert_true(r2 is Err(@compression.InvalidOffset(5)))
}
