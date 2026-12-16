# Changelog

Every release of XS, newest first. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow [Semantic Versioning](https://semver.org/). Until 1.0 the method may change between minor versions; the ledger's event format is the stable contract, and a change to it comes with a migration.

## [Unreleased]

### Method

- Design tools ([guide](docs/design-tools.md)): a repo declares its design tool in `AGENTS.md`; the tool works inside the prototype and build tasks, writes `DESIGN.md` on the task branch, and its check runs in `CHECK_CHANGE` on rendered pages, failing only on mechanical findings. A rule of the look is not an invariant: a UI invariant is a rule whose breach harms the user whatever the taste, stated once in `S00`. A finding about the look is `must-fix` only when the check or `DESIGN.md` records it. The tool's commands that ask a person run only where the owner answers. E42, E43.
- An invariant test covers every case at once, every screen at each width or every record, never one element at a time.

### Toolset

- `land` closes the tasks of its branch: every task in progress on the branch is closed before the branch is queued, so close and delivery are one step and the integrator always finds the task closed. On jetfisco five tasks of S03 were closed 2 to 3 seconds after the integrator had landed their branch under no task, and stayed closed. A task without its Done section refuses the land. `land --keep` delivers a step of a task in several landings and closes nothing: a Done section may tell a step, as T124's on jetfisco did, so the choice is the lead's, not the file's. `xs close` is for a task with nothing to land: on a branch with work not on main it asks before closing, and without a terminal refuses unless `--yes`. A task done at its close loses its worktree and branch when they are clean and all on main; one with uncommitted work, and the one the close runs in, stay. `xs overview` lists under Waiting for you a task in progress whose branch landed under no task and is gone. `test.sh` runs its snapshot from inside it: from a worktree on another branch the guard's self-test failed.
- A watchdog in `xs overview` and `xs status`: each agent's worktree is working, waiting (its turn ended, it waits for input), limit, quiet (nothing moved for up to `XS_STALL_MINUTES`, 60), stalled (a process runs or the session is mid-turn and nothing moved for longer) or gone (mid-turn, nothing runs), read from the session files of Claude Code (subagents included), Codex, Gemini CLI, Antigravity, Devin, Cursor and Kimi, from the worktree's files and its last commit. Waiting, limit, stalled and gone agents go under Waiting for you; a run the ledger saw start and never finish is gone. It reads, never writes, and never wakes or kills a session.
- `xs overview` lists every task its backlog counts as closed, under Landed and closed; on a terminal a spec's Log, `xs status --unlanded`, `xs search` and `where` are sections and columns.

- `xs adr list [proposed|accepted|…]` lists the ADRs with status, date and title, one a line. The state of an ADR comes from the ledger and, where the ledger has none, from the lines above the file's first section (`Accepted on 6 December 2026`, `Status: Proposed`): in a repo that never ran `xs migrate`, `xs status` said "no events" for all 383 ADRs, and now says what their files state. `xs overview` puts the proposed ADRs under Waiting for you and counts the ADRs by status in Backlog; on a terminal `xs status` shows the proposed ADRs and those with no status, and the counts.
- `xs overview` watches the factory from the outside, read only, as a live view in panels on a terminal. Active now: the worktrees where an agent or a test runs (from the processes' working folders) or whose branch has commits not on main made in the window, each with the task its branch names (`t2378-…` is T2378). Backlog: open tasks by priority, doing (and how many have no active worktree), blocked, filed and closed today, read from the ledger and, in a repo that never migrated them, from `project/tasks` on main. Waiting for you: open decisions and memory to settle. The integrator (running, idle, or "stalled" in red when entries wait and none runs). What landed or was ejected (a branch landed twice at the same commit is one row with ×2), and the open p1 tasks. Tab moves the focus, j/k scroll, h widens the window to 72 and 168 hours, q quits. Piped or with `--once` it prints the same panels as text; `--json` gives the facts to a dashboard.
- On a terminal, `xs status`, `next` and `queue` group and colour what they print: tasks, specs, ADRs and memory in sections with aligned columns, the status and the priority in colour, the ADRs with no events in one line (a repo with 383 ADRs printed 383 lines of "no events"), and an empty queue says so. `xs status <id>` and `--since` dim the times. Piped or redirected, or with `NO_COLOR`, they print the same lines as before, which agents and scripts read.
- `xs <command> --help` (or `-h`) prints that command's rows of the help and runs nothing; before, `xs file --help` filed a task titled "--help".
- `xs` with no arguments prints its commands in two columns, the usage beside what it does, as wide as the terminal up to 140 columns; before, it wrapped at 100 and put every description on a line of its own. Section titles in colour, `xs` dimmed and the command in bold; below about 90 columns the usage goes above its text, and a usage wider than the terminal goes on indented.
- Before the integrator removes a landed worktree it runs `FORGET_BUILD` (default `make forget-build`, when the Makefile has it) there, so the repo can free what it keeps outside the worktree, such as a build folder. It runs only in a clean worktree, the one that goes; a failure or a timeout of two minutes is reported in one line and never stops the removal, and a file it leaves in the worktree does not keep it.
- `guard` no longer reads text as a command: the body of a heredoc fed to a command that is not an interpreter (`cat > notes.md <<EOF`), and a quoted message of four words or more with no redirection, pipe, separator or substitution (a commit message, an agent's prompt), no longer deny a write to the integrator's queue or match the rules on `git add -A` and `git push`. A heredoc fed to `python3`, `sh` or `node`, and the program of `-c` or `-e`, stay code. Before, writing a prompt or a document that named the queue's path was denied.
- `xs install` supports Codex, Cursor, Devin CLI and Antigravity besides Claude Code: it links the skills where each reads them (`~/.agents/skills`, `~/.gemini/config/skills`) and registers `adapters/hook`, which applies the `guard`'s rules to each tool's shell commands and file writes, and records subagents' lives where the tool has events for them (Codex, Cursor). Codex and Devin hooks cannot ask the person, so an `ask` of the guard denies there. `adapters/README.md` documents per tool the hooks, the differences and the headless command for `AGENTS.md`. `lifecycle` exposes `record`, which `adapters/hook` calls.
- A spec's status follows its lifecycle: `xs spec` refuses to take a `done` or `dropped` spec back to `draft` or `ready`, and closes only a `ready` spec. A task that cites a `done` spec, a fix of what it states, starts and leaves the spec `done`; before, `xs start` refused it as "not ready", and `xs spec ready` reopened the spec. A prototype or decision task starts while its spec is a draft, and the readiness gate refuses the spec while one is open; before, a prototype that cited its spec could not start until the spec was approved, and the spec waited for the prototype. `xs start` says why a spec blocks a task: draft or dropped.
- `xs` runs on Python 3.9, the `python3` of macOS: one f-string held a backslash in its expression, a syntax error before Python 3.12 that made `xs install` fail on a clean Mac. CI now runs 3.9 on macOS.
- `land` records the branch's tip in its queue entry, and the integrator ejects, with `land.ejected reason=moved`, a branch whose ref moved or was deleted since; it cherry-picks the recorded commit, never what the ref holds later, and after landing keeps a branch whose ref moved during the round. A raw write of another branch's ref after its `land` no longer reaches `main`. The pin is the commit `land` saw, not one a review recorded; it holds against an agent that can write refs, not one that can write the queue, so its boundary is an OS sandbox that denies every write to `xs-queue` and `xs-integrate.lock` in the git directory to the sessions that must not deliver: implementers, reviewers, conversations, every subagent (Claude Code's sandbox can). `land` and the integrator write both, so they run outside that sandbox: in the lead's session, or as a person or a service. The `guard` hook catches an ordinary edit of them, not a deliberate one: Edit, Write, MultiEdit and NotebookEdit of a path in a git dir (`xs install` extends the hook's matcher to them, in a group of the guard's own when its old group holds other hooks), and a Bash command with a path to them that does more than read or redirects anything. Local integrator only: with a forge's merge train, the forge decides what it merges. Entries queued before this change carry no tip and land the ref as it is.

## [0.1.0] - 2026-11-22

First public release.

### Method

- [PROTOCOL.md](PROTOCOL.md): seven principles, four levels of adoption, and every rule with its level and the evidence behind it ([EVIDENCE.md](EVIDENCE.md)).
- Routing on three risk signals: a request with one starts from a one-page spec, any other becomes a task.
- The readiness gate: every invariant bound to a named test, the owner's approval of the spec.
- The merge gate: `CHECK_CHANGE` on the branch, `CHECK_GATE` once per round, an independent review with no open `must-fix`, a person for each irreversible action.
- Sign-off lines when a spec closes: risk, size, security, what was not checked, trade-offs.
- Incidents and `p0`: a red `main` stops the line; severities 1 to 4.

### Toolset

- `xs`: the only writer of the ledger, the orphan branch `xs-ledger`. Tasks, specs, ADRs, memory entries, releases, incidents, agents' lives, handoff and takeover.
- `land` and the integrator: a local merge train that rebases queued branches together, runs the gate once per round and bisects a red round. With `Merge train: github|gitlab`, `land` queues in the forge's merge queue or train, and `xs sync` records what it merged and what it held back.
- `flow`: the seven core numbers, read from the ledger.
- `where`: what is not on `main` yet; `next-id`: the next free spec or ADR number.
- OpenTelemetry: each agent run exported as an OTLP span, with no dependency.

### Agents

- Skills of the open [Agent Skills](https://agentskills.io) standard: `lead`, `advisor`, `retro`, `curator`, and the roles `researcher`, `implementer`, `reviewer`.
- The Claude Code adapter: role definitions, the `guard` hook (a tool-neutral JSON contract) and the `lifecycle` hook.

[0.1.0]: https://github.com/extremespecification/xs/releases/tag/v0.1.0
