#!/usr/bin/env bash
# Print konflate's rendered diff for a pull request as plain text.
# Usage: konflate-diff.sh <main|staging> <pr-number>
set -euo pipefail

cluster="${1:?usage: konflate-diff.sh <main|staging> <pr-number>}"
pr="${2:?usage: konflate-diff.sh <main|staging> <pr-number>}"

json="$(curl -fsS --max-time 60 "https://konflate-${cluster}.zinn.ca/api/prs/${pr}/diff")"

status="$(jq -r '.status' <<<"${json}")"
if [[ "${status}" != "ready" ]]; then
  echo "konflate status for #${pr} on ${cluster}: ${status}" >&2
  exit 1
fi

jq -r '
  def text: (. // "") | gsub("<[^>]*>"; "") | gsub("&lt;"; "<") | gsub("&gt;"; ">")
    | gsub("&#34;|&quot;"; "\"") | gsub("&#39;"; "\u0027") | gsub("&amp;"; "&");
  .diff
  | "rendered head: \(.headSha)",
    "images: \(.images // [] | tojson)",
    "failures: \(.failures // [] | tojson)",
    (.resources[]
      | "### \(.title) [\(.status) +\(.add) -\(.del)]",
        (.unified[] | select(.kind != null)
          | (if .kind == "add" then "+" elif .kind == "del" then "-" else " " end) + (.html | text)))
' <<<"${json}"
