-- Lesson mode (opt-in, `lesson = true` in setup): a tutoring agent poses a question in a
-- box, the reader answers it with the ask key, and the agent replies, usually filling the
-- box's explanation only afterwards. Lesson turns belong to the reader, not to the code:
-- they live here for the editor session and are never written to the `.code-tour/` store
-- or to saved tours. Everything lesson-specific is in this file, so it can be removed by
-- deleting it and its few call sites (grep for `lesson`).
local M = {}

local turns = {} -- box key -> list of { prompt, answer?, reply?, error? }

function M.enabled(opts)
  return opts ~= nil and opts.lesson == true
end

function M.reset()
  turns = {}
end

-- A cancelled tour rejects late replies, so answers still waiting say so.
function M.cancel()
  for _, list in pairs(turns) do
    for _, turn in ipairs(list) do
      if turn.answer and not turn.reply then turn.error = "Cancelled" end
    end
  end
end

-- AST boxes keep their region address across refreshes and re-projections; other boxes
-- are identified by their serial.
local function key(box)
  return box.anchor or ("uid:" .. tostring(box.uid))
end

function M.turns(box)
  return turns[key(box)] or {}
end

-- The tutor's question still waiting for the reader's answer, if any.
function M.pending(box)
  local list = M.turns(box)
  local last = list[#list]
  return last and not last.answer and last or nil
end

-- The reader's answer still waiting for the tutor's reply, if any.
function M.awaiting(box)
  for _, turn in ipairs(M.turns(box)) do
    if turn.answer and not turn.reply then return turn end
  end
end

function M.ask(box, prompt)
  assert(type(prompt) == "string" and prompt:find("%S"), "Lesson question is empty")
  assert(not M.pending(box), "This box already has an unanswered lesson question")
  local list = turns[key(box)] or {}
  turns[key(box)] = list
  list[#list + 1] = { prompt = prompt }
  return list[#list]
end

function M.answer(box, text)
  local turn = assert(M.pending(box), "No lesson question in this box")
  turn.answer = text
  return turn
end

function M.reply(box, text)
  assert(type(text) == "string" and text:find("%S"), "Lesson reply is empty")
  local turn = assert(M.awaiting(box), "No lesson answer waiting for a reply in this box")
  turn.reply, turn.error = text, nil
  return turn
end

-- Markdown for each turn, in the Q&A frame's style: the tutor's question, the reader's
-- quoted answer, then the reply or a status line.
function M.render(box, hint)
  local out = {}
  for _, turn in ipairs(M.turns(box)) do
    local lines = { "**Tutor ›** " .. turn.prompt }
    if turn.answer then
      local quoted = {}
      for line in (turn.answer .. "\n"):gmatch("(.-)\n") do quoted[#quoted + 1] = "> " .. line end
      quoted[1] = "> **You ›** " .. quoted[1]:sub(3)
      lines[#lines + 1] = table.concat(quoted, "\n")
      if turn.reply then
        lines[#lines + 1] = turn.reply
      elseif turn.error then
        lines[#lines + 1] = "**✗ Delivery failed:** " .. turn.error
      else
        lines[#lines + 1] = "*⏳ Waiting for the tutor…*"
      end
    else
      lines[#lines + 1] = "*Answer with " .. (hint or ":CodeTourAsk") .. "*"
    end
    out[#out + 1] = table.concat(lines, "\n\n")
  end
  return out
end

-- The note shown in place of an explanation that has not been written yet while the
-- box holds a lesson question: the explanation follows the answer.
function M.placeholder(box)
  if M.pending(box) then return "*The explanation follows your answer to the tutor's question below.*" end
  if M.awaiting(box) then return "*The tutor is reading your answer.*" end
end

function M.request(args)
  return table.concat({
    "[code-tour lesson answer] tour: " .. args.tour,
    ("box %s · %s:%d-%d"):format(args.box, args.file, args.start, args["end"]),
    "Tutor question: " .. args.prompt,
    "Learner answer: " .. args.answer,
    "Reply (Markdown on stdin): " .. args.reply,
    "Then fill the box's explanation if it is still pending.",
  }, "\n")
end

return M
