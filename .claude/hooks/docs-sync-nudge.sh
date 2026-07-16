#!/usr/bin/env bash
# docs-sync nudge — PostToolUse hook (Bash matcher), committed to the repo so
# every teammate's Claude Code session gets it. After a `git commit` whose
# commit touches high-drift code paths (terraform/, ansible/, packer/,
# alert-agent/, bitbucket-pipelines.yml) WITHOUT touching any mapped doc, inject
# a reminder to run the docs-sync skill. Advisory only — never blocks anything.
set -u
payload=$(cat)

field() { printf '%s' "$payload" | python3 -c "import json,sys
d=json.load(sys.stdin)
for k in '$1'.split('.'): d=d.get(k,{}) if isinstance(d,dict) else {}
print(d if isinstance(d,str) else '')" 2>/dev/null; }

cmd=$(field tool_input.command)
case "$cmd" in *"git commit"*) ;; *) exit 0 ;; esac

dir=$(field cwd)
if [ -n "$dir" ]; then cd "$dir" 2>/dev/null || exit 0; fi
git rev-parse --git-dir >/dev/null 2>&1 || exit 0

changed=$(git diff-tree --no-commit-id --name-only -r HEAD 2>/dev/null) || exit 0
printf '%s\n' "$changed" | grep -qE '^(terraform/|ansible/|packer/|alert-agent/|bitbucket-pipelines\.yml$)' || exit 0
printf '%s\n' "$changed" | grep -qE '^(docs/|CLAUDE\.md$|CONTEXT\.md$|README\.md$)' && exit 0

python3 - <<'PY'
import json
print(json.dumps({"hookSpecificOutput": {
    "hookEventName": "PostToolUse",
    "additionalContext": (
        "docs-sync: this commit touches terraform/ansible/packer/pipeline "
        "paths without touching any documentation. Those paths are mapped to "
        "doc sections in .claude/skills/docs-sync/SKILL.md — run the docs-sync "
        "skill (verify the mapped sections claim-by-claim) before pushing, or "
        "state explicitly that no documented claim is affected.")}}))
PY
exit 0
