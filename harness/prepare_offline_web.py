"""Prepare the allowlist for the read-only Flutter web offline bundle."""
import hashlib
import json
from pathlib import Path
import sys


def prepare(output: Path):
    candidates = [
        'index.html', 'flutter_bootstrap.js', 'main.dart.js',
        'offline-register.js', 'manifest.json', 'favicon.png',
        'offline-cjk.otf', 'offline-cjk-license.txt',
        'canvaskit/canvaskit.js', 'canvaskit/canvaskit.wasm',
        'canvaskit/chromium/canvaskit.js', 'canvaskit/chromium/canvaskit.wasm',
    ]
    for directory in ('assets', 'icons'):
        candidates.extend(
            file.relative_to(output).as_posix()
            for file in (output / directory).rglob('*')
            if file.is_file() and file.suffix != '.symbols' and not file.name.endswith('.map')
        )
    files = sorted(candidates)
    worker = output / 'offline-worker.js'
    fingerprint = hashlib.sha256(worker.read_bytes())
    digests = {}
    for file in files:
        digest = hashlib.sha256((output / file).read_bytes())
        digests[file] = digest.hexdigest()
        fingerprint.update(file.encode())
        fingerprint.update(digest.digest())
    (output / 'offline-assets.js').write_text(
        'self.tripOfflineVersion = ' + json.dumps(fingerprint.hexdigest()) + ';\n'
        'self.tripOfflineAssets = ' + json.dumps(digests) + ';\n',
        encoding='utf-8',
    )


if __name__ == '__main__':
    prepare(Path(sys.argv[1]))
