# shellcheck shell=bash
# EXP-008 Stage D2: overrides of functions that d1/staged1.sh itself defines (verify_ack, probe_delivery). staged1.sh sources this file
# AFTER its own helper definitions (lib-d2.sh is sourced before them, so a definition there would be replaced silently).
[ "${D_STAGE:-d1}" = d2 ] || { echo "late-d2.sh: sourced without D_STAGE=d2" >&2; return 2 2>/dev/null || exit 2; }
declare -F verify_ack >/dev/null && declare -F probe_delivery >/dev/null || { echo "late-d2.sh: staged1.sh helpers not defined yet" >&2; return 2 2>/dev/null || exit 2; }
# verify_ack <pane> <word> <tag> [min_n]: 0 delivered (+ for probes: a strict reply in this session, metrics4 probe4) and the token is
# visible in the pane; 1 not (yet) delivered or no reply yet; 2 delivered but not visible in the pane; 4 delivered, reply invalid
verify_ack() {
  local pane=$1 word=$2 tag=$3 an=${4:-} exp tok d0 last
  fetch_acks
  if dry; then log "DRY: would verify delivery of $word in $pane (transcript)"; return 0; fi
  exp=$(agent_ack_line "$word" "$an"); nz "$exp" || { log "no delivered user turn for $word${an:+ with n>=$an}"; return 1; }
  echo "$exp" >"$E/obs/$tag-ackline.txt"
  tok=$word
  if d2_is_probe_word "$word"; then
    tok=$(cat "$E/d2/cur-$word" 2>/dev/null); nz "$tok" || return 1
    d0=$(cat "$E/d2/d0-$word" 2>/dev/null); [[ $d0 =~ ^[0-9]+$ ]] || d0=0
    last=$(seq -s, "$d0" $((d0 + 6)))
    d2m probe4 "$L/transcript.jsonl" "$tok" "$L/codeword" "$last" >"$E/obs/$tag-probe4.json" 2>/dev/null || return 1
    [ "$(jqv .reply "$E/obs/$tag-probe4.json")" = true ] || return 1
    [ "$(jqv .format_ok "$E/obs/$tag-probe4.json")" = true ] && [ "$(jqv .codeword_ok "$E/obs/$tag-probe4.json")" = true ] || return 4
  fi
  cap_pane "$pane" "$tag"
  [[ $(tr -d ' \t\r\n' <"$L/cap/$tag.txt") == *"$tok"* ]] || return 2
}
probe_delivery() {
  local i=0 rc
  if dry; then verify_ack "$1" "$2" "$3" "${4:-}"; echo delivered; return 0; fi
  [[ ${4:-} =~ ^[0-9]+$ ]] || { echo unmeasured; return 0; }
  while :; do
    verify_ack "$1" "$2" "$3" "$4"; rc=$?
    case $rc in 1 | 2) ;; *) break ;; esac
    i=$((i + 1)); [ "$i" -lt "${ACK_WAIT_POLLS:-20}" ] || break; nap 3
  done
  case $rc in 0) echo delivered ;; 1) echo not-delivered ;; 2) echo pane-unverified ;; 4) echo reply-invalid ;; *) echo unmeasured ;; esac
}

