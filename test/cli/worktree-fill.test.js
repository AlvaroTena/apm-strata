/**
 * Tests for filling a Task worktree.
 *
 * An in-memory tree stands in for the filesystem. What matters most is what
 * the fill leaves alone: files the worktree already has, and every settings
 * key other than the deny list.
 */

import { describe, it, expect, vi, beforeEach } from 'vitest';

let files = new Map();

const fsDouble = {
  // A directory exists when something lives under it.
  pathExists: vi.fn(async target => files.has(target) || [...files.keys()].some(key => key.startsWith(`${target}/`))),
  readFile: vi.fn(async target => {
    if (!files.has(target)) throw new Error(`ENOENT: ${target}`);
    return files.get(target);
  }),
  writeFile: vi.fn(async (target, content) => {
    files.set(target, content);
  }),
  copy: vi.fn(async (from, to) => {
    files.set(to, files.get(from));
  }),
  ensureDir: vi.fn(async () => {})
};

vi.mock('fs-extra', () => ({ ...fsDouble, default: fsDouble }));

const { fillWorktree, WORKER_DENY_FILE } = await import('../../src/services/worktree.js');
const { CLIError, CLIErrorCode } = await import('../../src/core/errors.js');

const ROOT = '/tmp/apm-fill-project';
const WT = '/tmp/apm-fill-project/.claude/worktrees/build-agent-1.2';

const LENSES = ['acceptance', 'adversarial', 'edge-case', 'editorial', 'verification-gap'].map(
  name => `apm-lens-${name}`
);
const BUNDLE = [
  '.claude/skills/apm.work/SKILL.md',
  '.claude/apm-guides/task-execution.md',
  '.claude/apm-hooks/apm-dispatch-gate.sh',
  '.claude/apm-hooks/apm-after-compact.sh',
  '.claude/agents/apm-archive-explorer.md',
  ...LENSES.map(name => `.claude/agents/${name}.md`)
];
const GATE_SETTINGS = {
  hooks: {
    PreToolUse: [
      {
        matcher: 'Write|Edit|Bash',
        hooks: [{ type: 'command', command: 'sh "$CLAUDE_PROJECT_DIR/.claude/apm-hooks/apm-dispatch-gate.sh"' }]
      }
    ],
    SessionStart: [
      {
        matcher: 'compact',
        hooks: [{ type: 'command', command: 'sh "$CLAUDE_PROJECT_DIR/.claude/apm-hooks/apm-after-compact.sh"' }]
      }
    ]
  }
};

const at = (dir, file) => `${dir}/${file}`;

function put(dir, file, content) {
  files.set(at(dir, file), typeof content === 'string' ? content : `${JSON.stringify(content, null, 2)}\n`);
}

function read(dir, file) {
  return JSON.parse(files.get(at(dir, file)));
}

/**
 * A project with the bundle installed, settings declaring its hooks, and a
 * Rules file; and an empty worktree beside it.
 */
function seed({ installed = BUNDLE, settings = GATE_SETTINGS } = {}) {
  put(ROOT, '.apm/metadata.json', {
    installedFiles: { claude: installed, _apm: ['.apm/plan.md'] }
  });
  for (const file of installed) put(ROOT, file, `content of ${file}`);
  put(ROOT, '.apm/plan.md', 'plan');
  put(ROOT, '.claude/settings.json', settings);
  put(ROOT, 'CLAUDE.md', 'rules');
  put(WT, '.git', 'gitdir: elsewhere');
}

beforeEach(() => {
  files = new Map();
  vi.clearAllMocks();
});

describe('fillWorktree on an empty worktree', () => {
  it('copies the bundle, the settings and the Rules file', async () => {
    seed();

    const { copied } = await fillWorktree(ROOT, WT);

    for (const file of [...BUNDLE, '.claude/settings.json', 'CLAUDE.md']) {
      expect(files.get(at(WT, file))).toBe(files.get(at(ROOT, file)));
      expect(copied).toContain(file);
    }
  });

  it('copies settings.local.json and CLAUDE.local.md when the project has them', async () => {
    seed();
    put(ROOT, '.claude/settings.local.json', { env: { A: '1' } });
    put(ROOT, 'CLAUDE.local.md', 'local rules');

    await fillWorktree(ROOT, WT);

    expect(files.get(at(WT, 'CLAUDE.local.md'))).toBe('local rules');
    expect(read(WT, '.claude/settings.local.json').env).toEqual({ A: '1' });
  });

  it('leaves the shared .apm state to the mailbox', async () => {
    seed();

    await fillWorktree(ROOT, WT);

    expect(files.has(at(WT, '.apm/plan.md'))).toBe(false);
    expect(files.has(at(WT, '.apm/metadata.json'))).toBe(false);
  });

  it('copies a hook script the settings name that the bundle does not ship', async () => {
    seed({
      settings: {
        hooks: {
          PostToolUse: [{ hooks: [{ type: 'command', command: 'sh "$CLAUDE_PROJECT_DIR/.claude/hooks/project-lint.sh"' }] }]
        }
      }
    });
    put(ROOT, '.claude/hooks/project-lint.sh', 'lint');

    await fillWorktree(ROOT, WT);

    expect(files.get(at(WT, '.claude/hooks/project-lint.sh'))).toBe('lint');
  });
});

describe('fillWorktree with a hook script missing', () => {
  it('fails and names the script a settings file declares but nowhere exists', async () => {
    seed({
      settings: {
        hooks: {
          PostToolUse: [{ hooks: [{ type: 'command', command: 'sh "$CLAUDE_PROJECT_DIR/.claude/hooks/gone.sh"' }] }]
        }
      }
    });

    const err = await fillWorktree(ROOT, WT).catch(e => e);

    expect(err).toBeInstanceOf(CLIError);
    expect(err.code).toBe(CLIErrorCode.WORKTREE_INCOMPLETE);
    expect(err.message).toContain('.claude/hooks/gone.sh');
  });

  it('names every missing file at once, bundle files included', async () => {
    seed();
    files.delete(at(ROOT, '.claude/apm-hooks/apm-dispatch-gate.sh'));
    files.delete(at(ROOT, '.claude/apm-guides/task-execution.md'));

    const err = await fillWorktree(ROOT, WT).catch(e => e);

    expect(err.code).toBe(CLIErrorCode.WORKTREE_INCOMPLETE);
    expect(err.context.missing).toEqual(
      expect.arrayContaining([
        '.claude/apm-hooks/apm-dispatch-gate.sh',
        '.claude/apm-guides/task-execution.md'
      ])
    );
    expect(err.context.missing).toHaveLength(2);
  });
});

describe('fillWorktree deny rules', () => {
  it('denies every installed lens by its exact name', async () => {
    seed();

    const { denied } = await fillWorktree(ROOT, WT);

    const deny = read(WT, '.claude/settings.local.json').permissions.deny;
    for (const name of LENSES) expect(deny).toContain(`Agent(${name})`);
    expect(denied).toHaveLength(LENSES.length);
    expect(deny.some(rule => rule.includes('*'))).toBe(false);
    expect(deny).not.toContain('Agent(apm-archive-explorer)');
  });

  it('reports a settings.local.json it had to create among the copies', async () => {
    seed();

    const { copied } = await fillWorktree(ROOT, WT);

    expect(copied).toContain('.claude/settings.local.json');
  });

  it('adds the entries of the project deny list', async () => {
    seed();
    put(ROOT, WORKER_DENY_FILE, ['Bash(git push:*)']);

    await fillWorktree(ROOT, WT);

    expect(read(WT, '.claude/settings.local.json').permissions.deny).toContain('Bash(git push:*)');
  });

  it('keeps existing deny rules and every other settings key', async () => {
    seed();
    put(ROOT, '.claude/settings.local.json', {
      model: 'sonnet',
      permissions: { allow: ['Read'], deny: ['Bash(rm:*)'], defaultMode: 'acceptEdits' },
      env: { A: '1' }
    });

    await fillWorktree(ROOT, WT);

    const local = read(WT, '.claude/settings.local.json');
    expect(local.model).toBe('sonnet');
    expect(local.env).toEqual({ A: '1' });
    expect(local.permissions.allow).toEqual(['Read']);
    expect(local.permissions.defaultMode).toBe('acceptEdits');
    expect(local.permissions.deny[0]).toBe('Bash(rm:*)');
    expect(local.permissions.deny).toContain('Agent(apm-lens-edge-case)');
  });

  it('merges into a settings.local.json the worktree already has', async () => {
    seed();
    put(WT, '.claude/settings.local.json', { permissions: { deny: ['Bash(rm:*)'] }, theme: 'dark' });

    await fillWorktree(ROOT, WT);

    const local = read(WT, '.claude/settings.local.json');
    expect(local.theme).toBe('dark');
    expect(local.permissions.deny).toHaveLength(1 + LENSES.length);
  });

  it('refuses an unreadable settings.local.json and leaves it alone', async () => {
    seed();
    put(WT, '.claude/settings.local.json', '{ not json');

    const err = await fillWorktree(ROOT, WT).catch(e => e);

    expect(err.code).toBe(CLIErrorCode.SETTINGS_UNREADABLE);
    expect(files.get(at(WT, '.claude/settings.local.json'))).toBe('{ not json');
  });
});

describe('fillWorktree run twice', () => {
  it('is a no-op the second time', async () => {
    seed();
    put(ROOT, WORKER_DENY_FILE, ['Bash(git push:*)']);

    await fillWorktree(ROOT, WT);
    const after = new Map(files);
    fsDouble.writeFile.mockClear();
    fsDouble.copy.mockClear();

    const second = await fillWorktree(ROOT, WT);

    expect(second).toEqual({ copied: [], denied: [] });
    expect(fsDouble.writeFile).not.toHaveBeenCalled();
    expect(fsDouble.copy).not.toHaveBeenCalled();
    expect(files).toEqual(after);
    const deny = read(WT, '.claude/settings.local.json').permissions.deny;
    expect(new Set(deny).size).toBe(deny.length);
  });

  it('does not overwrite a file the worktree got from git', async () => {
    seed();
    put(WT, '.claude/settings.json', { tracked: true });

    await fillWorktree(ROOT, WT);

    expect(read(WT, '.claude/settings.json')).toEqual({ tracked: true });
  });
});

describe('fillWorktree preconditions', () => {
  it('requires an installation', async () => {
    put(WT, '.git', 'gitdir: elsewhere');

    const err = await fillWorktree(ROOT, WT).catch(e => e);

    expect(err.code).toBe(CLIErrorCode.NOT_INITIALIZED);
  });

  it('rejects a path that does not exist', async () => {
    seed();
    files.delete(at(WT, '.git'));

    const err = await fillWorktree(ROOT, '/tmp/apm-fill-project/nowhere').catch(e => e);

    expect(err.code).toBe(CLIErrorCode.WORKTREE_INVALID);
  });

  it('rejects a directory that is not a git worktree', async () => {
    seed();
    files.delete(at(WT, '.git'));
    put(WT, 'README.md', 'x');

    const err = await fillWorktree(ROOT, WT).catch(e => e);

    expect(err.code).toBe(CLIErrorCode.WORKTREE_INVALID);
  });
});
