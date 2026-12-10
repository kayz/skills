# YouTube 播单自动扒字幕喂 Notebook (`yt-notebook-feeder`)

基于 `geminiultra` 轻量工作流规范设计的独立项目（**\$0.00 额外支出**、零第三方 `node_modules` 依赖）：

1. **Track 1 全自动**：低频调用 `yt-dlp` 检测 Unlisted 播单新增视频并扒取字幕（按 `video_id` 本地去重）。
2. **Track 1 全自动**：优先通过 **Gemini CLI**（每日 1,000 次免费池）清洗字幕并生成阅读稿；未安装 Gemini CLI 时自动降级内置 VTT 去重清洗器。
3. **Track 1 全自动**：双写落盘到本地或 30TB Google Drive 同步目录，并生成 `last_run_receipt.json` 供 Notebook 官方 MCP（`create_source`）或 Drive 绑定同步。
4. **无字幕降级**：自动记录至 `state/seen_videos.json` 的 `noSubtitleQueue`，按需交由 Colab Whisper Large-v3 处理。

## 快速使用

```powershell
# 预览播单中尚未同步的新增视频（不下载）
node src/feeder.mjs --playlist "https://www.youtube.com/playlist?list=YOUR_LIST_ID" --dry-run

# 同步最新 5 个视频字幕并输出到 Google Drive 同步目录
node src/feeder.mjs --playlist "https://www.youtube.com/playlist?list=YOUR_LIST_ID" --out-dir "G:\我的云端硬盘\Ultra_Knowledge\YouTube_Digests" --limit 5

# 运行单元测试
npm test
```
