// Run with sh build.sh test. Synthetic ES-9 buffers, no hardware opened.
#define CV_ROUTER_TEST
#include "Hardware.mm"
#include <cassert>

int main() {
    for (Output bad : {Output{17}, Output{1, 4}, Output{1, Output::CC, -1}, Output{1, Output::CC, 128}})
        assert(!bad.valid());
    {
        Session mod;
        mod.channelTotal = 4;
        mod.ticks = 1;
        mod.rampFrames = 4;
        mod.outputs[0] = {2, Output::Gate};
        mod.outputs[1] = {2, Output::CC, 74};
        mod.outputs[2] = {2, Output::CC, 0};
        mod.outputs[3] = {1, Output::CC, 74};
        float frames[8][4] = {};
        AudioBufferList out = {1, {{4, sizeof frames, frames}}};
        // An earlier CC must not cancel a future note or another CC on the same channel.
        mod.events->push({103, 0x20914a7f});
        mod.events->push({104, 0x20b10040});
        mod.events->push({102, 0x20b14a7f});
        mod.events->push({107, 0x20814a00});
        mod.render(100, &out);
        for (int i = 0; i < 8; ++i) {
            assert(frames[i][0] == (i >= 3 && i < 7 ? .5f : 0));
            assert(frames[i][1] == std::clamp(i - 1, 0, 4) * .125f);
            assert(!frames[i][3]);
        }
        assert(frames[7][2] == 64.f / 254);
        mod.events->push({109, 0x20b14a00});
        mod.events->push({111, 0x20b14a7f});
        mod.render(108, &out);
        assert(frames[0][1] == .5f && frames[2][1] == .25f && frames[3][1] == .3125f);
        assert(frames[7][1] == .5f && frames[7][2] == 64.f / 254);
        for (UInt32 stop : {0x20b17800u, 0x20b17b00u, 0x10fc0000u}) {
            mod.events->push({116, 0x20913c7f});
            mod.events->push({116, 0x20b14a7f});
            mod.events->push({122, 0x20b14a7f});
            mod.events->push({120, stop});
            mod.render(116, &out);
            assert(frames[3][0] == .5f && frames[3][1] == .5f);
            for (int i = 4; i < 8; ++i) for (float sample : frames[i]) assert(!sample);
        }
    }
    Session bank;
    bank.channelTotal = 24;
    bank.voices[0].message(9, 60, 127, 0);
    for (int i = 0; i < 16; ++i) bank.outputs[i] = {1, Output::Gate};
    bank.outputs[23] = {1, Output::Gate};
    float jacks[24] = {};
    AudioBufferList wide = {1, {{24, sizeof jacks, jacks}}};
    bank.render(0, &wide);
    assert(jacks[8] == .5f && jacks[23] == .5f && !jacks[16] && !jacks[17]);
    Session disabled;
    disabled.channelTotal = 24;
    static_cast<Routing &>(disabled) = bank;
    disabled.outputs[8] = {};
    assert(bank.update(disabled));
    bank.render(1, &wide);
    for (int i = 0; i < 24; ++i) assert(jacks[i] == ((i < 16 && i != 8) || i == 23 ? .5f : 0));
    Session small;
    small.channelTotal = 4;
    small.outputs[0] = {1, Output::Gate};
    small.outputs[3] = {1, Output::Pitch};
    small.outputs[2] = {1, Output::Velocity};
    small.voices[0].message(9, 72, 127, 0);
    float four[4] = {1,1,1,1};
    AudioBufferList buffer = {1, {{4, sizeof four, four}}};
    small.render(900, &buffer);
    assert(four[0] == .5f && four[1] == 0 && four[2] == .5f && four[3] == .1f);
    small.voices[0].message(9, 48, 20, 0);
    small.render(905, &buffer);
    assert(four[0] == .5f && four[1] == 0 && std::abs(four[2] - 20. / 254) < 1e-6 && four[3] == -.1f);
    small.channelTotal = 6;
    small.render(910, &buffer);
    assert(small.silenced);
    for (auto sample : four) assert(!sample);
    Session drums;
    drums.channelTotal = 16;
    drums.outputs[8] = drums.outputs[9] = {1, Output::Gate};
    drums.voices[0].message(9, 38, 100, 0);
    float samples[8][16] = {};
    AudioBufferList audio = {1, {{16, sizeof samples, samples}}};
    drums.render(900, &audio);
    for (auto &frame : samples) assert(frame[8] == .5f && frame[9] == .5f);
    Session edit;
    edit.channelTotal = 16;
    edit.outputs[0] = {1, Output::Gate};
    assert(drums.update(edit));
    drums.render(910, &audio);
    for (auto &frame : samples) for (int j = 0; j < 16; ++j) assert(frame[j] == (j == 0 ? .5f : 0));
    drums.events->overflow = true;
    drums.render(920, &audio);
    assert(!drums.silenced && !samples[0][0]);
    drums.events->ring[0] = {920, 0x2090487f};
    drums.events->write = 1;
    drums.render(930, &audio);
    assert(samples[0][0] == .5f);

    Voice v;
    v.low = 2;
    v.message(9, 48, 101, 2);
    assert(float(v.pitch()) == -.1f && v.gate(2) == .5f);
    v.message(9, 48, 102, 2);
    assert(!v.gate(2) && !v.gate(2) && v.gate(2) == .5f);
    v.message(9, 72, 99, 2);
    assert(float(v.pitch()) == .1f);
    v.message(9, 72, 0, 2);
    assert(float(v.pitch()) == -.1f && v.velocity == 102.f / 254);
    v.message(8, 48, 60, 2);
    assert(!v.gate(2) && !v.count);
    assert(float(v.pitch()) == -.1f && v.velocity == 102.f / 254);
    v = {};
    v.message(9, 72, 99, 2);
    v.message(11, 123, 0, 2);
    assert(!v.gate(2) && !v.pitch());

    {
        Session session;
        session.channelTotal = 16;
        session.ticks = 10;
        session.gap = 2;
        session.outputs[8] = {16, Output::Gate};
        session.outputs[15] = {16, Output::Pitch};
        session.outputs[14] = {16, Output::Velocity};
        session.outputs[11] = {2, Output::Pitch};
        session.outputs[13] = {2, Output::Gate};
        float out[8][16] = {};
        AudioBufferList output = {1, {{16, sizeof out, out}}};
        MIDIEventList list;
        UInt32 words[] = {0x209f487f, 0x20913064};
        // Output frame zero is 1000 + two latency frames. Event at 1060 lands on frame 4.
        session.latency = 2;
        MIDIEventListAdd(&list, sizeof list, MIDIEventListInit(&list, kMIDIProtocol_1_0), 1060, 2, words);
        session.events->receive(&list);
        session.render(1000, &output);
        for (int i = 0; i < 8; ++i) for (int j = 0; j < 16; ++j) {
            float expected = i < 3 ? 0 : j == 15 ? .1f : j == 11 ? -.1f : j == 14 ? .5f :
                i >= 4 && (j == 8 || j == 13) ? .5f : 0;
            assert(out[i][j] == expected);
        }
        // Retrigger at frame 1 of the next block: lower on frame 7 of this one.
        auto &q = *session.events;
        q.ring[2] = {1190, 0x209f307f};
        q.write = 3;
        session.render(1080, &output);
        assert(out[6][8] == .5f && !out[7][8] && out[7][15] == .1f);
        session.render(1160, &output);
        assert(!out[0][8] && out[0][15] == -.1f && out[1][8] == .5f);
        MIDIEventListAdd(&list, sizeof list, MIDIEventListInit(&list, kMIDIProtocol_1_0), 1260, 1, &words[0]);
        list.packet[0].words[0] = 0x10fc0000;
        session.events->receive(&list);
        session.render(1240, &output);
        assert(!session.silenced);
        for (auto &frame : out) for (float sample : frame) assert(!sample);
        // A late release overtakes a queued note. A different channel stays on time.
        q.ring[4] = {1460, 0x209f487f};
        q.ring[5] = {1390, 0x20913064};
        q.ring[6] = {1290, 0x208f4800};
        q.ring[7] = {1300, 0x209f3c7f};
        q.write = 8;
        session.render(1320, &output);
        assert(out[0][8] == .5f && !out[4][13] && out[5][13] == .5f);
        session.render(1400, &output);
        for (auto &frame : out) assert(frame[8] == .5f && !frame[15]);
        q.timestampOffset = 500;
        UInt32 panic[] = {0x20bf7b00};
        q.ring[8] = {1550, 0x209f487f};
        q.write = 9;
        MIDIEventListAdd(&list, sizeof list, MIDIEventListInit(&list, kMIDIProtocol_1_0), 1020, 1, panic);
        q.receive(&list);
        session.render(1480, &output);
        for (int i = 0; i < 8; ++i) assert(out[i][8] == (i < 2 ? .5f : 0) && out[i][13] == .5f);
        session.events->failed = "Stopped";
        session.render(1560, &output);
        assert(session.silenced);
        for (auto &frame : out) for (float sample : frame) assert(!sample);
    }
    puts("Routing, voice logic, audio timing and shutdown passed");
}
