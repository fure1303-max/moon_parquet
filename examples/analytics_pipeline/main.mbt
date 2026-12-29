///|
fn build_telemetry_dataset() -> @pq.Table raise @pq.ParquetError {
  // 150 rows split across 5 row groups of 30 rows each:
  // RG0..RG1: low-traffic morning window (latency 18..42 ms)
  // RG2..RG4: peak-load afternoon window (latency 65..148 ms)
  let n = 150
  let timestamps : Array[Int64?] = Array(capacity=n)
  let regions : Array[String?] = Array(capacity=n)
  let services : Array[String?] = Array(capacity=n)
  let latencies : Array[Double?] = Array(capacity=n)
  let cpu_pcts : Array[Float?] = Array(capacity=n)
  let ok_flags : Array[Bool?] = Array(capacity=n)
  let region_list = ["us-west", "eu-central", "ap-east"]
  let service_list = ["gateway", "matcher", "ingestor"]
  for i in 0..<n {
    let rg = i / 30
    timestamps.push(Some(1_735_000_000_000L + i.to_int64() * 60_000L))
    regions.push(Some(region_list[i % 3]))
    services.push(Some(service_list[i % 3]))
    if i % 17 == 4 {
      // Simulate occasional missing latency probes
      latencies.push(None)
    } else {
      let base = match rg {
        0 => 18.0
        1 => 30.0
        2 => 65.0
        3 => 95.0
        _ => 120.0
      }
      let jitter = (i % 10).to_double() * 2.5 + (i % 3).to_double() * 3.0
      latencies.push(Some(base + jitter))
    }
    let cpu = 25.0 + rg.to_double() * 12.0 + (i % 6).to_double() * 1.5
    cpu_pcts.push(Some(Float::from_double(cpu)))
    ok_flags.push(Some(rg < 4 || i % 4 != 0))
  }
  @pq.TableBuilder::new()
  .add_int64("timestamp_ms", timestamps, nullable=false)
  .add_string("region", regions, nullable=false)
  .add_string("service", services, nullable=false)
  .add_double("latency_ms", latencies, nullable=true)
  .add_float("cpu_pct", cpu_pcts, nullable=false)
  .add_bool("status_ok", ok_flags, nullable=false)
  .build()
}

///|
fn main {
  println("===================================================================")
  println("  MoonParquet Analytics Pipeline Example (Pushdown -> GroupBy)")
  println("===================================================================")
  try {
    // Step 1: Build telemetry dataset and write Snappy Parquet with statistics
    let telemetry = build_telemetry_dataset()
    let write_cfg : @pq.WriterConfig = {
      ..@pq.WriterConfig::default(),
      codec: @compression.Codec::Snappy,
      encoding: @pq.ColumnEncoding::Auto,
      row_group_size: 30,
      write_statistics: true,
    }
    let raw_parquet = @pq.write_parquet(telemetry, config=write_cfg)
    let (raw_meta, _) = @pq.read_metadata(raw_parquet)
    println(
      "\n[1] Wrote telemetry Parquet: " +
      raw_parquet.length().to_string() +
      " bytes (" +
      raw_meta.num_rows.to_string() +
      " rows, " +
      raw_meta.row_groups.length().to_string() +
      " row groups, Snappy)",
    )

    // Step 2: Query with Column Projection + Row-Group Predicate Pushdown
    let query_result = @pq.read_parquet_with_options(raw_parquet, {
      columns: Some(["region", "latency_ms", "cpu_pct"]),
      predicate: Some(@pq.Predicate::Gte("latency_ms", @pq.Value::Double(65.0))),
      max_rows: None,
    })
    println(
      "\n[2] Filtered Read (SELECT region, latency_ms, cpu_pct WHERE latency_ms >= 65.0):",
    )
    println(
      "    Row Groups : " +
      query_result.stats.row_groups_scanned.to_string() +
      " scanned / " +
      query_result.stats.row_groups_pruned.to_string() +
      " pruned (of " +
      query_result.stats.total_row_groups.to_string() +
      " total)",
    )
    println(
      "    Columns    : " +
      query_result.stats.columns_projected.to_string() +
      " projected (of " +
      query_result.stats.total_columns.to_string() +
      " total)",
    )
    println(
      "    Rows       : " +
      query_result.stats.rows_returned.to_string() +
      " matched (of " +
      query_result.stats.total_rows_in_file.to_string() +
      " in file)",
    )

    // Step 3: Columnar GroupBy Aggregation by region
    let summary = query_result.table.group_by(["region"], [
      @pq.AggSpec::count("events"),
      @pq.AggSpec::avg("latency_ms", "avg_latency_ms"),
      @pq.AggSpec::max("latency_ms", "max_latency_ms"),
      @pq.AggSpec::avg("cpu_pct", "avg_cpu_pct"),
    ])
    println("\n[3] Regional High-Latency Summary (Table::group_by):")
    println(summary.pretty_table())

    // Step 4: Write the aggregated report back to Parquet and verify round-trip
    let report_parquet = @pq.write_parquet(summary, config={
      ..@pq.WriterConfig::default(),
      codec: @compression.Codec::Snappy,
      row_group_size: 100,
      write_statistics: true,
    })
    let report_roundtrip = @pq.read_parquet(report_parquet)
    println(
      "[4] Persisted aggregated report to Parquet: " +
      report_parquet.length().to_string() +
      " bytes (" +
      report_roundtrip.num_rows().to_string() +
      " summary rows x " +
      report_roundtrip.num_columns().to_string() +
      " columns, round-trip verified=" +
      (report_roundtrip == summary).to_string() +
      ")",
    )
  } catch {
    err => println("Pipeline error: " + err.to_string())
  }
}
