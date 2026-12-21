#pragma once
#include <godot_cpp/classes/audio_frame.hpp>
#include <godot_cpp/classes/audio_stream.hpp>
#include <godot_cpp/classes/audio_stream_playback.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <algorithm>
#include <array>
#include <limits>
#include <atomic>
#include <cmath>

namespace godot {

// One rhythm track. The main thread owns the PCM references for the lifetime
// of the playback. The audio callback only reads their immutable backing bytes.
struct GridLayer {
    PackedByteArray data;
    const uint8_t *bytes = nullptr;
    int64_t frames = 0;
    int channels = 1;
    bool wide = false;
    double ratio = 1;

    float read(int64_t index) const {
        if (!wide) return static_cast<int8_t>(bytes[index]) / 128.f;
        const int v = bytes[2 * index] | (int(bytes[2 * index + 1]) << 8);
        return (v < 32768 ? v : v - 65536) / 32768.f;
    }
    void add(AudioFrame &out, int64_t age, float gain) const {
        if (gain == 0 || !bytes) return;
        const double pos = age * ratio;
        const int64_t i = int64_t(pos);
        if (i >= frames) return;
        const float frac = float(pos - i);
        const auto channel = [&](int ch) {
            const int64_t index = i * channels + ch;
            const float a = read(index);
            const float b = i + 1 < frames ? read(index + channels) : 0;
            return (a + frac * (b - a)) * gain;
        };
        const float left = channel(0);
        out.left += left;
        out.right += channels == 1 ? left : channel(1);
    }
};

class RhythmGridPlayback : public AudioStreamPlayback {
    GDCLASS(RhythmGridPlayback, AudioStreamPlayback)
    struct Grid {
        uint32_t mask = 0;
        int steps = 16;
        double origin = 0, step = 0, swing = 0;
        bool repeat = true;
        Vector3 gain;
    };
    // Single writer and single reader. Exchange the middle slot, never the
    // slot being read or written. Multiple edits before a mix coalesce.
    std::array<Grid, 3> slots{};
    static constexpr int dirty = 4;
    std::atomic<int> middle{1};
    int writer = 2, reader = 0;
    Grid pending;
    int64_t cursor = 0;
    static constexpr int64_t silent = std::numeric_limits<int64_t>::min();
    int64_t hits[2] = {silent, silent};
    int64_t tail = 0;
    std::atomic<int64_t> position{0};
    std::atomic<bool> running{false};

    void publish() {
        slots[writer] = pending;
        writer = middle.exchange(writer | dirty, std::memory_order_acq_rel) & ~dirty;
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("set_grid"), &RhythmGridPlayback::set_grid);
        ClassDB::bind_method(D_METHOD("set_gains"), &RhythmGridPlayback::set_gains);
    }

public:
    std::array<GridLayer, 3> layers;
    double mix_rate = 44100;

    void set_grid(int64_t mask, int steps, double origin, double step, double swing, bool repeat) {
        ERR_FAIL_COND(steps < 2 || steps > 32 || (steps & 1) || !(std::abs(origin) <= 1e8)
                      || !(step >= .001 && step <= 60.0) || !(std::abs(swing) < 1));
        pending.mask = uint32_t(mask);
        pending.steps = steps;
        pending.origin = origin * mix_rate;
        pending.step = step * mix_rate;
        pending.swing = swing;
        pending.repeat = repeat;
        publish();
    }
    void set_gains(Vector3 gain) {
        pending.gain = gain;
        publish();
    }
    void _start(double) override {
        hits[0] = hits[1] = silent;
        tail = 0;
        for (const auto &layer : layers)
            tail = std::max(tail, int64_t(std::ceil(layer.frames / layer.ratio)));
        cursor = 0;
        position.store(0);
        running.store(true);
    }
    void _stop() override { running.store(false); }
    bool _is_playing() const override { return running.load(); }
    int32_t _get_loop_count() const override { return 0; }
    double _get_playback_position() const override { return double(position.load()) / mix_rate; }
    void _tag_used_streams() override {}

    int32_t _mix(AudioFrame *out, float, int32_t count) override {
        if (!running.load()) return 0;
        if (middle.load(std::memory_order_acquire) & dirty)
            reader = middle.exchange(reader, std::memory_order_acq_rel) & ~dirty;
        const Grid &g = slots[reader];
        const int64_t end = cursor + count;
        auto mix_until = [&](int64_t stop) {
            const int64_t audible_end = hits[0] == silent ? cursor : std::min(stop, hits[0] + tail);
            while (cursor < audible_end) {
                AudioFrame frame{0, 0};
                for (int64_t hit : hits) {
                    if (hit == silent) continue;
                    for (int i = 0; i < 3; ++i)
                        layers[i].add(frame, cursor - hit, g.gain[i]);
                }
                *out++ = frame;
                ++cursor;
            }
            if (cursor < stop) {
                std::fill_n(out, stop - cursor, AudioFrame{0, 0});
                out += stop - cursor;
                cursor = stop;
            }
        };
        // Calculate boundaries from the epoch so rounding fractional samples
        // never accumulates drift. Only look at steps inside this mix block.
        if (g.mask && g.step > 0) {
            int64_t n = std::max<int64_t>(0, int64_t(std::floor((cursor - g.origin) / g.step)) - 1);
            for (; g.repeat || n < g.steps; ++n) {
                const int step = n % g.steps;
                const int64_t at = std::llround(g.origin + g.step * (n - ((step & 1) ? g.swing : 0.0)));
                if (at >= end) break;
                if (!(g.mask & (uint32_t(1) << step))) continue;
                if (at < cursor) {
                    // A scene change can deliver a new section partway into its
                    // first step. Join that attack at its current sample offset.
                    const double duration = g.step * (1.0 + ((step & 1) ? g.swing : -g.swing));
                    if (cursor == 0 && at + duration > 0) hits[0] = at;
                    continue;
                }
                mix_until(at);
                hits[1] = hits[0];
                hits[0] = at;
            }
        }
        mix_until(end);
        position.store(cursor);
        return count;
    }
};

class RhythmGridStream : public AudioStream {
    GDCLASS(RhythmGridStream, AudioStream)
    std::array<GridLayer, 3> layers;
    double output_rate = 44100;
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("set_layer"), &RhythmGridStream::set_layer);
    }
public:
    void set_layer(int index, const PackedByteArray &pcm, bool wide, bool stereo,
                   double source_rate, double mix_rate) {
        ERR_FAIL_COND(index < 0 || index >= 3 || !(source_rate >= 1 && source_rate <= 768000)
                      || !(mix_rate >= 1000 && mix_rate <= 768000));
        auto &layer = layers[index];
        output_rate = mix_rate;
        layer.data = pcm;
        layer.channels = stereo ? 2 : 1;
        layer.wide = wide;
        layer.frames = pcm.size() / (layer.channels * (wide ? 2 : 1));
        layer.ratio = source_rate / mix_rate;
    }
    Ref<AudioStreamPlayback> _instantiate_playback() const override {
        Ref<RhythmGridPlayback> voice;
        voice.instantiate();
        voice->layers = layers;
        for (auto &layer : voice->layers) layer.bytes = layer.data.ptr();
        voice->mix_rate = output_rate;
        return voice;
    }
    String _get_stream_name() const override { return "Live drum track"; }
    double _get_length() const override { return 0; }
};
}
