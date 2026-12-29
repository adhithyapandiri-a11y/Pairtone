import Foundation

@main struct Tests {
    static func main(){
        let quiet=HardwareLevel(30,false),loud=HardwareLevel(90,false),muted=HardwareLevel(80,true)
        precondition(quiet.starting(at:loud)==quiet && loud.starting(at:quiet)==quiet)
        precondition(muted.starting(at:quiet)==HardwareLevel(30,true))
        precondition(loud.starting(at:muted)==muted)
        print("PASS: linking never raises volume or unmutes a device.")
        var direct=Mix()
        direct.set(.master,30)
        direct.set(.mac,65)
        direct.toggle(.bluetooth)
        let original=direct.saved
        direct.handleMasterKey(.mute)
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
        print("PASS: fallback shortcuts, master mute, balance restoration and volume steps.")
        var mix=Mix()
        precondition(mix.gain(.mac)==1 && mix.gain(.bluetooth)==1 && mix.canMeasure)
        mix.set(.master,50)
        mix.set(.mac,40)
        mix.set(.bluetooth,120)
        precondition(mix.gain(.mac)==0.2 && mix.gain(.bluetooth)==0.5)
        precondition(mix.gain(.mac,linked:.mac)==0.4 && mix.gain(.bluetooth,linked:.mac)==0.5)
        precondition(mix.gain(.mac,linked:.bluetooth)==0.2 && mix.gain(.bluetooth,linked:.bluetooth)==1)
        print("PASS: hardware gain applied exactly once on either linked output.")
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
