-- What a diff review covers (`code-tour ast --review`): the symbols holding lines changed
-- since the base become entries, and changes outside any of them are reported, so the
-- agent can add them as ranges. Compares what the tour shows (buffer, else disk).
local M = {}

local callable = { method = true, constructor = true, ["function"] = true }

local function git(cwd, ...)
  return vim.system({ "git", "--literal-pathspecs", ... }, { cwd = cwd }):wait()
end

local function fields(out)
  local list = vim.split(out or "", "\0", { plain = true })
  if list[#list] == "" then
    list[#list] = nil
  end
  return list
end

local function has_revision(root, ref)
  return git(root, "rev-parse", "--verify", "--quiet", ref .. "^{commit}").code == 0
end

-- The repositories to review, { dir, root, prefix, base, files }, and what is left out and why.
-- `bases` gives single repositories (by directory or name) another base than `base`.
-- A shared base that only some repositories have leaves the others out, with a warning.
local function repositories(idx, base, bases)
  local checkouts = idx:search_places()
  assert(#checkouts > 0, "Review requires a Git repository")
  local own = {}
  for name, ref in pairs(bases or {}) do
    local function matching(key)
      return vim.tbl_filter(function(checkout)
        return key(checkout) == name
      end, checkouts)
    end
    local found = matching(function(c) return (c.prefix:gsub("/$", "")) end)
    if #found == 0 then
      found = matching(function(c) return vim.fs.basename(c.root) end)
    end
    assert(#found == 1, (#found == 0 and "No repository named " or "Several repositories are named ") .. name)
    assert(has_revision(found[1].root, ref), ("Invalid review base: %s (in %s)"):format(ref, name))
    own[found[1].root] = ref
  end
  local out, skipped = {}, {}
  for _, checkout in ipairs(checkouts) do
    local dir = checkout.prefix:gsub("/$", "")
    local ref = own[checkout.root] or base
    if own[checkout.root] or has_revision(checkout.root, ref) then
      out[#out + 1] = { dir = dir, root = checkout.root, prefix = checkout.prefix, base = ref, files = 0 }
    else
      skipped[#skipped + 1] = ("not reviewed: %s has no revision %s (pass --base %s=REF)"):format(dir, ref, dir)
    end
  end
  assert(#out > 0, "Invalid review base: " .. base)
  for _, repo in ipairs(idx.workspace and idx.workspace.repos or {}) do
    if not idx:git_dir(repo.dir .. "/") then
      skipped[#skipped + 1] = ("not reviewed: %s is not a Git repository"):format(repo.dir)
    end
  end
  return out, skipped
end

-- Files under one checkout that differ from its base: { rel, path, old_path?, deleted? }.
local function changed_files(idx, checkout)
  local base = checkout.base
  local diff = git(checkout.root, "diff", "--find-renames", "--relative", "--name-status", "-z", base)
  assert(diff.code == 0, diff.stderr)
  local out, seen = {}, {}
  local function add(path, old_path, deleted)
    local rel = checkout.prefix .. path
    -- a repository inside this one reports its own changes
    if not seen[rel] and idx:git_dir(rel .. "/") == checkout.root then
      seen[rel] = true
      out[#out + 1] = { rel = rel, path = path, old_path = old_path, deleted = deleted }
    end
  end
  local list, i = fields(diff.stdout), 1
  while i <= #list do
    local status = list[i]:sub(1, 1)
    if status == "R" or status == "C" then
      add(list[i + 2], list[i + 1])
      i = i + 3
    else
      add(list[i + 1], status ~= "A" and list[i + 1] or nil, status == "D")
      i = i + 2
    end
  end
  for _, path in ipairs(fields(git(checkout.root, "ls-files", "--others", "--exclude-standard", "-z").stdout)) do
    if not vim.startswith(path, ".code-tour/") then
      add(path)
    end
  end
  -- unsaved edits are not in git's diff
  local buffer = require("code-tour.ast.index").buffer
  for _, rel in ipairs(idx.files) do
    if vim.startswith(rel, checkout.prefix) then
      local buf = buffer(idx:abs(rel))
      if buf and vim.bo[buf].modified then
        local path = rel:sub(#checkout.prefix + 1)
        add(path, path)
      end
    end
  end
  table.sort(out, function(a, b) return a.rel < b.rel end)
  return out
end

local function current_text(idx, rel)
  local path = idx:abs(rel)
  local buf = require("code-tour.ast.index").buffer(path)
  if buf and vim.bo[buf].modified then
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") .. "\n"
  end
  local fd = io.open(path, "rb")
  if not fd then
    return
  end
  local text = fd:read("*a")
  fd:close()
  return text
end

local function normal(text)
  text = text:gsub("^\239\187\191", ""):gsub("\r\n", "\n")
  if text ~= "" and text:sub(-1) ~= "\n" then
    text = text .. "\n"
  end
  return text
end

local function symbols_of(idx, rel)
  local facts = idx.file_set[rel] and idx:facts(rel)
  local out = {}
  for id, sym in pairs(facts and facts.symbols or {}) do
    if callable[sym.kind] and sym.range and not sym.implicit and not sym.error and sym.file == rel then
      local first, last = sym.range.start[1] + 1, sym.range["end"][1] + 1
      if sym.range["end"][2] == 0 and last > first then
        last = last - 1
      end
      out[#out + 1] = { id = id, first = first, last = last }
    end
  end
  return out
end

local function innermost(symbols, first, last)
  local best
  for _, sym in ipairs(symbols) do
    if sym.first <= first and sym.last >= last
        and (not best or sym.last - sym.first < best.last - best.first) then
      best = sym
    end
  end
  return best
end

local function range_text(a, b)
  return a == b and tostring(a) or (a .. "-" .. b)
end

local function file_changes(idx, checkout, file, entries, uncovered)
  if file.deleted then
    uncovered[#uncovered + 1] = file.rel .. " (deleted)"
    return
  end
  local text = current_text(idx, file.rel)
  if not text then
    return
  end
  local old = ""
  if file.old_path then
    local shown = git(checkout.root, "show", checkout.base .. ":./" .. file.old_path)
    old = shown.code == 0 and shown.stdout or ""
  end
  if text:find("\0", 1, true) then
    uncovered[#uncovered + 1] = file.rel .. " (binary)"
    return
  end
  local new = normal(text)
  local lines = vim.split(new, "\n", { plain = true })
  local symbols = symbols_of(idx, file.rel)
  local touched, outside = {}, {}
  for _, hunk in ipairs(vim.diff(normal(old), new, { result_type = "indices", algorithm = "histogram" })) do
    local _, _, start, count = unpack(hunk)
    if count == 0 then
      -- a deletion sits between `start` and the next line; it belongs to a symbol holding both
      local sym = innermost(symbols, start, start + 1)
      if sym then
        touched[sym] = true
      else
        outside[#outside + 1] = "deletion after line " .. start
      end
    else
      local a, b
      for line = start, start + count - 1 do
        local sym = innermost(symbols, line, line)
        if sym then
          touched[sym] = true
        end
        if not sym and (lines[line] or ""):find("%S") then
          a, b = a or line, line
        elseif sym and a then
          outside[#outside + 1], a = range_text(a, b), nil
        end
      end
      if a then
        outside[#outside + 1] = range_text(a, b)
      end
    end
  end
  local found = vim.tbl_keys(touched)
  table.sort(found, function(x, y) return x.first < y.first end)
  for _, sym in ipairs(found) do
    entries[#entries + 1] = { id = sym.id, file = file.rel, range = range_text(sym.first, sym.last) }
  end
  if #outside > 0 then
    uncovered[#uncovered + 1] = file.rel .. ":" .. table.concat(outside, ", ")
  end
end

-- Returns { entries = symbol ids, uncovered = descriptions, files = count, repos, skipped }.
function M.collect(idx, base, bases)
  local repos, skipped = repositories(idx, base, bases)
  local found, uncovered, files = {}, {}, 0
  for _, repo in ipairs(repos) do
    for _, file in ipairs(changed_files(idx, repo)) do
      files, repo.files = files + 1, repo.files + 1
      file_changes(idx, repo, file, found, uncovered)
    end
  end
  local entries = {}
  for _, entry in ipairs(found) do
    -- two repositories may declare the same qualified name; only one of them can be toured by it
    local sym = idx:symbol(entry.id)
    if sym and sym.file == entry.file then
      entries[#entries + 1] = entry.id
    else
      uncovered[#uncovered + 1] = ("%s:%s (%s is also declared in %s)"):format(entry.file, entry.range, entry.id,
        sym and sym.file or "?")
    end
  end
  return { entries = entries, uncovered = uncovered, files = files, repos = repos, skipped = skipped }
end

-- The entries of a review (the given ones, else the changed symbols), the warnings to print
-- and the repositories reviewed, or nil and why there is nothing to tour.
function M.review(idx, base, entries, has_overrides, bases)
  local found = M.collect(idx, base, bases)
  local warnings = vim.list_extend({}, found.skipped)
  for _, item in ipairs(found.uncovered) do
    warnings[#warnings + 1] = "changed outside any symbol: " .. item
  end
  if entries and #entries > 0 then
    return entries, warnings, found.repos
  end
  if found.files == 0 then
    local bases_used = {}
    for _, repo in ipairs(found.repos) do
      if not vim.tbl_contains(bases_used, repo.base) then
        bases_used[#bases_used + 1] = repo.base
      end
    end
    return nil, table.concat(vim.list_extend({ "nothing changed since " .. table.concat(bases_used, ", ") },
      found.skipped), "; ")
  end
  if #found.entries == 0 and not has_overrides then
    return nil, "no changed symbol the AST covers (" .. table.concat(found.uncovered, "; ") .. ")"
  end
  return found.entries, warnings, found.repos
end

return M
