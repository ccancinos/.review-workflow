# lib-md.awk — shared line parsers for the markdown documents of the harness: reviewer reports,
# proposed-review.md and final-review.md. Functions only, no rules: load it in front of a program with
#   awk -f lib-md.awk -f <program>.awk …        (shell scripts use `rw_awk <program>.awk …`)
# Targets POSIX awk and the BSD awk of macOS: no gawk extensions, no regex interval expressions.
#
# Conventions
#   - Every parser reads ONE line and ignores a trailing CR. Parsers never read the fence state:
#     the caller skips fenced lines first (pattern below).
#   - Parsers that fill an array clear it first and return 1 on a match, otherwise 0.
#   - Parsers without an array return the parsed value ("" when the line does not match); the two
#     exceptions are md_fence (1 for a fence delimiter line, else 0) and md_body_open (-1 without a match).
#   - The prefixes md_ and MD_ belong to this library: a program must not define its own.
#
# State owned by md_fence: MD_IN_FENCE (0|1), MD_FENCE_LENGTH (backticks of the opening fence),
# MD_FENCE_INDENT (indent of the opening fence line).
#
# Reading pattern:
#   { line = $0; if (md_fence(line)) next; if (MD_IN_FENCE) next; …parse line… }
#
# Arrays filled by the parsers (fields):
#   md_report_finding  id severity where style (harness|v8)
#   md_location        kind (Location|Also-at) slug path side lines start end level raw
#                      (a line with the wrong number of segments: level "invalid", other fields "-")
#   md_quote           text
#   md_anchor          state (valid|corrected|unresolved|outside-diff|chosen|n/a|unknown) values
#                      (comma list: "58,61" · candidates or "none" · "40,41") from to candidates lines
#                      note raw
#   md_proposed_item   number kind severity rest
#   md_final_item      number fp decision slug rest posting in_reply_to comment_id thread emoji
#   md_pr_decision     slug decision rest
#   md_target          slug rest type repo number head role own publish
#   md_sources         count 1..count (the refs of a `- Sources:` line)
#   md_discarded       ref reason note
#   md_table_row       count 1..count (trimmed cells; a row whose cells are all dashes is the separator → 0)

function md_trim(text) {
  sub(/^[ \t]+/, "", text)
  sub(/[ \t\r]+$/, "", text)
  return text
}

function md_indent(text) {
  match(text, /^ */)
  return RLENGTH
}

# Segments are separated by " · ". These two helpers use length() of the separator, so they give the
# same result in byte and in character locales (the middle dot is two bytes in UTF-8).
function md_segment_head(text,   cut) {
  cut = index(text, " · ")
  if (cut == 0) return text
  return substr(text, 1, cut - 1)
}

function md_segment_tail(text,   separator, cut) {
  separator = " · "
  cut = index(text, separator)
  if (cut == 0) return ""
  return substr(text, cut + length(separator))
}

# 1 when the line is a fence delimiter (opening or closing, or a whole fence written on one line).
# Inside a fence only a line made of backticks alone, at least as long as the opening run, closes it.
function md_fence(line,   position, rest, run, trimmed) {
  sub(/\r$/, "", line)
  if (MD_IN_FENCE) {
    trimmed = md_trim(line)
    if (trimmed ~ /^`+$/ && length(trimmed) >= MD_FENCE_LENGTH) {
      MD_IN_FENCE = 0
      return 1
    }
    return 0
  }
  position = index(line, "```")
  if (position == 0) return 0
  rest = substr(line, position)
  match(rest, /^`+/)
  run = RLENGTH
  if (index(substr(rest, run + 1), "```") > 0) return 1
  MD_IN_FENCE = 1
  MD_FENCE_LENGTH = run
  MD_FENCE_INDENT = md_indent(line)
  return 1
}

# `## <name>` heading → name, else "".
function md_section(line) {
  sub(/\r$/, "", line)
  if (line !~ /^## /) return ""
  return md_trim(substr(line, 4))
}

# `- Status: <token>` (reports) or `- status: <token>` (final-review.md) → trimmed token, else "".
function md_status(line) {
  sub(/\r$/, "", line)
  if (line !~ /^- [Ss]tatus:/) return ""
  sub(/^- [Ss]tatus:[ \t]*/, "", line)
  return md_trim(line)
}

# Finding header of a reviewer report. Harness form `### S1 · Major · src/a.ts:58-60`, history form
# `#### [2] Major · …` (id H2). `where` is everything after the severity segment.
function md_report_finding(line, F,   rest) {
  split("", F)
  sub(/\r$/, "", line)
  if (line ~ /^### [A-Z][0-9][0-9]* · (Blocking|Major|Minor|Nit|Question)( · .*)?$/) {
    rest = substr(line, 5)
    F["id"] = substr(rest, 1, index(rest, " ") - 1)
    F["style"] = "harness"
    rest = md_segment_tail(rest)
  } else if (line ~ /^#### \[[0-9][0-9]*\] (Blocking|Major|Minor|Nit|Question) · /) {
    rest = substr(line, 7)
    F["id"] = "H" substr(rest, 1, index(rest, "]") - 1)
    F["style"] = "v8"
    rest = substr(rest, index(rest, "] ") + 2)
  } else {
    return 0
  }
  F["severity"] = md_segment_head(rest)
  F["where"] = md_segment_tail(rest)
  return 1
}

# `- Location: …` / `- Also at: …` with five segments `slug · path · side · lines · level`.
function md_location(line, L,   text, count, parts, bounds) {
  split("", L)
  sub(/\r$/, "", line)
  if (line ~ /^- Location: /) L["kind"] = "Location"
  else if (line ~ /^- Also at: /) L["kind"] = "Also-at"
  else return 0
  text = md_trim(substr(line, index(line, ": ") + 2))
  L["raw"] = text
  L["start"] = ""
  L["end"] = ""
  count = split(text, parts, " · ")
  if (count != 5) {
    L["slug"] = (count >= 1 && parts[1] != "") ? md_trim(parts[1]) : "-"
    L["path"] = "-"
    L["side"] = "-"
    L["lines"] = "-"
    L["level"] = "invalid"
    return 1
  }
  L["slug"] = md_trim(parts[1])
  L["path"] = md_trim(parts[2])
  L["side"] = md_trim(parts[3])
  L["lines"] = md_trim(parts[4])
  L["level"] = md_trim(parts[5])
  if (L["lines"] ~ /^[0-9]+$/) {
    L["start"] = L["lines"]
    L["end"] = L["lines"]
  } else if (L["lines"] ~ /^[0-9]+-[0-9]+$/) {
    split(L["lines"], bounds, "-")
    L["start"] = bounds[1]
    L["end"] = bounds[2]
  }
  return 1
}

# `  - Quote: <verbatim line>` (two-space indent) → text (everything after the marker).
function md_quote(line, Q) {
  split("", Q)
  sub(/\r$/, "", line)
  if (line !~ /^  - Quote:( |$)/) return 0
  Q["text"] = substr(line, 12)
  return 1
}

# `  - Anchor: <state>[ · note]` (two-space indent). An unrecognized text is state "unknown".
function md_anchor(line, A,   text, words) {
  split("", A)
  sub(/\r$/, "", line)
  if (line !~ /^  - Anchor:( |$)/) return 0
  text = substr(line, 13)
  A["note"] = md_trim(md_segment_tail(text))
  text = md_trim(md_segment_head(text))
  A["raw"] = text
  A["values"] = ""
  A["state"] = "unknown"
  if (text == "valid" || text == "outside-diff" || text == "n/a") {
    A["state"] = text
  } else if (text ~ /^corrected [0-9]+ → [0-9]+$/) {
    split(text, words, " ")
    A["state"] = "corrected"
    A["from"] = words[2]
    A["to"] = words[4]
    A["values"] = words[2] "," words[4]
  } else if (text ~ /^unresolved \(candidates: (none|[0-9]+(, [0-9]+)*)\)$/) {
    A["state"] = "unresolved"
    A["candidates"] = text
    sub(/^unresolved \(candidates: /, "", A["candidates"])
    sub(/\)$/, "", A["candidates"])
    gsub(/, /, ",", A["candidates"])
    A["values"] = A["candidates"]
  } else if (text ~ /^chosen [0-9]+(, [0-9]+)*$/) {
    A["state"] = "chosen"
    A["lines"] = substr(text, 8)
    gsub(/, /, ",", A["lines"])
    A["values"] = A["lines"]
  }
  return 1
}

# `- Body:` at any indent → the indent the opening fence must have (indent + 2); -1 when not a body line.
function md_body_open(line) {
  sub(/\r$/, "", line)
  if (line !~ /^ *- Body:/) return -1
  return md_indent(line) + 2
}

# Text written on the `- Body:` line itself (`- Body: text` or ``- Body: ```text``` ``), else "".
function md_body_inline(line,   rest) {
  sub(/\r$/, "", line)
  if (line !~ /^ *- Body:/) return ""
  rest = line
  sub(/^ *- Body:[ \t]*/, "", rest)
  rest = md_trim(rest)
  if (length(rest) > 6 && rest ~ /^```.+```$/) return substr(rest, 4, length(rest) - 6)
  return rest
}

# Item header of proposed-review.md: `#### <n> · finding|systemic|conflict[ · …]`.
function md_proposed_item(line, I,   tail, severity) {
  split("", I)
  sub(/\r$/, "", line)
  if (line !~ /^#### [0-9][0-9]* · (finding|systemic|conflict)( · .*)?$/) return 0
  tail = substr(line, 6)
  I["number"] = tail
  sub(/ .*$/, "", I["number"])
  I["kind"] = tail
  sub(/^[0-9]+ · /, "", I["kind"])
  sub(/ .*$/, "", I["kind"])
  sub(/^[0-9][0-9]* · (finding|systemic|conflict)/, "", tail)
  sub(/^ · /, "", tail)
  I["rest"] = tail
  I["severity"] = ""
  if (tail ~ /^(Blocking|Major|Minor|Nit|Question)( · |$)/) {
    severity = tail
    sub(/ · .*$/, "", severity)
    I["severity"] = severity
  }
  return 1
}

# Item decision header of final-review.md: `### <n> · fp-<8 hex> · <decision> · <slug>[ · …]`.
function md_final_item(line, I,   count, parts, index_part, rest) {
  split("", I)
  sub(/\r$/, "", line)
  if (substr(line, 1, 4) != "### ") return 0
  count = split(substr(line, 5), parts, " · ")
  if (count < 4) return 0
  for (index_part = 1; index_part <= count; index_part++) parts[index_part] = md_trim(parts[index_part])
  if (parts[1] !~ /^[0-9]+$/) return 0
  if (parts[2] !~ /^fp-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]$/) return 0
  if (parts[3] !~ /^(publish-new|reply|question|react-.+|discard|defer|follow-up|todo-local)$/) return 0
  if (parts[4] !~ /^[a-z0-9-]+$/) return 0
  I["number"] = parts[1]
  I["fp"] = parts[2]
  I["decision"] = parts[3]
  I["slug"] = parts[4]
  I["emoji"] = ""
  if (parts[3] ~ /^react-/) I["emoji"] = substr(parts[3], 7)
  rest = ""
  for (index_part = 5; index_part <= count; index_part++) rest = rest (rest == "" ? "" : " · ") parts[index_part]
  I["rest"] = rest
  I["posting"] = md_final_field(rest, "posting", "(single|per-place)")
  I["in_reply_to"] = md_final_field(rest, "in_reply_to", "[0-9]+")
  I["comment_id"] = md_final_field(rest, "comment", "[0-9]+")
  I["thread"] = md_final_field(rest, "thread", "[^ ]+")
  return 1
}

# Value of `<key> <value>` inside the tail of an item header ("" when absent).
function md_final_field(rest, key, value_pattern,   found) {
  if (!match(rest, "(^| )" key " " value_pattern)) return ""
  found = substr(rest, RSTART, RLENGTH)
  sub("^ ?" key " ", "", found)
  return found
}

# PR decision header under `## PR decisions`: `### <slug> · COMMENT|APPROVE|REQUEST_CHANGES|SKIP[ …]`.
function md_pr_decision(line, P,   text, tail, decision) {
  split("", P)
  sub(/\r$/, "", line)
  if (line !~ /^### [a-z0-9-]+ · (COMMENT|APPROVE|REQUEST_CHANGES|SKIP)( .*)?$/) return 0
  text = substr(line, 5)
  P["slug"] = md_segment_head(text)
  tail = md_segment_tail(text)
  decision = tail
  sub(/[ \t].*$/, "", decision)
  P["decision"] = decision
  P["rest"] = md_trim(substr(tail, length(decision) + 1))
  return 1
}

# Target line of final-review.md: `- target: <slug> · pr <owner/repo>#<n> | branch | wip · head <sha40> ·
# role <role> · own <yes|no> · publish <mode>` (every segment after the slug is optional).
function md_target(line, T,   text, count, segments, index_segment, key, value, reference, hash) {
  split("", T)
  sub(/\r$/, "", line)
  if (line !~ /^- target: [a-z0-9-]+( · .*)?$/) return 0
  text = substr(line, 11)
  T["slug"] = md_trim(md_segment_head(text))
  T["rest"] = md_trim(md_segment_tail(text))
  T["type"] = ""
  T["repo"] = ""
  T["number"] = ""
  T["head"] = ""
  T["role"] = ""
  T["own"] = ""
  T["publish"] = ""
  count = split(T["rest"], segments, " · ")
  for (index_segment = 1; index_segment <= count; index_segment++) {
    key = md_trim(segments[index_segment])
    value = key
    sub(/^[^ ]+[ ]*/, "", value)
    sub(/ .*$/, "", key)
    if (index_segment == 1) {
      T["type"] = key
      if (key == "pr") {
        reference = value
        hash = index(reference, "#")
        T["repo"] = (hash > 0) ? substr(reference, 1, hash - 1) : reference
        T["number"] = (hash > 0) ? substr(reference, hash + 1) : ""
      }
    } else if (key == "head" || key == "role" || key == "own" || key == "publish") {
      T[key] = value
    }
  }
  return 1
}

# `- Sources: a, b, c` of a proposed-review.md item → S["count"], S[1..count] (empty entries dropped).
function md_sources(line, S,   text, count, parts, index_part, ref) {
  split("", S)
  sub(/\r$/, "", line)
  if (line !~ /^- Sources:/) return 0
  text = line
  sub(/^- Sources:/, "", text)
  count = split(text, parts, ",")
  S["count"] = 0
  for (index_part = 1; index_part <= count; index_part++) {
    ref = md_trim(parts[index_part])
    if (ref != "") {
      S["count"]++
      S[S["count"]] = ref
    }
  }
  return 1
}

# `- <unit>:<id> — <reason>[ · note]` under `## Discarded` / `## Hidden` → D["ref"], D["reason"], D["note"].
function md_discarded(line, D,   separator, cut, text) {
  split("", D)
  sub(/\r$/, "", line)
  if (line !~ /^- [^ ]+ — /) return 0
  separator = " — "
  text = substr(line, 3)
  D["ref"] = text
  sub(/ .*$/, "", D["ref"])
  cut = index(text, separator)
  text = substr(text, cut + length(separator))
  D["reason"] = md_trim(md_segment_head(text))
  D["note"] = md_trim(md_segment_tail(text))
  return 1
}

# A markdown table row (`| a | b |`, starting in column 0) → C["count"], C[1..count] trimmed. The
# separator row (`| --- | --- |`) is not a data row and returns 0. Cells must not contain `|`.
function md_table_row(line, C,   text, count, parts, index_cell, separator_cells) {
  split("", C)
  sub(/\r$/, "", line)
  if (substr(line, 1, 1) != "|") return 0
  text = line
  sub(/^\|/, "", text)
  sub(/\|[ \t]*$/, "", text)
  count = split(text, parts, "|")
  separator_cells = 0
  for (index_cell = 1; index_cell <= count; index_cell++) {
    C[index_cell] = md_trim(parts[index_cell])
    if (C[index_cell] ~ /^:?-+:?$/) separator_cells++
  }
  C["count"] = count
  if (separator_cells == count) {
    split("", C)
    return 0
  }
  return 1
}

# Escape a value for one TSV field: backslash, tab and newline become \\ \t \n.
function md_tsv(text,   result, index_char, size, character) {
  if (index(text, "\\") == 0 && index(text, "\t") == 0 && index(text, "\n") == 0) return text
  result = ""
  size = length(text)
  for (index_char = 1; index_char <= size; index_char++) {
    character = substr(text, index_char, 1)
    if (character == "\\") result = result "\\\\"
    else if (character == "\t") result = result "\\t"
    else if (character == "\n") result = result "\\n"
    else result = result character
  }
  return result
}
