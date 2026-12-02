# kkowoUI 部署脚本（DaylightUI Plugin 版 — 必须先完全退出魔兽世界）
# 用法：powershell -ExecutionPolicy Bypass -File Tools\deploy.ps1
#
# 安全铁律：
#   1. 游戏运行中（Wow* 进程存在）直接拒绝执行，绝不强杀或绕过。
#   2. 严禁删除任何文件：所有旧插件、旧存档（含 .lua 与 .lua.bak）、旧图集一律移入 backups\。
#   3. 部署前强制全量备份：把整个 _forever_\Interface\AddOns 与整个 _forever_\WTF
#      完整复制到 D:\code\wow\backups\测试前全量_<时间戳>\（可用 WOW_BACKUP_ROOT 覆写）。
param(
    [string]$AddOns = '',
    [string]$DaylightSrc = '',
    [switch]$SkipFullBackup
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
if (-not $DaylightSrc) {
    $DaylightSrc = if ($env:DAYLIGHTUI_DIR) { $env:DAYLIGHTUI_DIR } else { Join-Path $wowParent 'DaylightUI-PR' }
}

$addonBase = Join-Path $root 'Addon'
$pkgDirs = @(Get-ChildItem -LiteralPath $addonBase -Directory | Where-Object {
    $_.Name -like 'kkowoUI*' -and (Test-Path -LiteralPath (Join-Path $_.FullName ($_.Name + '.toc')))
} | Sort-Object Name)

if (Get-Process -Name 'Wow*' -ErrorAction SilentlyContinue) {
    Write-Host '魔兽世界正在运行：请完全退出游戏后再部署（游戏退出时会覆盖存档与 AddOns.txt）。未做任何改动。' -ForegroundColor Yellow
    exit 1
}
if ($pkgDirs.Count -eq 0) { throw "在 $addonBase 找不到任何 kkowoUI* 插件目录" }
if (-not (Test-Path -LiteralPath $AddOns)) { throw "找不到游戏 AddOns 目录：$AddOns" }

$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$backupRoot = if ($env:WOW_BACKUP_ROOT) { $env:WOW_BACKUP_ROOT } else { Join-Path $wowParent 'backups' }
$fullBk = Join-Path $backupRoot "测试前全量_$stamp"
$bk = Join-Path $backupRoot "迁移归档_$stamp"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Ensure-Dir([string]$p) { New-Item -ItemType Directory -Force -Path $p | Out-Null }

function Move-ToBackup([string]$srcPath, [string]$subRel) {
    if (-not (Test-Path -LiteralPath $srcPath)) { return }
    $it = Get-Item -LiteralPath $srcPath -Force
    if ($it.PSIsContainer -and $it.LinkType -in @('Junction', 'SymbolicLink')) {
        [System.IO.Directory]::Delete($it.FullName, $false)
        Write-Host "已解除目录链接（源未动）：$($it.Name)" -ForegroundColor Cyan
        return
    }
    $dest = Join-Path $bk $subRel
    Ensure-Dir (Split-Path -Parent $dest)
    Move-Item -LiteralPath $srcPath -Destination $dest
    Write-Host "已归档移入备份：$subRel" -ForegroundColor Cyan
}

# ---------- 0) 测试前全量备份（整个 AddOns + 整个 WTF） ----------
if (-not $SkipFullBackup) {
    Write-Host "正在执行测试前全量备份 -> $fullBk ..." -ForegroundColor Cyan
    $wtfDir = Join-Path $wowRoot 'WTF'
    Ensure-Dir $fullBk
    & robocopy $AddOns (Join-Path $fullBk 'Interface\AddOns') /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "全量备份 AddOns 失败（robocopy 代码 $LASTEXITCODE）" }
    if (Test-Path -LiteralPath $wtfDir) {
        & robocopy $wtfDir (Join-Path $fullBk 'WTF') /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "全量备份 WTF 失败（robocopy 代码 $LASTEXITCODE）" }
    }
    Write-Host "测试前全量备份完成：$fullBk" -ForegroundColor Green
}

# ---------- 1) 归档已淘汰旧插件与旧版 kkowoUI 目录（永不删除） ----------
$retireAddons = @(
    # 旧底层 EllesmereUI 全系列（17 包）
    'EllesmereUI', 'EllesmereUIActionBars', 'EllesmereUIBags', 'EllesmereUIBlizzardSkin',
    'EllesmereUIChat', 'EllesmereUICooldownManager', 'EllesmereUIDamageMeters',
    'EllesmereUIForeverEssentials', 'EllesmereUILocales', 'EllesmereUIMinimap',
    'EllesmereUINameplates', 'EllesmereUIOptions', 'EllesmereUIQoL',
    'EllesmereUIQuestTracker', 'EllesmereUIRaidFrames', 'EllesmereUIResourceBars',
    'EllesmereUIUnitFrames',
    # 拆解退役的旧 kkowoUI 子包与历史旧名
    'kkowoUI_CoreHUD', 'kkowoUI_Options', 'kkowoUI_QoL', 'kkowoUI_Tooltip',
    'KkowoUI', 'ForeverUI',
    # 按《决策补充》停用归档的重叠插件
    'SpellActivationOverlay', 'Auctionator', '163UI_Info'
)
$currentKkowoNames = @($pkgDirs | ForEach-Object { $_.Name })
$toArchive = @($retireAddons + $currentKkowoNames | Select-Object -Unique)
foreach ($name in $toArchive) {
    $p = Join-Path $AddOns $name
    if (Test-Path -LiteralPath $p) {
        Move-ToBackup $p ('AddOns\' + $name)
    }
}

# ---------- 2) 原样同步 DaylightUI（14 包，仅读取本地 DaylightUI-PR / $DaylightSrc，绝不修改源） ----------
$daylightDeployed = @()
if (Test-Path -LiteralPath (Join-Path $DaylightSrc 'DaylightUI.toc')) {
    $duiSubs = @(Get-ChildItem -LiteralPath $DaylightSrc -Directory | Where-Object {
        $_.Name -like 'DaylightUI_*' -and $_.Name -ne 'DaylightUI_Dev' -and (Test-Path -LiteralPath (Join-Path $_.FullName ($_.Name + '.toc')))
    } | Sort-Object Name)

    # 先归档游戏里已有的旧 DaylightUI 目录
    foreach ($dn in (@('DaylightUI') + @($duiSubs | ForEach-Object { $_.Name }))) {
        $oldDui = Join-Path $AddOns $dn
        if (Test-Path -LiteralPath $oldDui) {
            Move-ToBackup $oldDui ('AddOns\' + $dn)
        }
    }

    # 主包 DaylightUI（排除子插件目录与 .pkgmeta 忽略的非发布目录）
    $duiMainDst = Join-Path $AddOns 'DaylightUI'
    $xdList = @('.git', '.github', '.claude', 'docs', 'screenshots', 'tests', 'tools', 'DaylightUI_Dev') + @($duiSubs | ForEach-Object { $_.Name })
    $xdFull = @($xdList | ForEach-Object { Join-Path $DaylightSrc $_ })
    $rcMain = @($DaylightSrc, $duiMainDst, '/E', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/XD') + $xdFull
    & robocopy @rcMain | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "复制 DaylightUI 主包失败（robocopy 代码 $LASTEXITCODE）" }
    $daylightDeployed += 'DaylightUI'

    # 13 个 DaylightUI_* 子插件原样复制
    foreach ($sub in $duiSubs) {
        $subDst = Join-Path $AddOns $sub.Name
        & robocopy $sub.FullName $subDst /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "复制 $($sub.Name) 失败（robocopy 代码 $LASTEXITCODE）" }
        $daylightDeployed += $sub.Name
    }
    Write-Host "已原样同步 DaylightUI 套件（$($daylightDeployed.Count) 个包，源未改动）" -ForegroundColor Green
} else {
    Write-Host "提示：未在 $DaylightSrc 找到 DaylightUI.toc，跳过 DaylightUI 同步（请确认游戏目录已装 DaylightUI）。" -ForegroundColor Yellow
}

# ---------- 3) 复制 5 个 kkowoUI (DaylightUI Plugin) 套件 ----------
foreach ($pkg in $pkgDirs) {
    $src = $pkg.FullName
    $dst = Join-Path $AddOns $pkg.Name
    & robocopy $src $dst /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "复制失败（robocopy 代码 $LASTEXITCODE）：$src -> $dst" }
    $nSrc = @(Get-ChildItem -LiteralPath $src -File -Recurse).Count
    $nDst = @(Get-ChildItem -LiteralPath $dst -File -Recurse).Count
    if ($nSrc -ne $nDst) { throw "复制校验失败（$($pkg.Name)）：源 $nSrc 个文件，目标 $nDst 个" }
    Write-Host "已部署：$($pkg.Name) -> $dst（$nDst 个文件）" -ForegroundColor Green
}

# ---------- 4) 配套外置插件同步（Scales-kkowo / ForeverFishing-kkowo / OpenMap-kkowo） ----------
$scalesSrc = Join-Path $wowParent 'Scales-kkowo'
$otherRoot = Join-Path $wowParent 'other-plugins'
$ffSrc = Join-Path $otherRoot 'ForeverFishing-0.9.264\ForeverFishing'
if (Test-Path -LiteralPath $otherRoot) {
    $ffCand = @(Get-ChildItem -LiteralPath $otherRoot -Directory -Filter 'ForeverFishing-*' | Sort-Object Name -Descending | Select-Object -First 1)
    if ($ffCand.Count -gt 0 -and (Test-Path -LiteralPath (Join-Path $ffCand[0].FullName 'ForeverFishing'))) {
        $ffSrc = Join-Path $ffCand[0].FullName 'ForeverFishing'
    }
}
$companionMap = @(
    @{
        Name = 'Scales-kkowo'; LegacyName = 'Scales'; Src = $scalesSrc;
        ExcludeFiles = @();
        ExcludeDirs = @('.git', '.github')
    },
    @{ Name = 'ForeverFishing-kkowo'; LegacyName = 'ForeverFishing'; Src = $ffSrc; ExcludeFiles = @(); ExcludeDirs = @() },
    @{
        Name = 'OpenMap-kkowo'; LegacyName = 'OpenMap'; Src = (Join-Path $otherRoot 'OpenMap\OpenMap');
        ExcludeFiles = @('OpenMap_Mainline.toc');
        ExcludeDirs = @('Data\Retail', 'Media\Textures\Retail', 'Media\Textures\Forever\MapZones\deDE', 'Media\Textures\Forever\MapZones\ptBR', 'Media\Textures\Forever\MapZones\ruRU')
    }
)
$syncedCompanions = @()
foreach ($cm in $companionMap) {
    if (-not (Test-Path -LiteralPath $cm.Src)) { continue }
    $dst = Join-Path $AddOns $cm.Name
    foreach ($oldCompName in @($cm.LegacyName, $cm.Name)) {
        if (-not $oldCompName) { continue }
        $oldPath = Join-Path $AddOns $oldCompName
        if (Test-Path -LiteralPath $oldPath) { Move-ToBackup $oldPath ('AddOns\' + $oldCompName) }
    }
    $rcArgs = @($cm.Src, $dst, '/E', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
    if ($cm.ExcludeFiles.Count -gt 0) { $rcArgs += '/XF'; $rcArgs += $cm.ExcludeFiles }
    if ($cm.ExcludeDirs.Count -gt 0) {
        $rcArgs += '/XD'
        foreach ($ed in $cm.ExcludeDirs) { $rcArgs += (Join-Path $cm.Src $ed) }
    }
    & robocopy @rcArgs | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "配套插件复制失败（robocopy 代码 $LASTEXITCODE）：$($cm.Src) -> $dst" }
    Write-Host "已同步配套插件：$($cm.Name)" -ForegroundColor Green
    $syncedCompanions += $cm.Name
}
$pyCmd = Get-Command python -ErrorAction SilentlyContinue
if ($pyCmd -and $syncedCompanions.Count -gt 0) {
    $env:WOW_FOREVER_DIR = $wowRoot
    $env:WOW_BACKUP_ROOT = $backupRoot
    foreach ($pscr in @('foreverfishing_kkowo_rename.py', 'openmap_kkowo_rename.py', 'openmap_perf_optimize.py')) {
        $sp = Join-Path $root ('Patches\' + $pscr)
        if (Test-Path -LiteralPath $sp) {
            & $pyCmd.Source -I $sp --apply
        }
    }
}

# ---------- 5) 同步 3D 头顶团队标记图集 ----------
$raidAtlasSrc = Join-Path $addonBase 'kkowoUI_Media\Media\MarkBar\UI-RaidTargetingIcons.blp'
if (Test-Path -LiteralPath $raidAtlasSrc) {
    $tfDir = Join-Path (Split-Path -Parent $AddOns) 'TargetingFrame'
    $raidAtlasDst = Join-Path $tfDir 'UI-RaidTargetingIcons.blp'
    $needCopy = -not (Test-Path -LiteralPath $raidAtlasDst)
    if (-not $needCopy) {
        $needCopy = ((Get-FileHash -LiteralPath $raidAtlasSrc -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $raidAtlasDst -Algorithm SHA256).Hash)
    }
    if ($needCopy) {
        if (Test-Path -LiteralPath $raidAtlasDst) { Move-ToBackup $raidAtlasDst 'TargetingFrame\UI-RaidTargetingIcons.blp' }
        Ensure-Dir $tfDir
        Copy-Item -LiteralPath $raidAtlasSrc -Destination $raidAtlasDst
        Write-Host "已同步 3D 团队标记图集：$raidAtlasDst" -ForegroundColor Green
    }
}

# ---------- 6) 归档旧 SavedVariables（.lua 与 .lua.bak 一律移入 backups，绝不删除）与更新 AddOns.txt ----------
$wtfAccount = Join-Path $wowRoot 'WTF\Account'
if (Test-Path -LiteralPath $wtfAccount) {
    $accRoot = (Get-Item -LiteralPath $wtfAccount -Force).FullName.TrimEnd('\')
    $retireSvPattern = '^(EllesmereUI.*|kkowoUI_Tooltip|PrettyTooltip|SpellActivationOverlay|Auctionator|EUI_Haalandtool|GlowingBars|QuestieTrace|RXPGuides|VamoosesSlipstream.*|WaypointUI)\.lua(\.bak)?$'
    $svToMove = @(Get-ChildItem -LiteralPath $accRoot -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Directory.Name -eq 'SavedVariables' -and $_.Name -match $retireSvPattern })
    foreach ($sf in $svToMove) {
        $rel = $sf.FullName.Substring($accRoot.Length).TrimStart('\')
        Move-ToBackup $sf.FullName ('WTF\' + $rel)
    }

    $enablePkgs = @($daylightDeployed + $currentKkowoNames + $syncedCompanions | Select-Object -Unique)
    $retireSet = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($rn in $retireAddons) { [void]$retireSet.Add($rn) }

    $txts = @(Get-ChildItem -LiteralPath $accRoot -Recurse -File -Filter 'AddOns.txt' -Force -ErrorAction SilentlyContinue)
    foreach ($t in $txts) {
        $raw = [System.IO.File]::ReadAllText($t.FullName, [System.Text.Encoding]::UTF8)
        $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
        $rel = $t.FullName.Substring($accRoot.Length).TrimStart('\')
        $bakPath = Join-Path $bk ('WTF\' + $rel)
        Ensure-Dir (Split-Path -Parent $bakPath)
        Copy-Item -LiteralPath $t.FullName -Destination $bakPath

        $out = New-Object System.Collections.Generic.List[string]
        $seen = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($ln in ($raw -split "`r?`n")) {
            if ($ln -match '^([^:]+):(.*)$') {
                $adName = $Matches[1].Trim()
                if ($retireSet.Contains($adName)) { continue }
                if ($seen.Add($adName)) { $out.Add($ln) }
            } elseif (-not [string]::IsNullOrWhiteSpace($ln)) {
                $out.Add($ln)
            }
        }
        foreach ($ep in $enablePkgs) {
            if ($seen.Add($ep)) { $out.Add($ep + ': enabled') }
        }
        [System.IO.File]::WriteAllText($t.FullName, ($out -join $nl), $utf8NoBom)
        Write-Host "已更新启用列表：$rel" -ForegroundColor Green
    }
}

Write-Host ''
if (-not $SkipFullBackup) { Write-Host "测试前全量备份位置：$fullBk" -ForegroundColor Cyan }
if (Test-Path -LiteralPath $bk) { Write-Host "迁移归档备份位置：$bk" -ForegroundColor Cyan }
Write-Host '部署完成。进游戏输入 /kk status 与 /dui 检查状态。' -ForegroundColor Green
