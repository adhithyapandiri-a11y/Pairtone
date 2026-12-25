import Foundation

@main struct Tests {
    static func main(){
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
