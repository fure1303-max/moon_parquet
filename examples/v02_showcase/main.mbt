///|
/// MoonParquet v0.2 End-to-End Showcase:
///   1. Streaming Multi-Row-Group Writer (`ParquetStreamWriter`) & Reader (`ParquetFileReader`)
///   2. Pure-MoonBit Zstd & LZ4_RAW Compression + Split-Block Bloom Filters + Page Index
///   3. Rich Logical Types (DATE, TIMESTAMP_MILLIS, DECIMAL, UUID)
///   4. Columnar Analytics (GroupBy + Sort + Hash Join)
///   5. Dremel Nested Schema (Struct + List + Map) Roundtrip
fn build_batch(
  rg_idx : Int32,
  batch_rows : Int32,
) -> @pq.Table raise @pq.ParquetError {
  let ids : Array[Int64?] = Array(capacity=batch_rows)
  let cust_ids : Array[Int64?] = Array(capacity=batch_rows)
  let dates : Array[Int32?] = Array(capacity=batch_rows)
  let regions : Array[String?] = Array(capacity=batch_rows)
  let amounts : Array[Int64?] = Array(capacity=batch_rows)
  let region_names = ["us-west", "eu-central", "ap-east", "sa-east"]
  let base_date = 20089 // 2025-01-01
  for i in 0..<batch_rows {
    ids.push(Some((rg_idx * batch_rows + i).to_int64()))
    // Interleaved customer_id mod 4 -> every RG has Min/Max ~[1000..9999]
    cust_ids.push(Some((1000 + i * 50 + rg_idx).to_int64()))
    dates.push(Some(base_date + rg_idx * 15 + i / 10))
    regions.push(Some(region_names[rg_idx % 4]))
    amounts.push(Some(((rg_idx + 1) * 15000 + i % 20 * 450).to_int64()))
  }
  @pq.TableBuilder::new()
  .add_int64("event_id", ids, nullable=false)
  .add_int64("customer_id", cust_ids, nullable=false)
  .add_date("order_date", dates, nullable=false)
  .add_string("region", regions, nullable=false)
  .add_decimal_int64("revenue_usd", amounts, 12, 2, nullable=false)
  .build()
}

///|
fn main {
  println("===================================================================")
  println(
    "  MoonParquet v" +
    @pq.VERSION +
    " Showcase: Streaming + Bloom + PageIdx + Dremel",
  )
  println("===================================================================")
  try {
    // 1. Streaming write with LZ4_RAW
    let b0 = build_batch(0, 60)
    let sw = @pq.ParquetStreamWriter::from_table_schema(b0, config={
      ..@pq.WriterConfig::default(),
      codec: @compression.Codec::Lz4Raw,
      row_group_size: 60,
    })
    sw.write_batch(b0)
    sw.write_batch(build_batch(1, 60))
    sw.write_batch(build_batch(2, 60))
    sw.write_batch(build_batch(3, 60))
    let streamed_bytes = sw.finish()
    println(
      "\n[1] ParquetStreamWriter (LZ4_RAW): wrote " +
      sw.rows_written().to_string() +
      " rows across " +
      sw.row_groups_written().to_string() +
      " row groups (" +
      streamed_bytes.length().to_string() +
      " bytes)",
    )

    // Stream back with ParquetFileReader + predicate pushdown
    let reader = @pq.ParquetFileReader::open(streamed_bytes)
    let mut batches_read = 0
    let mut rows_read = 0
    while true {
      match
        reader.next_batch(options={
          columns: Some(["order_date", "region", "revenue_usd"]),
          predicate: Some(
            @pq.Predicate::Eq("region", @pq.Value::String("ap-east")),
          ),
          max_rows: None,
        }) {
        Some(batch) => {
          batches_read += 1
          rows_read += batch.num_rows()
        }
        None => break
      }
    }
    println(
      "    ParquetFileReader::next_batch(region='ap-east'): decoded " +
      batches_read.to_string() +
      "/" +
      reader.num_row_groups().to_string() +
      " RGs -> " +
      rows_read.to_string() +
      " rows",
    )

    // 2. Zstd + Split-Block Bloom Filter + Multi-Page Page Index
    let full_tbl = @pq.read_parquet(streamed_bytes)
    let indexed_zstd = @pq.write_parquet(full_tbl, config={
      ..@pq.WriterConfig::default(),
      codec: @compression.Codec::Zstd,
      row_group_size: 60,
      write_statistics: true,
      write_bloom_filter: true,
      bloom_filter_fpp: 0.01,
      write_page_index: true,
      data_page_max_rows: 20,
    })
    // Query interleaved customer_id = 1000 + 35*50 + 2 = 2752 (exists ONLY in RG 2, page 1)
    let res = @pq.read_parquet_with_options(indexed_zstd, {
      columns: Some([
        "event_id", "customer_id", "order_date", "region", "revenue_usd",
      ]),
      predicate: Some(@pq.Predicate::Eq("customer_id", @pq.Value::Int64(2752L))),
      max_rows: None,
    })
    println(
      "\n[2] Zstd + Split-Block Bloom Filter + Page Index (" +
      indexed_zstd.length().to_string() +
      " bytes):",
    )
    println(
      "    Query WHERE customer_id = 2752 -> RGs pruned: " +
      res.stats.row_groups_pruned.to_string() +
      "/" +
      res.stats.total_row_groups.to_string() +
      " (by Bloom Filter: " +
      res.stats.row_groups_pruned_by_bloom.to_string() +
      "), Data Pages skipped: " +
      res.stats.pages_skipped.to_string(),
    )
    println(res.table.pretty_table())

    // 3. Analytics: GroupBy + Sort + Inner Join
    let regional = full_tbl
      .group_by(["region"], [
        @pq.AggSpec::count("orders"),
        @pq.AggSpec::sum("revenue_usd", "total_rev_cents"),
      ])
      .sort_by([("total_rev_cents", false)])
    let targets = @pq.TableBuilder::new()
      .add_string(
        "region_key",
        [Some("us-west"), Some("eu-central"), Some("ap-east"), Some("sa-east")],
        nullable=false,
      )
      .add_string(
        "lead",
        [Some("Alice"), Some("Bob"), Some("Chen"), Some("Diego")],
        nullable=false,
      )
      .build()
    let enriched = regional.inner_join(targets, "region", "region_key")
    println("[3] GroupBy + Sort + Hash InnerJoin:")
    println(enriched.pretty_table())

    // 4. Dremel Nested Struct / List / Map Roundtrip (Zstd)
    let nested_schema = @pq.build_nested_schema([
      @pq.NestedField::Primitive(
        name="id",
        physical_type=@format.PhysicalType::Int64,
        repetition=@format.FieldRepetitionType::Required,
        logical_type=None,
        converted_type=None,
        type_length=None,
      ),
      @pq.NestedField::List(
        name="tags",
        repetition=@format.FieldRepetitionType::Optional,
        element=@pq.NestedField::Primitive(
          name="element",
          physical_type=@format.PhysicalType::ByteArray,
          repetition=@format.FieldRepetitionType::Optional,
          logical_type=Some(@format.LogicalType::String),
          converted_type=Some(@format.ConvertedType::Utf8),
          type_length=None,
        ),
      ),
      @pq.NestedField::Map(
        name="meta",
        repetition=@format.FieldRepetitionType::Optional,
        key=@pq.NestedField::Primitive(
          name="key",
          physical_type=@format.PhysicalType::ByteArray,
          repetition=@format.FieldRepetitionType::Required,
          logical_type=Some(@format.LogicalType::String),
          converted_type=Some(@format.ConvertedType::Utf8),
          type_length=None,
        ),
        value=@pq.NestedField::Primitive(
          name="value",
          physical_type=@format.PhysicalType::Int32,
          repetition=@format.FieldRepetitionType::Optional,
          logical_type=None,
          converted_type=None,
          type_length=None,
        ),
      ),
    ])
    let nested_rows : Array[@pq.NestedValue] = [
      @pq.NestedValue::Struct([
        ("id", @pq.NestedValue::Primitive(@pq.Value::Int64(1L))),
        (
          "tags",
          @pq.NestedValue::List([
            @pq.NestedValue::Primitive(@pq.Value::String("zstd")),
            @pq.NestedValue::Primitive(@pq.Value::String("bloom")),
          ]),
        ),
        (
          "meta",
          @pq.NestedValue::Map([
            (
              @pq.NestedValue::Primitive(@pq.Value::String("score")),
              @pq.NestedValue::Primitive(@pq.Value::Int32(99)),
            ),
          ]),
        ),
      ]),
      @pq.NestedValue::Struct([
        ("id", @pq.NestedValue::Primitive(@pq.Value::Int64(2L))),
        ("tags", @pq.NestedValue::List([])),
        ("meta", @pq.NestedValue::Null),
      ]),
    ]
    let nested_bytes = @pq.write_nested_parquet(nested_schema, nested_rows, config={
      ..@pq.WriterConfig::default(),
      codec: @compression.Codec::Zstd,
    })
    let decoded_nested = @pq.read_nested_parquet(nested_bytes)
    println(
      "[4] Dremel Nested Parquet (Zstd, " +
      nested_bytes.length().to_string() +
      " bytes, roundtrip=" +
      (decoded_nested == nested_rows).to_string() +
      "):",
    )
    for row in decoded_nested {
      println("    " + row.to_json())
    }
  } catch {
    err => println("Error: " + err.to_string())
  }
}
