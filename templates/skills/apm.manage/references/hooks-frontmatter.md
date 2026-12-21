# APM Coordinator Hooks

## 1. Overview

**Reading Agent:** Manager

This reference explains where the coordinator's two hooks are declared, what each one guards, and what neither of them guarantees. You do not declare them: installation does. Read this to know what is already armed and what remains yours regardless.

The file name says `frontmatter` for historical reasons. Frontmatter is not where these hooks live - see §3 Why Not Frontmatter.

---

## 2. Where the Declaration Lives

Installation merges the declarations into the project's `.claude/settings.json`, and removal takes them back out. The merge is additive: your own hooks on the same events survive, and nothing outside APM's own entries is touched.

Two hooks are installed:

`apm-dispatch-gate.sh` runs on `PreToolUse`, matching `Write|Edit|Bash`. It blocks a write to `.apm/bus/<agent>/task.md` while a checklist under `.apm/checklists/` has an unchecked box, while an open item in the Tracker's Deferred table names the Task being dispatched as blocked, or while the Task Prompt lacks a valid `## Spec Deltas` decision. That decision is the first non-empty line under the heading, and it is either `none - <reason>` or a `.apm/openspec/<change>/changes` path that exists as a directory, optionally in backticks. For an `Edit`, the gate reads the prompt as the edit would leave it, so an edit that removes the decision is blocked and one elsewhere in a valid prompt is not. A write that empties the Task Bus is not held to the decision. It exits 2 to block, and the stderr text naming the item becomes the reason you are given. Writing any other file never blocks. A `Bash` command that writes the Task Bus is blocked outright, because a shell command carries no content the gate could check: write the Task Bus with the `Write` or `Edit` tool. The gate splits the command the way a shell does, reads the code the command runs - `$(...)` and backticks, quoted or not, an unquoted heredoc, process substitution, `sh -c`, `eval`, a heredoc fed to a shell - and judges each simple command that names the file. It fails closed: a command it cannot classify blocks. It blocks a redirection or `tee` into the file, `sed -i` or `perl -i` on it, `dd of=` it, `truncate` to anything but zero, `mv` into it, and `cp`, `install` or `rsync` into it from a source outside the project's buses. It blocks `python`, `node`, `ruby`, `perl` or `awk` code that names the file, or is given it as an argument, and writes, copies or starts a process anywhere in that code; a script file or module given the file, and code piped into a shell or an interpreter, block because the gate cannot read them. A quote left open, or more nested code than the gate reads, blocks. What passes: commands known to read or to carry text - `cat`, `head`, `grep`, `sed` without `-i`, `find` without a writing action, `git`, `orca`, `echo` and the like - whatever they name, an interpreter that only reads the file, and a path inside a quoted message body or a quoted heredoc. Any other command that names the file blocks, so reach for a plain reader or the file tools. Name the path plainly: there is no need to split it into variables to get a message or a read through. Two shell commands on the Task Bus are let through because the Task cycle needs them: `truncate -s 0` (or `--size=0`), which empties it, and `cp` or `install` whose source is a Task Bus file under the project - `.apm/bus/`, `.apm/worktrees/<session>/.apm/bus/` or a `.claude/worktrees/` mailbox, with variables assigned earlier in the same command expanded - which copies a checked prompt into a worktree mailbox or the review folder, or reflects an emptied mailbox back. A copy from anywhere else, `mv` and an empty redirect still block, and a compound command that also carries a blocked write is blocked.

The gate guards against the habit of writing a Task Prompt from the shell, not against someone set on getting around it. Its known limits, which earlier versions shared:

- A path whose file name is a glob or a brace list, or whose directories are spelled oddly - `.apm/bus/<agent>/task.m?`, `.apm/bus/<agent>/{task,x}.md`, `.apm//bus/...`, `.apm/./bus/...` - is not recognised as the file.
- A path held in a variable assigned in an earlier command, or assembled from pieces, is not seen.
- `cd` into a bus directory followed by a write to a relative `task.md` is not seen.
- `xargs`, `find -exec` with a known reader, and other commands that run what they receive are judged by the command they start only when it appears in the command text.
- A wrapper the gate does not unwrap - anything but `env`, `sudo`, `command`, `exec`, `nohup`, `time`, `nice`, `stdbuf` and `timeout` - hides the command it runs unless it names the file, in which case it blocks.
- A write by a command the gate counts as a reader or a carrier, such as `git checkout` of the file or a `sed` script with a `w` command, is not seen.

Relative paths - checklists, the Tracker and a Spec Deltas path - resolve against the project root, not against the shell's current directory. The prompt is written to the shared Task Bus first because only a file-tool write shows the gate the content it checks. The terminal copy into a Worker's mailbox afterwards is a write the gate sees, and it passes as a copy from a Task Bus file: it carries the prompt the gate already checked, and the gate does not read it again.

`apm-after-compact.sh` runs on `SessionStart`, matching `compact`. After the context window is compacted it adds a notice to your context, but only when the session holds a role, which it reads from the session transcript - and, for a continuation that opens in a new transcript file, from the transcripts it continues. The notice states that the recovery procedure is in the recovery skill's file, read as a file because the model cannot invoke that skill, and that the coordinator rereads the assignment step before writing any Task Bus, writes a Task Bus only with the `Write` or `Edit` tool, and sends an amendment or added scope for a live Task only through that Task's `task.md` as a follow-up, with any message only pointing to it. A Worker's notice states that it rereads its Task Prompt. It never blocks.

The scripts are installed under `.claude/apm-hooks/` and invoked through `sh` with the project directory resolved from the environment, so they run whatever the working directory happens to be when a hook fires, and they do not depend on a mode bit surviving installation.

**Do not add a `hooks` block to the coordinator skill's frontmatter.** Two declarations of the same hook mean the gate runs twice on every write, and the second block is the one nobody remembers when the gate misbehaves.

---

## 3. Why Not Frontmatter

A skill can declare hooks in its own frontmatter, and that was the original design here. It was dropped for a reason worth keeping in view, because it is the same reason the gate is not a guarantee even now.

A frontmatter-declared hook registers when the skill is invoked, and the registration lives in the process. It holds for the rest of that session, including turns after the skill's own turn - but it does not outlive the process. A session resumed into a new process starts with no hook registered, and none is registered until something invokes the skill again. That is precisely the moment when least is likely to reinvoke it: the coordinator resumes, reads its state, and dispatches. The gate would be off for the rest of that session and nothing would say so.

A declaration in the settings file has no such window. It is read at startup, so a resumed process arms the gate the same way a fresh one does.

One further observation from testing the frontmatter route: a skill-declared hook did not register in a non-interactive session, while the same hook declared in the settings file registered and fired there. The settings route is the one that behaves the same way everywhere.

---

## 4. What the Gate Does Not Own

The gate shortens a feedback loop. It does not own the rule.

The conditions it enforces - no dispatch over an unchecked checklist, no dispatch of a Task an open deferred item blocks, no dispatch without a spec deltas decision - are yours to honour whether or not a hook is watching, and so is writing the Task Bus with the `Write` or `Edit` tool. Treat a passing write as the absence of a block, not as confirmation that the conditions hold.

Confirm the gate is live in the session type you actually run rather than assuming the declaration took effect: dispatch once with a box deliberately left unchecked and confirm the write is refused.

---

**End of Reference**
