# paths-report-status.awk — the status token of a reviewer report.
# Run: rw_awk paths-report-status.awk <report.md>
# Input : a reviewer report; code fences are skipped.
# Output: the token of the first `- Status:` line (`completed`, `skipped(...)`, `failed(...)`) on stdout;
#         nothing when the report has no status line.

{
  if (md_fence($0)) next
  if (MD_IN_FENCE) next
  token = md_status($0)
  if (token != "") {
    print token
    exit
  }
}
