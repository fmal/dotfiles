---
description: Process and address PR review comments from the current pull request
allowed-tools: Bash(gh:*), Bash(git:*), Read, Edit, Write, Grep, Glob
disable-model-invocation: true
---

# PR Review Processor

Process and address PR review comments from the current pull request.

## Context

- Repository: !`gh repo view --json nameWithOwner -q .nameWithOwner`
- PR Number: !`gh pr view --json number -q .number 2>/dev/null || echo "No PR found"`

## Steps

1. **ABORT if PR Number above shows "No PR found"** - Tell user to checkout a PR branch first.

2. Fetch all comments:

Get PR-level and review comments:

```bash
gh pr view --comments
```

Then get inline review comments with file context:

```bash
gh api repos/$REPO/pulls/$PR_NUMBER/comments --paginate | jq '[.[] | select(.position | type == "number") | {user: .user.login, user_type: .user.type, path, side, start_side, line, start_line, original_line, original_start_line, position, original_position, diff_hunk, body}]'
```

3. After reading all comments, I will:

- Analyze each comment to understand what needs to be done
- Identify specific lines/sections that need modification based on line numbers, diff hunks, and file paths
- Group related comments by file or topic
- Identify which comments are:
  - ✅ Actionable code changes
  - ❓ Questions that need answers
  - 💬 Suggestions to consider
  - ⛔ Issues that need to be fixed
- Ask you for clarification on any ambiguous feedback

4. List all changes needed and ask for your approval before proceeding

5. Once approved, I'll work through each task:

- Locate and read the relevant code
- Make the necessary changes
- Create focused commits for logical groups of changes (not necessarily one commit per task)

6. After all changes are complete:

- Run the project's tests; ask for the command only if the project doesn't show it
- Show a summary of all changes made
- Ask for approval before pushing

7. Finally:

- Push the changes to the PR branch
- Generate a summary comment for the PR that lists:
  - Each review comment addressed with brief explanation
  - Any questions that need discussion
- Show you the summary and, once you approve it, post it using:

```bash
gh pr comment --body-file - <<'MD'
<summary text>
MD
```

- Ask if you want to request re-review:

```bash
gh pr edit --add-reviewer <login>
```
