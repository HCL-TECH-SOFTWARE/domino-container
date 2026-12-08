## Description

This directory is used to host the installation packages that will be used inside of a Docker image. 

All packages required for building the corresponding image should be located in this folder without using any sub folders. You must download the software before building the image(s). File names are important so please keep the default file names.

##  Software Repository Server
The software repository server is used by the build scripts to download HCL software packages rather than adding them to the image. It is not required to start or stop this repository server manually, all actions are taken care of in the build scripts. However, we are providing the script ```software-repo.sh``` for manual handling in case its required.

### Hosting this software repository

To build the Docker images an NGINX server will be serving this folder so that it can be used as a source for automated software downloads. It is possible to host this repository elsewhere in your corporate environment as long as it is accessible via HTTP and the folder structure and file names remain the same.

### Using the Software Repository Server

Use the script ```software-repo.sh``` to start or stop an NGINX container which will host this directory for HTTP access. The script also allows to obtain the IP address of the container using the command ```software-repo.sh ip```

When the software repository server is no longer needed you can shut down and remove the container using the command ```software-repo.sh stopremove```

## What to download

This directory is supposed to contain the original downloaded files from [My HCLSoftware Portal](https://my.hcltechsw.com/). 
Make sure to keep the file name unchanged otherwise build scripts will not work.
The build script shows missing download packages and points you to the right download location.

# Software versions and updates

This directory also publishes which software versions are current. Use it like this:

| You want to                         | Use                                                |
|:------------------------------------|:---------------------------------------------------|
| know when to update your repository | `check_software.sh`                                |
| be notified about new versions      | the news feed                                      |
| use the information in your scripts | `product_latest.json`, `software_linux_amd64.json` |

## Check for updates

Run the script in the main directory of the repository:

```bash
./check_software.sh
```

```text
Software updates on develop
---------------------------

  domino: 14.5.1FP2

Update with: git pull
```

It downloads `product_latest.json` and compares it with your local copy.
Nothing is fetched or pulled, and no local file is changed.

| Command                                | Result                                  |
|:---------------------------------------|:----------------------------------------|
| `./check_software.sh`                  | New versions since your last `git pull` |
| `./check_software.sh domino traveler`  | Only these products                     |
| `./check_software.sh -history`         | Earlier version changes, newest first   |
| `./check_software.sh -json`            | Output as JSON, can be combined         |
| `REPO_BRANCH=main ./check_software.sh` | Check another branch than you pull from |

Required tools: `bash`, `curl`, `jq`

### In your automation

| Exit code | Meaning                       |
|:----------|:------------------------------|
| 0         | No updates, or history listed |
| 1         | The check failed              |
| 2         | Updates found                 |

```bash
./check_software.sh -json
```

```json
{
  "branch": "develop",
  "updates": [
    { "product": "domino", "release": "latest", "previousVersion": "14.5.1FP1", "version": "14.5.1FP2" }
  ]
}
```

`updates` is empty if there is nothing new. A version of a new product or release has no
`previousVersion`. With `-history`, the result has a `changes` array instead of `updates`.
Errors go to stderr and no JSON is written.

### Settings

| Variable            | Default                              | Description                      |
|:--------------------|:-------------------------------------|:---------------------------------|
| `REPO_URL`          | raw GitHub URL of `domino-container` | Repository, for forks or mirrors |
| `REPO_BRANCH`       | branch you pull from, else `main`    | Branch to check                  |
| `REPO_PATH`         | `software`                           | Directory in the repository      |
| `PRODUCT_JSON_FILE` | `product_latest.json`                | File to compare                  |
| `CURL_MAX_TIME`     | `60`                                 | Timeout of a download in seconds |

## News feed

Subscribe to this Atom feed with any feed reader to see new versions:

```text
https://raw.githubusercontent.com/HCL-TECH-SOFTWARE/domino-container/main/software/product_news.atom
```

## Use the JSON files

Without a clone, download them from the repository:

```bash
curl -sfLO https://raw.githubusercontent.com/HCL-TECH-SOFTWARE/domino-container/main/software/product_latest.json
```

```bash
curl -sfLO https://raw.githubusercontent.com/HCL-TECH-SOFTWARE/domino-container/main/software/software_linux_amd64.json
```

Latest version of a product:

```bash
jq -r '.product[] | select(.product == "domino" and .release == "latest") | .version' product_latest.json
```

Latest version of all products:

```bash
jq -r '.product[] | select(.release == "latest") | "\(.product) \(.version)"' product_latest.json
```

File name of a version:

```bash
jq -r '.software[] | select(.product == "domino" and .version == "14.5.1") | .fileName' software_linux_amd64.json
```

Verify a downloaded file in the current directory:

```bash
jq -r '.software[] | select(.product == "domino" and .version == "14.5.1") | "\(.sha256)  \(.fileName)"' software_linux_amd64.json | sha256sum -c
```

## Reference

`publishDateTime` is the date of the last change (UTC, `YYYYMMDDHHMMSS`).

### product_latest.json

```json
{
  "publishDateTime": "20261208140103",
  "product": [
    { "product": "domino", "release": "latest", "version": "14.5.1FP1" },
    { "product": "domino", "release": "14.0", "version": "14.0FP5" }
  ],
  "changes": [
    {
      "publishDateTime": "20261208154500",
      "product": [
        { "product": "domino", "release": "latest", "previousVersion": "14.5.1FP2", "version": "14.5.1FP1" }
      ]
    }
  ]
}
```

| Field             | Description                                                |
|:------------------|:-----------------------------------------------------------|
| `product`         | Product name                                               |
| `release`         | Release branch, or `latest` for the overall latest version |
| `version`         | Latest version of the release                              |
| `changes`         | Version changes, newest first                              |
| `previousVersion` | In `changes`: version before, missing for a new one        |

A removed version has no `version` in `changes`.

### software_linux_amd64.json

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

| Field             | Description                                                         |
|:------------------|:--------------------------------------------------------------------|
| `publishDateTime` | Date of the last change                                             |
| `product`         | Product name                                                        |
| `version`         | Version. Language packs have a language prefix, like `DE-14.5`      |
| `fileName`        | Name of the file                                                    |
| `altFileName`     | Optional: second name of the same file                              |
| `url`             | Optional: download address, for files which are not provided by HCL |
| `fileID`          | Optional: HCL file ID                                               |
| `sha256`          | SHA256 checksum of the file                                         |

