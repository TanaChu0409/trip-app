# Trip App repository guidance

- Flutter source and unit/widget tests live in `app/`. Supabase migrations and pgTAP tests live in `supabase/`.
- Work on a branch and open a PR against `main`; do not push directly to `main` or change branch protections.
- Run `bash harness/verify.sh quick` before submitting Flutter changes. Run the database checks in [the harness guide](harness/README.md) for migration and database contract changes.
- Use test fixtures and disposable local Supabase data; never link or run harness checks against a hosted Supabase project. Do not pass production credentials to the harness.
- Report checks that actually ran, and flag any skipped checks or known failures.
