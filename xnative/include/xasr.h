#ifndef XASR_NATIVE_H
#define XASR_NATIVE_H
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct xa_engine xa_engine;
// A single engine may process one utterance at a time. Pass a nonzero
// resident flag to retain read-only model mappings across utterances.
xa_engine *xa_open(const char *model, int resident);
// Includes spoken variants, after personal and built-in phrases.
#define XA_MAX_PHRASES 288
// Accepts Vocabulary::compile_native[_ranked] slash-delimited tokens.
// A leading ! on an encoded phrase marks a personal dictionary entry.
// Empty string restores greedy decoding. Wide uses 8 paths instead of 4.
// Returns 1 on success. A failure leaves the previous settings unchanged.
int xa_set_hotwords(xa_engine *, const char *encoded, int wide);
// Normalized mono f32 at 16 kHz, up to 15 s per call. Caller owns PCM.
// Result remains valid until the next call or close. NULL indicates an error.
const char *xa_decode(xa_engine *, const float *pcm, size_t samples);
void xa_close(xa_engine *);
const char *xa_error(void);
#ifdef __cplusplus
}
#endif
#endif
