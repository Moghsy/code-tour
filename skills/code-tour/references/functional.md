# Functional views

A functional view is a behaviour sketch: one page per method that the reader reads instead of the source. It keeps the method's structure, says each step in concise words, uses notation only for data, and states what each check has established. The full design is in `specs/behaviour-sketch.md` in the plugin.

## Workflow

Show a behaviour sketch, not an AST tour:

1. Run `code-tour functional ENTRY…` (entries as for `code-tour ast`). It prints the skeleton per symbol: sections (`r1 21-28 guard`), each early exit with the assertion passing it establishes, the calls to write as phrases, the simple calls to inline, the changes, and the summary's returns, changes and throws. It ends with the file to write and the show command. A fallback means no functional view: say so.
2. Read the source, and the source of every phrase call, so that each phrase says what the call achieves.
3. Write the sketch to the named file with your file tool: one `## n1` section per symbol, in the format below. Mark a call as `[phrase](s5)`, an example value as `{= value}` right after its name, and an assertion as `{assert: claim}` at the end of its check line.
4. Run the show command. It checks the sketch against the skeleton: fix every `warning:` (a phrase call left out, an exit without `→`, a change without `Effect:`) and run it again. The reader sees the sketch with a badge on each phrase, and the source after it.

```
code-tour functional shop.order.OrderService#checkout          # prints the skeleton, the file to write and the show command
# write the sketch file
code-tour functional shop.order.OrderService#checkout --sketch FILE   # checks it, then shows sketch and source
```

`--dry-run` prints the stops without opening them. Several entries give one sketch each, in order.

## The file

One `## n1` section per symbol (the skeleton's `functional n1 …` line). Inside it:

```
## n1
checkout(order): charge the order once; if that works, mark it paid and tell the customer
    Returns   Receipt(order.customer, discounted)
              null when order has no lines
              Receipt(result.message, 0) when the charge is refused
    Changes   order.paid, this.processed; sends one notification
    Exits     throws IllegalStateException when order is already paid

Refuse orders that cannot be charged
    order {= not paid} is already paid      → throw IllegalStateException("already paid")      {assert: order is unpaid}
    order {= 2 lines} has no lines          → return null                                       {assert: order.lines.length ≥ 1}

Price the order
    total {= 1300} = [the sum of every line's subtotal](s5)
    discounted {= 1261} = [total after the discount](s6), which is total × (100 - max(order.lines.length, 3)) / 100

Charge the card
    Effect: result {= ok} = [charge discounted through the gateway](s7)
    the charge {= accepted} is refused      → return [a failure receipt](s10), Receipt(result.message, 0)      {assert: result.ok}

Record the success and return
    Effect: order.paid = true
    Effect: this.processed {= 0 → 1} += 1
    Effect: [notify the customer](s13) that the order is paid (by email or SMS)
    return [a receipt](s14), Receipt(order.customer, discounted)
```

## Markup

| Write | The reader sees |
| --- | --- |
| `[phrase](s5)` | the phrase with a red badge; `ad` opens the call's source, `ao` returns |
| `name {= value}` | an example value drawn in its own colour right after the name; a value at the end of a line with no name before it |
| `{assert: claim}` at the end of a check line | the assertion drawn in its own colour at the end of that line |

## Rules

- **Purpose line**: `name(params): purpose`, one line, in words.
- **Summary**: `Returns`, `Changes`, `Exits`, indented under the purpose line. Every value the method can return, everything outside it that it changes, every way it leaves early or throws. The skeleton's `returns`, `changes` and `throws` lines list them. Never name a callee here.
- **Sections**: one per top-level region (`r1`, `r2`, …), in source order. Merge adjacent regions when they serve one purpose. A section title starts at column 0, verb first, and says what the part achieves (`Refuse orders that cannot be charged`), never the construct (`guard`, `loop`). Steps are indented under it, one idea per line.
- **Early exits**: `condition → outcome`, one per skeleton `exit` line, with the skeleton's `assert:` reworded as the `{assert: …}` at the end of the line. Assertions only narrow: they state what the check has just ruled out. Exits come from guards, from `if`/`else` branches that return, and from switch cases (`code == 1 → …`, `otherwise → …`); a case has no `assert:`, so write none. An outcome such as `(after 2 steps) return 0` means the arm does work first: say that work in words before the `→` or on the line above.
- **Effects**: a step that changes something outside the method starts with `Effect:`. The skeleton marks the calls with `[effect]` and lists other changes as `effect`.
- **Calls**: every `phrase` site in the skeleton is a `[phrase](sN)` saying what the call achieves, worded from the callee's own summary. An `inline` site is said as what it does (`order.paid = true` for `markPaid`), with no badge. `library` sites need no mention unless they matter. An `unknown` site (an interface with no implementation, a dynamic call) has no code to read: say what it is asked to do (`[save the value under key](s2)`) and note in `Changes` that it may change more (the skeleton's summary lists these under `unknown`).
- **Loops**: say what they cover (`for the first limit items, in order:`); leave out counters, `break`s and buffers that only serve the loop.
- **Words and notation**: notation for specific data (`item.length`, `"- " + item`, `min(limit, items.length)`), words for intent and relationships. Literals are always quoted; an unquoted name is always a variable.
- **Shapes**: a switch is one `condition → outcome` line per case; a try/catch has the normal path and the recovery as sections, with `Exits` stating what escapes; a recursive method gives its closed form in `Returns` (`the number of ancestors of category (0 for a root)`) and titles each case by what it achieves.
- **Examples**: values attach right after the name they belong to, also on check lines, so the end of a check line belongs to its assertion.

The show command warns when a phrase site has no link, a link names a site that is not a call of the method, there are fewer `→` lines than exits, a call with an effect is on a line without `Effect:`, or the method changes something and no step starts with `Effect:`. Fix each and run it again.
