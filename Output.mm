#import "Relay.h"
#import "Hardware.hpp"

struct Playback {
    ID device=builtin(out);
    relay::Playout audio;
    double rate=hz(device), latency=0, scale=relay::tickScale();
    std::atomic<unsigned> ticks{0};
    unsigned last=0;
    IO io;
    void start(){
        if(!device || channels(device,out)!=2 || !(rate>=32000 && rate<=192000))
            throw std::runtime_error("Built-in stereo speakers unavailable. Unplug headphones and retry.");
        latency=streamLatency(device);
        io.start(device,[](ID,const AudioTimeStamp*,const AudioBufferList*,const AudioTimeStamp*,
                           AudioBufferList* output,const AudioTimeStamp* stamp,void* context)->OSStatus{
            auto& p=*static_cast<Playback*>(context);
            Lane dest[2];
            int n=65536;
            if(mapChannels(output,dest,2,n)==2 && stamp && stamp->mHostTime){
                p.audio.render(stamp->mHostTime*p.scale+p.latency,p.rate,n,
                               [&](int i,int c,float sample){dest[c][i]=sample;});
                ++p.ticks;
            }else{silenceBuffers(output);}
            return noErr;
        },this);
    }
};

@implementation PTOutput {
    std::unique_ptr<Playback> _speaker;
}
- (NSString*)openSpeaker {
    try {
        _speaker=std::make_unique<Playback>();
        _speaker->start();
        return nil;
    }catch(const std::exception& e){
        _speaker.reset();
        return [NSString stringWithUTF8String:e.what()];
    }
}
- (void)closeSpeaker {_speaker.reset();}
- (BOOL)enqueue:(NSData*)block shift:(double)seconds {
    return _speaker && _speaker->audio.accept(block.bytes,block.length,seconds);
}
- (void)setGain:(float)gain {
    if(_speaker)_speaker->audio.volume=std::clamp(gain,0.f,1.f);
}
- (BOOL)running {
    if(!_speaker)return NO;
    auto& s=*_speaker;
    unsigned now=s.ticks.load();
    if(now==s.last || hz(s.device)!=s.rate)return NO;
    s.last=now;
    return YES;
}
@end
