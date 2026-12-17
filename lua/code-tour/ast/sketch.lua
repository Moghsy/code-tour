-- The functional view (specs/behaviour-sketch.md): the mechanical skeleton of a behaviour
-- sketch. The plugin computes what a sketch must say (sections, early exits, the assertions
-- they establish, which calls are inlined and which are phrases with a badge, the summary's
-- returns, changes and throws); the agent writes the words. Nothing here is prose.
--
-- skeleton(idx, specs) -> { root, symbols = { symbol... } }, where each symbol is
--   { n, symbol, label, file, lines, summary = { returns, changes, throws, unknown },
--     sections = { { id, kind, lines, exits = {{condition, outcome, assert}}, sites = {ids},
--                    changes = {...} } },
--     sites = { [sN] = { id, text, line, class = "inline"|"phrase"|"library"|"unknown", target, label, file,
--                         lines, effect, section } } }
local outline = require("code-tour.ast.outline")

local M = {}

local function squash(s)
  return vim.trim((s or ""):gsub("%s+", " "))
end

-- The source text of a byte range ({start = {row, col}, end = {row, col}}, 0-based, end exclusive),
-- its lines joined with one space, none inside brackets (`f(\n  "a")` -> `f("a")`).
local function text_of(lines, range)
  local a, b = range.start, range["end"]
  local out = ""
  for row = a[1], b[1] do
    local line = lines[row + 1] or ""
    local first = row == a[1] and a[2] + 1 or 1
    local last = row == b[1] and b[2] or #line
    local piece = vim.trim(line:sub(first, last))
    if piece ~= "" then
      if out == "" or out:match("[%(%[]$") or piece:match("^[%)%]]") then
        out = out .. piece
      else
        out = out .. " " .. piece
      end
    end
  end
  return squash(out)
end

-- Every statement below a list, depth-first, arms included.
local function each_stmt(stmts, fn)
  for _, st in ipairs(stmts or {}) do
    fn(st)
    for _, arm in ipairs(st.arms or {}) do
      each_stmt(arm.stmts, fn)
    end
  end
end

-- `return x;` -> "return x", `return;` -> "return", `throw new E(m);` -> "throw new E(m)".
local function outcome_of(text)
  if text:match("^return%s*;?$") then return "return" end
  local r = text:match("^return%s+(.-)%s*;?$")
  if r then return "return " .. r end
  local t = text:match("^throw%s+(.-)%s*;?$") or text:match("^raise%s+(.-)%s*;?$")
  if t then return "throw " .. t end
  return (text:gsub("%s*;$", ""))
end

-- The top-level tokens of an expression: operators outside strings and brackets, and whether
-- anything else (a space, arithmetic) separates its parts.
local comparisons = { ["=="] = "!=", ["!="] = "==", ["==="] = "!==", ["!=="] = "===",
  ["<="] = ">", [">="] = "<", ["<"] = ">=", [">"] = "<=" }
local function top_level(cond)
  local ops, depth, i, n, other = {}, 0, 1, #cond, false
  while i <= n do
    local c = cond:sub(i, i)
    if c == '"' or c == "'" or c == "`" then
      local j = i + 1
      while j <= n and cond:sub(j, j) ~= c do
        j = j + (cond:sub(j, j) == "\\" and 2 or 1)
      end
      i = j + 1
    elseif c == "(" or c == "[" or c == "{" then
      depth, i = depth + 1, i + 1
    elseif c == ")" or c == "]" or c == "}" then
      depth, i = depth - 1, i + 1
    elseif depth > 0 then
      i = i + 1
    else
      local three, two = cond:sub(i, i + 2), cond:sub(i, i + 1)
      local word = cond:match("^%a+", i)
      if comparisons[three] then
        ops[#ops + 1] = { op = three, at = i }
        i = i + 3
      elseif comparisons[two] or two == "&&" or two == "||" or two == "->" or two == "??" then
        ops[#ops + 1] = { op = two, at = i }
        i = i + 2
      elseif comparisons[c] or c == "?" or c == ":" or c == "=" then
        ops[#ops + 1] = { op = c, at = i }
        i = i + 1
      elseif word and (i == 1 or not cond:sub(i - 1, i - 1):match("[%w_.]")) then
        if word == "instanceof" or word == "and" or word == "or" or word == "not" or word == "is"
            or word == "in" then
          ops[#ops + 1] = { op = word, at = i }
        end
        i = i + #word
      else
        if c:match("[%s%+%-%*/%%&|^~!]") then other = true end
        i = i + 1
      end
    end
  end
  return ops, other
end

-- `(x)` -> `x` when the brackets enclose the whole expression.
local function unwrap(cond)
  if cond:sub(1, 1) ~= "(" or cond:sub(-1) ~= ")" then return cond end
  -- the inner text must itself be balanced (rules out `(a) && (b)`)
  local inner, depth = cond:sub(2, -2), 0
  for k = 1, #inner do
    local ch = inner:sub(k, k)
    if ch == "(" then depth = depth + 1 elseif ch == ")" then depth = depth - 1 end
    if depth < 0 then return cond end
  end
  return vim.trim(inner)
end

-- The condition a passed guard has ruled out, negated in the simplest form. Operators inside
-- strings and call arguments are ignored; anything that is not one comparison or one negation
-- is wrapped as `!(…)`.
local function negate(cond)
  cond = unwrap(vim.trim(cond))
  local ops, other = top_level(cond)
  if #ops == 0 then
    local inner = cond:match("^!%s*(.+)$")
    if inner then
      local unwrapped = unwrap(inner)
      if unwrapped ~= inner then return unwrapped end
      local rest_ops, rest_other = top_level(inner)
      if #rest_ops == 0 and not rest_other then return inner end
    elseif not other then
      return "!" .. cond -- one name or call chain: `order.getLines().isEmpty()`
    end
  elseif #ops == 1 and comparisons[ops[1].op] then
    local o = ops[1]
    local l, r = vim.trim(cond:sub(1, o.at - 1)), vim.trim(cond:sub(o.at + #o.op))
    if l ~= "" and r ~= "" then
      return l .. " " .. comparisons[o.op] .. " " .. r
    end
  elseif #ops == 1 and ops[1].op == "not" and ops[1].at == 1 then
    return vim.trim(cond:sub(4))
  elseif #ops == 2 and ops[1].op == "is" and ops[2].op == "not" then
    return vim.trim(cond:sub(1, ops[1].at - 1)) .. " is " .. vim.trim(cond:sub(ops[2].at + 3))
  elseif #ops == 1 and ops[1].op == "is" then
    local o = ops[1]
    local rest = cond:sub(o.at + 2)
    if rest:match("^%s+not%s") then
      return vim.trim(cond:sub(1, o.at - 1)) .. " is " .. vim.trim(rest:gsub("^%s+not%s", ""))
    end
    return vim.trim(cond:sub(1, o.at - 1)) .. " is not " .. vim.trim(rest)
  end
  return "!(" .. cond .. ")"
end
M.negate = negate

-- The terminal statement a guard's arm ends in (the arm holds only that statement).
local function guard_outcome(lines, st)
  local last
  each_stmt({ st }, function(x)
    if x ~= st and x.terminal then last = x end
  end)
  return last and outcome_of(text_of(lines, last.range)) or "leave"
end

-- The `return` or `throw` an arm ends in, with how many statements run before it; nil when the
-- arm can fall through. A block arm holds its statements in a nested block.
local function arm_exit(arm)
  local stmts = arm and arm.stmts or {}
  while #stmts == 1 and stmts[1].kind == "block" and stmts[1].arms[1] do
    stmts = stmts[1].arms[1].stmts
  end
  local last = stmts[#stmts]
  if last and (last.kind == "return_statement" or last.kind == "throw_statement"
      or last.kind == "raise_statement") then
    return last, #stmts - 1
  end
end

local function arm_named(st, name)
  for _, a in ipairs(st.arms or {}) do
    if a.name == name then return a end
  end
end

-- The early exits of one top-level statement that is not a plain guard: an `if` whose arm ends
-- in a return or throw (`n == 0 → … return`), and each case of a switch that ends in one.
local function branch_exits(lines, st, out)
  local function exit(cond, assert, last, before, kind)
    local outcome = outcome_of(text_of(lines, last.range))
    if before > 0 then
      outcome = ("(after %d step%s) %s"):format(before, before == 1 and "" or "s", outcome)
    end
    out[#out + 1] = { condition = cond, outcome = outcome, assert = assert, kind = kind }
  end
  if st.kind == "if_statement" and st.condition then
    local th, el = arm_named(st, "then"), arm_named(st, "else")
    local last, before = arm_exit(th)
    if last then
      exit(st.condition, negate(st.condition), last, before, "branch")
    end
    local nested = el and el.stmts[1]
    if el and #el.stmts == 1 and nested.kind == "if_statement" then
      branch_exits(lines, nested, out) -- else if: its own condition, checked after this one
    elseif el then
      local elast, ebefore = arm_exit(el)
      if elast then
        exit(last and "otherwise" or negate(st.condition), not last and st.condition or nil, elast, ebefore, "branch")
      end
    end
  elseif st.kind and st.kind:match("^switch") and st.condition then
    for _, a in ipairs(st.arms or {}) do
      local last, before = arm_exit(a)
      if last and a.range then
        local head = lines[a.range.start[1] + 1] or ""
        head = vim.trim(head:sub(a.range.start[2] + 1))
        local labels = head:match("^case%s+(.-)%s*[:%-]>?") or head:match("^case%s+(.-)%s*:")
        local cond
        if head:match("^default") then
          cond = "otherwise"
        elseif labels then
          local parts = {}
          for v in (labels .. ","):gmatch("%s*(.-)%s*,") do
            parts[#parts + 1] = st.condition .. " == " .. v
          end
          cond = table.concat(parts, " || ")
        end
        if cond then exit(cond, nil, last, before, "case") end
      end
    end
  end
end

-- A callee simple enough to inline (§2.3): one statement, no branches, loops, project calls or sinks.
local function simple(rt, id)
  local body = rt:body(id)
  local m = body and body.metrics
  if not m then return false end
  local project = m.project_sites or 0
  local effects = rt:effects(id)
  return (m.statements or 0) <= 1 and (m.branches or 0) == 0 and (m.loops or 0) == 0 and project == 0
    and #effects.sinks == 0
end

local function changes_of(set)
  local out = vim.list_extend({}, set.fields)
  return vim.list_extend(out, set.sinks)
end

local function symbol_skeleton(prep, sn, lines)
  local idx, rt = prep.idx, prep.rt
  local body, sym = rt:body(sn.symbol)
  local region_id = {}
  for _, r in ipairs(sn.regions) do
    region_id[r._region] = r.id
  end
  local out = { n = sn.n, symbol = sn.symbol, label = sn.label, file = sn.file, lines = sn.lines,
    sections = {}, sites = {} }
  local sections = sn._root.children
  if #sections == 0 then
    sections = { sn._root }
  end
  local function section_of(line)
    for k, c in ipairs(sections) do
      if c.span and line >= c.span[1] and line <= c.span[2] then return k end
    end
  end
  for k, c in ipairs(sections) do
    local sec = { id = region_id[c] or "overview", kind = c.kind, lines = { c.span[1], c.span[2] }, exits = {},
      sites = {}, changes = {} }
    for i = c.i or 1, c.j or 0 do
      local st = c.list and c.list[i]
      if st and st.guard and st.condition then
        local cond = st.condition
        sec.exits[#sec.exits + 1] = { condition = cond, outcome = guard_outcome(lines, st), assert = negate(cond),
          kind = "guard" }
      elseif st then
        branch_exits(lines, st, sec.exits)
      end
    end
    out.sections[k] = sec
  end
  -- a section changes what the method changes, by the same rules as the effect set: fields of
  -- this (not in a constructor) and of parameters
  local own = rt:effects(sn.symbol)
  for _, w in ipairs(body and body.field_writes or {}) do
    local name = (w.object == "this" and sym and sym.kind ~= "constructor" and ("this." .. w.name))
      or (w.param and (w.object .. "." .. w.name)) or nil
    local k = name and w.at and section_of(w.at[1] + 1)
    if k and not vim.tbl_contains(out.sections[k].changes, name) then
      table.insert(out.sections[k].changes, name)
    end
  end
  local unknown = {}
  local reaches = {}
  for _, v in ipairs(own.via) do
    reaches[v.site] = true
  end
  for _, e in ipairs(sn.sites) do
    local target = e.target and idx:symbol(e.target)
    local seen = out.sites[e.site]
    if seen and target then
      -- one call dispatching to several implementations: one site, every target named
      seen.label = seen.label .. " | " .. target.label
      seen.targets[#seen.targets + 1] = { symbol = e.target, file = target.file,
        lines = { target.range.start[1] + 1, target.range["end"][1] + 1 } }
      goto continue
    end
    local site = { id = e.site, text = e.text, line = e.line, section = section_of(e.line) }
    if target and target.range then
      site.target, site.label, site.file = e.target, target.label, target.file
      site.lines = { target.range.start[1] + 1, target.range["end"][1] + 1 }
      site.targets = { { symbol = e.target, file = target.file, lines = site.lines } }
      -- the call changes something the caller's reader can see (not an object made here)
      site.effect = reaches[e.site] or nil
      site.class = (e.mode == "accessor" or simple(rt, e.target)) and "inline" or "phrase"
    elseif body then
      local s = require("code-tour.ast.route").site_of(body, e.site)
      for _, k in ipairs(own.sinks) do
        if s and k == s.text then site.effect = true end
      end
      local changed = s and rt:mutation(body, s)
      if changed and not (sym and sym.kind == "constructor" and changed:match("^this%.")) then
        site.effect, site.changes = true, changed
      end
      site.class = "library"
      if s and (s.unresolved == "abstract" or s.unresolved == "dynamic") then
        -- a project call with no body to read (an interface with no implementation, a receiver
        -- of unknown type): what it changes cannot be known, so it is said, not hidden
        site.class = "unknown"
        unknown[#unknown + 1] = e.site .. " " .. e.text
      end
    end
    out.sites[e.site] = site
    local sec = site.section and out.sections[site.section]
    if sec and (site.class ~= "library" or site.effect) then -- unknown sites are always listed
      sec.sites[#sec.sites + 1] = e.site
      if site.effect then
        sec.changes[#sec.changes + 1] = e.site
      end
    end
    ::continue::
  end
  local returns, throws = {}, {}
  each_stmt(body and body.stmts or {}, function(st)
    if st.kind == "return_statement" then
      local value = outcome_of(text_of(lines, st.range)):gsub("^return ?", "")
      if value ~= "" then -- a bare `return;` returns nothing
        returns[#returns + 1] = value
      end
    elseif st.kind == "throw_statement" then
      throws[#throws + 1] = (outcome_of(text_of(lines, st.range)):gsub("^throw ", ""))
    end
  end)
  out.summary = { returns = returns, changes = changes_of(own), throws = throws, unknown = unknown }
  return out
end

-- specs: entry symbols as `code-tour ast` takes them. Returns the skeleton, or nil and an error.
function M.skeleton(idx, specs, opts)
  opts = opts or {}
  local prep, err = outline.prepare(idx, specs, { options = opts.options, cwd = opts.cwd })
  if not prep then
    return nil, err
  end
  local tour = outline.assemble(prep, "normal")
  local entry = {}
  for _, id in ipairs(prep.entries) do
    entry[id] = true
  end
  local result = { root = idx.root, symbols = {} }
  for _, sn in ipairs(tour.snippets) do
    if entry[sn.symbol] then
      local path = idx:abs(sn.file)
      local lines = vim.fn.filereadable(path) == 1 and vim.fn.readfile(path) or {}
      result.symbols[#result.symbols + 1] = symbol_skeleton(prep, sn, lines)
    end
  end
  return result
end

local function join(list, sep)
  return #list > 0 and table.concat(list, sep or ", ") or "nothing"
end

-- The skeleton as the agent reads it: one block per symbol, one line group per section.
function M.text(sk)
  local out = {}
  for _, sym in ipairs(sk.symbols) do
    out[#out + 1] = ("functional %s %s   %s:%d-%d"):format(sym.n, sym.label, sym.file, sym.lines[1], sym.lines[2])
    out[#out + 1] = "   returns  " .. join(sym.summary.returns, " | ")
    out[#out + 1] = "   changes  " .. join(sym.summary.changes)
    if #(sym.summary.unknown or {}) > 0 then
      out[#out + 1] = "   unknown  " .. table.concat(sym.summary.unknown, ", ")
        .. " (no implementation to read: may change more than listed)"
    end
    if #sym.summary.throws > 0 then
      out[#out + 1] = "   throws   " .. join(sym.summary.throws, " | ")
    end
    for _, sec in ipairs(sym.sections) do
      out[#out + 1] = ("   %s %d-%d %s"):format(sec.id, sec.lines[1], sec.lines[2], sec.kind)
      for _, x in ipairs(sec.exits) do
        out[#out + 1] = ("      exit    %s → %s"):format(x.condition, x.outcome)
          .. (x.assert and ("      assert: " .. x.assert) or "")
      end
      local groups = { phrase = {}, inline = {}, library = {}, unknown = {} }
      for _, id in ipairs(sec.sites) do
        local s = sym.sites[id]
        local item = (s.class == "library" or s.class == "unknown") and (id .. " " .. s.text .. (s.changes and (" (changes " .. s.changes .. ")") or ""))
          or ("%s %s → %s"):format(id, s.text, s.label)
        groups[s.class][#groups[s.class] + 1] = item .. (s.effect and " [effect]" or "")
      end
      for _, class in ipairs({ "phrase", "inline", "library", "unknown" }) do
        if #groups[class] > 0 then
          out[#out + 1] = ("      %-7s %s"):format(class, table.concat(groups[class], ", "))
        end
      end
      local own = vim.tbl_filter(function(c) return not sym.sites[c] end, sec.changes)
      if #own > 0 then
        out[#out + 1] = "      effect  " .. table.concat(own, ", ")
      end
    end
  end
  return table.concat(out, "\n")
end

return M
