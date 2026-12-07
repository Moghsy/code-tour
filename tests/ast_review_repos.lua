-- `code-tour ast --review` over several repositories: named with `repos`, or a workspace's
-- (specs/ast-graph.md §9.1, specs/workspace.md §4).
--   nvim --clean --headless -l tests/ast_review_repos.lua
local t = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/ast_common.lua")
local check, eq = t.check, t.eq

vim.o.lines, vim.o.columns = 50, 140
require("code-tour.instance").register = function() end
require("code-tour.conversation").deliver = function(_, _, _, _, cb)
  if cb then
    cb(true)
  end
end
local notified = {}
vim.notify = function(message)
  notified[#notified + 1] = message
end

local base = vim.fn.resolve(vim.fn.tempname())
local function git(cwd, ...)
  return t.run(vim.list_extend({ "git", "-c", "user.email=t@example.invalid", "-c", "user.name=t" }, { ... }), cwd)
end
local function write(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
end
local function repo(name, branch, files)
  local dir = base .. "/" .. name
  vim.fn.mkdir(dir, "p")
  git(dir, "init", "-q", "-b", branch)
  for path, lines in pairs(files) do
    write(dir .. "/" .. path, lines)
  end
  git(dir, "add", "-A")
  git(dir, "commit", "-qm", "base")
  git(dir, "checkout", "-qb", "feature")
  return dir
end

local function caller(value)
  return { "package shop;", "class Api {", "  int call(Client c) {", "    return c.fetch(" .. value .. ");", "  }", "}" }
end
local function client(value)
  return { "package shop;", "class Client {", "  int fetch(int n) {", "    return n + " .. value .. ";", "  }", "}" }
end

t.finish("ast review repos", function()
  if not t.parser() then
    return
  end
  local tour = require("tour")
  local changes = require("code-tour.ast.changes")
  tour.setup({ keys = false, smooth_scroll = false })
  local api = repo("api", "main", { ["src/shop/Api.java"] = caller(1) })
  local lib = repo("libs/client", "master", { ["src/shop/Client.java"] = client(1) })
  repo("other", "main", { ["src/shop/Other.java"] = { "package shop;", "class Other {}" } })
  local repos = { api, lib .. "/src" } -- a path inside a repository names it

  -- the workspace of named repositories
  local workspace = require("code-tour.workspace")
  eq(workspace.of(repos), { root = base, repos = { { dir = "api", root = api }, { dir = "libs/client", root = lib } } },
    "named repositories share their nearest parent")
  eq(workspace.of({ api, api }).repos, { { dir = "api", root = api } }, "a repository named twice is one")
  check(not pcall(workspace.of, { base }), "a directory in no repository is refused")
  check(not pcall(workspace.of, { base .. "/missing" }), "so is a missing one")

  local function request(opts)
    return vim.tbl_extend("force", { review = true, root = api, repos = repos, cache_dir = t.cache, force = true },
      opts or {})
  end
  check(not pcall(tour.ast_tour, request()), "unchanged repositories are an error")

  -- committed on a branch in one repository and uncommitted in the other
  write(api .. "/src/shop/Api.java", caller(2))
  write(lib .. "/src/shop/Client.java", client(2))
  local result = tour.ast_tour(request({ overrides = { { kind = "route", from = "Api#call", to = "Client#fetch", level = 0 } } }))
  check(not result.fallback, "the tour is built: " .. tostring(result.reason))
  check(result.outline:find("review across 2 repositories", 1, true), "the outline names the repositories")
  check(result.outline:find(("git -C '%s' diff HEAD -- FILE"):format(lib), 1, true)
    or result.outline:find(("git -C %s diff HEAD -- FILE"):format(lib), 1, true), "with each one's diff command")
  local s = tour.state()
  local function shown()
    local out = {}
    for _, stop in ipairs(s.stops) do
      if stop.ast and not stop.lazy then
        out[stop.path] = vim.tbl_keys(stop.added or {})
      end
    end
    return out
  end
  eq(shown(), { [api .. "/src/shop/Api.java"] = { 4 }, [lib .. "/src/shop/Client.java"] = { 4 } },
    "both repositories' changes are toured and marked")
  local linked
  for _, stop in ipairs(s.stops) do
    linked = linked or (stop._parent_stop and stop.path:find("Client.java", 1, true) ~= nil)
  end
  check(linked, "a call is followed from one repository into the other")
  eq(notified, {}, "every diff is available")
  check(vim.uv.fs_stat(base .. "/.code-tour") == nil, "nothing is stored beside the repositories")
  local id = s.ast:all()[1].n
  local brief = s.ast:review_instruction(s.ast.snippets[id].file)
  check(brief:find("review of api against HEAD", 1, true) and brief:find("-- src/shop/Api.java", 1, true),
    "a brief concerns one repository")

  -- a rebuild keeps the repositories
  tour.ast_adjust({ overrides = { { kind = "route", from = "Api#call", to = "Client#fetch", level = 1 } } })
  s = tour.state()
  eq(#s.ast.idx.workspace.repos, 2, "adjusting keeps the repositories")
  check(shown()[lib .. "/src/shop/Client.java"], "and their diffs")
  tour.ast_adjust({ detail = "detailed" })
  eq(#tour.state().ast.review_repos, 2, "so does a detail change")

  -- bases: the branches differ, and one ref may exist in only some of the repositories
  git(api, "commit", "-qam", "api change")
  git(lib, "commit", "-qam", "client change")
  local idx = require("code-tour.ast").index({ cache_dir = t.cache, workspace = workspace.of(repos) })
  local partial = changes.collect(idx, "main")
  eq(#partial.entries, 1, "a ref only one repository has reviews that one")
  check(partial.skipped[1]:find("libs/client has no revision main", 1, true), "and says what is left out")
  local dry = require("code-tour.ast").outline(nil, request({ base = "main" }))
  check(dry.outline:find("not reviewed: libs/client", 1, true), "the outline warns about it")
  local both = changes.collect(idx, "main", { ["libs/client"] = "master" })
  eq({ #both.entries, #both.skipped }, { 2, 0 }, "each repository may have its own base")
  eq(#changes.collect(idx, "main", { client = "master" }).entries, 2, "named by its last directory too")
  check(not pcall(changes.collect, idx, "main", { nope = "master" }), "an unknown repository is an error")
  check(not pcall(changes.collect, idx, "main", { client = "missing" }), "and so is its missing base")
  check(not pcall(changes.collect, idx, "missing"), "or a base no repository has")
  tour.ast_tour(request({ base = "main", bases = { client = "master" } }))
  s = tour.state()
  eq(shown(), { [api .. "/src/shop/Api.java"] = { 4 }, [lib .. "/src/shop/Client.java"] = { 4 } },
    "each diff is against its repository's base")
  tour.review("HEAD")
  eq(shown()[lib .. "/src/shop/Client.java"], {}, "an explicit base overrides them all")

  -- a workspace needs no `repo` hook to review
  workspace.setup({ repos = function(root) return { root .. "/api", root .. "/libs/client", root .. "/other" } end })
  result = tour.ast_tour({ review = true, root = base, base = "feature~1", bases = { other = "HEAD" }, cache_dir = t.cache })
  s = tour.state()
  eq(vim.tbl_count(shown()), 2, "the workspace's changed repositories are toured")
  check(not result.outline:find("other against", 1, true), "an unchanged one is not listed")
  eq(shown()[api .. "/src/shop/Api.java"], { 4 }, "with diffs, though the root is no repository")
  workspace.setup(nil)

  -- a repository inside another reports its own changes, once
  local inner = repo("api/vendor", "main", { ["src/shop/Inner.java"] = { "package shop;", "class Inner { int n() { return 1; } }" } })
  write(inner .. "/src/shop/Inner.java", { "package shop;", "class Inner { int n() { return 2; } }" })
  local nested = changes.collect(require("code-tour.ast").index({ cache_dir = t.cache,
    workspace = workspace.of({ api, inner }) }), "HEAD")
  eq({ nested.files, #nested.entries }, { 1, 1 }, "a nested repository's change is counted once")

  -- the same qualified name in two repositories
  local twin = repo("twin", "main", { ["src/shop/Api.java"] = caller(1) })
  write(twin .. "/src/shop/Api.java", caller(9))
  write(api .. "/src/shop/Api.java", caller(3))
  local dup = changes.collect(require("code-tour.ast").index({ cache_dir = t.cache, workspace = workspace.of({ api, twin }) }), "HEAD")
  eq(#dup.entries, 1, "one of two equal names is the entry")
  check(table.concat(dup.uncovered, ";"):find("is also declared in", 1, true), "the other is reported, not lost")

  -- TypeScript path aliases belong to their repository
  if not require("code-tour.ast.index").parser_available("typescript") then
    print("MISSING PARSER: typescript (alias check skipped)")
    return
  end
  local config = { '{ "compilerOptions": { "baseUrl": ".", "paths": { "@/*": ["src/*"] } } }' }
  local web = repo("web", "main", { ["tsconfig.json"] = config,
    ["src/util.ts"] = { "export function one() { return 1 }" },
    ["src/app.ts"] = { 'import { one } from "@/util"', "export function app() { return one() }" } })
  local ts = t.index(nil, { languages = { "typescript" }, workspace = workspace.of({ web, api }) })
  local facts = ts.resolver:resolve_file("web/src/app.ts")
  eq(t.targets(t.site(facts.bodies["typescript:web.src.app.app"], "one")), { "typescript:web.src.util.one" },
    "an alias resolves inside its own repository")
end)
