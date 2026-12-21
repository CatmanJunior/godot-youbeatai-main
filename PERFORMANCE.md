# Ritme Robot on low-end devices

## Install or deploy

The source update is a file overlay for `1.18fixes` at `4f0e78a`. Close Godot
and extract it into a clean checkout next to `project.godot`. Merge any local
changes to the same files before replacing them. It includes the earlier voice
analyzer changes. There is no need to apply the previous voice archives.

Open with Godot 4.6 Standard. Use the Windows x64 editor to work with the
project's supplied SoundFont plugin. The new extension also includes Linux
x64 and threaded Web binaries. For a build from source, see
[native_voice/README.md](native_voice/README.md). The active extension manifest
and binaries are generated files ignored by Git. The downloadable source
overlay includes them. Recreate them when building from a fresh Git checkout.

To host the prebuilt Web archive, extract it intact and serve `index.html`
over HTTPS. Serve the .wasm files as `application/wasm`. The two Web presets
use threads and GDExtensions. Configure these response headers on the server.

```http
Cross-Origin-Opener-Policy: same-origin
Cross-Origin-Embedder-Policy: require-corp
```

Localhost also works for development. Direct file URLs lack the browser
features needed by the game. Keep the service worker and WebAssembly files
together with the game data. Deploy them as one version.

## Feature switches

Open Project → Export, select a preset and expand **Ritme Robot** in Options.
The enabled editor plugin in `addons/ritme_export` stores choices per preset.
Editor play uses the defaults in `Scripts/Global/feature_flags.gd`.
The plugin adds a feature tag when a setting differs from its default.
Tags starting with `no_` disable an otherwise enabled feature.

- **Alleen 2D Klappy** forces sprites and omits the model. Only Low Specs
  enables it by default. Turn it off and disable automatic quality for 3D.
  A manually supplied `sprite_only` tag also forces sprites.
- Automatic quality and recording error messages are independent switches.
  Performance logging defaults off. The diagnostics command line still works.
- Native drums, native voice analysis and native audio helpers fall back to
  GDScript if disabled or unavailable. These switches control execution,
  not packaging of shared extension binaries. Note lookahead needs the native
  drum clock. Turning it off keeps on-beat synth and chord playback.
- Turn off live analysis to defer pitch processing until recording stops.
  Single-pass trimming and waveform caching can be disabled independently.
- Disable sprite glow to use point lights. Disable direct Web file transfer
  to use base64 with the same song format and size checks.

## What changes during play

- **Web (Low Specs)** selects the sprite renderer in the menu, instrument
  picker and game. Its `sprite_only` feature keeps 3D Klappy assets out of the
  download. It retains all 13 imported SoundFont resources, the bank-selection
  JSON files and the emoji font used by the theme.
- **Standard builds** retain 3D. In Auto, Web starts with sprites and desktop
  starts in 3D. The manager samples focused frames in three-second windows.
  Two slow windows (p95 over 25 ms, skipped steps or capture loss) select
  sprites. Four consecutive fast windows (p95 below 19 ms) allow a 3D upgrade
  while stopped. An automatic downgrade sticks for the session to prevent
  repeated reloads. Recording, analysis, loading and export defer changes.
- **Klappy** uses six gameplay clips for idle, clapping, stamping, speech,
  happiness and sadness. Speech and blinks overlay the stationary head
  during idle and clapping. Stamps and emotions use the face in the rendered
  frames. A new body gesture can interrupt the last one. The microphone glow
  and light pad use tinted additive sprites. The background is unshaded.
- **Audio stays live.** The C++ playback stream mixes active drum hits in the
  audio callback. Edits to gains and patterns take effect on a subsequent
  audio block. Drum track volume, pan, mute and downstream effects remain live.
  This mixer uses linear resampling, so the sound can differ slightly from
  Godot's resampler. The SoundFont instruments schedule notes and chords up to
  three steps or 250 ms ahead within the current section. Longer stalls and
  section changes can still need resynchronization. Existing interruption
  checks protect recordings and exports when timing cannot be recovered.
- **Recording** uses a half-second capture buffer. Each rendered frame drains
  up to four chunks of 4,096 frames with a 2 ms time budget. Spare time goes
  to pitch analysis. After stopping, draining and analysis share a 6 ms
  budget. The analyzer can pause midway through a frame. These budgets are
  cooperative and individual operations can exceed them.
- **Editing** uses one final slice for trimming and duration limits. Waveforms
  are prepared on the first visit and updated when a take changes. Runtime
  note sequences are reference counted, while saved files retain the same
  notes and format. The browser file picker uses UTF-8 text for writes and
  ArrayBuffer for reads. The existing file validation and download fallback
  remain in place.

## Reproduce the checks

Run the following from the project root after importing the sound banks.

```sh
godot --headless --editor --path . --quit
godot --headless --path . res://tests/performance_test.tscn
godot --headless --path . res://tests/song_loading_test.tscn
godot --headless --path . res://tests/performance_test.tscn -- --script-drums
godot --headless --path . --export-release "Web (Low Specs)" ../web-build/index.html
```

Create the output directory first. The song tests deliberately open an absent
file and invalid fixtures. The performance tests simulate dropped microphone
frames and cancelled exports. Inspect the PASS line and the process exit code.
`--script-drums` selects the original drum players. To exercise all GDScript
fallbacks, import a fresh copy without `native_voice/voice.gdextension`.
A cached editor extension list can still point to a removed file.

For device testing, launch with the user argument `--performance-diagnostics`.
The performance manager reports frame times, draw calls, skipped steps,
beat lateness and capture losses. Test headphones and a real microphone with
16- and 32-step songs. Include a section change, pad edits and recording.

## Browser measurements

These are development measurements in headless Chromium with SwiftShader,
a software renderer. The host exposed no hardware GPU. Use these numbers to
compare the two configurations on this host. A physical Chromebook will have
a different CPU, GPU and audio stack.

| Same 1280 × 720 game scene | Original low-spec preset | Updated low-spec preset |
| --- | ---: | ---: |
| Median frame | 1,066.47 ms | 156.26 ms |
| 95th percentile, nearest rank | 2,421.09 ms | 270.37 ms |
| Mean throughput | 0.72 FPS | 6.19 FPS |
| Uncompressed game data file | 241.74 MiB | 64.84 MiB |

Each test used the rock bank, 120 BPM, four staggered drum tracks, a 16-step
ring and 44.1 kHz audio. The browser used a simulated microphone. Timings
cover two consecutive blocks of 22 frames per configuration after warmup.
The integrated build ran first. The original slowed substantially in its
second block. The test compares combined changes and cannot isolate a C++
speedup. The game data sizes cover the .pck file alone. The export also
requires the engine, extensions and browser files.

The Linux editor used a temporary SoundFont resource importer because this
branch supplies no Linux SoundFont library. The Web game runs the project's
original SoundFont WebAssembly plugin. The temporary importer and test scenes
are excluded from the low-spec Web export. The Windows DLL was cross-compiled
and still needs a Windows runtime test.
