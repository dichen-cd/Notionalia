#!/usr/bin/env python3
"""UI string checks.

1. Every literal key passed to L10n.t(...) exists in en.json.
2. Swift UI setters do not carry bare English literals (they should go through
   L10n). Log/print/identifier/asset strings are ignored.

Exit code 1 when either check fails.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "Sources/SidecarApp"
EN = APP / "Resources/en.json"

# Setters whose literal argument is shown to the user.
UI_SETTERS = [
    re.compile(r'labelWithString:\s*"([^"]*)"'),
    re.compile(r'placeholderString\s*=\s*"([^"]*)"'),
    re.compile(r'toolTip\s*=\s*"([^"]*)"'),
    re.compile(r'stringValue\s*=\s*"([^"]*)"'),
    re.compile(r'\.title\s*=\s*"([^"]*)"'),
]

IGNORE_LINE = (
    "L10n.t", "Log.write", "accessibilityIdentifier", "identifier:",
    "NSImage", "NSColor", "fatalError", "print(", "assert", "fileURL",
    "withExtension", "appendingPathComponent", "forKey", "NSFont",
    "systemSymbolName", "%@", "http", "SwiftUI",
)

# A literal with at least three ASCII letters and a space/word shape is UI copy.
def looks_like_copy(value: str) -> bool:
    stripped = value.strip()
    if len(stripped) < 3:
        return False
    if not re.search(r"[A-Za-z]{3,}", stripped):
        return False
    return True


def main() -> int:
    en = json.loads(EN.read_text())
    problems = []

    # 1. Missing keys.
    for path in sorted(APP.rglob("*.swift")):
        text = path.read_text()
        for call in re.finditer(r"L10n\.t\((.{0,240}?)\)", text, re.S):
            for literal in re.findall(r'"([^"\\]*(?:\\.[^"\\]*)*)"', call.group(1)):
                if "." in literal and re.fullmatch(r"[a-z][a-z0-9_.]*", literal):
                    if literal not in en:
                        line = text[: call.start()].count("\n") + 1
                        problems.append(f"{path.relative_to(ROOT)}:{line} missing key '{literal}'")

    # 2. Bare UI literals.
    for path in sorted(APP.rglob("*.swift")):
        for number, line in enumerate(path.read_text().splitlines(), 1):
            if any(token in line for token in IGNORE_LINE):
                continue
            for pattern in UI_SETTERS:
                match = pattern.search(line)
                if match and looks_like_copy(match.group(1)):
                    problems.append(
                        f"{path.relative_to(ROOT)}:{number} bare UI string "
                        f"\"{match.group(1)}\"")

    if problems:
        print("\n".join(problems))
        print(f"i18n check: {len(problems)} problem(s)")
        return 1
    print(f"i18n check: {len(en)} keys, no missing keys or bare UI strings")
    return 0


if __name__ == "__main__":
    sys.exit(main())
