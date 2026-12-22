# Reference

Every command, setting and event of the toolset, on one page. The guides show them in use; [PROTOCOL.md](../PROTOCOL.md) states the rules behind them. `xs --help` prints the same list of commands.

## Commands

### Setup

| Command | Does |
|---|---|
| `xs install [--skills-dir DIR]` | links the skills into each agent tool found in your home (or into `DIR`) and applies its adapter: role definitions and hooks. Running it again changes nothing. |
| `xs init` | in a repo: adds `AGENTS.md`, `project/` and the adapters' files, keeping every file already there; creates the ledger. |
| `xs migrate` | once, in a repo that kept its tasks and `EVENTS.log` on `main`: moves them to the ledger. |
| `xs import-git [--dry-run]` | once, in a repo with history: records the events git can date. |

### Tasks

| Command | Does |
|---|---|
| `xs file [--type task\|bug\|prototype] [--priority p0\|p1\|p2\|p3] [--spec "S03 R2"] [--source TEXT] [--tag a,b] "title"` | files a task; `--tag` writes its `tags:` line. |
| `xs ask [--priority …] [--spec …] [--tag a,b] "question"` | files a decision task for the owner. |
| `xs next [--tag TAG]` | the tasks ready to start, p1 first, and the WIP in use. |
| `xs status --tag TAG` | the open tasks that carry the tag. |
| `xs status S03 --tasks` | the spec's state, then every task that cites it, closed and dropped ones too, with status, branch, priority and the requirement cited. |
| `xs plan T12 [--status]` | records the `## Plan` section of the task file, steps `1. ~120 lines: <what> (<files>)`, before any code; a step over `plan.step_lines` is a warning; `--status` compares the plan with the lines its branch changes, without `plan.exclude`. `land` prints it. |
| `xs start T12 --branch b [--run AGENT [--brief FILE]]` | claims T12 and creates the worktree `.xs/worktrees/b` from `main`; `--run` launches the agent `xs.toml` declares under `[agents]` there, the brief on its input. |
| `xs close T12 [--yes]` | closes T12 once its Done section holds the proof: `done` at once when it has nothing to land, and its clean worktree and branch go. On a branch with work not on main it asks first (refuses without a terminal, unless `--yes`): `land` closes the task and delivers in one step. |
| `xs answer T12 ["answer"]` | the owner answers a decision task and closes it. |
| `xs block T12 "reason"`, `xs unblock T12`, `xs drop T12 "why"` | set a task aside, bring it back, abandon it. |
| `xs review T12 [--owner "<reason>"]`, `xs reviewed T12 approve\|changes [--must-fix N]` | open a review round and record its verdict. Two rounds at most since the task or a step of it last landed: a third is refused without `--owner`. |
| `xs void T12 KIND AT "reason"` | cancel a wrong event with a later one. |

### Agents and handoff

| Command | Does |
|---|---|
| `xs agent T12\|--branch b started\|stopped\|finished run=ID [key=value …]` | records an agent's life. `started`: `tool`, `model`, `effort`, `role`, `session`. `stopped`: `reason`, `resume_at`, `job`, `exit`. `finished`: `outcome` (default: the task's state). Hooks and `xs start --run` call it; call it yourself where no hook exists. |
| `xs handoff T12 --next "step" [--open "request"]…` | packages a started task for another session, account or tool: a brief, the branch's head, the uncommitted work as a patch, the owner's open requests, the agent's session. |
| `xs takeover T12` | in any tool: prepares the worktree, applies the patch once, prints the brief. |

### Specs, decisions, releases

| Command | Does |
|---|---|
| `xs spec S12 opened ["request"]` | a spec in draft; with a line, `drafted by <you>: request` in its Log. |
| `xs spec S12 ready\|done\|dropped` | a spec's status; `ready` runs the readiness gate, `done` closes only a `ready` spec and checks its invariant tests on `main`; a `done` or `dropped` spec never reopens. |
| `xs spec S12 approved\|deviated\|noted "line"` | a dated line in the spec's Log, with its event. |
| `xs adr list [proposed\|accepted\|…]` | the ADRs with status, date and title; the state from the ledger, else from the file's head in a repo that never migrated. |
| `xs adr 0007 proposed\|accepted\|retired ["line"]`, `xs adr 0007 built "…"`, `xs adr 0007 amended "…"` | an ADR's status, as events; `proposed` refuses an ADR with no `Area:` of its own, no `## Alternatives`, or past `adrs.max` of `xs.toml`; `amended` records a change edited into an accepted ADR; `built "yes (check: <name>)"` names the check that enforces it. |
| `xs adr audit [--days 14]` | lists the ADRs to bring to the owner: no area, an area shared, cited nowhere outside `project/adr`, accepted and not built after the days, built with no check. |
| `xs release NAME [--commit SHA]`, `xs rollback NAME "reason"` | a release and its rollback. |
| `xs incident open SLUG "line" [--sev 1\|2\|3\|4]`, `xs incident resolve SLUG` | an incident and its severity (default 2; the scale is in [PROTOCOL §7](../PROTOCOL.md#7-landing)), for the time to restore. |

### Memory

| Command | Does |
|---|---|
| `xs idea [--source TEXT] "idea"` | one dated line in `IDEAS.md` of the ledger. |
| `xs propose --kind rule\|design\|knowledge --anchor PATH --evidence TEXT [--to FILE] [--scope S] [--replaces L3] "entry"` | an agent proposes an entry of memory. |
| `xs promote L3` | the owner accepts it: written in its destination, marked `(L3)`. |
| `xs recommend L3 holds\|retire "why"` | the curator's recommendation on a stale entry. |
| `xs checked L3 "check"`, `xs retire L3 "why"` | a check enforces it, or the owner removes it. |
| `xs repeated L3 "what"` | a correction the entry should have prevented. |
| `xs queue [--tag TAG]` | what waits for the owner: open questions and proposals; with `--tag`, only the open questions that carry the tag. |
| `xs stale MAIN` | marks stale the memory entries whose anchor this branch changed since `MAIN`. |
| `xs load` | for a session-start hook: records a recall of every entry the session loads. |
| `xs search "words"` | the memory entries matching the words, best first; records each recall. |

### State and landing

| Command | Does |
|---|---|
| `xs status` | every open task with its agents, every spec, ADR and pending entry. |
| `xs status T12\|S03\|ADR-0007\|L02` | one entry: its files, its events, its Log. |
| `xs status --unlanded` | the tasks closed and not on `main`, and why. |
| `xs status --since 2026-11-24` | every event since then: the report. |
| `xs where [--preflight]` | worktrees, branches, tasks and files not on `main`; `--preflight` adds the checks before leaving a team running. In zsh, `where` is a builtin: use `xs where`. |
| `land [--queue] [--keep] [--dry-run]` | from a worktree: closes the branch's tasks in progress and delivers the branch to the integrator, or to the forge's merge train. `--keep` delivers a step: closes no task, keeps the branch. A branch no task names refuses, unless `--no-task`. |
| `xs integrate` | the integrator; `land` starts it. |
| `xs train [--last N] [--json] [--watch [--every S]]` | the integrator alone, read only, like a CI: its state, the branches in the gate and those waiting, each with its task, what the gate runs now and the last line of its log, the last landings and ejections with run time and lead time (a forge's merge queue included, as `xs sync` records them). `--json` adds the rounds done, with result and duration. `--watch` redraws it in place every 2 seconds (q quits, r refreshes); a failed frame keeps the last good one and retries, and a SIGTERM or Ctrl-C restores the terminal. |
| `xs sync` | with a forge's merge train: records as landed the closed tasks the forge merged, and as ejected, with the reason, those whose request it holds back (`gh` or `glab`). |
| `flow [--since D] [--until D] [--prompts N] [--explain]` | the seven core numbers, with their coverage. |
| `next-id S\|ADR` | the next free spec or ADR number across every branch and remote. |

## Settings in `xs.toml`

`xs.toml`, at the repo's root and committed on `main`, holds the values XS enforces; `AGENTS.md` holds the rules in prose. Each setting resolves in this order, the last that sets it winning: the default, then `xs.toml` (in a repo without it, the settings lines of an older `AGENTS.md`), then its environment variable. With `xs.toml` present, the lines of `AGENTS.md` are not read, and `xs config check` names them. An unknown table or key, a wrong type or a value outside its choices stops every command with the file and the line: a typo never passes as a default. The integrator reads `checks.gate`, `checks.docs` and `checks.forget_build` from `main`'s checkout, so a branch in its queue never chooses the gate it passes. The file is TOML, read by a strict subset parser (XS runs on python 3.9): tables, strings, integers, booleans, arrays.

| Key | Values | Read by |
|---|---|---|
| `schema` | `1` | every command: a newer schema asks for a newer xs |
| `work.wip_limit` | a number; absent: none | `xs start` |
| `specs.approval` | `owner` (default), `none` | `xs spec ready` |
| `adrs.max` | a number; absent: none | `xs adr proposed` |
| `decisions.by` | `owner` (default), `forum` | the lead, the forum |
| `land.merge_train` | `local` (default), `github`, `gitlab` | `land` (`LAND_FORGE` overrides it) |
| `checks.change` | a command; empty: `make check-change` if the Makefile has it | `land` (`CHECK_CHANGE` overrides it) |
| `checks.gate` | a command, default `make check` | the integrator (`CHECK_GATE`, `CHECK`) |
| `checks.docs` | a command; empty: `make check-docs` if the Makefile has it | the integrator (`CHECK_DOCS`) |
| `checks.release` | a command | a release (`CHECK_RELEASE`) |
| `checks.forget_build` | a command; empty: `make forget-build` if the Makefile has it | the integrator (`FORGET_BUILD`) |
| `agents.<name>` | a headless command reading the brief on its input | `xs start --run <name>` |
| `plan.required` | `false` (default), `true` | the guard: no write before a plan |
| `plan.step_lines` | a number, default 0 (no limit) | `xs plan`: a warning, never a refusal |
| `plan.exclude` | globs | the line count of a plan's steps |
| `design.tool` | the skill or agent that owns the look | the lead, the implementer, the reviewer ([Design tools](design-tools.md)) |
| `design.check` | checks the rendered pages; non-zero only on a mechanical finding | `make check-change`, the implementer |
| `design.asks_person` | the tool's commands that stop for an answer | the lead: prototype and live-iteration tasks only |
| `metrics.thresholds` | e.g. `"lead time p90 under 24 h"` | the retrospective |

`- Merge gate: human` stays a line of `AGENTS.md`: a rule for the team ([Adopt in a team](adopt-in-a-team.md)), enforced by branch protection, not by xs.

`xs config` shows each value and its source, `xs config get <key>` prints one as a script reads it, `xs config check` validates the file, `xs config migrate` writes it from an older `AGENTS.md` and removes the lines there (`--dry-run` prints it, `--keep-agents-md` leaves `AGENTS.md` alone). `xs init` in a repo whose `AGENTS.md` states settings writes them to `xs.toml`.

## Environment

| Variable | Default | Effect |
|---|---|---|
| `CHECK_CHANGE` | `checks.change` of `xs.toml` | what a branch passes at delivery |
| `CHECK_GATE` | `checks.gate` of `xs.toml` | what each round passes before `main` moves (`CHECK` is its old name) |
| `CHECK_DOCS` | `checks.docs` of `xs.toml` | what a green round passes in place of the gate when `main` gained only specs and ADRs under it |
| `CHECK_RELEASE` | `checks.release` of `xs.toml` | what `main` passes before a release |
| `FORGET_BUILD` | `checks.forget_build` of `xs.toml` | what the integrator runs in a landed worktree just before removing it, to free what the repo keeps outside it (a build folder); its failure never stops the removal |
| `MAIN` | `main` | the base branch |
| `LAND_FORGE` | `land.merge_train` | `github` or `gitlab`: overrides it |
| `XS_LEDGER` | `xs-ledger` | the ledger's branch |
| `XS_NO_PUSH` | unset | `1` keeps the ledger local in a team |
| `XS_LEDGER_SIGN` | unset | `1` signs the ledger's commits |
| `XS_BY` | `git config user.name` | the actor written on each event |
| `XS_SCOPE` | `project/<repo folder>` | the scope written on each event |
| `XS_HOME` | `~/.xs` | the person's local log of recalls |
| `XS_SESSION` | unset | names the session in a recall |
| `XS_GATE` | unset | `autonomous` lets the guard push feature branches and merge pull requests |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | unset | sends each agent run as an OTLP/HTTP span to `<endpoint>/v1/traces` |
| `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` | unset | the full traces URL, instead of the above |
| `OTEL_EXPORTER_OTLP_HEADERS` | unset | `key=value,…`, e.g. an authorization header |
| `OTEL_SERVICE_NAME` | `xs` | the span's service name |

## The ledger

The ledger is the branch `xs-ledger`, checked out at `.xs/ledger`: `EVENTS.log`, `tasks/`, `learnings/`, `logs/S<nn>.md` (the Log of each spec), `handoffs/` and `IDEAS.md`. Only `xs` writes it, one commit per command.

An event is one line:

```
<at> <scope> <subject> <kind> key=value ...
2026-11-24T09:12:03Z project/billing T42 task.closed status=closed by=ada
```

The line is the stable contract: a new kind is an addition, a changed one needs a migration.

| Kinds | Recorded by |
|---|---|
| `task.filed`, `question.asked`, `task.started`, `task.closed`, `question.answered`, `task.blocked`, `task.unblocked`, `task.detached`, `task.dropped` | the task commands |
| `review.started`, `review.verdict` | `xs review`, `xs reviewed` |
| `landed`, `land.ejected` | the integrator, or `xs sync` with a forge; under `-` with `step=T42,T43` for a step (`land --keep`) of tasks still in progress, under `-` alone for `land --no-task` |
| `agent.started`, `agent.stopped`, `agent.finished` | `xs agent`, its hooks, `xs start --run` |
| `task.handed_off`, `task.taken_over` | `xs handoff`, `xs takeover` |
| `spec.*`, `adr.*` | `xs spec`, `xs adr` |
| `learning.*`, `correction.repeated` | the memory commands |
| `released`, `rolled-back`, `incident.opened`, `incident.resolved` | `xs release`, `xs rollback`, `xs incident` |
| `event.voided` | `xs void` |

The reasons of `agent.stopped` are those of the Agent Client Protocol's `stopReason` (`end_turn`, `max_tokens`, `max_turn_requests`, `refusal`, `cancelled`) and three it does not carry: `limit`, `error`, `killed`.

## Hooks

### Claude Code

| Hook | On | Does |
|---|---|---|
| `guard` | PreToolUse: Bash, Edit, Write, MultiEdit, NotebookEdit, Agent, Task | denies sweeping commits, killing by name, moving `main` outside `land`, and an ordinary write to the integrator's queue or lock (`xs-queue`, `xs-integrate.lock`: by path for the file tools; a Bash command with a path to them may only read, with no redirection), not a deliberate one, which only an OS sandbox stops; it runs on every Edit and Write, one python3 start each; asks before anything leaves the machine; refuses a spawn of a generic subagent (one with no role) that names no model, and sets a missing effort to `medium`; confines the read-only roles. Its JSON on stdin is tool-neutral: any client, an ACP client included, can ask it. |
| `lifecycle` | PreToolUse: Agent, Task; SubagentStop | records `agent.started` for a spawn whose prompt names a task, and `agent.finished`, or `agent.stopped reason=limit` when the agent's transcript ends on a usage limit. |

`xs install` registers both in `~/.claude/settings.json`.

### Codex, Cursor, Devin, Antigravity

`adapters/hook <tool>` translates each tool's hook event for the same `guard` rules and the same `lifecycle` events, and answers in the tool's format. `xs install` registers it in `~/.codex/hooks.json`, `~/.cursor/hooks.json`, `~/.config/devin/config.json` and `~/.gemini/config/hooks.json`, for each tool it finds. Codex and Devin cannot ask the person: there an `ask` of the guard denies, with its reason. Devin and Antigravity have no subagent events, so their agents' lives are recorded by `xs start --run` or `xs agent`. [adapters/README.md](../adapters/README.md) gives, per tool, the events, what each gets and the headless command for `AGENTS.md`.
