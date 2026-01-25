# Tool Usage Extraction Research

This document details how to extract usage/quota data from each CLI tool programmatically.

## Overview

All tools require interactive TTY sessions for their usage/quota commands. This means we need to use `script`, `expect`, or similar TTY wrappers to capture output programmatically.

## Tool-by-Tool Analysis

### 1. Claude Code (`claude`)

**Authentication:** Anthropic Console OAuth
**Config Directory:** `~/.claude/`
**Local Stats:** `~/.claude/stats-cache.json` (local usage only, no quota)

**Usage Command (Interactive):** `/usage`

**Extraction Method:**
```bash
# Using script to wrap TTY
script -q -c 'echo "/usage" | claude' /dev/null 2>&1 | grep -E "(quota|balance|remaining|limit)"
```

**Alternative:** Anthropic Console API at `https://console.anthropic.com/` (requires browser auth)

**TTY Required:** Yes

---

### 2. Amp (`amp`)

**Authentication:** Sourcegraph OAuth
**Config Directory:** `~/.config/amp/`

**Usage Command:** Not directly available via CLI
**Research Status:** No public quota/usage command found

**Extraction Method:**
- Amp uses Sourcegraph backend; usage may need to be checked via Sourcegraph dashboard
- No CLI subcommand for quota/balance identified

**TTY Required:** N/A (no command available)

---

### 3. Codex (`codex`)

**Authentication:** OpenAI OAuth (JWT-based)
**Config Directory:** `~/.codex/`
**Auth File:** `~/.codex/auth.json` contains JWT with plan info

**Usage Command (Interactive):** `/status`

**Extraction Method:**
```bash
# JWT contains plan type info
jq -r '.tokens.id_token' ~/.codex/auth.json | cut -d. -f2 | base64 -d 2>/dev/null | jq '.["https://api.openai.com/auth"].chatgpt_plan_type'

# Interactive status (requires TTY wrapper)
script -q -c 'echo "/status" | codex' /dev/null 2>&1
```

**TTY Required:** Yes for /status command

---

### 4. Gemini (`gemini`)

**Authentication:** Google OAuth
**Config Directory:** `~/.gemini/`

**Usage Command (Interactive):** `/stats session`

**Extraction Method:**
```bash
# Interactive stats (requires TTY wrapper)
script -q -c 'echo "/stats session" | gemini' /dev/null 2>&1
```

**TTY Required:** Yes

---

### 5. Copilot (`copilot`)

**Authentication:** GitHub OAuth
**Config Directory:** `~/.copilot/`

**Usage Command (Interactive):** `/usage`

**Extraction Method:**
```bash
# Interactive usage (requires TTY wrapper)
script -q -c 'echo "/usage" | copilot' /dev/null 2>&1
```

**TTY Required:** Yes

---

## TTY Wrapper Approaches

### Option 1: `script` command (Available on most Linux/macOS)

```bash
script -q -c 'echo "/command" | tool' /dev/null 2>&1
```

**Pros:** Widely available, simple
**Cons:** May capture ANSI escape codes, requires cleanup

### Option 2: `expect` (If installed)

```expect
#!/usr/bin/expect
spawn tool
expect ">"
send "/usage\r"
expect ">"
send "/exit\r"
```

**Pros:** More control over interaction
**Cons:** Not always installed (`apt install expect`)

### Option 3: `unbuffer` (from expect-dev package)

```bash
unbuffer echo "/usage" | tool
```

**Pros:** Simple one-liner
**Cons:** Requires expect-dev package

---

## Standardized Output Format

For integration with ralph.sh, all tools should return:

```json
{
  "tool": "string",       // Tool name
  "balance": number,      // Current credits/requests remaining (0-100% or raw number)
  "quota": number,        // Total quota limit
  "refill": "ISO8601",    // When quota resets (if known)
  "available": boolean,   // Whether tool can be used now
  "error": "string|null"  // Any error message
}
```

---

## Implementation Notes

1. **Timeout Handling:** All interactive commands should have a timeout (5-10 seconds)
2. **Fallback Strategy:** If quota cannot be determined, assume tool is available
3. **Error Handling:** Capture stderr and tool exit codes
4. **ANSI Cleanup:** Strip escape sequences from output using `sed 's/\x1b\[[0-9;]*m//g'`

---

## Summary Table

| Tool    | Config Dir        | Usage Command    | TTY Required | Extraction Difficulty |
|---------|-------------------|------------------|--------------|----------------------|
| Claude  | ~/.claude/        | /usage           | Yes          | Medium               |
| Amp     | ~/.config/amp/    | N/A              | N/A          | High (no command)    |
| Codex   | ~/.codex/         | /status          | Yes          | Medium               |
| Gemini  | ~/.gemini/        | /stats session   | Yes          | Medium               |
| Copilot | ~/.copilot/       | /usage           | Yes          | Medium               |

---

## Next Steps

1. Create wrapper functions for each tool with TTY handling
2. Implement timeout and error handling
3. Parse and normalize output to standard JSON format
4. Handle cases where tools are not installed or not authenticated
