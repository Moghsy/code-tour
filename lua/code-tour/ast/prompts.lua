-- Requests from the editor to the agent for AST tours (specs/ast-graph.md §9.5). Each
-- carries only the outline lines it concerns and the fill command, never the full tour,
-- and never a path, line or column to send back: the agent answers by box id.
local M = {}

local function fill_help(command)
  return table.concat({
    "Fill: write the snippet's Markdown to the file the command names (with your file tool, not a shell",
    "heredoc, so the boxes stay out of the conversation), one section per box; the first paragraph is the",
    "gist, the rest the body. Then run the command; it prints only the result.",
    "Stream the writes: one fill per snippet, carrying every box of that snippet, sent as soon as that snippet",
    "is written, so the reader sees it while the next is written. Never gather several snippets into one fill.",
    "  " .. command,
    "  with the file holding:",
    "  ## overview",
    "  …",
    "  ## r2",
    "  …",
    "Then the same for the next snippet (replace <n> in the command and the file name). One unknown heading",
    "rejects the whole fill.",
  }, "\n")
end

-- `:CodeTourAst` (editor-initiated): the whole outline as one request.
function M.tour(live, ctx)
  return table.concat({
    "[code-tour ast] Write the explanations for this AST tour (project " .. live.root .. ").",
    "Write snippets in walk order, the reader's first, gist and body together, one fill per snippet.",
    "",
    live:outline(ctx),
    "",
    fill_help(live:fill_command(ctx.cli, ctx.servername, ctx.token)),
  }, "\n")
end

-- Opening a tour with boxes to write, or raising its detail: the snippets that need it.
function M.write(live, ctx, list, why)
  return table.concat({
    "[code-tour ast] write — " .. (why or "boxes to write") .. " (" .. live.detail .. " detail, project " .. live.root
      .. ")",
    "",
    live:snippet_outline(list),
    "",
    fill_help(live:fill_command(ctx.cli, ctx.servername, ctx.token)),
  }, "\n")
end

-- `ad` on a lazy site: the new snippet's outline and the caller's box.
function M.snippet(live, ctx, sn, caller, values)
  local lines = {
    ("[code-tour ast] %s %s — the reader opened this call (%s detail, project %s)"):format(sn.n, sn.label,
      live.detail, live.root),
    "",
    live:snippet_outline({ sn }),
  }
  if caller then
    lines[#lines + 1] = ""
    lines[#lines + 1] = ("Called from %s (%s), box %s:"):format(caller.n, caller.label, caller.box)
    lines[#lines + 1] = caller.note
  end
  if values then
    lines[#lines + 1] = ""
    lines[#lines + 1] = values
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = fill_help(live:fill_command(ctx.cli, ctx.servername, ctx.token, sn.n))
  return table.concat(lines, "\n")
end

-- `ae`/`aE` on a selection inside an AST snippet: the region it maps to (§7).
--   args: { sn, boxes = {"r7", …} (the first is the selection's), synthetic, context?,
--           text (the selected code), fresh? (the boxes are already explained), values? (how to
--           deliver line values, when the reader gave context) }
function M.explain(live, ctx, args)
  local sn = args.sn
  local lines = {
    ("[code-tour explain] %s %s, box %s (%s detail, project %s)"):format(sn.n, sn.label, args.boxes[1], live.detail,
      live.root),
  }
  if args.fresh then
    lines[#lines + 1] = "These boxes are already explained. Follow the reader's context; rewrite a box only if it asks for that."
  end
  if args.synthetic and not args.fresh and #args.boxes > 1 then
    lines[#lines + 1] = ("The selection split its region: write %s for the selected statements and %s for the rest."):format(
      args.boxes[1], table.concat(args.boxes, ", ", 2))
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = live:snippet_outline({ sn })
  lines[#lines + 1] = ""
  lines[#lines + 1] = "Selected code:"
  lines[#lines + 1] = args.text or ""
  if args.context and args.context:find("%S") then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Reader's context: " .. args.context
  end
  if args.values then
    lines[#lines + 1] = ""
    lines[#lines + 1] = args.values
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = fill_help(live:fill_command(ctx.cli, ctx.servername, ctx.token, sn.n))
  return table.concat(lines, "\n")
end

return M
