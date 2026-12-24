#include "Hardware.h"
#include <ApplicationServices/ApplicationServices.h>
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <math.h>
#include <os/lock.h>
#include <stddef.h>
#include <time.h>

// Only read the prefix for a single contact. The private array stride is never assumed.
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t pathIndex, state, fingerID, handID;
    float x, y, vx, vy;
} MTContactPrefix;
_Static_assert(offsetof(MTContactPrefix, x) == 32, "Unexpected MT contact prefix layout");

typedef CFTypeRef Device;
typedef int (*FrameCallback)(Device, const MTContactPrefix *, int, double, int);
typedef int (*DeviceLifecycle)(Device, int);
static void *mtLibrary;
static Device device;
static void (*mtUnregister)(Device, FrameCallback);
static void (*mtStop)(Device);
static os_unfair_lock frameLock = OS_UNFAIR_LOCK_INIT;
static bool acceptingFrames;
static TCFrame latest;

double TCMonotonicNow(void) {
    struct timespec t = {0};
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static int didTouch(Device sender, const MTContactPrefix *data, int count, double timestamp, int frame) {
    (void)sender; (void)timestamp; (void)frame;
    TCFrame sample = {.seconds = TCMonotonicNow(), .contacts = count};
    if (count == 1 && data) {
        if (data->state == 3 || data->state == 4) {
            sample.finger = data->fingerID;
            sample.x = data->x;
            sample.y = data->y;
        } else {
            sample.contacts = 0; // Ignore hover and release frames.
        }
    } else if (count < 0 || count > 16 || (count && !data)) {
        sample.contacts = 2; // Unknown payload: abort, never capture.
    }
    os_unfair_lock_lock(&frameLock);
    if (acceptingFrames) {
        sample.sequence = latest.sequence + 1;
        latest = sample;
    }
    os_unfair_lock_unlock(&frameLock);
    return 0;
}

TCFrame TCLatestFrame(void) {
    os_unfair_lock_lock(&frameLock);
    TCFrame snapshot = latest;
    os_unfair_lock_unlock(&frameLock);
    return snapshot;
}

bool TCStartTrackpad(void) {
    if (device) return true;
    if (!mtLibrary) mtLibrary = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY | RTLD_LOCAL);
    if (!mtLibrary) return false;
    CFArrayRef (*createList)(void) = dlsym(mtLibrary, "MTDeviceCreateList");
    bool (*isBuiltIn)(Device) = dlsym(mtLibrary, "MTDeviceIsBuiltIn");
    void (*mtRegister)(Device, FrameCallback) = dlsym(mtLibrary, "MTRegisterContactFrameCallback");
    mtUnregister = dlsym(mtLibrary, "MTUnregisterContactFrameCallback");
    DeviceLifecycle start = dlsym(mtLibrary, "MTDeviceStart");
    mtStop = dlsym(mtLibrary, "MTDeviceStop");
    if (!createList || !isBuiltIn || !mtRegister || !mtUnregister || !start || !mtStop) return false;
    CFArrayRef list = createList();
    if (!list) return false;
    for (CFIndex i = 0, count = CFArrayGetCount(list); i < count; ++i) {
        Device candidate = CFArrayGetValueAtIndex(list, i);
        if (candidate && isBuiltIn(candidate)) {
            device = CFRetain(candidate);
            break;
        }
    }
    CFRelease(list);
    if (!device) return false;
    os_unfair_lock_lock(&frameLock);
    latest = (TCFrame){0};
    acceptingFrames = true;
    os_unfair_lock_unlock(&frameLock);
    mtRegister(device, didTouch);
    if (start(device, 0) != 0) {
        TCStopTrackpad();
        return false;
    }
    return true;
}

void TCStopTrackpad(void) {
    if (!device) return;
    os_unfair_lock_lock(&frameLock);
    acceptingFrames = false;
    latest = (TCFrame){0};
    os_unfair_lock_unlock(&frameLock);
    mtUnregister(device, didTouch);
    mtStop(device);
    CFRelease(device);
    device = NULL;
    // Keep the image mapped for the process lifetime in case a callback was in flight.
}

static AudioDeviceID defaultOutput(void) {
    AudioObjectPropertyAddress prop = {kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    AudioDeviceID id = kAudioObjectUnknown;
    UInt32 size = sizeof(id);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &prop, 0, NULL, &size, &id) != noErr) return kAudioObjectUnknown;
    return id;
}

// The virtual main property combines stereo channels while preserving their balance.
// A digital/HDMI output without a settable master control is intentionally not modified.
static bool volumeProperty(AudioDeviceID id, AudioObjectPropertyAddress *prop) {
    const AudioObjectPropertySelector selectors[] = {
        kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar
    };
    for (size_t i = 0; i < sizeof selectors / sizeof *selectors; ++i) {
        *prop = (AudioObjectPropertyAddress){selectors[i], kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain};
        Boolean settable = false;
        if (AudioObjectHasProperty(id, prop) && AudioObjectIsPropertySettable(id, prop, &settable) == noErr && settable) return true;
    }
    return false;
}

bool TCReadVolume(uint32_t *deviceID, float *level) {
    AudioObjectPropertyAddress prop;
    AudioDeviceID id = defaultOutput();
    UInt32 size = sizeof(*level);
    if (id == kAudioObjectUnknown || !volumeProperty(id, &prop)) return false;
    if (AudioObjectGetPropertyData(id, &prop, 0, NULL, &size, level) != noErr || !isfinite(*level)) return false;
    *deviceID = id;
    return true;
}

bool TCWriteVolume(uint32_t id, float level) {
    AudioObjectPropertyAddress prop;
    if (id != defaultOutput() || !volumeProperty(id, &prop) || !isfinite(level)) return false;
    return AudioObjectSetPropertyData(id, &prop, 0, NULL, sizeof(level), &level) == noErr;
}

static int (*getBrightness)(CGDirectDisplayID, float *);
static int (*setBrightness)(CGDirectDisplayID, float);
static bool loadDisplayServices(void) {
    static bool tried;
    if (!tried) {
        tried = true;
        void *lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY | RTLD_LOCAL);
        if (lib) {
            getBrightness = dlsym(lib, "DisplayServicesGetBrightness");
            setBrightness = dlsym(lib, "DisplayServicesSetBrightness");
        }
    }
    return getBrightness && setBrightness;
}

bool TCReadBrightness(uint32_t *display, float *level) {
    CGDirectDisplayID displays[16];
    uint32_t count = 0;
    if (!loadDisplayServices() || CGGetOnlineDisplayList(16, displays, &count) != kCGErrorSuccess) return false;
    for (uint32_t n = 0; n < count; ++n) {
        if (CGDisplayIsBuiltin(displays[n]) && getBrightness(displays[n], level) == 0 && isfinite(*level)) {
            *display = displays[n];
            return true;
        }
    }
    return false;
}

bool TCWriteBrightness(uint32_t display, float level) {
    return loadDisplayServices() && CGDisplayIsBuiltin(display) && isfinite(level) && setBrightness(display, level) == 0;
}
