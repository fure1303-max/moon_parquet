///|
/// Number of bytes in a single 256-bit Split-Block Bloom Filter block (8 x 32-bit words).
pub const SBBF_BYTES_PER_BLOCK : Int32 = 32

///|
/// Minimum valid byte size of an Apache Parquet Split-Block Bloom Filter (1 block).
pub const SBBF_MIN_BYTES : Int32 = 32

///|
/// Maximum valid byte size of an Apache Parquet Split-Block Bloom Filter (128 MiB).
pub const SBBF_MAX_BYTES : Int32 = 134217728

///|
const XXH_PRIME64_1 : UInt64 = 0x9E3779B185EBCA87UL

///|
const XXH_PRIME64_2 : UInt64 = 0xC2B2AE3D27D4EB4FUL

///|
const XXH_PRIME64_3 : UInt64 = 0x165667B19E3779F9UL

///|
const XXH_PRIME64_4 : UInt64 = 0x85EBCA77C2B2AE63UL

///|
const XXH_PRIME64_5 : UInt64 = 0x27D4EB2F165667C5UL

///|
/// Official Apache Parquet Split-Block Bloom Filter odd salt constants (`BloomFilter.md`).
let sbbf_salt : FixedArray[UInt32] = [
  0x47b6137bU, 0x44974d91U, 0x8824ad5bU, 0xa2b7289dU, 0x705495c7U, 0x2df1424bU, 0x9efc4947U,
  0x5c6bfb31U,
]

///|
fn rotl64(x : UInt64, r : Int32) -> UInt64 {
  (x << r) | (x >> (64 - r))
}

///|
fn read_u64_le_at(data : Bytes, off : Int32) -> UInt64 {
  data[off].to_uint64() |
  (data[off + 1].to_uint64() << 8) |
  (data[off + 2].to_uint64() << 16) |
  (data[off + 3].to_uint64() << 24) |
  (data[off + 4].to_uint64() << 32) |
  (data[off + 5].to_uint64() << 40) |
  (data[off + 6].to_uint64() << 48) |
  (data[off + 7].to_uint64() << 56)
}

///|
fn read_u32_le_as_u64_at(data : Bytes, off : Int32) -> UInt64 {
  data[off].to_uint64() |
  (data[off + 1].to_uint64() << 8) |
  (data[off + 2].to_uint64() << 16) |
  (data[off + 3].to_uint64() << 24)
}

///|
fn xxh64_round(acc : UInt64, input : UInt64) -> UInt64 {
  let acc = acc + input * XXH_PRIME64_2
  let acc = rotl64(acc, 31)
  acc * XXH_PRIME64_1
}

///|
fn xxh64_merge_round(acc : UInt64, val : UInt64) -> UInt64 {
  let v = xxh64_round(0UL, val)
  let acc = acc ^ v
  acc * XXH_PRIME64_1 + XXH_PRIME64_4
}

///|
fn xxh64_avalanche(h : UInt64) -> UInt64 {
  let mut h64 = h
  h64 = h64 ^ (h64 >> 33)
  h64 = h64 * XXH_PRIME64_2
  h64 = h64 ^ (h64 >> 29)
  h64 = h64 * XXH_PRIME64_3
  h64 = h64 ^ (h64 >> 32)
  h64
}

///|
/// Self-contained 64-bit xxHash (XXH64) implementation for Apache Parquet Bloom Filters.
///
/// Matches the official xxHash64 specification used by Parquet's `XXHASH` hash strategy
/// (default `seed = 0UL`).
pub fn xxhash64_sbbf(data : Bytes, seed~ : UInt64 = 0UL) -> UInt64 {
  let len = data.length()
  let mut pos = 0
  let mut h64 : UInt64 = 0UL
  if len >= 32 {
    let mut v1 = seed + XXH_PRIME64_1 + XXH_PRIME64_2
    let mut v2 = seed + XXH_PRIME64_2
    let mut v3 = seed
    let mut v4 = seed - XXH_PRIME64_1
    let limit = len - 32
    while pos <= limit {
      v1 = xxh64_round(v1, read_u64_le_at(data, pos))
      pos += 8
      v2 = xxh64_round(v2, read_u64_le_at(data, pos))
      pos += 8
      v3 = xxh64_round(v3, read_u64_le_at(data, pos))
      pos += 8
      v4 = xxh64_round(v4, read_u64_le_at(data, pos))
      pos += 8
    }
    h64 = rotl64(v1, 1) + rotl64(v2, 7) + rotl64(v3, 12) + rotl64(v4, 18)
    h64 = xxh64_merge_round(h64, v1)
    h64 = xxh64_merge_round(h64, v2)
    h64 = xxh64_merge_round(h64, v3)
    h64 = xxh64_merge_round(h64, v4)
  } else {
    h64 = seed + XXH_PRIME64_5
  }
  h64 = h64 + len.to_uint64()
  while pos + 8 <= len {
    let k1 = xxh64_round(0UL, read_u64_le_at(data, pos))
    h64 = h64 ^ k1
    h64 = rotl64(h64, 27) * XXH_PRIME64_1 + XXH_PRIME64_4
    pos += 8
  }
  if pos + 4 <= len {
    h64 = h64 ^ (read_u32_le_as_u64_at(data, pos) * XXH_PRIME64_1)
    h64 = rotl64(h64, 23) * XXH_PRIME64_2 + XXH_PRIME64_3
    pos += 4
  }
  while pos < len {
    h64 = h64 ^ (data[pos].to_uint64() * XXH_PRIME64_5)
    h64 = rotl64(h64, 11) * XXH_PRIME64_1
    pos += 1
  }
  xxh64_avalanche(h64)
}

///|
/// Allocation-free XXH64(seed=0) of a 4-byte little-endian value.
fn xxhash64_u32_le(bits : UInt32) -> UInt64 {
  let mut h64 = XXH_PRIME64_5 + 4UL
  h64 = h64 ^ (bits.to_uint64() * XXH_PRIME64_1)
  h64 = rotl64(h64, 23) * XXH_PRIME64_2 + XXH_PRIME64_3
  xxh64_avalanche(h64)
}

///|
/// Allocation-free XXH64(seed=0) of an 8-byte little-endian value.
fn xxhash64_u64_le(bits : UInt64) -> UInt64 {
  let mut h64 = XXH_PRIME64_5 + 8UL
  let k1 = xxh64_round(0UL, bits)
  h64 = h64 ^ k1
  h64 = rotl64(h64, 27) * XXH_PRIME64_1 + XXH_PRIME64_4
  xxh64_avalanche(h64)
}

///|
fn clamp_pow2_num_bytes(num_bytes : Int32) -> Int32 {
  if num_bytes <= SBBF_MIN_BYTES {
    return SBBF_MIN_BYTES
  }
  if num_bytes >= SBBF_MAX_BYTES {
    return SBBF_MAX_BYTES
  }
  let mut size = SBBF_MIN_BYTES
  while size < num_bytes && size < SBBF_MAX_BYTES {
    size = size << 1
  }
  size
}

///|
/// Compute the optimal power-of-two Split-Block Bloom Filter size in bytes
/// for `ndv` distinct values and target false positive probability `fpp` (default `0.01`).
///
/// Uses the official Parquet SBBF sizing formula `m = -8 * ndv / ln(1 - fpp^(1/8))`,
/// rounded up to the next power of 2 and clamped to `[32, 128 MiB]`.
pub fn optimal_num_bytes(ndv : Int64, fpp~ : Double = 0.01) -> Int32 {
  if ndv <= 0L {
    return SBBF_MIN_BYTES
  }
  let eff_fpp = if fpp.is_nan() { 0.01 } else { fpp }
  if eff_fpp <= 0.0 {
    return SBBF_MAX_BYTES
  }
  if eff_fpp >= 1.0 {
    return SBBF_MIN_BYTES
  }
  let denom = @math.ln(1.0 - @math.pow(eff_fpp, 0.125))
  if denom >= 0.0 || denom.is_nan() {
    return SBBF_MAX_BYTES
  }
  let num_bits = -8.0 * ndv.to_double() / denom
  let num_bytes_f = (num_bits / 8.0).ceil()
  if num_bytes_f <= SBBF_MIN_BYTES.to_double() {
    return SBBF_MIN_BYTES
  }
  if num_bytes_f >= SBBF_MAX_BYTES.to_double() {
    return SBBF_MAX_BYTES
  }
  clamp_pow2_num_bytes(num_bytes_f.to_int())
}

///|
/// Bloom filter algorithm union (`BloomFilterAlgorithm` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) enum BloomFilterAlgorithm {
  SplitBlock
}

///|
/// Bloom filter hash strategy union (`BloomFilterHash` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) enum BloomFilterHash {
  XxHash
}

///|
/// Bloom filter compression union (`BloomFilterCompression` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) enum BloomFilterCompression {
  Uncompressed
}

///|
/// Parquet `BloomFilterHeader` Thrift struct (`parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct BloomFilterHeader {
  num_bytes : Int32
  algorithm : BloomFilterAlgorithm
  hash : BloomFilterHash
  compression : BloomFilterCompression
}

///|
/// Apache Parquet Split-Block Bloom Filter (SBBF) with 256-bit (8 x 32-bit word) blocks.
#derive(Eq, @debug.Debug)
pub struct SplitBlockBloomFilter {
  blocks : FixedArray[UInt32]
  num_blocks : Int32
}

///|
/// Create a new empty Split-Block Bloom Filter sized to `num_bytes`
/// (rounded up to the next power of 2 and clamped to `[32, 128 MiB]`).
pub fn SplitBlockBloomFilter::new(num_bytes : Int32) -> SplitBlockBloomFilter {
  let clamped = clamp_pow2_num_bytes(num_bytes)
  let num_blocks = clamped / SBBF_BYTES_PER_BLOCK
  { blocks: FixedArray::make(num_blocks * 8, 0U), num_blocks, }
}

///|
/// Create a new empty Split-Block Bloom Filter sized for `ndv` distinct values
/// at target false positive probability `fpp` (default `0.01`).
pub fn SplitBlockBloomFilter::from_ndv(
  ndv : Int64,
  fpp~ : Double = 0.01,
) -> SplitBlockBloomFilter {
  SplitBlockBloomFilter::new(optimal_num_bytes(ndv, fpp~))
}

///|
/// Return the byte size of the filter bitset (`num_blocks * 32`).
pub fn SplitBlockBloomFilter::num_bytes(self : SplitBlockBloomFilter) -> Int32 {
  self.num_blocks * SBBF_BYTES_PER_BLOCK
}

///|
/// Return the number of 256-bit blocks in the filter.
pub fn SplitBlockBloomFilter::num_blocks(self : SplitBlockBloomFilter) -> Int32 {
  self.num_blocks
}

///|
/// Insert a pre-computed 64-bit hash into the Split-Block Bloom Filter.
pub fn SplitBlockBloomFilter::insert_hash(
  self : SplitBlockBloomFilter,
  hash : UInt64,
) -> Unit {
  let block_idx = (((hash >> 32) * self.num_blocks.to_uint64()) >> 32).to_int()
  let base = block_idx * 8
  let key = hash.to_uint()
  for i in 0..<8 {
    let bit_pos = ((key * sbbf_salt[i]) >> 27).reinterpret_as_int()
    self.blocks[base + i] = self.blocks[base + i] | (1U << bit_pos)
  }
}

///|
/// Probe whether a pre-computed 64-bit hash may be present in the filter.
/// Returns `false` if definitely absent, `true` if possibly present.
pub fn SplitBlockBloomFilter::check_hash(
  self : SplitBlockBloomFilter,
  hash : UInt64,
) -> Bool {
  let block_idx = (((hash >> 32) * self.num_blocks.to_uint64()) >> 32).to_int()
  let base = block_idx * 8
  let key = hash.to_uint()
  for i in 0..<8 {
    let bit_pos = ((key * sbbf_salt[i]) >> 27).reinterpret_as_int()
    if (self.blocks[base + i] & (1U << bit_pos)) == 0U {
      return false
    }
  }
  true
}

///|
/// Insert a raw byte slice (`BYTE_ARRAY` / `FIXED_LEN_BYTE_ARRAY`) into the filter.
pub fn SplitBlockBloomFilter::insert_bytes(
  self : SplitBlockBloomFilter,
  value : Bytes,
) -> Unit {
  self.insert_hash(xxhash64_sbbf(value))
}

///|
/// Check whether a raw byte slice may be present in the filter.
pub fn SplitBlockBloomFilter::check_bytes(
  self : SplitBlockBloomFilter,
  value : Bytes,
) -> Bool {
  self.check_hash(xxhash64_sbbf(value))
}

///|
/// Insert a Parquet `INT32` value (hashed as 4-byte little-endian) into the filter.
pub fn SplitBlockBloomFilter::insert_int32(
  self : SplitBlockBloomFilter,
  value : Int32,
) -> Unit {
  self.insert_hash(xxhash64_u32_le(value.reinterpret_as_uint()))
}

///|
/// Check whether a Parquet `INT32` value may be present in the filter.
pub fn SplitBlockBloomFilter::check_int32(
  self : SplitBlockBloomFilter,
  value : Int32,
) -> Bool {
  self.check_hash(xxhash64_u32_le(value.reinterpret_as_uint()))
}

///|
/// Insert a Parquet `INT64` value (hashed as 8-byte little-endian) into the filter.
pub fn SplitBlockBloomFilter::insert_int64(
  self : SplitBlockBloomFilter,
  value : Int64,
) -> Unit {
  self.insert_hash(xxhash64_u64_le(value.reinterpret_as_uint64()))
}

///|
/// Check whether a Parquet `INT64` value may be present in the filter.
pub fn SplitBlockBloomFilter::check_int64(
  self : SplitBlockBloomFilter,
  value : Int64,
) -> Bool {
  self.check_hash(xxhash64_u64_le(value.reinterpret_as_uint64()))
}

///|
/// Insert a Parquet `FLOAT` value (hashed as 4-byte IEEE-754 little-endian) into the filter.
pub fn SplitBlockBloomFilter::insert_float(
  self : SplitBlockBloomFilter,
  value : Float,
) -> Unit {
  self.insert_hash(xxhash64_u32_le(value.reinterpret_as_uint()))
}

///|
/// Check whether a Parquet `FLOAT` value may be present in the filter.
pub fn SplitBlockBloomFilter::check_float(
  self : SplitBlockBloomFilter,
  value : Float,
) -> Bool {
  self.check_hash(xxhash64_u32_le(value.reinterpret_as_uint()))
}

///|
/// Insert a Parquet `DOUBLE` value (hashed as 8-byte IEEE-754 little-endian) into the filter.
pub fn SplitBlockBloomFilter::insert_double(
  self : SplitBlockBloomFilter,
  value : Double,
) -> Unit {
  self.insert_hash(xxhash64_u64_le(value.reinterpret_as_uint64()))
}

///|
/// Check whether a Parquet `DOUBLE` value may be present in the filter.
pub fn SplitBlockBloomFilter::check_double(
  self : SplitBlockBloomFilter,
  value : Double,
) -> Bool {
  self.check_hash(xxhash64_u64_le(value.reinterpret_as_uint64()))
}

///|
/// Insert a UTF-8 `String` (`STRING` / `BYTE_ARRAY`) into the filter.
pub fn SplitBlockBloomFilter::insert_string(
  self : SplitBlockBloomFilter,
  value : String,
) -> Unit {
  self.insert_bytes(@utf8.encode(value))
}

///|
/// Check whether a UTF-8 `String` may be present in the filter.
pub fn SplitBlockBloomFilter::check_string(
  self : SplitBlockBloomFilter,
  value : String,
) -> Bool {
  self.check_bytes(@utf8.encode(value))
}

///|
/// Serialize the Split-Block Bloom Filter bitset to little-endian bytes.
pub fn SplitBlockBloomFilter::to_bytes(self : SplitBlockBloomFilter) -> Bytes {
  let num_bytes = self.num_bytes()
  let out = FixedArray::make(num_bytes, b'\x00')
  let word_count = self.blocks.length()
  for i in 0..<word_count {
    let w = self.blocks[i]
    let off = i * 4
    out[off] = (w & 0xFFU).to_byte()
    out[off + 1] = ((w >> 8) & 0xFFU).to_byte()
    out[off + 2] = ((w >> 16) & 0xFFU).to_byte()
    out[off + 3] = ((w >> 24) & 0xFFU).to_byte()
  }
  Bytes::from_array(out[:])
}

///|
/// Construct a `SplitBlockBloomFilter` from raw little-endian bitset bytes.
///
/// Validates that the byte length is a power of two within `[32, 128 MiB]`.
pub fn SplitBlockBloomFilter::from_bytes(
  data : Bytes,
) -> SplitBlockBloomFilter raise FormatError {
  let len = data.length()
  if len < SBBF_MIN_BYTES || len > SBBF_MAX_BYTES || (len & (len - 1)) != 0 {
    raise FormatError::Thrift(
      "invalid SplitBlockBloomFilter byte length: " + len.to_string(),
    )
  }
  let num_blocks = len / SBBF_BYTES_PER_BLOCK
  let word_count = num_blocks * 8
  let blocks = FixedArray::make(word_count, 0U)
  for i in 0..<word_count {
    let off = i * 4
    let w = data[off].to_uint() |
      (data[off + 1].to_uint() << 8) |
      (data[off + 2].to_uint() << 16) |
      (data[off + 3].to_uint() << 24)
    blocks[i] = w
  }
  { blocks, num_blocks, }
}

///|
fn read_bloom_filter_algorithm(
  r : @thrift.CompactReader,
) -> BloomFilterAlgorithm raise FormatError {
  r.push_struct()
  let mut alg : BloomFilterAlgorithm? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => {
            skip_field(r, typ)
            alg = Some(SplitBlock)
          }
          _ => {
            skip_field(r, typ)
            raise InvalidEnum("BloomFilterAlgorithm", fid)
          }
        }
    }
  }
  pop_reader_struct(r)
  match alg {
    Some(a) => a
    None => raise MissingRequiredField("BloomFilterHeader.algorithm")
  }
}

///|
fn read_bloom_filter_hash(
  r : @thrift.CompactReader,
) -> BloomFilterHash raise FormatError {
  r.push_struct()
  let mut h : BloomFilterHash? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => {
            skip_field(r, typ)
            h = Some(XxHash)
          }
          _ => {
            skip_field(r, typ)
            raise InvalidEnum("BloomFilterHash", fid)
          }
        }
    }
  }
  pop_reader_struct(r)
  match h {
    Some(v) => v
    None => raise MissingRequiredField("BloomFilterHeader.hash")
  }
}

///|
fn read_bloom_filter_compression(
  r : @thrift.CompactReader,
) -> BloomFilterCompression raise FormatError {
  r.push_struct()
  let mut comp : BloomFilterCompression? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => {
            skip_field(r, typ)
            comp = Some(Uncompressed)
          }
          _ => {
            skip_field(r, typ)
            raise InvalidEnum("BloomFilterCompression", fid)
          }
        }
    }
  }
  pop_reader_struct(r)
  match comp {
    Some(c) => c
    None => raise MissingRequiredField("BloomFilterHeader.compression")
  }
}

///|
/// Encode a Parquet `BloomFilterHeader` using Apache Thrift TCompactProtocol.
pub fn encode_bloom_filter_header(header : BloomFilterHeader) -> Bytes {
  let w = @thrift.CompactWriter::new(capacity=32)
  w.write_field_header(@thrift.CompactType::I32, 1)
  w.write_i32(header.num_bytes)
  w.write_field_header(@thrift.CompactType::Struct, 2)
  w.push_struct()
  match header.algorithm {
    SplitBlock => write_empty_struct_field(w, 1)
  }
  w.write_struct_stop()
  pop_writer_struct(w)
  w.write_field_header(@thrift.CompactType::Struct, 3)
  w.push_struct()
  match header.hash {
    XxHash => write_empty_struct_field(w, 1)
  }
  w.write_struct_stop()
  pop_writer_struct(w)
  w.write_field_header(@thrift.CompactType::Struct, 4)
  w.push_struct()
  match header.compression {
    Uncompressed => write_empty_struct_field(w, 1)
  }
  w.write_struct_stop()
  pop_writer_struct(w)
  w.write_struct_stop()
  w.to_bytes()
}

///|
/// Decode a Parquet `BloomFilterHeader` at byte `offset` in `data`.
///
/// Returns `(header, bytes_consumed)` so callers can immediately read the `header.num_bytes`
/// bitset bytes following the header.
pub fn decode_bloom_filter_header(
  data : Bytes,
  offset~ : Int32 = 0,
) -> (BloomFilterHeader, Int32) raise FormatError {
  if offset < 0 || offset >= data.length() {
    raise FormatError::Thrift("bloom filter header offset out of bounds")
  }
  let r = @thrift.CompactReader::new(data, offset~)
  let mut num_bytes : Int32? = None
  let mut algorithm : BloomFilterAlgorithm? = None
  let mut hash : BloomFilterHash? = None
  let mut compression : BloomFilterCompression? = None
  while true {
    match read_field_hdr(r) {
      None => break
      Some((typ, fid)) =>
        match fid {
          1 => num_bytes = Some(read_i32_val(r))
          2 => algorithm = Some(read_bloom_filter_algorithm(r))
          3 => hash = Some(read_bloom_filter_hash(r))
          4 => compression = Some(read_bloom_filter_compression(r))
          _ => skip_field(r, typ)
        }
    }
  }
  let nb = match num_bytes {
    Some(v) => v
    None => raise MissingRequiredField("BloomFilterHeader.numBytes")
  }
  let alg = match algorithm {
    Some(v) => v
    None => raise MissingRequiredField("BloomFilterHeader.algorithm")
  }
  let h = match hash {
    Some(v) => v
    None => raise MissingRequiredField("BloomFilterHeader.hash")
  }
  let comp = match compression {
    Some(v) => v
    None => raise MissingRequiredField("BloomFilterHeader.compression")
  }
  let header : BloomFilterHeader = {
    num_bytes: nb,
    algorithm: alg,
    hash: h,
    compression: comp,
  }
  (header, r.position() - offset)
}

///|
/// Encode a complete Parquet Bloom Filter payload (`BloomFilterHeader` + bitset bytes).
pub fn encode_bloom_filter(filter : SplitBlockBloomFilter) -> Bytes {
  let header : BloomFilterHeader = {
    num_bytes: filter.num_bytes(),
    algorithm: SplitBlock,
    hash: XxHash,
    compression: Uncompressed,
  }
  let hdr_bytes = encode_bloom_filter_header(header)
  let bitset = filter.to_bytes()
  let buf = @buffer.Buffer(capacity=hdr_bytes.length() + bitset.length())
  buf.write_bytesview(hdr_bytes[:])
  buf.write_bytesview(bitset[:])
  buf.to_bytes()
}

///|
/// Decode a complete Parquet Bloom Filter payload (`BloomFilterHeader` + `SplitBlockBloomFilter`)
/// starting at `offset` in `data`.
pub fn decode_bloom_filter(
  data : Bytes,
  offset~ : Int32 = 0,
) -> (BloomFilterHeader, SplitBlockBloomFilter) raise FormatError {
  let (header, hdr_len) = decode_bloom_filter_header(data, offset~)
  let bitset_start = offset + hdr_len
  let nb = header.num_bytes
  if nb < SBBF_MIN_BYTES || nb > SBBF_MAX_BYTES || (nb & (nb - 1)) != 0 {
    raise FormatError::Thrift(
      "invalid BloomFilterHeader.numBytes: " + nb.to_string(),
    )
  }
  if nb > data.length() - bitset_start {
    raise FormatError::Thrift("truncated bloom filter bitset")
  }
  let bitset = FixedArray::make(nb, b'\x00')
  bitset.blit_from_bytes(0, data, bitset_start, nb)
  let filter = SplitBlockBloomFilter::from_bytes(Bytes::from_array(bitset[:]))
  (header, filter)
}
