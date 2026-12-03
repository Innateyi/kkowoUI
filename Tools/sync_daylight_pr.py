# -*- coding: utf-8 -*-
r"""
kkowoUI — DaylightUI 官方 GitHub Release -> DaylightUI-PR 本地同步分析与安全合并工具

设计目标：
  - 绝不修改纯上游目录 D:\code\wow\DaylightUI（仅操作私有仓 D:\code\wow\DaylightUI-PR）
  - 绝不自动执行 git push（遵守 AGENTS.md 约定，合并验证通过后再由用户决定推送与部署）
  - 默认 --analyze 模式全程只读工作区（使用 git merge-tree 内存预演三方合并，游戏开着也能安全运行）

用法：
  python -I Tools/sync_daylight_pr.py --analyze                        # 拉取官方最新 Release，分析冲突/PR 重叠/新增待翻译 zhCN 并生成报告
  python -I Tools/sync_daylight_pr.py --analyze --target upstream/main # 预演合入上游主分支（或指定 tag 如 v2.7）
  python -I Tools/sync_daylight_pr.py --apply                          # 安全合并官方最新 Release 到 DaylightUI-PR（自动建回滚分支 + 跑三道门禁）
  python -I Tools/sync_daylight_pr.py --apply --target v2.7            # 合并指定 Release tag 到 DaylightUI-PR
  python -I Tools/sync_daylight_pr.py --apply --keep-conflict          # 如遇冲突保留合并现场，方便人工/AI 解决后提交
"""
import argparse
import json
import os
import re
import subprocess
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
WOW_PARENT = os.path.dirname(ROOT)
DEFAULT_PR_DIR = os.environ.get('DAYLIGHTUI_DIR', os.path.join(WOW_PARENT, 'DaylightUI-PR'))
REPORTS_DIR = os.path.join(ROOT, 'Upstream', 'reports')
UPSTREAM_REPO = 'dayightt/DaylightUI'
UPSTREAM_URL = f'https://github.com/{UPSTREAM_REPO}.git'
DEFAULT_BRANCH = 'feat/kkowo-extensions'

SKIP_LUA_PREFIXES = (
    'tests/',
    'tools/',
    'Libs/',
    'docs/',
    '.claude/',
    'DaylightUI_Dev/',
    'Locales/',
)
SKIP_LUA_EXACT = {'PatchNotes.lua'}
LUA_ESC = {'n': '\n', 't': '\t', 'r': '\r', '\\': '\\', '"': '"', "'": "'"}


def run_git(repo_dir, args, check=True):
    res = subprocess.run(
        ['git', '-C', repo_dir] + list(args),
        capture_output=True,
        text=True,
        encoding='utf-8',
        errors='replace',
    )
    if check and res.returncode != 0:
        raise RuntimeError(f'git {" ".join(args)} 失败（退出码 {res.returncode}）：\n{res.stderr.strip() or res.stdout.strip()}')
    return res


def fetch_latest_github_release(repo=UPSTREAM_REPO):
    url = f'https://api.github.com/repos/{repo}/releases/latest'
    headers = {'User-Agent': 'kkowoUI-dui-sync/1.0', 'Accept': 'application/vnd.github+json'}
    tok = os.environ.get('GITHUB_TOKEN')
    if tok:
        headers['Authorization'] = f'Bearer {tok}'
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=15) as resp:
        data = json.loads(resp.read().decode('utf-8'))
    return {
        'tag': data.get('tag_name') or '',
        'name': data.get('name') or data.get('tag_name') or '',
        'published_at': str(data.get('published_at') or '')[:10],
        'url': data.get('html_url') or f'https://github.com/{repo}/releases',
    }


def ensure_upstream_remote(repo_dir):
    r = run_git(repo_dir, ['remote', 'get-url', 'upstream'], check=False)
    if r.returncode != 0:
        raise RuntimeError(
            f'{repo_dir} 尚未配置 upstream 远端；请先执行：\n'
            f'  git -C "{repo_dir}" remote add upstream {UPSTREAM_URL}'
        )
    return r.stdout.strip()


def git_show_text(repo_dir, rev_path):
    r = run_git(repo_dir, ['show', rev_path], check=False)
    return r.stdout if r.returncode == 0 else ''


def parse_api_version(plugins_lua_text):
    m = re.search(r'DUI\.API\s*=\s*\{\s*major\s*=\s*(\d+)\s*,\s*minor\s*=\s*(\d+)\s*\}', plugins_lua_text)
    if not m:
        return None
    return (int(m.group(1)), int(m.group(2)))


def _read_lua_quoted(src, i):
    q = src[i]
    out = []
    j = i + 1
    n = len(src)
    while j < n:
        c = src[j]
        if c == '\\' and j + 1 < n:
            nxt = src[j + 1]
            out.append(LUA_ESC.get(nxt, nxt))
            j += 2
        elif c == q:
            return ''.join(out), j + 1
        else:
            out.append(c)
            j += 1
    return None, n


def extract_l_literals(src):
    """提取 Lua 源码中所有 L["..."]（含多段 .. 拼接）英文键，跳过行注释。"""
    cleaned_lines = []
    for line in src.splitlines():
        if line.lstrip().startswith('--'):
            cleaned_lines.append('')
        else:
            cleaned_lines.append(line)
    text = '\n'.join(cleaned_lines)
    keys = set()
    n = len(text)
    for m in re.finditer(r'(?<![A-Za-z0-9_])L\s*\[', text):
        i = m.end()
        parts = []
        ok = False
        while i < n:
            while i < n and text[i].isspace():
                i += 1
            if i >= n or text[i] not in ('"', "'"):
                break
            val, after = _read_lua_quoted(text, i)
            if val is None:
                break
            parts.append(val)
            i = after
            while i < n and text[i].isspace():
                i += 1
            if i + 1 < n and text[i:i + 2] == '..':
                i += 2
                continue
            if i < n and text[i] == ']':
                ok = True
            break
        if ok and parts:
            keys.add(''.join(parts))
    return keys


def is_shipped_lua(rel_path):
    p = rel_path.replace('\\', '/')
    if not p.endswith('.lua'):
        return False
    if p in SKIP_LUA_EXACT:
        return False
    if any(p.startswith(pfx) for pfx in SKIP_LUA_PREFIXES):
        return False
    if '/Libs/' in p:
        return False
    return True


def predict_merge(repo_dir, target_ref):
    """使用 git merge-tree --write-tree 在内存中预演三方合并，零改动工作区。"""
    r = run_git(repo_dir, ['merge-tree', '--write-tree', '--name-only', 'HEAD', target_ref], check=False)
    lines = [ln.strip() for ln in r.stdout.splitlines() if ln.strip()]
    if r.returncode == 0:
        return True, [], lines[0] if lines else ''
    conflicts = []
    tree_oid = lines[0] if lines else ''
    for ln in lines[1:]:
        if ln.startswith('CONFLICT') or ln.startswith('Auto-merging'):
            continue
        if ln not in conflicts:
            conflicts.append(ln)
    if not conflicts:
        # 兜底解析 stderr/stdout 中的 CONFLICT 行
        for ln in (r.stdout + '\n' + r.stderr).splitlines():
            if 'CONFLICT' in ln:
                conflicts.append(ln.strip())
    return False, conflicts, tree_oid


def scan_new_missing_zhcn(repo_dir, merge_base, target_ref):
    """扫描上游相对 merge_base 变更/新增的 Lua 文件中尚未出现在 HEAD/target Locales/zhCN.lua 的 L["..."] 键。"""
    zh_head = extract_l_literals(git_show_text(repo_dir, 'HEAD:Locales/zhCN.lua'))
    zh_target = extract_l_literals(git_show_text(repo_dir, f'{target_ref}:Locales/zhCN.lua'))
    known_zh = zh_head | zh_target

    changed = run_git(repo_dir, ['diff', '--name-only', f'{merge_base}..{target_ref}']).stdout.splitlines()
    missing = {}
    for rel in changed:
        rel = rel.strip()
        if not is_shipped_lua(rel):
            continue
        body = git_show_text(repo_dir, f'{target_ref}:{rel}')
        if not body:
            continue
        for k in sorted(extract_l_literals(body)):
            if k not in known_zh:
                missing.setdefault(k, []).append(rel)
    return missing


def analyze_sync(repo_dir, target_arg=None, do_fetch=True):
    ensure_upstream_remote(repo_dir)
    if do_fetch:
        print(f'[1/4] 从 upstream 拉取最新提交与标签（{repo_dir}）...')
        run_git(repo_dir, ['fetch', 'upstream', '--tags', '--prune'])
    else:
        print('[1/4] 跳过网络 fetch（--no-fetch，仅使用本地已有引用）...')

    release_info = None
    if target_arg:
        target_ref = target_arg
        target_label = target_arg.replace('/', '_')
    else:
        release_info = fetch_latest_github_release()
        target_ref = release_info['tag']
        target_label = target_ref

    # 验证目标引用存在
    chk = run_git(repo_dir, ['rev-parse', '--verify', f'{target_ref}^{{commit}}'], check=False)
    if chk.returncode != 0:
        raise RuntimeError(f'在 {repo_dir} 中找不到目标提交/标签：{target_ref}（请先不带 --no-fetch 运行以拉取远端）')
    target_sha = chk.stdout.strip()
    target_short = target_sha[:8]

    head_sha = run_git(repo_dir, ['rev-parse', 'HEAD']).stdout.strip()
    head_branch = run_git(repo_dir, ['rev-parse', '--abbrev-ref', 'HEAD']).stdout.strip()
    merge_base = run_git(repo_dir, ['merge-base', 'HEAD', target_sha]).stdout.strip()
    incoming_cnt = int(run_git(repo_dir, ['rev-list', '--count', f'HEAD..{target_sha}']).stdout.strip())

    # 同时检查 upstream/main 领先当前 HEAD 多少提交，便于参考
    um_ahead = 0
    um_chk = run_git(repo_dir, ['rev-parse', '--verify', 'upstream/main^{commit}'], check=False)
    if um_chk.returncode == 0:
        um_ahead = int(run_git(repo_dir, ['rev-list', '--count', 'HEAD..upstream/main']).stdout.strip())

    result = {
        'repo_dir': repo_dir,
        'head_branch': head_branch,
        'head_sha': head_sha,
        'target_ref': target_ref,
        'target_label': target_label,
        'target_sha': target_sha,
        'target_short': target_short,
        'release_info': release_info,
        'merge_base': merge_base,
        'incoming_count': incoming_cnt,
        'upstream_main_ahead': um_ahead,
        'clean_merge': True,
        'conflicts': [],
        'overlaps': [],
        'upstream_files': [],
        'commits': [],
        'api_before': parse_api_version(git_show_text(repo_dir, 'HEAD:Plugins.lua')),
        'api_after': parse_api_version(git_show_text(repo_dir, f'{target_sha}:Plugins.lua')),
        'api_md_changed': False,
        'missing_zhcn': {},
        'report_path': '',
    }

    if incoming_cnt == 0:
        print(f'[完成] {head_branch} ({head_sha[:8]}) 已包含 {target_ref} ({target_short})，无需合并。')
        if um_ahead > 0 and target_ref != 'upstream/main':
            print(f'       备注：upstream/main 当前还有 {um_ahead} 个未发版提交，如需预演可加 --target upstream/main。')
        return result

    print(f'[2/4] 分析上游增量（{incoming_cnt} 个提交）并执行内存冲突预演...')
    commits = [
        ln for ln in run_git(repo_dir, ['log', '--oneline', f'{merge_base}..{target_sha}']).stdout.splitlines() if ln.strip()
    ]
    up_files = sorted(
        ln.strip() for ln in run_git(repo_dir, ['diff', '--name-only', f'{merge_base}..{target_sha}']).stdout.splitlines() if ln.strip()
    )
    pr_files = set(
        ln.strip() for ln in run_git(repo_dir, ['diff', '--name-only', f'{merge_base}..HEAD']).stdout.splitlines() if ln.strip()
    )
    overlaps = sorted(pr_files & set(up_files))
    clean_merge, conflicts, _ = predict_merge(repo_dir, target_sha)

    print('[3/4] 扫描上游新增的未翻译 zhCN 词条与 API 变动...')
    missing_zh = scan_new_missing_zhcn(repo_dir, merge_base, target_sha)

    result.update({
        'commits': commits,
        'upstream_files': up_files,
        'overlaps': overlaps,
        'clean_merge': clean_merge,
        'conflicts': conflicts,
        'api_md_changed': 'API.md' in up_files,
        'missing_zhcn': missing_zh,
    })

    # 生成 Markdown 报告
    os.makedirs(REPORTS_DIR, exist_ok=True)
    stamp = time.strftime('%Y%m%d_%H%M%S')
    safe_lbl = re.sub(r'[^A-Za-z0-9._-]+', '_', target_label)
    report_path = os.path.join(REPORTS_DIR, f'dui_pr_sync_{safe_lbl}_{stamp}.md')
    lines = [
        f'# DaylightUI-PR 同步分析报告（{target_ref}）',
        '',
        f'- 仓库：`{repo_dir}`',
        f'- 当前分支：`{head_branch}` (`{head_sha[:8]}`)',
        f'- 同步目标：`{target_ref}` (`{target_short}`)' + (f'（发布日期 {release_info["published_at"]}）' if release_info else ''),
        f'- 共同祖先：`{merge_base[:8]}`',
        f'- 上游增量提交数：**{incoming_cnt}**，改动文件数：**{len(up_files)}**',
        f'- 内存三方合并预演：**{"无冲突，可直接自动合并" if clean_merge else f"存在 {len(conflicts)} 处冲突"}**',
        f'- `DUI.API` 版本：`{result["api_before"]}` → `{result["api_after"]}`' + ('（`API.md` 有更新）' if result['api_md_changed'] else ''),
        f'- 上游变更文件中新增未翻译 `zhCN` 词条：**{len(missing_zh)}** 条',
        '',
    ]
    if conflicts:
        lines.append('## 预判冲突文件（需人工/AI 解决）')
        for c in conflicts:
            lines.append(f'- `{c}`')
        lines.append('')
    if overlaps:
        lines.append('## 与 PR-1..6 重叠改动的文件（即便自动合并也建议复核）')
        for f in overlaps:
            lines.append(f'- `{f}`')
        lines.append('')
    lines.append('## 上游新增提交')
    for c in commits[:60]:
        lines.append(f'- `{c}`')
    if len(commits) > 60:
        lines.append(f'- ... 共 {len(commits)} 条')
    lines.append('')
    if missing_zh:
        lines.append(f'## 新增待翻译 `zhCN` 词条（{len(missing_zh)} 条）')
        for k, srcs in list(missing_zh.items())[:100]:
            esc = k.replace('\n', '\\n').replace('`', '\\`')
            lines.append(f'- `{esc}` （来源：`{", ".join(srcs[:3])}`）')
        if len(missing_zh) > 100:
            lines.append(f'- ... 共 {len(missing_zh)} 条')
        lines.append('')

    with open(report_path, 'w', encoding='utf-8', newline='\n') as fh:
        fh.write('\n'.join(lines))
    result['report_path'] = report_path

    print(f'[4/4] 分析完成：')
    print(f'  - 增量提交：{incoming_cnt} 条，改动文件：{len(up_files)} 个')
    print(f'  - 合并预演：{"0 冲突（可直接 --apply 自动合入）" if clean_merge else f"{len(conflicts)} 个冲突文件：" + ", ".join(conflicts[:5])}')
    print(f'  - PR 重叠文件：{len(overlaps)} 个' + (f'（{", ".join(overlaps[:5])}）' if overlaps else ''))
    print(f'  - DUI.API：{result["api_before"]} -> {result["api_after"]} | 新增未翻译 zhCN：{len(missing_zh)} 条')
    print(f'  - 完整报告：{report_path}')
    return result


def run_kkowo_gates(repo_dir):
    env = os.environ.copy()
    env['DAYLIGHTUI_DIR'] = repo_dir
    gates = [
        (['node', os.path.join(ROOT, 'Tools', 'check.js')], 'check.js 静态门禁'),
        ([sys.executable, os.path.join(ROOT, 'Tools', 'tests', 'run_tests.py')], 'run_tests.py Lua 5.1 回归'),
        ([sys.executable, os.path.join(ROOT, 'Tools', 'tests', 'test_audit_regression.py')], 'test_audit_regression.py 专项回归'),
    ]
    failed = []
    for cmd, label in gates:
        print(f'[GATE] 运行 {label} ...')
        r = subprocess.run(cmd, cwd=ROOT, env=env)
        if r.returncode != 0:
            failed.append(label)
    return failed


def apply_sync(analysis, allow_any_branch=False, keep_conflict=False, run_tests=True):
    repo_dir = analysis['repo_dir']
    if analysis['incoming_count'] == 0:
        return 0
    if not allow_any_branch and analysis['head_branch'] != DEFAULT_BRANCH:
        raise RuntimeError(
            f'当前分支为 {analysis["head_branch"]}，预期 {DEFAULT_BRANCH}（加 --allow-any-branch 可解除限制）。'
        )
    st = run_git(repo_dir, ['status', '--porcelain']).stdout.strip()
    if st:
        raise RuntimeError(f'{repo_dir} 工作区不干净，请先提交或清理改动后再合并：\n{st}')

    if not analysis['clean_merge'] and not keep_conflict:
        print('[拦截] 内存预演检测到真实合并冲突，已中止写入（工作区保持原样）：')
        for c in analysis['conflicts']:
            print('  - ' + c)
        print('提示：先查阅上方报告，如需进入合并现场手工/AI 解决冲突，请加 --keep-conflict。')
        return 2

    stamp = time.strftime('%Y%m%d_%H%M%S')
    safe_lbl = re.sub(r'[^A-Za-z0-9._-]+', '_', analysis['target_label'])
    bk_branch = f'backup/pre-sync-{safe_lbl}-{stamp}'
    run_git(repo_dir, ['branch', bk_branch, 'HEAD'])
    print(f'[备份] 已创建回滚分支：{bk_branch} ({analysis["head_sha"][:8]})')

    msg = f'merge: sync upstream DaylightUI {analysis["target_ref"]} ({analysis["target_short"]})'
    mres = run_git(repo_dir, ['merge', '--no-ff', analysis['target_sha'], '-m', msg], check=False)
    if mres.returncode != 0:
        if keep_conflict:
            print('[冲突] 已保留合并现场（--keep-conflict），解决冲突并 git commit 后即可继续；如需撤销执行 git merge --abort。')
            return 2
        run_git(repo_dir, ['merge', '--abort'], check=False)
        raise RuntimeError(f'合并发生意外冲突，已自动执行 git merge --abort 回滚：\n{mres.stdout}\n{mres.stderr}')

    new_head = run_git(repo_dir, ['rev-parse', '--short', 'HEAD']).stdout.strip()
    print(f'[成功] 已合入 {analysis["target_ref"]} ({analysis["target_short"]}) -> {analysis["head_branch"]} ({new_head})')

    if run_tests:
        failed = run_kkowo_gates(repo_dir)
        if failed:
            print(f'[警告] 合并已完成，但以下 kkowoUI 离线门禁未通过：{", ".join(failed)}')
            print(f'       如需一键回退到合并前，执行：git -C "{repo_dir}" reset --hard {bk_branch}')
            return 1
        print('[通过] 全部 kkowoUI 离线门禁通过！')

    print('\n后续步骤（脚本绝不自动 git push，也不会在游戏运行时部署）：')
    if analysis['missing_zhcn']:
        print(f'  1. 上游有 {len(analysis["missing_zhcn"])} 条新增待翻译 zhCN 词条，详见报告：{analysis["report_path"]}')
    print(f'  - 确认无误后推送私有仓：git -C "{repo_dir}" push origin {analysis["head_branch"]}')
    print('  - 完全退出魔兽世界后部署：powershell -ExecutionPolicy Bypass -File Tools\\deploy.ps1')
    return 0


def main():
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    if hasattr(sys.stderr, 'reconfigure'):
        sys.stderr.reconfigure(encoding='utf-8', errors='replace')
    ap = argparse.ArgumentParser(description='DaylightUI 官方 Release -> DaylightUI-PR 本地同步分析与安全合并工具')
    ap.add_argument('--analyze', action='store_true', help='只读拉取并分析上游增量、冲突预演与待翻译词条（默认模式）')
    ap.add_argument('--apply', action='store_true', help='在本地安全合并到 DaylightUI-PR 并运行离线门禁（绝不自动 push）')
    ap.add_argument('--target', help='指定同步目标（默认官方 GitHub 最新 Release tag，也可传 upstream/main 或具体 tag）')
    ap.add_argument('--repo-dir', default=DEFAULT_PR_DIR, help=f'DaylightUI-PR 本地仓库路径（默认 {DEFAULT_PR_DIR}）')
    ap.add_argument('--no-fetch', action='store_true', help='跳过 git fetch upstream（离线使用本地已有提交）')
    ap.add_argument('--keep-conflict', action='store_true', help='配合 --apply：遇到冲突时保留合并现场而非自动中止')
    ap.add_argument('--allow-any-branch', action='store_true', help='允许在非 feat/kkowo-extensions 分支执行 --apply')
    ap.add_argument('--no-test', action='store_true', help='合并后跳过 kkowoUI 三道离线门禁')
    args = ap.parse_args()

    if not args.analyze and not args.apply:
        args.analyze = True

    repo_dir = os.path.abspath(args.repo_dir)
    if not os.path.isdir(os.path.join(repo_dir, '.git')):
        sys.exit(f'找不到有效 Git 仓库：{repo_dir}')

    analysis = analyze_sync(repo_dir, target_arg=args.target, do_fetch=not args.no_fetch)
    if args.apply:
        return apply_sync(
            analysis,
            allow_any_branch=args.allow_any_branch,
            keep_conflict=args.keep_conflict,
            run_tests=not args.no_test,
        )
    return 0


if __name__ == '__main__':
    sys.exit(main())
