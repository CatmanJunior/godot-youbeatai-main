# Ritme Robot native voice analyzer and live drum playback

Based on 1.18fixes (4f0e78a). Godot captures the microphone input and
handles peak selection, note building and diagnostics. The extension handles
stereo mixing, PCM decoding, resampling, RMS, correlation, median filtering,
pitch smoothing, voiced-state tracking, scheduling and finalization.
It also draws waveform data from PCM, locates the first audible frame and
provides the live drum mixer. The GDScript implementation remains available
without the extension. See ../PERFORMANCE.md for integration and deployment.

## Build

Use SCons, a C++17 compiler and an external godot-cpp checkout. From this folder,
with the Godot editor closed, run the following in a POSIX shell.

```sh
export GODOT_CPP=/tmp/rhythm-godot-cpp
git clone https://github.com/godotengine/godot-cpp.git "$GODOT_CPP"
git -C "$GODOT_CPP" checkout 7d69bf214ce5f4bd2a75ce9047f606bdd536e679
scons api_version=4.6 build_profile="$PWD/profile.json" target=template_release generate_bindings=yes
git -C "$GODOT_CPP" worktree add --detach /tmp/rhythm-godot-cpp-web HEAD
export GODOT_CPP=/tmp/rhythm-godot-cpp-web
# Activate Emscripten 4.0.20 in this shell before the next command.
scons api_version=4.6 build_profile="$PWD/profile.json" target=template_release platform=web threads=yes generate_bindings=yes
cp voice.gdextension.in voice.gdextension
```

Keep separate godot-cpp build trees for 64-bit desktop and 32-bit Web. Their
generated headers depend on the target architecture. The build profile needs
AudioFrame, AudioStream and AudioStreamPlayback for the mixer. For a Windows
cross-build from Linux use a separate checkout with MinGW-w64 and add
`platform=windows arch=x86_64 use_mingw=yes generate_bindings=yes` to the
desktop SCons command.

Open the editor once to register the extension. Both Web presets on this branch
use extensions and threads. Serve with HTTPS and cross-origin isolation for
microphone access and SharedArrayBuffer. For a single-threaded preset build
with threads=no. To use the script-only path, move the generated
voice.gdextension file outside the project before importing and exporting.
Keep generated files out of source control. Include the godot-cpp license when
redistributing binaries.

## Comparison

After import, copy compare.gd.test to the project root as compare.gd and run
`godot --headless --path . --script res://compare.gd` from the root.
The test compares note IDs, beats, durations and velocities for silence and
two tones using immediate and staged finalization. Reported microseconds
include input and synchronous finalization. Measure real device latency with
browser recordings before drawing conclusions about Chromebook performance.

## Prebuilt archive and checks

Extract the archive over a clean 1.18fixes checkout with the editor closed.
It includes Linux x86_64, Windows x86_64 and threaded Web binaries plus the
active manifest. The Windows build was cross-compiled. Linux and Web were
exercised here. The separate SoundFont plugin in this project supplies
Windows and Web binaries. The project needs a separate SoundFont build or
importer for a Linux editor.

## Live playback and trimming

`RhythmGridStream` shares immutable PCM buffers with its playback instance.
Gain and pattern edits are published together at audio-block boundaries.
`RhythmGridPlayback` calculates hit positions against a sample clock, mixes
up to two overlapping hits per layer and hands the result to the original
track bus. It never renders a section ahead. Microphone capture stays in Godot.
The optional `--script-drums` user argument keeps native analysis enabled and
selects the GDScript drum players.

Run `performance_test.gd.test` as a temporary Node script. It checks positions
across 257-frame blocks, gain changes, pattern edits, pause, PCM trimming and
waveform geometry. The main project tests are listed in ../PERFORMANCE.md.

## Incremental benchmark

Attach benchmark.gd.test (renamed with a .gd extension) to a Node in a
test scene. Run on desktop or export the scene for Web. The benchmark checks
PCM decoding, then rotates four configurations for eight timed runs after a
staged warmup with a 50 microsecond processing budget. BENCH lines give input
rate, mode, input microseconds and finalization microseconds. The two mode bits
enable sample conversion and frame processing respectively.

Godot 4.6 in headless Chromium, median total milliseconds per second of
synthetic stereo input, 1001-frame chunks, 220 Hz followed by 440 Hz and silence.

| Mode | 44.1 kHz | 48 kHz |
| --- | ---: | ---: |
| 0 Previous correlation extension | 38.24 | 42.35 |
| 1 Add sample processing | 29.32 | 21.41 |
| 2 Add frame processing | 20.94 | 22.39 |
| 3 Both | 7.49 | 8.33 |

All modes produced identical sample buffers, frame dictionaries and note data
in the isolated Linux and Web tests. The earlier mono benchmark excluded stereo
mixing. These results exclude capture and rendering. Test on target hardware
before estimating Chromebook gains.

## Leading silence scan (v3)

AudioHelpers.trim_audio_stream now uses RhythmVoiceCore.first_sound_frame
when available. The script retains WAV slicing, metadata and its fallback
scan. The first channel exceeding the threshold in either ear triggers the
cut. Empty, fully silent and immediately audible recordings remain unchanged.

Attach trim_test.gd.test as a .gd script on a Node in a test scene.
The Linux and threaded Web tests passed 32 output comparisons. For 48 kHz
stereo PCM16 silence in headless Chromium, median microseconds across seven
runs for GDScript scan versus native trim helper were 2550 vs 34 (50 ms),
28181 vs 156 (500 ms), and 88771 vs 585 (2 s). Full silence forces a scan
of every frame. Normal recordings can stop much earlier. These timings do
not include copying a nonempty trimmed tail.
