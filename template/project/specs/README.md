# Specs

One file per change. A spec is drafted by an agent from the owner's request, to show what it understood before it builds, and approved by the owner: it states the result, its requirements and its invariants. Tasks derive from it. A `done` spec is history: a later change to the same feature gets a new spec that cites it.

Write a spec when one of the three signals of `PROTOCOL.md` §4 holds. Otherwise file a task directly.

## File name and number

`S<nn>-<short-slug>.md`, numbered with `next-id S`. A number is never reused or changed.

`S00-product.md` is a standing spec: the invariants true for every change, `S00 I<n>`. It stays `ready` and never closes; add to it when a rule outlives every feature.

## Format

One page. These sections, in this order:

```markdown
---
title: A sentence naming the outcome
owner: <name>                 # exactly one person
created: 2026-11-18
---

## Outcome

The observable result, in two or three sentences. For existing code, what changes from what is there.

## Boundaries

What is excluded.

## Requirements

- R1: one statement, verifiable by someone who did not write it.
- R2: ...

## Invariants

- I1: the rule. Why: what breaks without it. Test: `S<nn> I1 <name of the test>`.

## Decisions

- ADR 0007: the decision in five to ten words.

## Open

- <item>: question to the owner | spike (20 minutes) | task.
```

The spec holds no status and no Log: both live in the ledger. `xs status S<nn>` prints the status, the events and the Log.

## Rules

- Ids `R<n>` and `I<n>` are stable. Never renumber or reuse one; tasks, tests and commits cite them.
- Mark each guess `[ASSUMPTION]`. A spec with an unconfirmed assumption is not ready.
- An invariant names its test, and the test name starts with `S<nn> I<n>`, so that a later change finds it by searching the tests. Where a test name cannot hold spaces, write `s<nn>_i<n>_<name>`: `xs spec <id> done` matches in any case, spaces or underscores. The test covers every case at once: every screen at each target width, every record; never one element at a time. A missing test is a p1 task, first in its chain, built by an implementer that does not build the feature. Its Log line records the mutation check: the test failed on a deliberate violation. `xs spec <id> done` refuses to close a spec whose named tests are not on `main`.
- For UI, record the selected prototype and the requirements; do not describe layout. An invariant of a UI is a rule whose breach harms the user whatever the taste, and that a test can show: text that overlaps other text or overflows its box, a control out of keyboard reach, contrast below WCAG AA, typed input lost, a destructive action without confirmation. State one that holds for every screen once, in `S00`. Every other rule of the look, including the rules of a design tool, goes to `DESIGN.md`, and the design check enforces it.
- To change the work, edit the spec, then amend or regenerate the tasks. Never edit only the task. A change to an invariant after `ready` needs the owner's approval, recorded with `xs spec <id> approved "line"`.
- The Log is `logs/S<nn>.md` in the ledger, append-only: one dated line per approval, decision, discovery, deviation or dismissed finding, written by `xs spec <id> approved|deviated|noted "line"`. Every agent of the chain reads it first.

## Readiness gate

Run `xs spec <id> ready` when every condition holds. It refuses a spec that fails one it can read, and lists each failure.

1. The outcome and each requirement are verifiable by someone who did not write them.
2. Each invariant names a test, or a p1 task exists for the missing test.
3. No `[ASSUMPTION]` remains unconfirmed, and no open item awaits the owner: no prototype or decision task that cites the spec is still open.
4. Each decision that two chains could make incompatibly is an ADR accepted with `xs adr <NNNN> accepted`.
5. The owner has approved, with a Log line written by `xs spec <id> approved "<what was approved>"`.

## Status

Set with `xs spec <id> opened|ready|done|dropped`; a spec with no event is `draft`.

- `draft`: being defined. Only its prototype and decision tasks may start.
- `ready`: the gate holds; tasks may start.
- `done`: every task landed and every requirement has its proof; `xs spec <id> done` refuses a spec that is not `ready`, and while `main` lacks an invariant test the spec names. A task that cites a `done` spec, such as a fix of `R2`, starts; the spec stays `done` and is not edited. A change of what it states is a new spec.
- `dropped`: abandoned; the Log says why.

`done` and `dropped` are final: `xs spec` never takes them back to `draft` or `ready`.
