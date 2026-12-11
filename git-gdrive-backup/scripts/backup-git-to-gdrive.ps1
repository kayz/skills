<#
.SYNOPSIS
  C:\git 全量安全清理、GitHub 同步与 Google Drive 增量版本备份脚本。
.DESCRIPTION
  1) 检查 C:\git 下无正在运行的任务/锁文件；
  2) 清理可再生的中间构建/测试缓存（严格保留本地资料与最终交付产物）；
  3) 对所有带 origin 的 Git 仓库执行 GitHub 同步检查与推送/拉取；
  4) 使用 robocopy /MIR /FFT 将每个项目的工作区（含 .gitignore 资料、最终构建产物及纯本地项目）
     增量镜像到 G:\我的云端硬盘\git\<repo>，利用 Google Drive 原生文档历史保留修订。
#>
param(
  [string]$SourceRoot = "C:\git",
  [string]$BackupRoot = "G:\我的云端硬盘\git",
  [switch]$DryRun,
  [switch]$SkipClean,
  [switch]$SkipGitSync,
  [switch]$Force
)

$ErrorActionPreference = "Stop"
$startedAt = Get-Date

function Write-Stage([string]$Title) {
  Write-Host ""
  Write-Host "============================================================" -ForegroundColor Cyan
  Write-Host "  $Title" -ForegroundColor Cyan
  Write-Host "============================================================" -ForegroundColor Cyan
}

function Get-DirSizeBytes([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return 0L }
  $sum = (Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
  if ($null -eq $sum) { return 0L }
  return [int64]$sum
}

function Invoke-GitNative([string]$RepoDir, [string[]]$GitArgs) {
  $prev = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  try {
    $out = & git -C $RepoDir @GitArgs 2>&1
    $code = $LASTEXITCODE
    return [PSCustomObject]@{ ExitCode = $code; Output = ($out | Out-String).Trim() }
  } finally {
    $ErrorActionPreference = $prev
  }
}

function Remove-DirSafe([string]$Path, [switch]$WhatIfMode) {
  if (-not (Test-Path -LiteralPath $Path)) { return 0L }
  $bytes = Get-DirSizeBytes $Path
  if ($WhatIfMode) {
    Write-Host ("  [DRY-RUN] Would remove: {0} ({1} MB)" -f $Path, [math]::Round($bytes / 1MB, 2)) -ForegroundColor Yellow
    return $bytes
  }
  cmd /c rd /s /q "$Path" 2>$null
  if (Test-Path -LiteralPath $Path) {
    Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
  }
  Write-Host ("  [CLEANED] {0} ({1} MB)" -f $Path, [math]::Round($bytes / 1MB, 2)) -ForegroundColor Green
  return $bytes
}

# Validate roots
if (-not (Test-Path -LiteralPath $SourceRoot)) {
  throw "SourceRoot not found: $SourceRoot"
}
$driveParent = Split-Path -Path $BackupRoot -Parent
if (-not (Test-Path -LiteralPath $driveParent)) {
  throw "Google Drive mount not accessible: $driveParent"
}

$projects = @(Get-ChildItem -LiteralPath $SourceRoot -Directory -Force | Sort-Object Name)
$receipt = [ordered]@{
  startedAt      = $startedAt.ToString("o")
  finishedAt     = ""
  dryRun         = [bool]$DryRun
  sourceRoot     = $SourceRoot
  backupRoot     = $BackupRoot
  activeBlockers = @()
  cleanedMB      = 0.0
  gitSync        = @()
  gdriveBackup   = @()
  warnings       = @()
}

# ============================================================================
# STAGE 1: Confirm no running tasks inside C:\git
# ============================================================================
Write-Stage "Stage 1/4: 检查 $SourceRoot 下是否有正在运行的任务与锁文件"

$escapedRoot = [regex]::Escape($SourceRoot)
$slashRoot = [regex]::Escape(($SourceRoot -replace '\\', '/'))
$selfScript = $MyInvocation.MyCommand.Path

# Collect self + ancestor PIDs so launching this script from C:\git does not self-block
$ancestorPids = @($PID)
try {
  $cur = $PID
  for ($i = 0; $i -lt 6; $i++) {
    $procInfo = Get-CimInstance Win32_Process -Filter "ProcessId = $cur" -ErrorAction SilentlyContinue
    if (-not $procInfo -or -not $procInfo.ParentProcessId) { break }
    $cur = [int]$procInfo.ParentProcessId
    if ($ancestorPids -contains $cur) { break }
    $ancestorPids += $cur
  }
} catch {}

$blockers = @()
$procs = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
  $_.ProcessId -notin $ancestorPids -and
  $_.CommandLine -and
  ($_.CommandLine -match $escapedRoot -or $_.CommandLine -match $slashRoot) -and
  $_.CommandLine -notmatch [regex]::Escape("backup-git-to-gdrive.ps1")
}
foreach ($p in $procs) {
  $blockers += "Process PID=$($p.ProcessId) ($($p.Name)): $($p.CommandLine)"
}

foreach ($proj in $projects) {
  $pRoot = $proj.FullName
  foreach ($lockRel in @(".git\index.lock", ".git\HEAD.lock", ".git\shallow.lock", ".collab\.flow.lock")) {
    $lp = Join-Path $pRoot $lockRel
    if (Test-Path -LiteralPath $lp) {
      $blockers += "Lock file present: $lp"
    }
  }
  $collabTasks = Join-Path $pRoot ".collab\tasks"
  if (Test-Path -LiteralPath $collabTasks) {
    Get-ChildItem -LiteralPath $collabTasks -Filter "live.json" -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
      try {
        $live = Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json
        if ($live.pid -and (Get-Process -Id ([int]$live.pid) -ErrorAction SilentlyContinue)) {
          $blockers += "Active AgentLine task in $($_.FullName) (PID=$($live.pid))"
        }
      } catch {}
    }
  }
}

$receipt.activeBlockers = $blockers
if ($blockers.Count -gt 0) {
  Write-Host "检测到 $($blockers.Count) 个活跃任务或锁文件：" -ForegroundColor Red
  foreach ($b in $blockers) { Write-Host "  - $b" -ForegroundColor Red }
  if (-not $Force) {
    throw "中止备份：请先等待上述任务完成（如确认安全，可附加 -Force 跳过）。"
  }
  Write-Host "已指定 -Force，继续执行..." -ForegroundColor Yellow
} else {
  Write-Host "  OK: 未检测到在 $SourceRoot 下运行的进程或活跃锁文件。" -ForegroundColor Green
}

# ============================================================================
# STAGE 2: Clean intermediate build/test files (preserve data & final outputs)
# ============================================================================
Write-Stage "Stage 2/4: 清理中间产物（严格保留源码、本地资料与最终交付产物）"

$cleanedBytes = 0L
if ($SkipClean) {
  Write-Host "  [SKIP] 已指定 -SkipClean。" -ForegroundColor Yellow
} else {
  # Explicit known intermediate paths per repo (never touches final deliverables like SpringExam/desktop/dist, fovea/dist, Shimeji/dist_petpack, GenshinWords/release)
  $explicitIntermediates = @(
    "ficant\build",
    "ficant\apps\desk-web\dist",
    "fovea\native\out",
    "GenshinWords\dist",
    "GenshinWords\out",
    "Quillarium\coverage",
    "Quillarium\apps\desktop\dist",
    "Quillarium\packages\core\dist",
    "Quillarium\apps\desktop\release\win-unpacked",
    "SpringExam\Temp",
    "SpringExam\.dsh-acl-recovery"
  )
  foreach ($rel in $explicitIntermediates) {
    $full = Join-Path $SourceRoot $rel
    if (Test-Path -LiteralPath $full) {
      $cleanedBytes += Remove-DirSafe -Path $full -WhatIfMode:$DryRun
    }
  }

  # Generic safe-to-clean intermediate directory names anywhere inside projects (excl. .git & node_modules & .venv)
  $genericIntermediateNames = @("target", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", "coverage")
  foreach ($proj in $projects) {
    $dirs = Get-ChildItem -LiteralPath $proj.FullName -Directory -Recurse -Depth 4 -Force -ErrorAction SilentlyContinue | Where-Object {
      $_.Name -in $genericIntermediateNames -and
      $_.FullName -notmatch "\\(\.git|node_modules|\.venv[^\\]*|venv[^\\]*)\\"
    }
    foreach ($d in $dirs) {
      if (Test-Path -LiteralPath $d.FullName) {
        $cleanedBytes += Remove-DirSafe -Path $d.FullName -WhatIfMode:$DryRun
      }
    }

    # Transient AgentLine logs/sessions/handoff (keep all decision files)
    $tasksDir = Join-Path $proj.FullName ".collab\tasks"
    if (Test-Path -LiteralPath $tasksDir) {
      Get-ChildItem -LiteralPath $tasksDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        foreach ($sub in @("logs", "sessions", "handoff")) {
          $sp = Join-Path $_.FullName $sub
          if (Test-Path -LiteralPath $sp) {
            $cleanedBytes += Remove-DirSafe -Path $sp -WhatIfMode:$DryRun
          }
        }
      }
    }

    # Stray .eslintcache files
    Get-ChildItem -LiteralPath $proj.FullName -Filter ".eslintcache" -Recurse -Depth 3 -File -Force -ErrorAction SilentlyContinue | Where-Object {
      $_.FullName -notmatch "\\(\.git|node_modules)\\"
    } | ForEach-Object {
      $cleanedBytes += $_.Length
      if ($DryRun) {
        Write-Host "  [DRY-RUN] Would remove file: $($_.FullName)" -ForegroundColor Yellow
      } else {
        Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
      }
    }
  }
  $receipt.cleanedMB = [math]::Round($cleanedBytes / 1MB, 2)
  Write-Host ("  中间产物清理合计: {0} MB" -f $receipt.cleanedMB) -ForegroundColor Green
}

# ============================================================================
# STAGE 3: Local <-> GitHub synchronization
# ============================================================================
Write-Stage "Stage 3/4: 本地与 GitHub 同步检查"

if ($SkipGitSync) {
  Write-Host "  [SKIP] 已指定 -SkipGitSync。" -ForegroundColor Yellow
} else {
  foreach ($proj in $projects) {
    $pRoot = $proj.FullName
    if (-not (Test-Path -LiteralPath (Join-Path $pRoot ".git"))) {
      Write-Host ("  [LOCAL-ONLY] {0,-16} 非 Git 目录（跳过 GitHub 同步，仍备份至 G 盘）" -f $proj.Name) -ForegroundColor DarkGray
      $receipt.gitSync += [ordered]@{ name = $proj.Name; status = "local-only" }
      continue
    }
    $origin = (git -C $pRoot remote get-url origin 2>$null) -join ""
    if (-not $origin) {
      Write-Host ("  [NO-REMOTE]  {0,-16} 无 origin 远端（跳过 GitHub 同步）" -f $proj.Name) -ForegroundColor Yellow
      $receipt.gitSync += [ordered]@{ name = $proj.Name; status = "no-remote" }
      continue
    }

    $branch = (git -C $pRoot rev-parse --abbrev-ref HEAD 2>$null) -join ""
    $dirtyLines = @(git -C $pRoot status --porcelain=v1 2>$null)
    $dirtyCount = $dirtyLines.Count

    if (-not $DryRun) {
      $null = Invoke-GitNative -RepoDir $pRoot -GitArgs @("fetch", "--prune", "origin")
    }

    $upstream = (git -C $pRoot rev-parse --abbrev-ref --symbolic-full-name "@{u}" 2>$null) -join ""
    $ahead = 0; $behind = 0
    if ($upstream) {
      $ab = (git -C $pRoot rev-list --left-right --count "HEAD...$upstream" 2>$null) -join ""
      if ($ab -match "^(\d+)\s+(\d+)$") {
        $ahead = [int]$Matches[1]
        $behind = [int]$Matches[2]
      }
    }

    $action = "up-to-date"
    if ($dirtyCount -gt 0) {
      $msg = "$($proj.Name): 存在 $dirtyCount 处未提交改动（已跳过自动提交，请人工核对）"
      $receipt.warnings += $msg
      Write-Host ("  [DIRTY]      {0,-16} branch={1} dirty={2} ahead={3} behind={4}" -f $proj.Name, $branch, $dirtyCount, $ahead, $behind) -ForegroundColor Yellow
      $action = "dirty-skipped-pull"
      if ($ahead -gt 0 -and $behind -eq 0 -and -not $DryRun) {
        $pr = Invoke-GitNative -RepoDir $pRoot -GitArgs @("-c", "http.version=HTTP/1.1", "push", "origin", $branch)
        if ($pr.ExitCode -eq 0) { $action = "dirty-pushed-committed" } else { $action = "dirty-push-failed" }
      }
    } elseif ($ahead -gt 0 -and $behind -gt 0) {
      $msg = "$($proj.Name): 分支 $branch 与远端分叉 (ahead=$ahead, behind=$behind)，需人工合并"
      $receipt.warnings += $msg
      Write-Host ("  [DIVERGED]   {0,-16} branch={1} ahead={2} behind={3}" -f $proj.Name, $branch, $ahead, $behind) -ForegroundColor Red
      $action = "diverged"
    } elseif ($behind -gt 0) {
      if ($DryRun) {
        Write-Host ("  [DRY-RUN]    {0,-16} would git pull --ff-only (behind=$behind)" -f $proj.Name) -ForegroundColor Yellow
        $action = "would-pull"
      } else {
        $pl = Invoke-GitNative -RepoDir $pRoot -GitArgs @("pull", "--ff-only", "origin", $branch)
        $action = if ($pl.ExitCode -eq 0) { "pulled-$behind" } else { "pull-failed" }
        Write-Host ("  [PULLED]     {0,-16} branch={1} (-$behind -> synced)" -f $proj.Name, $branch) -ForegroundColor Green
      }
    } elseif ($ahead -gt 0) {
      if ($DryRun) {
        Write-Host ("  [DRY-RUN]    {0,-16} would git push (ahead=$ahead)" -f $proj.Name) -ForegroundColor Yellow
        $action = "would-push"
      } else {
        $ps = Invoke-GitNative -RepoDir $pRoot -GitArgs @("-c", "http.version=HTTP/1.1", "push", "origin", $branch)
        $action = if ($ps.ExitCode -eq 0) { "pushed-$ahead" } else { "push-failed" }
        Write-Host ("  [PUSHED]     {0,-16} branch={1} (+$ahead -> synced)" -f $proj.Name, $branch) -ForegroundColor Green
      }
    } else {
      Write-Host ("  [SYNCED]     {0,-16} branch={1}" -f $proj.Name, $branch) -ForegroundColor Green
    }

    $receipt.gitSync += [ordered]@{
      name   = $proj.Name
      branch = $branch
      dirty  = $dirtyCount
      ahead  = $ahead
      behind = $behind
      status = $action
    }
  }
}

# ============================================================================
# STAGE 4: Incremental mirror to G:\我的云端硬盘\git (Google Drive Version History)
# ============================================================================
Write-Stage "Stage 4/4: 增量镜像备份至 $BackupRoot（利用 Google Drive 文档版本历史）"

if (-not $DryRun -and -not (Test-Path -LiteralPath $BackupRoot)) {
  New-Item -ItemType Directory -Path $BackupRoot -Force | Out-Null
}

# Exclude ONLY .git, package managers, virtualenvs (.venv*), and intermediate caches; KEEP all gitignored data & final build deliverables!
$excludeDirs = @(
  ".git", "node_modules", "target", ".venv", ".venv*", "venv",
  "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache",
  "coverage", ".collab", ".impeccable", "Temp", ".dsh-acl-recovery", "win-unpacked"
)
$excludeFiles = @("*.tmp", "*.pyc", "*.pyo", ".eslintcache")

foreach ($proj in $projects) {
  $src = $proj.FullName
  $dst = Join-Path $BackupRoot $proj.Name

  # Per-project extra intermediate subdirs to skip during backup (keeps SpringExam/desktop/dist, fovea/dist, Shimeji/dist_petpack, GenshinWords/release!)
  $projExDirs = @($excludeDirs)
  if ($proj.Name -eq "GenshinWords") { $projExDirs += @((Join-Path $src "dist"), (Join-Path $src "out")) }
  if ($proj.Name -eq "Quillarium") { $projExDirs += @((Join-Path $src "apps\desktop\dist"), (Join-Path $src "packages\core\dist")) }
  if ($proj.Name -eq "ficant") { $projExDirs += @((Join-Path $src "build"), (Join-Path $src "apps\desk-web\dist")) }
  if ($proj.Name -eq "fovea") { $projExDirs += @((Join-Path $src "native\out")) }

  $roboArgs = @(
    $src, $dst,
    "/MIR", "/FFT", "/MT:8", "/R:2", "/W:2",
    "/NFL", "/NDL", "/NJH", "/NP",
    "/XD"
  ) + $projExDirs + @("/XF") + $excludeFiles

  if ($DryRun) { $roboArgs += "/L" }

  $prevEap = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  try {
    $roboOut = & robocopy @roboArgs 2>&1
    $code = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $prevEap
  }
  # Robocopy exit codes 0..7 indicate success; >=8 indicates error
  $ok = ($code -lt 8)

  $filesLine = ($roboOut | Where-Object { $_ -match "^\s*Files\s*:" } | Select-Object -Last 1)
  $copied = 0; $skipped = 0; $extras = 0; $failed = 0
  if ($filesLine -and $filesLine -match "Files\s*:\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)") {
    $copied  = [int]$Matches[2]
    $skipped = [int]$Matches[3]
    $failed  = [int]$Matches[5]
    $extras  = [int]$Matches[6]
  }

  $tag = if (-not $ok) { "[ERROR]" } elseif ($DryRun) { "[DRY-RUN]" } elseif ($copied -gt 0 -or $extras -gt 0) { "[UPDATED]" } else { "[UNCHANGED]" }
  $color = if (-not $ok) { "Red" } elseif ($copied -gt 0 -or $extras -gt 0) { "Cyan" } else { "Green" }
  Write-Host ("  {0,-11} {1,-16} copied={2,5}  skipped={3,6}  removed={4,4}  failed={5}  rc={6}" -f $tag, $proj.Name, $copied, $skipped, $extras, $failed, $code) -ForegroundColor $color

  $receipt.gdriveBackup += [ordered]@{
    name    = $proj.Name
    ok      = $ok
    rc      = $code
    copied  = $copied
    skipped = $skipped
    removed = $extras
    failed  = $failed
  }
}

# Report any stale top-level folders on G:\我的云端硬盘\git that no longer exist in C:\git (do not auto-delete)
if (Test-Path -LiteralPath $BackupRoot) {
  $localNames = @($projects | Select-Object -ExpandProperty Name)
  $staleG = @(Get-ChildItem -LiteralPath $BackupRoot -Directory -Force | Where-Object { $localNames -notcontains $_.Name } | Select-Object -ExpandProperty Name)
  if ($staleG.Count -gt 0) {
    $msg = "G 盘存在本地已移除的残留项目目录（未自动删，可按需手动处理）: $($staleG -join ', ')"
    $receipt.warnings += $msg
    Write-Host "  [WARN] $msg" -ForegroundColor Yellow
  }
}

$receipt.finishedAt = (Get-Date).ToString("o")
$durationSec = [math]::Round(((Get-Date) - $startedAt).TotalSeconds, 1)

if (-not $DryRun) {
  $receiptPath = Join-Path $BackupRoot "_backup_receipt.json"
  ($receipt | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $receiptPath -Encoding UTF8
  Write-Host ""
  Write-Host ("备份完成！耗时 {0}s，回执已写入: {1}" -f $durationSec, $receiptPath) -ForegroundColor Green
} else {
  Write-Host ""
  Write-Host ("DRY-RUN 预览完成！耗时 {0}s（未修改任何文件）。" -f $durationSec) -ForegroundColor Yellow
}
