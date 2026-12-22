#!/usr/bin/env bash
# delivery plugin — PreToolUse gate for Bash, active for every agent while the
# plugin is enabled. Commands that deploy, publish, change infrastructure or
# shared state, or destroy work need a person's answer (company guide §16.4).
# The hook answers "ask", so Claude Code prompts even in auto-accept modes.
# It avoids jq: where jq is missing, the command reads as empty and everything
# gets through. For the same reason it asks about anything it cannot check.
# It only reads the command's text, so a script that pushes gets past it; branch
# protection on the remote is the limit that holds.
set -u
ask() {
  local why="delivery gate: this command $1; it needs the person's explicit approval (guide §16.4)."
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$why"
  exit 0
}
input=$(cat)
json_command='"command"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)"'
[[ $input =~ $json_command ]] || ask "could not be checked"
# Undo the JSON escapes and print the command the three ways the shell may read
# it: as written, with continued lines joined, and without quotes or backslashes.
cmd=$(printf '%s\n' "${BASH_REMATCH[1]}" | sed -e 's/\\"/"/g;p' -e 's/\\\\\\n/ /g;p' -e "s/\\\\\\\\//g;s/[\"']//g") || ask "could not be checked"
cmd=$(printf '%b' "$cmd")

sp='[[:space:]]+'
word="([^[:space:];&|\"']|\"[^\"]*\"|'[^']*')+"
opts="(${sp}-${word}(${sp}${word})?)*"
path="([^[:space:];&|\"']*/)?"
# What can stand before a program and still run it: a shell keyword, an
# assignment, or a wrapper, package runner or shell with its options.
keyword="([({!]|(then|do|else|elif|if|while|until)[[:space:]])[[:space:]]*"
assignment="[A-Za-z_][A-Za-z0-9_]*=(${word})?${sp}"
wrapper="${path}(sudo|env|command|exec|eval|nohup|time|nice|timeout|xargs|(ba|z|da)?sh|npx|bunx|uvx|uv${sp}run|(npm|pnpm|yarn)${sp}(exec|dlx)|python3?${sp}-m)${opts}${sp}([0-9][^[:space:]]*${sp})?[\"']?"
before="(^|[;&|)]|[<>$][(])[[:space:]]*(${keyword}|${assignment}|${wrapper})*${path}"
gated="(git${opts}${sp}(push|reset${sp}([^;&|]*[[:space:]])?--hard|clean${sp}-[a-zA-Z]*f|branch${sp}-D)|gh${opts}${sp}(pr${sp}(create|merge|review)|issue${sp}(create|edit|close|reopen|comment|delete|transfer|lock|unlock|pin|unpin)|release)|terraform${opts}${sp}(apply|destroy|import|refresh|force-unlock|state${sp}(mv|rm|push))|kubectl${opts}${sp}(apply|delete|rollout)|docker${opts}${sp}push|(npm|pnpm|yarn)${opts}${sp}publish|twine${opts}${sp}upload|supabase${opts}${sp}db${sp}push)"

printf '%s' "$cmd" | grep -qE "${before}${gated}"
case $? in
  0) ask "deploys, publishes, changes shared state, or destroys work" ;;
  1) exit 0 ;;
  *) ask "could not be checked" ;;
esac
