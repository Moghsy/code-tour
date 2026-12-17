# Behaviour sketches: implementation plan

Status: phases 1, 2 and the first part of 4 are implemented as `code-tour functional` (§8). The format below was settled by trying many prototypes in tours and keeping what read best.

A behaviour sketch is a short, structured description of what one method does. It is meant to be read instead of the source. It keeps the method's structure, says each step in concise words, uses notation only for data, and states what the checks have established. It builds on the region tree, sites and effect analysis in [ast-graph.md](ast-graph.md).

## 1. Goal

One page per method that a reader can read once, top to bottom, without knowing the language, and come away knowing:

- what the method is for,
- what it returns, what it changes, and when it leaves early,
- what each part does, in the order the code does it,
- what the reader can assume after each check.

The plugin computes the structure and the facts. The agent writes the words. Every line stays tied to the source, and every callee is one keypress away.

## 2. The format

A worked example, `OrderService.checkout` from `tests/fixtures/java` (confirmed as the reference format, "base 4"). The assertions, shown here after `⟨…⟩`, are drawn by the editor in their own colour at the end of their check line; they are not text in the sketch.

```
checkout(order): charge the order once; if that works, mark it paid and tell the customer
    Returns   Receipt(order.customer, discounted)
              null when order has no lines
              Receipt(result.message, 0) when the charge is refused
    Changes   order.paid, this.processed; sends one notification
    Exits     throws IllegalStateException when order is already paid

Refuse orders that cannot be charged
    order is already paid      → throw IllegalStateException("already paid")
    order has no lines         → return null              ⟨order is unpaid;  order.lines.length ≥ 1⟩

Price the order
    total = the sum of every line's subtotal
    discounted = total after the discount, which is total × (100 - max(order.lines.length, 3))

Charge the card
    result = charge discounted through the gateway (with CardGateway this always succeeds)
    the charge is refused      → return a failure receipt, Receipt(result.message, 0)      ⟨result.ok⟩

Record the success and return
    Effect: mark the order paid
    Effect: this.processed += 1
    Effect: notify the customer that the order is paid (by email or SMS)
    return a receipt, Receipt(order.customer, discounted)
```

### 2.1 Elements

| Element | Rule |
| --- | --- |
| **Purpose line** | `name(params): purpose`, one line, in words. |
| **Summary** | `Returns`, `Changes`, `Exits`: every value the method can return, everything outside it that it changes, and every way it leaves early or throws. It never names a callee. It is the folded view of the method and the text reused wherever the method is called (§2.3). |
| **Sections** | One per top-level region, in source order. There is no structural keyword (`guard`, `loop`). |
| **Section titles** | Verb first, capitalised, short: `Refuse orders that cannot be charged`, `Add one entry per visible item`. They describe the purpose, not the construct. |
| **Steps** | One idea per line, indented under the section. |
| **Early exits** | `condition → outcome`: `limit ≤ 0 → return "none"`. |
| **Effects** | Steps that change something outside the method start with `Effect:`. |
| **Loops** | Said as what they cover: `for the first limit items, in order:`. The counters, `break`s and buffers that only serve the loop are left out. |
| **Assertions** | Floyd-style assertions, bare (no label), drawn in their own highlight colour at the end of the check line that establishes them (`order has no lines → return null      order is unpaid; order.lines.length ≥ 1`). Prototyped and judged okay; right-aligned lines of their own under the section are the alternative. Only **narrowing** assertions: what a check or a loop exit has just ruled out (`limit ≥ 1`, `order is unpaid`). |

### 2.2 Words and notation

Notation is used for **specific data**; words are used for **intent and relationships**. Notation is used only where it reads at least as easily as the sentence and loses no meaning.

- Variables and fields are written as names: `item`, `this.total`.
- Literals are always quoted. A quoted string is always a literal, and an unquoted name is always a variable.
- Built values show their parts: `"- " + item`, never `"- item"`.
- Simple properties and operations use notation: `item.length`, `min(limit, items.length)`.
- Intent, grouping and relationships stay in words: `the first limit items, in order`.

### 2.3 Calls

- **A callee is a phrase**, never a code line (`total = the sum of every line's subtotal`, not `total = order.total()`). The phrase carries a red badge. `ad` on it opens the callee's source and its sketch, and `ao` returns.
- **The phrase is built from the callee's summary**, so a method's summary is written once and reused at every call site.
- **Simple callees are inlined** as what they do (`order.paid = true` instead of a badge on `markPaid`). A callee qualifies when it has one statement, no branches or loops, no project calls and no sink. Getters, setters, constructors and one-line wrappers qualify. The agent may override this, for example to name a subtle one-line formula.

### 2.4 Rejected, with the reason

| Rejected | Why |
| --- | --- |
| A rigid vocabulary (`SET`, `APPEND`, one action per line) | Too close to imperative code again. |
| One compact paragraph | Hard to read, and loses the feel of the code's structure. |
| Diagrams, boxes, lanes, rails, `✕`/`●` markers | Convoluted. Symbols must not need a legend. |
| `↓` hand-off lines and `passes on` lists of values | Not self-explanatory, and they mostly repeat names the reader already knows. |
| `now true` labels | Unnecessary: an assertion's position already says what it is. |
| Floyd's minimum alone (entry, exit, loop invariant) | Leaves the boundaries between parts bare. |
| State, relation and "surprise" assertions | Did not help the reader. Only narrowing assertions are kept. |
| Question titles, an outline of titles, structural words in titles | Slower to read, or redundant. |
| Callee calls written as code lines | Breaks the style. Phrases with badges replace them. |

## 3. Open questions

These still need a round of prototypes in a tour (the third round is in progress):

1. **Example values.** Inline, in their own colour (`CodeTourSketchExample`), never as text in the sketch. A value goes right after the name it belongs to (`total (1300) = …`); a step with no name to attach to gets its value at the end of the line. Rejected: a trace after the method, `e.g.` lines, values on a line below each step. On check lines the value attaches to a name as well (`order (2 lines) has no lines → return null`), so the end of a line belongs to the assertion and the two colours never touch (prototype C0, judged good).
2. **Effects.** Settled: the `Effect:` prefix (§2.1); `(changes X)` after the step was rejected. The plugin checks that every step that reaches an effect set (§5.1) carries it.
3. **Other shapes.** Settled for a switch (`Pipeline.pick`: each case is a `condition → outcome` line), a try/catch (`Pipeline.guarded`: the normal path and the recovery are sections, and `Exits` states what escapes the catch) and recursion (`Catalog.depth`, prototype P1: `Returns` gives the closed form, `the number of ancestors of category (0 for a root)`, and each section title states what its case achieves, `A top-level category is at depth 0`, `Every other category is one level below its parent`). Describing recursion as a walk, or as an operation, was rejected: the reader wants what the code achieves.
4. **Exact conventions.** How variables are marked (plain names or code spans in the rendered view), and how a condition reads inside an expression (`item.length, or "(empty)" if item is blank`).

## 4. Who produces what

| Part of the sketch | Producer | Source |
| --- | --- | --- |
| Sections, their order, their lines | plugin | top-level regions (§7 of ast-graph.md) and their spans |
| Early-exit lines (`condition → outcome`) | plugin, worded by the agent | guard facts (`facts.guards`) plus the `return`/`throw` of each guard arm (new: extract the outcome expression) |
| Narrowing assertions | plugin, worded by the agent | the negation of each guard condition that exits; the negated condition of a loop's `break` |
| `Returns` | plugin, worded by the agent | every `return` expression of the symbol, grouped by the guard or branch that reaches it |
| `Changes` | plugin | effect sets (§5.1) |
| `Exits` | plugin | throws (`metrics.throws`, `new …Exception` sites) and early returns |
| Callee phrases and badges | agent writes the phrase; plugin places the badge | the site it stands for (`sN`), mapped to columns in the sketch text |
| Inlining of simple callees | plugin, overridable by the agent | callee metrics (§2.3) |
| Purpose line, titles, step wording | agent | — |
| Example values | existing example machinery (§12 of ast-graph.md) | tests, recordings or a generated example |

## 5. Implementation

### 5.1 Effect sets (mechanical, first)

`R:has_effect(id)` in `lua/code-tour/ast/route.lua` answers yes or no. Extend it to return the set behind the answer, using the same memoized bottom-up walk and cycle guard:

- `fields`: fields written on `this` or on a parameter, as `order.paid`, `this.processed`,
- `sinks`: library sinks reached (`http.send`, `System.out`, `Files.write`),
- `via`: the callees through which each effect is reached,
- `throws`: exceptions thrown and not caught in the symbol.

Implemented as `R:effects(id)`, next to `has_effect`, which is left as it is: `has_effect` looks only at calls on the success path, while a reader wants every change a call can make, failure paths included. `effects` also renames a callee's `this.x` to the receiver the caller used (`order.markPaid()` writes `order.paid`), and counts a built-in mutator on a field or parameter (`lines.add(line)`) as a change to it. The `Changes` line and the inlining rule both read this set.

### 5.2 The skeleton

A new module, `lua/code-tour/ast/sketch.lua`, builds the skeleton from the region tree of one symbol. For each section it records:

- the region's address, lines and fingerprint;
- its exits, each a condition, an outcome and the site ids they mention;
- its narrowing assertions, each the negated condition and the region it follows;
- the sites inside it, split into those to inline and those to phrase;
- the symbol's summary facts: returns, effect set and exits.

The agent may merge adjacent regions into one section when they serve one purpose. In the example in §2, `Charge the card` covers r3 (the charge) and r4 (the exit when it is refused). The skeleton contains no prose. It is printed to the agent like the outline (§9.2 of ast-graph.md), with one block per section:

```
sketch n1 OrderService.checkout(Order)   write: purpose summary r1-r5
   r1 21-28   exits: order.isPaid() → throw IllegalStateException("already paid")
                     order.getLines().isEmpty() → return null
              assert: !order.isPaid(), order.getLines().size() ≥ 1
   r2 29-30   phrase: s5 order.total, s6 discounts.apply
   r3 31      phrase: s7 gateway.charge
   r4 32-34   exits: !result.ok() → return failed(result.message())
              inline: s10 failed
              assert: result.ok()
   r5 35-39   inline: s11 order.markPaid, s14 receipt · phrase: s13 notifier.send
   summary    returns: receipt(order, discounted) | null | failed(…)
              changes: order.paid (via s11), this.processed, stdout (via s13)
              exits:   throw IllegalStateException
```

### 5.3 Writing the sketch

The agent fills a sketch with one Markdown section, `## sketch`, in the existing fill command (§9.3 of ast-graph.md). In the body, a phrase that stands for a site is written as a link to the site id: `total = [the sum of every line's subtotal](s5)`. On receipt, the plugin:

- replaces each link with its phrase and records a call site at its columns, so the badge lands on the phrase;
- checks the sketch against the skeleton, warning when a section, an exit, a narrowing assertion or an effect is missing, or a site appears in the wrong section;
- right-aligns the assertion lines, so the agent does not have to count columns.

### 5.4 Storage

A sketch is a note on the symbol's root region in the note store (§11 of ast-graph.md). It has the same fingerprint, so it goes stale under the same rules: when the symbol changes, or when a walked callee's summary changes. The summary block is stored separately as well, so that callers can reuse it for their phrases and badge notes without loading the whole sketch.

### 5.5 Showing it

- **Phase 1 (proven in the prototypes):** write each sketch to `.code-tour/sketches/<symbol>.txt` and show it as a snippet. The existing renderer, parts and call-site badges handle it without changes, and the badges open the callee snippets.
- **Phase 2:** a toggle in the tour view that swaps the source for the sketch in place. A sketch section maps to its region, so the cursor on a sketch line highlights the source lines it describes, and the reverse.
- **Highlighting:** assertion lines get their own highlight group (e.g. `CodeTourSketchAssertion`), and inline example values another (e.g. `CodeTourSketchExample`), so steps, assertions and example data are told apart by sight. The example can be toggled with one key.
- **Zoom:** at the overview level, show only the purpose line and summary; at normal and above, show the full sketch.

## 6. Phases

1. **Effect sets** (§5.1), with tests in `tests/ast_route.lua` covering fields, sinks, callees and cycles.
2. **Skeleton and CLI**: `sketch.lua`, plus a proposed `code-tour sketch SYMBOL` command that prints the skeleton. Tests go in a new `tests/ast_sketch.lua`, using `Report.build`, `OrderService.checkout`, `Pipeline.pick`, `Pipeline.guarded` and `Catalog.depth` as fixtures.
3. **Fill and store**: `## sketch` sections, site links, validation against the skeleton, and the note store.
4. **Tour integration**: Phase 1 snippets with badges, and summary reuse at call sites.
5. **Settle the open questions** (§3) with prototype tours, then add example values.
6. **Toggle view and anchoring** (Phase 2 of §5.5).

## 7. Prototypes

The prototypes behind these decisions are tour stops over plain text files, written by hand and kept in the session's scratchpad. They are not part of the repository. They cover translations 1–7 of `Report.build`, mutations A–H2, the title variants G1–G5, the assertion rules R1–R5, and the third round (example placement X1–X3, effects E1–E2, shapes S1–S2).

## 8. As implemented

- `R:effects(id)` in `lua/code-tour/ast/route.lua` (§5.1).
- `lua/code-tour/ast/sketch.lua` builds the skeleton (§5.2) from the `normal` outline's regions: one section per top-level region, each with its exits and its changes. An exit has a `kind` (`guard`, `branch` for an `if`/`else` arm that returns, `case` for a switch case), a condition, an outcome (`(after N steps) return …` when the arm does work first) and, except for a case, the negated condition as its assertion; negation looks only at operators outside strings and brackets. Sites are classed `phrase`, `inline`, `library` or `unknown` (an interface without implementations or a dynamic call: no code to read, collected in `summary.unknown`). Effects map a callee's parameters to the arguments passed, leave out objects created in the method, keep `this.` on field receivers, and are recomputed until stable through mutual recursion. A call that dispatches to several implementations is one site naming them all. The headless `sketch` command returns it as JSON with a `text` printout.
- `code-tour functional ENTRY…` prints the skeleton; `--sketch FILE` reads the agent's Markdown (one `## n1` section per symbol, markup `[phrase](sN)`, `{= value}`, `{assert: claim}`), checks it against the skeleton, writes the plain text to `.code-tour/sketches/<Label>.txt` (kept out of git through `info/exclude`) and shows a tour: per symbol its sketch, with one part per section and a badge on each phrase, then its source. This replaces §5.3's `## sketch` fill for now; storing sketches as notes (§5.4) is not done.
- Stops take `decorations`: `{kind = "assert"|"example", line, col?, text}`. Assertions are drawn at the end of their line in `CodeTourSketchAssert`, examples inline after `col` (or at the end of the line without one) in `CodeTourSketchExample`.
- The skill's "Show a functional view" section and `references/functional.md` tell the agent to do this for `/code-tour functional ENTRY`.
- Not yet: summary reuse at call sites, the toggle view and zoom (§5.5), loop `break` assertions, and grouping `Returns` by the branch that reaches them.
