///|
/// Errors raised while decoding or validating Apache Parquet format structures.
#derive(Eq, @debug.Debug)
pub suberror FormatError {
  Thrift(String)
  Compression(String)
  Encoding(String)
  InvalidMagic
  TruncatedFooter
  InvalidFooterLength(Int32)
  MissingRequiredField(String)
  InvalidEnum(String, Int32)
  InvalidSchema(String)
}

///|
/// Apache Parquet physical storage types (`Type` enum in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) enum PhysicalType {
  Boolean
  Int32
  Int64
  Int96
  Float
  Double
  ByteArray
  FixedLenByteArray
}

///|
pub fn PhysicalType::to_thrift_id(self : PhysicalType) -> Int32 {
  match self {
    Boolean => 0
    Int32 => 1
    Int64 => 2
    Int96 => 3
    Float => 4
    Double => 5
    ByteArray => 6
    FixedLenByteArray => 7
  }
}

///|
pub fn PhysicalType::from_thrift_id(
  id : Int32,
) -> PhysicalType raise FormatError {
  match id {
    0 => Boolean
    1 => Int32
    2 => Int64
    3 => Int96
    4 => Float
    5 => Double
    6 => ByteArray
    7 => FixedLenByteArray
    _ => raise InvalidEnum("PhysicalType", id)
  }
}

///|
pub fn PhysicalType::to_string(self : PhysicalType) -> String {
  match self {
    Boolean => "BOOLEAN"
    Int32 => "INT32"
    Int64 => "INT64"
    Int96 => "INT96"
    Float => "FLOAT"
    Double => "DOUBLE"
    ByteArray => "BYTE_ARRAY"
    FixedLenByteArray => "FIXED_LEN_BYTE_ARRAY"
  }
}

///|
/// Legacy Apache Parquet converted types (`ConvertedType` enum in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) enum ConvertedType {
  Utf8
  Map
  MapKeyValue
  List
  Enum
  Decimal
  Date
  TimeMillis
  TimeMicros
  TimestampMillis
  TimestampMicros
  Uint8
  Uint16
  Uint32
  Uint64
  Int8
  Int16
  Int32
  Int64
  Json
  Bson
  Interval
}

///|
pub fn ConvertedType::to_thrift_id(self : ConvertedType) -> Int32 {
  match self {
    Utf8 => 0
    Map => 1
    MapKeyValue => 2
    List => 3
    Enum => 4
    Decimal => 5
    Date => 6
    TimeMillis => 7
    TimeMicros => 8
    TimestampMillis => 9
    TimestampMicros => 10
    Uint8 => 11
    Uint16 => 12
    Uint32 => 13
    Uint64 => 14
    Int8 => 15
    Int16 => 16
    Int32 => 17
    Int64 => 18
    Json => 19
    Bson => 20
    Interval => 21
  }
}

///|
pub fn ConvertedType::from_thrift_id(
  id : Int32,
) -> ConvertedType raise FormatError {
  match id {
    0 => Utf8
    1 => Map
    2 => MapKeyValue
    3 => List
    4 => Enum
    5 => Decimal
    6 => Date
    7 => TimeMillis
    8 => TimeMicros
    9 => TimestampMillis
    10 => TimestampMicros
    11 => Uint8
    12 => Uint16
    13 => Uint32
    14 => Uint64
    15 => Int8
    16 => Int16
    17 => Int32
    18 => Int64
    19 => Json
    20 => Bson
    21 => Interval
    _ => raise InvalidEnum("ConvertedType", id)
  }
}

///|
/// Repetition requirement for a Parquet schema element (`FieldRepetitionType`).
#derive(Eq, @debug.Debug)
pub(all) enum FieldRepetitionType {
  Required
  Optional
  Repeated
}

///|
pub fn FieldRepetitionType::to_thrift_id(self : FieldRepetitionType) -> Int32 {
  match self {
    Required => 0
    Optional => 1
    Repeated => 2
  }
}

///|
pub fn FieldRepetitionType::from_thrift_id(
  id : Int32,
) -> FieldRepetitionType raise FormatError {
  match id {
    0 => Required
    1 => Optional
    2 => Repeated
    _ => raise InvalidEnum("FieldRepetitionType", id)
  }
}

///|
pub fn FieldRepetitionType::to_string(self : FieldRepetitionType) -> String {
  match self {
    Required => "REQUIRED"
    Optional => "OPTIONAL"
    Repeated => "REPEATED"
  }
}

///|
/// Parquet page type (`PageType` enum in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) enum PageType {
  DataPage
  IndexPage
  DictionaryPage
  DataPageV2
}

///|
pub fn PageType::to_thrift_id(self : PageType) -> Int32 {
  match self {
    DataPage => 0
    IndexPage => 1
    DictionaryPage => 2
    DataPageV2 => 3
  }
}

///|
pub fn PageType::from_thrift_id(id : Int32) -> PageType raise FormatError {
  match id {
    0 => DataPage
    1 => IndexPage
    2 => DictionaryPage
    3 => DataPageV2
    _ => raise InvalidEnum("PageType", id)
  }
}

///|
/// Time precision unit (`TimeUnit` union in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) enum TimeUnit {
  Millis
  Micros
  Nanos
}

///|
/// Modern Apache Parquet logical type (`LogicalType` union in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) enum LogicalType {
  String
  Map
  List
  Enum
  Decimal(scale~ : Int32, precision~ : Int32)
  Date
  Time(is_adjusted_to_utc~ : Bool, unit~ : TimeUnit)
  Timestamp(is_adjusted_to_utc~ : Bool, unit~ : TimeUnit)
  Integer(bit_width~ : Int32, is_signed~ : Bool)
  Unknown
  Json
  Bson
  Uuid
  Float16
}

///|
/// Column or page statistics (`Statistics` struct in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct Statistics {
  max : Bytes?
  min : Bytes?
  null_count : Int64?
  distinct_count : Int64?
  max_value : Bytes?
  min_value : Bytes?
  is_max_value_exact : Bool?
  is_min_value_exact : Bool?
}

///|
/// Node in Parquet's flat pre-order schema tree (`SchemaElement` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct SchemaElement {
  physical_type : PhysicalType?
  type_length : Int32?
  repetition_type : FieldRepetitionType?
  name : String
  num_children : Int32?
  converted_type : ConvertedType?
  scale : Int32?
  precision : Int32?
  field_id : Int32?
  logical_type : LogicalType?
}

///|
/// Key-value metadata pair (`KeyValue` struct in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct KeyValue {
  key : String
  value : String?
}

///|
/// Sort order description for a column in a row group (`SortingColumn`).
#derive(Eq, @debug.Debug)
pub(all) struct SortingColumn {
  column_idx : Int32
  descending : Bool
  nulls_first : Bool
}

///|
/// Count of pages using a specific page type and encoding (`PageEncodingStats`).
#derive(Eq, @debug.Debug)
pub(all) struct PageEncodingStats {
  page_type : PageType
  encoding : @encoding.Encoding
  count : Int32
}

///|
/// Metadata for a column chunk (`ColumnMetaData` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct ColumnMetaData {
  physical_type : PhysicalType
  encodings : Array[@encoding.Encoding]
  path_in_schema : Array[String]
  codec : @compression.Codec
  num_values : Int64
  total_uncompressed_size : Int64
  total_compressed_size : Int64
  key_value_metadata : Array[KeyValue]?
  data_page_offset : Int64
  index_page_offset : Int64?
  dictionary_page_offset : Int64?
  statistics : Statistics?
  encoding_stats : Array[PageEncodingStats]?
  bloom_filter_offset : Int64?
  bloom_filter_length : Int32?
}

///|
/// Column chunk location and metadata (`ColumnChunk` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct ColumnChunk {
  file_path : String?
  file_offset : Int64
  meta_data : ColumnMetaData?
  offset_index_offset : Int64?
  offset_index_length : Int32?
  column_index_offset : Int64?
  column_index_length : Int32?
}

///|
/// Row group metadata (`RowGroup` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct RowGroup {
  columns : Array[ColumnChunk]
  total_byte_size : Int64
  num_rows : Int64
  sorting_columns : Array[SortingColumn]?
  file_offset : Int64?
  total_compressed_size : Int64?
  ordinal : Int32?
}

///|
/// Top-level Parquet file footer metadata (`FileMetaData` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct FileMetaData {
  version : Int32
  schema : Array[SchemaElement]
  num_rows : Int64
  row_groups : Array[RowGroup]
  key_value_metadata : Array[KeyValue]?
  created_by : String?
}

///|
/// Data page v1 header (`DataPageHeader` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct DataPageHeader {
  num_values : Int32
  encoding : @encoding.Encoding
  definition_level_encoding : @encoding.Encoding
  repetition_level_encoding : @encoding.Encoding
  statistics : Statistics?
}

///|
/// Data page v2 header (`DataPageHeaderV2` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct DataPageHeaderV2 {
  num_values : Int32
  num_nulls : Int32
  num_rows : Int32
  encoding : @encoding.Encoding
  definition_levels_byte_length : Int32
  repetition_levels_byte_length : Int32
  is_compressed : Bool
  statistics : Statistics?
}

///|
/// Dictionary page header (`DictionaryPageHeader` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct DictionaryPageHeader {
  num_values : Int32
  encoding : @encoding.Encoding
  is_sorted : Bool?
}

///|
/// Unified page header preceding every Parquet page (`PageHeader` in `parquet.thrift`).
#derive(Eq, @debug.Debug)
pub(all) struct PageHeader {
  page_type : PageType
  uncompressed_page_size : Int32
  compressed_page_size : Int32
  crc : Int32?
  data_page_header : DataPageHeader?
  dictionary_page_header : DictionaryPageHeader?
  data_page_header_v2 : DataPageHeaderV2?
}
