# kkowoUI 部署脚本（DaylightUI Plugin + 第三方插件池单一数据源版 — 必须先完全退出魔兽世界）
# 用法：
#   powershell -ExecutionPolicy Bypass -File Tools\deploy.ps1 -DryRun   # 仅模拟输出完整部署/退役清单，绝不改动磁盘
#   powershell -ExecutionPolicy Bypass -File Tools\deploy.ps1           # 退出游戏后执行真实部署
#
# 安全铁律：
#   1. 游戏运行中（Wow.exe / WowClassic.exe 等 Wow* 进程存在）直接拒绝执行，绝不强杀或绕过。
#   2. 绝不修改 DaylightUI-Plugins / DaylightUI-PR 源码目录；所有补丁仅作用于部署副本。
#   3. 严禁硬删除任何文件：所有退役插件、退役/孤儿存档（含 .lua 与 .lua.bak）、被替换旧包一律移入 backups\。
#   4. 任何改动前强制全量备份整个 _forever_\Interface\AddOns 与 _forever_\WTF 至
#      D:\code\wow\backups\deploy_<时间戳>\（退役项移入 D:\code\wow\backups\retire_<时间戳>\）。
param(
    [string]$AddOns = '',
    [string]$DaylightSrc = '',
    [string]$ThirdPartyConfig = '',
    [switch]$SkipFullBackup,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$wowParent = Split-Path -Parent $root
if (-not $AddOns) {
    $wowRoot = if ($env:WOW_FOREVER_DIR) { $env:WOW_FOREVER_DIR } else { 'E:\Program Files\World of Warcraft\_forever_' }
    $AddOns = Join-Path $wowRoot 'Interface\AddOns'
} else {
    $wowRoot = Split-Path -Parent (Split-Path -Parent $AddOns)
}
if (-not $ThirdPartyConfig) {
    $ThirdPartyConfig = Join-Path $root 'Profiles\third_party.json'
}
if (-not (Test-Path -LiteralPath $ThirdPartyConfig)) {
    throw "找不到第三方插件单一数据源清单：$ThirdPartyConfig"
}

$manifest = Get-Content -LiteralPath $ThirdPartyConfig -Raw -Encoding UTF8 | ConvertFrom-Json

function Resolve-ConfigPath([string]$relOrAbs) {
    if ([System.IO.Path]::IsPathRooted($relOrAbs)) { return $relOrAbs }
    return [System.IO.Path]::GetFullPath((Join-Path $root $relOrAbs))
}

$pluginsPool = if ($env:DAYLIGHTUI_PLUGINS_DIR) { $env:DAYLIGHTUI_PLUGINS_DIR } else { Resolve-ConfigPath $manifest.sourceRoot.pluginsPool }
$upstreamDownloads = Resolve-ConfigPath $manifest.sourceRoot.upstreamDownloads
$scalesLocal = if ($env:SCALES_KKOWO_DIR) { $env:SCALES_KKOWO_DIR } else { Resolve-ConfigPath $manifest.sourceRoot.scalesLocal }
$polestarGuidesLocal = if ($env:POLESTAR_GUIDES_DIR) { $env:POLESTAR_GUIDES_DIR } else { Resolve-ConfigPath $manifest.sourceRoot.polestarGuidesLocal }
if (-not $DaylightSrc) {
    $DaylightSrc = if ($env:DAYLIGHTUI_DIR) { $env:DAYLIGHTUI_DIR } else { Resolve-ConfigPath $manifest.sourceRoot.daylightLocal }
}

$addonBase = Join-Path $root 'Addon'
$pkgDirs = @(Get-ChildItem -LiteralPath $addonBase -Directory | Where-Object {
    $_.Name -like 'kkowoUI*' -and (Test-Path -LiteralPath (Join-Path $_.FullName ($_.Name + '.toc')))
} | Sort-Object Name)

# ---------- 前置硬门禁：检测 Wow.exe / WowClassic.exe ----------
$wowProcs = @(Get-Process -Name 'Wow*' -ErrorAction SilentlyContinue)
if ($wowProcs.Count -gt 0) {
    $procNames = ($wowProcs | ForEach-Object { $_.ProcessName } | Select-Object -Unique) -join ', '
    if ($DryRun) {
        Write-Host "[DryRun] 检测到魔兽世界进程运行（$procNames）：真实部署时会立即中止。" -ForegroundColor Yellow
    } else {
        Write-Host "魔兽世界正在运行（$procNames）：请完全退出游戏后再部署（游戏退出时会覆盖存档与 AddOns.txt）。未做任何改动。" -ForegroundColor Yellow
        exit 1
    }
}
if ($pkgDirs.Count -eq 0) { throw "在 $addonBase 找不到任何 kkowoUI* 插件目录" }
if (-not (Test-Path -LiteralPath $AddOns)) { throw "找不到游戏 AddOns 目录：$AddOns" }

$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$backupRoot = if ($env:WOW_BACKUP_ROOT) { $env:WOW_BACKUP_ROOT } else { Join-Path $wowParent 'backups' }
$fullBk = Join-Path $backupRoot "deploy_$stamp"
$retireBk = Join-Path $backupRoot "retire_$stamp"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$pyCmd = Get-Command python -ErrorAction SilentlyContinue

function Ensure-Dir([string]$p) {
    if (-not $DryRun) { New-Item -ItemType Directory -Force -Path $p | Out-Null }
}

function Move-ToArchive([string]$srcPath, [string]$subRel, [string]$label = '归档') {
    if (-not (Test-Path -LiteralPath $srcPath)) { return $false }
    $it = Get-Item -LiteralPath $srcPath -Force
    if ($DryRun) {
        Write-Host "  [DryRun][$label] $srcPath -> $(Join-Path $retireBk $subRel)" -ForegroundColor DarkCyan
        return $true
    }
    if ($it.PSIsContainer -and $it.LinkType -in @('Junction', 'SymbolicLink')) {
        [System.IO.Directory]::Delete($it.FullName, $false)
        Write-Host "已解除目录链接（源未动）：$($it.Name)" -ForegroundColor Cyan
        return $true
    }
    $dest = Join-Path $retireBk $subRel
    Ensure-Dir (Split-Path -Parent $dest)
    if (Test-Path -LiteralPath $dest) {
        $dest = $dest + '_' + (Get-Date -Format 'HHmmssfff')
    }
    Move-Item -LiteralPath $srcPath -Destination $dest
    Write-Host "已$label：$subRel" -ForegroundColor Cyan
    return $true
}

function Copy-TreeRobocopy([string]$src, [string]$dst, [string[]]$excludeFiles = @(), [string[]]$excludeDirs = @()) {
    if ($DryRun) { return }
    Ensure-Dir $dst
    $rcArgs = @($src, $dst, '/E', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
    if ($excludeFiles.Count -gt 0) {
        $rcArgs += '/XF'
        $rcArgs += $excludeFiles
    }
    if ($excludeDirs.Count -gt 0) {
        $rcArgs += '/XD'
        foreach ($ed in $excludeDirs) {
            if ([System.IO.Path]::IsPathRooted($ed)) {
                $rcArgs += $ed
            } else {
                $rcArgs += (Join-Path $src ($ed -replace '/', '\'))
            }
        }
    }
    & robocopy @rcArgs | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "复制失败（robocopy 代码 $LASTEXITCODE）：$src -> $dst" }
}

function Extract-ZipTargets([string]$zipPath, [string]$destAddOns, [string[]]$targets) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $baseFull = [System.IO.Path]::GetFullPath($destAddOns).TrimEnd('\') + '\'
    $targetSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($t in $targets) { [void]$targetSet.Add($t) }

    $extracted = 0
    $foundTargets = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $zip = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        foreach ($entry in $zip.Entries) {
            $norm = ($entry.FullName -replace '\\', '/').TrimStart('/')
            if (-not $norm) { continue }
            $top = ($norm -split '/')[0]
            if (-not $targetSet.Contains($top)) { continue }
            [void]$foundTargets.Add($top)
            if ($norm.EndsWith('/')) { continue }
            $relWin = $norm -replace '/', '\'
            $targetPath = [System.IO.Path]::GetFullPath((Join-Path $destAddOns $relWin))
            if (-not $targetPath.StartsWith($baseFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw "压缩包含越界路径，已拒绝解压：$($entry.FullName)"
            }
            if (-not $DryRun) {
                $parentDir = Split-Path -Parent $targetPath
                if (-not (Test-Path -LiteralPath $parentDir)) {
                    New-Item -ItemType Directory -Force -Path $parentDir | Out-Null
                }
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $targetPath, $true)
            }
            $extracted++
        }
    } finally {
        $zip.Dispose()
    }
    foreach ($t in $targets) {
        if (-not $foundTargets.Contains($t)) {
            throw "压缩包 $zipPath 中未找到目标目录：$t"
        }
    }
    return $extracted
}

function Resolve-EntrySource([psobject]$entry) {
    switch ($entry.sourceRoot) {
        'pluginsPool'       { return (Join-Path $pluginsPool $entry.source) }
        'upstreamDownloads' { return (Join-Path $upstreamDownloads $entry.source) }
        'scalesLocal'         {
            if ($entry.source -eq '.' -or -not $entry.source) { return $scalesLocal }
            return (Join-Path $scalesLocal $entry.source)
        }
        'polestarGuidesLocal' { return (Join-Path $polestarGuidesLocal $entry.source) }
        'gameAddOns'          { return (Join-Path $AddOns $entry.source) }
        default             { throw "未知 sourceRoot：$($entry.sourceRoot)（项 $($entry.id)）" }
    }
}

if ($DryRun) {
    Write-Host '================ kkowoUI Stage 3 部署模拟清单（-DryRun，只读零写入） ================' -ForegroundColor Magenta
    Write-Host "游戏目录：$wowRoot" -ForegroundColor Cyan
    Write-Host "数据源清单：$ThirdPartyConfig" -ForegroundColor Cyan
    Write-Host "第三方源码池（只读）：$pluginsPool" -ForegroundColor Cyan
    Write-Host "缓存目录（只读）：$upstreamDownloads" -ForegroundColor Cyan
    Write-Host "全量备份目标（真实运行）：$fullBk" -ForegroundColor Cyan
    Write-Host "退役归档目标（真实运行）：$retireBk" -ForegroundColor Cyan
    Write-Host ''
}

# ---------- 0) 部署前全量备份（整个 AddOns + 整个 WTF -> backups\deploy_<时间戳>\） ----------
if (-not $SkipFullBackup) {
    $wtfDir = Join-Path $wowRoot 'WTF'
    if ($DryRun) {
        Write-Host "[DryRun][0/8] 全量备份 Interface\AddOns + WTF -> $fullBk" -ForegroundColor Cyan
    } else {
        Write-Host "[0/8] 正在执行部署前全量备份 -> $fullBk ..." -ForegroundColor Cyan
        Ensure-Dir $fullBk
        & robocopy $AddOns (Join-Path $fullBk 'Interface\AddOns') /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "全量备份 AddOns 失败（robocopy 代码 $LASTEXITCODE）" }
        if (Test-Path -LiteralPath $wtfDir) {
            & robocopy $wtfDir (Join-Path $fullBk 'WTF') /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
            if ($LASTEXITCODE -ge 8) { throw "全量备份 WTF 失败（robocopy 代码 $LASTEXITCODE）" }
        }
        Write-Host "部署前全量备份完成：$fullBk" -ForegroundColor Green
    }
}

# ---------- 1) 归档 19 个退役目录 + 历史淘汰目录（移入 backups\retire_<时间戳>\，绝不硬删除） ----------
Write-Host '[1/8] 退役目录归档检查...' -ForegroundColor Cyan
$retireDirs19 = @($manifest.retire.addonDirs)
$legacyRetireDirs = @($manifest.retire.legacyAddonDirs)
$allRetireDirs = @($retireDirs19 + $legacyRetireDirs | Select-Object -Unique)
$actualAddonDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
foreach ($d in (Get-ChildItem -LiteralPath $AddOns -Directory -Force -ErrorAction SilentlyContinue)) {
    [void]$actualAddonDirs.Add($d.Name)
}
$retiredFound = @()
foreach ($rname in $allRetireDirs) {
    # Windows NTFS 不区分大小写：按磁盘真实目录名精确区分大小写，避免历史旧名 KkowoUI 误命中现役 kkowoUI
    if (-not $actualAddonDirs.Contains([string]$rname)) { continue }
    $rp = Join-Path $AddOns $rname
    if (Move-ToArchive $rp ('AddOns\' + $rname) '退役归档') {
        $retiredFound += $rname
    }
}
Write-Host ("  退役清单 {0} 项（含现役 19 项退役目录），命中现存目录 {1} 个" -f $allRetireDirs.Count, $retiredFound.Count) -ForegroundColor Green

# ---------- 2) 原样同步 DaylightUI（14 包，只读 $DaylightSrc，源目录绝不修改） ----------
Write-Host '[2/8] 同步 DaylightUI 套件...' -ForegroundColor Cyan
$daylightDeployed = @()
if (Test-Path -LiteralPath (Join-Path $DaylightSrc 'DaylightUI.toc')) {
    $duiSubs = @(Get-ChildItem -LiteralPath $DaylightSrc -Directory | Where-Object {
        $_.Name -like 'DaylightUI_*' -and $_.Name -ne 'DaylightUI_Dev' -and (Test-Path -LiteralPath (Join-Path $_.FullName ($_.Name + '.toc')))
    } | Sort-Object Name)
    $duiNames = @('DaylightUI') + @($duiSubs | ForEach-Object { $_.Name })
    foreach ($dn in $duiNames) {
        $oldDui = Join-Path $AddOns $dn
        if (Test-Path -LiteralPath $oldDui) {
            [void](Move-ToArchive $oldDui ('Replaced\' + $dn) '替换前归档')
        }
    }
    $duiMainDst = Join-Path $AddOns 'DaylightUI'
    $xdList = @('.git', '.github', '.claude', 'docs', 'screenshots', 'tests', 'tools', 'DaylightUI_Dev') + @($duiSubs | ForEach-Object { $_.Name })
    Copy-TreeRobocopy $DaylightSrc $duiMainDst @() $xdList
    $daylightDeployed += 'DaylightUI'
    foreach ($sub in $duiSubs) {
        Copy-TreeRobocopy $sub.FullName (Join-Path $AddOns $sub.Name)
        $daylightDeployed += $sub.Name
    }
    Write-Host ("  DaylightUI 套件就绪：{0} 个包（源 {1} 未改动）" -f $daylightDeployed.Count, $DaylightSrc) -ForegroundColor Green
} else {
    Write-Host "  提示：未在 $DaylightSrc 找到 DaylightUI.toc，跳过 DaylightUI 同步。" -ForegroundColor Yellow
}

# ---------- 3) 部署 5 个 kkowoUI (DaylightUI Plugin) 套件 ----------
Write-Host '[3/8] 部署 kkowoUI 5 个子包...' -ForegroundColor Cyan
$currentKkowoNames = @($pkgDirs | ForEach-Object { $_.Name })
foreach ($pkg in $pkgDirs) {
    $src = $pkg.FullName
    $dst = Join-Path $AddOns $pkg.Name
    if (Test-Path -LiteralPath $dst) {
        [void](Move-ToArchive $dst ('Replaced\' + $pkg.Name) '替换前归档')
    }
    $nSrc = @(Get-ChildItem -LiteralPath $src -File -Recurse).Count
    if ($DryRun) {
        Write-Host "  [DryRun] 部署 $($pkg.Name) -> $dst（$nSrc 个文件）" -ForegroundColor DarkCyan
    } else {
        Copy-TreeRobocopy $src $dst
        $nDst = @(Get-ChildItem -LiteralPath $dst -File -Recurse).Count
        if ($nSrc -ne $nDst) { throw "复制校验失败（$($pkg.Name)）：源 $nSrc 个文件，目标 $nDst 个" }
        Write-Host "  已部署：$($pkg.Name)（$nDst 个文件）" -ForegroundColor Green
    }
}

# ---------- 4) 读取 Profiles/third_party.json 展开部署 9 组新第三方 + 3 项缓存升级/补装 + Scales-kkowo ----------
Write-Host '[4/8] 按 Profiles/third_party.json 部署第三方插件与缓存升级...' -ForegroundColor Cyan
$enabledThirdPartyTargets = New-Object System.Collections.Generic.List[string]
foreach ($entry in $manifest.addons) {
    if (-not $entry.enabled) { continue }
    foreach ($t in $entry.targets) { $enabledThirdPartyTargets.Add([string]$t) }

    $layout = [string]$entry.layout
    $srcPath = Resolve-EntrySource $entry
    $exFiles = if ($entry.excludeFiles) { @($entry.excludeFiles) } else { @() }
    $exDirs = if ($entry.excludeRelDirs) { @($entry.excludeRelDirs) } else { @() }

    if ($layout -eq 'retained') {
        $present = @()
        $missing = @()
        foreach ($t in $entry.targets) {
            $tp = Join-Path $AddOns $t
            if (Test-Path -LiteralPath $tp) {
                $present += $t
            } elseif ($entry.fallbackGameDir -and (Test-Path -LiteralPath (Join-Path $AddOns $entry.fallbackGameDir))) {
                $present += "$t(现役 $($entry.fallbackGameDir) 待还原)"
            } else {
                $missing += $t
            }
        }
        Write-Host ("  [保留生态] {0}: 存在=[{1}]{2}" -f $entry.id, ($present -join ', '), $(if ($missing.Count -gt 0) { " 缺失=[$($missing -join ', ')]" } else { '' })) -ForegroundColor Gray
        continue
    }

    if (-not (Test-Path -LiteralPath $srcPath)) {
        throw "找不到插件源路径（$($entry.id) / layout=$layout）：$srcPath"
    }

    if ($layout -eq 'flat') {
        $targetName = [string]$entry.targets[0]
        $dst = Join-Path $AddOns $targetName
        if ($entry.preserveFiles) {
            foreach ($pf in $entry.preserveFiles) {
                if (-not (Test-Path -LiteralPath (Join-Path $srcPath $pf))) {
                    throw "$($entry.id) 缺少必须保留的文件：$pf"
                }
            }
        }
        if (Test-Path -LiteralPath $dst) {
            [void](Move-ToArchive $dst ('Replaced\' + $targetName) '替换前归档')
        }
        if ($DryRun) {
            $presNote = if ($entry.preserveFiles -and $entry.preserveFiles.Count -gt 0) { "（保留 $($entry.preserveFiles -join ',')）" } else { '' }
            Write-Host "  [DryRun][flat] $($entry.id) -> $targetName <= $srcPath$presNote" -ForegroundColor DarkCyan
        } else {
            Copy-TreeRobocopy $srcPath $dst $exFiles $exDirs
            Write-Host "  [flat] 已部署：$($entry.id) -> $targetName" -ForegroundColor Green
        }
    } elseif ($layout -eq 'unwrap') {
        $targetName = [string]$entry.targets[0]
        $innerSrc = Join-Path $srcPath $targetName
        if (-not (Test-Path -LiteralPath $innerSrc)) {
            throw "unwrap 目录不存在（$($entry.id)）：$innerSrc"
        }
        $dst = Join-Path $AddOns $targetName
        if (Test-Path -LiteralPath $dst) {
            [void](Move-ToArchive $dst ('Replaced\' + $targetName) '替换前归档')
        }
        if ($DryRun) {
            Write-Host "  [DryRun][unwrap] $($entry.id) -> $targetName <= $innerSrc" -ForegroundColor DarkCyan
        } else {
            Copy-TreeRobocopy $innerSrc $dst $exFiles $exDirs
            Write-Host "  [unwrap] 已部署：$($entry.id) -> $targetName" -ForegroundColor Green
        }
    } elseif ($layout -eq 'expand') {
        foreach ($t in $entry.targets) {
            $innerSrc = Join-Path $srcPath $t
            if (-not (Test-Path -LiteralPath $innerSrc)) {
                throw "expand 子目录不存在（$($entry.id)）：$innerSrc"
            }
            $dst = Join-Path $AddOns $t
            if (Test-Path -LiteralPath $dst) {
                [void](Move-ToArchive $dst ('Replaced\' + $t) '替换前归档')
            }
            if ($DryRun) {
                Write-Host "  [DryRun][expand] $($entry.id) -> $t <= $innerSrc" -ForegroundColor DarkCyan
            } else {
                Copy-TreeRobocopy $innerSrc $dst $exFiles $exDirs
                Write-Host "  [expand] 已部署：$($entry.id) -> $t" -ForegroundColor Green
            }
        }
    } elseif ($layout -eq 'zip') {
        $tList = @($entry.targets | ForEach-Object { [string]$_ })
        foreach ($t in $tList) {
            $dst = Join-Path $AddOns $t
            if (Test-Path -LiteralPath $dst) {
                [void](Move-ToArchive $dst ('Replaced\' + $t) '替换前归档')
            }
        }
        $cnt = Extract-ZipTargets $srcPath $AddOns $tList
        if ($DryRun) {
            Write-Host ("  [DryRun][zip] {0} -> [{1}] <= {2}（校验 {3} 个文件）" -f $entry.id, ($tList -join ', '), $srcPath, $cnt) -ForegroundColor DarkCyan
        } else {
            Write-Host ("  [zip] 已解压部署：{0} -> [{1}]（{2} 个文件）" -f $entry.id, ($tList -join ', '), $cnt) -ForegroundColor Green
        }
    } else {
        throw "不支持的布局类型：$layout（项 $($entry.id)）"
    }
}

# ---------- 5) 还原 OpenMap-kkowo -> OpenMap + 自动执行部署副本补丁 ----------
Write-Host '[5/8] OpenMap 标准名还原与部署副本补丁...' -ForegroundColor Cyan
if (-not $pyCmd) {
    throw '找不到 python 命令，无法执行 OpenMap 还原与 plugin_zhcn_patch / openmap_perf_optimize 补丁'
}
$env:WOW_FOREVER_DIR = $wowRoot
$env:WOW_BACKUP_ROOT = $backupRoot

$restoreScript = Join-Path $root 'Patches\openmap_restore_name.py'
if (Test-Path -LiteralPath $restoreScript) {
    if ($DryRun) {
        & $pyCmd.Source -I $restoreScript --dry-run --wow-root $wowRoot
    } else {
        & $pyCmd.Source -I $restoreScript --apply --wow-root $wowRoot --backup-dir (Join-Path $retireBk 'OpenMap_restore')
        if ($LASTEXITCODE -ne 0) { throw "OpenMap 还原失败（退出码 $LASTEXITCODE）" }
    }
}

foreach ($patchName in @('openmap_perf_optimize.py', 'plugin_zhcn_patch.py', 'halo_auction_tooltip.py', 'bigwigs_classic_forever_toc.py', 'polestar_nav_optimize.py')) {
    $sp = Join-Path $root ('Patches\' + $patchName)
    if (-not (Test-Path -LiteralPath $sp)) {
        throw "缺少补丁脚本：$sp"
    }
    if ($DryRun) {
        Write-Host "  [DryRun] 模拟检查补丁：$patchName（真实部署时在部署副本执行 --apply）" -ForegroundColor DarkCyan
        & $pyCmd.Source -I $sp --check --addons-dir $AddOns
    } else {
        & $pyCmd.Source -I $sp --apply --addons-dir $AddOns
        if ($LASTEXITCODE -ne 0) { throw "补丁 $patchName 执行失败（退出码 $LASTEXITCODE）" }
    }
}

# ---------- 6) 同步 3D 头顶团队标记图集 ----------
Write-Host '[6/8] 检查 3D 头顶团队标记图集...' -ForegroundColor Cyan
$raidAtlasSrc = Join-Path $addonBase 'kkowoUI_Media\Media\MarkBar\UI-RaidTargetingIcons.blp'
if (Test-Path -LiteralPath $raidAtlasSrc) {
    $tfDir = Join-Path (Split-Path -Parent $AddOns) 'TargetingFrame'
    $raidAtlasDst = Join-Path $tfDir 'UI-RaidTargetingIcons.blp'
    $needCopy = -not (Test-Path -LiteralPath $raidAtlasDst)
    if (-not $needCopy) {
        $needCopy = ((Get-FileHash -LiteralPath $raidAtlasSrc -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $raidAtlasDst -Algorithm SHA256).Hash)
    }
    if ($needCopy) {
        if ($DryRun) {
            Write-Host "  [DryRun] 同步 3D 团队标记图集 -> $raidAtlasDst" -ForegroundColor DarkCyan
        } else {
            if (Test-Path -LiteralPath $raidAtlasDst) {
                [void](Move-ToArchive $raidAtlasDst 'TargetingFrame\UI-RaidTargetingIcons.blp' '旧图集归档')
            }
            Ensure-Dir $tfDir
            Copy-Item -LiteralPath $raidAtlasSrc -Destination $raidAtlasDst
            Write-Host "  已同步 3D 团队标记图集：$raidAtlasDst" -ForegroundColor Green
        }
    } else {
        Write-Host '  3D 团队标记图集已是最新。' -ForegroundColor Gray
    }
}

# ---------- 7) 归档退役/孤儿 SavedVariables（移入 backups\retire_<时间戳>\WTF\） ----------
Write-Host '[7/8] 归档退役与孤儿 SavedVariables...' -ForegroundColor Cyan
$wtfAccount = Join-Path $wowRoot 'WTF\Account'
$svPatterns = @($manifest.retire.savedVariablePatterns)
$svMovedCount = 0
if (Test-Path -LiteralPath $wtfAccount) {
    $accRoot = (Get-Item -LiteralPath $wtfAccount -Force).FullName.TrimEnd('\')
    $svFiles = @(Get-ChildItem -LiteralPath $accRoot -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Directory.Name -eq 'SavedVariables' })
    foreach ($sf in $svFiles) {
        $matched = $false
        foreach ($pat in $svPatterns) {
            if ($sf.Name -match $pat) { $matched = $true; break }
        }
        if ($matched) {
            $rel = $sf.FullName.Substring($accRoot.Length).TrimStart('\')
            if (Move-ToArchive $sf.FullName ('WTF\' + $rel) '退役存档归档') {
                $svMovedCount++
            }
        }
    }
    Write-Host "  命中退役/孤儿存档 $svMovedCount 份（已保留 Polestar / KkowoGuides / Scales-kkowo / OpenMap）" -ForegroundColor Green

    # ---------- 8) 同步更新各角色 AddOns.txt ----------
    Write-Host '[8/8] 同步各角色 AddOns.txt（清理僵尸/退役项，启用全部现役与新增插件）...' -ForegroundColor Cyan
    $enablePkgs = @($daylightDeployed + $currentKkowoNames + $enabledThirdPartyTargets.ToArray() | Select-Object -Unique)
    $removeSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($rn in ($allRetireDirs + @($manifest.retire.addonsTxtZombies))) {
        if ($rn) { [void]$removeSet.Add([string]$rn) }
    }
    # 明确确保启用列表内的插件绝不被僵尸集误删
    foreach ($ep in $enablePkgs) { [void]$removeSet.Remove([string]$ep) }

    $txts = @(Get-ChildItem -LiteralPath $accRoot -Recurse -File -Filter 'AddOns.txt' -Force -ErrorAction SilentlyContinue)
    foreach ($t in $txts) {
        $raw = [System.IO.File]::ReadAllText($t.FullName, [System.Text.Encoding]::UTF8)
        $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
        $rel = $t.FullName.Substring($accRoot.Length).TrimStart('\')

        $out = New-Object System.Collections.Generic.List[string]
        $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $removedCnt = 0
        $addedCnt = 0
        foreach ($ln in ($raw -split "`r?`n")) {
            if ($ln -match '^([^:]+):(.*)$') {
                $adName = $Matches[1].Trim()
                $adState = $Matches[2].Trim()
                if ($adName -ieq 'OpenMap-kkowo') {
                    if ($seen.Add('OpenMap')) { $out.Add('OpenMap: enabled') }
                    $removedCnt++
                    continue
                }
                if ($removeSet.Contains($adName)) {
                    $removedCnt++
                    continue
                }
                if ($adName -ieq 'OpenMap' -or $adName -ieq 'Polestar' -or $adName -ilike 'Polestar_*' -or $adName -ieq 'KkowoGuides' -or $adName -ieq 'MeiGuides' -or $adName -ieq 'LittleWigs' -or $adName -ieq 'LittleWigs_Forever') {
                    if ($seen.Add($adName)) { $out.Add($adName + ': enabled') }
                    continue
                }
                if ($seen.Add($adName)) { $out.Add($adName + ': ' + $adState) }
            } elseif (-not [string]::IsNullOrWhiteSpace($ln)) {
                $out.Add($ln)
            }
        }
        foreach ($ep in $enablePkgs) {
            if ($seen.Add($ep)) {
                $out.Add($ep + ': enabled')
                $addedCnt++
            }
        }

        if ($DryRun) {
            Write-Host "  [DryRun] AddOns.txt ($rel)：移除退役/僵尸 $removedCnt 条，新增启用 $addedCnt 条，最终 $($out.Count) 条" -ForegroundColor DarkCyan
        } else {
            $bakPath = Join-Path $retireBk ('WTF\' + $rel)
            Ensure-Dir (Split-Path -Parent $bakPath)
            Copy-Item -LiteralPath $t.FullName -Destination $bakPath
            [System.IO.File]::WriteAllText($t.FullName, (($out -join $nl) + $nl), $utf8NoBom)
            Write-Host "  已更新启用列表：$rel（移除 $removedCnt 条，新增 $addedCnt 条）" -ForegroundColor Green
        }
    }
}

Write-Host ''
if ($DryRun) {
    Write-Host '================ Dry-Run 模拟完成（零文件被修改） ================' -ForegroundColor Magenta
} else {
    if (-not $SkipFullBackup) { Write-Host "部署前全量备份位置：$fullBk" -ForegroundColor Cyan }
    if (Test-Path -LiteralPath $retireBk) { Write-Host "退役与归档备份位置：$retireBk" -ForegroundColor Cyan }
    Write-Host '部署完成。进游戏输入 /kk status 与 /dui 检查状态，并按方案 §7 核对一次性开关。' -ForegroundColor Green
}
