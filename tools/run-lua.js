// Runs a Lua file in fengari (Lua 5.3 VM in JS): node runlua.js file.lua
const fs = require('fs');
const { lua, lauxlib, lualib, to_luastring } = require('fengari');
const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);
const src = fs.readFileSync(process.argv[2]);
if (lauxlib.luaL_loadbuffer(L, src, null, to_luastring('test')) !== 0 || lua.lua_pcall(L, 0, 0, 0) !== 0) {
  console.log('ERROR:', lua.lua_tojsstring(L, -1));
  process.exit(1);
}
