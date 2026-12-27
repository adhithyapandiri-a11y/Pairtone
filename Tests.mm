#import "Engine.mm"
#include <random>
#include <cassert>
#include <cstdio>
int main(){
    for(int sr:{44100,48000}){
        for(double ms:{-334.,-128.,0.,3.2,108.,225.4,382.,489.}){
            Probe probe(sr);
            double correction=0;
            for(int k=0;k<2;k++){
                const int mic=48000;
                Samples audio(frames(seconds,mic));
                std::mt19937 rng(373);
                std::normal_distribution<float> noise(0,.0006);
                for(int i=0;i<int(audio.size());i++){
                    audio[i]+=noise(rng);
                    for(int s=0;s<2;s++){
                        double arrival=0.05+std::max(0.,(s?ms:-ms)/1000.);
                        int t=frames(i/double(mic)-arrival,sr);
                        float a=probe.at(t,s,frames(correction/1000,sr))*(s?0.12f:0.34f);
                        audio[i]+=a;
                        if(i+700<int(audio.size()))audio[i+700]+=a*.48;
                    }
                }
                Result r=analyze(audio,mic);
                assert(std::abs(r.ms-(ms-correction))<0.2);
                correction+=r.ms;
            }
        }
    }
    for(bool quiet:{true,false}){
        Samples a(48000*7);
        Probe p(48000);
        if(!quiet)for(int i=0;i<int(a.size());i++)a[i]=p.at(i,0,0);
        bool failed=false;
        try{analyze(a,48000);}catch(...){failed=true;}
        assert(failed);
    }
    // A very quiet Bluetooth sweep must not be replaced by a loud Mac chirp
    // from the next pair. A missing output must fail even in a reflective room.
    for(int speaker : {-1,0,1}){
        Samples buf(frames(seconds,48000));
        Probe tone(48000);
        for(int i=0;i<int(buf.size());i++){
            float mac=speaker==1?0:tone.at(i-1100,0,0);
            float bt=speaker==0?0:tone.at(i-8300,1,0)*.007;
            buf[i]=mac+bt;
            if(i>=440)buf[i]+=.33*buf[i-440];
        }
        bool rejected=false;
        try{
            auto r=analyze(buf,48000);
            assert(speaker==-1 && std::abs(r.ms-150)<.2);
        }catch(...){rejected=true;}
        assert(rejected==(speaker!=-1));
    }
    Player p(44100);
    float left[2048]={},right[2048]={},src[2048]={};
    struct Stereo { UInt32 count; AudioBuffer buf[2]; } dest={2,{{2,sizeof(left),left},{2,sizeof(right),right}}};
    AudioBufferList input={1,{{2,sizeof(src),src}}};
    for(int d:{-222,0,480}){
        p.gain=1;p.desired=d;p.delay.reset(d);
        src[0]=0.4;src[1]=-0.3;
        p.render(&input,reinterpret_cast<AudioBufferList*>(&dest));
        for(int i=0;i<1024;i++)for(int c=0;c<2;c++){
            assert(left[2*i+c]==(i==std::max(d,0)?src[c]:0));
            assert(right[2*i+c]==(i==std::max(-d,0)?src[c]:0));
        }
        assert(!p.bad);
    }
    // Verify the live callback with a constant stereo source, including
    // independent mute, ramp duration and an impulse after the delay line.
    p.delay.reset(0);p.desired=0;p.gain=1;
    auto render=[&]{p.render(&input,reinterpret_cast<AudioBufferList*>(&dest));};
    for(int i=0;i<1024;i++){src[2*i]=0.8f;src[2*i+1]=-0.4f;}
    p.volume[0].target=0.25f;
    p.volume[1].target=0.f;
    render();
    for(int i=0;i<1024;i++){
        if(i>0)assert(left[2*i]<=left[2*i-2] && right[2*i]<=right[2*i-2]);
        if(i>=frames(.008,44100)){
            assert(left[2*i]==0.2f && left[2*i+1]==-0.1f);
            assert(right[2*i]==0 && right[2*i+1]==0);
        }
    }
    assert(left[0]>0.79 && right[0]>0.79);
    p.volume[1].target=0.5f;
    render();
    assert(right[2046]==.4f && right[2047]==-.2f);
    p.delay.reset(333);p.desired=333;
    std::fill_n(src,2048,0.f);src[0]=0.8f;
    render();
    for(int i=0;i<1024;i++){
        assert(left[2*i]==(i==333?.2f:0.f));
        assert(right[2*i]==(i==0?.4f:0.f));
    }
    p.measuring=true;p.serial=p.request=1;
    p.frame=frames(lead,44100)+100;
    render();
    for(int i=0;i<1024;i++)
        assert(left[2*i]==.25f*p.probe.at(frames(lead,44100)+100+i,0,0));
    puts("PASS: real-time volume ramps, mute, stereo levels, timing and calibration tones.");
    puts("PASS: 32 simulated measurements, missing speaker, silence and stereo delay in both directions.");
}
