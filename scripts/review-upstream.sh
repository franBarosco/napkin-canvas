#!/bin/sh
# Shows what a merge from upstream would change, the parts that agents obey or that run on this machine
# first. It fetches, and merges nothing.
#
#   scripts/review-upstream.sh
set -eu
cd "$(dirname "$0")/.."
git fetch --quiet upstream main
range=HEAD...upstream/main

echo "== New commits"
git --no-pager log --oneline HEAD..upstream/main
echo
echo "== All files"
git --no-pager diff --stat "$range"
echo
echo "== Read this before you merge: agent instructions, scripts, packaging, dependencies, network and processes"
git --no-pager diff "$range" -- '*AGENTS.md' '*CLAUDE.md' '*SKILL.md' .claude .codex .mcp.json skills install.sh \
	scripts packaging .github Dockerfile docker-compose.yml deploy package.lock workspace.blood '*package.blood' \
	pkg/app/update.blood pkg/app/updater.blood pkg/app/launch.blood pkg/server/fonts.blood pkg/web/guard.blood pkg/web/auth.blood
echo
echo "== Other new lines that name an address, a process or a socket"
git --no-pager diff "$range" -- 'pkg/*.blood' 'pkg/*.c' 'pkg/*.m' ':!*_tests.blood' |
	grep -E '^\+.*(https?://|std\.sys\.(command|Net|Process)|spawn_io|popen|system\(|dlopen|socket\()' || echo "none"
