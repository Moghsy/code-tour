-- specs/behaviour-sketch.md: effect sets (§5.1), the functional view's skeleton (§5.2) and the
-- assertion and example decorations the editor draws on a sketch (§5.5).
--   nvim --clean --headless -l tests/ast_sketch.lua
local t = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/ast_common.lua")
local check, eq = t.check, t.eq
vim.o.lines, vim.o.columns = 50, 140
require("code-tour.instance").register = function() end
require("code-tour.conversation").deliver = function(_, _root, _prompt, _, callback) callback(true) end

local P = "java:shop."

t.finish("ast sketch", function()
  local sketch = require("code-tour.ast.sketch")
  -- negation of a guard's condition: the assertion a passed check establishes
  eq(sketch.negate("order.isPaid()"), "!order.isPaid()", "a call is negated with !")
  eq(sketch.negate("order.getLines().isEmpty()"), "!order.getLines().isEmpty()", "a call chain is negated with !")
  eq(sketch.negate("!result.ok()"), "result.ok()", "a negated call loses its !")
  eq(sketch.negate("limit <= 0"), "limit > 0", "<= becomes >")
  eq(sketch.negate("count == 0"), "count != 0", "== becomes !=")
  eq(sketch.negate("a < b"), "a >= b", "< becomes >=")
  eq(sketch.negate("a && b"), "!(a && b)", "anything else is wrapped")

  if not t.parser() then
    return
  end
  local root = t.project()
  local idx = t.index(root)
  local rt = require("code-tour.ast.route").new(idx)
  local function effects(id)
    idx:type(id:sub(6):match("^([^#]+)"))
    return rt:effects(id)
  end

  -- §5.1 effect sets
  local co = effects(P .. "order.OrderService#checkout(Order)")
  check(vim.tbl_contains(co.fields, "this.processed"), "checkout writes its own counter")
  check(vim.tbl_contains(co.fields, "order.paid"), "markPaid's this.paid is renamed to the receiver: order.paid")
  check(vim.tbl_contains(co.sinks, "http.send"), "the gateway's HTTP call reaches checkout")
  check(vim.tbl_contains(co.sinks, "System.out.println"), "a notifier's print reaches checkout through dispatch")
  eq(co.throws, 1, "checkout throws once")
  local vias = {}
  for _, v in ipairs(co.via) do vias[v.symbol] = v.site end
  eq(vias[P .. "order.Order#markPaid()"], "s11", "the change to order.paid comes through s11")
  local pure = effects(P .. "discount.DiscountPolicy#apply(Order,Money)")
  eq({ #pure.fields, #pure.sinks }, { 0, 0 }, "apply changes nothing: its format calls are pure")
  check(not rt:has_effect(P .. "discount.DiscountPolicy#apply(Order,Money)"), "effects agree with has_effect for a pure method")
  local report = effects(P .. "route.Report#build(List,int)")
  check(vim.tbl_contains(report.fields, "this.total"), "build increments this.total")
  check(vim.tbl_contains(report.fields, "this.lines"), "lines.add on a field is a change to this.lines")
  check(not vim.tbl_contains(report.fields, "this.out"), "appending to a local builder changes nothing outside")
  local guarded = effects(P .. "route.Pipeline#guarded(Path,String)")
  check(vim.tbl_contains(guarded.sinks, "Files.write"), "a write reached through a private helper is an effect")
  eq(#effects(P .. "catalog.Catalog#depth(Category)").fields, 0, "recursion terminates the walk: depth changes nothing")

  -- §5.2 the skeleton
  local sk = assert(sketch.skeleton(idx, { "shop.order.OrderService#checkout", "shop.catalog.Catalog#depth" }))
  eq(#sk.symbols, 2, "one skeleton per entry")
  local s = sk.symbols[1]
  eq(s.label, "OrderService.checkout(Order)", "the first entry first")
  eq(#s.sections, 4, "one section per top-level region")
  eq(#s.sections[1].exits, 2, "the guard region has two early exits")
  eq(s.sections[1].exits[1], { condition = "order.isPaid()", outcome = 'throw new IllegalStateException("already paid")',
    assert = "!order.isPaid()" }, "an exit: its condition, its outcome and what passing it establishes")
  eq(s.sections[1].exits[2].outcome, "return null", "a return outcome")
  eq(s.sites.s5.class, "phrase", "Order.total is a phrase: it loops")
  eq(s.sites.s11.class, "inline", "markPaid is inlined: one statement")
  check(s.sites.s11.effect, "markPaid has an effect")
  eq(s.sites.s13.label, "EmailNotifier.send(String, String) | SmsNotifier.send(String, String)",
    "a dispatching call is one site naming every implementation")
  eq(#s.sites.s13.targets, 2, "and keeps every target")
  eq(s.summary.returns, { "null", "failed(result.message())", "receipt(order, discounted)" }, "every return, in order")
  eq(s.summary.throws, { 'new IllegalStateException("already paid")' }, "every throw")
  check(vim.tbl_contains(s.sections[4].changes, "this.processed"), "the success region changes this.processed")
  local d = sk.symbols[2]
  eq(d.sections[1].exits[1].assert, "category.parent() != null", "depth's base case establishes a parent")
  eq(d.sites.s3.target, P .. "catalog.Catalog#depth(Category)", "the recursive call targets the method itself")
  local text = sketch.text(sk)
  check(text:find("functional n1 OrderService.checkout(Order)", 1, true), "the text names each symbol")
  check(text:find("exit    order.isPaid() → throw", 1, true), "the text lists exits")
  check(text:find("[effect]", 1, true), "the text marks calls with an effect")

  -- §5.5 decorations: assertions at the end of their line, example values after a name
  require("tour").setup({ smooth_scroll = false, keys = false })
  local file = root .. "/sketch.txt"
  vim.fn.writefile({ "f(x): add one", "Check the input", "    x is null     → return 0", "    y = x + 1" }, file)
  require("tour").show({ { file = file, start = 1, ["end"] = 4, note = "f", decorations = {
    { kind = "assert", line = 3, text = "x is not null" },
    { kind = "example", line = 4, col = 5, text = "2" },
    { kind = "example", line = 4, text = "at the end" },
  } } }, { root = root })
  local buf = vim.fn.bufnr(file)
  local found = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, vim.api.nvim_get_namespaces().CodeTourSource, 0, -1, { details = true })) do
    for _, c in ipairs(m[4].virt_text or {}) do
      if c[2] == "CodeTourSketchAssert" or c[2] == "CodeTourSketchExample" then
        found[#found + 1] = { row = m[2], col = m[3], text = c[1], group = c[2], pos = m[4].virt_text_pos }
      end
    end
  end
  table.sort(found, function(a, b) return a.row * 1000 + a.col < b.row * 1000 + b.col end)
  eq(found, {
    { row = 2, col = 0, text = "   x is not null", group = "CodeTourSketchAssert", pos = "eol" },
    { row = 3, col = 0, text = "   at the end", group = "CodeTourSketchExample", pos = "eol" },
    { row = 3, col = 5, text = " (2)", group = "CodeTourSketchExample", pos = "inline" },
  }, "an assertion at the end of its line, a value after its name, a value without a column at the end")
  check(vim.api.nvim_get_hl(0, { name = "CodeTourSketchExample", link = false }).italic, "example values are italic")
  local ok, err = pcall(require("tour").show, { { file = file, start = 1, ["end"] = 4, note = "f",
    decorations = { { kind = "assert", line = 9, text = "x" } } } }, { root = root })
  check(not ok and tostring(err):find("Decoration outside stop", 1, true), "a decoration outside its stop is refused")
end)
