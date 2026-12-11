---
name: YouBeatAI Workspace
description: "Use for all work in the YouBeatAI/Ritme Robot Godot project. Covers architecture, subsystem ownership, persistence, web exports, and validation."
---

# YouBeatAI Agent Guide

YouBeatAI (Ritme Robot) is a Godot 4.6 GDScript music-creation game for Dutch children around age ten. The main scene is [Scenes/main_menu.tscn](../Scenes/main_menu.tscn). Treat [project.godot](../project.godot), scenes, resources, and the implementation as the source of truth; the [README](../README.md) is only a short product overview.

## Non-Negotiable Rules

- Use Godot 4.6 APIs and GDScript, not C# despite the generated `.sln` files.
- Keep new and changed GDScript statically typed and tab-indented. File-specific rules are in [gdscript.instructions.md](instructions/gdscript.instructions.md).
- Preserve unrelated work in the dirty worktree. Do not rewrite `.tscn`, `.tres`, `.godot`, import, or UID files unless the task requires it.
- Use `EventBus` for requests and notifications across independent systems. UI normally emits a request; the owning manager mutates state and emits the result. Direct access is acceptable for an object's owned children and for reading/writing the state autoload responsible for that data; do not add new cross-manager references or brittle scene-tree paths.
- Put durable song data in `SongData` and its nested `Resource` models. Put transient playback, recording, selection, settings, and tutorial state in the appropriate runtime autoload or controller.
- Work in `Experimental/` only when explicitly requested. It is not production architecture.

## Global Architecture

The configured autoloads are defined in [project.godot](../project.godot):

| Autoload | Owner and source of truth |
|---|---|
| `EventBus` | Cross-system signal contracts in [event_bus.gd](../Scripts/Global/event_bus.gd) |
| `GameState` | Ephemeral session, playback, recording, and settings state in [game_state.gd](../Scripts/Global/game_state.gd) |
| `SongState` | Live adapter over serializable `SongData`, plus current selections, in [song_state.gd](../Scripts/Global/song_state.gd) |
| `TTSHelper` | Text-to-speech lifecycle in [tts_helper.gd](../Scripts/Global/tts_helper.gd) |
| `FFT` | Spectrum analysis addon in [Fft.gd](../addons/fft/Fft.gd) |

When adding an EventBus contract, use `_requested` for commands and `_changed`, completed, or domain-event names for outcomes. Connect in `_ready()` and name non-lambda handlers `_on_<signal_name>`. Search [event_bus.gd](../Scripts/Global/event_bus.gd) before adding a signal.

## System Map

| System | Owning paths | Change guidance |
|---|---|---|
| Beat clock and sections | `Scripts/Managers/beat_manager.gd`, `section_manager.gd` | Keep tempo, swing, beat, loop, and section mutations in managers; publish results through `EventBus`. |
| Song model and persistence | `Scripts/DataClasses/`, `Scripts/Managers/song_save_load_manager.gd` | `SongData -> SectionData -> TrackData` is the save boundary. Validate loaded data before replacing live state. |
| Track playback | `Scripts/Audio/audio_player_manager.gd`, `Scripts/Audio/AudioPlayerClasses/` | Maintain the base/player subtype split for sample, synth, and song tracks. Drive playback from beat and state signals. |
| Recording and analysis | `Scripts/Audio/`, `addons/fft/` | Keep microphone capture, WAV/runtime recording data, waveform UI, and FFT responsibilities separate. |
| Soundbanks and synthesis | `Scripts/Managers/sound_bank_*.gd`, `Scripts/soundfont/`, `Resources/SoundBankMatrix/`, `Resources/SoundFonts/` | Treat `.tres` settings as data; preserve native extension and platform constraints. |
| Beat ring and application UI | `Scripts/UI/`, `Scenes/UI_Components/`, `Scenes/Prefab/` | Controllers translate interaction into requests and render state/events. Reuse neighboring scene and button patterns. |
| Tutorial and achievements | `Scripts/Tutorial/`, `Data/tutorial_steps.json` | Keep step data in JSON/data classes, conditions separate from outcomes, and visibility changes on existing EventBus contracts. |
| Klappy companion | `Scripts/Klappy/`, `Scenes/Klappy_components/`, `Resources/Klappy/` | React to tutorial, achievement, playback, and TTS events without coupling managers to Klappy scene paths. |
| Export and platform I/O | `Scripts/Exporters/`, `Scripts/Managers/song_save_load_manager.gd`, `export_presets.cfg` | Separate audio export from song persistence and gate browser/native behavior explicitly. |
| Scene navigation | `Scripts/Managers/scene_changer.gd`, `Scenes/` | Keep transitions centralized and preserve the configured main scene. |

## Persistence Contract

- Persistent models extend `Resource` and expose serializable fields with `@export`; follow adjacent models under `Scripts/DataClasses/` rather than inventing dictionaries as the in-memory model.
- Snapshot nested resources and typed arrays deliberately. Do not alias mutable live sections, tracks, recordings, or audio streams into a save snapshot.
- Keep save-format validation and migration at the `SongData`/save-load boundary. A rejected upload must not partially mutate `SongState`.
- After a successful load, rebuild runtime-only UI/audio objects in the order documented by the existing `song_loaded` and section-switch signals.
- The native last-save path is `user://songs/last_save.tres`. Browser downloads/uploads are user-selected transfer flows, not replacements for `user://` runtime persistence.

## Web and Export Constraints

- Branch platform-specific filesystem and browser APIs with `OS.has_feature("web")`; `res://` is read-only at runtime and browser `user://` storage is quota-limited.
- Use `JavaScriptBridge` only behind a web gate. Keep callback objects alive for as long as JavaScript can call them.
- The `Web` preset in [export_presets.cfg](../export_presets.cfg) uses `export_filter="resources"` with an explicit `export_files` list. When a web feature adds or moves a script/resource, confirm it is included.
- Windows, Linux, Android, and Web export presets exist. Do not change machine-specific output paths or signing/export settings unless requested.
- Audio input, threads, FFT, SoundFont GDExtension binaries, and download/upload behavior need platform validation when touched.

## Scenes and Resources

- Follow the naming already used in the owning folder; this repository contains both `snake_case` scripts and `PascalCase` class/player scripts.
- Use `snake_case` for ordinary new scripts/resources and `PascalCase` only when matching a nearby named-class or prefab convention.
- Prefer scene-owned node references (`%UniqueName` or exported references where established) over long relative `$"../../..."` paths.
- Keep persistent configuration in resources under `Resources/`; do not hard-code resource data into UI or manager scripts.
- When changing a signal signature, exported property, node path, or resource type, search `.gd`, `.tscn`, and `.tres` consumers together.

## Working and Validation Loop

1. Start at the owning manager/model/controller and inspect its EventBus contracts, scene wiring, and one neighboring implementation.
2. Make the smallest change that preserves subsystem ownership. Update data, signal, logic, and UI layers only when the feature crosses those boundaries.
3. Check editor diagnostics for every changed script. Run the narrowest relevant test or test scene under `tests/`.
4. If a Godot executable is available, parse/import-check with `godot --headless --path . --editor --quit` (substitute the installed 4.6 binary name/path). This repository has no wrapper and Godot may not be on `PATH`.
5. Run the relevant scene in Godot 4.6 for behavior changes. For save/load, test a round trip and malformed input; for audio, test start/stop and cleanup; for web-only code, build and exercise the `Web` preset in a browser.
6. There is no configured automated test framework or CI pipeline. State clearly which editor, manual, native, and web checks were or were not possible.
