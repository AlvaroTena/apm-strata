#!/bin/sh
#
# APM dispatch gate.
#
# A PreToolUse hook for Write, Edit and Bash. It blocks a write to a Task Bus
# file (.apm/bus/<agent>/task.md) while any of three conditions holds:
#
#   - a checklist under .apm/checklists/ has an unchecked box;
#   - the Task being dispatched is blocked by an open deferred item in the
#     Tracker's Deferred table;
#   - the Task Prompt has no valid "## Spec Deltas" decision.
#
# A Bash command that writes the Task Bus is blocked outright: the shell offers
# no content the conditions could be read from, so the Task Bus is written with
# the Write or Edit tool, where the gate can check it. Writing any other file,
# and running any other command, never blocks. Exit 2 blocks the tool call and the
# stderr text below becomes the reason the model is given, so every message
# names the checklist item, the deferred item or the Spec Deltas defect that
# caused the block - a block that does not say why forces an investigation,
# which is worse than no block at all.
#
# The Task Prompt is read from the content being written, not from disk: a
# Write replaces the file, so what is on disk is the previous message or
# nothing. An Edit is the exception, because its payload carries only the
# replacement - see where the content is assembled below.
#
# POSIX sh. No dependencies beyond awk, find, grep and the shell.

set -u

CHECKLIST_DIR=".apm/checklists"
TRACKER=".apm/tracker.md"

payload=$(cat)

# Extracts a JSON string value by key, searching from `from` onward, and
# returns it with the standard escapes decoded. A \uXXXX escape decodes to "?":
# the gate matches paths, digits and plain words, none of which need it.
json_string() {
  printf '%s' "$payload" | awk -v key="$1" -v from="${2-}" '
    { buf = (NR == 1) ? $0 : buf "\n" $0 }
    END {
      start = 1
      if (from != "") {
        anchor = index(buf, "\"" from "\"")
        if (anchor == 0) exit 0
        start = anchor + length(from) + 2
      }

      needle = "\"" key "\""
      rest = substr(buf, start)
      pos = index(rest, needle)
      if (pos == 0) exit 0

      i = start + pos - 1 + length(needle)
      n = length(buf)

      while (i <= n && substr(buf, i, 1) != ":") i++
      i++
      while (i <= n && substr(buf, i, 1) ~ /[ \t\n\r]/) i++
      if (substr(buf, i, 1) != "\"") exit 0
      i++

      out = ""
      while (i <= n) {
        c = substr(buf, i, 1)
        if (c == "\\") {
          e = substr(buf, i + 1, 1)
          if (e == "n") out = out "\n"
          else if (e == "t") out = out "\t"
          else if (e == "r") out = out "\r"
          else if (e == "b" || e == "f") out = out " "
          else if (e == "u") { out = out "?"; i = i + 4 }
          else out = out e
          i = i + 2
          continue
        }
        if (c == "\"") break
        out = out c
        i++
      }
      printf "%s", out
    }
  '
}

# A Bash command that writes the Task Bus. The command is read the way a shell
# reads it, closely enough for this purpose: quotes, escapes, separators,
# redirections, command substitutions and heredocs are recognised, and every
# simple command is judged on its own. A Task Bus path that appears only inside
# a quoted argument of a command that does not write it - a message body, a grep
# pattern - or only inside a heredoc that is data for such a command, never
# blocks. A command that does not name a Task Bus file never blocks.
#
# What blocks, per simple command, when its target is a Task Bus file:
#
#   - an output redirection (>, >>, >|, &>, <>, >&file) into it, including an
#     empty one: a redirect with no content cannot be told reliably from a write;
#   - tee writing it, sed -i or perl -i on it, dd of= it, and truncate to any
#     size but zero;
#   - cp, install or rsync into it from a source that is not itself a Task Bus
#     file, and mv into it from anywhere;
#   - python, node, ruby or perl running inline code (-c, -e, a heredoc or a
#     here-string) in which one statement both names the file - or a variable
#     assigned a string that names it - and writes a file, or in which the code
#     writes a file and the file is passed as an argument;
#   - the same, recursively, inside sh -c, bash -c, eval, or a heredoc fed to a
#     shell.
#
# What passes: reading it, an interpreter that only reads it, truncate -s 0
# (the Task cycle empties the Task Bus that way), and cp or install whose source
# is a Task Bus file, to anywhere - a worktree mailbox, the review folder, or
# back from a mailbox. Those copies carry a prompt the gate already checked.
#
# This is still a reading of the command text, not an execution. It cannot see
# a path assembled from variables, a script file passed to an interpreter, or a
# command substitution inside double quotes. It narrows the route; the Task Bus
# is written with the Write or Edit tool because only there is the content seen.
block_bash_task_bus_write() {
  command=$(json_string command tool_input)
  [ -n "$command" ] || return 0

  printf '%s' "$command" | grep -Eq '\.apm/bus/[^/[:space:]]+/task\.md' || return 0

  written=$(APM_COMMAND=$command LC_ALL=C awk '
    function isbus(w) { return w ~ /\.apm\/bus\/[^\/[:space:]]+\/task\.md$/ }
    function namesbus(t) { return t ~ /\.apm\/bus\/[^\/[:space:]]+\/task\.md/ }

    # Reads one word from position i of text s, removing quotes and escapes.
    # Leaves the value in RW and returns the position after the word.
    function readword(s, i,   n, ch, nx, j) {
      RW = ""
      n = length(s)
      while (i <= n) {
        ch = substr(s, i, 1)
        nx = substr(s, i + 1, 1)
        if (ch == " " || ch == "\t" || ch == "\n" || index(";&|()<>`", ch)) break
        if (ch == "$" && nx == "(") break
        if (ch == "\\") {
          if (nx != "\n") RW = RW nx
          i += 2
          continue
        }
        if (ch == "$" && nx == Q) { i++; continue }
        if (ch == Q) {
          j = index(substr(s, i + 1), Q)
          if (j == 0) { RW = RW substr(s, i + 1); return n + 1 }
          RW = RW substr(s, i + 1, j - 1)
          i += j + 1
          continue
        }
        if (ch == "\"") {
          i++
          while (i <= n) {
            ch = substr(s, i, 1)
            nx = substr(s, i + 1, 1)
            if (ch == "\\" && index("\"\\$`\n", nx)) { if (nx != "\n") RW = RW nx; i += 2; continue }
            if (ch == "\"") { i++; break }
            RW = RW ch
            i++
          }
          continue
        }
        RW = RW ch
        i++
      }
      return i
    }

    function newcmd() { NC++; NW[NC] = 0; NT[NC] = 0; IN[NC] = "" }

    # Splits text s into simple commands: NW[c] words W[c, k], NT[c] write
    # redirection targets T[c, k], and IN[c], the text of its heredocs and
    # here-strings.
    function parse(s,   n, i, ch, nx, op, start, line, k, cmp) {
      NC = 0; NH = 0
      split("", W); split("", NW); split("", T); split("", NT); split("", IN)
      newcmd()
      n = length(s)
      i = 1
      while (i <= n) {
        ch = substr(s, i, 1)
        nx = substr(s, i + 1, 1)
        if (ch == " " || ch == "\t") { i++; continue }
        if (ch == "\n") {
          newcmd()
          i++
          # Heredoc bodies start on the line after the operator.
          for (k = 1; k <= NH; k++) {
            while (i <= n) {
              start = i
              while (i <= n && substr(s, i, 1) != "\n") i++
              line = substr(s, start, i - start)
              i++
              cmp = line
              if (HS[k]) sub(/^\t+/, "", cmp)
              if (cmp == HD[k]) break
              IN[HC[k]] = IN[HC[k]] line "\n"
            }
          }
          NH = 0
          continue
        }
        if (ch == "#" && NW[NC] == 0) {
          while (i <= n && substr(s, i, 1) != "\n") i++
          continue
        }
        if (ch == "$" && nx == "(") { newcmd(); i += 2; continue }
        if (index(";|()`", ch) || (ch == "&" && nx != ">")) { newcmd(); i++; continue }
        if (ch == "<" || ch == ">" || ch == "&") {
          op = ch
          i++
          if (ch == "&") { op = "&>"; i++; if (substr(s, i, 1) == ">") { op = "&>>"; i++ } }
          else if (ch == ">") {
            if (index(">|&", substr(s, i, 1))) { op = op substr(s, i, 1); i++ }
          } else {
            if (substr(s, i, 1) == "<") {
              op = "<<"; i++
              if (substr(s, i, 1) == "<") { op = "<<<"; i++ }
              else if (substr(s, i, 1) == "-") { op = "<<-"; i++ }
            } else if (index("&>", substr(s, i, 1))) { op = op substr(s, i, 1); i++ }
          }
          while (i <= n && index(" \t", substr(s, i, 1))) i++
          i = readword(s, i)
          if (op == "<<" || op == "<<-") { NH++; HD[NH] = RW; HS[NH] = (op == "<<-"); HC[NH] = NC }
          else if (op == "<<<") IN[NC] = IN[NC] RW "\n"
          else if (op == ">&") { if (RW !~ /^([0-9]+|-)$/) T[NC, ++NT[NC]] = RW }
          else if (op != "<" && op != "<&") T[NC, ++NT[NC]] = RW
          continue
        }
        i = readword(s, i)
        # A word of digits right before a redirection is its file descriptor.
        if (RW ~ /^[0-9]+$/ && index("<>", substr(s, i, 1))) continue
        W[NC, ++NW[NC]] = RW
      }
    }

    # Whether code writes a file. Writes to standard output and standard error
    # are removed first: printing what was read is reading.
    function writes(code) {
      gsub(/(sys\.(stdout|stderr)|process\.(stdout|stderr)|\$std(out|err)|STD(OUT|ERR))\.write/, "", code)
      return code ~ WRITE
    }

    # The interpreter rule: inline code that writes the Task Bus.
    function interpreter_writes(c, first,   k, w, code, argv, opaque, stdin, n, stmt, names, name, m, j) {
      code = ""; argv = ""; opaque = 0; stdin = 0
      for (k = first + 1; k <= NW[c]; k++) {
        w = W[c, k]
        if (w ~ /^(-c|-e|-E|--eval|-p|--print)$/ && k < NW[c]) { code = code W[c, ++k] "\n"; continue }
        # "-" reads the script from standard input; what follows is arguments.
        if (w == "-" && code == "" && !opaque) { stdin = 1; continue }
        if (code == "" && !opaque && !stdin && w ~ /^-/) continue
        if (code == "" && !opaque && !stdin) { opaque = 1; continue }
        argv = argv w "\n"
      }
      if (!opaque) code = code IN[c]
      if (code == "" || !writes(code)) return 0
      if (namesbus(argv)) return 1

      n = split(code, stmt, /[;\n]/)
      names = ""
      for (j = 1; j <= n; j++) {
        if (!namesbus(stmt[j])) continue
        m = stmt[j]
        sub(/^[[:space:]]*((my|const|let|var|local)[[:space:]]+)?\$?/, "", m)
        # A variable that holds the path, not one that holds what was read.
        if (match(m, /^[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=[^=]/) && substr(m, RLENGTH) !~ /read|load|open[[:space:]]*\(/) {
          name = substr(m, 1, RLENGTH)
          sub(/[[:space:]]*=.*$/, "", name)
          names = names " " name
        }
      }
      for (j = 1; j <= n; j++) {
        if (!writes(stmt[j])) continue
        if (namesbus(stmt[j])) return 1
        m = split(names, name, " ")
        for (k = 1; k <= m; k++)
          if (stmt[j] ~ ("(^|[^A-Za-z0-9_])" name[k] "([^A-Za-z0-9_]|$)")) return 1
      }
      return 0
    }

    # cp, install, mv and rsync: the destination is the -t directory or the
    # last operand, and the rest are sources.
    function copy_writes(c, first, cmd,   k, w, dest, ops, nops, allbus, takesarg) {
      takesarg = (cmd == "install") ? "^-[mogtSBf]$" : (cmd == "rsync") ? "^-[ef]$" : "^-[tS]$"
      dest = ""; nops = 0
      for (k = first + 1; k <= NW[c]; k++) {
        w = W[c, k]
        if (w ~ /^--target-directory=/) { dest = substr(w, 20); continue }
        if (w == "-t" || w == "--target-directory") { dest = W[c, ++k]; continue }
        if (w ~ takesarg) { k++; continue }
        if (w ~ /^-/) continue
        ops[++nops] = w
      }
      if (dest == "" && nops >= 2) dest = ops[nops--]
      if (!isbus(dest) || nops == 0) return ""
      if (cmd == "mv") return dest
      allbus = 1
      for (k = 1; k <= nops; k++) if (!isbus(ops[k])) allbus = 0
      return allbus ? "" : dest
    }

    function truncate_writes(c, first,   k, w, size, hit) {
      size = ""; hit = ""
      for (k = first + 1; k <= NW[c]; k++) {
        w = W[c, k]
        if (w == "-s" || w == "--size" || w == "-r" || w == "--reference") { size = (w ~ /r/) ? "ref" : W[c, ++k]; continue }
        if (w ~ /^--size=/) { size = substr(w, 8); continue }
        if (w ~ /^-s./) { size = substr(w, 3); continue }
        if (w ~ /^-/) continue
        if (isbus(w)) hit = w
      }
      return (size == "0") ? "" : hit
    }

    # Judges every simple command parsed from the current text. Returns the
    # Task Bus target of the first write found, queuing shell code for later.
    function judge(   c, k, first, w, cmd, prev, hit, inplace) {
      for (c = 1; c <= NC; c++) {
        for (k = 1; k <= NT[c]; k++) if (isbus(T[c, k])) return T[c, k]
        first = 1; prev = ""
        while (first <= NW[c]) {
          w = W[c, first]
          if (w ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || w ~ /^(sudo|env|command|exec|nohup|time|then|do|else|elif|if|while|until|!|\{|\})$/) { prev = w; first++; continue }
          if (w ~ /^-/ && prev ~ /^(sudo|env)$/) { first++; continue }
          break
        }
        if (first > NW[c]) continue
        cmd = W[c, first]
        sub(/.*\//, "", cmd)

        if (cmd == "tee") {
          for (k = first + 1; k <= NW[c]; k++) if (W[c, k] !~ /^-/ && isbus(W[c, k])) return W[c, k]
        } else if (cmd == "sed" || cmd == "perl") {
          inplace = 0
          for (k = first + 1; k <= NW[c]; k++) if (W[c, k] ~ /^(-[A-Za-z]*i|--in-place)/) inplace = 1
          if (inplace) for (k = first + 1; k <= NW[c]; k++) if (isbus(W[c, k])) return W[c, k]
          if (cmd == "perl" && interpreter_writes(c, first)) return "inline code"
        } else if (cmd ~ /^(cp|install|mv|rsync)$/) {
          hit = copy_writes(c, first, cmd)
          if (hit != "") return hit
        } else if (cmd == "truncate") {
          hit = truncate_writes(c, first)
          if (hit != "") return hit
        } else if (cmd == "dd") {
          for (k = first + 1; k <= NW[c]; k++) if (W[c, k] ~ /^of=/ && isbus(substr(W[c, k], 4))) return substr(W[c, k], 4)
        } else if (cmd ~ /^(python[0-9.]*|node|nodejs|ruby)$/) {
          if (interpreter_writes(c, first)) return "inline code"
        } else if (cmd ~ /^(sh|bash|zsh|dash|ksh)$/) {
          shell_code(c, first)
        } else if (cmd == "eval") {
          w = ""
          for (k = first + 1; k <= NW[c]; k++) w = w " " W[c, k]
          QUEUE[++NQ] = w
        }
      }
      return ""
    }

    # The code a shell runs: the word after -c, or its heredoc when it reads
    # its script from standard input.
    function shell_code(c, first,   k, w) {
      for (k = first + 1; k <= NW[c]; k++) {
        w = W[c, k]
        if (w ~ /^-[A-Za-z]*c[A-Za-z]*$/) { if (k < NW[c]) QUEUE[++NQ] = W[c, k + 1]; return }
        if (w ~ /^-/) continue
        return
      }
      if (IN[c] != "") QUEUE[++NQ] = IN[c]
    }

    BEGIN {
      Q = sprintf("%c", 39)
      WRITE = "\\.write\\(|write_text|write_bytes|writelines|writeFile|writeSync|appendFile|createWriteStream|copyFile|\\.rename|os\\.replace|shutil\\.|truncate|File\\.write|IO\\.write|FileUtils|sysopen" \
        "|open[^;]*[\"" Q "][rbt]*[wax+][rbt]*[\"" Q "]" \
        "|open[^;]*[\"" Q "][[:space:]]*\\+?>"
      NQ = 1
      QUEUE[1] = ENVIRON["APM_COMMAND"]
      for (q = 1; q <= NQ && q <= 8; q++) {
        parse(QUEUE[q])
        hit = judge()
        if (hit != "") { print hit; exit }
      }
    }
  ')
  [ -n "$written" ] || return 0

  named=$(printf '%s' "$command" | grep -Eo '[^[:space:];|&<>()"'"'"']*\.apm/bus/[^/[:space:];|&<>()"'"'"']+/task\.md' | head -n 1)
  printf 'APM dispatch gate: this command writes %s from the shell and is blocked.\n\n' "$named" >&2
  printf 'The Task Bus is written with the Write or Edit tool, so that the gate can check the Task Prompt before it is dispatched. Write the file with that tool instead.\n' >&2
  exit 2
}

tool_name=$(json_string tool_name)
if [ "$tool_name" = "Bash" ]; then
  block_bash_task_bus_write
  exit 0
fi

file_path=$(json_string file_path tool_input)
[ -n "$file_path" ] || exit 0

# Only a Task Bus file is gated, and only at its own depth: .apm/bus/<agent>/task.md
case "$file_path" in
  *".apm/bus/"*"/task.md") ;;
  *) exit 0 ;;
esac

agent_slug=${file_path##*".apm/bus/"}
agent_slug=${agent_slug%"/task.md"}
case "$agent_slug" in
  "" | */*) exit 0 ;;
esac

# Project paths - the checklists, the Tracker and a relative Spec Deltas path -
# resolve against the project root: CLAUDE_PROJECT_DIR when it names a directory,
# else the payload's working directory, else the current directory. The payload's
# directory follows the session's shell, so a coordinator whose shell sits in a
# subdirectory would otherwise see a valid relative path as missing. An absolute
# path is unaffected by where the hook stands.
project_root=""
if [ -n "${CLAUDE_PROJECT_DIR-}" ] && [ -d "$CLAUDE_PROJECT_DIR" ]; then
  project_root=$CLAUDE_PROJECT_DIR
else
  hook_cwd=$(json_string cwd)
  if [ -n "$hook_cwd" ] && [ -d "$hook_cwd" ]; then
    project_root=$hook_cwd
  fi
fi
if [ -n "$project_root" ]; then
  cd "$project_root" || exit 0
fi

# Reports whether the tool input carries `key` at all, whatever its value. An
# empty string and an absent key read the same through json_string, and an Edit
# whose replacement is empty is exactly the one that deletes a section.
json_has() {
  printf '%s' "$payload" | awk -v key="$1" '
    { buf = (NR == 1) ? $0 : buf "\n" $0 }
    END {
      anchor = index(buf, "\"tool_input\"")
      if (anchor == 0) exit 1
      exit (index(substr(buf, anchor), "\"" key "\"") > 0) ? 0 : 1
    }
  '
}

# Write carries the whole file in `content`. Edit carries only the replacement,
# so the file it would leave behind is rebuilt from disk with the replacement
# applied - the first occurrence, or every one when `replace_all` is true. The
# rebuilt file, not the replacement text, is what the conditions read: an Edit
# that deletes the Spec Deltas section has to block, and an Edit that touches
# some other line of a well-formed prompt has to pass. When the file is not on
# disk the replacement is all there is, and it is read as the whole content.
if json_has content; then
  dispatched=$(json_string content tool_input)
elif json_has new_string && [ -f "$file_path" ]; then
  replace_all=false
  printf '%s' "$payload" | awk '
    { buf = (NR == 1) ? $0 : buf "\n" $0 }
    END { exit (buf ~ /"replace_all"[[:space:]]*:[[:space:]]*true/) ? 0 : 1 }
  ' && replace_all=true
  dispatched=$(TARGET=$file_path OLD=$(json_string old_string tool_input) NEW=$(json_string new_string tool_input) \
    awk -v all="$replace_all" '
      BEGIN {
        file = ENVIRON["TARGET"]
        while ((getline line < file) > 0) buf = buf line "\n"
        old = ENVIRON["OLD"]
        new = ENVIRON["NEW"]
        if (old == "") { printf "%s", (buf == "") ? new : buf; exit }
        out = ""
        while ((p = index(buf, old)) > 0) {
          out = out substr(buf, 1, p - 1) new
          buf = substr(buf, p + length(old))
          if (all != "true") break
        }
        printf "%s", out buf
      }
    ')
else
  dispatched=$(json_string new_string tool_input)
fi

task_id=$(printf '%s\n' "$dispatched" | awk '
  NR == 1 && $0 != "---" { exit }
  /^---[[:space:]]*$/ { if (++fence == 2) exit; next }
  fence == 1 && /^stage:[[:space:]]*[0-9]+[[:space:]]*$/ { gsub(/[^0-9]/, ""); stage = $0 }
  fence == 1 && /^task:[[:space:]]*[0-9]+[[:space:]]*$/  { gsub(/[^0-9]/, ""); task = $0 }
  END { if (stage != "" && task != "") printf "%s.%s", stage, task }
')

blocks=""

# Condition one: an unchecked box in any checklist. An item is a box that opens
# its own line, exactly as the checklist format requires - leading whitespace,
# a quote marker or any other text ahead of it means the line is not an item.
# Only an empty box counts as unchecked, so both "[x]" and "[X]" read as marked.
#
# Every regular file under the directory is read rather than the two the format
# names, because a checklist the gate cannot see is a gate that passes silently.
#
# No checklists is a free pass: an absent or empty directory does not block.
# The gate enforces unfinished review, not the absence of a review artifact.
if [ -d "$CHECKLIST_DIR" ]; then
  checklists=$(find "$CHECKLIST_DIR" -type f 2>/dev/null | sort)
  if [ -n "$checklists" ]; then
    unchecked=$(printf '%s\n' "$checklists" | while IFS= read -r checklist; do
      [ -n "$checklist" ] || continue
      awk -v file="$checklist" '
        /^-[[:space:]]\[[[:space:]]\]/ {
          item = substr($0, 6)
          sub(/^[[:space:]]+/, "", item)
          if (item == "") item = "(unnamed item)"
          printf "%s line %d: %s\n", file, NR, item
          exit
        }
      ' "$checklist"
    done)
    if [ -n "$unchecked" ]; then
      count=$(printf '%s\n' "$unchecked" | wc -l | tr -d ' ')
      blocks="${blocks}Unchecked checklist item in ${count} checklist(s), first:
  $(printf '%s\n' "$unchecked" | head -n 1)
"
    fi
  fi
fi

# Condition two: an open deferred item whose blocked-Tasks column names this
# Task. The table is read by column position, not by header text, so a Tracker
# that renames or translates its headers still parses. Rows before the header
# separator are skipped, and a status is open unless it reads as closed.
if [ -n "$task_id" ] && [ -f "$TRACKER" ]; then
  deferred=$(awk -v want="$task_id" '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }

    # The Task identity is interpolated into a regular expression below, so its
    # metacharacters are escaped first. Without this, the dot in "2.3" matches
    # any character and an item blocking "2-3" would also block Task 2.3.
    BEGIN { gsub(/[].[^$(){}|*+?\\]/, "\\\\&", want) }

    /^##[[:space:]]/ { in_section = ($0 ~ /^##[[:space:]]+Deferred[[:space:]]*$/); seen_rule = 0; next }
    !in_section { next }
    $0 !~ /^\|/ { next }
    $0 ~ /^\|[[:space:]]*:?-{2,}/ { seen_rule = 1; next }
    !seen_rule { next }

    {
      row = $0
      sub(/^\|/, "", row)
      sub(/\|[[:space:]]*$/, "", row)
      n = split(row, cell, "|")
      if (n < 4) next

      item = trim(cell[1])
      blocked = trim(cell[3])
      status = tolower(trim(cell[4]))

      if (status ~ /(^|[^a-z])(done|closed|resolved|complete|completed|dropped|cerrado|resuelto|hecho|completado|descartado)([^a-z]|$)/) next
      if (status ~ /\[x\]/) next

      pattern = "(^|[^0-9.])" want "([^0-9.]|$)"
      if (blocked !~ pattern) next

      if (item == "") item = "(unnamed item)"
      printf "%s (status \"%s\")\n", item, trim(cell[4])
    }
  ' "$TRACKER")
  if [ -n "$deferred" ]; then
    # The status is quoted back and the closed vocabulary is named, because the
    # common cause of an unexpected block is a status word outside that set
    # rather than work that is genuinely unfinished. Without this line the
    # reader goes to look at the item instead of at the word.
    blocks="${blocks}Open deferred item blocking Task ${task_id}, from ${TRACKER}:
$(printf '%s\n' "$deferred" | sed 's/^/  /')
  A status counts as open unless it reads as done, closed, resolved, complete,
  completed, dropped or [x]. Any other word, including an empty cell, blocks.
"
  fi
fi

# Condition three: the Task Prompt decides explicitly whether it carries spec
# deltas. It needs a "## Spec Deltas" heading, and the first non-empty line
# under it is either "none - <reason>" or a path .apm/openspec/<change>/changes
# that exists as a directory, optionally wrapped in backticks. The decision is
# a section rather than a sentence in the coordinator's guide because a
# conditional rule nothing enforces is a rule that stops being applied.
#
# A write that leaves the Task Bus empty clears it rather than dispatching, so
# it has no decision to make and is not held to this condition.
if [ -n "$(printf '%s' "$dispatched" | tr -d '[:space:]')" ]; then
  decision=$(DISPATCHED=$dispatched awk '
    BEGIN {
      n = split(ENVIRON["DISPATCHED"], line, "\n")
      for (i = 1; i <= n; i++) {
        sub(/\r$/, "", line[i])
        if (line[i] ~ /^## Spec Deltas[[:space:]]*$/) break
      }
      if (i > n) { print "missing"; exit }
      for (i++; i <= n; i++) {
        sub(/\r$/, "", line[i])
        if (line[i] !~ /^[[:space:]]*$/) break
      }
      if (i > n) { print "empty"; exit }
      value = line[i]
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
      printf "line %s", value
    }
  ')

  problem=""
  case "$decision" in
    missing) problem="the Task Prompt has no \"## Spec Deltas\" heading." ;;
    empty) problem="\"## Spec Deltas\" has no line under it." ;;
    "line none - "?*) ;;
    "line none" | "line none -") problem="\"none\" carries no reason after \"none - \"." ;;
    *)
      deltas_path=${decision#"line "}
      case "$deltas_path" in
        \`*\`) deltas_path=${deltas_path#\`}; deltas_path=${deltas_path%\`} ;;
      esac
      change=${deltas_path#".apm/openspec/"}
      change=${change%"/changes"}
      case "$deltas_path" in
        ".apm/openspec/"*"/changes") ;;
        *) change="" ;;
      esac
      case "$change" in
        "" | */* | . | ..)
          problem="\"${decision#"line "}\" is neither \"none - <reason>\" nor a .apm/openspec/<change>/changes path." ;;
        *)
          [ -d "$deltas_path" ] || problem="${deltas_path} does not exist as a directory."
          ;;
      esac
      ;;
  esac

  if [ -n "$problem" ]; then
    blocks="${blocks}Spec Deltas decision missing or invalid: ${problem}
  The first non-empty line under \"## Spec Deltas\" must be one of:
    none - <why this Task changes no specification>
    .apm/openspec/<change>/changes (an existing directory, backticks allowed)
"
  fi
fi

[ -n "$blocks" ] || exit 0

target_task=${task_id:-"(Task identity not found in the content being written)"}

printf 'APM dispatch gate: the write to %s is blocked.\n\n' "$file_path" >&2
printf 'Dispatch target: %s -> Task %s\n\n' "$agent_slug" "$target_task" >&2
printf '%s\n' "$blocks" >&2
printf 'Resolve what is named above, then dispatch again. Nothing else is gated: this hook only guards %s.\n' ".apm/bus/<agent>/task.md" >&2

exit 2
