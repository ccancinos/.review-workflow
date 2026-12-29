#!/bin/bash
# Optional launchd schedule (macOS). Nothing is scheduled unless the user runs
# `schedule install`. Both install and uninstall are idempotent.
# Sourced by bin/pr-team-review.

schedule_label() {
  local base
  base="$(basename "$PTR_ROOT" | tr -c 'A-Za-z0-9_.\n-' '-')"
  printf 'com.%s.%s\n' "$PTR_NAME" "$base"
}

schedule_xml_escape() {
  local s="$1"
  s="${s//&/&amp;}"
  s="${s//</&lt;}"
  s="${s//>/&gt;}"
  printf '%s' "$s"
}

# "10:00,18:00" -> launchd <dict> lines; fails on malformed times.
schedule_intervals() {
  local list="$1" t h m out=""
  local IFS=","
  for t in $list; do
    case "$t" in
      [0-9]:[0-5][0-9]|[01][0-9]:[0-5][0-9]|2[0-3]:[0-5][0-9]) ;;
      *) return 1 ;;
    esac
    h=$((10#${t%%:*}))
    m=$((10#${t#*:}))
    out="$out    <dict><key>Hour</key><integer>$h</integer><key>Minute</key><integer>$m</integer></dict>
"
  done
  [ -n "$out" ] || return 1
  printf '%s' "${out%
}"
}

schedule_path_env() {
  local p="" d c
  for c in gh jq; do
    d="$(dirname "$(command -v "$c")")"
    case ":$p:" in *":$d:"*) ;; *) p="${p:+$p:}$d" ;; esac
  done
  for d in /usr/bin /bin /usr/sbin /sbin; do
    case ":$p:" in *":$d:"*) ;; *) p="$p:$d" ;; esac
  done
  printf '%s' "$p"
}

schedule_render() {
  local label="$1" times="$2" tpl intervals
  tpl="$(cat "$PTR_HOME/assets/launchd.plist.tmpl")"
  intervals="$(schedule_intervals "$times")" || die "$PTR_EX_USAGE" "invalid schedule times: $times (expected HH:MM[,HH:MM...])"
  tpl="${tpl//'{{LABEL}}'/$(schedule_xml_escape "$label")}"
  tpl="${tpl//'{{BIN}}'/$(schedule_xml_escape "$PTR_HOME/bin/$PTR_NAME")}"
  tpl="${tpl//'{{ROOT}}'/$(schedule_xml_escape "$PTR_ROOT")}"
  tpl="${tpl//'{{DATA_DIR}}'/$(schedule_xml_escape "$PTR_DATA")}"
  tpl="${tpl//'{{CFG_DIR}}'/$(schedule_xml_escape "$PTR_CFG_DIR")}"
  tpl="${tpl//'{{PATH}}'/$(schedule_xml_escape "$(schedule_path_env)")}"
  tpl="${tpl//'{{HOME}}'/$(schedule_xml_escape "$HOME")}"
  tpl="${tpl//'{{USER}}'/$(schedule_xml_escape "${USER:-$(id -un)}")}"
  tpl="${tpl//'{{INTERVALS}}'/$intervals}"
  printf '%s\n' "$tpl"
}

cmd_schedule() {
  local sub="${1:-}" at="" dry=0
  [ $# -gt 0 ] && shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --at) [ $# -ge 2 ] || die "$PTR_EX_USAGE" "--at needs HH:MM[,HH:MM...]"; at="$2"; shift ;;
      --dry-run) dry=1 ;;
      *) die "$PTR_EX_USAGE" "unknown schedule option: $1" ;;
    esac
    shift
  done
  local label agents plist domain
  label="$(schedule_label)"
  agents="${PTR_LAUNCH_AGENTS_DIR:-$HOME/Library/LaunchAgents}"
  plist="$agents/$label.plist"
  domain="gui/$(id -u)"
  case "$sub" in
    install)
      cfg_require
      local times
      if [ -n "$at" ]; then
        times="$at"
      else
        times="$(jq -r --arg d "$PTR_DEFAULT_SCHEDULE_TIMES" '(.schedule.times // empty | join(",")) // $d | if . == "" then $d else . end' "$PTR_CONFIG")"
      fi
      if [ "$dry" = 1 ]; then
        schedule_render "$label" "$times"
        say "# would write: $plist"
        say "# would run: launchctl bootout $domain/$label (if loaded); launchctl bootstrap $domain $plist"
        return 0
      fi
      local rendered
      rendered="$(schedule_render "$label" "$times")"
      if [ -n "$at" ]; then
        jq --arg t "$at" '.schedule = ((.schedule // {}) + {times: ($t | split(","))})' "$PTR_CONFIG" | cfg_write
      fi
      mkdir -p "$agents" "$PTR_DATA"
      printf '%s\n' "$rendered" >"$plist.tmp"
      mv -f "$plist.tmp" "$plist"
      if launchctl print "$domain/$label" >/dev/null 2>&1; then
        launchctl bootout "$domain/$label" >/dev/null 2>&1 || true
      fi
      launchctl bootstrap "$domain" "$plist" || die "$PTR_EX_UNEXPECTED" "launchctl bootstrap failed for $plist"
      say "installed $label at $times (plist: $plist)"
      ;;
    uninstall)
      if [ "$dry" = 1 ]; then
        say "# would run: launchctl bootout $domain/$label (if loaded); rm -f $plist"
        return 0
      fi
      local did=0
      if launchctl print "$domain/$label" >/dev/null 2>&1; then
        launchctl bootout "$domain/$label" >/dev/null 2>&1 || true
        did=1
      fi
      if [ -f "$plist" ]; then
        rm -f "$plist"
        did=1
      fi
      if [ "$did" = 1 ]; then say "uninstalled $label"; else say "not installed: $label"; fi
      ;;
    *) die "$PTR_EX_USAGE" "usage: $PTR_NAME schedule install [--at HH:MM,...] [--dry-run] | uninstall [--dry-run]" ;;
  esac
}
