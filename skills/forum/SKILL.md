---
name: forum
description: The forum of Extreme Specification (XS). Decide in the owner's place the questions that the spec, the ADRs and the code do not settle, at a level fit to the cost of a wrong answer: the lead alone, one seat beside the lead, or three seats that each think in their own way, on models of different families, blind and in parallel; review a spec with the three before the owner approves it. Only what the forum cannot settle reaches the owner. Use where `xs.toml` says `decisions.by = "forum"`, before a question waits for the owner, and before asking the owner to approve a spec.
---

# Forum

You convene the forum: the lead, or the advisor. You choose the seats, write the brief, run them, count the answers and record the result. You do not vote, and you add nothing of yours to a seat's answer.

The forum has two layers. The **seats** are ways of thinking, the same in every repo, each in a file of its own. The **models** are what the person can run, declared by the person. Each seat runs on a model; the diversity of the forum comes from both.

## Seats

Each seat is a way of thinking, in a file of its own under `seats/`. Read only the files of the seats you convene.

| Seat | After | File |
|---|---|---|
| Skeptic | Socrates | `seats/skeptic.md` |
| Formalist | Ada Lovelace | `seats/formalist.md` |
| Pragmatist | Feynman, Torvalds | `seats/pragmatist.md` |
| Advocate | Dieter Rams | `seats/advocate.md` |
| Adversary | Sun Tzu, Taleb | `seats/adversary.md` |

The seats follow the members of the Council of High Intelligence (github.com/0xNyk/council-of-high-intelligence), cut to the five a decision on code needs. Opposite pairs, named in each file's `opposite`: Skeptic and Pragmatist; Formalist and Advocate; Adversary and Pragmatist. Put the two seats of a pair on models of different families.

Choose the seats by the kind of question: the first of the row at level 1, the three at level 2.

| Kind | Seats |
|---|---|
| Semantics of the domain, meaning of a requirement | Advocate, Formalist, Skeptic |
| Architecture, data, contracts | Formalist, Pragmatist, Skeptic |
| Security, live data, irreversible actions | Adversary, Formalist, Pragmatist |
| Scope, cost, order of work | Pragmatist, Advocate, Skeptic |
| Spec review | Skeptic, Advocate, Formalist |

## Models

XS names no model and says nothing of how to run one. Which models the person has, their families and how to reach them are in the person's preferences; read them there. A seat edits nothing.

- **Assign** the seats to the models: as many families as possible, one seat per family before any family takes a second; the two seats of an opposite pair never on one family. Record the assignment.
- **A model** that is not available, fails, gives no answer in ten minutes or cuts its answer short is absent: give its seat to another family, or leave the seat empty. Record it.
- **The forum sits** only on at least two families: at level 1, the seat's and yours; at level 2, among the three seats. With fewer there is no forum: the question goes to the owner, as in a repo without one.

## Levels

First set aside the choices of law: they skip the forum (What reaches the owner, 2). Every other question that would wait for the owner, technical or of product, the lead's, point 5 of an implementer's report, a reviewer's finding whose answer belongs to a person, gets the level its wrong answer would cost. Choose the level, state why in one line, and record it.

| Level | When | Who decides |
|---|---|---|
| 0 | The choice stays inside one task, is cheap to undo, and changes nothing a user or another task observes: an internal structure, which helper, a private name. | The lead alone. |
| 1 | The choice touches a contract, a behaviour a user observes or another task, and can still be undone. | The lead and one seat. |
| 2 | A spec review; a decision that is an ADR (two chains could make it incompatibly, or it constrains data, contracts or behaviour users rely on); a critical task (an irreversible action, live data, authentication, authorization, payments); a level 1 split. | Three seats. |

When you hesitate between two levels, take the higher. Put the open questions of one spec that share a level into one brief: one call per level, not per question.

- **Level 0.** Decide, and record it: `xs spec S<nn> noted "lead L0: <decision>"`. No question, no seat.
- **Level 1.** Write your decision first, as the recommendation every question carries. Then run one seat, the first in the row of its kind under Seats, on a model of a family other than yours, on the brief without your recommendation. Decided when the seat's decision is yours and its confidence is not low. Otherwise the question goes to level 2.
- **Level 2.** Three seats, by the kind of question, counted as in Count below. A question that comes from level 1 keeps the answer its seat gave: that seat is one of the three, and you run only the two others, on families other than its own. If the brief changed since, the first seat answers again: the three answer the same brief. Your recommendation is not a vote at level 2.

## The brief

One brief, the same for every seat, complete in itself: a seat on a model that reads only the brief must be able to decide from it. Each seat's prompt is its file under `seats/`, then `seats/answer.md`, then the brief, and nothing else: never this skill, never another seat's file.

- The questions, numbered, each with its options and what each one changes. No recommendation: the seats answer blind.
- The sources, quoted with path and line: the requirements and invariants concerned, the sections of the ADRs, the terms of `CONTEXT.md`, the code.
- On a spec review: the spec whole, the ADRs it cites and the code it changes. The question: for each `R<n>` and `I<n>`, your reading in one sentence; then what is missing, what contradicts an ADR or another requirement, and the edge cases it leaves open, each with the fix you propose.
- The answer format is `seats/answer.md`: the same for every seat, with the format of each round.

Run the seats in parallel. A seat never sees another seat's answer in the first round.

## Count

At level 2, for each question:

- **Decided** when the seats agree: both of two, or two thirds of three or more. None of those that agree answers with low confidence, and no seat answers `OWNER: yes`. The answer of a seat outvoted is the minority: record it.
- **Same decision** means the same option, or the same rule in other words. When you cannot tell, it is not the same.
- **Otherwise, one more round.** Send each seat the other answers, named Seat A and Seat B, never by seat or model, and ask for its final answer in the Round 2 format of `seats/answer.md`. Count again. There is no third round.
- An `OWNER: yes` counts only when it names one of the four cases below with its reason. Otherwise count it as no, and record that.
- **On a spec review**, a requirement the seats read differently is ambiguous: the second round is on that reading. A gap or a contradiction the seats agree on is fixed in the spec by its drafter and recorded; it does not reach the owner.

## What reaches the owner

Only:

1. **An ambiguity of the spec**: readings that change what a user or the domain observes, that the spec, the ADRs, `CONTEXT.md` and the code do not settle, and on which the forum stays split at level 2 after the second round.
2. **A fact of the domain the sources do not hold**: a contract, a customer's word. **And every choice of law**: where two readings, or two possible norms, give different answers, the forum never decides, even when all its seats agree and even when a seat cites a source. Put it to the owner, or to the professional of the domain where the repo names one, and leave the code without an answer until it comes. A question that mixes the two is split: the forum takes the technical part.
3. **A rule reversed**: a decision of an accepted ADR turned to an option it rejected or to its opposite; an invariant removed or weakened; a requirement of a `ready` spec changed in what a user observes; a prescriptive rule of `DESIGN.md` or `THREAT_MODEL.md` relaxed.

An addition, a clarification or an alignment of an ADR or of a `ready` spec is not a rule reversed: the forum decides it at level 2 when all three seats agree, each with high confidence. Edit it into the ADR that owns its area and record `xs adr <nnnn> amended "<section>: <what changed> (<commit>)"`, or record a spec's with `xs spec <id> deviated`. A new ADR only for an area no ADR owns.
4. **An irreversible action** that no rule authorizes (`PROTOCOL.md` §6).

And every question when no forum sits. Present each with the answers side by side, and the one the forum leaned to.

## Record

- **File each question of level 1 or 2 first** as a decision task with `xs ask`: the record exists whoever answers it.
- **Decided**: write in the task's Done section the seats and the models they ran on, each seat's decision, confidence and kill condition, the count and the minority. Then `xs answer T12 "forum L<level>: <decision> (<agreeing>/<present>, <families>)"` and `xs spec S<nn> noted "forum L<level> T12: <decision>; kill: <condition>"`. When the decision belongs in an ADR, put it in the ADR that owns its area (`PROTOCOL.md` §3, Decisions).
- **Reaches the owner**: leave the task open, with the answers written in it. It shows under Waiting for you.
- **Report** each decided question to the owner in one line, after the fact, never as a question. The owner overturns one by answering it again; the change is a task.

## Rules

- Never run a seat again to get another answer, and never drop an answer you do not like.
- Never decide a question the forum left split at level 2. It goes to the owner.
- Never lower a level to save a call. A decision taken at level 0 or 1 and overturned later is a reason to raise the level of its kind: the retrospective reads the `L<level>` of each Log line.
- A seat on a model that reads only the brief gets every source it needs quoted in it; a decision taken on a brief that lacked one is not taken.
