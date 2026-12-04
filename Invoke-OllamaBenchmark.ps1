<#
.SYNOPSIS
    Benchmarks local models in Ollama: generation speed, prompt speed, load time and VRAM.

.DESCRIPTION
    For each model: unloads everything, loads the model (records load time), runs one
    warm-up, then runs -Runs timed generations with the same prompt, seed and
    temperature 0. Records tokens/sec from Ollama's own eval counters, the model's VRAM
    footprint from /api/ps, and how much of it fits on the GPU.

    Writes results.csv (every run) and results.md (median per model, ready to paste into
    the write-up).

.PARAMETER Models
    Ollama model tags to compare, e.g. different quantizations of the same model.

.EXAMPLE
    ./Invoke-OllamaBenchmark.ps1 -Models 'llama3.1:8b-instruct-q4_K_M','llama3.1:8b-instruct-q8_0','llama3.1:8b-instruct-fp16'

.EXAMPLE
    ./Invoke-OllamaBenchmark.ps1 -Models 'qwen2.5:14b-instruct-q4_K_M' -NumCtx 8192 -Runs 5
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string[]]$Models,
    [int]$Runs = 3,
    [int]$NumPredict = 256,
    [int]$NumCtx = 4096,
    [string]$Prompt = 'Explain, step by step, how you would troubleshoot a Windows laptop that fails Intune compliance after a feature update. Be specific.',
    [string]$OllamaUrl = 'http://127.0.0.1:11434',
    [string]$OutputFolder = (Join-Path $PSScriptRoot 'results')
)

$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $OutputFolder | Out-Null

function Invoke-Ollama([string]$Path, $Body) {
    $json = $Body | ConvertTo-Json -Depth 5
    Invoke-RestMethod -Method Post -Uri "$OllamaUrl$Path" -Body $json -ContentType 'application/json' -TimeoutSec 900
}

function Get-Median([double[]]$Values) {
    $s = $Values | Sort-Object; $n = $s.Count
    if ($n -eq 0) { return $null }
    if ($n % 2) { $s[[int][math]::Floor($n / 2)] } else { ($s[$n / 2 - 1] + $s[$n / 2]) / 2 }
}

function Clear-LoadedModels {
    foreach ($m in (Invoke-RestMethod "$OllamaUrl/api/ps").models) {
        Invoke-Ollama '/api/generate' @{ model = $m.name; keep_alive = 0 } | Out-Null
    }
    Start-Sleep -Seconds 2
}

# System info for the write-up
$gpu = $null
if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) {
    $gpu = (& nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader) -join '; '
}
$version = (Invoke-RestMethod "$OllamaUrl/api/version").version
Write-Host "Ollama $version | GPU: $(if ($gpu) { $gpu } else { 'nvidia-smi not found' })"

$options = @{ temperature = 0; seed = 42; num_predict = $NumPredict; num_ctx = $NumCtx }
$rows = [System.Collections.Generic.List[object]]::new()

foreach ($model in $Models) {
    Write-Host "`n== $model"
    Clear-LoadedModels

    # Load and warm up
    $warm = Invoke-Ollama '/api/generate' @{ model = $model; prompt = 'Say OK.'; stream = $false; options = $options }
    $loadSec = [math]::Round($warm.load_duration / 1e9, 2)

    $ps = (Invoke-RestMethod "$OllamaUrl/api/ps").models | Where-Object { $_.name -eq $model -or $_.model -eq $model } | Select-Object -First 1
    $sizeGB = if ($ps) { [math]::Round($ps.size / 1GB, 2) } else { $null }
    $vramGB = if ($ps) { [math]::Round($ps.size_vram / 1GB, 2) } else { $null }
    $gpuPct = if ($ps -and $ps.size) { [math]::Round(100 * $ps.size_vram / $ps.size) } else { $null }

    for ($r = 1; $r -le $Runs; $r++) {
        $res = Invoke-Ollama '/api/generate' @{ model = $model; prompt = $Prompt; stream = $false; options = $options }
        $genTps    = if ($res.eval_duration)        { $res.eval_count / ($res.eval_duration / 1e9) } else { 0 }
        $promptTps = if ($res.prompt_eval_duration) { $res.prompt_eval_count / ($res.prompt_eval_duration / 1e9) } else { 0 }
        $row = [pscustomobject]@{
            Model         = $model
            Run           = $r
            GenTokPerSec  = [math]::Round($genTps, 1)
            PromptTokPerSec = [math]::Round($promptTps, 1)
            OutputTokens  = $res.eval_count
            TotalSec      = [math]::Round($res.total_duration / 1e9, 2)
            LoadSec       = $loadSec
            ModelSizeGB   = $sizeGB
            VramGB        = $vramGB
            OnGpuPct      = $gpuPct
            NumCtx        = $NumCtx
        }
        $rows.Add($row)
        Write-Host ("  run {0}: {1} tok/s generation, {2} tok/s prompt" -f $r, $row.GenTokPerSec, $row.PromptTokPerSec)
    }

    # Keep one sample answer per model so quality can be compared by eye
    $res.response | Set-Content -Encoding utf8 -Path (Join-Path $OutputFolder (($model -replace '[:/\\]', '_') + '.answer.txt'))
}

Clear-LoadedModels
$rows | Export-Csv (Join-Path $OutputFolder 'results.csv') -NoTypeInformation -Encoding utf8

# Markdown summary (median of runs)
# Middle dot built from its code point so this file stays pure ASCII: Windows PowerShell 5.1
# reads BOM-less scripts as ANSI and would otherwise turn a literal middle dot into mojibake.
$sep = " $([char]0x00B7) "
$md = @(
    "Ollama $version$sep$(if ($gpu) { $gpu } else { 'GPU unknown' })${sep}num_ctx $NumCtx$sep$NumPredict output tokens${sep}median of $Runs runs",
    '',
    '| Model | Size (GB) | VRAM (GB) | On GPU | Load (s) | Prompt tok/s | Generation tok/s |',
    '|---|---:|---:|---:|---:|---:|---:|'
)
foreach ($g in $rows | Group-Object Model) {
    $f = $g.Group[0]
    $md += ('| `{0}` | {1} | {2} | {3}% | {4} | {5:N0} | {6:N1} |' -f $f.Model, $f.ModelSizeGB, $f.VramGB, $f.OnGpuPct, $f.LoadSec,
        (Get-Median $g.Group.PromptTokPerSec), (Get-Median $g.Group.GenTokPerSec))
}
$md | Set-Content -Encoding utf8 -Path (Join-Path $OutputFolder 'results.md')
Write-Host "`n$($md -join "`n")"
Write-Host "`nSaved results.csv, results.md and sample answers to $OutputFolder"
