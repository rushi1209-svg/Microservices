#!/usr/bin/env python3
"""Set the image tag of userService and orderService in a Helm values file.

usage: set-image-tag.py <values-file> <tag>
Exactly one `image: / tag:` pair per service must be found, otherwise exit 1.
The tag must be a full 40-character lowercase commit SHA (the pipeline never uses
mutable tags), otherwise exit 1 before touching the file.
"""
import re
import sys
from pathlib import Path

path, tag = Path(sys.argv[1]), sys.argv[2]
if not re.fullmatch(r"[0-9a-f]{40}", tag):
    sys.exit(f"tag must be a full 40-character commit SHA, got: {tag!r}")
services = {"userService": 0, "orderService": 0}
current, inside_image, out = None, False, []

for line in path.read_text().splitlines(keepends=True):
    stripped = line.strip()
    indent = len(line) - len(line.lstrip())
    if indent == 0 and stripped.endswith(":"):
        current, inside_image = stripped[:-1], False
    elif current and indent == 2:
        inside_image = stripped == "image:"
    if current in services and inside_image and indent == 4 and stripped.startswith("tag:"):
        line = f'    tag: "{tag}"\n'
        services[current] += 1
    out.append(line)

if services != {"userService": 1, "orderService": 1}:
    sys.exit(f"Expected exactly one image tag per service. Found: {services}")

path.write_text("".join(out))
print(f"{path}: both image tags set to {tag}")
