/**
 * Tests for the dispatch gate hook.
 *
 * The script is executed as the platform executes it: the PreToolUse payload
 * arrives on stdin and the verdict is the exit status, with the reason on
 * stderr. Each case builds its own project tree in a temporary directory, so
 * no repository path is read or written.
 */

import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import { execFileSync } from 'child_process';
import fs from 'fs-extra';
import os from 'os';
import path from 'path';
import { fileURLToPath } from 'url';

const testDir = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(testDir, '..', '..');
const gate = path.join(repoRoot, 'templates', 'hooks', 'apm-dispatch-gate.sh');

const TASK_PROMPT = `---
stage: 2
task: 9
agent: review-agent
log_path: ".apm/memory/stage-02/task-02-09.log.md"
has_dependencies: true
---

# Task 2.9: Coordinator skill hooks

Implement the hook scripts and the frontmatter fragment that declares them.

## Spec Deltas

none - builds the settings screen from scratch
`;

const TRACKER = `# Project Tracker

## Deferred

| Item | Origin task | Blocked tasks | Status |
| ---- | ----------- | ------------- | ------ |
| Retire the legacy parcel router | 1.4 | 2.9, 3.1 | open |
| Split the courier settings file | 1.7 | 4.2 | open |
| Rename the dispatch metrics table | 2.1 | 2.9 | done |
`;

let project;

/**
 * Runs the gate against a payload and returns its verdict.
 *
 * @param {Object} toolInput - The tool_input object the payload carries.
 * @param {string} toolName - The tool being gated.
 * @param {{cwd?: string, projectDir?: string, pathPrefix?: string}} options -
 *   The payload's working directory (the project by default), the
 *   CLAUDE_PROJECT_DIR to run under (unset by default, whatever the surrounding
 *   environment holds), and a directory put first on PATH.
 * @returns {{status: number, stderr: string}} Exit status and reason.
 */
function runGate(toolInput, toolName = 'Write', options = {}) {
  const payload = JSON.stringify({
    session_id: 'test-session',
    cwd: options.cwd ?? project,
    hook_event_name: 'PreToolUse',
    tool_name: toolName,
    tool_input: toolInput
  });

  try {
    const env = { ...process.env };
    delete env.CLAUDE_PROJECT_DIR;
    if (options.projectDir) env.CLAUDE_PROJECT_DIR = options.projectDir;
    if (options.pathPrefix) env.PATH = `${options.pathPrefix}${path.delimiter}${env.PATH}`;
    execFileSync('sh', [gate], { input: payload, encoding: 'utf8', stdio: 'pipe', env });
    return { status: 0, stderr: '' };
  } catch (error) {
    return { status: error.status, stderr: error.stderr ?? '' };
  }
}

/** Writes a checklist whose single box is unchecked or checked. */
async function writeChecklist(checked) {
  const box = checked ? 'x' : ' ';
  await fs.outputFile(
    path.join(project, '.apm', 'checklists', 'stage-02.md'),
    [
      '# Stage 2 checklist',
      '',
      '- [x] Lens agents reviewed',
      `- [${box}] Bundle snapshot refreshed`,
      ''
    ].join('\n')
  );
}

beforeEach(async () => {
  project = await fs.mkdtemp(path.join(os.tmpdir(), 'apm-gate-test-'));
  await fs.outputFile(path.join(project, '.apm', 'bus', 'review-agent', 'task.md'), '');
});

afterEach(async () => {
  await fs.remove(project);
});

describe('dispatch gate: checklist condition', () => {
  it('blocks a dispatch and names the unchecked item', async () => {
    await writeChecklist(false);

    const { status, stderr } = runGate({
      file_path: path.join(project, '.apm', 'bus', 'review-agent', 'task.md'),
      content: TASK_PROMPT
    });

    expect(status).toBe(2);
    expect(stderr).toContain('Bundle snapshot refreshed');
    expect(stderr).toContain('stage-02.md');
  });

  it('allows a dispatch once every box is checked', async () => {
    await writeChecklist(true);

    const { status } = runGate({
      file_path: path.join(project, '.apm', 'bus', 'review-agent', 'task.md'),
      content: TASK_PROMPT
    });

    expect(status).toBe(0);
  });
});

describe('dispatch gate: deferred condition', () => {
  beforeEach(async () => {
    await writeChecklist(true);
    await fs.outputFile(path.join(project, '.apm', 'tracker.md'), TRACKER);
  });

  it('blocks and names the open item that blocks this task', () => {
    const { status, stderr } = runGate({
      file_path: path.join(project, '.apm', 'bus', 'review-agent', 'task.md'),
      content: TASK_PROMPT
    });

    expect(status).toBe(2);
    expect(stderr).toContain('Retire the legacy parcel router');
    expect(stderr).toContain('Task 2.9');
    // An unexpected block is usually a status word outside the closed set, so
    // the message has to point at the word rather than only at the item.
    expect(stderr).toContain('counts as open unless it reads as');
  });

  it('allows a dispatch when the open item blocks a different task', () => {
    const { status } = runGate({
      file_path: path.join(project, '.apm', 'bus', 'review-agent', 'task.md'),
      content: TASK_PROMPT.replace('task: 9', 'task: 6')
    });

    expect(status).toBe(0);
  });

  it('does not treat the dot in a task identity as a regular expression wildcard', async () => {
    // An item blocking "2-3" must not block Task 2.9 or any other Task whose
    // identity differs only where the dot sits. Written as a range by hand,
    // "2-3" is a plausible entry and matched Task 2.3 before the identity was
    // escaped.
    const rangeTracker = TRACKER.replace('| 2.9, 3.1 | open |', '| 2-9 | open |');
    await fs.outputFile(path.join(project, '.apm', 'tracker.md'), rangeTracker);

    const { status } = runGate({
      file_path: path.join(project, '.apm', 'bus', 'review-agent', 'task.md'),
      content: TASK_PROMPT
    });

    expect(status).toBe(0);
  });

  it('ignores a closed item that names this task', () => {
    const trackerWithOnlyClosed = TRACKER.replace('| 2.9, 3.1 | open |', '| 2.9, 3.1 | done |');
    return fs
      .outputFile(path.join(project, '.apm', 'tracker.md'), trackerWithOnlyClosed)
      .then(() => {
        const { status } = runGate({
          file_path: path.join(project, '.apm', 'bus', 'review-agent', 'task.md'),
          content: TASK_PROMPT
        });

        expect(status).toBe(0);
      });
  });
});

describe('dispatch gate: scope', () => {
  it('never blocks a file that is not a Task Bus message', async () => {
    await writeChecklist(false);

    for (const filePath of [
      path.join(project, '.apm', 'bus', 'review-agent', 'report.md'),
      path.join(project, '.apm', 'tracker.md'),
      path.join(project, 'src', 'index.js'),
      path.join(project, '.apm', 'bus', 'review-agent', 'nested', 'task.md')
    ]) {
      const { status } = runGate({ file_path: filePath, content: TASK_PROMPT });
      expect(status, `${filePath} must not be gated`).toBe(0);
    }
  });
});

describe('dispatch gate: task identity', () => {
  beforeEach(async () => {
    await writeChecklist(true);
    await fs.outputFile(path.join(project, '.apm', 'tracker.md'), TRACKER);
  });

  it('reads the task from the content being written, not from disk', async () => {
    const busFile = path.join(project, '.apm', 'bus', 'review-agent', 'task.md');

    // Disk holds an unblocked Task; the write carries a blocked one. Reading
    // disk would pass the dispatch through.
    await fs.outputFile(busFile, TASK_PROMPT.replace('task: 9', 'task: 6'));

    const { status, stderr } = runGate({ file_path: busFile, content: TASK_PROMPT });

    expect(status).toBe(2);
    expect(stderr).toContain('Retire the legacy parcel router');
  });

  it('reads the task from an Edit replacement string', async () => {
    const { status, stderr } = runGate(
      {
        file_path: path.join(project, '.apm', 'bus', 'review-agent', 'task.md'),
        old_string: '',
        new_string: TASK_PROMPT
      },
      'Edit'
    );

    expect(status).toBe(2);
    expect(stderr).toContain('Retire the legacy parcel router');
  });
});

describe('dispatch gate: spec deltas condition', () => {
  const busFile = () => path.join(project, '.apm', 'bus', 'review-agent', 'task.md');
  const DELTAS_PATH = '.apm/openspec/parcel-router/changes';

  /** Returns the fixture prompt with its Spec Deltas section body replaced. */
  function withDeltas(body) {
    return TASK_PROMPT.replace(
      '## Spec Deltas\n\nnone - builds the settings screen from scratch\n',
      `## Spec Deltas\n\n${body}\n`
    );
  }

  /** Dispatches a prompt with a Write and returns the verdict. */
  function dispatch(content) {
    return runGate({ file_path: busFile(), content });
  }

  it('blocks a prompt without the section and names the heading', () => {
    const { status, stderr } = dispatch(TASK_PROMPT.replace(/## Spec Deltas[\s\S]*$/, ''));

    expect(status).toBe(2);
    expect(stderr).toContain('## Spec Deltas');
    // The message carries both valid forms, so the reader can fix the prompt
    // without opening the guide.
    expect(stderr).toContain('none - <why this Task changes no specification>');
    expect(stderr).toContain('.apm/openspec/<change>/changes');
  });

  it('blocks "none" without a reason', () => {
    for (const body of ['none - ', 'none -', 'none']) {
      const { status, stderr } = dispatch(withDeltas(body));
      expect(status, `"${body}" must block`).toBe(2);
      expect(stderr).toContain('carries no reason');
    }
  });

  it('allows "none" with a reason', () => {
    expect(dispatch(withDeltas('none - builds the settings screen from scratch')).status).toBe(0);
  });

  it('blocks a heading with nothing under it', () => {
    const { status } = dispatch(TASK_PROMPT.replace(/(## Spec Deltas)[\s\S]*$/, '$1\n\n'));

    expect(status).toBe(2);
  });

  it('blocks a first line that is neither form', () => {
    for (const body of ['## Validation', 'see the change folder', '.apm/openspec/changes', 'docs/parcel-router/changes']) {
      const { status } = dispatch(withDeltas(body));
      expect(status, `"${body}" must block`).toBe(2);
    }
  });

  it('blocks a deltas path that does not exist and names it', () => {
    const { status, stderr } = dispatch(withDeltas(DELTAS_PATH));

    expect(status).toBe(2);
    expect(stderr).toContain(`${DELTAS_PATH} does not exist`);
  });

  it('allows a deltas path that exists', async () => {
    await fs.ensureDir(path.join(project, DELTAS_PATH));

    expect(dispatch(withDeltas(DELTAS_PATH)).status).toBe(0);
  });

  it('reads a path in backticks the same as a bare one', async () => {
    const quoted = withDeltas(`\`${DELTAS_PATH}\``);

    expect(dispatch(quoted).status).toBe(2);

    await fs.ensureDir(path.join(project, DELTAS_PATH));

    expect(dispatch(quoted).status).toBe(0);
  });

  it('allows a write that clears the bus', () => {
    expect(dispatch('').status).toBe(0);
  });

  it('blocks an Edit that deletes the section from the prompt on disk', async () => {
    await fs.outputFile(busFile(), TASK_PROMPT);

    const { status, stderr } = runGate(
      {
        file_path: busFile(),
        old_string: '## Spec Deltas\n\nnone - builds the settings screen from scratch\n',
        new_string: '',
        replace_all: false
      },
      'Edit'
    );

    expect(status).toBe(2);
    expect(stderr).toContain('no "## Spec Deltas" heading');
  });

  it('allows an Edit elsewhere in a prompt whose decision stands', async () => {
    await fs.outputFile(busFile(), TASK_PROMPT);

    const { status } = runGate(
      {
        file_path: busFile(),
        old_string: 'Implement the hook scripts',
        new_string: 'Implement both hook scripts',
        replace_all: false
      },
      'Edit'
    );

    expect(status).toBe(0);
  });

  it('applies replace_all when rebuilding the edited prompt', async () => {
    // The phrase appears in the body before it appears as the reason, so only
    // replace_all reaches the decision line.
    await fs.outputFile(
      busFile(),
      TASK_PROMPT.replace('them.\n', 'them.\n\nScope note: builds the settings screen from scratch.\n')
    );

    const edit = replaceAll => runGate(
      {
        file_path: busFile(),
        old_string: 'builds the settings screen from scratch',
        new_string: '',
        replace_all: replaceAll
      },
      'Edit'
    );

    expect(edit(false).status).toBe(0);
    expect(edit(true).status).toBe(2);
  });

  it('still blocks on an unchecked checklist when the decision is valid', async () => {
    await writeChecklist(false);

    const { status, stderr } = dispatch(TASK_PROMPT);

    expect(status).toBe(2);
    expect(stderr).toContain('Bundle snapshot refreshed');
    expect(stderr).not.toContain('Spec Deltas decision');
  });

  it('reports every failing condition in one message', async () => {
    await writeChecklist(false);
    await fs.outputFile(path.join(project, '.apm', 'tracker.md'), TRACKER);

    const { status, stderr } = dispatch(withDeltas('none'));

    expect(status).toBe(2);
    expect(stderr).toContain('Bundle snapshot refreshed');
    expect(stderr).toContain('Retire the legacy parcel router');
    expect(stderr).toContain('Spec Deltas decision');
  });

  it('never blocks a file that is not a Task Bus message, whatever it holds', () => {
    for (const filePath of [
      path.join(project, '.apm', 'bus', 'review-agent', 'report.md'),
      path.join(project, '.apm', 'bus', 'review-agent', 'handoff.md'),
      path.join(project, 'docs', 'task.md'),
      path.join(project, '.apm', 'bus', 'review-agent', 'nested', 'task.md')
    ]) {
      const { status } = runGate({ file_path: filePath, content: withDeltas('none') });
      expect(status, `${filePath} must not be gated`).toBe(0);
    }
  });

  it('gates a worktree mailbox task.md the same as the shared one', () => {
    // The path test matches any .apm/bus/<agent>/task.md, so a mailbox inside a
    // worktree is gated too, with project paths still resolved from the cwd.
    const mailbox = path.join(project, '.claude', 'worktrees', 'wt', '.apm', 'bus', 'review-agent', 'task.md');

    expect(runGate({ file_path: mailbox, content: withDeltas('none') }).status).toBe(2);
    expect(runGate({ file_path: mailbox, content: TASK_PROMPT }).status).toBe(0);
  });
});

describe('dispatch gate: quiet paths', () => {
  it('allows a dispatch when neither condition is configured', () => {
    const { status } = runGate({
      file_path: path.join(project, '.apm', 'bus', 'review-agent', 'task.md'),
      content: TASK_PROMPT
    });

    expect(status).toBe(0);
  });

  it('allows a dispatch when the payload carries no file path', () => {
    const { status } = runGate({ content: TASK_PROMPT });

    expect(status).toBe(0);
  });
});

describe('dispatch gate: checklist contract', () => {
  const SPEC_CHECKLIST = [
    '# Spec Quality Checklist',
    '',
    '**Reviewed document:** `.apm/spec.md`',
    '**Marker semantics:** `[x]` means the reviewer confirms this requirement quality criterion is satisfied.',
    '',
    '- [x] Does every requirement state a measurable outcome? [Measurability, Requirements]',
    '- [ ] Is the retention window stated as a single value? [Clarity, Constraints]',
    ''
  ].join('\n');

  /** Writes a checklist at the contract's own location. */
  function writeSpecChecklist(body) {
    return fs.outputFile(path.join(project, '.apm', 'checklists', 'spec.md'), body);
  }

  /** Dispatches against the bus file and returns the verdict. */
  function dispatch() {
    return runGate({
      file_path: path.join(project, '.apm', 'bus', 'review-agent', 'task.md'),
      content: TASK_PROMPT
    });
  }

  it('names the question and its dimension and section', async () => {
    await writeSpecChecklist(SPEC_CHECKLIST);

    const { status, stderr } = dispatch();

    expect(status).toBe(2);
    expect(stderr).toContain('Is the retention window stated as a single value?');
    expect(stderr).toContain('[Clarity, Constraints]');
    expect(stderr).toContain('spec.md');
  });

  it('treats an uppercase marker as marked', async () => {
    await writeSpecChecklist(SPEC_CHECKLIST.replace('- [ ] Is the retention', '- [X] Is the retention'));

    expect(dispatch().status).toBe(0);
  });

  it('treats a lowercase marker as marked', async () => {
    await writeSpecChecklist(SPEC_CHECKLIST.replace('- [ ] Is the retention', '- [x] Is the retention'));

    expect(dispatch().status).toBe(0);
  });

  it('ignores an unmarked box that is not at the start of its line', async () => {
    for (const line of [
      '  - [ ] Indented, so not a checklist item',
      '\t- [ ] Tab indented, so not a checklist item',
      '> - [ ] Quoted, so not a checklist item',
      'Note that - [ ] mid-line is not a checklist item'
    ]) {
      await writeSpecChecklist(`# Spec Quality Checklist\n\n${line}\n`);

      expect(dispatch().status, `${line} must not gate`).toBe(0);
    }
  });

  it('reads both checklists the contract names', async () => {
    await writeSpecChecklist('# Spec Quality Checklist\n\n- [x] Answered? [Clarity, Requirements]\n');
    await fs.outputFile(
      path.join(project, '.apm', 'checklists', 'plan.md'),
      '# Plan Quality Checklist\n\n- [ ] Is every Task independently validatable? [Coverage, Stages]\n'
    );

    const { status, stderr } = dispatch();

    expect(status).toBe(2);
    expect(stderr).toContain('Is every Task independently validatable?');
  });
});

describe('dispatch gate: absent checklists are a free pass', () => {
  /** Dispatches against the bus file and returns the verdict. */
  function dispatch() {
    return runGate({
      file_path: path.join(project, '.apm', 'bus', 'review-agent', 'task.md'),
      content: TASK_PROMPT
    });
  }

  it('allows a dispatch when the checklist directory does not exist', async () => {
    expect(await fs.pathExists(path.join(project, '.apm', 'checklists'))).toBe(false);

    expect(dispatch().status).toBe(0);
  });

  it('allows a dispatch when the checklist directory is empty', async () => {
    await fs.ensureDir(path.join(project, '.apm', 'checklists'));

    expect(dispatch().status).toBe(0);
  });

  it('allows a dispatch when a checklist holds no boxes at all', async () => {
    await fs.outputFile(
      path.join(project, '.apm', 'checklists', 'spec.md'),
      '# Spec Quality Checklist\n\nNo items were written yet.\n'
    );

    expect(dispatch().status).toBe(0);
  });
});

const BUS_FILE = '.apm/bus/review-agent/task.md';

/** Runs a Bash command through the gate and returns its verdict. */
function runBash(command) {
  return runGate({ command, description: 'test command' }, 'Bash');
}

describe('dispatch gate: Bash commands on the Task Bus', () => {
  it.each([
    ['a redirect from a heredoc', `cat > ${BUS_FILE} <<EOF\n---\nstage: 1\nEOF`],
    ['an append redirect', `echo more >> ${BUS_FILE}`],
    ['a redirect to a quoted path', `printf x > "$ROOT/${BUS_FILE}"`],
    ['tee', `echo prompt | tee ${BUS_FILE}`],
    ['tee with flags', `echo prompt | tee -a ${BUS_FILE}`],
    ['cp onto it', `cp /tmp/prompt.md ${BUS_FILE}`],
    ['mv onto it', `mv /tmp/prompt.md ${BUS_FILE}`],
    ['install onto it', `install -m 644 /tmp/prompt.md ${BUS_FILE}`],
    ['sed -i', `sed -i '' 's/a/b/' ${BUS_FILE}`],
    ['sed -i with a suffix', `sed -i.bak 's/a/b/' ${BUS_FILE}`],
    ['perl -pi', `perl -pi -e 's/a/b/' ${BUS_FILE}`],
    ['truncate to a size above zero', `truncate -s 10 ${BUS_FILE}`],
    ['truncate with a long size above zero', `truncate --size=10 ${BUS_FILE}`],
    ['mv between buses', `mv /w/${BUS_FILE} ${BUS_FILE}`],
    ['an empty redirect', `: > ${BUS_FILE}`],
    ['cp from a file outside the bus', `cp /tmp/p.md ${BUS_FILE}`],
    ['install from a file outside the bus', `install /tmp/p.md ${BUS_FILE}`],
    ['an allowed copy followed by a blocked write', `cp ${BUS_FILE} /w/${BUS_FILE} && echo hi > ${BUS_FILE}`],
    ['an allowed clear followed by a blocked write', `truncate -s 0 ${BUS_FILE}; tee ${BUS_FILE} < /tmp/p.md`],
    ['a copy that redirects into the bus', `cp ${BUS_FILE} /w/ > ${BUS_FILE}`],
    ['dd of=', `dd if=/dev/null of=${BUS_FILE}`],
    ['a python3 command that names it', `python3 -c "open('${BUS_FILE}', 'w').write('x')"`],
    ['a python3 heredoc that names it', `python3 - <<'EOF'\nopen('${BUS_FILE}', 'w')\nEOF`],
    ['node', `node -e "require('fs').writeFileSync('${BUS_FILE}', 'x')"`],
    ['an absolute path', `echo x > /work/parcel-app/${BUS_FILE}`],
    ['a command after a separator', `cd /work && sed -i s/a/b/ ${BUS_FILE}`]
  ])('blocks %s', (_name, command) => {
    const { status, stderr } = runBash(command);

    expect(status).toBe(2);
    expect(stderr).toContain('review-agent/task.md');
    expect(stderr).toContain('Write or Edit tool');
  });

  it.each([
    ['cat', `cat ${BUS_FILE}`],
    ['head', `head -n 5 ${BUS_FILE}`],
    ['tail', `tail -n 5 ${BUS_FILE}`],
    ['wc', `wc -l ${BUS_FILE}`],
    ['grep', `grep -n "Spec Deltas" ${BUS_FILE}`],
    ['grep for a word that names a tool', `grep -n tee ${BUS_FILE} | head`],
    ['grep for an interpreter name', `grep python ${BUS_FILE}`],
    ['ls', `ls -la ${BUS_FILE}`],
    ['test', `test -s ${BUS_FILE} && echo present`],
    ['a bracket test', `[ -s ${BUS_FILE} ]`],
    ['sed without -i', `sed -n 1,5p ${BUS_FILE}`],
    ['cp with it as the source', `cp ${BUS_FILE} /tmp/copy.md`],
    ['cat redirected elsewhere', `cat ${BUS_FILE} > /tmp/copy.md`]
  ])('lets a read-only %s pass', (_name, command) => {
    expect(runBash(command).status).toBe(0);
  });

  it('never blocks a command that does not name a Task Bus file', () => {
    expect(runBash('echo hello > /tmp/out.txt').status).toBe(0);
    expect(runBash('python3 -c "print(1)"').status).toBe(0);
    expect(runBash('sed -i s/a/b/ src/index.js').status).toBe(0);
    expect(runBash('echo task.md >> notes.txt').status).toBe(0);
  });

  it('does not watch the report or handoff files', () => {
    expect(runBash('echo done > .apm/bus/review-agent/report.md').status).toBe(0);
    expect(runBash('truncate -s 0 .apm/bus/review-agent/handoff.md').status).toBe(0);
  });

  it('blocks whatever the working directory and checklist state', async () => {
    await writeChecklist(true);

    const { status } = runGate(
      { command: `tee ${BUS_FILE} < /tmp/prompt.md` },
      'Bash',
      { cwd: path.join(project, '.apm') }
    );

    expect(status).toBe(2);
  });
});

describe('dispatch gate: emptying and copying between buses', () => {
  it.each([
    ['truncate -s 0', `truncate -s 0 ${BUS_FILE}`],
    ['truncate -s0', `truncate -s0 ${BUS_FILE}`],
    ['truncate --size=0', `truncate --size=0 ${BUS_FILE}`],
    ['truncate --size 0', `truncate --size 0 ${BUS_FILE}`],
    ['truncate behind a path', `truncate -s 0 /w/${BUS_FILE}`],
    ['cp bus to a mailbox file', `cp ${BUS_FILE} /w/${BUS_FILE}`],
    ['cp a mailbox file to the bus', `cp .claude/worktrees/parcel-app/review-agent-2.9/${BUS_FILE} ${BUS_FILE}`],
    ['cp a mailbox file named through a variable', `W=$PWD/.claude/worktrees/parcel-app/review-agent-2.9; cp $W/${BUS_FILE} ${BUS_FILE}`],
    ['cp from a session worktree under .apm', `cp .apm/worktrees/fix-parcel-router/${BUS_FILE} ${BUS_FILE}`],
    ['cp bus to a mailbox directory', `cp ${BUS_FILE} /w/.apm/bus/review-agent/`],
    ['cp with flags', `cp -f -p ${BUS_FILE} /w/${BUS_FILE}`],
    ['cp with quoted paths', `cp "${BUS_FILE}" "/w/${BUS_FILE}"`],
    ['install bus to a mailbox', `install -m 644 ${BUS_FILE} /w/${BUS_FILE}`],
    ['both in one command', `cp ${BUS_FILE} /w/${BUS_FILE} && truncate -s 0 ${BUS_FILE}`]
  ])('lets %s pass', (_name, command) => {
    expect(runBash(command).status).toBe(0);
  });
});

describe('dispatch gate: project root', () => {
  const DELTAS_PROMPT = TASK_PROMPT.replace(
    'none - builds the settings screen from scratch',
    '.apm/openspec/courier-settings/changes'
  );

  beforeEach(async () => {
    await fs.ensureDir(path.join(project, '.apm', 'openspec', 'courier-settings', 'changes'));
    await fs.ensureDir(path.join(project, '.apm', 'review'));
  });

  const dispatch = (options) =>
    runGate(
      {
        file_path: path.join(project, '.apm', 'bus', 'review-agent', 'task.md'),
        content: DELTAS_PROMPT
      },
      'Write',
      options
    );

  it('finds a relative delta path with the payload directory in a subdirectory', () => {
    const subdirectory = path.join(project, '.apm', 'review');

    expect(dispatch({ cwd: subdirectory, projectDir: project }).status).toBe(0);
  });

  it('uses the payload directory as the root when CLAUDE_PROJECT_DIR is unset', () => {
    expect(dispatch({ cwd: project }).status).toBe(0);
  });

  it('reads the checklists from the project root', async () => {
    await writeChecklist(false);

    const { status, stderr } = dispatch({
      cwd: path.join(project, '.apm', 'review'),
      projectDir: project
    });

    expect(status).toBe(2);
    expect(stderr).toContain('Bundle snapshot refreshed');
  });

  it('still rejects a delta path that does not exist under the root', async () => {
    await fs.remove(path.join(project, '.apm', 'openspec'));

    const { status, stderr } = dispatch({
      cwd: path.join(project, '.apm', 'review'),
      projectDir: project
    });

    expect(status).toBe(2);
    expect(stderr).toContain('does not exist as a directory');
  });

  it('falls back to the payload directory when CLAUDE_PROJECT_DIR is not a directory', () => {
    expect(
      dispatch({ cwd: project, projectDir: path.join(project, 'no-such-directory') }).status
    ).toBe(0);
  });
});

/**
 * Shapes taken from real coordinator sessions: the commands the earlier rule
 * blocked although they wrote nothing to a Task Bus, and the ones that did
 * write one. Paths and text are invented; only the shape of each command is
 * kept.
 */
describe('dispatch gate: commands that name the Task Bus without writing it', () => {
  it.each([
    [
      'a message body that names it, piped to python3',
      `orca orchestration send --to dispatch:ctx_1 --subject "2.3 follow-up" --body "A follow-up Task is available at ${BUS_FILE}. Execute it." --json | python3 -c "import json,sys;print(json.load(sys.stdin)['result'])"`
    ],
    [
      'a message body that holds a redirect into it',
      `orca orchestration send --body "never run echo x > ${BUS_FILE} from the shell"`
    ],
    [
      'python3 parsing JSON next to a read of it',
      `W=/w/parcel-app-2.3 && orca worktree list --json | python3 -c "import json,sys;print(len(json.load(sys.stdin)))" && cmp ${BUS_FILE} $W/${BUS_FILE}`
    ],
    [
      'python3 editing the Tracker next to a copy back from a mailbox',
      `cp .claude/worktrees/parcel-app/review-agent-2.9/${BUS_FILE} ${BUS_FILE} && python3 - <<'PY'\np='.apm/tracker.md'\ns=open(p).read()\nopen(p,'w').write(s.replace('open','done'))\nPY`
    ],
    [
      'a sed -n read next to python3 on the Tracker',
      `python3 .apm/tools/tracker.py --close 2.3; sed -n 14,200p ${BUS_FILE}`
    ],
    ['a copy to the review folder', `R=.apm/review/02-03 && mkdir -p $R && cp ${BUS_FILE} $R/task.md`],
    [
      'a copy to the review folder next to python3',
      `R=.apm/review/02-03; cp ${BUS_FILE} $R/task.md; python3 -c "import json;print(json.load(open('$R/meta.json')))"`
    ],
    [
      'a python3 heredoc that reads it and writes elsewhere',
      `python3 - <<'PY'\nt=open('${BUS_FILE}').read()\nopen('.apm/review/02-03/criteria.md','w').write(t.split('## Validation')[1])\nPY`
    ],
    [
      'a python3 heredoc that reads it and prints',
      `python3 - <<'PY'\nimport sys\ns=open('${BUS_FILE}').read()\nsys.stdout.write(s[:200])\nPY`
    ],
    [
      'node reading it',
      `node -e "const s=require('fs').readFileSync('${BUS_FILE}','utf8');console.log(s.length)"`
    ],
    [
      'a heredoc that writes a helper script naming it',
      `cat > /tmp/fill-worktree.sh <<'SH'\n#!/bin/sh\nSLUG="$1"; WT="$2"\ncp ".apm/bus/$SLUG/task.md" "$WT/.apm/bus/$SLUG/task.md"\nSH`
    ],
    [
      'a heredoc note that names it',
      `cat > .apm/review/02-03/triage.md <<'MD'\n| id | decision |\n|---|---|\n| a-1 | follow-up in ${BUS_FILE} |\nMD`
    ],
    [
      'a read and a launch text piped to a cockpit',
      `grep -c "task: 3" /w/${BUS_FILE} && sed 's/<slug>/review-agent/g' .claude/apm-launch.md | orca orchestration worker-start --spec-file -`
    ],
    ['an input redirect from it', `python3 -c "import sys;print(sys.stdin.read()[:80])" < ${BUS_FILE}`],
    ['a word count over every bus', 'wc -c .apm/review/02-0[12]/source.md .apm/bus/*/task.md']
  ])('lets %s pass', (_name, command) => {
    expect(runBash(command).status).toBe(0);
  });
});

describe('dispatch gate: commands that write the Task Bus', () => {
  it.each([
    ['a heredoc into a mailbox', `cat > $W/${BUS_FILE} <<'EOF'\n---\nstage: 1\nEOF`],
    ['a heredoc whose operator comes first', `cat <<'EOF' > ${BUS_FILE}\n---\nstage: 1\nEOF`],
    ['tee into a mailbox', `printf '%s' "$P" | tee $W/${BUS_FILE} >/dev/null`],
    ['sed -i after a newline', `cd /work/parcel-app\nsed -i '' 's/8 files/9 files/' ${BUS_FILE} 2>/dev/null; true`],
    [
      'a python3 heredoc that rewrites it through a variable',
      `python3 - <<'EOF'\np='${BUS_FILE}'; s=open(p).read()\ns=s.replace("old step","new step")\nopen(p,'w').write(s)\nEOF`
    ],
    [
      'a python3 heredoc that writes it through pathlib',
      `python3 - <<'EOF'\nfrom pathlib import Path\nbus = Path('${BUS_FILE}')\nbus.write_text(bus.read_text() + 'more')\nEOF`
    ],
    [
      'a python3 heredoc that writes the file passed as an argument',
      `python3 - ${BUS_FILE} <<'EOF'\nimport sys\nopen(sys.argv[1],'w').write('x')\nEOF`
    ],
    [
      'node writing it through a variable',
      `node -e "const fs=require('fs');const p='${BUS_FILE}';fs.writeFileSync(p, fs.readFileSync(p,'utf8')+'x')"`
    ],
    ['ruby writing it', `ruby -e "File.write('${BUS_FILE}', 'x')"`],
    ['perl opening it for writing', `perl -e 'open(my $f, ">", "${BUS_FILE}"); print $f "x"'`],
    ['bash -c with a redirect', `bash -c 'cat /tmp/p.md > ${BUS_FILE}'`],
    ['a heredoc fed to sh', `sh <<'EOF'\necho x > ${BUS_FILE}\nEOF`],
    ['eval with a redirect', `eval "echo x > ${BUS_FILE}"`],
    ['tee inside a command substitution', `x=$(tee ${BUS_FILE} < /tmp/p.md)`],
    ['a redirect behind a file descriptor', `echo x 2>/dev/null > ${BUS_FILE}`],
    ['a clobbering redirect', `echo x >| ${BUS_FILE}`],
    ['a redirect of both streams', `echo x &> ${BUS_FILE}`],
    ['rsync from outside the bus', `rsync -a /tmp/p.md ${BUS_FILE}`],
    ['cp with a target directory option', `cp -t /w /tmp/p.md && cp --target-directory=x /tmp/p.md && cp /tmp/p.md ${BUS_FILE}`]
  ])('blocks %s', (_name, command) => {
    const { status, stderr } = runBash(command);

    expect(status).toBe(2);
    expect(stderr).toContain('review-agent/task.md');
  });
});

describe('dispatch gate: code that runs inside the command', () => {
  it.each([
    ['shell code piped to sh', `echo 'echo hi > ${BUS_FILE}' | sh`],
    ['shell code piped to bash', `printf '%s\\n' 'cat /tmp/p.md > ${BUS_FILE}' | bash`],
    ['a heredoc piped to sh', `cat <<EOF | sh\necho hi > ${BUS_FILE}\nEOF`],
    ['bash reading /dev/stdin from a heredoc', `bash /dev/stdin <<EOF\necho hi > ${BUS_FILE}\nEOF`],
    ['python3 reading /dev/stdin from a heredoc', `python3 /dev/stdin <<EOF\nopen("${BUS_FILE}","w").write("x")\nEOF`],
    ['python3 code piped in', `echo 'open("${BUS_FILE}","w").write("x")' | python3`],
    ['source from a here-string', `. /dev/stdin <<< 'echo hi > ${BUS_FILE}'`],
    ['source from a process substitution', `source <(echo 'echo hi > ${BUS_FILE}')`],
    ['a substitution inside double quotes', `echo "$(cat /tmp/p.md > ${BUS_FILE})"`],
    ['backticks inside double quotes', 'echo "`cat /tmp/p.md > ' + BUS_FILE + '`"'],
    ['an assignment from a substitution', `x="$(echo hi | tee ${BUS_FILE})"`],
    ['a substitution in an unquoted heredoc', `cat <<EOF\n$(echo hi > ${BUS_FILE})\nEOF`],
    ['backticks in an unquoted heredoc', `cat <<EOF\n\`echo hi > ${BUS_FILE}\`\nEOF`],
    ['a $-quoted escape before a redirect', `echo $'\\'' > ${BUS_FILE}`],
    ['bash -c after --', `bash -c -- "echo hi > ${BUS_FILE}"`],
    ['bash -o pipefail -c', `bash -o pipefail -c "echo hi > ${BUS_FILE}"`],
    ['bash +o and -O before -c', `bash +o posix -O extglob -c "echo hi > ${BUS_FILE}"`],
    ['a flag cluster ending in c', `bash -ec "echo hi > ${BUS_FILE}"`],
    ['nested code beyond what the gate reads', `${'eval :; '.repeat(20)}sh -c 'echo hi > ${BUS_FILE}'`],
    ['a quote left open', `echo "unterminated > ${BUS_FILE}`]
  ])('blocks %s', (_name, command) => {
    expect(runBash(command).status).toBe(2);
  });

  it.each([
    ['a quoted heredoc that holds a substitution', `cat <<'EOF'\n$(echo hi > ${BUS_FILE})\nEOF`],
    ['a commit message read from a quoted heredoc', `git commit -F - <<'EOF'\nfix: never echo hi > ${BUS_FILE}\nEOF`]
  ])('lets %s pass', (_name, command) => {
    expect(runBash(command).status).toBe(0);
  });
});

describe('dispatch gate: interpreters', () => {
  it.each([
    ['python3 -Ic', `python3 -Ic 'open("${BUS_FILE}","w").write("x")'`],
    ['python3 -uc', `python3 -uc 'open("${BUS_FILE}","w").write("x")'`],
    ['python3 -E -c', `python3 -E -c 'open("${BUS_FILE}","w").write("x")'`],
    ['python3 os.open', `python3 -c 'import os;fd=os.open("${BUS_FILE}",os.O_WRONLY);os.write(fd,b"x")'`],
    ['python3 os.system', `python3 -c 'import os; os.system("echo hi > ${BUS_FILE}")'`],
    ['python3 subprocess', `python3 -c 'import subprocess; subprocess.run(["cp","/tmp/p.md","${BUS_FILE}"])'`],
    ['python3 writing through a second variable', `python3 -c 'P = "${BUS_FILE}"; Q=P; open(Q,"w").write("x")'`],
    ['python3 open split over lines', `python3 -c 'f = open(\n"${BUS_FILE}",\n"w")\nf.write("x")'`],
    ['a python3 script given the file', `python3 script.py ${BUS_FILE}`],
    ['a python3 module given the file', `python3 -m json.tool /tmp/p.json ${BUS_FILE}`],
    ['node --eval=', `node --eval='require("fs").writeFileSync("${BUS_FILE}","x")'`],
    ['node openSync for writing', `node -e 'require("fs").openSync("${BUS_FILE}","w")'`],
    ['node child_process', `node -e 'require("child_process").execSync("cp /tmp/p.md ${BUS_FILE}")'`],
    ['node cpSync', `node -e 'require("fs").cpSync("/tmp/p.md","${BUS_FILE}")'`],
    ['ruby -we', `ruby -we 'File.write("${BUS_FILE}","x")'`],
    ['ruby binwrite', `ruby -e 'IO.binwrite("${BUS_FILE}","x")'`],
    ['ruby system', `ruby -e 'system("cp /tmp/p.md ${BUS_FILE}")'`],
    ['perl -we', `perl -we 'open(F, ">", "${BUS_FILE}"); print F "x"'`],
    ['perl -0777pi -e', `perl -0777pi -e 's/a/b/' ${BUS_FILE}`],
    ['an awk program that prints into it', `awk 'BEGIN{print "x" > "${BUS_FILE}"}'`],
    ['an awk program that runs a command', `awk 'BEGIN{system("echo hi > ${BUS_FILE}")}'`]
  ])('blocks %s', (_name, command) => {
    expect(runBash(command).status).toBe(2);
  });

  it.each([
    ['python3 printing it', `python3 -c 'print(open("${BUS_FILE}").read())'`],
    ['python3 replacing text in what it read', `python3 -c 'f=open("${BUS_FILE}"); data=f.read(); print(data.replace("a","b"))'`],
    ['python3 searching what it read for "open("', `python3 -c 'import re; t=open("${BUS_FILE}").read(); print(re.findall("open(", t))'`],
    ['python3 pathlib read_text', `python3 -c 'import pathlib; print(pathlib.Path("${BUS_FILE}").read_text())'`],
    ['ruby File.read', `ruby -e 'puts File.read("${BUS_FILE}")'`],
    ['awk reading it', `awk '/^## /{print}' ${BUS_FILE}`]
  ])('lets %s pass', (_name, command) => {
    expect(runBash(command).status).toBe(0);
  });
});

describe('dispatch gate: what a copy may come from', () => {
  it.each([
    ['a path outside the project that ends like a bus', `cp /tmp/evil/${BUS_FILE} ${BUS_FILE}`],
    ['a path that climbs out of the project', `cp ../other/${BUS_FILE} ${BUS_FILE}`],
    ['a source assembled from an unknown variable', `cp $SOMEWHERE/${BUS_FILE} ${BUS_FILE}`]
  ])('blocks a copy from %s', (_name, command) => {
    expect(runBash(command).status).toBe(2);
  });

  it.each([
    ['the project bus with a variable agent', `cp .apm/bus/$slug/task.md .claude/worktrees/parcel-app/review-agent-2.9/.apm/bus/$slug/task.md`],
    ['a mailbox under a repository of an umbrella folder', `W=couriers/.claude/worktrees/couriers/review-agent-2.9; cp $W/${BUS_FILE} ${BUS_FILE}`],
    ['an absolute path under the project', `cp "$PWD/.claude/worktrees/parcel-app/review-agent-2.9/${BUS_FILE}" ${BUS_FILE}`]
  ])('lets a copy from %s pass', (_name, command) => {
    expect(runBash(command).status).toBe(0);
  });
});

describe('dispatch gate: commands it cannot classify', () => {
  it.each([
    ['ln', `ln -sf /tmp/p.md ${BUS_FILE}`],
    ['curl -o', `curl -o ${BUS_FILE} http://example.test/p.md`],
    ['xargs', `echo hi | xargs -0 tee ${BUS_FILE}`],
    ['a wrapped tee', `echo hi | timeout 5 tee ${BUS_FILE}`],
    ['find -exec with a shell', `find .apm/bus -path ${BUS_FILE} -exec sh -c 'echo hi > "$1"' _ {} \\;`]
  ])('blocks %s that names it', (_name, command) => {
    expect(runBash(command).status).toBe(2);
  });

  it.each([
    ['find -newer', `find .apm/memory -newer ${BUS_FILE} -type f | head`],
    ['find -exec ls', `find .apm -type f -newer ${BUS_FILE} -exec ls -l {} +`],
    ['a wrapped message', `timeout 60 orca orchestration send --body "A follow-up is at ${BUS_FILE}."`],
    ['a loop over every bus', 'for f in .apm/bus/*/task.md; do head -3 "$f"; done']
  ])('lets %s pass', (_name, command) => {
    expect(runBash(command).status).toBe(0);
  });

  it('blocks when the command reader fails, rather than letting the command through', async () => {
    // An awk that dies on the gate's command reader and works for the rest,
    // as an awk that cannot compile that program does.
    const shim = path.join(project, 'shim');
    const realAwk = execFileSync('sh', ['-c', 'command -v awk'], { encoding: 'utf8' }).trim();
    await fs.outputFile(
      path.join(shim, 'awk'),
      `#!/bin/sh\ncase "$*" in *APM_COMMAND*) exit 2 ;; esac\nexec ${realAwk} "$@"\n`
    );
    await fs.chmod(path.join(shim, 'awk'), 0o755);

    const blocked = runGate({ command: `cat ${BUS_FILE}` }, 'Bash', { pathPrefix: shim });
    const unrelated = runGate({ command: 'echo hi > /tmp/out.txt' }, 'Bash', { pathPrefix: shim });

    expect(blocked.status).toBe(2);
    expect(blocked.stderr).toContain('could not read the command');
    expect(unrelated.status).toBe(0);
  });
});
