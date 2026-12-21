#pragma once
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <array>
#include <algorithm>
#include <cmath>

namespace godot {
struct VoiceInput {
    PackedFloat32Array samples, carry;
    int count = 0;

    static PackedFloat32Array mono(const PackedVector2Array &input) {
        PackedFloat32Array output;
        output.resize(input.size());
        auto dst = output.ptrw();
        const auto src = input.ptr();
        for (int64_t i = 0; i < input.size(); ++i)
            dst[i] = (double(src[i].x) + src[i].y) * .5;
        return output;
    }

    // Return the complete frame count if no channel exceeds the threshold.
    static int64_t first_sound_frame(const PackedByteArray &bytes, bool wide,
                                     bool stereo, double threshold) {
        return scan_from(bytes, wide, stereo, threshold, 0);
    }

    static int64_t scan_from(const PackedByteArray &bytes, bool wide,
                             bool stereo, double threshold, int64_t start) {
        const int channels = stereo ? 2 : 1;
        const int stride = channels * (wide ? 2 : 1);
        const int64_t frames = bytes.size() / stride;
        const double cutoff = threshold * (wide ? 32768.0 : 128.0);
        const auto src = bytes.ptr();
        for (int64_t i = std::clamp<int64_t>(start, 0, frames) * channels; i < frames * channels; ++i) {
            int value;
            if (wide) {
                value = src[2 * i] | (int(src[2 * i + 1]) << 8);
                if (value >= 32768) value -= 65536;
            } else {
                value = int(src[i]) - 128;
            }
            if (std::abs(value) > cutoff) return i / channels;
        }
        return frames;
    }

    // Match SynthWaveform's four-sample window, left channel and radial coordinates.
    static PackedVector2Array waveform(const PackedByteArray &bytes, bool wide, bool stereo,
                                       int points, double radius, double amplitude) {
        PackedVector2Array result;
        if (points <= 0 || points > 65536) return result;
        result.resize(points);
        auto dst = result.ptrw();
        const auto src = bytes.ptr();
        const int stride = (wide ? 2 : 1) * (stereo ? 2 : 1);
        const int64_t frames = bytes.size() / stride;
        constexpr double pi = 3.14159265358979323846;
        for (int i = 0; i < points; ++i) {
            const int64_t index = int64_t(double(i) / points * frames);
            const int64_t begin = std::max<int64_t>(0, index - 1);
            const int64_t end = std::min(frames, index + 3);
            double sum = 0;
            for (auto j = begin; j < end; ++j) {
                const auto p = src + j * stride;
                if (wide) {
                    const int sample = p[0] | (int(p[1]) << 8);
                    sum += (sample < 32768 ? sample : sample - 65536) / 32768.0;
                } else {
                    sum += (int(p[0]) - 128) / 128.0;
                }
            }
            const double angle = -pi / 2.0 + 2.0 * pi * i / points;
            const double r = radius + (begin < end ? sum / (end - begin) * amplitude * .5 : 0);
            dst[i] = Vector2(std::cos(angle), std::sin(angle)) * r;
        }
        return result;
    }

    static PackedFloat32Array pcm(const PackedByteArray &bytes, bool wide, bool stereo, int factor) {
        PackedFloat32Array output;
        if (factor <= 0) return output;
        const int64_t stride = int64_t(factor) * (wide ? 2 : 1) * (stereo ? 2 : 1);
        output.resize(bytes.size() / stride);
        auto dst = output.ptrw();
        const auto src = bytes.ptr();
        for (int64_t i = 0; i < output.size(); ++i) {
            const auto p = src + i * stride;
            int value = p[0];
            if (wide) {
                value += int(p[1]) << 8;
                if (value >= 32768) value -= 65536;
                dst[i] = value / 32768.f;
            } else dst[i] = (value - 128) / 128.f;
        }
        return output;
    }

    int append(const PackedFloat32Array &chunk, double ratio) {
        if (!(ratio > 0) || count >= samples.size()) return 0;
        if (carry.is_empty()) carry = chunk;
        else carry.append_array(chunk);
        const int n = int(std::min(double(samples.size() - count), carry.size() / ratio));
        if (!n) return 0;
        auto src = carry.ptr();
        auto dst = samples.ptrw() + count;
        // Match VoiceSampleBuffer's per-chunk phase and fractional carry.
        for (int i = 0; i < n; ++i) {
            const double pos = i * ratio;
            const int64_t j = int64_t(pos);
            const double f = pos - j;
            dst[i] = j + 1 < carry.size() ? src[j] * (1 - f) + src[j + 1] * f : src[j];
        }
        count += n;
        carry = carry.slice(int64_t(n * ratio));
        return n;
    }
};

struct VoiceFrames {
    static constexpr int size = 1024, hop = 512, first = 12, last = 138;
    static constexpr double rate = 11025;
    std::array<float, size + 1> prefix{};
    std::array<float, 5> history{};
    PackedFloat32Array nsdf;
    int lag = 0, quiet = 0, voiced = 0;
    bool on = false;
    double rms = 0, smooth = 0;

    double median(float pitch) {
        std::move(history.begin() + 1, history.end(), history.begin());
        history.back() = pitch;
        auto sorted = history;
        std::sort(sorted.begin(), sorted.end());
        auto positive = std::upper_bound(sorted.begin(), sorted.end(), 0.f);
        return positive == sorted.end() ? 0 : positive[(sorted.end() - positive) / 2];
    }

    bool process(const PackedFloat32Array &audio, int start, uint64_t deadline,
                 Object *settings, Object *detector, Array results) {
        const float *data = audio.ptr() + start;
        if (!lag) {
            double sum = 0;
            for (int i = 0; i < size; ++i) {
                sum += double(data[i]) * data[i];
                prefix[i + 1] = sum;
            }
            rms = std::sqrt(sum / size);
            lag = first;
            nsdf.resize(last + 1);
        }
        const double threshold = settings->get("clarity_threshold");
        Vector2 pitch;
        if (rms >= double(settings->get("silence_threshold"))) {
            auto values = nsdf.ptrw();
            // The input is append-only. Resume at the next lag after a deadline.
            while (lag <= last) {
                const int limit = size - lag;
                double acf = 0;
                for (int i = 0; i < limit; ++i)
                    acf += double(data[i]) * data[i + lag];
                double mag = double(prefix[limit]) + prefix[size] - prefix[lag];
                values[lag] = mag > 0 ? 2 * acf / mag : 0;
                ++lag;
                if (deadline && Time::get_singleton()->get_ticks_usec() >= deadline) return false;
            }
            detector->set("_nsdf_buffer", nsdf);
            pitch = Vector2(detector->call("pick_nsdf_peak", first, last, threshold));
        }
        lag = 0;
        const double filtered = median(pitch.y >= threshold ? pitch.x : 0);
        if (filtered > 0)
            smooth = smooth > 0 ? smooth + double(settings->get("pitch_smooth_alpha")) * (filtered - smooth) : filtered;
        bool heard = false;
        if (!on) {
            if (rms >= double(settings->get("onset_rms_threshold")) && pitch.y >= threshold && filtered > 0) {
                quiet = 0;
                if (++voiced >= 2) heard = on = true;
            } else {
                voiced = 0;
                ++quiet;
            }
        } else if (rms < double(settings->get("offset_rms_threshold")) || pitch.y < threshold * .7) {
            voiced = 0;
            if (++quiet * (hop / rate) >= double(settings->get("min_silence_duration"))) on = false;
        } else {
            quiet = 0;
            ++voiced;
            heard = true;
        }
        Dictionary row;
        row["time"] = start / rate;
        row["pitch"] = heard ? smooth : 0.;
        row["rms"] = rms;
        row["clarity"] = pitch.y;
        row["voiced"] = heard;
        results.append(row);
        return true;
    }
};
}
