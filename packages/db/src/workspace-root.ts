import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

/**
 * The root of the checkout, found by its workspace file. Counting directories
 * up from a source file stops working once the server is compiled, because the
 * bundle runs from apps/api/dist.
 */
function findWorkspaceRoot() {
  const start = path.dirname(fileURLToPath(import.meta.url));
  for (let directory = start; ; directory = path.dirname(directory)) {
    if (fs.existsSync(path.join(directory, 'pnpm-workspace.yaml'))) return directory;
    if (directory === path.dirname(directory))
      throw new Error(`No pnpm-workspace.yaml in ${start} or any directory above it.`);
  }
}

export const workspaceRoot = findWorkspaceRoot();
