#ifndef TRACKPAD_CONTROLS_HARDWARE_H
#define TRACKPAD_CONTROLS_HARDWARE_H
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    uint64_t sequence;
    double seconds;
    int32_t contacts;
    int32_t finger;
    float x, y;
} TCFrame;

// Start/stop must be called on the app main thread.
bool TCStartTrackpad(void);
void TCStopTrackpad(void);
TCFrame TCLatestFrame(void);
double TCMonotonicNow(void);

bool TCReadVolume(uint32_t *device, float *level);
bool TCWriteVolume(uint32_t device, float level);
bool TCReadBrightness(uint32_t *display, float *level);
bool TCWriteBrightness(uint32_t display, float level);
#endif
