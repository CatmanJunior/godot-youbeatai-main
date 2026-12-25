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

Open **Project → Export**, select a preset and expand **Ritme Robot** or **Synth Effecten** under
**Options**. Each preset saves its own choices. The defaults below apply to
new presets and ordinary editor play. **Web (Low Specs)** overrides the
default for **Alleen 2D Klappy**.

The [export plugin](addons/ritme_export/export_options.gd) adds the listed
[feature tag](Scripts/Global/feature_flags.gd) when you change a checkbox
from its default. For example, clearing **Native drums** adds
`no_native_drums`. Checking **Prestaties loggen** adds `performance_diagnostics`.

### Synth Effecten

The export checkboxes and **Debug · Synth** overrides also apply to Song Mode.
Song Mode uses the first synth profile in the sound bank. Mix corresponds to
Alt, Chord to NotePlayer and VoiceOver to Recording.

| Alt met synthnoten | Alt als effectregelaar | Song Mode behavior |
| --- | --- | --- |
| Off | Off | Mix plays processed voice, Chord plays processed chords and VoiceOver plays dry voice. |
| On | Off | Mix plays processed chords, Chord plays dry chords and VoiceOver plays dry voice. |
| Off | On | Alt adjusts voice effects on VoiceOver. Chords keep their bank effects. |
| On | On | Alt adjusts chord effects on Chord. VoiceOver stays dry. |

**Noten transponeren** shifts every note of a processed chord by the same
interval. **Pitch shift op stem** affects only the processed recording.

Enable **Alt met synthnoten** (`synth_wet_notes`, off by default) to blend
processed notes on Alt, dry notes on NotePlayer and the original voice on
Recording. Both note players use the same instrument and sequence. Only Alt
uses the six layer effects below. Stereo panning stays on the track root.
With this option off, Alt plays the processed voice and NotePlayer plays
processed notes.

**Alt als effectregelaar** (`synth_alt_mix`, off by default) leaves Alt silent.
The Alt corner adds its gain to Recording, or to NotePlayer when **Alt met
synthnoten** is checked. Its share of that combined gain controls effect
strength from bypass to the full bank profile. Reverb, chorus and delay
scale their wet levels. Phaser, distortion and pitch shift vary their
parameters. This is a single processing path, without a parallel dry signal.
Saved pad coordinates are unchanged.

**Noten transponeren** (`synth_transpose`, off by default) replaces audio pitch
shift on processed sequence notes with the nearest semitone offset from the
bank pitch ratio. A ratio of 2 raises notes one octave and 0.5 lowers them
one octave. Changes apply to new notes and leave saved sequences intact.

For transposed notes with the voice at its original pitch, keep **Pitch Shift**
on, enable **Noten transponeren** and clear **Pitch shift op stem**
(`no_synth_voice_pitch`, checkbox on by default). Other voice effects remain
available. Clearing **Pitch Shift** disables both audio shifting and transposition.

Enable **Debugmenu** for an export or use editor play. Open **Credits**
and press **D** to show or hide **Debug · Synth**. Leaving Credits hides
the button again. The option defaults to off in exports. The export tag is
`synth_debug_menu`. Checks override the preset for the current session, including
effects disabled at export. Choose **Exportinstellingen herstellen** to reset
all effect and routing settings. The chosen routing applies when
you start or load a song from the main menu. Restarting also resets it.

Each effect checkbox defaults to on. Clearing it omits that effect from synth tracks and the song track.
The sound bank still controls the amount of each enabled layer effect.
Sample tracks and shared buses are unchanged.

| Export option | Default synth buses | Feature tag when unchecked |
| --- | --- | --- |
| Pitch shift | Alt and NotePlayer | `no_synth_pitch_shift` |
| Distortion | Alt and NotePlayer | `no_synth_distortion` |
| Phaser | Alt and NotePlayer | `no_synth_phaser` |
| Chorus | Alt and NotePlayer | `no_synth_chorus` |
| Delay | Alt and NotePlayer | `no_synth_delay` |
| Reverb | Alt and NotePlayer | `no_synth_reverb` |
| Stereo panning | Track root | `no_synth_stereo_panning` |

### Graphics and feedback

| Export option | Default | When checked | When unchecked | Feature tag |
| --- | --- | --- | --- | --- |
| Lichtgloed met sprites | On | Draws the microphone and pad glow with tinted additive sprites. | Uses Godot point lights for the glow. | `no_sprite_glow` |
| Alleen 2D Klappy | Off | Forces 2D sprites and excludes Klappy’s 3D model assets from the export. | Includes the 3D model and lets the quality settings choose the renderer. | `sprite_only` |
| Automatische beeldkwaliteit | On | In Auto mode, switches between sprites and 3D based on frame times, skipped beats and capture loss. | Uses 3D whenever the model is available. | `no_auto_quality` |
| Foutmeldingen bij opname | On | Shows the reason for an interrupted recording for 15 seconds. | Hides the message. Recording and recovery logic stay active. | `no_recording_errors` |
| Prestaties loggen | Off | Logs frame times, draw calls, skipped steps, beat lateness and capture losses. | Keeps diagnostics off unless launched with the user argument `--performance-diagnostics`. | `performance_diagnostics` |

For fixed 3D, clear both **Alleen 2D Klappy** and **Automatische
beeldkwaliteit**. A manually added `sprite_only` tag still forces 2D.

### Playback and recording

| Export option | Default | When checked | When unchecked | Feature tag |
| --- | --- | --- | --- | --- |
| Native drums | On | Mixes drum hits in the C++ audio callback using the audio clock. | Triggers drum hits from GDScript on the beat. | `no_native_drums` |
| Noten vooruit plannen met native drums | On | Queues synth notes and chords ahead of the beat while the native drum clock is active. | Triggers notes and chords on the beat. | `no_note_lookahead` |
| Stemanalyse tijdens opname | On | Processes pitch in small batches while recording, then finishes any remaining work after stopping. | Waits until recording stops to analyze pitch. | `no_live_analysis` |
| Native stemanalyse | On | Uses the C++ voice analyzer to detect pitch. | Uses the GDScript analyzer. The live analysis switch still controls timing. | `no_native_voice` |
| Native audiobewerking | On | Uses C++ helpers for mono and PCM conversion, sound onset detection and waveform calculation. | Runs those operations in GDScript. | `no_native_audio` |
| Audio in een keer bijknippen | On | Removes the leading offset and limits recording length in one pass. | Trims the start first and caps the duration in a second pass. | `no_single_trim` |
| Golfvormen bewaren | On | Reuses synth waveform data when the audio source and point count match. | Recalculates the waveform when redrawn. | `no_waveform_cache` |

The three native options fall back to GDScript if the required extension
is unavailable. Disabling them leaves the shared binaries in the export.
Without native drums, synth notes and chords play on the beat even when
lookahead is checked.

### Web files

| Export option | Default | When checked | When unchecked | Feature tag |
| --- | --- | --- | --- | --- |
| Directe bestandsoverdracht web | On | Reads browser files as an ArrayBuffer and writes song text directly with the save picker. | Transfers data through base64. The .ritme format and file size checks stay the same. | `no_direct_web_files` |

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
- **Klappy** uses full-body clips for idle, clapping, stomping, simultaneous
  claps and stomps, speech, happiness and sadness. Speech interrupts gestures
  and ignores beats until the utterance ends or is canceled. The microphone glow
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

### Comparing intermittent Web freezes

Serve the same Web export over HTTPS with the normal cross-origin isolation headers.
Open the game HTML directly on the same Chromebook, one tab at a time.

- `ritme_robot.html?rr_probe=preset` keeps the exported feature settings.
- `ritme_robot.html?rr_probe=script` uses GDScript for drums, voice analysis and audio helpers. Drum-dependent synth scheduling also falls back. SoundFont, Web threads and the loaded extension binaries remain unchanged.

Repeat the same steps and microphone permissions in each run. The top left shows
the mode, elapsed seconds, FPS, frame number and object count once per second.
If input stops responding, note whether the counter keeps moving and whether
sound continues. Reload without the query to remove the overlay.

### Web recording worker capacity

The low-spec Web preset preallocates four Emscripten workers and assigns one
to Godot's background task pool. In the 1.19.11 Web build, Chrome used three
workers at startup with these settings. The microphone recorder could use the
fourth. With two Godot pool threads, all four workers were occupied before
the first recording. Emscripten then requested a fifth worker at runtime.

These counts describe browser workers, not the number of logical processors.
Recheck them after changing the engine or the audio pipeline. Avoid overlapping
recording with export when testing this budget, as both use AudioEffectRecord.

For a smoke test, open Pro, start a song, select a synth track, and record
three takes. Check for a completed analysis after each take and for any
thread pool exhaustion warning. Leave the editor idle for several minutes,
then verify that track selection and playback still respond.
