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
# append-only, so the records from before the compaction are still in it. These
# records show a role, each anchored to the structure Claude Code writes so that
# a transcript merely quoting one does not match:
#
#   - the user message that a typed "/apm.<role>" leaves behind;
#   - a Skill tool call whose skill is a role;
#   - a Read tool call on the installed SKILL.md of a role;
#   - this hook's own notice from an earlier compaction, recorded as a
#     hook_additional_context attachment. It carries the role, so a chain of
#     continuations of any length is resolved by the nearest earlier notice;
#   - a Bash tool call whose command starts with cat, head, tail, less or more
#     and reads that SKILL.md, as a Worker launched from a cockpit does;
#   - a first user prompt that names that SKILL.md, as a cockpit's launch text
#     does. Only the first prompt counts, and a compaction summary is not one: a
#     later message that mentions the file is talk about it, not a launch.
#
# Every one of these records holds the text "apm.", so a fixed-string search
# for it picks the few candidate lines out of a large transcript in one fast
# pass, and the anchored patterns run on those lines only. The first record
# found, in transcript order, decides the role.
#
# A continuation is a new transcript file that opens with a compact_boundary
# record inherited from the file it continues, and it holds no role record of
# its own. When the current transcript shows no role and opens that way, the
# boundary's logicalParentUuid names a record of the parent, which sits in the
# same project directory. One search per step finds every file there that holds
# a record with that uuid, and they are read the same way. The walk stops after
# MAX_HOPS steps or MAX_FILES files, so a crowded directory cannot stall it.
#
# Without a transcript path, with an unreadable transcript, or without a role,
# nothing is printed. Exit is always 0: this hook never blocks anything.
#
# POSIX sh. No dependencies beyond awk, sed, grep, head and dirname.

set -u

MAX_HOPS=8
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
notice="\"type\":${space}\"hook_additional_context\",${space}\"content\":${space}\\[(${space}\"${jstring}\",)*${space}\"The context of this session was compacted\\. The APM recovery procedure ${jstring}(the coordinator rereads|the Planner rereads|a Worker rereads)"
cheap="${typed}|${skill}|${read_file}|${notice}"
# The reader starts the command string or follows a separator or an escaped
# newline, and nothing between it and the path crosses another separator, so
# "grep cat", "sed -i" or a commit message that names the file never count.
span='([^"\\;&|]|\\[^n])*'
bash_read="\"name\":${space}\"Bash\",${space}\"input\":${space}\\{${space}\"command\":${space}\"(${jstring}([;&|(]|\\\\n))?[[:space:]]*(cat|head|tail|less|more)[[:space:]]${span}\\.claude/skills/${role}/SKILL\\.md"

# Prints the role the transcript's own records show first: plan, manage or work.
role_in() {
  # The head of the transcript first, where a session usually takes its role,
  # so that case costs no full pass; then the whole file.
  found=$(head -c 2000000 "$1" 2>/dev/null | grep -F 'apm.' | grep -Eo -m 1 "${cheap}|${bash_read}" | head -n 1)
  [ -n "$found" ] || found=$(grep -F 'apm.' "$1" 2>/dev/null | grep -Eo -m 1 "${cheap}|${bash_read}" | head -n 1)
  # The first user prompt: a user record whose content is the person's text,
  # not a tool result, a compaction summary or a meta record the client added.
  [ -n "$found" ] || found=$(awk '
    /"type":[[:space:]]*"user"/ && /"message":[[:space:]]*\{[[:space:]]*"role":[[:space:]]*"user",[[:space:]]*"content":/ {
      if ($0 ~ /"isMeta":[[:space:]]*true/ || $0 ~ /"isCompactSummary":[[:space:]]*true/ || $0 ~ /"tool_use_id"/) next
      if (match($0, /\.claude\/skills\/apm\.(plan|manage|work)\/SKILL\.md/)) print substr($0, RSTART, RLENGTH)
      exit
    }
  ' "$1" 2>/dev/null)
  case "$found" in
    *apm.manage* | *"coordinator rereads"*) echo manage ;;
    *apm.plan* | *"Planner rereads"*) echo plan ;;
    *apm.work* | *"Worker rereads"*) echo work ;;
  esac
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
found_role=""
frontier=$transcript
visited=""
read_files=0
hops=0

set -f
old_ifs=$IFS
IFS=$newline
while [ -n "$frontier" ] && [ -z "$found_role" ] && [ "$hops" -le "$MAX_HOPS" ]; do
  uuids=""
  for file in $frontier; do
    [ "$read_files" -lt "$MAX_FILES" ] || break
    read_files=$((read_files + 1))
    visited="${visited}${file}${newline}"
    [ -r "$file" ] || continue

    found_role=$(role_in "$file")
    [ -z "$found_role" ] || break

    uuid=$(parent_uuid "$file")
    [ -z "$uuid" ] || uuids="${uuids}\"uuid\":\"${uuid}\"${newline}"
  done
  [ -z "$found_role" ] || break
  [ -n "$uuids" ] && [ "$read_files" -lt "$MAX_FILES" ] || break

  # One pass over the directory finds the parents of every file of this step.
  # Globbing is off while file lists are split on newlines; it is back on for
  # this one expansion.
  set +f
  parents=$(printf '%s' "$uuids" | grep -lF -f - "$directory"/*.jsonl 2>/dev/null)
  set -f
  frontier=""
  for parent in $parents; do
    case "$newline$visited$frontier" in
      *"$newline$parent$newline"*) ;;
      *) frontier="${frontier}${parent}${newline}" ;;
    esac
  done
  hops=$((hops + 1))
done
IFS=$old_ifs
set +f

[ -n "$found_role" ] || exit 0

recover="The context of this session was compacted. The APM recovery procedure is in .claude/skills/apm.recover/SKILL.md; it is read as a file because the model cannot invoke that skill."

case "$found_role" in
  manage)
    notice_text="${recover} In APM, the coordinator rereads the assignment step in .claude/apm-guides/task-assignment.md before it writes any Task Bus. A Task Bus is written only with the Write or Edit tool, which are the tools the dispatch gate checks. An amendment or added scope for a live Task goes only into that Task's task.md, as a follow-up Task Prompt; a message to the Worker only points to that file."
    ;;
  plan)
    notice_text="${recover} In APM, the Planner rereads .claude/skills/apm.plan/SKILL.md before it continues."
    ;;
  *)
    notice_text="${recover} In APM, a Worker rereads its Task Prompt, in its Task Bus .apm/bus/<agent>/task.md, before it continues the Task."
    ;;
esac

printf '{\n  "hookSpecificOutput": {\n    "hookEventName": "SessionStart",\n    "additionalContext": "%s"\n  }\n}\n' "$notice_text"

exit 0
