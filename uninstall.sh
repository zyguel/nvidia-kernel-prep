#!/usr/bin/env bash
# uninstall.sh - remove nvidia-kernel-prep from the computer.
#
# Usage: sudo bash uninstall.sh                 remove the helper and its timer only
#        sudo bash uninstall.sh --remove-driver also remove the NVIDIA driver packages

set -uo pipefail

REMOVE_DRIVER=0
for arg in "$@"; do
  case "$arg" in
    --remove-driver) REMOVE_DRIVER=1 ;;
    -h|--help)
      echo "usage: sudo bash uninstall.sh [--remove-driver]"
      exit 0 ;;
    *) echo "Unknown option: $arg (try --help)" >&2; exit 2 ;;
  esac
done

say() { printf '%s\n' "$*" ; }
fail() { say ""; say "STOP: $*"; exit 1; }

if [ "$(id -u)" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1; then
    say "This uninstaller needs admin rights. It will ask for your password."
    exec sudo -- bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/uninstall.sh" "$@"
  fi
  fail "Please run this uninstaller as root."
fi

say "== Removing the helper =="
systemctl disable --now nvidia-kernel-prep.timer >/dev/null 2>&1 || true
systemctl stop nvidia-kernel-prep.service >/dev/null 2>&1 || true
rm -f /etc/systemd/system/nvidia-kernel-prep.service \
      /etc/systemd/system/nvidia-kernel-prep.timer \
      /usr/local/sbin/nvidia-kernel-prep
systemctl daemon-reload 2>/dev/null || true
say "The helper and its daily timer are removed."

if [ "$REMOVE_DRIVER" -eq 1 ]; then
  say ""
  say "== Removing the NVIDIA driver packages =="
  mapfile -t PKGS < <(rpm -qa --qf '%{NAME}\n' 2>/dev/null \
    | grep -E '^(akmod-nvidia|kmod-nvidia|xorg-x11-drv-nvidia|nvidia-settings|nvidia-modprobe|nvidia-persistenced)($|-)' \
    | sort -u)
  if [ "${#PKGS[@]}" -gt 0 ]; then
    say "Removing: ${PKGS[*]}"
    if dnf -y remove "${PKGS[@]}" >/tmp/nvidia-kernel-prep-uninstall.log 2>&1; then
      say "The driver packages are removed. Reboot the computer."
      say "The 'nouveau' open source driver will be used after the reboot."
    else
      say "Some packages could not be removed. Details: /tmp/nvidia-kernel-prep-uninstall.log"
      exit 1
    fi
  else
    say "No NVIDIA driver packages were found."
  fi
fi

say ""
say "Done."
