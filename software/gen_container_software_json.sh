#!/bin/bash
############################################################################
# Copyright Nash!Com, Daniel Nashed 2026  - APACHE 2.0 see LICENSE
############################################################################

# Generate software_linux_amd64.json and product_latest.json from
# software.txt and current_version.txt.
#
# Both text files are checked line by line. Entries with a fileID are also
# validated (file ID, file name, SHA256) against the file list published by HCL.
# All checks run first, then all issues are listed together.
# Files which HCL does not list any more are shown as warnings in a separate list.
# Warnings are not errors and do not change the exit code.
#
# If something can be corrected, a proposal is written to hcl/software_corrected.txt.
# software.txt itself is never changed and the JSON files are built from it.
#
# A JSON file is not replaced if its text file has lines which cannot be read.
#
# Usage: gen_container_software_json.sh [-download] [directory with the text files]
#
#   -download  get software.txt and current_version.txt from the repository first.
#              This overwrites the files in the directory!
#
# Settings, overridden by environment variables. Relative paths start in TXT_DIR.
#
#   TXT_DIR             directory with the text files (script directory)
#                       The directory on the command line takes precedence.
#   SOFTWARE_TXT_FILE   software.txt
#   VERSION_TXT_FILE    current_version.txt
#   SOFTWARE_JSON_FILE  software_linux_amd64.json
#   PRODUCT_JSON_FILE   product_latest.json
#   HCL_FILES_URL       https://my.hcltechsw.com/files/domino
#   HCL_DIR             hcl
#   HCL_LIST_FILE       hcl_domino_software.json
#   SOFTWARE_CORRECTED_FILE  software_corrected.txt  (written into HCL_DIR)
#   REPO_URL            https://raw.githubusercontent.com/HCL-TECH-SOFTWARE/domino-container
#   REPO_BRANCH         develop              (REPO_* is only used by -download)
#   REPO_PATH           software
#   CURL_MAX_TIME       60                   (seconds per download)
#   CHANGES_MAX         40                   (entries of "changes" in the product JSON)
#   CHANGES_SINCE       20261101             (start of "changes" and the feed, YYYYMMDD[HHMMSS] UTC)
#   NEWS_FILE           product_news.atom    (Atom feed with the new versions)
#   NEWS_MAX            20                   (entries of the feed, at most CHANGES_MAX)
#   NEWS_TITLE          Domino Container software news
#   NEWS_LINK           web page of the software directory on GitHub
#   NEWS_ID             permanent ID of the feed
#
# Exit codes: 0 = OK
#             1 = a JSON file could not be generated
#             2 = JSON files generated, issues found
#             3 = JSON files generated, the HCL check could not run

SCRIPT_NAME="$(readlink -f "${BASH_SOURCE[0]}")"
SCRIPT_DIR="${SCRIPT_NAME%/*}"

# Every setting can be overridden by an environment variable of the same name

TXT_DIR="${TXT_DIR:-$SCRIPT_DIR}"

SOFTWARE_TXT_FILE="${SOFTWARE_TXT_FILE:-software.txt}"
VERSION_TXT_FILE="${VERSION_TXT_FILE:-current_version.txt}"
SOFTWARE_JSON_FILE="${SOFTWARE_JSON_FILE:-software_linux_amd64.json}"
PRODUCT_JSON_FILE="${PRODUCT_JSON_FILE:-product_latest.json}"

HCL_FILES_URL="${HCL_FILES_URL:-https://my.hcltechsw.com/files/domino}"
HCL_DIR="${HCL_DIR:-hcl}"
HCL_LIST_FILE="${HCL_LIST_FILE:-hcl_domino_software.json}"
SOFTWARE_CORRECTED_FILE="${SOFTWARE_CORRECTED_FILE:-software_corrected.txt}"

REPO_URL="${REPO_URL:-https://raw.githubusercontent.com/HCL-TECH-SOFTWARE/domino-container}"
REPO_BRANCH="${REPO_BRANCH:-develop}"
REPO_PATH="${REPO_PATH:-software}"

CURL_MAX_TIME="${CURL_MAX_TIME:-60}"
CHANGES_MAX="${CHANGES_MAX:-40}"

# Only changes from this time on are listed in "changes" and in the news feed.
# UTC, YYYYMMDD or YYYYMMDDHHMMSS. Set but empty: the whole history.
CHANGES_SINCE="${CHANGES_SINCE-20261101}"

NEWS_FILE="${NEWS_FILE:-product_news.atom}"
NEWS_MAX="${NEWS_MAX:-20}"
NEWS_TITLE="${NEWS_TITLE:-Domino Container software news}"
NEWS_LINK="${NEWS_LINK:-https://github.com/HCL-TECH-SOFTWARE/domino-container/tree/main/software}"
NEWS_ID="${NEWS_ID:-https://github.com/HCL-TECH-SOFTWARE/domino-container/software/product_news.atom}"

# Time of this run, used for files with uncommitted changes
NOW=$(date -u +%Y%m%d%H%M%S)

TEMP_DIR=
ISSUE_FILE=
WARNING_FILE=
GENERATED_FILE=
CORRECTED_LINES=0
GENERATE_FAILED=0
CHECK_SKIPPED=0


# Report all missing tools at once

check_tools()
{
  local szTool=
  local szMissing=

  for szTool in curl git jq; do
    if ! command -v "$szTool" >/dev/null 2>&1; then
      szMissing="$szMissing $szTool"
    fi
  done

  if [ -n "$szMissing" ]; then
    echo "Required tools not found:$szMissing" >&2
    return 1
  fi
}


# An issue starts in the first column, additional lines are indented

add_issue()
{
  echo "$*" >> "$ISSUE_FILE"
}


# Date of the last change of a file (UTC, YYYYMMDDHHMMSS).
# The date of the last commit, or now if the file has uncommitted changes.

get_file_date_time()
{
  local szFile="$1"
  local szStatus=

  szStatus=$(git status --porcelain -- "$szFile" 2>/dev/null) || return 1

  if [ -n "$szStatus" ]; then
    echo "$NOW"
  else
    TZ=UTC git log -1 --first-parent --date=format-local:%Y%m%d%H%M%S --format=%cd -- "$szFile"
  fi
}


# Build the version changes from the git history of current_version.txt, newest first.
# One entry per commit which changed a version, uncommitted changes are the first one.
# Writes $TEMP_DIR/changes.json. Not written outside of a git repository.

get_version_changes()
{
  local szCommit=
  local szDate=
  local szNewerDate=
  local iCount=0

  if [ ! -s "$VERSION_TXT_FILE" ] || ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    return 0
  fi

  {
    if [ -n "$(git status --porcelain -- "$VERSION_TXT_FILE")" ]; then
      echo "- $NOW"
    fi

    TZ=UTC git log --first-parent --date=format-local:%Y%m%d%H%M%S --format='%H %cd' -- "$VERSION_TXT_FILE" 2>/dev/null
  } > "$TEMP_DIR/revisions.txt"

  : > "$TEMP_DIR/changes.lines"

  # Compare each revision with the next older one
  while read -r szCommit szDate; do

    if [ "$iCount" -ge "$CHANGES_MAX" ]; then
      break
    fi

    if [ "$szCommit" = "-" ]; then
      cp -f "$VERSION_TXT_FILE" "$TEMP_DIR/older.txt"
    else
      git show "$szCommit:./$VERSION_TXT_FILE" > "$TEMP_DIR/older.txt" 2>/dev/null || continue
    fi

    # Revisions are sorted by date, nothing older is of interest
    if [ -n "$szNewerDate" ] && [[ "$szNewerDate" < "$CHANGES_SINCE" ]]; then
      break
    fi

    if [ -n "$szNewerDate" ]; then
      jq -nc --arg date "$szNewerDate" --rawfile old "$TEMP_DIR/older.txt" --rawfile new "$TEMP_DIR/newer.txt" '
        def versions:
          [ split("\n")[] | rtrimstr("\r") | select(startswith("#") | not) | split("|")
            | select(length >= 2) | {key: .[0], value: (.[1:] | join(""))} ] | from_entries;
        def entry:
          capture("^(?<product>.+)-(?<release>[0-9][0-9.]*)$") // {product: ., release: "latest"};

        ($old | versions) as $o
        | ($new | versions) as $n
        | [ ( $n | to_entries[] | select($o[.key] != .value)
              | (.key | entry)
                + (if $o[.key] == null then {} else {previousVersion: $o[.key]} end)
                + {version: .value} ),
            ( $o | to_entries[] | select($n[.key] == null)
              | (.key | entry) + {previousVersion: .value} ) ]
        | select(length > 0)
        | {publishDateTime: $date, product: .}
      ' > "$TEMP_DIR/change.json"

      if [ -s "$TEMP_DIR/change.json" ]; then
        cat "$TEMP_DIR/change.json" >> "$TEMP_DIR/changes.lines"
        iCount=$((iCount + 1))
      fi
    fi

    mv -f "$TEMP_DIR/older.txt" "$TEMP_DIR/newer.txt"
    szNewerDate=$szDate

  done < "$TEMP_DIR/revisions.txt"

  jq -s '.' "$TEMP_DIR/changes.lines" > "$TEMP_DIR/changes.json"
}


# Write an Atom feed with the new versions of the latest changes.
# The entry ID is built from the content, so readers don't show an entry twice
# if its date changes. Without changes (or outside of git) no file is written.

write_news_feed()
{
  local iCount=

  if [ ! -s "$TEMP_DIR/changes.json" ]; then
    return 0
  fi

  # Walk through the history from old to new.
  # A change which is exactly taken back later is dropped together with the correction.
  # A change which happens again gets a numbered ID, to be shown as new.
  # Removed versions are no news.
  jq --argjson max "$NEWS_MAX" '
    reverse as $steps
    | [ $steps | to_entries[] | .key as $step | .value.product[]
        | select(.version != null) | . + {step: $step} ]
    | reduce .[] as $p ({kept: [], seen: {}};
        "\($p.product)-\($p.release)-\($p.previousVersion // "")-\($p.version)" as $change
        | .seen[$change] += 1
        | .seen[$change] as $count
        | ([ .kept | to_entries[]
             | select(.value.product == $p.product and .value.release == $p.release) | .key ] | last) as $i
        | if $i != null and $p.previousVersion != null
             and .kept[$i].previousVersion == $p.version and .kept[$i].version == $p.previousVersion
          then del(.kept[$i])
          else .kept += [$p + {id: (if $count > 1 then "\($change)-\($count)" else $change end)}]
          end)
    | [ .kept | group_by(.step) | reverse[]
        | {publishDateTime: $steps[.[0].step].publishDateTime, product: ., id: (map(.id) | join(",") | @uri)} ]
    | .[:$max]
  ' "$TEMP_DIR/changes.json" > "$TEMP_DIR/news.json" || return 1

  iCount=$(jq 'length' "$TEMP_DIR/news.json" | tr -d '\r')

  # A feed without entries is written too, so the address always answers
  if ! jq -r --arg title "$NEWS_TITLE" --arg link "$NEWS_LINK" --arg id "$NEWS_ID" --arg empty "${CHANGES_SINCE:-$NOW}" '
    def date: "\(.[0:4])-\(.[4:6])-\(.[6:8])T\(.[8:10]):\(.[10:12]):\(.[12:14])Z";
    def name: if .release == "latest" then .product else "\(.product) \(.release)" end;

    "<?xml version=\"1.0\" encoding=\"utf-8\"?>",
    "<feed xmlns=\"http://www.w3.org/2005/Atom\">",
    "  <title>\($title | @html)</title>",
    "  <id>\($id | @html)</id>",
    "  <link href=\"\($link | @html)\"/>",
    "  <updated>\(.[0].publishDateTime // $empty | date)</updated>",
    "  <author><name>\($title | @html)</name></author>",
    ( .[]
      | "  <entry>",
        "    <title>\([.product[] | "\(.product) \(.version)"] | unique | join(", ") | @html)</title>",
        "    <id>urn:software-news:\(.id)</id>",
        "    <link href=\"\($link | @html)\"/>",
        "    <updated>\(.publishDateTime | date)</updated>",
        "    <content type=\"text\">\([.product[] | "\(name): \(.version)"] | join("\n") | @html)</content>",
        "  </entry>" ),
    "</feed>"
  ' "$TEMP_DIR/news.json" > "$NEWS_FILE.tmp"; then
    add_issue "$NEWS_FILE: cannot be written"
    GENERATE_FAILED=1
    rm -f "$NEWS_FILE.tmp"
    return 1
  fi

  mv -f "$NEWS_FILE.tmp" "$NEWS_FILE"
  printf '  %-28s %4s entries\n' "$NEWS_FILE" "$iCount" >> "$GENERATED_FILE"
}


# List the versions which differ from the committed current_version.txt.
# Nothing is shown without changes or outside of a git repository.

show_version_changes()
{
  local szResult=

  if [ ! -s "$TEMP_DIR/changes.json" ]; then
    return 0
  fi

  szResult=$(jq -r --arg now "$NOW" '
    .[0] | select(.publishDateTime == $now) | .product[]
    | "  \(.product) \(.release): "
      + (if .previousVersion == null then "\(.version) (new)"
         elif .version == null then "\(.previousVersion) (removed)"
         else "\(.previousVersion) -> \(.version)" end)
  ' "$TEMP_DIR/changes.json" | tr -d '\r')

  if [ -n "$szResult" ]; then
    echo
    echo "Version changes since the last commit:"
    echo
    echo "$szResult"
  fi
}


# Download both text files from the repository.
# The existing files are only replaced if both downloads succeed.

download_txt_files()
{
  local szFile=
  local szName=

  # The name in the repository is the file name without a local path
  for szFile in "$SOFTWARE_TXT_FILE" "$VERSION_TXT_FILE"; do
    szName=${szFile##*/}

    if ! curl -sfL --max-time "$CURL_MAX_TIME" "$REPO_URL/$REPO_BRANCH/$REPO_PATH/$szName" -o "$TEMP_DIR/$szName"; then
      echo "Cannot download $szName from branch $REPO_BRANCH" >&2
      return 1
    fi
  done

  for szFile in "$SOFTWARE_TXT_FILE" "$VERSION_TXT_FILE"; do
    cp -f "$TEMP_DIR/${szFile##*/}" "$szFile" || return 1
  done

  echo "Downloaded $SOFTWARE_TXT_FILE and $VERSION_TXT_FILE from branch $REPO_BRANCH"
}


# Read a text file with a jq filter, collect its issues and write the JSON file.
# The parsed entries are kept in $TEMP_DIR/<key>.parsed for further checks.

txt_to_json()
{
  local szTxtFile="$1"
  local szJsonFile="$2"
  local szKey="$3"
  local szFilter="$4"
  local szParsed="$TEMP_DIR/$szKey.parsed"
  local szDateTime=
  local szChanges=
  local szLines='
    def issue($text): "\($file):\(.n) \($text)";
    def plain: test("^[A-Za-z0-9._+-]+$");
    [ inputs
      | {n: input_line_number, t: rtrimstr("\r")}
      | select(.t != "" and (.t | startswith("#") | not))
      | .f = (.t | split("|")) ]'

  if [ ! -s "$szTxtFile" ]; then
    add_issue "$szTxtFile: file not found or empty, $szJsonFile not written"
    GENERATE_FAILED=1
    return 1
  fi

  if ! jq -Rn --arg file "$szTxtFile" "$szLines | $szFilter" "$szTxtFile" > "$szParsed"; then
    add_issue "$szTxtFile: cannot be parsed, $szJsonFile not written"
    GENERATE_FAILED=1
    rm -f "$szParsed"
    return 1
  fi

  jq -r '.issues[]' "$szParsed" | tr -d '\r' >> "$ISSUE_FILE"

  if ! jq -e '.invalid == 0' "$szParsed" >/dev/null; then
    add_issue "$szJsonFile not written, because $szTxtFile has invalid lines"
    GENERATE_FAILED=1
    return 1
  fi

  szDateTime=$(get_file_date_time "$szTxtFile")

  if [ -z "$szDateTime" ]; then
    echo "Warning: No git date for $szTxtFile, publishDateTime is omitted" >&2
  fi

  # Only the product JSON gets the version changes
  echo null > "$TEMP_DIR/none.json"
  szChanges="$TEMP_DIR/none.json"

  if [ "$szKey" = "product" ] && [ -s "$TEMP_DIR/changes.json" ]; then
    szChanges="$TEMP_DIR/changes.json"
  fi

  if ! jq --arg date "$szDateTime" --arg key "$szKey" --slurpfile changes "$szChanges" \
       '(if $date == "" then {} else {publishDateTime: $date} end) + {($key): [.entries[].e]}
        + (if $changes[0] == null then {} else {changes: $changes[0]} end)' \
       "$szParsed" > "$szJsonFile.tmp"; then
    add_issue "$szJsonFile: cannot be written"
    GENERATE_FAILED=1
    rm -f "$szJsonFile.tmp"
    return 1
  fi

  mv -f "$szJsonFile.tmp" "$szJsonFile"
  printf '  %-28s %4s entries\n' "$szJsonFile" "$(jq '.entries | length' "$szParsed" | tr -d '\r')" >> "$GENERATED_FILE"

  if [ "$szKey" = "product" ]; then
    write_news_feed
  fi
}


# Write a proposal with corrections next to the HCL list. software.txt is never changed.
# Only unambiguous corrections are made, all other lines are copied unchanged.

write_corrected()
{
  local szHclFile="$1"
  local szCorrected="$HCL_DIR/$SOFTWARE_CORRECTED_FILE"

  if [ "$szCorrected" -ef "$SOFTWARE_TXT_FILE" ]; then
    echo "Warning: Corrected file would overwrite $SOFTWARE_TXT_FILE, not written" >&2
    return 1
  fi

  if ! jq -Rrn --slurpfile hcl "$szHclFile" '
    (reduce $hcl[0].files[] as $h ({}; .[$h.id] = $h)) as $byId
    | (reduce $hcl[0].files[] as $h ({}; .[$h.name] += [$h])) as $byName
    | def corrected:
      split("|") as $f
      | if length == 0 or startswith("#") or ($f | length) != 5 then .
        else
          $f as [$product, $version, $files, $id, $sha256]
          | ($files | split(",")) as $names
          | $byId[$id] as $hclById
          | ([$names[] | $byName[.] // empty | .[] | select(.id != $id)] | unique_by(.id)) as $other
          | {files: $files, id: $id, sha256: $sha256}
          | if $id == "x" then .
            elif $hclById != null and any($names[]; . == $hclById.name) then
              .sha256 = $hclById.checksums.sha256
            elif ($other | length) == 1 then
              .id = $other[0].id | .sha256 = $other[0].checksums.sha256
            elif ($other | length) == 0 and $hclById != null and $hclById.checksums.sha256 == $sha256
                 and ($names | length) == 1 then
              .files = $hclById.name
            else . end
          | [$product, ($version | sub(":+$"; "")), .files, .id, .sha256] | join("|")
        end;

    inputs | rtrimstr("\r") | corrected
  ' "$SOFTWARE_TXT_FILE" > "$TEMP_DIR/corrected.txt"; then
    echo "Warning: Cannot create the corrected file" >&2
    return 1
  fi

  # Compare without line ending differences
  tr -d '\r' < "$TEMP_DIR/corrected.txt" > "$TEMP_DIR/corrected.lf"
  tr -d '\r' < "$SOFTWARE_TXT_FILE" | sed -e '$a\' > "$TEMP_DIR/original.lf"

  if cmp -s "$TEMP_DIR/original.lf" "$TEMP_DIR/corrected.lf"; then
    return 0
  fi

  cp -f "$TEMP_DIR/corrected.lf" "$szCorrected" || return 1
  CORRECTED_LINES=$(diff "$TEMP_DIR/original.lf" "$TEMP_DIR/corrected.lf" | grep -c '^>')
}


# Validate the entries which have a fileID against the file list of HCL.
# The list is only used for validation.

check_against_hcl()
{
  local szParsed="$1"
  local szHclFile="$HCL_DIR/$HCL_LIST_FILE"

  # Never leave an outdated proposal behind
  if [ ! "$HCL_DIR/$SOFTWARE_CORRECTED_FILE" -ef "$SOFTWARE_TXT_FILE" ]; then
    rm -f "$HCL_DIR/$SOFTWARE_CORRECTED_FILE"
  fi

  if [ ! -s "$szParsed" ]; then
    CHECK_SKIPPED=1
    return 1
  fi

  if ! mkdir -p "$HCL_DIR"; then
    echo "Warning: Cannot create directory $HCL_DIR, HCL check skipped" >&2
    CHECK_SKIPPED=1
    return 1
  fi

  # The directory ignores itself, nothing from HCL is committed.
  # Only for a new (empty) directory, to never ignore files of an existing one.
  if [ -z "$(ls -A "$HCL_DIR")" ]; then
    echo '*' > "$HCL_DIR/.gitignore"
  fi

  # Always check against a fresh download, an older copy is not used
  if ! curl -sfL --max-time "$CURL_MAX_TIME" "$HCL_FILES_URL" -o "$szHclFile.tmp"; then
    echo "Warning: Cannot download $HCL_FILES_URL, HCL check skipped" >&2
    rm -f "$szHclFile.tmp"
    CHECK_SKIPPED=1
    return 1
  fi

  mv -f "$szHclFile.tmp" "$szHclFile"

  if ! jq -rn --slurpfile our "$szParsed" --slurpfile hcl "$szHclFile" --arg file "$SOFTWARE_TXT_FILE" '
    def show: "fileID=\(.id) name=\(.name) sha256=\(.checksums.sha256)";

    if ($hcl[0].files | length) == 0 then error("HCL file list is empty") else . end
    | (reduce $hcl[0].files[] as $f ({}; .[$f.id] = $f)) as $byId
    | (reduce $hcl[0].files[] as $f ({}; .[$f.name] += [$f])) as $byName
    | [ $our[0].entries[]
        | select(.e.fileID)
        | .e as $o
        | [$o.fileName, ($o.altFileName // empty)] as $names
        | $byId[$o.fileID] as $f
        | {n: .n, o: $o, f: $f,
           byName: [$names[] | $byName[.] // empty | .[] | select(.id != $o.fileID)],
           ok: ($f != null and $f.checksums.sha256 == $o.sha256 and any($names[]; . == $f.name))} ]
    # Neither the fileID nor the file name is known: HCL does not have the file any more
    | def gone: .f == null and (.byName | length) == 0;
      ( .[] | select(gone)
        | "W|\($file):\(.n) \(.o.product) \(.o.version) \(.o.fileName) fileID=\(.o.fileID)" ),
      ( .[] | select((.ok or gone) | not)
        | "\($file):\(.n) \(.o.product) \(.o.version) \(.o.fileName): differs from HCL",
          "  ours       : fileID=\(.o.fileID) sha256=\(.o.sha256)",
          (if .f == null then "  HCL        : fileID not found" else "  HCL by ID  : \(.f | show)" end),
          (.byName[] | "  HCL by name: \(show)") ),
      "Validated \(length) entries with a fileID against HCL"
  ' > "$TEMP_DIR/hcl_result.txt"; then
    echo "Warning: Cannot validate against the HCL file list" >&2
    CHECK_SKIPPED=1
    return 1
  fi

  tr -d '\r' < "$TEMP_DIR/hcl_result.txt" > "$TEMP_DIR/hcl_result.lf"

  # The last line is the summary, everything before are warnings (W|) and issues
  sed -n 's/^W|//p' "$TEMP_DIR/hcl_result.lf" >> "$WARNING_FILE"
  sed -e '$d' -e '/^W|/d' "$TEMP_DIR/hcl_result.lf" >> "$ISSUE_FILE"
  tail -n 1 "$TEMP_DIR/hcl_result.lf"

  write_corrected "$szHclFile"
}


# software.txt: product|version|fileName[,altFileName or url]|fileID|sha256
# fileID "x" means there is no HCL file ID

SOFTWARE_FILTER='
map(
  if (.f | length) != 5 then
    {invalid: 1, issues: [issue("expected 5 fields, found \(.f | length): \(.t)")]}
  elif (.f[2] | split(",") | length) > 2 then
    {invalid: 1, issues: [issue("more than two file names: \(.f[2])")]}
  else
    .f as [$product, $version, $files, $id, $sha256]
    | ($files | split(",")) as $names
    | ($names[1] // "") as $second
    | ($second | test("^https?://")) as $isUrl
    | {invalid: 0, n: .n,
       e: ({product: $product, version: $version, fileName: ($names[0] // "")}
           + (if $second == "" then {} elif $isUrl then {url: $second} else {altFileName: $second} end)
           + (if $id == "x" then {} else {fileID: $id} end)
           + {sha256: $sha256}),
       issues: [
         (if ($product | plain) then empty else issue("invalid character in product: \($product)") end),
         (if ($version | plain) then empty else issue("invalid character in version: \($version)") end),
         (if ($names[0] // "" | plain) then empty else issue("invalid character in file name: \($files)") end),
         (if $second == "" or $isUrl or ($second | plain) then empty
          else issue("invalid second file name or URL: \($second)") end),
         (if $id != "" then empty else issue("fileID is empty") end),
         (if ($sha256 | test("^[0-9a-f]{64}$")) then empty else issue("invalid SHA256: \($sha256)") end)
       ]}
  end
)
| {invalid: (map(.invalid) | add // 0), issues: map(.issues[]), entries: map(select(.invalid == 0) | {n, e})}'


# current_version.txt: product[-release]|version[|fixpack[|interim fix]]
# The version is the concatenation of those fields, the same way build.sh reads it.
# A product without a release suffix is the overall latest version: release "latest"

PRODUCT_FILTER='
map(
  if (.f | length) < 2 or (.f | length) > 4 then
    {invalid: 1, issues: [issue("expected 2 to 4 fields, found \(.f | length): \(.t)")]}
  else
    (.f[1:] | join("")) as $version
    | {invalid: 0, n: .n,
       e: (((.f[0] | capture("^(?<product>.+)-(?<release>[0-9][0-9.]*)$")) // {product: .f[0], release: "latest"})
           + {version: $version}),
       issues: [
         (if (.f[0] | plain) then empty else issue("invalid character in product: \(.f[0])") end),
         (if ($version | plain) then empty else issue("invalid or empty version: \(.t)") end)
       ]}
  end
)
| {invalid: (map(.invalid) | add // 0), issues: map(.issues[]), entries: map(select(.invalid == 0) | {n, e})}'

echo

DOWNLOAD=0

for szArg in "$@"; do
  case "$szArg" in
    -download) DOWNLOAD=1 ;;
    -*)        echo "Invalid option: $szArg" >&2; exit 1 ;;
    *)         TXT_DIR="$szArg" ;;
  esac
done

cd "$TXT_DIR" || exit 1

check_tools || exit 1

# Normalize to YYYYMMDDHHMMSS
if [ -n "$CHANGES_SINCE" ]; then
  if ! [[ "$CHANGES_SINCE" =~ ^[0-9]{8}([0-9]{6})?$ ]]; then
    echo "Invalid CHANGES_SINCE, expected YYYYMMDD or YYYYMMDDHHMMSS: $CHANGES_SINCE" >&2
    exit 1
  fi

  if [ "${#CHANGES_SINCE}" = "8" ]; then
    CHANGES_SINCE="${CHANGES_SINCE}000000"
  fi
fi

TEMP_DIR=$(mktemp -d) || exit 1
trap 'rm -rf "$TEMP_DIR"' EXIT

ISSUE_FILE="$TEMP_DIR/issues.txt"
: > "$ISSUE_FILE"
WARNING_FILE="$TEMP_DIR/warnings.txt"
: > "$WARNING_FILE"
GENERATED_FILE="$TEMP_DIR/generated.txt"
: > "$GENERATED_FILE"

if [ "$DOWNLOAD" = "1" ]; then
  download_txt_files || exit 1
fi

get_version_changes

# Run all steps, even if one of them reports issues
txt_to_json "$SOFTWARE_TXT_FILE" "$SOFTWARE_JSON_FILE" software "$SOFTWARE_FILTER"
txt_to_json "$VERSION_TXT_FILE" "$PRODUCT_JSON_FILE" product "$PRODUCT_FILTER"

echo

check_against_hcl "$TEMP_DIR/software.parsed"

echo

if [ -s "$ISSUE_FILE" ]; then
  echo "Issues found: $(grep -c '^[^ ]' "$ISSUE_FILE")"
  echo
  cat "$ISSUE_FILE"
else
  echo "Entries OK"
fi

if [ -s "$WARNING_FILE" ]; then
  echo
  echo "Warnings, not listed by HCL any more: $(grep -c . "$WARNING_FILE")"
  echo
  cat "$WARNING_FILE"
fi

if [ "$CORRECTED_LINES" != "0" ]; then
  echo
  echo "Proposed corrections for $CORRECTED_LINES lines: $HCL_DIR/$SOFTWARE_CORRECTED_FILE"
fi

show_version_changes

if [ -s "$GENERATED_FILE" ]; then
  echo
  echo "Generated files:"
  echo
  cat "$GENERATED_FILE"
fi

echo

if [ "$GENERATE_FAILED" = "1" ]; then
  exit 1
fi

if [ -s "$ISSUE_FILE" ]; then
  exit 2
fi

if [ "$CHECK_SKIPPED" = "1" ]; then
  exit 3
fi

exit 0

