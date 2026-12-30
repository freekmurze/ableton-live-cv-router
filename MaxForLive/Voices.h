#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>

constexpr int maxChannels = 128;


struct Output {
    enum { Gate, Pitch, Velocity, CC };
    int channel = 0, mode = Gate, controller = 0;

    bool valid() const {
        return channel >= 0 && channel <= 16 && mode >= Gate && mode <= CC && controller >= 0 && controller <= 127;
    }
};

struct Ramp {
    float level = 0, target = 0, step = 0;
    int remaining = 0;

    void move(int value, int frames) {
        target = value / 254.f;
        remaining = frames;
        step = (target - level) / frames;
    }

    float sample() {
        if (remaining) level = --remaining ? level + step : target;
        return level;
    }
};

struct Voice {
    int held[128] = {}, velocities[128] = {}, count = 0, gap = 0, low = 0;
    int last = -1;
    float velocity = 0;

    double pitch(int ahead = -1) const {
        int key = ahead < 0 ? last : ahead;
        return key < 0 ? 0 : (key - 60) / 120.;
    }

    void message(int kind, int key, int value, int retrigger) {
        if (kind == 11 && (key == 120 || key == 123)) {
            count = gap = 0;
            last = -1;
            velocity = 0;
            return;
        }
        if (kind != 8 && kind != 9) return;
        auto end = held + count;
        auto found = std::find(held, end, key);
        if (found != end) {
            std::move(found + 1, end, found);
            --count;
        }
        // One key owns one gate, even when the source repeats note-on without note-off.
        if (kind == 9 && value) {
            held[count++] = key;
            velocities[key] = value;
            gap = std::max(0, retrigger - low);
        }
        if (count) {
            last = held[count - 1];
            velocity = velocities[last] / 254.f;
        }
    }

    float gate(int retrigger, bool prepare = false) {
        if (count && !gap && !prepare) {
            low = 0;
            return .5f;
        }
        if (gap) --gap;
        low = std::min(low + 1, retrigger);
        return 0;
    }
};
