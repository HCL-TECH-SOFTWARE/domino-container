#!/bin/bash
############################################################################
# Copyright Nash!Com, Daniel Nashed 2022 - APACHE 2.0 see LICENSE
############################################################################

# Installer for Linux layer
# -------------------------
# - Updates Linux to latest packages if requested
# - Adds packages needed for Domino at run-time
# - Remporay required packages for installation are installed in Domino install layer

INSTALL_DIR=$(dirname $0)
export LANG=C

LINUX_PACKAGE_LIST_BASEIMAGE=/tmp/package_list_baseimage.txt
LINUX_PACKAGE_LIST_AFTER_UPDATE=/tmp/package_list_after_update.txt
LINUX_PACKAGE_LIST_AFTER_INSTALL=/tmp/package_list_after_install.txt
LINUX_PACKAGE_LIST_DIFF=/tmp/package_list_diff.txt

# Include helper functions & defines
. $INSTALL_DIR/script_lib.sh


install_custom_gdb()
{
  if [ -z "$CUSTOM_GDB" ]; then
    return 0
  fi

  header "Installing custom gdb"

  local GDB_FILE=$(echo "$CUSTOM_GDB" | cut -f1 -d"#" | xargs)
  local GDB_HASH=$(echo "$CUSTOM_GDB" | cut -f2 -d"#" -s | xargs)
  local GDB_DIR="$INSTALL_DIR/custom_gdb"

  if [ -z "$GDB_HASH" ]; then
    log_error "No hash specified for custom gdb: [$CUSTOM_GDB]"
    exit 1
  fi

  install_if_missing curl

  mkdir -p "$GDB_DIR"
  cd "$GDB_DIR"

  # A name is taken from the download location, a URL is used as it is
  case "$GDB_FILE" in
    *://*)
      ;;

    *)
      GDB_FILE="$DownloadFrom/$GDB_FILE"
      ;;
  esac

  # Installations without download server use the software directory
  case "$GDB_FILE" in
    file://*)
      GDB_FILE="${GDB_FILE#file://}"

      if [ "$(sha256sum "$GDB_FILE" | cut -f1 -d" ")" != "$GDB_HASH" ]; then
        log_error "Cannot use custom gdb: [$GDB_FILE] - File not found or hash does not match"
        exit 1
      fi

      tar -xzf "$GDB_FILE" --no-same-owner
      ;;

    *)
      download_tar_with_hash "$DownloadFrom" "$CUSTOM_GDB"
      ;;
  esac

  if [ ! -e gdb ]; then
    log_error "No gdb binary found in: [$GDB_FILE]"
    exit 1
  fi

  install -o root -g root -m 755 gdb /usr/bin/gdb

  # Fails here and not during a crash if gdb was built for another base
  if ! /usr/bin/gdb --version; then
    log_error "Custom gdb does not run on this system"
    exit 1
  fi

  cd "$INSTALL_DIR"
  rm -rf "$GDB_DIR"
}


install_linux_packages()
{
  header "Installing required and useful Linux packages"

  if [ "CONTAINER_INSTALLER" = "hcl" ]; then
    echo Skipping additonal packages to be installed
    return 0
  fi

  # Special package list for Archlinux
  if [ -x /usr/bin/pacman ]; then
    install_packages which inetutils vi glibc-locales

    if [ -z "$CUSTOM_GDB" ]; then
      install_packages gdb
    fi
    return 0
  fi

  # Common packages for all distributions
  install_packages lsof ncurses which file net-tools diffutils findutils gettext gzip tar unzip tzdata less shadow-utils

  # SUSE does not have gdb-minimal
  if [ -n "$CUSTOM_GDB" ]; then
    echo "Custom gdb specified. Not installing the gdb package"
  elif [ -x /usr/bin/zypper ]; then
    install_package gdb
  # AzureLinux does also not have gdb-minimal
  elif grep -q '^ID=azurelinux' /etc/os-release; then
    install_package gdb
  else
    install_package gdb-minimal
    if [ ! -e /usr/bin/gdb ]; then
      ln -s /usr/bin/gdb.minimal /usr/bin/gdb
    fi
  fi

  # SUSE
  if [ -x /usr/bin/zypper ]; then
    install_packages glibc-locale libcap-progs vim-small procps

  # Ubuntu, Debian, Astra Linux

  # Install setcap (required to set capability for gdb)
  # procps is named differently

  elif [ -x /usr/bin/apt-get ]; then

    install_packages procps libcap2-bin gettext-base vim-tiny passwd

    # Ubuntu 26.04 LTS moved rev to bsdextrautils
    if [ ! -e /usr/bin/rev ]; then
      install_package bsdextrautils
    fi

  else

    install_package procps-ng vim-minimal

    # Installing the English local should always work
    install_package glibc-langpack-en

    # Installing the German locale might fail if UBI systems is running on machine without Redhat subscription
    install_package glibc-langpack-de

    # Might not be installed in all RedHat based container environments
    install_package util-linux

  fi

  # PhotonOS
  if [ -e /etc/photon-release ]; then
    install_packages shadow gawk rpm coreutils-selinux util-linux vim tzdata
    return 0
  fi

  # On some platforms certain programs are in their own package not installed by default..
  install_if_missing curl
  install_if_missing hostname
  install_if_missing xargs
  install_if_missing awk

  # jq the ultimate tool for JSON files...
  install_if_missing jq

  if ! command -v vi >/dev/null 2>&1; then
    install_if_missing vim vi
  fi

}


install_ssh_client()
{
  if [ -x /usr/bin/zypper ]; then
    install_package openssh

  elif [ -x /usr/bin/dnf ]; then
    install_package openssh-clients

  elif [ -x /usr/bin/tdnf ]; then
    install_package openssh-clients

  elif [ -x /usr/bin/microdnf ]; then
    install_package openssh-clients

  elif [ -x /usr/bin/yum ]; then
    install_package openssh-clients

  elif [ -x /usr/bin/apt-get ]; then
    install_package openssh-client

  elif [ -x /usr/bin/pacman ]; then
    install_package openssh

  elif [ -x /sbin/apk ]; then
    install_package openssh

  else
    log_error "No package manager found!"
    exit 1
  fi
}


install_linux_packages_hcl()
{
  # Only install minimum required packages for redistributable UBI image

  install_packages hostname unzip lsof gdb file net-tools procps-ng diffutils gettext less

  # gdb installs also the C compiler, which is not required and increases image size
  remove_packages gcc make
}


glibc_lang_photon()
{
  if  [ -z "$LINUX_LANG" ]; then
    echo "Info: No support for -locale option on Photon OS"
  fi

  if [ -z "$DOMINO_LANG" ]; then
    return 0
  fi

  echo "Installing locale [$DOMINO_LANG] on Photon OS"
  install_package glibc-i18n
  echo "$DOMINO_LANG UTF-8" > /etc/locale-gen.conf
  locale-gen.sh
  remove_package glibc-i18n
}


glibc_lang_ubuntu()
{
  echo "Ubuntu Linux detected"

  install_package locales

  local INSTALL_LANG=$(echo $DOMINO_LANG|cut -f1 -d"_")

  if [ -n "$INSTALL_LANG" ]; then
    echo "Installing language pack: [$LINUX_LANG]"
    locale-gen $INSTALL_LANG
  fi

  if [ -n "$LINUX_LANG" ]; then

    echo "Installing language packs: [$LINUX_LANG]"
    for INSTALL_LANG in $(echo "$LINUX_LANG" | tr ',' '\n')
    do
      locale-gen $INSTALL_LANG
    done
  fi

  update-locale
}


glibc_lang_redhat()
{
  local INSTALL_LANG=$(echo $DOMINO_LANG|cut -f1 -d"_")

  if [ -n "$INSTALL_LANG" ]; then
    echo "Installing language pack: [$LINUX_LANG]"
    install_package glibc-langpack-$INSTALL_LANG
  fi

  if [ -n "$LINUX_LANG" ]; then

    echo "Installing language packs: [$LINUX_LANG]"
    for INSTALL_LANG in $(echo "$LINUX_LANG" | tr ',' '\n')
    do
      install_package glibc-langpack-$INSTALL_LANG
    done
  fi
}


glibc_lang_all_install()
{
  header "Installing the huge all packs glibc package (>200 MB)"

  if [ -x /usr/bin/zypper ]; then
    install_package glibc-locale
    return 0
  fi

  if [ -x /usr/bin/apt-get ]; then
    install_package locales-all
    return 0
  fi

  install_package glibc-all-langpacks
}


glibc_lang_ubi()
{
  echo "Redhat Universal base image (UBI) detected"
  glibc_lang_all_install
}


glibc_lang_update()
{
  header "glibc Language Setup"

  echo "DOMINO_LANG: $DOMINO_LANG"
  echo "LINUX_LANG : $LINUX_LANG"
  echo

  if [ -z "$DOMINO_LANG" ] && [ -z "$LINUX_LANG" ]; then
    echo "Info: No locale to install"
    return 0
  fi

  # Special handling for VMware Photon OS
  if [ -e /etc/photon-release ]; then
    glibc_lang_photon
    return 0
  fi

  # If all languages are requests, just do that
  if [ "$LINUX_LANG" = "all" ]; then
    glibc_lang_all_install
    return 0
  fi

  # Redhat UBI does not provide separate glibc langpacks. Install all locales as a fallback
  if [ -n "$(grep '^NAME=' /etc/os-release | grep 'Red Hat Enterprise Linux')" ]; then
    glibc_lang_ubi
    return 0
  fi

  # Ubuntu supports generating locales
  if [ -n "$(grep '^NAME=' /etc/os-release | grep 'Ubuntu')" ]; then
    glibc_lang_ubuntu
    return 0
  fi

  if [ -x /usr/bin/zypper ]; then
    glibc_lang_all_install

  elif [ -x /usr/bin/dnf ]; then
    glibc_lang_redhat
    return 0

  elif [ -x /usr/bin/microdnf ]; then
    glibc_lang_redhat
    return 0

  elif [ -x /usr/bin/yum ]; then
    glibc_lang_redhat
    return 0

  elif [ -x /usr/bin/apt-get ]; then
    # For other Debian package manger based platforms use glibc locales-all
    echo "Info: Debian package manager base platform detected"
    glibc_lang_all_install
    return 0

  elif [ -x /usr/bin/pacman ]; then
    echo "Info: No locale update routine for Arch Linux"
    return 0

  else
    echo "Info: No locale update routine for this platform"
    return 0
  fi

  return 0
}


list_installed_packages()
{
  if [ -z "$1" ]; then
    return 0
  fi

  if [ -x /usr/bin/apt ]; then
     apt list --installed | tr ' ' '/' | cut -f1,3 -d'/' | tr '/' '-' | sort > "$1"

  elif [ -x /usr/bin/rpm ]; then
    rpm -qa | sort > "$1"

  elif [ -x /usr/bin/pacman ]; then
    /usr/bin/pacman -Q

  else
    # Special case Photon OS, only get package name not version for now
    yum list installed | cut -f1 -d' ' | sort | uniq > "$1"
  fi
}


install_node_exporter()
{
  if [ -z "$NODE_EXPORTER_VERSION" ]; then
    return 0
  fi

  local GRAFANA_DIR="/opt/grafana"

  mkdir -p "$GRAFANA_DIR"

  header "Installing requested Prometheus Node Exporter $NODE_EXPORTER_VERSION"

  get_download_name node_exporter "$NODE_EXPORTER_VERSION"

  if [ -z "$DOWNLOAD_NAME" ]; then
    log_error "Cannot find requested Prometheus Node Exporter $NODE_EXPORTER_VERSION"
    return 0
  fi

  download_and_check_hash "$DownloadFrom" "$DOWNLOAD_NAME" "$GRAFANA_DIR"

  local NODE_EXPORTER_BIN=$(find "$GRAFANA_DIR" -type f -name "node_exporter" | head -n 1)

  if [ -z "$NODE_EXPORTER_BIN" ]; then
     log_error "Node Exporter binary not found"
     exit 1
  fi

  # Remove version directory
  local NODE_EXPORTER_INST_DIR=$(dirname "$NODE_EXPORTER_BIN")

  if [ "$GRAFANA_DIR/node_exporter" = "$NODE_EXPORTER_INST_DIR" ]; then
    return 0
  fi

  mv "$NODE_EXPORTER_INST_DIR/"* "$GRAFANA_DIR"
  remove_directory "$NODE_EXPORTER_INST_DIR"

  local SYSTEMD_NAME=node_exporter
  local SYSTEMD_FILE=$SYSTEMD_NAME.service
  local SYSTEMD_FILEPATH=/etc/systemd/system/$SYSTEMD_FILE

  if [ "$INSTALL_DOMINO_NATIVE" = "LXC" ]; then

    header "Configuring Prometheus systemd service for LXC container"

    cp "$INSTALL_DIR/$SYSTEMD_FILE" "$SYSTEMD_FILEPATH"
    chown root:root "$SYSTEMD_FILEPATH"
    chmod 644 "$SYSTEMD_FILEPATH"

    systemctl daemon-reload
    systemctl enable "$SYSTEMD_NAME"
  fi

}


install_alloy()
{
  if [ -z "$ALLOY_VERSION" ]; then
    return 0
  fi

  local GRAFANA_DIR="/opt/grafana"

  mkdir -p "$GRAFANA_DIR"

  header "Installing requested Grafana Alloy $ALLOY_VERSION"

  get_download_name alloy "$ALLOY_VERSION"

  if [ -z "$DOWNLOAD_NAME" ]; then
    log_error "Cannot find requested Grafana Alloy $ALLOY_VERSION"
    return 0
  fi

  download_and_check_hash "$DownloadFrom" "$DOWNLOAD_NAME" "$GRAFANA_DIR"

  cd "$GRAFANA_DIR"
  unzip -o -q *.zip
  rm -f *.zip

  local ALLOY_INST_BIN=$(find "$GRAFANA_DIR" -type f -name "alloy-linux*" | head -n 1)
  local ALLOY_BIN="$GRAFANA_DIR/alloy"

  if [ ! -e "$ALLOY_INST_BIN" ]; then
     log_error "Grafana Alloy binary not found"
     exit 1
  fi

  mv "$ALLOY_INST_BIN" "$ALLOY_BIN"
  chmod 755 "$ALLOY_BIN"

  if [ ! -e "$INSTALL_DIR/config.alloy" ]; then
     log_error "Grafana Alloy config file  not found"
     exit 1
  fi

  cp "$INSTALL_DIR/config.alloy" "$GRAFANA_DIR/config.alloy"
  chmod 444 "$GRAFANA_DIR/config.alloy"
}


install_domfwd()
{
  if [ -z "$DOMFWD_VERSION" ]; then
    return 0
  fi

  local GRAFANA_DIR="/opt/grafana"

  mkdir -p "$GRAFANA_DIR"

  header "Installing Domino Log Forwarder $DOMFWD_VERSION"

  get_download_name domfwd "$DOMFWD_VERSION"

  if [ -z "$DOWNLOAD_NAME" ]; then
    log_error "Cannot find requested Domimo Forwarder $DOMFWD_VERSION"
    return 0
  fi

  download_and_check_hash "$DownloadFrom" "$DOWNLOAD_NAME" "$GRAFANA_DIR"

  local DOMFWD_INST_BIN=$(find "$GRAFANA_DIR" -type f -name "domfwd*" | head -n 1)
  local DOMFWD_BIN="$GRAFANA_DIR/domfwd"

  if [ ! -e "$DOMFWD_INST_BIN" ]; then
     log_error "Domino Log Forwarder binary not found"
     exit 1
  fi

  mv "$DOMFWD_INST_BIN" "$DOMFWD_BIN"
  chmod 755 "$DOMFWD_BIN"
}


check_custom_software_repositories()
{
  VERSION_CODENAME=$(grep '^VERSION_CODENAME=' /etc/os-release | cut -f2 -d'=')

  if [ "$VERSION_CODENAME" = "noble" ]; then
    if [ -e /etc/apt/sources.list.d/ubuntu.sources ]; then
      if [ -e "$INSTALL_DIR/custom/ubuntu_noble.sources" ]; then
        header "Replacing Ubuntu Nobel repositories"
        cp -f "$INSTALL_DIR/custom/ubuntu_noble.sources" /etc/apt/sources.list.d/ubuntu.sources
      fi
    fi

  elif [ "$VERSION_CODENAME" = "resolute" ]; then
    if [ -e /etc/apt/sources.list.d/ubuntu.sources ]; then
      if [ -e "$INSTALL_DIR/custom/ubuntu_resolute.sources" ]; then
        header "Replacing Ubuntu Resolute repositories"
        cp -f "$INSTALL_DIR/custom/ubuntu_resolute.sources" /etc/apt/sources.list.d/ubuntu.sources
      fi
    fi

  elif [ "$VERSION_CODENAME" = "bookworm" ]; then
    if [ -e /etc/apt/sources.list.d/debian.sources ]; then
      if [ -e "$INSTALL_DIR/custom/debian_bookworm.sources" ]; then
        header "Replacing Debian Bookworm repositories"
        cp -f "$INSTALL_DIR/custom/debian_bookworm.sources" /etc/apt/sources.list.d/debian.sources
      fi
    fi
  fi
}


check_install_trusted_root()
{
  if [ -e "$INSTALL_DIR/custom/trusted_root.pem" ]; then
    install_linux_trusted_root "$INSTALL_DIR/custom/trusted_root.pem"
  fi
}


harden_linux_bins()
{

  if [ -n "$INSTALL_DOMINO_NATIVE" ]; then
    return 0
  fi

  header "Hardening Linux base image"

  # Remove SUID for all processes running with root
  find / -perm -4000 -type f -user root -exec chmod -s {} \; 2>/dev/null
}


check_build_options()
{

  local NoHardenBinDir=

  for b in $BUILD_SCRIPT_OPTIONS; do

    case "$b" in
      -NoHardenBinDir)
        export NoHardenBinDir=yes
        ;;

      *)
        log_error "Invalid build option [$b] specified!"
        exit 1
        ;;
    esac

  done

  harden_linux_bins

  return 0
}


# Main logic to update Linux and install Linux packages


list_installed_packages "$LINUX_PACKAGE_LIST_BASEIMAGE"

check_custom_software_repositories

# Before installing any software update trusted roots if requested
check_install_trusted_root

# Check for Linux updates if requested first

check_linux_update


# List all installed packages in base image

list_installed_packages "$LINUX_PACKAGE_LIST_AFTER_UPDATE"


header "Linux OS layer - Installating required software"

# Check if all Linux packages are installed - Even xargs could be missing..

if [ "$CONTAINER_INSTALLER" = "hcl" ]; then

  install_linux_packages_hcl

else

  # Needed by Astra Linux, Ubuntu and Debian. Might be already installed during update.
  if [ -x /usr/bin/apt ]; then
     install_package apt-utils
  fi

  install_linux_packages
  install_custom_gdb

  glibc_lang_update
  header "glibc locales installed"
  locale -a
  echo

  if [ -n "$BORG_VERSION" ]; then
    OPENSSL_INSTALL=yes
    SSH_INSTALL=yes
    install_package fuse
  fi

  if [ "$BORG_VERSION" = "yes" ]; then

    if [ -e /etc/centos-release ]; then
      header "Installing Borg Backup from Linux repository"
      install_package epel-release

      # Borg Backup needs a different perl version in powertools
      if [ -x /usr/bin/yum ]; then
        yum config-manager --set-enabled powertools
      fi

      install_package borgbackup
    fi

  elif [ -n "$BORG_VERSION" ]; then
      header "Installing Borg Backup $BORG_VERSION"

      download_file_ifpresent "$DownloadFrom" software.txt "$INSTALL_DIR"

      cd "$INSTALL_DIR"
      get_download_name borg $BORG_VERSION
      download_and_check_hash "$DownloadFrom" "$DOWNLOAD_NAME" "/usr/bin" "borg"

      if [ ! -e /usr/bin/borg ]; then
        log_error "Borg Backup installation failed!"
        exit 1
      fi

      chmod 755 /usr/bin/borg
  fi

  if [ -n "$DOMBORG_VERSION" ]; then

    header "Installing Domino Borg"

    cd "$INSTALL_DIR"
    get_download_name domborg $DOMBORG_VERSION
    download_and_check_hash "$DownloadFrom" "$DOWNLOAD_NAME" "/usr/bin" "nshborg"

    if [ ! -e /usr/bin/nshborg ]; then
      log_error "Domino Borg installation failed!"
      exit 1
    fi

    chmod 755 /usr/bin/nshborg
  fi

  if [ -n "$NSHMAILX_VERSION" ]; then

    header "Installing Nash!Com nshmailx"

    cd "$INSTALL_DIR"
    get_download_name nshmailx $NSHMAILX_VERSION
    download_and_check_hash "$DownloadFrom" "$DOWNLOAD_NAME" "/usr/bin" "nshmailx"

    if [ ! -e /usr/bin/nshmailx ]; then
      log_error "NashCom nshmailx"
      exit 1
    fi

    chmod 755 /usr/bin/nshmailx
  fi

  if [ "$SSH_INSTALL" = "yes" ]; then
    if [ ! -e /usr/bin/ssh ]; then
      header "Installing SSH client"
      install_ssh_client
    fi
  fi

  if [ "$OPENSSL_INSTALL" = "yes" ]; then
    if [ ! -e /usr/bin/openssl ]; then
      header "Installing openssl"
      install_package openssl
    fi
  fi

  # Install database client if requested

  if [ "$MYSQL_INSTALL" = "yes" ]; then
    install_mysql_client
  fi

  if [ "$MSSQL_INSTALL" = "yes" ]; then
    install_mssql_client
  fi

  install_node_exporter
  install_alloy
  install_domfwd

  # Install custom Linux packages requested by admin into Linux layer

  if [ -n "LINUX_PKG_ADD" ]; then
    header "Installing custom packages: $LINUX_PKG_ADD"
    install_packages_required "$LINUX_PKG_ADD"
  fi

   # Remove packages remove Linux base image

  if [ -n "LINUX_PKG_REMOVE" ]; then
    header "Removing packages: $LINUX_PKG_REMOVE"
    remove_packages "$LINUX_PKG_REMOVE"
  fi

fi

check_build_options

# Cleanup repository cache to save space
clean_linux_repo_cache


# List all installed packages after installing all Linux packages 

list_installed_packages "$LINUX_PACKAGE_LIST_AFTER_INSTALL"

# Diff which packages have been installed

comm -3 "$LINUX_PACKAGE_LIST_AFTER_UPDATE" "$LINUX_PACKAGE_LIST_AFTER_INSTALL"  > "$LINUX_PACKAGE_LIST_DIFF"

header "Linux packages installed"
cat "$LINUX_PACKAGE_LIST_DIFF"
echo

