#!/bin/sh
#
# APM after-compaction notice.
#
# A SessionStart hook with the matcher "compact": it fires once the context
# window has been compacted. When the session holds an APM role, it adds a
# notice to the model's context telling the agent what to recover before it
# acts. A session that held no role gets nothing, so a plain session is never
# told to recover an APM role it never held.
#
# The notice goes out as hookSpecificOutput.additionalContext, the only output
# that reaches the model. A systemMessage is shown to the person and never
# enters the context, and the recovery skill cannot be invoked by the model, so
# the notice names its file to be read instead. It is worded as statements of
# fact: the platform documentation advises against imperative text here, which
# can trip the model's prompt-injection defenses. The text depends on the role:
# a coordinator is reminded of the dispatch rules it broke most often after a
# compaction, and a Worker of its Task Prompt.
#
# The role is read from the transcript the payload points at. A transcript is
# append-only, so the records from before the compaction are still in it. Five
# records show a role, each anchored to the structure Claude Code writes so that
# a transcript merely quoting one does not match:
#
#   - the user message that a typed "/apm.<role>" leaves behind;
#   - a Skill tool call whose skill is a role;
#   - a Read tool call on the installed SKILL.md of a role;
#   - a Bash tool call that reads that SKILL.md with cat, head, tail, sed, awk,
#     less, more, bat or nl, as a Worker launched from a cockpit does;
#   - a first user prompt that names that SKILL.md, as a cockpit's launch text
#     does. Only the first prompt counts: a later message that mentions the file
#     is talk about it, not a launch.
#
# A continuation is a new transcript file that opens with a compact_boundary
# record inherited from the file it continues, and it holds no role record of
# its own. When the current transcript shows no role and opens that way, the
# boundary's logicalParentUuid names a record of the parent, which sits in the
# same project directory. Every file there that holds a record with that uuid is
# read the same way, and the walk repeats for at most MAX_HOPS steps and
# MAX_FILES files, so a long chain or a crowded directory cannot stall the hook.
#
# When several roles show, the coordinator roles win over the Worker: a Manager
# that once read the Worker skill is still a Manager.
#
# Without a transcript path, with an unreadable transcript, or without a role,
# nothing is printed. Exit is always 0: this hook never blocks anything.
#
# POSIX sh. No dependencies beyond awk, sed, grep, sort and dirname.

set -u

MAX_HOPS=4
MAX_FILES=24

payload=$(cat)

transcript=$(printf '%s' "$payload" | sed -n 's/.*"transcript_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | sed 's#\\/#/#g' | head -n 1)
[ -n "$transcript" ] && [ -r "$transcript" ] && [ -f "$transcript" ] || exit 0

role="apm\.(plan|manage|work)"
space="[[:space:]]*"
jstring='([^"\\]|\\.)*'

typed="\"content\":${space}\"<command-message>${role}</command-message>"
skill="\"name\":${space}\"Skill\",${space}\"input\":${space}\\{${space}\"skill\":${space}\"${role}\""
read_file="\"name\":${space}\"Read\",${space}\"input\":${space}\\{${space}\"file_path\":${space}\"[^\"]*\\.claude/skills/${role}/SKILL\\.md\""
# The reader sits where a command starts: at the head of the command string or
# after a separator or an escaped newline, blanks allowed. "concat", "headless"
# or "grep cat" never read as a reader.
bash_read="\"name\":${space}\"Bash\",${space}\"input\":${space}\\{${space}\"command\":${space}\"(${jstring}([;&|(]|\\\\n))?[[:space:]]*(cat|head|tail|sed|awk|less|more|bat|nl)[[:space:]]${jstring}\\.claude/skills/${role}/SKILL\\.md"
markers="${typed}|${skill}|${read_file}|${bash_read}"

# Prints every role the transcript's own records show, one per line.
roles_in() {
  {
    grep -Eo "$markers" "$1" 2>/dev/null
    # The first user prompt: a user record whose content is the person's text,
    # not a tool result and not a meta record the client added.
    awk '
      /"type":[[:space:]]*"user"/ && /"message":[[:space:]]*\{[[:space:]]*"role":[[:space:]]*"user",[[:space:]]*"content":/ {
        if ($0 ~ /"isMeta":[[:space:]]*true/ || $0 ~ /"tool_use_id"/) next
        if (match($0, /\.claude\/skills\/apm\.(plan|manage|work)\/SKILL\.md/)) print substr($0, RSTART, RLENGTH)
        exit
      }
    ' "$1" 2>/dev/null
  } | grep -Eo "$role" | sort -u
}

# Prints the logicalParentUuid of a continuation: the first compact_boundary,
# when it comes before any user or assistant record. A file whose first boundary
# follows its own conversation is an original session compacted in place.
parent_uuid() {
  awk '
    /"subtype":[[:space:]]*"compact_boundary"/ {
      if (match($0, /"logicalParentUuid":[[:space:]]*"[0-9A-Fa-f-]+"/)) {
        value = substr($0, RSTART, RLENGTH)
        sub(/^"logicalParentUuid":[[:space:]]*"/, "", value)
        sub(/"$/, "", value)
        print value
      }
      exit
    }
    /"type":[[:space:]]*"(user|assistant)"/ { exit }
  ' "$1" 2>/dev/null
}

directory=$(dirname "$transcript")
newline='
'
found=""
frontier=$transcript
visited=""
read_files=0
hops=0

set -f
old_ifs=$IFS
IFS=$newline
while [ -n "$frontier" ] && [ -z "$found" ] && [ "$hops" -le "$MAX_HOPS" ]; do
  next=""
  for file in $frontier; do
    [ "$read_files" -lt "$MAX_FILES" ] || break
    read_files=$((read_files + 1))
    visited="${visited}${file}${newline}"
    [ -r "$file" ] || continue

    found=$(roles_in "$file")
    [ -z "$found" ] || break

    uuid=$(parent_uuid "$file")
    [ -n "$uuid" ] || continue
    # Globbing is off while file lists are split on newlines; it is back on for
    # this one expansion.
    set +f
    parents=$(grep -lE "\"uuid\":[[:space:]]*\"${uuid}\"" "$directory"/*.jsonl 2>/dev/null)
    set -f
    for parent in $parents; do
      case "$newline$visited$next" in
        *"$newline$parent$newline"*) ;;
        *) next="${next}${parent}${newline}" ;;
      esac
    done
  done
  frontier=$next
  [ "$read_files" -lt "$MAX_FILES" ] || frontier=""
  hops=$((hops + 1))
done
IFS=$old_ifs
set +f

[ -n "$found" ] || exit 0

recover="The context of this session was compacted. The APM recovery procedure is in .claude/skills/apm.recover/SKILL.md; it is read as a file because the model cannot invoke that skill."

case "$found" in
  *apm.manage*)
    notice="${recover} In APM, the coordinator rereads the assignment step in .claude/apm-guides/task-assignment.md before it writes any Task Bus. A Task Bus is written only with the Write or Edit tool, which are the tools the dispatch gate checks. An amendment or added scope for a live Task goes only into that Task's task.md, as a follow-up Task Prompt; a message to the Worker only points to that file."
    ;;
  *apm.plan*)
    notice="${recover} In APM, the Planner rereads .claude/skills/apm.plan/SKILL.md before it continues."
    ;;
  *)
    notice="${recover} In APM, a Worker rereads its Task Prompt, in its Task Bus .apm/bus/<agent>/task.md, before it continues the Task."
    ;;
esac

printf '{\n  "hookSpecificOutput": {\n    "hookEventName": "SessionStart",\n    "additionalContext": "%s"\n  }\n}\n' "$notice"

exit 0
