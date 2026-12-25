import NookCore
import SwiftUI

/// Every setting key in one place. Values live in UserDefaults (`defaults read app.nook.Nook`).
nonisolated enum Pref {
    static let sharedTray = "tray.sharedFolder"
    static let trayShare = "tray.share"                       // Bool: the tray is the same on every device in ClipSync
    static let trayTell = "tray.tell"                         // Bool, on: say when a file arrives from another device

    // General
    static let updates = "general.updates"                    // UpdateMode
    static let onboarded = "general.onboarded"                // Bool: the tour has run
    static let movedHere = "general.movedHere"                // Bool: came from the menu bar folder, and hasn't seen the welcome since
    static let carried = "general.carried"                    // Bool: settings from before 1.6 were moved
    static let reopen = "general.reopen"                      // [selected tile, quit time] if quit while open
    static let loginItem = "general.loginItem"                // Bool: you want Nook at login (macOS's own entry can go stale)
    static let installedAt = "general.installedAt"            // path Nook last ran from (moved: re-point the login item)

    static let notchOpen = "notch.open"                     // hover or click
    static let notchOpening = "notch.opening"                // NotchOpening: pour or bloom
    static let notchNumbers = "notch.numbers"                // Lettering: the notch's numbers and titles
    static let notchCalendar = "notch.calendar"              // Lettering: the date
    static let notchWeight = "notch.weight"                  // LetterWeight
    static let notchScale = "notch.scale"                    // Double 0.85…1.2
    static let notchGlass = "notch.glass"                    // Double 0…1: how clear the glass is
    static let notchHome = "notch.homeTiles"                 // comma-separated HomeTiles, in order
    static let notchHomeSizes = "notch.homeSizes"            // "sky:200,timer:310": widths you changed
    static let notchHomeHeight = "notch.homeHeight"          // Double 170…260; these three are how Home was kept before notchGrid
    static let notchGrid = "notch.homeGrid"                  // "sky:0.6.6,timer:0.9.6": row, width and height in squares (HomeGrid)
    static let notchRows = "notch.homeRows"                  // Double 2…9: how tall Home is, in squares
    static let notchStrip = "notch.strip"                    // the strip's order before All tools; read once, to start the next
    static let notchStripPicks = "notch.stripPicks"          // comma-separated tools in the strip, in your order; "none" for an empty one
    static let notchStripNames = "notch.stripNames"          // Bool: names under its icons
    static let notchStripHidden = "notch.stripHidden"        // tools without a switch of their own that you turned off
    static let notchStripSize = "notch.stripSize"            // Double 28…46: how big its icons are
    static let notchTiles = "notch.tiles"                    // Double 0…0.24: how light tiles are
    static let notchCorners = "notch.corners"                // Double 0.3…1.3: how round they are
    static let notchStart = "notch.start"                    // NotchStart: home or last
    static let notchLooks = "notch.looks"                    // Data: looks you saved
    static let feedSites = "feeds.sites"                     // comma-separated FeedSites, in order
    static let mediaApp = "media.app"                        // MusicApp you used last
    static let musicPlayer = "music.player"                  // MusicPlayer: either, or only one of them
    static let musicUnused = "music.unused"                  // Int minutes: quits a player Nook opened once it has been silent this long
    static let musicVolume = "music.volume"                  // Bool: a volume slider on the Music page
    static let notchType = "notch.type"                      // Bool: takes the keyboard when it opens under the pointer
    static let notchHoverDelay = "notch.hoverDelay"          // Double seconds at the camera before it opens
    static let notchLeaveDistance = "notch.leaveDistance"    // Double points past the edge before it closes
    static let notchLeaveDelay = "notch.leaveDelay"          // Double seconds after the pointer leaves before it closes
    static let notchOpenSpeed = "notch.openSpeed"            // Double 0.5…2, 1 is normal
    static let notchCloseSpeed = "notch.closeSpeed"          // Double 0.5…2, 1 is normal
    static let notchSwipeClose = "notch.swipeClose"          // Bool: two fingers up puts it away
    static let island = "notch.island"                        // activity, always or never
    static let preferIsland = "notch.preferIsland"
    static let islandPosition = "notch.islandPosition"
    static let islandLocked = "notch.islandLocked"
    static let islandShape = "notch.islandShape"
    static let islandMotion = "notch.islandMotion"
    static let speakShow = "speak.show"
    static let wisdomShow = "wisdom.show"
    static let notchActivity = "notch.activity"
    static let notchPlace = "notch.activityPlace"              // below or beside the camera
    static let liveKinds = "live.kinds"                      // comma-separated LiveKinds, in order
    static let liveShape = "live.shape"                      // LiveShape: dot, pill or notch
    static let liveDial = "live.dial"                        // LiveDial: what a timer's or the battery's dot shows
    static let liveMorph = "live.morph"                      // LiveMorph: how they come and go
    static let liveSize = "live.size"                        // Double 0.7…1.2
    static let liveColour = "live.colour"                    // Bool: orange timers and a green battery, or all white
    static let liveSides = "live.sides"                      // "video:left,timer:below": kinds dragged somewhere of their own
    static let liveSide = "live.side"                        // LiveSide: right, left or below
    static let liveTimers = "live.timers"                    // LiveTimers: next, all or chosen
    static let liveSkips = "live.skips"                      // ids of timers hidden by hand, whatever liveTimers says
    static let livePicks = "live.timerPicks"                 // comma-separated timer ids, for chosen
    static let liveCharge = "live.charging"                  // LiveCharge
    static let liveWords = "live.words"                      // LiveWords
    static let liveLead = "live.lead"                        // LiveLead: minutes before a to-do is due
    static let notchLevels = "notch.levels"                  // Bool: volume and brightness by the camera
    static let tips = "tips.on"                              // Bool: for the first days, reminders about what isn't set up
    static let tipsNext = "tips.next"                        // Double: when the next is due, since 1970; 0 is never
    static let tipsShown = "tips.shown"                      // Int
    static let tipsLast = "tips.last"                        // Tip
    static let tipsSeen = "tips.answered"                    // comma-separated Tip
    static let weather = "weather.on"                        // Bool: weather for a place you chose
    static let cleanShow = "clean.show"
    static let inboxAllowed = "inbox.allowed"                 // Bool: macOS let Nook read Mail before
    static let studyFocus = "timer.studyFocus"                // Double seconds; these three are the last session's
    static let studyRest = "timer.studyRest"                  // Double seconds
    static let studyRounds = "timer.studyRounds"              // Int
    static let inboxTab = "inbox.tab"                         // "mail" (first: what came in) or "chats" (writing to people)
    static let chatHistory = "inbox.chatHistory"              // Bool: read recent conversations in Messages (needs Full Disk Access)
    static let chatDirect = "inbox.sendDirectly"              // Bool: send through Messages without opening it
    static let syncOn = "clipsync.on"                        // Bool: ClipSync is connected to Nook
    static let clipSyncKeep = "clipboard.syncKeep"            // Bool: reconnect to the paired Mac
    static let clipSyncUnused = "clipboard.syncUnused"        // Int minutes without a copy before it turns itself off, 0 never
    static let syncClipboard = "clipsync.clipboard"           // Bool: turning ClipSync on also turned Clipboard on, so off turns it off again
    static let syncKept = "clipsync.kept"                     // Bool: two Nooks were paired when it was turned off, and are again when it's back
    static let syncRest = "clipsync.rest"                     // Int minutes with no device around before ClipSync rests, 0 never
    static let shortcutNotch = "shortcut.notch"

    // Mirror (camera), off until you turn it on
    static let mirrorShow = "mirror.show"                     // Bool
    static let mirrorFlip = "mirror.flip"                     // Bool: flipped like a real mirror
    static let mirrorSaveTo = "mirror.saveTo"                 // MirrorSaveTo: where the save button puts photos

    // Clipboard history
    static let feedsShow = "feeds.show"
    static let inboxShow = "inbox.show"
    static let miniCastShow = "miniCastShow"
    static let flickShow = "flick.show"
    static let flickGiven = "flick.given"                     // String: which Flick Nook last put in place, on Windows
    static let flickReopen = "flick.reopen"                   // Bool: it was open when Nook updated them both
    static let flickPlace = "flick.place"                     // FlickPlace
    static let flickUnused = "flick.unused"                   // Int minutes before Nook quits it, 0 never
    static let tandemOn = "tandem.on"                         // Bool: the switch. It stays as you left it, also after a restart or an update
    static let tandemBefore = "tandem.before"                 // Bool: turned on by hand once, so a command may do it too
    static let tandemUnused = "tandem.unused"                 // Int minutes without use before it rests, 0 never
    static let tandemOurs = "tandem.ours"                     // Bool: Nook 2.0 left the Tandem of that time running
    static let tandemSeen = "tandem.seen"                     // Data: the devices it last knew
    static let tandemOpened = "tandem.opened"                 // comma-separated ids of devices opened here before, which open straight away
    static let clipboardShow = "clipboard.show"               // Bool: the tile, and watching for copies
    static let clipboardWatch = "clipboard.watch"             // ClipboardWatch
    static let clipboardKeep = "clipboard.keep"               // ClipboardKeep
    static let clipboardAfter = "clipboard.after"             // ClipboardAfter
    static let clipboardQuick = "clipboard.quick"             // Bool: ⌃⌘1–9 paste the last nine
    static let clipboardFlip = "clipboard.flipCopies"         // Bool: scrolling to a clip on Home copies it


    // Stats (system monitor), off until you turn it on
    static let statsShow = "stats.show"                       // Bool: the tile
    static let statsBar = "stats.bar"                         // Bool: readout in the menu bar
    static let statsInterval = "stats.interval"               // StatsInterval
    static let statsUnit = "stats.unit"                       // TempUnit
    static let statsTab = "stats.tab"                         // StatsTab: the page last shown
    static let statsBarCPU = "stats.bar.cpu"                  // Bool
    static let statsBarGPU = "stats.bar.gpu"                  // Bool
    static let statsBarRAM = "stats.bar.ram"                  // Bool
    static let statsBarNet = "stats.bar.net"                  // Bool
    static let statsBarTemp = "stats.bar.temp"                // Bool
    static let statsBarPower = "stats.bar.power"              // Bool
    static let statsBarDisk = "stats.bar.disk"                // Bool
    static let statsBluetooth = "stats.bluetooth"             // Bool: Bluetooth batteries (asks permission)
    static let statsPublicIP = "stats.publicIP"               // Bool: asks api.ipify.org

    // Menu bar apps
    static let menuBarHide = "menubar.hide"                   // Bool: tuck icons behind Nook
    static let menuBarKnownItems = "menubar.knownItems"       // [key: name]: icons seen on the bar (hidden ones can't be seen)
    static let menuBarLayout = "menubar.layout"               // [key: BarSection]: where you want each icon
    static let menuBarByHand = "menubar.byHand"               // Bool: hide what is left of the arrow, for anyone who arranges icons by hand without Accessibility
    static let menuBarAlways = "menubar.always"               // Bool: an always-hidden section too
    static let menuBarHover = "menubar.hover"                 // Bool: hovering over Nook's icon shows hidden icons
    static let menuBarHoverDelay = "menubar.hoverDelay"       // Double seconds
    static let menuBarHoverEmpty = "menubar.hoverEmpty"       // Bool: hovering an empty part of the menu bar
    static let menuBarClickEmpty = "menubar.clickEmpty"       // Bool: clicking an empty part of the menu bar
    static let menuBarScroll = "menubar.scroll"               // Bool: scrolling in the menu bar
    static let menuBarRehide = "menubar.rehide"               // RehideMode
    static let menuBarRehideAfter = "menubar.rehideAfter"     // Double seconds, for RehideMode.timed
    static let menuBarFresh = "menubar.fresh"                 // Bool: the old automatic hiding has been cleared
    static let menuBarNew = "menubar.new"                     // NewIcons: where icons Nook hasn't seen go
    static let menuBarKeep = "menubar.keep"                   // Bool: move icons macOS misplaces back where you put them

    // Float (web pages and videos in their own floating windows)
    static let floatShow = "float.show"                       // Bool: the tile
    static let floatCorner = "float.corner"                   // String "0"…"3": where new windows go (TL, TR, BL, BR)
    static let floatPinNew = "float.pinNew"                   // Bool: new windows stay on top
    static let floatMobile = "float.mobile"                   // Bool: pages get the phone layout
    static let floatRestore = "float.restore"                 // Bool: reopen windows at launch
    static let floatSnap = "float.snap"                       // Bool: snap to screen corners
    static let floatBlockAds = "float.blockAds"               // Bool: block ad and tracker hosts
    static let floatHoldAutoplay = "float.holdAutoplay"       // Bool: pages play sound or video only after a click
    static let floatPauseHidden = "float.pauseHidden"         // Bool: pause media when a window is hidden
    static let floatSubSource = "float.sub.source"            // FloatSubSource
    static let floatSubPlace = "float.sub.place"              // FloatSubPlace
    static let floatSubFont = "float.sub.font"                // FloatSubFont
    static let floatSubColor = "float.sub.color"              // FloatSubColor
    static let floatSubSize = "float.sub.size"                // Double points (at a 480 pt wide window)
    static let floatSubBackground = "float.sub.background"    // Double 0…1: the box behind the words
    static let floatSubBold = "float.sub.bold"                // Bool
    static let floatSubLift = "float.sub.lift"                // Double 0…0.85: height above the video's bottom (inside)
    static let floatSubFree = "float.sub.free"                // String "x,y": the detached subtitle window's place

    // Awake (keep the Mac awake)
    static let awakeShow = "awake.show"                       // Bool: the tile
    static let awakeDefault = "awake.default"                 // String minutes a click starts ("0" = until stopped)
    static let awakeScreen = "awake.screen"                   // Bool: keep the screen on too
    static let awakeLid = "awake.lid"                         // Bool: also with the lid closed (needs the helper rule)
    static let awakeLidSet = "awake.lidSet"                   // Bool: Nook turned closed-lid mode on (to undo after a crash)
    static let awakeLidOnlyCharging = "awake.lidOnlyCharging" // Bool
    static let awakeLidFloor = "awake.lidFloor"               // String percent: closed-lid mode stops at or under it
    static let awakeBatteryFloor = "awake.batteryFloor"       // String percent: everything stops at or under it ("0" never)
    static let awakeWhileCharging = "awake.whileCharging"     // Bool
    static let awakeWhileDisplay = "awake.whileDisplay"       // Bool: with an external display
    static let awakeWhileDownloading = "awake.whileDownloading" // Bool: while Downloads has a file arriving

    // Appearance
    static let motion = "appearance.motion"                   // MotionMode
    static let accent = "appearance.accent"                   // Accent

    // Timer
    static let timerScale = "timer.scale"                     // DragScaleMode
    static let timerSensitivity = "timer.sensitivity"         // points per step, 6–14
    static let timerLinearMax = "timer.linearMax"             // minutes
    static let timerHaptics = "timer.haptics"                 // HapticStrength
    static let timerHapticEveryStep = "timer.hapticEveryStep" // Bool
    static let timerMultiple = "timer.multiple"               // Bool
    static let timerBanner = "timer.alert.banner"             // Bool
    static let timerSound = "timer.alert.sound"               // Bool
    static let timerSoundName = "timer.soundName"             // system sound name
    static let timerGlow = "timer.alert.glow"                 // Bool
    static let timerGlowColor = "timer.glowColor"             // Accent
    static let timerOverlay = "timer.alert.overlay"           // Bool
    static let timerSnooze = "timer.snoozeMinutes"            // Int
    static let timerMenuBar = "timer.menuBar"                 // MenuBarCountdown
    static let timerRecent = "timer.recent"                   // [Double] seconds

    // Book
    static let bookStyle = "book.style"                       // ReaderStyle
    static let bookGhost = "book.ghost"                       // Bool
    static let bookGhostOpacity = "book.ghostOpacity"         // Double
    static let bookPageLook = "book.pageLook"                 // PageLook
    static let bookLayout = "book.layout"                     // PageLayout
    static let bookTimeLeft = "book.showTimeLeft"             // Bool
    static let bookAnimateShortcut = "book.animateShortcut"   // Bool
    static let bookTileTitle = "book.tileTitle"               // Bool: the Book tile shows the book's title

    // Plan
    static let planStartMinutes = "plan.startMinutes"         // Int
    static let planFinished = "plan.finished"                 // FinishedTodos
    static let planCard = "plan.alert.card"                   // Bool
    static let planSound = "plan.alert.sound"                 // Bool
    static let planGlow = "plan.alert.glow"                   // Bool
    static let planBanner = "plan.alert.banner"               // Bool
    static let planUpNext = "plan.upNext"                     // Bool
    static let planSnooze = "plan.snoozeMinutes"              // Int
    static let screenAsked = "screen.asked"                   // Bool: macOS has been asked to let Nook read the screen
    static let planDraft = "plan.draft"                       // String: the add line, kept across quits
    static let planNoteDraft = "plan.noteDraft"               // String: the same for a note
    static let planReminders = "plan.link.reminders"          // Bool: to-dos synced with Apple Reminders (opt-in)
    static let planRemindersAlarm = "plan.link.remindersAlarm" // Bool: Reminders alerts too (other devices)
    static let planCalendar = "plan.link.calendar"            // Bool: timed to-dos on Apple Calendar (opt-in)
    static let planAgenda = "plan.link.agenda"                // Bool: today's events above Plan's list (opt-in)
    static let planRemindersList = "plan.link.remindersList"  // String: the Nook list's id in Reminders
    static let planCalendarID = "plan.link.calendarID"        // String: the Nook calendar's id

    // Speak
    static let speakSchedule = "speak.schedule"               // Bool
    static let speakEvery = "speak.everyMinutes"              // Int
    static let speakFrom = "speak.fromMinutes"                // Int, minutes after midnight
    static let speakTo = "speak.toMinutes"                    // Int
    static let speakTopics = "speak.topics"                   // comma-separated SpeakTopic
    static let speakArrival = "speak.arrival"                 // SpeakArrival
    static let speakCoach = "speak.coach"                     // Bool
    static let speakHints = "speak.hints"                     // Bool
    static let speakTone = "speak.tone"                       // SpeakTone
    static let speakRewrite = "speak.rewrite"                 // SpeakRewrite
    static let speakAskFirst = "speak.askFirst"               // Bool

    // Wisdom
    static let wisdomSchedule = "wisdom.schedule"             // Bool
    static let wisdomEvery = "wisdom.everyMinutes"            // Int
    static let wisdomFrom = "wisdom.fromMinutes"              // Int, minutes after midnight
    static let wisdomTo = "wisdom.toMinutes"                  // Int
    static let wisdomClassics = "wisdom.classics"             // Bool
    static let wisdomBooks = "wisdom.books"                   // Bool
    static let wisdomSaved = "wisdom.saved"                   // Bool
    static let wisdomStay = "wisdom.stay"                     // WisdomStay

    // Advanced: efficiency
    static let ringSteps = "advanced.ringSteps"               // RingSteps
    static let precision = "advanced.precision"               // Precision
    static let useAI = "advanced.ai"                          // Bool: Apple Intelligence for Wisdom and Speak
    static let readerMemory = "advanced.readerMemory"         // ReaderMemory

    // Shortcuts
    static let shortcutSpeak = "shortcut.speak"
    static let shortcutWisdom = "shortcut.wisdom"
    static let shortcutX = "shortcut.x"
    static let shortcutInbox = "shortcut.inbox"
    static let shortcutBook = "shortcut.book"
    static let shortcutPlan = "shortcut.plan"
    static let shortcutTimer = "shortcut.timer"
    static let shortcutMenuBar = "shortcut.menubar"
    static let shortcutAwake = "shortcut.awake"
    static let shortcutFloat = "shortcut.float"

    /// Nook that was already here keeps what it had: only new installs start without the parts that
    /// need another app, and what you had arranged moves to where arranging now lives.
    private static func carryOver() {
        let d = UserDefaults.standard
        // Scrolling used to copy without being asked to. It still does for anyone who was used to it.
        if d.bool(forKey: onboarded), d.object(forKey: clipboardFlip) == nil { d.set(true, forKey: clipboardFlip) }
        // The menu bar folder went, and with it the ways round the notch.
        if d.string(forKey: notchOpen) == "off" { d.set("click", forKey: notchOpen) }
        guard !d.bool(forKey: carried) else { return }
        d.set(true, forKey: carried)
        guard d.bool(forKey: onboarded) else { return }
        // What they know has moved from the menu bar to the camera, so the welcome runs once more.
        d.set(false, forKey: onboarded)
        d.set(true, forKey: movedHere)
        if d.object(forKey: feedSites) == nil {
            let primary = FeedSite(rawValue: string("feeds.primary")) ?? .x
            d.set(([primary] + FeedSite.first.filter { $0 != primary }).map(\.rawValue).joined(separator: ","), forKey: feedSites)
        }
        if d.object(forKey: notchHome) == nil {
            var gone = string("notch.hiddenTiles").split(separator: ",").map(String.init)
            if bool("notch.compact") { gone += ["next", "clipboard"] }
            let kept = HomeTile.standard.split(separator: ",").map(String.init).filter { !gone.contains($0) }
            if !gone.isEmpty, !kept.isEmpty { d.set(kept.joined(separator: ","), forKey: notchHome) }
        }
    }

    static func register() {
        carryOver()
        UserDefaults.standard.register(defaults: [
            updates: UpdateMode.automatic.rawValue,
            ringSteps: RingSteps.smooth.rawValue,
            precision: Precision.exact.rawValue,
            useAI: true,
            readerMemory: ReaderMemory.free.rawValue,
            mirrorShow: false,
            mirrorFlip: false,
            mirrorSaveTo: MirrorSaveTo.pictures.rawValue,
            clipboardShow: true,
            miniCastShow: false, flickShow: false, flickUnused: 0, flickPlace: FlickPlace.below.rawValue, tandemUnused: 0, clipSyncUnused: 240, syncRest: 0,
            clipboardWatch: ClipboardWatch.often.rawValue,
            clipboardKeep: ClipboardKeep.medium.rawValue,
            clipboardAfter: ClipboardAfter.close.rawValue,
            clipboardFlip: false,
            clipboardQuick: false,
            "shortcut.remind": "",
            statsShow: false,
            statsBar: false,
            statsInterval: StatsInterval.normal.rawValue,
            statsUnit: TempUnit.celsius.rawValue,
            statsBarCPU: true,
            statsBarGPU: false,
            statsBarRAM: true,
            statsBarNet: true,
            statsBarTemp: false,
            statsBarPower: false,
            statsBarDisk: false,
            statsBluetooth: false,
            statsPublicIP: false,
            menuBarHide: false,
            menuBarAlways: false,
            menuBarHover: true,
            menuBarHoverDelay: 0.5,
            menuBarHoverEmpty: false,
            menuBarClickEmpty: false,
            menuBarScroll: false,
            menuBarRehide: RehideMode.smart.rawValue,
            menuBarRehideAfter: 8.0,
            menuBarNew: NewIcons.shown.rawValue,
            menuBarKeep: true,
            "float.autoVideo": true,
            floatShow: true,
            inboxShow: true,
            musicPlayer: MusicPlayer.either.rawValue, musicVolume: true, musicUnused: 15, notchType: true,
            notchOpen: "hover", notchOpening: "pour", notchNumbers: "plain", notchCalendar: "wide", notchWeight: "medium", notchScale: 1.0, notchGlass: 0.7, island: "always", islandShape: "dip", islandMotion: "standard", preferIsland: false, notchActivity: true,
            notchHoverDelay: 0.08, notchLeaveDelay: 0.12, notchLeaveDistance: 20, notchOpenSpeed: 1.0, notchCloseSpeed: 1.0, notchSwipeClose: true, shortcutNotch: Shortcut(keyCode: 45, modifiers: [.command, .option], display: "N").stored,
            notchHome: HomeTile.standard, notchHomeSizes: "", notchHomeHeight: 184.0, notchGrid: "", notchRows: 0.0, notchStrip: "", notchStripHidden: "", notchStripSize: 34.0, notchStripPicks: "", notchStripNames: true,
            notchTiles: 0.10, notchCorners: 1.0, notchStart: NotchStart.home.rawValue, feedSites: FeedSite.first.map(\.rawValue).joined(separator: ","),
            liveKinds: LiveKind.standard, liveShape: LiveShape.dot.rawValue, liveDial: LiveDial.both.rawValue, liveMorph: LiveMorph.drip.rawValue, liveSize: 1.0, liveColour: true, liveSide: LiveSide.right.rawValue, liveTimers: LiveTimers.next.rawValue,
            livePicks: "", liveCharge: LiveCharge.moment.rawValue, liveWords: LiveWords.due.rawValue, liveLead: LiveLead.half.rawValue,
            notchPlace: "beside", notchLevels: false, weather: false, tips: true, cleanShow: true, inboxAllowed: false, inboxTab: "mail", studyFocus: 1500.0, studyRest: 300.0, studyRounds: 4, chatHistory: false, chatDirect: false, clipSyncKeep: false,
            feedsShow: true, "float.edgeDrop": true,
            floatCorner: "3",
            floatPinNew: true,
            floatMobile: true,
            floatRestore: true,
            floatSnap: true,
            floatBlockAds: true,
            floatHoldAutoplay: true,
            floatPauseHidden: true,
            floatSubSource: "nook",
            floatSubPlace: "inside",
            floatSubFont: "system",
            floatSubColor: "white",
            floatSubSize: 18.0,
            floatSubBackground: 0.55,
            floatSubBold: true,
            floatSubLift: 0.06,
            awakeShow: true,
            awakeDefault: "0",
            awakeScreen: true,
            awakeLid: false,
            awakeLidOnlyCharging: false,
            awakeLidFloor: "25",
            awakeBatteryFloor: "10",
            awakeWhileCharging: false,
            awakeWhileDisplay: false,
            awakeWhileDownloading: false,
            motion: MotionMode.bouncy.rawValue,
            accent: Accent.blue.rawValue,
            timerScale: "progressive",
            timerSensitivity: 9.0,
            timerLinearMax: 60,
            timerHaptics: HapticStrength.subtle.rawValue,
            timerHapticEveryStep: true,
            timerMultiple: true,
            timerBanner: true,
            timerSound: true,
            timerSoundName: "Glass",
            timerGlow: true,
            timerGlowColor: Accent.blue.rawValue,
            timerOverlay: false,
            timerSnooze: 5,
            timerMenuBar: MenuBarCountdown.ring.rawValue,
            bookStyle: ReaderStyle.quickLook.rawValue,
            bookTileTitle: true,
            bookGhost: true,
            bookGhostOpacity: 0.35,
            bookPageLook: PageLook.original.rawValue,
            bookLayout: PageLayout.continuous.rawValue,
            bookTimeLeft: true,
            bookAnimateShortcut: true,
            speakSchedule: false,
            speakEvery: 60,
            speakFrom: 9 * 60,
            speakTo: 21 * 60,
            speakTopics: SpeakTopic.defaults.map(\.rawValue).joined(separator: ","),
            speakTone: SpeakTone.wise.rawValue,
            speakRewrite: SpeakRewrite.saying.rawValue,
            speakAskFirst: false,
            speakArrival: SpeakArrival.wait.rawValue,
            speakCoach: true,
            speakHints: true,
            shortcutSpeak: "",
            wisdomSchedule: false,
            wisdomEvery: 120,
            wisdomFrom: 9 * 60,
            wisdomTo: 21 * 60,
            wisdomClassics: true,
            wisdomBooks: true,
            wisdomSaved: true,
            wisdomStay: WisdomStay.fade.rawValue,
            shortcutWisdom: "",
            planStartMinutes: 25,
            planFinished: FinishedTodos.nextDay.rawValue,
            planCard: true,
            planSound: true,
            planGlow: false,
            planBanner: true,
            planUpNext: true,
            planSnooze: 10,
            shortcutPlan: Shortcut(keyCode: 35, modifiers: [.command, .option], display: "P").stored,
            shortcutX: Shortcut(keyCode: 126, modifiers: [.option], display: "↑").stored,
            shortcutBook: Shortcut(keyCode: 11, modifiers: [.command, .option], display: "B").stored,
            shortcutTimer: Shortcut(keyCode: 17, modifiers: [.command, .option], display: "T").stored,
        ])
    }

    static func string(_ key: String) -> String { UserDefaults.standard.string(forKey: key) ?? "" }
    static func bool(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
    static func int(_ key: String, _ fallback: Int) -> Int { UserDefaults.standard.object(forKey: key) as? Int ?? fallback }
    static func double(_ key: String) -> Double { UserDefaults.standard.double(forKey: key) }
}

/// Small string-backed choices shown as pickers in Settings.
nonisolated protocol Choice: RawRepresentable<String>, CaseIterable, Identifiable, Hashable where AllCases == [Self] {
    var label: String { get }
}
nonisolated extension Choice {
    var id: String { rawValue }
    static func current(_ key: String) -> Self { Self(rawValue: Pref.string(key)) ?? allCases[0] }
}

/// How often the menu bar ring redraws while a timer runs.
nonisolated enum RingSteps: String, Choice {
    case smooth, steps, still
    var label: String {
        switch self {
        case .smooth: "Smooth"
        case .steps: "In steps"
        case .still: "Still"
        }
    }
    /// Redraws per timer; 0 = never (the ring stays full while it runs).
    var count: Double {
        switch self {
        case .smooth: 100
        case .steps: 12
        case .still: 0
        }
    }
}

/// How exactly wall-clock wakeups (timers, reminders, the ring) land.
nonisolated enum Precision: String, Choice {
    case exact, relaxed
    var label: String { self == .exact ? "Exact" : "Relaxed" }
    /// Relaxed lets macOS fold Nook's wakeup into one it was making anyway.
    static func leeway(_ exact: DispatchTimeInterval) -> DispatchTimeInterval {
        current(Pref.precision) == .relaxed ? .seconds(5) : exact
    }
}

/// When a closed book's pages leave memory.
nonisolated enum ReaderMemory: String, Choice {
    case keep, free
    var label: String { self == .keep ? "After 2 minutes" : "Right away" }
}

nonisolated enum SpeakArrival: String, Choice {
    case wait, focus
    var label: String { self == .wait ? "Show it; open when I click" : "Open ready to answer" }
}

nonisolated enum SpeakTone: String, Choice {
    case wise, crisp
    var label: String { self == .wise ? "Calm and wise" : "Crisp and professional" }
}

nonisolated enum SpeakRewrite: String, Choice {
    case saying, close, free
    var label: String {
        switch self {
        case .saying: "Turned into a saying"
        case .close: "Close to my words"
        case .free: "Freer, in the coach’s voice"
        }
    }
}

nonisolated enum WisdomStay: String, Choice {
    case fade, stay
    var label: String { self == .fade ? "Fades after a while" : "Stays until I close it" }
}

nonisolated enum FinishedTodos: String, Choice {
    case nextDay, keep
    var label: String { self == .nextDay ? "Forget the next day" : "Keep until I clear them" }
}

nonisolated enum MotionMode: String, Choice {
    case bouncy, calm, reduced
    var label: String { rawValue.capitalized }
}

nonisolated enum Accent: String, Choice {
    case blue, purple, pink, red, orange, yellow, green, teal, graphite
    var label: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .teal: .teal
        case .graphite: .gray
        }
    }
    static var current: Color { Accent.current(Pref.accent).color }
}

nonisolated enum HapticStrength: String, Choice {
    case off, subtle, strong
    var label: String { rawValue.capitalized }
}

nonisolated enum MenuBarCountdown: String, Choice {
    case ring, minutes, seconds, off
    var label: String {
        switch self {
        case .ring: "Progress ring"
        case .minutes: "Ring + minutes"
        case .seconds: "Ring + seconds"
        case .off: "Nothing"
        }
    }
}

nonisolated enum ReaderStyle: String, Choice {
    case quickLook, drawer, focus
    var label: String { ["Quick Look", "Side drawer", "Focus"][Self.allCases.firstIndex(of: self)!] }
}

nonisolated enum PageLook: String, Choice {
    case original, dark, sepia
    var label: String { rawValue.capitalized }
}

nonisolated enum PageLayout: String, Choice {
    case continuous, single, twoUp
    var label: String { ["Continuous", "Single page", "Two pages"][Self.allCases.firstIndex(of: self)!] }
}
