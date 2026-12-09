#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass the completed Flutter web build directory.}
# Pinned upstream Noto Sans CJK TC + its OFL license. CanvasKit cannot use
# system fonts, and its usual fallback CDN is not reachable in airplane mode.
base=https://raw.githubusercontent.com/notofonts/noto-cjk/523d033d6cb47f4a80c58a35753646f5c3608a78
curl --fail --silent --show-error --location --retry 3 --max-time 90 \
  "$base/Sans/OTF/TraditionalChinese/NotoSansCJKtc-Regular.otf" -o "$output/offline-cjk.otf"
curl --fail --silent --show-error --location --retry 3 --max-time 30 \
  "$base/LICENSE" -o "$output/offline-cjk-license.txt"
(
  cd "$output"
  sha256sum -c <<'DIGESTS'
dce08bd4fd91aa8aa76ed8fea4b694c2dfb8550f67871e326843212ddbeb88b4  offline-cjk.otf
6a73f9541c2de74158c0e7cf6b0a58ef774f5a780bf191f2d7ec9cc53efe2bf2  offline-cjk-license.txt
DIGESTS
)
python3 "$(dirname "$0")/prepare_offline_web.py" "$output"
