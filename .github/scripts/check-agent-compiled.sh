#!/usr/bin/env bash
# Fail unless the agent folder holds only compiled modules (no readable source).
set -euo pipefail
dir="${1:?agent dir}"
[[ -f "$dir/.compiled" ]] || { echo "The agent was not compiled." >&2; exit 1; }
if find "$dir" \( -path '*/lgraph_agent/*' -o -name 'lgraph_agent.py' \) -name '*.py' | grep -q .; then
  echo "Readable agent source is still present." >&2
  exit 1
fi
echo "Agent is compiled."
