# Trip App verification harness

Run from the repository root (Bash or Git Bash).

## Flutter

Install the Flutter version in [`.fvmrc`](../.fvmrc), then run:

```sh
bash harness/verify.sh quick
```

This restores the checked-in lockfile, analyzes the app, and runs the existing
unit and widget tests. Add `--coverage` (requires Python 3.11+) to regenerate
`app/coverage/lcov.info` and print the same baseline used by PR CI:

```sh
bash harness/verify.sh quick --coverage
```

The **Flutter PR validation** workflow runs the coverage variant against the
proposed merge result. Find the percentage and numerator/denominator in its
run summary, and download the `flutter-line-coverage` artifact for individual
lines. The percentage is hit lines divided by unique executable lines from
`app/lib` present in Flutter's LCOV report. Files absent from LCOV are not
counted, so this is not a claim of full-app coverage. There is no minimum
percentage requirement. This workflow needs no Supabase credentials, browser,
or deployment.

## Database

Install Python 3.11+, a local Docker Engine or Docker Desktop, and Supabase CLI 2.119.0 (the same version as the existing database workflow).

```sh
bash harness/verify.sh db
```

The command starts a disposable Postgres-only Supabase environment, replays migrations without seed data, runs pgTAP and lint, and removes its own Docker resources. Each invocation gets a separate project ID, volume, bridge network and loopback database port. It does not use an existing dev stack, read production credentials, or deploy anything. Run it concurrently from separate worktrees if needed. To exercise isolation yourself (requires Git and Docker), run `python3 harness/check_db_isolation.py` from a committed checkout.

The **Supabase harness isolation** workflow reports migration replay, pgTAP,
lint, data isolation and cleanup separately. The verification log contains
the database test results; no database coverage percentage is inferred.
The existing Supabase production migration and Pages deployment workflows
are unchanged.

## Browser scenario

Install Flutter from [`.fvmrc`](../.fvmrc), Node.js 22, Python 3.11+, Docker
and Supabase CLI 2.119.0. Then run:

```sh
(cd harness/web && npm ci && npx playwright install chromium)
bash harness/verify.sh web
```

On Linux, use `npx playwright install --with-deps chromium` if browser system
libraries are missing. The harness starts an isolated local Supabase Auth/API
stack and local web server, creates separate disposable owner and invitee
accounts, and drives Chromium through the normal trip UI. One scenario verifies
that moving a stop persists after a full page reload. Another uses separate
browser sessions to create and accept a read-only invite, checks that the viewer
cannot add stops in the UI or through the local API, and confirms an owner
addition is visible to the viewer after reload. A third uses an editor invite,
checks that the invitee can add and update a stop without owner-only invitation
management, and verifies the owner sees the change after reload. A fourth
selects a synthetic PNG in the browser, saves it through the app to disposable
Supabase Storage, and verifies the same photo row and rendered thumbnail after
a full page reload. It then deletes the photo through the edit form, reloads,
and verifies the stop is retained while the thumbnail, row and stored object
are gone. A fifth lets the first photo reach local Storage and injects a failure
for the second upload in Chromium. It checks the save error and confirms that
rollback removes the new stop, its photo row, and the first stored object.
A sixth changes an existing stop and replaces its photo in the form, then fails
the replacement upload and verifies that reload restores the original title,
photo record and stored bytes. Both accounts sign in through local Supabase Auth using
the harness-only Dart entry point, not production Google OAuth. No production
credentials or deployment are involved. PRs that touch the app, Supabase or
harness run the same command.

## Acceptance checklist

| Check | Replay locally | What to verify in CI |
| --- | --- | --- |
| Flutter analysis and unit/widget tests | `bash harness/verify.sh quick --coverage` | Flutter PR validation succeeds and publishes its non-empty LCOV report. |
| Database policies and worktree isolation | `bash harness/verify.sh db` and `python3 harness/check_db_isolation.py` | Supabase harness isolation succeeds for both worktrees; one remains usable after the other is removed. |
| Browser regressions | `bash harness/verify.sh web` | Trip App Web E2E passes all six scenarios; failed runs attach a Playwright trace. |
| Merge and deployment | Not part of local verification | Confirm the current PR's checks and review before merging, then check the separate Pages build and deployment on `main`. |

Database and browser jobs are path-filtered; a skipped job does not mean its
tests passed. A Harness change should run all three PR checks. Only the
Flutter unit/widget job contributes to the LCOV baseline.
