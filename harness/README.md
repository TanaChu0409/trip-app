# Trip App verification harness

Run from the repository root (Bash or Git Bash).

## Flutter

Install the Flutter version in [`.fvmrc`](../.fvmrc), then run:

```sh
bash harness/verify.sh quick
```

This restores the checked-in lockfile, analyzes the app, and runs the existing unit and widget tests. The Flutter PR workflow runs this command against the proposed merge result. It needs no Supabase credentials, browser, or deployment.

## Database

Install Python 3.11+, a local Docker Engine or Docker Desktop, and Supabase CLI 2.119.0 (the same version as the existing database workflow).

```sh
bash harness/verify.sh db
```

The command starts a disposable Postgres-only Supabase environment, replays migrations without seed data, runs pgTAP and lint, and removes its own Docker resources. Each invocation gets a separate project ID, volume, bridge network and loopback database port. It does not use an existing dev stack, read production credentials, or deploy anything. Run it concurrently from separate worktrees if needed. To exercise isolation yourself (requires Git and Docker), run `python3 harness/check_db_isolation.py` from a committed checkout.

The existing Supabase and Pages workflows are unchanged. End-to-end browser tests and coverage thresholds are not part of this step.
