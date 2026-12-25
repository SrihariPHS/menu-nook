import { useRef, useState, type ReactNode } from "react"
import { AnimatePresence, motion } from "motion/react"
import {
  AppWindow, ArrowLeftRight, BookOpen, ClipboardCopy, Coffee, Gauge, Keyboard, ListChecks, Mail, MessageSquareText, MonitorSmartphone, MousePointerClick, Music2,
  PanelTop, Pause, PictureInPicture2, Play, Quote, SquareDashed, SquareUser, Timer,
} from "lucide-react"
import { useAutoplay } from "@/components/site/useAutoplay"
import { MiniNook } from "@/components/site/MiniNook"
import { Reveal } from "@/components/site/Reveal"
import {
  AwakePage, CleanPage, ClipSyncPage, FlickPill, InboxPage, MenuBarPage, MirrorPage, QuotesPage, SiteWindow, SpeakPage, StatsPage, TandemWindow, TrayPage, VideoWindow, WebsitesPage, flickAsks,
} from "@/components/nook/MorePages"
import type { Page } from "@/nook/store"
import { cn } from "@/lib/utils"

type Id =
  | "timer" | "plan" | "clipboard" | "book" | "music" | "tray"
  | "websites" | "inbox" | "videos"
  | "awake" | "stats" | "mirror" | "clean" | "menubar"
  | "speak" | "quotes"
  | "flick" | "tandem" | "clipsync"

type Where = "In the notch" | "In a window of its own" | "Out of the camera"
const info: Record<Id, { name: string; icon: typeof Timer; where: Where; body: string; cli: string; try?: string }> = {
  timer: { name: "Timer", icon: Timer, where: "In the notch", body: "Turn the dial, type a time, or pull one down from the camera. Repeating, daily and study timers too.", cli: "nook timer 25m tea" },
  plan: { name: "Plan", icon: ListChecks, where: "In the notch", body: "To-dos and notes side by side. A day or a time becomes a reminder, and it can sync with Apple Reminders.", cli: "nook plan add call mum tomorrow 4pm" },
  clipboard: { name: "Clipboard", icon: ClipboardCopy, where: "In the notch", body: "Everything you copy, to search and copy again. Pictures are found by the words in them.", cli: "nook clipboard search harbour" },
  book: { name: "Book", icon: BookOpen, where: "In the notch", body: "Up to six PDFs on a shelf. Each opens where you left it and says how long is left.", cli: "nook book status --json", try: "Press a book: it flies out over the screen." },
  music: { name: "Music", icon: Music2, where: "In the notch", body: "What's playing in Music or Spotify, with the volume and where the sound goes.", cli: "nook notch media", try: "Press play: this one really plays." },
  tray: { name: "Tray", icon: SquareDashed, where: "In the notch", body: "Drop files on the camera to park them for later, play them or AirDrop them. Delete one and ⌘Z brings it back.", cli: "nook notch tray", try: "Delete a file, then Undo." },
  websites: { name: "Websites", icon: AppWindow, where: "In a window of its own", body: "Instagram, WhatsApp, YouTube, X and any site you add, each in a small window that remembers where it was.", cli: "nook feeds whatsapp", try: "Press a site to open its window." },
  inbox: { name: "Inbox", icon: Mail, where: "In the notch", body: "Your newest mail, and the people you write to. Click someone, type, and it goes to the right chat in the right app.", cli: "nook inbox write mum on my way", try: "Pick someone: the button says what will happen." },
  videos: { name: "Videos", icon: PictureInPicture2, where: "In a window of its own", body: "YouTube, links and your own videos in a picture that stays on top. Drag it and it settles into a corner.", cli: "nook float video ~/Movies/holiday.mov", try: "Drag the video to another corner." },
  awake: { name: "Awake", icon: Coffee, where: "In the notch", body: "Keeps the Mac awake for a while, until a time, or while certain apps are open, and stops at low battery.", cli: "nook awake on 2h" },
  stats: { name: "Stats", icon: Gauge, where: "In the notch", body: "CPU, GPU, memory, disk, network, battery and temperatures. It reads nothing while it's closed.", cli: "nook stats --json", try: "Press the icons along the top." },
  mirror: { name: "Mirror", icon: SquareUser, where: "In the notch", body: "A quick look at yourself before a call, as others will see you. Off until you turn it on.", cli: "nook mirror on", try: "Use your camera: nothing leaves this tab." },
  clean: { name: "Clean", icon: Keyboard, where: "In the notch", body: "Locks the keyboard for a minute so you can wipe it. The trackpad still works.", cli: "nook clean" },
  menubar: { name: "Menu bar icons", icon: PanelTop, where: "In the notch", body: "Hides other apps' icons until you want them, and keeps them hidden when their app restarts.", cli: "nook menubar tuck on", try: "Press an icon to tuck it away." },
  speak: { name: "Speak", icon: MessageSquareText, where: "In the notch", body: "Now and then, a big question to answer out loud. A coach on your Mac polishes what you said.", cli: "nook speak now", try: "Press Coach me." },
  quotes: { name: "Quotes", icon: Quote, where: "In the notch", body: "A quiet line now and then, from the classics, the books you're reading and lines you keep.", cli: "nook wisdom now", try: "Keep one: it goes to Plan." },
  flick: { name: "Flick", icon: MousePointerClick, where: "Out of the camera", body: "Control the Mac by asking. Flick's pill comes out of the camera, shows what it's doing, and goes back in when it's done.", cli: "nook flick ask tidy my desktop", try: "Pick an example, or type one." },
  tandem: { name: "Tandem", icon: MonitorSmartphone, where: "In a window of its own", body: "Your other computers and Android phones in a window here, and this Mac on them. It's inside Nook: turn it on when you want it. Turn it off and nothing of it is left running. The other device needs Tandem or Nook, and both need Tailscale, which is free.", cli: "nook tandem on", try: "Switch between the phone and the Mac, or turn it off." },
  clipsync: { name: "ClipSync", icon: ArrowLeftRight, where: "In the notch", body: "Copy on your Mac, paste on your phone, and back. It's already inside Nook on a Mac: turn it on, and scan a code with your phone.", cli: "nook settings clipsync", try: "Turn it off and on." },
}

const groups: [string, Id[]][] = [
  ["Every day", ["timer", "plan", "clipboard", "book", "music", "tray"]],
  ["Web and people", ["websites", "inbox", "videos"]],
  ["This Mac", ["awake", "stats", "mirror", "clean", "menubar"]],
  ["For you", ["speak", "quotes"]],
  ["Apps it works with", ["flick", "tandem", "clipsync"]],
]

const tour: Id[] = ["stats", "flick", "videos", "inbox", "awake", "tandem", "speak", "quotes", "websites", "tray", "menubar", "clean", "clipsync", "mirror"]
const stripIds = new Set<Id>(["timer", "plan", "clipboard", "book", "music"])
const extras: Partial<Record<Id, { width: number; node: (open: (s: string) => void) => ReactNode }>> = {
  tray: { width: 580, node: () => <TrayPage /> },
  websites: { width: 600, node: (open) => <WebsitesPage onOpen={open} /> },
  inbox: { width: 600, node: () => <InboxPage /> },
  awake: { width: 560, node: () => <AwakePage /> },
  stats: { width: 640, node: () => <StatsPage /> },
  mirror: { width: 480, node: () => <MirrorPage /> },
  clean: { width: 500, node: () => <CleanPage /> },
  menubar: { width: 580, node: () => <MenuBarPage /> },
  speak: { width: 600, node: () => <SpeakPage /> },
  quotes: { width: 600, node: () => <QuotesPage /> },
  clipsync: { width: 580, node: () => <ClipSyncPage /> },
}

/** Everything else Nook does: the app's own groups, and each one working on a Mac, where it really shows. */
export function More() {
  const [sel, setSel] = useState<Id>("stats")
  const [site, setSite] = useState<string | null>(null)
  const [ask, setAsk] = useState<{ words: string; n: number } | null>(null)
  const show = (id: Id) => {
    setSel(id)
    setSite(null)
    // Playing through, Flick shows what it does rather than waiting to be asked.
    setAsk(id === "flick" ? { words: flickAsks[0].ask, n: Date.now() } : null)
  }
  // On screen, it plays through the tools the strip section didn't show, until you choose one.
  const section = useRef<HTMLElement>(null)
  const auto = useAutoplay(tour, sel, show, section, 5200)
  const pick = (id: Id) => {
    auto.stop()
    show(id)
    setAsk(null)
  }
  const t = info[sel]
  const ex = extras[sel]
  const away =
    sel === "videos" ? { key: "videos", node: <VideoWindow /> }
    : sel === "tandem" ? { key: "tandem", node: <TandemWindow /> }
    : sel === "flick" ? { key: "flick", node: <FlickPill key={ask?.n ?? 0} ask={ask?.words ?? null} onDone={() => setAsk(null)} /> }
    : sel === "websites" && site ? { key: `site-${site}`, node: <SiteWindow site={site} onClose={() => setSite(null)} /> }
    : null

  return (
    <section ref={section} id="more" className="relative px-6 py-[12vh] text-white">
      <div className="mx-auto grid max-w-[1240px] items-center gap-10 lg:grid-cols-[400px_minmax(0,1fr)] lg:gap-14">
          <Reveal>
            <h2 className="display text-[clamp(36px,4.2vw,58px)]">And the rest, one word away.</h2>
            <p className="mt-3 max-w-[400px] text-[16px] leading-relaxed text-white/80">Sixteen tools and three apps it works with. Type a few letters of any of them. Each one here works.</p>
            <nav aria-label="Nook's tools" className="ui mt-7 flex flex-col gap-3.5">
              {groups.map(([name, ids]) => (
                <div key={name}>
                  <h3 className="mb-1.5 px-1 text-[12.5px] font-semibold text-white/65">{name}</h3>
                  <div className="flex flex-wrap gap-1.5">
                    {ids.map((id) => {
                      const I = info[id].icon
                      const on = id === sel
                      return (
                        <button
                          key={id}
                          type="button"
                          aria-pressed={on}
                          onClick={() => pick(id)}
                          className={cn("relative flex h-8 items-center gap-1.5 overflow-hidden rounded-full px-3 text-[13px] font-semibold transition-colors", on ? "bg-white text-black" : "bg-white/[0.13] hover:bg-white/[0.22]")}
                        >
                          <I size={14} strokeWidth={2.4} />
                          {info[id].name}
                          {on && auto.playing && <motion.span aria-hidden className="absolute inset-x-3 bottom-[3px] h-[2px] origin-left rounded-full bg-black/35" style={{ scaleX: auto.progress }} />}
                        </button>
                      )
                    })}
                  </div>
                </div>
              ))}
            </nav>
            <button type="button" onClick={auto.toggle} className="ui -ml-1 mt-4 flex h-8 items-center gap-1.5 rounded-full px-3 text-[13px] font-semibold text-white/80 transition-colors hover:bg-white/10 hover:text-white">
              {auto.playing ? <Pause size={13} strokeWidth={2.6} /> : <Play size={13} strokeWidth={2.6} />}
              {auto.playing ? "Pause" : "Play through them"}
            </button>
          </Reveal>

          <Reveal delay={0.1} amount={0.15} className="mx-auto w-full max-w-[700px]">
            <div {...auto.hold} onPointerDownCapture={auto.stop} onKeyDownCapture={auto.stop}>
            <MiniNook
              page={stripIds.has(sel) ? (sel as Page) : "type"}
              onPage={(p) => p !== "type" && pick(p === "home" ? "timer" : (p as Id))}
              extra={ex ? { key: sel, width: ex.width, node: ex.node(setSite) } : undefined}
              away={away}
              minScreen={560}
            />
            </div>
            {/* The old words and the new cross-fade in one place, at one height, so nothing below moves. */}
            <div className="mt-5 grid min-h-[150px] [&>*]:col-start-1 [&>*]:row-start-1">
              <AnimatePresence initial={false}>
                <motion.div
                  key={sel}
                  initial={{ opacity: 0, filter: "blur(4px)", y: 4 }}
                  animate={{ opacity: 1, filter: "blur(0px)", y: 0, transition: { type: "spring", visualDuration: 0.4, bounce: 0, delay: 0.06 } }}
                  exit={{ opacity: 0, filter: "blur(4px)", transition: { duration: 0.16 } }}
                  className="min-w-0"
                >
                  <div className="ui flex flex-wrap items-center gap-2.5">
                    <h3 className="text-[22px] font-semibold tracking-[-0.01em]">{t.name}</h3>
                    <span className="rounded-full bg-white/15 px-2.5 py-0.5 text-[12px] font-semibold text-white/85">{t.where}</span>
                    <code className="ml-auto max-w-full truncate rounded-full bg-black/30 px-3 py-1 font-mono text-[12px] text-white/85">$ {t.cli}</code>
                  </div>
                  <p className="mt-2 max-w-[560px] text-[15px] leading-relaxed text-white/85">{t.body}</p>
                  {t.try && <p className="ui mt-2 text-[13.5px] font-semibold text-white">{t.try}</p>}
                  {sel === "flick" && (
                    <div className="ui mt-3 flex flex-wrap gap-1.5">
                      {flickAsks.map((a) => (
                        <button key={a.ask} type="button" onClick={() => { auto.stop(); setAsk({ words: a.ask, n: Date.now() }) }} className="h-8 rounded-full bg-white/15 px-3 text-[13px] font-semibold hover:bg-white/25">
                          {a.ask}
                        </button>
                      ))}
                    </div>
                  )}
                </motion.div>
              </AnimatePresence>
            </div>
          </Reveal>
      </div>
    </section>
  )
}
