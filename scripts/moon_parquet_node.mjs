#!/usr/bin/env node
/**
 * Cross-platform Node.js CLI bridge for MoonParquet's ESM JS build.
 *
 * Subcommands:
 *   inspect  <parquet_file>
 *   query    <parquet_file> [query_json_file_or_inline]
 *   nested   <parquet_file> [max_rows]
 *   write    <spec_json_file> <out_parquet_file>
 *   demo     <name> <out_parquet_file>
 *   reencode <parquet_file> <codec> <out_parquet_file>
 */

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const modulePath = path.resolve(
  __dirname,
  "..",
  "_build",
  "js",
  "release",
  "build",
  "js_api",
  "js_api.js",
);

if (!fs.existsSync(modulePath)) {
  console.error(
    `Error: MoonParquet JS build not found at ${modulePath}\n` +
      `Run: moon build --target js --release`,
  );
  process.exit(1);
}

const api = await import(pathToFileURL(modulePath).href);

function usage() {
  console.error(
    [
      "Usage:",
      "  node scripts/moon_parquet_node.mjs inspect  <parquet_file>",
      "  node scripts/moon_parquet_node.mjs query    <parquet_file> [query_json_file_or_inline]",
      "  node scripts/moon_parquet_node.mjs nested   <parquet_file> [max_rows]",
      "  node scripts/moon_parquet_node.mjs write    <spec_json_file> <out_parquet_file>",
      "  node scripts/moon_parquet_node.mjs demo     <name> <out_parquet_file>",
      "  node scripts/moon_parquet_node.mjs reencode <parquet_file> <codec> <out_parquet_file>",
    ].join("\n"),
  );
}

function readBytes(filePath) {
  const buf = fs.readFileSync(filePath);
  return new Uint8Array(buf.buffer, buf.byteOffset, buf.byteLength);
}

function readJsonArg(arg) {
  if (!arg) {
    return "{}";
  }
  const trimmed = arg.trim();
  if (trimmed.startsWith("{") || trimmed.startsWith("[")) {
    return arg;
  }
  if (fs.existsSync(arg)) {
    return fs.readFileSync(arg, "utf8");
  }
  return arg;
}

const [, , cmd, ...args] = process.argv;

if (!cmd || cmd === "-h" || cmd === "--help") {
  usage();
  process.exit(cmd ? 0 : 1);
}

try {
  switch (cmd) {
    case "inspect": {
      if (args.length < 1) {
        usage();
        process.exit(1);
      }
      const bytes = readBytes(args[0]);
      const out = api.inspect_parquet_json(bytes);
      process.stdout.write(out);
      break;
    }

    case "query": {
      if (args.length < 1) {
        usage();
        process.exit(1);
      }
      const bytes = readBytes(args[0]);
      const queryJson = readJsonArg(args[1]);
      const out = api.query_parquet_json(bytes, queryJson);
      process.stdout.write(out);
      break;
    }

    case "nested": {
      if (args.length < 1) {
        usage();
        process.exit(1);
      }
      const bytes = readBytes(args[0]);
      const maxRows = args[1] ? Number.parseInt(args[1], 10) : 0;
      const out = api.inspect_nested_parquet_json(bytes, Number.isFinite(maxRows) ? maxRows : 0);
      process.stdout.write(out);
      break;
    }

    case "write": {
      if (args.length < 2) {
        usage();
        process.exit(1);
      }
      const specJson = readJsonArg(args[0]);
      const outPath = args[1];
      const outBytes = api.write_parquet_from_json(specJson);
      if (!outBytes || outBytes.length === 0) {
        console.error("Error: write_parquet_from_json returned empty bytes");
        process.exit(1);
      }
      fs.mkdirSync(path.dirname(path.resolve(outPath)), { recursive: true });
      fs.writeFileSync(outPath, outBytes);
      break;
    }

    case "demo": {
      if (args.length < 2) {
        usage();
        process.exit(1);
      }
      const name = args[0];
      const outPath = args[1];
      const outBytes = api.generate_demo_parquet(name);
      if (!outBytes || outBytes.length === 0) {
        console.error(
          `Error: generate_demo_parquet("${name}") returned empty bytes`,
        );
        process.exit(1);
      }
      fs.mkdirSync(path.dirname(path.resolve(outPath)), { recursive: true });
      fs.writeFileSync(outPath, outBytes);
      break;
    }

    case "reencode": {
      if (args.length < 3) {
        usage();
        process.exit(1);
      }
      const bytes = readBytes(args[0]);
      const codec = args[1];
      const outPath = args[2];
      const outBytes = api.reencode_parquet_codec(bytes, codec);
      if (!outBytes || outBytes.length === 0) {
        console.error(`Error: reencode_parquet_codec("${codec}") returned empty bytes`);
        process.exit(1);
      }
      fs.mkdirSync(path.dirname(path.resolve(outPath)), { recursive: true });
      fs.writeFileSync(outPath, outBytes);
      break;
    }

    default: {
      console.error(`Unknown subcommand: ${cmd}`);
      usage();
      process.exit(1);
    }
  }
} catch (err) {
  console.error(err instanceof Error ? err.stack || err.message : String(err));
  process.exit(1);
}
