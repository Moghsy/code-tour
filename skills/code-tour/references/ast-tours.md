# AST tour protocol and knowledge queries

The plugin checkout contains the full protocol in `specs/ast-graph.md`. See §8.6 for detail and ratings, §9 for agent fills and overrides, §12 for examples, §13 for knowledge queries, and §16 for the command and option table.

## Write AST-backed tours

Start with `code-tour ast ENTRY`. Use the returned region IDs and fill commands. Read the source and write the gist and body in the same pass. Each Markdown section starts with `## overview` or a region ID such as `## r2`. The first paragraph is the gist. Explain what the code accomplishes, what it reads or changes, and how it hands off to the next region. Use the current code as the authority. Treat older prose in a brief as a draft about older code. Put a route explanation in a separate section such as `## edge s3`, adding the caller ID or a `>SYMBOL` suffix if needed. A standard example can follow a box body under `### Example (generated)`. Use the source label that matches the evidence.

Write the entry overviews and route edge notes in the originating conversation. Give workers whole snippets in walk order, starting where the reader is; one worker may take several light snippets. Use the highest tier among a worker's snippets and the configured model for that tier. A worker runs `code-tour brief N --tour T`, reads interfaces and code, and streams: it fills each snippet directly with `code-tour --fill N --tour T --model M --markdown --file F` as soon as that snippet is written, one fill per snippet, never one fill for all of them. It reports only `done` or `escalate: REASON`. Escalate an uncertain snippet one tier. Consider the model that wrote a box when following up on a reader question or raising its detail. Write the fills yourself if delegation or model mappings are unavailable. For a fallback result, author stops using the ordinary tour workflow below.

## Examples and line values

When the reader asks for an example, sample values or data flow (in the conversation, a question, an explain context or a `[code-tour trace]` request), put the values on the source lines as a debugger would. Pick one concrete input and carry it through every connected snippet it reaches:

```sh
# values.json, written with your file tool:
# {"input": "order of 2 lines, 10% discount", "output": "27.00",
#  "values": {"n1": {"22": "total = 30.00", "25": "discounted = 27.00"}, "n2": {"41": "returns 30.00"}}}
code-tour values --pane P --tour T --file values.json
```

Keys are current absolute line numbers inside the snippet, read from the file just before sending. Annotate every executed value-producing line, following [the annotation rules](authored-tours.md#nested-calls-and-explanation-depth); values here are plain text. Work them out from the code and never guess an unknown result. One bad line rejects the batch. Repeat the same `input` (or omit it) to add snippets to the active example; another input replaces it, and `--clear` removes it. The editor labels these values `generated`. Answer a question through its own reply command too, briefly.

For a question about Java code, prefer real values: supply a scratch `CodeTourScenario.java` containing a standalone launcher method that constructs the inputs and calls the relevant symbol. Submit it with `code-tour scenario BOX FILE --tour T` using the pending question's box ID. The editor captures locals at region boundaries when the configured debugger can run the scenario with project consent, draws them on the lines labelled `executed`, and answers the question itself. Do not send `code-tour values` while it runs or after it succeeds. When asked for a fallback, use `code-tour values` and answer with an illustrative example labelled `generated`.

## Handle AST editor requests

A `[code-tour ast]` message already refers to a live tour. It can ask for its outline, boxes that became pending after an adjustment, or a newly opened callee. Fill the requested boxes in walk order through the supplied command. For a `[code-tour explain]` prompt that supplies AST region IDs and asks for Markdown, fill the named regions through that command. If a selection split a region, write the selected region and the remaining regions named in the request. Use the prompt's format to distinguish this from a selection request for JSON stops.

The first paragraph of each section is the gist. A snippet-specific fill accepts headings such as `## overview` and `## r2`. Stream the writes: send one fill per snippet, carrying every box of that snippet, as soon as it is written, so the editor shows it while the next is written. Do not gather several snippets into one fill. Write the Markdown to the file the fill command names and run the command; do not pipe it on stdin. One unknown heading rejects the whole fill. Preserve the pane and tour token from the live outline. Use `code-tour adjust --tour T` for requested route or detail changes and use the new outline and fill commands it returns.

## Query the code graph

- `code-tour flow ENTRY --route route.json` shows the flow you named without opening a tour. `code-tour explain SYMBOL` reads fresh notes and tests.
- `code-tour callers SYMBOL` lists call sites. `code-tour impact SYMBOL` reports transitive callers, dependent notes, and tests. Use `code-tour path A B` for connections or `code-tour search "TEXT"` to find symbols and notes.
- Queries use headless Neovim by default. Use `--pane P` when the answer needs the running editor's unsaved buffers. Use `--json` or `--budget N` when you need structured or bounded output.
- `code-tour note SYMBOL FILE` can write a coding note using the region IDs from `explain` or `flow`. Use current source to verify what the stored notes tell you.

## The persisted graph

`code-tour codegraph` writes the project's resolved symbol graph to `.code-tour/graph.json` (node-link JSON, kept out of git like the notes). It is reused while no source file, language setting, boundary rule or synthesizer changed, and otherwise rebuilt incrementally, because unchanged files are never re-extracted. Pass `--rebuild` to force it. Read it before designing a tour: every call link carries its `confidence` and `via`.

`code-tour analyze VIEW` (`--json` for compact JSON, errors included) reads that graph and computes lazily, caching in `.code-tour/analysis.json` until a source file changes: `communities` (clusters of related symbols, named by package and type; `--members` lists them; test code is left out unless you pass `--tests`), `gods` (the symbols with the most callers and callees), `crossings` (calls that span two communities) and `neighbors SYMBOL` (callers and callees with their confidence and `via`). These are facts about the graph's shape, not a ranking of what matters: use them to understand the code, then design the route yourself.

`code-tour analyze kb` is the knowledge base: one status per symbol, joined by symbol id from the graph, the stored notes (with their Q&A) and the concepts. Counts say how many symbols are `fresh`, `stale` (`code changed`, or `callee changed` with the callees named), `orphaned` (the symbol is gone) or `missing` (in the graph, never explained; `--limit` caps the list, `--tests` includes test code). `regenerate` lists the stale symbols callee first. Reuse every fresh note as it is and rewrite only those, then the missing ones the question needs. `code-tour ast --stale` does the first part in one command: it opens a tour whose entries are the `regenerate` list (`--limit N`, default 10, run again for the rest), so the outline holds exactly the boxes to write, callee first, and each shows the previous explanation as its draft. Questions and answers belong to the code they were asked about: when a note is rewritten for changed code, its older Q&A is removed.

To decide what to explain next, read `coverage` in the same report: for each community, how many of its symbols have a note (`explained`), how many of those are still `fresh`, and how many there are (`symbols`). It is a fact about the project, listed in the communities' own order, not a ranking. Pick an area that matters for the question, look at its symbols with `analyze communities --members` and `analyze neighbors SYMBOL`, design the route yourself and open it with `code-tour ast ENTRY --route route.json`. Symbols already explained come back fresh; only the rest are boxes to write.

`code-tour concept add NAME --members SYMBOL… --summary TEXT` records a concept: an idea you name and the symbols that implement it, written while you explain code. Concepts go stale member by member when the code changes (`concept list` shows which), appear in `analyze neighbors` and `analyze concepts`, and exist only when you write them: the plugin extracts nothing semantic itself.

## Worked example

Question: "what happens when an order is placed?"

```sh
# 1. understand: the shape of the project, then the entry's neighbourhood
code-tour analyze communities --limit 8          # clusters of related symbols
code-tour analyze neighbors OrderService#checkout # callers and callees, with confidence and via
code-tour analyze crossings                       # calls that cross a cluster boundary

# 2. design the route yourself and send it (level 0 = main walk, 1-5 = optional branches)
cat > /tmp/route.json <<'JSON'
[{"from": "OrderService#checkout", "to": "Order#total", "level": 0},
 {"from": "Order#total", "to": "Line#subtotal", "level": 0},
 {"from": "OrderService#checkout", "to": "CardGateway#charge", "level": 0},
 {"from": "OrderService#checkout", "to": "Notifier#send", "level": 3, "site": "email.send"}]
JSON
code-tour ast OrderService#checkout --route /tmp/route.json

# read the outline: a `warning: route …` line means an edge matched no call; a `gap:` is a routed call
# the code cannot follow. Close a gap with --edge or ast.boundaries. Change the route with adjust:
# --route replaces the whole route (send the corrected file), --add-route/--walk/--branch add edges
code-tour adjust --tour T --route /tmp/route.json
code-tour adjust --tour T --branch 'OrderService#checkout -> Order#markPaid@2'

# 3. explain, then keep what you learned
# write n1's sections to the file the fill command names, with your file tool, then:
code-tour --fill n1 --tour T --pane P --markdown --file "$TMPDIR/code-tour-$UID/fills/T-n1.md"
code-tour concept add "Order totalling" --members Order#total DiscountPolicy#apply --summary "Sums lines, applies discounts."
```

A route that names a call by symbol applies to every call site of that callee in the caller; add `"site": "email.send"` (the call as written) to name one. A call you do not name stays lazy, and the reader can still open it. A call that dispatches to several implementations takes one level per implementation: route the one that runs at level 0 and the others at the level they deserve; an implementation you do not name is left out.

## Jumps and code outside the AST

The graph shows calls only, so configuration, registrations and name-based dispatch that explain the flow must be found by reading and added here, in the first tour. A key press reaching a function, for example, needs the default bindings and the command table beside the calls.

A route edge is a call unless it says `"kind": "jump"`. A jump goes where the code does not call: the interface or type that defines an API, a route table, a config file, a client in another repository. It never replaces a real call's target, so do not use `--edge` for this.

```json
[{"from": "OrderController#postOrder", "to": "PaymentGateway", "kind": "jump", "at": "gateway", "level": 0},
 {"from": "OrderService#checkout", "to": {"file": "../web/src/api.ts", "start": 12, "end": 30, "label": "Web client"}, "kind": "jump", "level": 1}]
```

- `to` is a symbol, a type (its declaration is shown) or a `{"file", "start", "end", "label"?}` range in any language. `from` can be a range too, and a range end makes the edge a jump. A relative `file` is read against the project (or workspace) root, not your current directory; when it is missing, the warning shows the path it resolved to and that root.
- `at` is the text in `from` the jump hangs from, and `"line": N` picks the line. It decides which box offers the jump and where the walk takes it. Without `at`, it hangs from the declaration.
- A file outside the project, given as an absolute path or relative to it, is read from its own checkout and shows as `@NAME/path`. Nothing is written there; its notes live in this project's store and go stale when its code changes.
- To start a tour in non-AST code, pass the range with `--add` (no `site`), then route from it: rate its declared sites (`--rate n1.s1=0`), or add a jump with the range as `from`.
- The outline marks jumps `(jump: TARGET)`. Fill them like any snippet. A warning such as `jump A -> B: no "text" in A` means the anchor was not found.

## Fill ids, Markdown and partial fills

Fill ids look like `n13`, a snippet of the live tour; anything else is refused before the editor is asked. Pass `--markdown` with `--fill` so the input is never parsed as JSON, and `--file F` so the Markdown is read from the file you wrote instead of stdin; a complete fill deletes its file. A fill refused because an `adjust` replaced its token names the live token: rewrite the boxes against the outline that adjust returned (a split or merge can change region ids) and send them with its fill commands. A fill that leaves boxes unwritten returns `partial: true`, a `warning` and the `remaining` list, and the CLI repeats the warning on stderr: keep filling until `remaining` is empty.

## Resolution limits and configuration

Calls are bound by receiver type only; a call whose receiver type is unknown stays unresolved and is never matched by bare name. Generated members (Lombok `@Builder`, `@Getter`, `@Setter`, `@Data`, `@Value` and constructors) are synthesized from annotations by `ast/synth.lua`; add rules for other generators with `ast.synthesizers = { java = { Annotation = function(type, api) return { specs } end } }`. Continue calls the language cannot follow with `ast.boundaries = { { call = "AWSLambda.invoke", to = "OrderHandler#handleRequest" } }`; such edges are `INFERRED` and print `via configured boundary`.
