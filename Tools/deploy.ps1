# kkowoUI 部署脚本（必须先完全退出魔兽世界）
# 把仓库里的 Addon\kkowoUI 复制成游戏 AddOns 里的真实文件夹（不使用目录链接）。
# 用法：powershell -ExecutionPolicy Bypass -File Tools\deploy.ps1
#
# 绝不删除任何文件：
#   - 游戏 AddOns 里已有的 kkowoUI / KkowoUI / ForeverUI 文件夹整夹移进备份
#     （备份目录：仓库同级 backups\kkowoUI部署前_<时间>，可用环境变量 WOW_BACKUP_ROOT 改位置）
#   - 旧的目录链接只移除「链接本身」：先确认它是链接，再非递归移除，链接指向的仓库文件不受影响
#   - 改名迁移：存档 ForeverUI.lua / KkowoUI.lua(.bak) → kkowoUI.lua(.bak)，存档变量名改成 kkowoUIDB / kkowoUICharDB；
#     原文件移进备份后再写新文件。各角色 AddOns.txt 先备份，再把旧名那一行改成 kkowoUI。
param(
    [string]$AddOns = ''
)

$ErrorActionPreference = 'Stop'
if (-not $AddOns) {
    $wowRoot = if ($env:WOW_FOREVER_DIR) { $env:WOW_FOREVER_DIR } else { 'E:\Program Files\World of Warcraft\_forever_' }
    $AddOns = Join-Path $wowRoot 'Interface\AddOns'
}
$root = Split-Path -Parent $PSScriptRoot
$addonBase = Join-Path $root 'Addon'
$name = 'kkowoUI'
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
$backupRoot = if ($env:WOW_BACKUP_ROOT) { $env:WOW_BACKUP_ROOT } else { Join-Path (Split-Path -Parent $root) 'backups' }
$bk = Join-Path $backupRoot "kkowoUI部署前_$stamp"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Ensure-Dir([string]$p) { New-Item -ItemType Directory -Force -Path $p | Out-Null }

function Test-LuaSvBalanced([string]$text) {
    if ([string]::IsNullOrWhiteSpace($text)) { return $false }
    $depth = 0
    $inStr = $false
    $esc = $false
    for ($i = 0; $i -lt $text.Length; $i++) {
        $ch = $text[$i]
        if ($inStr) {
            if ($esc) { $esc = $false; continue }
            if ($ch -eq '\') { $esc = $true; continue }
            if ($ch -eq '"') { $inStr = $false }
            continue
        }
        if ($ch -eq '"') { $inStr = $true; continue }
        if ($ch -eq '{') { $depth++ }
        elseif ($ch -eq '}') {
            $depth--
            if ($depth -lt 0) { return $false }
        }
    }
    return (-not $inStr) -and ($depth -eq 0)
}

# ---------- 1) 旧插件文件夹 / 目录链接 ----------
$oldNames = @('KkowoUI', 'ForeverUI') + ($pkgDirs | ForEach-Object { $_.Name })
$old = @(Get-ChildItem -LiteralPath $AddOns -Directory -Force | Where-Object { $oldNames -contains $_.Name })
foreach ($it in $old) {
    if ($it.LinkType -in @('Junction', 'SymbolicLink')) {
        $target = ($it.Target -join ', ')
        [System.IO.Directory]::Delete($it.FullName, $false)   # 非递归：只移除链接本身
        Write-Host "已移除目录链接：$($it.FullName) -> $target（链接指向的文件未动）" -ForegroundColor Cyan
    } else {
        Ensure-Dir (Join-Path $bk 'AddOns')
        $dest = Join-Path $bk ('AddOns\' + $it.Name)
        Move-Item -LiteralPath $it.FullName -Destination $dest
        Write-Host "已把旧文件夹移进备份：$($it.Name) -> $dest" -ForegroundColor Cyan
    }
}

# ---------- 2) 复制所有 kkowoUI* 套件为真实文件夹 ----------
foreach ($pkg in $pkgDirs) {
    $src = $pkg.FullName
    $dst = Join-Path $AddOns $pkg.Name
    & robocopy $src $dst /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "复制失败（robocopy 代码 $LASTEXITCODE）：$src -> $dst" }
    $nSrc = @(Get-ChildItem -LiteralPath $src -File -Recurse).Count
    $nDst = @(Get-ChildItem -LiteralPath $dst -File -Recurse).Count
    if ($nSrc -ne $nDst) { throw "复制校验失败（$($pkg.Name)）：源 $nSrc 个文件，目标 $nDst 个" }
    Write-Host "已复制到：$dst（$nDst 个文件）" -ForegroundColor Green
}

# ---------- 2b) 配套外置插件同步（ForeverFishing -> ForeverFishing-kkowo、OpenMap -> OpenMap-kkowo）与过期 163UI_Info 归档 ----------
$otherRoot = Join-Path (Split-Path -Parent $root) 'other-plugins'
$ffSrc = Join-Path $otherRoot 'ForeverFishing-0.9.264\ForeverFishing'
if (Test-Path -LiteralPath $otherRoot) {
    $ffCand = @(Get-ChildItem -LiteralPath $otherRoot -Directory -Filter 'ForeverFishing-*' | Sort-Object Name -Descending | Select-Object -First 1)
    if ($ffCand.Count -gt 0 -and (Test-Path -LiteralPath (Join-Path $ffCand[0].FullName 'ForeverFishing'))) {
        $ffSrc = Join-Path $ffCand[0].FullName 'ForeverFishing'
    }
}
$companionMap = @(
    @{
        Name = 'ForeverFishing-kkowo'
        LegacyName = 'ForeverFishing'
        Src = $ffSrc
        ExcludeFiles = @()
        ExcludeDirs = @()
    },
    @{
        Name = 'OpenMap-kkowo'
        LegacyName = 'OpenMap'
        Src = (Join-Path $otherRoot 'OpenMap\OpenMap')
        # OpenMap 源码仓同时含 Forever (16001) 与 Retail (120105)：
        # WoW _forever_ 基于 Mainline 12.x 引擎，若目录内同时存在 OpenMap_Mainline.toc 会优先读取它导致「不兼容」并误载正式服数据。
        # 按上游 tools/package/build.py --client=forever 排除正式服 .toc、Retail 目录及非 zhCN MapZones（省 ~224MB）。
        ExcludeFiles = @('OpenMap_Mainline.toc')
        ExcludeDirs  = @(
            'Data\Retail',
            'Media\Textures\Retail',
            'Media\Textures\Forever\MapZones\deDE',
            'Media\Textures\Forever\MapZones\ptBR',
            'Media\Textures\Forever\MapZones\ruRU'
        )
    }
)
$syncedCompanions = @()
foreach ($cm in $companionMap) {
    if (-not (Test-Path -LiteralPath $cm.Src)) { continue }
    $dst = Join-Path $AddOns $cm.Name
    # 归档旧原名目录（如 OpenMap / ForeverFishing）与旧目标目录（绝不删除）
    foreach ($oldCompName in @($cm.LegacyName, $cm.Name)) {
        if (-not $oldCompName) { continue }
        $oldPath = Join-Path $AddOns $oldCompName
        if (Test-Path -LiteralPath $oldPath) {
            $existing = Get-Item -LiteralPath $oldPath -Force
            if ($existing.LinkType -in @('Junction', 'SymbolicLink')) {
                [System.IO.Directory]::Delete($existing.FullName, $false)
            } else {
                Ensure-Dir (Join-Path $bk 'AddOns')
                Move-Item -LiteralPath $existing.FullName -Destination (Join-Path $bk ('AddOns\' + $oldCompName))
            }
        }
    }
    $rcArgs = @($cm.Src, $dst, '/E', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
    if ($cm.ExcludeFiles -and $cm.ExcludeFiles.Count -gt 0) {
        $rcArgs += '/XF'
        $rcArgs += $cm.ExcludeFiles
    }
    if ($cm.ExcludeDirs -and $cm.ExcludeDirs.Count -gt 0) {
        $rcArgs += '/XD'
        foreach ($ed in $cm.ExcludeDirs) {
            $rcArgs += (Join-Path $cm.Src $ed)
        }
    }
    & robocopy @rcArgs | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "配套插件复制失败（robocopy 代码 $LASTEXITCODE）：$($cm.Src) -> $dst" }
    $nComp = @(Get-ChildItem -LiteralPath $dst -File -Recurse).Count
    Write-Host "已同步配套插件：$($cm.Name) -> $dst（$nComp 个文件）" -ForegroundColor Green
    $syncedCompanions += $cm.Name
}
# 自动完成配套 -kkowo 重写（TOC/路径/存档迁移）与 OpenMap v2 深层性能补丁
$pyCmd = Get-Command python -ErrorAction SilentlyContinue
if ($pyCmd -and $syncedCompanions.Count -gt 0) {
    $prevWowEnv = $env:WOW_FOREVER_DIR
    $prevBkEnv = $env:WOW_BACKUP_ROOT
    $env:WOW_FOREVER_DIR = Split-Path -Parent (Split-Path -Parent $AddOns)
    $env:WOW_BACKUP_ROOT = $backupRoot
    try {
        foreach ($pscr in @('foreverfishing_kkowo_rename.py', 'openmap_kkowo_rename.py', 'openmap_perf_optimize.py')) {
            $sp = Join-Path $root ('Patches\' + $pscr)
            if (Test-Path -LiteralPath $sp) {
                & $pyCmd.Source -I $sp --apply
                if ($LASTEXITCODE -ne 0) {
                    Write-Host "警告：$pscr 执行返回 $LASTEXITCODE，请随后运行 python -I Tools/apply_patches.py --check 核验。" -ForegroundColor Yellow
                }
            }
        }
    } finally {
        $env:WOW_FOREVER_DIR = $prevWowEnv
        $env:WOW_BACKUP_ROOT = $prevBkEnv
    }
}
$stale163 = Join-Path $AddOns '163UI_Info'
if (Test-Path -LiteralPath $stale163) {
    Ensure-Dir (Join-Path $bk 'AddOns')
    Move-Item -LiteralPath $stale163 -Destination (Join-Path $bk 'AddOns\163UI_Info')
    Write-Host "已归档过期插件：163UI_Info -> $bk\AddOns\163UI_Info" -ForegroundColor Cyan
}

# ---------- 2c) 同步 3D 头顶团队标记图集（Interface\TargetingFrame\UI-RaidTargetingIcons.blp） ----------
$raidAtlasSrc = Join-Path $addonBase 'kkowoUI_Media\Media\MarkBar\UI-RaidTargetingIcons.blp'
if (Test-Path -LiteralPath $raidAtlasSrc) {
    $ifaceRoot = Split-Path -Parent $AddOns
    $tfDir = Join-Path $ifaceRoot 'TargetingFrame'
    $raidAtlasDst = Join-Path $tfDir 'UI-RaidTargetingIcons.blp'
    $needCopyAtlas = -not (Test-Path -LiteralPath $raidAtlasDst)
    if (-not $needCopyAtlas) {
        $hSrc = (Get-FileHash -LiteralPath $raidAtlasSrc -Algorithm SHA256).Hash
        $hDst = (Get-FileHash -LiteralPath $raidAtlasDst -Algorithm SHA256).Hash
        $needCopyAtlas = ($hSrc -ne $hDst)
    }
    if ($needCopyAtlas) {
        if (Test-Path -LiteralPath $raidAtlasDst) {
            Ensure-Dir (Join-Path $bk 'TargetingFrame')
            Move-Item -LiteralPath $raidAtlasDst -Destination (Join-Path $bk 'TargetingFrame\UI-RaidTargetingIcons.blp')
        }
        Ensure-Dir $tfDir
        Copy-Item -LiteralPath $raidAtlasSrc -Destination $raidAtlasDst
        Write-Host "已同步 3D 团队标记图集：$raidAtlasDst" -ForegroundColor Green
    }
}

# ---------- 3) 存档与 AddOns.txt 改名迁移 ----------
$wtfAccount = Join-Path (Split-Path -Parent (Split-Path -Parent $AddOns)) 'WTF\Account'
if (Test-Path -LiteralPath $wtfAccount) {
    $accRoot = (Get-Item -LiteralPath $wtfAccount -Force).FullName.TrimEnd('\')
    $svFiles = @(Get-ChildItem -LiteralPath $accRoot -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Directory.Name -eq 'SavedVariables' -and $_.Name -match '^(ForeverUI|kkowoUI)\.lua(\.bak)?$' })
    foreach ($f in $svFiles) {
        $suffix = $f.Name.Substring($f.Name.IndexOf('.'))           # .lua 或 .lua.bak
        $newName = $name + $suffix
        $isForever = $f.Name -like 'ForeverUI*'
        $text = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
        # 存档里已有新变量（kkowoUIDB = {...}）时绝不改名：游戏会在末尾写一行旧名 KkowoUIDB = nil（.toc 仍声明旧名），
        # 若把它也改成 kkowoUIDB = nil，就排在真正的设置表后面，下次登录整个 kkowoUI 设置（含布局位置）被清空。
        $hasNewVar = $text -cmatch '(?m)^kkowoUI(Char)?DB = '
        if ($hasNewVar) {
            $newText = $text
        } else {
            $newText = [regex]::Replace($text, '\b(ForeverUI|KkowoUI)(Char)?DB\b', 'kkowoUI${2}DB')   # 区分大小写
        }
        # 保险：迁移结果里绝不允许出现把新变量（含录像存档 kkowoUIRecordDB）置空的行或括号失衡
        if ($newText -cmatch '(?m)^kkowoUI(Char|Record)?DB = nil' -or -not (Test-LuaSvBalanced $newText)) {
            Write-Host "跳过 $($f.FullName)：迁移结果未通过语法/非空校验，保持原样。" -ForegroundColor Yellow
            continue
        }
        if (-not $isForever -and $f.Name -ceq $newName -and $newText -ceq $text) { continue }   # 已是新名字
        $newPath = Join-Path $f.DirectoryName $newName
        if ($isForever -and (Test-Path -LiteralPath $newPath)) {
            Write-Host "未迁移 $($f.FullName)：同目录已有 kkowoUI 存档，保持不动。" -ForegroundColor Yellow
            continue
        }
        $rel = $f.FullName.Substring($accRoot.Length).TrimStart('\')
        $bakPath = Join-Path $bk ('WTF\' + $rel)
        Ensure-Dir (Split-Path -Parent $bakPath)
        Move-Item -LiteralPath $f.FullName -Destination $bakPath          # 原文件移进备份
        [System.IO.File]::WriteAllText($newPath, $newText, $utf8NoBom)   # 再写新文件（文件名大小写也一并改正）
        Write-Host "已迁移存档：$rel -> $newName" -ForegroundColor Green
    }
    # 9 目录拆包后字体路径已迁至 kkowoUI_Media：同步修正 EllesmereUI.lua 缓存的 fctFontPath，
    # 避免升级后首次登录时 EllesmereUI_Startup 早于 kkowoUI 加载导致伤害字体回退为系统默认。
    $euiSvFiles = @(Get-ChildItem -LiteralPath $accRoot -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Directory.Name -eq 'SavedVariables' -and $_.Name -match '^EllesmereUI\.lua(\.bak)?$' })
    foreach ($ef in $euiSvFiles) {
        $eText = [System.IO.File]::ReadAllText($ef.FullName, [System.Text.Encoding]::UTF8)
        $eNew = [regex]::Replace($eText, '(?i)Interface(\\\\|\\)AddOns(\\\\|\\)(?:kkowoUI|ForeverUI)(\\\\|\\)Media(\\\\|\\)Fonts(\\\\|\\)', 'Interface$1AddOns$2kkowoUI_Media$3Media$4Fonts$5')
        if ($eNew -cne $eText) {
            if (-not (Test-LuaSvBalanced $eNew)) {
                Write-Host "跳过 $($ef.FullName)：替换后括号失衡，保持原样。" -ForegroundColor Yellow
                continue
            }
            $rel = $ef.FullName.Substring($accRoot.Length).TrimStart('\')
            $bakPath = Join-Path $bk ('WTF\' + $rel)
            Ensure-Dir (Split-Path -Parent $bakPath)
            Copy-Item -LiteralPath $ef.FullName -Destination $bakPath
            [System.IO.File]::WriteAllText($ef.FullName, $eNew, $utf8NoBom)
            Write-Host "已更新伤害字体路径：$rel（kkowoUI -> kkowoUI_Media）" -ForegroundColor Green
        }
    }
    $txts = @(Get-ChildItem -LiteralPath $accRoot -Recurse -File -Filter 'AddOns.txt' -Force -ErrorAction SilentlyContinue)
    $pkgNames = @($pkgDirs | ForEach-Object { $_.Name }) + $syncedCompanions
    foreach ($t in $txts) {
        $raw = [System.IO.File]::ReadAllText($t.FullName, [System.Text.Encoding]::UTF8)
        $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
        $hasOld = $raw -cmatch '(?m)^(ForeverUI|KkowoUI):'
        $hasNew = $raw -cmatch '(?m)^kkowoUI:'
        $missingPkgs = @($pkgNames | Where-Object { $raw -cnotmatch ("(?m)^" + [regex]::Escape($_) + ":") })
        if (-not $hasOld -and $missingPkgs.Count -eq 0) { continue }
        $rel = $t.FullName.Substring($accRoot.Length).TrimStart('\')
        $bakPath = Join-Path $bk ('WTF\' + $rel)
        Ensure-Dir (Split-Path -Parent $bakPath)
        Copy-Item -LiteralPath $t.FullName -Destination $bakPath
        $out = New-Object System.Collections.Generic.List[string]
        foreach ($ln in ($raw -split "`r?`n")) {
            if ($ln -cmatch '^(ForeverUI|KkowoUI):(.*)$') {
                if ($hasNew) { continue }                    # 已有 kkowoUI 一行：旧名那行不再需要
                $ln = 'kkowoUI:' + $Matches[2]
                $hasNew = $true
            }
            $out.Add($ln)
        }
        foreach ($mp in $missingPkgs) {
            if ($mp -eq 'kkowoUI' -and $hasNew) { continue }
            $out.Add($mp + ': enabled')
        }
        [System.IO.File]::WriteAllText($t.FullName, ($out -join $nl), $utf8NoBom)
        Write-Host "已更新插件启用列表：$rel（补齐 $($missingPkgs.Count) 个套件条目）" -ForegroundColor Green
    }
}

if (Test-Path -LiteralPath $bk) { Write-Host "备份位置：$bk" -ForegroundColor Cyan }
Write-Host ''
Write-Host '完成。进游戏输入 /kk status 查看版本与模块状态。' -ForegroundColor Cyan
