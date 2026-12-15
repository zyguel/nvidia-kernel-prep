# NVIDIA kernel helper for Fedora

A small helper for Fedora Linux with an NVIDIA graphics card.
It keeps the NVIDIA driver ready for every installed Linux kernel.

When Fedora installs a new kernel, the NVIDIA kernel module must be built for
that kernel. If it is missing, the NVIDIA driver does not load. This helper
does that work for you, and a daily timer checks it again.

## What it does

- Installs the NVIDIA driver from RPM Fusion if it is not installed yet.
- Updates the NVIDIA driver to the newest version in the repo.
- Builds the NVIDIA module for every installed kernel.
- Runs one check every day and 2 minutes after each boot.
- Tells you in plain words what is wrong and what to do.

## What you need

- Fedora Linux (Workstation or KDE) on an x86_64 computer with an NVIDIA card.
- An internet connection.
- Admin rights (your password).
- Secure Boot can stay on. The installer tells you if you must enroll the
  driver signing key once.

Not for: immutable Fedora (Silverblue, Kinoite, Bazzite), ARM computers,
or systems that use the `nouveau` driver on purpose.

## Install

1. Download this project folder (green **Code** button -> **Download ZIP**)
   and unpack it.
2. Open a terminal in that folder.
3. Run:

```bash
bash install.sh
```

The installer asks for your password, installs the driver if needed, installs
the helper, turns on the daily timer, and prepares all kernels.
It can take a few minutes. If the driver is new, reboot the computer.

To check after the reboot, open a terminal and run:

```bash
nvidia-smi
```

You should see the name of your NVIDIA card and the driver version.

## Use

You do not need to do anything after a kernel update. The timer handles it.

To check the state yourself (no password needed):

```bash
nvidia-kernel-prep --check
```

To fix it now by hand:

```bash
sudo nvidia-kernel-prep
```

Other options:

| Command | What it does |
| --- | --- |
| `sudo nvidia-kernel-prep` | Update the driver and build the module for all kernels |
| `sudo nvidia-kernel-prep --no-update` | Build the module only, keep the current driver |
| `nvidia-kernel-prep --check` | Show the state, change nothing |
| `sudo bash uninstall.sh` | Remove the helper and the timer |
| `sudo bash uninstall.sh --remove-driver` | Also remove the NVIDIA driver packages |

`--check` exits with code 0 when every kernel is ready, and 1 when not.

## If something goes wrong

The helper prints what to do for each kernel. Logs are kept here:

- `/var/log/nvidia-kernel-prep/` - build and DNF logs
- `/var/log/nvidia-kernel-prep.log` - output of the daily timer
- `journalctl -u nvidia-kernel-prep.service` - same output via the journal

Common cases:

- **An old kernel has no build files in the repo.**
  The helper says to remove it. Run `sudo dnf remove kernel-core-<version>`
  with the kernel name from the message.
- **Secure Boot is on and the module does not load.**
  Enroll the signing key as the helper says, reboot, and choose
  **Enroll MOK** on the blue screen.
- **Driver update failed because there is no internet.**
  The current driver still works. Run `sudo nvidia-kernel-prep` again later.

## How it works

- `nvidia-kernel-prep.sh` is the helper. The installer copies it to
  `/usr/local/sbin/nvidia-kernel-prep`.
- `nvidia-kernel-prep.service` and `nvidia-kernel-prep.timer` run it daily
  and shortly after boot. The timer is persistent, so a missed run catches up.
- It reads the installed driver packages with `rpm`, so it works with
  `akmod-nvidia`, `kmod-nvidia`, and older branches like `akmod-nvidia-470xx`.
- It uses `modinfo` to check the module version for each kernel, and
  `akmods --force --kernels <kernel>` to build it.

## License

MIT. See [LICENSE](LICENSE).
