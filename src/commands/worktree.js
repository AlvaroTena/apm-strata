/**
 * Worktree Command Module
 *
 * Handles 'apm worktree fill' - prepares a Task worktree for a Worker session.
 *
 * @module src/commands/worktree
 */

import { fillWorktree } from '../services/worktree.js';
import logger from '../ui/logger.js';

/**
 * Fills a Task worktree with the bundle, settings and Rules the session needs.
 *
 * @param {string} target - Task worktree path.
 * @param {string} [cwd=process.cwd()] - Project root.
 * @returns {Promise<void>}
 * @throws {CLIError} When the worktree is not usable or stays incomplete.
 */
export async function worktreeFillCommand(target, cwd = process.cwd()) {
  // 1. Preconditions, the fetch and the writes all live in the service, which
  //    refuses before it changes anything it cannot finish.
  const { copied, denied } = await fillWorktree(cwd, target);

  // 2. Report what changed, one line per file so a dispatch log shows it.
  for (const file of copied) logger.info(`Copied ${file}`);
  for (const rule of denied) logger.info(`Denied ${rule}`);

  // 3. Success marker the dispatch procedure checks for.
  logger.success(`OK (${copied.length} files copied, ${denied.length} deny rules added)`);
}

export default { worktreeFillCommand };
