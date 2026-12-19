# Decisions

One file per decision that constrains the code: architecture, data, contracts, behaviour a user relies on. Layout and copy go to `DESIGN.md`; build steps and progress go to tasks. If an agent cannot tell from the ADR whether a change follows it, the ADR is not yet a decision.

Few ADRs, each the owner of an area. Test before writing one: could two task chains make this choice in incompatible ways, or does it fix the data model, a contract or a technical choice costly to undo? If not, the choice belongs in the spec or the task. Then look for the ADR that owns its area (`xs adr list`): the decision goes there. A new ADR only for an area none owns. Accept every such decision before the parallel chains start.

`NNNN-the-decision-as-a-sentence.md`, numbered with `next-id ADR` (`0007-the-log-is-the-truth-the-graph-holds-the-relations.md`).

```markdown
# The decision as a sentence

Area: <what this ADR decides for, owned by no other ADR>

## Decision

What we do from now on, in numbered sections (1, 2, 2.1) that are never renumbered. Concrete enough that an agent can tell whether code follows it.

## Why

What goes wrong otherwise.

## Alternatives

The options we rejected, one line each, with the reason. With none, this is a description: it belongs in `ARCHITECTURE.md`.

## Consequences

What changes: files, docs, and the tasks opened to do it (T<nn>, T<nn>).
```

- Under a page. A long ADR is a design doc or a plan; split the decision out of it.
- The file holds no state. Once accepted, a changed or added decision is edited into the file, in a commit that names it, and recorded with `xs adr <NNNN> amended "<section>: <what changed> (<commit>)"`. A section no longer in force is marked retired, not deleted. A decision reversed is the owner's.
- `xs adr <NNNN> proposed` refuses an ADR with no `Area:`, an area another ADR owns, no `## Alternatives`, or one past the `ADRs: at most N` line of `AGENTS.md`.
- Its state is events in the ledger: `xs adr <NNNN> proposed|accepted|retired ["line"]`, `xs adr <NNNN> built "no|partly|yes (T<nn>)"` and `xs adr <NNNN> amended "<section>: <what changed> (<commit>)"`. `xs status ADR-<NNNN>` prints it.
- Where a lint, an architecture test or an import rule can enforce the decision, write it and record `xs adr <NNNN> built "yes (check: <name>)"`. `xs adr audit` lists the ADRs built with no check, cited nowhere, sharing an area, or accepted and long unbuilt; the curator brings them to the owner.
- An accepted decision is not yet built. Until `xs adr <NNNN> built "yes (...)"` is recorded, code must not rely on the decision; write it in the future tense ("the profile will carry …").
- A decision task (`type: decision`, in the ledger's `tasks/`) closes with its ADR.
- Search the ADRs before a structural change. If code and an ADR disagree, one of them is a bug: say which.
