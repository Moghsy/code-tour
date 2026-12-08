-- Line values of a requested example (§12.4). They belong to the live tour, never to the
-- note store, so one reader's scenario does not become a box's explanation.
local M = {}

-- The displayed lines of a stop, which the values were written against.
local function text(live, sn, stop)
  return table.concat(vim.api.nvim_buf_get_lines(live:buf(sn.file), stop.start - 1, stop["end"], false), "\n")
end

local function is_line(key)
  return type(key) == "string" and key:match("^[1-9]%d*$") and tonumber(key)
end

local function optional_text(input, key)
  local value = input[key]
  if value == vim.NIL then value = nil end
  assert(value == nil or type(value) == "string", key .. " must be text")
  return value
end

-- Attach values to the tour. input: { input?, output?, values = { n1 = { ["12"] = text } } }.
-- `stop_of(n)` is the shown stop of a snippet. Nothing is applied unless all of it is valid.
-- Values for another input start a new example; the same or no input continues this one.
function M.apply(live, input, stop_of)
  assert(type(input) == "table" and type(input.values) == "table" and next(input.values),
    'Pass {"input": …, "values": {"n1": {"12": "total = 30"}}}')
  local source = optional_text(input, "source")
  assert(source == nil or source == "generated", "Values written by an agent are generated; only a run records values")
  local given, output = optional_text(input, "input"), optional_text(input, "output")
  local snippets, lines = {}, 0
  for n, values in pairs(input.values) do
    local stop = type(n) == "string" and live.snippets[n] and stop_of(n)
    assert(stop, "No snippet " .. tostring(n) .. " in this tour")
    local sn = live.snippets[n]
    assert(not live:changed(sn), "Source changed; rebuild with code-tour ast (" .. n .. ")")
    assert(type(values) == "table" and next(values), "No values for " .. n)
    local out = {}
    for key, value in pairs(values) do
      local line = is_line(key)
      assert(line and line >= stop.start and line <= stop["end"],
        ("%s: line %s is outside %d-%d"):format(n, tostring(key), stop.start, stop["end"]))
      assert(type(value) == "string" and value:find("%S"), ("%s: the value of line %s must be text"):format(n, key))
      out[key] = value
      lines = lines + 1
    end
    snippets[n] = { text = text(live, sn, stop), values = out }
  end
  local old = live.trace
  local trace = { input = given, output = output, snippets = {} }
  if old and (given == nil or given == old.input) then
    trace.input, trace.output = old.input, output or old.output
    trace.snippets = vim.deepcopy(old.snippets)
  end
  for n, entry in pairs(snippets) do trace.snippets[n] = entry end
  live.trace = trace
  live.recorded = nil
  return { snippets = vim.tbl_count(snippets), lines = lines }
end

-- The example to draw on a stop, or nil when its code is no longer what was traced.
function M.example(live, sn, stop)
  local entry = live.trace and live.trace.snippets[sn.n]
  if not entry or live:changed(sn) or text(live, sn, stop) ~= entry.text then return nil end
  return { source = "generated", input = live.trace.input, output = live.trace.output, values = entry.values }
end

function M.command(ctx)
  return ("%s values --pane %s --tour %s"):format(vim.fn.shellescape(ctx.cli), vim.fn.shellescape(ctx.servername),
    ctx.token)
end

-- How to deliver line values. `when` opens the instruction; `list` is { { sn, stop } }.
function M.help(live, ctx, list, when)
  local lines = {
    when .. " put the concrete value on EVERY executed value-producing line (assignments, call results, branch",
    "decisions, state changes, returns), as a debugger would. The editor draws them at the line ends. Write the",
    "JSON to a file with your file tool (not a heredoc, which repeats it in the conversation), then run:",
    "  " .. M.command(ctx) .. " --file VALUES.json",
    '  with VALUES.json: {"input": "…", "output": "…", "values": {"' .. list[1][1].n .. '": {"<line>": "total = 30"}}}',
    "Keys are current source line numbers. Snippets:",
  }
  for _, item in ipairs(list) do
    lines[#lines + 1] = ("  %s %s:%d-%d"):format(item[1].n, item[2].file, item[2].start, item[2]["end"])
  end
  if live.trace then
    lines[#lines + 1] = "Active example (repeat this input exactly to continue it; another input replaces it): "
      .. vim.json.encode({ input = live.trace.input, output = live.trace.output })
  end
  return table.concat(lines, "\n")
end

return M
