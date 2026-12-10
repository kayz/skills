---
name: yt-notebook-feeder
description: YouTube Unlisted 播单字幕自动拉取、去重清洗（优先 Gemini CLI 免费池，内置 VTT 降级）并双写输出 Markdown 摘要供 NotebookLM / 30TB Google Drive 同步。当用户需要同步 YouTube 播单字幕到 NotebookLM 或本地知识库时使用。
---

# YouTube 播单自动扒字幕喂 Notebook (`yt-notebook-feeder`)

零第三方依赖的轻量自动化技能（`$0.00` 额外支出）：
1. 通过 `yt-dlp` 检测 YouTube 播单新增视频并拉取字幕（按 `video_id` 去重）；
2. 优先用 Gemini CLI 免费池清洗生成阅读稿，无 CLI 时降级内置 VTT 去重清洗器；
3. 双写落盘到本地或 Google Drive 同步目录，并生成 `last_run_receipt.json`；无字幕视频自动记入 `noSubtitleQueue`。

## 常用命令（在技能目录运行）
```powershell
# 预览尚未同步的新增视频（不下载）
node src/feeder.mjs --playlist "https://www.youtube.com/playlist?list=YOUR_LIST_ID" --dry-run

# 同步最新 5 个视频字幕并输出到目标目录
node src/feeder.mjs --playlist "https://www.youtube.com/playlist?list=YOUR_LIST_ID" --out-dir "G:\我的云端硬盘\Ultra_Knowledge\YouTube_Digests" --limit 5

# 运行自带单元测试
npm test
```
