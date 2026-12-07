-- A call site that dispatches to several implementations rates each by the agent's route:
-- the implementation routed at level 0 is walked, another routed higher is optional, and no
-- implementation is both, in Java, TypeScript and Python. Python dispatches abstract and
-- Protocol methods to the project's overriding methods.
--   nvim --clean --headless -l tests/ast_dispatch_levels.lua
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local t = dofile(here .. "/ast_common.lua")
local check, eq = t.check, t.eq
local index = require("code-tour.ast.index")

local function project(files)
  local root = vim.fn.tempname() .. "-dispatch"
  for rel, lines in pairs(files) do
    vim.fn.mkdir(vim.fn.fnamemodify(root .. "/" .. rel, ":h"), "p")
    vim.fn.writefile(lines, root .. "/" .. rel)
  end
  t.run({ "git", "init", "-q" }, root)
  return root
end

local function edges(list)
  local ops = {}
  for _, e in ipairs(list) do
    ops[#ops + 1] = { kind = "route", from = e[1], to = e[2], level = e[3] }
  end
  return ops
end

-- The modes of one site's targets, by target, and the tour's gaps.
local function modes(root, entry, route, text)
  local idx = t.index(root)
  local tour = assert(require("code-tour.ast.outline").build(idx, { entry }, { detail = "exhaustive",
    overrides = edges(route) }))
  local out = {}
  for _, s in ipairs(tour.snippets[1].sites) do
    if s.text == text and s.target then
      out[s.target] = s.mode .. ":" .. tostring(s.effective)
    end
  end
  return out, tour.gaps
end

-- Each language: one walked implementation and one optional, then only one named.
local function exercise(name, root, entry, caller, site, impls)
  local walk, opt = impls[1], impls[2]
  local got, gaps = modes(root, entry, { { caller, walk.route, 0 }, { caller, opt.route, 3 } }, site)
  eq(got, { [walk.id] = "walk:0", [opt.id] = "optional:3" },
    name .. ": each implementation keeps its own level")
  eq(#gaps, 0, name .. ": an implementation routed at level 0 settles the dispatch")
  got = modes(root, entry, { { caller, walk.route, 0 } }, site)
  eq(got, { [walk.id] = "walk:0" }, name .. ": an implementation the route does not name stays off the tour")
  got = modes(root, entry, { { caller, walk.route, 2 }, { caller, opt.route, 4 } }, site)
  eq(got, { [walk.id] = "optional:2", [opt.id] = "optional:4" }, name .. ": two optional implementations")
end

t.finish("ast dispatch levels", function()
  require("code-tour.ast").setup({ languages = { "java", "python", "typescript" } })

  if t.parser() then
    local P = "java:shop."
    exercise("java", t.project(), P .. "order.OrderService#checkout(Order)",
      "shop.order.OrderService#checkout(Order)", "notifier.send", {
        { route = "shop.notify.EmailNotifier#send(String,String)", id = P .. "notify.EmailNotifier#send(String,String)" },
        { route = "shop.notify.SmsNotifier#send(String,String)", id = P .. "notify.SmsNotifier#send(String,String)" },
      })
  end

  if index.parser_available("typescript") then
    local root = project({
      ["tsconfig.json"] = { '{ "compilerOptions": { "strict": true } }' },
      ["src/notify.ts"] = {
        "export interface Notifier {", "  send(to: string): string;", "}", "",
        "export class Email implements Notifier {", "  send(to: string): string {", '    return "email " + to;', "  }", "}", "",
        "export class Sms implements Notifier {", "  send(to: string): string {", '    return "sms " + to;', "  }", "}", "",
        "export function checkout(notifier: Notifier, to: string): string {", "  return notifier.send(to);", "}",
      },
    })
    exercise("typescript", root, "typescript:src.notify.checkout", "src.notify.checkout", "notifier.send", {
      { route = "src.notify.Email.send", id = "typescript:src.notify.Email.send" },
      { route = "src.notify.Sms.send", id = "typescript:src.notify.Sms.send" },
    })
  else
    print("MISSING PARSER: typescript (verification gap)")
  end

  if index.parser_available("python") then
    local function python(base, method)
      return project({
        ["src/app/__init__.py"] = { "" },
        ["src/app/notify.py"] = vim.list_extend(vim.deepcopy(base), {
          "    " .. method, "    def send(self, to):", "        raise NotImplementedError", "", "",
          "class Email(Notifier):", "    def send(self, to):", '        return "email " + to', "", "",
          "class Sms(Notifier):", "    def send(self, to):", '        return "sms " + to', "", "",
          "def checkout(notifier: Notifier, to):", "    return notifier.send(to)",
        }),
      })
    end
    local impls = {
      { route = "app.notify.Email.send", id = "python:app.notify.Email.send" },
      { route = "app.notify.Sms.send", id = "python:app.notify.Sms.send" },
    }
    exercise("python abstractmethod", python({ "from abc import ABC, abstractmethod", "", "",
      "class Notifier(ABC):" }, "@abstractmethod"), "python:app.notify.checkout", "app.notify.checkout",
      "notifier.send", impls)
    exercise("python Protocol", python({ "import typing", "", "", "class Notifier(typing.Protocol):" }, "# protocol"),
      "python:app.notify.checkout", "app.notify.checkout", "notifier.send", impls)
    -- a plain method with code is called, not dispatched
    local plain = python({ "", "", "", "class Notifier:" }, "# plain")
    local got = modes(plain, "python:app.notify.checkout", {}, "notifier.send")
    eq(got, { ["python:app.notify.Notifier.send"] = "lazy:9" }, "python: a concrete method is not dispatched")
  else
    print("MISSING PARSER: python (verification gap)")
  end
  check(true, "done")
end)
