///|
fn build_demo_telemetry() -> @pq.Table raise @pq.ParquetError {
  let n = 180
  let ids : Array[Int64?] = Array(capacity=n)
  let cust_ids : Array[Int64?] = Array(capacity=n)
  let dates : Array[Int32?] = Array(capacity=n)
  let devices : Array[String?] = Array(capacity=n)
  let regions : Array[String?] = Array(capacity=n)
  let temps : Array[Double?] = Array(capacity=n)
  let alerts : Array[Bool?] = Array(capacity=n)
  let region_names = ["us-west", "eu-central", "ap-east"]
  let base_date = 20089 // 2025-01-01
  for i in 0..<n {
    let rg = i / 60
    let local_i = i % 60
    ids.push(Some(1_735_689_600_000L + i.to_int64() * 60_000L))
    // Interleaved customer_id mod 3 across RGs so Min/Max overlaps while Bloom Filter prunes!
    cust_ids.push(Some((1000 + local_i * 50 + rg).to_int64()))
    dates.push(Some(base_date + rg * 15 + local_i / 4))
    let dev_num = i % 6 + 1
    devices.push(Some("edge-node-0" + dev_num.to_string()))
    regions.push(Some(region_names[rg]))
    if i % 15 == 7 {
      temps.push(None)
    } else {
      let base = match rg {
        0 => 22.0
        1 => 48.0
        _ => 76.0
      }
      temps.push(
        Some(
          base +
          (local_i / 20).to_double() * 8.0 +
          (local_i % 10).to_double() * 0.5,
        ),
      )
    }
    alerts.push(Some(rg == 2 && i % 3 == 0))
  }
  @pq.TableBuilder::new()
  .add_timestamp_millis("ts_utc", ids, nullable=false)
  .add_int64("customer_id", cust_ids, nullable=false)
  .add_date("event_date", dates, nullable=false)
  .add_string("device_id", devices, nullable=false)
  .add_string("region", regions, nullable=false)
  .add_double("temp_c", temps, nullable=true)
  .add_bool("alert", alerts, nullable=false)
  .build()
}

///|
fn parse_cli_codec(s : String) -> @compression.Codec {
  match s {
    "none" | "uncompressed" => @compression.Codec::Uncompressed
    "snappy" => @compression.Codec::Snappy
    "gzip" => @compression.Codec::Gzip
    "lz4" | "lz4_raw" => @compression.Codec::Lz4Raw
    "zstd" => @compression.Codec::Zstd
    _ => @compression.Codec::Zstd
  }
}

///|
fn codec_label(c : @compression.Codec) -> String {
  match c {
    @compression.Codec::Uncompressed => "UNCOMPRESSED"
    @compression.Codec::Snappy => "SNAPPY"
    @compression.Codec::Gzip => "GZIP"
    @compression.Codec::Lz4Raw => "LZ4_RAW"
    @compression.Codec::Zstd => "ZSTD"
  }
}

///|
fn build_demo_nested(
  codec : @compression.Codec,
) -> Bytes raise @pq.ParquetError {
  let schema = @pq.build_nested_schema([
    @pq.NestedField::Primitive(
      name="order_id",
      physical_type=@format.PhysicalType::Int64,
      repetition=@format.FieldRepetitionType::Required,
      logical_type=None,
      converted_type=None,
      type_length=None,
    ),
    @pq.NestedField::Struct(
      name="customer",
      repetition=@format.FieldRepetitionType::Optional,
      fields=[
        @pq.NestedField::Primitive(
          name="name",
          physical_type=@format.PhysicalType::ByteArray,
          repetition=@format.FieldRepetitionType::Required,
          logical_type=Some(@format.LogicalType::String),
          converted_type=Some(@format.ConvertedType::Utf8),
          type_length=None,
        ),
        @pq.NestedField::Primitive(
          name="tier",
          physical_type=@format.PhysicalType::ByteArray,
          repetition=@format.FieldRepetitionType::Optional,
          logical_type=Some(@format.LogicalType::String),
          converted_type=Some(@format.ConvertedType::Utf8),
          type_length=None,
        ),
      ],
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
      name="attrs",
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
        physical_type=@format.PhysicalType::ByteArray,
        repetition=@format.FieldRepetitionType::Optional,
        logical_type=Some(@format.LogicalType::String),
        converted_type=Some(@format.ConvertedType::Utf8),
        type_length=None,
      ),
    ),
  ])
  let rows : Array[@pq.NestedValue] = [
    @pq.NestedValue::Struct([
      ("order_id", @pq.NestedValue::Primitive(@pq.Value::Int64(1001L))),
      (
        "customer",
        @pq.NestedValue::Struct([
          ("name", @pq.NestedValue::Primitive(@pq.Value::String("Lin Wei"))),
          ("tier", @pq.NestedValue::Primitive(@pq.Value::String("enterprise"))),
        ]),
      ),
      (
        "tags",
        @pq.NestedValue::List([
          @pq.NestedValue::Primitive(@pq.Value::String("zstd")),
          @pq.NestedValue::Primitive(@pq.Value::String("bloom")),
        ]),
      ),
      (
        "attrs",
        @pq.NestedValue::Map([
          (
            @pq.NestedValue::Primitive(@pq.Value::String("region")),
            @pq.NestedValue::Primitive(@pq.Value::String("ap-east")),
          ),
        ]),
      ),
    ]),
    @pq.NestedValue::Struct([
      ("order_id", @pq.NestedValue::Primitive(@pq.Value::Int64(1002L))),
      ("customer", @pq.NestedValue::Null),
      ("tags", @pq.NestedValue::List([])),
      ("attrs", @pq.NestedValue::Null),
    ]),
  ]
  @pq.write_nested_parquet(schema, rows, config={
    ..@pq.WriterConfig::default(),
    codec,
    row_group_size: 10,
  })
}

///|
fn print_inspect(bytes : Bytes) -> Unit raise @pq.ParquetError {
  let (meta, schema) = @pq.read_metadata(bytes)
  println("File Size  : " + bytes.length().to_string() + " bytes")
  println(
    "Rows / RGs : " +
    meta.num_rows.to_string() +
    " rows, " +
    meta.row_groups.length().to_string() +
    " row groups",
  )
  println("\nSchema Tree:")
  println(schema.format_tree(meta))
  println("Row-Group Bloom Filter & Page Index Metadata:")
  for rg_i in 0..<meta.row_groups.length() {
    let rg = meta.row_groups[rg_i]
    println(
      "  RG #" + rg_i.to_string() + " (" + rg.num_rows.to_string() + " rows):",
    )
    for col_i in 0..<rg.columns.length() {
      let cc = rg.columns[col_i]
      let cname = schema.column(col_i).dotted_name
      let bf_info = match cc.meta_data {
        Some(md) =>
          match (md.bloom_filter_offset, md.bloom_filter_length) {
            (Some(off), Some(len)) =>
              "Bloom@" + off.to_string() + "(" + len.to_string() + "B)"
            _ => "no-bloom"
          }
        None => "no-meta"
      }
      let pi_info = match (cc.column_index_offset, cc.offset_index_offset) {
        (Some(_), Some(oi_off)) => {
          let oi = @format.decode_offset_index(bytes, offset=oi_off.to_int()) catch {
            _ => { page_locations: [], unencoded_byte_array_data_bytes: None, }
          }
          "PageIdx(" + oi.page_locations.length().to_string() + " pages)"
        }
        _ => "no-page-idx"
      }
      println("    - " + cname + " : " + bf_info + " | " + pi_info)
    }
  }
}

///|
fn strip_prefix(s : String, prefix : String) -> String? {
  if s.has_prefix(prefix) {
    Some(s[prefix.length():].to_owned())
  } else {
    None
  }
}

///|
fn main {
  let raw_args = @env.args()
  let mut subcmd = "demo"
  let mut codec = @compression.Codec::Zstd
  let mut sort_col : String? = None
  let mut sort_asc = true
  let mut group_col : String? = None

  // Parse CLI arguments (skip argv[0] program name)
  let mut idx = 1
  while idx < raw_args.length() {
    let arg = raw_args[idx]
    if arg == "inspect" || arg == "query" || arg == "nested" || arg == "demo" {
      subcmd = arg
    } else if strip_prefix(arg, "--codec=") is Some(v) {
      codec = parse_cli_codec(v)
    } else if strip_prefix(arg, "codec=") is Some(v) {
      codec = parse_cli_codec(v)
    } else if arg == "--codec" && idx + 1 < raw_args.length() {
      idx += 1
      codec = parse_cli_codec(raw_args[idx])
    } else if strip_prefix(arg, "--sort=") is Some(v) {
      if v.has_suffix(":desc") {
        sort_col = Some(v[:v.length() - 5].to_owned())
        sort_asc = false
      } else if v.has_suffix(":asc") {
        sort_col = Some(v[:v.length() - 4].to_owned())
        sort_asc = true
      } else {
        sort_col = Some(v)
        sort_asc = true
      }
    } else if arg == "--sort" && idx + 1 < raw_args.length() {
      idx += 1
      let v = raw_args[idx]
      if v.has_suffix(":desc") {
        sort_col = Some(v[:v.length() - 5].to_owned())
        sort_asc = false
      } else if v.has_suffix(":asc") {
        sort_col = Some(v[:v.length() - 4].to_owned())
        sort_asc = true
      } else {
        sort_col = Some(v)
        sort_asc = true
      }
    } else if strip_prefix(arg, "--group-by=") is Some(v) {
      group_col = Some(v)
    } else if arg == "--group-by" && idx + 1 < raw_args.length() {
      idx += 1
      group_col = Some(raw_args[idx])
    }
    idx += 1
  }

  println("===================================================================")
  println(
    "  MoonParquet v" +
    @pq.VERSION +
    " — Pure-MoonBit Apache Parquet v2 Engine",
  )
  println("===================================================================")
  try {
    if subcmd == "nested" {
      let nested_bytes = build_demo_nested(codec)
      let (meta, schema) = @pq.read_metadata(nested_bytes)
      println(
        "\n[nested] Codec=" +
        codec_label(codec) +
        ", Size=" +
        nested_bytes.length().to_string() +
        " bytes",
      )
      println(schema.format_tree(meta))
      let rows = @pq.read_nested_parquet(nested_bytes)
      println(
        "Reassembled Dremel Nested JSON (" +
        rows.length().to_string() +
        " rows):",
      )
      for r in rows {
        println("  " + r.to_json())
      }
      return
    }

    let table = build_demo_telemetry()
    let cfg : @pq.WriterConfig = {
      ..@pq.WriterConfig::default(),
      codec,
      encoding: @pq.ColumnEncoding::Auto,
      row_group_size: 60,
      write_statistics: true,
      write_bloom_filter: true,
      bloom_filter_fpp: 0.01,
      write_page_index: true,
      data_page_max_rows: 20,
    }
    let parquet_bytes = @pq.write_parquet(table, config=cfg)

    if subcmd == "inspect" {
      println("\n[inspect] Codec=" + codec_label(codec))
      print_inspect(parquet_bytes)
      return
    }

    if subcmd == "query" {
      println("\n[query] Codec=" + codec_label(codec))
      let res = @pq.read_parquet_with_options(parquet_bytes, {
        columns: Some([
          "customer_id", "event_date", "device_id", "region", "temp_c",
        ]),
        predicate: Some(@pq.Predicate::Gte("temp_c", @pq.Value::Double(70.0))),
        max_rows: None,
      })
      println(
        "  Pushdown: RGs pruned=" +
        res.stats.row_groups_pruned.to_string() +
        "/" +
        res.stats.total_row_groups.to_string() +
        " (bloom=" +
        res.stats.row_groups_pruned_by_bloom.to_string() +
        "), pages_skipped=" +
        res.stats.pages_skipped.to_string(),
      )
      let mut out_tbl = res.table
      match group_col {
        Some(gcol) =>
          out_tbl = out_tbl.group_by([gcol], [
            @pq.AggSpec::count("events"),
            @pq.AggSpec::avg("temp_c", "avg_temp_c"),
            @pq.AggSpec::max("temp_c", "max_temp_c"),
          ])
        None => ()
      }
      match sort_col {
        Some(scol) => out_tbl = out_tbl.sort_by([(scol, sort_asc)])
        None => ()
      }
      println(out_tbl.pretty_table(max_rows=15))
      return
    }

    // Default full v0.2 demo showcase
    let (meta, _) = @pq.read_metadata(parquet_bytes)
    let mut total_uncomp = 0L
    let mut total_comp = 0L
    for rg in meta.row_groups {
      total_uncomp += rg.total_byte_size
      match rg.total_compressed_size {
        Some(c) => total_comp += c
        None => ()
      }
    }
    let ratio_pct = if total_uncomp > 0L {
      (total_comp * 100L / total_uncomp).to_int()
    } else {
      100
    }
    println(
      "\n[1] Wrote Parquet (" +
      codec_label(codec) +
      " + Bloom Filter + Page Index): " +
      parquet_bytes.length().to_string() +
      " bytes (" +
      meta.num_rows.to_string() +
      " rows, " +
      meta.row_groups.length().to_string() +
      " RGs, " +
      total_comp.to_string() +
      "/" +
      total_uncomp.to_string() +
      " B = " +
      ratio_pct.to_string() +
      "%)",
    )
    println("\n[2] Metadata, Bloom Filter & Page Index Inspection:")
    print_inspect(parquet_bytes)

    // Bloom Filter + Page Index point lookup (customer_id = 1000 + 35*50 + 2 = 2752 in RG 2)
    println(
      "\n[3] Split-Block Bloom Filter + Page Index Point Lookup (WHERE customer_id = 2752):",
    )
    let bf_res = @pq.read_parquet_with_options(parquet_bytes, {
      columns: Some(["customer_id", "event_date", "region", "temp_c"]),
      predicate: Some(@pq.Predicate::Eq("customer_id", @pq.Value::Int64(2752L))),
      max_rows: None,
    })
    println(
      "    RGs pruned : " +
      bf_res.stats.row_groups_pruned.to_string() +
      "/" +
      bf_res.stats.total_row_groups.to_string() +
      " (by Bloom Filter: " +
      bf_res.stats.row_groups_pruned_by_bloom.to_string() +
      "), Data Pages skipped: " +
      bf_res.stats.pages_skipped.to_string(),
    )
    println(bf_res.table.pretty_table())

    // GroupBy + Sort
    let summary = table
      .group_by(["region"], [
        @pq.AggSpec::count("events"),
        @pq.AggSpec::avg("temp_c", "avg_temp_c"),
        @pq.AggSpec::max("temp_c", "max_temp_c"),
      ])
      .sort_by([("avg_temp_c", false)])
    println("[4] Columnar GroupBy + Sort (ORDER BY avg_temp_c DESC):")
    println(summary.pretty_table())

    // Nested Dremel JSON
    let nested_bytes = build_demo_nested(codec)
    let nested_rows = @pq.read_nested_parquet(nested_bytes)
    println(
      "[5] Dremel Nested Struct/List/Map (" +
      codec_label(codec) +
      ", " +
      nested_bytes.length().to_string() +
      " bytes):",
    )
    for r in nested_rows {
      println("    " + r.to_json())
    }
  } catch {
    err => println("Parquet error: " + err.to_string())
  }
}
