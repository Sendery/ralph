# Ralph Wiggum - Long-running AI agent loop (PowerShell)
# Usage: .\ralph.ps1 [--tool amp|claude|codex|gemini|copilot|auto] [--quota] [max_iterations]

[CmdletBinding()]
param(
  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]]$CliArgs
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

function Write-ErrorAndExit {
  param(
    [string]$Message,
    [int]$Code = 1
  )

  Write-Host "Error: $Message" -ForegroundColor Red
  exit $Code
}

function Test-CommandExists {
  param([string]$Name)
  return $null -ne (Get-Command $Name -ErrorAction SilentlyContinue)
}

function Get-PrdBranchName {
  param([string]$PrdPath)

  if (-not (Test-Path $PrdPath)) {
    return ""
  }

  try {
    $prd = Get-Content -Path $PrdPath -Raw | ConvertFrom-Json
    if ($null -eq $prd.branchName) {
      return ""
    }

    return [string]$prd.branchName
  }
  catch {
    return ""
  }
}

function Invoke-CollectUsage {
  param([string]$UsageFile)

  $collectorPs1 = Join-Path $ScriptDir "scripts\collect-usage.ps1"
  $collectorCmd = Join-Path $ScriptDir "scripts\collect-usage.cmd"
  $collectorBat = Join-Path $ScriptDir "scripts\collect-usage.bat"
  $collectorSh = Join-Path $ScriptDir "scripts\collect-usage.sh"

  if (Test-Path $collectorPs1) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File $collectorPs1 $UsageFile *> $null
    if ($LASTEXITCODE -ne 0) { throw "Failed to collect usage statistics" }
    return
  }

  if (Test-Path $collectorCmd) {
    & cmd /c "`"$collectorCmd`" `"$UsageFile`"" *> $null
    if ($LASTEXITCODE -ne 0) { throw "Failed to collect usage statistics" }
    return
  }

  if (Test-Path $collectorBat) {
    & cmd /c "`"$collectorBat`" `"$UsageFile`"" *> $null
    if ($LASTEXITCODE -ne 0) { throw "Failed to collect usage statistics" }
    return
  }

  if (Test-Path $collectorSh) {
    if (-not (Test-CommandExists "bash")) {
      throw "scripts/collect-usage.sh exists but bash is not available"
    }

    & bash $collectorSh $UsageFile *> $null
    if ($LASTEXITCODE -ne 0) { throw "Failed to collect usage statistics" }
    return
  }

  throw "No usage collector found. Expected scripts/collect-usage.(ps1|cmd|bat|sh)"
}

function Format-TimeUntil {
  param([string]$TargetTime)

  if ([string]::IsNullOrWhiteSpace($TargetTime) -or $TargetTime -eq "null") {
    return "N/A"
  }

  try {
    $target = [DateTimeOffset]::Parse($TargetTime)
  }
  catch {
    return "N/A"
  }

  $diff = $target.UtcDateTime - (Get-Date).ToUniversalTime()
  if ($diff.TotalSeconds -lt 0) {
    return "Now"
  }

  $hours = [int][Math]::Floor($diff.TotalHours)
  $minutes = [int][Math]::Floor($diff.TotalMinutes % 60)

  if ($hours -gt 24) {
    $days = [int][Math]::Floor($hours / 24)
    return "$($days)d $($hours)h"
  }

  if ($hours -gt 0) {
    return "$($hours)h $($minutes)m"
  }

  return "$($minutes)m"
}

function Format-Expiration {
  param([string]$ExpiresAt)

  if ([string]::IsNullOrWhiteSpace($ExpiresAt) -or $ExpiresAt -eq "null") {
    return "N/A"
  }

  return ($ExpiresAt -split "T")[0]
}

function Get-UsageData {
  param([string]$UsageFile)

  Invoke-CollectUsage -UsageFile $UsageFile

  if (-not (Test-Path $UsageFile)) {
    throw "Usage stats file not found: $UsageFile"
  }

  return Get-Content -Path $UsageFile -Raw | ConvertFrom-Json
}

function Auto-SelectTool {
  $usageFile = Join-Path $ScriptDir "usage_stats.json"

  Write-Host "Collecting usage statistics for auto-selection..." -ForegroundColor Cyan
  $usage = Get-UsageData -UsageFile $usageFile

  $candidates = @($usage.tools | Where-Object {
    $_.available -eq $true -and [int]$_.balance -gt 0
  })

  $best = $candidates |
    Sort-Object @{ Expression = { [int]$_.balance }; Descending = $true },
                 @{ Expression = { if ([string]::IsNullOrWhiteSpace($_.refill)) { "9999-99-99" } else { [string]$_.refill } }; Descending = $false } |
    Select-Object -First 1

  if ($null -eq $best) {
    Write-ErrorAndExit "No tools available with remaining balance. Run '.\ralph.ps1 --quota' to check status."
  }

  Write-Host "Auto-selected tool: $($best.tool)" -ForegroundColor Green
  return [string]$best.tool
}

function Display-QuotaTable {
  $usageFile = Join-Path $ScriptDir "usage_stats.json"

  Write-Host "Collecting usage statistics from all AI tools..." -ForegroundColor Cyan
  $usage = Get-UsageData -UsageFile $usageFile

  ""
  "Tool      Plan         Balance   Daily%   Period    Resets In   Expires      Status"
  "--------  -----------  --------  -------  --------  ----------  -----------  --------"

  foreach ($tool in $usage.tools) {
    $name = [string]$tool.tool
    $plan = if ($null -eq $tool.plan.name) { "--" } else { [string]$tool.plan.name }
    $balance = [int]$tool.balance
    $daily = if ($null -eq $tool.dailyUsage) { "--" } else { "$($tool.dailyUsage)%" }

    $period = switch ([string]$tool.quotaPeriod) {
      "daily" { "Daily" }
      "weekly" { "Weekly" }
      "monthly" { "Monthly" }
      "unlimited" { "Unlimit" }
      default { if ([string]::IsNullOrWhiteSpace([string]$tool.quotaPeriod)) { "Daily" } else { [string]$tool.quotaPeriod } }
    }

    $resetsIn = Format-TimeUntil -TargetTime ([string]$tool.refill)
    $expires = Format-Expiration -ExpiresAt ([string]$tool.plan.expiresAt)

    $status = "Unavail"
    if ($tool.available -eq $true) {
      if ($balance -ge 50) {
        $status = "Good"
      }
      elseif ($balance -ge 20) {
        $status = "Low"
      }
      else {
        $status = "Critical"
      }
    }

    "{0,-8}  {1,-11}  {2,7}%  {3,7}  {4,-8}  {5,-10}  {6,-11}  {7,-8}" -f $name, $plan, $balance, $daily, $period, $resetsIn, $expires, $status
  }

  ""
  Write-Host "Last updated: $($usage.timestamp)" -ForegroundColor Cyan

  $best = @($usage.tools | Where-Object { $_.available -eq $true -and [int]$_.balance -gt 0 } | Sort-Object { [int]$_.balance } -Descending | Select-Object -First 1)
  if ($best.Count -gt 0) {
    Write-Host "Recommended: $($best[0].tool) ($($best[0].balance)% balance)" -ForegroundColor Green
  }
  else {
    Write-Host "No tools available with remaining balance" -ForegroundColor Red
  }
}

function Invoke-Tool {
  param(
    [string]$Tool,
    [string]$PromptFile,
    [string]$PromptText
  )

  $outputLines = @()

  switch ($Tool) {
    "amp" {
      $ampPrompt = Get-Content -Path (Join-Path $ScriptDir "prompt.md") -Raw
      $ampPrompt | & amp --dangerously-allow-all 2>&1 | Tee-Object -Variable outputLines
      break
    }
    "claude" {
      Get-Content -Path $PromptFile -Raw | & claude --dangerously-skip-permissions --print 2>&1 | Tee-Object -Variable outputLines
      break
    }
    "codex" {
      & codex --approval-mode full-auto $PromptText 2>&1 | Tee-Object -Variable outputLines
      break
    }
    "gemini" {
      & gemini --yolo $PromptText 2>&1 | Tee-Object -Variable outputLines
      break
    }
    "copilot" {
      & copilot -p $PromptText --allow-all 2>&1 | Tee-Object -Variable outputLines
      break
    }
    default {
      throw "Unsupported tool: $Tool"
    }
  }

  return ($outputLines | ForEach-Object { $_.ToString() }) -join [Environment]::NewLine
}

$tool = "amp"
$maxIterations = 10
$showQuota = $false

for ($idx = 0; $idx -lt $CliArgs.Count; $idx++) {
  $arg = $CliArgs[$idx]

  switch -Regex ($arg) {
    "^--quota$" {
      $showQuota = $true
      continue
    }
    "^--tool$" {
      if ($idx + 1 -ge $CliArgs.Count) {
        Write-ErrorAndExit "--tool requires a value"
      }
      $tool = $CliArgs[$idx + 1]
      $idx++
      continue
    }
    "^--tool=(.+)$" {
      $tool = $Matches[1]
      continue
    }
    "^[0-9]+$" {
      $maxIterations = [int]$arg
      continue
    }
    default {
      continue
    }
  }
}

if ($showQuota) {
  try {
    Display-QuotaTable
    exit 0
  }
  catch {
    Write-ErrorAndExit $_.Exception.Message
  }
}

$validTools = @("amp", "claude", "codex", "gemini", "copilot", "auto")
if ($validTools -notcontains $tool) {
  Write-ErrorAndExit "Invalid tool '$tool'. Must be one of: $($validTools -join '|')"
}

if ($tool -eq "auto") {
  try {
    $tool = Auto-SelectTool
  }
  catch {
    Write-ErrorAndExit $_.Exception.Message
  }
}

if (-not (Test-CommandExists $tool)) {
  Write-ErrorAndExit "Command '$tool' is not available in PATH"
}

$prdFile = Join-Path $ScriptDir "prd.json"
$progressFile = Join-Path $ScriptDir "progress.txt"
$archiveDir = Join-Path $ScriptDir "archive"
$lastBranchFile = Join-Path $ScriptDir ".last-branch"

if ((Test-Path $prdFile) -and (Test-Path $lastBranchFile)) {
  $currentBranch = Get-PrdBranchName -PrdPath $prdFile
  $lastBranch = (Get-Content -Path $lastBranchFile -Raw).Trim()

  if (-not [string]::IsNullOrWhiteSpace($currentBranch) -and -not [string]::IsNullOrWhiteSpace($lastBranch) -and $currentBranch -ne $lastBranch) {
    $date = Get-Date -Format "yyyy-MM-dd"
    $folderName = $lastBranch -replace "^ralph/", ""
    $archiveFolder = Join-Path $archiveDir "$date-$folderName"

    Write-Host "Archiving previous run: $lastBranch"
    New-Item -ItemType Directory -Path $archiveFolder -Force | Out-Null

    if (Test-Path $prdFile) {
      Copy-Item -Path $prdFile -Destination (Join-Path $archiveFolder "prd.json") -Force
    }

    if (Test-Path $progressFile) {
      Copy-Item -Path $progressFile -Destination (Join-Path $archiveFolder "progress.txt") -Force
    }

    Write-Host "   Archived to: $archiveFolder"
    @("# Ralph Progress Log", "Started: $(Get-Date)", "---") | Set-Content -Path $progressFile
  }
}

if (Test-Path $prdFile) {
  $currentBranch = Get-PrdBranchName -PrdPath $prdFile
  if (-not [string]::IsNullOrWhiteSpace($currentBranch)) {
    Set-Content -Path $lastBranchFile -Value $currentBranch
  }
}

if (-not (Test-Path $progressFile)) {
  @("# Ralph Progress Log", "Started: $(Get-Date)", "---") | Set-Content -Path $progressFile
}

Write-Host "Starting Ralph - Tool: $tool - Max iterations: $maxIterations"

$promptFile = Join-Path $ScriptDir "CLAUDE.md"
$promptText = Get-Content -Path $promptFile -Raw

for ($iteration = 1; $iteration -le $maxIterations; $iteration++) {
  ""
  "==============================================================="
  "  Ralph Iteration $iteration of $maxIterations ($tool)"
  "==============================================================="

  $outputText = ""

  try {
    $outputText = Invoke-Tool -Tool $tool -PromptFile $promptFile -PromptText $promptText
  }
  catch {
    Write-Host "Tool execution error: $($_.Exception.Message)" -ForegroundColor Red
  }

  if ($outputText -match "<promise>COMPLETE</promise>") {
    ""
    "Ralph completed all tasks!"
    "Completed at iteration $iteration of $maxIterations"
    exit 0
  }

  "Iteration $iteration complete. Continuing..."
  Start-Sleep -Seconds 2
}

""
"Ralph reached max iterations ($maxIterations) without completing all tasks."
"Check $progressFile for status."
exit 1
