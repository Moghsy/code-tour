-- Lesson mode: off by default; when on, a tutor asks in a box, the reader's answer goes back
-- as a lesson request, the reply lands in the box, and none of it touches the box's own Q&A.
local plugin = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(plugin)
vim.o.lines, vim.o.columns = 50, 150
require("code-tour.instance").register = function() end
local sent = {}
require("code-tour.conversation").deliver = function(_, _, prompt, action, cb)
  sent[#sent + 1] = { prompt = prompt, action = action }
  cb(true)
end
local tour = require("tour")
local view = require("code-tour.tour-view")
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local lines = {}
for i = 1, 60 do lines[i] = "local value = " .. i end
vim.fn.writefile(lines, root .. "/source.lua")
local buf = vim.fn.bufadd(root .. "/source.lua")
vim.fn.bufload(buf)
vim.api.nvim_win_set_buf(0, buf)
local n = 0
local function check(v, m) assert(v, m); n = n + 1 end
local function text()
  local out = {}
  for _, row in ipairs(view.state().rows) do
    local c = {}
    for _, chunk in ipairs(row) do c[#c + 1] = chunk[1] end
    out[#out + 1] = table.concat(c)
  end
  return table.concat(out, "\n")
end
local function test()
  local data = {
    { file = "source.lua", start = 1, ["end"] = 3, title = "Top", note = "Top box." },
    { file = "source.lua", start = 10, ["end"] = 12, title = "Later", pending = true },
  }

  -- off by default: a tutor's question is refused and ask stays an ordinary question
  tour.setup({ smooth_scroll = false })
  tour.show(data, { root = root })
  check(tour.lesson_status().enabled == false, "lesson mode is off by default")
  check(not pcall(tour.lesson_ask, "1.1", "What does this return?"), "lesson_ask is refused while off")

  tour.setup({ smooth_scroll = false, lesson = true })
  check(not pcall(tour.setup, { lesson = "yes" }), "lesson must be a boolean")
  tour.setup({ smooth_scroll = false, lesson = true })
  tour.show(data, { root = root })
  check(tour.lesson_status().enabled == true, "lesson mode turned on")

  -- the tutor asks; the reader is taken to the box and sees the question
  tour.next_snippet(1)
  local result = tour.lesson_ask("1.1", "Before reading on: what is value after line 3?")
  check(result.asked == "1.1", "lesson_ask names the box")
  check(tour.state().stop == 1, "the reader is taken to the asked box")
  tour.render(false)
  local shown = text()
  check(shown:find("Tutor ›", 1, true) and shown:find("what is value after line 3", 1, true), "the tutor's question is shown")
  check(not pcall(tour.lesson_ask, "1.1", "again?"), "one unanswered question per box")
  check(not pcall(tour.lesson_reply, "1.1", "too early"), "no reply before the reader answers")

  -- the reader's answer goes to the tutor with a reply command, not as a code question
  tour.ask("I think 3", "stay")
  local request = sent[#sent].prompt
  check(request:find("[code-tour lesson answer]", 1, true), "the answer is a lesson request")
  check(request:find("Learner answer: I think 3", 1, true), "the request carries the answer")
  check(request:find(" lesson reply 1.1 ", 1, true) and request:find("--tour ", 1, true), "the request carries the reply command")
  check(not request:find("[code-tour question]", 1, true), "not sent as a code question")
  shown = text()
  check(shown:find("You ›", 1, true) and shown:find("Waiting for the tutor", 1, true), "the answer waits for the tutor")

  tour.lesson_reply("1.1", "Right: line 3 sets it to 3.")
  shown = text()
  check(shown:find("Right: line 3 sets it to 3.", 1, true), "the reply lands in the box")
  check(#tour.state().stops[1].thread == 0, "lesson turns never enter the box's own Q&A")

  -- with no lesson question pending, ask is an ordinary code question again
  tour.ask("Why a local?", "stay")
  check(sent[#sent].prompt:find("[code-tour question]", 1, true), "ordinary questions still work")
  tour.answer("Scope.", nil)

  -- an unwritten box shows the tutor's question and a placeholder instead of waiting text
  tour.lesson_ask("2.1", "Guess what the next snippet does.")
  check(tour.state().stop == 2, "taken to the unwritten box")
  shown = text()
  check(shown:find("follows your answer", 1, true), "the unwritten explanation says it follows the answer")
  check(shown:find("Guess what the next snippet does.", 1, true), "the question shows before the explanation exists")
  tour.ask("It sets values", "follow")
  check(sent[#sent].action == "follow", "the composer action is kept")
  check(text():find("reading your answer", 1, true), "placeholder while the tutor reads the answer")

  -- a new tour forgets the lesson
  tour.show(data, { root = root })
  tour.render(false)
  check(not text():find("Tutor ›", 1, true), "a new tour starts without lesson turns")
  print("PASS: " .. n .. " lesson assertions")
end
local ok, err = xpcall(test, debug.traceback)
if ok then vim.cmd("qa!") else io.stderr:write(err .. "\n"); vim.cmd("cquit 1") end
