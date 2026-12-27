import Cocoa
import SwiftUI
import AVFoundation
import ServiceManagement

private let mint = Color(red:0.45, green:0.94, blue:0.80)
private let muted = Color(red:0.69, green:0.74, blue:0.78)
private let ink = Color(red:0.06, green:0.085, blue:0.105)
private let panel = Color(red:0.105, green:0.135, blue:0.165)

final class Model: ObservableObject {
    @Published var devices = [[String:String]]()
    @Published var selected = ""
    @Published var active = false
    @Published var stage = 0
    @Published var offset = 0.0
    @Published private(set) var mix = Mix()
    private var volumeKey:String { "mix." + selected }
    private func applyMix(){
        engine.setMacGain(mix.gain(.mac), bluetoothGain:mix.gain(.bluetooth))
    }
    private func updateMix(_ change:(inout Mix)->Void){
        guard !busy && !selected.isEmpty else{return}
        var next=mix
        change(&next)
        mix=next
        applyMix()
        prefs.set(next.saved,forKey:volumeKey)
        if !mix.canMeasure {skipCheck()}
    }
    func setLevel(_ fader:Fader, _ level:Int){
        updateMix {$0.set(fader,level)}
    }
    func toggleMute(_ fader:Fader){
        updateMix {$0.toggle(fader)}
    }
    @Published var error = ""
    @Published var result = ""
    @Published var receiving = false
    @Published var permission = false
    @Published var cancelling = false
    @Published var autoID = ""
    @Published var autoName = ""
    @Published var verify = true
    @Published var login = false
    @Published var countdown = 0
    @Published var loginIssue = ""
    private var policy = AutoSync()
    private var upgrading = false
    private var clock:Double { ProcessInfo.processInfo.systemUptime }
    var pinned:Bool { !autoID.isEmpty && (selected.isEmpty || selected == autoID) }
    var targetLabel:String { selected.isEmpty ? (autoName.isEmpty ? "speaker" : autoName) : name }
    var showCountdown: () -> Void = {}
    func configure() {
        let first = !prefs.bool(forKey:"configured.v2")
        upgrading = first || CommandLine.arguments.contains("--restore")
        verify = prefs.object(forKey:"autoCheck") as? Bool ?? true
        autoID = prefs.string(forKey:"autoSpeaker") ?? ""
        autoName = prefs.string(forKey:"autoName") ?? ""
        if first {
            if let uid = prefs.string(forKey:"speaker"), prefs.object(forKey:"offset."+uid) != nil {
                autoID = uid
                autoName = PTEngine.devices().first(where:{$0["uid"] == uid})?["name"] ?? "saved speaker"
                storeAuto()
            }
            prefs.set(true,forKey:"configured.v2")
        }
        login = SMAppService.mainApp.status == .enabled
        if first && !autoID.isEmpty && SMAppService.mainApp.status == .notRegistered { setLogin(true) }
    }
    func setLogin(_ enabled:Bool) {
        loginIssue = ""
        do {
            if enabled {try SMAppService.mainApp.register()}
            else {try SMAppService.mainApp.unregister()}
        } catch {loginIssue = "Check Login Items in System Settings."}
        login = SMAppService.mainApp.status == .enabled
        if SMAppService.mainApp.status == .requiresApproval {loginIssue = "Allow Pairtone in Login Items."}
    }
    private func storeAuto(){
        prefs.set(autoID,forKey:"autoSpeaker")
        prefs.set(autoName,forKey:"autoName")
    }
    func setAutomatic(_ enabled:Bool){
        guard !busy else{return}
        skipCheck()
        autoID = enabled ? selected : ""
        autoName = enabled ? name : ""
        storeAuto()
        policy.disconnected()
        if active {policy.manual()}
    }
    func setVerify(_ enabled:Bool){
        verify = enabled
        prefs.set(enabled,forKey:"autoCheck")
        if !enabled {skipCheck()}
    }
    func skipCheck(){
        policy.skip()
        if countdown>0 { countdown=0; result="Using saved timing." }
    }
    private var sleeping = false
    func willSleep(){
        sleeping=true
        if stage==3 || stage==4 {cancel()}
        if active && !busy {stop()}
        policy.disconnected()
        countdown=0
    }
    func wake(){
        sleeping=false
        policy.disconnected()
        countdown=0
        refresh()
    }
    var onChange: () -> Void = {}
    private let engine = PTEngine()
    private let queue = DispatchQueue(label:"local.pairtone.audio",qos:.userInitiated)
    private let prefs = UserDefaults.standard
    private var key:String { "offset." + selected }
    var saved:Bool { !selected.isEmpty && prefs.object(forKey:key) != nil }
    var name:String { devices.first(where:{$0["uid"] == selected})?["name"] ?? "No speaker connected" }
    var busy:Bool { stage != 0 }
    var title:String {
        if cancelling {return "Stopping…"}
        switch stage {
        case 1: return "Waiting for microphone access…"
        case 2: return "Opening audio…"
        case 3: return "1 of 2   Measuring the gap…"
        case 4: return "2 of 2   Checking the result…"
        case 5: return "Stopping…"
        default: return saved ? "Measure again" : "Measure & sync"
        }
    }
    func refresh(){
        guard !sleeping && !busy else{return}
        let now=clock
        let found = PTEngine.devices()
        if devices != found { devices = found }
        let target = !autoID.isEmpty && found.contains(where:{$0["uid"] == autoID})
        if !target {
            upgrading=false
            policy.disconnected()
            if countdown>0 {countdown=0}
        }
        if active {
            if !found.contains(where:{$0["uid"] == selected}) || !engine.healthy(){
                if target && selected == autoID {policy.retry(now:now)}
                stop(target ? "Audio changed. Waiting for stereo output." : "")
                return
            }
            let audible=engine.hasAudio()
            if receiving != audible {receiving=audible}
        } else if !found.contains(where:{$0["uid"] == selected}) {
            let last = prefs.string(forKey:"speaker") ?? ""
            let next = target ? autoID : (found.contains(where:{$0["uid"] == last}) ? last : found.first?["uid"] ?? "")
            if selected != next { choose(next) }
        }
        guard target && (!active || selected == autoID) else{return}
        let action=policy.tick(now:now,present:true,active:active,audio:receiving,verify:verify,upgrading:upgrading)
        upgrading=false
        if let deadline=policy.checkAt {
            let seconds=max(1,Int(ceil(deadline-now)))
            if countdown != seconds {countdown=seconds}
        } else if countdown != 0 {countdown=0}
        switch action {
        case .connect:
            if selected != autoID {choose(autoID)}
            start(calibrate:false,automatic:true)
        case .check:
            if engine.hasAudio() || PTEngine.microphoneBusy() || AVCaptureDevice.authorizationStatus(for:.audio) == .denied || AVCaptureDevice.authorizationStatus(for:.audio) == .restricted {
                result = "Automatic check skipped. Using stored timing."
            } else {start(calibrate:true,automatic:true)}
        case .useSaved:
            result="Playback kept on the saved timing."
        case .idle: break
        }
    }
    func choose(_ uid:String){
        guard !active && !busy else{return}
        selected = uid
        if !uid.isEmpty { prefs.set(uid,forKey:"speaker") }
        offset = prefs.double(forKey:key)
        mix = Mix(saved:prefs.dictionary(forKey:volumeKey) as? [String:Int] ?? [:])
        applyMix()
        result = ""
        error = ""
        permission = false
    }
    func adjust(_ ms:Double){
        guard !busy && !selected.isEmpty else{return}
        skipCheck()
        offset = min(500,max(-500,ms))
        engine.setOffset(offset)
        prefs.set(offset,forKey:key)
        result = ""
    }
    func start(calibrate:Bool,automatic:Bool=false){
        guard !busy && !selected.isEmpty else{return}
        if calibrate && !mix.canMeasure {return}
        if !automatic { policy.manual();countdown=0 }
        error = ""
        result = ""
        permission = false
        cancelling = false
        if calibrate {
            stage = 1
            AVCaptureDevice.requestAccess(for:.audio) { allowed in
                DispatchQueue.main.async {
                    if allowed {
                        if automatic && (!self.engine.healthy() || self.engine.hasAudio()) {
                            self.stage=0
                            self.result="Using saved timing."
                        } else {self.open(true,automatic:automatic)}
                    }
                    else {
                        self.stage = 0
                        self.error = "Allow Microphone access in Privacy & Security, then try again."
                        self.permission = true
                    }
                }
            }
        } else { open(false,automatic:automatic) }
    }
    private func open(_ calibrate:Bool,automatic:Bool) {
        stage = 2
        let alreadyActive = active, uid = selected, ms = offset
        queue.async {
            if !alreadyActive {
                self.engine.setOffset(ms)
                if let reason = self.engine.start(uid) {
                    DispatchQueue.main.async {
                        self.error = reason
                        self.permission = true
                        if automatic {self.policy.retry(now:self.clock)}
                        self.stage = 0
                    }
                    return
                }
            }
            DispatchQueue.main.async {
                self.active = true
                self.onChange()
                if !calibrate {
                    self.stage = 0
                    if automatic {
                        self.policy.opened(now:self.clock,verify:self.verify && self.mix.canMeasure)
                        self.result = self.saved ? "Saved timing applied for " + self.name + "." : "Connected to " + self.name + "."
                        if self.policy.checkAt != nil && !self.engine.hasAudio() {
                            self.countdown=6
                            self.showCountdown()
                        }
                    }
                }
            }
            guard calibrate else{return}
            let reason = self.engine.measure { step in
                DispatchQueue.main.async { self.stage = step == 1 ? 3 : 4 }
            }
            let final = self.engine.offset(), residual = abs(self.engine.residual())
            if reason != nil && !alreadyActive {self.engine.stop()}
            DispatchQueue.main.async {
                self.stage = 0
                self.cancelling = false
                if let reason {
                    self.error = reason
                    self.receiving = false
                    self.active = alreadyActive
                } else {
                    self.offset = final
                    self.prefs.set(final,forKey:self.key)
                    self.result = String(format:"Checked at the Mac microphone  ·  %.1f ms apart",residual)
                }
                self.onChange()
            }
        }
    }
    func cancel(){
        guard stage == 3 || stage == 4 else{return}
        cancelling = true
        engine.cancel()
    }
    func manualStop(){
        policy.manual()
        countdown=0
        stop()
    }
    func stop(_ reason:String = ""){
        guard active && !busy else{return}
        stage = 5
        queue.async {
            self.engine.stop()
            DispatchQueue.main.async {
                self.active = false
                self.receiving = false
                self.error = reason
                self.result = ""
                self.stage = 0
                self.onChange()
            }
        }
    }
    func shutdown(){
        if stage == 3 || stage == 4 {engine.cancel()}
        queue.sync {engine.stop()}
    }
}

struct Meter: View {
    let offset:Double
    let busy:Bool
    var body:some View {
        Canvas { ctx,size in
            let center = size.width/2
            for n in -22...22 {
                let x = center + CGFloat(n)*size.width/46
                let h:CGFloat = n == 0 ? 28 : (n%5 == 0 ? 15:7)
                let used = Double(n)*offset > 0 && abs(Double(n)) <= abs(offset)*22/500
                ctx.fill(Path(roundedRect:CGRect(x:x-1,y:(size.height-h)/2,width:2,height:h),cornerRadius:1),
                         with:.color(n == 0 ? .white : used ? mint:.white.opacity(0.25)))
            }
            let x = center + offset/500 * 22*size.width/46
            ctx.fill(Path(roundedRect:CGRect(x:x-2,y:1,width:4,height:size.height-2),cornerRadius:2),with:.color(mint))
        }.frame(height:32).opacity(busy ? 0.35:1)
    }
}

struct Content: View {
    @ObservedObject var m:Model
    func device(_ icon:String,_ name:String,_ ms:Double)->some View {
        HStack(spacing:11){
            Image(systemName:icon).font(.system(size:17)).foregroundStyle(mint).frame(width:23)
            Text(name).lineLimit(1).font(.system(size:14,weight:.medium))
            Spacer()
            Text(ms > 0.049 ? String(format:"+%.1f ms",ms):"0 ms").monospacedDigit().foregroundStyle(muted)
        }.frame(height:27)
    }
    func level(_ fader:Fader,_ title:String)->some View {
        let volume=m.mix.level(fader)
        let silenced=m.mix.muted(fader)
        let icon = silenced ? "speaker.slash.fill" : volume==0 ? "speaker.fill" : volume<35 ? "speaker.wave.1.fill" : volume<70 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        let action = (silenced ? "Unmute " : "Mute ")+title
        return HStack(spacing:8){
            Button { m.toggleMute(fader) } label:{
                Image(systemName:icon).frame(width:24,height:22).contentShape(Rectangle())
                    .foregroundStyle(silenced ? Color.orange : mint)
            }.buttonStyle(.plain).help(action).accessibilityLabel(action)
            Slider(value:Binding(get:{Double(m.mix.level(fader))},set:{m.setLevel(fader,Int($0.rounded()))}),in:0...100) {
                Text(title+" volume")
            }.labelsHidden().controlSize(.small).tint(silenced ? muted : mint)
                .accessibilityValue("\(volume) percent").help("Adjust "+title+" in Pairtone")
            Text("\(volume)%").font(.system(size:12,weight:.medium).monospacedDigit())
                .foregroundStyle(silenced ? Color.orange : muted).frame(width:38,alignment:.trailing)
        }.disabled(m.busy || m.selected.isEmpty)
    }
    func step(_ delta:Double)->some View {
        Button {m.adjust(m.offset.rounded()+delta)} label:{
            Image(systemName:delta > 0 ? "plus":"minus").font(.system(size:13,weight:.semibold))
                .frame(width:32,height:30).background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain).help(delta > 0 ? "Delay the Mac by 1 ms":"Delay Bluetooth by 1 ms")
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack(spacing:10){
                Image(systemName:"waveform").font(.system(size:22,weight:.semibold)).foregroundStyle(mint)
                Text("Pairtone").font(.system(size:22,weight:.semibold,design:.rounded))
                Spacer()
                Text(m.active ? (m.mix.gain(.mac)==0 && m.mix.gain(.bluetooth)==0 ? "Muted" : m.receiving ? "Playing":"On"):"Off").foregroundStyle(m.active ? mint:muted)
                Toggle("Route audio",isOn:Binding(get:{m.active},set:{ if $0 {m.start(calibrate:false)} else {m.manualStop()} }))
                    .toggleStyle(.switch).labelsHidden().tint(mint).disabled(m.busy || m.selected.isEmpty)
            }
            VStack(spacing:7){
                HStack {
                    Text("Master volume").fontWeight(.semibold)
                    Spacer()
                    level(.master,"Master")
                }
                Divider()
                device("laptopcomputer","MacBook Air Speakers",max(0,m.offset))
                level(.mac,"MacBook speakers")
                if m.devices.count > 1 {
                    Menu { ForEach(m.devices.indices,id:\.self){i in
                        Button(m.devices[i]["name"] ?? ""){m.choose(m.devices[i]["uid"] ?? "")}
                    }} label:{device("hifispeaker",m.name,max(0,-m.offset))}.disabled(m.active || m.busy)
                } else {device("hifispeaker",m.name,max(0,-m.offset))}
                level(.bluetooth,m.name)
            }.padding(.horizontal,15).padding(.vertical,12).background(panel,in:RoundedRectangle(cornerRadius:15))
            VStack(spacing:10){
                HStack{
                    Text("Timing adjustment").fontWeight(.medium)
                    Spacer()
                    Button("Reset"){m.adjust(0)}.buttonStyle(.plain).foregroundStyle(mint).disabled(m.offset==0)
                }
                HStack(spacing:9){
                    step(-1)
                    Meter(offset:m.offset,busy:m.busy).contentShape(Rectangle())
                        .overlay(GeometryReader{g in Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{v in
                            m.adjust(((v.location.x/g.size.width - 0.5)*1000*46/44).rounded())
                        })}).accessibilityLabel("Timing offset, \(Int(m.offset)) milliseconds")
                    step(1)
                }
                HStack{
                    Text("Delay Bluetooth")
                    Spacer()
                    Text("Delay Mac")
                }.font(.system(size:12)).foregroundStyle(muted)
            }.disabled(m.busy || m.selected.isEmpty)
            VStack(alignment:.leading,spacing:9) {
                Toggle("Auto-sync " + m.targetLabel,isOn:Binding(get:{m.pinned},set:{m.setAutomatic($0)}))
                    .disabled(m.busy || (m.selected.isEmpty && !m.pinned))
                if m.pinned {
                    Toggle("Check with tones on reconnect",isOn:Binding(get:{m.verify},set:{m.setVerify($0)}))
                        .disabled(m.busy)
                }
                Toggle("Open at login",isOn:Binding(get:{m.login},set:{m.setLogin($0)}))
                if !m.loginIssue.isEmpty {
                    Button(m.loginIssue){SMAppService.openSystemSettingsLoginItems()}
                        .foregroundStyle(.orange).buttonStyle(.plain)
                }
            }.toggleStyle(.switch).controlSize(.small).tint(mint).font(.system(size:13))
            Divider()
            VStack(alignment:.leading,spacing:11){
                if m.countdown>0 {
                    HStack {
                        Text("12 tones in \(m.countdown)s · Mac microphone")
                        Spacer()
                        Button("Skip test"){m.skipCheck()}.foregroundStyle(mint).buttonStyle(.plain)
                    }
                } else if !m.error.isEmpty {
                    Text(m.error).foregroundStyle(Color.orange)
                } else if m.selected.isEmpty {
                    Text(m.pinned ? "Waiting for " + m.autoName + " to reconnect." : "Connect a stereo Bluetooth speaker in System Settings to begin.")
                } else if !m.mix.canMeasure {
                    Text("Both speakers and the master volume must be audible to measure timing.").foregroundStyle(Color.orange)
                } else if m.busy && m.stage >= 3 && m.stage <= 4 {
                    Text("Keep the room quiet and both speakers still. Pairtone is listening for the test tones.")
                } else if !m.result.isEmpty {
                    Label(m.result,systemImage:"checkmark.circle.fill").foregroundStyle(mint)
                } else {
                    Text("Pause media before measuring. The Mac microphone listens for 12 tones over 13 seconds.")
                }
                Button {
                    if m.busy {m.cancel()} else {m.start(calibrate:true)}
                } label:{
                    HStack(spacing:8){
                        if m.busy {ProgressView().controlSize(.small).colorScheme(.light)}
                        else {Image(systemName:"waveform.badge.mic")}
                        Text(m.title)
                        if (m.stage == 3 || m.stage == 4) && !m.cancelling {Text("Cancel").font(.caption)}
                    }.font(.system(size:14,weight:.semibold)).frame(maxWidth:.infinity,minHeight:43)
                    .foregroundStyle(ink).background(mint,in:RoundedRectangle(cornerRadius:12))
                }.buttonStyle(.plain).disabled(m.selected.isEmpty || !m.mix.canMeasure || (m.busy && m.stage != 3 && m.stage != 4) || m.cancelling)
                if m.permission {
                    Button("Open Privacy & Security") {
                        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!)
                    }.foregroundStyle(mint).buttonStyle(.plain)
                }
                Text(m.stage == 3 || m.stage == 4 ? "The microphone turns off after the test. Audio stays on this Mac." : m.active && !m.busy ? (m.receiving ? "Routing system audio locally. Switch off to stop." : "Waiting for audio. If music is playing, check System Audio Recording access.") : "Switch on routing to hear these levels. Your Mac’s volume settings stay unchanged.")
                    .font(.system(size:12)).foregroundStyle(muted)
            }.foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            HStack{
                Button("Sound settings"){
                    NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
                }
                Spacer()
                Button("Quit Pairtone"){NSApp.terminate(nil)}.keyboardShortcut("q")
            }.buttonStyle(.plain).foregroundStyle(muted).font(.system(size:12))
        }.padding(20).frame(width:390).background(ink).foregroundStyle(Color.white).preferredColorScheme(.dark)
    }
}
final class AppDelegate:NSObject,NSApplicationDelegate {
    let model = Model()
    var status:NSStatusItem!
    var window:NSPanel!
    var timer:Timer?
    var transient = false
    var dismissAt:Double?
    func applicationDidFinishLaunching(_ notification:Notification){
        let first = !UserDefaults.standard.bool(forKey:"configured.v2")
        model.configure()
        model.refresh()
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        status.button?.target = self
        status.button?.action = #selector(toggle)
        model.onChange = { [weak self] in self?.updateIcon() }
        updateIcon()
        let host = NSHostingController(rootView:Content(m:model))
        host.sizingOptions = [.preferredContentSize]
        window = NSPanel(contentRect:NSRect(x:0,y:0,width:390,height:500),styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        window.level = .floating
        window.title = "Pairtone"
        for b in [NSWindow.ButtonType.closeButton,.zoomButton,.miniaturizeButton] {window.standardWindowButton(b)?.isHidden = b != .closeButton}
        window.contentViewController = host
        window.setContentSize(host.view.fittingSize)
        model.showCountdown = { [weak self] in
            guard let self, !self.window.isVisible else{return}
            if self.model.receiving {return}
            self.transient=true
            self.dismissAt=nil
            self.show(activate:false)
        }
        let events = NSWorkspace.shared.notificationCenter
        events.addObserver(self,selector:#selector(sleeping),name:NSWorkspace.willSleepNotification,object:nil)
        events.addObserver(self,selector:#selector(waking),name:NSWorkspace.didWakeNotification,object:nil)
        if first || CommandLine.arguments.contains("--show") {show()}
        timer = Timer.scheduledTimer(withTimeInterval:0.7,repeats:true){[weak self] _ in
            guard let self else{return}
            if self.model.active || self.window.isVisible || !self.model.autoID.isEmpty {self.model.refresh()}
            if self.transient {
                if self.window.isKeyWindow || !self.window.isVisible { self.transient=false }
                else if self.model.countdown==0 && !self.model.busy {
                    let now=ProcessInfo.processInfo.systemUptime
                    if self.dismissAt == nil {self.dismissAt=now+3}
                    if let due=self.dismissAt,now>due {self.window.orderOut(nil);self.transient=false}
                }
            }
            let size = host.view.fittingSize
            if abs(self.window.frame.height-size.height)>1 {
                var f=self.window.frame
                f.origin.y+=f.height-size.height
                f.size=size
                self.window.setFrame(f,display:true)
            }
        }
    }
    func updateIcon(){
        status.button?.image = NSImage(systemSymbolName:model.active ? "waveform.circle.fill":"waveform",accessibilityDescription:"Pairtone")
        status.button?.toolTip = "Pairtone"
    }
    @objc func sleeping(){model.willSleep()}
    @objc func waking(){model.wake()}
    func show(activate:Bool=true){
        if let button = status.button,let bar = button.window,let screen = bar.screen {
            let frame=screen.visibleFrame
            window.setFrameTopLeftPoint(NSPoint(x:max(frame.minX+5,min(frame.maxX-397,bar.frame.midX-195)),y:frame.maxY-7))
        }else{window.center()}
        if activate {
            transient=false
            NSApp.activate(ignoringOtherApps:true)
            window.makeKeyAndOrderFront(nil)
        } else {window.orderFrontRegardless()}
    }
    @objc func toggle(){if window.isVisible{window.orderOut(nil)}else{model.refresh();show()}}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{show();return true}
    func applicationWillTerminate(_ notification:Notification){model.shutdown()}
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
