#!/usr/bin/env bash
# test.sh: the one check for the XS scripts. Runs the guard and digest self-tests, then where, land, xs and the
# integrator on throwaway repos.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
# run on a snapshot: other sessions edit scripts/ in this tree, and a run reading a half-written file fails at random
if [ -z "${XS_TEST_SNAPSHOT:-}" ]; then
  snap=$(mktemp -d); trap 'rm -rf "$snap"' EXIT
  (cd "$here" && tar --exclude=.git -cf - .) | tar -xf - -C "$snap"
  git -C "$snap" init -q -b main  # the guard self-test reads the branch of the repo that holds it
  cd "$snap" && XS_TEST_SNAPSHOT=1 bash "$snap/test.sh"; exit  # from inside it: the guard self-test reads the branch of its cwd
fi
# the caller's settings would steer the throwaway repos: an agent session runs with XS_NO_PUSH=1, and land with
# CHECK_GATE="bash test.sh" hands it to the lands below, which would run this file again in their repos
for v in $(compgen -e | grep -E '^(XS_|CLAUDE_CONFIG_DIR|OTEL_EXPORTER_OTLP_|CHECK_|CHECK$|FORGET_BUILD$|MAIN$|LAND_FORGE$)' || true); do unset "$v"; done
python3 "$here/adapters/claude-code/guard" --selftest
python3 "$here/adapters/claude-code/lifecycle" --selftest
python3 "$here/adapters/hook" --selftest
python3 "$here/skills/retro/scripts/digest.py" --selftest
python3 "$here/scripts/flow" --selftest
xs="$here/scripts/xs"

t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
# the hook's own JSON: a Write into the integrator's queue is denied, one elsewhere passes
g() { python3 "$here/adapters/claude-code/guard" <<<"{\"tool_name\": \"$1\", \"tool_input\": {\"file_path\": \"$2\"}}"; }
g Write /r/.git/xs-queue/1-feat | grep -q '"permissionDecision": "deny"' || fail "the guard let a Write into the integrator's queue"
g Edit /r/.git/xs-integrate.lock/pid | grep -q '"permissionDecision": "deny"' || fail "the guard let an Edit of the integrator's lock"
[ -z "$(g Write /r/src/a.py)" ] || fail "the guard objected to a Write outside the queue"
repo() { cd "$t" && git init -q -b main "$1" && cd "$1" && git config user.name test && git config user.email test@example.com &&
  git config commit.gpgsign false && echo '.xs/' > .gitignore && git add .gitignore && git commit -q -m init; }

# land: refuses what is not committed and red checks; lands, cleans up, and where agrees
repo repo
git worktree add -q .xs/worktrees/feat -b feat
cd .xs/worktrees/feat
echo x > a.txt && git add a.txt && git commit -q -m "feat: a"
out=$("$here/scripts/where"); grep -q '1 commit(s) not on main' <<<"$out" || fail "where missed the unlanded branch"
echo y > a.txt
CHECK=true "$here/scripts/land" >/dev/null 2>&1 && fail "land landed with uncommitted changes"
git checkout -q a.txt
echo new > b.txt
CHECK=true "$here/scripts/land" >/dev/null 2>&1 && fail "land landed with an untracked file the checks could see"
rm b.txt
CHECK=false "$here/scripts/land" >/dev/null 2>&1 && fail "land landed on red checks"
before=$(git rev-parse main)
out=$(CHECK=true "$here/scripts/land" --dry-run 2>&1) || fail "land --dry-run refused: $out"
grep -q 'would queue feat' <<<"$out" || fail "land --dry-run did not say what it would queue"
[ "$(git rev-parse main)" = "$before" ] || fail "land --dry-run moved main"
ls "$(git rev-parse --path-format=absolute --git-common-dir)/xs-queue" 2>/dev/null | grep -q '^[0-9]' && fail "land --dry-run queued the branch"
out=$(CHECK=true "$here/scripts/land"); grep -q 'removed' <<<"$out" || fail "land did not land and clean up"
cd "$t/repo"
[ "$(git log -1 --format=%s main)" = "feat: a" ] || fail "main did not move, or moved by more than the work"
out=$("$here/scripts/where"); grep -q 'not on main' <<<"$out" && fail "where still reports unlanded work"
CHECK=true "$here/scripts/land" >/dev/null 2>&1 && fail "land ran on main"

# land with a forge: push, open the request, queue it in the forge's merge train; main does not move here
git init -q --bare -b main "$t/forge-origin.git" && git remote add origin "$t/forge-origin.git" && git push -q origin main
mkdir -p "$t/bin" && for f in gh glab; do printf '#!/bin/sh\n[ "$2" = view ] && exit 1\necho "%s $*" >> "%s"\n' "$f" "$t/forge.log" > "$t/bin/$f"; chmod +x "$t/bin/$f"; done
for forge in github gitlab; do
  git worktree add -q ".xs/worktrees/f-$forge" -b "f-$forge" && (cd ".xs/worktrees/f-$forge" && echo "$forge" > f.txt && git add f.txt && git commit -q -m "f: $forge" &&
    PATH="$t/bin:$PATH" LAND_FORGE=$forge CHECK_CHANGE=true "$here/scripts/land" >/dev/null) || fail "land with $forge failed"
  git -C "$t/forge-origin.git" rev-parse -q --verify "f-$forge" >/dev/null || fail "land with $forge did not push the branch"
done
grep -q '^gh pr create .*--head f-github' "$t/forge.log" && grep -q '^gh pr merge f-github --auto' "$t/forge.log" || fail "land did not queue the pull request in GitHub's merge queue"
grep -q '^glab mr create .*--source-branch f-gitlab' "$t/forge.log" && grep -q '^glab mr merge f-gitlab --auto-merge' "$t/forge.log" || fail "land did not queue the merge request in GitLab's merge train"
[ "$(git log -1 --format=%s main)" = "feat: a" ] || fail "land with a forge moved main locally"
git worktree remove -f .xs/worktrees/f-github && git worktree remove -f .xs/worktrees/f-gitlab && git remote remove origin

# land: before it removes the worktree, the repo frees what it keeps outside it (make forget-build); a failure never stops the removal
cd "$t/repo" && git worktree add -q .xs/worktrees/fb -b fb && cd .xs/worktrees/fb
printf 'forget-build:\n\ttouch "%s/forgot" leftover\n' "$t" > Makefile && git add Makefile && git commit -q -m "fb: makefile"
out=$(CHECK=true "$here/scripts/land") && grep -q 'removed' <<<"$out" || fail "land with forget-build did not clean up: $out"
[ -f "$t/forgot" ] || fail "land removed the worktree without running make forget-build in it"
[ ! -d "$t/repo/.xs/worktrees/fb" ] || fail "a file left by forget-build kept the worktree"
cd "$t/repo" && git worktree add -q .xs/worktrees/fb2 -b fb2 && cd .xs/worktrees/fb2
printf 'forget-build:\n\tfalse\n' > Makefile && git add Makefile && git commit -q -m "fb2: makefile"
out=$(CHECK=true "$here/scripts/land") && grep -q 'removed' <<<"$out" && grep -q 'forget-build failed' <<<"$out" || fail "a failing forget-build stopped the removal or went unreported: $out"
cd "$t/repo"

# next-id: specs and ADRs are seen on other branches, in other worktrees and on the remote
mkdir -p project/adr project/specs && touch project/adr/0001-a.md && git add project && git commit -q -m adr
git worktree add -q .xs/worktrees/b -b b && (cd .xs/worktrees/b && mkdir -p project/specs && touch project/specs/S05-b.md && git add project && git commit -q -m b)
git worktree add -q .xs/worktrees/c -b c && mkdir -p .xs/worktrees/c/project/specs && touch .xs/worktrees/c/project/specs/S07-c.md
[ "$("$here/scripts/next-id" S)" = S08 ] || fail "next-id missed another branch or worktree"
[ "$("$here/scripts/next-id" ADR)" = 0002 ] || fail "next-id ADR"
git clone -q --bare . "$t/origin.git" && git clone -q "$t/origin.git" "$t/mate" 2>/dev/null
(cd "$t/mate" && git config user.name mate && git config user.email mate@example.com && git config commit.gpgsign false &&
  git checkout -q -b mate && mkdir -p project/specs && touch project/specs/S20-mate.md && git add project && git commit -q -m mate && git push -q origin mate)
git remote add origin "$t/origin.git"
[ "$("$here/scripts/next-id" S)" = S21 ] || fail "next-id missed a branch that is only on the remote"
out=$("$here/scripts/where"); grep -q 'origin/mate' <<<"$out" || fail "where missed a branch that is only on the remote"

# import-git dates what git holds, births and exits, into the ledger: a lowercase "accepted" counts; a removed ADR is
# retired; a dropped task leaves the backlog
mkdir -p project/tasks && printf -- '---\nstatus: done\n---\n' > project/tasks/T01-a.md
printf -- '---\nstatus: todo\n---\n' > project/tasks/T30-x.md && printf 'Proposed on 2026-11-18, accepted by the owner on 2026-11-19.\n' > project/adr/0007-b.md
printf 'Proposed on 2026-11-18.\n\nThe accepted trade: a body line, not an acceptance.\n' > project/adr/0008-c.md
git add project && git commit -q -m "T01, T30, ADR 0007, 0008" -- project
git rm -q project/adr/0008-c.md && printf 'Rejected on 2026-11-19: a new name and a new body,\ntoo different for git to see a rename.\n' > project/adr/0008-rejected.md
git add project && git commit -q -m "rename ADR 0008" -- project
sed 's/^status: todo/status: dropped/' project/tasks/T30-x.md > x && mv x project/tasks/T30-x.md && git rm -q project/adr/0001-a.md
git commit -q -m "drop T30, retire ADR 0001" -- project
dry=$("$xs" import-git --dry-run)
grep -q src=git .xs/ledger/EVENTS.log && fail "import-git --dry-run wrote the log"
grep -q ' T30 task.dropped status=dropped src=git' <<<"$dry" || fail "import-git missed a dropped task"
grep -q ' ADR-0007 adr.accepted src=git' <<<"$dry" || fail "import-git missed a lowercase accepted"
grep -q ' ADR-0008 adr.accepted' <<<"$dry" && fail "import-git took a body line for an acceptance"
grep -q ' ADR-0008 adr.retired' <<<"$dry" && fail "import-git took a rename for a removal"
grep -q ' ADR-0001 adr.retired reason=removed src=git' <<<"$dry" || fail "import-git left a removed ADR waiting"
"$xs" import-git >/dev/null
L=.xs/ledger/EVENTS.log
grep -qE '^[0-9TZ:-]+ project/repo T01 task\.filed status=todo src=git$' $L || fail "import-git missed T01 filed"
grep -q ' T01 task.closed status=done src=git' $L || fail "import-git missed T01 closed"
grep -q ' T01 landed on=main src=git' $L || fail "import-git missed T01 landed"
"$xs" import-git >/dev/null 2>&1 && fail "import-git ran twice"
at=$(sed -n 's/^\([^ ]*\) [^ ]* T01 task.closed .*/\1/p' $L)
"$xs" void T01 task.closed "$at" "squashed: wrong second" >/dev/null || fail "xs void refused an event in the log"
grep -q " T01 event.voided of_kind=task.closed of_at=$at reason=squashed:_wrong_second" $L || fail "xs void wrote no event"
"$xs" void T01 task.closed 2000-01-01T00:00:00Z "x" >/dev/null 2>&1 && fail "xs void cancelled an event that does not exist"

# xs: the coordinator files and starts, the worker closes, the integrator lands; main receives only the work
repo xsr
echo 'WIP limit: 1' > AGENTS.md && git add AGENTS.md && git commit -q -m rules
main0=$(git rev-parse main)
[ "$("$xs" file --priority p1 "First task" | cut -d' ' -f1)" = T01 ] || fail "xs file did not number T01"
grep -q ' T01 task.filed status=todo type=task priority=p1 by=test$' $L || fail "xs file wrote no event"
grep -q '^status:' .xs/ledger/tasks/T01-first-task.md && fail "xs file wrote a status line in the task"
[ "$(git -C .xs/ledger branch --show-current)" = xs-ledger ] || fail "the ledger is not checked out on xs-ledger"
[ -z "$(git -C .xs/ledger merge-base xs-ledger main 2>/dev/null)" ] || fail "the ledger shares history with main"
"$xs" file "Second task" >/dev/null
# --help is read before any command runs: it prints that command's rows and files nothing
out=$("$xs" file --priority p1 --help) && grep -q '^  xs file \[--type' <<<"$out" || fail "xs file --help printed no usage: $out"
[ ! -e .xs/ledger/tasks/T03-help.md ] && ! grep -q ' T03 ' $L || fail "xs file --help filed a task"
"$xs" nosuch -h >/dev/null 2>&1 && fail "xs nosuch -h passed for a command"
[ "$(git rev-parse main)" = "$main0" ] && [ -z "$(git status --porcelain)" ] || fail "xs file touched main"
[ -z "$(git -C .xs/ledger status --porcelain)" ] || fail "xs file left the ledger uncommitted"
"$xs" next | head -n 1 | grep -q '^T01 p1 task First task$' || fail "xs next did not put the p1 first"
"$xs" start T01 --branch t01 >/dev/null || fail "xs start refused a ready task"
[ "$(git rev-parse main)" = "$main0" ] || fail "xs start committed on main"
grep -q ' T01 task.started status=doing branch=t01 by=test$' $L || fail "xs start wrote no event"
[ -d .xs/worktrees/t01 ] || fail "xs start created no worktree"
"$xs" start T01 --branch t01 >/dev/null || fail "xs start is not idempotent"
[ "$(grep -c ' T01 task.started' $L)" = 1 ] || fail "xs start ran twice wrote two events"
"$xs" start T01 --branch other >/dev/null 2>&1 && fail "xs start took a task held on another branch"
"$xs" start T02 --branch t02 >/dev/null 2>&1 && fail "xs start went past the WIP limit"
"$xs" status | grep -q '^T01 doing on t01 p1 First task$' || fail "xs status did not show T01 doing"
task="$t/xsr/.xs/ledger/tasks/T01-first-task.md"
cd .xs/worktrees/t01
"$xs" close T01 >/dev/null 2>&1 && fail "xs close closed a task without a Done section"
printf '\n## Done\n\n- Proof: `true`.\n' >> "$task" && echo x > a.txt
echo "2026-11-21T00:00:00Z project/xsr T01 task.closed status=done by=forger" >> "$t/xsr/$L"
"$xs" close T01 >/dev/null 2>&1 && fail "xs committed a log edited by hand"
git -C "$t/xsr/.xs/ledger" checkout -q EVENTS.log
sed -i.bak 's/^priority: p1/priority: p9/' "$task" && rm "$task.bak"
"$xs" close T01 >/dev/null 2>&1 && fail "xs close took a priority outside the vocabulary"
sed -i.bak 's/^priority: p9/priority: p1\nstatus: done/' "$task" && rm "$task.bak"
"$xs" close T01 >/dev/null 2>&1 && fail "xs close took a status line written by hand"
sed -i.bak '/^status: done$/d' "$task" && rm "$task.bak"
git add a.txt && git commit -q -m "T01 done" -- a.txt
"$xs" close T01 --yes >/dev/null || fail "xs close refused a task with its proof"
"$xs" status T01 | grep -q '^T01: landing, branch t01' || fail "a task waiting for its landing is not landing"
CHECK=true "$here/scripts/land" >/dev/null || fail "land refused T01"
cd "$t/xsr"
[ "$(git log -1 --format=%s main)" = "T01 done" ] && [ "$(git rev-list --count "$main0..main")" = 1 ] || fail "main received more than the work"
grep -qE ' T01 landed status=done on=main commit=[0-9a-f]+ branch=t01 by=land$' $L || fail "the integrator wrote no landed event"
"$xs" train --json | python3 -c '
import json, sys
o = json.load(sys.stdin)
r = o["gate"]["last"][0]
assert r["result"] == "green" and "t01" in r["branches"] and o["round"] is None, o
l = o["recent"][0]
assert l["kind"] == "landed" and l["exec_s"] is not None and l["lead_s"] is not None and l["lead_s"] >= l["exec_s"], l
' || fail "xs train lacks the round the integrator ran, its branches or its result"
"$xs" status T01 | grep -q '^T01: done' || fail "a landed task is not done"
"$xs" start T02 --branch t02 >/dev/null || fail "xs start refused once the WIP was free"
# the lead records each review round and its verdict: the tool counts the rounds (S12 R3, R4)
"$xs" review T01 >/dev/null 2>&1 && fail "xs review opened a review of a done task"
"$xs" reviewed T02 approve >/dev/null 2>&1 && fail "xs reviewed recorded a verdict without an open review"
"$xs" review T02 >/dev/null || fail "xs review refused a doing task"
grep -qE ' T02 review\.started round=1 by=test$' $L || fail "xs review wrote no round 1"
"$xs" reviewed T02 approve --must-fix 1 >/dev/null 2>&1 && fail "xs reviewed approved with a must-fix open"
"$xs" reviewed T02 maybe >/dev/null 2>&1 && fail "xs reviewed took a verdict other than approve or changes"
"$xs" reviewed T02 changes --must-fix one >/dev/null 2>&1 && fail "xs reviewed took a must-fix that is not a number"
"$xs" reviewed T02 changes --must-fix 1 >/dev/null || fail "xs reviewed refused a verdict on the open round"
grep -qE ' T02 review\.verdict verdict=changes round=1 must_fix=1 by=test$' $L || fail "xs reviewed wrote no verdict"
"$xs" reviewed T02 approve >/dev/null 2>&1 && fail "xs reviewed recorded a second verdict for round 1"
"$xs" review T02 >/dev/null && "$xs" reviewed T02 approve >/dev/null || fail "xs review did not open round 2"
grep -qE ' T02 review\.verdict verdict=approve round=2 must_fix=0 by=test$' $L || fail "xs reviewed wrote no approval"
"$xs" review T02 >/dev/null 2>&1 && fail "xs review opened a third round without the owner"
"$xs" review T02 --owner "read it again" >/dev/null || fail "xs review refused the owner's third round"
grep -qE ' T02 review\.started round=3 by=test owner=read_it_again$' $L || fail "xs review did not record who asked for the third round"
"$xs" reviewed T02 changes --must-fix 2 2>&1 >/dev/null | grep -q 'was the last' || fail "xs reviewed did not say the rounds are over"
echo "$(date -u +%FT%TZ) project/x - landed on=main branch=a-step step=T02 by=land" >> $L && git -C .xs/ledger commit -q -m "a step of T02 landed" -- EVENTS.log
"$xs" review T02 >/dev/null 2>&1 || fail "xs review did not count anew after a step of the task landed"
grep -qE ' T02 review\.started round=1 by=test$' <(tail -1 $L) || fail "the first round after a landed step is not round 1"
"$xs" status T02 | grep -q '^T02: doing' || fail "a review changed the task's state"
"$here/scripts/flow" >/dev/null || fail "flow failed on the review events"
echo 'WIP limit: 2' > AGENTS.md && git commit -q -m wip -- AGENTS.md
"$xs" file "Third task" >/dev/null && sed -i.bak 's/^priority:/after: T02\npriority:/' .xs/ledger/tasks/T03-third-task.md && rm .xs/ledger/tasks/T03-third-task.md.bak
"$xs" start T03 --branch t03 >/dev/null 2>&1 && fail "xs start took a task whose after task is doing on another branch"
"$xs" start T03 --branch t02 >/dev/null || fail "xs start refused the next task of a chain"
grep -q '^after: T02$' "$(git -C .xs/ledger show --name-only --format= HEAD | sed 's|^|.xs/ledger/|' | grep T03)" || fail "xs start did not commit the task's text"

# the readiness gate: xs spec ready refuses a spec that fails one of its conditions, and names it
mkdir -p project/specs project/adr && printf '# ADR 0009: a\n\nArea: exports\n\n## Decision\n\nWe do a.\n\n## Alternatives\n\n- b: slower.\n' > project/adr/0009-a.md
spec='---\nowner: test\n---\n\n## Outcome\n\nTotals match.\n\n## Requirements\n\n- R1: the export holds one row per order.\n\n## Invariants\n\n- I1: totals match. Why: money. Test: `S01 I1 totals match`.\n\n## Decisions\n\n- ADR 0009: a.\n\n## Open\n\n- pagination: task.\n'
gate() { printf -- "$spec" | sed "$1" > project/specs/S01-a.md; out=$("$xs" spec S01 ready 2>&1) && fail "xs spec ready took a spec where $2"; grep -q "$3" <<<"$out" || fail "xs spec ready refused a spec where $2 for another reason: $out"; }
gate 's/^Totals match.$//' "the outcome is empty" "Outcome"
gate 's/^- R1: the export/- the export/' "a requirement has no id" "requirement has no id"
gate 's/one row per order/a fast export/' "a requirement says fast" "R1 .*fast"
gate 's/ Test: `S01 I1 totals match`//' "an invariant names no test" "I1 names no test"
gate 's/Test: `S01 I1/Test: `S02 I1/' "an invariant's test is named for another spec" "I1 names no test"
gate 's/one row per order/one row per order [ASSUMPTION]/' "an assumption is unconfirmed" "R1 .*ASSUMPTION"
gate 's/^- pagination: task.$/- pagination./' "an open item has no route" "open item"
gate 's/^- ADR 0009: a.$/- use JSON./' "a decision has no ADR" "decision has no ADR"
gate 's/^- ADR 0009: a.$/- ADR 0008: b./' "a decision names a missing ADR" "ADR 0008"
gate 's/^owner: test$/owner: someone/' "the owner has not approved" "someone has not approved"
echo '- Spec approval: none' >> AGENTS.md
printf -- "$spec" | sed 's/^owner: test$/owner: someone/' > project/specs/S01-a.md
out=$("$xs" spec S01 ready 2>&1) || true
grep -q "has not approved" <<<"$out" && fail "xs spec ready asked for an approval AGENTS.md waives"
git checkout -q AGENTS.md
printf -- "$spec" > project/specs/S01-a.md && "$xs" adr 0009 proposed >/dev/null
# the agent drafts, the owner approves: opened with a line names who drafted the spec in its Log
"$xs" spec S01 opened "an export of orders, from the owner's request" >/dev/null || fail "xs spec opened refused a line"
grep -q "^- [0-9-]*: drafted by test: an export of orders, from the owner's request$" .xs/ledger/logs/S01.md || fail "xs spec opened wrote no drafted-by line"
"$xs" spec S01 opened >/dev/null || fail "xs spec opened refused no line"
"$xs" spec S01 ready "a line" >/dev/null 2>&1 && fail "xs spec ready took a line"
"$xs" spec S01 approved >/dev/null 2>&1 && fail "xs spec approved took no line"
"$xs" spec S01 approved "the outcome and R1-R3" >/dev/null
out=$("$xs" spec S01 ready 2>&1) && fail "xs spec ready took a spec whose ADR is only proposed"
grep -q "ADR 0009 is not accepted" <<<"$out" || fail "xs spec ready refused a proposed ADR for another reason: $out"
"$xs" status S01 | grep -q '^S01: draft' || fail "a refused xs spec ready changed the status"
"$xs" adr 0009 accepted >/dev/null
out=$("$xs" spec S01 ready 2>&1) && fail "xs spec ready took a spec whose missing invariant test no task writes"
grep -q "no task writes the test of I1" <<<"$out" || fail "xs spec ready refused the missing test task for another reason: $out"
sed -i.bak 's/^priority:/spec: S01 I1\npriority:/' .xs/ledger/tasks/T03-third-task.md && rm .xs/ledger/tasks/T03-third-task.md.bak
"$xs" spec S01 ready >/dev/null || fail "xs spec ready refused a spec that passes the gate: $("$xs" spec S01 ready 2>&1)"
grep -q '^- [0-9-]*: approved by test: the outcome and R1-R3$' .xs/ledger/logs/S01.md || fail "xs spec approved wrote no Log line"
grep -q ' S01 spec.ready status=ready by=test$' $L || fail "xs spec ready wrote no event"
# on a terminal the Log is one entry a block: the date, then the text wrapped under itself, not under the date
pty() { COLUMNS=60 python3 -c 'import pty, sys; sys.exit(pty.spawn(sys.argv[1:]) >> 8)' "$@" 2>&1 | sed 's/\x1b\[[0-9;]*m//g; s/\r$//'; }
"$xs" spec S01 noted "Lead, $(date +%F): a long note that cannot fit in sixty columns and has to wrap onto lines of its own" >/dev/null
out=$(pty "$xs" status s01)
grep -q '^  [0-9-]*  Lead a long note' <<<"$out" && grep -q '^              [a-z]' <<<"$out" && ! grep -q '^- [0-9]' <<<"$out" \
  || fail "xs status S01 on a terminal printed the Log raw: $out"
cp "$here/template/project/specs/S00-product.md" project/specs/
"$xs" spec S00 done >/dev/null 2>&1 && fail "xs spec S00 done closed the standing spec"
"$xs" status S00 | grep -q '^S00: ready' || fail "S00 is not ready"
out=$("$here/scripts/flow" --explain)
grep -q '^2 lead time, filed to main: .*(over 1 of 1 landed)$' <<<"$out" || fail "flow did not read the lead time from the ledger"
grep -q '^cycle time, started to main: .*(over 1 of 1 landed' <<<"$out" || fail "flow did not read the cycle time from xs start"
# a spec closes only when it is ready and main holds each invariant test it names, in any case, with spaces or underscores
printf -- '---\nowner: test\n---\n\n## Outcome\n\nb.\n\n## Requirements\n\n- R1: b.\n\n## Invariants\n\n- I1: rule. Test: `S02 I1 totals match`.\n' > project/specs/S02-b.md
git add project && git commit -q -m "S01 S02 ADR 0009" -- project
out=$("$xs" spec S02 done 2>&1) && fail "xs spec done closed a draft spec"
grep -q 'only a ready spec closes' <<<"$out" || fail "xs spec done refused a draft spec for another reason: $out"
sed -i.bak 's/^priority:/spec: S02 I1\npriority:/' .xs/ledger/tasks/T01-first-task.md && rm .xs/ledger/tasks/T01-first-task.md.bak  # the task that writes the test of I1
"$xs" spec S02 approved "b" >/dev/null && "$xs" spec S02 ready >/dev/null || fail "S02 did not pass the gate: $("$xs" spec S02 ready 2>&1)"
out=$("$xs" spec S02 done 2>&1) && fail "xs spec done closed a spec whose invariant test is not on main"
grep -q 'S02 I1 totals match' <<<"$out" || fail "xs spec done did not name the missing test: $out"
echo 'def test_s02_i1_totals_match(): pass' > a_test.py && git add a_test.py && git commit -q -m "S02 I1 test"
"$xs" spec S02 done >/dev/null || fail "xs spec done refused a test named in snake case"
printf -- '---\nowner: test\n---\n\n## Outcome\n\nc.\n\n## Requirements\n\n- R1: c.\n\nNo invariants.\n' > project/specs/S03-c.md && git add project && git commit -q -m S03 -- project
"$xs" spec S03 approved "c" >/dev/null && "$xs" spec S03 ready >/dev/null && "$xs" spec S03 done >/dev/null || fail "xs spec done refused a spec that names no test"
# a done spec never reopens; a task that cites it, a fix of what it states, starts and leaves it done
for k in opened ready dropped; do
  out=$("$xs" spec S03 $k 2>&1) && fail "xs spec $k reopened a done spec"
  grep -q 'never reopens' <<<"$out" || fail "xs spec $k refused a done spec for another reason: $out"
done
"$xs" status S03 | grep -q '^S03: done' || fail "a refused transition changed a done spec"
printf -- '---\nowner: test\n---\n\n## Outcome\n\nd.\n' > project/specs/S04-d.md
"$xs" spec S04 opened >/dev/null && "$xs" spec S04 dropped >/dev/null
out=$("$xs" spec S04 ready 2>&1) && fail "xs spec ready revived a dropped spec"
grep -q 'never reopens' <<<"$out" || fail "xs spec ready refused a dropped spec for another reason: $out"
# a step of a task lands too: one landed event under -, which names the task still in progress
(cd .xs/worktrees/t02 && echo notes > notes.txt && git add notes.txt && git commit -q -m "T02 notes" && CHECK=true "$here/scripts/land" --keep >/dev/null) ||
  fail "land failed on a branch that closes no task"
grep -qE ' - landed on=main commit=[0-9a-f]+ branch=t02 step=T02,T03 by=land$' $L || fail "land wrote no landed event naming T02 and T03 for a step: $(grep 'branch=t02' $L)"

# memory: an agent proposes, the owner promotes; landing marks stale what the change touched; reads are recalls
export XS_HOME="$t/home" XS_SESSION=s1
printf '1. Rule one.\nWIP limit: 9\n' > AGENTS.md && git commit -q -m rules -- AGENTS.md
"$xs" propose --kind preference --anchor a.txt --evidence q "answer in Italian" >/dev/null 2>&1 && fail "xs propose took a preference"
"$xs" propose --kind rule --evidence q "no anchor" >/dev/null 2>&1 && fail "xs propose took an entry without an anchor"
[ "$("$xs" propose --kind rule --anchor a.txt --evidence "the owner, twice" "Measure fixes on fixed recordings" | cut -d' ' -f1)" = L01 ] || fail "xs propose did not number L01"
"$xs" queue | grep -q '^L01 proposed rule to AGENTS.md' || fail "xs queue missed the proposal"
"$xs" promote L01 >/dev/null
grep -q '^2\. Measure fixes on fixed recordings (L01)$' AGENTS.md || fail "xs promote did not write the next numbered rule"
grep -q ' L01 learning.promoted status=promoted' $L || fail "xs promote wrote no event"
git commit -q -m "L01" -- AGENTS.md
"$xs" load >/dev/null && "$xs" search "fixed recordings" | grep -q 'learnings/L01-.*\[promoted\]' || fail "xs search missed L01"
[ "$(grep -c ' L01 learning.recalled via=' "$XS_HOME/events.log")" = 2 ] || fail "load and search recorded no recall"
grep -q 'learning.recalled' $L && fail "a recall reached the ledger"
"$xs" file "Change a" >/dev/null && "$xs" start T04 --branch t04 >/dev/null
cd .xs/worktrees/t04 && echo changed > a.txt
printf '\n## Done\n\n- Proof: `true`.\n' >> "$t/xsr/.xs/ledger/tasks/T04-change-a.md"
git add a.txt && git commit -q -m "T04" -- a.txt  # land closes T04
CHECK=true "$here/scripts/land" >/dev/null || fail "land refused T04"
cd "$t/xsr"
grep -q '^2\. Measure fixes on fixed recordings (L01, stale: a.txt changed)$' AGENTS.md || fail "landing did not mark L01 stale on main"
grep -q ' L01 learning.stale status=stale anchor=a.txt by=land$' $L || fail "landing wrote no stale event"
"$xs" queue | grep -q '^L01 stale' || fail "xs queue missed the stale entry"
# the curator: a recommendation on a stale entry, and an amended text that replaces it
"$xs" recommend L01 holds "T04 changed only the text of a.txt" >/dev/null
"$xs" queue | grep -q '^L01 stale .*\[recommended: holds, T04 changed only the text of a.txt\]' || fail "xs queue did not show the recommendation"
"$xs" propose --kind rule --anchor a.txt --evidence "T04" --replaces L01 "Measure fixes on fixed recordings, twice" | grep -q '^L02 ' || fail "xs propose --replaces failed"
"$xs" queue | grep -q '^L02 proposed rule to AGENTS.md (replaces L01)' || fail "xs queue did not show what L02 replaces"
"$xs" promote L01 >/dev/null && grep -q '(L01)$' AGENTS.md || fail "xs promote did not confirm the stale entry"
"$xs" recommend L01 retire "x" >/dev/null 2>&1 && fail "xs recommend took an entry that is not stale"
"$xs" propose --kind rule --anchor a.txt --evidence x --replaces L01 "y" >/dev/null 2>&1 && fail "xs propose --replaces took an entry that is not stale"
"$xs" promote L02 >/dev/null
! grep -q '(L01' AGENTS.md && grep -q 'twice (L02)$' AGENTS.md && grep -q ' L01 learning.retired status=retired .*replaced_by=L02' $L || fail "promoting a replacement did not retire the entry it replaces"
"$xs" repeated L02 "measure on the recordings, again" >/dev/null
grep -q ' L02 correction.repeated' $L || fail "xs repeated wrote no event"
"$xs" checked L02 "lint: no-new-factory-run" >/dev/null
grep -q 'L02' AGENTS.md && fail "xs checked left the entry in AGENTS.md"
git commit -q -m "L02 checked" -- AGENTS.md
"$xs" propose --kind security --anchor a.txt --evidence "T04 review" "Log no tax code" | grep -q ': proposed to the owner of THREAT_MODEL.md$' || fail "xs propose --kind security did not go to THREAT_MODEL.md"
"$xs" idea "a chart of the core numbers" >/dev/null && grep -q '^- [0-9-]* a chart of the core numbers (owner)$' .xs/ledger/IDEAS.md || fail "xs idea wrote no line"
# chain order: a task with after: waits until each task it names is done or dropped
"$xs" file "Fifth task" >/dev/null && sed -i.bak 's/^priority:/after: T04, T02\npriority:/' .xs/ledger/tasks/T05-fifth-task.md && rm .xs/ledger/tasks/T05-fifth-task.md.bak
"$xs" next | grep -q '^T05 ' && fail "xs next listed a task whose after task is not done"
out=$("$xs" start T05 --branch t05 2>&1) && fail "xs start started a task whose after task is not done"
grep -q 'after T02, which is doing' <<<"$out" || fail "xs start did not name the open after task: $out"
echo "diff" > .xs/ledger/tasks/T02-second-task.patch
"$xs" drop T02 "folded into T05" >/dev/null
git -C .xs/ledger ls-files --error-unmatch tasks/T02-second-task.patch >/dev/null 2>&1 || fail "xs did not commit the task's saved patch"
grep -q '^Dropped: folded into T05$' .xs/ledger/tasks/T02-second-task.md || fail "xs drop wrote no reason in the task"
"$xs" next | grep -q '^T05 ' || fail "xs next left out a task whose after tasks are done or dropped"
"$xs" start T05 --branch t05 >/dev/null || fail "xs start refused a task whose after tasks are done or dropped"
# ADRs: few, each owning an area, each a decision with alternatives; xs never edits the file; status, Built and Amended by are events
printf '# We do y\n\n## Decision\n\nY.\n\n## Alternatives\n\n- z: no.\n' > project/adr/0002-we-do-y.md
out=$("$xs" adr 0002 proposed 2>&1) && fail "xs adr proposed took an ADR with no area"
grep -q 'names no area' <<<"$out" || fail "xs adr proposed refused an ADR with no area for another reason: $out"
printf '# We do y\n\nArea: sync\n\n## Decision\n\nY.\n' > project/adr/0002-we-do-y.md
out=$("$xs" adr 0002 proposed 2>&1) && fail "xs adr proposed took an ADR with no alternatives"
grep -q 'no Alternatives' <<<"$out" || fail "xs adr proposed refused an ADR with no alternatives for another reason: $out"
rm project/adr/0002-we-do-y.md
printf '# We do x\n\nArea: Sync.\n\n## Decision\n\nAccepted practice: x.\n\n## Alternatives\n\n- w: no.\n' > project/adr/0001-we-do-x.md && sum=$(cksum < project/adr/0001-we-do-x.md)
"$xs" adr 0001 proposed >/dev/null && "$xs" adr 0001 accepted "answering T05" >/dev/null
"$xs" adr 0001 built "partly (T05)" >/dev/null && "$xs" adr 0001 built "yes (T05)" >/dev/null && "$xs" adr 0001 amended "ADR 0002 (y)" >/dev/null
[ "$(cksum < project/adr/0001-we-do-x.md)" = "$sum" ] || fail "xs adr edited the ADR file"
printf '# We do y\n\nArea: sync\n\n## Decision\n\nY.\n\n## Alternatives\n\n- z: no.\n' > project/adr/0002-we-do-y.md
out=$("$xs" adr 0002 proposed 2>&1) && fail "xs adr proposed took a second ADR on the area of ADR-0001"
grep -q 'ADR-0001 already owns the area "sync"' <<<"$out" || fail "xs adr proposed refused a second ADR on one area for another reason: $out"
sed 's/^Area: sync$/Area: reports/' project/adr/0002-we-do-y.md > x && mv x project/adr/0002-we-do-y.md && cp AGENTS.md "$t/agents.bak"
live=$(ls project/adr/*.md | grep -v 0002 | wc -l | tr -d ' ') && printf -- "- ADRs: at most $live\n" >> AGENTS.md
out=$("$xs" adr 0002 proposed 2>&1) && fail "xs adr proposed went past the ADRs limit of AGENTS.md"
grep -q "at most $live (adrs.max, AGENTS.md)" <<<"$out" || fail "xs adr proposed refused at the limit for another reason: $out"
cp "$t/agents.bak" AGENTS.md && "$xs" adr 0002 proposed >/dev/null || fail "xs adr proposed refused an ADR with an area of its own: $("$xs" adr 0002 proposed 2>&1)"
rm project/adr/0002-we-do-y.md
grep -q ' ADR-0001 adr.accepted status=accepted note=answering_T05 by=test$' $L || fail "xs adr accepted wrote no event"
grep -q ' ADR-0001 adr.built status=accepted built=yes_(T05) by=test$' $L || fail "xs adr built wrote no event"
"$xs" status ADR-0001 | grep -q '^ADR-0001: accepted, built yes_(T05), amended ADR_0002_(y)' || fail "xs status did not show the ADR's state"
"$xs" adr 0099 accepted >/dev/null 2>&1 && fail "xs adr took an unknown ADR"
"$xs" adr 0001 built "maybe" >/dev/null 2>&1 && fail "xs adr took a Built: outside no|partly|yes"
# xs adr audit: what the curator brings to the owner; a cited ADR built with a check is not listed
out=$("$xs" adr audit)
grep -q '^ADR-0001 built with no check that enforces it$' <<<"$out" || fail "xs adr audit missed an ADR built with no check: $out"
grep -q '^ADR-0001 cited by no spec, code or open task$' <<<"$out" || fail "xs adr audit missed an ADR cited nowhere: $out"
echo 'per ADR 0001' > cites.txt && git add cites.txt && git commit -q -m cite -- cites.txt && "$xs" adr 0001 built "yes (check: one-sync)" >/dev/null
out=$("$xs" adr audit) && grep -q '^ADR-0001 ' <<<"$out" && fail "xs adr audit listed a cited ADR built with a check: $out"
git rm -q cites.txt && git commit -q -m uncite -- cites.txt && "$xs" adr 0001 built "yes (T05)" >/dev/null
# xs adr list: the state from the ledger, else from the file's head in a repo that never migrated; overview waits on a proposed one
printf '# ADR 0003: we do z\n\nProposed on 12 December 2026 by the advisor. **Not accepted.**\n\n## Decision\n\nZ.\n' > project/adr/0003-we-do-z.md
out=$("$xs" adr list) && grep -q '^ADR-0001 accepted [0-9-]* We do x (built yes_(T05)) (amended ADR_0002_(y))$' <<<"$out" \
  && grep -q '^ADR-0003 proposed 2026-12-12 we do z$' <<<"$out" || fail "xs adr list: $out"
[ "$("$xs" adr list proposed)" = "ADR-0003 proposed 2026-12-12 we do z" ] || fail "xs adr list proposed: $("$xs" adr list proposed)"
"$xs" status ADR-0003 | grep -q '^ADR-0003: proposed$' || fail "xs status did not read the ADR's head"
"$xs" status | grep -q '^ADR-0003 proposed$' || fail "xs status listed the ADR with no events"
"$xs" overview --json | python3 -c 'import json,sys; o=json.load(sys.stdin); assert [a["id"] for a in o["owner"]["adrs"]] == ["ADR-0003"] and o["adrs"]["counts"]["proposed"] == 1, o["owner"]' \
  || fail "xs overview left out a proposed ADR"
"$xs" adr list nosuch >/dev/null 2>&1 && fail "xs adr list took an unknown status"
rm project/adr/0003-we-do-z.md
# releases, rollbacks and incidents are events only; flow reads the time to restore
"$xs" release v1 --commit abc123 >/dev/null && grep -q ' v1 released commit=abc123 by=test$' $L || fail "xs release wrote no event"
"$xs" rollback v1 "bad deploy" >/dev/null && grep -q ' v1 rolled-back reason=bad_deploy by=test$' $L || fail "xs rollback wrote no event"
"$xs" incident resolve db >/dev/null 2>&1 && fail "xs incident resolved an incident never opened"
"$xs" incident open db "the database is down" --sev 5 >/dev/null 2>&1 && fail "xs incident accepted a severity outside 1-4"
"$xs" incident open db "the database is down" --sev 1 >/dev/null && grep -q ' db incident.opened what=the_database_is_down sev=1 by=test$' $L || fail "xs incident open wrote no event"
"$xs" incident open db "again" >/dev/null 2>&1 && fail "xs incident opened an incident already open"
"$xs" incident resolve db >/dev/null && grep -q ' db incident.resolved by=test$' $L || fail "xs incident resolve wrote no event"
"$xs" incident resolve db >/dev/null 2>&1 && fail "xs incident resolved an incident twice"
"$here/scripts/flow" --explain | grep -q '^time to restore: p50 0.0 h, max 0.0 h (1 of 1 resolved)$' || fail "flow did not read the time to restore"
"$here/scripts/flow" --explain | grep -q 'change failure rate 100%' || fail "flow did not read the release and its rollback"
# xs start --run launches the agent AGENTS.md declares, in the worktree, with the brief on its input
printf 'WIP limit: 9\n- Agent copy: `cat > brief.txt` (a well-defined task); `false` when it needs judgment\n' > AGENTS.md && "$xs" file "Run task" >/dev/null && git commit -q -m "agent copy" -- AGENTS.md
"$xs" start T06 --branch t06 --run nobody >/dev/null 2>&1 && fail "xs start ran an agent AGENTS.md does not declare"
"$xs" status T06 | grep -q '^T06: todo' || fail "xs start claimed a task for an undeclared agent"
"$xs" start T06 --branch t06 --run copy >/dev/null || fail "xs start --run failed"
for _ in $(seq 50); do [ -s .xs/worktrees/t06/brief.txt ] && break; sleep 0.1; done
grep -q '^title: Run task' .xs/worktrees/t06/brief.txt || fail "the agent did not receive the task as its brief"
grep -q ' T06 task.started .* agent=copy$' $L || fail "task.started does not record the agent"
for _ in $(seq 50); do grep -q ' T06 agent.finished' $L && break; sleep 0.1; done
run=$(grep -o ' T06 agent.started run=copy-[0-9]* role=copy$' $L | grep -o 'copy-[0-9]*') || fail "xs start --run recorded no agent.started"
grep -q " T06 agent.finished run=$run exit=0 outcome=doing$" $L || fail "the agent's exit was not recorded as agent.finished of the same run"

# the agents' events: one status for every tool; a stop says why and until when; OpenTelemetry gets a span per run
"$xs" agent T06 stopped run=r1 reason=tired >/dev/null 2>&1 && fail "xs agent took a reason outside the vocabulary"
"$xs" agent T06 started run=r1 colour=red >/dev/null 2>&1 && fail "xs agent took an unknown field"
"$xs" agent T06 started run=r1 "model=a b" >/dev/null 2>&1 && fail "xs agent took a value with a space"
"$xs" agent T06 started run=r1 tool=claude-code model=sonnet effort=medium role=implementer session=s-1 >/dev/null || fail "xs agent started failed"
"$xs" status | grep -q '^  agent r1 running since .*, implementer, claude-code, sonnet, medium$' || fail "xs status did not show the running agent"
"$xs" agent --branch nowhere finished run=x | grep -q 'nothing recorded' || fail "xs agent --branch failed outside the factory"
"$xs" file "Never started" >/dev/null && "$xs" agent T07 started run=x | grep -q 'never started: nothing recorded' || fail "xs agent recorded on a task never started"
port=$t/otlp.port; body=$t/otlp.json
python3 -c '
import http.server, socketserver, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(s):
        open(sys.argv[2], "w").write(s.path + "\n" + s.headers.get("Authorization", "") + "\n" + s.rfile.read(int(s.headers["Content-Length"])).decode())
        s.send_response(200); s.end_headers()
    def log_message(*a): pass
class S(http.server.HTTPServer):
    def server_bind(s):  # HTTPServer.server_bind calls getfqdn, a reverse DNS lookup that can block for tens of seconds on a macOS runner
        socketserver.TCPServer.server_bind(s); s.server_port = s.socket.getsockname()[1]
srv = S(("127.0.0.1", 0), H); srv.timeout = 10; open(sys.argv[1], "w").write(str(srv.server_port)); srv.handle_request()' "$port" "$body" &
for _ in $(seq 300); do [ -s "$port" ] && break; sleep 0.1; done
[ -s "$port" ] || fail "the OTLP test server did not start"
OTEL_EXPORTER_OTLP_ENDPOINT="http://127.0.0.1:$(cat "$port")" OTEL_EXPORTER_OTLP_HEADERS="Authorization=Bearer%20k" \
  "$xs" agent --branch t06 stopped run=r1 reason=limit resume_at=2026-11-24T03:00:00Z >/dev/null || fail "xs agent --branch stopped failed"
wait
grep -q ' T06 agent.stopped run=r1 reason=limit resume_at=2026-11-24T03:00:00Z$' $L || fail "xs agent --branch did not record on the task doing there"
"$xs" status | grep -q '^  agent r1 stopped at .*: limit, resumes at 2026-11-24T03:00:00Z, no resume scheduled$' || fail "xs status did not show the stop and the missing job"
python3 - "$body" <<'PY' || fail "the OTLP span is wrong"
import json, sys
path, auth, body = open(sys.argv[1]).read().split("\n", 2)
assert path == "/v1/traces" and auth == "Bearer k", (path, auth)
s = json.loads(body)["resourceSpans"][0]["scopeSpans"][0]["spans"][0]
a = {x["key"]: x["value"]["stringValue"] for x in s["attributes"]}
assert s["name"] == "invoke_agent implementer" and a["gen_ai.request.model"] == "sonnet" and a["gen_ai.provider.name"] == "claude-code", s
assert a["gen_ai.conversation.id"] == "s-1" and a["xs.reason"] == "limit" and a["xs.task"] == "T06", a
assert int(s["endTimeUnixNano"]) >= int(s["startTimeUnixNano"]) > 0 and len(s["traceId"]) == 32 and len(s["spanId"]) == 16, s
PY
"$xs" status T06 | grep -q '^T06: doing, branch t06' || fail "an agent event changed the task's state"
"$xs" status --since 2000-01-01 | grep -q '^[0-9TZ:-]* T06 agent.stopped run=r1' || fail "xs status --since did not list the events"
[ -z "$("$xs" status --since 2999-01-01)" ] || fail "xs status --since listed old events"
# overview: one read of the factory, as text and as JSON; it writes nothing
before=$(git -C .xs/ledger rev-parse HEAD)
out=$("$xs" overview) && grep -q '^Active now' <<<"$out" && grep -q '^  ○ idle  0 queued' <<<"$out" && grep -q '^Backlog' <<<"$out" || fail "xs overview: $out"
"$xs" overview --json | python3 -c '
import json, sys
o = json.load(sys.stdin)
assert o["integrator"] == {"running": False, "pid": None, "queued": [], "stalled": False}, o["integrator"]
assert any(a["task"] == "T06" for a in o["agents"]) and o["backlog"]["counts"].get("doing", 0) >= 1, o
assert "T06" in o["backlog"]["doing_idle"] or any(a["task"] == "T06" for a in o["active"]), o
' || fail "xs overview --json lacks the integrator, the agent or the task"
[ "$(git -C .xs/ledger rev-parse HEAD)" = "$before" ] || fail "xs overview wrote to the ledger"
# train: the integrator alone, as text and as JSON; it writes nothing
out=$("$xs" train) && grep -q '^○ idle' <<<"$out" && grep -q '^Landed' <<<"$out" || fail "xs train: $out"
"$xs" train --last 3 --json | python3 -c '
import json, sys
o = json.load(sys.stdin)
assert o["running"] is False and o["stalled"] is False and o["queued"] == [] and len(o["recent"]) <= 3, o
assert set(o["landed"]) == {"last_hour", "last_24h", "total"} and o["landed"]["total"] >= o["landed"]["last_24h"] >= o["landed"]["last_hour"], o["landed"]
' || fail "xs train --json lacks the integrator's state or its history"
[ "$(git -C .xs/ledger rev-parse HEAD)" = "$before" ] || fail "xs train wrote to the ledger"
# train --watch on a terminal: draws, q quits with the screen and the cursor back, a SIGTERM does the same
python3 - "$xs" <<'PY' || fail "xs train --watch did not draw, or left the terminal changed"
import os, pty, select, signal, sys, time
for how in ("q", "term"):
    pid, fd = pty.fork()
    if pid == 0:
        os.execv(sys.executable, [sys.executable, sys.argv[1], "train", "--watch", "--every", "1"])
    buf, end = b"", time.time() + 2.5
    while time.time() < end:
        if select.select([fd], [], [], 0.1)[0]:
            buf += os.read(fd, 65536)
    os.write(fd, b"q") if how == "q" else os.kill(pid, signal.SIGTERM)
    end = time.time() + 1.5
    while time.time() < end:
        if select.select([fd], [], [], 0.1)[0]:
            try:
                buf += os.read(fd, 65536)
            except OSError:
                break
    _, st = os.waitpid(pid, 0)
    t = buf.decode(errors="replace")
    assert os.waitstatus_to_exitcode(st) == 0 and "\x1b[?1049h" in t and "\x1b[?1049l" in t and "\x1b[?25h" in t and "q quits" in t, (how, t[-300:])
PY
# the watchdog: each tool's own session files say what its agent does, read from a fake home, nothing written
fh="$t/fakehome" && w1="$t/wt-claude" && w2="$t/wt-codex" && w3="$t/wt-gemini" && w4="$t/wt-devin" && w5="$t/wt-codexsub" && mkdir -p "$w1" "$w2" "$w3" "$w4" "$w5"
HOME="$fh" python3 - "$xs" "$t" <<'PY' || fail "the watchdog misread a tool's sessions"
import datetime as dt, json, os, re, runpy, sqlite3, sys, time
xs, t = sys.argv[1:]
sys.argv = ["xs", "--help"]
g = runpy.run_path(xs, run_name="xs_test")
home, now = os.environ["HOME"], dt.datetime.now(dt.timezone.utc)
iso = lambda m: (now - dt.timedelta(minutes=m)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
w1, w2, w3, w4 = (os.path.realpath(f"{t}/wt-{k}") for k in ("claude", "codex", "gemini", "devin"))
main = os.path.realpath(os.getcwd())
def jl(path, recs):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w").write("".join(json.dumps(r) + "\n" for r in recs))
# Claude Code: a subagent under its parent's folder, cwd the main checkout, its brief names its worktree; a limit
sub = f"{home}/.claude/projects/{re.sub(r'[^A-Za-z0-9]', '-', main)}/s1/subagents/agent-a1"
jl(sub + ".jsonl", [{"type": "user", "cwd": main, "timestamp": iso(90), "message": {"role": "user", "content": f"Work in {w1}"}},
                    {"type": "assistant", "cwd": main, "timestamp": iso(80), "message": {"stop_reason": "tool_use", "content": [{"type": "tool_use"}]}},
                    {"type": "attachment", "timestamp": iso(1)}])
json.dump({"agentType": "implementer"}, open(sub + ".meta.json", "w"))
# Codex: its turn ended; Gemini: its last message is the model's with no tool call; Devin: a tool result, mid-turn
d = now.strftime("%Y/%m/%d")
jl(f"{home}/.codex/sessions/{d}/rollout-x.jsonl", [{"timestamp": iso(30), "type": "session_meta", "payload": {"cwd": w2}},
                                                  {"timestamp": iso(20), "type": "event_msg", "payload": {"type": "task_complete"}}])
# a Codex subagent: cwd its parent's checkout, brief encrypted, its commands name its worktree; Codex's guardian is no agent
w5 = os.path.realpath(f"{t}/wt-codexsub")
call = lambda wd: {"timestamp": iso(3), "type": "response_item", "payload": {"type": "function_call", "name": "exec",
                   "arguments": json.dumps({"code": f'const wt="{wd}";', "workdir": wd})}}
jl(f"{home}/.codex/sessions/{d}/rollout-s.jsonl", [{"timestamp": iso(10), "type": "session_meta", "payload": {"cwd": main,
     "source": {"subagent": {"thread_spawn": {"parent_thread_id": "p", "depth": 1, "agent_path": "/root/a"}}}}},
     call(w1), call(w5), {"timestamp": iso(2), "type": "event_msg", "payload": {"type": "task_started"}}])
jl(f"{home}/.codex/sessions/{d}/rollout-g.jsonl", [{"timestamp": iso(1), "type": "session_meta", "payload": {"cwd": w5,
     "source": {"subagent": {"other": "guardian"}}}}, {"timestamp": iso(1), "type": "event_msg", "payload": {"type": "task_started"}}])
os.makedirs(f"{home}/.gemini/tmp/g/chats")
open(f"{home}/.gemini/tmp/g/.project_root", "w").write(w3)
json.dump({"sessionId": "g1", "lastUpdated": iso(5), "messages": [{"type": "user"}, {"type": "gemini"}]},
          open(f"{home}/.gemini/tmp/g/chats/session-1.json", "w"))
os.makedirs(f"{home}/.local/share/devin/cli")
con = sqlite3.connect(f"{home}/.local/share/devin/cli/sessions.db")
con.executescript("create table sessions (id text, working_directory text, last_activity_at integer);"
                  "create table message_nodes (session_id text, node_id integer, chat_message text, created_at integer);")
con.execute("insert into sessions values ('d1', ?, ?)", (w4, int(time.time()) - 120))
con.execute("insert into message_nodes values ('d1', 1, ?, ?)", (json.dumps({"role": "tool"}), int(time.time()) - 120))
con.commit(); con.close()
s = g["sessions_in"]([w1, w2, w3, w4, w5])
got = {w: (x[0]["tool"], x[0]["state"]) if x else None for w, x in s.items()}
assert got == {w1: ("claude/subagent", "working"), w2: ("codex", "waiting"), w3: ("gemini", "waiting"), w4: ("devin", "working"),
               w5: ("codex/subagent", "working")}, got
assert len(s[w5]) == 1 and len(s[w1]) == 1, (s[w5], s[w1])  # the newest command's worktree, and no guardian
assert s[w1][0]["at"] == iso(80)[:19] + "Z", s[w1][0]  # an attachment is no activity of the model
L = g["liveness"]
assert L(s[w1], True, "", "", now)[0] == "stalled"   # mid-turn, its parent runs, 80 minutes without a record
assert L(s[w1], False, "", "", now)[0] == "gone"     # the same, nothing runs
json.dump({"finished": True}, open(sub + ".meta.json", "w"))
assert L(g["sessions_in"]([w1])[w1], False, "", "", now)[0] == "done"
assert L(s[w2], True, "", "", now)[0] == "waiting" and L(s[w2], False, "", "", now)[0] == "done"
assert L(s[w3], True, "", "", now)[0] == "working" and L(s[w4], False, "", "", now)[0] == "working"
assert L([], False, "", iso(30)[:19] + "Z", now)[0] == "quiet"
assert L([dict(s[w2][0], state="limit")], False, "", "", now)[0] == "limit"
PY
# a task closed with no landing, dropped here, is counted closed today and listed beside the landings
dropped=$("$xs" file "Overview drop" | grep -o 'T[0-9]*' | head -1) && "$xs" drop "$dropped" "not needed" >/dev/null
"$xs" overview --json | python3 -c '
import json, sys
o = json.load(sys.stdin); t = sys.argv[1]
assert any(r["task"] == t and r["kind"] == "dropped" for r in o["recent"]), o["recent"]
closed = {r["task"] for r in o["recent"] if r["kind"] != "ejected"}
assert o["backlog"]["closed_today"] <= len(closed), (o["backlog"]["closed_today"], closed)
' "$dropped" || fail "xs overview counted a dropped task as closed and did not list it"
"$xs" overview --once | grep -q "dropped  $dropped" || fail "xs overview text left out the dropped task"

# handoff and takeover: the state of a task in git, the uncommitted work as a patch, a brief any tool can follow
"$xs" handoff T06 >/dev/null 2>&1 && fail "xs handoff ran without a next step"
out=$("$xs" handoff T07 --next x 2>&1) && fail "xs handoff took a task never started"
grep -q 'only a started task is handed off' <<<"$out" || fail "xs handoff did not say why it refused: $out"
w=.xs/worktrees/t06; echo half > $w/half.txt; before=$(git -C $w status --porcelain)
"$xs" handoff T06 --next "finish the export" --open "check the dark theme" >/dev/null || fail "xs handoff failed"
[ "$(git -C $w status --porcelain)" = "$before" ] || fail "xs handoff changed the worktree or its index"
md=$(ls .xs/ledger/handoffs/T06-*.md) && grep -q '^- check the dark theme$' "$md" && grep -q 'session s-1 (ACP `session/load`)' "$md" || fail "the handoff lacks the open request or the session"
git -C .xs/ledger show --name-only --format= HEAD | grep -q '^handoffs/T06-.*\.patch$' || fail "xs handoff did not commit the patch"
grep -q ' T06 task.handed_off file=handoffs/T06-.*\.md head=[0-9a-f]* by=test$' $L || fail "xs handoff wrote no event"
git -C $w clean -qfd && [ ! -e $w/half.txt ] || fail "setup: the other session's worktree"
out=$("$xs" takeover T06) || fail "xs takeover failed: $out"
[ "$(cat $w/half.txt)" = half ] && grep -q '^title: Run task' $w/brief.txt || fail "xs takeover did not restore the uncommitted work"
grep -q '^finish the export$' <<<"$out" && grep -q "^worktree: .*$w$" <<<"$out" || fail "xs takeover did not print the brief"
grep -q ' T06 task.taken_over ' $L || fail "xs takeover wrote no event"
"$xs" takeover T06 | grep -q 'already in the worktree' || fail "xs takeover applied the patch twice"
echo other > $w/half.txt && "$xs" takeover T06 >/dev/null 2>&1 && fail "xs takeover applied over other changes"
"$xs" status T06 | grep -q '^T06: doing, branch t06' || fail "a handoff changed the task's state"

out=$("$here/scripts/where")
grep -q 'ledger (xs-ledger), never lands' <<<"$out" || fail "where did not label the ledger's checkout"
out=$(COLUMNS=100 python3 -c 'import pty, sys; pty.spawn(sys.argv[1:])' "$here/scripts/where" 2>&1 | sed 's/\x1b\[[0-9;]*m//g; s/\r$//')
grep -q '^Worktrees$' <<<"$out" && grep -q '^  xs:ledger  *ledger  *xs-ledger, never lands' <<<"$out" && ! grep -q 'bad substitution\|syntax error' <<<"$out" \
  || fail "where on a terminal is not sections and columns: $out"

# a team: the claim is pushed with the ledger; main stays untouched; a second clone is refused
repo team
"$xs" file "Shared task" >/dev/null && "$xs" file "Local task" >/dev/null
git clone -q --bare . "$t/team.git"
for c in ca cb; do git clone -q "$t/team.git" "$t/$c" && git -C "$t/$c" config user.name "$c" && git -C "$t/$c" config user.email "$c@example.com" && git -C "$t/$c" config commit.gpgsign false; done
remote_main=$(git -C "$t/team.git" rev-parse main)
(cd "$t/ca" && "$xs" start T01 --branch a >/dev/null) || fail "xs start refused in the first clone"
[ "$(git -C "$t/team.git" rev-parse xs-ledger)" = "$(git -C "$t/ca" rev-parse xs-ledger)" ] || fail "xs start did not push the ledger"
[ "$(git -C "$t/team.git" rev-parse main)" = "$remote_main" ] || fail "xs start moved the remote main"
out=$(cd "$t/cb" && "$xs" start T01 --branch b 2>&1) && fail "the second clone claimed a task claimed elsewhere"
grep -q 'claimed elsewhere' <<<"$out" || fail "xs start did not say the task is claimed elsewhere: $out"
[ ! -d "$t/cb/.xs/worktrees/b" ] || fail "xs start created a worktree for a refused claim"
remote=$(git -C "$t/team.git" rev-parse xs-ledger)
(cd "$t/cb" && XS_NO_PUSH=1 "$xs" start T02 --branch c >/dev/null) || fail "xs start refused with XS_NO_PUSH"
[ "$(git -C "$t/team.git" rev-parse xs-ledger)" = "$remote" ] || fail "xs start pushed with XS_NO_PUSH=1"
(cd "$t/ca" && "$xs" file "From ca" >/dev/null) && (cd "$t/cb" && "$xs" file "From cb" >/dev/null) || fail "a second writer was refused"
git -C "$t/team.git" show xs-ledger:EVENTS.log | grep -q ' T02 task.started .*branch=c' || fail "cb's local event did not reach the remote with its next command"
[ "$(git -C "$t/team.git" ls-tree --name-only xs-ledger tasks/ | grep -c '^tasks/T0[34]-from-c[ab]\.md$')" = 2 ] || fail "two clones filed the same number"
for h in pre-commit commit-msg pre-push; do printf '#!/bin/sh\nexit 1\n' > "$t/ca/.git/hooks/$h" && chmod +x "$t/ca/.git/hooks/$h"; done
(cd "$t/ca" && "$xs" file "Hooked" >/dev/null) || fail "a project hook stopped the ledger"
rm "$t/ca/.git/hooks/"{pre-commit,commit-msg,pre-push}
printf '#!/bin/sh\n[ -e rejected ] && exit 0\ntouch rejected; exit 1\n' > "$t/team.git/hooks/pre-receive" && chmod +x "$t/team.git/hooks/pre-receive"
printf '\n## Done\n\n- Proof: kept.\n' >> "$t/ca/.xs/ledger/tasks/T01-shared-task.md"
(cd "$t/ca" && "$xs" close T01 >/dev/null) || fail "xs close did not retry a rejected push"
git -C "$t/team.git" show xs-ledger:tasks/T01-shared-task.md | grep -q 'Proof: kept' || fail "the retry lost the text it undid"
rm "$t/team.git/hooks/pre-receive"
git -C "$t/cb" config commit.gpgsign true && git -C "$t/cb" config gpg.program false
(cd "$t/cb" && XS_NO_PUSH=1 "$xs" file "Unpushed" >/dev/null) && (cd "$t/ca" && "$xs" file "Pushed" >/dev/null) &&
  (cd "$t/cb" && "$xs" file "After" >/dev/null) || fail "the pull of the ledger asked for a signature"
git -C "$t/cb" config commit.gpgsign false
git clone -q "$t/team.git" "$t/cc" && (cd "$t/cc" && git config user.name cc && git config commit.gpgsign false && XS_NO_PUSH=1 "$xs" file "From cc" >/dev/null)
[ -n "$(ls "$t/cc/.xs/ledger/tasks/" | grep -- '-from-cc\.md$' | grep -v '^T01-')" ] || fail "a clone with XS_NO_PUSH started a ledger of its own"

# the integrator: workers deliver with --queue and go on; one round per batch; a conflict and a red branch are ejected
repo q
echo one > shared.txt && git add shared.txt && git commit -q -m one
common=$(git rev-parse --path-format=absolute --git-common-dir)
mkdir "$common/xs-integrate.lock" && echo $$ > "$common/xs-integrate.lock/pid"   # hold the lock: no integrator starts
deliver() { git worktree add -q ".xs/worktrees/$1" -b "$1" && (cd ".xs/worktrees/$1" && eval "$2" && git add -A && git commit -q -m "$1" && "$here/scripts/land" --no-task --queue >/dev/null) || fail "land --queue refused $1"; }
deliver b1 'echo a > a1.txt'
deliver b2 'echo a > a2.txt'
deliver b3 'echo three > shared.txt'
deliver b4 'echo four > shared.txt'
deliver b5 'echo a > red.txt'
rm -rf "$common/xs-integrate.lock"
export CHECK_GATE="echo run >> $t/runs; ! test -f red.txt"
out=$("$xs" integrate 2>&1) || fail "xs integrate failed: $out"
grep -q 'ejected b4: conflict. rebase b4 on main and resolve: shared.txt' <<<"$out" || fail "the integrator did not eject the conflicting branch, naming the file: $out"
grep -q 'ejected b5: red' <<<"$out" || fail "the integrator did not eject the red branch"
[ -f a1.txt ] && [ -f a2.txt ] && [ "$(cat shared.txt)" = three ] && [ ! -f red.txt ] || fail "main does not hold exactly b1, b2 and b3"
git rev-parse -q --verify b4 >/dev/null && git rev-parse -q --verify b5 >/dev/null || fail "an ejected branch was removed"
grep -q ' - land.ejected branch=b4 reason=conflict by=land$' .xs/ledger/EVENTS.log || fail "the ejection is not in the ledger"
git log --format=%s main | grep -q '^land' && fail "the integrator committed bookkeeping on main"
grep -E ' - landed .*branch=b1 ' .xs/ledger/EVENTS.log | grep -q 'step=' && fail "a land --no-task was recorded as a step"
"$xs" train --last 9 | grep -qE 'landed +no task +b1' || fail "xs train does not say no task of a land --no-task"
# a task filed while the gate runs writes the ledger, not main: the round still lands at its first try
before=$(wc -l < "$t/runs")
mkdir "$common/xs-integrate.lock" && echo $$ > "$common/xs-integrate.lock/pid"
deliver b6 'echo a > a6.txt'; deliver b7 'echo a > a7.txt'; deliver b8 'echo a > a8.txt'
rm -rf "$common/xs-integrate.lock"
CHECK_GATE="echo run >> $t/runs; $xs file 'filed during the gate' >/dev/null" "$xs" integrate >/dev/null 2>&1 || fail "the integrator failed while a task was filed"
[ $(( $(wc -l < "$t/runs") - before )) = 1 ] || fail "a task filed during the gate made the round run the gate again"
[ -f a6.txt ] && [ -f a7.txt ] && [ -f a8.txt ] || fail "the integrator did not land the batch"
# main gains a spec or an ADR while the gate runs, as whoever designs commits them there: the round goes on top of it
# and runs CHECK_DOCS, not the gate again; code on main, a red CHECK_DOCS or the same document in the round rebuild it
cat > "$t/design.sh" <<'EOF'
echo run >> "$T/runs"
[ -f "$T/once-$1" ] || { touch "$T/once-$1" && cd "$T/q" && mkdir -p "$(dirname "$2")" && echo "$1" >> "$2" && git add "$2" && git commit -q -m "design $1" -- "$2"; }
EOF
design() {  # design BRANCH PATH CHECK_DOCS [COMMAND]: deliver BRANCH, then integrate while its gate commits PATH on main, once
  mkdir "$common/xs-integrate.lock" && echo $$ > "$common/xs-integrate.lock/pid"; deliver "$1" "echo a > $1.txt; ${4:-}"; rm -rf "$common/xs-integrate.lock"
  before=$(wc -l < "$t/runs")
  out=$(T=$t CHECK_GATE="bash $t/design.sh $1 $2" CHECK_DOCS="$3" "$xs" integrate 2>&1) || fail "xs integrate failed while main gained $2: $out"
  gates=$(( $(wc -l < "$t/runs") - before ))
}
design d1 project/specs/S09-x.md "echo docs >> $t/docs"
[ "$gates" = 1 ] && grep -q 'specs and ADRs only (project/specs/S09-x.md): the round goes on top of it, echo docs .* green, no new gate' <<<"$out" ||
  fail "a spec committed on main during the gate made the round run the gate again ($gates runs): $out"
[ "$(git log -2 --format=%s main | paste -sd, -)" = "d1,design d1" ] && [ -f d1.txt ] && grep -q docs "$t/docs" || fail "the round did not land on top of the spec, or CHECK_DOCS did not run"
design d2 project/adr/0009-x.md ""
[ "$gates" = 1 ] && [ -f d2.txt ] || fail "an ADR committed on main during the gate, with no CHECK_DOCS, made the round run the gate again ($gates runs): $out"
design d3 code3.txt ""
[ "$gates" = 2 ] && [ -f d3.txt ] || fail "code committed on main during the gate did not rebuild the round ($gates runs): $out"
design d4 project/adr/0009-x.md false
[ "$gates" = 2 ] && grep -q 'false fails on top of it: the round runs the gate again' <<<"$out" && [ -f d4.txt ] ||
  fail "a red CHECK_DOCS did not make the round run the gate again ($gates runs): $out"
design d5 project/specs/S09-x.md "" "echo branch > project/specs/S09-x.md"
grep -q 'ejected d5: conflict. rebase d5 on main and resolve: project/specs/S09-x.md' <<<"$out" && [ ! -f d5.txt ] ||
  fail "a round that changes the spec main gained during the gate was not ejected as a conflict: $out"
out=$("$xs" where) || fail "xs where failed"
grep -q '_integrate  *integrator' <<<"$out" || fail "where did not label the integrator's worktree"
deliver b9 'echo a > a9.txt'   # no lock held: land --queue starts an integrator in the background
for _ in $(seq 50); do [ -f a9.txt ] && break; sleep 0.2; done
[ -f a9.txt ] || fail "land --queue started no integrator, or it did not land the branch"
# the queue pins the tip land saw: a ref written after delivery (an agent's raw write of another branch) is ejected
for _ in $(seq 50); do [ -d "$common/xs-integrate.lock" ] || break; sleep 0.2; done   # b9's integrator lets go
mkdir "$common/xs-integrate.lock" && echo $$ > "$common/xs-integrate.lock/pid" || fail "b9's integrator kept the lock"
deliver m1 'echo a > m1.txt'; deliver m2 'echo a > m2.txt'; deliver m5 'echo a > m5.txt'
git worktree add -q .xs/worktrees/m3 -b m3 && (cd .xs/worktrees/m3 && echo a > m3.txt && git add m3.txt && git commit -q -m m3) &&
  printf 'm3\n%s\nnokeep\n' "$t/q/.xs/worktrees/m3" > "$common/xs-queue/$(date +%s)000000000-m3"   # the old format, with no tip line; its name sorts it first
printf 'gone\n%s\nnokeep\n' "$t/q/.xs/worktrees/gone" > "$common/xs-queue/$(date +%s)000000001-gone"   # the old format, for a branch deleted since
unreviewed=$(git -C .xs/worktrees/m1 commit-tree -p m1 -m unreviewed "$(cd .xs/worktrees/m1 && echo b > evil.txt && git add evil.txt && git write-tree)")
git update-ref refs/heads/m1 "$unreviewed" && git update-ref -d refs/heads/m5
rm -rf "$common/xs-integrate.lock"
out=$("$xs" integrate 2>&1) || fail "xs integrate failed on a moved branch: $out"
grep -q "ejected m1: moved. m1 is at $unreviewed, not at [0-9a-f]\{40\} as delivered by land: reset it to what was delivered (git branch -f m1 " <<<"$out" || fail "the integrator did not eject a branch whose tip moved: $out"
grep -q ' - land.ejected branch=m1 reason=moved by=land$' .xs/ledger/EVENTS.log || fail "the moved ejection is not in the ledger"
[ ! -f m1.txt ] && [ ! -f evil.txt ] && ! git merge-base --is-ancestor "$unreviewed" main || fail "main took a branch whose tip moved after land"
[ "$(git rev-parse m1)" = "$unreviewed" ] || fail "the ejected moved branch was not left as it was"
[ -f m2.txt ] || fail "an unmoved branch queued beside a moved one did not land"
[ -f m3.txt ] || fail "an entry queued before the pin, with no tip, did not land"
grep -q "ejected gone: moved. gone is gone: nothing to land" <<<"$out" || fail "an old entry for a deleted branch was not ejected as moved: $out"
grep -q "ejected m5: moved. m5 is at nothing" <<<"$out" && [ ! -f m5.txt ] || fail "a pinned branch deleted after land was not ejected as moved: $out"
# a ref written while the gate runs: the round lands the pinned commit, and keeps the branch that moved
mkdir "$common/xs-integrate.lock" && echo $$ > "$common/xs-integrate.lock/pid" || fail "the integrator kept the lock"
deliver m6 'echo a > m6.txt'
late=$(git -C .xs/worktrees/m6 commit-tree -p m6 -m late "$(cd .xs/worktrees/m6 && echo b > late.txt && git add late.txt && git write-tree)")
rm -rf "$common/xs-integrate.lock"
out=$(CHECK_GATE="git update-ref refs/heads/m6 $late" "$xs" integrate 2>&1) || fail "xs integrate failed on a ref moved during the gate: $out"
grep -q "m6 landed; kept m6 and its worktree: its ref moved to $late after land" <<<"$out" || fail "the integrator did not keep a branch moved during the round: $out"
[ -f m6.txt ] && [ ! -f late.txt ] && [ "$(git rev-parse m6)" = "$late" ] && [ -d .xs/worktrees/m6 ] || fail "a ref moved during the gate landed, or its branch was removed"
unset CHECK_GATE
# an ejected task stays closed, and where says why
"$xs" file "Red task" >/dev/null && "$xs" start T02 --branch r1 >/dev/null
(cd .xs/worktrees/r1 && printf '\n## Done\n\n- Proof: none.\n' >> "$t/q/.xs/ledger/tasks/T02-red-task.md" && echo a > red.txt && git add red.txt && git commit -q -m red &&
  "$xs" close T02 --yes >/dev/null && CHECK_GATE='! test -f red.txt' "$here/scripts/land" >/dev/null 2>&1) && fail "a red branch landed"
out=$("$here/scripts/where"); grep -q "T02 landing on r1: ejected, red" <<<"$out" || fail "where did not show the ejected task: $out $(tail -5 .xs/ledger/EVENTS.log)"
git worktree add -q .xs/worktrees/u1 -b u1 && (cd .xs/worktrees/u1 && echo a > u1.txt && git add u1.txt && git commit -q -m u1 &&
  CHECK_GATE="echo x >> $t/q/.xs/ledger/EVENTS.log" "$here/scripts/land" --no-task >/dev/null 2>&1) || fail "a ledger that failed after main moved stopped land"
[ "$(git log -1 --format=%s main)" = u1 ] && ! grep -q 'branch=u1' .xs/ledger/EVENTS.log || fail "the failed ledger write is not as expected"
"$xs" file "Next" >/dev/null && grep -q ' - landed on=main .*branch=u1 by=land$' .xs/ledger/EVENTS.log || fail "the next command did not write the integrator's events"

# a branch named with a slash (task/x, feat/x): the outcome is recorded and read back, landed or ejected
git worktree add -q .xs/worktrees/sl1 -b task/green && (cd .xs/worktrees/sl1 && echo a > sl1.txt && git add sl1.txt && git commit -q -m sl1 &&
  CHECK_GATE=true "$here/scripts/land" --no-task >/dev/null 2>&1) || fail "land failed for a branch named with a slash"
[ -f sl1.txt ] || fail "a branch named with a slash did not land"
git worktree add -q .xs/worktrees/sl2 -b task/red && (cd .xs/worktrees/sl2 && echo a > slred.txt && git add slred.txt && git commit -q -m sl2)
out=$(cd .xs/worktrees/sl2 && CHECK_GATE='! test -f slred.txt' "$here/scripts/land" --no-task 2>&1) && fail "a red branch named with a slash landed"
grep -q '^ejected red' <<<"$out" && ! grep -q Traceback <<<"$out" || fail "land did not print the ejection of a branch named with a slash: $out"
[ ! -f slred.txt ] || fail "a red branch named with a slash reached main"
ls "$common"/*-queue/done | grep -q '^task%2Fred$' || fail "the outcome of a branch named with a slash is not in the done folder"

"$xs" file --type prototype "Three layouts of the board" | grep -q -- '-three-layouts-of-the-board.md$' || fail "xs file refused a prototype"

# xs sync: with a forge's merge train the forge moves main; a closed task whose branch it merged becomes landed
repo forgesync
git init -q --bare -b main "$t/fs-origin.git" && git remote add origin "$t/fs-origin.git" && git push -q origin main
"$xs" file "Forge merged" >/dev/null && "$xs" file "Forge waiting" >/dev/null
for n in 1 2; do
  "$xs" start T0$n --branch fs$n >/dev/null && (cd .xs/worktrees/fs$n && echo $n > f$n.txt && git add f$n.txt && git commit -q -m "f$n") || fail "setup of xs sync"
  printf '\n## Done\n\n- Proof: `true`.\n' >> "$(ls .xs/ledger/tasks/T0$n-*.md)" && "$xs" close T0$n --yes >/dev/null || fail "setup of xs sync: close"
done
git clone -q "$t/fs-origin.git" "$t/fs-clone" && (cd "$t/fs-clone" && git fetch -q "$t/forgesync" fs1 &&
  git -c user.name=forge -c user.email=forge@example.com -c commit.gpgsign=false cherry-pick FETCH_HEAD >/dev/null && git push -q origin main) || fail "setup of xs sync: the forge's rebase merge"
out=$("$xs" sync) || fail "xs sync failed: $out"
grep -q ' T01 landed status=done on=main commit=[0-9a-f]* branch=fs1 by=forge$' $L || fail "xs sync did not record the task the forge merged"
grep -q ' T02 landed' $L && fail "xs sync landed a task the forge did not merge"
[ "$("$xs" sync)" = "nothing new on origin/main" ] || fail "xs sync recorded a landing twice"
mkdir -p "$t/fakegh" && printf '#!/bin/sh\n[ "$3" = fs2 ] && echo %s && exit 0; exit 1\n' \
  "'{\"state\":\"OPEN\",\"statusCheckRollup\":[{\"conclusion\":\"FAILURE\"}]}'" > "$t/fakegh/gh" && chmod +x "$t/fakegh/gh"
out=$(LAND_FORGE=github PATH="$t/fakegh:$PATH" "$xs" sync) || fail "xs sync with a forge failed: $out"
grep -q ' T02 land.ejected branch=fs2 reason=red by=forge$' $L || fail "xs sync did not record the request the forge held back: $out"
[ "$(LAND_FORGE=github PATH="$t/fakegh:$PATH" "$xs" sync)" = "nothing new on origin/main" ] || fail "xs sync recorded an ejection twice"
"$xs" status --unlanded | grep -q '^T02 landing on fs2: ejected, red$' || fail "xs status --unlanded does not show the forge's ejection"
pty "$xs" status --unlanded | grep -q '^  T02  *fs2  .*ejected · red' || fail "xs status --unlanded on a terminal is not a table"

# p0, an incident, goes before everything
repo prio
"$xs" file --priority p1 "Slow export" >/dev/null && "$xs" file --type bug --priority p0 "Restore main: the gate is red" >/dev/null || fail "xs file refused a p0"
"$xs" next | head -n 1 | grep -q '^T02 p0 bug Restore main: the gate is red$' || fail "xs next did not put the p0 first, with its title unquoted"
grep -qx 'title: "Restore main: the gate is red"' .xs/ledger/tasks/T02-restore-main-the-gate-is-red.md || fail "xs file left a title with ': ' unquoted, which YAML reads as a mapping"
grep -qx 'title: Slow export' .xs/ledger/tasks/T01-slow-export.md || fail "xs file quoted a plain title"

# the spec a task cites: a prototype or a decision serves a draft spec, and holds its gate until settled;
# a build task waits for ready; a fix of a done spec starts and leaves the spec done
repo specgate && mkdir -p project/specs
printf -- '---\nowner: test\n---\n\n## Outcome\n\nLogin.\n\n## Requirements\n\n- R1: a user logs in.\n\n## Open\n\n- layout: prototype task.\n' > project/specs/S01-login.md
git add project && git commit -q -m S01 -- project
"$xs" spec S01 opened "login" >/dev/null
"$xs" file --type prototype --spec S01 "Prototype the login screen" >/dev/null && "$xs" file --spec "S01 R1" "Build login" >/dev/null
"$xs" next | grep -q '^T01 ' || fail "xs next hid a prototype of a draft spec"
"$xs" next | grep -q '^T02 ' && fail "xs next listed a build task of a draft spec"
out=$("$xs" start T02 --branch t02 2>&1) && fail "xs start took a build task of a draft spec"
grep -q 'S01 is a draft' <<<"$out" || fail "xs start refused a build task of a draft spec for another reason: $out"
"$xs" start T01 --branch t01 >/dev/null || fail "xs start refused a prototype of a draft spec: $("$xs" start T01 --branch t01 2>&1)"
"$xs" file --spec S01 "Write the login copy" >/dev/null
"$xs" spec S01 approved "the outcome and R1" >/dev/null
out=$("$xs" spec S01 ready 2>&1) && fail "xs spec ready took a spec whose prototype is open"
grep -q 'prototype T01 is doing' <<<"$out" || fail "xs spec ready refused a spec with an open prototype for another reason: $out"
"$xs" drop T01 "the owner chose option B" >/dev/null && "$xs" spec S01 ready >/dev/null || fail "xs spec ready refused a spec whose prototype is settled: $("$xs" spec S01 ready 2>&1)"
"$xs" drop t03 "filed by mistake" >/dev/null || fail "xs drop refused a task id in lower case"
grep -q ' T03 task.dropped' $L || fail "xs drop t03 wrote no event for T03"
"$xs" drop T02 "built elsewhere" >/dev/null && "$xs" spec S01 done >/dev/null || fail "xs spec done refused a ready spec"
"$xs" file --type bug --spec "S01 R1" "Login fails with an uppercase email" >/dev/null
"$xs" start T04 --branch t04 >/dev/null || fail "xs start refused a fix of a done spec: $("$xs" start T04 --branch t04 2>&1)"
"$xs" status S01 | grep -q '^S01: done' || fail "a fix reopened its done spec"

# xs install links the skills, the adapters and the hook once; xs init keeps every file a repo already has, and creates the ledger
mkdir -p "$t/home/.claude" "$t/home/.codex" && cd "$t" && h="$t/home"
HOME=$h "$xs" install >/dev/null && HOME=$h "$xs" install >/dev/null || fail "xs install failed"
[ -f "$h/.claude/skills/lead/SKILL.md" ] && [ -f "$h/.agents/skills/implementer/SKILL.md" ] && [ -f "$h/.claude/agents/reviewer.md" ] || fail "xs install did not link the skills and adapters"
[ "$(grep -c 'adapters/claude-code/guard' "$h/.claude/settings.json")" = 1 ] || fail "xs install did not register the hook once"
python3 -c "import json,sys; h=json.load(open(sys.argv[1]))['hooks']; assert [m['hooks'][0]['command'].rsplit('/',1)[1] for m in h['PreToolUse']] == ['guard', 'lifecycle'] and h['SubagentStop'][0]['hooks'][0]['command'].endswith('/lifecycle')" "$h/.claude/settings.json" || fail "xs install did not register the lifecycle hooks once"
python3 -c "import json,sys; p=sys.argv[1]; c=json.load(open(p)); c['hooks']['PreToolUse'][0]['matcher']='Bash'; json.dump(c,open(p,'w'))" "$h/.claude/settings.json"
HOME=$h "$xs" install >/dev/null && grep -q '"Bash|Edit|Write|MultiEdit|NotebookEdit|Agent|Task"' "$h/.claude/settings.json" || fail "xs install did not extend an older hook to spawns and file writes"
# a group the guard shares with another hook keeps its matcher; the guard gets a group of its own, once
python3 -c "import json,sys; p=sys.argv[1]; c=json.load(open(p)); g=c['hooks']['PreToolUse'][0]; g['matcher']='Bash'; g['hooks'].insert(0, {'type': 'command', 'command': 'theirs'}); json.dump(c,open(p,'w'))" "$h/.claude/settings.json"
HOME=$h "$xs" install >/dev/null && HOME=$h "$xs" install >/dev/null || fail "xs install failed on a shared hook group"
python3 -c "import json,sys; pre=json.load(open(sys.argv[1]))['hooks']['PreToolUse']; assert pre[0]['matcher'] == 'Bash' and [h['command'] for h in pre[0]['hooks']] == ['theirs'], pre; assert [m['matcher'] for m in pre if m['hooks'][0]['command'].endswith('/guard')] == ['Bash|Edit|Write|MultiEdit|NotebookEdit|Agent|Task'], pre; assert len(pre) == 3, pre" "$h/.claude/settings.json" || fail "xs install rewrote a shared hook group, left the guard in it, or did not give the guard its own"
# a guard group with a matcher of the owner's keeps its tools, and gets ours beside them
python3 -c "import json,sys; p=sys.argv[1]; c=json.load(open(p)); g=[m for m in c['hooks']['PreToolUse'] if m['hooks'][0]['command'].endswith('/guard')][0]; g['matcher']='Bash|WebFetch'; json.dump(c,open(p,'w'))" "$h/.claude/settings.json"
HOME=$h "$xs" install >/dev/null && grep -q '"Bash|WebFetch|Edit|Write|MultiEdit|NotebookEdit|Agent|Task"' "$h/.claude/settings.json" || fail "xs install overwrote the guard's own matcher instead of adding to it"
ln -s "$here/skills/distill" "$h/.claude/skills/distill" && ln -s /nowhere "$h/.claude/skills/theirs"
HOME=$h "$xs" install >/dev/null && [ ! -L "$h/.claude/skills/distill" ] && [ -L "$h/.claude/skills/theirs" ] || fail "xs install did not remove only its own dangling links"
# the other tools: their skills folders and adapters/hook in each hook file, once, beside the hooks already there
mkdir -p "$h/.cursor" "$h/.config/devin" "$h/.gemini/config"
printf '{"version": 1, "hooks": {"stop": [{"command": "theirs"}]}}' > "$h/.cursor/hooks.json"
printf '{"theme_mode": "dark", "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "theirs"}]}]}}' > "$h/.config/devin/config.json" && chmod 600 "$h/.config/devin/config.json"
HOME=$h "$xs" install >/dev/null && HOME=$h "$xs" install >/dev/null || fail "xs install failed with the other tools"
[ -f "$h/.gemini/config/skills/lead/SKILL.md" ] && [ -f "$h/.agents/skills/lead/SKILL.md" ] || fail "xs install did not link the skills for Antigravity and the ~/.agents tools"
python3 - "$h" "$here/adapters/hook" <<'PY' || fail "xs install did not register adapters/hook once in each tool, or lost a hook already there"
import json, os, sys
h, hook = sys.argv[1], sys.argv[2]
cmd = lambda t: f"python3 {hook} {t}"
c = json.load(open(f"{h}/.codex/hooks.json"))["hooks"]
assert [g["matcher"] for g in c["PreToolUse"]] == ["Bash|apply_patch|spawn_agent"] and c["SubagentStop"][0]["hooks"][0]["command"] == cmd("codex"), c
u = json.load(open(f"{h}/.cursor/hooks.json"))
assert u["version"] == 1 and u["hooks"]["stop"] == [{"command": "theirs"}], u
assert all([e["command"] for e in u["hooks"][ev]] == [cmd("cursor")] for ev in ("beforeShellExecution", "preToolUse", "subagentStart", "subagentStop")), u
d = json.load(open(f"{h}/.config/devin/config.json"))
assert d["theme_mode"] == "dark" and d["hooks"]["Stop"][0]["hooks"][0]["command"] == "theirs" and len(d["hooks"]["PreToolUse"]) == 1, d
assert oct(os.stat(f"{h}/.config/devin/config.json").st_mode & 0o777) == "0o600"
a = json.load(open(f"{h}/.gemini/config/hooks.json"))
assert a["xs-guard"]["PreToolUse"][0]["hooks"][0]["command"] == cmd("antigravity") and len(a) == 1, a
PY
git init -q -b main ri && cd ri && git config user.name test && git config user.email test@example.com && echo 'my rules' > AGENTS.md
HOME=$h "$xs" init >/dev/null || fail "xs init failed"
[ "$(cat AGENTS.md)" = 'my rules' ] || fail "xs init overwrote an AGENTS.md"
[ -f project/specs/README.md ] && [ -f CLAUDE.md ] && grep -qx '.xs/' .gitignore || fail "xs init did not copy the template"
[ -f .xs/ledger/tasks/README.md ] && [ ! -e project/tasks ] && git rev-parse -q --verify xs-ledger >/dev/null || fail "xs init did not create the ledger"

# xs answer with the answer: it is written in the decision's Done section, then the decision closes
repo xsa
"$xs" ask "Which relay?" >/dev/null && "$xs" file "A task" >/dev/null
"$xs" answer T02 "no" >/dev/null 2>&1 && fail "xs answer took a task that is no decision"
"$xs" answer T01 "" >/dev/null 2>&1 && fail "xs answer took an empty answer"
"$xs" answer T01 "The council's relay; see ADR 0002" >/dev/null || fail "xs answer refused an answer"
[ "$(tail -n 3 .xs/ledger/tasks/T01-*.md | tr '\n' '|')" = "## Done||The council's relay; see ADR 0002|" ] || fail "xs answer did not write the answer in Done"
"$xs" status T01 | grep -q '^T01: done' && grep -q ' T01 question.answered status=done by=test$' $L || fail "xs answer did not close the decision"
"$xs" answer T01 "again" >/dev/null 2>&1 && fail "xs answer answered a closed decision"
printf '\n## Done\n\n- Proof: by hand.\n' >> .xs/ledger/tasks/T02-a-task.md && "$xs" close T02 >/dev/null
"$xs" status T02 | grep -q '^T02: done' || fail "a task never started stays closed for ever"

# tags: free labels on the tags: line; queue, next and status list by one, in any case, and a comment on the line is no tag
"$xs" ask --tag "Fiscal,pilot" "Which reading?" >/dev/null && "$xs" ask "Which colour?" >/dev/null && "$xs" file "By hand" >/dev/null
grep -qx 'tags: fiscal, pilot' .xs/ledger/tasks/T03-*.md || fail "xs ask --tag did not write the tags line"
sed -i.bak 's/^priority:/tags: [fiscal]  # not pilot\npriority:/' .xs/ledger/tasks/T05-by-hand.md && rm .xs/ledger/tasks/T05-by-hand.md.bak
[ "$("$xs" queue --tag FISCAL | cut -d' ' -f1 | tr '\n' ' ')" = "T03 " ] || fail "xs queue --tag did not list the tagged question alone"
[ "$("$xs" queue | grep -c ' question ')" = 2 ] || fail "xs queue with no tag hid a question"
[ "$("$xs" status --tag fiscal | cut -d' ' -f1 | tr '\n' ' ')" = "T03 T05 " ] || fail "xs status --tag did not list the tagged open tasks alone"
[ "$("$xs" next --tag pilot | grep -c '^T')" = 1 ] || fail "xs next --tag did not list the tagged task alone"
"$xs" status --tag fiscal --unlanded >/dev/null 2>&1 && fail "xs status --tag took another argument and dropped the tag"
# status S01 --tasks: the spec, then the tasks that cite it, whatever their status
"$xs" file --spec "S01 R1" "Cites S01" >/dev/null
out=$("$xs" status S01 --tasks); echo "$out" | grep -q '^Tasks of S01: 1$' && echo "$out" | grep -q 'todo.*\[R1\] Cites S01' || fail "xs status S01 --tasks did not list the task that cites it: $out"
"$xs" status T03 --tasks >/dev/null 2>&1 && fail "xs status T03 --tasks was accepted: only a spec has tasks"
# a task shows the spec it cites, with the cited lines
tc=$(ls .xs/ledger/tasks | grep -- '-cites-s01' | cut -d- -f1)
"$xs" status "$tc" | grep -q "^  spec S01 R1 (.*)" || fail "xs status $tc did not show the spec it cites: $("$xs" status "$tc")"

# land before close: the landed event names no task; the close that follows is done at once, not closed for ever
repo lbc
echo seed > a.txt && git add a.txt && git commit -q -m seed
"$xs" file "Late close" >/dev/null && "$xs" start T01 --branch lbc1 >/dev/null || fail "lbc: xs start failed"
echo y > .xs/worktrees/lbc1/b.txt && git -C .xs/worktrees/lbc1 add b.txt && GIT_COMMITTER_DATE="2026-11-21T00:00:00Z" git -C .xs/worktrees/lbc1 commit -q -m "T01 work"
echo "2026-11-22T00:00:00Z project/lbc - landed on=main commit=abc1234 branch=lbc1 by=land" >> .xs/ledger/EVENTS.log
git -C .xs/ledger commit -q -m "land before close" -- EVENTS.log
printf '\n## Done\n\n- Proof: by hand.\n' >> .xs/ledger/tasks/T01-late-close.md
"$xs" status T01 | grep -q '^T01: doing' || fail "a task landed under - is not doing before its close"
(cd .xs/worktrees/lbc1 && "$xs" close T01 >/dev/null) || fail "xs close refused a task landed before its close"
"$xs" status T01 | grep -q '^T01: done' || fail "a task closed after its branch landed stays closed"
# land under -, then the task keeps working: its new commit never reached main, so the close is not done
"$xs" file "Keeps going" >/dev/null && "$xs" start T02 --branch lbc2 >/dev/null || fail "lbc: xs start T02 failed"
echo z > .xs/worktrees/lbc2/c.txt && git -C .xs/worktrees/lbc2 add c.txt && GIT_COMMITTER_DATE="2026-11-21T00:00:00Z" git -C .xs/worktrees/lbc2 commit -q -m "step 1"
echo "2026-11-22T00:00:00Z project/lbc - landed on=main commit=abc1234 branch=lbc2 by=land" >> .xs/ledger/EVENTS.log
git -C .xs/ledger commit -q -m "land under -" -- EVENTS.log
echo w > .xs/worktrees/lbc2/d.txt && git -C .xs/worktrees/lbc2 add d.txt && GIT_COMMITTER_DATE="2026-11-23T00:00:00Z" git -C .xs/worktrees/lbc2 commit -q -m "step 2"
printf '\n## Done\n\n- Proof: by hand.\n' >> .xs/ledger/tasks/T02-keeps-going.md
(cd .xs/worktrees/lbc2 && "$xs" close T02 --yes >/dev/null) || fail "xs close refused T02"
"$xs" status T02 | grep -q '^T02: landing' || fail "a task with commits after the - landing was marked done"
# a task left doing after a - landing with nothing since waits for the owner in overview
"$xs" file "Never closed" >/dev/null && "$xs" start T03 --branch lbc3 >/dev/null || fail "lbc: xs start T03 failed"
echo "2026-11-22T00:00:00Z project/lbc - landed on=main commit=abc1234 branch=lbc3 by=land" >> .xs/ledger/EVENTS.log
git -C .xs/ledger commit -q -m "land under -" -- EVENTS.log
git worktree remove .xs/worktrees/lbc3 && git branch -q -D lbc3
"$xs" overview --json | python3 -c 'import json,sys; o=json.load(sys.stdin); assert o["owner"]["unclosed"] == ["T03"], o["owner"]' \
  || fail "xs overview did not flag a task on main never closed"
"$xs" overview | grep -q 'T03 *landed, branch gone, still in progress' || fail "xs overview did not print the task on main never closed"
# one whose branch still exists landed a step (land --keep) and goes on: not flagged
"$xs" file "A step" >/dev/null && "$xs" start T04 --branch lbc4 >/dev/null || fail "lbc: xs start T04 failed"
echo "2026-11-22T00:00:00Z project/lbc - landed on=main commit=abc1234 branch=lbc4 by=land" >> .xs/ledger/EVENTS.log
git -C .xs/ledger commit -q -m "land under -" -- EVENTS.log
"$xs" overview --json | python3 -c 'import json,sys; o=json.load(sys.stdin); assert o["owner"]["unclosed"] == ["T03"], o["owner"]' \
  || fail "xs overview flagged a task whose branch goes on"

# land closes every task of its branch before it queues: close and deliver are one step; land --keep delivers a step
repo lcl
echo seed > a.txt && git add a.txt && git commit -q -m seed
"$xs" file "Ready" >/dev/null && "$xs" start T01 --branch lc1 >/dev/null && "$xs" file "Midway" >/dev/null || fail "lcl: setup"
"$xs" start T02 --branch lc1 >/dev/null || fail "lcl: a second task on the same branch did not start"
printf '\n## Done\n\n- Proof: `true`.\n' >> .xs/ledger/tasks/T01-ready.md
echo y > .xs/worktrees/lc1/b.txt && git -C .xs/worktrees/lc1 add b.txt && git -C .xs/worktrees/lc1 commit -q -m "T01 work"
# xs close alone on a branch with work not on main: refused without a terminal, closed with --yes
out=$(cd .xs/worktrees/lc1 && "$xs" close T01 2>&1 </dev/null) && fail "xs close closed a task with work not on main without asking"
grep -q 'not on main' <<<"$out" && grep -q -- '--yes' <<<"$out" || fail "xs close refused for another reason: $out"
"$xs" status T01 | grep -q '^T01: doing' || fail "a refused xs close changed the task"
# T02, on the same branch, has no Done section: land refuses, land --keep delivers a step and closes nothing
out=$(cd .xs/worktrees/lc1 && CHECK=true "$here/scripts/land" --dry-run 2>&1) && fail "land queued a branch with a task without its Done section"
grep -q 'T02 on lc1 has no Done section' <<<"$out" && grep -q 'land --keep' <<<"$out" || fail "land refused for another reason: $out"
out=$(cd .xs/worktrees/lc1 && CHECK=true "$here/scripts/land" --keep 2>&1) || fail "land --keep failed: $out"
"$xs" status T01 | grep -q '^T01: doing' && "$xs" status T02 | grep -q '^T02: doing' || fail "land --keep closed a task"
[ -d .xs/worktrees/lc1 ] && [ "$(git rev-parse lc1)" = "$(git rev-parse main)" ] || fail "land --keep did not keep lc1 at what landed"
# the step names the tasks it carries, still in progress, and train and overview show them in place of "no task"
grep -qE ' - landed on=main commit=[^ ]+ branch=lc1 step=T01,T02 by=land$' $L || fail "a step landed without its tasks: $(tail -3 $L)"
"$xs" train | grep -qE 'landed +T01, T02 \(step\) +lc1' || fail "xs train did not name the tasks of a step: $("$xs" train)"
"$xs" overview | grep -qE 'landed +T01, T02 \(step\) +lc1' || fail "xs overview did not name the tasks of a step"
"$xs" train --json | python3 -c 'import json,sys; r=json.load(sys.stdin)["recent"][0]; assert (r["task"], r["step"]) == ("T01, T02", True), r' || fail "xs train --json did not mark the step"
echo r > .xs/worktrees/lc1/r.txt && git -C .xs/worktrees/lc1 add r.txt && git -C .xs/worktrees/lc1 commit -q -m "red step"
(cd .xs/worktrees/lc1 && CHECK=false CHECK_GATE=false "$here/scripts/land" --keep >/dev/null 2>&1) && fail "a red step landed"
grep -qE ' - land.ejected branch=lc1 reason=red step=T01,T02 by=land$' $L || fail "a red step was ejected without its tasks: $(tail -3 $L)"
git -C .xs/worktrees/lc1 reset -q --hard main
"$xs" overview --json | python3 -c 'import json,sys; assert json.load(sys.stdin)["owner"]["unclosed"] == []' || fail "overview flagged a step landed with --keep"
printf '\n## Done\n\n- Proof: `true`.\n' >> .xs/ledger/tasks/T02-midway.md
echo v > .xs/worktrees/lc1/e.txt && git -C .xs/worktrees/lc1 add e.txt && git -C .xs/worktrees/lc1 commit -q -m "T02 work"
out=$(cd .xs/worktrees/lc1 && CHECK=true "$here/scripts/land" --dry-run 2>&1) || fail "land --dry-run refused: $out"
grep -q 'would close T01 T02 and queue lc1' <<<"$out" || fail "land --dry-run did not say which tasks it closes: $out"
"$xs" status T01 | grep -q '^T01: doing' || fail "land --dry-run closed a task"
out=$(cd .xs/worktrees/lc1 && CHECK=true "$here/scripts/land" 2>&1) || fail "land failed: $out"
"$xs" status T01 | grep -q '^T01: done' || fail "land did not close and land T01: $(tail -4 .xs/ledger/EVENTS.log)"
"$xs" status T02 | grep -q '^T02: done' || fail "land did not close and land T02"
grep -qE ' T01 task.closed status=landing .*' $L && grep -qE ' T01 landed status=done .*branch=lc1' $L || fail "land did not close T01 before the integrator landed it"
[ "$(grep -cE ' - landed .*branch=lc1' $L)" = 1 ] || fail "the closing land of lc1 went under - though land closed its tasks"
# T124 on jetfisco: step 1 landed under -, its branch gone; step 2 on a new branch, started by hand. land
# refuses a branch no task names and says which task lost its branch; xs start moves the task there; land closes it
"$xs" file "Two steps" >/dev/null && "$xs" start T03 --branch st1 >/dev/null || fail "steps: xs start failed"
echo s1 > .xs/worktrees/st1/s1.txt && git -C .xs/worktrees/st1 add s1.txt && git -C .xs/worktrees/st1 commit -q -m "step 1"
(cd .xs/worktrees/st1 && CHECK=true "$here/scripts/land" --keep >/dev/null) || fail "steps: step 1 did not land"
git worktree remove .xs/worktrees/st1 && git branch -q -D st1
git worktree add -q .xs/worktrees/st2 -b st2 main && echo s2 > .xs/worktrees/st2/s2.txt && git -C .xs/worktrees/st2 add s2.txt && git -C .xs/worktrees/st2 commit -q -m "step 2"
printf '\n## Done\n\n- Proof: `true`.\n' >> .xs/ledger/tasks/T03-two-steps.md
out=$(cd .xs/worktrees/st2 && CHECK=true "$here/scripts/land" 2>&1) && fail "land queued a branch no task names"
grep -q 'no task in progress on st2' <<<"$out" && grep -q 'their branch gone: T03' <<<"$out" || fail "land refused st2 for another reason: $out"
"$xs" start T03 --branch st2 >/dev/null || fail "xs start did not move T03, whose branch landed and is gone"
"$xs" start T01 --branch st2 >/dev/null 2>&1 && "$xs" status T01 | grep -q 'branch st2' && fail "xs start moved a done task"
(cd .xs/worktrees/st2 && CHECK=true "$here/scripts/land" >/dev/null) || fail "land refused st2 once T03 is on it"
"$xs" status T03 | grep -q '^T03: done' && grep -qE ' T03 landed status=done .*branch=st2' $L || fail "T03 did not land on st2"

# xs close of a task whose branch is all on main: done at once, and its clean worktree goes with the branch
repo xct
echo seed > a.txt && git add a.txt && git commit -q -m seed
"$xs" file "Nothing new" >/dev/null && "$xs" start T01 --branch xc1 >/dev/null || fail "xct: setup"
printf '\n## Done\n\n- Proof: by hand.\n' >> .xs/ledger/tasks/T01-nothing-new.md
out=$("$xs" close T01) || fail "xs close refused a task with nothing to land: $out"
"$xs" status T01 | grep -q '^T01: done' || fail "a task with nothing to land is not done at its close"
[ ! -d .xs/worktrees/xc1 ] && ! git rev-parse -q --verify refs/heads/xc1 >/dev/null || fail "xs close left the clean worktree of a done task: $out"
# one with uncommitted work stays, and so does the one the close runs in
"$xs" file "Dirty" >/dev/null && "$xs" start T02 --branch xc2 >/dev/null && echo z > .xs/worktrees/xc2/u.txt
printf '\n## Done\n\n- Proof: by hand.\n' >> .xs/ledger/tasks/T02-dirty.md
out=$("$xs" close T02) && grep -q 'kept .*xc2: it has uncommitted changes' <<<"$out" && [ -d .xs/worktrees/xc2 ] || fail "xs close removed a worktree with uncommitted work: $out"
"$xs" file "Here" >/dev/null && "$xs" start T03 --branch xc3 >/dev/null
printf '\n## Done\n\n- Proof: by hand.\n' >> .xs/ledger/tasks/T03-here.md
out=$(cd .xs/worktrees/xc3 && "$xs" close T03) && grep -q 'kept .*xc3: you are in it' <<<"$out" && [ -d .xs/worktrees/xc3 ] || fail "xs close removed the worktree it runs in: $out"

# xs migrate moves a tracker kept on main to the ledger, once, with migrated events where a file disagreed with its events
repo mig
mkdir -p project/tasks project/specs project/adr
printf -- '---\ntitle: a\ntype: task\nstatus: done\npriority: p2\nclosed: 2026-11-19\n---\n\n## Done\n\nok\n' > project/tasks/T01-a.md
printf -- '---\ntitle: b\ntype: task\nstatus: doing\nbranch: x\npriority: p1\n---\n' > project/tasks/T02-b.md
printf 'T05-T09 x\n' > project/tasks/RESERVED
mkdir project/tasks/archive && printf -- '---\ntitle: old\n---\n' > project/tasks/archive/T00-old.md
printf -- '---\ntitle: c\ntype: task\nstatus: in-progress\npriority: p2\n---\n' > project/tasks/T03-c.md
printf '2026-11-18T10:00:00Z project/mig T01 task.filed status=todo by=test\n2026-11-19T10:00:00Z project/mig T01 task.closed status=done by=test\n' > project/EVENTS.log
printf -- '---\nowner: test\nstatus: ready\n---\n\n## Outcome\n\nx.\n\n## Log\n\n- 2026-11-19: approved by test: all\n- 2026-11-20: built in the run, approved by that direction.\n' > project/specs/S01-a.md
printf '# We do a\n\nAccepted on 2026-11-19 by test.\nBuilt: yes (T01)\n\n## Decision\n\nA.\n' > project/adr/0001-a.md
printf 'project/EVENTS.log merge=union\nx merge=binary\n' > .gitattributes
git add -A && git commit -q -m "the old layout"
"$xs" migrate >/dev/null || fail "xs migrate failed"
grep -q '^2026-11-19T10:00:00Z project/mig T01 task.closed status=done by=test$' $L || fail "xs migrate lost an event"
grep -q ' T02 task.migrated status=doing branch=x src=migrate$' $L || fail "xs migrate recorded no state for a task without events"
grep -q ' T01 task.migrated' $L && fail "xs migrate recorded a state the events already gave"
grep -q '^status:' .xs/ledger/tasks/T02-b.md && fail "xs migrate kept a status line"
[ -e .xs/ledger/tasks/RESERVED ] && fail "xs migrate kept RESERVED"
! grep -q 'by=that' $L && grep -q ' S01 spec.approved by=test src=migrate$' $L && grep -q ' S01 spec.migrated status=ready src=migrate$' $L || fail "xs migrate missed the spec's approval or status"
[ -f .xs/ledger/tasks/archive/T00-old.md ] || fail "xs migrate lost a folder of tasks"
grep -q ' T03 task.migrated status=todo was=in-progress src=migrate$' $L || fail "xs migrate erased a status outside the vocabulary"
grep -q 'approved by test: all' .xs/ledger/logs/S01.md && ! grep -q '^## Log\|^status:' project/specs/S01-a.md || fail "xs migrate did not move the spec's Log"
grep -q ' ADR-0001 adr.migrated status=accepted built=yes_(T01) src=migrate$' $L || fail "xs migrate missed the ADR's header"
! grep -q '^Accepted\|^Built' project/adr/0001-a.md && grep -q '^A\.$' project/adr/0001-a.md || fail "xs migrate did not strip the ADR's header, or touched its decision"
[ "$(git status --porcelain project/tasks project/EVENTS.log | grep -c '^D ')" = 6 ] || fail "xs migrate did not remove the old tracker from main"
[ "$(cat .gitattributes)" = 'x merge=binary' ] || fail "xs migrate did not clean .gitattributes"
"$xs" status S01 | grep -q '^S01: ready' && "$xs" status T02 | grep -q '^T02: doing, branch x' || fail "the migrated state is wrong"
"$xs" migrate >/dev/null 2>&1 && fail "xs migrate ran twice"
repo migs && mkdir -p project/specs && printf -- '---\nowner: test\nstatus: draft\n---\n\n## Outcome\n\nx.\n' > project/specs/S01-a.md
git add -A && git commit -q -m specs && "$xs" migrate >/dev/null && ! grep -q '^status:' project/specs/S01-a.md || fail "xs migrate refused a repo with only specs"
# a ledger written before the rename says status=closed for a task waiting for its landing: it reads as landing
repo oldclosed && "$xs" file "Waits" >/dev/null && "$xs" start T01 --branch oc1 >/dev/null || fail "oldclosed: setup failed"
echo "2026-11-21T00:00:00Z project/oldclosed T01 task.closed status=closed by=forger" >> .xs/ledger/EVENTS.log
"$xs" status T01 | grep -q '^T01: landing' || fail "a ledger with status=closed does not read as landing"
# settings: xs.toml, or the lines of an older AGENTS.md; migrate moves them; a typo never passes as a default
repo cfg && printf -- '# Rules\n\n## Limits\n\n- WIP limit: 1\n- Spec approval: none\n- Decisions: forum (first the forum)\n- Merge train: local\n\n## Agents\n\n- Agent impl: `cat > brief.txt` (a task); `false` otherwise\n\n## Design tool\n\n- Design tool: impeccable (site only)\n- Design check: none yet\n' > AGENTS.md
git add AGENTS.md && git commit -q -m rules
"$xs" config get work.wip_limit 2>&1 >/dev/null | grep -q 'xs config migrate' || fail "xs did not say once that the settings can move to xs.toml"
[ "$("$xs" config get work.wip_limit)" = 1 ] || fail "xs config did not read the WIP limit of an older AGENTS.md"
"$xs" config get work.wip_limit 2>&1 >/dev/null | grep -q . && fail "the migration note showed twice"
[ "$("$xs" config get agents.impl)" = 'cat > brief.txt' ] && [ "$("$xs" config get design.tool)" = impeccable ] || fail "xs config misread an agent or the design tool"
[ -z "$("$xs" config get design.check)" ] || fail "xs config read a placeholder as a value"
"$xs" config check | grep -q 'no xs.toml' || fail "xs config check did not say the settings come from AGENTS.md"
"$xs" config migrate --dry-run | grep -q '^wip_limit = 1$' && [ ! -e xs.toml ] || fail "xs config migrate --dry-run wrote, or did not show, the file"
"$xs" config migrate >/dev/null || fail "xs config migrate failed"
grep -q '^wip_limit = 1$' xs.toml && grep -q '^approval = "none"$' xs.toml && grep -q '^by = "forum"$' xs.toml && grep -q '^impl = "cat > brief.txt"$' xs.toml || fail "xs config migrate lost a setting: $(cat xs.toml)"
grep -qE '^- (WIP limit|Agent impl|Design tool):' AGENTS.md && fail "xs config migrate left the settings lines in AGENTS.md"
grep -q 'The values are in `xs.toml`' AGENTS.md && grep -q '^# Rules' AGENTS.md || fail "xs config migrate did not point AGENTS.md to xs.toml, or lost its prose"
"$xs" config migrate >/dev/null 2>&1 && fail "xs config migrate wrote over an existing xs.toml"
"$xs" config check | grep -q 'valid' || fail "xs config check refused the file migrate wrote"
python3 - "$here/scripts" xs.toml "$here/template/xs.toml" <<'PY' || fail "xs.toml does not read the same in tomllib"
import sys; sys.path.insert(0, sys.argv[1])
try:
    import tomllib
except ImportError:
    sys.exit(0)  # python before 3.11: nothing to compare with
import xsconfig
for f in sys.argv[2:]:
    t = open(f).read()
    assert xsconfig.parse_toml(t) == tomllib.loads(t), f
PY
git add xs.toml && git commit -q -m settings -- xs.toml AGENTS.md
echo '- WIP limit: 7' >> AGENTS.md
[ "$("$xs" config get work.wip_limit)" = 1 ] || fail "a line of AGENTS.md overrode xs.toml"
out=$("$xs" config check) && fail "xs config check did not fail on a settings line xs.toml makes ignored"
grep -q 'AGENTS.md: - WIP limit: 7  <- ignored' <<<"$out" || fail "xs config check did not name the ignored line: $out"
git checkout -q AGENTS.md
"$xs" file "One" >/dev/null && "$xs" file "Two" >/dev/null && "$xs" start T01 --branch c1 >/dev/null || fail "cfg: setup failed"
out=$("$xs" start T02 --branch c2 2>&1) && fail "xs start went past the WIP limit of xs.toml"
grep -q 'work.wip_limit, xs.toml' <<<"$out" || fail "the WIP refusal does not name its setting: $out"
[ "$(CHECK_GATE='make gate' "$xs" config get checks.gate)" = 'make gate' ] || fail "CHECK_GATE did not override checks.gate"
CHECK_GATE='make gate' "$xs" config | grep -q 'checks.gate .*make gate  (env CHECK_GATE)' || fail "xs config did not name the environment as the source"
"$xs" config --json | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["settings"]["work.wip_limit"]=={"value":1,"source":"xs.toml"}' || fail "xs config --json is wrong"
cp xs.toml "$t/cfg.bak"
sed 's/^wip_limit = 1$/wip_limt = 1/' "$t/cfg.bak" > xs.toml
out=$("$xs" next 2>&1) && fail "xs ran with an unknown key in xs.toml"
grep -q 'unknown key work.wip_limt; \[work\] has wip_limit' <<<"$out" || fail "the unknown key is not named: $out"
sed 's/^wip_limit = 1$/wip_limit = "1"/' "$t/cfg.bak" > xs.toml
out=$("$xs" config check 2>&1) && fail "an invalid xs.toml passed: took a string for an int"; grep -q 'work.wip_limit is an int' <<<"$out" || fail "xs config check took a string for an int: $out"
sed 's/^merge_train = "local"$/merge_train = "bitbucket"/' "$t/cfg.bak" > xs.toml
out=$("$xs" config check 2>&1) && fail "an invalid xs.toml passed: took a value outside its choices"; grep -q 'land.merge_train is one of local, github, gitlab' <<<"$out" || fail "xs config check took a value outside its choices: $out"
sed 's/^schema = 1$/schema = 2/' "$t/cfg.bak" > xs.toml
out=$("$xs" config check 2>&1) && fail "an invalid xs.toml passed: read a newer schema"; grep -q 'update xs' <<<"$out" || fail "xs config check read a newer schema: $out"
printf 'schema = 1\n[work]\nwip_limit = { a = 1 }\n' > xs.toml
out=$("$xs" config check 2>&1) && fail "an invalid xs.toml passed: the parser did not refuse what it does not read, with its line"; grep -q 'xs.toml:3: inline tables are not read' <<<"$out" || fail "the parser did not refuse what it does not read, with its line: $out"
cp "$t/cfg.bak" xs.toml
sed 's/^change = ""$/change = "false"/' "$t/cfg.bak" > xs.toml && git commit -q -m red -- xs.toml
printf '\n## Done\n\n- Proof: `true`.\n' >> "$t/cfg/.xs/ledger/tasks/T01-one.md"
cd .xs/worktrees/c1 && git merge -q --ff-only main && echo x > c.txt && git add c.txt && git commit -q -m c
out=$("$here/scripts/land" --dry-run 2>&1) && fail "land ignored checks.change of xs.toml"
grep -q 'CHECK_CHANGE is red' <<<"$out" || fail "land refused for another reason than checks.change: $out"
CHECK_CHANGE=true "$here/scripts/land" --dry-run >/dev/null 2>&1 || fail "CHECK_CHANGE did not override checks.change for land"
cd "$t/cfg"
# xs init in an older project: its settings go to xs.toml, never the template's defaults over them
repo cfginit && printf -- '- WIP limit: 4\n- Merge train: local\n' > AGENTS.md && git add AGENTS.md && git commit -q -m rules
"$xs" init >/dev/null && grep -q '^wip_limit = 4$' xs.toml || fail "xs init wrote the template's xs.toml over the settings of AGENTS.md"
repo cfgnew && "$xs" init >/dev/null && cmp -s xs.toml "$here/template/xs.toml" || fail "xs init in a new repo did not copy the template's xs.toml"
[ -z "$("$xs" config get work.wip_limit)" ] && "$xs" config check | grep -q valid || fail "the template's xs.toml does not read"

# xs plan: the size of the work is weighed before any code; a large step warns and never refuses
repo plan && "$xs" init >/dev/null 2>&1 && sed -e 's/^required = false$/required = true/' -e 's/^exclude = \[\]$/exclude = ["*.json"]\
step_lines = 400/' xs.toml > x && mv x xs.toml
git add -A && git commit -q -m adopt && "$xs" file "Planned" >/dev/null && "$xs" start T01 --branch p1 >/dev/null || fail "plan: setup failed"
task=$(ls .xs/ledger/tasks/T01-*.md)
gw() { python3 "$here/adapters/claude-code/guard" <<<"{\"tool_name\": \"Write\", \"tool_input\": {\"file_path\": \"$1\"}}"; }
gw "$t/plan/.xs/worktrees/p1/src/new/a.rs" | grep -q 'T01 has no plan' || fail "the guard let a write before the plan, with plan.required"
[ -z "$(gw "$task")" ] || fail "the guard denied writing the plan itself"
[ -z "$(gw "$t/plan/README.md")" ] || fail "the guard denied a write outside the task worktrees"
"$xs" plan T01 >/dev/null 2>&1 && fail "xs plan recorded a task with no Plan section"
printf '\n## Plan\n\n1. ~120 lines: the parser (src/p.rs)\n2. a step with no size\n' >> "$task"
out=$("$xs" plan t01 2>&1) && fail "xs plan took a step with no size"
grep -q 'a step of the plan reads' <<<"$out" || fail "xs plan did not say the form of a step: $out"
sed 's/^2\. a step with no size$/2. ~900 lines: the rest (src\/q.rs)/' "$task" > x && mv x "$task"
out=$("$xs" plan T01 2>&1) || fail "xs plan refused a large step: a warning, never a refusal: $out"
grep -q 'step 2 of T01 plans ~900 lines, over plan.step_lines 400' <<<"$out" || fail "xs plan did not warn of the large step: $out"
grep -q ' T01 task.planned steps=2 lines=1020 over=1 by=test$' $L || fail "xs plan wrote no task.planned event: $(grep T01 $L)"
[ -z "$(gw "$t/plan/.xs/worktrees/p1/src/new/a.rs")" ] || fail "the guard denied a write once the task had a plan"
(cd .xs/worktrees/p1 && printf 'a\nb\n' > p.rs && printf '{"big":1}\n' > d.json && git add p.rs d.json && git commit -q -m p) || fail "plan: commit failed"
"$xs" plan T01 --status | grep -q 'planned ~1020 lines in 2 step(s); p1 changes 2 lines without \*.json' || fail "xs plan --status miscounted: $("$xs" plan T01 --status)"
"$xs" file "Second" >/dev/null && "$xs" start T02 --branch p1 >/dev/null || fail "plan: second task failed"
gw "$t/plan/.xs/worktrees/p1/b.rs" | grep -q 'T02 has no plan' || fail "the guard let a write for a second task of the branch with no plan"
sed 's/^required = true$/required = false/' xs.toml > x && mv x xs.toml && git commit -q -m off -- xs.toml
[ -z "$(gw "$t/plan/.xs/worktrees/p1/b.rs")" ] || fail "the guard required a plan with plan.required false"

# xs detach: a task off its branch, back to todo, so land of the branch closes the other tasks on it
repo det && "$xs" file "Stays" >/dev/null && "$xs" file "Leaves" >/dev/null || fail "detach: setup failed"
"$xs" start T01 --branch dt1 >/dev/null && "$xs" start T02 --branch dt1 >/dev/null || fail "detach: xs start failed"
"$xs" detach T03 >/dev/null 2>&1 && fail "xs detach detached a task that does not exist"
"$xs" detach T02 >/dev/null || fail "xs detach refused a task in progress"
"$xs" status T02 | grep -q '^T02: todo$' || fail "a detached task is not todo with no branch: $("$xs" status T02)"
"$xs" status T01 | grep -q '^T01: doing, branch dt1' || fail "xs detach touched the other task of the branch"
"$xs" detach T02 >/dev/null 2>&1 && fail "xs detach detached a todo task"
echo "test.sh: ok"
