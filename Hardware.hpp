#pragma once
#import <CoreAudio/CoreAudio.h>
#include <vector>
#include <stdexcept>
#include <string>
#include "Stream.hpp"

using ID=AudioObjectID;
using Scope=AudioObjectPropertyScope;
constexpr Scope out=kAudioObjectPropertyScopeOutput, in=kAudioObjectPropertyScopeInput, global=kAudioObjectPropertyScopeGlobal;
constexpr ID systemID=kAudioObjectSystemObject;
static AudioObjectPropertyAddress key(UInt32 selector,Scope scope=global){
    return {selector,scope,kAudioObjectPropertyElementMain};
}
template<class T> static T get(ID obj,UInt32 selector,Scope scope=global){
    auto prop=key(selector,scope);
    T v{}; UInt32 size=sizeof(v);
    if(!obj || AudioObjectGetPropertyData(obj,&prop,0,nullptr,&size,&v))return {};
    return v;
}
static NSString* stringProp(ID obj,UInt32 selector){
    return CFBridgingRelease(get<CFStringRef>(obj,selector))?:@"";
}
static NSString* uid(ID dev){return stringProp(dev,kAudioDevicePropertyDeviceUID);}
static double hz(ID dev){return get<Float64>(dev,kAudioDevicePropertyNominalSampleRate);}
static std::vector<ID> ids(ID obj,UInt32 selector,Scope scope=global){
    auto prop=key(selector,scope); UInt32 size=0;
    if(AudioObjectGetPropertyDataSize(obj,&prop,0,nullptr,&size)||!size)return {};
    std::vector<ID> list(size/sizeof(ID));
    if(AudioObjectGetPropertyData(obj,&prop,0,nullptr,&size,list.data()))return {};
    list.resize(size/sizeof(ID)); return list;
}
static int channels(ID obj,Scope scope){
    int n=0;
    for(auto stream:ids(obj,kAudioDevicePropertyStreams,scope)){
        auto f=get<AudioStreamBasicDescription>(stream,kAudioStreamPropertyVirtualFormat);
        if(f.mFormatID!=kAudioFormatLinearPCM || !(f.mFormatFlags&kAudioFormatFlagIsFloat) || f.mBitsPerChannel!=32)return -1;
        n+=f.mChannelsPerFrame;
    }
    return n;
}
static void check(OSStatus status,const char* message){
    if(status)throw std::runtime_error(std::string(message)+" ("+std::to_string(status)+")");
}
static std::vector<ID> devices(){return ids(systemID,kAudioHardwarePropertyDevices);}
static ID lookup(NSString* name){
    for(auto d:devices())if([uid(d) isEqualToString:name])return d;
    return 0;
}
static ID builtin(Scope scope){
    for(auto d:devices())if(get<UInt32>(d,kAudioDevicePropertyTransportType)==kAudioDeviceTransportTypeBuiltIn &&
        channels(d,scope)>0)return d;
    return 0;
}
struct Lane {float *p=nullptr; unsigned stride=0;
    float& operator[](int i){return p[i*stride];}
};
static int mapChannels(const AudioBufferList* list,Lane* lanes,int capacity,int& length){
    if(!list)return 0;
    int n=0;
    for(unsigned b=0;b<list->mNumberBuffers;b++){
        auto& a=list->mBuffers[b];
        if(!a.mData || !a.mNumberChannels || n+a.mNumberChannels>capacity)return -1;
        length=std::min(length,int(a.mDataByteSize/(4*a.mNumberChannels)));
        for(unsigned c=0;c<a.mNumberChannels;c++)lanes[n++]={static_cast<float*>(a.mData)+c,a.mNumberChannels};
    }
    return n;
}
// A transient format or timestamp failure must produce silence, never
// uninitialized device memory, while the control thread tears down the route.
static void silenceBuffers(AudioBufferList* output){
    if(!output)return;
    for(UInt32 i=0;i<output->mNumberBuffers;i++){
        auto& b=output->mBuffers[i];
        if(b.mData)memset(b.mData,0,b.mDataByteSize);
    }
}
struct IO {
    ID dev=0; AudioDeviceIOProcID proc=nullptr;
    void start(ID id,AudioDeviceIOProc fn,void* context){
        dev=id;
        check(AudioDeviceCreateIOProcID(id,fn,context,&proc),"Can’t attach the audio stream");
        check(AudioDeviceStart(id,proc),"Can’t start audio. Check privacy permissions");
    }
    void stop(){if(proc){AudioDeviceStop(dev,proc);AudioDeviceDestroyIOProcID(dev,proc);proc=nullptr;}}
    ~IO(){stop();}
};

static double streamLatency(ID device){
    const auto streams=ids(device,kAudioDevicePropertyStreams,out);
    double samples=get<UInt32>(device,kAudioDevicePropertyLatency,out);
    if(!streams.empty())samples+=get<UInt32>(streams.front(),kAudioStreamPropertyLatency);
    return samples/hz(device);
}
