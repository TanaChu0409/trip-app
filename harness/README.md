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

The existing Supabase and Pages deployment workflows are unchanged.

## Browser scenario

Install Flutter from [`.fvmrc`](../.fvmrc), Node.js 22, Python 3.11+, Docker
and Supabase CLI 2.119.0. Then run:

```sh
(cd harness/web && npm ci && npx playwright install chromium)
bash harness/verify.sh web
```

On Linux, use `npx playwright install --with-deps chromium` if browser system
libraries are missing. The harness starts an isolated local Supabase Auth/API
stack and local web server, creates a disposable account, and drives Chromium
through the normal trip UI. It verifies the move in both the UI and the server
response after a full page reload. The account signs in through local Supabase
Auth using the harness-only Dart entry point, not production Google OAuth.
No production credentials or deployment are involved. PRs that touch the app,
Supabase or harness run the same command.
