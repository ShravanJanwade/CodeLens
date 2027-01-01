// ============================================================
// How long the last start took
// ============================================================
// A hosted app that sleeps starts again with a visitor waiting.
// /health shows how much of that wait was the app itself, so that
// a slow first visit can be told apart from a slow host. Filled in
// by start.ts, the production start; absent in development.
// ============================================================

export interface StartupReport {
  /** When the container began, before its database was restored. */
  at: string;
  /** From then until the server was ready, in milliseconds. */
  ms: number;
  /** What the time went to, in order, in milliseconds. */
  steps: Record<string, number>;
}

export const startup: { report?: StartupReport } = {};
