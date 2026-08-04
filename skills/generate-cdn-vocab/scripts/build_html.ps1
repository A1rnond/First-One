#requires -Version 5.1
<#
.SYNOPSIS
  根据 JSON 词条数据生成符合 Confluence HTML 宏规范的 HTML 片段（CDN 技术风格）。
  支持多词性词条：每个词性单独列出英中释义，并各配一句独立例句。

.PARAMETER InputJson
  词条数据 JSON 文件路径。每个 item 结构：
    {
      "idx": 1,
      "word": "latency",
      "ipa": "/ˈleɪtənsi/",
      "category": "CDN基础",
      "meanings": [
        { "pos":"n.", "en_def":"...", "zh_def":"...", "example":"...", "translation":"..." }
      ]
    }

.PARAMETER OutputDir
  HTML 输出目录。文件名 cdn_vocab_YYYYMMDD_HHMMSS.html

.PARAMETER Title
  顶部主标题，默认 "CDN English Vocabulary"

.PARAMETER ArchivePath
  完整词库 JSON 路径，嵌入页面供复习闪卡使用（默认 E:\CDN-vocabulary\__word_archive.json）。
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$InputJson,
    [Parameter(Mandatory=$true)][string]$OutputDir,
    [string]$Title = "CDN English Vocabulary",
    [string]$ArchivePath = "E:\CDN-vocabulary\cache\__word_archive.json",
    [string]$AudioCacheDir = "E:\CDN-vocabulary\cache\audio_cache",
    [string]$FileStamp
)

$ErrorActionPreference = "Stop"

function Encode-Html([string]$s) {
    if ($null -eq $s) { return "" }
    $r = $s -replace '&', '&amp;'
    $r = $r -replace '<', '&lt;'
    $r = $r -replace '>', '&gt;'
    $r = $r -replace '"', '&quot;'
    return $r
}

function Get-CatColor($cat) {
    switch ($cat) {
        "CDN基础"   { return "1A73E8" }
        "问题排查"   { return "E37400" }
        "客户交流"   { return "34A853" }
        "计算机网络" { return "9334E6" }
        "网络工程"   { return "F9AB00" }
        "通信工程"   { return "EA4335" }
        default     { return "1A73E8" }
    }
}

function Get-CatLabel($cat) {
    switch ($cat) {
        "CDN基础"   { return "CDN Core" }
        "问题排查"   { return "TS" }
        "客户交流"   { return "Comm" }
        "计算机网络" { return "Net" }
        "网络工程"   { return "Eng" }
        "通信工程"   { return "Tele" }
        default     { return $cat }
    }
}

function Get-PosStyle($pos) {
    $p = ($pos -replace '\.', '').Trim().ToLower()
    if ($p -match '^adv') { return @{Color='#5A7B8E'; Badge='ADV'} }
    if ($p -match '^adj') { return @{Color='#8B6F47'; Badge='ADJ'} }
    if ($p -match '^n')   { return @{Color='#B5793D'; Badge='N'} }
    if ($p -match '^v')   { return @{Color='#6B8E5A'; Badge='V'} }
    return @{Color='#8B6F47'; Badge=$p.ToUpper()}
}

function Get-Meanings($item) {
    if ($item.PSObject.Properties['meanings'] -and $item.meanings) {
        return @($item.meanings)
    }
    return @()
}

$stamp = if ($FileStamp) { $FileStamp } else { (Get-Date).ToString("yyyyMMdd_HHmmss") }

$raw = Get-Content -LiteralPath $InputJson -Raw -Encoding UTF8
$data = $raw | ConvertFrom-Json
$items = $data.items

# --- load archive for review mode, always merge current batch so new words are reviewable immediately ---
$mergedMap = [ordered]@{}
if ($ArchivePath -and (Test-Path -LiteralPath $ArchivePath)) {
    try {
        $archiveRaw = Get-Content -LiteralPath $ArchivePath -Raw -Encoding UTF8
        $archiveData = $archiveRaw | ConvertFrom-Json
        foreach ($it in $archiveData.items) { $mergedMap[$it.word.ToLowerInvariant()] = $it }
    } catch {
        Write-Warning "Archive read failed for review mode: $_"
    }
}
foreach ($it in $items) { $mergedMap[$it.word.ToLowerInvariant()] = $it }

# Safe JSON serialization for embed (PS 5.1 ConvertTo-Json corrupts Unicode)
function _ConvertToDict($x) {
    if ($null -eq $x) { return $null }
    if ($x -is [string] -or $x -is [int] -or $x -is [double] -or $x -is [bool]) { return $x }
    if ($x -is [array]) { $a = @(); foreach ($i in $x) { $a += _ConvertToDict $i }; return ,$a }
    $d = @{}; foreach ($p in $x.PSObject.Properties) { if ($p.Name -match '^PS') { continue }; $d[$p.Name] = _ConvertToDict $p.Value }
    return $d
}
if ($mergedMap.Count -gt 0) {
    Add-Type -AssemblyName System.Web.Extensions -ErrorAction Stop
    $serializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $serializer.MaxJsonLength = 2147483647
    $archiveWordsJson = $serializer.Serialize((_ConvertToDict @($mergedMap.Values)))
    $batchArr = @()
    foreach ($it in $items) { $batchArr += $it.word }
    $currentBatchJson = $serializer.Serialize([string[]]$batchArr)
} else {
    $archiveWordsJson = "[]"
    $currentBatchJson = "[]"
}
# Prevent "</script>" breakout when embedding JSON into an inline <script> block
$archiveWordsJson = $archiveWordsJson -replace '</', '<\/'
$currentBatchJson = $currentBatchJson -replace '</', '<\/'

# audio map: word -> {us, uk} for current batch (used in review mode)
$audioMap = @{}

# --- Parallel fetch of TTS audio for current batch ---
# Moved to bottom of script (after $stamp is set). Each runspace handles one (word, lang) pair.
# Pure ASCII input (word + lang), no Chinese, so runspace serialization issues don't apply.
$runspacePool = [runspacefactory]::CreateRunspacePool(1, 8)
$runspacePool.ApartmentState = "MTA"
$runspacePool.ThreadOptions = "ReuseThread"
$runspacePool.Open()

$fetchScript = {
    param($text, $lang, $audioCacheDir, $stamp)
    try {
        $safeName = ($text -replace '[^\w\- ]', '' -replace '\s+', '_').ToLower()
        $cacheDir = Join-Path $audioCacheDir "cdn_vocab_$stamp"
        $cacheFile = Join-Path $cacheDir "$safeName`_$lang.mp3"

        # cache hit
        if (Test-Path -LiteralPath $cacheFile) {
            try {
                $bytes = [System.IO.File]::ReadAllBytes($cacheFile)
                if ($bytes.Length -gt 200) { return @{word=$text; lang=$lang; b64=[Convert]::ToBase64String($bytes)} }
            } catch {}
        }
        $legacyFile = Join-Path $audioCacheDir "$safeName`_$lang.mp3"
        if (Test-Path -LiteralPath $legacyFile) {
            try {
                if (-not (Test-Path -LiteralPath $cacheDir)) {
                    New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
                }
                Move-Item -LiteralPath $legacyFile -Destination $cacheFile -Force
                $bytes = [System.IO.File]::ReadAllBytes($cacheFile)
                if ($bytes.Length -gt 200) { return @{word=$text; lang=$lang; b64=[Convert]::ToBase64String($bytes)} }
            } catch {}
        }

        # fetch from Google TTS
        try {
            $encoded = [uri]::EscapeDataString($text)
            $url = "https://translate.google.com/translate_tts?ie=UTF-8&tl=$lang&client=tw-ob&q=$encoded"
            $ProgressPreference = "SilentlyContinue"
            $bytes = (Invoke-WebRequest -Uri $url -TimeoutSec 10 -UseBasicParsing -UserAgent "Mozilla/5.0").Content
            if ($bytes.Length -gt 200) {
                try {
                    if (-not (Test-Path -LiteralPath $cacheDir)) {
                        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
                    }
                    [System.IO.File]::WriteAllBytes($cacheFile, $bytes)
                } catch {}
                return @{word=$text; lang=$lang; b64=[Convert]::ToBase64String($bytes)}
            }
            return @{word=$text; lang=$lang; b64=$null}
        } catch {
            return @{word=$text; lang=$lang; b64=$null}
        }
    } catch {
        return @{word=$text; lang=$lang; b64=$null; err=$_.Exception.Message}
    }
}

$jobs = @()
foreach ($it in $items) {
    foreach ($lang in @('en','en-GB')) {
        $ps = [powershell]::Create()
        $ps.RunspacePool = $runspacePool
        [void]$ps.AddScript($fetchScript).AddArgument([string]$it.word).AddArgument([string]$lang).AddArgument([string]$AudioCacheDir).AddArgument([string]$stamp)
        $jobs += @{ Pipe = $ps; Handle = $ps.BeginInvoke(); Word = $it.word; Lang = $lang }
    }
}

Write-Host "  Fetching audio in parallel ($($jobs.Count) requests across $($items.Count) words)..."
foreach ($j in $jobs) {
    try {
        $result = @($j.Pipe.EndInvoke($j.Handle))
        if ($j.Pipe.HadErrors) {
            foreach ($err in $j.Pipe.Streams.Error) { Write-Warning "  inner[$($j.Word)/$($j.Lang)]: $err" }
        }
        if ($result.Count -gt 0 -and $null -ne $result[0]) {
            $r = $result[0]
            $wordKey = [string]$r.word
            if (-not $audioMap.ContainsKey($wordKey)) { $audioMap[$wordKey] = @{us=$null; uk=$null} }
            $entry = $audioMap[$wordKey]
            if ($r.lang -eq 'en')    { $entry.us = $r.b64 }
            if ($r.lang -eq 'en-GB') { $entry.uk = $r.b64 }
        } else {
            Write-Warning "  empty result for $($j.Word)/$($j.Lang)"
        }
    } catch {
        Write-Warning "Audio fetch job failed: $_"
    } finally {
        $j.Pipe.Dispose()
    }
}
$runspacePool.Close()
$runspacePool.Dispose()
Write-Host "  Audio fetch complete."

# audio map: word -> {us, uk} for current batch (used in review mode)

# Load cached audio for archive words (no network fetch — read-only from cache)
function Get-CachedAudio([string]$text) {
    $safeName = ($text -replace '[^\w\- ]', '' -replace '\s+', '_').ToLower()
    $us = $null; $uk = $null
    $usFile = Get-ChildItem -Path $AudioCacheDir -Recurse -Filter "$safeName`_en.mp3" -File -ErrorAction SilentlyContinue | Select-Object -First 1
    $ukFile = Get-ChildItem -Path $AudioCacheDir -Recurse -Filter "$safeName`_en-GB.mp3" -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($usFile) {
        try { $b = [System.IO.File]::ReadAllBytes($usFile.FullName); if ($b.Length -gt 200) { $us = [Convert]::ToBase64String($b) } } catch {}
    }
    if ($ukFile) {
        try { $b = [System.IO.File]::ReadAllBytes($ukFile.FullName); if ($b.Length -gt 200) { $uk = [Convert]::ToBase64String($b) } } catch {}
    }
    return @{us=$us; uk=$uk}
}
foreach ($key in $mergedMap.Keys) {
    $word = $mergedMap[$key].word
    $cached = Get-CachedAudio $word
    if ($cached.us -or $cached.uk) {
        $audioMap[$word] = $cached
    }
}

if (-not (Test-Path -LiteralPath $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}

$dateIso = (Get-Date).ToString("yyyy-MM-dd")
$outFile = Join-Path $OutputDir ("cdn_vocab_" + $stamp + ".html")
$sb = New-Object System.Text.StringBuilder

[void]$sb.AppendLine('<div style="font-family:''Segoe UI'',''Helvetica Neue'',Arial,sans-serif;color:#202124;line-height:1.6;background:#F8F9FA;padding:32px 28px;">')

# Header
[void]$sb.AppendLine('<div style="border-bottom:3px solid #1A73E8;padding-bottom:20px;margin-bottom:28px;">')
[void]$sb.AppendLine('  <div style="display:flex;align-items:center;gap:16px;">')
[void]$sb.AppendLine('    <svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 24 24" fill="none" stroke="#1A73E8" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" style="flex-shrink:0;">')
[void]$sb.AppendLine('      <circle cx="12" cy="12" r="10"></circle>')
[void]$sb.AppendLine('      <line x1="2" y1="12" x2="22" y2="12"></line>')
[void]$sb.AppendLine('      <path d="M12 2a15.3 15.3 0 0 1 4 10 15.3 15.3 0 0 1-4 10 15.3 15.3 0 0 1-4-10 15.3 15.3 0 0 1 4-10z"></path>')
[void]$sb.AppendLine('    </svg>')
[void]$sb.AppendLine('    <div>')
[void]$sb.AppendLine('      <div style="font-size:28px;font-weight:700;color:#1A73E8;letter-spacing:-0.5px;">' + (Encode-Html $Title) + '</div>')
[void]$sb.AppendLine('      <div style="font-size:14px;color:#5F6368;margin-top:6px;">' + $items.Count + ' Words &middot; ' + $dateIso + ' &middot; CDN/Networking/Telecom Bilingual Examples</div>')
[void]$sb.AppendLine('    </div>')
[void]$sb.AppendLine('  </div>')
[void]$sb.AppendLine('</div>')

# Category legend
[void]$sb.AppendLine('<div style="background:#FFFFFF;border:1px solid #DADCE0;border-radius:8px;padding:16px 20px;margin-bottom:28px;display:flex;flex-wrap:wrap;gap:14px;font-size:13px;color:#5F6368;">')
$categories = @(
    @{Name="CDN基础"; Color="1A73E8"},
    @{Name="问题排查"; Color="E37400"},
    @{Name="客户交流"; Color="34A853"},
    @{Name="计算机网络"; Color="9334E6"},
    @{Name="网络工程"; Color="F9AB00"},
    @{Name="通信工程"; Color="EA4335"}
)
foreach ($cat in $categories) {
    [void]$sb.AppendLine('  <div style="display:flex;align-items:center;gap:6px;"><span style="display:inline-block;width:10px;height:10px;background:#' + $cat.Color + ';border-radius:2px;"></span><strong>' + (Encode-Html $cat.Name) + '</strong></div>')
    [void]$sb.AppendLine('  <div style="color:#DADCE0;">|</div>')
}
[void]$sb.AppendLine('  <div style="display:flex;align-items:center;gap:6px;font-style:italic;">Ex. = CDN-context example per POS</div>')
[void]$sb.AppendLine('</div>')

# Dashboard (replaces simple progress bar)
[void]$sb.AppendLine('<div id="dashboard" style="background:#FFFFFF;border:1px solid #DADCE0;border-radius:8px;padding:14px 20px;margin-bottom:28px;">')
[void]$sb.AppendLine('  <div style="display:flex;flex-wrap:wrap;align-items:center;gap:16px;font-size:13px;color:#5F6368;">')
[void]$sb.AppendLine('    <span style="font-weight:600;color:#202124;">Dashboard</span>')
[void]$sb.AppendLine('    <span>Total: <strong id="dashTotal" style="color:#1A73E8;">0</strong></span>')
[void]$sb.AppendLine('    <span style="color:#DADCE0;">|</span>')
[void]$sb.AppendLine('    <span>Mastered: <strong id="dashMastered" style="color:#34A853;">0</strong></span>')
[void]$sb.AppendLine('    <span style="color:#DADCE0;">|</span>')
[void]$sb.AppendLine('    <span>Due: <strong id="dashDue" style="color:#EA4335;">0</strong></span>')
[void]$sb.AppendLine('    <span style="color:#DADCE0;">|</span>')
[void]$sb.AppendLine('    <span>Learning: <strong id="dashLearning" style="color:#F9AB00;">0</strong></span>')
[void]$sb.AppendLine('    <span style="color:#DADCE0;">|</span>')
[void]$sb.AppendLine('    <span>Done: <strong id="dashAccuracy" style="color:#9334E6;">--</strong></span>')
[void]$sb.AppendLine('    <span style="margin-left:auto;display:flex;gap:6px;">')
[void]$sb.AppendLine('      <button onclick="exportProgress()" title="Export progress" style="font-size:11px;padding:3px 8px;border-radius:3px;border:1px solid #dadce0;background:#fff;color:#5F6368;cursor:pointer;">Export</button>')
[void]$sb.AppendLine('      <label title="Import progress" style="font-size:11px;padding:3px 8px;border-radius:3px;border:1px solid #dadce0;background:#fff;color:#5F6368;cursor:pointer;">Import<input type="file" id="importFile" accept=".json" onchange="importProgress(this)" style="display:none;"></label>')
[void]$sb.AppendLine('      <button onclick="resetProgress()" title="Reset all progress" style="font-size:11px;padding:3px 8px;border-radius:3px;border:1px solid #EA4335;background:#fff;color:#EA4335;cursor:pointer;">Reset</button>')
[void]$sb.AppendLine('    </span>')
[void]$sb.AppendLine('  </div>')
[void]$sb.AppendLine('</div>')

# Vocab list wrapper (hidden during review)
[void]$sb.AppendLine('<div id="vocabListWrap">')

[void]$sb.AppendLine('<div style="display:flex;flex-direction:column;gap:16px;">')

foreach ($it in $items) {
    $idx = $it.idx
    $idxStr = "{0:D2}" -f [int]$idx
    $word = Encode-Html $it.word
    $ipa = Encode-Html $it.ipa
    $category = if ($it.PSObject.Properties['category']) { $it.category } else { "" }
    $catColor = Get-CatColor $category
    $catLabel = Get-CatLabel $category

    $meanings = @(Get-Meanings $it)
    $cardBorderColor = if ($meanings.Count -gt 0) { (Get-PosStyle $meanings[0].pos).Color } else { "#1A73E8" }
    $multi = ($meanings.Count -gt 1)

    [void]$sb.AppendLine('<div data-word="' + ($it.word -replace '"', '&quot;') + '" style="background:#FFFFFF;border-left:5px solid #' + $catColor + ';border-radius:6px;padding:20px 24px;box-shadow:0 1px 4px rgba(0,0,0,0.08);">')

    # Top row: index + word + ipa + category badge + POS badges
    [void]$sb.AppendLine('  <div style="display:flex;align-items:baseline;gap:12px;flex-wrap:wrap;margin-bottom:8px;">')
    [void]$sb.AppendLine('    <span style="font-size:13px;color:#9AA0A6;font-weight:700;font-family:''Courier New'',monospace;">' + $idxStr + '</span>')
    [void]$sb.AppendLine('    <span style="font-size:24px;font-weight:700;color:#202124;">' + $word + '</span>')
    [void]$sb.AppendLine('    <span style="font-size:15px;color:#5F6368;font-style:italic;font-family:''Courier New'',monospace;">' + $ipa + '</span>')
    if ($category) {
        [void]$sb.AppendLine('    <span style="font-size:11px;color:#FFFFFF;background:#' + $catColor + ';padding:3px 8px;border-radius:3px;font-weight:600;">' + (Encode-Html $category) + '</span>')
    }
    foreach ($m in $meanings) {
        $s = Get-PosStyle $m.pos
        [void]$sb.AppendLine('    <span style="font-size:11px;color:#FFFFFF;background:' + $s.Color + ';padding:3px 8px;border-radius:3px;font-weight:600;letter-spacing:0.5px;">' + $s.Badge + '</span>')
    }
    [void]$sb.AppendLine('    <button onclick="toggleMastered(this)" style="font-size:11px;padding:3px 10px;border-radius:3px;border:1px solid #dadce0;background:#f5f5f5;color:#888;cursor:pointer;font-weight:600;" class="done-btn">Done</button>')
    [void]$sb.AppendLine('  </div>')

    # Audio players (Base64 inline, pre-fetched in parallel above)
    $audio = if ($audioMap.ContainsKey($it.word)) { $audioMap[$it.word] } else { @{us=$null; uk=$null} }
    $usB64 = $audio.us
    $ukB64 = $audio.uk

    if ($usB64 -or $ukB64) {
        [void]$sb.AppendLine('  <div style="margin:8px 0 0 0;display:flex;gap:8px;align-items:center;flex-wrap:wrap;">')
        if ($ukB64) {
            [void]$sb.AppendLine('    <span style="font-size:11px;color:#888;font-weight:600;">UK</span>')
            [void]$sb.AppendLine('    <audio controls preload="none" style="height:28px;width:280px;"><source src="data:audio/mpeg;base64,' + $ukB64 + '" type="audio/mpeg"></audio>')
        }
        if ($usB64) {
            [void]$sb.AppendLine('    <span style="font-size:11px;color:#888;font-weight:600;">US</span>')
            [void]$sb.AppendLine('    <audio controls preload="none" style="height:28px;width:280px;"><source src="data:audio/mpeg;base64,' + $usB64 + '" type="audio/mpeg"></audio>')
        }
        [void]$sb.AppendLine('  </div>')
    }

    for ($i = 0; $i -lt $meanings.Count; $i++) {
        $m = $meanings[$i]
        $s = Get-PosStyle $m.pos
        $enDef = Encode-Html $m.en_def
        $zhDef = Encode-Html $m.zh_def
        $example = Encode-Html $m.example
        $translation = Encode-Html $m.translation
        $posLabel = Encode-Html (([string]$m.pos).Trim())

        $topMargin = if ($i -eq 0) { '10px' } else { '16px' }

        if ($multi) {
            [void]$sb.AppendLine('  <div style="font-size:14px;color:#3C4043;margin:' + $topMargin + ' 0 6px 0;line-height:1.7;"><strong style="color:' + $s.Color + ';">' + $posLabel + '</strong> ' + $enDef + '</div>')
            [void]$sb.AppendLine('  <div style="font-size:14px;color:#5F6368;font-weight:600;padding-left:14px;border-left:2px solid #DADCE0;margin-bottom:10px;">' + $zhDef + '</div>')
        } else {
            [void]$sb.AppendLine('  <div style="font-size:14px;color:#3C4043;margin:10px 0;line-height:1.7;">' + $enDef + '</div>')
            [void]$sb.AppendLine('  <div style="font-size:14px;color:#5F6368;font-weight:600;border-top:1px dashed #DADCE0;padding-top:10px;margin-top:10px;">' + $zhDef + '</div>')
        }

        if ($example) {
            $exLabel = if ($multi) { 'Ex. (' + $posLabel + ')' } else { 'Ex.' }
            $boxMargin = if ($multi -and $i -gt 0) { '10px' } else { '12px' }
            [void]$sb.AppendLine('  <div style="background:#F1F3F4;border-radius:6px;padding:12px 14px;margin-top:' + $boxMargin + ';font-size:13.5px;">')
            [void]$sb.AppendLine('    <div style="color:#3C4043;font-style:italic;margin-bottom:6px;"><strong style="color:' + $s.Color + ';font-style:normal;">' + $exLabel + '</strong> ' + $example + '</div>')
            [void]$sb.AppendLine('    <div style="color:#202124;">' + $translation + '</div>')
            [void]$sb.AppendLine('  </div>')
        }
    }

    [void]$sb.AppendLine('</div>')
}

[void]$sb.AppendLine('</div>')
[void]$sb.AppendLine('</div>')  # close vocabListWrap

# Review mode bar (after word list — users read new words first, then review)
[void]$sb.AppendLine('<div style="background:#FFFFFF;border:1px solid #DADCE0;border-radius:8px;padding:10px 20px;margin-top:28px;margin-bottom:28px;display:flex;align-items:center;gap:10px;font-size:13px;color:#5F6368;">')
[void]$sb.AppendLine('  <span style="font-weight:600;">Flashcard Review:</span>')
[void]$sb.AppendLine('  <span id="reviewDueInfo" style="color:#1A73E8;font-weight:700;">Loading...</span>')
[void]$sb.AppendLine('  <button onclick="startReview()" style="margin-left:auto;font-size:13px;padding:6px 16px;border-radius:4px;border:none;background:#1A73E8;color:#fff;cursor:pointer;font-weight:600;" id="startReviewBtn">History Review</button>')
[void]$sb.AppendLine('  <button onclick="startTodayReview()" style="font-size:13px;padding:6px 16px;border-radius:4px;border:1px solid #1A73E8;background:#E8F0FE;color:#1A73E8;cursor:pointer;font-weight:600;" id="todayReviewBtn">Today Review</button>')
[void]$sb.AppendLine('  <button onclick="endReview()" style="display:none;font-size:13px;padding:6px 16px;border-radius:4px;border:1px solid #dadce0;background:#f5f5f5;color:#888;cursor:pointer;font-weight:600;" id="exitReviewBtn">Exit Review</button>')
[void]$sb.AppendLine('</div>')

# Review mode container (hidden by default)
[void]$sb.AppendLine('<div id="reviewMode" style="display:none;">')
# Review progress bar
[void]$sb.AppendLine('  <div style="background:#FFFFFF;border:1px solid #DADCE0;border-radius:8px;padding:10px 20px;margin-bottom:20px;display:flex;align-items:center;gap:10px;font-size:13px;color:#5F6368;">')
[void]$sb.AppendLine('    <span style="font-weight:600;">Review Progress:</span>')
[void]$sb.AppendLine('    <div style="flex:1;height:6px;background:#dde;border-radius:3px;overflow:hidden;margin:0 10px;"><div id="reviewProgressBar" style="height:100%;background:linear-gradient(90deg,#1A73E8,#34A853);width:0%;transition:width .3s;"></div></div>')
[void]$sb.AppendLine('    <span id="reviewProgressText" style="min-width:60px;text-align:right;">0 / ' + $items.Count + '</span>')
[void]$sb.AppendLine('    <span style="color:#34A853;font-weight:600;" id="reviewScoreCorrect">0</span>')
[void]$sb.AppendLine('    <span style="color:#EA4335;font-weight:600;" id="reviewScoreWrong">0</span>')
[void]$sb.AppendLine('  </div>')
# Flashcard - unified white card (flip area + buttons + hints in one container)
[void]$sb.AppendLine('  <div style="display:flex;justify-content:center;width:100%;margin-bottom:20px;">')
[void]$sb.AppendLine('    <div id="reviewCardOuter" style="width:520px;background:#fff;border-radius:12px;border:1px solid #e0e0e0;box-shadow:0 2px 12px rgba(0,0,0,.06);">')
[void]$sb.AppendLine('      <div style="height:440px;position:relative;overflow:hidden;">')
[void]$sb.AppendLine('        <div id="reviewCard" onclick="reviewFlip()" style="width:100%;height:100%;position:relative;cursor:pointer;">')
[void]$sb.AppendLine('          <div id="reviewFront" style="position:absolute;width:100%;height:100%;box-sizing:border-box;border-radius:12px 12px 0 0;display:flex;flex-direction:column;align-items:center;justify-content:center;padding:32px;overflow-y:auto;background:#fff;transform:perspective(1000px) rotateY(0deg);transition:transform 0.25s ease-in;">')
[void]$sb.AppendLine('            <div id="reviewWord" style="font-size:38px;font-weight:700;color:#1a1a2e;text-align:center;word-break:break-word;"></div>')
[void]$sb.AppendLine('            <div id="reviewIpa" style="font-size:16px;color:#888;font-style:italic;margin-top:8px;font-family:''Courier New'',monospace;"></div>')
[void]$sb.AppendLine('            <span id="reviewCat" style="display:inline-block;font-size:12px;color:#fff;padding:4px 12px;border-radius:4px;margin-top:16px;font-weight:600;"></span>')
[void]$sb.AppendLine('            <div id="reviewAudio" style="display:flex;flex-direction:column;gap:6px;margin-top:16px;align-items:center;">')
[void]$sb.AppendLine('              <div id="reviewAudioUK" style="display:none;align-items:center;gap:6px;"><span class="rv-audio-label">UK</span><audio id="reviewAudioUKEl" controls preload="none" style="height:32px;width:280px;"></audio></div>')
[void]$sb.AppendLine('              <div id="reviewAudioUS" style="display:none;align-items:center;gap:6px;"><span class="rv-audio-label">US</span><audio id="reviewAudioUSEl" controls preload="none" style="height:32px;width:280px;"></audio></div>')
[void]$sb.AppendLine('              <span id="reviewAudioNone" style="display:none;font-size:11px;color:#aaa;">(no audio for this word)</span>')
[void]$sb.AppendLine('            </div>')
[void]$sb.AppendLine('            <div style="font-size:12px;color:#aaa;margin-top:20px;">Click card or press <kbd>Space</kbd> to flip</div>')
[void]$sb.AppendLine('          </div>')
[void]$sb.AppendLine('          <div id="reviewBack" style="position:absolute;width:100%;height:100%;box-sizing:border-box;border-radius:12px 12px 0 0;display:flex;flex-direction:column;align-items:flex-start;justify-content:flex-start;padding:28px;overflow-y:auto;background:#fff;text-align:left;transform:perspective(1000px) rotateY(-90deg);transition:transform 0.25s ease-out;transition-delay:0.25s;">')
[void]$sb.AppendLine('            <div id="reviewBackWord" style="font-size:22px;font-weight:700;color:#1A73E8;margin-bottom:16px;border-bottom:2px solid #e8e8e8;padding-bottom:12px;"></div>')
[void]$sb.AppendLine('            <div id="reviewBackMeanings"></div>')
[void]$sb.AppendLine('          </div>')
[void]$sb.AppendLine('        </div>')
[void]$sb.AppendLine('      </div>')
[void]$sb.AppendLine('      <div style="height:1px;background:#f0f0f0;"></div>')
[void]$sb.AppendLine('      <div id="reviewActions" style="display:flex;gap:16px;justify-content:center;padding:16px 20px 12px;position:relative;z-index:1;">')
[void]$sb.AppendLine('        <button onclick="reviewRate(false)" style="padding:12px 28px;border-radius:8px;border:none;font-size:15px;font-weight:600;cursor:pointer;background:#EA4335;color:#fff;">Didn''t know</button>')
[void]$sb.AppendLine('        <button onclick="reviewFlip()" style="padding:8px 20px;border-radius:8px;border:1px solid #ddd;background:#f5f5f5;color:#666;font-size:13px;font-weight:600;cursor:pointer;">Flip</button>')
[void]$sb.AppendLine('        <button onclick="reviewRate(true)" style="padding:12px 28px;border-radius:8px;border:none;font-size:15px;font-weight:600;cursor:pointer;background:#34A853;color:#fff;">Knew it</button>')
[void]$sb.AppendLine('      </div>')
[void]$sb.AppendLine('      <div id="reviewHints" style="display:flex;gap:20px;justify-content:center;padding-bottom:16px;font-size:12px;color:#aaa;position:relative;z-index:1;">')
[void]$sb.AppendLine('        <span><kbd style="background:#eee;padding:2px 8px;border-radius:4px;border:1px solid #ddd;font-family:''Courier New'',monospace;color:#666;">←</kbd> Didn''t know</span>')
[void]$sb.AppendLine('        <span><kbd style="background:#eee;padding:2px 8px;border-radius:4px;border:1px solid #ddd;font-family:''Courier New'',monospace;color:#666;">Space</kbd> Flip</span>')
[void]$sb.AppendLine('        <span><kbd style="background:#eee;padding:2px 8px;border-radius:4px;border:1px solid #ddd;font-family:''Courier New'',monospace;color:#666;">→</kbd> Knew it</span>')
[void]$sb.AppendLine('      </div>')
[void]$sb.AppendLine('    </div>')
[void]$sb.AppendLine('  </div>')
# Done screen
[void]$sb.AppendLine('  <div id="reviewDoneScreen" style="display:none;text-align:center;padding:40px;">')
[void]$sb.AppendLine('    <h2 style="font-size:28px;margin-bottom:12px;color:#333;">Review Complete</h2>')
[void]$sb.AppendLine('    <div id="reviewFinalScore" style="font-size:48px;font-weight:700;margin:16px 0;color:#1A73E8;">0%</div>')
[void]$sb.AppendLine('    <div style="font-size:14px;color:#666;margin:4px 0;">Correct: <strong id="reviewStatCorrect">0</strong></div>')
[void]$sb.AppendLine('    <div style="font-size:14px;color:#666;margin:4px 0;">Wrong: <strong id="reviewStatWrong">0</strong></div>')
[void]$sb.AppendLine('    <div style="font-size:14px;color:#666;margin:4px 0;">Total: <strong>' + $items.Count + '</strong></div>')
[void]$sb.AppendLine('    <div id="reviewTroubleRow" style="display:none;font-size:14px;color:#666;margin:4px 0;">Needs review: <strong id="reviewStatTrouble">0</strong> words</div>')
[void]$sb.AppendLine('    <div style="display:flex;justify-content:center;gap:12px;margin-top:24px;">')
[void]$sb.AppendLine('      <button onclick="reviewRestart()" style="background:#1A73E8;color:#fff;padding:12px 28px;border-radius:8px;border:none;font-size:15px;font-weight:600;cursor:pointer;">Restart</button>')
[void]$sb.AppendLine('      <button onclick="endReview()" style="background:#f5f5f5;border:1px solid #ddd;color:#666;padding:12px 28px;border-radius:8px;font-size:15px;font-weight:600;cursor:pointer;">Back to List</button>')
[void]$sb.AppendLine('    </div>')
[void]$sb.AppendLine('  </div>')
[void]$sb.AppendLine('</div>')

# Build audio map JSON for JS
$audioMapJson = "{"
$firstAudio = $true
foreach ($key in $audioMap.Keys) {
    $am = $audioMap[$key]
    $us = if ($am.us) { $am.us } else { "" }
    $uk = if ($am.uk) { $am.uk } else { "" }
    if (-not $firstAudio) { $audioMapJson += "," }
    $firstAudio = $false
    $ek = $key -replace '\\', '\\' -replace '"', '\"'
    $audioMapJson += '"' + $ek + '":{"us":"' + $us + '","uk":"' + $uk + '"}'
}
$audioMapJson += "}"

# Mastered toggle script (unified with SM-2)
[void]$sb.AppendLine('<script>')
# Unified keys (global across all HTML files)
[void]$sb.AppendLine('var _MK="cdn_vocab_mastered",SM2_KEY="cdn_sm2_schedule";')
# Review data from PS (needed by toggleMastered/updateDashboard)
[void]$sb.AppendLine('var archiveWords = ' + $archiveWordsJson + ';')
[void]$sb.AppendLine('var currentBatch = ' + $currentBatchJson + ';')
[void]$sb.AppendLine('var currentAudio = ' + $audioMapJson + ';')
# SM-2 schedule stored in localStorage (per-browser)
[void]$sb.AppendLine('function loadSchedule(){try{return JSON.parse(localStorage.getItem(SM2_KEY)||"{}")}catch(e){return{}}}')
[void]$sb.AppendLine('function saveSchedule(s){localStorage.setItem(SM2_KEY,JSON.stringify(s))}')
# SM-2 algorithm
[void]$sb.AppendLine('function sm2(quality,sched){var ease=sched.easeFactor||2.5;var reps=sched.repetitions||0;var interval=sched.interval||0;var lapses=sched.lapses||0;if(quality>=3){if(reps===0)interval=1;else if(reps===1)interval=6;else interval=Math.round(interval*ease);reps++}else{reps=0;interval=1;lapses++}ease=Math.max(1.3,ease+0.1-(5-quality)*(0.08+(5-quality)*0.02));var next=new Date();next.setDate(next.getDate()+interval);return{interval:interval,easeFactor:Math.round(ease*100)/100,repetitions:reps,lapses:lapses,nextReview:next.toISOString().split("T")[0]}}')
# Mastered helpers
[void]$sb.AppendLine('function getMastered(){try{return JSON.parse(localStorage.getItem(_MK)||"[]")}catch(e){return[]}}')
[void]$sb.AppendLine('function saveMastered(l){localStorage.setItem(_MK,JSON.stringify(l))}')
[void]$sb.AppendLine('function toggleMastered(btn){var el=btn.parentElement.parentElement;var w=el.getAttribute("data-word");var l=getMastered();var i=l.indexOf(w);var sched=loadSchedule();var key=w.toLowerCase();if(i>-1){l.splice(i,1);var today=new Date().toISOString().split("T")[0];if(sched[key]){sched[key].nextReview=today}else{sched[key]={interval:0,easeFactor:2.5,repetitions:0,nextReview:today}}saveSchedule(sched);btn.textContent="Done";btn.style.background="#f5f5f5";btn.style.color="#888";btn.style.borderColor="#dadce0"}else{l.push(w);btn.textContent="\u2714 Done";btn.style.background="#34A853";btn.style.color="#fff";btn.style.borderColor="#34A853";var old=sched[key]||{interval:0,easeFactor:2.5,repetitions:0};sched[key]=sm2(4,old);saveSchedule(sched)}saveMastered(l);updateDashboard();updateDueInfo()}')
[void]$sb.AppendLine('function updateDashboard(){var l=getMastered();var awSet={};for(var i=0;i<archiveWords.length;i++)awSet[archiveWords[i].word]=true;var mastered=l.filter(function(w){return !!awSet[w]}).length;var sched=loadSchedule();var today=new Date().toISOString().split("T")[0];var total=archiveWords.length;var due=0;var learning=0;for(var i=0;i<archiveWords.length;i++){var key=archiveWords[i].word.toLowerCase();var sc=sched[key];if(sc&&sc.repetitions>0)learning++;if(!sc||!sc.nextReview||sc.nextReview<=today)due++}document.getElementById("dashTotal").textContent=total;document.getElementById("dashMastered").textContent=mastered;document.getElementById("dashDue").textContent=due;document.getElementById("dashLearning").textContent=learning;document.getElementById("dashAccuracy").textContent=total>0?Math.round(mastered/total*100)+"%":"--"}')
[void]$sb.AppendLine('function exportProgress(){var data={mastered:getMastered(),schedule:loadSchedule(),exported:new Date().toISOString()};var blob=new Blob([JSON.stringify(data,null,2)],{type:"application/json"});var a=document.createElement("a");a.href=URL.createObjectURL(blob);a.download="cdn_vocab_progress_"+new Date().toISOString().split("T")[0]+".json";a.click()}')
[void]$sb.AppendLine('function importProgress(input){var file=input.files[0];if(!file)return;var reader=new FileReader();reader.onload=function(e){try{var data=JSON.parse(e.target.result);if(data.mastered)saveMastered(data.mastered);if(data.schedule)saveSchedule(data.schedule);alert("Progress imported: "+(data.mastered?data.mastered.length:0)+" mastered words, "+Object.keys(data.schedule||{}).length+" schedule entries");location.reload()}catch(err){alert("Invalid progress file: "+err.message)}};reader.readAsText(file)}')
[void]$sb.AppendLine('function resetProgress(){if(!confirm("Reset ALL learning progress? This will clear mastered words, SM-2 schedule, and review history. This cannot be undone."))return;localStorage.removeItem(_MK);localStorage.removeItem(SM2_KEY);alert("All progress reset. Reloading page...");location.reload()}')
# Init Done button states + dashboard
[void]$sb.AppendLine('(function(){var l=getMastered();var sched=loadSchedule();var masteredSet={};for(var i=0;i<l.length;i++)masteredSet[l[i]]=true;document.querySelectorAll("[data-word]").forEach(function(el){var w=el.getAttribute("data-word");var isDone=masteredSet[w];if(isDone){var btn=el.querySelector(".done-btn");if(btn){btn.textContent="\u2714 Done";btn.style.background="#34A853";btn.style.color="#fff";btn.style.borderColor="#34A853"}}});updateDashboard()})();')
[void]$sb.AppendLine('</script>')

# Review mode script
[void]$sb.AppendLine('<script>')
# Category color lookup
[void]$sb.AppendLine('function getCatColor(c){switch(c){case"CDN基础":return"#1A73E8";case"问题排查":return"#E37400";case"客户交流":return"#34A853";case"计算机网络":return"#9334E6";case"网络工程":return"#F9AB00";case"通信工程":return"#EA4335";default:return"#1A73E8"}}')
# Review state
[void]$sb.AppendLine('var reviewQueue=[],reviewAllCards=[],reviewCurrent=null,reviewCorrect=0,reviewWrong=0,reviewMastered={},reviewAttempts={},reviewFlipped=false,reviewSchedule={},reviewUpdatedSchedule={},reviewOriginalSchedule={},reviewShowAll=false;')
# Shuffle
[void]$sb.AppendLine('function shuffle(a){for(var i=a.length-1;i>0;i--){var j=Math.floor(Math.random()*(i+1));var t=a[i];a[i]=a[j];a[j]=t}return a}')
# Build review pool: combine archive words with current batch audio
[void]$sb.AppendLine('function buildReviewPool(mode){mode=mode||"history";reviewSchedule=loadSchedule();var pool=[];var seen={};var today=new Date().toISOString().split("T")[0];var batchSet={};if(mode==="today"){for(var bi=0;bi<currentBatch.length;bi++)batchSet[currentBatch[bi].toLowerCase()]=true}')
[void]$sb.AppendLine('for(var i=0;i<archiveWords.length;i++){var w=archiveWords[i];var key=w.word.toLowerCase();if(seen[key])continue;seen[key]=true;if(mode==="today"&&!batchSet[key])continue;')
[void]$sb.AppendLine('var sched=reviewSchedule[key];var due=!sched||!sched.nextReview||sched.nextReview<=today;')
[void]$sb.AppendLine('var audio=currentAudio[w.word]||null;')
[void]$sb.AppendLine('if(mode==="today"||due)pool.push({word:w.word,ipa:w.ipa||"",category:w.category||"",catColor:getCatColor(w.category||""),meanings:w.meanings||[],usAudio:audio?audio.us:"",ukAudio:audio?audio.uk:"",nextReview:sched&&sched.nextReview?sched.nextReview:""})}')
[void]$sb.AppendLine('pool.sort(function(a,b){var x=a.nextReview||"0000-00-00";var y=b.nextReview||"0000-00-00";return x<y?-1:x>y?1:0});if(!reviewShowAll&&mode!=="today")pool=pool.slice(0,50);return pool}')
# Update due info display
[void]$sb.AppendLine('function updateDueInfo(){var today=new Date().toISOString().split("T")[0];var sched=loadSchedule();var due=0;for(var i=0;i<archiveWords.length;i++){var key=archiveWords[i].word.toLowerCase();var sc=sched[key];if(!sc||!sc.nextReview||sc.nextReview<=today)due++}document.getElementById("reviewDueInfo").textContent=due+" words due today";var btn=document.getElementById("reviewAllBtn");if(due>50){if(!btn){var b=document.createElement("button");b.id="reviewAllBtn";b.textContent="Review all";b.style.cssText="font-size:12px;padding:4px 10px;border-radius:4px;border:1px solid #1A73E8;background:#fff;color:#1A73E8;cursor:pointer;font-weight:600;";b.onclick=reviewAllWords;var si=document.getElementById("reviewDueInfo");if(si&&si.parentNode)si.parentNode.insertBefore(b,si.nextSibling)}}else if(btn){btn.parentNode.removeChild(btn)}}')
[void]$sb.AppendLine('function reviewAllWords(){reviewShowAll=true;startReview()}')
[void]$sb.AppendLine('updateDueInfo();')
# Start review
[void]$sb.AppendLine('function enterReview(pool){if(pool.length===0){alert("No words available for review.");return}')
[void]$sb.AppendLine('reviewAllCards=shuffle(pool.slice());reviewQueue=reviewAllCards.slice();reviewMastered={};reviewAttempts={};reviewCorrect=0;reviewWrong=0;reviewFlipped=false;reviewUpdatedSchedule={};reviewOriginalSchedule=JSON.parse(JSON.stringify(reviewSchedule));')
[void]$sb.AppendLine('document.getElementById("vocabListWrap").style.display="none";document.getElementById("reviewMode").style.display="";')
[void]$sb.AppendLine('document.getElementById("startReviewBtn").style.display="none";document.getElementById("todayReviewBtn").style.display="none";document.getElementById("exitReviewBtn").style.display="";')
[void]$sb.AppendLine('document.getElementById("reviewDoneScreen").style.display="none";')
[void]$sb.AppendLine('document.getElementById("reviewScoreCorrect").textContent="0";document.getElementById("reviewScoreWrong").textContent="0";')
[void]$sb.AppendLine('document.getElementById("reviewCardOuter").style.display="";var f=document.getElementById("reviewFront"),b=document.getElementById("reviewBack");f.style.transition="none";f.style.transitionDelay="0s";b.style.transition="none";b.style.transitionDelay="0s";f.style.transform="perspective(1000px) rotateY(0deg)";b.style.transform="perspective(1000px) rotateY(-90deg)";')
[void]$sb.AppendLine('reviewRenderCard()}')
[void]$sb.AppendLine('function startReview(){enterReview(buildReviewPool("history"))}')
[void]$sb.AppendLine('function startTodayReview(){enterReview(buildReviewPool("today"))}')
# Render card
[void]$sb.AppendLine('function reviewRenderCard(){if(reviewQueue.length===0){reviewShowDone();return}')
[void]$sb.AppendLine('reviewCurrent=reviewQueue.shift();var c=reviewCurrent;')
[void]$sb.AppendLine('document.getElementById("reviewWord").textContent=c.word;')
[void]$sb.AppendLine('document.getElementById("reviewIpa").textContent=c.ipa;')
[void]$sb.AppendLine('var catEl=document.getElementById("reviewCat");catEl.textContent=c.category;catEl.style.background=c.catColor;')
[void]$sb.AppendLine('document.getElementById("reviewBackWord").textContent=c.word;')
[void]$sb.AppendLine('var mh="";var meanings=c.meanings||[];')
[void]$sb.AppendLine('for(var i=0;i<meanings.length;i++){var m=meanings[i];mh+="<div class=\"rv-meaning\"><span class=\"rv-pos\">"+m.pos+"</span> <span class=\"rv-endef\">"+m.en_def+"</span><div class=\"rv-zhdef\">"+m.zh_def+"</div>";if(m.example){mh+="<div class=\"rv-exbox\"><strong>Ex.</strong> "+m.example+"</div><div class=\"rv-extr\">"+m.translation+"</div>"}mh+="</div>"}')
[void]$sb.AppendLine('document.getElementById("reviewBackMeanings").innerHTML=mh;')
# Audio
[void]$sb.AppendLine('var ukDiv=document.getElementById("reviewAudioUK"),usDiv=document.getElementById("reviewAudioUS"),noneSpan=document.getElementById("reviewAudioNone"),ukEl=document.getElementById("reviewAudioUKEl"),usEl=document.getElementById("reviewAudioUSEl");')
[void]$sb.AppendLine('if(c.ukAudio){ukEl.src="data:audio/mpeg;base64,"+c.ukAudio;ukDiv.style.display="flex"}else{ukDiv.style.display="none"}')
[void]$sb.AppendLine('if(c.usAudio){usEl.src="data:audio/mpeg;base64,"+c.usAudio;usDiv.style.display="flex"}else{usDiv.style.display="none"}')
[void]$sb.AppendLine('noneSpan.style.display=(!c.ukAudio&&!c.usAudio)?"":"none";')
[void]$sb.AppendLine('if(reviewFlipped){var f=document.getElementById("reviewFront"),b=document.getElementById("reviewBack");f.style.transition="none";f.style.transitionDelay="0s";b.style.transition="none";b.style.transitionDelay="0s";f.style.transform="perspective(1000px) rotateY(0deg)";b.style.transform="perspective(1000px) rotateY(-90deg)";reviewFlipped=false}reviewUpdateProgress()}')
# Flip
[void]$sb.AppendLine('function reviewFlip(){reviewFlipped=!reviewFlipped;var f=document.getElementById("reviewFront"),b=document.getElementById("reviewBack");if(reviewFlipped){f.style.transition="transform 0.25s ease-in";f.style.transitionDelay="0s";b.style.transition="transform 0.25s ease-out";b.style.transitionDelay="0.25s";f.style.transform="perspective(1000px) rotateY(90deg)";b.style.transform="perspective(1000px) rotateY(0deg)"}else{b.style.transition="transform 0.25s ease-in";b.style.transitionDelay="0s";f.style.transition="transform 0.25s ease-out";f.style.transitionDelay="0.25s";b.style.transform="perspective(1000px) rotateY(-90deg)";f.style.transform="perspective(1000px) rotateY(0deg)"}}')
# Rate
[void]$sb.AppendLine('function reviewRate(knew){if(!knew&&!reviewFlipped){reviewFlip();return;}if(!reviewFlipped)reviewFlip();var w=reviewCurrent.word;')
[void]$sb.AppendLine('if(!reviewAttempts[w])reviewAttempts[w]=0;reviewAttempts[w]++;')
[void]$sb.AppendLine('var quality=knew?4:1;var key=w.toLowerCase();var oldSched=reviewUpdatedSchedule[key]||reviewSchedule[key]||{interval:0,easeFactor:2.5,repetitions:0};')
[void]$sb.AppendLine('reviewUpdatedSchedule[key]=sm2(quality,oldSched);')
[void]$sb.AppendLine('if(knew){reviewCorrect++;reviewMastered[w]=true;var ml=getMastered();if(ml.indexOf(w)===-1){ml.push(w);saveMastered(ml)}}')
[void]$sb.AppendLine('else{reviewWrong++;reviewQueue.push(reviewCurrent)}')
[void]$sb.AppendLine('document.getElementById("reviewScoreCorrect").textContent=reviewCorrect;')
[void]$sb.AppendLine('document.getElementById("reviewScoreWrong").textContent=reviewWrong;')
[void]$sb.AppendLine('reviewUpdateProgress();reviewRenderCard()}')
# Progress
[void]$sb.AppendLine('function reviewUpdateProgress(){var total=reviewAllCards.length;var done=Object.keys(reviewMastered).length;var pct=Math.round(done/total*100);')
[void]$sb.AppendLine('document.getElementById("reviewProgressBar").style.width=pct+"%";document.getElementById("reviewProgressText").textContent=done+" / "+total}')
# Done
[void]$sb.AppendLine('function reviewShowDone(){')
[void]$sb.AppendLine('document.getElementById("reviewDoneScreen").style.display="";document.getElementById("reviewCardOuter").style.display="none";')
[void]$sb.AppendLine('var total=reviewCorrect+reviewWrong;var pct=total>0?Math.round(reviewCorrect/total*100):0;')
[void]$sb.AppendLine('document.getElementById("reviewFinalScore").textContent=pct+"%";')
[void]$sb.AppendLine('document.getElementById("reviewStatCorrect").textContent=reviewCorrect;')
[void]$sb.AppendLine('document.getElementById("reviewStatWrong").textContent=reviewWrong;')
[void]$sb.AppendLine('var trouble=[];for(var w in reviewAttempts){if(reviewAttempts[w]>1)trouble.push(w)}')
[void]$sb.AppendLine('document.getElementById("reviewStatTrouble").textContent=trouble.length;')
[void]$sb.AppendLine('document.getElementById("reviewTroubleRow").style.display=trouble.length>0?"":"none";')
[void]$sb.AppendLine('var _fs=loadSchedule();for(var _k in reviewUpdatedSchedule){_fs[_k]=reviewUpdatedSchedule[_k];}saveSchedule(_fs);')
[void]$sb.AppendLine('updateDueInfo();updateDashboard()}')
# Restart
[void]$sb.AppendLine('function reviewRestart(){reviewQueue=reviewAllCards.slice();reviewMastered={};reviewAttempts={};reviewCorrect=0;reviewWrong=0;reviewFlipped=false;reviewUpdatedSchedule={};reviewSchedule=JSON.parse(JSON.stringify(reviewOriginalSchedule));var f=document.getElementById("reviewFront"),b=document.getElementById("reviewBack");f.style.transition="none";f.style.transitionDelay="0s";b.style.transition="none";b.style.transitionDelay="0s";f.style.transform="perspective(1000px) rotateY(0deg)";b.style.transform="perspective(1000px) rotateY(-90deg)";')
[void]$sb.AppendLine('document.getElementById("reviewScoreCorrect").textContent="0";document.getElementById("reviewScoreWrong").textContent="0";')
[void]$sb.AppendLine('document.getElementById("reviewDoneScreen").style.display="none";document.getElementById("reviewCardOuter").style.display="";')
[void]$sb.AppendLine('reviewUpdateProgress();reviewRenderCard()}')
# End review (back to vocab list)
[void]$sb.AppendLine('function endReview(){reviewShowAll=false;var _fs=loadSchedule();for(var _k in reviewUpdatedSchedule){_fs[_k]=reviewUpdatedSchedule[_k];}saveSchedule(_fs);')
[void]$sb.AppendLine('document.getElementById("reviewMode").style.display="none";document.getElementById("vocabListWrap").style.display="";')
[void]$sb.AppendLine('document.getElementById("startReviewBtn").style.display="";document.getElementById("todayReviewBtn").style.display="";document.getElementById("exitReviewBtn").style.display="none";')
[void]$sb.AppendLine('updateDueInfo();updateDashboard()}')
# Keyboard
[void]$sb.AppendLine('document.addEventListener("keydown",function(e){if(document.getElementById("reviewMode").style.display==="none")return;if(document.getElementById("reviewDoneScreen").style.display!=="none")return;')
[void]$sb.AppendLine('if(e.key===" "||e.code==="Space"){e.preventDefault();reviewFlip()}else if(e.key==="ArrowRight"){e.preventDefault();reviewRate(true)}else if(e.key==="ArrowLeft"){e.preventDefault();reviewRate(false)}})')
# CSS for review mode
[void]$sb.AppendLine('var rvStyle=document.createElement("style");rvStyle.textContent=".rv-meaning{margin-bottom:14px}.rv-pos{font-weight:700;color:#B5793D;font-size:14px}.rv-endef{font-size:14px;color:#555}.rv-zhdef{font-size:14px;color:#8B6914;font-weight:600;margin-top:4px;padding-left:8px;border-left:2px solid #e0d5c0}.rv-exbox{font-size:13px;color:#666;font-style:italic;margin-top:8px;background:#f7f7f7;padding:8px 10px;border-radius:6px}.rv-exbox strong{font-style:normal;color:#B5793D}.rv-extr{font-size:13px;color:#555;margin-top:4px;padding-left:8px}.rv-audio-label{font-size:11px;color:#999;font-weight:600}";document.head.appendChild(rvStyle);')
# Init: set Done button states and dashboard once all data is available
[void]$sb.AppendLine('(function(){var l=getMastered();var sched=loadSchedule();var masteredSet={};for(var i=0;i<l.length;i++)masteredSet[l[i]]=true;document.querySelectorAll("[data-word]").forEach(function(el){var w=el.getAttribute("data-word");var isDone=masteredSet[w];if(isDone){var btn=el.querySelector(".done-btn");if(btn){btn.textContent="✔ Done";btn.style.background="#34A853";btn.style.color="#fff";btn.style.borderColor="#34A853"}}});updateDashboard()})();')
[void]$sb.AppendLine('</script>')

# Footer
[void]$sb.AppendLine('<div style="border-top:3px solid #1A73E8;margin-top:32px;padding-top:20px;text-align:center;color:#5F6368;font-size:13px;font-style:italic;">&mdash; End of CDN Vocabulary List &middot; ' + $items.Count + ' Words Total &mdash;</div>')

[void]$sb.AppendLine('</div>')

$html = $sb.ToString()
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($outFile, $html, $utf8NoBom)
Write-Output $outFile
