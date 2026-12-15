# Nook

A drop-down bar drawer for Omarchy, for when too many plugins have cluttered your bar. Move plugins you rarely touch into a tray that opens below the bar rather than along it, so nothing on the bar gets covered or shifted.

![Nook open, with several widgets in the tray](preview.png)

## Install

```sh
omarchy plugin add https://github.com/Katsari/nook.git --enable
```

## Update

```sh
omarchy plugin update io.github.katsari.nook
omarchy restart shell
```

A shell restart is required because plugin rescans do not reload already-compiled QML (same after manual edits).

## Usage

- **Open / pin:** Hover the chevron to open the tray, or click it to pin/unpin.
- **Organize:** Drag widgets from the bar onto the chevron (or into the open tray) to add them, drag inside the tray to reorder, and drag back onto the bar to remove.

Every move updates `~/.config/omarchy/shell.json`.

## Settings

Configured on Nook's `bar.layout` entry in `~/.config/omarchy/shell.json`:

| Key        | Default   | Description                                                    |
| ---------- | --------- | -------------------------------------------------------------- |
| `items`    | `[]`      | Hosted widgets, as standard bar layout entries                 |
| `trigger`  | `"hover"` | `"hover"` opens on pointer-over; any other value is click-only |
| `duration` | `180`     | Open/close animation duration in ms                            |

The tray's Wayland layer surface is named `nook` (for Hyprland layer rules).

Per-widget settings go directly on each item:

```json
{
  "id": "io.github.katsari.nook",
  "trigger": "hover",
  "items": [
    { "id": "some.widget" },
    { "id": "another.widget", "format": "short" }
  ]
}
```

Custom `exec` and `source` modules work just like on the bar. If you add a plugin to `items` by hand, also add it to top-level `plugins[]` in `shell.json` so Omarchy enables it (dragging does both).

## Commands

```sh
omarchy-shell io.github.katsari.nook toggle            # also: open, close
omarchy-shell io.github.katsari.nook absorb <id>       # move a widget in
omarchy-shell io.github.katsari.nook eject <id>        # move a widget back out
omarchy-shell io.github.katsari.nook reorder <from> <to>
omarchy-shell io.github.katsari.nook status            # inspect drawer state
```

`reorder` uses 0-based positions among visible items, with `to` measured before the move (e.g. `reorder 0 3` moves the first item to the third slot).

## Tests

```sh
tests/all.sh
```

Runs `tests/layoutmodel.test.js` (Node), `tests/qml.test.sh` (`qmllint`, source checks, and a Quickshell harness), and `omarchy plugin validate`. Pass `--drag` to also run the opt-in pointer drag test (`tests/drag.test.py`; build the virtual pointer once with `tests/tools/vptr/build.sh`).

## Remove

```sh
omarchy plugin remove io.github.katsari.nook
```

Drag widgets out (or `eject` them) first, otherwise they stay off your bar.

## Known limits

Tested on Omarchy 4.6.1. Nook uses internal bar APIs (widget registry, slots, click targets, drag state) recovered from a first-party widget on the same bar, so it sits inert without any first-party widgets and may need updates after future Omarchy releases.

- **One Nook per bar.** `allowMultiple` is `false`; duplicate entries conflict on writes.
- **Bottom and right bars can misroute clicks.** Omarchy's click-target lookup does not filter by window, and on those edges the tray overlaps the bar's coordinates.
- **Bar CLI tools cannot see inside Nook.** `omarchy bar set/move` and `omarchy-shell shell listPlugins` only read top-level `bar.layout`. Eject a widget to configure it from the CLI.
- **Panel index hotkeys skip hosted widgets.** `togglePanelAt` only counts panels on the bar. Summoning by id (`omarchy-shell shell summon <id>`) opens the tray and panel together.
