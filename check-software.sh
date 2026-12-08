#!/bin/bash
############################################################################
# Copyright Nash!Com, Daniel Nashed 2026  - APACHE 2.0 see LICENSE
############################################################################

# List the software updates available in the repository, to know when to pull.
# Located in the main directory of the repository. The product JSON file is
# downloaded and compared with the local copy. Nothing local is changed.
#
# Usage: check_software.sh [-h] [-history] [-json] [product ...]
#
#   -history  list the version changes of the repository, newest first
#   -json     output as JSON, for automation
#   product   only report changes of these products (default: all)
#
# Settings, overridden by environment variables:
#
#   REPO_URL           https://raw.githubusercontent.com/HCL-TECH-SOFTWARE/domino-container
#   REPO_BRANCH        branch the local repository pulls from, else main
#   REPO_PATH          software
#   PRODUCT_JSON_FILE  product_latest.json
#   CURL_MAX_TIME      60   (seconds)
#
# Exit codes: 0 = no updates (or history listed)
#             1 = the check failed
#             2 = updates found

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_URL="${REPO_URL:-https://raw.githubusercontent.com/HCL-TECH-SOFTWARE/domino-container}"
REPO_PATH="${REPO_PATH:-software}"
PRODUCT_JSON_FILE="${PRODUCT_JSON_FILE:-product_latest.json}"
CURL_MAX_TIME="${CURL_MAX_TIME:-60}"

# jq function: is the product of an entry one of the requested products
JQ_WANTED='def wanted: .product as $p | ($ARGS.positional | length) == 0 or any($ARGS.positional[]; . == $p);'

# jq function: one entry as a line of text
JQ_LINE='def line: "  \(.product)" + (if .release == "latest" then "" else " \(.release)" end) + ": \(.version)";'


log_error()
{
  echo "$*" >&2
}


# Title underlined with dashes

print_header()
{
  echo
  echo "$1"
  echo "${1//?/-}"
}


# JSON array of the new versions, the dates are not relevant.
# Removed versions are not reported.

get_updates()
{
  local szOldFile="$1"
  local szNewFile="$2"
  shift 2

  jq -n --slurpfile old "$szOldFile" --slurpfile new "$szNewFile" "$JQ_WANTED"'
    def versions: [ .product[] | {key: "\(.product) \(.release)", value: .} ] | from_entries;

    ($old[0] | versions) as $o
    | ($new[0] | versions) as $n
    | [ $n | to_entries[] | select($o[.key].version != .value.version)
        | {product: .value.product, release: .value.release}
          + (if $o[.key] then {previousVersion: $o[.key].version} else {} end)
          + {version: .value.version}
        | select(wanted) ]
  ' --args "$@"
}


# JSON array of the version changes recorded in the product JSON file

get_history()
{
  local szFile="$1"
  shift

  jq "$JQ_WANTED"'
    [ .changes[]?
      | .product |= map(select(.version != null and wanted))
      | select(.product | length > 0) ]
  ' "$szFile" --args "$@"
}


for szTool in curl jq; do
  if ! command -v "$szTool" >/dev/null 2>&1; then
    log_error "Required tool not found: $szTool"
    exit 1
  fi
done

HISTORY=
JSON=
PRODUCTS=()

for szArg in "$@"; do
  case "$szArg" in
    -h)
      echo "Usage: $(basename "$0") [-h] [-history] [-json] [product ...]"
      exit 0
      ;;
    -history)
      HISTORY=1
      ;;
    -json)
      JSON=1
      ;;
    -*)
      log_error "Invalid option: $szArg"
      exit 1
      ;;
    *)
      PRODUCTS+=("$szArg")
      ;;
  esac
done

# Branch the local repository pulls from, which can differ from the local name.
# Without a remote branch the local name is used, without git it is main.
CURRENT_BRANCH=$(git -C "$SCRIPT_DIR" symbolic-ref -q --short HEAD 2>/dev/null)
PULL_BRANCH=$(git -C "$SCRIPT_DIR" config "branch.$CURRENT_BRANCH.merge" 2>/dev/null)
PULL_BRANCH="${PULL_BRANCH#refs/heads/}"
PULL_BRANCH="${PULL_BRANCH:-$CURRENT_BRANCH}"
REPO_BRANCH="${REPO_BRANCH:-${PULL_BRANCH:-main}}"
UPDATE_URL="$REPO_URL/$REPO_BRANCH/$REPO_PATH/$PRODUCT_JSON_FILE"
LOCAL_FILE="$SCRIPT_DIR/$REPO_PATH/$PRODUCT_JSON_FILE"

TEMP_DIR=$(mktemp -d) || exit 1
trap 'rm -rf "$TEMP_DIR"' EXIT

if ! curl -sfL --max-time "$CURL_MAX_TIME" "$UPDATE_URL" -o "$TEMP_DIR/new.json"; then
  log_error "Cannot download $UPDATE_URL"
  log_error "Another branch can be specified with REPO_BRANCH"
  exit 1
fi

if ! jq -e '.product | length > 0' "$TEMP_DIR/new.json" >/dev/null 2>&1; then
  log_error "No product information in $UPDATE_URL"
  exit 1
fi

if [ -n "$HISTORY" ]; then
  if ! get_history "$TEMP_DIR/new.json" "${PRODUCTS[@]}" > "$TEMP_DIR/result.json"; then
    log_error "Cannot read the history of $PRODUCT_JSON_FILE"
    exit 1
  fi

  if [ -n "$JSON" ]; then
    jq --arg branch "$REPO_BRANCH" '{branch: $branch, changes: .}' "$TEMP_DIR/result.json" | tr -d '\r'
    exit 0
  fi

  if jq -e 'length == 0' "$TEMP_DIR/result.json" >/dev/null; then
    echo "No history on $REPO_BRANCH"
    exit 0
  fi

  print_header "Software history on $REPO_BRANCH"
  jq -r "$JQ_LINE"'
    def date_time: "\(.[0:4])-\(.[4:6])-\(.[6:8]) \(.[8:10]):\(.[10:12]) UTC";

    .[] | (.publishDateTime // "" | date_time) as $date
    | "", $date, ($date | gsub("."; "-")), (.product[] | line)
  ' "$TEMP_DIR/result.json" | tr -d '\r'
  echo
  exit 0
fi

if [ -s "$LOCAL_FILE" ]; then
  cp -f "$LOCAL_FILE" "$TEMP_DIR/old.json" || exit 1
else
  echo '{"product":[]}' > "$TEMP_DIR/old.json"
fi

# A local file which is newer than the repository has nothing to pull
if jq -e --slurpfile old "$TEMP_DIR/old.json" '(.publishDateTime // "") < ($old[0].publishDateTime // "")' "$TEMP_DIR/new.json" >/dev/null 2>&1; then
  cp -f "$TEMP_DIR/new.json" "$TEMP_DIR/old.json" || exit 1
fi

if ! get_updates "$TEMP_DIR/old.json" "$TEMP_DIR/new.json" "${PRODUCTS[@]}" > "$TEMP_DIR/result.json"; then
  log_error "Cannot compare the versions with $LOCAL_FILE"
  exit 1
fi

RESULT=2
if jq -e 'length == 0' "$TEMP_DIR/result.json" >/dev/null; then
  RESULT=0
fi

if [ -n "$JSON" ]; then
  jq --arg branch "$REPO_BRANCH" '{branch: $branch, updates: .}' "$TEMP_DIR/result.json" | tr -d '\r'
  exit "$RESULT"
fi

if [ "$RESULT" = "0" ]; then
  echo "No software updates on $REPO_BRANCH"
  exit 0
fi

print_header "Software updates on $REPO_BRANCH"
echo
jq -r "$JQ_LINE"' .[] | line' "$TEMP_DIR/result.json" | tr -d '\r'
echo

# "git pull" only applies to the branch the local repository pulls from
if [ "$REPO_BRANCH" = "$PULL_BRANCH" ]; then
  echo "Update with: git pull"
  echo
fi

exit "$RESULT"

