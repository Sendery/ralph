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

# Function to create a tool status JSON object (extended format)
create_status() {
  local tool="$1"
  local balance="$2"
  local daily_usage="$3"
  local weekly_usage="$4"
  local quota="$5"
  local quota_period="$6"
  local refill="$7"
  local available="$8"
  local plan_name="$9"
  local plan_tier="${10}"
  local plan_expires="${11}"
  local error="${12}"

  # Default values
  balance="${balance:-0}"
  daily_usage="${daily_usage:-null}"
  weekly_usage="${weekly_usage:-null}"
  quota="${quota:-0}"
  quota_period="${quota_period:-daily}"
  refill="${refill:-null}"
  available="${available:-false}"
  plan_name="${plan_name:-null}"
  plan_tier="${plan_tier:-0}"
  plan_expires="${plan_expires:-null}"
  error="${error:-null}"

  # Format refill as JSON string or null
  if [ "$refill" != "null" ] && [ -n "$refill" ]; then
    refill="\"$refill\""
  else
    refill="null"
  fi

  # Format plan as JSON object or null
  local plan_json="null"
  if [ "$plan_name" != "null" ] && [ -n "$plan_name" ]; then
    local expires_json="null"
    if [ "$plan_expires" != "null" ] && [ -n "$plan_expires" ]; then
      expires_json="\"$plan_expires\""
    fi
    plan_json="{\"name\": \"$plan_name\", \"tier\": $plan_tier, \"expiresAt\": $expires_json}"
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
    "dailyUsage": $daily_usage,
    "weeklyUsage": $weekly_usage,
    "quota": $quota,
    "quotaPeriod": "$quota_period",
    "refill": $refill,
    "available": $available,
    "plan": $plan_json,
    "error": $error
  }
EOF
}

# Calculate next refill time for Claude (resets at 5:00 AM local time)
get_claude_refill_time() {
  local now_hour=$(date +%H)
  local today=$(date +%Y-%m-%d)
  local tomorrow=$(date -d "tomorrow" +%Y-%m-%d 2>/dev/null || date -v+1d +%Y-%m-%d 2>/dev/null)

  if [ "$now_hour" -lt 5 ]; then
    # Before 5 AM, resets today at 5 AM
    echo "${today}T05:00:00"
  else
    # After 5 AM, resets tomorrow at 5 AM
    echo "${tomorrow}T05:00:00"
  fi
}

# Function to query Claude Code
query_claude() {
  if ! command -v claude &> /dev/null; then
    create_status "claude" 0 null null 0 "daily" null false null 0 null "Tool not installed"
    return
  fi

  # Try to get usage via /usage command with TTY wrapper
  local output
  output=$(timeout "$TIMEOUT_SECONDS" script -q -c 'echo "/usage" | claude 2>&1' /dev/null 2>&1 | strip_ansi) || {
    # If timeout or error, check if tool exists but couldn't get quota
    local refill_time=$(get_claude_refill_time)
    create_status "claude" 100 null null 100 "daily" "$refill_time" true "Pro" 2 null "Could not retrieve quota"
    return
  }

  # Parse output - Claude shows: "XX% used" - we need to extract and calculate remaining
  local balance=100
  local daily_usage=0
  local quota=100
  local available=true
  local refill_time=$(get_claude_refill_time)

  if echo "$output" | grep -qi "rate.limit\|limit.reached\|no.*quota\|exceeded"; then
    balance=0
    daily_usage=100
    available=false
  elif echo "$output" | grep -qiE "[0-9]+%.*used"; then
    # Extract "XX% used" and calculate remaining balance
    local used
    used=$(echo "$output" | grep -oE "[0-9]+%[[:space:]]*used" | head -1 | grep -oE "^[0-9]+")
    # Validate it's a number between 0-100
    if [[ "$used" =~ ^[0-9]+$ ]] && [ "$used" -ge 0 ] && [ "$used" -le 100 ]; then
      balance=$((100 - used))
      daily_usage=$used
    fi
  fi

  # Claude Pro plan assumed (could be detected from credentials)
  create_status "claude" "$balance" "$daily_usage" null "$quota" "daily" "$refill_time" "$available" "Pro" 2 null null
}

# Function to query Amp
query_amp() {
  if ! command -v amp &> /dev/null; then
    create_status "amp" 0 null null 0 "unlimited" null false null 0 null "Tool not installed"
    return
  fi

  # Amp uses Sourcegraph backend - check for config
  local config_file="$HOME/.config/amp/config.json"
  local creds_file="$HOME/.sourcegraph-codeintel/creds.json"

  if [ -f "$config_file" ] || [ -f "$creds_file" ]; then
    # Tool is configured, assume available (Sourcegraph doesn't have public quota API)
    create_status "amp" 100 null null 100 "unlimited" null true "Sourcegraph" 1 null "Quota via dashboard only"
  else
    create_status "amp" 0 null null 0 "unlimited" null false null 0 null "Tool not configured"
  fi
}

# Function to query Codex
query_codex() {
  if ! command -v codex &> /dev/null; then
    create_status "codex" 0 null null 0 "monthly" null false null 0 null "Tool not installed"
    return
  fi

  # Extract plan info from auth.json JWT
  local auth_file="$HOME/.codex/auth.json"
  local plan_name="Free"
  local plan_tier=0
  local plan_expires="null"
  local balance=100
  local available=true

  if [ -f "$auth_file" ]; then
    # Decode JWT to get plan info
    local jwt_payload
    jwt_payload=$(jq -r '.tokens.id_token // empty' "$auth_file" 2>/dev/null | cut -d. -f2 | base64 -d 2>/dev/null) || true

    if [ -n "$jwt_payload" ]; then
      local plan_type
      plan_type=$(echo "$jwt_payload" | jq -r '.["https://api.openai.com/auth"].chatgpt_plan_type // empty' 2>/dev/null)
      local expires_at
      expires_at=$(echo "$jwt_payload" | jq -r '.["https://api.openai.com/auth"].chatgpt_subscription_active_until // empty' 2>/dev/null)

      case "$plan_type" in
        "plus")
          plan_name="Plus"
          plan_tier=2
          ;;
        "pro")
          plan_name="Pro"
          plan_tier=3
          ;;
        "team")
          plan_name="Team"
          plan_tier=3
          ;;
        "enterprise")
          plan_name="Enterprise"
          plan_tier=4
          ;;
        *)
          plan_name="Free"
          plan_tier=0
          ;;
      esac

      if [ -n "$expires_at" ] && [ "$expires_at" != "null" ]; then
        plan_expires="$expires_at"
      fi
    fi
  else
    available=false
    create_status "codex" 0 null null 0 "monthly" null false null 0 null "Not authenticated"
    return
  fi

  # Try to get usage info (OpenAI doesn't expose this easily via CLI)
  create_status "codex" "$balance" null null 100 "monthly" null "$available" "$plan_name" "$plan_tier" "$plan_expires" null
}

# Function to query Gemini
query_gemini() {
  if ! command -v gemini &> /dev/null; then
    create_status "gemini" 0 null null 0 "daily" null false null 0 null "Tool not installed"
    return
  fi

  # Check for OAuth credentials
  local oauth_file="$HOME/.gemini/oauth_creds.json"
  local settings_file="$HOME/.gemini/settings.json"
  local plan_name="Free"
  local plan_tier=0
  local available=true

  if [ -f "$oauth_file" ]; then
    # Authenticated - assume Google One AI Premium or similar
    plan_name="Premium"
    plan_tier=2
  elif [ -f "$settings_file" ]; then
    plan_name="Free"
    plan_tier=0
  else
    available=false
    create_status "gemini" 0 null null 0 "daily" null false null 0 null "Not authenticated"
    return
  fi

  # Gemini quota resets at midnight Pacific time (Google's timezone)
  # Calculate next reset (simplified - assumes same day reset)
  local tomorrow=$(date -d "tomorrow" +%Y-%m-%dT00:00:00 2>/dev/null || date -v+1d +%Y-%m-%dT00:00:00 2>/dev/null)

  create_status "gemini" 100 null null 100 "daily" "$tomorrow" "$available" "$plan_name" "$plan_tier" null "Quota via console only"
}

# Function to query Copilot
query_copilot() {
  # Check for GitHub Copilot CLI (gh copilot extension)
  if ! command -v gh &> /dev/null; then
    create_status "copilot" 0 null null 0 "monthly" null false null 0 null "GitHub CLI not installed"
    return
  fi

  # Check if copilot extension is installed
  if ! gh extension list 2>/dev/null | grep -q "copilot"; then
    create_status "copilot" 0 null null 0 "monthly" null false null 0 null "Copilot extension not installed"
    return
  fi

  # Check GitHub auth status
  local gh_status
  gh_status=$(gh auth status 2>&1) || {
    create_status "copilot" 0 null null 0 "monthly" null false null 0 null "Not authenticated with GitHub"
    return
  }

  # Determine plan from auth status (look for organization or individual)
  local plan_name="Individual"
  local plan_tier=1

  if echo "$gh_status" | grep -qi "enterprise"; then
    plan_name="Enterprise"
    plan_tier=3
  elif echo "$gh_status" | grep -qi "business"; then
    plan_name="Business"
    plan_tier=2
  fi

  # Copilot doesn't have public usage API, assume available if authenticated
  create_status "copilot" 100 null null 100 "monthly" null true "$plan_name" "$plan_tier" null "Quota via GitHub settings"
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
