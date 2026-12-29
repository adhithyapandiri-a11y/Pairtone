#import "Engine.h"
#import "Hardware.hpp"
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <unistd.h>
#include "Group.hpp"
#include <chrono>
#include <thread>
#include <memory>

using namespace pt;
using namespace std::chrono_literals;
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
    NSMutableArray* outputs=[NSMutableArray arrayWithObject:
        @{@kAudioSubDeviceUIDKey:uid(local),@kAudioSubDeviceDriftCompensationKey:@NO}];
    if(remote)[outputs addObject:
        @{@kAudioSubDeviceUIDKey:uid(remote),@kAudioSubDeviceDriftCompensationKey:@YES,
          @kAudioSubDeviceDriftCompensationQualityKey:@127}];
    NSMutableDictionary* desc=[@{
        @kAudioAggregateDeviceNameKey:@"Pairtone Session",
        @kAudioAggregateDeviceUIDKey:[@"local.pairtone." stringByAppendingString:NSUUID.UUID.UUIDString],
        @kAudioAggregateDeviceIsPrivateKey:@YES,
        @kAudioAggregateDeviceIsStackedKey:@NO,
        @kAudioAggregateDeviceMainSubDeviceKey:uid(local),
        @kAudioAggregateDeviceSubDeviceListKey:outputs
    } mutableCopy];
    if(tapUID){
        desc[@kAudioAggregateDeviceTapAutoStartKey]=@NO;
        desc[@kAudioAggregateDeviceTapListKey]=@[@{@kAudioSubTapUIDKey:tapUID,@kAudioSubTapDriftCompensationKey:@YES}];
    }
    ID idOut=0;
    check(AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)desc,&idOut),"Couldn’t group these speakers");
    return idOut;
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
    relay::Feed* feed=nullptr;
    int outputs=2;
    double latency=0, scale=relay::tickScale();
    pt::Delay buffer;

    double rate;
    Probe probe;
    pt::Delay delay;
    std::atomic<int> desired{0}, request{0}, completed{0}, ticks{0}, signal{0};
    std::atomic<bool> bad{false}, measuring{false};
    int serial=0, frame=0, testDelay=0;
    std::atomic<int> groupToken{0};
    int token=0,cursor=0;
    float gain=0;
    Player(double r):rate(r),probe(r){}
    void render(const AudioBufferList* input,AudioBufferList* output,double time=0){
        ++ticks;
        int n=65536;
        Lane src[2],dest[4];
        if(mapChannels(output,dest,4,n)!=2*outputs){silenceBuffers(output);bad=true;return;}
        int available=n;
        int inputs=mapChannels(input,src,2,available);
        bool test=measuring.load();
        int asked=request.load();
        if(!test && serial==asked)frame=frames(seconds,rate);
        if(serial!=asked){frame=0;serial=asked;testDelay=desired.load();}
        for(auto& fader:volume)fader.update(std::max(1,frames(0.008,rate)));
        int correction=desired.load();
        delay.aim(correction);
        bool live=!test && feed && (feed->epoch.load()&1);
        const double leadSeconds=live?feed->lead(rate):0;
        buffer.aim(frames(leadSeconds,rate));
        int command=groupToken.load();
        if(command!=token){cursor=0;token=command;}
        int peers=command&7;
        auto mixer=live && !peers ? feed->mixer.load() : nullptr;
        bool mixed=mixer && time>0 && mixer->mix(time,rate,n);
        auto source=[&](int i,int c){
            float raw=!test && inputs==2 && i<available ? src[c][i]:0.f;
            if(!std::isfinite(raw))raw=0;
            if(!mixed || !mixer->samples[i][c])return raw;
            return relay::RoomMix::limit(raw+mixer->samples[i][c]);
        };
        if(live && time>0){
            double when=time+latency+leadSeconds+std::max(0,correction)/rate;
            if(peers){
                // Only the selected receiver gets the downward sweep.
                for(int i=0;i<n;i+=relay::capacity){
                    int size=std::min(n-i,int(relay::capacity));
                    int target=pt::group::channel(cursor+i,rate,peers);
                    feed->put(when+i/rate,rate,size,[&](int j,int){
                        return target ? pt::group::sample(probe,cursor+i+j,peers,target):0.f;
                    },target);
                }
            }else{
                feed->put(when,rate,n,source);
            }
        }
        float peak=0;
        for(int i=0;i<n;i++){
            float l=source(i,0),r=source(i,1);
            peak=std::max(peak,std::abs(l)+std::abs(r));
            // Use the same buffer and timing path as real playback. Keep the
            // Bluetooth speaker quiet so it cannot mask the local reference.
            if(peers)l=r=pt::group::sample(probe,cursor+i,peers,0);
            buffer.push(l,r);
            delay.push(buffer.read(0,0),buffer.read(1,0));
            buffer.advance();
            gain=test?0:std::min(1.f,gain+0.001f);
            for(int s=0;s<outputs;s++){
                float tone=test && serial && frame<frames(seconds,rate)?probe.at(frame,s,testDelay):0;
                float level=volume[s].next();
                for(int c=0;c<2;c++) {
                    float sample=test?tone:gain*delay.read(c,s);
                    if(peers && s==1)sample=0;
                    dest[2*s+c][i]=std::clamp(sample*level,-1.f,1.f);
                }
            }
            delay.advance();
            if(test && serial && frame<frames(seconds,rate) && ++frame>=frames(seconds,rate))completed=serial;
        }
        if(peers)cursor+=n;
        if(peak>0.00005f)signal=ticks.load();
    }
};
static OSStatus renderIO(ID,const AudioTimeStamp*,const AudioBufferList* input,const AudioTimeStamp*,AudioBufferList* output,const AudioTimeStamp* stamp,void* ctx){
    auto p=static_cast<Player*>(ctx);
    p->render(input,output,stamp?stamp->mHostTime*p->scale:0);return noErr;
}
struct Capture {
    Samples data;
    std::atomic<int> written{0};
    explicit Capture(double r,double span=seconds):data(frames(span+2,r)){}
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
    void start(NSString* name,double ms,float mac,float bluetooth,relay::Feed* feed){
        bool paired=[name length]>0;
        local=builtin(out);remote=paired?lookup(name):0;
        if(!local || channels(local,out)!=2)
            throw std::runtime_error("Built-in stereo speakers unavailable. Unplug wired headphones and try again.");
        if(paired && (!remote || channels(remote,out)!=2))
            throw std::runtime_error("Connect a stereo Bluetooth speaker and unplug wired headphones.");
        if(channels(local,in)!=0 || (remote && channels(remote,in)!=0))
            throw std::runtime_error("This output also has an input stream. Select a stereo playback device.");
        if(remote && hz(local)!=hz(remote))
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
        std::vector<ID> wanted{local};
        if(remote)wanted.push_back(remote);
        int width=remote?4:2;
        for(int i=0;i<40;i++){
            std::this_thread::sleep_for(50ms);
            if(channels(group,in)==2 && channels(group,out)==width && hz(group)==hz(local))break;
        }
        if(channels(group,in)!=2 || channels(group,out)!=width || hz(group)!=hz(local) ||
           ids(group,kAudioAggregateDevicePropertyActiveSubDeviceList)!=wanted)
            throw std::runtime_error("Couldn’t open the selected outputs. Check your sound settings and retry.");
        player=std::make_unique<Player>(hz(group));
        player->outputs=width/2;
        player->feed=feed;
        player->latency=streamLatency(local);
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
        return stalls<5 && !player->bad && hz(local)==player->rate && (!remote || (hz(remote)==player->rate &&
            get<UInt32>(remote,kAudioDevicePropertyDeviceIsAlive))) && channels(group,out)==(remote?4:2) && channels(group,in)==2;
    }
    unsigned groupSerial=0;
    std::vector<double> gaps;
    void groupPass(int peers){
        gaps.clear();
        if(peers<1 || peers>4 || !player->feed || !(player->feed->epoch.load()&1))
            throw std::runtime_error("Start sharing with the Macs you want to measure.");
        requireAudible(local);
        ID mic=builtin(in);
        double rate=hz(mic);
        if(!mic || rate<32000 || channels(mic,in)<1)throw std::runtime_error("Built-in microphone unavailable.");
        double lag=relay::leadTime+std::max(0,player->desired.load())/player->rate;
        double span=pt::group::length(peers,lag);
        Capture capture(rate,span);
        IO recording;
        recording.start(mic,captureIO,&capture);
        for(int i=0;i<100 && !cancelled && !capture.written;i++)std::this_thread::sleep_for(10ms);
        if(cancelled)throw std::runtime_error("Measurement cancelled.");
        int begin=capture.written.load();
        if(!begin)throw std::runtime_error("Check Microphone access in System Settings.");
        int samples=frames(span,rate),ticks=player->ticks.load();
        player->groupToken=int(((++groupSerial & 0xffff)<<3)|unsigned(peers));
        for(int i=0;i<int((span+2)*100) && !cancelled;i++){
            if(capture.written.load()>=begin+samples || !(player->feed->epoch.load()&1))break;
            std::this_thread::sleep_for(10ms);
        }
        player->groupToken=0;
        recording.stop();
        if(cancelled)throw std::runtime_error("Measurement cancelled.");
        if(player->ticks.load()==ticks || capture.written.load()<begin+samples || player->bad)
            throw std::runtime_error("Audio stopped during measurement.");
        requireAudible(local);
        gaps=pt::group::analyzeGroup(Samples(capture.data.begin()+begin,capture.data.begin()+begin+samples),
                                     rate,peers,lag);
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

@implementation PTFeed {
    std::unique_ptr<relay::Feed> _pipe;
}
- (instancetype)init {
    if((self=[super init]))_pipe=std::make_unique<relay::Feed>();
    return self;
}
- (relay::Feed*)pipe {return _pipe.get();}
- (void)setSharing:(BOOL)enabled {_pipe->enable(enabled);}
#ifdef PAIRTONE_TEST
// Synthetic loopback endpoints exercise the shipping feed and render callback
// without starting a tap, microphone or speaker.
- (void)injectTone:(double)time {
    _pipe->put(time,48000,1024,[](int,int){return .2f;});
}
- (NSInteger)queuedGuests {
    int count=0;
    for(auto& guest:_pipe->room->guests)if(guest.first())++count;
    return count;
}
- (void)renderTestMix:(double)time {
    auto player=std::make_unique<Player>(48000);
    auto& p=*player;
    p.feed=_pipe.get();p.outputs=1;p.gain=1;
    float host[2048],out[2048]{};
    std::fill_n(host,2048,.1f);
    AudioBufferList src={1,{{2,sizeof(host),host}}},dest={1,{{2,sizeof(out),out}}};
    p.render(&src,&dest,time);
}
#endif
- (void)prepareRoom {_pipe->prepareRoom();}
- (void)clearGuest:(NSInteger)slot {
    if(_pipe->room && slot>=0 && slot<4)_pipe->room->guests[slot].reset();
}
- (BOOL)mixGuest:(NSData*)data slot:(NSInteger)slot shift:(double)shift {
    return _pipe->room && slot>=0 && slot<4 &&
        _pipe->room->guests[slot].accept(data.bytes,data.length,shift);
}
- (void)setInternet:(BOOL)enabled {_pipe->internet=bool(enabled);}
- (void)setSilent:(BOOL)silent {_pipe->silent=bool(silent);}
- (NSData*)take:(uint8_t*)target {
    auto b=_pipe->next();
    if(!b)return nil;
    *target=_pipe->targets[_pipe->tail.load()%relay::Queue::depth];
    NSData* result=[NSData dataWithBytes:b length:b->size()];
    _pipe->pop();
    return result;
}
@end

@implementation PTEngine {
    PTFeed* _feed;
    std::atomic<bool> _cancelled;
    std::unique_ptr<Session> _session;
    double _offset;
    float _macGain, _bluetoothGain;
}
- (instancetype)init {
    if((self=[super init])){_feed=[PTFeed new];_macGain=_bluetoothGain=1.f;}
    return self;
}
- (PTFeed*)feed {return _feed;}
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
static bool bluetoothDevice(ID device){
    auto type=get<UInt32>(device,kAudioDevicePropertyTransportType);
    return type==kAudioDeviceTransportTypeBluetooth || type==kAudioDeviceTransportTypeBluetoothLE;
}
// macOS publishes separate input and output objects for Bluetooth call audio.
static bool usesSpeakerMic(ID speaker,ID mic){
    if(!bluetoothDevice(mic))return false;
    NSString *name=stringProp(speaker,kAudioObjectPropertyName);
    return name.length && [name isEqualToString:stringProp(mic,kAudioObjectPropertyName)];
}
+ (NSArray*)devices{
    NSMutableArray* list=[NSMutableArray array];
    auto mic=get<ID>(systemID,kAudioHardwarePropertyDefaultInputDevice);
    for(auto d:devices()){
        if(!bluetoothDevice(d))continue;
        int count=channels(d,out);
        if(count<=0 || !uid(d).length)continue;
        [list addObject:@{@"name":stringProp(d,kAudioObjectPropertyName),@"uid":uid(d),
                          @"channels":@(count).stringValue,
                          @"speakerMic":usesSpeakerMic(d,mic)?@"yes":@"no"}];
    }
    return list;
}
+ (BOOL)useBuiltInMicForSpeaker:(NSString*)outputUID{
    // Only a deliberate button press may change the system input. Recheck
    // both devices because the panel may be one refresh behind macOS.
    ID speaker=lookup(outputUID), replacement=builtin(in);
    auto prop=key(kAudioHardwarePropertyDefaultInputDevice);
    if(!replacement || !bluetoothDevice(speaker) || channels(speaker,out)!=1 ||
       !usesSpeakerMic(speaker,get<ID>(systemID,prop.mSelector)))return NO;
    return AudioObjectSetPropertyData(systemID,&prop,0,nullptr,sizeof(replacement),&replacement)==noErr;
}
- (NSString*)start:(NSString*)name{
    try{
        _session=std::make_unique<Session>(_cancelled);
        _session->start(name,_offset,_macGain,_bluetoothGain,[_feed pipe]);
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
- (void)prepareGroup{_cancelled=false;}
- (NSString*)groupPass:(int)peers {
    if(!_session)return @"Start sharing first.";
    try{_session->groupPass(peers);return nil;}
    catch(const std::exception& e){return [NSString stringWithUTF8String:e.what()];}
}
- (NSArray<NSNumber*>*)gaps {
    NSMutableArray* result=[NSMutableArray array];
    if(_session)for(double gap:_session->gaps)[result addObject:@(gap)];
    return result;
}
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
