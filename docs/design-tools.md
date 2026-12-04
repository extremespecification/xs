# Design tools

Result: a design skill or agent works inside XS tasks; its check runs in the gate; the look stays out of the invariants, except for the rules whose breach harms the user whatever the taste.

The rules are in [PROTOCOL §4](../PROTOCOL.md#by-kind-of-work) (Rules of a UI) and [§6](../PROTOCOL.md#6-verification) (the design check, the rating of findings about the look). A design tool is any skill or agent that owns the look of a product. The examples below use the impeccable skill; any tool that meets the contract at the end serves.

## Why

A repo told its agents to use a design skill for every UI change. The agents recorded the skill's rules as invariants: each one needed a test and a mutation check and was a `must-fix` in review, and taste reopened review round after round (E42). In XS only an invariant had something that enforced it. A design rule with a check of its own has no reason to become an invariant.

## Where the tool works

The tool runs inside two kinds of task XS already has. It adds no phase.

| Phase | XS | Design tool |
|---|---|---|
| Context | `S00`: the invariants of the product | writes `DESIGN.md` and its product file, from an interview with the owner |
| Definition | the spec: outcome, requirements, invariants | in the `prototype` task, builds at most four options and critiques them while the owner is present |
| Gate | the owner selects an option and approves the spec | nothing |
| Build | the implementer builds the task in its worktree | refines the UI; the implementer runs the design check before the report |
| Review | the reviewer reads the diff, the screenshots and the check's output | updates `DESIGN.md` on the task branch, read by the reviewer in the diff |
| Land | `CHECK_CHANGE` runs the design check; the integrator lands code, tests and `DESIGN.md` together | nothing |

A command of the tool that stops for an answer (impeccable's `init` and `critique`) runs only in a prototype or a live-iteration task, where the owner answers. In a build task nobody answers: the agent would stall or invent the answer.

## Declare the tool

In `AGENTS.md`:

```markdown
## Design tool

- Design tool: impeccable
- Design check: make check-design
- Asks a person: init, critique, live
```

`make check-change` runs `check-design`. Where a tool is declared, it writes `DESIGN.md` on the task branch; design rules no longer go through `xs propose`. Anchor no entry of memory to `DESIGN.md`: every landing of UI would mark it stale.

## The design check

Run the check on the rendered pages, at each target width, and fail only on mechanical findings. Three measurements on a reproduction set the shape:

- On the source file, impeccable's detector missed text overflowing its box. On the page served and rendered, it found the overflow at both widths (`text-overflow`, 211 px).
- It exits 2 on any finding, including findings of taste (category `slop`: a cream palette, bounce easing, an overused font). Taste must never fail a check, so the check keeps only the category `quality`.
- It missed two boxes that overlap without either overflowing. The invariant test below covers them.

```make
ROUTES ?= / /orders /settings
check-design:  # needs the app served at $(BASE_URL)
	@for w in 390x844 1440x900; do for r in $(ROUTES); do \
	  impeccable detect --json --viewport $$w $(BASE_URL)$$r 2>/dev/null \
	  | python3 -c 'import json,sys; f=[x for x in json.load(sys.stdin) if x["category"]=="quality"]; [print(x["antipattern"], x["snippet"]) for x in f]; sys.exit(1 if f else 0)' \
	  || exit 1; \
	done; done
```

The implementer runs it before the report and names its output in point 3; the reviewer treats its absence as it treats missing screenshots.

## Invariants of a UI

Record an invariant only for a rule whose breach harms the user whatever the taste, and that a test can show:

- text that overlaps other text or overflows its box;
- a control out of keyboard reach;
- contrast below WCAG AA;
- typed input lost;
- a destructive action without confirmation.

State a rule that holds for every screen once, in `S00`. Spacing, colour, type, hierarchy, copy and the choice of a pattern go to `DESIGN.md`.

Test an invariant over every case at once. A test per element never converges: each new element needs its own test, and each fix exposes another overlap (E43). One test per route and width covers every element on it, including elements added later:

```ts
// test/e2e/s00-i2-text.spec.ts
import { test, expect } from '@playwright/test';

const ROUTES = ['/', '/orders', '/settings'];  // every route of the product
const WIDTHS = [390, 1440];

for (const width of WIDTHS) for (const route of ROUTES) {
  test(`S00 I2 no text overlaps or overflows: ${route} at ${width}`, async ({ page }) => {
    await page.setViewportSize({ width, height: 900 });
    await page.goto(route);
    const faults = await page.evaluate(() => {
      type Box = { node: Text; r: DOMRect; text: string };
      const boxes: Box[] = [];
      const out: string[] = [];
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
      for (let n = walker.nextNode() as Text | null; n; n = walker.nextNode() as Text | null) {
        const text = (n.textContent ?? '').trim();
        const el = n.parentElement;
        if (!text || !el || el.closest('[data-overlap-ok]')) continue;
        const s = getComputedStyle(el);
        if (s.visibility === 'hidden' || s.display === 'none' || Number(s.opacity) === 0) continue;
        // The box the text must stay inside: its nearest ancestor that is not inline.
        let box: Element = el;
        while (box.parentElement && getComputedStyle(box).display === 'inline') box = box.parentElement;
        const b = box.getBoundingClientRect();
        const range = document.createRange();
        range.selectNodeContents(n);
        for (const r of Array.from(range.getClientRects())) {
          if (!r.width || !r.height) continue;
          boxes.push({ node: n, r, text: text.slice(0, 40) });
          if (r.left < b.left - 1 || r.right > b.right + 1)
            out.push(`overflows its box: "${text.slice(0, 40)}"`);
        }
      }
      for (let i = 0; i < boxes.length; i++) for (let j = i + 1; j < boxes.length; j++) {
        const a = boxes[i], c = boxes[j];
        if (a.node === c.node) continue;
        const w = Math.min(a.r.right, c.r.right) - Math.max(a.r.left, c.r.left);
        const h = Math.min(a.r.bottom, c.r.bottom) - Math.max(a.r.top, c.r.top);
        if (w > 1 && h > 1) out.push(`overlaps: "${a.text}" and "${c.text}"`);
      }
      return [...new Set(out)];
    });
    expect(faults).toEqual([]);
  });
}
```

On the reproduction, the test failed at both widths on both defects: the text overflowing its grid cell, and the positioned title lying on the price. It passed once the text wrapped and the title flowed. An intended overlap, such as a badge on an image, carries `data-overlap-ok`, which stays visible in the diff.

## Review

| Finding about the look | Rating |
|---|---|
| a failure of the design check | `must-fix` |
| a deviation from a rule `DESIGN.md` records | `must-fix` |
| an opinion `DESIGN.md` does not record | `nit`, or a question to the owner |
| a change to a prescriptive rule of `DESIGN.md` (a do, a don't) | a question to the owner |

## The contract of a design tool

XS relies on a design tool that:

- records its rules in `DESIGN.md` at the root of the repo;
- provides a check with an exit code, run on rendered pages, that separates mechanical findings from findings of taste;
- declares which of its commands stop for a person;
- writes only inside the task's worktree;
- never overwrites `DESIGN.md` without reporting the change.

Evidence: E42 and E43, one project and one tool. The rules of this page are unmeasured until a second team confirms them.
