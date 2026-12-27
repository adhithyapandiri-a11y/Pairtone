#import "Engine.h"
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <unistd.h>
#include "Signal.hpp"
#include <chrono>
#include <thread>
#include <memory>

using namespace pt;
using namespace std::chrono_literals;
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
// Query only published controls. Never change hardware levels or mute state.
static bool silentOutput(ID device){
    if(get<UInt32>(device,kAudioDevicePropertyMute,out))return true;
    auto zero=[&](UInt32 element){
        auto prop=key(kAudioDevicePropertyVolumeScalar,out);
        prop.mElement=element;
        Float32 volume=1;
        UInt32 bytes=sizeof(volume);
        return AudioObjectGetPropertyData(device,&prop,0,nullptr,&bytes,&volume)==noErr && volume<=0;
    };
    return zero(0) || (zero(1) && zero(2));
}
static void requireAudible(ID device){
    if(silentOutput(device)){
        NSString* name=stringProp(device,kAudioObjectPropertyName);
        throw std::runtime_error(std::string(name.UTF8String)+" is muted or at zero volume. Set a comfortable volume and measure again.");
    }
}
static ID makeAggregate(ID local,ID remote,NSString* tapUID){
    NSMutableDictionary* desc=[@{
        @kAudioAggregateDeviceNameKey:@"Pairtone Session",
        @kAudioAggregateDeviceUIDKey:[@"local.pairtone." stringByAppendingString:NSUUID.UUID.UUIDString],
        @kAudioAggregateDeviceIsPrivateKey:@YES,
        @kAudioAggregateDeviceIsStackedKey:@NO,
        @kAudioAggregateDeviceMainSubDeviceKey:uid(local),
        @kAudioAggregateDeviceSubDeviceListKey:@[
            @{@kAudioSubDeviceUIDKey:uid(local),@kAudioSubDeviceDriftCompensationKey:@NO},
            @{@kAudioSubDeviceUIDKey:uid(remote),@kAudioSubDeviceDriftCompensationKey:@YES,
              @kAudioSubDeviceDriftCompensationQualityKey:@127}]
    } mutableCopy];
    if(tapUID){
        desc[@kAudioAggregateDeviceTapAutoStartKey]=@NO;
        desc[@kAudioAggregateDeviceTapListKey]=@[@{@kAudioSubTapUIDKey:tapUID,@kAudioSubTapDriftCompensationKey:@YES}];
    }
    ID idOut=0;
    check(AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)desc,&idOut),"Couldn’t group these speakers");
    return idOut;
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
// Only the audio callback writes current/step. The UI publishes targets
// between buffers. An 8 ms ramp avoids a discontinuity on volume or mute.
struct VolumeRamp {
    static_assert(std::atomic<float>::is_always_lock_free);
    std::atomic<float> target{1.f};
    float current=1.f, goal=1.f, step=0.f;
    int remaining=0;
    void prime(float value){target=goal=current=value;remaining=0;}
    void update(int length){
        float value=target.load(std::memory_order_relaxed);
        if(value!=goal){
            goal=value;
            remaining=length;
            step=(goal-current)/length;
        }
    }
    float next(){
        if(remaining>0)current=--remaining ? current+step : goal;
        return current;
    }
};
struct Player {
    VolumeRamp volume[2];
    double rate;
    Probe probe;
    pt::Delay delay;
    std::atomic<int> desired{0}, request{0}, completed{0}, ticks{0}, signal{0};
    std::atomic<bool> bad{false}, measuring{false};
    int serial=0, frame=0, testDelay=0;
    float gain=0;
    Player(double r):rate(r),probe(r){}
    void render(const AudioBufferList* input,AudioBufferList* output){
        ++ticks;
        int n=65536;
        Lane src[2],dest[4];
        if(mapChannels(output,dest,4,n)!=4){bad=true;return;}
        int available=n;
        int inputs=mapChannels(input,src,2,available);
        bool test=measuring.load();
        int asked=request.load();
        if(!test && serial==asked)frame=frames(seconds,rate);
        if(serial!=asked){frame=0;serial=asked;testDelay=desired.load();}
        for(auto& fader:volume)fader.update(std::max(1,frames(0.008,rate)));
        delay.aim(desired.load());
        float peak=0;
        for(int i=0;i<n;i++){
            bool pass=!test && inputs==2 && i<available;
            float l=pass?src[0][i]:0,r=pass?src[1][i]:0;
            peak=std::max(peak,std::abs(l)+std::abs(r));
            delay.push(l,r);
            gain=test?0:std::min(1.f,gain+0.001f);
            for(int s=0;s<2;s++){
                float tone=test && serial && frame<frames(seconds,rate)?probe.at(frame,s,testDelay):0;
                float level=volume[s].next();
                for(int c=0;c<2;c++) {
                    float sample=test?tone:gain*delay.read(c,s);
                    dest[2*s+c][i]=std::clamp(sample*level,-1.f,1.f);
                }
            }
            delay.advance();
            if(test && serial && frame<frames(seconds,rate) && ++frame>=frames(seconds,rate))completed=serial;
        }
        if(peak>0.00005f)signal=ticks.load();
    }
};
static OSStatus renderIO(ID,const AudioTimeStamp*,const AudioBufferList* input,const AudioTimeStamp*,AudioBufferList* output,const AudioTimeStamp*,void* ctx){
    static_cast<Player*>(ctx)->render(input,output);return noErr;
}
struct Capture {
    Samples data;
    std::atomic<int> written{0};
    explicit Capture(double r):data(frames(seconds+2,r)){}
};
static OSStatus captureIO(ID,const AudioTimeStamp*,const AudioBufferList* input,const AudioTimeStamp*,AudioBufferList*,const AudioTimeStamp*,void* ctx){
    auto& c=*static_cast<Capture*>(ctx);
    if(input && input->mNumberBuffers){
        auto& a=input->mBuffers[0];
        int pos=c.written.load();
        if(a.mData && a.mNumberChannels){
            unsigned n=a.mDataByteSize/(4*a.mNumberChannels);
            for(unsigned i=0;i<n && pos<int(c.data.size());i++)c.data[pos++]=static_cast<float*>(a.mData)[i*a.mNumberChannels];
            c.written.store(pos);
        }
    }
    return noErr;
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
struct Session {
    ID local=0,remote=0,tap=0,group=0;
    std::unique_ptr<Player> player;
    IO io;
    std::atomic<bool>& cancelled;
    explicit Session(std::atomic<bool>& flag):cancelled(flag){}
    double error=NAN;
    int lastTicks=-1,stalls=0;
    ~Session(){
        io.stop();
        if(group)AudioHardwareDestroyAggregateDevice(group);
        if(tap)AudioHardwareDestroyProcessTap(tap);
    }
    void start(NSString* name,double ms,float mac,float bluetooth){
        local=builtin(out);remote=lookup(name);
        if(!local || !remote || channels(local,out)!=2 || channels(remote,out)!=2)
            throw std::runtime_error("Connect a stereo Bluetooth speaker and unplug wired headphones.");
        if(channels(local,in)!=0 || channels(remote,in)!=0)
            throw std::runtime_error("This output also has an input stream. Select a stereo playback device.");
        if(hz(local)!=hz(remote))
            throw std::runtime_error("Set both outputs to the same sample rate in Audio MIDI Setup, then retry.");
        pid_t pid=getpid(); ID selfID=0;UInt32 size=sizeof(selfID);
        auto prop=key(kAudioHardwarePropertyTranslatePIDToProcessObject);
        check(AudioObjectGetPropertyData(systemID,&prop,sizeof(pid),&pid,&size,&selfID),"Unable to identify the playback app");
        if(!selfID)throw std::runtime_error("Can’t exclude Pairtone from capture. Reopen the app.");
        CATapDescription* tapDesc=[[CATapDescription alloc] initStereoGlobalTapButExcludeProcesses:@[@(selfID)]];
        tapDesc.name=@"Pairtone playback";tapDesc.privateTap=YES;tapDesc.muteBehavior=CATapMutedWhenTapped;
        check(AudioHardwareCreateProcessTap(tapDesc,&tap),"Allow system audio recording for Pairtone in Privacy & Security");
        NSString* tapName=stringProp(tap,kAudioTapPropertyUID);
        if(!tapName.length)throw std::runtime_error("Couldn’t open system audio.");
        group=makeAggregate(local,remote,tapName);
        for(int i=0;i<40;i++){
            std::this_thread::sleep_for(50ms);
            if(channels(group,in)==2 && channels(group,out)==4 && hz(group)==hz(local))break;
        }
        if(channels(group,in)!=2 || channels(group,out)!=4 || hz(group)!=hz(local) ||
           ids(group,kAudioAggregateDevicePropertyActiveSubDeviceList)!=std::vector<ID>{local,remote})
            throw std::runtime_error("Couldn’t open both stereo outputs. Reconnect Bluetooth and retry.");
        player=std::make_unique<Player>(hz(group));
        set(ms);
        player->delay.reset(player->desired.load());
        player->volume[0].prime(mac);
        player->volume[1].prime(bluetooth);
        io.start(group,renderIO,player.get());
    }
    void set(double ms){player->desired=frames(std::clamp(ms,-500.,500.)/1000.,player->rate);}
    bool healthy(){
        int t=player->ticks.load();
        stalls=t==lastTicks?stalls+1:0;lastTicks=t;
        return stalls<5 && !player->bad && hz(local)==player->rate && hz(remote)==player->rate &&
            get<UInt32>(remote,kAudioDevicePropertyDeviceIsAlive) && channels(group,out)==4 && channels(group,in)==2;
    }
    Result pass(ID mic){
        requireAudible(local); requireAudible(remote);
        double rate=hz(mic);
        if(rate<32000 || channels(mic,in)<1)throw std::runtime_error("Choose the built-in Mac microphone and try again.");
        Capture capture(rate);
        IO recording;
        recording.start(mic,captureIO,&capture);
        for(int i=0;capture.written==0 && i<100 && !cancelled;i++)std::this_thread::sleep_for(10ms);
        if(cancelled)throw std::runtime_error("Measurement cancelled.");
        if(capture.written==0)throw std::runtime_error("No microphone input. Check Microphone access in System Settings.");
        int begin=capture.written.load();
        int token=++player->request;
        for(int i=0;i<850 && !cancelled;i++){
            if(player->completed==token && capture.written-begin>=frames(seconds,rate))break;
            std::this_thread::sleep_for(10ms);
        }
        recording.stop();
        if(cancelled)throw std::runtime_error("Measurement cancelled.");
        if(player->completed!=token || capture.written-begin<frames(seconds,rate))
            throw std::runtime_error("The audio stream paused. Reconnect the speaker and retry.");
        requireAudible(local); requireAudible(remote);
        return analyze(Samples(capture.data.begin()+begin,capture.data.begin()+capture.written.load()),rate);
    }
    void measure(void (^phase)(int)){
        ID mic=builtin(in);
        if(!mic)throw std::runtime_error("MacBook microphone unavailable.");
        int saved=player->desired.load();
        player->measuring=true;
        try{
            set(0);
            phase(1);
            auto raw=pass(mic);
            if(std::abs(raw.ms)>500.)throw std::runtime_error("Measured gap exceeds 500 ms. Reconnect Bluetooth and retry.");
            set(raw.ms);
            phase(2);
            auto corrected=pass(mic);
            if(cancelled)throw std::runtime_error("Measurement cancelled.");
            if(std::abs(corrected.ms)>6)throw std::runtime_error("The second check was more than 6 ms off. Previous timing restored. Try again.");
            error=corrected.ms;
        }catch(...){
            player->desired=saved;player->measuring=false;throw;
        }
        player->measuring=false;
    }
};

@implementation PTEngine {
    std::atomic<bool> _cancelled;
    std::unique_ptr<Session> _session;
    double _offset;
    float _macGain, _bluetoothGain;
}
- (instancetype)init {
    if((self=[super init])){_macGain=_bluetoothGain=1.f;}
    return self;
}
- (void)setMacGain:(float)mac bluetoothGain:(float)bluetooth {
    _macGain=std::clamp(mac,0.f,1.f);
    _bluetoothGain=std::clamp(bluetooth,0.f,1.f);
    if(_session){
        _session->player->volume[0].target=_macGain;
        _session->player->volume[1].target=_bluetoothGain;
    }
}
+ (BOOL)microphoneBusy{
    for(auto d:devices()) if(get<UInt32>(d,kAudioDevicePropertyTransportType)!=kAudioDeviceTransportTypeAggregate && channels(d,in)>0 && channels(d,out)==0 && get<UInt32>(d,kAudioDevicePropertyDeviceIsRunningSomewhere))return YES;
    return NO;
}
+ (NSArray*)devices{
    NSMutableArray* list=[NSMutableArray array];
    for(auto d:devices()){
        UInt32 type=get<UInt32>(d,kAudioDevicePropertyTransportType);
        if((type==kAudioDeviceTransportTypeBluetooth || type==kAudioDeviceTransportTypeBluetoothLE) && channels(d,out)==2)
            [list addObject:@{@"name":stringProp(d,kAudioObjectPropertyName),@"uid":uid(d)}];
    }
    return list;
}
- (NSString*)start:(NSString*)name{
    try{
        _session=std::make_unique<Session>(_cancelled);
        _session->start(name,_offset,_macGain,_bluetoothGain);
        return nil;
    }catch(const std::exception& e){_session.reset();return [NSString stringWithUTF8String:e.what()];}
}
- (void)stop{_session.reset();}
- (void)setOffset:(double)ms{ _offset=ms; if(_session)_session->set(ms); }
- (double)offset{return _offset;}
- (BOOL)healthy{return _session && _session->healthy();}
- (BOOL)hasAudio{
    if(!_session)return NO;
    auto& p=*_session->player;
    int tick=p.signal.load();return tick>0 && p.ticks.load()-tick<60;
}
- (void)cancel{_cancelled=true;}
- (NSString*)measure:(void (^)(int))phase{
    if(!_session)return @"Start playback first.";
    try{
        _cancelled=false;
        _session->measure(phase);
        _offset=1000.*_session->player->desired.load()/_session->player->rate;
        return nil;
    }catch(const std::exception& e){return [NSString stringWithUTF8String:e.what()];}
}
- (double)residual{return _session?_session->error:NAN;}
@end
