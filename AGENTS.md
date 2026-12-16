# AGENTS.md

Before changing Nook, read the `omarchy-make-plugin` and `omarchy` skills if they are installed on this machine. Reading `/usr/share/omarchy/` for reference is fine, but never edit files there.

## Things to know before editing

- **Host bar access:** Omarchy gives third-party widgets a restricted `PluginBarApi` facade instead of the real bar. `BarWidget.qml` recovers the real bar from a first-party sibling and keeps it in `resolvedBar`. Use `resolvedBar` (not `bar`) when reading the widget registry, slots, drag state, or shell config. Never pass `resolvedBar` to hosted third-party or custom widgets; give them `childBarApi` scoped to `cell.ownerId` instead.
- **Pure JS model:** Keep `LayoutModel.js` free of QML APIs so `node tests/layoutmodel.test.js` can run it directly. Any `Layout.*` helper called from `BarWidget.qml` must be defined there.
- **Keeping hosted widgets alive:** When updating drawer items, sync changes into a `ListModel` rather than replacing a `Repeater`'s JS array model wholesale, otherwise every hosted widget gets destroyed and reloaded. Position delegates via `cellOffset(position)` rather than a Qt `Row` or `Column`, which do not re-layout on `ListModel.move()`.

## Testing

- Run `tests/all.sh` to check the JS tests, `qmllint`, the Quickshell harness, and `omarchy plugin validate`.
- To test live changes in the bar, run `omarchy restart shell`. A plugin rescan alone does not reload already-compiled QML.
