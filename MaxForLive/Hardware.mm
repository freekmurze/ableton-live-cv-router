#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <AudioUnit/AudioUnit.h>
#include <sys/file.h>
#import <CoreAudio/HostTime.h>
#import <CoreMIDI/CoreMIDI.h>
#include <atomic>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <memory>
#include <sstream>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <thread>
#include <unistd.h>
#include "Voices.h"

static MIDIClientRef client;
// Internal source token, never passed to CoreMIDI.
static constexpr MIDIEndpointRef bridgeSource = 0x4b43564d;

static NSString *bridgePath() {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/Kenter/cv.sock"];
}

static MIDIEndpointRef findSource(NSString *name, NSMutableArray *names = nil) {
    MIDIEndpointRef found = 0;
    struct stat st;
    bool bridge = !lstat(bridgePath().fileSystemRepresentation, &st) && S_ISSOCK(st.st_mode) && st.st_uid == getuid();
    if (bridge) {
        [names addObject:@"Kenter CV"];
        if ([name isEqualToString:@"Kenter CV"]) found = bridgeSource;
    }
    for (ItemCount i = 0; i < MIDIGetNumberOfSources(); ++i) {
        auto source = MIDIGetSource(i);
        CFStringRef label = nullptr;
        SInt32 offline = 0;
        MIDIObjectGetIntegerProperty(source, kMIDIPropertyOffline, &offline);
        if (offline || MIDIObjectGetStringProperty(source, kMIDIPropertyDisplayName, &label)) continue;
        NSString *display = CFBridgingRelease(label);
        if (bridge && [display isEqualToString:@"Kenter CV"]) continue;
        if ([display rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) continue;
        [names addObject:display];
        if ([display isEqualToString:name]) {
            if (found) return 0;
            found = source;
        }
    }
    return found;
}

static int channelCount(AudioDeviceID id) {
    AudioObjectPropertyAddress p = {kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput, 0};
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(id, &p, 0, nullptr, &size) || !size) return 0;
    auto storage = [NSMutableData dataWithLength:size];
    auto list = static_cast<AudioBufferList *>(storage.mutableBytes);
    if (AudioObjectGetPropertyData(id, &p, 0, nullptr, &size, list)) return 0;
    int count = 0;
    for (unsigned i = 0; i < list->mNumberBuffers; ++i) count += list->mBuffers[i].mNumberChannels;
    return count <= maxChannels ? count : 0;
}

// Resolve by persistent UID, never by menu index, default device, or display name.
static AudioDeviceID audioDevice(NSString *uid, NSMutableArray *devices = nil) {
    AudioObjectPropertyAddress property = {kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, 0};
    AudioDeviceID ids[256], found = 0;
    UInt32 size = sizeof ids;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &property, 0, nullptr, &size, ids)) return 0;
    auto count = size / sizeof(AudioDeviceID);
    for (unsigned i = 0; i < count; ++i) {
        UInt32 transport = 0;
        size = sizeof transport;
        property.mSelector = kAudioDevicePropertyTransportType;
        if (AudioObjectGetPropertyData(ids[i], &property, 0, nullptr, &size, &transport)) continue;
        if (transport == kAudioDeviceTransportTypeBuiltIn || transport == kAudioDeviceTransportTypeBluetooth ||
            transport == kAudioDeviceTransportTypeBluetoothLE || transport == kAudioDeviceTransportTypeAirPlay) continue;
        CFStringRef key = nullptr;
        size = sizeof key;
        property.mSelector = kAudioDevicePropertyDeviceUID;
        if (AudioObjectGetPropertyData(ids[i], &property, 0, nullptr, &size, &key)) continue;
        NSString *token = [[CFBridgingRelease(key) dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
        if (!token.length || (!devices && ![token isEqualToString:uid])) continue;
        int n = channelCount(ids[i]);
        if (!n) continue;
        CFStringRef label = nullptr;
        size = sizeof label;
        property.mSelector = kAudioObjectPropertyName;
        if (AudioObjectGetPropertyData(ids[i], &property, 0, nullptr, &size, &label)) continue;
        NSString *name = CFBridgingRelease(label);
        [devices addObject:@[token, name, @(n)]];
        if ([token isEqualToString:uid]) {
            if (found) return 0;
            found = ids[i];
        }
    }
    return found;
}

// Core Audio may group native Float32 channels into interleaved streams.
struct Channels {
    struct Channel {
        float *data;
        unsigned stride;
        float &operator[](unsigned frame) { return data[stride * frame]; }
    } jack[maxChannels];
    unsigned frames = 0;

    bool map(const AudioBufferList *buffers, unsigned expected) {
        if (!buffers || !expected || expected > maxChannels) return false;
        unsigned n = 0;
        for (unsigned i = 0; i < buffers->mNumberBuffers; ++i) {
            auto &b = buffers->mBuffers[i];
            if (!b.mData || !b.mNumberChannels || b.mNumberChannels > expected - n) return false;
            if (!i) frames = b.mDataByteSize / (sizeof(float) * b.mNumberChannels);
            if (frames * sizeof(float) * b.mNumberChannels != b.mDataByteSize) return false;
            for (unsigned j = 0; j < b.mNumberChannels; ++j)
                jack[n++] = {static_cast<float *>(b.mData) + j, b.mNumberChannels};
        }
        return n == expected && frames;
    }
};

// One producer (CoreMIDI or Bridge) and one consumer. Never wait in either callback.
struct Events {
    struct Event {
        UInt64 time;
        UInt32 word;
        int channel() const { return (word >> 16) & 15; }
        int kind() const { return (word >> 20) & 15; }
        int key() const { return (word >> 8) & 127; }
        int value() const { return word & 127; }
        bool onset() const { return kind() == 9 && value(); }
        bool panic() const { return kind() == 11 && (key() == 120 || key() == 123); }
        bool stop() const { return word >> 28 == 1; }
    } ring[1024];
    std::atomic<unsigned> read{0}, write{0};
    std::atomic<bool> overflow{false};
    std::atomic<const char *> failed{nullptr};
    UInt64 timestampOffset = 0;
    int socketFD = -1;
    std::thread reader;

    ~Events() {
        if (socketFD < 0) return;
        shutdown(socketFD, SHUT_RDWR);
        if (reader.joinable()) reader.join();
        close(socketFD);
    }

    void push(Event event) {
        auto type = event.word >> 28;
        if (type != 2 && !(type == 1 && ((event.word >> 16) & 255) == 0xfc)) return;
        if (!event.stop() && event.kind() != 8 && event.kind() != 9 && event.kind() != 11) return;
        auto index = write.load();
        if (index - read >= 1024) { overflow = true; return; }
        ring[index % 1024] = event;
        write = index + 1;
    }

    bool connectBridge() {
        sockaddr_un addr = {};
        addr.sun_family = AF_UNIX;
        addr.sun_len = sizeof addr;
        if (strlcpy(addr.sun_path, bridgePath().fileSystemRepresentation, sizeof addr.sun_path) >= sizeof addr.sun_path) return false;
        socketFD = socket(AF_UNIX, SOCK_STREAM, 0);
        uid_t uid;
        gid_t gid;
        if (socketFD < 0 || connect(socketFD, reinterpret_cast<sockaddr *>(&addr), sizeof addr) ||
            getpeereid(socketFD, &uid, &gid) || uid != getuid()) return false;
        reader = std::thread([this] {
            // Little-endian continuous nanoseconds followed by one MIDI 1 UMP word.
            // A stream read can end anywhere, including in the middle of a timestamp.
            unsigned char record[12];
            size_t used = 0;
            while (!failed) {
                auto n = recv(socketFD, record + used, sizeof record - used, 0);
                if (n < 0 && errno == EINTR) continue;
                if (n <= 0) { failed = "Bridge disconnected"; break; }
                used += n;
                if (used != sizeof record) continue;
                used = 0;
                UInt64 nanos;
                UInt32 word;
                memcpy(&nanos, record, sizeof nanos);
                memcpy(&word, record + 8, sizeof word);
                auto target = AudioConvertNanosToHostTime(CFSwapInt64LittleToHost(nanos));
                // The continuous clock includes time asleep. Core Audio's clock does not.
                auto absolute = mach_absolute_time();
                auto slept = mach_continuous_time() - absolute;
                push({target > slept ? target - slept : 0, CFSwapInt32LittleToHost(word)});
            }
        });
        return true;
    }

    void receive(const MIDIEventList *list) {
        auto packet = &list->packet[0];
        for (unsigned i = 0; i < list->numPackets; ++i, packet = MIDIEventPacketNext(packet)) {
            for (unsigned j = 0; j < packet->wordCount; ++j) {
                auto word = packet->words[j];
                auto type = word >> 28;
                if (type == 3) { ++j; continue; } // MIDI 1 SysEx occupies two words.
                push({packet->timeStamp ? packet->timeStamp + timestampOffset : AudioGetCurrentHostTime(), word});
            }
        }
    }
};

// The audio thread owns the timeline. Keep arrival order for equal timestamps.
struct Timeline {
    Events::Event items[1024];
    int count = 0;

    bool collect(Events &events) {
        unsigned end = events.write;
        if (events.overflow.exchange(false) || end - events.read > 1024u - count) {
            count = 0;
            events.read = events.write.load();
            return false;
        }
        while (events.read != end) {
            auto e = events.ring[events.read % 1024];
            ++events.read;
            int pos = count;
            while (pos && items[pos - 1].time > e.time) --pos;
            // A disconnect can send an immediate release after scheduling future notes.
            if (e.stop() || e.panic() || (e.kind() != 11 && !e.onset())) {
                auto tail = std::remove_if(items + pos, items + count, [&](auto &future) {
                    if (e.stop()) return true;
                    if (future.stop() || future.channel() != e.channel()) return false;
                    return e.kind() == 11 || (future.kind() != 11 && future.key() == e.key());
                });
                count = int(tail - items);
            }
            std::move_backward(items + pos, items + count, items + count + 1);
            items[pos] = e;
            ++count;
        }
        return true;
    }
};


static UInt32 outputLatency(AudioDeviceID id) {
    AudioObjectPropertyAddress p = {kAudioDevicePropertyLatency, kAudioObjectPropertyScopeOutput, 0};
    UInt32 frames = 0, size = sizeof frames;
    if (AudioObjectGetPropertyData(id, &p, 0, nullptr, &size, &frames)) frames = 0;
    AudioStreamID streams[maxChannels];
    p.mSelector = kAudioDevicePropertyStreams;
    size = sizeof streams;
    if (AudioObjectGetPropertyData(id, &p, 0, nullptr, &size, streams)) return frames;
    // Only compensate stream delay shared by the whole interface.
    UInt32 common = 0;
    for (unsigned i = 0; i < size / sizeof(AudioStreamID); ++i) {
        UInt32 latency = 0, bytes = sizeof latency;
        p = {kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal, 0};
        if (AudioObjectGetPropertyData(streams[i], &p, 0, nullptr, &bytes, &latency)) return frames;
        if (i && latency != common) return frames;
        common = latency;
    }
    return frames + common;
}

struct Routing {
    Output outputs[maxChannels];
};

struct Session : Routing {
    Routing pending;
    std::atomic<bool> changed{false};
    Voice voices[16];
    Ramp modulation[maxChannels];
    int rampFrames = 1;
    Timeline timeline;
    UInt32 latency = 0;
    int channelTotal = 0;
    double rate = 0;
    NSString *uid = nil;
    NSString *name = nil;
    MIDIEndpointRef source = 0;
    MIDIPortRef port = 0;
    AudioDeviceID device = 0;
    AudioUnit unit = nullptr;
    std::shared_ptr<Events> events = std::make_shared<Events>();
    std::atomic<UInt64> lastBlock{0};
    std::atomic<bool> silenced{false};
    double ticks = 0;
    int gap = 0;

    bool update(const Session &next) {
        if (device != next.device || source != next.source || channelTotal != next.channelTotal ||
            events->failed) return false;
        // Only the control thread waits for the previous edit. Audio never waits.
        for (int i = 0; changed && i < 50; ++i) usleep(1000);
        if (changed) return false;
        pending = next;
        changed = true;
        return true;
    }

    void render(UInt64 outputTime, AudioBufferList *out) {
        lastBlock = AudioGetCurrentHostTime();
        for (unsigned i = 0; out && i < out->mNumberBuffers; ++i) {
            auto &b = out->mBuffers[i];
            if (b.mData) memset(b.mData, 0, b.mDataByteSize);
        }
        Channels to;
        if (!to.map(out, channelTotal)) events->failed = "Audio layout changed";
        if (events->failed) { silenced = true; return; }
        if (changed) {
            for (int j = 0; j < channelTotal; ++j) {
                auto &a = outputs[j], &b = pending.outputs[j];
                if (a.channel != b.channel || a.mode != b.mode || a.controller != b.controller) modulation[j] = {};
            }
            static_cast<Routing &>(*this) = pending;
            changed = false;
        }
        if (!timeline.collect(*events)) silence();
        int head = 0, look = 0;
        const Events::Event *upcoming[16] = {};
        for (unsigned i = 0; i < to.frames; ++i) {
            double time = outputTime + (double(latency) + i) * ticks;
            while (head < timeline.count && timeline.items[head].time <= time) {
                auto &e = timeline.items[head++];
                if (e.stop()) silence();
                else {
                    voices[e.channel()].message(e.kind(), e.key(), e.value(), gap);
                    if (e.kind() == 11) for (int j = 0; j < channelTotal; ++j) {
                        auto &v = outputs[j];
                        if (v.mode != Output::CC || v.channel != e.channel() + 1) continue;
                        // Bridge sends All Notes Off on every channel when playback stops.
                        if (e.panic()) modulation[j] = {};
                        if (v.controller == e.key()) modulation[j].move(e.value(), rampFrames);
                    }
                }
                if (upcoming[e.channel()] == &e) upcoming[e.channel()] = nullptr;
            }
            // Lower a held gate before a known retrigger. Preview pitch and velocity
            // without changing the held-key stack until the note actually starts.
            look = std::max(look, head);
            while (look < timeline.count && timeline.items[look].time <= time + gap * ticks) {
                auto &e = timeline.items[look++];
                if (e.onset() && !upcoming[e.channel()]) upcoming[e.channel()] = &e;
            }
            float gates[16];
            for (int j = 0; j < 16; ++j) gates[j] = voices[j].gate(gap, upcoming[j]);
            for (int j = 0; j < channelTotal; ++j) {
                auto &v = outputs[j];
                if (!v.channel) continue;
                auto &sample = to.jack[j][i];
                if (v.mode == Output::CC) {
                    sample = modulation[j].sample();
                    continue;
                }
                if (v.mode != Output::Gate) {
                    auto &voice = voices[v.channel - 1];
                    auto next = upcoming[v.channel - 1];
                    if (next && next->time > time + (gap / 2) * ticks) next = nullptr;
                    sample = v.mode == Output::Pitch ? voice.pitch(next ? next->key() : -1) :
                             next ? next->value() / 254.f : voice.velocity;
                    continue;
                }
                sample = gates[v.channel - 1];
            }
        }
        if (head) {
            std::move(timeline.items + head, timeline.items + timeline.count, timeline.items);
            timeline.count -= head;
        }
    }

    void silence() {
        for (auto &v : voices) { v = {}; v.low = gap; }
        std::fill_n(modulation, channelTotal, Ramp{});
    }

    const char *configure(std::istringstream &line) {
        int highest = 0;
        int count;
        if (!(line >> count) || count < 1 || count > maxChannels) return "Invalid output count";
        for (int i = 0; i < count; ++i) {
            int dest;
            Output v;
            if (!(line >> dest >> v.channel >> v.mode) || dest <= highest || dest > maxChannels ||
                (v.mode == Output::CC && !(line >> v.controller)) || !v.channel || !v.valid()) return "Invalid output settings";
            outputs[dest - 1] = v;
            highest = dest;
        }
        std::string token;
        if (!(line >> token)) return "Choose interface";
        uid = [NSString stringWithUTF8String:token.c_str()];
        device = audioDevice(uid);
        if (!device) return "Reconnect the interface";
        channelTotal = channelCount(device);
        if (highest > channelTotal) return "Output unavailable";
        std::string text;
        std::getline(line >> std::ws, text);
        name = [NSString stringWithUTF8String:text.c_str()];
        source = findSource(name);
        if (!source) return "Check your MIDI source";
        return nullptr;
    }

    const char *start() {
        AudioObjectPropertyAddress property = {kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, 0};
        UInt32 size = sizeof rate;
        if (AudioObjectGetPropertyData(device, &property, 0, nullptr, &size, &rate) || !(rate >= 44100 && rate <= 192000))
            return "Check audio sample rate";
        ticks = AudioGetHostClockFrequency() / rate;
        gap = int(ceil(rate * .002));
        rampFrames = int(ceil(rate * .003));
        for (auto &v : voices) v.low = gap;
        latency = outputLatency(device);
        auto queue = events;
        if (source == bridgeSource) {
            if (!queue->connectBridge()) return "Reconnect Kenter Bridge";
        } else {
            // Older Bridge versions backdate the public MIDI port by 50 ms.
            if ([name isEqualToString:@"Kenter CV"]) queue->timestampOffset = AudioConvertNanosToHostTime(50000000);
            if (MIDIInputPortCreateWithProtocol(client, CFSTR("To CV"), kMIDIProtocol_1_0, &port,
                ^(const MIDIEventList *list, void *) { queue->receive(list); }) || MIDIPortConnectSource(port, source, nullptr))
                return "Reconnect your MIDI source";
        }
        // AUHAL bus 0 plays to the selected device. Disable capture on bus 1 before binding it.
        AudioComponentDescription desc = {kAudioUnitType_Output, kAudioUnitSubType_HALOutput, kAudioUnitManufacturer_Apple};
        auto component = AudioComponentFindNext(nullptr, &desc);
        UInt32 off = 0;
        if (!component || AudioComponentInstanceNew(component, &unit) ||
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &off, sizeof off) ||
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, sizeof device))
            return "Check audio output";
        AudioStreamBasicDescription format = {rate, kAudioFormatLinearPCM,
            kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved, 4, 1, 4, UInt32(channelTotal), 32};
        AURenderCallbackStruct callback = {[](void *context, AudioUnitRenderActionFlags *, const AudioTimeStamp *stamp,
                                              UInt32, UInt32, AudioBufferList *out) -> OSStatus {
            auto time = stamp->mFlags & kAudioTimeStampHostTimeValid ? stamp->mHostTime : AudioGetCurrentHostTime();
            static_cast<Session *>(context)->render(time, out);
            return noErr;
        }, this};
        if (AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, sizeof format) ||
            AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, sizeof callback) ||
            AudioUnitInitialize(unit) || AudioOutputUnitStart(unit)) return "Check audio output";
        return nullptr;
    }

    ~Session() {
        events->failed = "Stopped";
        if (unit) {
            for (int i = 0; !silenced && i < 50; ++i) usleep(1000);
            AudioOutputUnitStop(unit);
            AudioUnitUninitialize(unit);
            AudioComponentInstanceDispose(unit);
        }
        if (port) MIDIPortDispose(port);
    }
};

#ifndef CV_ROUTER_TEST
// Node for Max normally closes stdin on teardown. Also watch Live itself in
// case its child processes survive a crash with the pipe still open.
static pid_t liveAncestor() {
    for (pid_t pid = getppid(); pid > 1;) {
        proc_bsdinfo info = {};
        if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof info) != sizeof info) break;
        if (!strcmp(info.pbi_name, "Live") || !strncmp(info.pbi_name, "Ableton Live", 12)) return pid;
        pid = info.pbi_ppid;
    }
    return 0;
}

int main() {
    setbuf(stdout, nullptr);
    signal(SIGPIPE, SIG_IGN);
    // Hold the lock until process exit so two helpers cannot sum DC.
    // Share the lock with the original Kenter distribution.
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/kenter-cv.lock"];
    int lock = open(path.fileSystemRepresentation, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB)) {
        puts("Use one CV Router device");
        return 1;
    }
    if (MIDIClientCreate(CFSTR("CV Router"), nullptr, nullptr, &client)) { puts("Check MIDI access"); return 1; }
    const auto live = liveAncestor();
    puts("Ready 14");
    std::unique_ptr<Session> session;
    fcntl(STDIN_FILENO, F_SETFL, O_NONBLOCK);
    std::string pending;
    UInt64 checked = 0;
    while (true) @autoreleasepool {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, .01, false);
        char bytes[4096];
        auto n = read(STDIN_FILENO, bytes, sizeof bytes);
        if (!n || (n < 0 && errno != EAGAIN && errno != EINTR)) break;
        if (n > 0) pending.append(bytes, n);
        while (pending.find('\n') != std::string::npos) {
            auto end = pending.find('\n');
            std::istringstream line(pending.substr(0, end));
            pending.erase(0, end + 1);
            std::string command;
            line >> command;
            if (command == "watch") {
                std::string text;
                std::getline(line >> std::ws, text);
                NSString *selected = [NSString stringWithUTF8String:text.c_str()];
                NSMutableArray *names = [NSMutableArray array];
                auto source = findSource(selected, names);
                NSMutableArray *devices = [NSMutableArray array];
                audioDevice(nil, devices);
                NSData *audio = [NSJSONSerialization dataWithJSONObject:devices options:0 error:nil];
                printf("audio %.*s\n", (int)audio.length, (const char *)audio.bytes);
                NSData *json = [NSJSONSerialization dataWithJSONObject:names options:0 error:nil];
                printf("ports %u %.*s\n", source, (int)json.length, (const char *)json.bytes);
            } else {
                if (command != "arm") { session.reset(); continue; }
                auto next = std::make_unique<Session>();
                if (auto error = next->configure(line)) { session.reset(); printf("fault %s\n", error); continue; }
                if (session && session->update(*next)) continue;
                session.reset();
                session = std::move(next);
                session->lastBlock = AudioGetCurrentHostTime();
                if (auto error = session->start()) { session.reset(); printf("fault %s\n", error); }
            }
        }
        auto now = AudioGetCurrentHostTime();
        if (now <= checked + .1 * AudioGetHostClockFrequency()) continue;
        checked = now;
        if (live && kill(live, 0) && errno == ESRCH) break;
        if (!session) continue;
        auto timeout = AudioGetHostClockFrequency() * .5;
        auto block = session->lastBlock.load();
        const char *error = session->events->failed;
        if (!error && now > block + timeout) error = "Audio callbacks stopped";
        if (!error && audioDevice(session->uid) != session->device) error = "Interface disconnected";
        if (!error && findSource(session->name) != session->source) error = "MIDI input disconnected";
        if (error) {
            session.reset();
            printf("fault %s\n", error);
        }
    }
    session.reset();
    MIDIClientDispose(client);
}
#endif
