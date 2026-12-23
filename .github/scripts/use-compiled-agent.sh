#!/usr/bin/env bash
# Put the compiled agent in place: either it was just compiled (nothing to do) or the
# compiled modules were restored from the Actions cache for this exact agent commit.
# The cache only ever holds the compiled modules, which ship in the public installers
# anyway, never the agent source.
#
#   use-compiled-agent.sh <agent dir> <compiled dir>
set -euo pipefail
agent="${1:?agent dir}"; build="${2:?compiled dir}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ ! -f "$agent/.compiled" ]]; then
  compgen -G "$build/lgraph_agent.*" >/dev/null || { echo "No compiled agent in $build." >&2; exit 1; }
  rm -rf "${agent:?}/lgraph_agent"
  find "$agent" -name __pycache__ -type d -prune -exec rm -rf {} +
  cp "$build"/lgraph_agent.* "$build/.compiled" "$agent/"
  echo "Using the compiled agent from the cache."
fi
bash "$here/check-agent-compiled.sh" "$agent"
