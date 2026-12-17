-- The functional view (specs/behaviour-sketch.md): the mechanical skeleton of a behaviour
-- sketch. The plugin computes what a sketch must say (sections, early exits, the assertions
-- they establish, which calls are inlined and which are phrases with a badge, the summary's
-- returns, changes and throws); the agent writes the words. Nothing here is prose.
--
-- skeleton(idx, specs) -> { root, symbols = { symbol... } }, where each symbol is
--   { n, symbol, label, file, lines, summary = { returns, changes, throws },
--     sections = { { id, kind, lines, exits = {{condition, outcome, assert}}, sites = {ids},
--                    changes = {...} } },
--     sites = { [sN] = { id, text, line, class = "inline"|"phrase", target, label, file,
--                         lines, effect, section } } }
local outline = require("code-tour.ast.outline")

local M = {}

local function squash(s)
  return vim.trim((s or ""):gsub("%s+", " "))
end

-- The source text of a byte range ({start = {row, col}, end = {row, col}}, 0-based, end exclusive).
local function text_of(lines, range)
  local a, b = range.start, range["end"]
  local out = {}
  for row = a[1], b[1] do
    local line = lines[row + 1] or ""
    local first = row == a[1] and a[2] + 1 or 1
    local last = row == b[1] and b[2] or #line
    out[#out + 1] = line:sub(first, last)
  end
  return squash(table.concat(out, " "))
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

-- `return x;` -> "x", `return;` -> "nothing", `throw new E(m);` -> "new E(m)".
local function outcome_of(text)
  local r = text:match("^return%s+(.-)%s*;?$")
  if r then return "return " .. r end
  if text:match("^return%s*;?$") then return "return" end
  local t = text:match("^throw%s+(.-)%s*;?$")
  if t then return "throw " .. t end
  return text
end

-- The condition a passed guard has ruled out, negated in the simplest form.
local function negate(cond)
  if not cond:find("[%s&|<>=!+%-*/?:]") then -- one name or call chain: `order.getLines().isEmpty()`
    return "!" .. cond
  end
  local inner = cond:match("^!%s*(.+)$")
  if inner and not inner:find("[&|]") then
    return (inner:gsub("^%((.*)%)$", "%1"))
  end
  for op, inverse in pairs({ ["=="] = "!=", ["!="] = "==", ["<="] = ">", [">="] = "<" }) do
    local l, r = cond:match("^(.-)%s*" .. vim.pesc(op) .. "%s*(.-)$")
    if l and not l:find("[&|<>=!]") and not r:find("[&|<>=!]") then
      return l .. " " .. inverse .. " " .. r
    end
  end
  for op, inverse in pairs({ ["<"] = ">=", [">"] = "<=" }) do
    local l, r = cond:match("^([^<>=!&|]-)%s*" .. vim.pesc(op) .. "%s*([^<>=!&|]-)$")
    if l then
      return l .. " " .. inverse .. " " .. r
    end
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
      if line >= c.span[1] and line <= c.span[2] then return k end
    end
  end
  for k, c in ipairs(sections) do
    local sec = { id = region_id[c] or "overview", kind = c.kind, lines = { c.span[1], c.span[2] }, exits = {},
      sites = {}, changes = {} }
    for i = c.i or 1, c.j or 0 do
      local st = c.list[i]
      if st and st.guard and st.condition then
        local cond = st.condition
        sec.exits[#sec.exits + 1] = { condition = cond, outcome = guard_outcome(lines, st), assert = negate(cond) }
      end
    end
    for _, f in ipairs(c.facts and c.facts.fields or {}) do
      sec.changes[#sec.changes + 1] = f:find(".", 1, true) and f or ("this." .. f)
    end
    out.sections[k] = sec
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
      local set = rt:effects(e.target)
      site.effect = (#set.fields > 0 or #set.sinks > 0) or nil
      site.class = (e.mode == "accessor" or simple(rt, e.target)) and "inline" or "phrase"
    elseif body then
      local s = require("code-tour.ast.route").site_of(body, e.site)
      local set = rt:effects(sn.symbol)
      for _, k in ipairs(set.sinks) do
        if s and k == s.text then site.effect = true end
      end
      local changed = s and rt:mutation(body, s)
      if changed then
        site.effect, site.changes = true, changed
      end
      site.class = "library"
    end
    out.sites[e.site] = site
    local sec = site.section and out.sections[site.section]
    if sec and (site.class ~= "library" or site.effect) then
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
      returns[#returns + 1] = outcome_of(text_of(lines, st.range)):gsub("^return ?", "")
    elseif st.kind == "throw_statement" then
      throws[#throws + 1] = outcome_of(text_of(lines, st.range)):gsub("^throw ", "")
    end
  end)
  out.summary = { returns = returns, changes = changes_of(rt:effects(sn.symbol)), throws = throws }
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
    if #sym.summary.throws > 0 then
      out[#out + 1] = "   throws   " .. join(sym.summary.throws, " | ")
    end
    for _, sec in ipairs(sym.sections) do
      out[#out + 1] = ("   %s %d-%d %s"):format(sec.id, sec.lines[1], sec.lines[2], sec.kind)
      for _, x in ipairs(sec.exits) do
        out[#out + 1] = ("      exit    %s → %s      assert: %s"):format(x.condition, x.outcome, x.assert)
      end
      local groups = { phrase = {}, inline = {}, library = {} }
      for _, id in ipairs(sec.sites) do
        local s = sym.sites[id]
        local item = s.class == "library" and (id .. " " .. s.text .. (s.changes and (" (changes " .. s.changes .. ")") or ""))
          or ("%s %s → %s"):format(id, s.text, s.label)
        groups[s.class][#groups[s.class] + 1] = item .. (s.effect and " [effect]" or "")
      end
      for _, class in ipairs({ "phrase", "inline", "library" }) do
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
