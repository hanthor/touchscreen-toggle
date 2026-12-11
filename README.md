# Touchscreen Toggle

[![GNOME Shell 50](https://img.shields.io/badge/GNOME%20Shell-50-4A86CF)](https://www.gnome.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

A GNOME Shell 50 Quick Settings toggle for enabling and disabling touchscreen
input on Wayland. It is not tied to a hardware model: it discovers all devices
tagged `ID_INPUT_TOUCHSCREEN=1` by udev and uses each kernel input device's
`inhibited` attribute, so it does not unload a shared HID driver or disturb the
touchpad. A clear “Unavailable” state is shown on kernels or devices that do not
provide that interface.

## Prerequisites

- GNOME Shell 50 on Wayland (`extension/metadata.json` declares only shell
  version 50).
- `git`, to fetch the source.
- `sudo`: `install.sh` and `uninstall.sh` use it to write the helper to
  `/usr/local/libexec` and the policy to `/usr/share/polkit-1/actions`.
- PolicyKit with `pkexec`: the extension runs the helper through `pkexec`, and
  the installed policy is what lets the active local session do so.
- `udevadm`, from udev (part of systemd): the helper uses it to find devices
  tagged `ID_INPUT_TOUCHSCREEN=1`.
- The `gnome-extensions` command, shipped with GNOME Shell: used to enable the
  extension (and by `uninstall.sh` to disable it).
- A touchscreen whose kernel input device exposes the `inhibited` attribute;
  otherwise the toggle reports "Unavailable".

## Install

```sh
git clone https://github.com/hanthor/touchscreen-toggle ~/touchscreen-toggle
cd ~/touchscreen-toggle
chmod +x install.sh uninstall.sh gnome-touchscreen-toggle
./install.sh
```

Log out and back in, then enable it:

```sh
gnome-extensions enable touchscreen-toggle@local
```

The tile is checked when touchscreen input is enabled. The included PolicyKit
policy permits the active local session to invoke only the narrowly scoped
helper; the helper accepts no paths or arbitrary values.

## Command-line check

```sh
/usr/local/libexec/gnome-touchscreen-toggle status
pkexec /usr/local/libexec/gnome-touchscreen-toggle disable
pkexec /usr/local/libexec/gnome-touchscreen-toggle enable
```

Keep a mouse or keyboard available when testing the disable command.

## Uninstall

```sh
cd ~/touchscreen-toggle
./uninstall.sh
```

## Tests

```sh
sh tests/test-helper.sh
sh tests/test-install.sh
node --test tests/extension.test.mjs
```

`test-helper.sh` runs the helper against a fake sysfs tree and a stub
`udevadm`. `test-install.sh` runs `install.sh` and `uninstall.sh` with `HOME`
pointing at a temporary directory and stub `sudo` and `gnome-extensions`
commands. Neither needs a touchscreen or changes anything on the host.
`extension.test.mjs` needs Node 20.6 or newer; it imports `extension/extension.js`
with the GNOME Shell modules stubbed and drives the toggle against a scripted
helper. CI runs the two shell scripts on every push to `main` and on pull
requests (`.github/workflows/test.yml`).
