#!/usr/bin/env bash
# Deploy workflow to n8n with secrets injected from .env
# Usage: bash execution/deploy.sh [--new]
#   Default: updates the existing workflow (preserves n8n credentials)
#   --new:   creates a new workflow

set -euo pipefail
cd "$(dirname "$0")/.."

# Load .env
if [ ! -f .env ]; then
  echo "ERROR: .env file not found" >&2
  exit 1
fi
set -a; source .env; set +a

# Validate required vars
missing=()
[ "${APIFY_TOKEN:-}" = "YOUR_APIFY_TOKEN" ] || [ -z "${APIFY_TOKEN:-}" ] && missing+=("APIFY_TOKEN")
[ "${OPENAI_API_KEY:-}" = "YOUR_OPENAI_API_KEY" ] || [ -z "${OPENAI_API_KEY:-}" ] && missing+=("OPENAI_API_KEY")
[ -z "${GOOGLE_SHEET_ID_LOG_ALL_SCANNED:-}" ] && missing+=("GOOGLE_SHEET_ID_LOG_ALL_SCANNED")
[ -z "${GOOGLE_SHEET_ID_SAVE_LEADS:-}" ] && missing+=("GOOGLE_SHEET_ID_SAVE_LEADS")
[ -z "${GOOGLE_DOC_URL:-}" ] && missing+=("GOOGLE_DOC_URL")
[ -z "${N8N_API_KEY:-}" ] && missing+=("N8N_API_KEY")
[ -z "${N8N_BASE_URL:-}" ] && missing+=("N8N_BASE_URL")

if [ ${#missing[@]} -gt 0 ]; then
  echo "ERROR: Missing or placeholder values in .env:" >&2
  printf '  - %s\n' "${missing[@]}" >&2
  exit 1
fi

WORKFLOW_FILE="upwork-attorney-scanner-workflow.json"

# Substitute placeholders with real values
PAYLOAD=$(cat "$WORKFLOW_FILE" \
  | sed "s|YOUR_APIFY_TOKEN|${APIFY_TOKEN}|g" \
  | sed "s|YOUR_OPENAI_API_KEY|${OPENAI_API_KEY}|g" \
  | sed "s|YOUR_GOOGLE_SHEET_ID_LOG_ALL_SCANNED|${GOOGLE_SHEET_ID_LOG_ALL_SCANNED}|g" \
  | sed "s|YOUR_GOOGLE_SHEET_ID_SAVE_LEADS|${GOOGLE_SHEET_ID_SAVE_LEADS}|g" \
  | sed "s|YOUR_GOOGLE_DOC_URL|${GOOGLE_DOC_URL}|g" \
)

if [ "${1:-}" = "--new" ]; then
  # Create new workflow
  RESPONSE=$(echo "$PAYLOAD" | curl -s -X POST \
    "${N8N_BASE_URL}/api/v1/workflows" \
    -H "X-N8N-API-KEY: ${N8N_API_KEY}" \
    -H "Content-Type: application/json" \
    -d @-)

  NEW_ID=$(echo "$RESPONSE" | python3 -c "import sys,json; print(json.load(sys.stdin).get('id',''))" 2>/dev/null)

  if [ -n "$NEW_ID" ] && [ "$NEW_ID" != "" ]; then
    # Update .env with new workflow ID
    sed -i "s|^N8N_WORKFLOW_ID=.*|N8N_WORKFLOW_ID=${NEW_ID}|" .env
    echo "Created new workflow: ${NEW_ID}"
    echo "Updated N8N_WORKFLOW_ID in .env"
  else
    echo "ERROR: Failed to create workflow" >&2
    echo "$RESPONSE" >&2
    exit 1
  fi

else
  # Update existing workflow
  WF_ID="${N8N_WORKFLOW_ID:-}"
  if [ -z "$WF_ID" ]; then
    echo "ERROR: N8N_WORKFLOW_ID not set in .env. Use --new to create first." >&2
    exit 1
  fi

  # Fetch existing workflow to preserve credentials
  echo "Fetching existing workflow to preserve credentials..."
  TMPDIR_DEPLOY=".tmp/deploy"
  mkdir -p "$TMPDIR_DEPLOY"

  curl -s \
    "${N8N_BASE_URL}/api/v1/workflows/${WF_ID}" \
    -H "X-N8N-API-KEY: ${N8N_API_KEY}" > "$TMPDIR_DEPLOY/existing.json"

  echo "$PAYLOAD" > "$TMPDIR_DEPLOY/new.json"

  # Merge: take new node configs but keep credentials from existing workflow
  PAYLOAD=$(python3 -c "
import json, sys

with open('.tmp/deploy/new.json') as f:
    new_wf = json.load(f)
with open('.tmp/deploy/existing.json') as f:
    existing_wf = json.load(f)

# Build map of existing node credentials by node name
cred_map = {}
for node in existing_wf.get('nodes', []):
    if 'credentials' in node:
        cred_map[node['name']] = node['credentials']

# Apply existing credentials to new nodes
for node in new_wf.get('nodes', []):
    if node['name'] in cred_map:
        node['credentials'] = cred_map[node['name']]

# Strip read-only fields for PUT
for k in ['id','createdAt','updatedAt','versionId','versionCounter','activeVersionId','isArchived','triggerCount','description','staticData','meta','pinData','tags','active','shared','activeVersion']:
    new_wf.pop(k, None)

json.dump(new_wf, sys.stdout)
")

  rm -rf "$TMPDIR_DEPLOY"

  RESPONSE=$(echo "$PAYLOAD" | curl -s -X PUT \
    "${N8N_BASE_URL}/api/v1/workflows/${WF_ID}" \
    -H "X-N8N-API-KEY: ${N8N_API_KEY}" \
    -H "Content-Type: application/json" \
    -d @-)

  # Check for errors
  ERROR=$(echo "$RESPONSE" | python3 -c "import sys,json; r=json.load(sys.stdin); print(r.get('message',''))" 2>/dev/null)

  if [ -n "$ERROR" ] && [ "$ERROR" != "" ]; then
    echo "ERROR: $ERROR" >&2
    echo "Try: bash execution/deploy.sh --new" >&2
    exit 1
  else
    echo "Updated workflow: ${WF_ID}"
    echo "Credentials preserved from existing workflow."
  fi
fi

echo "Deploy complete."
