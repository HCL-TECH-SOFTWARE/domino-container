# Generating the software and product JSON files

For the maintainer of this directory. `gen_container_software_json.sh` turns the two text files into
JSON files and a news feed, and checks the software list against the file list published by HCL.
The generated files are described in [README.md](README.md).

## Quick start

```bash
./gen_container_software_json.sh
```

Required tools: `bash`, `curl`, `git`, `jq`

## Files

| File                           | Description                                                   |
|:-------------------------------|:--------------------------------------------------------------|
| `software.txt`                 | Input: software files, maintained in this repository          |
| `current_version.txt`          | Input: current versions, maintained in this repository        |
| `software_linux_amd64.json`    | Output: software files for Linux, generated from software.txt |
| `product_latest.json`          | Output: latest versions, generated from current_version.txt   |
| `product_news.atom`            | Output: Atom feed with the new versions                       |
| `hcl/hcl_domino_software.json` | HCL file list, downloaded for the check (not committed)       |
| `hcl/software_corrected.txt`   | Proposed corrections, only if needed (not committed)          |

## History and news feed

`changes` in `product_latest.json` is built from the git history of `current_version.txt`:
one entry per commit which changed a version. Uncommitted changes are the first entry.
A shallow clone has a shorter history.

`CHANGES_SINCE` (UTC, `YYYYMMDD` or `YYYYMMDDHHMMSS`) sets where the history starts, also for the
news feed. To keep it for everyone, set the default in the script.
The number of entries is limited by `CHANGES_MAX` (40).

The feed is built from the same history, with these differences:

- Removed versions are not listed.
- If the same change happens again later, it is announced as a new entry.

`publishDateTime` is the date of the last commit of the text file, or the time of the run if
the file has uncommitted changes. It is omitted outside of a git repository.

## Checks

HCL's file list is the source for the file information. It is only used for checking,
nothing of it is added to the JSON files. `current_version.txt` is not compared with HCL.

| Result  | Meaning                                                                            |
|:--------|:-----------------------------------------------------------------------------------|
| Issue   | A line has an invalid format, or `fileID`, file name or SHA256 do not match HCL    |
| Warning | HCL does not list the file any more (neither the `fileID` nor the name). No error. |

Only entries with a `fileID` are compared with HCL. All checks run first, then the results are listed.

If something can be corrected, `hcl/software_corrected.txt` is written. `software.txt` is never
changed. Review the differences and take over what is right:

```bash
diff software.txt hcl/software_corrected.txt
```

A JSON file is not replaced if its text file has lines which cannot be read.

At the end of a run, the versions which differ from the committed `current_version.txt` are listed:

```text
Version changes since the last commit:

  domino latest: 14.5.1FP1 -> 14.5.1FP2
```

## Options

```bash
./gen_container_software_json.sh [-download] [directory with the text files]
```

`-download` gets `software.txt` and `current_version.txt` from the repository first.
**It overwrites the files in the directory.**

| Exit code | Meaning                                       |
|:----------|:----------------------------------------------|
| 0         | OK, there might be warnings                   |
| 1         | A JSON file could not be generated            |
| 2         | JSON files generated, issues found            |
| 3         | JSON files generated, HCL check could not run |

## Settings

Every setting can be overridden by an environment variable. Relative paths start in `TXT_DIR`.

| Variable                  | Default                                 | Description                          |
|:--------------------------|:----------------------------------------|:-------------------------------------|
| `TXT_DIR`                 | script directory                        | Directory with the text files        |
| `SOFTWARE_TXT_FILE`       | `software.txt`                          | Software list                        |
| `VERSION_TXT_FILE`        | `current_version.txt`                   | Current versions                     |
| `SOFTWARE_JSON_FILE`      | `software_linux_amd64.json`             | Software output                      |
| `PRODUCT_JSON_FILE`       | `product_latest.json`                   | Product output                       |
| `HCL_FILES_URL`           | `https://my.hcltechsw.com/files/domino` | HCL file list                        |
| `HCL_DIR`                 | `hcl`                                   | Directory for the HCL list           |
| `HCL_LIST_FILE`           | `hcl_domino_software.json`              | File name of the downloaded list     |
| `SOFTWARE_CORRECTED_FILE` | `software_corrected.txt`                | Proposed corrections, in `HCL_DIR`   |
| `REPO_URL`                | raw GitHub URL of `domino-container`    | Used by `-download`                  |
| `REPO_BRANCH`             | `develop`                               | Used by `-download`                  |
| `REPO_PATH`               | `software`                              | Used by `-download`                  |
| `CURL_MAX_TIME`           | `60`                                    | Timeout of a download in seconds     |
| `CHANGES_MAX`             | `40`                                    | Entries of `changes` in product JSON |
| `CHANGES_SINCE`           | `20261101`                              | Start of `changes` and the feed      |
| `NEWS_FILE`               | `product_news.atom`                     | Atom feed                            |
| `NEWS_MAX`                | `20`                                    | Entries of the feed                  |
| `NEWS_TITLE`              | `Domino Container software news`        | Title of the feed                    |
| `NEWS_LINK`               | GitHub page of `software`               | Link in the feed                     |
| `NEWS_ID`                 | GitHub address of the feed              | Permanent ID, don't change it        |

A directory on the command line takes precedence over `TXT_DIR`.

