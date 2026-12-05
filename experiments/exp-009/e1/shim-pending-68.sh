# shellcheck shell=bash
# TEMPORARY, DELETED AT THE REBASE ONTO THE CORRECTED #68 HEAD. Do not extend.
# EXP-009 E1: the two pure clock/window helpers of the corrected #68 (strict clock validation, 09-multi-sandbox.md 2.1 item 3), copied
# VERBATIM from experiments/exp-008/stage-d/d2/lib-d2.sh at 88eecc9 (under review; may still change). lib-e1.sh sources this file ONLY when
# lib-d2.sh lacks them, and each definition below is skipped when lib-d2.sh already provides it. E1 depends only on the contracts:
#   d2_clock_verdict <out-file> <rc>                        -> `ok <epoch_ms>` | `fail:clock-<reason>`
#   d2_window_verdict <t0_ms> <t1_ms> <op_start> <op_end>  -> `ok <t0_s> <t1_s>` | `fail:window-<reason>`
if ! declare -F d2_clock_verdict >/dev/null; then
D2_CLOCK_MIN_MS=1767225600000 D2_CLOCK_MAX_MS=4102444800000
d2_clock_verdict() {
  local f=$1 rc=${2:-} c=
  [[ $rc =~ ^[0-9]+$ ]] || { echo "fail:clock-rc-${rc:-none}"; return 0; }
  case $rc in 0) ;; 124 | 137) echo fail:clock-timeout; return 0 ;; *) echo "fail:clock-rc-$rc"; return 0 ;; esac
  [ -s "$f" ] || { echo fail:clock-empty; return 0; }
  LC_ALL=C tr -d '\0' <"$f" | cmp -s - "$f" || { echo fail:clock-malformed; return 0; }   # a NUL byte (read would truncate there)
  IFS= read -r -d '' c <"$f" || true
  [[ $c == *$'\n' ]] && c=${c%$'\n'}
  [ -n "$c" ] || { echo fail:clock-empty; return 0; }
  [[ $c != *$'\n'* ]] || { echo fail:clock-multiline; return 0; }
  [[ $c =~ ^[0-9]{13}$ ]] || { echo fail:clock-malformed; return 0; }
  if [ "$((10#$c))" -lt "$D2_CLOCK_MIN_MS" ] || [ "$((10#$c))" -ge "$D2_CLOCK_MAX_MS" ]; then echo fail:clock-implausible; return 0; fi
  echo "ok $((10#$c))"
}
fi
if ! declare -F d2_window_verdict >/dev/null; then
d2_window_verdict() {
  local a
  [ "$#" = 4 ] || { echo fail:window-malformed; return 0; }
  for a in "$@"; do [[ $a =~ ^[0-9]{1,15}$ ]] || { echo fail:window-malformed; return 0; }; done
  local t0=$((10#$1)) t1=$((10#$2)) os=$((10#$3)) oe=$((10#$4))
  [ "$oe" -ge "$os" ] || { echo fail:window-operator-clock-reversed; return 0; }
  [ "$t1" -ge "$t0" ] || { echo fail:window-reversed; return 0; }
  [ $((t1 - t0)) -le $((oe - os + 1000)) ] || { echo fail:window-implausible; return 0; }
  echo "ok $((t0 / 1000)) $((t1 / 1000))"
}
fi
