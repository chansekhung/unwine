// Unwine's game helper: a small library that Unwine loads into a game's Wine processes. It repairs
// three things between Wine 11's Mac parts and macOS:
//
// 1. The game takes the keyboard and the pointer when its window opens. Wine asks macOS with
//    -[NSApplication activate], and macOS 14 and later say yes only if the app in front gives way.
//    Steam does not, so the game waited behind Steam until a click, with two pointers on screen.
// 2. One pointer. Wine hides the Mac's pointer with an empty picture. When a notification closes (the
//    "Game Mode" one comes at every start), macOS puts its arrow back. Wine does not look, so the arrow
//    stayed next to the game's own pointer. The same happened to a game's own pointer picture.
// 3. Sound and microphone follow the Mac. Wine ties each sound stream to the device that was the Mac's
//    choice when the game opened it. Earphones plugged in later stayed silent until a restart.
//
// It names no framework, so it costs a Wine process without windows or sound nothing: it waits until
// Wine loads winemac.so or winecoreaudio.so, and changes calls of those two files only.
// Built for x86_64 (Wine) and arm64 (Apple silicon tools in the same start, which it leaves alone).

#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }

/// A short note in the game's log (Wine's stderr goes there).
static void note(const char *format, ...) {
    char line[300];
    va_list args;
    va_start(args, format);
    vsnprintf(line, sizeof line, format, args);
    va_end(args);
    fprintf(stderr, "Unwine: %s\n", line);
#ifdef GAME_HELPER_DEBUG
    const char *path = getenv("UNWINE_HELPER_LOG");
    FILE *file = path ? fopen(path, "a") : NULL;
    if (file) { fprintf(file, "%.3f %d %s: %s\n", now(), getpid(), getprogname(), line); fclose(file); }
#endif
}

#ifdef GAME_HELPER_DEBUG
#define DEBUG_NOTE(...) note(__VA_ARGS__)
#else
#define DEBUG_NOTE(...) ((void)0)
#endif

#pragma mark - The pointer and the front

#define SEND(type, ...) ((type (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)
typedef struct { double x, y; } Pair;

static id *app;                             // AppKit's NSApp
static int (*pointerSeed)(void);            // changes each time any program changes the pointer on screen
static int goodSeed = -1;
static double lastRepair;
static int repairs;
static bool isActive, wasActive;
static dispatch_source_t pointerTimer;
static IMP oldMove, oldActive, oldResign, oldActivate;

static id cls(const char *name) { return (id)objc_getClass(name); }
static id get(id object, const char *name) { return object ? SEND(id)(object, sel_registerName(name)) : nil; }

static Pair imageSize(id cursor) {
    id image = get(cursor, "image");
    return image ? SEND(Pair)(image, sel_registerName("size")) : (Pair){0, 0};
}

/// Wine's hidden pointer is a real pointer with an empty picture of one point.
static bool isBlank(Pair size) { return size.x * size.y <= 4; }
static bool near(Pair a, Pair b) { return a.x - b.x < 0.6 && b.x - a.x < 0.6 && a.y - b.y < 0.6 && b.y - a.y < 0.6; }

/// True when the pointer is over one of the game's windows, as macOS sees it.
static bool isOverGame(void) {
    Pair at = SEND(Pair)(cls("NSEvent"), sel_registerName("mouseLocation"));
    long number = SEND(long, Pair, long)(cls("NSWindow"), sel_registerName("windowNumberAtPoint:belowWindowWithWindowNumber:"), at, 0);
    return SEND(id, long)(*app, sel_registerName("windowWithWindowNumber:"), number) != nil;
}

/// Puts the game's pointer back when macOS changed the one on screen. Runs with each mouse move
/// (`moved`), and about once a second for a game played with a controller. Nearly always it reads one
/// number and is done.
static void checkPointer(id controller, bool moved) {
    if (!isActive || !pointerSeed || !controller) return;
    int seed = pointerSeed();
    if (seed == goodSeed) return;
    static Ivar target, hides;
    if (!target) {
        target = class_getInstanceVariable(object_getClass(controller), "lastTargetWindow");
        hides = class_getInstanceVariable(object_getClass(controller), "clientWantsCursorHidden");
    }
    if (!target || !hides) return;
    if (!object_getIvar(controller, target)) {
        // Wine changes the pointer only after a first mouse move over the game. A game that opened under
        // a mouse that lies still kept the Mac's pointer until then.
        if (!moved && *(bool *)((char *)controller + ivar_getOffset(hides)) && isOverGame())
            SEND(void, BOOL)(controller, sel_registerName("updateCursor:"), YES);
        return;
    }

    id cursors = cls("NSCursor"), mine = get(cursors, "currentCursor"), shown = get(cursors, "currentSystemCursor");
    if (!mine || !shown) return;
    Pair want = imageSize(mine), have = imageSize(shown), arrow = imageSize(get(cursors, "arrowCursor"));
    // Steam's overlay sets its own pointer through AppKit, so `mine` is that pointer while it is open.
    bool wrong = isBlank(want) ? !isBlank(have) : (near(have, arrow) && !near(want, arrow));
    if (!wrong) { goodSeed = seed; repairs = 0; return; }
    if (repairs >= 3 && now() - lastRepair < 5) return;             // something else insists: do not fight
    lastRepair = now();
    if (repairs++ == 0) note("macOS put its pointer back, so the game's pointer is set again");
    SEND(void)(mine, sel_registerName("set"));
}

static id sharedController(void) { return get(cls("WineApplicationController"), "sharedController"); }

static void setPointerTimer(bool on) {
    if (!pointerTimer) {
        pointerTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(pointerTimer, ^{ checkPointer(sharedController(), false); });
        dispatch_source_set_timer(pointerTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
        dispatch_resume(pointerTimer);
    }
    dispatch_source_set_timer(pointerTimer, on ? dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC) : DISPATCH_TIME_FOREVER,
                              on ? NSEC_PER_SEC : DISPATCH_TIME_FOREVER, NSEC_PER_SEC / 2);
}

/// The program a game was started from: Steam, Unwine, Finder, the Dock, or the game's own launcher.
/// When another app is in front, the player went there while the game loaded, and stays there.
static bool frontIsLauncher(void) {
    id front = get(get(cls("NSWorkspace"), "sharedWorkspace"), "frontmostApplication");
    if (!front) return true;
    id name = get(front, "bundleIdentifier"), url = get(front, "executableURL");
    const char *bundle = name ? SEND(const char *)(name, sel_registerName("UTF8String")) : "";
    const char *path = url ? SEND(const char *)(url, sel_registerName("fileSystemRepresentation")) : "";
    static const char *const starters[] = {"com.valvesoftware.steam", "app.unwine.", "com.apple.finder", "com.apple.dock"};
    for (unsigned i = 0; i < sizeof starters / sizeof *starters; i++)
        if (bundle && !strncmp(bundle, starters[i], strlen(starters[i]))) return true;
    return path && (strstr(path, "/notproton/launchers/") || strstr(path, "/lib/wine/"));
}

/// Brings the game to the front once, at its start. After that the player decides.
static void takeFront(int tries) {
    if (wasActive || !*app || SEND(BOOL)(*app, sel_registerName("isActive"))) return;
    DEBUG_NOTE("take the front, %d tries left, a launcher is in front: %d", tries, frontIsLauncher());
    if (!frontIsLauncher()) return;
    SEND(void, BOOL)(*app, sel_registerName("activateIgnoringOtherApps:"), YES);
    if (tries > 0)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ takeFront(tries - 1); });
}

static void newActivate(id self, SEL sel, BOOL ignore) {
    ((void (*)(id, SEL, BOOL))oldActivate)(self, sel, ignore);
    DEBUG_NOTE("Wine asks for the front (%d)", ignore);
    if (ignore) takeFront(4);
}

static void newActive(id self, SEL sel, id event) {
    if (!wasActive) note("the game is in front");
    isActive = wasActive = true;
    goodSeed = -1;
    ((void (*)(id, SEL, id))oldActive)(self, sel, event);
    setPointerTimer(true);
}

static void newResign(id self, SEL sel, id event) {
    isActive = false;
    setPointerTimer(false);
    ((void (*)(id, SEL, id))oldResign)(self, sel, event);
}

static void newMove(id self, SEL sel, id event) {
    ((void (*)(id, SEL, id))oldMove)(self, sel, event);
    checkPointer(self, true);
}

static IMP swap(Class c, const char *name, IMP replacement) {
    Method method = class_getInstanceMethod(c, sel_registerName(name));
    return method ? method_setImplementation(method, replacement) : NULL;
}

/// Runs on the main thread, once Wine's Mac window code is loaded.
static void startWindows(int tries) {
    Class c = objc_getClass("WineApplicationController");
    app = dlsym(RTLD_DEFAULT, "NSApp");
    if (!c || !app || !*app) {
        if (tries > 0)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ startWindows(tries - 1); });
        return;
    }
    const char *needed[] = {"handleMouseMove:", "applicationDidBecomeActive:", "applicationDidResignActive:", "tryToActivateIgnoringOtherApps:", "updateCursor:"};
    for (int i = 0; i < 5; i++) if (!class_getInstanceMethod(c, sel_registerName(needed[i]))) return;   // another Wine: leave it alone
    pointerSeed = dlsym(RTLD_DEFAULT, "CGSCurrentCursorSeed");
    if (!pointerSeed) pointerSeed = dlsym(RTLD_DEFAULT, "SLSCurrentCursorSeed");
    oldActive = swap(c, needed[1], (IMP)newActive);
    oldResign = swap(c, needed[2], (IMP)newResign);
    oldActivate = swap(c, needed[3], (IMP)newActivate);
    oldMove = swap(c, needed[0], (IMP)newMove);
    bool front = SEND(BOOL)(*app, sel_registerName("isActive")), shown = !SEND(long)(*app, sel_registerName("activationPolicy"));
    DEBUG_NOTE("ready: in front %d, has shown a window %d", front, shown);
    if (front) { isActive = wasActive = true; setPointerTimer(true); }
    else if (shown) takeFront(4);           // Wine asked before this code was in place (it makes an app "regular" first)
}

#pragma mark - Sound

/// One of Wine's sound streams. Wine makes a CoreAudio unit for each.
typedef struct Unit {
    AudioUnit unit;
    bool input, follows, ready, runs;
    AudioDeviceID device;
    AURenderCallbackStruct wine;            // Wine's own microphone callback
    AudioStreamBasicDescription format;     // what Wine reads from the microphone
    AudioConverterRef converter;            // when the new microphone runs at another rate
    char *raw, *converted;                  // `raw`: from the microphone; `converted`: for Wine
    UInt32 rawFrames, rawLeft, convertedFrames;
    struct Unit *next;
} Unit;

enum { sliceFrames = 4096, convertedRoom = sliceFrames * 8 };

static Unit *units;
static pthread_mutex_t soundLock = PTHREAD_MUTEX_INITIALIZER;
static dispatch_queue_t soundQueue;
static pthread_key_t feeding;               // the unit whose converted sound Wine reads now
/// Devices that streams left. Wine still asks them for their delay, and a device that is gone answers
/// with an error, so the new device answers. Read without a lock: Wine asks with its own lock held.
static _Atomic(AudioDeviceID) leftDevice[16], newDevice[16];

static struct {
    OSStatus (*set)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, const void *, UInt32);
    OSStatus (*get)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, void *, UInt32 *);
    OSStatus (*initialize)(AudioUnit);
    OSStatus (*uninitialize)(AudioUnit);
    OSStatus (*start)(AudioUnit);
    OSStatus (*stop)(AudioUnit);
    OSStatus (*dispose)(AudioComponentInstance);
    OSStatus (*render)(AudioUnit, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32, UInt32, AudioBufferList *);
    OSStatus (*read)(AudioObjectID, const AudioObjectPropertyAddress *, UInt32, const void *, UInt32 *, void *);
    OSStatus (*size)(AudioObjectID, const AudioObjectPropertyAddress *, UInt32, const void *, UInt32 *);
    OSStatus (*listen)(AudioObjectID, const AudioObjectPropertyAddress *, dispatch_queue_t, AudioObjectPropertyListenerBlock);
    OSStatus (*newConverter)(const AudioStreamBasicDescription *, const AudioStreamBasicDescription *, AudioConverterRef *);
    OSStatus (*convert)(AudioConverterRef, AudioConverterComplexInputDataProc, void *, UInt32 *, AudioBufferList *, AudioStreamPacketDescription *);
    OSStatus (*disposeConverter)(AudioConverterRef);
} ca;

#ifdef GAME_HELPER_TEST
#include "GameHelperTest.h"
#endif

static AudioDeviceID defaultDevice(bool input) {
#ifdef GAME_HELPER_TEST
    if (testDefault[input]) return testDefault[input];
#endif
    AudioObjectPropertyAddress address = {input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
                                          kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof device;
    return ca.read(kAudioObjectSystemObject, &address, 0, NULL, &size, &device) == noErr ? device : kAudioObjectUnknown;
}

static bool isAlive(AudioDeviceID device) {
    AudioObjectPropertyAddress address = {kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    UInt32 alive = 0, size = sizeof alive;
    return ca.read(device, &address, 0, NULL, &size, &alive) == noErr && alive;
}

static AudioDeviceID replacement(AudioDeviceID device) {
    for (int hop = 0; hop < 4; hop++) {
        AudioDeviceID next = kAudioObjectUnknown;
        for (int i = 0; i < 16; i++) if (atomic_load(&leftDevice[i]) == device) next = atomic_load(&newDevice[i]);
        if (next == kAudioObjectUnknown || next == device) break;
        device = next;
    }
    return device;
}

static void rememberMove(AudioDeviceID from, AudioDeviceID to) {
    int slot = -1;
    for (int i = 0; i < 16; i++) {
        AudioDeviceID left = atomic_load(&leftDevice[i]);
        if (left == from) { slot = i; break; }
        if (left == to) atomic_store(&newDevice[i], to);            // back on this device: it answers itself
        if (left == kAudioObjectUnknown && slot < 0) slot = i;
    }
    if (slot < 0) slot = from % 16;
    atomic_store(&newDevice[slot], to);
    atomic_store(&leftDevice[slot], from);
}

static OSStatus feedConverter(AudioConverterRef converter, UInt32 *frames, AudioBufferList *data, AudioStreamPacketDescription **packets, void *user) {
    Unit *u = user;
    data->mBuffers[0].mNumberChannels = u->format.mChannelsPerFrame;
    if (!u->rawLeft) { *frames = 0; data->mBuffers[0].mDataByteSize = 0; return 'more'; }
    UInt32 give = *frames < u->rawLeft ? *frames : u->rawLeft;
    data->mBuffers[0].mData = u->raw + (u->rawFrames - u->rawLeft) * u->format.mBytesPerFrame;
    data->mBuffers[0].mDataByteSize = give * u->format.mBytesPerFrame;
    u->rawLeft -= give;
    *frames = give;
    return noErr;
}

/// The microphone callback, before Wine's. It passes through, or changes the rate to the one Wine expects.
static OSStatus microphone(void *user, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *data) {
    Unit *u = user;
    if (!u->converter) return u->wine.inputProc(u->wine.inputProcRefCon, flags, time, bus, frames, data);
    if (frames > sliceFrames) return noErr;
    AudioBufferList list = {1, {{u->format.mChannelsPerFrame, frames * u->format.mBytesPerFrame, u->raw}}};
    OSStatus status = ca.render(u->unit, flags, time, bus, frames, &list);
    if (status != noErr) return status;
    u->rawFrames = u->rawLeft = frames;
    AudioBufferList out = {1, {{u->format.mChannelsPerFrame, convertedRoom * u->format.mBytesPerFrame, u->converted}}};
    UInt32 made = convertedRoom;
    status = ca.convert(u->converter, feedConverter, u, &made, &out, NULL);
    if ((status != noErr && status != 'more') || !made) return noErr;
    u->convertedFrames = made;
    pthread_setspecific(feeding, u);
    status = u->wine.inputProc(u->wine.inputProcRefCon, flags, time, bus, made, data);
    pthread_setspecific(feeding, NULL);
    return status;
}

static OSStatus newRender(AudioUnit unit, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *data) {
    Unit *u = pthread_getspecific(feeding);
    if (!u || u->unit != unit) return ca.render(unit, flags, time, bus, frames, data);
    UInt32 bytes = (frames < u->convertedFrames ? frames : u->convertedFrames) * u->format.mBytesPerFrame;
    memcpy(data->mBuffers[0].mData, u->converted, bytes);
    data->mBuffers[0].mDataByteSize = bytes;
    return noErr;
}

static void dropConverter(Unit *u) {
    if (u->converter) ca.disposeConverter(u->converter);
    free(u->raw);
    free(u->converted);
    u->converter = NULL;
    u->raw = u->converted = NULL;
}

/// Sets what the stopped unit reads from its microphone: Wine's format at the microphone's own rate,
/// since a unit for input cannot change the rate itself.
static OSStatus setMicrophoneFormat(Unit *u) {
    AudioStreamBasicDescription device, read = u->format;
    UInt32 size = sizeof device;
    OSStatus status = ca.get(u->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &device, &size);
    if (status != noErr) return status;
    dropConverter(u);
    if (device.mSampleRate > 0) read.mSampleRate = device.mSampleRate;
    status = ca.set(u->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &read, sizeof read);
    if (status != noErr || read.mSampleRate == u->format.mSampleRate) return status;
    u->raw = malloc((size_t)sliceFrames * u->format.mBytesPerFrame);
    u->converted = malloc((size_t)convertedRoom * u->format.mBytesPerFrame);
    if (!u->raw || !u->converted) return kAudioUnitErr_FailedInitialization;
    return ca.newConverter(&read, &u->format, &u->converter);
}

static void soundChanged(int tries);

/// A microphone can change its rate while it runs (Bluetooth earphones do).
static void listenToRate(AudioDeviceID device) {
    static AudioDeviceID heard[32];
    static int count;
    for (int i = 0; i < count; i++) if (heard[i] == device) return;
    if (count == 32) return;
    heard[count++] = device;
    AudioObjectPropertyAddress address = {kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    ca.listen(device, &address, soundQueue, ^(UInt32 n, const AudioObjectPropertyAddress *a) { soundChanged(0); });
}

/// Moves a stream to `device`. The game hears a gap of a few hundredths of a second.
static bool move(Unit *u, AudioDeviceID device) {
    AudioDeviceID old = u->device;
    UInt32 slice = sliceFrames;
    if (u->runs) ca.stop(u->unit);
    if (u->ready) ca.uninitialize(u->unit);
    OSStatus status = ca.set(u->unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, sizeof device);
    if (status == noErr) u->device = device;
    ca.set(u->unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &slice, sizeof slice);
    if (status == noErr && u->input && u->format.mSampleRate) status = setMicrophoneFormat(u);
    if (status == noErr && u->ready) status = ca.initialize(u->unit);
    if (status == noErr && u->runs) status = ca.start(u->unit);
    if (status == noErr) {
        if (old != device) rememberMove(old, device);
        if (u->input) listenToRate(device);
    } else {
        u->device = kAudioObjectUnknown;    // the next try starts from here
    }
    return status == noErr;
}

/// Compares every stream with the Mac's choice, and moves the ones that differ.
static void followDevices(int tries) {
    bool again = false;
    int moved[2] = {0, 0};
    pthread_mutex_lock(&soundLock);
    for (Unit *u = units; u; u = u->next) {
        AudioDeviceID wanted = defaultDevice(u->input);
        if (!u->device && !u->follows) continue;
        if (wanted == kAudioObjectUnknown) continue;                // no device at all: keep the stream as it is
        bool lost = !u->device || !isAlive(u->device), rate = false;
        if (!lost && u->input && u->ready) {
            AudioStreamBasicDescription device, read;
            UInt32 size = sizeof device, readSize = sizeof read;
            rate = ca.get(u->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &device, &size) == noErr
                && ca.get(u->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &read, &readSize) == noErr
                && device.mSampleRate > 0 && device.mSampleRate != read.mSampleRate;
        }
        AudioDeviceID target = u->follows || lost ? wanted : u->device;
        if (target == u->device && !rate) continue;
        if (lost) u->follows = true;
        if (move(u, target)) moved[u->input]++; else again = true;
    }
    pthread_mutex_unlock(&soundLock);
    if (moved[0]) note("sound moved to the Mac's current speakers or earphones");
    if (moved[1]) note("the game listens to the Mac's current microphone");
    if (again && tries > 0) soundChanged(tries - 1);
}

/// macOS reports several changes for one plug. They are handled together, a moment later.
static void soundChanged(int tries) {
    static bool waiting;                    // soundQueue only
    if (waiting) return;
    waiting = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), soundQueue, ^{ waiting = false; followDevices(tries ?: 3); });
}

static void listenToDevices(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        AudioObjectPropertySelector changes[] = {kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices};
        for (int i = 0; i < 3; i++) {
            AudioObjectPropertyAddress address = {changes[i], kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
            ca.listen(kAudioObjectSystemObject, &address, soundQueue, ^(UInt32 n, const AudioObjectPropertyAddress *a) { soundChanged(3); });
        }
#ifdef GAME_HELPER_TEST
        testStart();
#endif
    });
}

/// The record of a unit. `soundLock` is held.
static Unit *record(AudioUnit unit, bool make) {
    for (Unit *u = units; u; u = u->next) if (u->unit == unit) return u;
    Unit *u = make ? calloc(1, sizeof *u) : NULL;
    if (u) { u->unit = unit; u->next = units; units = u; }
    return u;
}

static OSStatus newSet(AudioUnit unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element, const void *data, UInt32 size) {
    AURenderCallbackStruct ours;
    pthread_mutex_lock(&soundLock);
    Unit *u = record(unit, property == kAudioOutputUnitProperty_EnableIO || property == kAudioOutputUnitProperty_CurrentDevice);
    if (u && property == kAudioOutputUnitProperty_SetInputCallback && size == sizeof ours) {
        u->wine = *(const AURenderCallbackStruct *)data;
        ours = (AURenderCallbackStruct){microphone, u};
        data = &ours;
    }
    OSStatus status = ca.set(unit, property, scope, element, data, size);
    if (u && status == noErr) {
        if (property == kAudioOutputUnitProperty_EnableIO && scope == kAudioUnitScope_Input && element == 1) u->input = *(const UInt32 *)data;
        if (property == kAudioUnitProperty_StreamFormat && scope == kAudioUnitScope_Output && element == 1) u->format = *(const AudioStreamBasicDescription *)data;
        if (property == kAudioOutputUnitProperty_CurrentDevice) {
            u->device = *(const AudioDeviceID *)data;
            u->follows = u->device == defaultDevice(u->input);
            if (u->input) dispatch_async(soundQueue, ^{ listenToRate(defaultDevice(true)); });
        }
    }
    pthread_mutex_unlock(&soundLock);
    if (property == kAudioOutputUnitProperty_CurrentDevice) listenToDevices();
    return status;
}

static OSStatus newInitialize(AudioUnit unit) {
    pthread_mutex_lock(&soundLock);
    OSStatus status = ca.initialize(unit);
    Unit *u = record(unit, false);
    if (u) u->ready = status == noErr;
    pthread_mutex_unlock(&soundLock);
    return status;
}

static OSStatus newStart(AudioUnit unit) {
    pthread_mutex_lock(&soundLock);
    OSStatus status = ca.start(unit);
    Unit *u = record(unit, false);
    if (u) u->runs = status == noErr;
    pthread_mutex_unlock(&soundLock);
    return status;
}

static OSStatus newStop(AudioUnit unit) {
    pthread_mutex_lock(&soundLock);
    Unit *u = record(unit, false);
    if (u) u->runs = false;
    OSStatus status = ca.stop(unit);
    pthread_mutex_unlock(&soundLock);
    return status;
}

static OSStatus newDispose(AudioComponentInstance unit) {
    pthread_mutex_lock(&soundLock);
    Unit *gone = NULL;
    for (Unit **link = &units; *link; link = &(*link)->next)
        if ((*link)->unit == unit) { gone = *link; *link = gone->next; break; }
    OSStatus status = ca.dispose(unit);     // no callback runs after this
    pthread_mutex_unlock(&soundLock);
    if (gone) { dropConverter(gone); free(gone); }
    return status;
}

static OSStatus newRead(AudioObjectID object, const AudioObjectPropertyAddress *address, UInt32 q, const void *qualifier, UInt32 *size, void *data) {
    UInt32 room = *size;
    OSStatus status = ca.read(object, address, q, qualifier, size, data);
    AudioDeviceID other = status == noErr ? object : replacement(object);
    if (other == object) return status;
    *size = room;
    return ca.read(other, address, q, qualifier, size, data);
}

static OSStatus newSize(AudioObjectID object, const AudioObjectPropertyAddress *address, UInt32 q, const void *qualifier, UInt32 *size) {
    OSStatus status = ca.size(object, address, q, qualifier, size);
    AudioDeviceID other = status == noErr ? object : replacement(object);
    return other == object ? status : ca.size(other, address, q, qualifier, size);
}

#pragma mark - Loading

typedef struct { const char *name; void *replacement; } Change;

/// Points the calls that one loaded file makes to `changes`. Other files keep theirs.
static void redirect(const struct mach_header_64 *header, intptr_t slide, const Change *changes, int count) {
    const struct segment_command_64 *linkedit = NULL;
    const struct symtab_command *symbols = NULL;
    const struct dysymtab_command *dynamic = NULL;
    const struct load_command *command = (const void *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++, command = (const void *)((const char *)command + command->cmdsize)) {
        if (command->cmd == LC_SEGMENT_64 && !strcmp(((const struct segment_command_64 *)command)->segname, SEG_LINKEDIT)) linkedit = (const void *)command;
        if (command->cmd == LC_SYMTAB) symbols = (const void *)command;
        if (command->cmd == LC_DYSYMTAB) dynamic = (const void *)command;
    }
    if (!linkedit || !symbols || !dynamic) return;
    const char *base = (const char *)(linkedit->vmaddr + slide - linkedit->fileoff);
    const struct nlist_64 *table = (const void *)(base + symbols->symoff);
    const char *names = base + symbols->stroff;
    const uint32_t *indirect = (const void *)(base + dynamic->indirectsymoff);

    command = (const void *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++, command = (const void *)((const char *)command + command->cmdsize)) {
        if (command->cmd != LC_SEGMENT_64) continue;
        const struct segment_command_64 *segment = (const void *)command;
        const struct section_64 *section = (const void *)(segment + 1);
        bool open = false;
        void *start = (void *)(segment->vmaddr + slide);
        for (uint32_t s = 0; s < segment->nsects; s++, section++) {
            uint32_t kind = section->flags & SECTION_TYPE;
            if (kind != S_NON_LAZY_SYMBOL_POINTERS && kind != S_LAZY_SYMBOL_POINTERS) continue;
            void **slots = (void **)(section->addr + slide);
            for (uint64_t n = 0; n < section->size / sizeof(void *); n++) {
                uint32_t index = indirect[section->reserved1 + n];
                if (index & (INDIRECT_SYMBOL_ABS | INDIRECT_SYMBOL_LOCAL) || index >= symbols->nsyms) continue;
                const char *name = names + table[index].n_un.n_strx;
                for (int c = 0; c < count; c++) {
                    if (name[0] != '_' || strcmp(name + 1, changes[c].name)) continue;
                    if (!open && mprotect(start, segment->vmsize, PROT_READ | PROT_WRITE)) return;
                    open = true;
                    slots[n] = changes[c].replacement;
                }
            }
        }
        if (open && (segment->flags & SG_READ_ONLY)) mprotect(start, segment->vmsize, PROT_READ);
    }
}

static void startSound(const struct mach_header_64 *header, intptr_t slide) {
    struct { void *slot; const char *name; } calls[] = {
        {&ca.set, "AudioUnitSetProperty"}, {&ca.get, "AudioUnitGetProperty"}, {&ca.initialize, "AudioUnitInitialize"},
        {&ca.uninitialize, "AudioUnitUninitialize"}, {&ca.start, "AudioOutputUnitStart"}, {&ca.stop, "AudioOutputUnitStop"},
        {&ca.dispose, "AudioComponentInstanceDispose"}, {&ca.render, "AudioUnitRender"}, {&ca.read, "AudioObjectGetPropertyData"},
        {&ca.size, "AudioObjectGetPropertyDataSize"}, {&ca.listen, "AudioObjectAddPropertyListenerBlock"},
        {&ca.newConverter, "AudioConverterNew"}, {&ca.convert, "AudioConverterFillComplexBuffer"}, {&ca.disposeConverter, "AudioConverterDispose"},
    };
    for (unsigned i = 0; i < sizeof calls / sizeof *calls; i++)
        if (!(*(void **)calls[i].slot = dlsym(RTLD_DEFAULT, calls[i].name))) return;
    if (pthread_key_create(&feeding, NULL)) return;
    soundQueue = dispatch_queue_create("app.unwine.sound", DISPATCH_QUEUE_SERIAL);
    const Change changes[] = {
        {"AudioUnitSetProperty", newSet}, {"AudioUnitInitialize", newInitialize}, {"AudioOutputUnitStart", newStart},
        {"AudioOutputUnitStop", newStop}, {"AudioComponentInstanceDispose", newDispose}, {"AudioUnitRender", newRender},
        {"AudioObjectGetPropertyData", newRead}, {"AudioObjectGetPropertyDataSize", newSize},
#ifdef GAME_HELPER_TEST
        {"AudioUnitGetProperty", testGet},
#endif
    };
    redirect(header, slide, changes, sizeof changes / sizeof *changes);
}

__attribute__((unused)) static void loaded(const struct mach_header *header, intptr_t slide) {
    Dl_info info;
    if (header->filetype == MH_EXECUTE || !dladdr(header, &info) || !info.dli_fname) return;
    const char *slash = strrchr(info.dli_fname, '/'), *name = slash ? slash + 1 : info.dli_fname;
    static bool sound, windows;
    if (!sound && !strcmp(name, "winecoreaudio.so")) {
        sound = true;
        startSound((const struct mach_header_64 *)header, slide);
    } else if (!windows && !strcmp(name, "winemac.so")) {
        windows = true;
        dispatch_async(dispatch_get_main_queue(), ^{ startWindows(50); });
    }
}

__attribute__((constructor)) static void start(void) {
#if defined(__x86_64__) || defined(GAME_HELPER_TEST)
    _dyld_register_func_for_add_image(loaded);
#endif
}
