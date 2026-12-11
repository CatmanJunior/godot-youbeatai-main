---
description: "Use when creating or editing YouBeatAI GDScript. Enforces Godot 4.6 typing, subsystem boundaries, signals, resources, and lifecycle safety."
applyTo: "**/*.gd"
---

# YouBeatAI GDScript Rules

Read the workspace architecture in [copilot-instructions.md](../copilot-instructions.md). Use tabs for indentation and ASCII for new comments unless the surrounding file requires localized text or symbols.

## Types and APIs

- Type every function parameter and return value, including `-> void`.
- Type member variables, exported properties, arrays, dictionaries, callables, and ambiguous locals. Use `:=` only when the inferred type is exact and obvious.
- Preserve typed collections such as `Array[SectionData]`; do not weaken them to untyped `Array` to silence an error.
- Use Godot 4.6 APIs. Check returned errors/nullability for `FileAccess`, `DirAccess`, `ResourceLoader`, `ResourceSaver`, and JavaScript boundaries.
- Avoid `Variant` unless the external API is genuinely dynamic. Cast and validate data at that boundary.

```gdscript
func get_section(index: int) -> SectionData:
	var section: SectionData = SongState.sections[index]
	return section
```

## Ownership and Signals

- Use [event_bus.gd](../../Scripts/Global/event_bus.gd) for communication between independent systems. Search for an existing contract before adding one.
- UI emits requests; the owning manager/model performs the mutation; state or completion events notify observers.
- Name request signals `*_requested`, state notifications `*_changed` where appropriate, and handlers `_on_<signal_name>`.
- Connect EventBus signals in `_ready()`. Prevent duplicate connections when nodes can re-enter the tree, and disconnect non-autoload or temporary emitters when their lifetime requires it.
- Direct references to owned child nodes and the responsible state autoload are valid. Do not introduce direct manager-to-manager calls or long cross-scene node paths.

```gdscript
func _ready() -> void:
	EventBus.beat_triggered.connect(_on_beat_triggered)

func _on_beat_triggered(beat: int) -> void:
	current_beat = beat
```

## State and Resources

- Store runtime-only state in `GameState` or the owning runtime controller. Store durable song state in `SongState.data` and `Resource` models under `Scripts/DataClasses/`.
- Persistent fields use `@export` and serializable Godot types. Follow the naming and class pattern in the adjacent data-model folder.
- Deep-copy mutable nested resources/typed arrays when creating save snapshots. Validate versions, shapes, indices, and subtypes before applying uploaded data.
- Keep delegated properties on `SongState` synchronized with `SongData`; do not create a second persistent source of truth.

## Structure and Style

- Use `snake_case` for functions, variables, signals, and ordinary script files; use `PascalCase` for classes and files only where the owning folder already follows that convention.
- Prefix private helpers with `_`; use descriptive names instead of one-letter identifiers.
- Keep lifecycle methods near the top, then signal handlers, public behavior, and private helpers. Use short ASCII section comments only in long files.
- Prefer early returns for invalid state. Use `push_error()` for developer-facing invariant failures and existing EventBus/UI error flows for recoverable user-facing failures.
- Do not add inline comments that merely restate the code.

## Change Checks

- Search all `.gd`, `.tscn`, and `.tres` consumers before changing a signal, exported property, `class_name`, node path, or resource type.
- Check VS Code/Godot diagnostics immediately after editing. Run the narrowest relevant test scene/script and the Godot headless parse check described in the workspace instructions when the executable is available.
- For browser code, keep `JavaScriptBridge` references behind `OS.has_feature("web")` and verify the file is present in the Web preset's explicit export list.
