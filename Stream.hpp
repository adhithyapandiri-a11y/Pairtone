#pragma once
#include <bit>
#include <array>
#include <memory>
#include <cmath>
#include <cstdint>
#include <atomic>
#include <algorithm>
#include <cstring>
#include <mach/mach_time.h>

// Single-producer/single-consumer queues on both sides of the network.
// No allocation, locks, Objective-C calls or sockets in either audio callback.
namespace relay {
// Leave enough room for network bursts even with a -150 ms peer trim.
constexpr double leadTime = .360;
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
    Block* copyBlock(const void* raw,size_t len,double shift){
        if(len<20 || len>sizeof(Block) || !std::isfinite(shift))return nullptr;
        Block* b=reserve();
        if(!b)return nullptr;
        memcpy(b,raw,len);
        if(!b->count || b->count>capacity || b->size()!=len ||
           b->rate<32000 || b->rate>192000 || !std::isfinite(b->when))return nullptr;
        b->when+=shift;
        if(!std::isfinite(b->when))return nullptr;
        return b;
    }
};
inline double tickScale(){
    mach_timebase_info_data_t tb{};
    mach_timebase_info(&tb);
    return double(tb.numer)/tb.denom/1e9;
}
struct Playout : Queue {
    std::atomic<float> volume{0};
    float gain=0;
    // Writer-owned timing state. An input packet's timestamp is a clock
    // measurement, not a command to insert silence at every correction.
    struct Span {double end;bool continuous;};
    std::array<Span,depth> spans{};
    double previousEnd=NAN,previousRawEnd=NAN;
    uint32_t previousRate=0;
    void breakStream(){previousRate=0;}
    bool accept(const void* raw,size_t len,double shift){
        auto b=copyBlock(raw,len,shift);
        if(!b)return false;
        const double duration=double(b->count)/b->rate;
        const double error=b->when-previousEnd;
        const bool adjacent=previousRate==b->rate &&
            std::abs(b->when-previousRawEnd)<std::min(.002,duration*.5) &&
            std::abs(error)<.005;
        previousRate=b->rate;
        previousRawEnd=b->when+duration;
        double span=duration;
        if(adjacent){
            // Time stretch by at most 0.25% to follow clock drift. This
            // retains every sample on either side of a probe adjustment.
            b->when=previousEnd;
            span+=duration*std::clamp(error/.16,-.0025,.0025);
        }
        previousEnd=b->when+span;
        spans[head.load()%depth]={previousEnd,adjacent};
        publish();
        return true;
    }

    // Reader-owned state. Use a continuous hardware timeline for small
    // callback jitter, but re-anchor after an actual device interruption.
    double nextRender=NAN;
    float envelope=0;
    void render(double start,double rate,int count,auto write){
        const double timeError=start-nextRender;
        if(std::abs(timeError)<.001){
            double maxStep=.001*count/rate;
            start=nextRender+std::clamp(timeError,-maxStep,maxStep);
        }
        nextRender=start+count/rate;
        const float goal=volume.load(),step=float(125/rate),fade=float(1/(.0015*rate));
        const auto available=head.load();
        auto index=tail.load();
        for(int i=0;i<count;i++){
            const double now=start+i/rate;
            while(index!=available && now>=spans[index%depth].end){
                ++index;
                if(index==available || !spans[index%depth].continuous)envelope=0;
            }
            gain+=std::clamp(goal-gain,-step,step);
            if(index==available || now<data[index%depth].when){
                envelope=0;
                write(i,0,0.f);write(i,1,0.f);
                continue;
            }
            const auto& block=data[index%depth];
            const double end=spans[index%depth].end;
            const bool following=index+1!=available && spans[(index+1)%depth].continuous;
            // Fade into and out of actual gaps. Never repeat stale audio.
            envelope=std::min(1.f,envelope+fade);
            if(!following)envelope=std::min(envelope,float((end-now)/.0015));
            const double position=(now-block.when)*block.count/(end-block.when);
            const unsigned j=std::min(unsigned(position),block.count-1);
            const float fraction=float(position-j);
            for(int c=0;c<2;c++){
                const float a=block.pcm[j][c];
                const float z=j+1<block.count ? block.pcm[j+1][c] :
                    following ? data[(index+1)%depth].pcm[0][c] : a;
                write(i,c,(a+(z-a)*fraction)*(gain*envelope/32768.f));
            }
        }
        tail.store(index);
    }
};
// The transport queue owns the write end. Only the render thread advances
// the read cursor, including after revocation or a slot being reassigned.
struct Guest : Playout {
    std::atomic<unsigned> generation{0},cut{0};
    unsigned lastGeneration=0;
    void reset(){
        breakStream();
        cut=head.load();
        ++generation;
    }
    void prepare(){
        auto current=generation.load();
        if(current!=lastGeneration){
            unsigned start=cut.load();
            if(start-tail.load()<=depth)tail=start;
            gain=envelope=0;
            nextRender=NAN;
            lastGeneration=current;
        }
    }
};
struct RoomMix {
    std::array<Guest,4> guests;
    float samples[65536][2];
    bool mix(double start,double rate,int n){
        bool used=false;
        for(auto& voice:guests){
            voice.prepare();
            if(!voice.first())continue;
            if(!used)memset(samples,0,sizeof(samples[0])*n);
            used=true;
            voice.volume=1;
            voice.render(start,rate,n,[&](int i,int c,float v){samples[i][c]+=v;});
        }
        return used;
    }
    static float limit(float v){
        // Soft knee for overlapping sources, unity below the knee.
        auto x=std::abs(v);
        return x<=0.85f?v:std::copysign(1.f-0.0225f/(x-0.70f),v);
    }
};
struct Feed : Queue {
    // The guest capture engine never needs a mixer. Publish once and retain
    // until the owner stops its callback and destroys the feed.
    std::unique_ptr<RoomMix> room;
    std::atomic<RoomMix*> mixer{nullptr};
    void prepareRoom(){
        if(!room){room=std::make_unique<RoomMix>();mixer=room.get();}
    }
    std::atomic<unsigned> epoch{0}; // odd while sharing
    std::atomic<bool> silent{true}, internet{false};
    // Browser rooms allow 800 ms for encoding, two network legs and scheduling.
    double lead(double rate) const { return internet.load()?std::min(.8,131070./rate):leadTime; }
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
                b->pcm[j][c]=std::isfinite(v)?int16_t(std::clamp(v,-1.f,1.f)*32767.f):0;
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
}
