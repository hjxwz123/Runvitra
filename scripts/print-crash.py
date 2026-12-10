#!/usr/bin/env python3
"""Print the crashing thread of macOS .ips crash reports (used by CI)."""
import json
import sys

for path in sys.argv[1:]:
    try:
        text = open(path, encoding="utf-8", errors="replace").read()
        header, _, body = text.partition("\n")
        report = json.loads(body)
    except Exception as exc:  # noqa: BLE001
        print(f"{path}: cannot parse ({exc})")
        continue
    print(f"==== {path}")
    print("exception:", json.dumps(report.get("exception", {}), ensure_ascii=False))
    print("termination:", json.dumps(report.get("termination", {}), ensure_ascii=False))
    asi = report.get("asi")
    if asi:
        print("asi:", json.dumps(asi, ensure_ascii=False))
    images = report.get("usedImages", [])
    for thread in report.get("threads", []):
        if not thread.get("triggered"):
            continue
        print("crashed thread:", thread.get("queue", ""), thread.get("name", ""))
        for i, frame in enumerate(thread.get("frames", [])[:40]):
            image = images[frame.get("imageIndex", 0)] if images else {}
            name = image.get("name", "?")
            symbol = frame.get("symbol", "")
            loc = frame.get("sourceFile", "")
            line = frame.get("sourceLine", "")
            print(f"  {i:2d} {name:28s} {symbol} {loc}:{line}" if loc else f"  {i:2d} {name:28s} {symbol} +{frame.get('imageOffset')}")
