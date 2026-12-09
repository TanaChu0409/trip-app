# Welcome and invitation flow

- The signed-out home describes planning and collaboration. The sample is
  fictional, read-only, and loads no account, invite, or trip data.
- A syntactically valid invitation shows a generic sign-in prompt before
  authentication. The pending token is saved before leaving for Google and
  resumed on return; it is not displayed, nor used to preview private trip
  details until the invitee is authenticated. Joining still requires a separate
  confirmation so a password or sign-in alone never joins a trip.
- After sign-in, the preview shows the currently effective read-only or edit
  permissions. A malformed URL is handled locally. Unusable or revoked links
  use the existing generic server response and explain how to request a new
  link; archived trips also cannot be joined. No server schema, token lifetime,
  or access policy was changed.
- Run `bash harness/verify.sh quick` for widget and controller tests, and
  `bash harness/verify.sh web` for the normal entry, a signed-out invite and an
  already-signed-in invite, including a revoked link. The browser tests use the
  actual welcome screen, router and isolated Supabase Auth, with local fixture
  credentials in place of the external Google account prompt.
