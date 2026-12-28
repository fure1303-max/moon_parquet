///|
fn build_demo_telemetry() -> @pq.Table raise @pq.ParquetError {
  let n = 120
  let ids : Array[Int64?] = Array(capacity=n)
  let devices : Array[String?] = Array(capacity=n)
  let regions : Array[String?] = Array(capacity=n)
  let temps : Array[Double?] = Array(capacity=n)
  let voltages : Array[Float?] = Array(capacity=n)
  let alerts : Array[Bool?] = Array(capacity=n)
  let region_names = ["us-west", "eu-central", "ap-east"]
  for i in 0..<n {
    let rg = i / 40
    ids.push(Some(1_700_000_000_000L + i.to_int64() * 1000L))
    let dev_num = i % 6 + 1
    devices.push(Some("edge-node-0" + dev_num.to_string()))
    regions.push(Some(region_names[rg]))
    // Each row group occupies a distinct temperature band so predicate pushdown prunes RGs
    if i % 15 == 7 {
      temps.push(None)
    } else {
      let base = match rg {
        0 => 22.0
        1 => 48.0
        _ => 76.0
      }
      temps.push(Some(base + (i % 20).to_double() * 0.75))
    }
    if i % 12 == 5 {
      voltages.push(None)
    } else {
      let v : Double = 3.25 + (i % 5).to_double() * 0.05
      voltages.push(Some(Float::from_double(v)))
    }
    alerts.push(Some(rg == 2 && i % 3 == 0))
  }
  @pq.TableBuilder::new()
  .add_int64("timestamp_ms", ids, nullable=false)
  .add_string("device_id", devices, nullable=false)
  .add_string("region", regions, nullable=false)
  .add_double("temp_c", temps, nullable=true)
  .add_float("voltage", voltages, nullable=true)
  .add_bool("alert", alerts, nullable=false)
  .build()
}

///|
fn main {
  println("=================================================================")
  println(
    "  MoonParquet v" + @pq.VERSION + " — Pure-MoonBit Apache Parquet Engine",
  )
  println("=================================================================")
  try {
    let table = build_demo_telemetry()
    let cfg : @pq.WriterConfig = {
      ..@pq.WriterConfig::default(),
      codec: @compression.Codec::Snappy,
      encoding: @pq.ColumnEncoding::Auto,
      row_group_size: 40,
      write_statistics: true,
    }
    let parquet_bytes = @pq.write_parquet(table, config=cfg)
    let (meta, schema) = @pq.read_metadata(parquet_bytes)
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
      "\n[1] Wrote Parquet binary: " +
      parquet_bytes.length().to_string() +
      " bytes (" +
      meta.num_rows.to_string() +
      " rows, " +
      meta.row_groups.length().to_string() +
      " row groups, Snappy compressed " +
      total_comp.to_string() +
      "/" +
      total_uncomp.to_string() +
      " B = " +
      ratio_pct.to_string() +
      "%)",
    )
    println("\n[2] Schema Tree:")
    println(schema.format_tree(meta))
    println(
      "[3] Query with Column Projection + Row-Group Statistics Predicate Pushdown:",
    )
    println(
      "    SELECT device_id, region, temp_c, alert WHERE temp_c >= 80.0 AND alert = true",
    )
    let pred = @pq.Predicate::And(
      @pq.Predicate::Gte("temp_c", @pq.Value::Double(80.0)),
      @pq.Predicate::Eq("alert", @pq.Value::Bool(true)),
    )
    let result = @pq.read_parquet_with_options(parquet_bytes, {
      columns: Some(["device_id", "region", "temp_c", "alert"]),
      predicate: Some(pred),
      max_rows: Some(10),
    })
    println(
      "    Row Groups : " +
      result.stats.row_groups_scanned.to_string() +
      " scanned / " +
      result.stats.row_groups_pruned.to_string() +
      " pruned (of " +
      result.stats.total_row_groups.to_string() +
      " total)",
    )
    println(
      "    Columns    : " +
      result.stats.columns_projected.to_string() +
      " projected (of " +
      result.stats.total_columns.to_string() +
      " total)",
    )
    println(
      "    Rows       : " +
      result.stats.rows_returned.to_string() +
      " returned (of " +
      result.stats.total_rows_in_file.to_string() +
      " in file)\n",
    )
    println(result.table.pretty_table(max_rows=10))
    println("[4] Summary Statistics:")
    println(result.table.describe())
  } catch {
    err => println("Parquet error: " + err.to_string())
  }
}
