/**
 * Tests for the after-compaction notice hook.
 *
 * The script is executed as the platform executes it: the SessionStart payload
 * arrives on stdin and the notice, when there is one, is JSON on stdout. The
 * transcripts are fixtures shaped like the records Claude Code writes, so the
 * patterns that decide whether the session held a role are exercised against
 * the real structure.
 */

import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import { spawnSync } from 'child_process';
import fs from 'fs-extra';
import os from 'os';
import path from 'path';
import { fileURLToPath } from 'url';

const testDir = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(testDir, '..', '..');
const hook = path.join(repoRoot, 'templates', 'hooks', 'apm-after-compact.sh');
const fixtures = path.join(repoRoot, 'test', 'fixtures', 'transcripts');

let scratch;

/**
 * Runs the hook against a payload and returns what it printed.
 *
 * @param {Object} payload - The SessionStart payload.
 * @returns {{status: number, stdout: string}} Exit status and stdout.
 */
function runHook(payload) {
  const result = spawnSync('sh', [hook], {
    input: JSON.stringify({
      session_id: 'test-session',
      hook_event_name: 'SessionStart',
      source: 'compact',
      ...payload
    }),
    encoding: 'utf8'
  });
  return { status: result.status, stdout: result.stdout };
}

/** Writes a one-record transcript and returns its path. */
async function transcriptWith(record) {
  return transcriptOf('session', [record]);
}

/** Writes a transcript of several records under the scratch project directory. */
async function transcriptOf(name, records) {
  const file = path.join(scratch, `${name}.jsonl`);
  await fs.outputFile(file, records.map((record) => `${JSON.stringify(record)}\n`).join(''));
  return file;
}

/** The notice text the hook printed, or null when it printed nothing. */
function noticeFor(transcript) {
  const { status, stdout } = runHook({ transcript_path: transcript });
  expect(status).toBe(0);
  return stdout === '' ? null : JSON.parse(stdout).hookSpecificOutput.additionalContext;
}

const prompt = (content, uuid = 'p1') => ({
  parentUuid: null,
  isSidechain: false,
  type: 'user',
  message: { role: 'user', content },
  uuid
});

const bash = (command, uuid = 'b1') => ({
  type: 'assistant',
  message: {
    role: 'assistant',
    content: [{ type: 'tool_use', id: `toolu_${uuid}`, name: 'Bash', input: { command, description: 'x' } }]
  },
  uuid
});

const typedRole = (role, uuid = 'u1') => ({
  type: 'user',
  message: {
    role: 'user',
    content: `<command-message>${role}</command-message>\n<command-name>/${role}</command-name>`
  },
  uuid
});

const reply = (uuid) => ({
  type: 'assistant',
  message: { role: 'assistant', content: [{ type: 'text', text: 'Working.' }] },
  uuid
});

/**
 * The head of a continuation file as Claude Code writes it: session records,
 * then the compact_boundary inherited from the parent, linked to the parent's
 * last record by logicalParentUuid, then the preserved messages.
 */
const continuationHead = (parentUuid) => [
  { type: 'session-owner', sessionId: 'next' },
  {
    parentUuid: null,
    logicalParentUuid: parentUuid,
    isSidechain: false,
    type: 'system',
    subtype: 'compact_boundary',
    content: 'Conversation compacted',
    compactMetadata: { trigger: 'auto', precomputed: true },
    uuid: `boundary-${parentUuid}`
  },
  { type: 'attachment', uuid: `attachment-${parentUuid}` }
];

beforeEach(async () => {
  scratch = await fs.mkdtemp(path.join(os.tmpdir(), 'apm-compact-test-'));
});

afterEach(async () => {
  await fs.remove(scratch);
});

describe('after-compaction notice: a session that held a role', () => {
  it('adds the recovery notice as additional context', () => {
    const { status, stdout } = runHook({
      transcript_path: path.join(fixtures, 'with-role.jsonl')
    });

    expect(status).toBe(0);
    const output = JSON.parse(stdout);
    expect(output.hookSpecificOutput.hookEventName).toBe('SessionStart');
    expect(output.hookSpecificOutput.additionalContext).toContain(
      '.claude/skills/apm.recover/SKILL.md'
    );
  });

  it.each(['apm.plan', 'apm.manage', 'apm.work'])('recognises a typed %s', async (role) => {
    const transcript = await transcriptWith({
      type: 'user',
      message: {
        role: 'user',
        content: `<command-message>${role}</command-message>\n<command-name>/${role}</command-name>`
      }
    });

    const { status, stdout } = runHook({ transcript_path: transcript });

    expect(status).toBe(0);
    expect(stdout).toContain('additionalContext');
  });

  it('recognises a Skill tool call for a role', async () => {
    const transcript = await transcriptWith({
      type: 'assistant',
      message: {
        role: 'assistant',
        content: [{ type: 'tool_use', id: 'toolu_01', name: 'Skill', input: { skill: 'apm.work' } }]
      }
    });

    expect(runHook({ transcript_path: transcript }).stdout).toContain('additionalContext');
  });

  it('recognises a read of the installed role SKILL.md', async () => {
    const transcript = await transcriptWith({
      type: 'assistant',
      message: {
        role: 'assistant',
        content: [
          {
            type: 'tool_use',
            id: 'toolu_01',
            name: 'Read',
            input: { file_path: '/work/parcel-app/.claude/skills/apm.plan/SKILL.md' }
          }
        ]
      }
    });

    expect(runHook({ transcript_path: transcript }).stdout).toContain('additionalContext');
  });
});

describe('after-compaction notice: nothing to say', () => {
  it('prints nothing for a transcript without a role', () => {
    const { status, stdout } = runHook({
      transcript_path: path.join(fixtures, 'without-role.jsonl')
    });

    expect(status).toBe(0);
    expect(stdout).toBe('');
  });

  it('prints nothing for a Skill call that is not a role', async () => {
    const transcript = await transcriptWith({
      type: 'assistant',
      message: {
        role: 'assistant',
        content: [{ type: 'tool_use', id: 'toolu_01', name: 'Skill', input: { skill: 'apm.recover' } }]
      }
    });

    expect(runHook({ transcript_path: transcript }).stdout).toBe('');
  });

  it('prints nothing without a transcript path', () => {
    const { status, stdout } = runHook({});

    expect(status).toBe(0);
    expect(stdout).toBe('');
  });

  it('prints nothing for a transcript that does not exist', () => {
    const { status, stdout } = runHook({ transcript_path: path.join(scratch, 'missing.jsonl') });

    expect(status).toBe(0);
    expect(stdout).toBe('');
  });

  it('prints nothing for a transcript that cannot be read', async () => {
    const transcript = path.join(scratch, 'locked.jsonl');
    await fs.outputFile(
      transcript,
      '{"type":"user","message":{"role":"user","content":"<command-message>apm.work</command-message>"}}\n'
    );
    await fs.chmod(transcript, 0o000);

    const { status, stdout } = runHook({ transcript_path: transcript });

    expect(status).toBe(0);
    expect(stdout).toBe('');
  });

  it('exits 0 on a payload that is not JSON', () => {
    const result = spawnSync('sh', [hook], { input: 'not json', encoding: 'utf8' });

    expect(result.status).toBe(0);
    expect(result.stdout).toBe('');
  });
});

describe('after-compaction notice: what it says', () => {
  it('gives a coordinator the three dispatch rules and the recovery path', async () => {
    const text = noticeFor(await transcriptOf('manager', [typedRole('apm.manage')]));

    expect(text).toContain('.claude/skills/apm.recover/SKILL.md');
    expect(text).toMatch(/rereads the assignment step .* before it writes any Task Bus/);
    expect(text).toContain('written only with the Write or Edit tool');
    expect(text).toMatch(/amendment or added scope for a live Task goes only into that Task's task\.md/);
    expect(text).toContain('a message to the Worker only points to that file');
  });

  it('tells a Worker to reread its Task Prompt', async () => {
    const text = noticeFor(await transcriptOf('worker', [typedRole('apm.work')]));

    expect(text).toContain('.claude/skills/apm.recover/SKILL.md');
    expect(text).toMatch(/Worker rereads its Task Prompt/);
    expect(text).not.toContain('Write or Edit tool');
  });

  it('points a Planner at its own skill', async () => {
    const text = noticeFor(await transcriptOf('planner', [typedRole('apm.plan')]));

    expect(text).toContain('.claude/skills/apm.recover/SKILL.md');
    expect(text).toContain('.claude/skills/apm.plan/SKILL.md');
  });

  it('treats a session that shows both a coordinator and a Worker role as the coordinator', async () => {
    const text = noticeFor(
      await transcriptOf('mixed', [typedRole('apm.manage'), bash('cat .claude/skills/apm.work/SKILL.md')])
    );

    expect(text).toContain('Write or Edit tool');
  });

  it.each(['apm.plan', 'apm.manage', 'apm.work'])('words the %s notice as statements of fact', async (role) => {
    const text = noticeFor(await transcriptOf('fact', [typedRole(role)]));

    expect(text).not.toMatch(/\b(you|your|must|before answering)\b/i);
    expect(text).not.toMatch(/(^|\. )(Read|Follow|Reread|Write|Run)\b/);
  });

  it('keeps the notice short', async () => {
    const text = noticeFor(await transcriptOf('length', [typedRole('apm.manage')]));

    expect(text.length).toBeLessThan(700);
  });
});

describe('after-compaction notice: a Worker launched from a cockpit', () => {
  it.each([
    ['cat', 'cat .claude/skills/apm.work/SKILL.md'],
    ['cat after cd', 'cd /work/parcel-app && cat .claude/skills/apm.work/SKILL.md'],
    ['less', 'less /work/parcel-app/.claude/skills/apm.work/SKILL.md'],
    ['head on a later line', 'ls .claude/skills\nhead -n 80 .claude/skills/apm.work/SKILL.md'],
    ['cat of several files', 'cat .apm/bus/parcel-agent/task.md .claude/skills/apm.work/SKILL.md']
  ])('recognises a Bash read with %s', async (_name, command) => {
    expect(noticeFor(await transcriptOf('bash-read', [bash(command)]))).toMatch(/Worker rereads/);
  });

  it('recognises a first prompt that names the role SKILL.md', async () => {
    const transcript = await transcriptOf('launch', [
      { type: 'permission-mode', permissionMode: 'auto' },
      prompt(
        'A Task is available at .apm/bus/parcel-agent/task.md. Start your role by reading the file .claude/skills/apm.work/SKILL.md.'
      ),
      reply('a1')
    ]);

    expect(noticeFor(transcript)).toMatch(/Worker rereads/);
  });

  it('skips meta records and tool results when finding the first prompt', async () => {
    const transcript = await transcriptOf('launch-meta', [
      { ...prompt('<local-command-caveat>Caveat</local-command-caveat>', 'm1'), isMeta: true },
      prompt('Start your role by reading the file .claude/skills/apm.work/SKILL.md.', 'p2')
    ]);

    expect(noticeFor(transcript)).toMatch(/Worker rereads/);
  });

  it('ignores a later prompt that only mentions the role SKILL.md', async () => {
    const transcript = await transcriptOf('later-mention', [
      prompt('Fix the typo in the parcel router.'),
      reply('a1'),
      prompt('Also look at .claude/skills/apm.work/SKILL.md and tell me what it says.', 'p2')
    ]);

    expect(noticeFor(transcript)).toBeNull();
  });

  it.each([
    ['grep for the word cat', 'grep -n cat .claude/skills/apm.work/SKILL.md'],
    ['a reader name inside a word', 'concat .claude/skills/apm.work/SKILL.md'],
    ['ls', 'ls -la .claude/skills/apm.work/SKILL.md'],
    ['a skill that is not a role', 'cat .claude/skills/apm.recover/SKILL.md'],
    ['sed -n', "sed -n '1,200p' .claude/skills/apm.work/SKILL.md"],
    ['sed -i', "sed -i '' 's/old/new/' .claude/skills/apm.work/SKILL.md"],
    ['a commit message that names it', 'git commit -m "Tighten .claude/skills/apm.work/SKILL.md"'],
    ['a reader of another file before a separator', 'cat notes.txt && vim .claude/skills/apm.work/SKILL.md']
  ])('ignores a Bash command that is %s', async (_name, command) => {
    expect(noticeFor(await transcriptOf('bash-other', [bash(command)]))).toBeNull();
  });
});

describe('after-compaction notice: a continuation transcript', () => {
  it('finds the role in the parent transcript', async () => {
    await transcriptOf('parent', [typedRole('apm.manage', 'u1'), reply('a1'), reply('a2')]);
    const child = await transcriptOf('child', [...continuationHead('a2'), reply('a3')]);

    expect(noticeFor(child)).toContain('Write or Edit tool');
  });

  it('follows a chain of continuations', async () => {
    await transcriptOf('first', [bash('cat .claude/skills/apm.work/SKILL.md', 'b1'), reply('a1')]);
    await transcriptOf('second', [...continuationHead('a1'), reply('a2')]);
    const third = await transcriptOf('third', [...continuationHead('a2'), reply('a3')]);

    expect(noticeFor(third)).toMatch(/Worker rereads/);
  });

  it('prints nothing when no file in the chain holds a role', async () => {
    await transcriptOf('parent', [prompt('Rename the courier table.'), reply('a1')]);
    const child = await transcriptOf('child', [...continuationHead('a1'), reply('a2')]);

    expect(noticeFor(child)).toBeNull();
  });

  it('prints nothing when the parent is not in the project directory', async () => {
    const child = await transcriptOf('orphan', [...continuationHead('gone'), reply('a2')]);

    expect(noticeFor(child)).toBeNull();
  });

  it('does not treat a session compacted in place as a continuation', async () => {
    // A boundary after the session's own conversation links back into the same
    // session. A sibling that happens to hold that uuid and a role says nothing
    // about this session.
    const own = await transcriptOf('own', [
      prompt('Rename the courier table.', 'p1'),
      reply('a1'),
      { type: 'system', subtype: 'compact_boundary', logicalParentUuid: 'a1', uuid: 'boundary' },
      reply('a2')
    ]);
    await transcriptOf('sibling', [typedRole('apm.manage', 'u9'), reply('a1')]);

    expect(noticeFor(own)).toBeNull();
  });

  it('stops on a chain that loops back on itself', async () => {
    await transcriptOf('loop-a', [...continuationHead('b1'), reply('a1')]);
    const b = await transcriptOf('loop-b', [...continuationHead('a1'), reply('b1')]);

    expect(noticeFor(b)).toBeNull();
  });
});

/** The record Claude Code writes for an earlier notice of this hook. */
const earlierNotice = (text, uuid) => ({
  type: 'attachment',
  attachment: {
    type: 'hook_additional_context',
    content: [
      'The full conversation from before this compaction is kept in the transcript file.',
      text
    ],
    hookName: 'SessionStart',
    hookEvent: 'SessionStart'
  },
  uuid
});

describe('after-compaction notice: its own earlier notice', () => {
  it('reads the role from an earlier notice in the same transcript', async () => {
    const coordinator = await transcriptOf('earlier', [
      earlierNotice(
        'The context of this session was compacted. The APM recovery procedure is in .claude/skills/apm.recover/SKILL.md; it is read as a file because the model cannot invoke that skill. In APM, the coordinator rereads the assignment step after a compaction and writes the Task Bus only with the Write or Edit tool.',
        'n1'
      )
    ]);

    expect(noticeFor(coordinator)).toContain('Write or Edit tool');
  });

  it('resolves a chain of seven continuations through the nearest earlier notice', async () => {
    // The role record sits far back; each continuation carries the notice of
    // the compaction that opened it.
    await transcriptOf('c0', [bash('cat .claude/skills/apm.work/SKILL.md', 'b0'), reply('a0')]);
    const workerNotice =
      'The context of this session was compacted. The APM recovery procedure is in .claude/skills/apm.recover/SKILL.md; it is read as a file because the model cannot invoke that skill. In APM, a Worker rereads its Task Prompt, in its Task Bus .apm/bus/<agent>/task.md, before it continues the Task.';
    let last;
    for (let i = 1; i <= 7; i++) {
      last = await transcriptOf(`c${i}`, [
        ...continuationHead(`a${i - 1}`),
        earlierNotice(workerNotice, `n${i}`),
        reply(`a${i}`)
      ]);
    }
    const next = await transcriptOf('c8', [...continuationHead('a7'), reply('a8')]);

    expect(noticeFor(last)).toMatch(/Worker rereads/);
    expect(noticeFor(next)).toMatch(/Worker rereads/);
  });

  it('ignores the notice text quoted outside its own record', async () => {
    const transcript = await transcriptOf('quoted', [
      prompt('Why does the hook say "In APM, a Worker rereads its Task Prompt"?'),
      reply('a1')
    ]);

    expect(noticeFor(transcript)).toBeNull();
  });
});

describe('after-compaction notice: the first prompt after a summary', () => {
  it('does not take a compaction summary for the first prompt', async () => {
    const transcript = await transcriptOf('summary', [
      ...continuationHead('gone'),
      {
        ...prompt('This session continues an earlier one. It read .claude/skills/apm.work/SKILL.md.', 's1'),
        isCompactSummary: true
      },
      reply('a1')
    ]);

    expect(noticeFor(transcript)).toBeNull();
  });
});
