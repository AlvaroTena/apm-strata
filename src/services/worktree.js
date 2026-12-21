/**
 * Worktree Fill Module
 *
 * Puts into a Task worktree everything a Worker session needs that git does
 * not carry: the installed bundle, the project settings, the Rules file and
 * the hook scripts the settings name. It also denies the review lenses to the
 * session, because a Worker has no use for them and has launched them on its
 * own work.
 *
 * Nothing the worktree already has is overwritten: a file there came from git,
 * which means the project versions it. The one file that is merged rather than
 * copied is `settings.local.json`, and only its `permissions.deny` list.
 *
 * @module src/services/worktree
 */

import path from 'path';
import fs from 'fs-extra';
import { CLIError } from '../core/errors.js';
import { METADATA_FILE } from '../core/constants.js';

/**
 * Settings files copied into the worktree, relative to the project root.
 */
const SETTINGS_FILES = ['.claude/settings.json', '.claude/settings.local.json'];

/**
 * The file the deny rules are merged into.
 */
const LOCAL_SETTINGS = '.claude/settings.local.json';

/**
 * Rules files a project may use; each one that exists is copied.
 */
const RULES_FILES = ['CLAUDE.md', 'CLAUDE.local.md'];

/**
 * Project deny list for Workers, relative to the project root. A JSON array
 * of permission rule strings. It lives under `.claude/` because `apm archive`
 * clears `.apm/` at the end of a session and the list has to outlive that.
 */
export const WORKER_DENY_FILE = '.claude/worker-deny.json';

/**
 * Review lens agents installed by the bundle.
 */
const LENS_AGENT = /^\.claude\/agents\/(apm-lens-[^/]+)\.md$/;

/**
 * Hook script paths inside a hook command.
 */
const HOOK_SCRIPT = /\.claude\/[^\s"'$]+\.sh/g;

/**
 * Reads a JSON file that is expected to hold an object or array.
 *
 * @param {string} root - Directory the file is relative to.
 * @param {string} file - Project-relative path, used in errors.
 * @param {string} kind - 'object' or 'array'.
 * @returns {Promise<Object|Array|null>} Parsed value, or null when absent.
 * @throws {CLIError} When the file is not readable JSON of that kind.
 */
async function readJsonFile(root, file, kind) {
  const target = path.join(root, file);
  if (!(await fs.pathExists(target))) return null;

  try {
    const parsed = JSON.parse(await fs.readFile(target, 'utf8'));
    const ok = kind === 'array'
      ? Array.isArray(parsed)
      : parsed && typeof parsed === 'object' && !Array.isArray(parsed);
    if (!ok) throw new Error(`expected a JSON ${kind}`);
    return parsed;
  } catch (err) {
    throw CLIError.settingsUnreadable(file, err.message);
  }
}

/**
 * Collects every string stored under a `command` key, at any depth.
 *
 * @param {*} node - Parsed settings or a part of it.
 * @param {string[]} [found=[]] - Accumulator.
 * @returns {string[]} Hook commands.
 */
function collectCommands(node, found = []) {
  if (Array.isArray(node)) {
    for (const item of node) collectCommands(item, found);
  } else if (node && typeof node === 'object') {
    for (const [key, value] of Object.entries(node)) {
      if (key === 'command' && typeof value === 'string') {
        found.push(value);
      } else {
        collectCommands(value, found);
      }
    }
  }
  return found;
}

/**
 * Lists the hook scripts a settings document runs.
 *
 * @param {Object|null} settings - Parsed settings.
 * @returns {string[]} Project-relative script paths.
 */
function hookScripts(settings) {
  const scripts = [];
  for (const command of collectCommands(settings)) {
    for (const match of command.match(HOOK_SCRIPT) ?? []) scripts.push(match);
  }
  return scripts;
}

/**
 * Lists the files the installation put under an assistant's directory.
 *
 * Entries under `.apm/` are project state, not bundle: the worktree reaches
 * the shared `.apm/` through its mailbox, which the dispatch procedure fills
 * on its own, so they are not copied here.
 *
 * @param {Object} metadata - Workspace metadata.
 * @returns {string[]} Project-relative paths.
 */
function bundleFiles(metadata) {
  const files = [];
  for (const entries of Object.values(metadata.installedFiles ?? {})) {
    for (const file of entries) {
      if (!file.startsWith('.apm/')) files.push(file);
    }
  }
  return files;
}

/**
 * Copies a file into the worktree unless the worktree already has it.
 *
 * @param {string} root - Project root.
 * @param {string} worktree - Worktree path.
 * @param {string} file - Project-relative path.
 * @returns {Promise<'copied'|'present'|'absent'>} What happened.
 */
async function place(root, worktree, file) {
  const to = path.join(worktree, file);
  if (await fs.pathExists(to)) return 'present';

  const from = path.join(root, file);
  if (!(await fs.pathExists(from))) return 'absent';

  await fs.ensureDir(path.dirname(to));
  await fs.copy(from, to);
  return 'copied';
}

/**
 * Adds rules to the worktree's local settings deny list.
 *
 * Only `permissions.deny` is touched. Rules already there stay where they
 * are, and a rule already present is not added again.
 *
 * @param {string} worktree - Worktree path.
 * @param {string[]} rules - Rules to ensure.
 * @returns {Promise<string[]>} Rules that were added.
 * @throws {CLIError} When the worktree's file is not readable JSON.
 */
async function denyRules(worktree, rules) {
  const settings = (await readJsonFile(worktree, LOCAL_SETTINGS, 'object')) ?? {};
  const permissions = settings.permissions ?? {};
  const deny = permissions.deny ?? [];
  if (typeof permissions !== 'object' || Array.isArray(permissions) || !Array.isArray(deny)) {
    throw CLIError.settingsUnreadable(LOCAL_SETTINGS, 'permissions.deny is not a list');
  }

  const added = [...new Set(rules)].filter(rule => !deny.includes(rule));
  if (!added.length) return [];

  const merged = { ...settings, permissions: { ...permissions, deny: [...deny, ...added] } };
  const target = path.join(worktree, LOCAL_SETTINGS);
  await fs.ensureDir(path.dirname(target));
  await fs.writeFile(target, `${JSON.stringify(merged, null, 2)}\n`, 'utf8');
  return added;
}

/**
 * Fills a Task worktree.
 *
 * @param {string} root - Project root, the directory holding `.apm/metadata.json`.
 * @param {string} target - Task worktree path.
 * @returns {Promise<{copied: string[], denied: string[]}>} Files copied and deny rules added.
 * @throws {CLIError} When the worktree is not usable, a settings file is not
 *   readable, or files are still missing after the fill.
 */
export async function fillWorktree(root, target) {
  const worktree = path.resolve(root, target);

  if (!(await fs.pathExists(path.join(root, METADATA_FILE)))) throw CLIError.notInitialized();
  if (!(await fs.pathExists(worktree))) throw CLIError.worktreeInvalid(target, 'no such directory');
  if (path.resolve(root) === worktree) {
    throw CLIError.worktreeInvalid(target, 'it is the project root, not a Task worktree');
  }
  if (!(await fs.pathExists(path.join(worktree, '.git')))) {
    throw CLIError.worktreeInvalid(target, 'it is not a git worktree (no .git entry)');
  }

  const metadata = await readJsonFile(root, METADATA_FILE, 'object');
  const bundle = bundleFiles(metadata);

  // Read both inputs before changing anything, so an unreadable file stops the
  // fill with the worktree as it was.
  const workerDeny = (await readJsonFile(root, WORKER_DENY_FILE, 'array')) ?? [];
  const missing = [];
  const copied = [];

  for (const file of [...bundle, ...SETTINGS_FILES, ...RULES_FILES]) {
    const outcome = await place(root, worktree, file);
    if (outcome === 'copied') copied.push(file);
    if (outcome === 'absent' && bundle.includes(file)) missing.push(file);
  }

  // Hook scripts come from the settings as the worktree now holds them, so a
  // project's own hooks are covered as well as the bundle's.
  const settings = [];
  for (const file of SETTINGS_FILES) settings.push(await readJsonFile(worktree, file, 'object'));
  for (const script of new Set(settings.flatMap(hookScripts))) {
    const outcome = await place(root, worktree, script);
    if (outcome === 'copied') copied.push(script);
    if (outcome === 'absent') missing.push(script);
  }

  const lenses = bundle
    .map(file => LENS_AGENT.exec(file)?.[1])
    .filter(Boolean)
    .map(name => `Agent(${name})`);
  // A settings.local.json the deny merge creates is a file the fill put there,
  // so it is reported with the copies: the dispatch procedure excludes those
  // from git, and an unreported one would leave the worktree dirty.
  const hadLocal = await fs.pathExists(path.join(worktree, LOCAL_SETTINGS));
  const denied = await denyRules(worktree, [...lenses, ...workerDeny]);
  if (denied.length && !hadLocal) copied.push(LOCAL_SETTINGS);

  const unique = [...new Set(missing)];
  if (unique.length) throw CLIError.worktreeIncomplete(target, unique);

  return { copied, denied };
}

export default { fillWorktree, WORKER_DENY_FILE };
