///|
/// High-level errors raised by `moon_parquet` reader, writer, and table operations.
#derive(Eq, @debug.Debug)
pub suberror ParquetError {
  Format(String)
  Encoding(String)
  Compression(String)
  SchemaMismatch(String)
  ColumnNotFound(String)
  InvalidArgument(String)
  UnsupportedFeature(String)
}

///|
/// Format a `ParquetError` into a human-readable diagnostic string.
pub fn ParquetError::to_string(self : ParquetError) -> String {
  match self {
    Format(msg) => "FormatError: " + msg
    Encoding(msg) => "EncodingError: " + msg
    Compression(msg) => "CompressionError: " + msg
    SchemaMismatch(msg) => "SchemaMismatch: " + msg
    ColumnNotFound(name) => "ColumnNotFound: " + name
    InvalidArgument(msg) => "InvalidArgument: " + msg
    UnsupportedFeature(msg) => "UnsupportedFeature: " + msg
  }
}

///|
fn format_err_to_parquet(err : @format.FormatError) -> ParquetError {
  let msg = match err {
    @format.FormatError::Thrift(s) => "Thrift(" + s + ")"
    @format.FormatError::Compression(s) => "Compression(" + s + ")"
    @format.FormatError::Encoding(s) => "Encoding(" + s + ")"
    @format.FormatError::InvalidMagic => "InvalidMagic"
    @format.FormatError::TruncatedFooter => "TruncatedFooter"
    @format.FormatError::InvalidFooterLength(n) =>
      "InvalidFooterLength(" + n.to_string() + ")"
    @format.FormatError::MissingRequiredField(f) =>
      "MissingRequiredField(" + f + ")"
    @format.FormatError::InvalidEnum(name, id) =>
      "InvalidEnum(" + name + ", " + id.to_string() + ")"
    @format.FormatError::InvalidSchema(s) => "InvalidSchema(" + s + ")"
  }
  ParquetError::Format(msg)
}

///|
fn encoding_err_to_parquet(err : @encoding.EncodingError) -> ParquetError {
  let msg = match err {
    @encoding.EncodingError::UnexpectedEof => "UnexpectedEof"
    @encoding.EncodingError::InvalidData(s) => "InvalidData(" + s + ")"
    @encoding.EncodingError::InvalidBitWidth(bw) =>
      "InvalidBitWidth(" + bw.to_string() + ")"
    @encoding.EncodingError::LengthMismatch(expected~, actual~) =>
      "LengthMismatch(expected=" +
      expected.to_string() +
      ", actual=" +
      actual.to_string() +
      ")"
    @encoding.EncodingError::UnsupportedEncoding(id) =>
      "UnsupportedEncoding(" + id.to_string() + ")"
  }
  ParquetError::Encoding(msg)
}

///|
fn compression_err_to_parquet(
  err : @compression.CompressionError,
) -> ParquetError {
  let msg = match err {
    @compression.CompressionError::UnsupportedCodec(id) =>
      "UnsupportedCodec(" + id.to_string() + ")"
    @compression.CompressionError::UnexpectedEof => "UnexpectedEof"
    @compression.CompressionError::CorruptData(s) => "CorruptData(" + s + ")"
    @compression.CompressionError::InvalidOffset(off) =>
      "InvalidOffset(" + off.to_string() + ")"
    @compression.CompressionError::SizeMismatch(expected~, actual~) =>
      "SizeMismatch(expected=" +
      expected.to_string() +
      ", actual=" +
      actual.to_string() +
      ")"
    @compression.CompressionError::CrcMismatch(expected~, actual~) =>
      "CrcMismatch(expected=" +
      expected.to_string() +
      ", actual=" +
      actual.to_string() +
      ")"
    @compression.CompressionError::SizeLimitExceeded(n) =>
      "SizeLimitExceeded(" + n.to_string() + ")"
  }
  ParquetError::Compression(msg)
}
