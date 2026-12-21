// Rhythm Robot, port of Scripts/VoiceAnalyzer/voice_analyzer.gd (1.18fixes).
#include <godot_cpp/godot.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <algorithm>
#include <cmath>
#include "voice_dsp.hpp"
#include "live_grid.hpp"

using namespace godot;

class RhythmVoiceCore : public RefCounted {
    GDCLASS(RhythmVoiceCore, RefCounted)
    enum Stage { Idle, Pending, Segment, Quantize, Build, Done };
    static constexpr double rate = 11025;
    static constexpr int frame = 1024, hop = 512;
    VoiceInput input;
    VoiceFrames dsp;
    bool native_samples = true, native_frames = true;
    Stage stage = Idle;
    uint64_t owner_id = 0;
    Ref<RefCounted> buffer, detector, frames, builder;
    Variant sequence;
    double source = 44100, ratio = 2, duration = .5;
    int beats = 16, hops = 0;
    bool active = false;

    Object *host() const { return ObjectDB::get_instance(owner_id); }
    double delay() const { return host()->get("recording_delay_seconds"); }
    void sync_builder() {
        for (auto key : {"one_beat_notes", "min_note_duration", "max_pitch_drift_cents",
                         "drift_frame_count", "onset_lookback", "recording_delay_seconds"})
            builder->set(key, host()->get(key));
    }
    void segment() {
        sync_builder();
        builder->call("segment_notes", frames->get("frame_results"));
    }
    void quantize() {
        sync_builder();
        builder->call("quantize_to_beats");
    }
    Variant build(const String &context) {
        host()->call("_summary", context, source, ratio, beats, duration, hops);
        return builder->call("build_sequence");
    }
protected:
    static void _bind_methods() {
        ClassDB::bind_static_method("RhythmVoiceCore", D_METHOD("first_sound_frame"), &VoiceInput::first_sound_frame);
        ClassDB::bind_static_method("RhythmVoiceCore", D_METHOD("scan_from"), &VoiceInput::scan_from);
        ClassDB::bind_static_method("RhythmVoiceCore", D_METHOD("waveform"), &VoiceInput::waveform);
        ClassDB::bind_static_method("RhythmVoiceCore", D_METHOD("mono"), &VoiceInput::mono);
        ClassDB::bind_static_method("RhythmVoiceCore", D_METHOD("pcm"), &VoiceInput::pcm);
        ClassDB::bind_method(D_METHOD("set_processing"), &RhythmVoiceCore::set_processing);
        ClassDB::bind_method(D_METHOD("audio"), &RhythmVoiceCore::audio);
        ClassDB::bind_method(D_METHOD("sample_count"), &RhythmVoiceCore::sample_count);
        ClassDB::bind_method(D_METHOD("correlation"), &RhythmVoiceCore::correlation);
        ClassDB::bind_method(D_METHOD("attach"), &RhythmVoiceCore::attach);
        ClassDB::bind_method(D_METHOD("start"), &RhythmVoiceCore::start);
        ClassDB::bind_method(D_METHOD("push_samples"), &RhythmVoiceCore::push_samples);
        ClassDB::bind_method(D_METHOD("process_pending_hops"), &RhythmVoiceCore::process_pending_hops);
        ClassDB::bind_method(D_METHOD("has_pending_hops"), &RhythmVoiceCore::has_pending_hops);
        ClassDB::bind_method(D_METHOD("get_processed_recording_time"), &RhythmVoiceCore::get_processed_recording_time);
        ClassDB::bind_method(D_METHOD("finalize"), &RhythmVoiceCore::finalize);
        ClassDB::bind_method(D_METHOD("begin_staged_finalize"), &RhythmVoiceCore::begin_staged_finalize);
        ClassDB::bind_method(D_METHOD("process_finalize_step"), &RhythmVoiceCore::process_finalize_step);
        ClassDB::bind_method(D_METHOD("get_staged_sequence"), &RhythmVoiceCore::get_staged_sequence);
        ClassDB::bind_method(D_METHOD("is_staged_finalizing"), &RhythmVoiceCore::is_staged_finalizing);
        ClassDB::bind_method(D_METHOD("is_active"), &RhythmVoiceCore::is_active);
    }
public:
    void set_processing(bool samples, bool processing) {
        ERR_FAIL_COND(active);
        native_samples = samples;
        native_frames = processing;
    }
    PackedFloat32Array audio() const {
        return native_samples ? input.samples : PackedFloat32Array(buffer->get("analysis_buffer"));
    }
    int sample_count() const {
        return native_samples ? input.count : int(buffer->get("total_samples"));
    }
    double correlation(const PackedFloat32Array &frame_data, int length, int tau) const {
        ERR_FAIL_COND_V(tau < 0 || length < tau || length > frame_data.size(), 0.0);
        const float *data = frame_data.ptr();
        double result = 0;
        for (int j = 0; j < length - tau; ++j)
            result += double(data[j]) * double(data[j + tau]);
        return result;
    }
    void attach(Object *owner, Ref<RefCounted> samples, Ref<RefCounted> pitch,
                Ref<RefCounted> processor, Ref<RefCounted> notes) {
        owner_id = owner->get_instance_id();
        buffer = samples;
        detector = pitch;
        frames = processor;
        builder = notes;
    }
    void start(double sample_rate, int count, double seconds) {
        ERR_FAIL_NULL(host());
        source = sample_rate;
        ratio = source / rate;
        beats = count;
        duration = seconds;
        const double capture = beats * duration + delay() + 2 * duration;
        input = VoiceInput{};
        dsp = VoiceFrames{};
        const int capacity = int(std::ceil(capture * rate));
        if (native_samples) {
            input.samples.resize(capacity);
            input.samples.fill(0);
        } else buffer->call("configure", capacity);
        detector->call("configure", rate, frame, int(std::floor(rate / 900)), int(std::ceil(rate / 80)));
        frames->call("configure", detector, rate, frame, hop, 5);
        hops = 0;
        active = true;
        stage = Idle;
        sequence = Variant();
        builder->call("configure", beats, duration, delay());
    }
    bool is_active() const { return active; }
    bool has_pending_hops() const {
        return buffer.is_valid() && hops * hop + frame <= sample_count();
    }
    double get_processed_recording_time() const {
        ERR_FAIL_NULL_V(host(), 0);
        return std::max(0.0, hops * hop / rate - delay());
    }
    int push_samples(const PackedFloat32Array &samples, int limit, int64_t budget) {
        if (!active) return 0;
        int written = native_samples ? input.append(samples, ratio) : int(buffer->call("append_samples", samples, ratio));
        if (written <= 0) return 0;
        return process_pending_hops(limit, budget);
    }
    int process_pending_hops(int limit = -1, int64_t budget = 0) {
        if (!active || !host()) return 0;
        for (auto key : {"silence_threshold", "clarity_threshold", "onset_rms_threshold",
                         "offset_rms_threshold", "min_silence_duration", "pitch_smooth_alpha"})
            frames->set(key, host()->get(key));
        auto clock = Time::get_singleton();
        uint64_t deadline = budget > 0 ? clock->get_ticks_usec() + budget : 0;
        int n = 0;
        while ((limit < 0 || n < limit) && has_pending_hops()) {
            if (native_frames) {
                if (!dsp.process(audio(), hops * hop, deadline, frames.ptr(), detector.ptr(),
                                 frames->get("frame_results"))) break;
            } else if (!bool(frames->call("process_frame", audio(), hops * hop, deadline))) break;
            ++hops;
            ++n;
            if (deadline && clock->get_ticks_usec() >= deadline) break;
        }
        return n;
    }
    Variant finalize() {
        ERR_FAIL_NULL_V(host(), Variant());
        if (!active) return host()->call("_empty_sequence");
        process_pending_hops();
        active = false;
        segment();
        quantize();
        return build("sync");
    }
    void begin_staged_finalize() {
        ERR_FAIL_NULL(host());
        sequence = active ? Variant() : host()->call("_empty_sequence");
        stage = active ? Pending : Done;
    }
    bool process_finalize_step(int limit, int64_t budget) {
        ERR_FAIL_NULL_V(host(), false);
        switch (stage) {
            case Idle: begin_staged_finalize(); break;
            case Pending:
                process_pending_hops(limit, budget);
                if (!has_pending_hops()) {
                    active = false;
                    stage = Segment;
                }
                break;
            case Segment: segment(); stage = Quantize; break;
            case Quantize: quantize(); stage = Build; break;
            case Build: sequence = build("staged"); stage = Done; break;
            case Done: break;
        }
        return stage == Done;
    }
    Variant get_staged_sequence() {
        ERR_FAIL_NULL_V(host(), Variant());
        return sequence.get_type() == Variant::NIL ? host()->call("_empty_sequence") : sequence;
    }
    bool is_staged_finalizing() const { return stage != Idle && stage != Done; }
};

static void initialize_voice(ModuleInitializationLevel level) {
    if (level != MODULE_INITIALIZATION_LEVEL_SCENE) return;
    GDREGISTER_CLASS(RhythmVoiceCore);
    GDREGISTER_CLASS(RhythmGridPlayback);
    GDREGISTER_CLASS(RhythmGridStream);
}
static void terminate_voice(ModuleInitializationLevel) {}

extern "C" GDExtensionBool GDE_EXPORT rhythm_voice_init(
    GDExtensionInterfaceGetProcAddress proc, GDExtensionClassLibraryPtr library,
    GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject binding(proc, library, init);
    binding.register_initializer(initialize_voice);
    binding.register_terminator(terminate_voice);
    binding.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return binding.init();
}
