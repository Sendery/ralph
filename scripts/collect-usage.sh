#!/bin/bash
# collect-usage.sh - Queries all AI CLI tools and collects usage statistics
# Output: JSON file with standardized usage data for each tool

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTPUT_FILE="${1:-$SCRIPT_DIR/../usage_stats.json}"
TIMEOUT_SECONDS=10

# Function to strip ANSI escape codes (comprehensive)
strip_ansi() {
  # Remove all ANSI escape sequences including colors, cursor movements, etc.
  sed 's/\x1b\[[0-9;]*[a-zA-Z]//g' | \
  sed 's/\x1b\][^\\]*\\//g' | \
  sed 's/\x1b\[?[0-9]*[a-zA-Z]//g' | \
  sed 's/\x1b(B//g' | \
  tr -d '\r'
}

# Function to create a tool status JSON object
create_status() {
  local tool="$1"
  local balance="$2"
  local quota="$3"
  local refill="$4"
  local available="$5"
  local error="$6"

  # Default values
  balance="${balance:-0}"
  quota="${quota:-0}"
  refill="${refill:-null}"
  available="${available:-false}"
  error="${error:-null}"

  # Format refill as JSON string or null
  if [ "$refill" != "null" ] && [ -n "$refill" ]; then
    refill="\"$refill\""
  else
    refill="null"
  fi

  # Format error as JSON string or null
  if [ "$error" != "null" ] && [ -n "$error" ]; then
    error="\"$error\""
  else
    error="null"
  fi

  cat <<EOF
{
    "tool": "$tool",
    "balance": $balance,
    "quota": $quota,
    "refill": $refill,
    "available": $available,
    "error": $error
  }
EOF
}

# Function to query Claude Code
query_claude() {
  if ! command -v claude &> /dev/null; then
    create_status "claude" 0 0 null false "Tool not installed"
    return
  fi

  # Try to get usage via /usage command with TTY wrapper
  local output
  output=$(timeout "$TIMEOUT_SECONDS" script -q -c 'echo "/usage" | claude 2>&1' /dev/null 2>&1 | strip_ansi) || {
    # If timeout or error, check if tool exists but couldn't get quota
    create_status "claude" 0 100 null true "Could not retrieve quota (tool available)"
    return
  }

  # Parse output - look for quota/balance info
  # Claude shows: "XX% used" - we need to extract and calculate remaining
  local balance=100
  local quota=100
  local available=true

  if echo "$output" | grep -qi "rate.limit\|limit.reached\|no.*quota\|exceeded"; then
    balance=0
    available=false
  elif echo "$output" | grep -qiE "[0-9]+%.*used"; then
    # Extract "XX% used" and calculate remaining balance
    local used
    used=$(echo "$output" | grep -oE "[0-9]+%[[:space:]]*used" | head -1 | grep -oE "^[0-9]+")
    # Validate it's a number between 0-100
    if [[ "$used" =~ ^[0-9]+$ ]] && [ "$used" -ge 0 ] && [ "$used" -le 100 ]; then
      balance=$((100 - used))
    fi
  fi

  create_status "claude" "$balance" "$quota" null "$available" null
}

# Function to query Amp
query_amp() {
  if ! command -v amp &> /dev/null; then
    create_status "amp" 0 0 null false "Tool not installed"
    return
  fi

  # Amp doesn't have a CLI quota command - assume available if installed and configured
  local config_file="$HOME/.config/amp/config.json"

  if [ -f "$config_file" ]; then
    # Tool is configured, assume available
    create_status "amp" 100 100 null true "Quota info not available via CLI"
  else
    create_status "amp" 0 0 null false "Tool not configured"
  fi
}

# Function to query Codex
query_codex() {
  if ! command -v codex &> /dev/null; then
    create_status "codex" 0 0 null false "Tool not installed"
    return
  fi

  # Try to get status via /status command
  local output
  output=$(timeout "$TIMEOUT_SECONDS" script -q -c 'echo "/status" | codex 2>&1' /dev/null 2>&1 | strip_ansi) || {
    # Check auth.json for plan info as fallback
    local auth_file="$HOME/.codex/auth.json"
    if [ -f "$auth_file" ]; then
      local plan_type
      plan_type=$(jq -r '.tokens.id_token // empty' "$auth_file" 2>/dev/null | cut -d. -f2 | base64 -d 2>/dev/null | jq -r '.["https://api.openai.com/auth"].chatgpt_plan_type // empty' 2>/dev/null)
      if [ -n "$plan_type" ]; then
        create_status "codex" 100 100 null true "Plan: $plan_type"
        return
      fi
    fi
    create_status "codex" 0 100 null true "Could not retrieve quota (tool available)"
    return
  }

  # Parse output
  local balance=100
  local quota=100
  local available=true

  if echo "$output" | grep -qi "rate.limit\|limit.reached\|no.*quota\|exceeded"; then
    balance=0
    available=false
  fi

  create_status "codex" "$balance" "$quota" null "$available" null
}

# Function to query Gemini
query_gemini() {
  if ! command -v gemini &> /dev/null; then
    create_status "gemini" 0 0 null false "Tool not installed"
    return
  fi

  # Try to get stats via /stats session command
  local output
  output=$(timeout "$TIMEOUT_SECONDS" script -q -c 'echo "/stats session" | gemini 2>&1' /dev/null 2>&1 | strip_ansi) || {
    create_status "gemini" 0 100 null true "Could not retrieve quota (tool available)"
    return
  }

  # Parse output
  local balance=100
  local quota=100
  local available=true

  if echo "$output" | grep -qi "rate.limit\|limit.reached\|no.*quota\|exceeded"; then
    balance=0
    available=false
  fi

  create_status "gemini" "$balance" "$quota" null "$available" null
}

# Function to query Copilot
query_copilot() {
  if ! command -v copilot &> /dev/null; then
    create_status "copilot" 0 0 null false "Tool not installed"
    return
  fi

  # Try to get usage via /usage command
  local output
  output=$(timeout "$TIMEOUT_SECONDS" script -q -c 'echo "/usage" | copilot 2>&1' /dev/null 2>&1 | strip_ansi) || {
    create_status "copilot" 0 100 null true "Could not retrieve quota (tool available)"
    return
  }

  # Parse output
  local balance=100
  local quota=100
  local available=true

  if echo "$output" | grep -qi "rate.limit\|limit.reached\|no.*quota\|exceeded"; then
    balance=0
    available=false
  fi

  create_status "copilot" "$balance" "$quota" null "$available" null
}

# Main collection function
collect_all() {
  local timestamp
  timestamp=$(date -Iseconds)

  echo "Collecting usage stats from all tools..."

  # Query all tools and collect results
  local claude_status amp_status codex_status gemini_status copilot_status

  claude_status=$(query_claude)
  amp_status=$(query_amp)
  codex_status=$(query_codex)
  gemini_status=$(query_gemini)
  copilot_status=$(query_copilot)

  # Build final JSON
  cat <<EOF > "$OUTPUT_FILE"
{
  "timestamp": "$timestamp",
  "tools": [
  $claude_status,
  $amp_status,
  $codex_status,
  $gemini_status,
  $copilot_status
  ]
}
EOF

  echo "Usage stats saved to: $OUTPUT_FILE"
}

# Run collection
collect_all
