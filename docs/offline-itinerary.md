# Offline itinerary on Trip App

While signed in and connected, open a trip, choose **旅程操作 → 下載供離線查看**,
then tap **下載** and wait for **已下載到此裝置**. Update the copy before
departure if the itinerary changes. **離線行程** on the home page opens the
read-only reader. When the device reports no connectivity and has a saved
local session, startup goes directly to the reader. Losing the connection while
editing does not replace the open form. Downloading again can repair missing
Web assets for the same release.

The copy contains dates, stop names and times, notes, and map/address text.
The timestamp is the last successful explicit download, shown in the device
time zone. The copy may be older than the cloud version. There are no offline
writes, external map downloads, images, or permissions-management features.
Copies stay in the same browser profile or app installation, are partitioned
by the locally signed-in account, and are cleared for that account when
explicitly signing out. Browser storage deletion or eviction removes offline
availability. The browser must support service workers and storage and use
HTTPS (or localhost). The web reader uses the bundled Noto Sans CJK TC font.

## Verification

- Use `bash harness/verify.sh quick` for Flutter analysis and projection,
  cross-account storage and read-only widget tests.
- Use `bash harness/verify.sh web` for a real browser and disposable Supabase
  test. The offline scenario creates a trip, downloads it, disables networking,
  closes the tab, opens a new one in the same browser profile, checks the
  contents, reconnects, and verifies that another account cannot see it.
- For a local release web build, use `--no-web-resources-cdn --pwa-strategy=none`
  and then `bash harness/prepare_offline_web.sh app/build/web`. This caches
  a content-versioned allowlist of app files only. API responses and user
  content are never included in the service-worker cache.
