# shellcheck shell=bash
# Sourceable, wrap-aware classifier of the OpenShell input-lease markers in a Herdr pane capture.
# SHARED by the Stage D0 local harness (local/run.sh) and the D1 harness (proposal 1.3 "Harness" rule).
# Markers (OpenShell v0.1.9 crates/openshell-supervisor-process/src/ssh.rs:862 and :1024):
#   "attached read-only; retry input after the owner disconnects"      -> read-only
#   "openshell: input enabled"                                         -> input enabled
# Wrapping: a terminal soft-wraps long lines and captures right-trim every row, so a marker may be split across
# rows, losing the space at the break. Rows are therefore concatenated with ALL whitespace removed and the markers
# are compared whitespace-free. The LATEST marker in the capture decides.
#   lease_classify <capture-file>...  -> prints one of:
#     read-only    latest marker is the read-only notice
#     input-ready  latest marker is "input enabled", or no marker at all (an uncontested attach prints none)
#     uncertain    capture unreadable/empty, or it ends in a truncated marker prefix (>=10 chars), so the
#                  state cannot be known yet; callers keep polling and send nothing.
#   Several files (e.g. visible + recent-unwrapped) are concatenated; pass them oldest-first.
LEASE_RO_MARKER='attachedread-only;retryinputaftertheownerdisconnects'
LEASE_OK_MARKER='openshell:inputenabled'
lease_classify() {
  local f any=0 flat
  for f in "$@"; do [ -r "$f" ] && any=1; done
  [ "$any" = 1 ] || { echo uncertain; return 0; }
  flat=$(cat -- "$@" 2>/dev/null | tr -d ' \t\r\n')
  [ -n "$flat" ] || { echo uncertain; return 0; }
  awk -v t="$flat" -v ro="$LEASE_RO_MARKER" -v ok="$LEASE_OK_MARKER" 'BEGIN {
    lr = 0; lo = 0; p = 0; while ((i = index(substr(t, p + 1), ro)) > 0) { p += i; lr = p }
    p = 0; while ((i = index(substr(t, p + 1), ok)) > 0) { p += i; lo = p }
    # a truncated marker at the very end of the capture means the line is still being drawn
    tail_partial = 0
    for (n = 10; n < length(ro) + length(ok); n++) {
      s = substr(t, length(t) - n + 1)
      if (length(s) == n && ((n < length(ro) && substr(ro, 1, n) == s) || (n < length(ok) && substr(ok, 1, n) == s))) tail_partial = 1
    }
    if (tail_partial) { print "uncertain"; exit }
    if (lr == 0 && lo == 0) print "input-ready"
    else if (lr > lo) print "read-only"
    else print "input-ready"
  }'
}
# lease_note_key <ledger> <state> <key-description>: append one line per keystroke sent. Keys sent while the state is
# not input-ready are recorded as discarded (OpenShell#4445: the first key after a read-only attach is discarded);
# they must never count toward a PASS.
lease_note_key() { printf '%s state=%s key=%s disposition=%s\n' "$(date +%s)" "$2" "$3" "$([ "$2" = input-ready ] && echo delivered || echo discarded-assumed)" >>"$1"; }
