---
name: lifevoice
description: End-to-end local preprocessing pipeline for DJI Mic 3 full-day recordings (TX00_MIC00X_YYYYMMDD_HHMMSS_orig.mp3/wav): FFmpeg denoise + Silero VAD slicing, <=3h merged speech MP3 export with real-world clock timelines, FunASR GPU transcription + CAM++ speaker diarization with auto "本人" energy labeling, two-layer PII redaction (pypinyin fuzzy dictionary + local Ollama qwen2.5:7b NER), and local one-click placeholder restoration. Use when the user asks to process Mic 3 / LifeVoice daily recordings, export redacted transcripts or <=3h speech chunks for online tools, update the LifeVoice dictionary, or restore an online analysis report back to real names.
---

# LifeVoice — Mic 3 Full-Day Local Audio Pipeline

Process chronological full-day DJI Mic 3 recordings locally on Windows (RTX 4060 8 GB + Ryzen 9 + 64 GB RAM), pausing after each step for human review and dictionary refinement, then exporting either:
- **Route A (Text)**: Redacted full-day chronological Markdown (`transcript_redacted.md`) for online AI analysis + one-click local restoration (`step5_restore.py`) to keep a real-name private copy.
- **Route B (Audio)**: Silence-removed merged speech MP3s (`<= 3h` per part) + exact `merged_time <-> real_clock_time` timeline maps (`export_audio_chunks.py`) for online audio analysis tools.

## Directory & Environment Contract

- **Data & Scripts Root (USB Drive `D:`)**: `D:\LifeVoice`
  - **NEVER** create `.venv` or store large caches on `D:\` (it is a USB drive; small-file writes are very slow).
  - Configs: `D:\LifeVoice\.config\settings.json`, `D:\LifeVoice\.config\dictionary.json`
  - Scripts: `D:\LifeVoice\scripts\`
    - `step1_vad.py` — FFmpeg (`highpass=f=100,dynaudnorm`) + Silero VAD + pre-dynaudnorm `raw_rms_db`
    - `export_audio_chunks.py` — Merge VAD speech into `<= 3h` MP3 parts + `.md`/`.csv` real-clock maps
    - `step2_asr.py` — FunASR (`paraformer-zh` + `ct-punc` + `cam++`) on CUDA + auto `本人` labeling + per-file cache
    - `step3_redact.py` — Layer 1 (exact + `pypinyin` fuzzy) + Layer 2 (local Ollama `qwen2.5:7b` NER)
    - `step5_restore.py` — Restore `[Pxx]`/`[ORGxx]`/`[PRJxx]` in any online report back to canonical real names
  - Per-day outputs: `D:\LifeVoice\<YYYYMMDD>\` (`01_vad\`, `02_asr\`, `03_redacted\`, `04_analysis\`)
- **Python Runtime (C: SSD Temp)**: `C:\Users\kayz\AppData\Local\Temp\LifeVoice_venv\Scripts\python.exe`
- **FFmpeg**: `C:\Users\kayz\AppData\Local\Programs\ffmpeg\ffmpeg.exe`
- **Ollama**: `%LOCALAPPDATA%\Programs\Ollama\ollama.exe` (model: `qwen2.5:7b`, imported from ModelScope GGUF cache)

## Mandatory Human-in-the-Loop Pause Gates

Unless the user explicitly requests "一路跑完不要停", **ALWAYS pause after completing each step** so the user can inspect metrics, troubleshoot edge cases, and update `D:\LifeVoice\.config\dictionary.json` before moving on:
1. After **Step 1**: report per-file & total cut ratio (`orig -> speech`), ask if VAD threshold (`0.45`) fits the day and whether to add hotwords before Step 2.
2. After **Step 2**: report per-file utterances, char counts, speaker energy separation (`本人` vs `S1/S2/...`), and hotword hits; let the user skim `02_asr/transcript_raw.md` and confirm `dictionary.json` before Step 3.
3. After **Step 3**: present `03_redacted/redaction_report.md` (Layer 1 pinyin fuzzy hits + Layer 2 LLM-discovered new entities) so the user can merge aliases, add false-positive stoplist entries, and permanently enrich `.config/dictionary.json` before exporting to online tools.

---

## Step-by-Step Execution Playbook

### Preflight: Verify C: Temp Venv (Rebuild in ~15s if Cleaned)

Check if `C:\Users\kayz\AppData\Local\Temp\LifeVoice_venv\Scripts\python.exe` exists. If Windows temp cleanup removed it, rebuild quickly from C: `uv` cache (hardlinks on C: take ~15s). **Never** install `oss2`/`crcmod` (sdist build hangs on Windows):

```powershell
$venv = "C:\Users\kayz\AppData\Local\Temp\LifeVoice_venv"
if (-not (Test-Path "$venv\Scripts\python.exe")) {
  uv venv --python 3.12 $venv
  uv pip install --python "$venv\Scripts\python.exe" --index-url https://download.pytorch.org/whl/cu124 torch torchaudio
  uv pip install --python "$venv\Scripts\python.exe" --no-deps funasr
  uv pip install --python "$venv\Scripts\python.exe" silero-vad soundfile numpy onnxruntime scipy threadpoolctl librosa PyYAML tqdm requests regex websockets omegaconf hydra-core modelscope huggingface_hub safetensors transformers tiktoken sentencepiece kaldiio jieba jamo jaconv umap_learn rapidfuzz torch_complex tensorboardX pypinyin six einops
}
```

### Step 1: Denoise + Silero VAD (`step1_vad.py`)

Always sort `TX00_MIC*_orig.(mp3|wav)` strictly in chronological order (automatically ignores `*_merged.mp3`). Pass `--input-dir` when processing a new day's folder (auto-detects `<YYYYMMDD>` from filenames):

```powershell
& "C:\Users\kayz\AppData\Local\Temp\LifeVoice_venv\Scripts\python.exe" "D:\LifeVoice\scripts\step1_vad.py" --input-dir "<INPUT_DIR>"
```

Outputs: `D:\LifeVoice\<YYYYMMDD>\01_vad\segments.json`, `vad_summary.md`, `audio\*_vad.wav`.
→ **PAUSE and report `vad_summary.md` to the user.**

### Optional Route B: Export `<= 3h` Merged Speech MP3s + Real-Clock Timelines

Run anytime after Step 1 if the user wants cleaned audio segments for online audio analysis tools:

```powershell
& "C:\Users\kayz\AppData\Local\Temp\LifeVoice_venv\Scripts\python.exe" "D:\LifeVoice\scripts\export_audio_chunks.py" --date <YYYYMMDD> --max-hours 3.0
```

Outputs in `D:\LifeVoice\<YYYYMMDD>\01_vad\merged_parts\`:
- `<YYYYMMDD>_speech_part1.mp3`, `part2.mp3`, ... (each `<= 3h`)
- `<YYYYMMDD>_speech_timeline.md` + `<YYYYMMDD>_speech_partN_timeline.csv`

### Step 2: FunASR GPU Transcription + CAM++ Diarization (`step2_asr.py`)

Prepend `ffmpeg` to `PATH` and run in its own process so **100% of RTX 4060 VRAM is released on exit** before Step 3:

```powershell
$env:PATH = "C:\Users\kayz\AppData\Local\Programs\ffmpeg;" + $env:PATH
& "C:\Users\kayz\AppData\Local\Temp\LifeVoice_venv\Scripts\python.exe" "D:\LifeVoice\scripts\step2_asr.py" --date <YYYYMMDD>
```

Key built-in features:
- Injects `domain_hotwords` from `.config/dictionary.json` into `seaco_paraformer`.
- Includes the `torch.Tensor -> numpy` patch for `cam++` `umap_hdbscan_cluster` (required for `umap-learn 0.6+` on dense 20–30 min files).
- Saves per-file cache in `02_asr/cache/file_XX.json` for instant resume.
- Labels `本人` using pre-`dynaudnorm` `raw_rms_db` from Step 1 (never post-normalized audio).

Outputs: `D:\LifeVoice\<YYYYMMDD>\02_asr\transcript_raw.md` (private real-name archive), `transcript_raw.json`, `speaker_stats.json`.
→ **PAUSE and report per-file speaker stats & hotword hits.**

### Step 3: Two-Layer PII Redaction (`step3_redact.py`)

1. Ensure headless `ollama serve` is listening on `127.0.0.1:11434` (launch as daemon via `run_command(..., IsDaemon=true)` if not running — do NOT rely on Ollama GUI auto-launch, which fails in headless subprocesses).
2. Confirm `qwen2.5:7b` is listed (`ollama list`). If ever missing, pull from ModelScope (`Qwen/Qwen2.5-7B-Instruct-GGUF`, `*q4_k_m*`) and `ollama create qwen2.5:7b -f Modelfile` pointing `FROM <snapshot_dir>` (do NOT use `ollama pull` against Cloudflare R2 when Clash Fake-IP `198.18.x.x` is active).
3. Run Step 3:

```powershell
& "C:\Users\kayz\AppData\Local\Temp\LifeVoice_venv\Scripts\python.exe" "D:\LifeVoice\scripts\step3_redact.py" --date <YYYYMMDD>
```

Outputs: `D:\LifeVoice\<YYYYMMDD>\03_redacted\transcript_redacted.md`, `mapping.json`, `redaction_report.md`.
→ **PAUSE and audit `redaction_report.md` with the user.** After merging approved new entities/aliases into `D:\LifeVoice\.config\dictionary.json` (first item in each code's list = canonical real name for Step 5 restore), re-run Step 3 cleanly if needed, then **stop the background `ollama serve` daemon** to free RTX 4060 VRAM.

### Step 4 & Step 5: External Online Analysis → Local One-Click Restore

- **Route A Export**: Hand `D:\LifeVoice\<YYYYMMDD>\03_redacted\transcript_redacted.md` to the user's chosen online analysis tool.
- **Step 5 Local Restore**: Once the user saves the online analysis Markdown locally (e.g. `04_analysis\online_result.md`), restore all `[Pxx]`/`[ORGxx]`/`[PRJxx]` back to canonical real names for their private archive:

```powershell
& "C:\Users\kayz\AppData\Local\Temp\LifeVoice_venv\Scripts\python.exe" "D:\LifeVoice\scripts\step5_restore.py" --date <YYYYMMDD> --input "<ONLINE_MD>" --output "D:\LifeVoice\<YYYYMMDD>\04_analysis\report_final_<YYYYMMDD>.md"
```

## Critical Guardrails

- **Never send unredacted text (`02_asr/transcript_raw.md`) to external cloud tools** unless the user explicitly overrides this rule.
- **VRAM Serialization**: RTX 4060 Laptop has 8 GB VRAM (~6.3 GB free after desktop). Never run FunASR (Step 2) and Ollama `qwen2.5:7b` (Step 3) concurrently; always let Step 2 exit before starting Step 3, and stop `ollama serve` after Step 3 finishes.
- **Dictionary Hygiene**: Always place the canonical real name first in each alias list in `D:\LifeVoice\.config\dictionary.json` (e.g. `"P09": ["郑汐沅", "沅总", "霞总", "小霞"]`), and keep financial/common homophone collisions (like `汇率`/`加总`/`流动性`/`二十分钟进去了`) out of 2-char pinyin fuzzy replacement via `COMMON_STOPLIST` / `EXACT_ONLY_TERMS`.
