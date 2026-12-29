#!/usr/bin/env bash
# TDS Video Finder - prints a JSON object with up to 5 best YouTube moments for a question.
# Usage: bash find.sh "your question here"
set -u

Q="${1:-}"
if [ -z "$Q" ]; then
  Q="$(cat 2>/dev/null || true)"
fi

BASE="${TDS_BASE:-https://mayukhchatterjee7029.github.io/tds-video-finder-9c4e71b2}"
FALLBACK="${TDS_FALLBACK:-https://raw.githubusercontent.com/mayukhchatterjee7029/tds-video-finder-9c4e71b2/main}"

TMP="$(mktemp -d 2>/dev/null || echo "/tmp/tdsfind.$$")"
mkdir -p "$TMP" 2>/dev/null || true
cleanup() { if [ -z "${TDS_KEEP:-}" ]; then rm -rf "$TMP" 2>/dev/null || true; fi; }
trap cleanup EXIT

json_escape() {
  printf '%s' "$1" | tr '\n\r\t' '   ' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr -d '\000-\010\013\014\016-\037'
}

empty_result() {
  printf '{"question":"%s","links":[]}\n' "$(json_escape "$Q")"
}

if [ -z "$Q" ]; then
  empty_result
  exit 0
fi

fetch_file() {
  rel="$1"; dest="$2"
  curl -fsSL --compressed --connect-timeout 4 --max-time 15 --retry 1 --retry-delay 1 "$BASE/$rel" -o "$dest" 2>/dev/null && [ -s "$dest" ] && return 0
  curl -fsSL --compressed --connect-timeout 4 --max-time 15 --retry 1 --retry-delay 1 "$FALLBACK/$rel" -o "$dest" 2>/dev/null && [ -s "$dest" ] && return 0
  return 1
}

# Fetch core files in parallel
fetch_file "data/videos.tsv" "$TMP/videos.tsv" & p1=$!
fetch_file "data/chunks.tsv" "$TMP/chunks.tsv" & p2=$!
fetch_file "data/expansions.tsv" "$TMP/expansions.tsv" & p3=$!
wait $p1; ok1=$?
wait $p2; ok2=$?
wait $p3; ok3=$?
if [ $ok1 -ne 0 ] || [ $ok2 -ne 0 ]; then
  empty_result
  exit 0
fi
if [ $ok3 -ne 0 ]; then
  : > "$TMP/expansions.tsv"
fi

# Write question to a file to avoid awk -v escape issues
printf '%s\n' "$Q" > "$TMP/question.txt"

# Build weighted query term list (stemmed + expansions)
awk -v out="$TMP/terms.tsv" '
function stem(w,   n, suf, sl, i) {
  w = tolower(w)
  sub(/^[^a-z0-9]+/, "", w); sub(/[^a-z0-9]+$/, "", w)
  n = length(w)
  if (n <= 2) return w
  if (n > 4 && substr(w, n-2) == "ies") { w = substr(w, 1, n-3) "y"; n = length(w) }
  else if (n > 4 && substr(w, n-3) == "sses") { w = substr(w, 1, n-2); n = length(w) }
  else if (n > 3 && substr(w, n-1) == "es" && index("sxz", substr(w, n-2, 1)) > 0) { w = substr(w, 1, n-2); n = length(w) }
  else if (n > 3 && substr(w, n-1) == "es" && (substr(w, n-3, 2) == "ch" || substr(w, n-3, 2) == "sh")) { w = substr(w, 1, n-2); n = length(w) }
  else if (n > 3 && substr(w, n, 1) == "s" && substr(w, n-1, 2) != "ss" && substr(w, n-1, 2) != "us" && substr(w, n-1, 2) != "is") { w = substr(w, 1, n-1); n = length(w) }
  n = split("ments ment ations ation ings ing edly ed ers er ions ion ate al ity ness ive ous ly", sf, " ")
  for (i = 1; i <= n; i++) {
    suf = sf[i]; sl = length(suf)
    if (length(w) > sl && length(w) - sl >= 4 && substr(w, length(w)-sl+1) == suf) { w = substr(w, 1, length(w)-sl); break }
  }
  n = length(w)
  if (n > 3 && substr(w, n, 1) == "e") w = substr(w, 1, n-1)
  n = length(w)
  if (n > 3) {
    c = substr(w, n, 1); d = substr(w, n-1, 1)
    if (c == d && index("aeiou", c) == 0) w = substr(w, 1, n-1)
  }
  return w
}
function addterm(t, w,   old) {
  if (!(t in weight) || w > weight[t]) { weight[t] = w; order[++nt] = t }
}
BEGIN {
  ns = split("a about above after again against all am an and any are as at be because been before being below between both but by can cannot could did do does doing down during each few for from further had has have having he her here hers herself him himself his how i if in into is it its itself me more most my myself no nor not of off on once only or other ought our ours ourselves out over own same she should so some such than that the their theirs them themselves then there these they this those through to too under until up very was we were what when where which while who whom why will with would you your yours yourself yourselves also just like get got go going gonna want wanna need needs know see say says said think thought make makes made take takes took use used using uses one two three four five six seven eight nine ten ok okay yeah yes well really actually basically mean means example examples thing things way lot lots show shows showing shown video videos lecture lectures session sessions class classes course part parts time timestamps timestamp moment where when what which who how why please tell explain explained discuss discussed talk talked talking mention mentioned cover covered covering", SW, " ")
  for (i = 1; i <= ns; i++) stop[SW[i]] = 1
}
FILENAME == ARGV[1] {
  if (substr($0, 1, 1) != "#" && NF >= 2) {
    k = $1
    v = $2
    for (i = 3; i <= NF; i++) v = v " " $i
    exmap[k] = v
  }
  next
}
{
  line = tolower($0)
  gsub(/[^a-z0-9]+/, " ", line)
  m = split(line, w, " ")
  for (i = 1; i <= m; i++) {
    t = w[i]
    if (length(t) < 2 || (t in stop)) continue
    s = stem(t)
    if (length(s) < 2 || (s in stop)) continue
    addterm(s, 1.0)
  }
}
END {
  for (i = 1; i <= nt; i++) {
    t = order[i]
    if (t in exmap) {
      e = split(exmap[t], ex, " ")
      for (j = 1; j <= e; j++) {
        x = ex[j]
        if (length(x) >= 2 && !(x in stop)) addterm(x, 0.22)
      }
    }
  }
  for (t in weight) printf "%s\t%.3f\n", t, weight[t] > out
}' "$TMP/expansions.tsv" "$TMP/question.txt"

if [ ! -s "$TMP/terms.tsv" ]; then
  empty_result
  exit 0
fi

# Fetch postings buckets in parallel
cut -f1 "$TMP/terms.tsv" | awk '{print substr($0,1,2)}' | sort -u > "$TMP/buckets.txt"
while IFS= read -r b; do
  [ -z "$b" ] && continue
  ( fetch_file "data/postings/$b.tsv" "$TMP/p_$b.tsv" ) &
done < "$TMP/buckets.txt"
wait
post_files=""
while IFS= read -r b; do
  [ -z "$b" ] && continue
  if [ -s "$TMP/p_$b.tsv" ]; then
    post_files="$post_files $TMP/p_$b.tsv"
  fi
done < "$TMP/buckets.txt"
if [ -z "$post_files" ]; then
  empty_result
  exit 0
fi

# Score chunks and aggregate nearby chunks (about a 4 minute discussion window) per video.
# shellcheck disable=SC2086
awk -v vfile="$TMP/videos.tsv" -v cfile="$TMP/chunks.tsv" -v tfile="$TMP/terms.tsv" '
function stem(w,   n, suf, sl, i) {
  w = tolower(w)
  sub(/^[^a-z0-9]+/, "", w); sub(/[^a-z0-9]+$/, "", w)
  n = length(w)
  if (n <= 2) return w
  if (n > 4 && substr(w, n-2) == "ies") { w = substr(w, 1, n-3) "y"; n = length(w) }
  else if (n > 4 && substr(w, n-3) == "sses") { w = substr(w, 1, n-2); n = length(w) }
  else if (n > 3 && substr(w, n-1) == "es" && index("sxz", substr(w, n-2, 1)) > 0) { w = substr(w, 1, n-2); n = length(w) }
  else if (n > 3 && substr(w, n-1) == "es" && (substr(w, n-3, 2) == "ch" || substr(w, n-3, 2) == "sh")) { w = substr(w, 1, n-2); n = length(w) }
  else if (n > 3 && substr(w, n, 1) == "s" && substr(w, n-1, 2) != "ss" && substr(w, n-1, 2) != "us" && substr(w, n-1, 2) != "is") { w = substr(w, 1, n-1); n = length(w) }
  n = split("ments ment ations ation ings ing edly ed ers er ions ion ate al ity ness ive ous ly", sf, " ")
  for (i = 1; i <= n; i++) {
    suf = sf[i]; sl = length(suf)
    if (length(w) > sl && length(w) - sl >= 4 && substr(w, length(w)-sl+1) == suf) { w = substr(w, 1, length(w)-sl); break }
  }
  n = length(w)
  if (n > 3 && substr(w, n, 1) == "e") w = substr(w, 1, n-1)
  n = length(w)
  if (n > 3) {
    c = substr(w, n, 1); d = substr(w, n-1, 1)
    if (c == d && index("aeiou", c) == 0) w = substr(w, 1, n-1)
  }
  return w
}
BEGIN { K1 = 1.4; B = 0.72 }
FILENAME == vfile {
  nf = split($0, a, "\t")
  if (nf >= 5) {
    vid = a[1]; prio[vid] = a[2] + 0; title_stems[vid] = " " a[5] " "
  }
  next
}
FILENAME == cfile {
  if (substr($0, 1, 1) == "#") {
    nh = split($0, h, " ")
    for (i = 1; i <= nh; i++) {
      if (h[i] ~ /^#?N=/) { split(h[i], z, "="); N = z[2] + 0 }
      else if (h[i] ~ /^AVG=/) { split(h[i], z, "="); AVG = z[2] + 0 }
    }
    next
  }
  split($0, a, "\t")
  if (a[1] != "") {
    cid = a[1] + 0
    cvid[cid] = a[2]
    cstart[cid] = a[3] + 0
    dl[cid] = a[4] + 0
  }
  next
}
FILENAME == tfile {
  tok = $1; w = $2 + 0
  wt[tok] = w
  if (w >= 0.9) base[tok] = 1
  next
}
{
  tok = $1
  if (!(tok in wt)) next
  df = NF - 1
  if (df <= 0) next
  idf = log(1 + (N - df + 0.5) / (df + 0.5))
  if (idf < 0) idf = 0
  w = wt[tok] * idf * (K1 + 1)
  isb = (tok in base)
  for (i = 2; i <= NF; i++) {
    split($i, p, ":")
    cid = p[1] + 0; tf = p[2] + 0
    d = dl[cid] + 0; if (d <= 0) d = 1
    denom = tf + K1 * (1 - B + B * d / AVG)
    if (denom <= 0) continue
    contrib = w * tf / denom
    if (isb) {
      bscore[cid] += contrib
      cmatch[cid]++
    } else {
      escore[cid] += contrib
    }
  }
}
END {
  if (N <= 0) exit
  for (cid in escore) {
    if (!(cid in bscore)) bscore[cid] = 0
  }
  for (cid in bscore) {
    mb = cmatch[cid] + 0
    cov = 1 + 0.30 * (mb - 1)
    if (cov < 1) cov = 1
    s = bscore[cid] * cov + 0.20 * escore[cid] * (mb > 0 ? 1 : 0.55)
    if (s <= 0) continue
    v = cvid[cid]
    if (v == "") continue
    t = cstart[cid] + 0
    vsc[v SUBSEP t] = s
  }
  for (key in vsc) {
    split(key, ka, SUBSEP)
    v = ka[1]; t = ka[2] + 0
    wsum = 0; wmaxs = -1; wmaxt = t
    for (u = t - 60; u <= t + 120; u += 30) {
      s = vsc[v SUBSEP u]
      if (s > 0) {
        wsum += s
        if (s > wmaxs) { wmaxs = s; wmaxt = u }
      }
    }
    if (!(v in wbest) || wsum > wbest[v]) {
      wbest[v] = wsum
      wtime[v] = wmaxt
    }
  }
  for (v in wbest) {
    nt = 0
    for (t in base) {
      if (index(title_stems[v], " " t " ") > 0) nt++
    }
    tb = 1 + 0.15 * nt
    if (tb > 1.65) tb = 1.65
    sc = wbest[v] * tb
    pr = prio[v] + 0
    if (pr >= 2) sc *= 1.16
    printf "%.6f\t%s\t%d\t%d\t%d\n", sc, v, wtime[v], pr, nt
  }
}' "$TMP/videos.tsv" "$TMP/chunks.tsv" "$TMP/terms.tsv" $post_files \
  | sort -rn -k1,1 | head -n 5 > "$TMP/top.tsv"

if [ ! -s "$TMP/top.tsv" ]; then
  empty_result
  exit 0
fi

if [ -n "${TDS_DEBUG:-}" ]; then
  echo "--- DEBUG top results ---" >&2
  while IFS=$'\t' read -r score vid start prio nt; do
    title=$(awk -F'\t' -v id="$vid" '$1==id {print $4; exit}' "$TMP/videos.tsv")
    echo "$score | https://www.youtube.com/watch?v=$vid&t=${start}s | prio=$prio | title_matches=$nt | $title" >&2
  done < "$TMP/top.tsv"
fi

printf '{"question":"%s","links":[' "$(json_escape "$Q")"
first=1
while IFS=$'\t' read -r score vid start prio nt; do
  [ -z "$vid" ] && continue
  case "$start" in ''|*[!0-9]*) start=0 ;; esac
  if [ "$first" -eq 1 ]; then first=0; else printf ','; fi
  printf '"https://www.youtube.com/watch?v=%s&t=%ss"' "$vid" "$start"
done < "$TMP/top.tsv"
printf ']}\n'
