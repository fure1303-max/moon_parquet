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
fn bytes_from_hex(hex : String) -> Bytes {
  let n = hex.length() / 2
  let out = FixedArray::make(n, b'\x00')
  let mut idx = 0
  let mut hi = -1
  for ch in hex {
    let b = ch.to_int().to_byte()
    let nib = hex_nibble(b)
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
test "zigzag i32 edge cases" {
  let cases : Array[(Int32, UInt32)] = [
    (0, 0U),
    (-1, 1U),
    (1, 2U),
    (-2, 3U),
    (2, 4U),
    (2147483647, 4294967294U),
    (-2147483648, 4294967295U),
  ]
  for pair in cases {
    let (signed, expected_u) = pair
    assert_eq(@thrift.zigzag_encode_i32(signed), expected_u)
    assert_eq(@thrift.zigzag_decode_i32(expected_u), signed)
  }
  // Round-trip via reader/writer
  let w = @thrift.CompactWriter::new()
  for pair in cases {
    w.write_i32(pair.0)
  }
  let r = @thrift.CompactReader::new(w.to_bytes())
  for pair in cases {
    assert_eq(r.read_i32(), pair.0)
  }
  assert_eq(r.remaining(), 0)
}

///|
test "zigzag i64 edge cases" {
  let cases : Array[(Int64, UInt64)] = [
    (0L, 0UL),
    (-1L, 1UL),
    (1L, 2UL),
    (-2L, 3UL),
    (9223372036854775807L, 18446744073709551614UL),
    (-9223372036854775808L, 18446744073709551615UL),
    (-123456789012345L, 246913578024689UL),
  ]
  for pair in cases {
    let (signed, expected_u) = pair
    assert_eq(@thrift.zigzag_encode_i64(signed), expected_u)
    assert_eq(@thrift.zigzag_decode_i64(expected_u), signed)
  }
  let w = @thrift.CompactWriter::new()
  for pair in cases {
    w.write_i64(pair.0)
  }
  let r = @thrift.CompactReader::new(w.to_bytes())
  for pair in cases {
    assert_eq(r.read_i64(), pair.0)
  }
  assert_eq(r.remaining(), 0)
}

///|
test "nested structs with large field-id deltas and out-of-order ids" {
  let w = @thrift.CompactWriter::new()
  // Field 1: i32
  w.write_field_header(I32, 1)
  w.write_i32(42)
  // Field 25 (delta = 24 > 15 -> delta=0 + zigzag field_id)
  w.write_field_header(Struct, 25)
  w.push_struct()
  w.write_bool_field(1, true)
  w.write_bool_field(2, false)
  w.write_field_header(Binary, 100)
  w.write_string("nested-deep")
  w.write_struct_stop()
  w.pop_struct()
  // Field 10 (negative delta = -15 -> delta=0 + zigzag field_id)
  w.write_field_header(I64, 10)
  w.write_i64(-999999999999L)
  w.write_struct_stop()

  let r = @thrift.CompactReader::new(w.to_bytes())
  assert_eq(r.read_field_header(), Some((@thrift.CompactType::I32, 1)))
  assert_eq(r.read_i32(), 42)
  assert_eq(r.read_field_header(), Some((@thrift.CompactType::Struct, 25)))
  r.push_struct()
  assert_eq(r.read_field_header(), Some((@thrift.CompactType::BoolTrue, 1)))
  assert_eq(r.read_field_header(), Some((@thrift.CompactType::BoolFalse, 2)))
  assert_eq(r.read_field_header(), Some((@thrift.CompactType::Binary, 100)))
  assert_eq(r.read_string(), "nested-deep")
  assert_eq(r.read_field_header(), None)
  r.pop_struct()
  assert_eq(r.read_field_header(), Some((@thrift.CompactType::I64, 10)))
  assert_eq(r.read_i64(), -999999999999L)
  assert_eq(r.read_field_header(), None)
  assert_eq(r.remaining(), 0)
}

///|
test "inline struct booleans vs list booleans and skip" {
  let w = @thrift.CompactWriter::new()
  // Field 1: inline bool true (no payload)
  w.write_bool_field(1, true)
  // Field 2: inline bool false (no payload)
  w.write_bool_field(2, false)
  // Field 3: list of 16 bools (size >= 15 triggers varint size, each elem is 1 byte)
  w.write_field_header(List, 3)
  w.write_list_header(BoolTrue, 16)
  for i in 0..<16 {
    w.write_bool(i % 2 == 0)
  }
  // Field 4: map<string, list<i32>>
  w.write_field_header(Map, 4)
  w.write_map_header(Binary, List, 2)
  w.write_string("a")
  w.write_list_header(I32, 2)
  w.write_i32(10)
  w.write_i32(-20)
  w.write_string("b")
  w.write_list_header(I32, 0)
  // Field 5: empty map (0x00 only)
  w.write_field_header(Map, 5)
  w.write_map_header(Binary, I32, 0)
  // Field 6: nested struct to skip
  w.write_field_header(Struct, 6)
  w.push_struct()
  w.write_field_header(Byte, 1)
  w.write_byte(b'\x7F')
  w.write_field_header(Double, 2)
  w.write_double(3.141592653589793)
  w.write_bool_field(3, true)
  w.write_struct_stop()
  w.pop_struct()
  // Field 7: sentinel string after all skipped fields
  w.write_field_header(Binary, 7)
  w.write_string("sentinel-ok")
  w.write_struct_stop()

  let data = w.to_bytes()
  // First verify skipping everything up to field 7 works cleanly
  let r = @thrift.CompactReader::new(data)
  let mut sentinel = ""
  while true {
    match r.read_field_header() {
      None => break
      Some((Binary, 7)) => sentinel = r.read_string()
      Some((typ, _)) => r.skip(typ)
    }
  }
  assert_eq(sentinel, "sentinel-ok")
  assert_eq(r.remaining(), 0)

  // Now read field 3 list of bools explicitly
  let r2 = @thrift.CompactReader::new(data)
  let bools : Array[Bool] = []
  while true {
    match r2.read_field_header() {
      None => break
      Some((List, 3)) => {
        let (et, sz) = r2.read_list_header()
        assert_eq(et, @thrift.CompactType::BoolTrue)
        assert_eq(sz, 16)
        for _ in 0..<sz {
          bools.push(r2.read_bool())
        }
      }
      Some((typ, _)) => r2.skip(typ)
    }
  }
  assert_eq(bools.length(), 16)
  assert_eq(bools[0], true)
  assert_eq(bools[1], false)
  assert_eq(bools[14], true)
  assert_eq(bools[15], false)
}

///|
test "ieee754 double bit exactness (little-endian)" {
  let values : Array[Double] = [
    0.0, -0.0, 1.0, -1.0, 3.141592653589793, 1.0e-308, 1.7976931348623157e308, @double.infinity,
    @double.neg_infinity,
  ]
  let w = @thrift.CompactWriter::new()
  for v in values {
    w.write_double(v)
  }
  let raw = w.to_bytes()
  // Verify 1.0 is little-endian: 00 00 00 00 00 00 F0 3F (at offset 16)
  assert_eq(raw[16], b'\x00')
  assert_eq(raw[22], b'\xF0')
  assert_eq(raw[23], b'\x3F')

  let r = @thrift.CompactReader::new(raw)
  for v in values {
    let got = r.read_double()
    assert_eq(got.reinterpret_as_uint64(), v.reinterpret_as_uint64())
  }
  assert_eq(r.remaining(), 0)
}

///|
test "parse real PyArrow Parquet FileMetaData Thrift blob" {
  // Real FileMetaData generated by pyarrow 27.0.0 for table {id: int32, name: string, score: float64} (3 rows)
  let hex = "1504194c35001806736368656d61150600150225021802696400150c250218046e616d6525004c1c000000150a2502180573636f7265001606191c193c26001c15021925060019180269641500160616840116840126083c1804030000001804010000001600280403000000180401000000111100191c150015001502003c29061926000600000026001c150c192506001918046e616d651500160616741674268c013c36022803626f621805616c696365111100191c150015001502003c161019061926020400000026001c150a1925060019180573636f72651500160616bc0116bc012680023c18080000000000000c401808000000000000f83f160028080000000000000c401808000000000000f83f111100191c150015001502003c29061926000600000016b4031606260816b40300191c180c4152524f573a736368656d6118b8022f2f2f2f2f2b414141414151414141414141414b41417741426741464141674143674141414141424241414d41414141434141494141414142414149414141414241414141414d4141414234414141414f414141414151414141436b2f2f2f2f414141424178414141414163414141414241414141414141414141464141414163324e76636d554142674149414159414267414141414141416744552f2f2f2f4141414242524141414141634141414142414141414141414141414541414141626d46745a5141414141414541415141424141414142414146414149414159414277414d414141414541415141414141414141424168414141414163414141414241414141414141414141434141414161575141414167414441414941416341434141414141414141414567414141414141414141413d3d001820706172717565742d6370702d6172726f772076657273696f6e2032372e302e30193c1c00001c00001c000000"
  let blob = bytes_from_hex(hex)
  assert_eq(blob.length(), 686)

  let r = @thrift.CompactReader::new(blob)
  let mut version = 0
  let schema_names : Array[String] = []
  let mut num_rows = 0L
  let mut num_row_groups = 0
  let mut created_by = ""
  while true {
    match r.read_field_header() {
      None => break
      Some((I32, 1)) => version = r.read_i32()
      Some((List, 2)) => {
        let (et, sz) = r.read_list_header()
        assert_eq(et, @thrift.CompactType::Struct)
        for _ in 0..<sz {
          r.push_struct()
          while true {
            match r.read_field_header() {
              None => break
              Some((Binary, 4)) => schema_names.push(r.read_string())
              Some((typ, _)) => r.skip(typ)
            }
          }
          r.pop_struct()
        }
      }
      Some((I64, 3)) => num_rows = r.read_i64()
      Some((List, 4)) => {
        let (et, sz) = r.read_list_header()
        assert_eq(et, @thrift.CompactType::Struct)
        num_row_groups = sz
        for _ in 0..<sz {
          r.skip(Struct)
        }
      }
      Some((Binary, 6)) => created_by = r.read_string()
      Some((typ, _)) => r.skip(typ)
    }
  }
  assert_eq(version, 2)
  assert_eq(schema_names, ["schema", "id", "name", "score"])
  assert_eq(num_rows, 3L)
  assert_eq(num_row_groups, 1)
  assert_eq(created_by, "parquet-cpp-arrow version 27.0.0")
  assert_eq(r.remaining(), 0)
}

///|
test "thrift error handling" {
  // UnexpectedEof on empty buffer
  let r1 = @thrift.CompactReader::new(b"")
  let e1 : Result[UInt32, @thrift.ThriftError] = Ok(r1.read_uvarint32()) catch {
    e => Err(e)
  }
  assert_true(e1 is Err(@thrift.UnexpectedEof))
  // Invalid compact type (15)
  let r2 = @thrift.CompactReader::new(b"\x1F")
  let e2 : Result[(@thrift.CompactType, Int32)?, @thrift.ThriftError] = Ok(
    r2.read_field_header(),
  ) catch {
    e => Err(e)
  }
  assert_true(e2 is Err(@thrift.InvalidCompactType(_)))
  // Varint32 overflow (5th byte has high bits)
  let r3 = @thrift.CompactReader::new(b"\xFF\xFF\xFF\xFF\x10")
  let e3 : Result[UInt32, @thrift.ThriftError] = Ok(r3.read_uvarint32()) catch {
    e => Err(e)
  }
  assert_true(e3 is Err(@thrift.VarintOverflow))
  // StackUnderflow
  let r4 = @thrift.CompactReader::new(b"")
  let e4 : Result[Unit, @thrift.ThriftError] = Ok(r4.pop_struct()) catch {
    e => Err(e)
  }
  assert_true(e4 is Err(@thrift.StackUnderflow))
}
