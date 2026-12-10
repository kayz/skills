import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { buildDigestMarkdown, cleanTranscript, cleanVttToText } from "../src/cleaner.mjs";
import { loadSeenState, sanitizeFilename, saveSeenState } from "../src/feeder.mjs";

test("cleanVttToText strips WEBVTT headers, timestamps, tags, and duplicate rolling lines", () => {
  const sampleVtt = `WEBVTT
Kind: captions
Language: zh-Hans

00:00:01.000 --> 00:00:03.000
<c>大家好</c>

00:00:03.000 --> 00:00:05.000
大家好今天我们聊聊 Gemini Ultra

00:00:05.000 --> 00:00:07.000
大家好今天我们聊聊 Gemini Ultra

00:00:07.000 --> 00:00:10.000
第二句关键结论是三轨合规围栏。
`;
  const cleaned = cleanVttToText(sampleVtt);
  assert.match(cleaned, /大家好今天我们聊聊 Gemini Ultra/);
  assert.match(cleaned, /第二句关键结论是三轨合规围栏/);
  assert.doesNotMatch(cleaned, /WEBVTT|-->|<c>/);
});

test("cleanTranscript builtin mode and markdown digest builder", () => {
  const res = cleanTranscript("WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n核心结论测试", { id: "abc123", title: "测试视频" }, "builtin");
  assert.equal(res.engine, "builtin");
  const md = buildDigestMarkdown({ id: "abc123", title: "测试视频", channel: "Tech" }, res.text, res.engine);
  assert.match(md, /^# 测试视频/);
  assert.match(md, /abc123/);
  assert.match(md, /核心结论测试/);
});

test("seen state atomic save/load and filename sanitization", () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "yt-feeder-"));
  const statePath = path.join(tmpDir, "seen.json");
  try {
    saveSeenState(statePath, { seen: { v1: { status: "synced" } }, noSubtitleQueue: [] });
    const loaded = loadSeenState(statePath);
    assert.equal(loaded.seen.v1.status, "synced");
    assert.equal(sanitizeFilename("A/B:C*D?"), "A_B_C_D_");
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test("ultra-workflow.json matches required contract fields", () => {
  const wf = JSON.parse(fs.readFileSync(path.resolve("ultra-workflow.json"), "utf8"));
  assert.equal(wf.schemaVersion, 1);
  assert.equal(wf.tier, "light");
  assert.equal(wf.budgetPolicy.zeroExtraSpend, true);
  assert.ok(Array.isArray(wf.stages) && wf.stages.length >= 3);
});
