#requires -Version 5.1
<#
.SYNOPSIS
  生成CDN英语词汇 Word 文档（.docx）。无任何外部依赖，使用 PowerShell 内置 zip 能力。
  支持多词性词条：每个词性单独列出英中释义，并各配一句独立例句。

.PARAMETER InputJson
  词条数据的 JSON 文件路径（UTF-8，无 BOM 优先）。每个 item 结构：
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
  输出目录。文件名自动生成：CDN词汇_YYYYMMDD_HHMMSS.docx
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$InputJson,
    [Parameter(Mandatory=$true)][string]$OutputDir,
    [string]$FileStamp
)

$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

function ConvertTo-XmlText([string]$s) {
    if ($null -eq $s) { return "" }
    $s = $s -replace '&', '&amp;'
    $s = $s -replace '<', '&lt;'
    $s = $s -replace '>', '&gt;'
    $s = $s -replace '"', '&quot;'
    return $s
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
        "问题排查"   { return "Troubleshooting" }
        "客户交流"   { return "Communication" }
        "计算机网络" { return "Networking" }
        "网络工程"   { return "NetEng" }
        "通信工程"   { return "Telecom" }
        default     { return $cat }
    }
}

function Get-PosColor($pos) {
    $p = ($pos -replace '\.', '').Trim().ToLower()
    if ($p -match '^adv') { return '5A7B8E' }
    if ($p -match '^adj') { return '8B6F47' }
    if ($p -match '^n')   { return 'B5793D' }
    if ($p -match '^v')   { return '6B8E5A' }
    return '8B6F47'
}

function Get-Meanings($item) {
    if ($item.PSObject.Properties['meanings'] -and $item.meanings) {
        return @($item.meanings)
    }
    return @()
}

$raw = Get-Content -LiteralPath $InputJson -Raw -Encoding UTF8
$data = $raw | ConvertFrom-Json
$items = $data.items

if (-not (Test-Path -LiteralPath $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}

$stamp = if ($FileStamp) { $FileStamp } else { (Get-Date).ToString("yyyyMMdd_HHmmss") }
$dateZh = (Get-Date).ToString("yyyy年MM月dd日")
$outPath = Join-Path $OutputDir "CDN词汇_$stamp.docx"

$contentTypes = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
</Types>
'@

$relsRoot = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>
'@

$relsDoc = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
</Relationships>
'@

$styles = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:docDefaults>
    <w:rPrDefault>
      <w:rPr>
        <w:rFonts w:ascii="Cambria" w:hAnsi="Cambria" w:eastAsia="微软雅黑" w:cs="Cambria"/>
        <w:sz w:val="22"/>
        <w:szCs w:val="22"/>
        <w:lang w:val="en-US" w:eastAsia="zh-CN"/>
      </w:rPr>
    </w:rPrDefault>
    <w:pPrDefault>
      <w:pPr>
        <w:spacing w:after="120" w:line="288" w:lineRule="auto"/>
      </w:pPr>
    </w:pPrDefault>
  </w:docDefaults>
  <w:style w:type="paragraph" w:default="1" w:styleId="Normal">
    <w:name w:val="Normal"/>
    <w:qFormat/>
  </w:style>
</w:styles>
'@

function New-Para {
    param(
        [Parameter(Mandatory=$true)][object[]]$Runs,
        [string]$Align = "left",
        [int]$IndentTwips = 0,
        [int]$SpaceAfter = 80
    )
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('<w:p><w:pPr>')
    [void]$sb.Append("<w:spacing w:after=`"$SpaceAfter`" w:line=`"300`" w:lineRule=`"auto`"/>")
    if ($Align -ne "left") {
        [void]$sb.Append("<w:jc w:val=`"$Align`"/>")
    }
    if ($IndentTwips -gt 0) {
        [void]$sb.Append("<w:ind w:left=`"$IndentTwips`"/>")
    }
    [void]$sb.Append('</w:pPr>')
    foreach ($r in $Runs) {
        $text = ConvertTo-XmlText ([string]$r.Text)
        $size = if ($r.Size) { [int]$r.Size } else { 22 }
        $color = if ($r.Color) { $r.Color } else { "222222" }
        $bold = if ($r.Bold) { '<w:b/><w:bCs/>' } else { '' }
        $italic = if ($r.Italic) { '<w:i/><w:iCs/>' } else { '' }
        [void]$sb.Append('<w:r><w:rPr>')
        [void]$sb.Append('<w:rFonts w:ascii="Cambria" w:hAnsi="Cambria" w:eastAsia="微软雅黑" w:cs="Cambria"/>')
        [void]$sb.Append($bold)
        [void]$sb.Append($italic)
        [void]$sb.Append("<w:sz w:val=`"$size`"/><w:szCs w:val=`"$size`"/>")
        [void]$sb.Append("<w:color w:val=`"$color`"/>")
        [void]$sb.Append('</w:rPr>')
        [void]$sb.Append("<w:t xml:space=`"preserve`">$text</w:t>")
        [void]$sb.Append('</w:r>')
    }
    [void]$sb.Append('</w:p>')
    return $sb.ToString()
}

function New-EmptyPara {
    return '<w:p/>'
}

$bodySb = New-Object System.Text.StringBuilder
[void]$bodySb.Append('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
[void]$bodySb.Append('<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>')

# Title
[void]$bodySb.Append( (New-Para -Align "center" -SpaceAfter 60 -Runs @(
    @{ Text = "CDN English Vocabulary"; Bold = $true; Size = 36; Color = "1A73E8" }
)) )

[void]$bodySb.Append( (New-Para -Align "center" -SpaceAfter 40 -Runs @(
    @{ Text = "CDN 英语词汇学习 - $dateZh"; Bold = $false; Size = 24; Color = "444444" }
)) )

[void]$bodySb.Append( (New-Para -Align "center" -SpaceAfter 240 -Runs @(
    @{ Text = "共 $($items.Count) 个词汇 · 涵盖CDN基础/排障/客户交流/计算机网络/网络工程/通信工程 · 全词性独立例句"; Size = 22; Color = "888888" }
)) )

foreach ($it in $items) {
    $idx = $it.idx
    $word = $it.word
    $ipa = $it.ipa
    $category = if ($it.PSObject.Properties['category']) { $it.category } else { "" }
    $catColor = Get-CatColor $category
    $catLabel = Get-CatLabel $category

    $meanings = @(Get-Meanings $it)
    $multi = ($meanings.Count -gt 1)

    # 序号 + 单词 + 全词性串 + 分类标签
    $posLine = if ($meanings.Count -gt 0) { ($meanings | ForEach-Object { $_.pos }) -join ' / ' } else { "" }
    $posText = if ($posLine) { "($posLine)" } else { "" }

    [void]$bodySb.Append( (New-Para -SpaceAfter 40 -Runs @(
        @{ Text = "[$idx]  $word"; Bold = $true; Size = 28; Color = "1A73E8" }
    )) )

    # Word + pos line
    if ($posText) {
        [void]$bodySb.Append( (New-Para -SpaceAfter 60 -Runs @(
            @{ Text = "$posText"; Bold = $true; Size = 20; Color = "666666" }
        )) )
    }

    # Category badge
    if ($category) {
        [void]$bodySb.Append( (New-Para -SpaceAfter 40 -Runs @(
            @{ Text = "[$category]"; Bold = $true; Size = 18; Color = $catColor }
        )) )
    }

    if ($ipa) {
        [void]$bodySb.Append( (New-Para -IndentTwips 240 -SpaceAfter 80 -Runs @(
            @{ Text = $ipa; Italic = $true; Size = 22; Color = "666666" }
        )) )
    }

    foreach ($m in $meanings) {
        $posShort = $m.pos
        $posColor = Get-PosColor $m.pos
        $enText = [string]$m.en_def
        $zhText = [string]$m.zh_def
        $exText = [string]$m.example
        $trText = [string]$m.translation

        # 词性 + 英文释义
        [void]$bodySb.Append( (New-Para -SpaceAfter 40 -Runs @(
            @{ Text = $posShort; Bold = $true; Size = 22; Color = $posColor },
            @{ Text = "  "; Size = 22; Color = "AAAAAA" },
            @{ Text = $enText; Size = 22; Color = "222222" }
        )) )

        # 中文释义（缩进）
        [void]$bodySb.Append( (New-Para -IndentTwips 240 -SpaceAfter 60 -Runs @(
            @{ Text = $zhText; Bold = $true; Size = 22; Color = "6B4423" }
        )) )

        # 该词性对应的英文例句
        if ($exText) {
            $exLabel = if ($multi) { "Ex. ($posShort)  " } else { "Ex.  " }
            [void]$bodySb.Append( (New-Para -IndentTwips 240 -SpaceAfter 40 -Runs @(
                @{ Text = $exLabel; Bold = $true; Size = 22; Color = $posColor },
                @{ Text = $exText; Size = 22; Color = "333333" }
            )) )
        }

        # 该词性对应的中文翻译
        if ($trText) {
            [void]$bodySb.Append( (New-Para -IndentTwips 240 -SpaceAfter 100 -Runs @(
                @{ Text = $trText; Size = 22; Color = "555555" }
            )) )
        }
    }

    [void]$bodySb.Append( (New-EmptyPara) )
}

[void]$bodySb.Append('<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr>')
[void]$bodySb.Append('</w:body></w:document>')

$document = $bodySb.ToString()

$tmpZip = $outPath + ".buildtmp"
if (Test-Path -LiteralPath $tmpZip) { Remove-Item -LiteralPath $tmpZip -Force }

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$fs = [System.IO.File]::Open($tmpZip, [System.IO.FileMode]::CreateNew)
$zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    function Add-Entry($archive, $name, $content) {
        $entry = $archive.CreateEntry($name, [System.IO.Compression.CompressionLevel]::Optimal)
        $es = $entry.Open()
        try {
            $bytes = $utf8NoBom.GetBytes($content)
            $es.Write($bytes, 0, $bytes.Length)
        } finally { $es.Dispose() }
    }
    Add-Entry $zip "[Content_Types].xml" $contentTypes
    Add-Entry $zip "_rels/.rels" $relsRoot
    Add-Entry $zip "word/_rels/document.xml.rels" $relsDoc
    Add-Entry $zip "word/styles.xml" $styles
    Add-Entry $zip "word/document.xml" $document
} finally {
    $zip.Dispose()
    $fs.Dispose()
}

if (Test-Path -LiteralPath $outPath) { Remove-Item -LiteralPath $outPath -Force }
Rename-Item -LiteralPath $tmpZip -NewName ([System.IO.Path]::GetFileName($outPath))
Write-Output $outPath
