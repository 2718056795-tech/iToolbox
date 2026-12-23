#ifndef ITB_WHISPER_H
#define ITB_WHISPER_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

struct whisper_context;

typedef struct {
    void *userData;
    bool (*cancelled)(void *);
    void (*progress)(void *, int32_t percent);
} ITBWhisperCallbacks;

struct whisper_context *itb_whisper_create(const char *modelPath);
void itb_whisper_free(struct whisper_context *context);

// Synchronous, single caller per context. Samples are mono Float32 at 16 kHz.
// Returns a segment count or a negative error. Callbacks are never retained.
int32_t itb_whisper_run(struct whisper_context *context, const float *samples, int32_t count,
                        const char *language, ITBWhisperCallbacks callbacks);

// Timestamps are relative to this clip. The UTF-8 string belongs to the
// context and remains valid only until the next run or free.
const char *itb_whisper_segment(struct whisper_context *context, int32_t index,
                                double *startSeconds, double *endSeconds);

#ifdef __cplusplus
}
#endif
#endif
