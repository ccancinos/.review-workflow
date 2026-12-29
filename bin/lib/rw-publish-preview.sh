# rw-publish-preview.sh — `gh-publish preview`: build the payload, run the static guards, print the human
# preview and keep a copy of the previewed payload.
# SOURCE it after rw-common.sh, rw-publish-build.sh and rw-publish-guards.sh. Prints nothing on source and
# sets no shell option. Targets /bin/bash 3.2.
#
#   rw_publish_preview [AGAINST_FILE]   0 previewed · 2 refused (build problem, guard violation, bad file)
#       Output (stdout): the preview — only what changed since AGAINST_FILE when given — ending with the line
#       `payload-sha256: <64 hex>`. Keeps <run>/.scratch/payload.<sha7>.json next to payload.json.
# Globals read: rw_publish_run_id rw_publish_payload rw_publish_scratch rw_publish_tmp (see rw-publish-build.sh).

RW_PUBLISH_COPY_HASH_LENGTH=7

_rw_publish_preview_render() { # AGAINST_FILE ("" = full preview) → preview text on stdout
  local against="$1"
  if [ -z "$against" ]; then
    jq -r --arg run "$rw_publish_run_id" --argjson previous '[]' -f "$RW_PUBLISH_JQ_DIR/preview-elements.jq" "$rw_publish_payload"
  else
    jq -r --arg run "$rw_publish_run_id" --slurpfile previous "$against" -f "$RW_PUBLISH_JQ_DIR/preview-elements.jq" "$rw_publish_payload"
  fi
}

_rw_publish_preview_check_against() { # AGAINST_FILE
  [ -f "$1" ] || rw_die "--against file not found: $1" "$RW_EXIT_USAGE"
  jq -e 'type == "object" and (.prs | type) == "array"' "$1" >/dev/null 2>&1 \
    || rw_die "malformed --against payload ($1)" "$RW_EXIT_USAGE"
}

_rw_publish_preview_keep_copy() { # SHA256 → payload.<sha7>.json
  cp "$rw_publish_payload" "$rw_publish_scratch/payload.$(printf '%s' "$1" | cut -c1-"$RW_PUBLISH_COPY_HASH_LENGTH").json"
}

rw_publish_preview() { # rw_publish_preview [AGAINST_FILE]
  local against="${1:-}" hash
  rw_publish_build >"$rw_publish_tmp/build.out" || return $?
  rw_publish_static_guards
  rw_publish_refuse || return $?
  [ -z "$against" ] || _rw_publish_preview_check_against "$against"
  _rw_publish_preview_render "$against" >"$rw_publish_tmp/preview.txt" || return "$RW_EXIT_USAGE"
  hash="$(rw_sha256 "$rw_publish_payload")" || return "$RW_EXIT_USAGE"
  _rw_publish_preview_keep_copy "$hash"
  cat "$rw_publish_tmp/preview.txt"
  printf 'payload-sha256: %s\n' "$hash"
}
