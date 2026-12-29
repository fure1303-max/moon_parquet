///|
fn z_hex_nib(c : Byte) -> Int32 {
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
fn z_from_hex(hex : String) -> Bytes {
  let n = hex.length() / 2
  let out = FixedArray::make(n, b'\x00')
  let mut idx = 0
  let mut hi = -1
  for ch in hex {
    let nib = z_hex_nib(ch.to_int().to_byte())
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
test "codec thrift id round-trip for Zstd and Lz4Raw" {
  assert_eq(@compression.Codec::Zstd.to_thrift_id(), 6)
  assert_eq(@compression.Codec::Lz4Raw.to_thrift_id(), 7)
  assert_eq(@compression.Codec::from_thrift_id(6), @compression.Codec::Zstd)
  assert_eq(@compression.Codec::from_thrift_id(7), @compression.Codec::Lz4Raw)
  // Ensure existing codecs remain untouched
  assert_eq(@compression.Codec::Uncompressed.to_thrift_id(), 0)
  assert_eq(@compression.Codec::Snappy.to_thrift_id(), 1)
  assert_eq(@compression.Codec::Gzip.to_thrift_id(), 2)
}

///|
test "xxhash64 official reference test vectors" {
  // Standard Yann Collet xxHash64 test vectors
  assert_eq(@compression.xxhash64(b""), 0xEF46DB3751D8E999UL)
  assert_eq(@compression.xxhash64(b"", seed=0x9E3779B1UL), 0xAC75FDA2929B17EFUL)
  assert_eq(
    @compression.xxhash64(b"", seed=0x9E3779B185EBCA87UL),
    0x6EC6D05F61C7E7A7UL,
  )
  assert_eq(@compression.xxhash64(b"a"), 0xD24EC4F1A98C6E5BUL)
  assert_eq(@compression.xxhash64(b"hello"), 0x26C7827D889F6DA3UL)
  assert_eq(@compression.xxhash64(b"123456789"), 0x8CB841DB40E6AE83UL)
  // Exact 32-byte boundary (exercises 4-lane loop with 0 tail)
  let b32 = b"0123456789abcdef0123456789abcdef"
  assert_eq(@compression.xxhash64(b32), 0x642A94958E71E6C5UL)
  // 45 bytes (exercises 32-byte loop + 8-byte + 4-byte + 1-byte tail paths)
  let b45 = b"0123456789abcdef0123456789abcdef0123456789abc"
  assert_eq(@compression.xxhash64(b45), 0xFC9BC401C0E4CFF3UL)
}

///|
test "lz4_raw decompress real PyArrow 27.0.0 vectors" {
  // Empty (both b"" and liblz4's b"\x00")
  assert_eq(@compression.lz4_raw_decompress(b""), b"")
  assert_eq(@compression.lz4_raw_decompress(z_from_hex("00")), b"")
  // "hello moon_parquet!"
  assert_eq(
    @compression.lz4_raw_decompress(
      z_from_hex("F00468656C6C6F206D6F6F6E5F7061727175657421"),
    ),
    b"hello moon_parquet!",
  )
  // 'A' * 500 (overlapping RLE match copy)
  assert_eq(
    @compression.lz4_raw_decompress(z_from_hex("1F410100FFDC504141414141")),
    Bytes::make(500, b'A'),
  )
  // Repeated sentence x30
  let rep30 = b"Apache Parquet columnar storage on MoonBit Wasm! ".repeat(30)
  assert_eq(
    @compression.lz4_raw_decompress(
      z_from_hex(
        "FF22417061636865205061727175657420636F6C756D6E61722073746F72616765206F6E204D6F6F6E426974205761736D21203100FFFFFFFFFF7A5061736D2120",
      ),
    ),
    rep30,
  )
  // Prose x3
  let prose = b"The quick brown fox jumps over the lazy dog. Apache Parquet is a columnar storage format designed for efficient analytical queries across large datasets in MoonBit Wasm! Compression codecs include Zstandard (RFC 8878), LZ4_RAW, Snappy, and Gzip. Row 001: alice@example.com, score=98.5, region=us-east-1, active=true.\n"
  let lz4_prose3 = z_from_hex(
    "FFFF2F54686520717569636B2062726F776E20666F78206A756D7073206F76657220746865206C617A7920646F672E204170616368652050617271756574206973206120636F6C756D6E61722073746F7261676520666F726D61742064657369676E656420666F7220656666696369656E7420616E616C79746963616C2071756572696573206163726F7373206C6172676520646174617365747320696E204D6F6F6E426974205761736D2120436F6D7072657373696F6E20636F6465637320696E636C756465205A7374616E6461726420285246432038383738292C204C5A345F5241572C20536E617070792C20616E6420477A69702E20526F77203030313A20616C696365406578616D706C652E636F6D2C2073636F72653D39382E352C20726567696F6E3D75732D656173742D312C206163746976653D747275652E0A3D01FFFF64507275652E0A",
  )
  assert_eq(@compression.lz4_raw_decompress(lz4_prose3), prose.repeat(3))
}

///|
test "lz4_raw compress round-trip and real compression ratio" {
  let samples : Array[Bytes] = [
    b"",
    b"x",
    b"short12bytes",
    b"hello moon_parquet!",
    Bytes::make(500, b'A'),
    b"Apache Parquet columnar storage on MoonBit Wasm! ".repeat(50),
    Bytes::makei(4096, fn(i) { ((i * 31 + 17) & 0xFF).to_byte() }),
    Bytes::make(70000, b'Z') + b"TAIL_MARKER_1234567890",
  ]
  for s in samples {
    let comp = @compression.compress(@compression.Codec::Lz4Raw, s)
    let decomp = @compression.decompress(
      @compression.Codec::Lz4Raw,
      comp,
      uncompressed_size=s.length(),
    )
    assert_eq(decomp, s)
  }
  let rep = b"Apache Parquet columnar storage on MoonBit Wasm! ".repeat(50)
  let comp_rep = @compression.lz4_raw_compress(rep)
  assert_true(comp_rep.length() < rep.length() / 10)
}

///|
test "lz4_raw error handling on truncated and invalid offsets" {
  // Truncated literal payload (token says 15 literals, 0 bytes follow)
  let r1 : Result[Bytes, @compression.CompressionError] = Ok(
    @compression.lz4_raw_decompress(z_from_hex("F0")),
  ) catch {
    e => Err(e)
  }
  assert_true(r1 is Err(@compression.UnexpectedEof))

  // Zero offset (invalid)
  let r2 : Result[Bytes, @compression.CompressionError] = Ok(
    @compression.lz4_raw_decompress(z_from_hex("40414243440000")),
  ) catch {
    e => Err(e)
  }
  assert_true(r2 is Err(@compression.InvalidOffset(0)))

  // Offset larger than output so far
  let r3 : Result[Bytes, @compression.CompressionError] = Ok(
    @compression.lz4_raw_decompress(z_from_hex("40414243441000")),
  ) catch {
    e => Err(e)
  }
  assert_true(r3 is Err(@compression.InvalidOffset(16)))
}

///|
test "zstd decompress real PyArrow 27.0.0 vectors (levels 1, 3, 9, 19)" {
  // Empty frame (level 1/3/9/19)
  assert_eq(@compression.zstd_decompress(z_from_hex("28B52FFD2000010000")), b"")
  // Short raw block ("hello moon_parquet!")
  assert_eq(
    @compression.zstd_decompress(
      z_from_hex("28B52FFD201399000068656C6C6F206D6F6F6E5F7061727175657421"),
    ),
    b"hello moon_parquet!",
  )
  // 'A' * 500 (level 3 & level 19 compressed blocks with repeat match)
  let a500 = Bytes::make(500, b'A')
  assert_eq(
    @compression.zstd_decompress(
      z_from_hex("28B52FFD60F4004D00001041410100EF2AC002"),
    ),
    a500,
  )
  assert_eq(
    @compression.zstd_decompress(
      z_from_hex("28B52FFD60F40045000008410100F02A1002"),
    ),
    a500,
  )
  // Repeated sentence x30 (level 3 raw literals + level 19 Huffman literals!)
  let rep30 = b"Apache Parquet columnar storage on MoonBit Wasm! ".repeat(30)
  assert_eq(
    @compression.zstd_decompress(
      z_from_hex(
        "28B52FFD60BE04D501001403417061636865205061727175657420636F6C756D6E61722073746F72616765206F6E204D6F6F6E426974205761736D21200100A118FD1514",
      ),
    ),
    rep30,
  )
  assert_eq(
    @compression.zstd_decompress(
      z_from_hex(
        "28B52FFD60BE04BD010012430B11A0BB01C2D16BEA24B1B87EBC50F9D00F6B07CB617927A1BBE3BACF83BCEDCEA8EBA935EF7C8D913C914116020100A118FD1514",
      ),
    ),
    rep30,
  )
  // 1-stream Huffman + FSE-compressed Huffman weights (rng_text_200, level 3)
  let rng200_raw = z_from_hex(
    "6c6b3f71636b67366d79707962756474763236646c676a2169653f633f6966686f62726d69366b67660a706464643976697136786d682c367564773270746d77776c64776163646b2164676c746f2e6f737877696c686177732c736870683969693f3f21636e61202161726975616e7169617564656c2c79676565382c3977743774656e73666c776e6768667931766174616661636d3063736572356c636566656d743279206b35746763696674386335777574726f306573666b757879710a6d30777565766177",
  )
  let rng200_comp = z_from_hex(
    "28B52FFD20C8050500820C271C702576C8AF10F6C06ED2705B1205A87A0D512865F83A8C870AAF2002AF0ECB2FA080998F742B72A1342EFF50045FAD981F6E300D87BC58BDA3E1A80AA874A9AB13305763C9BF151376017F842030B3493C5EA9CD242ABBD161A0891A52EA46DAD222115FDBEB7FA202A0F8633BB855FAFBFEA12FC6AF4444830F62DA417677112CE650C3A6A0B4D54925EE6180BD4586E32B0B73991031A798E45E00",
  )
  assert_eq(@compression.zstd_decompress(rng200_comp), rng200_raw)

  // 4-stream Huffman + FSE-compressed Huffman weights (prose, level 9)
  let prose = b"The quick brown fox jumps over the lazy dog. Apache Parquet is a columnar storage format designed for efficient analytical queries across large datasets in MoonBit Wasm! Compression codecs include Zstandard (RFC 8878), LZ4_RAW, Snappy, and Gzip. Row 001: alice@example.com, score=98.5, region=us-east-1, active=true.\n"
  let prose_l9 = z_from_hex(
    "28B52FFD603D00CD070056533B2400AFB60DDB0C91247EFB70251F5B2B8B5621D315DDB8F9FC4BDED05F98DF5155B5404D0830002C003500BCAECFD8A4C7561DDF7A97CFC2F8F0AC289C1E7FA25DD76C903D2BEE9C977D4FD2A37866296F98E58957287D966725226DD7E14DDF2E1B1DAE67C4C8DEBDACF09DCAF92C67A8D4691836BC6BA94A2994FCCA1669E7BA438997F28C301B86AF867734D3840DE28EE41191209834DC19800C20E8908588C017E36AE87AF25C8F29956BD5DB6A77F2242DE40152A3E44E1502004F3E768EBCA85378A7B1708DB9E8E768AB51F29D82073A7024AFEA3BD2AA27D9246126135229C32334188C6336F267D20200D65111E104F30C",
  )
  assert_eq(@compression.zstd_decompress(prose_l9), prose)

  // 4-stream Huffman + LZ77 matches (prose x3, level 19)
  let prose3_l19 = z_from_hex(
    "28B52FFD60B702E5070026533A1F207573FFEFBED5643DDAB026EFC25256A19ACC8E5FF7353A20D600C1015F0130002D0034004DE7E546ACC26EDFCF77CA1524B772EEB4CD1CA7AE762795169E3BF49243FD9961D5F3515B8FA2969C7FDAABA07307134D797C9F94E7D275E74B2EFC9C2DDB7EF2935C4187DB1E25C18D7B1AF9B567597CC7F17A93DDE962B2ADF3B53225C93F91B26CE3E553C661D91C34934F832A515587442C823BB92E2E9D9AB3ABB03576DD1EFBCDC932C31AF200363773FA1EB103008AABA40C0E3DDAF6938140E732615646EC77B1FC84A02A058365B7F909EB4631CCB01D7183DB83FB85A150B8A82DA7B2170400CE1DA055C50228D65111E104F30C",
  )
  assert_eq(@compression.zstd_decompress(prose3_l19), prose.repeat(3))

  // DNA 400 bytes (1-stream Huffman + FSE compressed sequences, level 3)
  let dna_raw = z_from_hex(
    "54414347474343475443434754474343544143545441434341414741544743415443414747414341544141475443434754414343544147475441434341414747414143434143434754474347544143474741435454414354474147545447475441414343544341544141434747434741544341415441434741434343544143544147435454414141544143414141474754474743414141474141414754434747544341435441434154414347544143415447474754434143544143545447435454414354544343475441435441414343544743434147414754434354414747474747474347474354544343474143434754414147414143435441474754414354544143415443434754414347414743475447474154414347544743435443475441414143474741415441434747414347544743434141434754474747544341475447434754434347474743544743434754474347414147415441434741414341544743474141414754414343414143474143434154474347544143434741434754414347544147474743434354474343",
  )
  let dna_comp = z_from_hex(
    "28B52FFD609000A5040082860806E00F65250121E59521A8E552DE3BADAD20618C2F9EA8C084D2E408C5C7E596C60140A881A29D8216F637300262984B1F10A83B632C6AC0A5B8A0B0D9B11B6327D3E698537EBF19BB85C0B4D6771F112F65F721F0E2C02F7748B8468FF581D53AC61F89442C80795549BFE6EFFFDD295776A91086D5B60E4D51BFFFE9EB1576F2503ACC1BD73B3E0E39F88D1E519D9D1A",
  )
  assert_eq(@compression.zstd_decompress(dna_comp), dna_raw)
}

///|
test "zstd compress round-trip, multi-block, and strong compression ratio" {
  let samples : Array[Bytes] = [
    b"",
    b"a",
    b"hello moon_parquet!",
    Bytes::make(500, b'A'),
    b"Apache Parquet columnar storage on MoonBit Wasm! ".repeat(50),
    Bytes::makei(4096, fn(i) { ((i * 31 + 17) & 0xFF).to_byte() }),
    // Multi-block (> 128 KiB) mixing repetitive + structured data
    b"row_id=0001,region=us-east-1,status=OK,amount=1234.56\n".repeat(3000),
    // Multi-block uniform RLE (> 128 KiB)
    Bytes::make(160000, b'Q'),
  ]
  for s in samples {
    let comp = @compression.compress(@compression.Codec::Zstd, s)
    let decomp = @compression.decompress(
      @compression.Codec::Zstd,
      comp,
      uncompressed_size=s.length(),
    )
    assert_eq(decomp, s)
  }
  // Verify strong compression on repetitive data (< 20% of raw size!)
  let rep = b"Apache Parquet columnar storage on MoonBit Wasm! ".repeat(50)
  let comp_rep = @compression.zstd_compress(rep)
  assert_true(comp_rep.length() < rep.length() / 5)
  // Verify multi-block RLE compresses 160 KiB to < 30 bytes!
  let comp_rle = @compression.zstd_compress(Bytes::make(160000, b'Q'))
  assert_true(comp_rle.length() < 30)
}

///|
test "zstd multi-frame and skippable frames" {
  let f1 = @compression.zstd_compress(b"Frame One! ")
  let f2 = @compression.zstd_compress(b"Frame Two! ".repeat(20))
  // Skippable frame with magic 0x184D2A55 and 4-byte payload "SKIP"
  let skip = z_from_hex("552A4D1804000000534B4950")
  let combined = skip + f1 + skip + f2 + skip
  let decoded = @compression.zstd_decompress(combined)
  assert_eq(decoded, b"Frame One! " + b"Frame Two! ".repeat(20))
}

///|
test "zstd checksum mismatch, corrupt magic, and dictionary rejection" {
  // Corrupt last byte (checksum byte) of a compressed frame
  let comp = @compression.zstd_compress(b"verify xxhash64 checksum!")
  let bad = FixedArray::makei(comp.length(), fn(i) {
    if i == comp.length() - 1 {
      (comp[i].to_int() ^ 0xFF).to_byte()
    } else {
      comp[i]
    }
  })
  let r_ck : Result[Bytes, @compression.CompressionError] = Ok(
    @compression.zstd_decompress(Bytes::from_array(bad[:])),
  ) catch {
    e => Err(e)
  }
  assert_true(r_ck is Err(@compression.CrcMismatch(_)))

  // Invalid magic
  let r_magic : Result[Bytes, @compression.CompressionError] = Ok(
    @compression.zstd_decompress(z_from_hex("DEADBEEF00000000")),
  ) catch {
    e => Err(e)
  }
  assert_true(r_magic is Err(@compression.CorruptData(_)))

  // Non-zero Dictionary_ID flag (fhd = 0x21 -> single_segment=1, dict_id_flag=1)
  let r_dict : Result[Bytes, @compression.CompressionError] = Ok(
    @compression.zstd_decompress(z_from_hex("28B52FFD210700010000")),
  ) catch {
    e => Err(e)
  }
  assert_true(r_dict is Err(@compression.CorruptData(_)))

  // Reserved bit set in FHD (bit 3 = 0x08)
  let r_res : Result[Bytes, @compression.CompressionError] = Ok(
    @compression.zstd_decompress(z_from_hex("28B52FFD2800010000")),
  ) catch {
    e => Err(e)
  }
  assert_true(r_res is Err(@compression.CorruptData(_)))

  // Corrupt 15-byte frame claiming 200 MiB Frame_Content_Size must NOT OOM
  // FHD = 0xA0 (4-byte FCS, single_segment=1), FCS = 0x0BEBC200 (200,000,000)
  let r_oom : Result[Bytes, @compression.CompressionError] = Ok(
    @compression.zstd_decompress(z_from_hex("28B52FFDA000C2EB0B0100")),
  ) catch {
    e => Err(e)
  }
  assert_true(r_oom is Err(@compression.UnexpectedEof))
}

///|
test "zstd direct Huffman weights, RLE literals + RLE FSE, and window descriptor + 8-byte FCS" {
  // 1. Direct Huffman weights (header=0x82 >= 128), verified against PyArrow libzstd
  let direct_frame = z_from_hex(
    "28b52ffd2020750000028202820210e9988ee9988e0100",
  )
  let expected_direct = b"\x01\x02\x03\x01\x01\x03\x02\x01".repeat(4)
  assert_eq(@compression.zstd_decompress(direct_frame), expected_direct)

  // 2. RLE_Literals_Block + RLE_Mode FSE (LL=RLE, OF=RLE, ML=RLE), verified against PyArrow libzstd
  let rle_fse_frame = z_from_hex("28b52ffd2012450000115a025401020510")
  assert_eq(@compression.zstd_decompress(rle_fse_frame), Bytes::make(18, b'Z'))

  // 3. Non-single-segment Window_Descriptor + 8-byte FCS + xxHash64 Content_Checksum
  let raw_w8 = b"Window descriptor + 8-byte FCS + xxHash64 checksum verification!"
  let cksum = (@compression.xxhash64(raw_w8) & 0xFFFFFFFFUL).to_uint()
  let buf = @buffer.Buffer(capacity=128)
  buf.write_uint_le(0xFD2FB528U)
  buf.write_byte(b'\xC4') // fcs_flag=3 (8-byte), single_segment=0, checksum=1
  buf.write_byte(b'\x00') // window_descriptor = 0 (window_size = 1024)
  buf.write_uint64_le(raw_w8.length().to_uint64())
  let bh = 1 | (0 << 1) | (raw_w8.length() << 3)
  buf.write_byte((bh & 0xFF).to_byte())
  buf.write_byte(((bh >> 8) & 0xFF).to_byte())
  buf.write_byte(((bh >> 16) & 0xFF).to_byte())
  buf.write_bytesview(raw_w8[:])
  buf.write_uint_le(cksum)
  assert_eq(@compression.zstd_decompress(buf.to_bytes()), raw_w8)
}
