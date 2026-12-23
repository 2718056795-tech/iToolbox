#include "ITBWhisper.h"
#include "whisper.h"

#include <algorithm>
#include <mutex>

whisper_context *itb_whisper_create(const char *modelPath) {
    if (!modelPath || !*modelPath) return nullptr;
    try {
        // whisper.cpp's logger is process-wide. Never log paths or transcripts.
        static std::once_flag quiet;
        std::call_once(quiet, [] {
            whisper_log_set([](ggml_log_level, const char *, void *) {}, nullptr);
        });
        auto options = whisper_context_default_params();
        options.use_gpu = false;
        return whisper_init_from_file_with_params(modelPath, options);
    } catch (...) {
        return nullptr;
    }
}

void itb_whisper_free(whisper_context *context) {
    if (context) whisper_free(context);
}

int32_t itb_whisper_run(whisper_context *context, const float *samples, int32_t count,
                        const char *language, ITBWhisperCallbacks callbacks) {
    if (!context || !samples || count <= 0 || !language || !*language) return -1;
    try {
        // Some language IDs known to the library don't exist in older models.
        // In particular, Small's token at the position for yue means translate.
        const int id = whisper_lang_id(language);
        if (id < 0 || !whisper_is_multilingual(context) ||
            whisper_token_lang(context, id) >= whisper_token_translate(context)) return -1;

        auto options = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
        options.n_threads = std::max(1, options.n_threads);
        options.language = language;
        options.translate = false;
        options.no_context = true;
        options.print_progress = options.print_realtime = options.print_timestamps = false;
        options.suppress_nst = true;
        options.temperature_inc = 0; // Avoid repeated higher-temperature guesses on noise.
        options.abort_callback = callbacks.cancelled;
        options.abort_callback_user_data = callbacks.userData;
        if (callbacks.progress) {
            options.progress_callback = [](whisper_context *, whisper_state *, int pct, void *opaque) {
                const auto &sink = *static_cast<const ITBWhisperCallbacks *>(opaque);
                sink.progress(sink.userData, pct);
            };
            options.progress_callback_user_data = &callbacks;
        }
        if (callbacks.cancelled && callbacks.cancelled(callbacks.userData)) return -1;
        // Preserve the library's numeric failure stage without logging any
        // file paths, model content, user audio or recognized text.
        const int result = whisper_full(context, options, samples, count);
        if (result != 0) return result < 0 ? result : -1;
        return whisper_full_n_segments(context);
    } catch (...) {
        return -1;
    }
}

const char *itb_whisper_segment(whisper_context *context, int32_t index,
                                double *startSeconds, double *endSeconds) {
    if (!context || !startSeconds || !endSeconds ||
        index < 0 || index >= whisper_full_n_segments(context)) return nullptr;
    *startSeconds = whisper_full_get_segment_t0(context, index) / 100.0;
    *endSeconds = whisper_full_get_segment_t1(context, index) / 100.0;
    return whisper_full_get_segment_text(context, index);
}
