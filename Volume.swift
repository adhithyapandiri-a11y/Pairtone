import Foundation

enum Fader: String, CaseIterable {
    case master, mac, bluetooth
}

// Percentages represent linear gain relative to the existing hardware level.
// Store the mute flag separately so unmuting restores the user's last balance.
struct Mix: Equatable {
    private var levels: [Fader:Int] = [:]
    private var mutes = Set<Fader>()

    init() {}

    init(saved: [String:Int]) {
        for fader in Fader.allCases {
            set(fader, saved[fader.rawValue] ?? 100)
            if saved[fader.rawValue+".mute"] == 1 {mutes.insert(fader)}
        }
    }
    // Older versions stored the master inside each speaker profile. Adopt
    // the first selected profile once, then share master and mute everywhere.
    init(profile:[String:Int]?, shared:[String:Int]?, localOnly:Bool) {
        var settings=profile ?? [:]
        if profile == nil && localOnly {settings["master"]=30}
        if let shared {
            settings["master"]=shared["master"] ?? settings["master"]
            settings["master.mute"]=shared["master.mute"] ?? settings["master.mute"]
        }
        self.init(saved:settings)
    }
    var sharedMaster:[String:Int] {
        ["master":level(.master),"master.mute":muted(.master) ? 1:0]
    }
    var saved: [String:Int] {
        var values = [String:Int]()
        for fader in Fader.allCases {
            values[fader.rawValue] = level(fader)
            values[fader.rawValue+".mute"] = muted(fader) ? 1 : 0
        }
        return values
    }
    func level(_ fader:Fader) -> Int { levels[fader] ?? 100 }
    func muted(_ fader:Fader) -> Bool { mutes.contains(fader) }
    mutating func set(_ fader:Fader, _ value:Int) {
        levels[fader] = min(100,max(0,value))
    }
    mutating func toggle(_ fader:Fader) {
        if muted(fader) {mutes.remove(fader)} else {mutes.insert(fader)}
    }
    func gain(_ speaker:Fader,linked:Fader?=nil) -> Float {
        if muted(.master) || muted(speaker) {return 0}
        if linked==speaker {return level(.master)==0 ? 0:Float(level(speaker))/100}
        return Float(level(.master)*level(speaker))/10_000
    }
    mutating func handleMasterKey(_ key:VolumeKey) {
        switch key {
        case .mute: toggle(.master)
        case .step(let delta):
            // A downward adjustment should never break an intentional silence.
            if delta>0 && muted(.master) {toggle(.master)}
            set(.master,level(.master)+delta)
        }
    }
    var canMeasure: Bool { gain(.mac)>0 && gain(.bluetooth)>0 }
}
