// AI phone calls (CLAUDE.md §13): the shape a provider must have one day. There
// is no implementation, nothing calls this, and the `ai_calls` flag is off.
// Any future caller must check the guardian's recorded `ai_call` consent first.
export interface VoiceCallProvider {
  /** Starts a call and returns the provider's id for it. `jobId` makes a repeat harmless. */
  start(call: { jobId: string; to: string; language: string; script: string }): Promise<{ providerCallId: string }>;
  /** What became of a call: its length for the bill, and a summary once it ended. */
  result(providerCallId: string): Promise<{
    status: 'in_progress' | 'completed' | 'failed';
    durationSeconds?: number;
    summary?: string;
  }>;
}
