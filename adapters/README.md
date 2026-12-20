# Adapters

XS needs from an agent tool only what the open Agent Skills standard gives: it reads `AGENTS.md` and loads the skills in `skills/`. An adapter adds what one tool can do beyond that, and nothing of the method lives only here.

| Path | What it holds |
|---|---|
| `claude-code/` | `agents/`: the three roles as named agents, with model and tools; `guard`: a hook that denies broad commits, moving `main` outside `land` and writes to the integrator's queue, and asks before anything leaves the machine; `lifecycle`: a hook that records a subagent's life as `xs agent` events; `template/CLAUDE.md`: the tool's pointer to `AGENTS.md` |
| `hook` | the guard and the lifecycle for Codex, Cursor, Devin and Antigravity: it reads the tool's hook event, asks the rules of `claude-code/guard`, records with `claude-code/lifecycle`, and answers in the tool's format. `python3 hook --selftest` checks every tool |

`xs install` finds each tool by the folder it keeps its settings in, links the skills where the tool reads them, and registers the hooks once, beside the hooks already there. Run again, it changes nothing.

## What each tool gets

| Tool | Found by | Skills linked into | Reads `AGENTS.md` | Hooks `xs install` registers |
|---|---|---|---|---|
| Claude Code | `~/.claude` | `~/.claude/skills`, plus the roles in `~/.claude/agents` | through `CLAUDE.md`, which `xs init` adds | `~/.claude/settings.json`: `guard` on PreToolUse (Bash, Edit, Write, MultiEdit, NotebookEdit, Agent, Task), `lifecycle` on PreToolUse (Agent, Task) and SubagentStop |
| Codex | `~/.codex` | `~/.agents/skills` | yes | `~/.codex/hooks.json`: PreToolUse (`Bash`, `apply_patch`, `spawn_agent`) and SubagentStop |
| Cursor | `~/.cursor` | `~/.agents/skills` | yes | `~/.cursor/hooks.json`: beforeShellExecution, preToolUse (`Write`, `Delete`), subagentStart, subagentStop |
| Devin CLI | `~/.config/devin` | `~/.agents/skills` | yes | `~/.config/devin/config.json`, key `hooks`: PreToolUse (`exec`, `write`, `edit`, `apply_patch`) |
| Antigravity | `~/.gemini/config` | `~/.gemini/config/skills` | yes | `~/.gemini/config/hooks.json`, hook `xs-guard`: PreToolUse (`run_command`, `write_file`, `edit_file`) |

The roles (researcher, implementer, reviewer) are skills, so every tool has them. Only Claude Code also gets them as named agents with their own model and tools.

## What differs between tools

| | Claude Code | Codex | Cursor | Devin CLI | Antigravity |
|---|---|---|---|---|---|
| Guard on shell commands | yes | yes | yes | yes | yes |
| Guard on writes to the integrator's queue | yes | yes, from the paths in the patch | yes | yes | yes |
| Asks the person before a push or a publish | yes | **denies**: Codex hooks cannot ask | yes | **denies**: Devin hooks cannot ask | yes, with `force_ask`; denies in print mode (`agy -p`) |
| Read-only roles confined | yes | yes, by the subagent's `agent_type` | no | no | no |
| Generic subagent without a model refused | yes | no | no | no | no |
| Subagent's life recorded | yes | yes, from the branch of the worktree when the transcript names no task | yes, from the task text | no: use `xs start --run` or `xs agent` | no: use `xs start --run` or `xs agent` |

Tested live on 1 December 2026, with project hook files in a throwaway repo: Codex 0.166.0, Devin CLI 3000.11.234 and Antigravity CLI 1.5.17 ran `ls`, and blocked `git add -A`, `git push` and a write into the integrator's queue in `.git`, each agent reading the guard's reason. Cursor is covered by `hook --selftest` only: its CLI was not signed in.

Where a tool cannot ask, the guard denies and gives the reason: the agent shows the person the command, and the person runs it. With no objection, Cursor's hook answers `{"permission": "allow"}` and Antigravity's `{"decision": "allow"}`: both hand the call to the tool's own approval, which still asks where it would have asked. A failure inside `hook` never blocks a call.

### Notes per tool

- **Codex** runs a new or changed hook only after you trust it: open `/hooks` in a Codex session once after `xs install`. `codex exec` skips untrusted hooks.
- **Cursor** also imports the hooks of `~/.claude/settings.json` when "Include Third-Party Plugins, Skills, and Other Configs" is on (the default). The guard then runs twice on a shell command; the stricter answer wins. The Cursor CLI (`cursor-agent`) fires fewer hook events than the editor: by Cursor's forum, beforeShellExecution runs in it, preToolUse and the subagent events may not. Cloud agents never run `~/.cursor/hooks.json`; commit a project `.cursor/hooks.json` for them.
- **Devin CLI** also reads the hooks of `~/.claude/settings.json`. The guard ignores Devin's tool names there, so only `adapters/hook` acts. Devin's documentation names neither the field of a written file's path nor a `cwd` in the event: `hook` reads every field whose name holds `path` or `file`, and takes the folder from `DEVIN_PROJECT_DIR` when the event has none.
- **Antigravity** gets `force_ask` for the guard's ask: a plain `ask` respects "Always Allow", and in a live test of print mode it let `git push` run unasked; `force_ask` asks in a session and denies in print mode, which cannot prompt.
- **Antigravity** reads hooks from `~/.gemini/config/hooks.json` and `.agents/hooks.json` only. It does not read the `hooks` of `~/.gemini/settings.json` (Gemini CLI) or of `~/.gemini/antigravity/settings.json`.

## Headless commands for `xs start --run`

`xs start <id> --run <name>` runs the command of `<name>` under `[agents]` in `xs.toml` in the task's worktree, through the shell, with the brief on its input. A tool that takes the prompt only as an argument reads it with `"$(cat)"`.

| Tool | `implementer = "..."` under `[agents]` |
|---|---|
| Claude Code | `claude -p --model sonnet` |
| Codex | `codex exec -m <model> -s workspace-write -` |
| Cursor | `cursor-agent -p --force --output-format text --model <model> "$(cat)"` |
| Devin CLI | `devin -p --model <model> -- "$(cat)"` |
| Antigravity | `agy --model <model> --print="$(cat)"` |

The lines for Codex, Cursor, Devin and Antigravity are composed from each tool's documented flags and have not been run by the test suite.

## Another tool

An adapter for another tool is a function in `hook` that turns the tool's event into one of `shell`, `files`, `started` or `ended`, an answer in the tool's format in `answer`, a case in `hook --selftest`, and a row in `TOOL_DIRS` and `HOOKS` of `scripts/xs`. The guard's own contract stays the one any client can call: pipe `{"tool_name": "Bash", "tool_input": {"command": ...}, "cwd": ..., "agent_type": ...}` or `{"tool_name": "Write", "tool_input": {"file_path": ...}}` to `claude-code/guard`, and read `hookSpecificOutput.permissionDecision` (`deny` or `ask`; no output: no objection).
