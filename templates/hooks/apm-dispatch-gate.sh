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

# A Bash command that writes the Task Bus. The guard is against a coordinator's
# habit of writing a Task Prompt from the shell, not against an attacker, and it
# fails closed: every simple command that names a Task Bus file has to be
# classified as harmless, or the whole command is blocked.
#
# The command is read the way a shell splits it, closely enough for this
# purpose: quotes (including $'...' escapes), backslashes, separators, pipes,
# redirections, heredocs and here-strings. Code that runs is read as well and
# judged the same way: $(...) and backticks, inside double quotes or not, in an
# unquoted heredoc body, process substitution, sh -c and its relatives, eval,
# and a heredoc or here-string fed to a shell. A quote left open, or more nested
# code than the gate reads, blocks.
#
# Per simple command:
#
#   - an output redirection (>, >>, >|, &>, <>, >&file) whose target names a
#     Task Bus file blocks, an empty one included: a redirect with no content
#     cannot be told reliably from a write;
#   - tee writing it, sed -i or perl -i on it, dd of= it, truncate to anything
#     but a plain zero, mv into it, and cp, install or rsync into it from a
#     source outside the project's buses block. A source counts as a bus only
#     when it resolves under the project's .apm/bus/, .apm/worktrees/*/.apm/bus/
#     or .claude/worktrees/*/.apm/bus/, with variables assigned earlier in the
#     same command expanded;
#   - python, node, ruby, perl and awk block when their inline code names the
#     file, or the file is an argument, and the code writes, copies or starts a
#     process anywhere in it. An interpreter whose code cannot be read - a
#     script file or module given the path, or code piped in - blocks;
#   - a shell, source or . reading code from a pipe blocks;
#   - a command known to read or to carry text - cat, grep, sed without -i,
#     orca, git, echo and the like - passes whatever it names, because its
#     arguments are data. Any other command that names the file blocks.
#
# What passes, then: reading the file, an interpreter that only reads it, a path
# inside a message body or a quoted heredoc, truncate -s 0 (the Task cycle
# empties the Task Bus that way), and cp or install from a project bus to
# anywhere - a worktree mailbox, the review folder, or back from a mailbox.
#
# This is a reading of the command text, not an execution. The known limits are
# listed in the coordinator's hook reference; the Task Bus is written with the
# Write or Edit tool because only there is the content seen.
block_bash_task_bus_write() {
  command=$(json_string command tool_input)
  [ -n "$command" ] || return 0

  printf '%s' "$command" | grep -Eq '\.apm/bus/[^/[:space:]]+/task\.md' || return 0

  verdict=$(APM_COMMAND=$command APM_ROOT=${project_root:-$PWD} LC_ALL=C awk '
    function namesbus(t) { return t ~ /\.apm\/bus\/[^\/ \t\n]+\/task\.md/ }
    function isbus(w) { return w ~ /\.apm\/bus\/[^\/ \t\n]+\/task\.md$/ }

    # Index of the ")" that closes the "(" at position i, or 0.
    function closing(s, i,   n, depth, ch, j) {
      n = length(s); depth = 0
      for (; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch == "\\") { i++; continue }
        if (ch == Q) { j = index(substr(s, i + 1), Q); if (j == 0) return 0; i += j; continue }
        if (ch == "(") depth++
        else if (ch == ")") { if (--depth == 0) return i }
      }
      return 0
    }

    # Index of the backtick that closes the one at position i, or 0.
    function closing_tick(s, i,   n, ch) {
      n = length(s)
      for (i++; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch == "\\") { i++; continue }
        if (ch == "`") return i
      }
      return 0
    }

    function enqueue(code) {
      if (NQ >= MAXQ) { OVERFLOW = 1; return }
      QUEUE[++NQ] = code
    }

    # Takes the command substitution that starts at i - "$(" or a backtick -
    # queues its code, and returns the index after it. The raw text is added to
    # the word, so a path built around it still reads as a path.
    function substitution(s, i,   e) {
      if (substr(s, i, 1) == "`") {
        e = closing_tick(s, i)
        if (e == 0) { BROKEN = 1; return length(s) + 1 }
        enqueue(substr(s, i + 1, e - i - 1))
      } else {
        e = closing(s, i + 1)
        if (e == 0) { BROKEN = 1; return length(s) + 1 }
        enqueue(substr(s, i + 2, e - i - 2))
      }
      RW = RW substr(s, i, e - i + 1)
      return e + 1
    }

    # Queues every substitution in the text of an unquoted heredoc body.
    function body_substitutions(t,   i, n, ch) {
      n = length(t)
      for (i = 1; i <= n; i++) {
        ch = substr(t, i, 1)
        if (ch == "\\") { i++; continue }
        if ((ch == "$" && substr(t, i + 1, 1) == "(") || ch == "`") i = substitution(t, i) - 1
      }
    }

    # Reads one word from position i of text s, removing quotes and escapes.
    # Leaves the value in RW, whether any part was quoted in RQ, and returns the
    # position after the word.
    function readword(s, i,   n, ch, nx, j) {
      RW = ""; RQ = 0
      n = length(s)
      while (i <= n) {
        ch = substr(s, i, 1)
        nx = substr(s, i + 1, 1)
        if (ch == " " || ch == "\t" || ch == "\n" || index(";&|()<>", ch)) break
        if ((ch == "$" && nx == "(") || ch == "`") { i = substitution(s, i); continue }
        if (ch == "\\") {
          RQ = 1
          if (nx != "\n") RW = RW nx
          i += 2
          continue
        }
        if (ch == "$" && nx == Q) {
          RQ = 1
          for (i += 2; i <= n; i++) {
            ch = substr(s, i, 1)
            if (ch == Q) break
            if (ch == "\\") {
              nx = substr(s, ++i, 1)
              if (nx == "n") RW = RW "\n"
              else if (nx == "t") RW = RW "\t"
              else RW = RW nx
              continue
            }
            RW = RW ch
          }
          if (i > n) BROKEN = 1
          i++
          continue
        }
        if (ch == Q) {
          RQ = 1
          j = index(substr(s, i + 1), Q)
          if (j == 0) { BROKEN = 1; RW = RW substr(s, i + 1); return n + 1 }
          RW = RW substr(s, i + 1, j - 1)
          i += j + 1
          continue
        }
        if (ch == "\"") {
          RQ = 1
          i++
          while (1) {
            if (i > n) { BROKEN = 1; break }
            ch = substr(s, i, 1)
            nx = substr(s, i + 1, 1)
            if (ch == "\\" && index("\"\\$`\n", nx)) { if (nx != "\n") RW = RW nx; i += 2; continue }
            if (ch == "\"") { i++; break }
            if ((ch == "$" && nx == "(") || ch == "`") { i = substitution(s, i); continue }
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

    function newcmd(piped) { NC++; NW[NC] = 0; NT[NC] = 0; IN[NC] = ""; PIPED[NC] = piped }

    # Splits text s into simple commands: NW[c] words W[c, k], NT[c] write
    # redirection targets T[c, k], IN[c] the text of its heredocs and
    # here-strings, and PIPED[c] whether a pipe feeds it.
    function parse(s,   n, i, ch, nx, op, start, line, k, cmp, e) {
      NC = 0; NH = 0
      split("", W); split("", NW); split("", T); split("", NT); split("", IN); split("", PIPED)
      newcmd(0)
      n = length(s)
      i = 1
      while (i <= n) {
        ch = substr(s, i, 1)
        nx = substr(s, i + 1, 1)
        if (ch == " " || ch == "\t") { i++; continue }
        if (ch == "\\" && nx == "\n") { i += 2; continue }
        if (ch == "\n") {
          newcmd(0)
          i++
          # Heredoc bodies start on the line after the operator.
          for (k = 1; k <= NH; k++) {
            start = i
            while (i <= n) {
              line = ""
              while (i <= n && substr(s, i, 1) != "\n") { line = line substr(s, i, 1); i++ }
              i++
              cmp = line
              if (HS[k]) sub(/^\t+/, "", cmp)
              if (cmp == HD[k]) break
              IN[HC[k]] = IN[HC[k]] line "\n"
            }
            if (!HQ[k]) body_substitutions(substr(s, start, i - start))
          }
          NH = 0
          continue
        }
        if (ch == "#" && NW[NC] == 0) {
          while (i <= n && substr(s, i, 1) != "\n") i++
          continue
        }
        if (ch == "|") {
          if (nx == "|") { newcmd(0); i += 2 } else { newcmd(1); i += (nx == "&") ? 2 : 1 }
          continue
        }
        if (index(";()", ch) || (ch == "&" && nx != ">")) { newcmd(0); i++; continue }
        if ((ch == "<" || ch == ">") && nx == "(") {
          # Process substitution: its code runs; the word is its raw text.
          e = closing(s, i + 1)
          if (e == 0) { BROKEN = 1; break }
          enqueue(substr(s, i + 2, e - i - 2))
          W[NC, ++NW[NC]] = substr(s, i, e - i + 1)
          i = e + 1
          continue
        }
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
          if (op == "<<" || op == "<<-") { NH++; HD[NH] = RW; HS[NH] = (op == "<<-"); HQ[NH] = RQ; HC[NH] = NC }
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

    # Replaces $NAME and ${NAME} with values assigned earlier in the command.
    # $PWD is the project root unless the command assigned it.
    function expand(w,   out, name, rest) {
      out = ""
      while (match(w, /\$(\{[A-Za-z_][A-Za-z0-9_]*\}|[A-Za-z_][A-Za-z0-9_]*)/)) {
        name = substr(w, RSTART + 1, RLENGTH - 1)
        gsub(/[{}]/, "", name)
        rest = substr(w, RSTART + RLENGTH)
        out = out substr(w, 1, RSTART - 1)
        if (name in VARS) out = out VARS[name]
        else if (name == "PWD") out = out ROOT
        else out = out "$" name
        w = rest
      }
      return out w
    }

    # Whether a copy source is a Task Bus file of this project.
    function trusted(w) {
      w = expand(w)
      # An unexpanded variable may stand for an agent or a worktree name, not
      # for the location: the location prefix itself has to be literal.
      if (w ~ /(^|\/)\.\.(\/|$)/) return 0
      if (ROOT != "" && substr(w, 1, length(ROOT) + 1) == ROOT "/") w = substr(w, length(ROOT) + 2)
      sub(/^(\.\/)+/, "", w)
      return w ~ /^\.apm\/bus\/[^\/]+\/task\.md$/ ||
        w ~ /^\.apm\/worktrees\/[^\/]+\/\.apm\/bus\/[^\/]+\/task\.md$/ ||
        w ~ /^([^\/]+\/)*\.claude\/worktrees\/([^\/]+\/)*[^\/]+\/\.apm\/bus\/[^\/]+\/task\.md$/
    }

    # cp, install, mv and rsync: the destination is the -t directory or the
    # last operand, and the rest are sources.
    function copy_writes(c, first, cmd,   k, w, dest, nops, ok, takesarg) {
      takesarg = (cmd == "install") ? "^-[mogtSBf]$" : (cmd == "rsync") ? "^-[ef]$" : "^-[tS]$"
      dest = ""; nops = 0
      split("", OPS)
      for (k = first + 1; k <= NW[c]; k++) {
        w = W[c, k]
        if (w ~ /^--target-directory=/) { dest = substr(w, 20); continue }
        if (w == "-t" || w == "--target-directory") { dest = W[c, ++k]; continue }
        if (w ~ takesarg) { k++; continue }
        if (w ~ /^-/) continue
        OPS[++nops] = w
      }
      if (dest == "" && nops >= 2) dest = OPS[nops--]
      if (!namesbus(dest) || nops == 0) return ""
      if (cmd == "mv") return "mv into it"
      ok = 1
      for (k = 1; k <= nops; k++) if (!trusted(OPS[k])) ok = 0
      return ok ? "" : cmd " into it from outside the project buses"
    }

    function truncate_writes(c, first,   k, w, sizes, zero, hit) {
      sizes = 0; zero = 0; hit = 0
      for (k = first + 1; k <= NW[c]; k++) {
        w = W[c, k]
        if (w == "-r" || w == "--reference") { sizes++; k++; continue }
        if (w ~ /^--reference=/) { sizes++; continue }
        if (w == "-s" || w == "--size") { sizes++; if (W[c, ++k] == "0") zero++; continue }
        if (w ~ /^--size=/) { sizes++; if (substr(w, 8) == "0") zero++; continue }
        if (w ~ /^-s./) { sizes++; if (substr(w, 3) == "0") zero++; continue }
        if (w ~ /^-/) continue
        if (namesbus(w)) hit = 1
      }
      return (hit && !(sizes == 1 && zero == 1)) ? "truncate to a size other than zero" : ""
    }

    # Whether code writes, copies or starts a process. Writes to standard
    # output and standard error are removed first: printing what was read is
    # reading.
    function writes(code, cmd) {
      gsub(/(sys\.(stdout|stderr)|process\.(stdout|stderr)|\$std(out|err)|STD(OUT|ERR))\.write/, "", code)
      if (code ~ WRITE) return 1
      return (cmd == "ruby" || cmd == "perl") && index(code, "`") > 0
    }

    # python, node, ruby and perl. Returns the reason to block, or "".
    function interpreter(c, first, cmd,   k, w, code, have, script, stdin, argv, codeflag, attached, argflag, modflag, rest) {
      if (cmd ~ /^python/) { codeflag = "^-[A-Za-z]*c$"; modflag = "^-[A-Za-z]*m$"; argflag = "^-[WXQ]$"; attached = "" }
      else if (cmd ~ /^node/) { codeflag = "^-(e|p|pe|-eval|-print)$"; modflag = ""; argflag = "^-(r|-require|-import|-loader)$"; attached = "^--(eval|print)=" }
      else if (cmd == "ruby") { codeflag = "^-[A-Za-z]*e$"; modflag = ""; argflag = "^-[rIC]$"; attached = "" }
      else { codeflag = "^-[A-Za-z0-9]*[eE]$"; modflag = ""; argflag = ""; attached = "" }
      code = ""; have = 0; script = ""; stdin = 0; argv = ""
      for (k = first + 1; k <= NW[c]; k++) {
        w = W[c, k]
        if (script != "" || stdin) { argv = argv w "\n"; continue }
        if (attached != "" && w ~ attached) { code = code substr(w, index(w, "=") + 1) "\n"; have = 1; continue }
        if (w ~ codeflag) { code = code W[c, ++k] "\n"; have = 1; continue }
        if (have) { argv = argv w "\n"; continue }
        if (modflag != "" && w ~ modflag) { script = "module " W[c, ++k]; continue }
        if (argflag != "" && w ~ argflag) { k++; continue }
        if (w == "-" || w == "/dev/stdin") { stdin = 1; continue }
        if (w ~ /^-/) continue
        script = w
      }
      if (!have && script == "") stdin = 1
      if (script != "") return (namesbus(argv) || namesbus(IN[c])) ? cmd " runs a script the gate cannot read on the file" : ""
      if (stdin) {
        if (IN[c] != "") code = code IN[c]
        else if (PIPED[c]) return cmd " runs code piped in"
      }
      # A path that only feeds a plain read - open() with no mode, read_text,
      # readFileSync, File.read - cannot be the target of a write elsewhere in
      # the code. Any other mention, a variable holding it included, counts.
      rest = code
      gsub(READFORM, "", rest)
      if ((namesbus(rest) || namesbus(argv)) && writes(code, cmd)) return cmd " code that writes or runs commands names the file"
      return ""
    }

    # awk: the program blocks when it writes, pipes or runs a command and the
    # file is named in it or given to it.
    function awk_writes(c, first,   k, w, program, files, opaque) {
      program = ""; files = ""; opaque = 0
      for (k = first + 1; k <= NW[c]; k++) {
        w = W[c, k]
        if (program != "" || opaque) { files = files w "\n"; continue }
        if (w == "-f") { opaque = 1; k++; continue }
        if (w == "-F" || w == "-v") { k++; continue }
        if (w ~ /^-/) continue
        program = w
      }
      if (opaque) return namesbus(files) ? "awk runs a program the gate cannot read on the file" : ""
      if ((namesbus(program) || namesbus(files)) && program ~ AWKWRITE) return "awk program writes or runs commands"
      return ""
    }

    # A shell: the code after -c is queued, so is a heredoc or here-string it
    # reads as its script, and code piped in blocks.
    function shell(c, first, cmd,   k, w, seen) {
      seen = 0
      for (k = first + 1; k <= NW[c]; k++) {
        w = W[c, k]
        if (w ~ /^[-+][oO]$/) { k++; continue }
        if (w == "--") continue
        if (w ~ /^[-+][A-Za-z]*c[A-Za-z]*$/) { seen = 1; continue }
        if (w ~ /^[-+]/) continue
        if (seen) { enqueue(w); return "" }
        if (w == "-" || w == "/dev/stdin") break
        return ""
      }
      if (seen) return ""
      if (IN[c] != "") { enqueue(IN[c]); return "" }
      return PIPED[c] ? cmd " runs code piped in" : ""
    }

    function source(c, first, cmd,   w) {
      w = W[c, first + 1]
      if (w != "" && w != "/dev/stdin" && w != "-" && w !~ /^[<>]\(/) return ""
      if (IN[c] != "") { enqueue(IN[c]); return "" }
      return cmd " runs code the gate cannot read"
    }

    # find reads, unless it deletes, prints into a file, or runs a command
    # outside the known readers on what it finds.
    function find_writes(c, first,   k, w, run) {
      if (!namesbus_words(c, first)) return ""
      for (k = first + 1; k <= NW[c]; k++) {
        w = W[c, k]
        if (w == "-delete" || w ~ /^-f(print|print0|printf|ls)$/) return "find " w
        if (w ~ /^-(exec|execdir|ok|okdir)$/) {
          run = W[c, k + 1]
          sub(/.*\//, "", run)
          if (!(run in SAFE)) return "find " w " " run
        }
      }
      return ""
    }

    function namesbus_words(c, first,   k) {
      for (k = first + 1; k <= NW[c]; k++) if (namesbus(W[c, k])) return 1
      return namesbus(IN[c])
    }

    # Records the assignments of a command, for copy sources that use them.
    function assign(w,   name) {
      name = substr(w, 1, index(w, "=") - 1)
      VARS[name] = expand(substr(w, index(w, "=") + 1))
    }

    # Judges every simple command parsed from the current text. Returns the
    # reason to block, or "".
    function judge(   c, k, first, w, cmd, prev, hit) {
      for (c = 1; c <= NC; c++) {
        for (k = 1; k <= NT[c]; k++) if (namesbus(T[c, k])) return "a redirection into it"
        first = 1; prev = ""
        while (first <= NW[c]) {
          w = W[c, first]
          if (w ~ /^[A-Za-z_][A-Za-z0-9_]*=/) { assign(w); first++; continue }
          if (w ~ /^(sudo|env|command|exec|nohup|time|then|do|else|elif|if|while|until|!|\{|\}|export|readonly|local|declare|typeset)$/) { prev = w; first++; continue }
          if (w ~ /^-/ && prev ~ /^(sudo|env|export|readonly|local|declare|typeset|timeout|nice|stdbuf)$/) {
            if (w == "-n" && prev == "nice") first++
            first++
            continue
          }
          # Wrappers that run the rest of the line: timeout takes a duration.
          if (w ~ /^(nice|stdbuf)$/) { prev = w; first++; continue }
          if (w == "timeout") { prev = w; first++; while (first <= NW[c] && W[c, first] ~ /^-/) first++; first++; continue }
          break
        }
        if (first > NW[c]) continue
        cmd = W[c, first]
        sub(/.*\//, "", cmd)
        hit = ""

        if (cmd == "tee") {
          for (k = first + 1; k <= NW[c]; k++) if (W[c, k] !~ /^-/ && namesbus(W[c, k])) hit = "tee into it"
        } else if (cmd == "sed") {
          for (k = first + 1; k <= NW[c]; k++) if (W[c, k] ~ /^(-[A-Za-z]*i|--in-place)/) hit = "x"
          if (hit != "") { hit = ""; for (k = first + 1; k <= NW[c]; k++) if (namesbus(W[c, k])) hit = "sed -i on it" }
        } else if (cmd == "perl") {
          for (k = first + 1; k <= NW[c]; k++) if (W[c, k] ~ /^(-[A-Za-z0-9]*i|--in-place)/) hit = "x"
          if (hit != "") { hit = ""; for (k = first + 1; k <= NW[c]; k++) if (namesbus(W[c, k])) hit = "perl -i on it" }
          if (hit == "") hit = interpreter(c, first, cmd)
        } else if (cmd ~ /^(cp|install|mv|rsync)$/) {
          hit = copy_writes(c, first, cmd)
        } else if (cmd == "truncate") {
          hit = truncate_writes(c, first)
        } else if (cmd == "dd") {
          for (k = first + 1; k <= NW[c]; k++) if (W[c, k] ~ /^of=/ && namesbus(W[c, k])) hit = "dd of= it"
        } else if (cmd ~ /^(python[0-9.]*|node|nodejs|ruby)$/) {
          hit = interpreter(c, first, cmd)
        } else if (cmd ~ /^(awk|gawk|mawk|nawk)$/) {
          hit = awk_writes(c, first)
        } else if (cmd ~ /^(sh|bash|zsh|dash|ksh)$/) {
          hit = shell(c, first, cmd)
        } else if (cmd == "source" || cmd == ".") {
          hit = source(c, first, cmd)
        } else if (cmd == "find") {
          hit = find_writes(c, first)
        } else if (cmd == "eval") {
          w = ""
          for (k = first + 1; k <= NW[c]; k++) w = w " " W[c, k]
          enqueue(w)
        } else if (!(cmd in SAFE)) {
          for (k = first + 1; k <= NW[c]; k++) if (namesbus(W[c, k])) hit = cmd " is not known to leave it unwritten"
          if (namesbus(IN[c])) hit = cmd " is not known to leave it unwritten"
        }
        if (hit != "") return hit
      }
      return ""
    }

    BEGIN {
      Q = sprintf("%c", 39)
      ROOT = ENVIRON["APM_ROOT"]
      MAXQ = 16
      split("cat head tail less more wc grep egrep fgrep rg cmp diff ls stat test [ [[ file md5 md5sum shasum sha1sum sha256sum " \
        "sort uniq cut tr nl od xxd hexdump jq yq bat du realpath readlink dirname basename column fold paste comm " \
        "strings sed git gh glab orca echo printf : true false mkdir cd pwd date sleep read set unset shift wait " \
        "for case select in function return exit break continue rm touch chmod", list, " ")
      for (k in list) SAFE[list[k]] = 1
      WRITE = "\\.write\\(|write_text|write_bytes|writelines|writeFile|writeSync|appendFile|createWriteStream|copyFile|cpSync|binwrite" \
        "|os\\.(open|write|system|popen|replace|rename|truncate|exec|spawn|link|symlink|remove|unlink)|subprocess|child_process|shutil|popen" \
        "|FileUtils|IO\\.(write|popen|sysopen)|sysopen|truncate|rename" \
        "|(^|[^A-Za-z_.])(system|exec[a-z]*|spawn[A-Za-z]*|fork|qx)[ \\t]*[(\"" Q " {]" \
        "|open[A-Za-z]*[ \\t]*\\([^)]*[\"" Q "][rbt]*[wax+][rbt]*[\"" Q "]" \
        "|open[ \\t]*\\(?[^;]*[\"" Q "][ \\t]*[+]?>"
      P = "[\"" Q "][^\"" Q "]*\\.apm/bus/[^/\"" Q "]+/task\\.md[\"" Q "]"
      READFORM = "open[ \\t]*\\([ \\t]*" P "[ \\t]*\\)|readFileSync[ \\t]*\\([ \\t]*" P "[^)]*\\)" \
        "|Path[ \\t]*\\([ \\t]*" P "[ \\t]*\\)[ \\t]*\\.read_(text|bytes)|(File|IO)\\.read[ \\t]*\\(?[ \\t]*" P
      AWKWRITE = "(print|printf)[^;}]*(>|[|])|system[ \\t]*[(]|[|][ \\t]*getline"
      NQ = 1
      QUEUE[1] = ENVIRON["APM_COMMAND"]
      for (q = 1; q <= NQ; q++) {
        parse(QUEUE[q])
        if (BROKEN) { print "BLOCK\tthe gate cannot read it: a quote or a substitution is left open"; exit }
        hit = judge()
        if (hit != "") { print "BLOCK\t" hit; exit }
        if (OVERFLOW) { print "BLOCK\tit nests more code than the gate reads"; exit }
      }
      print "PASS"
    }
  ' 2>/dev/null)
  [ "$verdict" = "PASS" ] && return 0

  reason=${verdict#BLOCK	}
  [ -n "$verdict" ] && [ "$reason" != "$verdict" ] || reason="the gate could not read the command"
  named=$(printf '%s' "$command" | grep -Eo '[^[:space:];|&<>()"'"'"']*\.apm/bus/[^/[:space:];|&<>()"'"'"']+/task\.md' | head -n 1)
  printf 'APM dispatch gate: this command can write %s from the shell (%s), so it is blocked.\n\n' "$named" "$reason" >&2
  printf 'The Task Bus is written with the Write or Edit tool, so that the gate can check the Task Prompt before it is dispatched. Write the file with that tool instead, and read or copy it with plain commands that name it.\n' >&2
  exit 2
}

# Project paths - the checklists, the Tracker and a relative Spec Deltas path -
# resolve against the project root, and so do the copy sources of a shell
# command: CLAUDE_PROJECT_DIR when it names a directory,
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
    $0 ~ /^\|[[:space:]]*:?--+/ { seen_rule = 1; next }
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
