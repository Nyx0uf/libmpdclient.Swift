#!/usr/bin/env python3
"""PreToolUse guard for libmpdclient.Swift (see AGENTS.md).

Blocks, with exit code 2 and a reason on stderr:
- running Scripts/release.sh without --dry-run: it edits the version, commits and tags, so only the user starts a release;
- file edits and writes under ~/tools, which holds the `mpd` binary the live tests run;
- shell commands that delete, move, overwrite or edit in place anything under ~/tools.

Reading from ~/tools and running its binaries stay allowed. This is a best-effort text check:
paths hidden in variables or command substitutions are not resolved.
"""
import json
import os
import re
import shlex
import sys

HOME = os.path.expanduser("~")
PROTECTED = [os.path.join(HOME, "tools")]

MUTATING = {"rm", "rmdir", "unlink", "shred", "truncate", "mv", "cp", "ditto", "rsync", "install", "ln",
            "chmod", "chown", "chflags", "xattr", "touch", "tee"}
COPY_LIKE = {"cp", "ditto", "rsync", "install", "ln"}
IN_PLACE = {"sed", "gsed", "perl"}
SEGMENT_SPLIT = re.compile(r"&&|\|\||[;|&\n]")
RELEASE = re.compile(r"(^|[\s/])Scripts/release\.sh\b|(^|\s)release\.sh\b")


def resolve(path, cwd):
	path = os.path.expandvars(os.path.expanduser(path.replace("${HOME}", HOME).replace("$HOME", HOME)))
	if not os.path.isabs(path):
		path = os.path.join(cwd, path)
	return os.path.normpath(path)


def protected(path):
	real = os.path.realpath(path)
	return any(candidate == root or candidate.startswith(root + os.sep) for candidate in (path, real) for root in PROTECTED)


def block(reason):
	print(f"Blocked by .claude/hooks/guard.py: {reason}. If this is really intended, ask the user to do it themselves.",
		file=sys.stderr)
	sys.exit(2)


def check_file(tool_input, cwd):
	path = tool_input.get("file_path") or tool_input.get("notebook_path")
	if isinstance(path, str) and protected(resolve(path, cwd)):
		block(f"{path} is under ~/tools, which agents never modify")


def check_command(command, cwd):
	for segment in SEGMENT_SPLIT.split(command):
		if RELEASE.search(segment) and "--dry-run" not in segment:
			block("Scripts/release.sh commits and tags a release; run it with --dry-run, or let the user release")
		try:
			words = shlex.split(segment)
		except ValueError:
			words = segment.split()
		# Skip environment assignments and wrappers such as `sudo` or `command`.
		while words and ("=" in words[0] and not words[0].startswith("-") or words[0] in {"sudo", "command", "env", "exec"}):
			words = words[1:]
		if not words:
			continue
		name = os.path.basename(words[0])
		in_place = name in IN_PLACE and any(word == "-i" or word.startswith("-i") for word in words[1:])
		if name not in MUTATING and not in_place:
			continue
		targets = [word for word in words[1:] if not word.startswith("-")]
		# Copying out of ~/tools is fine: only the destination of a copy matters.
		if name in COPY_LIKE:
			targets = targets[-1:]
		for word in targets:
			if protected(resolve(word, cwd)):
				block(f"`{name}` would change {word}, which is under ~/tools")
	# Output redirections into ~/tools.
	for target in re.findall(r">>?\|?\s*([^\s;&|]+)", command):
		if protected(resolve(target.strip("'\""), cwd)):
			block(f"redirection would write to {target}, which is under ~/tools")


def main():
	try:
		payload = json.load(sys.stdin)
	except (ValueError, OSError):
		return
	tool_input = payload.get("tool_input") or {}
	cwd = payload.get("cwd") or os.getcwd()
	if payload.get("tool_name") == "Bash":
		command = tool_input.get("command")
		if isinstance(command, str):
			check_command(command, cwd)
	else:
		check_file(tool_input, cwd)


if __name__ == "__main__":
	main()
