// Guild Gatekeeper dev check: parses every addon Lua file and lists the globals
// each file references, so typos (which Lua treats as nil globals) stand out.
//
//   cd tools && npm install && node check-lua.js
//
// Exit code 1 if any file fails to parse. Review the globals list by eye: every
// name should be a WoW API, a Lua builtin, or one of ours (GuildGatekeeper*,
// SLASH_GUILDGATEKEEPER*). An unexpected name is usually a misspelled local or a
// local used above its declaration.
const fs = require('fs');
const path = require('path');
const luaparse = require('luaparse');
const { limits, MAX_LOCALS, MAX_UPVALUES } = require('./lua-limits');
const { lua, lauxlib, to_luastring } = require('fengari');

// Compile with a real Lua compiler too (fengari, Lua 5.3): catches compile
// errors luaparse accepts. Lua 5.1's 60-upvalue limit is checked separately
// (lua-limits.js), since 5.3 allows 255.
function compileError(file, src) {
  const L = lauxlib.luaL_newstate();
  if (lauxlib.luaL_loadbuffer(L, to_luastring(src), null, to_luastring('@' + file)) === 0) return null;
  return lua.lua_tojsstring(L, -1);
}

const addonDir = path.join(__dirname, '..', 'GuildGatekeeper');
const files = fs.readdirSync(addonDir).filter((f) => f.endsWith('.lua')).sort();
let failed = 0;
const badEscapes = [];
const earlyUses = [];
const overLimit = [];
const nearLimit = [];

for (const file of files) {
  const src = fs.readFileSync(path.join(addonDir, file), 'utf8');
  let ast;
  try {
    ast = luaparse.parse(src, { luaVersion: '5.1', scope: true });
  } catch (e) {
    failed++;
    console.log(`FAIL ${file}: ${e.message}`);
    continue;
  }
  const compileErr = compileError(file, src);
  if (compileErr) {
    failed++;
    console.log(`FAIL ${compileErr}`);
    continue;
  }
  const globals = new Set();
  (function walk(n) {
    if (!n || typeof n !== 'object') return;
    if (Array.isArray(n)) { n.forEach(walk); return; }
    if (n.type === 'Identifier' && n.isLocal === false) globals.add(n.name);
    // Unknown escapes like "\A" are legal Lua but silently drop the backslash,
    // which breaks Windows-style texture paths (write "Interface\\Foo").
    // Pairs of backslashes are removed first so "\\A" isn't flagged.
    if (n.type === 'StringLiteral' && typeof n.raw === 'string' && !n.raw.startsWith('[')) {
      const bad = n.raw.replace(/\\\\/g, '').match(/\\[^abfnrtvz"'\r\n0-9x]/);
      if (bad) { badEscapes.push(`${file}: ${n.raw}`); }
    }
    for (const k of Object.keys(n)) walk(n[k]);
  })(ast);
  // A global with the same name as a file-level local is a local used above
  // its declaration (it reads nil at run time; 2026-11-15 FilterStore).
  const fileLocals = new Set();
  for (const st of ast.body) {
    if (st.type === 'LocalStatement') st.variables.forEach((v) => fileLocals.add(v.name));
    if (st.type === 'FunctionDeclaration' && st.isLocal && st.identifier) fileLocals.add(st.identifier.name);
  }
  for (const name of globals) if (fileLocals.has(name)) earlyUses.push(`${file}: ${name}`);
  for (const f of limits(ast)) {
    const where = `${file}:${f.line} ${f.name}`;
    if (f.maxLocals > MAX_LOCALS) overLimit.push(`${where}: ${f.maxLocals} locals (max ${MAX_LOCALS})`);
    else if (f.maxLocals > MAX_LOCALS - 20) nearLimit.push(`${where}: ${f.maxLocals} locals (max ${MAX_LOCALS})`);
    if (f.upvalues > MAX_UPVALUES) overLimit.push(`${where}: ${f.upvalues} upvalues (max ${MAX_UPVALUES})`);
    else if (f.upvalues > MAX_UPVALUES - 8) nearLimit.push(`${where}: ${f.upvalues} upvalues (max ${MAX_UPVALUES})`);
  }
  console.log(`OK   ${file}\n     globals: ${[...globals].sort().join(' ')}`);
}

for (const b of badEscapes) console.log(`ESCAPE ${b}`);
for (const u of earlyUses) console.log(`EARLY  ${u} (local used above its declaration)`);
for (const l of nearLimit) console.log(`NEAR   ${l}`);
for (const l of overLimit) console.log(`LIMIT  ${l} - the file won't load in game`);
process.exit(failed || badEscapes.length || earlyUses.length || overLimit.length ? 1 : 0);
