#pragma once
#include <Accelerate/Accelerate.h>
#include <array>
#include <atomic>
#include <cmath>
#include <algorithm>
#include <vector>
#include <stdexcept>

namespace pt {
using Samples=std::vector<float>;
constexpr double spacing=0.79, lead=0.85, duration=0.080, tail=1.32;
constexpr int count=6;
constexpr double seconds=lead+(count-1)*spacing+tail;
inline int frames(double t,double rate) { return int(std::round(t*rate)); }
inline Samples sweep(double rate,bool down) {
    Samples a(frames(duration,rate));
    for(size_t i=0;i<a.size();++i){
        double t=i/rate, x=t/duration;
        double f=down? 3950-1650*x : 650+1650*x;
        double env=std::min({1.,x*10,(1-x)*10});
        a[i]=float(0.105*env*std::sin(2*M_PI*t*f));
    }
    return a;
}
struct Delay {
    std::array<std::array<float,2>,131072> ring{};
    unsigned pos=0;
    int current=0, next=0, fade=0;
    void reset(int d){ current=next=d; fade=0; ring={}; }
    void aim(int d){ if(!fade && current!=d){ next=d; fade=512; } }
    void push(float l,float r){ ring[pos]={l,r}; }
    float read(int ch,int speaker)const{
        auto sample=[&](int d){
            unsigned lag=std::max(0,speaker?-d:d);
            return ring[(pos-lag)&(ring.size()-1)][ch];
        };
        if(!fade) return sample(current);
        float a=fade/512.f;
        return a*sample(current)+(1-a)*sample(next);
    }
    void advance(){ pos=(pos+1)&(ring.size()-1); if(fade && !--fade) current=next; }
};
// Positive offsets hold back the built-in speakers. The calibration tests both
// the raw path and the compensated path with the same sample offsets.
struct Probe {
    double rate;
    std::array<Samples,2> tone;
    explicit Probe(double r):rate(r),tone{sweep(r,false),sweep(r,true)}{}
    float at(int frame,int speaker,int delay)const{
        int n=frame-frames(lead,rate)-std::max(0,speaker?-delay:delay);
        if(n<0)return 0;
        int i=n/frames(spacing,rate);
        if(i>=count || i%2!=speaker)return 0;
        int p=n%frames(spacing,rate);
        return p<int(tone[speaker].size())?tone[speaker][p]:0.f;
    }
};
struct Result { double ms; int pairs; double spread; };
inline Result analyze(const Samples& audio,double rate){
    std::array<Samples,2> ref{sweep(rate,false),sweep(rate,true)};
    std::vector<double> diffs;
    double last=NAN;
    for(int i=0;i<count;i++){
        auto& s=ref[i%2];
        // Keep a louder neighboring sweep out of this search window. The nominal
        // 790 ms separation leaves room for up to 500 ms of compensation.
        int start=frames(lead+spacing*i-0.05,rate);
        int n=frames(0.745,rate);
        if(start+n+s.size()>audio.size()) throw std::runtime_error("The microphone stopped early. Try measuring again.");
        Samples dot(n);
        vDSP_conv(audio.data()+start,1,s.data(),1,dot.data(),1,n,s.size());
        float peak=0,sum=0,energy=0,power=0;
        vDSP_Length index=0;
        vDSP_maxmgvi(dot.data(),1,&peak,&index,n);
        vDSP_svesq(dot.data(),1,&sum,n);
        vDSP_svesq(s.data(),1,&energy,s.size());
        vDSP_svesq(audio.data()+start+index,1,&power,s.size());
        double hit=NAN;
        if(power>1e-9 && peak>0.09*std::sqrt(energy*power) && peak>9*std::sqrt(sum/n))
            hit=(start+index)/rate-spacing*i;
        if(i%2 && std::isfinite(hit) && std::isfinite(last))diffs.push_back((hit-last)*1000);
        last=hit;
    }
    if(diffs.size()<2)throw std::runtime_error("I couldn’t hear both speakers clearly. Check their volume, quiet the room and retry.");
    std::sort(diffs.begin(),diffs.end());
    double value=diffs.size()==3?diffs[1]:(diffs[0]+diffs[1])/2;
    double spread=diffs.size()==3?std::min(diffs[1]-diffs[0],diffs[2]-diffs[1]):diffs[1]-diffs[0];
    if(spread>6)throw std::runtime_error("Timing varied between tones. Move the speaker closer and retry.");
    return {value,int(diffs.size()),spread};
}
}
