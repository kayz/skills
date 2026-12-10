#!/usr/bin/env node
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { buildDigestMarkdown, cleanTranscript } from "./cleaner.mjs";

export function parseArgs(argv) {
  const args = {
    playlist: process.env.YT_PLAYLIST_URL || "",
    outDir: process.env.YT_OUT_DIR || path.resolve("out", "digests"),
    stateFile: process.env.YT_STATE_FILE || path.resolve("state", "seen_videos.json"),
    langs: process.env.YT_SUB_LANGS || "zh-orig,zh-Hans,en-orig,en",
    cleaner: process.env.YT_CLEANER || "auto",
    limit: Number(process.env.YT_MAX_PER_RUN || "5"),
    delayMs: Number(process.env.YT_DELAY_MS || "2500"),
    dryRun: false,
    force: false,
  };

  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    if (k === "--playlist" && argv[i + 1]) args.playlist = argv[++i];
    else if (k === "--out-dir" && argv[i + 1]) args.outDir = path.resolve(argv[++i]);
    else if (k === "--state-file" && argv[i + 1]) args.stateFile = path.resolve(argv[++i]);
    else if (k === "--langs" && argv[i + 1]) args.langs = argv[++i];
    else if (k === "--cleaner" && argv[i + 1]) args.cleaner = argv[++i];
    else if (k === "--limit" && argv[i + 1]) args.limit = Math.max(1, Number(argv[++i]) || 5);
    else if (k === "--delay-ms" && argv[i + 1]) args.delayMs = Math.max(0, Number(argv[++i]) || 2500);
    else if (k === "--dry-run") args.dryRun = true;
    else if (k === "--force") args.force = true;
  }
  return args;
}

export function loadSeenState(stateFile) {
  try {
    if (!fs.existsSync(stateFile)) return { seen: {}, noSubtitleQueue: [] };
    const parsed = JSON.parse(fs.readFileSync(stateFile, "utf8"));
    return {
      seen: parsed.seen && typeof parsed.seen === "object" ? parsed.seen : {},
      noSubtitleQueue: Array.isArray(parsed.noSubtitleQueue) ? parsed.noSubtitleQueue : [],
    };
  } catch {
    return { seen: {}, noSubtitleQueue: [] };
  }
}

export function saveSeenState(stateFile, state) {
  fs.mkdirSync(path.dirname(stateFile), { recursive: true });
  const tmp = `${stateFile}.${process.pid}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(state, null, 2), "utf8");
  fs.renameSync(tmp, stateFile);
}

export function sanitizeFilename(name) {
  return String(name || "untitled")
    .replace(/[<>:"/\\|?*\x00-\x1F]/g, "_")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, 80);
}

function fetchPlaylistEntries(playlistUrl) {
  const res = spawnSync(
    "yt-dlp",
    ["--flat-playlist", "--dump-single-json", "--no-warnings", playlistUrl],
    { encoding: "utf8", maxBuffer: 20 * 1024 * 1024, timeout: 60_000 }
  );
  if (res.status !== 0) {
    throw new Error(`yt-dlp playlist fetch failed: ${(res.stderr || res.stdout || "").trim()}`);
  }
  const data = JSON.parse(res.stdout);
  const rawEntries = Array.isArray(data.entries)
    ? data.entries
    : data && data.id
      ? [data]
      : [];
  return rawEntries
    .filter((e) => e && e.id)
    .map((e) => ({
      id: String(e.id),
      title: String(e.title || e.id),
      url: e.webpage_url
        ? String(e.webpage_url)
        : e.url && String(e.url).startsWith("http")
          ? String(e.url)
          : `https://www.youtube.com/watch?v=${e.id}`,
      channel: e.channel || e.uploader || "",
      uploadDate: e.upload_date || "",
    }));
}

function downloadSubtitleVtt(videoUrl, videoId, langs) {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), `yt-sub-${videoId}-`));
  try {
    const langList = String(langs)
      .split(",")
      .map((s) => s.trim())
      .filter(Boolean);

    // Try candidate languages sequentially (original/manual preferred) to avoid 429 from multi-lang bursts
    for (const lang of langList) {
      spawnSync(
        "yt-dlp",
        [
          "--js-runtimes",
          "node",
          "--skip-download",
          "--write-subs",
          "--write-auto-subs",
          "--sub-langs",
          lang,
          "--sub-format",
          "vtt",
          "--no-warnings",
          "-o",
          path.join(tmpDir, "%(id)s.%(ext)s"),
          videoUrl,
        ],
        { encoding: "utf8", timeout: 90_000 }
      );
      const files = fs.readdirSync(tmpDir).filter((f) => f.endsWith(".vtt"));
      if (files.length > 0) {
        return {
          lang,
          vtt: fs.readFileSync(path.join(tmpDir, files[0]), "utf8"),
        };
      }
    }
    return null;
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

async function sleep(ms) {
  if (ms > 0) await new Promise((r) => setTimeout(r, ms));
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.playlist) {
    console.error("Usage: node src/feeder.mjs --playlist <YOUTUBE_PLAYLIST_URL> [--out-dir <DIR>] [--limit 5] [--dry-run]");
    process.exit(1);
  }

  const state = loadSeenState(args.stateFile);
  const entries = fetchPlaylistEntries(args.playlist);
  const pending = entries.filter((e) => args.force || !state.seen[e.id]).slice(0, args.limit);

  console.log(`[yt-feeder] playlist=${entries.length} total, ${pending.length} new to process (limit=${args.limit})`);
  if (args.dryRun) {
    console.log(JSON.stringify(pending, null, 2));
    return;
  }

  fs.mkdirSync(args.outDir, { recursive: true });
  const syncedFiles = [];

  for (let i = 0; i < pending.length; i++) {
    const item = pending[i];
    console.log(`[yt-feeder] (${i + 1}/${pending.length}) fetching subtitles: ${item.title} (${item.id})`);
    const subRes = downloadSubtitleVtt(item.url, item.id, args.langs);

    if (!subRes || !subRes.vtt) {
      console.warn(`[yt-feeder] no subtitle found for ${item.id}; queued for optional Colab Whisper fallback`);
      if (!state.noSubtitleQueue.some((q) => q.id === item.id)) {
        state.noSubtitleQueue.push({ ...item, queuedAt: new Date().toISOString() });
      }
      state.seen[item.id] = { status: "no_subtitle", syncedAt: new Date().toISOString() };
      saveSeenState(args.stateFile, state);
      await sleep(args.delayMs);
      continue;
    }

    const { engine, text } = cleanTranscript(subRes.vtt, item, args.cleaner);
    const md = buildDigestMarkdown(item, text, `${engine}:${subRes.lang}`);
    const fileName = `${item.id}_${sanitizeFilename(item.title)}.md`;
    const outPath = path.join(args.outDir, fileName);
    fs.writeFileSync(outPath, md, "utf8");

    state.seen[item.id] = {
      status: "synced",
      engine,
      file: outPath,
      syncedAt: new Date().toISOString(),
    };
    saveSeenState(args.stateFile, state);
    syncedFiles.push({ id: item.id, title: item.title, file: outPath, engine });

    if (i < pending.length - 1) {
      await sleep(args.delayMs);
    }
  }

  const receiptPath = path.join(args.outDir, "last_run_receipt.json");
  fs.writeFileSync(
    receiptPath,
    JSON.stringify({ ranAt: new Date().toISOString(), syncedCount: syncedFiles.length, files: syncedFiles }, null, 2),
    "utf8"
  );
  console.log(`[yt-feeder] done. synced=${syncedFiles.length}, receipt=${receiptPath}`);
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, "$1"));
if (isMain) {
  main().catch((err) => {
    console.error(`[yt-feeder] ERROR: ${err instanceof Error ? err.message : String(err)}`);
    process.exit(1);
  });
}
