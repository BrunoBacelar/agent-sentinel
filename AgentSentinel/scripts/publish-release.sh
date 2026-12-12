#!/bin/zsh
set -euo pipefail
PROJECT_DIR="${0:A:h:h}"
VERSION="$(<"$PROJECT_DIR/../VERSION")"
ARCHIVE="$PROJECT_DIR/dist/Agent-Sentinel-$VERSION-macos-arm64.zip"
python3 "$PROJECT_DIR/scripts/verify-release.py" "$ARCHIVE"
# Free releases only require an operational update service; access has no server dependency.
API_URL="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["siteURL"])' "$PROJECT_DIR/Assets/Commerce.json")"
curl --silent --show-error --max-time 20 "$API_URL/api/health" | python3 -c '
import sys,json
try:
 d=json.load(sys.stdin)
 ready=d.get("status")=="ok"
except Exception: ready=False
sys.exit(0 if ready else "REFUSED: production update service is not ready")'

CHECKSUM="$PROJECT_DIR/dist/SHA256SUMS-$VERSION.txt"
(cd "$PROJECT_DIR/dist" && shasum -a 256 "${ARCHIVE:t}") > "$CHECKSUM"
[[ $# -eq 1 && -f "$1" ]] || { print -u2 'Pass the path to reviewed release notes'; exit 1; }
gh release create "v$VERSION" "$ARCHIVE" "$CHECKSUM" --repo BrunoBacelar/agent-sentinel-releases --title "Agent Sentinel $VERSION" --notes-file "$1" --latest
