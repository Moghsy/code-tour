-- Line values of a requested example on a live AST tour (specs/ast-graph.md §12.4).
--   nvim --clean --headless -l tests/ast_trace.lua
local t = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/ast_common.lua")
local check, eq = t.check, t.eq
vim.o.lines, vim.o.columns = 50, 140
require("code-tour.instance").register = function() end
local sent = {}
require("code-tour.conversation").deliver = function(_, _, prompt, _, cb)
  sent[#sent + 1] = prompt
  if cb then cb(true) end
end
vim.notify = function() end

t.finish("ast trace", function()
  if not t.parser() then return end
  local tour, stops = require("tour"), require("code-tour.stops")
  tour.setup({ keys = false, smooth_scroll = false })
  local root = t.project()
  local function open()
    tour.ast_tour({ entries = { "OrderService#checkout" }, overrides = t.route(), root = root, cache_dir = t.cache,
      store = require("code-tour.ast.notes").new() })
    return tour.state()
  end
  local s = open()
  local function find(anchor)
    for _, stop in ipairs(tour.state().stops) do
      for _, box in ipairs(stops.boxes(stop)) do
        if box.anchor == anchor then return stop, box end
      end
    end
  end
  -- eol annotations of the current stop by 1-based line
  local function labels()
    local stop = tour.state().stops[tour.state().stop]
    local out = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(stop.buf, vim.api.nvim_get_namespaces().CodeTourSource, 0, -1,
      { details = true })) do
      for _, chunk in ipairs(m[4].virt_text_pos == "eol" and m[4].virt_text or {}) do
        if chunk[2] == "CodeTourExample" then out[m[2] + 1] = chunk[1] end
      end
    end
    return out
  end
  local n1, n2 = find("n1"), find("n2")
  local line, line2 = n1.start + 1, n2.start + 1
  local function send(values, input) return tour.ast_values({ input = input, values = values }) end
  local function refuses(opts, why, label)
    local ok, err = pcall(tour.ast_values, opts)
    check(not ok and tostring(err):find(why, 1, true), label .. ": " .. tostring(err))
  end

  -- display
  eq(send({ n1 = { [tostring(line)] = "total = 30" } }, "two lines"), { snippets = 1, lines = 1 }, "values attach")
  eq(labels(), { [line] = "  ⇒ [generated] total = 30" }, "and are drawn at the line end, labelled")

  -- all or nothing
  refuses({ values = { n1 = { [tostring(line)] = "x" }, n99 = { ["1"] = "x" } } }, "No snippet n99", "unknown snippet")
  refuses({ values = { n1 = { [tostring(n1["end"] + 1)] = "x" } } }, "is outside", "line outside")
  refuses({ values = { n1 = { [tostring(line)] = { value = "x" } } } }, "must be text", "non-text value")
  refuses({ source = "recorded", values = { n1 = { [tostring(line)] = "x" } } }, "generated", "agents cannot claim a run")
  refuses({ values = {} }, "Pass", "no values")
  eq(labels()[line], "  ⇒ [generated] total = 30", "a refused batch changes nothing")

  -- continuation and replacement
  send({ n2 = { [tostring(line2)] = "sum = 30" } }, "two lines")
  check(find("n1").recorded_example and find("n2").recorded_example, "the same input continues the example")
  check(find("n2").recorded_example.values[tostring(line2)] == "sum = 30", "the second snippet has its values")

  -- notes are unaffected, and a box stays to be written
  check(not select(2, find("n1")).note:find("total = 30", 1, true), "the explanation does not contain the example")

  -- requests carry the command and the active example
  local stop = find("n1")
  local selection = require("code-tour.selection").capture(s, { buf = stop.buf, start = line, ["end"] = line })
  tour.explain_range(selection, "show an example")
  check(sent[#sent]:find("values --pane", 1, true) and sent[#sent]:find("two lines", 1, true), "aE names the values command")
  local anchor = sent[#sent]:match("box (r%d+)")
  tour.fill("n1", "## " .. anchor .. "\nGist.\n\nBody.")
  eq(s.ast:status(s.ast:resolve_anchor("n1." .. anchor)), "fresh", "the box is fresh")
  local before = #sent
  selection = require("code-tour.selection").capture(s, { buf = stop.buf, start = line, ["end"] = line })
  tour.explain_range(selection)
  eq(#sent, before, "a plain ae on a fresh box asks nothing")
  tour.explain_range(selection, "show an example")
  check(#sent == before + 1 and sent[#sent]:find("already explained", 1, true)
    and sent[#sent]:find("show an example", 1, true) and sent[#sent]:find("values --pane", 1, true),
    "aE on a fresh box reaches the agent")
  check(labels()[line], "the values survive a selection split")
  tour.ast_trace("an empty order")
  check(sent[#sent]:find("[code-tour trace] n1", 1, true) and sent[#sent]:find("an empty order", 1, true)
    and sent[#sent]:find("  n2 ", 1, true), "CodeTourTrace covers the main flow")
  tour.fill("n1", "## overview\nCheck out.\n\nBody.")
  local question = tour.ask("show an example", "stay")
  check(question and question:find("values --pane", 1, true), "a question names the values command")

  send({ n1 = { [tostring(line)] = "total = 0" } })
  tour.answer("The order is empty.", "1.1")
  eq(vim.tbl_map(function(turn) return turn.answer end, find("n1").thread), { "The order is empty." },
    "a question is answered after its values were drawn")
  tour.ask("and executed?", "stay")

  -- one example at a time
  send({ n1 = { [tostring(line)] = "total = 0" } }, "empty order")
  check(not find("n2").recorded_example, "another input replaces the example")
  s.ast.recorded = { source = "recorded", values = {} }
  send({ n1 = { [tostring(line)] = "total = 0" } })
  check(s.ast.recorded == nil and s.ast.trace.input == "empty order", "values replace a recording")

  -- a captured scenario is drawn in place of the generated values
  local recordings = require("code-tour.ast.recordings")
  local start, valid = recordings.start, recordings.valid
  recordings.valid = function() return true end
  recordings.start = function(live, target, opts, done)
    done({ source = "executed", test = target.id, values = { [live.snippets.n1.symbol] = "order = 7" } })
  end
  tour.ast_scenario({ box = "n1", source = "class CodeTourScenario {}" })
  recordings.start = start
  check(vim.tbl_contains(vim.tbl_values(labels()), "  ⇒ [executed] order = 7"), "a scenario draws executed values")
  recordings.valid = valid

  -- clearing, and fills that carry values
  send({ n1 = { [tostring(line)] = "total = 1" } }, "again")
  vim.cmd("CodeTourTrace!")
  eq(labels(), {}, "CodeTourTrace! removes the values")
  local ok, err = pcall(tour.fill, "n1", { r2 = { gist = "G", example = { text = "t", source = "generated", values = { ["1"] = "x" } } } })
  check(not ok and tostring(err):find("code-tour values", 1, true), "a fill does not drop values silently: " .. tostring(err))

  -- changed code: withheld and refused
  send({ n1 = { [tostring(line)] = "total = 1" } }, "again")
  vim.api.nvim_buf_set_lines(n1.buf, line, line, false, { "        int unused = 42;" })
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = n1.buf })
  check(not find("n1").recorded_example, "values on edited code are withheld")
  refuses({ values = { n1 = { [tostring(line)] = "x" } } }, "Source changed", "values for edited code")
end)
