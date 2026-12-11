---
name: git-gdrive-backup
description: 执行本地 C:\git 全量安全备份流水线：前置检查确认无正在运行的任务 → 清理可再生中间产物（保留资料与最终构建产物）→ 本地与 GitHub 双向同步 → 增量镜像至 G:\我的云端硬盘\git（利用 Google Drive 原生文档历史实现增量版本管理）。当用户要求清理中间文件、同步 GitHub 并备份 git 目录到 G 盘时使用。
---

# Git → GitHub + Google Drive 增量备份技能 (`git-gdrive-backup`)

将本地 `C:\git` 作为开发工作区，按 **代码上 GitHub、完整工作树（含 `.gitignore` 资料、纯本地项目与最终构建产物）增量同步至 `G:\我的云端硬盘\git`** 的双轨策略运行。

## 四步标准流水线

1. **安全前置门禁（无运行中任务检查）**：
   - 扫描系统进程命令行，拦截仍在 `C:\git\*` 内运行的 `node`/`python`/`cargo`/`rustc`/`electron`/`git` 等任务；
   - 检查各仓 `.git/index.lock`、`.collab/.flow.lock` 与活跃 `live.json`；发现运行中任务默认中止（防止热拷贝脏数据或误清构建锁）。
2. **清理中间产物（零误删资料与最终产物）**：
   - 清理 `target/`、`__pycache__/`、`.pytest_cache/`、`.mypy_cache/`、`.ruff_cache/`、`coverage/`、`win-unpacked/`、`Temp/`、`.dsh-acl-recovery/`、以及明确的中间构建输出（如 `GenshinWords/out`、`GenshinWords/dist`、`Quillarium/apps/desktop/dist`、`Quillarium/packages/core/dist`、`ficant/apps/desk-web/dist`、`ficant/build`）与 `.collab/tasks/*/logs|sessions|handoff`。
   - **严格保留**：所有源码、本地 `.gitignore` 资料目录（如 `GenshinWords/content`、`GenshinWords/staging`、`SpringExam/research`、`SpringExam/reference`、`fovea/corpus`、`fovea/test`、`Shimeji/factory`）与最终构建产物（如 `GenshinWords/release`、`SpringExam/desktop/dist`、`Quillarium/apps/desktop/release/*.exe`、`fovea/dist`、`Shimeji/dist_petpack`）。
3. **本地 ↔ GitHub 双向同步**：
   - 遍历 `C:\git` 下全部带 `origin` 的 Git 仓（自动跳过纯本地项目如 `hftai`）；
   - `git fetch --prune origin`；干净落后仓自动 `pull --ff-only`，领先仓自动 `push`（使用 `http.version=HTTP/1.1` 提升大包稳定性）；存在未提交改动或分支分叉时显式告警（不静默强推或擅自提交）。
4. **Google Drive 增量版本同步（`G:\我的云端硬盘\git\`）**：
   - 逐项目执行 `robocopy /MIR /FFT`（自动排除 `.git`、`node_modules`、`target`、`.venv`、缓存与中间目录，完整同步源码 + `.gitignore` 本地资料 + 最终交付产物 + 纯本地项目 `hftai`）；
   - `/FFT` 保证未修改文件零写入、零额外版本；仅发生内容变化的资料文件才原地覆写，自动触发 Google Drive 原生文档版本历史（保留历史修订与回收站保护）；
   - 每次完成后写入回执 `G:\我的云端硬盘\git\_backup_receipt.json`。

## 常用命令

```powershell
# 1. 仅预览（不删文件、不推送、不写 G 盘）
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\git\skills\git-gdrive-backup\scripts\backup-git-to-gdrive.ps1" -DryRun

# 2. 执行完整四步流水线（前置检查 -> 清中间文件 -> GitHub 同步 -> G 盘增量备份）
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\git\skills\git-gdrive-backup\scripts\backup-git-to-gdrive.ps1"

# 3. 仅做资料变化后的快速 G 盘增量备份（跳过 GitHub 同步）
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\git\skills\git-gdrive-backup\scripts\backup-git-to-gdrive.ps1" -SkipGitSync
```

> 如需定时自动执行，可在 Antigravity 中使用 `/schedule` 定期触发上述完整流水线命令。
