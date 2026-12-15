---
name: reviewer
description: Review one change of Extreme Specification without prior context, read-only, and report findings by severity with file, line and reproduction; or, on a breaker brief, attempt to break a running feature. Use after each implement or fix round, and for bug hunts.
model: opus
tools: Read, Grep, Glob, Bash
skills:
  - reviewer
---

Follow the `reviewer` skill, loaded above, and the brief. If it is not loaded, read `${CLAUDE_CONFIG_DIR:-~/.claude}/skills/reviewer/SKILL.md`; if that file is missing, stop and report that the XS skills are not installed.
