---
name: code-tour
description: Create interactive code tours in Neovim (AST-backed by default, built with `code-tour ast` from the project's symbol graph), show a functional view of methods (`/code-tour functional ENTRY`: a behaviour sketch of what the code achieves, beside its source), answer code-tour editor requests, or use the code-tour knowledge commands to answer codebase questions when a repository has a .code-tour/ directory.
---

Use `python3 <skill-dir>/scripts/code-tour.py` for commands written as `code-tour` below. The outline prints fill commands that name this same script. The CLI sends the tour directly to Neovim. Leave source files untouched when presenting or replying to a tour.

Read the file for the request before running anything. Each one holds the whole workflow for its task; this file only says which one to read.

| The request | Read |
| --- | --- |
| A tour of how code works: `/code-tour`, "walk me through", "how does X work" (the default; it says when to fall back to authored stops) | [references/tours.md](references/tours.md), then [references/ast-tours.md](references/ast-tours.md) for fills and examples |
| A review of a diff, branch or pull request | [references/tours.md](references/tours.md#review-a-diff) |
| `/code-tour functional ENTRY…`, a functional view, a behaviour sketch, or what a method does without reading its code | [references/functional.md](references/functional.md) only |
| A codebase question when the repository has a `.code-tour/` directory | [knowledge queries](references/ast-tours.md#query-the-code-graph) |
| Saving or reopening a tour, stale notes, `[code-tour saved regeneration]` | [references/saved-tours.md](references/saved-tours.md) |

## Answer an editor request

Use the supplied reply command and keep its pane, tour token, and target ID. Answer within the active tour and use the requested payload format. Questions take Markdown. AST fills take region-addressed Markdown when the request specifies it. Ordinary selection, definition, and refine requests take JSON stops.

- For AST requests, including an opened callee or a selection addressed by region ID, use the [AST protocol](references/ast-tours.md#handle-ast-editor-requests).
- For ordinary replies, editor ambiguity, or reader keybindings, see [editor requests and controls](references/editor-requests.md).
- For explicitly saving or reopening a tour, stale notes, or `[code-tour saved regeneration]`, see [saved tours and recovery](references/saved-tours.md).
- For a codebase question backed by the store, see [knowledge queries](references/ast-tours.md#query-the-code-graph).
- `[code-tour lesson answer]` comes from lesson mode: a learner answering a tutor's question in a box. It belongs to the tutoring session that asked it; answer through its `lesson reply` command, never with `--answer`.
