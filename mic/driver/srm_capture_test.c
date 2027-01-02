// Report signal levels from the virtual input without saving audio.
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CoreFoundation.h>
#include <math.h>
#include <stdint.h>
#include <stdatomic.h>
#include <notify.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern int srm_request_microphone_access(void);

typedef struct {
    double sumSquares;
    float peak;
    uint64_t sampleCount;
    uint64_t audibleSamples;
    uint64_t nullInputs;
    _Atomic uint64_t observed;
} CaptureStats;

static OSStatus capture_callback(AudioObjectID device,
                                 const AudioTimeStamp *now,
                                 const AudioBufferList *input,
                                 const AudioTimeStamp *inputTime,
                                 AudioBufferList *output,
                                 const AudioTimeStamp *outputTime,
                                 void *context)
{
    (void)device;
    (void)now;
    (void)inputTime;
    (void)output;
    (void)outputTime;

    CaptureStats *stats = context;
    if (input == NULL) {
        stats->nullInputs += 1;
        return noErr;
    }

    for (UInt32 bufferIndex = 0; bufferIndex < input->mNumberBuffers; ++bufferIndex)
    {
        const AudioBuffer *buffer = &input->mBuffers[bufferIndex];
        const float *samples = buffer->mData;
        const size_t count = buffer->mDataByteSize / sizeof(float);
        if (samples == NULL) { continue; }

        for (size_t sampleIndex = 0; sampleIndex < count; ++sampleIndex)
        {
            const float value = samples[sampleIndex];
            stats->sumSquares += (double)value * value;
            const float magnitude = fabsf(value);
            if (magnitude > 0.001f) { ++stats->audibleSamples; }
            if (magnitude > stats->peak) { stats->peak = magnitude; }
        }
        stats->sampleCount += count;
    }
    atomic_store_explicit(&stats->observed, stats->audibleSamples, memory_order_relaxed);
    return noErr;
}

static AudioDeviceID remote_microphone(void)
{
    CFStringRef uid = CFSTR("SiriRemoteMic_UID");
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    AudioObjectPropertyAddress property = {
        kAudioHardwarePropertyTranslateUIDToDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    OSStatus status = AudioObjectGetPropertyData(kAudioObjectSystemObject, &property,
        sizeof(uid), &uid, &size, &device);
    if (status != noErr || device == kAudioObjectUnknown) { return kAudioObjectUnknown; }

    AudioStreamBasicDescription format = {0};
    size = sizeof(format);
    property.mSelector = kAudioDevicePropertyStreamFormat;
    property.mScope = kAudioObjectPropertyScopeInput;
    status = AudioObjectGetPropertyData(device, &property, 0, NULL, &size, &format);
    if (status != noErr || format.mFormatID != kAudioFormatLinearPCM ||
        !(format.mFormatFlags & kAudioFormatFlagIsFloat) || format.mSampleRate != 48000 ||
        format.mChannelsPerFrame != 1 || format.mBytesPerFrame != sizeof(float))
    {
        return kAudioObjectUnknown;
    }
    return device;
}

int main(int argc, char **argv)
{
    char *end = NULL;
    const bool waitForVoice = argc == 2 && !strcmp(argv[1], "--wait-for-voice");
    const long seconds = waitForVoice ? 300 : (argc == 2 ? strtol(argv[1], &end, 10) : 15);
    if (argc > 2 || (end && *end) || seconds < 1 || (!waitForVoice && seconds > 60) || geteuid() == 0)
    {
        fprintf(stderr, "Run as your desktop user with a duration from 1 to 60 seconds.\n");
        return 64;
    }
    const AudioDeviceID device = remote_microphone();
    if (device == kAudioObjectUnknown)
    {
        fprintf(stderr, "Siri Remote Mic not available as a 48 kHz mono input.\n");
        return 1;
    }
    if (!srm_request_microphone_access())
    {
        fprintf(stderr, "Microphone permission is off for Siri Remote Mic Capture Test. Allow it in System Settings → Privacy & Security → Microphone, then run this again. macOS Dictation can still receive audio while this test reads silence.\n");
        return 3;
    }
    printf("Opened SiriRemoteMic_UID device=%u with microphone permission.\n", device);

    CaptureStats stats = {0};
    AudioDeviceIOProcID callback = NULL;
    OSStatus status = AudioDeviceCreateIOProcID(device, capture_callback, &stats, &callback);
    if (status != noErr)
    {
        fprintf(stderr, "srm_capture_test: AudioDeviceCreateIOProcID failed: %d\n", status);
        return 1;
    }

    status = AudioDeviceStart(device, callback);
    if (status != noErr)
    {
        fprintf(stderr, "srm_capture_test: AudioDeviceStart failed: %d\n", status);
        AudioDeviceDestroyIOProcID(device, callback);
        return 1;
    }

    printf("Siri Remote Mic open for %ld s. Hold Siri, speak, then release.\n", seconds);
    fflush(stdout);
    int token = -1;
    notify_register_check("io.github.josssphzhou.RemoteFlow.Mic.metrics", &token);
    uint64_t latest = 0, previous = 0;
    int quiet = 0;
    double windowSquares = 0;
    float windowPeak = 0;
    uint64_t windowSamples = 0;
    for (int tick = 0; tick < seconds * 4; ++tick) {
        usleep(250000);
        if (token >= 0) notify_get_state(token, &latest);
        const uint64_t count = atomic_load_explicit(&stats.observed, memory_order_relaxed);
        quiet = count == previous && count >= 2400 ? quiet + 1 : 0;
        if (waitForVoice && quiet >= 4) break;
        previous = count;
        if ((tick + 1) % 4 == 0) {
            const uint64_t total = stats.sampleCount;
            const double added = stats.sumSquares - windowSquares;
            const uint64_t samples = total - windowSamples;
            const double rms = samples == 0 ? 0 : sqrt(added / (double)samples);
            printf("t=%ds rms=%.6f peak=%.6f samples=%llu\n", (tick + 1) / 4, rms,
                   stats.peak > windowPeak ? stats.peak : windowPeak,
                   (unsigned long long)samples);
            fflush(stdout);
            windowSquares = stats.sumSquares;
            windowPeak = stats.peak;
            windowSamples = total;
        }
    }
    if (token >= 0) notify_cancel(token);
    printf("lines=%u matched=%u voice=%u decoded=%u\n", (unsigned)(latest >> 48),
           (unsigned)((latest >> 32) & 65535), (unsigned)((latest >> 16) & 65535), (unsigned)(latest & 65535));
    AudioDeviceStop(device, callback);
    AudioDeviceDestroyIOProcID(device, callback);

    const double rms = stats.sampleCount == 0 ? 0.0 : sqrt(stats.sumSquares / stats.sampleCount);
    printf("samples=%llu rms=%.6f peak=%.6f audible_samples=%llu null_inputs=%llu\n",
           (unsigned long long)stats.sampleCount, rms, stats.peak,
           (unsigned long long)stats.audibleSamples,
           (unsigned long long)stats.nullInputs);
    // Require sustained signal rather than a click when the device opens.
    if (!isfinite(rms) || rms < 0.0001 || stats.peak < 0.002f || stats.audibleSamples < 2400)
    {
        fprintf(stderr, "FAIL: no sustained audio. Check microphone permission and the capture service.\n");
        return 2;
    }
    puts("PASS: Siri Remote Mic delivered non-silent audio through CoreAudio.");
    return 0;
}
