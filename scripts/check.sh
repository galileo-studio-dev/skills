#!/usr/bin/env bash
# Static checks for the catalog: no network, no model calls. Runs locally and
# in CI (.github/workflows/check.yml). Exit 1 on any failure.
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd); cd "$root"; fail=0
ok() { echo "  ok   $1"; }; bad() { echo "  FAIL $1"; fail=1; }

echo "== skills"
for f in skills/*/*/SKILL.md plugins/*/skills/*/SKILL.md; do
  d=$(basename "$(dirname "$f")")
  [ "$(head -1 "$f")" = "---" ] || bad "$f: no frontmatter"
  n=$(awk 'NR>1 && /^name:/{print $2; exit}' "$f"); [ "$n" = "$d" ] || bad "$f: name '$n' does not match directory '$d'"
  grep -q '^description:' "$f" || bad "$f: no description"
  [ "$(grep -c '^## Credits' "$f")" -eq 1 ] || bad "$f: expected exactly one '## Credits' section"
  grep -q '@skills/' "$f" && bad "$f: force-loading @skills/ link"
done
moji=$(LC_ALL=C grep -rlP '\xC3\x83\xC2|\xC3\xA2\xE2\x82\xAC' plugins/ docs/ 2>/dev/null)
[ -z "$moji" ] || { bad "double-encoded UTF-8 (mojibake) in:"; echo "$moji" | sed 's/^/       /'; }
ok "$(ls skills/*/*/SKILL.md plugins/*/skills/*/SKILL.md | wc -l | tr -d ' ') skills: frontmatter, name, description, credits"
PY=""; for c in python3 py; do command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys; sys.exit(sys.version_info[0] != 3)' >/dev/null 2>&1 && { PY=$c; break; }; done
if [ -z "$PY" ]; then bad "frontmatter: no Python 3 (python3 or py) to parse it"
elif fm=$("$PY" scripts/frontmatter.py plugins/*/skills/*/SKILL.md plugins/*/agents/*.md plugins/*/commands/*.md 2>&1); then
  ok "plugin skills, agents and commands: frontmatter parses as YAML"
else bad "frontmatter does not parse as YAML:"; echo "$fm" | sed 's/^/       /'; fi

echo "== README"
dirs=$({ ls -d skills/*/*/; ls -d plugins/*/skills/*/; } | xargs -n1 basename | sort)
tables=$(sed -n '/^## Skills/,/^## Installation/p' README.md | grep -oE '^\| `[a-z0-9-]+`' | tr -d '|` ' | sort)
map=$(sed -n '/^### Skill map/,/^### Approval/p' README.md | grep -oE '^\| [A-Za-z]+ \| `[a-z0-9-]+`' | grep -oE '`[a-z0-9-]+`' | tr -d '`' | sort)
[ "$dirs" = "$tables" ] && ok "category tables match directories" || { bad "category tables differ from directories"; diff <(echo "$dirs") <(echo "$tables") | sed 's/^/       /'; }
[ "$dirs" = "$map" ] && ok "skill map matches directories" || { bad "skill map differs from directories"; diff <(echo "$dirs") <(echo "$map") | sed 's/^/       /'; }

echo "== plugins"
for f in .claude-plugin/marketplace.json plugins/*/.claude-plugin/plugin.json plugins/*/hooks/hooks.json; do
  jq -e . "$f" >/dev/null 2>&1 && ok "$f is valid JSON" || bad "$f: invalid JSON"
done
for src in $(jq -r '.plugins[].source' .claude-plugin/marketplace.json); do
  [ -f "$src/.claude-plugin/plugin.json" ] && ok "marketplace source $src exists" || bad "marketplace source $src has no plugin.json"
done
for h in plugins/*/hooks/*.sh; do [ -x "$h" ] && ok "$h is executable" || bad "$h is not executable"; done

echo "== delivery agents"
body() { awk 'f{print} /^---$/{c++; if(c==2) f=1}' "$1"; }
[ "$(body plugins/delivery/agents/worker.md)" = "$(body plugins/delivery/agents/worker-high.md)" ] && ok "worker and worker-high share one body" || bad "worker-high body drifted from worker"
for a in plugins/delivery/agents/*.md; do grep -q '^effort: ' "$a" && ok "$(basename "$a") pins effort" || bad "$(basename "$a"): no effort pinned"; done
grep -q '^effort: ' plugins/delivery/skills/delivering-changes/SKILL.md && ok "delivering-changes pins effort" || bad "delivering-changes: no effort pinned"

echo "== delivery hooks"
H=plugins/delivery/hooks; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
evals/fixtures/session-expiry/make.sh "$tmp/green" >/dev/null
cp -R "$tmp/green" "$tmp/red"; printf '\n    def test_red(self):\n        self.assertTrue(False)\n' >> "$tmp/red/tests/test_session.py"
export DELIVERY_VERIFY_TTL=0   # each assertion below runs the command itself
decision() { printf '%s' "$2" | "$H/$1" | jq -r '.hookSpecificOutput.permissionDecision // "silent"' 2>/dev/null; }
verify() { printf '%s' "$1" | "$H/verify.sh" >/dev/null 2>&1; echo $?; }
# hook inputs built with jq: nested escaped quotes inside $(...) get re-split by bash
# mk <event> <agent_type> <tool> <subagent_type> <cwd> [handoff] [brief]: a PostToolUse
# carries the handoff as the Agent result's text content, a SubagentStop as last_assistant_message.
mk() { jq -cn --arg e "$1" --arg a "$2" --arg t "$3" --arg s "$4" --arg c "$5" --arg h "${6-}" --arg p "${7-}" \
  '{hook_event_name:$e, agent_type:$a, tool_name:$t, tool_input:{subagent_type:$s, prompt:$p}, cwd:$c}
   + if $e == "PostToolUse" then {tool_response:{status:"completed", content:[{type:"text", text:$h}]}} else {last_assistant_message:$h} end'; }
handoff() { printf 'task: s1\nstatus: verified\nfiles_changed:\n'; for f in "$@"; do printf '  - %s\n' "$f"; done; printf 'tests:\n  - command: "true"\n'; }
ctx() { printf '%s' "$1" | "$H/verify.sh" 2>/dev/null | jq -r '.hookSpecificOutput.additionalContext // empty'; }
red_worker_stop=$(mk SubagentStop delivery:worker '' '' "$tmp/red")
green_worker_stop=$(mk SubagentStop delivery:worker '' '' "$tmp/green")
red_reviewer_stop=$(mk SubagentStop delivery:reviewer '' '' "$tmp/red")
red_worker_handoff=$(mk PostToolUse '' Agent delivery:worker "$tmp/red" "$(handoff tests/test_session.py)")
red_other_tool=$(mk PostToolUse '' Bash '' "$tmp/red")
green_worker_handoff=$(mk PostToolUse '' Agent delivery:worker "$tmp/green" "$(handoff auth/session.py)")
red_background_launch=$(mk PostToolUse '' Agent delivery:worker "$tmp/red" | jq -c '.tool_input.run_in_background = true | .tool_response = {isAsync:true, status:"async_launched", agentId:"a1", prompt:"status: verified"}')
missing_cmd_brief='Slice: s1
Verification command: `no-such-verify-cmd -q`'
# monorepo: two projects in one git repo, only svc-b is green
mono=$tmp/mono; mkdir -p "$mono/services/svc-a/scripts" "$mono/services/svc-b/scripts" "$mono/web" "$tmp/bin"; git -C "$mono" init -q
printf '#!/bin/sh\nexit 1\n' > "$mono/services/svc-a/scripts/verify"; printf '#!/bin/sh\nexit 0\n' > "$mono/services/svc-b/scripts/verify"
chmod +x "$mono"/services/*/scripts/verify; touch "$mono/services/svc-a/a.py" "$mono/services/svc-b/b.py"
git -C "$mono" add -A; git -C "$mono" -c user.email=c@x -c user.name=c commit -qm base
# runner detection: uv and bun projects, with stand-ins for the real tools on PATH
mkdir -p "$tmp/uvproj" "$tmp/bunproj"; touch "$tmp/uvproj/uv.lock" "$tmp/uvproj/pyproject.toml" "$tmp/bunproj/bun.lock"
echo '{"scripts":{"test":"bun test"}}' > "$tmp/bunproj/package.json"
for b in uv bun; do printf '#!/bin/sh\necho "%s $*" >> "%s/ran"\n' "$b" "$tmp" > "$tmp/bin/$b"; chmod +x "$tmp/bin/$b"; done
ran() { rm -f "$tmp/ran"; PATH="$tmp/bin:$PATH" verify "$(mk PostToolUse '' Agent delivery:worker "$1" "$(handoff "$2")")" >/dev/null; cat "$tmp/ran" 2>/dev/null; }
[ "$(decision gate.sh '{"tool_input":{"command":"git push -u origin x"}}')" = "ask" ] && ok "gate asks for git push" || bad "gate: git push should ask"
[ "$(decision gate.sh '{"tool_input":{"command":"cd infra && terraform apply tfplan"}}')" = "ask" ] && ok "gate asks for terraform apply" || bad "gate: terraform apply should ask"
[ -z "$(decision gate.sh '{"tool_input":{"command":"git diff --stat main..HEAD"}}')" ] && ok "gate silent for git diff" || bad "gate: git diff should be silent"
[ "$(decision gate.sh '{"tool_input":{"command":"gh issue create --label follow-up --title x"}}')" = "ask" ] && ok "gate asks for gh issue create" || bad "gate: gh issue create should ask"
[ -z "$(decision gate.sh '{"tool_input":{"command":"gh issue list --search \"followup-key: a:b:c\""}}')" ] && ok "gate silent for gh issue list" || bad "gate: gh issue list should be silent"
gate_in() { jq -cn --arg c "$1" '{tool_input:{command:$c}}'; }
asks()   { [ "$(decision gate.sh "$(gate_in "$1")")" = "ask" ] && ok "gate asks for: $1" || bad "gate: should ask for: $1"; }
silent() { [ -z "$(decision gate.sh "$(gate_in "$1")")" ] && ok "gate silent for: $1" || bad "gate: should be silent for: $1"; }
# the same command, written another way
asks 'git -C . push origin main'
asks 'git -C "/tmp/my repo" -c user.name="A B" --no-pager push'
asks 'X=1 git push'
asks 'GIT_SSH_COMMAND="ssh -i key" git push'
asks 'env X=1 git push'
asks "bash -c 'git push origin main'"
asks 'bash -lc "X=1 git push"'
asks '(git push)'
asks 'out=$(git push 2>&1)'
asks 'if true; then git push; fi'
asks 'timeout 60 git push'
asks 'xargs -n 1 git push origin --delete'
asks '/usr/bin/git push'
asks $'cd app\ngit push'
asks $'git \\\n  push'
asks $'echo a\\\\\ngit push'
asks $'# a comment does not continue \\\ngit push'
asks 'case $x in y) git push;; esac'
asks 'f() { git push; }; f'
asks 'cat <(git push 2>&1)'
asks '"git" pu""sh'
asks 'git p\ush'
asks 'git reset HEAD~1 --hard'
asks 'gh -R org/repo pr merge 5'
asks 'terraform -chdir=infra apply tfplan'
asks 'kubectl -n prod delete pod x'
asks 'npm --prefix web publish'
asks 'npx supabase db push'
# only mentioned, or a read
silent 'echo git push'
silent 'git commit -m "gate: ask for git push"'
silent 'git log --grep "git push"'
silent 'git stash push -m wip'
silent 'git -C app stash push'
silent 'gh -R org/repo pr view 5'
silent 'terraform -chdir=infra plan'
silent 'kubectl -n prod get pods'
silent 'npm run build'
# a gate that cannot read the command must not let it through
[ "$(decision gate.sh 'not json')" = "ask" ] && ok "gate asks when it cannot read the command" || bad "gate: unreadable input should ask"
mkdir "$tmp/nojq"; for b in bash cat grep sed; do ln -s "$(type -P $b)" "$tmp/nojq/$b"; done
nojq() { gate_in "$1" | PATH="$tmp/nojq" "$H/gate.sh" | jq -r '.hookSpecificOutput.permissionDecision'; }
[ "$(nojq 'git push')" = "ask" ] && [ -z "$(nojq 'git status')" ] && ok "gate works without jq" || bad "gate: without jq, git push should ask and git status should be silent"
rm "$tmp/nojq/sed"; [ "$(nojq 'git push')" = "ask" ] && ok "gate asks when a tool it needs is missing" || bad "gate: without sed, git push should ask"
jq -e '[.hooks.PreToolUse[].hooks[] | select(.command | contains("gate.sh")) | .onFailure] == ["block"]' "$H/hooks.json" >/dev/null && ok "a gate that fails to run blocks the command" || bad "gate: hooks.json should set onFailure to block"
[ "$(decision readonly.sh '{"agent_type":"delivery:reviewer","tool_input":{"command":"git commit -m x"}}')" = "deny" ] && ok "readonly denies the reviewer a commit" || bad "readonly: reviewer commit should be denied"
[ "$(decision readonly.sh '{"agent_type":"delivery:reviewer","tool_input":{"command":"sed -i s/a/b/ f.py"}}')" = "deny" ] && ok "readonly denies the reviewer sed -i" || bad "readonly: reviewer sed -i should be denied"
[ -z "$(decision readonly.sh '{"agent_type":"delivery:reviewer","tool_input":{"command":"git diff BASE..HEAD"}}')" ] && ok "readonly allows the reviewer git diff" || bad "readonly: reviewer git diff should pass"
[ -z "$(decision readonly.sh '{"agent_type":"delivery:worker","tool_input":{"command":"git commit -m x"}}')" ] && ok "readonly ignores the worker" || bad "readonly: worker should be ignored"
[ -z "$(decision readonly.sh '{"agent_type":"delivery:reviewer","tool_input":{"command":"rm -rf /tmp/gal-red && git archive HEAD | tar -x -C /tmp/gal-red"}}')" ] && ok "readonly allows rm -rf on a temp dir" || bad "readonly: rm -rf /tmp/... should pass"
[ "$(decision readonly.sh '{"agent_type":"delivery:reviewer","tool_input":{"command":"rm -rf ./build"}}')" = "deny" ] && ok "readonly denies rm -rf inside the tree" || bad "readonly: rm -rf ./build should be denied"
[ "$(verify "$red_worker_stop")" = "2" ] && ok "verify blocks a red worker" || bad "verify: red worker should exit 2"
[ "$(verify "$green_worker_stop")" = "0" ] && ok "verify allows a green worker" || bad "verify: green worker should exit 0"
[ "$(verify "$red_reviewer_stop")" = "0" ] && ok "verify ignores the reviewer" || bad "verify: reviewer should exit 0"
[ "$(verify "$red_worker_handoff")" = "2" ] && ok "verify flags a red handoff to the controller" || bad "verify: red handoff should exit 2"
[ "$(verify "$red_other_tool")" = "0" ] && ok "verify ignores other tools" || bad "verify: other tools should exit 0"
[ "$(ctx "$green_worker_handoff" | grep -c passed)" = "1" ] && ok "verify reports a green handoff to the controller" || bad "verify: green handoff should emit additionalContext"
[ "$(verify "$red_background_launch")" = "0" ] && [ -z "$(printf '%s' "$red_background_launch" | "$H/verify.sh" 2>&1)" ] && ok "verify skips a background launch (no handoff yet)" || bad "verify: background launch should pass silently"
[ "$(verify "$(mk PostToolUse '' Agent delivery:worker "$mono" "$(handoff services/svc-b/b.py)")")" = "0" ] && ok "verify runs only the changed project's command" || bad "verify: svc-b change should not run svc-a"
[ "$(verify "$(mk PostToolUse '' Agent delivery:worker "$mono" "$(handoff services/svc-a/a.py)")")" = "2" ] && ok "verify blocks a red changed project" || bad "verify: svc-a change should exit 2"
[ "$(verify "$(mk SubagentStop delivery:worker '' '' "$mono" "$(handoff services/svc-b/b.py services/svc-a/a.py)")")" = "2" ] && ok "verify runs every changed project" || bad "verify: a change in svc-a and svc-b should exit 2"
touch "$mono/web/app.tsx"
[ "$(verify "$(mk SubagentStop delivery:worker '' '' "$mono" "$(handoff web/app.tsx)")")" = "0" ] && ok "verify passes a project with no command" || bad "verify: web/ has no command and should exit 0"
touch "$mono/services/svc-a/new.py"
[ "$(verify "$(mk SubagentStop delivery:worker '' '' "$mono" "$(printf 'status: blocked\nfiles_changed:\n  - none\n')")")" = "2" ] && ok "verify gates git status changes the handoff does not list" || bad "verify: untracked svc-a file should exit 2"
rm "$mono/services/svc-a/new.py"
mkdir -p "$mono/services/svc-0/scripts"; printf '#!/bin/sh\ncat >/dev/null\n' > "$mono/services/svc-0/scripts/verify"; chmod +x "$mono/services/svc-0/scripts/verify"
[ "$(verify "$(mk SubagentStop delivery:worker '' '' "$mono" "$(handoff services/svc-0/scripts/verify services/svc-a/a.py)")")" = "2" ] && ok "verify runs every project even when one reads stdin" || bad "verify: a stdin-reading command must not swallow the next job"
[ "$(ran "$tmp/uvproj" pyproject.toml)" = "uv run pytest -q" ] && ok "verify uses uv run pytest in a uv project" || bad "verify: uv project ran '$(ran "$tmp/uvproj" pyproject.toml)'"
[ "$(ran "$tmp/bunproj" package.json)" = "bun run test" ] && ok "verify uses bun run test in a bun project" || bad "verify: bun project ran '$(ran "$tmp/bunproj" package.json)'"
missing_cmd=$(mk PostToolUse '' Agent delivery:worker "$tmp/red" "$(handoff auth/session.py)" "$missing_cmd_brief")
[ "$(verify "$missing_cmd")" = "0" ] && [ "$(ctx "$missing_cmd" | grep -c 'configuration error')" = "1" ] && ok "verify reports exit 127 as a configuration error, not red" || bad "verify: a missing command should exit 0 with a configuration error"
jq -cn --arg b "$missing_cmd_brief" '{type:"user", message:{role:"user", content:$b}}' > "$tmp/agent.jsonl"
[ "$(verify "$(mk SubagentStop delivery:worker '' '' "$tmp/red" | jq -c --arg t "$tmp/agent.jsonl" '. + {agent_transcript_path:$t}')")" = "0" ] && ok "verify runs the brief's declared command at the stop gate" || bad "verify: the stop gate should run the brief's command"

echo "== delivery gate memo"
unset DELIVERY_VERIFY_TTL       # default 120s
evals/fixtures/session-expiry/make.sh "$tmp/memo" >/dev/null
memo=$(mk SubagentStop delivery:worker '' '' "$tmp/memo"); memolog="$tmp/memo.log"
run_memo() { printf '%s' "$memo" | DELIVERY_LOG="$memolog" "$H/verify.sh" >/dev/null 2>&1; echo $?; }
hits() { c=$(grep -c 'cache=hit' "$memolog" 2>/dev/null); echo "${c:-0}"; }
[ "$(run_memo)" = "0" ] && [ "$(hits)" = "0" ] && ok "first gate run executes the command" || bad "memo: first run should execute and not report a hit"
[ "$(run_memo)" = "0" ] && [ "$(hits)" = "1" ] && ok "second gate run is a cache hit" || bad "memo: second run on an unchanged tree should hit the cache"
printf '\n# edit\n' >> "$tmp/memo/auth/session.py"
[ "$(run_memo)" = "0" ] && [ "$(hits)" = "1" ] && ok "an edit invalidates the cache" || bad "memo: a changed tree must re-run the command"
cp -R "$tmp/red" "$tmp/memo-red"; memo=$(mk SubagentStop delivery:worker '' '' "$tmp/memo-red")
[ "$(run_memo)" = "2" ] && [ "$(run_memo)" = "2" ] && [ "$(hits)" = "1" ] && ok "failures are never cached" || bad "memo: a red tree must re-run and stay red"
memo=$(mk SubagentStop delivery:worker '' '' "$tmp/memo")
[ "$(DELIVERY_VERIFY_TTL=0 run_memo)" = "0" ] && [ "$(hits)" = "1" ] && ok "DELIVERY_VERIFY_TTL=0 disables the cache" || bad "memo: TTL 0 should disable caching"

echo "== sau hooks"
evals/sau/hooks-test.sh > "$tmp/sau-hooks.out" 2>&1 && ok "sau hooks: $(grep -c '^  ok ' "$tmp/sau-hooks.out") synthetic cases pass" || { bad "sau hooks: evals/sau/hooks-test.sh failed"; grep '^  FAIL' "$tmp/sau-hooks.out" | sed 's/^/       /'; }

echo "== sau state"
evals/sau/state-test.sh > "$tmp/sau-state.out" 2>&1 && ok "sau state: $(grep -c '^  ok ' "$tmp/sau-state.out") cases pass" || { bad "sau state: evals/sau/state-test.sh failed"; grep '^  FAIL\|no Python' "$tmp/sau-state.out" | sed 's/^/       /'; }

echo; [ $fail -eq 0 ] && echo "check: PASS" || { echo "check: FAIL"; exit 1; }
