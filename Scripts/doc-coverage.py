#!/usr/bin/env python3
"""Report type-level Swift declarations that lack a `///` doc comment.

Usage: Scripts/doc-coverage.py [directory ...]   (default: Sources/MPDClient)

Prints one `path:line<TAB>declaration` per undocumented declaration and exits
with status 1 when any are found. Locals inside function bodies are ignored.
This is a static, heuristic line scanner; it never compiles or executes Swift.
"""

import os
import re
import sys

# Lines that open a type or extension body; members inside them are checked.
TYPE_OPEN = re.compile(
	r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*"
	r"(?:(?:public|private|fileprivate|internal|package|nonisolated|final|indirect)\s+)*"
	r"(struct|enum|class|actor|protocol|extension)\b"
)

# Declarations that require documentation.
DECLARATION = re.compile(
	r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*"
	r"(?:(?:public|private|fileprivate|internal|package|nonisolated|static|final|override|mutating"
	r"|lazy|indirect|convenience|required|weak|unowned|private\(set\)|fileprivate\(set\))\s+)*"
	r"(func|var|let|case|struct|enum|class|actor|protocol|typealias|init|deinit|subscript|extension)\b"
)


def swift_files(roots):
	"""Yields Swift source paths below each root in sorted order."""
	for root in roots:
		for directory, _, names in sorted(os.walk(root)):
			for name in sorted(names):
				if name.endswith(".swift"):
					yield os.path.join(directory, name)


def undocumented(path):
	"""Yields (line, text) for undocumented declarations at type or file level."""
	stack = []
	previous = ""
	with open(path, encoding="utf-8") as source:
		for number, raw in enumerate(source, 1):
			text = raw.strip()
			code = re.sub(r"//.*", "", raw)
			code = re.sub(r'"(?:[^"\\]|\\.)*"', '""', code)
			match = DECLARATION.match(raw)
			if match and all(stack) and text and not text.startswith("//"):
				top_level_case = match.group(1) == "case" and not stack
				documented = previous.startswith("///") or previous.startswith("@") or previous.endswith("*/")
				if not top_level_case and not documented:
					yield number, text[:120]
			if text:
				previous = text
			for character in code:
				if character == "{":
					stack.append(bool(TYPE_OPEN.match(raw)) and code.count("{") == 1)
				elif character == "}" and stack:
					stack.pop()


def main():
	"""Scans the requested directories and returns the process exit status."""
	roots = sys.argv[1:] or ["Sources/MPDClient"]
	found = 0
	for path in swift_files(roots):
		for number, text in undocumented(path):
			print(f"{path}:{number}\t{text}")
			found += 1
	return 1 if found else 0


if __name__ == "__main__":
	sys.exit(main())
