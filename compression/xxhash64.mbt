///|
/// Standard xxHash64 constants (Yann Collet specification).
const XXH64_PRIME1 : UInt64 = 0x9E3779B185EBCA87UL

///|
const XXH64_PRIME2 : UInt64 = 0xC2B2AE3D27D4EB4FUL

///|
const XXH64_PRIME3 : UInt64 = 0x165667B19E3779F9UL

///|
const XXH64_PRIME4 : UInt64 = 0x85EBCA77C2B2AE63UL

///|
const XXH64_PRIME5 : UInt64 = 0x27D4EB2F165667C5UL

///|
fn xxh64_rotl(x : UInt64, r : Int32) -> UInt64 {
  (x << r) | (x >> (64 - r))
}

///|
fn xxh64_read_u64_le(data : Bytes, pos : Int32) -> UInt64 {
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
fn xxh64_read_u32_le(data : Bytes, pos : Int32) -> UInt64 {
  data[pos].to_uint64() |
  (data[pos + 1].to_uint64() << 8) |
  (data[pos + 2].to_uint64() << 16) |
  (data[pos + 3].to_uint64() << 24)
}

///|
fn xxh64_round(acc : UInt64, input : UInt64) -> UInt64 {
  xxh64_rotl(acc + input * XXH64_PRIME2, 31) * XXH64_PRIME1
}

///|
fn xxh64_merge_round(acc : UInt64, val : UInt64) -> UInt64 {
  let v = xxh64_round(0UL, val)
  (acc ^ v) * XXH64_PRIME1 + XXH64_PRIME4
}

///|
/// Compute the standard 64-bit xxHash64 digest of `data` with optional `seed`
/// (defaults to `0UL`). Used by Zstandard (RFC 8878) content checksums and
/// Apache Parquet Split Block Bloom Filters.
pub fn xxhash64(data : Bytes, seed~ : UInt64 = 0UL) -> UInt64 {
  let len = data.length()
  let mut pos = 0
  let mut h64 = if len >= 32 {
    let mut v1 = seed + XXH64_PRIME1 + XXH64_PRIME2
    let mut v2 = seed + XXH64_PRIME2
    let mut v3 = seed
    let mut v4 = seed - XXH64_PRIME1
    let limit = len - 32
    while pos <= limit {
      v1 = xxh64_round(v1, xxh64_read_u64_le(data, pos))
      pos += 8
      v2 = xxh64_round(v2, xxh64_read_u64_le(data, pos))
      pos += 8
      v3 = xxh64_round(v3, xxh64_read_u64_le(data, pos))
      pos += 8
      v4 = xxh64_round(v4, xxh64_read_u64_le(data, pos))
      pos += 8
    }
    let mut acc = xxh64_rotl(v1, 1) +
      xxh64_rotl(v2, 7) +
      xxh64_rotl(v3, 12) +
      xxh64_rotl(v4, 18)
    acc = xxh64_merge_round(acc, v1)
    acc = xxh64_merge_round(acc, v2)
    acc = xxh64_merge_round(acc, v3)
    acc = xxh64_merge_round(acc, v4)
    acc
  } else {
    seed + XXH64_PRIME5
  }
  h64 = h64 + len.reinterpret_as_uint().to_uint64()
  while pos + 8 <= len {
    let k1 = xxh64_round(0UL, xxh64_read_u64_le(data, pos))
    h64 = h64 ^ k1
    h64 = xxh64_rotl(h64, 27) * XXH64_PRIME1 + XXH64_PRIME4
    pos += 8
  }
  if pos + 4 <= len {
    h64 = h64 ^ (xxh64_read_u32_le(data, pos) * XXH64_PRIME1)
    h64 = xxh64_rotl(h64, 23) * XXH64_PRIME2 + XXH64_PRIME3
    pos += 4
  }
  while pos < len {
    h64 = h64 ^ (data[pos].to_uint64() * XXH64_PRIME5)
    h64 = xxh64_rotl(h64, 11) * XXH64_PRIME1
    pos += 1
  }
  h64 = h64 ^ (h64 >> 33)
  h64 = h64 * XXH64_PRIME2
  h64 = h64 ^ (h64 >> 29)
  h64 = h64 * XXH64_PRIME3
  h64 = h64 ^ (h64 >> 32)
  h64
}
