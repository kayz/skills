import { spawnSync } from "node:child_process";

/**
 * Strip WEBVTT/SRT timestamps, cue settings, inline HTML tags, and consecutive duplicate lines.
 */
export function cleanVttToText(raw) {
  if (!raw || typeof raw !== "string") return "";
  const lines = raw.replace(/\r\n/g, "\n").split("\n");
  const out = [];
  let lastNorm = "";

  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (!line) continue;
    if (/^WEBVTT/i.test(line)) continue;
    if (/^(Kind|Language|Style|NOTE)\b/i.test(line)) continue;
    if (/^\d+$/.test(line)) continue; // SRT sequence number
    if (/-->/.test(line)) continue; // Timestamp cue line

    // Strip VTT/HTML tags like <00:00:01.200><c>text</c>
    const stripped = line
      .replace(/<[^>]+>/g, "")
      .replace(/&nbsp;/g, " ")
      .replace(/&amp;/g, "&")
      .replace(/&lt;/g, "<")
      .replace(/&gt;/g, ">")
      .replace(/\s+/g, " ")
      .trim();

    if (!stripped) continue;
    const norm = stripped.toLowerCase();
    if (norm === lastNorm) continue;
    // Skip prefix overlap common in rolling auto-captions
    if (lastNorm && norm.startsWith(lastNorm) && out.length > 0) {
      out[out.length - 1] = stripped;
      lastNorm = norm;
      continue;
    }

    out.push(stripped);
    lastNorm = norm;
  }

  // Group into readable paragraphs (~4 sentences/lines per paragraph)
  const paragraphs = [];
  for (let i = 0; i < out.length; i += 6) {
    paragraphs.push(out.slice(i, i + 6).join(" "));
  }
  return paragraphs.join("\n\n");
}

export function isGeminiCliAvailable() {
  const probe = spawnSync("gemini", ["--version"], {
    encoding: "utf8",
    timeout: 5000,
    shell: process.platform === "win32",
  });
  return probe.status === 0;
}

/**
 * Clean transcript using Gemini CLI (T1 free 1,000/day pool) when available,
 * gracefully falling back to deterministic built-in cleaner ($0.00).
 */
export function cleanTranscript(rawVtt, meta, mode = "auto") {
  const baseline = cleanVttToText(rawVtt);
  if (!baseline) {
    return { engine: "builtin", text: "" };
  }

  const useGemini = mode === "gemini" || (mode === "auto" && isGeminiCliAvailable());
  if (!useGemini) {
    return { engine: "builtin", text: baseline };
  }

  const prompt = [
    `请把以下视频字幕整理成干净、结构化的中文/原文阅读稿，保留核心观点、数据与专有名词，去除口头禅与重复，不要编造原文没有的内容。`,
    `视频标题：${meta.title || meta.id}`,
    `---`,
    baseline.slice(0, 60_000),
  ].join("\n");

  const res = spawnSync("gemini", ["-p", prompt], {
    encoding: "utf8",
    timeout: 90_000,
    maxBuffer: 10 * 1024 * 1024,
    shell: process.platform === "win32",
  });

  if (res.status === 0 && res.stdout && res.stdout.trim().length > 40) {
    return { engine: "gemini-cli", text: res.stdout.trim() };
  }
  return { engine: "builtin-fallback", text: baseline };
}

export function buildDigestMarkdown(meta, cleanedText, engine) {
  const lines = [
    `# ${meta.title || meta.id}`,
    "",
    `- **Video ID**: \`${meta.id}\``,
    `- **URL**: ${meta.url || `https://www.youtube.com/watch?v=${meta.id}`}`,
    meta.channel ? `- **Channel**: ${meta.channel}` : null,
    meta.uploadDate ? `- **Upload Date**: ${meta.uploadDate}` : null,
    `- **Cleaned By**: \`${engine}\``,
    `- **Synced At**: ${new Date().toISOString()}`,
    "",
    "---",
    "",
    cleanedText,
    "",
  ].filter((v) => v !== null);
  return lines.join("\n");
}
