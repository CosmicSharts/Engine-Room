//  Knowledge.swift
//  What common processes are for, in plain words, and which family of macOS work they belong to.

import Foundation

enum Knowledge {
    struct Entry { let family: String; let text: String }

    static let other = "macOS services"
    static let widgets = "Widgets and extensions"

    static let glyphs: [String: String] = [
        "Spotlight indexing": "magnifyingglass", "Time Machine": "clock.arrow.circlepath", "Photos library": "photo.on.rectangle", "iCloud": "icloud",
        "Security": "lock.shield", "Sound": "speaker.wave.2", "Bluetooth": "dot.radiowaves.left.and.right", "Wi-Fi": "wifi", "Network services": "network",
        "Power and heat": "bolt", "Logs and reports": "doc.text", "Software Update": "arrow.down.circle", "App Store": "bag", "Notifications": "bell",
        "AirDrop and Handoff": "arrow.left.arrow.right", "AirPlay": "airplayvideo", "Messages and calls": "message", "Siri and suggestions": "waveform",
        "Apple Intelligence": "sparkles", "Apple Account": "person.crop.circle", "Calendar and contacts": "calendar", "Maps and location": "location",
        "Find My": "location.circle", "Graphics and video": "film", "Files and disks": "internaldrive", "File sharing": "externaldrive.connected.to.line.below",
        "Accessibility": "accessibility", "Keyboard and text": "keyboard", "Printing": "printer", "iPhone and iPad": "iphone", "Wallpaper": "photo",
        "Fonts": "textformat", "Rosetta": "arrow.triangle.2.circlepath", "Background transfers": "arrow.up.arrow.down", "Drivers": "cpu", "Remote access": "rectangle.on.rectangle",
        "Mail": "envelope", "Home": "house", "Game controllers": "gamecontroller", "Shortcuts": "square.stack.3d.up", "Managed Mac": "building.2",
        widgets: "square.grid.2x2", other: "gearshape",
    ]

    static let table: [String: Entry] = {
        var d: [String: Entry] = [:]
        for line in raw.split(separator: "\n") {
            let p = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            guard p.count == 3 else { continue }
            for name in p[0].split(separator: ",") { d[String(name)] = Entry(family: String(p[1]), text: String(p[2])) }
        }
        return d
    }()

    /// The one-line summary from a process's own manual page, if it has one.
    static func manual(_ name: String) -> String? {
        guard !name.contains("/") else { return nil }
        for (dir, ext) in [("man8", "8"), ("man1", "1"), ("man7", "7")] {
            guard let d = FileManager.default.contents(atPath: "/usr/share/man/\(dir)/\(name).\(ext)") else { continue }
            for line in String(decoding: d.prefix(6000), as: UTF8.self).split(separator: "\n") where line.hasPrefix(".Nd ") {
                let s = line.dropFirst(4).replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "\\-", with: "-").trimmingCharacters(in: .whitespaces)
                return s.isEmpty || s.contains("\\") ? nil : "Its manual page says: " + s + (s.hasSuffix(".") ? "" : ".")
            }
        }
        return nil
    }

    // name(s) | family | description. An empty family means it is important enough to stand on its own.
    private static let raw = """
    kernel_task||The core of macOS: drivers, memory compression, file systems and file sharing. It always runs and cannot be quit.
    launchd||The first process to start. It launches the other background services and restarts the ones that stop.
    WindowServer||Draws every window on every display. It works harder with many windows, large screens and constant movement.
    Finder||Shows your files, folders and desktop.
    Dock||Runs the Dock, Mission Control and the app switcher.
    loginwindow|macOS services|Looks after your login session, the lock screen and the Force Quit window.
    mds|Spotlight indexing|Runs Spotlight. It notices changed files and hands them to its workers to be read.
    mds_stores|Spotlight indexing|Writes the Spotlight index. Expect it to be busy after large file changes, then to go quiet.
    mdworker,mdworker_shared|Spotlight indexing|Reads files so that Spotlight can search inside them. Several run at once, and they come and go.
    mdbulkimport,mdwrite|Spotlight indexing|Adds files to the Spotlight index.
    corespotlightd|Spotlight indexing|Indexes what apps offer to Spotlight, such as messages, mail and notes.
    spotlightknowledged,spotlightknowledged.updater,spotlightknowledged.importer|Spotlight indexing|Prepares what Spotlight knows about your content.
    managedcorespotlightd|Spotlight indexing|Indexes what work-managed apps offer to Spotlight.
    backupd|Time Machine|Makes Time Machine backups.
    backupd-helper|Time Machine|Starts Time Machine when a backup is due.
    photoanalysisd|Photos library|Looks through your photo library for people, places and things, mostly while the Mac is idle.
    photolibraryd|Photos library|Keeps the database behind your photo library.
    mediaanalysisd|Photos library|Analyses photos and videos so they can be searched.
    cloudphotod|iCloud|Syncs your photo library with iCloud.
    bird|iCloud|Keeps iCloud Drive in step with your other devices.
    cloudd|iCloud|Moves apps' data to and from iCloud.
    com.apple.CloudDocs.iCloudDriveFileProvider|iCloud|Shows iCloud Drive in the Finder.
    syncdefaultsd|iCloud|Syncs apps' preferences through iCloud.
    fileproviderd|iCloud|Connects cloud drives, such as iCloud Drive and Dropbox, to the Finder.
    nsurlsessiond|Background transfers|Carries on with downloads and uploads that apps have handed to macOS.
    trustd,trustdFileHelper|Security|Checks the certificates behind secure connections.
    syspolicyd|Security|Gatekeeper. It checks apps before they open for the first time.
    XprotectService|Security|Scans apps for known malware when they open.
    xprotectd,XProtectBridgeService,XProtect,XprotectBehaviorService|Security|Part of Apple's built-in malware protection.
    amfid|Security|Checks that code is properly signed before it may run.
    tccd|Security|Remembers which apps may use your camera, microphone, screen and files.
    secd|Security|Keeps your passwords and keys, and syncs them through iCloud Keychain.
    securityd,securityd_system|Security|Guards keychains and encryption keys.
    TrustedPeersHelper|Security|Helps your devices trust each other for iCloud Keychain.
    authd|Security|Handles requests for administrator permission.
    coreauthd|Security|Handles Touch ID and password prompts.
    biometrickitd|Security|Talks to the Touch ID sensor.
    ctkd,ctkahp|Security|Works with smart cards and security keys.
    sandboxd|Security|Notes when an app tries to step outside its sandbox.
    endpointsecurityd|Security|Passes system events to security software.
    socketfilterfw|Security|The macOS application firewall.
    com.apple.CodeSigningHelper|Security|Checks code signatures for apps.
    cryptexd|Security|Looks after sealed system add-ons, such as rapid security updates.
    coreaudiod|Sound|Runs all sound in and out of the Mac.
    audiomxd,audioaccessoryd,historicalaudiod|Sound|Helps macOS manage sound and audio devices.
    AudioComponentRegistrar|Sound|Keeps a list of the audio plug-ins on this Mac.
    bluetoothd|Bluetooth|Runs Bluetooth.
    BTLEServer,BTLEServerAgent,IOUserBluetoothSerialDriver|Bluetooth|Handles Bluetooth accessories.
    airportd|Wi-Fi|Runs Wi-Fi.
    WiFiAgent,WirelessRadioManagerd|Wi-Fi|Helps run Wi-Fi.
    wifip2pd|Wi-Fi|Runs direct Wi-Fi links between devices, which AirDrop and AirPlay use.
    wifivelocityd|Wi-Fi|Gathers Wi-Fi diagnostics.
    mDNSResponder|Network services|Looks up internet names and finds devices on your local network.
    mDNSResponderHelper|Network services|Helps the name lookup service.
    configd|Network services|Keeps network settings right as connections change.
    symptomsd|Network services|Watches the health of your network connections.
    netbiosd|Network services|Finds Windows computers on the local network.
    nehelper,neagent,nesessionmanager,networkserviceproxy|Network services|Supports VPNs, Private Relay and network filters.
    apsd|Network services|Receives push notifications from Apple.
    InternetSharing|Network services|Shares this Mac's internet connection with other devices.
    powerd|Power and heat|Decides when the Mac sleeps and wakes.
    thermalmonitord|Power and heat|Watches temperatures and slows things down if the Mac gets too hot.
    PerfPowerServices,PerfPowerTelemetryClientRegistrationService|Power and heat|Records how apps use energy.
    PowerUIAgent,PowerChime|Power and heat|Shows battery messages and plays the charging sound.
    logd,logd_helper|Logs and reports|Collects the log messages of every process.
    syslogd|Logs and reports|Keeps the older style of system log.
    diagnosticd|Logs and reports|Streams log messages to tools such as Console.
    ReportCrash|Logs and reports|Writes a report when an app crashes.
    ReportMemoryException|Logs and reports|Writes a report when a process uses too much memory.
    spindump|Logs and reports|Writes a report when an app stops responding.
    analyticsd,osanalyticshelper,SubmitDiagInfo,CrashReporterSupportHelper,ecosystemanalyticsd,cloudtelemetryd|Logs and reports|Prepares diagnostic reports, and sends them to Apple if you agreed to that.
    systemstats|Logs and reports|Records long-term figures on energy and performance.
    sysmond|macOS services|Supplies process figures to Activity Monitor.
    softwareupdated|Software Update|Looks for macOS updates and installs them.
    mobileassetd,com.apple.MobileAsset.DownloadService.Builtin|Software Update|Downloads system files on demand, such as voices, dictionaries and models.
    SoftwareUpdateSubscriber,MobileDeviceUpdater|Software Update|Helps with software updates.
    installd,system_installd|Software Update|Installs packages and apps.
    appstoreagent,storedownloadd,commerce|App Store|Handles App Store purchases, downloads and updates.
    amsaccountsd,amsengagementd|App Store|Signs you in to Apple's stores.
    cfprefsd|macOS services|Reads and saves the preferences of every app.
    distnoted|macOS services|Passes notices between apps.
    notifyd|macOS services|Passes simple signals between processes.
    lsd,launchservicesd,coreservicesd|macOS services|Knows which apps are installed and which one opens each kind of file.
    iconservicesagent,iconservicesd|macOS services|Draws and stores the icons of apps and files.
    opendirectoryd|macOS services|Looks up users, groups and passwords.
    dasd|macOS services|Decides when background jobs may run.
    UserEventAgent|macOS services|Starts background jobs when something happens, such as a network change.
    runningboardd|macOS services|Tracks running apps and what each may do in the background.
    backgroundtaskmanagementd,BackgroundTaskManagementAgent|macOS services|Keeps track of login items and background helpers.
    containermanagerd,containermanagerd_system|macOS services|Looks after the private folders of sandboxed apps.
    talagentd|macOS services|Remembers windows so apps can reopen where you left off.
    hidd|macOS services|Handles the keyboard, mouse and trackpad.
    watchdogd|macOS services|Restarts the Mac if it ever hangs.
    timed|macOS services|Keeps the clock right.
    pboard|macOS services|Holds what you copy and cut.
    usernoted,usernotificationsd,UserNotificationCenter|Notifications|Delivers notifications.
    NotificationCenter|Notifications|Shows notifications and widgets.
    donotdisturbd|Notifications|Runs Focus.
    ControlCenter,MenuBarAgent,SystemUIServer|macOS services|Shows the menu bar and Control Center.
    WindowManager|macOS services|Runs Stage Manager and window tiling.
    sharingd|AirDrop and Handoff|Runs AirDrop, Handoff and the Share menu.
    rapportd|AirDrop and Handoff|Connects this Mac with your Apple devices nearby.
    useractivityd|AirDrop and Handoff|Hands what you are doing from one device to another.
    UniversalControl|AirDrop and Handoff|Lets one mouse and keyboard work across your Mac and iPad.
    SidecarRelay|AirDrop and Handoff|Uses an iPad as a second display.
    AirDrop,AirDropUI,ContinuityCaptureAgent|AirDrop and Handoff|Works with your other Apple devices.
    AirPlayXPCHelper,AirPlayUIAgent,AirPlay Receiver|AirPlay|Sends sound and pictures to AirPlay devices, or receives them.
    identityservicesd|Messages and calls|Signs this Mac in to iMessage and FaceTime.
    imagent|Messages and calls|Receives iMessages, even while Messages is closed.
    callservicesd|Messages and calls|Handles phone and FaceTime calls.
    avconferenced|Messages and calls|Carries the sound and picture of FaceTime calls.
    CommCenter|Messages and calls|Handles calls and texts that go through your iPhone.
    maild|Mail|Fetches mail in the background.
    assistantd,Siri,SiriNCService,siriknowledged,assistant_service|Siri and suggestions|Runs Siri.
    corespeechd,corespeechd_system|Siri and suggestions|Listens for Siri and handles speech.
    suggestd|Siri and suggestions|Finds contacts and events in your messages and mail.
    knowledge-agent,coreduetd,contextstored,ContextStoreAgent,biomed,BiomeAgent|Siri and suggestions|Learns how you use your devices so macOS can make suggestions.
    duetexpertd|Siri and suggestions|Predicts which app or action you may want next.
    siriactionsd,Shortcuts Events,ShortcutsViewService|Shortcuts|Runs your shortcuts and automations.
    modelmanagerd,modelcatalogd,generativeexperiencesd,intelligenceflowd,TGOnDeviceInferenceProviderService,PrivateMLClientInferenceProviderService|Apple Intelligence|Loads and runs Apple's own AI models.
    akd,accountsd,cdpd|Apple Account|Keeps you signed in to your Apple Account and other accounts.
    calaccessd|Calendar and contacts|Gives apps access to your calendars.
    remindd|Calendar and contacts|Keeps and syncs your reminders.
    contactsd|Calendar and contacts|Gives apps access to your contacts.
    passd,nfcd|Apple Account|Runs Wallet and Apple Pay.
    homed|Home|Keeps in touch with your smart home accessories.
    com.apple.geod,geod|Maps and location|Fetches map data for apps.
    locationd,CoreLocationAgent|Maps and location|Works out where this Mac is, for the apps you allow.
    routined|Maps and location|Learns the places you visit often.
    searchpartyd,searchpartyuseragent|Find My|Helps find lost devices nearby.
    ANECompilerService,aned|Graphics and video|Prepares AI models for the Neural Engine.
    MTLCompilerService|Graphics and video|Compiles graphics code for apps.
    VTDecoderXPCService|Graphics and video|Decodes video for apps.
    VTEncoderXPCService|Graphics and video|Encodes video for apps.
    CVMServer|Graphics and video|Compiles and stores older graphics code.
    replayd|Graphics and video|Records and shares the screen for apps.
    corebrightnessd|Graphics and video|Runs display brightness, Night Shift and True Tone.
    cameracaptured,appleh16camerad,VDCAssistant,UVCAssistant|Graphics and video|Runs the camera.
    mediaremoted,mediaremoteagent|Sound|Knows what is playing, and answers the media keys.
    fseventsd|Files and disks|Keeps a journal of changed files for Spotlight, Time Machine and other apps.
    diskarbitrationd|Files and disks|Mounts and unmounts disks.
    diskimagesiod,hdiejectd|Files and disks|Opens disk images.
    apfsd|Files and disks|Looks after APFS disks.
    fskitd|Files and disks|Runs file systems that live outside the kernel.
    filecoordinationd|Files and disks|Stops two apps from writing to the same file at once.
    revisiond|Files and disks|Keeps earlier versions of your documents.
    storagekitd|Files and disks|Carries out disk operations for Disk Utility and other tools.
    smbd|File sharing|Shares this Mac's files with other computers.
    NetAuthSysAgent,NetAuthAgent|File sharing|Signs in to file servers.
    automountd,autofsd|File sharing|Connects to network folders when they are needed.
    screensharingd,ARDAgent,remotemanagementd|Remote access|Lets other computers see or manage this Mac.
    sshd,sshd-session|Remote access|Someone signed in to this Mac from another computer over SSH.
    universalaccessd,AXVisualSupportAgent,AccessibilityUIServer,axassetsd|Accessibility|Runs accessibility features such as Zoom and VoiceOver.
    TextInputMenuAgent,TextInputSwitcher,imklaunchagent,keyboardservicesd,CursorUIViewService|Keyboard and text|Handles keyboard layouts and text entry.
    AppleSpell|Keyboard and text|Checks spelling and grammar.
    cupsd|Printing|Runs printers and print queues.
    usbmuxd|iPhone and iPad|Talks to iPhones and iPads connected by cable.
    AMPDeviceDiscoveryAgent,AMPDevicesAgent|iPhone and iPad|Finds and syncs iPhones and iPads.
    WallpaperAgent|Wallpaper|Draws the desktop picture.
    WallpaperAerialsExtension|Wallpaper|Plays the moving landscape wallpapers.
    com.apple.AmbientDisplayAgent|Wallpaper|Runs the screen saver and the display while the Mac is idle.
    chronod|Widgets and extensions|Keeps widgets up to date.
    pkd|Widgets and extensions|Keeps track of app extensions.
    fontd,fontworker|Fonts|Supplies fonts to apps.
    oahd,oahd-helper|Rosetta|Translates apps made for Intel Macs so they run on Apple silicon.
    gamecontrollerd,gamecontrolleragentd,GameControllerConfigService|Game controllers|Handles game controllers.
    gamepolicyd,GamePolicyAgent|Game controllers|Runs Game Mode.
    kernelmanagerd|Drivers|Loads drivers.
    com.apple.AppleUserHIDDrivers,com.apple.DriverKit-IOUserDockChannelSerial|Drivers|A hardware driver that runs outside the kernel.
    mdmclient,dmd,ManagedClient|Managed Mac|Applies settings from an organisation, if one manages this Mac.
    WebContent,com.apple.WebKit.WebContent||Draws a web page for Safari or another app that shows web content.
    com.apple.WebKit.Networking||Fetches web pages for Safari or another app that shows web content.
    com.apple.WebKit.GPU||Draws graphics and video for web pages.
    ffmpeg||Converts, cuts and encodes video and sound.
    ffprobe||Reads the details of video and sound files.
    ollama||Runs AI models on this Mac.
    qemu-system-aarch64,qemu-system-x86_64,qemu-system-aarch64-headless||Runs a virtual machine.
    adb||Talks to Android phones and tablets.
    git||Version control for code and files.
    ssh||A secure connection to another computer.
    ssh-agent||Holds your SSH keys while you are logged in.
    rsync||Copies files and keeps folders in step.
    caffeinate||Keeps the Mac awake for as long as it runs.
    sleep||Waits, then ends. Scripts use it to pause.
    du||Adds up how much space folders take.
    GoogleUpdater||Keeps Google's apps up to date.
    chrome_crashpad_handler,crashpad_handler,browser_crashpad_handler||Waits in case its app crashes, so it can write a report.
    claude||Claude Code, a coding assistant.
    codex||Codex, a coding assistant.
    postgres||A database server.
    redis-server||A small, fast database that keeps its data in memory.
    nginx,httpd||A web server.
    esbuild,vite,webpack||Builds web pages for development.
    clang,swiftc,swift-frontend,ld||Compiles code.
    Xcode||Apple's tool for making apps.
    CoreSimulatorService,com.apple.CoreSimulator.CoreSimulatorService,SimulatorTrampoline,simdiskimaged||Runs the iOS Simulator.
    Activity Monitor||Apple's own process viewer.
    """
}
