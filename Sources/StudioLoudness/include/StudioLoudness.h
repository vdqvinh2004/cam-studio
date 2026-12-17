#ifndef STUDIO_LOUDNESS_H
#define STUDIO_LOUDNESS_H

#include <stddef.h>

int studio_loudness_stub(void);
int studio_loudness_stereo_48k(const float *samples, size_t frames, double *lufs, double *true_peak);

#endif
