#!/usr/bin/env python3
"""Fail closed before any customer artifact is published."""
import json, os, plistlib, sys, zipfile
from pathlib import Path
p = Path(sys.argv[1])
with zipfile.ZipFile(p) as z:
    if z.testzip() is not None: raise SystemExit("Corrupt ZIP")
    prefix = "Agent Sentinel.app/Contents/"
    config = json.loads(z.read(prefix + "Resources/Commerce.json"))
    if config.get("distribution") != "free" or config.get("enforceLicensing") is not False or "owner" in p.name:
        raise SystemExit("REFUSED: only the explicit public free edition may be published")
    info = plistlib.loads(z.read(prefix + "Info.plist"))
    expected = os.environ.get("AGENT_SENTINEL_VERSION") or (Path(__file__).resolve().parents[2] / "VERSION").read_text().strip()
    if info.get("CFBundleShortVersionString") != expected: raise SystemExit("Version mismatch")
print("Customer release verified:", p.name)
