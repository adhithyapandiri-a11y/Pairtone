import Foundation

@main struct Tests {
    static func main(){
        func key(_ code:Int,_ flags:Int,_ modified:Bool=false)->VolumeKey? {
            VolumeKey.decode(subtype:8,data:(code<<16)|flags,modified:modified)
        }
        precondition(key(0,0xa00) == .step(5))
        precondition(key(1,0xa00) == .step(-5))
        precondition(key(1,0xa01) == .step(-5))
        precondition(key(0,0xb00) == .release && key(1,0xb00) == .release)
        precondition(key(7,0xa00) == .mute && key(7,0xb00) == .release)
        precondition(key(7,0xa01) == .release && key(7,0xa00,true)==nil)
        precondition(key(2,0xa00)==nil && key(0,0xa00,true)==nil)
        var direct=Mix()
        direct.set(.master,30)
        direct.set(.mac,65)
        direct.toggle(.bluetooth)
        let original=direct.saved
        for flag in [0xa00,0xa01,0xa01,0xb00] {direct.handleMasterKey(key(7,flag)!)}
        precondition(direct.muted(.master) && direct.gain(.mac)==0)
        direct.handleMasterKey(.mute)
        precondition(direct.saved==original)
        direct.handleMasterKey(.mute)
        direct.handleMasterKey(.step(-5))
        precondition(direct.muted(.master) && direct.level(.master)==25)
        direct.handleMasterKey(.step(5))
        precondition(direct.saved==original)
        for _ in 0..<80 {direct.handleMasterKey(.step(5))}
        precondition(direct.level(.master)==100)
        for _ in 0..<80 {direct.handleMasterKey(.step(-5))}
        precondition(direct.level(.master)==0 && direct.muted(.bluetooth))
        print("PASS: mute, hold suppression, balance restoration, unmute and rapid volume steps.")
        precondition(VolumeKey.decode(subtype:1,data:0xa00,modified:false)==nil)
        print("PASS: volume up, down, repeat, release and unrelated key pass-through.")
        var mix=Mix()
        precondition(mix.gain(.mac)==1 && mix.gain(.bluetooth)==1 && mix.canMeasure)
        mix.set(.master,50)
        mix.set(.mac,40)
        mix.set(.bluetooth,120)
        precondition(mix.gain(.mac)==0.2 && mix.gain(.bluetooth)==0.5)
        mix.toggle(.mac)
        precondition(mix.gain(.mac)==0 && mix.gain(.bluetooth)==0.5 && !mix.canMeasure)
        mix=Mix(saved:mix.saved)
        mix.toggle(.mac)
        precondition(mix.gain(.mac)==0.2 && mix.canMeasure)
        mix.toggle(.master)
        precondition(mix.gain(.mac)==0 && mix.gain(.bluetooth)==0)
        mix.toggle(.master)
        mix.set(.bluetooth,-1)
        precondition(!mix.canMeasure && mix.gain(.bluetooth)==0 && mix.gain(.mac)==0.2)
        print("PASS: master and independent levels, persistence, mute restoration and bounds.")
        let local=Mix(profile:nil,shared:nil,localOnly:true)
        precondition(local.level(.master)==30)
        var shared=Mix(profile:["master":63,"mac":72],shared:nil,localOnly:false)
        shared.handleMasterKey(.step(-5))
        shared.toggle(.master)
        let bluetooth=Mix(profile:["master":90,"bluetooth":45],shared:shared.sharedMaster,localOnly:false)
        precondition(bluetooth.level(.master)==58 && bluetooth.muted(.master))
        precondition(bluetooth.level(.bluetooth)==45 && bluetooth.gain(.bluetooth)==0)
        let returned=Mix(profile:nil,shared:bluetooth.sharedMaster,localOnly:true)
        precondition(returned.sharedMaster==shared.sharedMaster)
        print("PASS: one master and mute across output changes, with separate speaker balance.")
        for failures in 0...2 {
            var attempts=0
            let outcome=SpeakerTransition.add("bt",delay:166,next:bluetooth,previous:local){uid,offset,levels in
                if attempts==0 {precondition(uid=="bt" && offset==166 && levels==bluetooth)}
                else {precondition(uid.isEmpty && offset==0 && levels==local)}
                attempts+=1
                return attempts<=failures ? "Unavailable":nil
            }
            precondition(attempts==(failures==0 ? 1:2))
            precondition(outcome==[.added,.restored("Unavailable"),.stopped("Unavailable Unavailable")][failures])
        }
        print("PASS: Bluetooth add, Mac-only recovery and failed recovery.")
        let mono=["uid":"bt","name":"Speaker","channels":"1","speakerMic":"yes"]
        let stereo=["uid":"bt","name":"Speaker","channels":"2","speakerMic":"no"]
        let waiting=BluetoothOutputs([mono,["uid":"mic","channels":"0"]])
        precondition(waiting.stereo.isEmpty && waiting.unavailable.count==1)
        precondition(waiting.unavailable.first?.usesMic==true && waiting.summary.contains("Connected"))
        precondition(OutputChoice.idle(devices:waiting.stereo.compactMap{$0["uid"]},current:"bt",
                                      pinned:"bt",last:"bt")==OutputChoice.builtIn)
        let recovered=BluetoothOutputs([stereo])
        precondition(recovered.stereo==[stereo] && recovered.unavailable.isEmpty)
        let mixed=BluetoothOutputs([stereo,["uid":"other","channels":"1","speakerMic":"no"]])
        precondition(mixed.stereo==[stereo] && mixed.unavailable.first?.usesMic==false && mixed.summary=="1 of 2 ready")
        precondition(BluetoothOutputs().summary.contains("No Bluetooth"))
        print("PASS: mono visibility, stereo recovery, microphone action, mixed outputs and empty scans.")
        let mac=OutputChoice.builtIn
        for previous in ["",mac,"disconnected"] {
            precondition(OutputChoice.idle(devices:[],current:previous,pinned:"bt",last:"bt")==mac)
        }
        let speakers=["first","saved","auto"]
        precondition(OutputChoice.idle(devices:speakers,current:mac,pinned:"auto",last:"saved")=="auto")
        precondition(OutputChoice.idle(devices:speakers,current:mac,pinned:"",last:"saved")=="saved")
        precondition(OutputChoice.idle(devices:speakers,current:"first",pinned:"auto",last:"saved")=="first")
        precondition(OutputChoice.idle(devices:speakers,current:mac,pinned:"",last:"")=="first")
        print("PASS: Mac-only startup, stop and retry, Bluetooth disconnection and idle selection.")
        var s = AutoSync()
        func tick(_ n:Double, _ present:Bool=true, _ active:Bool=false, _ audio:Bool=false, _ verify:Bool=true, _ upgrading:Bool=false)->AutoSync.Action {
            s.tick(now:n,present:present,active:active,audio:audio,verify:verify,upgrading:upgrading)
        }
        precondition(tick(0,true,false,false,true,true) == .idle)
        precondition(tick(2) == .connect)
        s.opened(now:2,verify:true)
        precondition(tick(10,true,true) == .idle)
        s.manual()
        precondition(tick(11) == .idle)
        precondition(tick(12,false) == .idle)
        precondition(tick(13) == .idle)
        precondition(tick(15) == .connect)
        s.opened(now:15,verify:true)
        precondition(tick(18,true,true) == .idle)
        precondition(tick(22,true,true) == .check)
        precondition(tick(23,true,true) == .idle)
        for mode in 0...3 {
            s.disconnected()
            precondition(tick(24) == .idle)
            precondition(tick(26) == .connect)
            s.opened(now:26,verify:mode != 0)
            if mode==1 {s.skip()}
            if mode==2 {precondition(tick(28,true,true,true) == .useSaved)}
            if mode==3 {precondition(tick(29,false) == .idle)}
            precondition(tick(36,true,true) == .idle)
        }
        s.disconnected()
        precondition(tick(40) == .idle)
        for n in [42.0,47.0,55.0] {
            precondition(tick(n) == .connect)
            s.retry(now:n)
            precondition(tick(n+1) == .idle)
        }
        precondition(tick(90) == .idle)
        print("PASS: upgrade, manual stop, reconnect, single check, quiet mode, skip, playback, disconnect and bounded retries.")
    }
}
