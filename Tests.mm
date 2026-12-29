#import "Engine.mm"
#include <random>
#include <cassert>
#include <cstdio>
int main(){
    // Exercise the audio callback, its Wi-Fi channel tags, the shared buffer
    // and the microphone estimator together. No test sounds leave this process.
    for(int rate:{44100,48000})for(int peers=1;peers<=4;peers++){
        const int mic=48000;
        const double correction=peers%2 ? 0:.184;
        const double lag=relay::leadTime+correction;
        std::vector<double> gaps={.0215,-.0373,.1281,-.1424};
        auto simulate=[&](int missing,bool verify,double common=.044){
            auto player=std::make_unique<Player>(rate);
            auto net=std::make_unique<relay::Feed>();
            net->enable(true);net->silent=false;
            player->feed=net.get();
            player->gain=1;player->groupToken=8+peers;
            player->desired=frames(correction,rate);
            player->delay.reset(player->desired);
            player->buffer.reset(frames(relay::leadTime,rate));
            float laptop[1024]{},bluetooth[1024]{},input[1024]{};
            AudioBufferList src={1,{{2,sizeof(input),input}}};
            struct Outputs {UInt32 count; AudioBuffer buf[2];} dest={2,{{2,sizeof(laptop),laptop},{2,sizeof(bluetooth),bluetooth}}};
            Samples recording(frames(pt::group::length(peers,lag),mic));
            auto add=[&](double t,float sample){
                int j=frames(common+t,mic);
                if(j>=0 && j+600<int(recording.size())){
                    recording[j]+=sample;
                    recording[j+600]+=sample*.24;
                }
            };
            for(int pos=0;pos<frames(pt::group::length(peers,lag),rate);pos+=512){
                player->render(&src,reinterpret_cast<AudioBufferList*>(&dest),100+double(pos)/rate);
                for(int i=0;i<512;i++){
                    assert(bluetooth[2*i]==0);
                    add(double(pos+i)/rate,laptop[2*i]*.27);
                }
                while(auto b=net->next()){
                    int target=net->targets[net->tail.load()%relay::Queue::depth];
                    assert(target<=peers);
                    if(target && target!=missing)for(unsigned j=0;j<b->count;j++){
                        double gap=gaps[target-1];
                        if(verify)gap-=std::round(1000*gap)/1000;
                        add(b->when-100+j/double(rate)+gap,b->pcm[j][0]/32768.f*.15f);
                    }
                    net->pop();
                }
            }
            std::mt19937 rng(321);
            std::normal_distribution<float> noise(0,.0003);
            for(auto& sample:recording)sample+=noise(rng);
            return pt::group::analyzeGroup(recording,mic,peers,lag);
        };
        auto first=simulate(-1,false);
        auto check=simulate(-1,true);
        auto delayed=simulate(-1,false,.298);
        for(int i=0;i<peers;i++)assert(std::abs(delayed[i]-first[i])<.15);
        for(int i=0;i<peers;i++){
            assert(std::abs(first[i]-gaps[i]*1000)<.15);
            assert(std::abs(check[i])<.65);
        }
        bool rejected=false;
        try{simulate(peers,false);}catch(const std::runtime_error&){rejected=true;}
        assert(rejected);
    }
    puts("PASS: acoustic group simulation for 1–4 peers, local reference, 298 ms shared latency, Bluetooth isolation, missing Mac and second pass.");

    // Match the presentation timestamp in the browser stream to the first
    // nonzero sample in the Mac playback delay line.
    for(int rate:{44100,48000,96000}) {
        auto player=std::make_unique<Player>(rate);
        auto feed=std::make_unique<relay::Feed>();
        assert(feed->lead(rate)==relay::leadTime);
        feed->internet=true;feed->enable(true);feed->silent=false;
        player->feed=feed.get();player->gain=1;player->outputs=1;
        float input[1024]{},output[1024]{};
        AudioBufferList src={1,{{2,sizeof(input),input}}},dest={1,{{2,sizeof(output),output}}};
        int heard=-1;
        double scheduled=0;
        for(int pos=0;pos<rate;pos+=512){
            input[0]=pos==1024?.5f:0;
            player->render(&src,&dest,100+double(pos)/rate);
            while(auto b=feed->next()){
                if(b->pcm[0][0])scheduled=b->when;
                feed->pop();
            }
            for(int i=0;i<512;i++)if(output[i*2]>.4f)heard=pos+i;
        }
        assert(heard==1024+frames(.8,rate));
        assert(std::abs(100+double(heard)/rate-scheduled)<1.e-6);
    }
    puts("PASS: browser presentation timestamps match delayed Mac samples.");
    // A faint remote sweep masked by room noise should still be measurable.
    // Silence, noise alone and a missing sender must never yield a correction.
    for(int missing:{0,1,2}){
        int rate=48000;
        double lag=relay::leadTime;
        Samples mic(frames(pt::group::length(1,lag),rate));
        std::mt19937 rng(837);
        std::normal_distribution<float> noise(0,.003);
        for(auto& v:mic)v=noise(rng);
        for(int i=0;i<6;i++){
            bool remote=i%2;
            if((missing==1 && remote) || (missing==2 && !remote))continue;
            auto ref=sweep(rate,remote);
            int pos=frames(pt::group::start+lag+i*pt::group::slot+(remote?.017:.012),rate);
            for(size_t j=0;j<ref.size();j++)mic[pos+j]+=ref[j]*(remote?.0062f:.3f);
        }
        try{
            auto gaps=pt::group::analyzeGroup(mic,rate,1,lag);
            assert(!missing && std::abs(gaps[0]-5)<.25);
        }catch(const std::runtime_error& e){
            assert(missing && std::string(e.what()).find(missing==1?"receiving Mac":"this Mac")!=std::string::npos);
        }
    }
    puts("PASS: quiet receiver in room noise, missing receiver and missing reference.");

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
    // A timestamped impulse must leave the laptop and a receiver on different
    // clocks at the same instant, including positive Bluetooth compensation.
    for(int source:{44100,48000})for(int receiver:{44100,48000})for(int offset:{0,180,-90}){
        auto sender=std::make_unique<Player>(source);
        auto network=std::make_unique<relay::Feed>();
        auto sink=std::make_unique<relay::Playout>();
        network->enable(true); network->silent=false;
        sender->outputs=1; sender->feed=network.get();sender->gain=1;
        sender->desired=frames(offset/1000.,source);sender->delay.reset(sender->desired);
        sender->buffer.reset(frames(relay::leadTime,source));
        sink->gain=1;sink->volume=1;
        float input[1024]{},output[1024]{};
        AudioBufferList src={1,{{2,sizeof(input),input}}},dest={1,{{2,sizeof(output),output}}};
        input[200]=0.9;input[201]=-0.7;
        int local=-1,remote=-1;
        for(int pos=0;pos<source;pos+=512){
            sender->render(&src,&dest,10+double(pos)/source);
            input[200]=input[201]=0;
            for(int i=0;i<512;i++)if(output[i*2]>.5)local=pos+i;
            while(auto b=network->next()){
                assert(sink->accept(b,b->size(),123.45));
                network->pop();
            }
        }
        sink->render(133.45,receiver,receiver,[&](int i,int c,float v){
            if(c==0 && v>.35)remote=i;
        });
        assert(local==100+frames(relay::leadTime,source)+std::max(0,sender->desired.load()));
        assert(remote>=0 && std::abs(double(remote)/receiver-double(local)/source)<.00005);
        assert(!sender->bad);
        network->put(1,source,32,[](int,int){return .7f;});
        network->enable(false);network->enable(true);
        assert(!network->next());
        relay::Block bad{};
        assert(!sink->accept(&bad,0,0));
        bad.count=2048;bad.rate=source;
        assert(!sink->accept(&bad,sizeof(bad),0));
        bad.count=1;bad.when=NAN;
        assert(!sink->accept(&bad,bad.size(),0));
        bad.when=20;bad.pcm[0][0]=30000;
        assert(sink->accept(&bad,bad.size(),0));
        sink->render(25,receiver,100,[](int,int,float sample){assert(sample==0);});
    }
    puts("PASS: Wi-Fi timestamps, sample-rate conversion, buffer alignment, stale and malformed blocks.");
    for(int src:{44100,48000})for(int dst:{44100,48000}){
        auto sink=std::make_unique<relay::Playout>();
        sink->volume=sink->gain=1;
        relay::Block block{};
        int cursor=0,clicks=0,zeros=0,total=0;
        double worst=0,last=0,rms=0;
        const double origin=81312.370240;
        for(int pos=0;pos<dst*20;pos+=256){
            while(cursor/double(src)<pos/double(dst)+.25){
                const int frames=256;
                block.when=origin+cursor/double(src)*(1.+62e-6);
                block.rate=src;block.count=frames;
                for(int i=0;i<frames;i++)for(int c=0;c<2;c++)
                    block.pcm[i][c]=int16_t((.43+.31*sin(2*M_PI*440*(cursor+i)/src))*32767);
                double shift=.00015*sin(floor(cursor/(.5*src))*1.2);
                assert(sink->accept(&block,block.size(),shift));
                cursor+=frames;
            }
            sink->render(origin+pos/double(dst),dst,256,[&](int i,int c,float sample){
                if(c)return;
                if(pos>dst/2){
                    double step=std::abs(sample-last);
                    worst=std::max(worst,step);
                    if(step>.05)clicks++;
                    if(sample<.01)zeros++;
                    total++;
                    rms+=sample*sample;
                }
                last=sample;
            });
        }
        assert(clicks==0 && zeros==0 && worst<.025 && std::sqrt(rms/total)>.47);
    }
    puts("PASS: continuous host audio over clock corrections and 62 ppm drift at 44.1 / 48 kHz.");
    // Capture a burst of 30 ms late or missing blocks and verify that
    // interpolation never joins unrelated edges or repeats stale samples.
    {
        auto sink=std::make_unique<relay::Playout>();
        sink->volume=sink->gain=1;
        relay::Block b{};
        b.rate=48000;b.count=480;
        for(int part:{0,1,5,6}){
            b.when=1+part*.010;
            for(auto& pair:b.pcm)pair[0]=pair[1]=part<2?24000:-24000;
            assert(sink->accept(&b,b.size(),0));
        }
        float prev=0;
        sink->render(1,48000,3840,[&](int i,int c,float value){
            if(c)return;
            assert(std::abs(value-prev)<.02f);
            if(i>=960 && i<2400)assert(value==0);
            if(i==2700)assert(value<-.70f);
            prev=value;
        });
        float data[6]={1,1,1,1,1,1};
        AudioBufferList list={1,{{2,sizeof(data),data}}};
        silenceBuffers(&list);
        for(float v:data)assert(v==0);
    }
    puts("PASS: silent underruns, smooth fades on both edges and invalid output clearing.");
    // All guests receive the same host frames with independent monotonic
    // clocks, rate error and network bursts. Compare playback positions
    // against the host, including the most negative allowed timing trim.
    {
        constexpr int sourceRate=48000;
        constexpr int seconds=18;
        constexpr double trims[]={-.150,-.017,.031,.150};
        constexpr double clocks[]={-19.0,42.3,364.0,-210.7};
        constexpr double skew[]={-.000080,.000062,.000090,-.000048};
        double worstSpread=0;
        std::array<std::array<double,seconds>,4> heard{};
        for(int guest=0;guest<4;guest++){
            auto sink=std::make_unique<relay::Playout>();
            sink->volume=sink->gain=1;
            int sent=0;
            int rate=guest%2 ? 48000:44100;
            double realRate=rate*(1+skew[guest]);
            auto start=1500.+clocks[guest];
            for(int pos=0;pos<seconds*realRate;pos+=256){
                double elapsed=pos/realRate;
                while(true){
                    double t=sent/double(sourceRate);
                    double lag=std::fmod(t+.17*guest,1.5)<.1?.162:.014;
                    if(t+lag>elapsed)break;
                    relay::Block b{};
                    b.rate=sourceRate;b.count=480;
                    b.when=1500+t+relay::leadTime;
                    // A pulse every second, including pulses crossing a packet boundary.
                    for(int j=0;j<480;j++)if((sent+j+20)%sourceRate<120)b.pcm[j][0]=20000;
                    double estimate=clocks[guest]+.00018*std::sin(guest+t*2);
                    assert(sink->accept(&b,b.size(),estimate+trims[guest]));
                    sent+=480;
                }
                sink->render(start+elapsed,rate,256,[&](int i,int c,float v){
                    if(c || v<.3)return;
                    double observed=(pos+i)/realRate-trims[guest]-relay::leadTime;
                    int id=int(std::round(observed));
                    if(id>0 && id<seconds && !heard[guest][id])heard[guest][id]=observed;
                });
            }
        }
        for(int id=1;id<seconds;id++){
            double lo=id,hi=id;
            for(auto& guest:heard){
                assert(guest[id]!=0);
                lo=std::min(lo,guest[id]);
                hi=std::max(hi,guest[id]);
            }
            worstSpread=std::max(worstSpread,hi-lo);
        }
        assert(worstSpread<.001);
        printf("PASS: four simulated guest clocks, 162 ms bursts and ±150 ms trims. Worst timing error %.3f ms.\n",worstSpread*1000);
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
