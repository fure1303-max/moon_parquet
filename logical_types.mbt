///|
/// Pure-MoonBit Parquet Logical Types: calendar dates, ISO-8601 timestamps/times,
/// arbitrary-precision two's-complement decimals, UUIDs, narrow signed/unsigned
/// integers, unified formatting, and typed `TableBuilder` extensions.

///|
fn floor_div_i64(a : Int64, b : Int64) -> Int64 {
  let q = a / b
  let r = a % b
  if r != 0L && (r < 0L) != (b < 0L) {
    q - 1L
  } else {
    q
  }
}

///|
fn floor_mod_i64(a : Int64, b : Int64) -> Int64 {
  let r = a % b
  if r < 0L {
    r + (if b < 0L { -b } else { b })
  } else {
    r
  }
}

///|
fn write_zero_padded_u64(
  sb : StringBuilder,
  value : UInt64,
  width : Int32,
) -> Unit {
  let s = value.to_string()
  let pad = width - s.length()
  for _ in 0..<pad {
    sb.write_char('0')
  }
  sb.write_string(s)
}

///|
fn write_zero_padded_i64(
  sb : StringBuilder,
  value : Int64,
  width : Int32,
) -> Unit {
  if value < 0L {
    sb.write_char('-')
    let mag = 0UL - value.reinterpret_as_uint64()
    write_zero_padded_u64(sb, mag, width)
  } else {
    write_zero_padded_u64(sb, value.reinterpret_as_uint64(), width)
  }
}

///|
/// Convert Parquet `DATE` (`INT32` days since 1970-01-01) to an ISO-8601
/// `YYYY-MM-DD` string using Howard Hinnant's exact `civil_from_days` algorithm.
/// Handles leap years (including century rules) and negative pre-1970 epochs.
pub fn days_since_epoch_to_iso(days : Int32) -> String {
  let z = days.to_int64() + 719468L
  let era = (if z >= 0L { z } else { z - 146096L }) / 146097L
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let y = yoe + era * 400L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = doy - (153L * mp + 2L) / 5L + 1L
  let m = mp + (if mp < 10L { 3L } else { -9L })
  let year = y + (if m <= 2L { 1L } else { 0L })
  let sb = StringBuilder()
  write_zero_padded_i64(sb, year, 4)
  sb.write_char('-')
  write_zero_padded_i64(sb, m, 2)
  sb.write_char('-')
  write_zero_padded_i64(sb, d, 2)
  sb.to_string()
}

///|
fn is_leap_year(year : Int64) -> Bool {
  (year % 4L == 0L && year % 100L != 0L) || year % 400L == 0L
}

///|
fn days_in_month(year : Int64, month : Int64) -> Int64 {
  match month {
    1L | 3L | 5L | 7L | 8L | 10L | 12L => 31L
    4L | 6L | 9L | 11L => 30L
    2L => if is_leap_year(year) { 29L } else { 28L }
    _ => 0L
  }
}

///|
fn parse_ascii_digits_i64(
  s : String,
  start : Int32,
  end : Int32,
) -> Int64 raise ParquetError {
  if start >= end {
    raise InvalidArgument("empty integer segment in ISO date: " + s)
  }
  let mut acc = 0L
  for i in start..<end {
    let ch = s[i].to_int()
    if ch < 48 || ch > 57 {
      raise InvalidArgument("invalid digit in ISO date: " + s)
    }
    acc = acc * 10L + (ch - 48).to_int64()
  }
  acc
}

///|
/// Parse an ISO-8601 `YYYY-MM-DD` (or `-YYYY-MM-DD`) calendar date string into
/// Parquet `DATE` (`INT32` days since 1970-01-01) using Howard Hinnant's
/// `days_from_civil` algorithm.
pub fn iso_to_days_since_epoch(iso : String) -> Int32 raise ParquetError {
  let len = iso.length()
  if len < 10 {
    raise InvalidArgument("invalid ISO date (expected YYYY-MM-DD): " + iso)
  }
  let neg = iso[0].to_int() == 45 // '-'
  let year_start = if neg { 1 } else { 0 }
  // Find first '-' after year_start
  let mut dash1 = -1
  for i in year_start..<len {
    if iso[i].to_int() == 45 {
      dash1 = i
      break
    }
  }
  if dash1 < year_start + 4 || dash1 + 6 != len || iso[dash1 + 3].to_int() != 45 {
    raise InvalidArgument(
      "invalid ISO date format (expected YYYY-MM-DD): " + iso,
    )
  }
  let year_abs = parse_ascii_digits_i64(iso, year_start, dash1)
  let year = if neg { -year_abs } else { year_abs }
  let m = parse_ascii_digits_i64(iso, dash1 + 1, dash1 + 3)
  let d = parse_ascii_digits_i64(iso, dash1 + 4, dash1 + 6)
  if m < 1L || m > 12L {
    raise InvalidArgument("month out of range in ISO date: " + iso)
  }
  let dim = days_in_month(year, m)
  if d < 1L || d > dim {
    raise InvalidArgument("day out of range in ISO date: " + iso)
  }
  let y = year - (if m <= 2L { 1L } else { 0L })
  let era = (if y >= 0L { y } else { y - 399L }) / 400L
  let yoe = y - era * 400L
  let doy = (153L * (m + (if m > 2L { -3L } else { 9L })) + 2L) / 5L + d - 1L
  let doe = yoe * 365L + yoe / 4L - yoe / 100L + doy
  let days = era * 146097L + doe - 719468L
  if days < -2147483648L || days > 2147483647L {
    raise InvalidArgument("ISO date overflows INT32 days: " + iso)
  }
  days.to_int()
}

///|
/// Format a Parquet `TIMESTAMP` (`INT64` ticks since Unix epoch) as ISO-8601
/// (`YYYY-MM-DDTHH:MM:SS.fff[fff[fff]][Z]`), supporting Millis, Micros, and Nanos
/// including negative pre-1970 timestamps.
pub fn format_timestamp(
  value : Int64,
  unit : @format.TimeUnit,
  is_adjusted_to_utc : Bool,
) -> String {
  let (scale, frac_width) : (Int64, Int32) = match unit {
    @format.TimeUnit::Millis => (1_000L, 3)
    @format.TimeUnit::Micros => (1_000_000L, 6)
    @format.TimeUnit::Nanos => (1_000_000_000L, 9)
  }
  let total_secs = floor_div_i64(value, scale)
  let sub = floor_mod_i64(value, scale)
  let days = floor_div_i64(total_secs, 86400L)
  let sec_of_day = floor_mod_i64(total_secs, 86400L)
  let hour = sec_of_day / 3600L
  let minute = sec_of_day % 3600L / 60L
  let second = sec_of_day % 60L
  let sb = StringBuilder()
  sb.write_string(days_since_epoch_to_iso(days.to_int()))
  sb.write_char('T')
  write_zero_padded_i64(sb, hour, 2)
  sb.write_char(':')
  write_zero_padded_i64(sb, minute, 2)
  sb.write_char(':')
  write_zero_padded_i64(sb, second, 2)
  sb.write_char('.')
  write_zero_padded_i64(sb, sub, frac_width)
  if is_adjusted_to_utc {
    sb.write_char('Z')
  }
  sb.to_string()
}

///|
/// Format a Parquet `TIME` (`INT32` millis or `INT64` micros/nanos since midnight)
/// as ISO-8601 `HH:MM:SS.fff[fff[fff]][Z]`.
pub fn format_time(
  value : Int64,
  unit : @format.TimeUnit,
  is_adjusted_to_utc : Bool,
) -> String {
  let (scale, frac_width) : (Int64, Int32) = match unit {
    @format.TimeUnit::Millis => (1_000L, 3)
    @format.TimeUnit::Micros => (1_000_000L, 6)
    @format.TimeUnit::Nanos => (1_000_000_000L, 9)
  }
  let total_secs = floor_div_i64(value, scale)
  let sub = floor_mod_i64(value, scale)
  let hour = total_secs / 3600L
  let minute = floor_mod_i64(total_secs, 3600L) / 60L
  let second = floor_mod_i64(total_secs, 60L)
  let sb = StringBuilder()
  write_zero_padded_i64(sb, hour, 2)
  sb.write_char(':')
  write_zero_padded_i64(sb, minute, 2)
  sb.write_char(':')
  write_zero_padded_i64(sb, second, 2)
  sb.write_char('.')
  write_zero_padded_i64(sb, sub, frac_width)
  if is_adjusted_to_utc {
    sb.write_char('Z')
  }
  sb.to_string()
}

///|
fn format_decimal_digits(
  negative : Bool,
  digits : String,
  scale : Int32,
) -> String {
  let is_zero = digits == "0"
  let sb = StringBuilder()
  if negative && !is_zero {
    sb.write_char('-')
  }
  if scale == 0 {
    sb.write_string(digits)
  } else if scale > 0 {
    let dlen = digits.length()
    if dlen <= scale {
      sb.write_string("0.")
      for _ in 0..<(scale - dlen) {
        sb.write_char('0')
      }
      sb.write_string(digits)
    } else {
      let split = dlen - scale
      for i in 0..<split {
        sb.write_char(Int32::unsafe_to_char(digits[i].to_int()))
      }
      sb.write_char('.')
      for i in split..<dlen {
        sb.write_char(Int32::unsafe_to_char(digits[i].to_int()))
      }
    }
  } else {
    sb.write_string(digits)
    if !is_zero {
      for _ in 0..<-scale {
        sb.write_char('0')
      }
    }
  }
  sb.to_string()
}

///|
/// Format an `INT32`-backed Parquet `DECIMAL` value with `scale` fractional digits.
pub fn format_decimal_int32(unscaled : Int32, scale : Int32) -> String {
  format_decimal_int64(unscaled.to_int64(), scale)
}

///|
/// Format an `INT64`-backed Parquet `DECIMAL` value with `scale` fractional digits.
/// Safe for `Int64::MIN` without signed negation overflow.
pub fn format_decimal_int64(unscaled : Int64, scale : Int32) -> String {
  let neg = unscaled < 0L
  let mag = if neg {
    0UL - unscaled.reinterpret_as_uint64()
  } else {
    unscaled.reinterpret_as_uint64()
  }
  format_decimal_digits(neg, mag.to_string(), scale)
}

///|
/// Format an arbitrary-length big-endian two's-complement byte array
/// (`BYTE_ARRAY` or `FIXED_LEN_BYTE_ARRAY`) as a base-10 Parquet `DECIMAL` string.
pub fn format_decimal_bytes(bytes : Bytes, scale : Int32) -> String {
  let n = bytes.length()
  if n == 0 {
    return format_decimal_digits(false, "0", scale)
  }
  let neg = (bytes[0].to_int() & 0x80) != 0
  let mag : FixedArray[Int32] = FixedArray::make(n, 0)
  for i in 0..<n {
    mag[i] = bytes[i].to_int()
  }
  if neg {
    // Two's-complement negation: invert bits and add 1
    let mut carry = 1
    for i = n - 1; i >= 0; i = i - 1 {
      let v = 255 - mag[i] + carry
      mag[i] = v & 0xFF
      carry = v >> 8
    }
  }
  // Convert arbitrary-precision big-endian unsigned bytes to base-10 digits
  let rev_digits : Array[Char] = []
  let mut start = 0
  while start < n && mag[start] == 0 {
    start += 1
  }
  if start == n {
    return format_decimal_digits(false, "0", scale)
  }
  while start < n {
    let mut rem = 0
    for i in start..<n {
      let cur = (rem << 8) | mag[i]
      mag[i] = cur / 10
      rem = cur % 10
    }
    rev_digits.push(Int32::unsafe_to_char(48 + rem))
    while start < n && mag[start] == 0 {
      start += 1
    }
  }
  let sb = StringBuilder()
  for i = rev_digits.length() - 1; i >= 0; i = i - 1 {
    sb.write_char(rev_digits[i])
  }
  format_decimal_digits(neg, sb.to_string(), scale)
}

///|
/// Format a 16-byte Parquet `UUID` (`FIXED_LEN_BYTE_ARRAY(16)`) into canonical
/// lowercase hyphenated form (`xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`).
pub fn format_uuid(bytes : Bytes) -> String raise ParquetError {
  if bytes.length() != 16 {
    raise InvalidArgument(
      "UUID must be exactly 16 bytes, got " + bytes.length().to_string(),
    )
  }
  let sb = StringBuilder()
  for i in 0..<16 {
    if i == 4 || i == 6 || i == 8 || i == 10 {
      sb.write_char('-')
    }
    let b = bytes[i].to_int()
    sb.write_char(hex_nibble((b >> 4) & 0xF))
    sb.write_char(hex_nibble(b & 0xF))
  }
  sb.to_string()
}

///|
fn parse_hex_digit(code : Int32) -> Int32? {
  if code >= 48 && code <= 57 {
    Some(code - 48)
  } else if code >= 97 && code <= 102 {
    Some(code - 97 + 10)
  } else if code >= 65 && code <= 70 {
    Some(code - 65 + 10)
  } else {
    None
  }
}

///|
/// Parse a canonical 36-character hyphenated UUID (`xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`)
/// or 32-character hex UUID string into 16 raw bytes.
pub fn parse_uuid(s : String) -> Bytes raise ParquetError {
  let len = s.length()
  let hex_nibbles : Array[Int32] = Array(capacity=32)
  if len == 36 {
    for i in 0..<36 {
      let c = s[i].to_int()
      if i == 8 || i == 13 || i == 18 || i == 23 {
        if c != 45 {
          raise InvalidArgument(
            "expected '-' in UUID at index " + i.to_string(),
          )
        }
      } else {
        match parse_hex_digit(c) {
          Some(v) => hex_nibbles.push(v)
          None => raise InvalidArgument("invalid hex character in UUID: " + s)
        }
      }
    }
  } else if len == 32 {
    for i in 0..<32 {
      match parse_hex_digit(s[i].to_int()) {
        Some(v) => hex_nibbles.push(v)
        None => raise InvalidArgument("invalid hex character in UUID: " + s)
      }
    }
  } else {
    raise InvalidArgument("invalid UUID length: " + len.to_string())
  }
  let out = FixedArray::make(16, b'\x00')
  for i in 0..<16 {
    out[i] = ((hex_nibbles[i * 2] << 4) | hex_nibbles[i * 2 + 1]).to_byte()
  }
  Bytes::from_array(out[:])
}

///|
/// Narrow an `INT32` value to signed `INT8` ([-128, 127]) with sign extension.
pub fn as_int8(v : Int32) -> Int32 {
  v << 24 >> 24
}

///|
/// Narrow an `INT32` value to signed `INT16` ([-32768, 32767]) with sign extension.
pub fn as_int16(v : Int32) -> Int32 {
  v << 16 >> 16
}

///|
/// Narrow an `INT32` value to unsigned `UINT8` ([0, 255]).
pub fn as_uint8(v : Int32) -> UInt32 {
  v.reinterpret_as_uint() & 0xFFU
}

///|
/// Narrow an `INT32` value to unsigned `UINT16` ([0, 65535]).
pub fn as_uint16(v : Int32) -> UInt32 {
  v.reinterpret_as_uint() & 0xFFFFU
}

///|
/// Reinterpret an `INT32` value as unsigned `UINT32`.
pub fn as_uint32(v : Int32) -> UInt32 {
  v.reinterpret_as_uint()
}

///|
/// Reinterpret an `INT64` value as unsigned `UINT64`.
pub fn as_uint64(v : Int64) -> UInt64 {
  v.reinterpret_as_uint64()
}

///|
/// Format any `Value` using its Parquet `LogicalType` (preferred) or legacy
/// `ConvertedType` annotation (DATE, TIMESTAMP, TIME, DECIMAL, UUID, INT8/16,
/// UINT8/16/32/64, JSON, STRING/UTF8, ENUM).
pub fn format_logical_value(
  value : Value,
  logical_type : @format.LogicalType?,
  converted_type : @format.ConvertedType?,
) -> String {
  if value is Null {
    return "NULL"
  }
  match logical_type {
    Some(@format.LogicalType::Date) =>
      match value {
        Int32(d) => return days_since_epoch_to_iso(d)
        _ => ()
      }
    Some(@format.LogicalType::Timestamp(is_adjusted_to_utc~, unit~)) =>
      match value {
        Int64(v) => return format_timestamp(v, unit, is_adjusted_to_utc)
        _ => ()
      }
    Some(@format.LogicalType::Time(is_adjusted_to_utc~, unit~)) =>
      match value {
        Int32(v) => return format_time(v.to_int64(), unit, is_adjusted_to_utc)
        Int64(v) => return format_time(v, unit, is_adjusted_to_utc)
        _ => ()
      }
    Some(@format.LogicalType::Decimal(scale~, ..)) =>
      match value {
        Int32(v) => return format_decimal_int32(v, scale)
        Int64(v) => return format_decimal_int64(v, scale)
        Binary(b) | FixedBinary(b) => return format_decimal_bytes(b, scale)
        _ => ()
      }
    Some(@format.LogicalType::Uuid) =>
      match value {
        FixedBinary(b) | Binary(b) =>
          if b.length() == 16 {
            let formatted = format_uuid(b) catch { _ => bytes_to_hex(b) }
            return formatted
          }
        _ => ()
      }
    Some(@format.LogicalType::Integer(bit_width~, is_signed~)) =>
      match (value, bit_width, is_signed) {
        (Int32(v), 8, true) => return as_int8(v).to_string()
        (Int32(v), 16, true) => return as_int16(v).to_string()
        (Int32(v), 32, true) => return v.to_string()
        (Int64(v), 64, true) => return v.to_string()
        (Int32(v), 8, false) => return as_uint8(v).to_string()
        (Int32(v), 16, false) => return as_uint16(v).to_string()
        (Int32(v), 32, false) => return as_uint32(v).to_string()
        (Int64(v), 64, false) => return as_uint64(v).to_string()
        _ => ()
      }
    Some(
      @format.LogicalType::String
      | @format.LogicalType::Json
      | @format.LogicalType::Enum,
    ) =>
      match value {
        String(s) => return s
        Binary(b) | FixedBinary(b) => return @utf8.decode_lossy(b[:])
        _ => ()
      }
    _ => ()
  }
  match converted_type {
    Some(@format.ConvertedType::Date) =>
      match value {
        Int32(d) => return days_since_epoch_to_iso(d)
        _ => ()
      }
    Some(@format.ConvertedType::TimestampMillis) =>
      match value {
        Int64(v) => return format_timestamp(v, @format.TimeUnit::Millis, true)
        _ => ()
      }
    Some(@format.ConvertedType::TimestampMicros) =>
      match value {
        Int64(v) => return format_timestamp(v, @format.TimeUnit::Micros, true)
        _ => ()
      }
    Some(@format.ConvertedType::TimeMillis) =>
      match value {
        Int32(v) =>
          return format_time(v.to_int64(), @format.TimeUnit::Millis, true)
        Int64(v) => return format_time(v, @format.TimeUnit::Millis, true)
        _ => ()
      }
    Some(@format.ConvertedType::TimeMicros) =>
      match value {
        Int64(v) => return format_time(v, @format.TimeUnit::Micros, true)
        _ => ()
      }
    Some(@format.ConvertedType::Int8) =>
      match value {
        Int32(v) => return as_int8(v).to_string()
        _ => ()
      }
    Some(@format.ConvertedType::Int16) =>
      match value {
        Int32(v) => return as_int16(v).to_string()
        _ => ()
      }
    Some(@format.ConvertedType::Uint8) =>
      match value {
        Int32(v) => return as_uint8(v).to_string()
        _ => ()
      }
    Some(@format.ConvertedType::Uint16) =>
      match value {
        Int32(v) => return as_uint16(v).to_string()
        _ => ()
      }
    Some(@format.ConvertedType::Uint32) =>
      match value {
        Int32(v) => return as_uint32(v).to_string()
        _ => ()
      }
    Some(@format.ConvertedType::Uint64) =>
      match value {
        Int64(v) => return as_uint64(v).to_string()
        _ => ()
      }
    Some(
      @format.ConvertedType::Utf8
      | @format.ConvertedType::Json
      | @format.ConvertedType::Enum,
    ) =>
      match value {
        String(s) => return s
        Binary(b) | FixedBinary(b) => return @utf8.decode_lossy(b[:])
        _ => ()
      }
    _ => ()
  }
  value.to_display_string()
}

///|
/// Add a Parquet `DATE` (`INT32` days since 1970-01-01) column to the builder.
pub fn TableBuilder::add_date(
  self : TableBuilder,
  name : String,
  values : Array[Int32?],
  nullable~ : Bool = true,
) -> TableBuilder {
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::Int32,
    logical_type: Some(@format.LogicalType::Date),
    converted_type: Some(@format.ConvertedType::Date),
    type_length: None,
    data: Int32Col(values),
  })
  self
}

///|
/// Add a Parquet `TIMESTAMP(MILLIS)` (`INT64` milliseconds since Unix epoch) column.
pub fn TableBuilder::add_timestamp_millis(
  self : TableBuilder,
  name : String,
  values : Array[Int64?],
  is_adjusted_to_utc~ : Bool = true,
  nullable~ : Bool = true,
) -> TableBuilder {
  let converted : @format.ConvertedType? = if is_adjusted_to_utc {
    Some(@format.ConvertedType::TimestampMillis)
  } else {
    None
  }
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::Int64,
    logical_type: Some(
      @format.LogicalType::Timestamp(
        is_adjusted_to_utc~,
        unit=@format.TimeUnit::Millis,
      ),
    ),
    converted_type: converted,
    type_length: None,
    data: Int64Col(values),
  })
  self
}

///|
/// Add a Parquet `TIMESTAMP(MICROS)` (`INT64` microseconds since Unix epoch) column.
pub fn TableBuilder::add_timestamp_micros(
  self : TableBuilder,
  name : String,
  values : Array[Int64?],
  is_adjusted_to_utc~ : Bool = true,
  nullable~ : Bool = true,
) -> TableBuilder {
  let converted : @format.ConvertedType? = if is_adjusted_to_utc {
    Some(@format.ConvertedType::TimestampMicros)
  } else {
    None
  }
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::Int64,
    logical_type: Some(
      @format.LogicalType::Timestamp(
        is_adjusted_to_utc~,
        unit=@format.TimeUnit::Micros,
      ),
    ),
    converted_type: converted,
    type_length: None,
    data: Int64Col(values),
  })
  self
}

///|
/// Add an `INT64`-backed Parquet `DECIMAL(precision, scale)` column.
pub fn TableBuilder::add_decimal_int64(
  self : TableBuilder,
  name : String,
  values : Array[Int64?],
  precision : Int32,
  scale : Int32,
  nullable~ : Bool = true,
) -> TableBuilder {
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::Int64,
    logical_type: Some(@format.LogicalType::Decimal(scale~, precision~)),
    converted_type: None,
    type_length: None,
    data: Int64Col(values),
  })
  self
}

///|
/// Add a Parquet `UUID` (`FIXED_LEN_BYTE_ARRAY(16)` + `UUID` logical type) column.
pub fn TableBuilder::add_uuid(
  self : TableBuilder,
  name : String,
  values : Array[Bytes?],
  nullable~ : Bool = true,
) -> TableBuilder {
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::FixedLenByteArray,
    logical_type: Some(@format.LogicalType::Uuid),
    converted_type: None,
    type_length: Some(16),
    data: FixedBinaryCol(16, values),
  })
  self
}

///|
/// Add a Parquet `JSON` (`BYTE_ARRAY` + `JSON` logical/converted type) column.
/// Strings are stored as UTF-8 bytes so Parquet `JSON` logical metadata is preserved.
pub fn TableBuilder::add_json(
  self : TableBuilder,
  name : String,
  values : Array[String?],
  nullable~ : Bool = true,
) -> TableBuilder {
  let encoded : Array[Bytes?] = Array(capacity=values.length())
  for item in values {
    match item {
      Some(s) => encoded.push(Some(@utf8.encode(s[:])))
      None => encoded.push(None)
    }
  }
  self.columns.push({
    name,
    nullable,
    physical_type: @format.PhysicalType::ByteArray,
    logical_type: Some(@format.LogicalType::Json),
    converted_type: Some(@format.ConvertedType::Json),
    type_length: None,
    data: BinaryCol(encoded),
  })
  self
}
