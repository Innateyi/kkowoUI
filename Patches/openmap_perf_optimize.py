# -*- coding: utf-8 -*-
"""
补丁：OpenMap 开图首帧双倍重排与探索迷雾全图扫描优化（v1，零污染、可逆）
修改文件（全部自动备份到 backups\\OpenMap_<版本>_原版\\）：
  1. Map/Window.lua   ：FlushLogRefit 校验 UpdateSpacer 前后画布宽高是否真实变化；
                        窗口化开图且任务日志本就展开时尺寸未变，跳过冗余 Refit()，
                        消除开图首帧多余的 ResetZoom + 全图 Questie/Polestar 图钉二次重排与缩放跳动。
  2. Map/Stitch.lua   ：S.RefreshExplored(onlyMaps) 支持传入脏地图集合做增量刷新，
                        并复用静态缓冲表 _kkExploredNow，消除 50+ 临时表分配。
  3. Map/WorldMap.lua ：登录首开保持全图探索扫描；后续跨子区域/揭示迷雾仅标脏当前地图及其父区，
                        打开大地图时 O(1) 增量刷新探索迷雾，避免每次开图全艾泽拉斯全量查询。
支持 --check 只读检测（apply_patches.py 统一调用 run(check_only=...)）。
"""
import os
import re
import shutil
import subprocess
import sys
import time

WOW_ROOT = os.environ.get('WOW_FOREVER_DIR', r'E:\Program Files\World of Warcraft\_forever_')
DEFAULT_DIR = os.path.join(WOW_ROOT, 'Interface', 'AddOns', 'OpenMap')
BACKUP_ROOT = os.environ.get(
    'WOW_BACKUP_ROOT',
    os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'backups')),
)
MARK = '[kkowo-openmap-perf v1]'
OLD_MARKS = ()


def wow_running():
    try:
        r = subprocess.run(
            ['tasklist', '/FI', 'IMAGENAME eq Wow.exe'],
            capture_output=True, text=True, encoding='mbcs', errors='replace', timeout=10,
        )
        if r.returncode != 0:
            return True
        return 'Wow.exe' in r.stdout
    except Exception:
        return True


FILE_PATCHES = [
    (
        'Map/Window.lua',
        [
            (
                '''\tlocal logRefitQueued = false
\tlocal function FlushLogRefit()
\t\tlogRefitQueued = false
\t\tif not Maximized() and not InCombatLockdown() and map:IsShown() and map.UpdateSpacerFrameAnchoring and not LaidByBlizzard() then
\t\t\tUpdateSpacer()
\t\t\tRefit()
\t\tend
\tend''',
                '''\tlocal logRefitQueued = false
\tlocal function FlushLogRefit()
\t\tlogRefitQueued = false
\t\tif not Maximized() and not InCombatLockdown() and map:IsShown() and map.UpdateSpacerFrameAnchoring and not LaidByBlizzard() then
\t\t\t-- [kkowo-openmap-perf v1] 窗口化开图若任务日志本就展开，UpdateSpacer 前后画布未变则跳过冗余 Refit()，消除全图 Pin 二次重排
\t\t\tlocal sc = map.ScrollContainer
\t\t\tlocal bw = sc and sc.GetWidth and sc:GetWidth() or 0
\t\t\tlocal bh = sc and sc.GetHeight and sc:GetHeight() or 0
\t\t\tUpdateSpacer()
\t\t\tlocal aw = sc and sc.GetWidth and sc:GetWidth() or 0
\t\t\tlocal ah = sc and sc.GetHeight and sc:GetHeight() or 0
\t\t\tif not (mod.IsStitched and mod.IsStitched() and bw > 0 and bh > 0 and math.abs(aw - bw) <= 1 and math.abs(ah - bh) <= 1) then
\t\t\t\tRefit()
\t\t\tend
\t\tend
\tend''',
            ),
        ],
    ),
    (
        'Map/Stitch.lua',
        [
            (
                '''-- the player explored somewhere: its pieces stop being unexplored (MAP_EXPLORATION_UPDATED)
function S.RefreshExplored()
\tlocal changed = false
\tfor mapID, list in pairs(pieces) do
\t\tlocal now = {}
\t\tfor _, info in ipairs(C_MapExplorationInfo.GetExploredMapTextures(mapID) or {}) do
\t\t\tnow[info.textureWidth .. ":" .. info.textureHeight .. ":" .. info.offsetX .. ":" .. info.offsetY] = true
\t\tend
\t\tfor key, piece in pairs(list) do
\t\t\tlocal un = not now[key]
\t\t\tif piece.unexplored ~= un then piece.unexplored, changed = un, true end
\t\tend
\tend
\t-- (a city found by going in, the zone's pieces over it unchanged: Ironforge by the tram)
\tif cities.Refresh() then changed = true end
\tif changed then Shade.Places.Refresh() end
\tif changed and lastGrade then S.ApplyGrade(unpack(lastGrade)) end
\tif changed then S.RefreshFound() end
\tif changed then for _, fn in ipairs(S.exploredHooks) do fn() end end
end''',
                '''-- the player explored somewhere: its pieces stop being unexplored (MAP_EXPLORATION_UPDATED)
-- [kkowo-openmap-perf v1] 支持传入 onlyMaps 脏集合做单区增量刷新（nil 回退全图扫描），缓冲表挂在 S._kkExploredNow 上零新增顶层 local
function S.RefreshExplored(onlyMaps)
\tlocal now = S._kkExploredNow
\tif not now then
\t\tnow = {}
\t\tS._kkExploredNow = now
\tend
\tlocal changed = false
\tlocal iter = (type(onlyMaps) == "table" and next(onlyMaps) ~= nil) and onlyMaps or pieces
\tfor mapID in pairs(iter) do
\t\tlocal list = pieces[mapID]
\t\tif list then
\t\t\tfor k in pairs(now) do now[k] = nil end
\t\t\tlocal texList = C_MapExplorationInfo.GetExploredMapTextures(mapID)
\t\t\tif texList then
\t\t\t\tfor i = 1, #texList do
\t\t\t\t\tlocal info = texList[i]
\t\t\t\t\tnow[info.textureWidth .. ":" .. info.textureHeight .. ":" .. info.offsetX .. ":" .. info.offsetY] = true
\t\t\t\tend
\t\t\tend
\t\t\tfor key, piece in pairs(list) do
\t\t\t\tlocal un = not now[key]
\t\t\t\tif piece.unexplored ~= un then piece.unexplored, changed = un, true end
\t\t\tend
\t\tend
\tend
\t-- (a city found by going in, the zone's pieces over it unchanged: Ironforge by the tram)
\tif cities.Refresh() then changed = true end
\tif changed then Shade.Places.Refresh() end
\tif changed and lastGrade then S.ApplyGrade(unpack(lastGrade)) end
\tif changed then S.RefreshFound() end
\tif changed then for _, fn in ipairs(S.exploredHooks) do fn() end end
end''',
            ),
        ],
    ),
    (
        'Map/WorldMap.lua',
        [
            (
                '''\t-- map closed: the world-wide re-grade waits for the next opening
\t-- (dirty from the start: the map is built at login, maybe before the game has sent what you explored)
\tlocal exploredDirty, citiesDirty = true, false
\tns.RegisterEvent(mod, "MAP_EXPLORATION_UPDATED", function()
\t\tif not S.IsBuilt() then return end
\t\tif map:IsShown() then S.RefreshExplored() else exploredDirty = true end
\tend)
\t-- (into a city: found, though nothing was explored there just now)
\tns.RegisterEvent(mod, "ZONE_CHANGED_NEW_AREA", function()
\t\tif not S.IsBuilt() then return end
\t\tif map:IsShown() then S.RefreshCities() else citiesDirty = true end
\t\texploredDirty = true
\tend)
\t-- (into a new subzone, where exploring happens: what's explored read again at the next opening, not only on
\t-- MAP_EXPLORATION_UPDATED, which a reveal can come without: places you'd found weren't shown, #410 #422)
\tlocal exploredOwner = {}
\tns.RegisterEvent(exploredOwner, "ZONE_CHANGED", function()
\t\tif not S.IsBuilt() then return end
\t\tif map:IsShown() then S.RefreshExplored() else exploredDirty = true end
\tend)
\tmap:HookScript("OnShow", function()
\t\tif not (exploredDirty or citiesDirty) then return end
\t\tC_Timer.After(0, function()
\t\t\tif not S.IsBuilt() then return end
\t\t\tif exploredDirty then exploredDirty = false citiesDirty = false S.RefreshExplored()
\t\t\telseif citiesDirty then citiesDirty = false S.RefreshCities() end
\t\tend)
\tend)''',
                '''\t-- map closed: the world-wide re-grade waits for the next opening
\t-- (dirty from the start: the map is built at login, maybe before the game has sent what you explored)
\t-- [kkowo-openmap-perf v1] 首开全量校准，后续跨区仅标脏当前地图及父区做 O(1) 增量刷新，消除每次开图遍历全艾泽拉斯
\tlocal exploredDirtyAll, citiesDirty = true, false
\tlocal exploredDirtyMaps = {}
\tlocal function MarkCurrentExploredDirty()
\t\tif exploredDirtyAll then return end
\t\tlocal okM, m = pcall(C_Map.GetBestMapForUnit, "player")
\t\tif okM and not (issecretvalue and issecretvalue(m)) and type(m) == "number" and m > 0 then
\t\t\texploredDirtyMaps[m] = true
\t\t\tif C_Map.GetMapInfo then
\t\t\t\tlocal okI, info = pcall(C_Map.GetMapInfo, m)
\t\t\t\tif okI and type(info) == "table" and not (issecretvalue and issecretvalue(info.parentMapID))
\t\t\t\t\tand type(info.parentMapID) == "number" and info.parentMapID > 0 then
\t\t\t\t\texploredDirtyMaps[info.parentMapID] = true
\t\t\t\tend
\t\t\tend
\t\telse
\t\t\texploredDirtyAll = true
\t\tend
\tend
\tlocal function FlushExploredDirty()
\t\tif not S.IsBuilt() then return end
\t\tif exploredDirtyAll then
\t\t\texploredDirtyAll = false
\t\t\tcitiesDirty = false
\t\t\tfor k in pairs(exploredDirtyMaps) do exploredDirtyMaps[k] = nil end
\t\t\tS.RefreshExplored()
\t\telseif next(exploredDirtyMaps) ~= nil then
\t\t\tcitiesDirty = false
\t\t\tS.RefreshExplored(exploredDirtyMaps)
\t\t\tfor k in pairs(exploredDirtyMaps) do exploredDirtyMaps[k] = nil end
\t\telseif citiesDirty then
\t\t\tcitiesDirty = false
\t\t\tS.RefreshCities()
\t\tend
\tend
\tns.RegisterEvent(mod, "MAP_EXPLORATION_UPDATED", function()
\t\tif not S.IsBuilt() then return end
\t\tMarkCurrentExploredDirty()
\t\tif map:IsShown() then FlushExploredDirty() end
\tend)
\t-- (into a city: found, though nothing was explored there just now)
\tns.RegisterEvent(mod, "ZONE_CHANGED_NEW_AREA", function()
\t\tif not S.IsBuilt() then return end
\t\tcitiesDirty = true
\t\tMarkCurrentExploredDirty()
\t\tif map:IsShown() then FlushExploredDirty() end
\tend)
\t-- (into a new subzone, where exploring happens: what's explored read again at the next opening, not only on
\t-- MAP_EXPLORATION_UPDATED, which a reveal can come without: places you'd found weren't shown, #410 #422)
\tlocal exploredOwner = {}
\tns.RegisterEvent(exploredOwner, "ZONE_CHANGED", function()
\t\tif not S.IsBuilt() then return end
\t\tMarkCurrentExploredDirty()
\t\tif map:IsShown() then FlushExploredDirty() end
\tend)
\tmap:HookScript("OnShow", function()
\t\tif not (exploredDirtyAll or citiesDirty or next(exploredDirtyMaps) ~= nil) then return end
\t\tC_Timer.After(0, FlushExploredDirty)
\tend)''',
            ),
        ],
    ),
]


def get_version(root):
    for n in ('OpenMap.toc',):
        p = os.path.join(root, n)
        if os.path.isfile(p):
            m = re.search(
                r'^## Version:\s*(\S+)',
                open(p, encoding='utf-8-sig', errors='replace').read(),
                re.M,
            )
            if m:
                return m.group(1)
    return 'unknown'


def read_text(path):
    raw_bytes = open(path, 'rb').read()
    has_bom = raw_bytes.startswith(b'\xef\xbb\xbf')
    raw = raw_bytes.decode('utf-8-sig')
    return raw.replace('\r\n', '\n'), '\r\n' in raw, has_bom


def write_text(path, text, crlf, has_bom):
    out = text.replace('\n', '\r\n') if crlf else text
    data = out.encode('utf-8')
    if has_bom:
        data = b'\xef\xbb\xbf' + data
    open(path, 'wb').write(data)


def run(addon_dir=None, check_only=False):
    if addon_dir is None:
        addon_dir = os.path.join(os.environ.get('WOW_FOREVER_DIR', WOW_ROOT), 'Interface', 'AddOns', 'OpenMap')
    if not os.path.isdir(addon_dir):
        return ('SKIPPED', f'未安装 OpenMap（跳过）: {addon_dir}')
    ver = get_version(addon_dir)
    safe_ver = re.sub(r'[<>:"/\\|?*]', '_', ver)
    bdir = os.path.join(BACKUP_ROOT, f'OpenMap_{safe_ver}_原版')

    pending_writes = []
    already = 0
    for rel, hunks in FILE_PATCHES:
        path = os.path.join(addon_dir, *rel.split('/'))
        if not os.path.exists(path):
            return ('MISSING', f'缺少文件: {rel} (v{ver})')
        text, crlf, has_bom = read_text(path)
        if all(new in text for _, new in hunks) and not any(m in text for m in OLD_MARKS):
            already += 1
            continue
        if MARK in text or any(m in text for m in OLD_MARKS):
            src = os.path.join(bdir, *rel.split('/'))
            if os.path.exists(src):
                text, crlf, has_bom = read_text(src)
            else:
                return ('APPLIED_LEGACY', f'{rel} 已含旧版补丁 (v{ver})；下次 OpenMap 更新后自动应用新版 {MARK}')
        for idx, (old, new) in enumerate(hunks, 1):
            cnt = text.count(old)
            if cnt != 1:
                return ('ANCHOR_MISMATCH', f'{rel} 第 {idx} 段锚点匹配数={cnt}（OpenMap 可能已更新）')
            text = text.replace(old, new)
        pending_writes.append((rel, path, text, crlf, has_bom))

    if not pending_writes:
        return ('APPLIED', f'已应用 {MARK} ({already}/{len(FILE_PATCHES)} 个文件, v{ver})')
    if check_only:
        return ('READY', f'可安全应用 {MARK} ({len(pending_writes)}/{len(FILE_PATCHES)} 个文件待打, v{ver})')

    stamp = time.strftime('%Y%m%d_%H%M%S')
    snap_dir = os.path.join(BACKUP_ROOT, f'OpenMap_{safe_ver}_补丁前_{stamp}')
    for rel, path, text, crlf, has_bom in pending_writes:
        dst = os.path.join(bdir, *rel.split('/'))
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        cur, _, _ = read_text(path)
        if not os.path.exists(dst) and MARK not in cur and not any(m in cur for m in OLD_MARKS):
            shutil.copy2(path, dst)
        else:
            s_dst = os.path.join(snap_dir, *rel.split('/'))
            os.makedirs(os.path.dirname(s_dst), exist_ok=True)
            shutil.copy2(path, s_dst)
        write_text(path, text, crlf, has_bom)
    return ('PATCHED', f'已成功打补丁 {MARK} ({len(pending_writes)} 个文件, v{ver})')


if __name__ == '__main__':
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    chk = '--check' in sys.argv
    args = [a for a in sys.argv[1:] if a != '--check']
    if not chk and wow_running():
        print('[openmap_perf_optimize] GAME_RUNNING: 魔兽世界正在运行，请完全退出游戏后再打补丁。')
        sys.exit(2)
    status, msg = run(args[0] if args else None, check_only=chk)
    print(f'[openmap_perf_optimize] {status}: {msg}')
    sys.exit(0 if status in ('APPLIED', 'READY', 'PATCHED', 'SKIPPED') else 1)
