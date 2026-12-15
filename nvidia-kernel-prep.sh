#!/usr/bin/env bash
# nvidia-kernel-prep - keep the NVIDIA driver ready for every Fedora kernel.
#
#   sudo nvidia-kernel-prep              update the driver and build the module
#   sudo nvidia-kernel-prep --no-update  build the module only, no driver update
#        nvidia-kernel-prep --check      report only, changes nothing
#        nvidia-kernel-prep --help
#
# Works with akmod-nvidia (normal RPM Fusion driver) and with prebuilt
# kmod-nvidia. It reads the installed driver packages, so it also works with
# other driver branches (470xx, 580xx ...).
#
# Exit codes:
#   0  every installed kernel has the current NVIDIA module
#   1  a problem needs attention (messages say what to do)
#   2  bad option

set -uo pipefail

VERSION="1.0.0"
MODDIR="${NVIDIA_PREP_MODDIR:-/usr/lib/modules}"
LOGDIR="${NVIDIA_PREP_LOGDIR:-/var/log/nvidia-kernel-prep}"

CHECK=0
UPDATE=1
for arg in "$@"; do
  case "$arg" in
    --check) CHECK=1 ;;
    --no-update) UPDATE=0 ;;
    -V|--version) echo "$VERSION"; exit 0 ;;
    -h|--help)
      cat <<EOF
NVIDIA kernel helper $VERSION

Keeps the NVIDIA driver ready for every Linux kernel that is installed.
Run it after a kernel update, or let the daily timer run it for you.

  sudo nvidia-kernel-prep              update driver + build module for all kernels
  sudo nvidia-kernel-prep --no-update  build module only, no driver update
       nvidia-kernel-prep --check      show the state, change nothing (no root needed)
       nvidia-kernel-prep --version
       nvidia-kernel-prep --help

Exit code 0 means every installed kernel has the NVIDIA module.
EOF
      exit 0 ;;
    *) echo "Unknown option: $arg (try --help)" >&2; exit 2 ;;
  esac
done

say() { printf '%s\n' "$*"; }
step() { printf '\n== %s ==\n' "$*"; }

# Package name patterns of the NVIDIA driver. Used to find what is installed.
DRV_RE='^(akmod-nvidia|kmod-nvidia|xorg-x11-drv-nvidia|nvidia-settings|nvidia-modprobe|nvidia-persistenced)($|-)'

running_pkgs() {
  rpm -qa --qf '%{NAME}\n' 2>/dev/null | grep -E "$DRV_RE" | sort -u
}

say "NVIDIA kernel helper $VERSION"

if ! command -v rpm >/dev/null 2>&1; then
  say "This helper only works on Fedora Linux."
  exit 1
fi

if [ "$CHECK" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
  say "This action changes the system."
  say "Run it with sudo:  sudo nvidia-kernel-prep"
  exit 1
fi

if ! command -v modinfo >/dev/null 2>&1; then
  say "The command 'modinfo' is missing. Install it with: sudo dnf install kmod"
  exit 1
fi

if [ "$(id -u)" -eq 0 ]; then
  mkdir -p "$LOGDIR"
  DNFLOG="$LOGDIR/dnf.log"
else
  DNFLOG="${TMPDIR:-/tmp}/nvidia-kernel-prep-dnf.log"
fi

# --- find the installed driver ------------------------------------------

MODE=""
DRV_PKG=""
DRV_VER=""

if rpm -q akmod-nvidia >/dev/null 2>&1; then
  DRV_PKG="akmod-nvidia"
elif [ -n "$(rpm -qa --qf '%{NAME}\n' 'akmod-nvidia-*' 2>/dev/null | sort | head -1)" ]; then
  DRV_PKG="$(rpm -qa --qf '%{NAME}\n' 'akmod-nvidia-*' 2>/dev/null | sort | head -1)"
fi

if [ -n "$DRV_PKG" ]; then
  MODE="akmod"
  DRV_VER="$(rpm -q --qf '%{VERSION}' "$DRV_PKG" 2>/dev/null | head -1)"
elif rpm -q kmod-nvidia >/dev/null 2>&1 || [ -n "$(rpm -qa --qf '%{NAME}\n' 'kmod-nvidia-*' 2>/dev/null | head -1)" ]; then
  MODE="kmod"
  DRV_PKG="$(rpm -qa --qf '%{NAME}\n' 'kmod-nvidia' 'kmod-nvidia-*' 2>/dev/null | sort | head -1)"
  DRV_VER="$(rpm -q --qf '%{VERSION}' xorg-x11-drv-nvidia 2>/dev/null | head -1)"
fi

if [ -z "$MODE" ] || [ -z "$DRV_VER" ]; then
  say "The NVIDIA driver is not installed on this computer."
  if [ "$CHECK" -eq 0 ]; then
    say "Run 'sudo bash install.sh' from the project folder to install it."
  fi
  exit 1
fi

if ! command -v akmods >/dev/null 2>&1 && [ "$MODE" = "akmod" ]; then
  say "The command 'akmods' is missing. Install it with: sudo dnf install akmods"
  exit 1
fi

say "Driver: $DRV_PKG $DRV_VER"
if [ "$MODE" = "kmod" ]; then
  say "(prebuilt module - DNF updates it together with the kernel)"
fi

# --- update the driver packages (optional) -------------------------------

if [ "$MODE" = "akmod" ] && [ "$UPDATE" -eq 1 ] && [ "$CHECK" -eq 0 ]; then
  mapfile -t PKGS < <(running_pkgs)
  if [ "${#PKGS[@]}" -gt 0 ]; then
    OLD_VER="$DRV_VER"
    step "Checking for a newer driver"
    if dnf -y --refresh upgrade "${PKGS[@]}" >"$DNFLOG" 2>&1; then
      say "Driver packages are up to date or were updated."
    else
      say "WARNING: DNF reported a problem (offline?). The current driver is still used."
      say "         Details: $DNFLOG"
    fi
    DRV_VER="$(rpm -q --qf '%{VERSION}' "$DRV_PKG" 2>/dev/null | head -1)"
    if [ -n "$DRV_VER" ] && [ "$DRV_VER" != "$OLD_VER" ]; then
      say "Driver changed from $OLD_VER to $DRV_VER. A reboot is needed later."
      REBOOT_NEEDED=1
    fi
  fi
fi
REBOOT_NEEDED="${REBOOT_NEEDED:-0}"

# --- check every installed kernel ----------------------------------------

FAILED=0
BUILT=0
RUNNING="$(uname -r)"

step "Checking installed kernels"
shopt -s nullglob
kdirs=("$MODDIR"/*)
shopt -u nullglob

if [ "${#kdirs[@]}" -eq 0 ]; then
  say "No kernel modules found in $MODDIR."
  exit 1
fi

for kdir in "${kdirs[@]}"; do
  [ -d "$kdir" ] || continue
  k="${kdir##*/}"

  if ! rpm -q "kernel-core-$k" >/dev/null 2>&1 && [ "$k" != "$RUNNING" ]; then
    say "Kernel $k: skipped (not a Fedora kernel package)"
    continue
  fi

  HAVE="$(modinfo -k "$k" -F version nvidia 2>/dev/null || true)"

  if [ "$HAVE" = "$DRV_VER" ]; then
    say "Kernel $k: OK (nvidia $HAVE)"
    continue
  fi

  if [ "$MODE" = "kmod" ]; then
    say "Kernel $k: NOT READY (has ${HAVE:-no module}, needs $DRV_VER)"
    say "  The prebuilt module for this kernel is not installed."
    say "  Run: sudo dnf upgrade"
    FAILED=1
    continue
  fi

  if [ "$CHECK" -eq 1 ]; then
    say "Kernel $k: NOT READY (has ${HAVE:-no module}, needs nvidia $DRV_VER)"
    say "  Fix it with: sudo nvidia-kernel-prep"
    FAILED=1
    continue
  fi

  if ! rpm -q "kernel-devel-$k" >/dev/null 2>&1; then
    say "Kernel $k: installing build files (kernel-devel-$k) ..."
    if ! dnf -y install "kernel-devel-$k" >>"$DNFLOG" 2>&1; then
      say "Kernel $k: NOT READY. The build files for this kernel are not in the repo."
      say "  This is usually an old kernel. Remove it: sudo dnf remove kernel-core-$k"
      FAILED=1
      continue
    fi
  fi

  say "Kernel $k: building nvidia $DRV_VER (this can take a few minutes) ..."
  klog="$LOGDIR/akmods-$k.log"
  if akmods --force --kernels "$k" >"$klog" 2>&1; then
    NEW="$(modinfo -k "$k" -F version nvidia 2>/dev/null || true)"
    if [ "$NEW" = "$DRV_VER" ]; then
      say "Kernel $k: OK (nvidia $NEW built)"
      BUILT=1
    else
      say "Kernel $k: build finished, but the module is still ${NEW:-missing}."
      say "  Details: $klog"
      FAILED=1
    fi
  else
    say "Kernel $k: build FAILED. Details: $klog"
    FAILED=1
  fi
done

# --- final message --------------------------------------------------------

say ""
if [ "$FAILED" -ne 0 ]; then
  say "RESULT: NOT all kernels are ready."
  say "Read the messages above. Logs are in $LOGDIR."
  if [ "$REBOOT_NEEDED" -eq 1 ]; then
    say "The driver was updated. Reboot the computer after you fix the problem."
  fi
  exit 1
fi

say "RESULT: every installed kernel has nvidia $DRV_VER ready."

# Secure Boot hint (only when root can read the signing key).
if [ "$(id -u)" -eq 0 ] && command -v mokutil >/dev/null 2>&1; then
  if mokutil --sb-state 2>/dev/null | grep -q "enabled"; then
    key=""
    for f in /etc/pki/akmods/certs/*.der; do
      [ -f "$f" ] && key="$f" && break
    done
    if [ -n "$key" ]; then
      out="$(mokutil --test-key "$key" 2>&1 || true)"
      if ! printf '%s' "$out" | grep -q "already enrolled"; then
        say ""
        say "NOTE: Secure Boot is on and the driver signing key is not enrolled."
        say "  Without the key, the kernel refuses to load the NVIDIA module."
        say "  1. Run: sudo mokutil --import $key"
        say "  2. Set a one-time password when asked."
        say "  3. Reboot. On the blue screen choose 'Enroll MOK', then Continue."
      fi
    fi
  fi
fi

if [ "$REBOOT_NEEDED" -eq 1 ] || [ "$BUILT" -eq 1 ]; then
  say "If the driver or the module is new, reboot the computer to use it."
fi
say "You can check again at any time with:  nvidia-kernel-prep --check"
exit 0
