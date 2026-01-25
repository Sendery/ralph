/**
 * Usage statistics types for Ralph AI tool quota management
 */

/**
 * Status information for a single AI CLI tool
 */
export interface ToolStatus {
  /** Tool identifier (claude, amp, codex, gemini, copilot) */
  tool: 'claude' | 'amp' | 'codex' | 'gemini' | 'copilot';
  /** Current balance/remaining quota (0-100 percentage or raw number) */
  balance: number;
  /** Total quota limit */
  quota: number;
  /** ISO8601 timestamp when quota resets (null if unknown) */
  refill: string | null;
  /** Whether the tool can currently be used */
  available: boolean;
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
