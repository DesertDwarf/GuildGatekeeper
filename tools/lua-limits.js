// Lua 5.1 (WoW) compile-time limits that our desktop runner (fengari) does
// not enforce: at most 200 active locals per function (the file's main chunk
// counts as one) and at most 60 upvalues per function. Exceeding either makes
// the whole file fail to load in game ("main function has more than 200 local
// variables", 2026-12-08).
//
// limits(ast) -> [{ line, name, maxLocals, upvalues }] for every function.
const MAX_LOCALS = 200;
const MAX_UPVALUES = 60;

function limits(ast) {
  const out = [];
  let fn = null;

  function enterFunction(line, name, params) {
    fn = { parent: fn, blocks: [new Map()], active: 0, maxLocals: 0, upvalues: new Set(), line, name };
    for (const p of params || []) if (p.type === 'Identifier') declare(p.name);
  }
  function leaveFunction() {
    out.push({ line: fn.line, name: fn.name, maxLocals: fn.maxLocals, upvalues: fn.upvalues.size });
    fn = fn.parent;
  }
  function declare(name) {
    fn.blocks[fn.blocks.length - 1].set(name, {});
    fn.active++;
    if (fn.active > fn.maxLocals) fn.maxLocals = fn.active;
  }
  function enterBlock() { fn.blocks.push(new Map()); fn.blockSizes = fn.blockSizes || []; fn.blockSizes.push(fn.active); }
  function leaveBlock() { fn.blocks.pop(); fn.active = fn.blockSizes.pop(); }
  function lookup(f, name) {
    for (let i = f.blocks.length - 1; i >= 0; i--) {
      const d = f.blocks[i].get(name);
      if (d) return d;
    }
    return null;
  }
  function reference(name) {
    if (lookup(fn, name)) return;
    const chain = [fn];
    for (let f = fn.parent; f; f = f.parent) {
      const d = lookup(f, name);
      if (d) { for (const c of chain) c.upvalues.add(d); return; }
      chain.push(f);
    }
  }

  function block(stmts) { enterBlock(); stmts.forEach(stmt); leaveBlock(); }
  function funcBody(n, name) {
    enterFunction(n.loc ? n.loc.start.line : 0, name, n.parameters);
    n.body.forEach(stmt);
    leaveFunction();
  }
  function nameOf(id) {
    if (!id) return '(anonymous)';
    if (id.type === 'Identifier') return id.name;
    if (id.type === 'MemberExpression') return `${nameOf(id.base)}${id.indexer}${id.identifier.name}`;
    return '(anonymous)';
  }

  function stmt(n) {
    switch (n.type) {
      case 'LocalStatement':
        n.init.forEach(expr);
        n.variables.forEach((v) => declare(v.name));
        break;
      case 'AssignmentStatement':
        n.variables.forEach(expr);
        n.init.forEach(expr);
        break;
      case 'FunctionDeclaration':
        if (n.isLocal) { declare(n.identifier.name); funcBody(n, n.identifier.name); }
        else { if (n.identifier) expr(n.identifier); funcBody(n, nameOf(n.identifier)); }
        break;
      case 'CallStatement': expr(n.expression); break;
      case 'ReturnStatement': n.arguments.forEach(expr); break;
      case 'IfStatement':
        for (const c of n.clauses) { if (c.condition) expr(c.condition); block(c.body); }
        break;
      case 'WhileStatement': expr(n.condition); block(n.body); break;
      case 'DoStatement': block(n.body); break;
      case 'RepeatStatement':
        enterBlock(); n.body.forEach(stmt); expr(n.condition); leaveBlock();
        break;
      case 'ForNumericStatement':
        expr(n.start); expr(n.end); if (n.step) expr(n.step);
        enterBlock(); declare(n.variable.name); n.body.forEach(stmt); leaveBlock();
        break;
      case 'ForGenericStatement':
        n.iterators.forEach(expr);
        enterBlock(); n.variables.forEach((v) => declare(v.name)); n.body.forEach(stmt); leaveBlock();
        break;
      default: break; // break, goto, label
    }
  }

  function expr(n) {
    if (!n) return;
    switch (n.type) {
      case 'Identifier': reference(n.name); break;
      case 'MemberExpression': expr(n.base); break;
      case 'IndexExpression': expr(n.base); expr(n.index); break;
      case 'CallExpression': expr(n.base); n.arguments.forEach(expr); break;
      case 'TableCallExpression': expr(n.base); expr(n.arguments); break;
      case 'StringCallExpression': expr(n.base); break;
      case 'FunctionDeclaration': funcBody(n, '(anonymous)'); break;
      case 'TableConstructorExpression':
        for (const f of n.fields) {
          if (f.type === 'TableKey') expr(f.key);
          expr(f.value);
        }
        break;
      case 'BinaryExpression': case 'LogicalExpression': expr(n.left); expr(n.right); break;
      case 'UnaryExpression': expr(n.argument); break;
      default: break; // literals, varargs
    }
  }

  enterFunction(1, 'main chunk', []);
  ast.body.forEach(stmt);
  leaveFunction();
  return out;
}

module.exports = { limits, MAX_LOCALS, MAX_UPVALUES };
