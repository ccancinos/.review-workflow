# accounting-inventory.awk — the findings of ONE reviewer report.
# Run: rw_awk accounting-inventory.awk -v unit=<unit> <report.md>
# Input : a reviewer report (Status line, `## Findings`, v8 `#### [N]` headers); code fences are skipped.
# Output: one `<unit>:<id>` per finding, in report order, on stdout. Nothing for a report whose status is
#         skipped(...) or failed(...). A missing or malformed status counts as completed.
# Stderr: `warn: <unit>: duplicate finding id <id>` and `warn: <unit>: missing or malformed Status line ...`.

BEGIN {
  status = ""
  in_findings = 0
  finding_count = 0
}

{
  line = $0
  if (md_fence(line)) next
  if (MD_IN_FENCE) next
  token = md_status(line)
  if (status == "" && token != "") {
    status = token
    next
  }
  section = md_section(line)
  if (section != "") {
    in_findings = (section == "Findings")
    next
  }
  if (!md_report_finding(line, finding)) next
  if (finding["style"] == "harness" && !in_findings) next
  if (finding["id"] in seen) {
    printf "warn: %s: duplicate finding id %s\n", unit, finding["id"] > "/dev/stderr"
    next
  }
  seen[finding["id"]] = 1
  finding_ids[++finding_count] = finding["id"]
}

END {
  if (status ~ /^(skipped|failed)\(/) exit 0
  if (status !~ /^completed/) {
    printf "warn: %s: missing or malformed Status line, findings counted\n", unit > "/dev/stderr"
  }
  for (position = 1; position <= finding_count; position++) print unit ":" finding_ids[position]
}
