---
name: git-worktrees
description: Use when creating or removing git worktrees.
---

# Git worktrees

Use Worktrunk (`wt`) for worktrees: on top of `git worktree`, it runs each repo's setup, such as copying env files and installing dependencies. Flags: `wt <command> --help`.

- Create with `wt new <branch> --no-cd --format=json`. It branches from the fetched default branch; to branch from the current one, use `wt switch --create <branch> --base=@` with the same flags.
- For a branch that already exists, run `git fetch origin <branch>`, then `wt switch <branch> --no-cd --format=json`. For a PR, use `wt switch pr:<number>` with the same flags.
- Work in the returned `path`. If `action` is `created` but the output has no `Running pre-start` line, no setup ran: install the dependencies yourself.
- A non-zero exit can leave the worktree behind without its setup; report the returned `path` and the hook's error.
- If `wt` says the repo's hooks need approval, ask the user to review them and run `wt config approvals add`. Its error suggests `--yes`, which skips that review.
- Remove with `wt remove <branch> --delete-branch` when asked. It deletes the branch only if it is merged; if it keeps the branch, say so. Use `--force` or `-D` only on request.
