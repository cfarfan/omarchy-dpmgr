<div align="center">

# 🖥️ omarchy-dpmgr

**A display manager for Omarchy: drag your monitors into place, pick a resolution, slide the brightness.**

*BetterDisplay-style monitor control for [Omarchy](https://omarchy.org/) (Arch Linux + Hyprland), living in your top bar.*

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Bash](https://img.shields.io/badge/CLI-Bash-4EAA25.svg?logo=gnubash&logoColor=white)](bin/omarchy-dpmgr)
[![Wayland](https://img.shields.io/badge/Wayland-Hyprland-58E1FF.svg)](https://hypr.land/)
[![Omarchy](https://img.shields.io/badge/Omarchy-Shell%20Plugin-7D82D9.svg)](https://omarchy.org/)

<img src="docs/popup.png" alt="The omarchy-dpmgr popup: two monitors in a draggable arrangement, with brightness, resolution, refresh rate, scale and rotation controls" width="420">

</div>

---

## ✨ Why `omarchy-dpmgr`?

Moving a monitor from "left of the laptop" to "above the laptop" should not need a config file, a
coordinate calculation, or an AI agent. `omarchy-dpmgr` makes it a drag and a click:

- **🧲 Drag-to-arrange** — move a display to where it sits on your desk. It snaps flush against its
  neighbour, lines up edges and centers, and can never overlap or float away. Nothing changes until
  you press **Apply arrangement**.
- **🔆 Per-monitor brightness** — one slider per display: DDC/CI for external monitors, the
  backlight for the laptop panel.
- **📐 Resolution & refresh rate** — only the modes your monitor actually advertises.
- **🔍 Scale & rotation** — only the scales Hyprland accepts for the current mode, so no blurry
  fractional surprises.
- **💻 Laptop display** — turn the built-in panel on or off, or mirror it on every external
  monitor, when the lid is open and an external display is connected.
- **💾 Remembered per physical monitor** — changes are applied and saved through Omarchy's own
  monitor commands, so they survive reloads, reboots and dock re-plugs, and stay in sync with the
  built-in monitor panel.
- **🪶 Tiny** — about 30 KB of QML and Bash. No daemon, no build step, nothing to install beyond
  what Omarchy already ships.
- **🎨 Native look** — follows your Omarchy theme, fonts and animations live.

---

## 📦 Install

```bash
omarchy plugin add https://github.com/cfarfan/omarchy-dpmgr.git --enable
```

That is all: Omarchy clones this repo as a plugin and puts the widget on your bar. No `sudo`, no
build step. Update later with `omarchy plugin update cfarfan.dpmgr`.

To also get the `omarchy-dpmgr` command in your terminal, link it onto your PATH:

```bash
~/.config/omarchy/plugins/cfarfan.dpmgr/install.sh
```

For development, clone the repo anywhere and run `./install.sh` from it: that copies the plugin into
`~/.config/omarchy/plugins/cfarfan.dpmgr` (replacing what is there) and links the command.

### Requirements

Omarchy with its Quickshell-based shell (the one with `omarchy plugin` and `omarchy bar`). Everything
else is already part of an Omarchy install:

| Tool | Used for | Installed size |
| --- | --- | --- |
| `hyprctl` (Hyprland) | reading and placing monitors | part of the desktop |
| `jq` | parsing monitor state | ~480 KB |
| `ddcutil` | brightness of external monitors | ~2.7 MB |
| `brightnessctl` | brightness of the laptop panel | ~28 KB |

---

## 🖱️ Use

Click the monitors icon in the bar.

| I want to… | Do this |
| --- | --- |
| Rearrange monitors | Drag a display, then **Apply arrangement** (or **Reset**) |
| Change one monitor's settings | Click it in the arrangement, then use the controls below |
| Dim or brighten it | Drag the **Brightness** slider |
| Change resolution, refresh rate, scale or rotation | Click a chip |
| Turn the laptop display off, or mirror it | **Laptop display** → **Off** / **Mirror** |

### ⌨️ Open it from the keyboard

Add a binding to `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + CTRL + D", "Display Manager", "omarchy-shell cfarfan.dpmgr toggle")
```

---

## 🧰 CLI

Everything the popup does is also a command (after running `install.sh`, or call
`~/.config/omarchy/plugins/cfarfan.dpmgr/bin/omarchy-dpmgr` directly):

```bash
omarchy-dpmgr state                          # every monitor as JSON, with brightness
omarchy-dpmgr arrange DP-3=0x0 DP-2=2560x0   # positions in logical pixels (after scale)
omarchy-dpmgr mode DP-2 2560x1600@120
omarchy-dpmgr scale DP-2 1.6
omarchy-dpmgr rotate DP-2 90
omarchy-dpmgr brightness DP-3 60
omarchy-dpmgr laptop off                     # or on
omarchy-dpmgr mirror on                      # or off
```

---

## 🏗️ How it works

```
 Bar widget (QML) ──▶ omarchy-dpmgr (Bash) ──▶ omarchy-hyprland-monitor-{layout,resolution,scaling,rotate}
                                          └──▶ omarchy-brightness-display (DDC/CI or backlight)
```

The plugin never writes Hyprland config itself. Omarchy's commands apply each change in one step and
save it by the monitor's make, model and serial in `~/.local/state/omarchy/monitors/settings`, which
Omarchy re-applies whenever Hyprland loads or the monitor is plugged in.

---

## 📝 Notes & limits

- If you set `omarchy_monitor_panel_settings = false` in `~/.config/hypr/monitors.lua`, that file is
  in charge and changes made here last only until Hyprland reloads.
- On/off and mirroring cover the laptop display only (with the lid open and an external monitor
  running); other disabled displays are just listed as "Off". Both reload Hyprland, so the screen
  blinks for a moment.
- Resolutions below 1280×720 are left to the CLI.

## 🗑️ Uninstall

```bash
omarchy plugin remove cfarfan.dpmgr
rm -f ~/.local/bin/omarchy-dpmgr
```

## 📄 License

[MIT](LICENSE)
