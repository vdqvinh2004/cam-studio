#include "StudioLoudness.h"
#include "ebur128.h"

int studio_loudness_stub(void) {
    // Kept for the shared infrastructure smoke test until its owner replaces it.
    return 0;
}

int studio_loudness_stereo_48k(const float *samples, size_t frames, double *lufs, double *true_peak) {
    ebur128_state *state = ebur128_init(2, 48000, EBUR128_MODE_I | EBUR128_MODE_TRUE_PEAK);
    if (!state) return -1;
    double left, right;
    int failed = ebur128_add_frames_float(state, samples, frames) ||
                 ebur128_loudness_global(state, lufs) ||
                 ebur128_true_peak(state, 0, &left) || ebur128_true_peak(state, 1, &right);
    if (!failed) *true_peak = left > right ? left : right;
    ebur128_destroy(&state);
    return failed;
}
