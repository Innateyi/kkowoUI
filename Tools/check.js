// kkowoUI 严格静态检查器（基于 luaparse）— DaylightUI Plugin 合规版
// 检查：
//   1) Lua 5.1 语法正确性（禁 bit32 / table.pack / table.unpack）
//   2) 零未声明全局写入
//   3) 零先用后声明 local
//   4) 禁止向暴雪核心全局框体表写字段
//   5) 顶层 local 数量上限（警告 > 150）
//   6) 禁止读取未声明的 math_*/string_*/table_*/bit_* 本地别名
//   7) 禁止 x and not F.IsSecret(x) 倒置机密值判断顺序
//   8) 禁止 local x = obj:GetRegions()/GetChildren() 裸接多返回值
//   9) 禁止 CreateTexture/CreateFontString/SetDrawLayer sublevel 越界 (-8..7)
//  10) 禁止裸调用未声明全局函数
//  11) 防污染：禁止未授权 _G.X = ... 及替换外来对象大写方法 obj.Method = fn
//  12) 禁止依赖 DaylightUI 内部字段（Style.ClipLike、f.cost / *.cost、GetModule("UnitFrames").ns 及任意 GetModule(...).ns）
//  13) 禁止残留 EllesmereUI / EUI / ElvUI 引用，并禁止未授权 Polestar 引用（仅放行白名单文件内轻量互操作/迁移）
//  14) .toc 规范检查：Title 必须以 (DaylightUI Plugin) 结尾、含 Category/Group、引用文件存在、kkowoUI.toc 首位加载 LocaleFix.lua
//  15) 仓库隔离检查：Addon/ 下禁止混入 DaylightUI 目录或复制 stub.lua
//  16) 禁止 kkowoUI 写入全局 DAMAGE_TEXT_FONT（伤害数字字体统一交由 DaylightUI 原生接管）
//  17) 防方块乱码：禁止字符串字面量使用中文字体/西文字体易缺字 Unicode 符号（▸/✓/→/•/‹/›/− 等，Data 查表键除外）
//  18) 防中文变方块：禁止绕过 F.CreateText / F.ApplyInputFont 直接向 SetFont 传入 F.GetFont()
'use strict';

const fs = require('fs');
const path = require('path');

let luaparse;
const candidates = [
  path.join(__dirname, 'node_modules', 'luaparse'),
  process.env.LUAPARSE_PATH || '',
  path.join(__dirname, '..', '..', 'haaland', 'tools', 'node_modules', 'luaparse'),
  path.join(__dirname, '..', '..', 'kkowo', 'tools', 'node_modules', 'luaparse'),
  'luaparse',
].filter(Boolean);
for (const c of candidates) {
  try {
    luaparse = require(c);
    break;
  } catch (_) {}
}
if (!luaparse) {
  console.error('找不到 luaparse，请在 Tools 目录运行 npm install luaparse');
  process.exit(2);
}

const ADDON_BASE = path.join(__dirname, '..', 'Addon');
const ALLOWED_GLOBALS = new Set([
  'kkowoUI',
  'kkowoUIDB',
  'kkowoUICharDB',
  'kkowoUIRecordDB',
  // 改名前的旧存档变量（DB.Init 里迁移后清空）
  'KkowoUIDB',
  'KkowoUICharDB',
  'SlashCmdList',
]);
const ALLOWED_GLOBAL_PREFIXES = [
  'SLASH_',
  'BINDING_HEADER_KKOWOUI_',
  'BINDING_NAME_KKOWOUI_',
];
const ALLOWED_GLOBAL_CALLS = new Set([
  'assert', 'collectgarbage', 'error', 'getmetatable', 'ipairs', 'loadstring',
  'next', 'pairs', 'pcall', 'rawequal', 'rawget', 'rawset', 'select',
  'setmetatable', 'tonumber', 'tostring', 'type', 'unpack', 'xpcall',
  'CreateFrame',
]);
const LOCAL_STDLIB_ALIAS_RE = /^(?:math|string|table|bit)_[A-Za-z0-9_]+$/;

// 规则 13：残留 EUI / ElvUI / Polestar 引用检测
const LEGACY_UI_IDENT_RE = /^(?:EllesmereUI|EllesmereUIDB|EllesmereUI_|EUI|EUI_|ElvUI|ElvDB)|Polestar/i;
const LEGACY_UI_STRING_RE = /\b(?:EllesmereUI\w*|EllesmereUIDB|ElvUI\w*|ElvDB|EUI_[A-Za-z0-9_]+)\b|Polestar/i;
const LEGACY_UI_IDENT_STRICT_RE = /^(?:EllesmereUI|EllesmereUIDB|EllesmereUI_|EUI|EUI_|ElvUI|ElvDB)/;
const POLESTAR_RE = /polestar/i;
// 规则 17：易在 zhCN（ARKai_T/HarmonyOS/SimKai）或 DaylightUI 西文字体中缺字变方块的符号
const UNSAFE_GLYPH_RE = /[\u25A0-\u25FF\u2605-\u27BF\u2190-\u21FF\u2022\u2039\u203A\u2212]/;

function isGetFontCall(node) {
  if (!node || node.type !== 'CallExpression' || !node.base) return false;
  return exprKey(node.base) === 'F.GetFont';
}

function isAllowedGlobal(name) {
  if (ALLOWED_GLOBALS.has(name)) return true;
  for (const p of ALLOWED_GLOBAL_PREFIXES) {
    if (name.startsWith(p)) return true;
  }
  return false;
}

function exprKey(node) {
  if (!node) return null;
  if (node.type === 'Identifier') return node.name;
  if (node.type === 'MemberExpression' && node.indexer === '.' && node.identifier && node.identifier.type === 'Identifier') {
    const base = exprKey(node.base);
    return base ? `${base}.${node.identifier.name}` : null;
  }
  return null;
}

function getIsSecretArg(node) {
  if (!node || node.type !== 'UnaryExpression' || node.operator !== 'not') return null;
  const call = node.argument;
  if (!call || call.type !== 'CallExpression' || !call.arguments || call.arguments.length !== 1) return null;
  const base = call.base;
  let isSecretCall = false;
  if (base && base.type === 'Identifier' && (base.name === 'IsSecret' || base.name === 'issecretvalue')) {
    isSecretCall = true;
  } else if (base && base.type === 'MemberExpression' && base.identifier && base.identifier.type === 'Identifier') {
    if (base.identifier.name === 'IsSecret' || base.identifier.name === 'issecretvalue') {
      isSecretCall = true;
    }
  }
  if (!isSecretCall) return null;
  return exprKey(call.arguments[0]);
}

function testsTargetBeforeSecret(node, targetKey) {
  if (!node || !targetKey) return false;
  if (exprKey(node) === targetKey) return true;
  if (node.type === 'UnaryExpression' && (node.operator === 'not' || node.operator === '#')) {
    return exprKey(node.argument) === targetKey;
  }
  if (node.type === 'BinaryExpression') {
    return exprKey(node.left) === targetKey || exprKey(node.right) === targetKey;
  }
  return false;
}

function flattenAndChain(node, out = []) {
  if (node && node.type === 'LogicalExpression' && node.operator === 'and') {
    flattenAndChain(node.left, out);
    flattenAndChain(node.right, out);
  } else if (node) {
    out.push(node);
  }
  return out;
}

function isGetModuleCall(node) {
  if (!node || node.type !== 'CallExpression' || !node.base) return false;
  const b = node.base;
  if (b.type === 'MemberExpression' && b.identifier && b.identifier.type === 'Identifier' && b.identifier.name === 'GetModule') {
    return true;
  }
  return false;
}

function getStringLiteralValue(node) {
  if (!node || node.type !== 'StringLiteral') return null;
  if (typeof node.value === 'string') return node.value;
  if (typeof node.raw === 'string') {
    return node.raw.replace(/^(['"])(.*)\1$/s, '$2');
  }
  return null;
}

const FORBIDDEN_BLIZZ_WRITES = new Set([
  'WorldMapFrame',
  'SuperTrackedFrame',
  'GameTooltip',
  'CharacterFrame',
  'MacroFrame',
  'BuffFrame',
  'DebuffFrame',
  'C_AddOnProfiler',
]);

function walkLua(dir, out = []) {
  for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, ent.name);
    if (ent.isDirectory()) {
      if (ent.name === 'Vendor') continue;
      walkLua(full, out);
    } else if (ent.name.endsWith('.lua')) {
      out.push(full);
    }
  }
  return out;
}

function collectAddonFiles(baseDir = ADDON_BASE) {
  const out = [];
  if (!fs.existsSync(baseDir)) return out;
  for (const ent of fs.readdirSync(baseDir, { withFileTypes: true })) {
    if (ent.isDirectory() && ent.name.startsWith('kkowoUI')) {
      walkLua(path.join(baseDir, ent.name), out);
    }
  }
  return out.sort();
}

function collectTocFiles(baseDir = ADDON_BASE) {
  const out = [];
  if (!fs.existsSync(baseDir)) return out;
  for (const ent of fs.readdirSync(baseDir, { withFileTypes: true })) {
    if (ent.isDirectory() && ent.name.startsWith('kkowoUI')) {
      const dir = path.join(baseDir, ent.name);
      for (const f of fs.readdirSync(dir)) {
        if (f.endsWith('.toc')) out.push(path.join(dir, f));
      }
    }
  }
  return out.sort();
}

function checkRepoIsolation(baseDir = ADDON_BASE) {
  const errors = [];
  const warnings = [];
  if (!fs.existsSync(baseDir)) return { errors, warnings };
  for (const ent of fs.readdirSync(baseDir, { withFileTypes: true })) {
    if (ent.isDirectory() && /^DaylightUI/i.test(ent.name)) {
      errors.push(`Addon/${ent.name}: 严禁将 DaylightUI 目录复制进 kkowoUI Git 仓库（违反 LICENSE 合规边界）`);
    }
  }
  // 检查整个仓库中是否误复制了 DaylightUI 的 tests/stub.lua
  const repoRoot = path.dirname(baseDir);
  const suspectStub = path.join(repoRoot, 'Tools', 'tests', 'stub.lua');
  if (fs.existsSync(suspectStub)) {
    errors.push('Tools/tests/stub.lua: 严禁将 DaylightUI 的 tests/stub.lua 复制进 kkowoUI 仓库，请按路径引用本地 D:\\code\\wow\\DaylightUI');
  }
  return { errors, warnings };
}

function checkTocSource(tocPath, src, baseDir = ADDON_BASE) {
  const rel = path.relative(baseDir, tocPath);
  const pkgName = path.basename(path.dirname(tocPath));
  const errors = [];
  const warnings = [];
  const lines = src.split(/\r?\n/);
  let title = null;
  let category = null;
  let group = null;
  const listedLua = [];

  lines.forEach((raw, idx) => {
    const ln = raw.trim();
    const lineNo = idx + 1;
    if (!ln) return;
    if (ln.startsWith('##')) {
      const mTitle = ln.match(/^##\s*Title:\s*(.+)$/);
      if (mTitle) title = mTitle[1].trim();
      const mCat = ln.match(/^##\s*Category:\s*(.+)$/);
      if (mCat) category = mCat[1].trim();
      const mGrp = ln.match(/^##\s*Group:\s*(.+)$/);
      if (mGrp) group = mGrp[1].trim();
      if (/\b(?:EllesmereUI\w*|ElvUI\w*|Polestar\w*)\b/i.test(ln)) {
        errors.push(`${rel}:${lineNo}: .toc 元数据残留禁止的 EUI/ElvUI/Polestar 依赖或说明`);
      }
      if (/^##\s*(?:RequiredDeps|Dependencies|OptionalDeps|Deps):/i.test(ln) && /\bAuctionator\b/i.test(ln)) {
        errors.push(`${rel}:${lineNo}: .toc 依赖中禁止残留已停用的 Auctionator`);
      }
      return;
    }
    if (ln.startsWith('#')) return;
    const cleanRel = ln.replace(/\s*\[.*\]\s*$/, '').trim();
    if (!cleanRel) return;
    if (/polestar/i.test(cleanRel)) {
      errors.push(`${rel}:${lineNo}: .toc 禁止加载已退役的 Polestar 文件 ${cleanRel}`);
    }
    const targetFile = path.join(path.dirname(tocPath), cleanRel.replace(/\\/g, path.sep));
    if (!fs.existsSync(targetFile)) {
      errors.push(`${rel}:${lineNo}: .toc 引用了不存在的文件 ${cleanRel}`);
    }
    if (cleanRel.toLowerCase().endsWith('.lua')) {
      listedLua.push(cleanRel.replace(/\\/g, '/'));
    }
  });

  if (!title) {
    errors.push(`${rel}: 缺少 ## Title 字段`);
  } else if (!/\(DaylightUI Plugin\)$/.test(title)) {
    errors.push(`${rel}: ## Title 必须以 "(DaylightUI Plugin)" 结尾，当前为: ${title}`);
  }
  if (category !== 'DaylightUI Plugins') {
    errors.push(`${rel}: 必须声明 ## Category: DaylightUI Plugins`);
  }
  if (group !== pkgName) {
    errors.push(`${rel}: 必须声明 ## Group: ${pkgName}`);
  }
  if (pkgName === 'kkowoUI' && listedLua.length > 0 && listedLua[0] !== 'Core/LocaleFix.lua') {
    errors.push(`${rel}: Core/LocaleFix.lua 必须列在 kkowoUI.toc 首个 Lua 加载位（当前首位为 ${listedLua[0]}）`);
  }
  return { errors, warnings };
}

function checkTocFile(tocPath, baseDir = ADDON_BASE) {
  const src = fs.readFileSync(tocPath, 'utf8');
  return checkTocSource(tocPath, src, baseDir);
}

function checkSource(src, rel) {
  const errors = [];
  const warnings = [];
  let ast;
  try {
    ast = luaparse.parse(src, { luaVersion: '5.1', locations: true, scope: true });
  } catch (e) {
    errors.push(`${rel}: 语法错误 ${e.message}`);
    return { errors, warnings };
  }

  const topLocals = new Map();
  let topLocalCount = 0;

  for (const stmt of ast.body) {
    if (stmt.type === 'LocalStatement') {
      for (const v of stmt.variables) {
        topLocalCount++;
        if (!topLocals.has(v.name)) topLocals.set(v.name, v.loc.start.line);
      }
    } else if (stmt.type === 'FunctionDeclaration' && stmt.isLocal && stmt.identifier) {
      topLocalCount++;
      if (!topLocals.has(stmt.identifier.name)) topLocals.set(stmt.identifier.name, stmt.loc.start.line);
    }
  }
  if (topLocalCount > 150) {
    warnings.push(`${rel}: 顶层 local 达到 ${topLocalCount} 个（建议 < 150，Lua 上限 200）`);
  }

  const scopes = [new Set()];
  const hasLocal = (name) => {
    for (let i = scopes.length - 1; i >= 0; i--) {
      if (scopes[i].has(name)) return true;
    }
    return false;
  };
  const originMaps = new WeakMap();
  const declareLocal = (name, origin) => {
    const top = scopes[scopes.length - 1];
    top.add(name);
    let m = originMaps.get(top);
    if (!m) { m = new Map(); originMaps.set(top, m); }
    m.set(name, origin || 'unknown');
  };
  const originOfLocal = (name) => {
    for (let i = scopes.length - 1; i >= 0; i--) {
      if (scopes[i].has(name)) {
        const m = originMaps.get(scopes[i]);
        return (m && m.get(name)) || 'unknown';
      }
    }
    return null;
  };
  const OWN_CALLS = new Set(['setmetatable', 'CreateFrame']);
  function originOf(expr) {
    if (!expr) return 'unknown';
    switch (expr.type) {
      case 'TableConstructorExpression':
      case 'VarargLiteral':
      case 'FunctionDeclaration':
        return 'own';
      case 'Identifier': {
        if (expr.name === '_G') return 'foreign';
        const o = originOfLocal(expr.name);
        return o === null ? 'foreign' : o;
      }
      case 'MemberExpression':
      case 'IndexExpression': {
        let base = expr;
        let first = null;
        while (base && (base.type === 'MemberExpression' || base.type === 'IndexExpression')) {
          if (base.type === 'MemberExpression' && base.identifier) first = base.identifier.name;
          base = base.base;
        }
        if (base && base.type === 'Identifier' && (base.name === '_G' || originOfLocal(base.name) === null)
          && first && /^kkowoUI/.test(first) && base.name === '_G') return 'own';
        if (base && base.type === 'Identifier' && base.name === 'SlashCmdList' && originOfLocal('SlashCmdList') === null) return 'own';
        return originOf(base);
      }
      case 'CallExpression': {
        const b = expr.base;
        if (b && b.type === 'Identifier' && OWN_CALLS.has(b.name)) return 'own';
        if (b && b.type === 'MemberExpression' && b.identifier && b.identifier.name === 'CreateFrame') return 'own';
        if (b && (b.type === 'MemberExpression') && originOf(b) === 'own') return 'own';
        return 'unknown';
      }
      case 'LogicalExpression': {
        const l = originOf(expr.left);
        const r = originOf(expr.right);
        if (l === 'foreign' || r === 'foreign') return 'foreign';
        if (l === 'own' && r === 'own') return 'own';
        return 'unknown';
      }
      default:
        return 'unknown';
    }
  }
  const srcLines = src.split(/\r?\n/);
  const hasAllowOverride = (line) => {
    const cur = srcLines[line - 1] || '';
    const prev = srcLines[line - 2] || '';
    return /kk-allow-override:/.test(cur) || /kk-allow-override:/.test(prev);
  };
  const POLESTAR_INTEROP_FILES = new Set([
    'kkowoUI/Core/Init.lua',
    'kkowoUI/QoL/PolishAndAudio.lua',
    'kkowoUI_Integrations/PatchAndGuard.lua',
  ]);
  const isPolestarAllowed = (line) => {
    const normRel = String(rel || '').replace(/\\/g, '/');
    const cur = srcLines[line - 1] || '';
    if (normRel === 'kkowoUI/Core/DB.lua' && /kk-allow-migration:/.test(cur)) return true;
    if (POLESTAR_INTEROP_FILES.has(normRel) && /kk-allow-polestar-interop:/.test(cur)) return true;
    return false;
  };
  const ALLOWED_G_FIELDS = new Set(['ClickCastFrames', 'BINDING_NAME_DAYLIGHTJUNKDROP_DROP']);
  const isAllowedGField = (n) => isAllowedGlobal(n) || ALLOWED_G_FIELDS.has(n) || /^kkowoUI/.test(n);
  const normRelPath = String(rel || '').replace(/\\/g, '/');
  const isDataLookupFile = normRelPath.includes('/Data/');

  function visit(node, inLookupKey = false) {
    if (!node || typeof node !== 'object') return;
    if (Array.isArray(node)) {
      for (const item of node) visit(item, inLookupKey);
      return;
    }

    switch (node.type) {
      case 'TableKey': {
        visit(node.key, isDataLookupFile);
        visit(node.value, false);
        return;
      }
      case 'LocalStatement':
        if (node.variables && node.variables.length === 1 && node.init && node.init.length === 1) {
          const rhs = node.init[0];
          if (rhs && rhs.type === 'CallExpression' && rhs.base && rhs.base.type === 'MemberExpression'
            && rhs.base.identifier && rhs.base.identifier.type === 'Identifier'
            && (rhs.base.identifier.name === 'GetRegions' || rhs.base.identifier.name === 'GetChildren')) {
            errors.push(`${rel}:${rhs.loc.start.line}: ${rhs.base.identifier.name}() 返回多值，禁止裸赋给单个 local（应写成 { ...:${rhs.base.identifier.name}() }）`);
          }
        }
        visit(node.init);
        node.variables.forEach((v, i) => {
          const init = node.init ? node.init[i] : null;
          declareLocal(v.name, init ? originOf(init) : 'own');
        });
        return;

      case 'CallExpression': {
        if (node.base && node.base.type === 'Identifier') {
          const fnName = node.base.name;
          if (!hasLocal(fnName) && !ALLOWED_GLOBAL_CALLS.has(fnName)) {
            errors.push(`${rel}:${node.loc.start.line}: 调用了未声明的全局函数 ${fnName}()（疑似拼写错误或漏声明 local）`);
          }
        }
        // 规则 9：CreateTexture / CreateFontString / SetDrawLayer sublevel [-8, 7]
        if (node.base && node.base.type === 'MemberExpression' && node.base.indexer === ':'
          && node.base.identifier && node.base.identifier.type === 'Identifier') {
          const mName = node.base.identifier.name;
          const subIdx = (mName === 'CreateTexture' || mName === 'CreateFontString') ? 3
            : (mName === 'SetDrawLayer' ? 1 : -1);
          if (subIdx >= 0 && node.arguments && node.arguments.length > subIdx) {
            const subArg = node.arguments[subIdx];
            let subVal = null;
            if (subArg.type === 'NumericLiteral') {
              subVal = subArg.value;
            } else if (subArg.type === 'UnaryExpression' && subArg.operator === '-'
              && subArg.argument && subArg.argument.type === 'NumericLiteral') {
              subVal = -subArg.argument.value;
            }
            if (subVal !== null && (subVal < -8 || subVal > 7)) {
              errors.push(`${rel}:${node.loc.start.line}: ${mName}() 的 sublevel=${subVal} 越界（WoW 引擎要求严格在 -8..7 之间）`);
            }
          }
          // 规则 18：禁止直接 x:SetFont(F.GetFont(), ...)
          if (mName === 'SetFont' && node.arguments && node.arguments.length >= 1 && isGetFontCall(node.arguments[0])) {
            errors.push(`${rel}:${node.loc.start.line}: 禁止直接向 SetFont 传入 F.GetFont()（localFont=false 时西文字体无中文将显示方块；请改用 F.CreateText 或 F.ApplyInputFont）`);
          }
        }
        // 规则 18：禁止 pcall(x.SetFont, x, F.GetFont(), ...)
        if (node.base && node.base.type === 'Identifier' && node.base.name === 'pcall'
          && node.arguments && node.arguments.length >= 3) {
          const fnArg = node.arguments[0];
          const isSetFontRef = fnArg && fnArg.type === 'MemberExpression'
            && fnArg.identifier && fnArg.identifier.type === 'Identifier' && fnArg.identifier.name === 'SetFont';
          if (isSetFontRef && isGetFontCall(node.arguments[2])) {
            errors.push(`${rel}:${node.loc.start.line}: 禁止通过 pcall 直接向 SetFont 传入 F.GetFont()（请改用 F.CreateText 或 F.ApplyInputFont）`);
          }
        }
        visit(node.base);
        visit(node.arguments);
        return;
      }

      case 'FunctionDeclaration': {
        if (node.isLocal && node.identifier) {
          declareLocal(node.identifier.name, 'own');
        } else if (!node.isLocal && node.identifier) {
          if (node.identifier.type === 'Identifier') {
            const n = node.identifier.name;
            if (!hasLocal(n) && !isAllowedGlobal(n)) {
              errors.push(`${rel}:${node.loc.start.line}: 声明了全局函数 ${n}`);
            }
          }
        }
        scopes.push(new Set());
        if (node.identifier && node.identifier.type === 'MemberExpression' && node.identifier.indexer === ':') {
          declareLocal('self', 'own');
        }
        for (const p of node.parameters || []) {
          if (p.type === 'Identifier') declareLocal(p.name, 'param');
        }
        visit(node.body);
        scopes.pop();
        return;
      }

      case 'AssignmentStatement': {
        for (const v of node.variables) {
          if (v.type === 'Identifier') {
            const n = v.name;
            if (n === 'DAMAGE_TEXT_FONT') {
              errors.push(`${rel}:${v.loc.start.line}: 禁止写入全局 DAMAGE_TEXT_FONT（伤害数字字体由 DaylightUI 原生接管）`);
            } else if (!hasLocal(n) && !isAllowedGlobal(n)) {
              errors.push(`${rel}:${v.loc.start.line}: 写入全局变量 ${n}`);
            }
          } else if (v.type === 'MemberExpression' || v.type === 'IndexExpression') {
            let base = v.base;
            while (base && (base.type === 'MemberExpression' || base.type === 'IndexExpression')) {
              base = base.base;
            }
            if (base && base.type === 'Identifier' && FORBIDDEN_BLIZZ_WRITES.has(base.name)) {
              errors.push(`${rel}:${v.loc.start.line}: 禁止直接向暴雪全局框体/表 ${base.name} 写字段`);
            }
            const line = v.loc.start.line;
            const key = (v.type === 'MemberExpression' && v.identifier && v.identifier.type === 'Identifier')
              ? v.identifier.name
              : (v.type === 'IndexExpression' ? getStringLiteralValue(v.index) : null);
            if (key === 'DAMAGE_TEXT_FONT' && v.base && v.base.type === 'Identifier' && v.base.name === '_G') {
              errors.push(`${rel}:${line}: 禁止写入全局 _G.DAMAGE_TEXT_FONT（伤害数字字体由 DaylightUI 原生接管）`);
            } else if (key && v.base && v.base.type === 'Identifier' && v.base.name === '_G'
              && !isAllowedGField(key) && !hasAllowOverride(line)) {
              errors.push(`${rel}:${line}: 禁止改写全局 _G.${key}（替换暴雪/他人全局会污染调用链；确需如此请加注释 -- kk-allow-override: 原因）`);
            }
            const idx = node.variables.indexOf(v);
            const rhs = node.init ? node.init[idx] : null;
            const rhsIsFn = rhs && (rhs.type === 'FunctionDeclaration' || rhs.type === 'Identifier' || rhs.type === 'MemberExpression');
            const baseIsG = v.base && v.base.type === 'Identifier' && v.base.name === '_G';
            const baseIsSlash = v.base && ((v.base.type === 'Identifier' && v.base.name === 'SlashCmdList')
              || (v.base.type === 'MemberExpression' && v.base.base && v.base.base.type === 'Identifier'
                && v.base.base.name === '_G' && v.base.identifier && v.base.identifier.name === 'SlashCmdList'));
            if (key && /^[A-Z]/.test(key) && rhsIsFn && v.base && !baseIsG && !baseIsSlash) {
              const o = originOf(v.base);
              if ((o === 'foreign' || o === 'param') && !hasAllowOverride(line)) {
                errors.push(`${rel}:${line}: 疑似替换外来对象的方法 .${key}（会污染暴雪/他人调用链；确需如此请加注释 -- kk-allow-override: 原因）`);
              }
            }
            visit(v);
          }
        }
        visit(node.init);
        return;
      }

      case 'ForNumericStatement':
        visit(node.start); visit(node.end); visit(node.step);
        scopes.push(new Set([node.variable.name]));
        visit(node.body);
        scopes.pop();
        return;

      case 'ForGenericStatement':
        visit(node.iterators);
        scopes.push(new Set(node.variables.map((v) => v.name)));
        visit(node.body);
        scopes.pop();
        return;

      case 'DoStatement':
      case 'WhileStatement':
      case 'IfClause':
      case 'ElseifClause':
      case 'ElseClause':
        scopes.push(new Set());
        visit(node.condition);
        visit(node.body);
        scopes.pop();
        return;

      case 'RepeatStatement':
        scopes.push(new Set());
        visit(node.body);
        visit(node.condition);
        scopes.pop();
        return;

      case 'LogicalExpression': {
        if (node.operator === 'and') {
          const chain = flattenAndChain(node);
          for (let j = 1; j < chain.length; j++) {
            const targetKey = getIsSecretArg(chain[j]);
            if (targetKey) {
              for (let i = 0; i < j; i++) {
                if (testsTargetBeforeSecret(chain[i], targetKey)) {
                  errors.push(`${rel}:${chain[j].loc.start.line}: 机密值判断顺序倒置，应先判 not F.IsSecret(${targetKey}) 再判 ${targetKey}`);
                  break;
                }
              }
            }
          }
          for (const item of chain) visit(item);
          return;
        }
        visit(node.left);
        visit(node.right);
        return;
      }

      case 'MemberExpression': {
        const prop = node.identifier && node.identifier.type === 'Identifier' ? node.identifier.name : null;
        if (node.base && node.base.type === 'Identifier' && !hasLocal(node.base.name) && prop) {
          if (node.base.name === 'table' && (prop === 'unpack' || prop === 'pack')) {
            errors.push(`${rel}:${node.loc.start.line}: 禁止使用 Lua 5.2+ 的 table.${prop}（WoW 5.1 请改用 unpack）`);
          } else if (node.base.name === 'bit32') {
            errors.push(`${rel}:${node.loc.start.line}: 禁止使用 Lua 5.2 的 bit32.${prop}（WoW 5.1 请改用 bit 库）`);
          }
        }
        // 规则 12：禁止使用 DaylightUI 内部字段
        if (prop === 'ClipLike') {
          errors.push(`${rel}:${node.loc.start.line}: 禁止使用 DaylightUI 内部字段 Style.ClipLike（只允许使用 API.md 公开接口）`);
        }
        if (prop === 'cost') {
          errors.push(`${rel}:${node.loc.start.line}: 禁止访问内部字段 .cost（疑似依赖 DaylightUI f.cost；若为业务字段请改用 manaCost / sellPrice 等明确命名）`);
        }
        if (prop === 'ns' && isGetModuleCall(node.base)) {
          const modArg = node.base.arguments && node.base.arguments[0] ? getStringLiteralValue(node.base.arguments[0]) : '';
          errors.push(`${rel}:${node.loc.start.line}: 禁止访问 DaylightUI 内部模块表 GetModule("${modArg}").ns（只允许使用 API.md 公开接口）`);
        }
        if (prop && (LEGACY_UI_IDENT_STRICT_RE.test(prop) || (POLESTAR_RE.test(prop) && !isPolestarAllowed(node.loc.start.line)))) {
          errors.push(`${rel}:${node.loc.start.line}: 禁止残留旧框架/未授权 Polestar 引用 .${prop}`);
        }
        visit(node.base);
        return;
      }

      case 'StringLiteral': {
        const val = getStringLiteralValue(node);
        if (val && (LEGACY_UI_STRING_RE.test(val) && !(POLESTAR_RE.test(val) && !/\b(?:EllesmereUI\w*|EllesmereUIDB|ElvUI\w*|ElvDB|EUI_[A-Za-z0-9_]+)\b/.test(val) && isPolestarAllowed(node.loc.start.line)))) {
          errors.push(`${rel}:${node.loc.start.line}: 字符串中残留禁止的旧框架/未授权 Polestar 引用 "${val}"`);
        }
        if (val && !inLookupKey) {
          const mGlyph = val.match(UNSAFE_GLYPH_RE);
          if (mGlyph) {
            const ch = mGlyph[0];
            const cp = ch.codePointAt(0).toString(16).toUpperCase().padStart(4, '0');
            errors.push(`${rel}:${node.loc.start.line}: 字符串含易缺字方块符号 "${ch}" (U+${cp})，中/西文字体可能渲染为方块乱码（请改用贴图图标或 ASCII 符号）`);
          }
        }
        return;
      }

      case 'Identifier': {
        const name = node.name;
        if (LEGACY_UI_IDENT_STRICT_RE.test(name) || (POLESTAR_RE.test(name) && !isPolestarAllowed(node.loc.start.line))) {
          errors.push(`${rel}:${node.loc.start.line}: 禁止残留旧框架/未授权 Polestar 标识符 ${name}`);
        }
        if (!hasLocal(name) && name === 'bit32') {
          errors.push(`${rel}:${node.loc.start.line}: 禁止使用 Lua 5.2 的 bit32（WoW 5.1 请改用 bit 库）`);
        } else if (!hasLocal(name) && topLocals.has(name) && node.loc.start.line < topLocals.get(name)) {
          errors.push(`${rel}:${node.loc.start.line}: 在 local ${name}（第 ${topLocals.get(name)} 行）声明之前使用了它`);
        } else if (!hasLocal(name) && LOCAL_STDLIB_ALIAS_RE.test(name)) {
          errors.push(`${rel}:${node.loc.start.line}: 读取了未声明的本地别名 ${name}`);
        }
        return;
      }

      default:
        for (const k of Object.keys(node)) {
          if (k === 'loc' || k === 'range' || k === 'type' || k === 'isLocal') continue;
          if (node.type === 'MemberExpression' && k === 'identifier') continue;
          if (node.type === 'TableKeyString' && k === 'key') continue;
          visit(node[k]);
        }
    }
  }

  visit(ast.body);
  return { errors, warnings };
}

function checkFile(filePath, baseDir = ADDON_BASE) {
  const rel = path.relative(baseDir, filePath);
  const src = fs.readFileSync(filePath, 'utf8');
  return checkSource(src, rel);
}

function runSelfTest() {
  const cases = [
    {
      name: '拦截 Style.ClipLike',
      src: 'local Style = {}\nStyle.ClipLike(a, b)\n',
      expectErr: /ClipLike/,
    },
    {
      name: '拦截 f.cost',
      src: 'local function x(f) return f.cost end\n',
      expectErr: /\.cost/,
    },
    {
      name: '拦截 GetModule("UnitFrames").ns',
      src: 'local u = _G.DaylightUI:GetModule("UnitFrames").ns.CastBar\n',
      expectErr: /GetModule\("UnitFrames"\)\.ns/,
    },
    {
      name: '拦截残留 EllesmereUI / EUI / ElvUI',
      src: 'local a = _G.EllesmereUI\nlocal b = _G.ElvUI\nlocal c = _G.EUI_Foo\n',
      expectErr: /旧框架/,
    },
    {
      name: '拦截未授权 Polestar 引用（规则 13）',
      src: 'local ps = _G.Polestar\nlocal s = "Polestar_Nav"\n',
      expectErr: /Polestar/,
    },
    {
      name: '白名单文件带标注的轻量 Polestar 互操作通过',
      rel: 'kkowoUI_Integrations/PatchAndGuard.lua',
      src: 'local ps = _G.Polestar -- kk-allow-polestar-interop: 只读巡检\nlocal ok = type(ps) == "table" and ps._kkowoNavOpt == true\n',
      expectErr: null,
    },
    {
      name: '拦截写入 DAMAGE_TEXT_FONT',
      src: '_G.DAMAGE_TEXT_FONT = "Fonts\\\\ARKai_C.ttf"\n',
      expectErr: /DAMAGE_TEXT_FONT/,
    },
    {
      name: '拦截易缺字方块符号（规则 17）',
      src: 'local s = "▸"\nlocal t = "✓"\n',
      expectErr: /方块符号/,
    },
    {
      name: '拦截裸 SetFont(F.GetFont())（规则 18）',
      src: 'local F = _G.kkowoUI\nlocal function f(eb) eb:SetFont(F.GetFont(), 12, "") end\n',
      expectErr: /F\.GetFont/,
    },
    {
      name: '合法 DaylightUI.API 代码通过',
      src: 'local DUI = _G.DaylightUI\nlocal API = DUI and DUI.API\nlocal me = API and API.For("kkowoUI")\nlocal function ok(f) return f and f.manaCost end\n',
      expectErr: null,
    },
  ];
  let failed = 0;
  for (const tc of cases) {
    const { errors } = checkSource(tc.src, tc.rel || 'selftest.lua');
    if (tc.expectErr) {
      if (!errors.some((e) => tc.expectErr.test(e))) {
        console.error('SELFTEST FAIL:', tc.name, '未命中预期报错，实际:', errors);
        failed++;
      } else {
        console.log('SELFTEST PASS:', tc.name);
      }
    } else if (errors.length > 0) {
      console.error('SELFTEST FAIL:', tc.name, '误报:', errors);
      failed++;
    } else {
      console.log('SELFTEST PASS:', tc.name);
    }
  }
  const badToc = checkTocSource(
    path.join(ADDON_BASE, 'kkowoUI', 'kkowoUI.toc'),
    '## Interface: 16001\n## Title: kkowoUI\n## Dependencies: EllesmereUI\n'
  );
  if (!badToc.errors.some((e) => e.includes('(DaylightUI Plugin)')) || !badToc.errors.some((e) => e.includes('EUI/ElvUI'))) {
    console.error('SELFTEST FAIL: .toc 规则未命中:', badToc.errors);
    failed++;
  } else {
    console.log('SELFTEST PASS: .toc Title 后缀与 EUI 依赖拦截');
  }
  process.exit(failed > 0 ? 1 : 0);
}

if (require.main === module) {
  if (process.argv.includes('--selftest')) {
    runSelfTest();
  }
  const files = collectAddonFiles();
  const tocs = collectTocFiles();
  let totalErrors = 0;
  let totalWarnings = 0;

  const iso = checkRepoIsolation();
  for (const e of iso.errors) { console.error('ERROR', e); totalErrors++; }
  for (const w of iso.warnings) { console.warn('WARN ', w); totalWarnings++; }

  for (const t of tocs) {
    const { errors, warnings } = checkTocFile(t);
    for (const e of errors) { console.error('ERROR', e); totalErrors++; }
    for (const w of warnings) { console.warn('WARN ', w); totalWarnings++; }
  }
  for (const f of files) {
    const { errors, warnings } = checkFile(f);
    for (const e of errors) { console.error('ERROR', e); totalErrors++; }
    for (const w of warnings) { console.warn('WARN ', w); totalWarnings++; }
  }
  console.log(`\n检查完成：${tocs.length} 个 .toc + ${files.length} 个 Lua 文件，${totalErrors} 个错误，${totalWarnings} 个警告`);
  process.exit(totalErrors > 0 ? 1 : 0);
}

module.exports = { checkFile, checkSource, checkTocFile, checkTocSource, checkRepoIsolation, collectAddonFiles, collectTocFiles };
