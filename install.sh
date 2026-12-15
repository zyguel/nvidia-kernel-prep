#!/usr/bin/env bash
# install.sh - one-step setup of nvidia-kernel-prep on Fedora.
#
# Usage: bash install.sh
# It asks for your admin password, installs the NVIDIA driver if needed,
# installs the helper and turns on a daily timer so the driver is always
# ready for new kernels.

set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN=/usr/local/sbin/nvidia-kernel-prep
UNITDIR=/etc/systemd/system
INSTLOG=/var/log/nvidia-kernel-prep-install.log

say() { printf '%s\n' "$*"; }
fail() { say ""; say "STOP: $*"; exit 1; }

if [ "$(id -u)" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1; then
    say "This installer needs admin rights. It will ask for your password."
    exec sudo -- bash "$SRC/install.sh" "$@"
  fi
  fail "Please run this installer as root."
fi

for f in nvidia-kernel-prep.sh nvidia-kernel-prep.service nvidia-kernel-prep.timer; do
  [ -f "$SRC/$f" ] || fail "File '$f' is missing. Download the whole project folder, not only this script."
done

[ -f /etc/fedora-release ] || fail "This helper only works on Fedora Linux."
if [ -e /run/ostree-booted ]; then
  fail "This is an immutable Fedora (Silverblue, Kinoite, Bazzite ...). This helper does not support it."
fi
if [ "$(uname -m)" != "x86_64" ]; then
  fail "This helper only supports x86_64 computers (this one is $(uname -m))."
fi

# Does the computer have an NVIDIA graphics card?
has_nvidia() {
  local d
  for d in /sys/bus/pci/devices/*; do
    [ -r "$d/vendor" ] || continue
    [ "$(cat "$d/vendor" 2>/dev/null)" = "0x10de" ] || continue
    case "$(cat "$d/class" 2>/dev/null)" in
      0x03*) return 0 ;;
    esac
  done
  return 1
}
has_nvidia || fail "No NVIDIA graphics card found on this computer. Nothing to install."

command -v dnf >/dev/null 2>&1 || fail "The command 'dnf' is missing. This helper needs Fedora with DNF."

say "NVIDIA kernel helper - installer"
say "This installs the NVIDIA driver (if needed) and a daily check that keeps"
say "the driver ready for every new kernel."
say ""

# --- Step 1: RPM Fusion + NVIDIA driver ----------------------------------

say "== Step 1 of 4: driver packages =="
if ! dnf -q repolist --enabled 2>/dev/null | grep -q '^rpmfusion-nonfree'; then
  say "Enabling RPM Fusion (the source of the NVIDIA driver) ..."
  FED="$(rpm -E %fedora)"
  dnf -y install \
    "https://download1.rpmfusion.org/free/fedora/rpmfusion-free-release-${FED}.noarch.rpm" \
    "https://download1.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${FED}.noarch.rpm" \
    >>"$INSTLOG" 2>&1 \
    || fail "Could not enable RPM Fusion. Check the internet connection and try again. Details: $INSTLOG"
fi

if rpm -q akmod-nvidia >/dev/null 2>&1 || rpm -q kmod-nvidia >/dev/null 2>&1; then
  say "The NVIDIA driver package is already installed."
else
  say "Installing the NVIDIA driver. This can take a few minutes ..."
  dnf -y install \
    akmod-nvidia \
    xorg-x11-drv-nvidia \
    xorg-x11-drv-nvidia-cuda \
    xorg-x11-drv-nvidia-power \
    nvidia-settings \
    nvidia-modprobe \
    nvidia-persistenced \
    kernel-devel-matched \
    >>"$INSTLOG" 2>&1 \
    || fail "The driver install failed. Check the internet connection and try again. Details: $INSTLOG"
  say "The NVIDIA driver is installed."
fi

# --- Step 2: install helper + timer --------------------------------------

say ""
say "== Step 2 of 4: install the helper =="
install -Dm0755 "$SRC/nvidia-kernel-prep.sh" "$BIN" || fail "Could not write $BIN"
install -Dm0644 "$SRC/nvidia-kernel-prep.service" "$UNITDIR/nvidia-kernel-prep.service" || fail "Could not write the service file"
install -Dm0644 "$SRC/nvidia-kernel-prep.timer" "$UNITDIR/nvidia-kernel-prep.timer" || fail "Could not write the timer file"
systemctl daemon-reload || fail "systemctl daemon-reload failed"
systemctl enable --now nvidia-kernel-prep.timer || fail "Could not turn on the daily timer"
say "The helper is installed. The daily check is on."

# --- Step 3: first run ---------------------------------------------------

say ""
say "== Step 3 of 4: prepare every installed kernel =="
"$BIN"
RESULT=$?

# --- Step 4: summary -----------------------------------------------------

say ""
if [ "$RESULT" -eq 0 ]; then
  say "== Step 4 of 4: finished =="
  say "Your computer is ready. If the driver was just installed or updated,"
  say "reboot the computer now."
  say ""
  say "After the reboot, open a terminal and check with:  nvidia-smi"
  say "Check the state at any time with:  nvidia-kernel-prep --check"
  exit 0
fi

say "== Step 4 of 4: finished with a problem =="
say "Read the messages above. They say what to do for each kernel."
say "Logs are in /var/log/nvidia-kernel-prep/."
say "When the problem is fixed, reboot the computer."
exit 1
