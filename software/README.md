## Description

This directory is used to host the installation packages that will be used inside of a Docker image. 

All packages required for building the corresponding image should be located in this folder without using any sub folders. You must download the software before building the image(s). File names are important so please keep the default file names.

##  Software Repository Server
The software repository server is used by the build scripts to download IBM software packages rather than adding them to the image. It is not required to start or stop this repository server manually, all actions are taken care of in the build scripts. However, we are providing the script ```software-repo.sh``` for manual handling in case its required.

### Hosting this software repository

To build the Docker images an NGINX server will be serving this folder so that it can be used as a source for automated software downloads. It is possible to host this repository elsewhere in your corporate environment as long as it is accessible via HTTP and the folder structure and file names remain the same.

### Using the Software Repository Server

Use the script ```software-repo.sh``` to start or stop an NGINX container which will host this directory for HTTP access. The script also allows to obtain the IP address of the container using the command ```software-repo.sh ip```

When the software repository server is no longer needed you can shut down and remove the container using the command ```software-repo.sh stopremove```

## What to download

This directory is supposed to contain the original downloaded files from [My HCLSoftware Portal](https://my.hcltechsw.com/). 
Make sure to keep the file name unchanged otherwise build scripts will not work.
The build script shows missing download packages and points you to the right download location.

# Software and product information as JSON

`gen_container_software_json.sh` turns the two text files of this directory into JSON files
and checks the software list against the file list published by HCL.

## Quick start

```bash
./gen_container_software_json.sh
```

Required tools: `bash`, `curl`, `git`, `jq`

## Files

| File                          | Description                                                   |
|-------------------------------|---------------------------------------------------------------|
| `software.txt`                | Input: software files, maintained in this repository          |
| `current_version.txt`         | Input: current versions, maintained in this repository        |
| `software_linux_amd64.json`   | Output: software files for Linux, generated from software.txt |
| `product_latest.json`         | Output: latest versions, generated from current_version.txt   |
| `product_news.atom`           | Output: Atom feed with the new versions                       |
| `hcl/hcl_domino_software.json`| HCL file list, downloaded for the check (not committed)       |
| `hcl/software_corrected.txt`  | Proposed corrections, only if needed (not committed)          |

## software_linux_amd64.json

```json
{
  "publishDateTime": "20261208140103",
  "software": [
    {
      "product": "domino",
      "version": "14.0FP2",
      "fileName": "Domino_1400FP2_Linux.tar",
      "altFileName": "Domino_140FP2_Linux.tar",
      "fileID": "XN8KJutYRTZokm1rq0Yjt",
      "sha256": "1785787ef9daefa126eb4c3db6973766d98c9274fb83b6d35ade929406bdc487"
    }
  ]
}
```

| Field             | Description                                                        |
|-------------------|--------------------------------------------------------------------|
| `publishDateTime` | Last change of software.txt (UTC, `YYYYMMDDHHMMSS`)                |
| `product`         | Product name                                                       |
| `version`         | Version. Language packs have a language prefix, like `DE-14.5`     |
| `fileName`        | Name of the file                                                   |
| `altFileName`     | Optional: second name of the same file                             |
| `url`             | Optional: download address, for files which are not provided by HCL |
| `fileID`          | Optional: HCL file ID                                              |
| `sha256`          | SHA256 checksum of the file                                        |

## product_latest.json

```json
{
  "publishDateTime": "20261208140103",
  "product": [
    { "product": "domino", "release": "latest", "version": "14.5.1FP1" },
    { "product": "domino", "release": "14.0", "version": "14.0FP5" }
  ]
}
```

| Field             | Description                                                              |
|-------------------|--------------------------------------------------------------------------|
| `publishDateTime` | Last change of current_version.txt (UTC, `YYYYMMDDHHMMSS`)               |
| `product`         | Product name                                                             |
| `release`         | Release branch, or `latest` for the overall latest version               |
| `version`         | Latest version of the release                                            |
| `changes`         | Version changes, see below                                               |

### changes

The history of the versions, built from the git history of `current_version.txt`. Newest first,
one entry per commit which changed a version. Uncommitted changes are the first entry.

```json
  "changes": [
    {
      "publishDateTime": "20261208154500",
      "product": [
        { "product": "domino", "release": "latest", "previousVersion": "14.5.1FP1", "version": "14.5.1FP2" }
      ]
    }
  ]
```

A new version has no `previousVersion`, a removed one has no `version`.
`CHANGES_SINCE` (UTC, `YYYYMMDD` or `YYYYMMDDHHMMSS`) sets where the history starts, also for the
news feed. To keep it for everyone, set the default in the script.
The number of entries is limited by `CHANGES_MAX` (40). A shallow clone has a shorter history.

To show what changed since an older copy, take the entries which are newer than its `publishDateTime`:

```bash
since=$(jq -r .publishDateTime product_latest_old.json)
```

```bash
jq --arg since "$since" '[.changes[] | select(.publishDateTime > $since)]' product_latest.json
```

## product_news.atom

An Atom feed with the newest 20 changes, showing the new versions. Subscribe with any feed reader:

```text
https://raw.githubusercontent.com/HCL-TECH-SOFTWARE/domino-container/main/software/product_news.atom
```

It is built from the same history as `changes`, with these differences:

- Removed versions are not listed.
- A change which was exactly taken back is not listed, and neither is the correction.
- If the same change happens again later, it is announced as a new entry.

## Find the latest version

Find the latest version of a product:

```bash
jq -r '.product[] | select(.product == "domino" and .release == "latest") | .version' product_latest.json
```

`publishDateTime` is the date of the last commit of the text file, or the time of the run if
the file has uncommitted changes. It is omitted outside of a git repository.

## Checks

HCL's file list is the source for the file information. It is only used for checking,
nothing of it is added to the JSON files. `current_version.txt` is not compared with HCL.

| Result  | Meaning                                                                            |
|---------|------------------------------------------------------------------------------------|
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
|-----------|-----------------------------------------------|
| 0         | OK, there might be warnings                   |
| 1         | A JSON file could not be generated            |
| 2         | JSON files generated, issues found            |
| 3         | JSON files generated, HCL check could not run |

## Settings

Every setting can be overridden by an environment variable. Relative paths start in `TXT_DIR`.

| Variable                  | Default                                 | Description                          |
|---------------------------|-----------------------------------------|--------------------------------------|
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


