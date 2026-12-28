#pragma once
#include "Signal.hpp"
#include "Stream.hpp"

namespace pt::group {
// Each round starts with a local reference, then one distinct time slot
// for each remote speaker. Slots are longer than the search window.
constexpr double start=.72, slot=.56;
constexpr int rounds=3;
inline double length(int peers,double lag){
    return start+(rounds*(peers+1)-1)*slot+lag+.65;
}
inline int channel(int pos,double rate,int peers){
    int n=pos-frames(start,rate)+frames(.16,rate);
    if(n<0)return 0;
    int k=n/frames(slot,rate);
    return k<rounds*(peers+1)?k%(peers+1):0;
}
inline float sample(const Probe& probe,int pos,int peers,int output){
    auto r=probe.rate;
    int n=pos-frames(start,r),width=frames(slot,r);
    if(n<0 || n/width>=rounds*(peers+1) || (n/width)%(peers+1)!=output)return 0;
    const auto& waveform=probe.tone[output==0?0:1];
    return n%width<int(waveform.size())?waveform[n%width]:0.f;
}
// Require a distinct correlation peak, including for the quietest Mac.
// A late packet, missing sweep or unrelated sound must not become a correction.
inline double arrival(const Samples& mic,const Samples& ref,double rate,double center){
    int first=frames(center-.20,rate), n=frames(.40,rate);
    if(first<0 || size_t(first+n)+ref.size()>mic.size())return NAN;
    Samples dot(n);
    vDSP_conv(mic.data()+first,1,ref.data(),1,dot.data(),1,n,ref.size());
    float peak=0,sum=0,energy=0,power=0;
    vDSP_Length index=0;
    vDSP_maxmgvi(dot.data(),1,&peak,&index,n);
    vDSP_svesq(dot.data(),1,&sum,n);
    vDSP_svesq(ref.data(),1,&energy,ref.size());
    vDSP_svesq(mic.data()+first+index,1,&power,ref.size());
    if(power<=1e-9 || peak<.15*std::sqrt(energy*power) || peak<9*std::sqrt(sum/n))return NAN;
    return (first+index)/rate;
}
inline std::vector<double> analyzeGroup(const Samples& mic,double rate,int peers,double lag){
    if(peers<1 || peers>4)throw std::runtime_error("Pair one to four Macs.");
    const auto local=sweep(rate,false), remote=sweep(rate,true);
    std::vector<std::vector<double>> diffs(peers);
    for(int i=0;i<rounds;i++){
        double ref=arrival(mic,local,rate,start+lag+slot*i*(peers+1));
        if(!std::isfinite(ref))continue;
        for(int j=0;j<peers;j++){
            double expected=ref+(j+1)*slot;
            double actual=arrival(mic,remote,rate,expected);
            if(std::isfinite(actual))diffs[j].push_back(1000*(actual-expected));
        }
    }
    std::vector<double> result;
    for(auto& hits:diffs){
        if(hits.size()<2)throw std::runtime_error("Couldn’t hear every Mac. Check volumes and keep all Macs in the same quiet room.");
        std::sort(hits.begin(),hits.end());
        if(hits.back()-hits.front()>6)throw std::runtime_error("Timing varied between tones. Check Wi-Fi and retry.");
        result.push_back((hits[hits.size()/2]+hits[(hits.size()-1)/2])*.5);
    }
    return result;
}
}
