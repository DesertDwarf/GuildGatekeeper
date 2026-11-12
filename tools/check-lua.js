// Guild Guardian dev check: parses every addon Lua file and lists the globals
// each file references, so typos (which Lua treats as nil globals) stand out.
//
//   cd tools && npm install && node check-lua.js
//
// Exit code 1 if any file fails to parse. Review the globals list by eye: every
// name should be a WoW API, a Lua builtin, or one of ours (GuildGuardian*,
// SLASH_GUILDGUARDIAN*). An unexpected name is usually a misspelled local or a
// local used above its declaration.
const fs = require('fs');
const path = require('path');
const luaparse = require('luaparse');

const addonDir = path.join(__dirname, '..', 'GuildGuardian');
const files = fs.readdirSync(addonDir).filter((f) => f.endsWith('.lua')).sort();
let failed = 0;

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
  const globals = new Set();
  (function walk(n) {
    if (!n || typeof n !== 'object') return;
    if (Array.isArray(n)) { n.forEach(walk); return; }
    if (n.type === 'Identifier' && n.isLocal === false) globals.add(n.name);
    for (const k of Object.keys(n)) walk(n[k]);
  })(ast);
  console.log(`OK   ${file}\n     globals: ${[...globals].sort().join(' ')}`);
}

process.exit(failed ? 1 : 0);
