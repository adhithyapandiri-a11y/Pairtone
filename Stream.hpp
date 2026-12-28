#pragma once
#include <bit>
#include <array>
#include <cmath>
#include <cstdint>
#include <atomic>
#include <algorithm>
#include <cstring>
#include <mach/mach_time.h>

// Single-producer/single-consumer queues on both sides of the network.
// No allocation, locks, Objective-C calls or sockets in either audio callback.
namespace relay {
constexpr double leadTime = .240;
constexpr unsigned capacity = 1024;
struct Block {
    double when;       // Presentation in seconds on the sender's monotonic clock.
    uint32_t rate;
    uint32_t count;
    int16_t pcm[capacity][2];
    size_t size() const { return 16+count*4; }
};
static_assert(offsetof(Block,pcm)==16 && std::endian::native==std::endian::little);
// Enough slots for short hardware buffers and the maximum Bluetooth delay.
struct Queue {
    static constexpr unsigned depth=1024;
    std::array<Block,depth> data{};
    std::atomic<unsigned> head{0},tail{0};
    Block* reserve() {
        auto h=head.load();
        return h-tail.load()<depth ? &data[h%depth] : nullptr;
    }
    void publish(){++head;}
    Block* first(){
        auto t=tail.load();
        return t==head.load()?nullptr:&data[t%depth];
    }
    void pop(){++tail;}
    bool accept(const void* raw,size_t len,double shift){
        if(len<20 || len>sizeof(Block) || !std::isfinite(shift))return false;
        Block* b=reserve();
        if(!b)return false;
        memcpy(b,raw,len);
        if(!b->count || b->count>capacity || b->size()!=len ||
           b->rate<32000 || b->rate>192000 || !std::isfinite(b->when))return false;
        b->when+=shift;
        if(!std::isfinite(b->when))return false;
        publish();
        return true;
    }
};
inline double tickScale(){
    mach_timebase_info_data_t tb{};
    mach_timebase_info(&tb);
    return double(tb.numer)/tb.denom/1e9;
}
struct Feed : Queue {
    std::atomic<unsigned> epoch{0}; // odd while sharing
    std::atomic<bool> silent{true};
    std::array<unsigned,depth> tags{};
    // Kept off the wire. Zero is normal playback, 1...4 are calibration slots.
    std::array<uint8_t,depth> targets{};
    void enable(bool share){if(bool(epoch.load()&1)!=share)++epoch;}
    void put(double when,double rate,unsigned count,auto read,uint8_t target=0){
        const unsigned tag=epoch.load();
        if(!(tag&1))return;
        bool muted=silent.load();
        for(unsigned i=0;i<count;){
            auto b=reserve();
            if(!b)return;
            b->when=when+i/rate;
            b->rate=std::lround(rate);
            b->count=std::min(count-i,capacity);
            for(unsigned j=0;j<b->count;j++)for(int c=0;c<2;c++){
                float v=muted?0:read(i+j,c);
                b->pcm[j][c]=int16_t(std::clamp(v,-1.f,1.f)*32767.f);
            }
            tags[head.load()%depth]=tag;
            targets[head.load()%depth]=target;
            i+=b->count;
            publish();
        }
    }
    Block* next(){
        while(auto b=first()){
            if(tags[tail.load()%depth]==epoch.load())return b;
            pop();
        }
        return nullptr;
    }
};
struct Playout : Queue {
    std::atomic<float> volume{0};
    float gain=0;
    // Interpolate against the local hardware presentation clock. Late audio
    // expires instead of playing from the beginning after a Wi-Fi stall.
    void render(double start,double rate,int count,auto write){
        float goal=volume.load();
        for(int i=0;i<count;i++){
            double now=start+i/rate;
            Block* b=first();
            while(b && now>=b->when+b->count/double(b->rate)){pop();b=first();}
            double t=b?(now-b->when)*b->rate:-1;
            gain+=std::clamp(goal-gain,float(-125/rate),float(125/rate));
            for(int c=0;c<2;c++){
                float sample=0;
                if(b && t>=0 && t<b->count){
                    unsigned j=unsigned(t);
                    float a=b->pcm[j][c],z=b->pcm[std::min(j+1,b->count-1)][c];
                    sample=(a+(z-a)*(t-j))/32768.f;
                }
                write(i,c,sample*gain);
            }
        }
    }
};
}
