#!/usr/bin/env bash
# Post a review comment on a pull request as the repo-jeeves GitHub App.
# Updates the bot's earlier review comment if there is one.
# Usage: post-review.sh [--dry-run] <pr-number> <body-file>
# Needs GITHUB_BOT_APP_CLIENT_ID and GITHUB_BOT_APP_PRIVATE_KEY, which mise loads from .mise/env.sops.json.
set -euo pipefail

usage="usage: post-review.sh [--dry-run] <pr-number> <body-file>"
dry_run=false
if [[ "${1:-}" == "--dry-run" ]]; then
  dry_run=true
  shift
fi
pr="${1:?${usage}}"
body="${2:?${usage}}"

owner="szinn"
name="k8s-homelab"
repo="${owner}/${name}"
bot="repo-jeeves[bot]"
marker="<!-- claude-pr-review -->"

[[ "${pr}" =~ ^[0-9]+$ ]] || { echo "not a PR number: ${pr}" >&2; exit 1; }
grep -qF -- "${marker}" "${body}" || { echo "${body} does not contain ${marker}" >&2; exit 1; }

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# The credentials go to curl on stdin, so they don't show up in the process list.
app_api() {
  local method="$1" path="$2" data="${3:-}"
  curl -fsS --max-time 30 -X "${method}" -H "Accept: application/vnd.github+json" \
    ${data:+--data "${data}"} -K - "https://api.github.com${path}" \
    <<<"header = \"Authorization: Bearer ${jwt}\""
}

client_id="${GITHUB_BOT_APP_CLIENT_ID:?not set, see .mise/env.sops.json}"
private_key="${GITHUB_BOT_APP_PRIVATE_KEY:?not set, see .mise/env.sops.json}"
private_key="${private_key//\\n/$'\n'}" # the line breaks may be stored as a literal \n

now="$(date +%s)"
claims="$(jq -cn --arg iss "${client_id}" --argjson now "${now}" '{iat: ($now - 60), exp: ($now + 300), iss: $iss}')"
unsigned="$(printf '{"alg":"RS256","typ":"JWT"}' | b64url).$(printf '%s' "${claims}" | b64url)"
signature="$(printf '%s' "${unsigned}" | openssl dgst -sha256 -sign <(printf '%s\n' "${private_key}") -binary | b64url)"
jwt="${unsigned}.${signature}"

installation="$(app_api GET "/repos/${repo}/installation" | jq -er .id)"
scope="$(jq -cn --arg name "${name}" '{repositories: [$name], permissions: {pull_requests: "write"}}')"
token="$(app_api POST "/app/installations/${installation}/access_tokens" "${scope}" | jq -er .token)"

bot_gh() { GH_TOKEN="${token}" gh "$@"; }

# gh applies --jq to each page, so pick the newest match afterwards.
existing="$(bot_gh api --paginate "repos/${repo}/issues/${pr}/comments?per_page=100" |
  jq -rs --arg bot "${bot}" --arg marker "${marker}" \
    '[.[][] | select(.user.login == $bot and (.body | contains($marker))) | .id] | last // empty')"

if [[ "${dry_run}" == true ]]; then
  action="post a new comment"
  [[ -z "${existing}" ]] || action="update comment ${existing}"
  echo "dry run: would ${action} on #${pr} as ${bot}"
elif [[ -n "${existing}" ]]; then
  bot_gh api -X PATCH "repos/${repo}/issues/comments/${existing}" -F "body=@${body}" --jq .html_url
else
  bot_gh api -X POST "repos/${repo}/issues/${pr}/comments" -F "body=@${body}" --jq .html_url
fi
