///|
/// Supported Apache Parquet compression codecs.
#derive(Eq, @debug.Debug)
pub(all) enum Codec {
  Uncompressed
  Snappy
  Gzip
  Zstd
  Lz4Raw
}

///|
/// Errors raised during compression/decompression or codec resolution.
#derive(Eq, @debug.Debug)
pub suberror CompressionError {
  UnsupportedCodec(Int32)
  UnexpectedEof
  CorruptData(String)
  InvalidOffset(Int32)
  SizeMismatch(expected~ : Int32, actual~ : Int32)
  CrcMismatch(expected~ : UInt32, actual~ : UInt32)
  SizeLimitExceeded(Int32)
}

///|
/// Safety cap on decompressed buffer size (256 MiB) to guard against
/// corrupted or malicious length headers.
const MAX_DECOMPRESS_SIZE : Int32 = 268435456

///|
/// Convert a `Codec` to its Apache Parquet Thrift `CompressionCodec` enum ID.
pub fn Codec::to_thrift_id(self : Codec) -> Int32 {
  match self {
    Uncompressed => 0
    Snappy => 1
    Gzip => 2
    Zstd => 6
    Lz4Raw => 7
  }
}

///|
/// Convert an Apache Parquet Thrift `CompressionCodec` enum ID to a `Codec`.
pub fn Codec::from_thrift_id(id : Int32) -> Codec raise CompressionError {
  match id {
    0 => Uncompressed
    1 => Snappy
    2 => Gzip
    6 => Zstd
    7 => Lz4Raw
    _ => raise UnsupportedCodec(id)
  }
}

///|
/// Compress raw bytes using the selected Parquet `Codec`.
pub fn compress(codec : Codec, data : Bytes) -> Bytes {
  match codec {
    Uncompressed => data
    Snappy => snappy_compress(data)
    Gzip => gzip_compress(data)
    Zstd => zstd_compress(data)
    Lz4Raw => lz4_raw_compress(data)
  }
}

///|
/// Decompress bytes using the selected Parquet `Codec`.
///
/// If `uncompressed_size` is provided, verifies the decoded byte length matches.
pub fn decompress(
  codec : Codec,
  data : Bytes,
  uncompressed_size? : Int32,
) -> Bytes raise CompressionError {
  let out = match codec {
    Uncompressed => data
    Snappy => snappy_decompress(data)
    Gzip => gzip_decompress(data)
    Zstd => zstd_decompress(data)
    Lz4Raw => lz4_raw_decompress(data)
  }
  match uncompressed_size {
    Some(expected) =>
      if out.length() != expected {
        raise SizeMismatch(expected~, actual=out.length())
      }
    None => ()
  }
  out
}
