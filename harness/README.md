# Trip App verification harness

Run from the repository root (Bash or Git Bash).

## Flutter

Install the Flutter version in [`.fvmrc`](../.fvmrc), then run:

```sh
bash harness/verify.sh quick
```

This restores the checked-in lockfile, analyzes the app, and runs the existing unit and widget tests. The Flutter PR workflow runs this command against the proposed merge result. It needs no Supabase credentials, browser, or deployment.

## Database

Install Docker and Supabase CLI 2.119.0 to match the existing database workflow. Use a **disposable local** stack only: the reset erases its local database. Do not run in parallel from different worktrees: the current Supabase project ID and ports are shared. If a developer stack has data you need, do not run the reset on it.

```sh
supabase start -x inbucket
bash harness/verify.sh db --disposable-local
supabase stop --no-backup
```

The script only resets, tests, and lints the already-running local stack. Start and stop it yourself; run the stop command even if verification fails, and only stop a stack you started for this check. Supabase-related PRs still run the existing database workflow, with no changes to its triggers, checks, or deploy job.

## Not in this step

No new coverage threshold, worktree isolation, end-to-end browser tests, or changes to deployment or branch protection.
