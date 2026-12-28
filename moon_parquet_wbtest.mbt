///|
test "internal value comparison and statistics encoding invariants" {
  assert_eq(compare_values(Value::Int32(10), Value::Int64(10L)), Some(0))
  assert_eq(compare_values(Value::Int32(9), Value::Double(9.5)), Some(-1))
  assert_eq(compare_values(Value::Null, Value::Int32(1)), None)
  assert_eq(
    compare_values(Value::String("abc"), Value::String("abd")),
    Some(-1),
  )
  assert_eq(
    compare_values(Value::Binary(b"\x01\xff"), Value::Binary(b"\x01\x80")),
    Some(1),
  )
}
