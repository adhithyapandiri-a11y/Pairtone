import Cocoa
import SwiftUI
import AVFoundation
import ServiceManagement
import Sparkle

enum PanelMode {case speakers,send,receive}

final class Model: ObservableObject {
    let listener=ReceiverModel()
    @Published private(set) var mode:PanelMode = .speakers
    func selectMode(_ next:PanelMode){
        guard next != mode,!listener.active,!busy else{return}
        if next == .receive {skipCheck()}
        mode=next
        if next == .receive {listener.detail=""}
        listener.browse(next == .receive && !active && rooms.members.isEmpty && !rooms.inviting)
    }
    func endRoom(){
        guard !busy else{return}
        stopSharing()
        rooms.finish()
    }
    func startListening(){
        guard mode == .receive,!sleeping,!active,!busy,!rooms.live,!listener.active else{return}
        guard !rooms.inviting,rooms.members.isEmpty else{return}
        listener.start()
    }
    let rooms=Rooms()
    var localOnly:Bool {selected==OutputChoice.builtIn}
    private var shareAfterOpen=false
    func startSharing(){
        guard mode == .send,!listener.active,rooms.readyToShare,!busy else{return}
        error=""
        result=""
        skipCheck()
        if active {rooms.share(engine.feed,mix);return}
        shareAfterOpen=true
        start(calibrate:false)
    }
    func stopSharing(){
        result=""
        shareAfterOpen=false
        rooms.share(nil,mix)
        // Keep local volume under Pairtone control if Wi-Fi drops. Releasing
        // the tap here could jump straight to the hardware volume.
    }
    @Published private(set) var outputs=BluetoothOutputs()
    var devices:[[String:String]] {outputs.stereo}
    @Published private(set) var inputError=""
    func scanOutputs(){
        let next=BluetoothOutputs(PTEngine.devices())
        if outputs != next {
            outputs=next
            inputError=""
        }
    }
    func useMacMicrophone(for uid:String){
        guard !busy,!sleeping,outputs.unavailable.contains(where:{$0.id==uid && $0.usesMic}) else{return}
        inputError=PTEngine.useBuiltInMic(for:uid) ? "" : "Check the microphone in Sound settings → Input."
        rescan()
    }
    @Published var selected = ""
    @Published var active = false { didSet {syncKeys()} }
    @Published var stage = 0 { didSet {syncKeys()} }
    @Published var keyMode:KeyMode = .inactive
    @Published var useKeys = true {
        didSet {prefs.set(useKeys,forKey:"useVolumeKeys");syncKeys()}
    }
    private let keys=KeyRouter()
    var showLevel:((Mix)->Void)?
    private var linked:Fader?
    func syncKeys(){
        guard !busy else{return}
        let previous=linked
        var incoming:HardwareLevel?
        var mode=KeyMode.inactive
        if active && useKeys {
            (mode,incoming)=keys.sync(bluetooth:localOnly ? nil:selected,saved:HardwareLevel(mix))
        }else{keys.stop()}
        linked=keys.output?.lane
        if keyMode != mode {keyMode=mode}
        if let value=incoming,value != HardwareLevel(mix) {
            updateMix(fromSystem:true) {levels in
                levels.set(.master,value.level)
                if levels.muted(.master) != value.muted {levels.toggle(.master)}
            }
        }else if previous != linked {applyMix()}
    }
    func adjustMaster(_ key:VolumeKey){
        guard active && !busy && useKeys && !selected.isEmpty else{return}
        updateMix {$0.handleMasterKey(key)}
        showLevel?(mix)
    }
    @Published var offset = 0.0
    @Published private(set) var mix = Mix()
    private let masterKey="sharedMaster.v1"
    private func loadMix(_ uid:String)->Mix {
        Mix(profile:prefs.dictionary(forKey:"mix."+uid) as? [String:Int],
            shared:prefs.dictionary(forKey:masterKey) as? [String:Int],
            localOnly:uid==OutputChoice.builtIn)
    }
    private func applyMix(){
        if rooms.live {rooms.share(engine.feed,mix)}
        engine.setMacGain(mix.gain(.mac,linked:linked), bluetoothGain:mix.gain(.bluetooth,linked:linked))
    }
    private func updateMix(fromSystem:Bool=false,_ change:(inout Mix)->Void){
        guard !busy && !selected.isEmpty else{return}
        var next=mix
        change(&next)
        if !fromSystem && HardwareLevel(next) != HardwareLevel(mix) {
            keys.write(HardwareLevel(next))
            linked=keys.output?.lane
        }
        mix=next
        applyMix()
        prefs.set(next.sharedMaster,forKey:masterKey)
        prefs.set(next.saved.filter{next.sharedMaster[$0.key]==nil},forKey:"mix."+selected)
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
    @Published var hasPlayback = false
    @Published var permission = false
    @Published var cancelling = false
    @Published var autoID = ""
    @Published var autoName = ""
    @Published var verify = true
    @Published var canCheckForUpdates = false
    var checkForUpdates: () -> Void = {}
    var updateHint: String? {
        if busy || countdown > 0 {return "Wait for speaker setup to finish before updating."}
        if listener.active || rooms.live || rooms.inviting || !rooms.members.isEmpty {
            return "Leave or end the room before updating."
        }
        if active && hasPlayback {return "Pause playback before updating."}
        return nil
    }
    @Published var login = false
    @Published var countdown = 0
    @Published var loginIssue = ""
    private var policy = AutoSync()
    private var upgrading = false
    private var clock:Double { ProcessInfo.processInfo.systemUptime }
    var pinned:Bool { !autoID.isEmpty && (localOnly || selected.isEmpty || selected == autoID) }
    var targetLabel:String { (localOnly || selected.isEmpty) ? (autoName.isEmpty ? "speaker" : autoName) : name }
    var showCountdown: () -> Void = {}
    func configure() {
        listener.onChange={ [weak self] in self?.onChange() }
        rooms.lostPeer={ [weak self] in self?.cancel() }
        rooms.empty={ [weak self] in self?.stopSharing() }
        keys.onKey = { [weak self] key in self?.adjustMaster(key) }
        useKeys=prefs.object(forKey:"useVolumeKeys") as? Bool ?? true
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
        guard !busy, !enabled || (!selected.isEmpty && !localOnly) else{return}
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
        shareAfterOpen=false
        listener.stop()
        rooms.finish()
        if stage==3 || stage==4 || checkingGroup {cancel()}
        if active && !busy {stop()}
        policy.disconnected()
        countdown=0
    }
    func wake(){
        sleeping=false
        if mode == .receive {listener.browse(true)}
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
    @Published private var scanning=false
    @Published private var showScanResult=false
    var scanStatus:String {scanning ? "Checking Bluetooth…" : showScanResult ? outputs.summary : ""}
    private var scanID=0
    func rescan(){
        guard !busy,!sleeping else{return}
        refresh()
        scanID+=1
        let id=scanID
        scanning=true
        // A newly connected device can take a moment to publish stereo audio.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.65){[weak self] in
            guard let self,self.scanID==id else{return}
            self.refresh()
            self.scanning=false
            self.showScanResult=true
            DispatchQueue.main.asyncAfter(deadline:.now()+2){[weak self] in
                if self?.scanID==id {self?.showScanResult=false}
            }
        }
    }
    func addSpeaker(_ uid:String){
        guard active,localOnly,mode == .speakers,!busy,!sleeping,!rooms.live else{return}
        guard !engine.hasAudio() else{hasPlayback=true;return}
        scanOutputs()
        guard devices.contains(where:{$0["uid"]==uid}) else{return}
        let currentLink=linked
        let old=mix, next=loadMix(uid), delay=prefs.double(forKey:"offset."+uid)
        skipCheck()
        policy.manual()
        error=""
        result=""
        permission=false
        stage=2
        queue.async {
            let outcome=SpeakerTransition.add(uid,delay:delay,next:next,previous:old){id,ms,levels in
                self.engine.stop()
                self.engine.setOffset(ms)
                self.engine.setMacGain(levels.gain(.mac,linked:currentLink),bluetoothGain:levels.gain(.bluetooth,linked:currentLink))
                return self.engine.start(id)
            }
            DispatchQueue.main.async {
                switch outcome {
                case .added:
                    self.selected=uid
                    self.offset=delay
                    self.mix=next
                    self.prefs.set(uid,forKey:"speaker")
                case .restored(let reason):
                    self.error=reason+" Mac speakers are still on."
                case .stopped(let reason):
                    self.active=false
                    self.error=reason
                }
                self.stage=0
                self.onChange()
                if self.sleeping && self.active {self.stop()}
            }
        }
    }
    func refresh(){
        guard !sleeping && !busy else{return}
        let now=clock
        scanOutputs()
        let found=devices
        let target = !autoID.isEmpty && found.contains(where:{$0["uid"] == autoID})
        if !target {
            upgrading=false
            policy.disconnected()
            if countdown>0 {countdown=0}
        }
        if active {
            if (!localOnly && !found.contains(where:{$0["uid"] == selected})) || !engine.healthy(){
                if target && selected == autoID {policy.retry(now:now)}
                stop(target ? "Audio changed. Waiting for stereo output." : "")
                return
            }
            let audible=engine.hasAudio()
            if hasPlayback != audible {hasPlayback=audible}
        } else {
            let next=OutputChoice.idle(devices:found.compactMap{$0["uid"]},current:selected,
                                       pinned:autoID,last:prefs.string(forKey:"speaker") ?? "")
            if selected != next {choose(next)}
        }
        guard mode != .receive,!listener.active,target && (!active || selected == autoID) else{return}
        let action=policy.tick(now:now,present:true,active:active,audio:hasPlayback,verify:verify,upgrading:upgrading)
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
        if !uid.isEmpty && !localOnly { prefs.set(uid,forKey:"speaker") }
        offset = localOnly ? 0 : prefs.double(forKey:key)
        mix=loadMix(uid)
        if prefs.object(forKey:masterKey)==nil {prefs.set(mix.sharedMaster,forKey:masterKey)}
        applyMix()
        result = ""
        error = ""
        permission = false
    }
    func adjust(_ ms:Double){
        guard !busy,!localOnly,!selected.isEmpty else{return}
        skipCheck()
        offset = min(500,max(-500,ms))
        engine.setOffset(offset)
        prefs.set(offset,forKey:key)
        result = ""
    }
    func start(calibrate:Bool,automatic:Bool=false){
        guard mode != .receive,!listener.active,!sleeping,!busy else{return}
        if active && !calibrate {return}
        if selected.isEmpty {choose(OutputChoice.builtIn)}
        if calibrate && (localOnly || rooms.live || !mix.canMeasure) {return}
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
        let alreadyActive = active, uid = localOnly ? "" : selected, ms = localOnly ? 0 : offset
        queue.async {
            if !alreadyActive {
                self.engine.setOffset(ms)
                if let reason = self.engine.start(uid) {
                    DispatchQueue.main.async {
                        self.shareAfterOpen=false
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
                    if self.shareAfterOpen {
                        self.shareAfterOpen=false
                        if self.rooms.readyToShare {self.rooms.share(self.engine.feed,self.mix)}
                        else {self.error="Receiver disconnected. Local audio is still on."}
                    }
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
                    self.hasPlayback = false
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
    private var checkID=UUID()
    var checkingGroup:Bool { (6...8).contains(stage) }
    var groupTitle:String {
        if cancelling {return "Cancelling…"}
        switch stage {
        case 6:return "Waiting for microphone…"
        case 7:return "Measuring all Macs…"
        case 8:return "Checking the correction…"
        default:return "Measure all Macs"
        }
    }
    func measureGroup(){
        guard mode == .send,active,!busy,rooms.live,!sleeping else{return}
        error=""
        result=""
        guard rooms.canMeasure,mix.gain(.mac)>0 else{
            error="Admit or remove pending guests, stop guest sharing and unmute all outputs."
            return
        }
        guard !engine.hasAudio(),!PTEngine.microphoneBusy() else{
            error="Pause playback and close other microphone apps before measuring."
            return
        }
        cancelling=false
        let id=UUID()
        checkID=id
        let peers=rooms.members.map{$0.id}
        stage=6
        AVCaptureDevice.requestAccess(for:.audio){[weak self] granted in
            DispatchQueue.main.async {
                guard let self,self.checkID==id,self.stage==6 else{return}
                guard granted else{
                    self.finishGroup("Allow microphone access for Pairtone in Privacy & Security.")
                    return
                }
                guard self.rooms.canMeasure,self.rooms.members.map({$0.id})==peers,
                      !self.sleeping,self.engine.healthy(),!self.engine.hasAudio() else{
                    self.finishGroup("Playback or the group changed. Pause audio and try again.")
                    return
                }
                self.rooms.beginCheck()
                self.engine.prepareGroup()
                self.groupPass(peers.count,verify:false)
            }
        }
    }
    private func groupPass(_ count:Int,verify:Bool){
        stage=verify ? 8 : 7
        queue.async {
            let issue=self.engine.groupPass(Int32(count))
            let gaps=self.engine.gaps().map{$0.doubleValue}
            DispatchQueue.main.async {
                guard !self.cancelling,!self.sleeping,self.rooms.canMeasure,
                      self.rooms.members.count==count else{
                    self.finishGroup("Measurement interrupted. Previous timing restored.")
                    return
                }
                if let issue {self.finishGroup(issue+" Previous timing restored.");return}
                if verify {
                    guard GroupResult.verified(gaps,expected:count) else{
                        self.finishGroup("The check exceeded 6 ms. Previous timing restored.")
                        return
                    }
                    self.finishGroup(nil,gaps)
                }else if self.rooms.applyCheck(gaps) {
                    self.groupPass(count,verify:true)
                }else{
                    self.finishGroup("Correction exceeds 150 ms. Previous timing restored.")
                }
            }
        }
    }
    private func finishGroup(_ issue:String?,_ gaps:[Double]?=nil){
        rooms.finishCheck(gaps)
        error=issue ?? ""
        if let gaps {
            result=String(format:"Largest gap at this Mac’s microphone · %.1f ms",GroupResult.spread(gaps))
        }
        cancelling=false
        stage=0
        if sleeping && active {stop()}
    }
    func cancel(){
        if stage==6 {checkID=UUID();finishGroup("Measurement cancelled.");return}
        guard stage == 3 || stage == 4 || checkingGroup else{return}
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
        rooms.share(nil,mix)
        stage = 5
        queue.async {
            self.engine.stop()
            DispatchQueue.main.async {
                self.active = false
                if self.mode == .receive && !self.sleeping && !self.rooms.inviting && self.rooms.members.isEmpty {
                    self.listener.browse(true)
                }
                self.hasPlayback = false
                self.error = reason
                self.result = ""
                self.stage = 0
                self.onChange()
            }
        }
    }
    func shutdown(){
        listener.stop()
        rooms.finish()
        keys.stop()
        if stage == 3 || stage == 4 || checkingGroup {engine.cancel()}
        queue.sync {engine.stop()}
    }
}

private final class GlassPanel: NSPanel {
    override var canBecomeKey:Bool {true}
    private var outsideClick:Any?
    func watchOutsideClicks(){
        guard outsideClick==nil else{return}
        // A global mouse monitor only sees other apps. Leave clicks inside
        // Pairtone (including the menu bar button and device menus) alone.
        outsideClick=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown]){ [weak self] _ in
            self?.orderOut(nil)
        }
    }
    override func orderOut(_ sender:Any?){
        if let monitor=outsideClick {NSEvent.removeMonitor(monitor);outsideClick=nil}
        super.orderOut(sender)
    }
    override func cancelOperation(_ sender:Any?) {orderOut(nil)}
    override func sendEvent(_ event:NSEvent) {
        // Let the title area move the panel, leaving all controls interactive.
        if event.type == .leftMouseDown {
            let p = event.locationInWindow
            if p.x >= 12 && p.x < 188 && frame.height-p.y < 59 {
                performDrag(with:event)
                return
            }
        }
        super.sendEvent(event)
    }
}

private final class GlassHost: NSHostingView<Content> {
    var resized:(()->Void)?
    private var pending=false
    override func invalidateIntrinsicContentSize(){
        super.invalidateIntrinsicContentSize()
        guard !pending,resized != nil else{return}
        pending=true
        DispatchQueue.main.async { [weak self] in
            self?.pending=false
            self?.resized?()
        }
    }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
}

final class AppDelegate:NSObject,NSApplicationDelegate {
    let model = Model()
    private lazy var updates = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
    )
    private lazy var feedback=FeedbackPanel()
    var status:NSStatusItem!
    fileprivate var window:GlassPanel!
    var timer:Timer?
    var transient = false
    var dismissAt:Double?
    func applicationDidResignActive(_ notification:Notification){
        if window?.isVisible==true {window.orderOut(nil)}
    }
    func applicationDidFinishLaunching(_ notification:Notification){
        let first = !UserDefaults.standard.bool(forKey:"configured.v2")
        model.configure()
        updates.updater.publisher(for: \.canCheckForUpdates).assign(to: &model.$canCheckForUpdates)
        model.checkForUpdates = { [weak self] in
            guard let self, self.model.updateHint == nil, self.updates.updater.canCheckForUpdates else {return}
            self.window.orderOut(nil)
            NSApp.activate(ignoringOtherApps: true)
            self.updates.checkForUpdates(nil)
        }
        if CommandLine.arguments.contains("--resume-local") {
            model.choose(OutputChoice.builtIn)
            model.scanOutputs()
        }else{model.refresh()}
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        status.button?.target = self
        status.button?.action = #selector(toggle)
        model.onChange = { [weak self] in self?.updateIcon() }
        updateIcon()
        let host = GlassHost(rootView:Content(m:model,rooms:model.rooms,listener:model.listener,dismiss:{[weak self] in self?.window.orderOut(nil)}))
        host.sizingOptions = [.intrinsicContentSize]
        window = GlassPanel(contentRect:NSRect(x:0,y:0,width:392,height:600),
                            styleMask:[.borderless],backing:.buffered,defer:false)
        window.isOpaque=false
        window.backgroundColor=NSColor.black.withAlphaComponent(0.02)
        window.hasShadow=false
        window.isReleasedWhenClosed=false
        window.hidesOnDeactivate=false
        window.isFloatingPanel=true
        window.level = .floating
        window.title="Pairtone"
        window.appearance=NSAppearance(named:.darkAqua)
        model.showLevel = { [weak self] mix in
            guard let self,!self.window.isVisible else{return}
            self.feedback.show(mix)
        }
        let scroll=NSScrollView()
        scroll.drawsBackground=false
        scroll.hasVerticalScroller=true
        scroll.autohidesScrollers=true
        scroll.scrollerStyle = .overlay
        scroll.documentView=host
        window.contentView=scroll
        host.resized={ [weak self] in self?.fitPanel() }
        fitPanel()
        model.showCountdown = { [weak self] in
            guard let self, !self.window.isVisible else{return}
            if self.model.hasPlayback {return}
            self.transient=true
            self.dismissAt=nil
            self.show(activate:false)
        }
        let events = NSWorkspace.shared.notificationCenter
        events.addObserver(self,selector:#selector(sleeping),name:NSWorkspace.willSleepNotification,object:nil)
        events.addObserver(self,selector:#selector(waking),name:NSWorkspace.didWakeNotification,object:nil)
        if first || CommandLine.arguments.contains("--show") {show()}
        if (CommandLine.arguments.contains("--resume-audio") || CommandLine.arguments.contains("--resume-local")) && !model.selected.isEmpty {
            model.start(calibrate:false)
        }
        let volumeTimer=Timer(timeInterval:0.08,repeats:true){[weak self] _ in
            if let self,self.model.active && self.model.useKeys {self.model.syncKeys()}
        }
        volumeTimer.tolerance=0.02
        RunLoop.main.add(volumeTimer,forMode:.common)
        let refreshTimer = Timer(timeInterval:0.7,repeats:true){[weak self] _ in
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
            if self.window.isVisible {self.fitPanel()}
        }
        timer=refreshTimer
        RunLoop.main.add(refreshTimer,forMode:.common)
    }
    private var lastMode:PanelMode?
    private func fitPanel(){
        guard let scroll=window.contentView as? NSScrollView,
              let host=scroll.documentView as? GlassHost else{return}
        let height=ceil(host.fittingSize.height)
        let screen=window.screen ?? status.button?.window?.screen ?? NSScreen.main
        let limit=screen.map{$0.visibleFrame.height-14} ?? height
        let visible=min(height,limit)
        let size=NSSize(width:392,height:height)
        if host.frame.size != size {host.setFrameSize(size)}
        if window.frame.height != visible {
            var f=window.frame
            let top=window.frame.maxY
            f.size=NSSize(width:392,height:visible)
            f.origin.y=max(top-visible,(screen?.visibleFrame.minY ?? 0)+7)
            window.setFrame(f,display:true)
        }
        if lastMode != model.mode {
            lastMode=model.mode
            scroll.contentView.scroll(to:.zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
    func updateIcon(){
        let listening=model.listener.active
        let symbol=model.listener.contributing ? "waveform.circle.fill":listening ? "hifispeaker.fill" : model.active ? "waveform.circle.fill":"waveform"
        status.button?.image = NSImage(systemSymbolName:symbol,accessibilityDescription:"Pairtone")
        status.button?.toolTip = model.listener.contributing ? "Pairtone · Sharing this Mac’s audio":listening ? "Pairtone · "+model.listener.state.rawValue : "Pairtone"
    }
    @objc func sleeping(){model.willSleep()}
    @objc func waking(){model.wake()}
    func show(activate:Bool=true){
        if let button = status.button,let bar = button.window,let screen = bar.screen {
            let frame=screen.visibleFrame
            window.setFrameTopLeftPoint(NSPoint(x:max(frame.minX+5,min(frame.maxX-399,bar.frame.midX-196)),y:frame.maxY-7))
        }else{window.center()}
        lastMode=nil
        fitPanel()
        if activate {
            transient=false
            NSApp.activate(ignoringOtherApps:true)
            window.makeKeyAndOrderFront(nil)
        } else {window.orderFrontRegardless()}
        window.watchOutsideClicks()
    }
    @objc func toggle(){if window.isVisible{window.orderOut(nil)}else{model.refresh();show()}}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{model.refresh();show();return true}
    func applicationWillTerminate(_ notification:Notification){model.shutdown()}
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
