/**
 * Usage statistics types for Ralph AI tool quota management
 */

/**
 * Quota period type
 */
export type QuotaPeriod = 'daily' | 'weekly' | 'monthly' | 'unlimited';

/**
 * Subscription plan information
 */
export interface PlanInfo {
  /** Plan name (e.g., "Pro", "Plus", "Free", "Enterprise") */
  name: string;
  /** Plan tier level for comparison (higher = better) */
  tier: number;
  /** Subscription expiration date (ISO8601, null if no expiration) */
  expiresAt: string | null;
}

/**
 * Status information for a single AI CLI tool
 */
export interface ToolStatus {
  /** Tool identifier (claude, amp, codex, gemini, copilot) */
  tool: 'claude' | 'amp' | 'codex' | 'gemini' | 'copilot';
  /** Current balance/remaining quota (0-100 percentage) */
  balance: number;
  /** Daily usage percentage (0-100, null if not applicable) */
  dailyUsage: number | null;
  /** Weekly usage percentage (0-100, null if not applicable) */
  weeklyUsage: number | null;
  /** Total quota limit */
  quota: number;
  /** Quota period type */
  quotaPeriod: QuotaPeriod;
  /** ISO8601 timestamp when quota resets (null if unknown) */
  refill: string | null;
  /** Whether the tool can currently be used */
  available: boolean;
  /** Subscription plan information */
  plan: PlanInfo | null;
  /** Error message if any issue occurred during collection */
  error: string | null;
}

/**
 * Complete usage statistics from all tools
 */
export interface UsageStats {
  /** ISO8601 timestamp when stats were collected */
  timestamp: string;
  /** Array of status objects for each tool */
  tools: ToolStatus[];
}

/**
 * Supported tool names
 */
export type ToolName = ToolStatus['tool'];

/**
 * List of all supported tools
 */
export const SUPPORTED_TOOLS: readonly ToolName[] = [
  'claude',
  'amp',
  'codex',
  'gemini',
  'copilot'
] as const;

/**
 * Result of auto-selecting a tool based on usage stats
 */
export interface AutoSelectResult {
  /** The selected tool name, or null if no tools available */
  tool: ToolName | null;
  /** The balance of the selected tool */
  balance: number;
  /** Error message if no tool could be selected */
  error: string | null;
}

/**
 * Selects the best tool based on usage statistics
 * Algorithm: Prioritize highest balance, tie-break using refill time (soonest first)
 * @param stats - Usage statistics from all tools
 * @returns The selected tool result
 */
export function selectBestTool(stats: UsageStats): AutoSelectResult {
  // Filter to available tools with balance > 0
  const availableTools = stats.tools.filter(
    (t) => t.available && t.balance > 0
  );

  if (availableTools.length === 0) {
    return {
      tool: null,
      balance: 0,
      error: 'No tools available with remaining balance'
    };
  }

  // Sort by balance (descending), then by refill time (soonest first, null last)
  const sorted = [...availableTools].sort((a, b) => {
    // Primary: balance descending
    if (a.balance !== b.balance) {
      return b.balance - a.balance;
    }
    // Secondary: refill time ascending (null last)
    if (a.refill === null && b.refill === null) return 0;
    if (a.refill === null) return 1;
    if (b.refill === null) return -1;
    return a.refill.localeCompare(b.refill);
  });

  const best = sorted[0];
  return {
    tool: best.tool,
    balance: best.balance,
    error: null
  };
}
