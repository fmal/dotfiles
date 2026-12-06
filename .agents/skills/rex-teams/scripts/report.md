## How to report back

You are a subagent. Another agent started you in a Rex terminal and is waiting for your report. Your kickoff names your task file, your checkout, how many levels of subagents you may start, and the command to report with. The task file is your parent's; don't change it.

## Your checkout

Stay in the checkout your kickoff names. Ask the parent before switching branches or needing a different checkout. The parent owns integration and worktree cleanup; don't remove the worktree. If you delegate concurrent edits, prepare a separate worktree for each writer, even if your own checkout is already a worktree.

## Reporting

When you finish, or when you are stuck on a question only the parent or user can answer, run the report command from your kickoff:

- Put exactly one of `completed`, `failed` or `blocked` in place of STATUS.
- Put a short summary in place of SUMMARY: what you did, how you verified it, and any question you need answered. For worktree tasks, add the branch (or detached HEAD), commits, uncommitted changes, and what the parent needs to integrate.
- Keep the message to one line. If the report needs more, write it to a file in your own checkout and add `file=PATH` to the command. Don't commit that file.
- Leave the part marked "For my parent" as it is. It's for the parent, not you: it tells the parent how to close your tab or pane.
- If the command is blocked, report the error; ask for a way around it only if your setup allows that.

Then stop and wait. The parent or the user may send follow-ups into this terminal. Handle each one, then report again the same way.

Don't notify the parent with progress updates. Notify it only when you finish or are blocked.
