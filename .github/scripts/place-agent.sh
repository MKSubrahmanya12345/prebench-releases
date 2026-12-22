#!/usr/bin/env bash
# Put the private desktop agent where the PreBench build expects it (app/langgraph-agent),
# without any local-only files. Model keys are never shipped: the agent calls models
# through the PreBench server, which holds the keys.
set -euo pipefail
[[ -f agent/desktop-agent/lgraph_agent/__main__.py ]] || { echo "The agent checkout is incomplete." >&2; exit 1; }
rm -rf app/langgraph-agent
cp -R agent/desktop-agent app/langgraph-agent
rm -rf agent app/langgraph-agent/PRIVATE.md app/langgraph-agent/.env app/langgraph-agent/data
echo "Agent placed."
