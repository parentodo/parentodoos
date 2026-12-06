#!/usr/bin/env bash
# field: the value of the first "<key>": "<value>" field of a receipt file. record writes values with json_escape, which
# this does not undo, so a value with a backslash reads back changed and one with a quote reads back cut short.
# A receipt that receipt_index read answers from memory with the bytes sed prints; any other file is read by sed.
field() {
  receipt_index_var "$1" "$2"
  if [ -n "$RFI_VAR" ]; then
    [ -z "${!RFI_VAR+set}" ] || printf '%s\n' "${!RFI_VAR}"
    return 0
  fi
  sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p" < "$2" | sed -n 1p
}

# read_field <var> <key> <file>: sets <var> to "$(field <key> <file>)", with no subshell for a receipt in the index.
read_field() {
  receipt_index_var "$2" "$3"
  if [ -n "$RFI_VAR" ]; then printf -v "$1" %s "${!RFI_VAR-}"; return 0; fi
  local rf_value rf_status=0
  rf_value="$(field "$2" "$3")" || rf_status=$?
  printf -v "$1" %s "$rf_value"
  return "$rf_status"
}

# receipt_index_var <key> <file>: RFI_VAR names the variable that holds <key> of <file> when receipt_index read <file>,
# and is empty otherwise.
RFI_VAR=""
receipt_index_var() {
  local name="${2##*/}" sha type=i marker
  RFI_VAR=""
  case "$1" in '' | *[!0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz]*) return 0 ;; esac
  case "$name" in *.self.json) sha="${name%.self.json}"; type=s ;; *.json) sha="${name%.json}" ;; *) return 0 ;; esac
  case "$sha" in *[!0123456789abcdef]*) return 0 ;; esac
  [ "${#sha}" = 40 ] && [ "${2%/*}" = "${RECEIPTS_DIR-}" ] || return 0
  marker="RFI_${sha}_$type"
  [ -z "${!marker-}" ] || RFI_VAR="${marker}_$1"
}

# receipt_index <dir>: reads every receipt <dir>/<40 hex>.json and <dir>/<40 hex>.self.json once, into the variables
# RFI_<sha>_<i|s>_<key>, so field answers without a process. sed takes the first line where the key matches and, as
# its leading .* is greedy, the last match on that line; the awk below tries a match at every quote the same way. A
# store with a NUL byte, and a file with any other byte than printable ASCII, tab, CR and LF or a value holding a tab
# or CR, stay with sed, which reads them under the caller's locale. RFI_SHAS lists every baseSha and headSha read.
# Only the commands that read receipts index: record and import write them.
RFI_SHAS=""
receipt_index() {
  local f sha nuls code
  local -a files=()
  for f in "$1"/*.json; do
    sha="${f##*/}"
    sha="${sha%.json}"
    sha="${sha%.self}"
    case "$sha" in *[!0123456789abcdef]*) continue ;; esac
    [ "${#sha}" = 40 ] && [ -f "$f" ] && [ -r "$f" ] || continue
    # An awk operand such as x=y is an assignment.
    case "$f" in /*) files+=("$f") ;; *) files+=("./$f") ;; esac
  done
  [ "${#files[@]}" -gt 0 ] || return 0
  # awk ends a line at a NUL byte.
  nuls="$(cat -- "${files[@]}" | LC_ALL=C tr -cd '\000' | wc -c | tr -d ' ')" || return 0
  [ "$nuls" = 0 ] || return 0
  code="$(LC_ALL=C awk -v q="'" '
    function quoted(s,   n, i, out, parts) {
      n = split(s, parts, q)
      out = parts[1]
      for (i = 2; i <= n; i++) out = out q "\\" q q parts[i]
      return q out q
    }
    function flush(   k) {
      if (file == "" || bad) return
      print "RFI_" sha "_" type "=1"
      for (k in got) {
        print "RFI_" sha "_" type "_" k "=" quoted(got[k])
        if (k == "baseSha" || k == "headSha") shas = shas " " got[k]
      }
    }
    FNR == 1 {
      flush()
      file = FILENAME
      sub(/.*\//, "", file)
      sha = substr(file, 1, 40)
      type = file ~ /\.self\.json$/ ? "s" : "i"
      bad = 0
      split("", got)
    }
    bad { next }
    /[^\t\r -~]/ { bad = 1; next }
    {
      split("", line)
      rest = $0
      while ((i = index(rest, "\"")) > 0) {
        rest = substr(rest, i)
        if (match(rest, /^"[^"]*": *"[^"]*"/)) {
          pair = substr(rest, 2, RLENGTH - 2)
          k = substr(pair, 1, index(pair, "\"") - 1)
          v = pair
          sub(/^[^"]*": *"/, "", v)
          if (k ~ /^[A-Za-z0-9]+$/) line[k] = v
        }
        rest = substr(rest, 2)
      }
      for (k in line) {
        if (line[k] ~ /[\t\r]/) bad = 1
        if (!(k in got)) got[k] = line[k]
      }
    }
    END { flush(); print "RFI_SHAS=" quoted(shas) }' "${files[@]}")" || return 0
  eval "$code"
}

sha256_of() { { sha256sum < "$1" 2>/dev/null || shasum -a 256 < "$1"; } | cut -d' ' -f1; }

SCOPE_REASON=""
RECEIPT_SCOPE=""
receipt_scope() {
  RECEIPT_SCOPE=full
  grep -q '"scope"' < "$1" || return 0
  if [ "$(grep -c '"scope"' < "$1")" = 1 ] && [ "$(field scope "$1")" = merge ]; then RECEIPT_SCOPE=merge; return 0; fi
  SCOPE_REASON="SCOPE: $1 names a scope that is not \"merge\" (a receipt of the full range names none), so what its review covered is unknown, at $1:1. Fix: get that range reviewed and recorded again."
  return 1
}
