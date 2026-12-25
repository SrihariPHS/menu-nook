import { useEffect, useMemo, useRef, useState, type PointerEvent as ReactPointerEvent, type ReactNode } from "react"
import { AnimatePresence, LayoutGroup, animate, motion, useMotionValue, useReducedMotion } from "motion/react"
import {
  ArrowDown, ArrowUp, ArrowUpRight, BatteryMedium, Bluetooth, Camera, Cloud, Coffee, Cpu, FileArchive, FileAudio, FileText, FlipHorizontal2, Gauge,
  Image as ImageIcon, LayoutGrid, MemoryStick, Mic, MousePointerClick, Pause, Play, Plus, Send, Share, Shield, Square, Thermometer, Undo2, Wifi, X,
} from "lucide-react"
import { HoodButton, LensPicker, LevelLines, Press, TitleRow, Well, blurSwap, usePageBox } from "./kit"
import { useScreen } from "@/components/site/MiniNook"
import { Switch } from "@/components/motion/switch"
import { nook, say } from "@/nook/store"
import { isCalm } from "@/nook/calm"
import { cn } from "@/lib/utils"

/** Counts up once a second while the page is on screen, like a page in the notch that ticks only while it's open. */
function useTick(ms = 1000) {
  const [t, setT] = useState(0)
  const { visible } = useScreen()
  useEffect(() => {
    if (!visible) return
    const i = window.setInterval(() => isCalm() || setT((x) => x + 1), ms)
    return () => clearInterval(i)
  }, [ms, visible])
  return t
}
const clamp01 = (v: number) => Math.min(1, Math.max(0, v))
const wave = (t: number, seed: number, base: number, amp: number) => clamp01(base + amp * Math.sin(t * 0.9 + seed) + amp * 0.5 * Math.sin(t * 2.3 + seed * 3))

/** A small honest note under a page: what on this page stands in for the real thing. */
function Aside({ children }: { children: ReactNode }) {
  return <p className="ui mt-3 text-[11.5px] font-medium text-white/55">{children}</p>
}

/* ───────────── Stats ───────────── */

type StatsTab = "overview" | "cpu" | "memory" | "network" | "battery"
const statsTabs: { id: StatsTab; label: string; icon: typeof Cpu }[] = [
  { id: "overview", label: "Overview", icon: LayoutGrid },
  { id: "cpu", label: "CPU", icon: Cpu },
  { id: "memory", label: "Memory", icon: MemoryStick },
  { id: "network", label: "Network", icon: ArrowUp },
  { id: "battery", label: "Battery", icon: BatteryMedium },
]

function StatRing({ frac, colour, size = 44 }: { frac: number; colour: string; size?: number }) {
  const r = size / 2 - 3.5
  const c = 2 * Math.PI * r
  return (
    <svg width={size} height={size} className="-rotate-90 shrink-0" aria-hidden>
      <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke="rgb(255 255 255 / 0.14)" strokeWidth={5} />
      <motion.circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke={colour} strokeWidth={5} strokeLinecap="round" strokeDasharray={c} animate={{ strokeDashoffset: c * (1 - frac) }} transition={{ type: "spring", visualDuration: 0.5, bounce: 0 }} />
    </svg>
  )
}

function Spark({ points, colour, height = 38 }: { points: number[]; colour: string; height?: number }) {
  const w = 300
  const d = points.map((v, i) => `${i === 0 ? "M" : "L"}${(i / (points.length - 1)) * w} ${height - v * (height - 4) - 2}`).join(" ")
  return (
    <svg viewBox={`0 0 ${w} ${height}`} preserveAspectRatio="none" className="w-full" style={{ height }} aria-hidden>
      <path d={`${d} L${w} ${height} L0 ${height}Z`} fill={colour} opacity={0.18} />
      <path d={d} fill="none" stroke={colour} strokeWidth={1.6} vectorEffect="non-scaling-stroke" />
    </svg>
  )
}

export function StatsPage() {
  const { width, compact } = usePageBox()
  const [tab, setTab] = useState<StatsTab>("overview")
  const t = useTick()
  const down = useRef<number[]>(Array.from({ length: 40 }, (_, i) => wave(i, 1, 0.35, 0.25)))
  const up = useRef<number[]>(Array.from({ length: 40 }, (_, i) => wave(i, 4, 0.15, 0.1)))
  useEffect(() => {
    down.current = [...down.current.slice(1), wave(t + 40, 1, 0.35, 0.28)]
    up.current = [...up.current.slice(1), wave(t + 40, 4, 0.15, 0.12)]
  }, [t])
  const cpu = wave(t, 0, 0.24, 0.12)
  const gpu = wave(t, 2, 0.12, 0.08)
  const mem = 0.68 + 0.02 * Math.sin(t / 5)
  const mbps = (v: number) => `${(v * 42).toFixed(1)} MB/s`
  // Example readings, the same each visit: a Mac with 4 efficiency and 6 performance cores.
  const cores = Array.from({ length: 10 }, (_, i) => wave(t, i * 1.7, i < 4 ? 0.3 : 0.16, 0.14))

  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Stats">
        <LayoutGroup id="stats-tabs">
          <div className="flex items-center gap-0.5 rounded-full bg-white/10 p-[3px]" role="tablist" aria-label="Stats">
            {statsTabs.map((s) => {
              const on = s.id === tab
              const I = s.icon
              return (
                <button key={s.id} type="button" role="tab" aria-selected={on} aria-label={s.label} onClick={() => setTab(s.id)} className="relative flex h-7 items-center gap-1.5 rounded-full px-2.5 text-[12px] font-semibold">
                  {on && <motion.span layoutId="stats-lit" className="absolute inset-0 rounded-full bg-white/[0.18]" transition={{ type: "spring", visualDuration: 0.3, bounce: 0.1 }} />}
                  <I size={14} strokeWidth={2.4} className="relative" />
                  {on && <span className="relative">{s.label}</span>}
                </button>
              )
            })}
          </div>
        </LayoutGroup>
      </TitleRow>
      <AnimatePresence mode="popLayout" initial={false}>
        <motion.div key={tab} {...blurSwap} className="mt-1.5">
          {tab === "overview" && (
            <div className="flex flex-col gap-2.5">
              <div className={cn("grid gap-2", compact ? "grid-cols-2" : "grid-cols-4")}>
                {[
                  ["CPU", cpu, "#0a84ff", "58°"],
                  ["GPU", gpu, "#bf5af2", "10 cores"],
                  ["Memory", mem, "#30d158", "Normal"],
                  ["Disk", 0.61, "#ff9f0a", "196 GB free"],
                ].map(([name, v, c, sub]) => (
                  <Well key={name as string} className="flex items-center gap-2.5 p-2.5" radius={16}>
                    <StatRing frac={v as number} colour={c as string} size={40} />
                    <div className="min-w-0">
                      <div className="text-[11.5px] font-semibold text-white/70">{name}</div>
                      <div className="tabular text-[17px] font-semibold leading-tight">{Math.round((v as number) * 100)}%</div>
                      <div className="truncate text-[10.5px] text-white/55">{sub}</div>
                    </div>
                  </Well>
                ))}
              </div>
              <Well className="flex items-center gap-3 px-3.5 py-2.5" radius={16}>
                <div className="tabular w-[110px] shrink-0 text-[12.5px] font-semibold">
                  <div className="flex items-center gap-1.5"><ArrowDown size={12} strokeWidth={3} className="text-[#0a84ff]" />{mbps(down.current.at(-1)!)}</div>
                  <div className="flex items-center gap-1.5"><ArrowUp size={12} strokeWidth={3} className="text-[#ff453a]" />{mbps(up.current.at(-1)!)}</div>
                </div>
                <div className="relative flex-1"><Spark points={down.current} colour="#0a84ff" /><div className="absolute inset-0"><Spark points={up.current} colour="#ff453a" /></div></div>
              </Well>
              <div className="grid grid-cols-2 gap-2">
                <Well className="flex items-center gap-3 px-3.5 py-2.5" radius={16}>
                  <BatteryMedium size={26} strokeWidth={1.8} />
                  <div><div className="tabular text-[18px] font-semibold leading-tight">82%</div><div className="text-[11px] text-white/55">On battery · 6:12 left</div></div>
                </Well>
                <Well className="flex items-center gap-3 px-3.5 py-2.5" radius={16}>
                  <Thermometer size={22} strokeWidth={2} className="text-[#ff9f0a]" />
                  <div><div className="tabular text-[18px] font-semibold leading-tight">{58 + Math.round(cpu * 10)}°</div><div className="text-[11px] text-white/55">CPU · SSD 41°</div></div>
                </Well>
              </div>
            </div>
          )}
          {tab === "cpu" && (
            <Well className="p-3.5" radius={16}>
              <div className="flex items-baseline justify-between"><span className="tabular text-[30px] font-semibold">{Math.round(cpu * 100)}%</span><span className="text-[12px] text-white/60">4 efficiency and 6 performance cores</span></div>
              <div className="mt-3 flex h-[110px] items-end gap-1.5">
                {cores.map((v, i) => (
                  <div key={i} className="flex h-full flex-1 flex-col justify-end rounded-[6px] bg-white/[0.08]">
                    <motion.div className="rounded-[6px]" style={{ background: i < 4 ? "#64d2ff" : "#0a84ff" }} animate={{ height: `${v * 100}%` }} transition={{ type: "spring", visualDuration: 0.5, bounce: 0 }} />
                  </div>
                ))}
              </div>
            </Well>
          )}
          {tab === "memory" && (
            <Well className="p-3.5" radius={16}>
              <div className="flex items-baseline justify-between"><span className="tabular text-[30px] font-semibold">{(mem * 16).toFixed(1)} <span className="text-[16px] text-white/60">of 16 GB</span></span><span className="text-[12px] font-semibold text-[#30d158]">Pressure: normal</span></div>
              <LevelLines value={mem} count={34} tall={26} className="mt-2" />
              <div className="mt-3 flex flex-col gap-1.5 text-[13px]">
                {[["Safari", "2.1 GB"], ["Xcode", "1.6 GB"], ["Mail", "412 MB"], ["Nook", "31 MB"]].map(([a, b]) => (
                  <div key={a} className="flex justify-between"><span className="font-semibold">{a}</span><span className="tabular text-white/65">{b}</span></div>
                ))}
              </div>
            </Well>
          )}
          {tab === "network" && (
            <Well className="p-3.5" radius={16}>
              <div className="tabular flex gap-6 text-[20px] font-semibold">
                <span className="flex items-center gap-1.5"><ArrowDown size={16} strokeWidth={3} className="text-[#0a84ff]" />{mbps(down.current.at(-1)!)}</span>
                <span className="flex items-center gap-1.5"><ArrowUp size={16} strokeWidth={3} className="text-[#ff453a]" />{mbps(up.current.at(-1)!)}</span>
              </div>
              <div className="relative mt-2"><Spark points={down.current} colour="#0a84ff" height={110} /><div className="absolute inset-0"><Spark points={up.current} colour="#ff453a" height={110} /></div></div>
              <div className="mt-1 flex justify-between text-[12px] text-white/60"><span>Wi-Fi · Home</span><span>Today: 3.2 GB down, 410 MB up</span></div>
            </Well>
          )}
          {tab === "battery" && (
            <div className="grid grid-cols-2 gap-2">
              {[["82%", "On battery"], ["6:12", "Time left"], ["94%", "Health"], ["142", "Cycles"]].map(([a, b]) => (
                <Well key={b} className="px-3.5 py-3" radius={16}><div className="tabular text-[26px] font-semibold leading-tight">{a}</div><div className="text-[12px] text-white/60">{b}</div></Well>
              ))}
            </div>
          )}
        </motion.div>
      </AnimatePresence>
      <Aside>Example readings. On your Mac, they're its own, and Stats reads nothing while it's closed.</Aside>
    </div>
  )
}

/* ───────────── Awake ───────────── */

export function AwakePage() {
  const { width } = usePageBox()
  const [mode, setMode] = useState<"for" | "until" | "while">("for")
  const [mins, setMins] = useState(120)
  const [apps, setApps] = useState<Record<string, boolean>>({ Keynote: true, Xcode: false, Zoom: true })
  const [endAt, setEndAt] = useState<number | null>(null)
  const [whileOn, setWhileOn] = useState(false)
  useTick()
  const left = endAt ? Math.max(0, endAt - Date.now()) / 1000 : 0
  const hms = (s: number) => `${Math.floor(s / 3600)}:${String(Math.floor((s % 3600) / 60)).padStart(2, "0")}:${String(Math.floor(s % 60)).padStart(2, "0")}`
  const on = endAt != null || whileOn
  const watched = Object.keys(apps).filter((a) => apps[a])
  const start = () => setEndAt(Date.now() + (mode === "until" ? Math.max(60, (new Date().setHours(18, 0, 0, 0) - Date.now()) / 1000) : mins * 60) * 1000)

  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Awake" />
      <Well className="flex items-center gap-4 p-4" radius={20} lit={on}>
        <motion.span animate={{ scale: on ? 1.08 : 1 }} className="grid size-12 shrink-0 place-items-center rounded-full bg-white/10"><Coffee size={24} strokeWidth={2} /></motion.span>
        <AnimatePresence mode="popLayout" initial={false}>
          <motion.div key={on ? "on" : "off"} {...blurSwap} className="min-w-0 flex-1">
            {on ? (
              <>
                <div className="tabular text-[28px] font-semibold leading-tight">{whileOn ? "Awake" : hms(left)}</div>
                <div className="text-[12.5px] text-white/65">{whileOn ? `While ${watched.join(" or ") || "chosen apps"} ${watched.length > 1 ? "are" : "is"} open` : `Awake ${mode === "until" ? "until 6:00 pm" : `for ${mins >= 60 ? `${mins / 60} h` : `${mins} min`}`}`} · stops at 20% battery</div>
              </>
            ) : (
              <>
                <div className="text-[18px] font-semibold">Sleeping as usual</div>
                <div className="text-[12.5px] text-white/65">Keeps the Mac awake: the screen stays on and nothing sleeps.</div>
              </>
            )}
          </motion.div>
        </AnimatePresence>
        <HoodButton title={on ? "Turn off" : "Keep awake"} label filled={!on} icon={on ? <X size={14} strokeWidth={2.8} /> : <Coffee size={14} strokeWidth={2.6} />} className="px-3.5" onClick={() => {
            if (on) {
              setEndAt(null)
              setWhileOn(false)
            } else if (mode === "while") setWhileOn(true)
            else start()
          }} />
      </Well>
      <LensPicker label="Keep awake" className="mt-2.5" value={mode} onChange={setMode} options={[{ value: "for", label: "For a while" }, { value: "until", label: "Until a time" }, { value: "while", label: "While apps are open" }]} />
      <div className="mt-2.5 min-h-[40px]">
        <AnimatePresence mode="popLayout" initial={false}>
          <motion.div key={mode} {...blurSwap} className="flex flex-wrap gap-1.5">
            {mode === "for" && [30, 60, 120, 240].map((m) => (
              <Press key={m} onClick={() => setMins(m)} className={cn("h-8 rounded-full px-3.5 text-[13px] font-semibold", m === mins ? "bg-white text-black" : "bg-white/10")}>{m < 60 ? `${m} min` : `${m / 60} h`}</Press>
            ))}
            {mode === "until" && <span className="flex h-8 items-center rounded-full bg-white/10 px-3.5 text-[13px] font-semibold">6:00 pm</span>}
            {mode === "while" && Object.entries(apps).map(([a, v]) => (
              <Press key={a} onClick={() => setApps({ ...apps, [a]: !v })} className={cn("h-8 rounded-full px-3.5 text-[13px] font-semibold", v ? "bg-white text-black" : "bg-white/10")}>{a}</Press>
            ))}
          </motion.div>
        </AnimatePresence>
      </div>
    </div>
  )
}

/* ───────────── Speak ───────────── */

const rough = "um, I used to think being busy meant I was doing well, but like, last year I noticed I wasn't actually finishing things, so I kind of changed it"
const polished = "I used to think being busy meant I was doing well. Last year I noticed I wasn't finishing anything, so I changed how I work: fewer things, each one done."

export function SpeakPage() {
  const { width } = usePageBox()
  const [text, setText] = useState(rough)
  const [stage, setStage] = useState<"write" | "reading" | "done">("write")
  const polish = () => {
    setStage("reading")
    window.setTimeout(() => setStage("done"), 1300)
  }
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Speak"><span className="text-[12px] font-semibold text-white/60">Every 45 min</span></TitleRow>
      <p className="font-display text-[23px] leading-[1.25] tracking-[-0.01em]">What's something you changed your mind about, and what changed it?</p>
      <Well className="mt-3 p-3 transition-colors focus-within:bg-white/[0.15]" radius={18}>
        <textarea value={text} onChange={(e) => { setText(e.target.value); setStage("write") }} rows={3} aria-label="Your answer" placeholder="Type your answer, or say it with Dictation" className="w-full resize-none bg-transparent text-[14px] leading-relaxed text-white outline-none placeholder:text-white/50" />
        <div className="mt-1 flex items-center justify-between">
          <span className="flex items-center gap-1.5 text-[12px] text-white/55"><Mic size={13} strokeWidth={2.4} />Or say it with Dictation</span>
          <HoodButton title="Coach me" label filled icon={<Send size={13} strokeWidth={2.6} />} className="px-3.5" onClick={polish} />
        </div>
      </Well>
      <div className="mt-2.5 min-h-[78px]">
        <AnimatePresence mode="popLayout" initial={false}>
          {stage === "reading" && <motion.p key="r" {...blurSwap} className="animate-pulse text-[13.5px] font-semibold text-white/70">Reading your answer…</motion.p>}
          {stage === "done" && (
            <motion.div key="d" {...blurSwap}>
              <div className="text-[12px] font-semibold text-white/60">Said with a calm, sure voice</div>
              <p className="mt-1 text-[15px] leading-relaxed">{polished}</p>
              {text !== rough && <Aside>This page can only coach the example. On your Mac, Apple's on-device model reads yours.</Aside>}
            </motion.div>
          )}
        </AnimatePresence>
      </div>
    </div>
  )
}

/* ───────────── Quotes ───────────── */

const lines = [
  { text: "Waste no more time arguing what a good man should be. Be one.", by: "Marcus Aurelius, Meditations", from: "A classic" },
  { text: "I am no bird; and no net ensnares me.", by: "Charlotte Brontë, Jane Eyre", from: "A book you're reading" },
  { text: "It is not that we have a short time to live, but that we waste a lot of it.", by: "Seneca, On the Shortness of Life", from: "A classic" },
  { text: "Where you tend a rose, my lad, a thistle cannot grow.", by: "Frances Hodgson Burnett, The Secret Garden", from: "A book you're reading" },
  { text: "Beware; for I am fearless, and therefore powerful.", by: "Mary Shelley, Frankenstein", from: "A book you're reading" },
]

export function QuotesPage() {
  const { width } = usePageBox()
  const [i, setI] = useState(0)
  const [every, setEvery] = useState<"1h" | "2h" | "off">("2h")
  const kept = useRef(new Set<number>())
  const [, bump] = useState(0)
  const q = lines[i]
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Quotes" />
      <Well className="px-5 py-4" radius={20}>
        <AnimatePresence mode="popLayout" initial={false}>
          <motion.div key={i} {...blurSwap}>
            <div className="text-[11.5px] font-semibold text-white/55">{q.from}</div>
            <p className="font-display mt-1 text-[24px] leading-[1.25] tracking-[-0.01em]">{q.text}</p>
            <p className="mt-2 text-[13px] text-white/70">— {q.by}</p>
          </motion.div>
        </AnimatePresence>
      </Well>
      <div className="mt-2.5 flex items-center gap-2">
        <HoodButton title="Another" label icon={<ArrowUpRight size={13} strokeWidth={2.6} />} className="px-3.5" onClick={() => setI((i + 1) % lines.length)} />
        <HoodButton
          title={kept.current.has(i) ? "Kept in Plan" : "Keep"}
          label
          filled={!kept.current.has(i)}
          icon={<Plus size={13} strokeWidth={2.8} />}
          className="px-3.5"
          onClick={() => {
            if (kept.current.has(i)) return
            kept.current.add(i)
            nook.set((s) => ({ notes: [`${q.text} — ${q.by.split(",")[0]}`, ...s.notes] }))
            say("Kept in Plan, as a note")
            bump((n) => n + 1)
          }}
        />
        <LensPicker label="How often" className="ml-auto w-[230px] whitespace-nowrap" value={every} onChange={setEvery} options={[{ value: "1h", label: "Hourly" }, { value: "2h", label: "2 hours" }, { value: "off", label: "Off" }]} />
      </div>
    </div>
  )
}

/* ───────────── Inbox ───────────── */

const people = [
  { id: "mum", name: "Mum", app: "Messages", unread: 0, act: "Open in Messages", said: "Opened Messages with it, ready to send" },
  { id: "sam", name: "Sam", app: "WhatsApp", unread: 2, act: "Put in WhatsApp", said: "It's in WhatsApp's box. You press Send." },
  { id: "alex", name: "Alex", app: "Telegram", unread: 0, act: "Put in Telegram", said: "It's in Telegram's box. You press Send." },
  { id: "jo", name: "Jo", app: "Instagram", unread: 1, act: "Copy and open Instagram", said: "Copied. Instagram is open at Jo's chat: paste it there." },
]

export function InboxPage() {
  const { width } = usePageBox()
  const [who, setWho] = useState("sam")
  const [draft, setDraft] = useState<Record<string, string>>({ sam: "On my way, ten minutes" })
  const p = people.find((x) => x.id === who)!
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Inbox" />
      <div className="flex gap-2">
        {people.map((x) => (
          <Press key={x.id} onClick={() => setWho(x.id)} className={cn("relative flex flex-1 flex-col items-center gap-1.5 rounded-[18px] py-2.5 transition-colors", x.id === who ? "bg-white/[0.17]" : "bg-white/10 hover:bg-white/[0.14]")}>
            <span className="grid size-10 place-items-center rounded-full bg-white/20 text-[16px] font-semibold">{x.name[0]}</span>
            <span className="text-[13px] font-semibold">{x.name}</span>
            <span className="text-[11px] text-white/55">{x.app}</span>
            {x.unread > 0 && <span className="tabular absolute right-2.5 top-2 grid size-[18px] place-items-center rounded-full bg-white text-[11px] font-bold text-black">{x.unread}</span>}
          </Press>
        ))}
      </div>
      <Well className="mt-2.5 flex items-center gap-2 py-1.5 pl-3.5 pr-1.5 transition-colors focus-within:bg-white/[0.15]" radius={22}>
        <input value={draft[who] ?? ""} onChange={(e) => setDraft({ ...draft, [who]: e.target.value })} placeholder={`Write to ${p.name}`} aria-label={`Write to ${p.name}`} className="h-8 min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-white/50" />
        <HoodButton title={p.act} label filled icon={<Send size={13} strokeWidth={2.6} />} className="px-3.5" onClick={() => { say(p.said); setDraft({ ...draft, [who]: "" }) }} />
      </Well>
      <Aside>The button says what will happen. Only Messages can send for Nook, and only once you turn that on.</Aside>
    </div>
  )
}

/* ───────────── Tray ───────────── */

const trayFiles = [
  { id: "a", name: "Trip photos.zip", size: "48 MB", icon: FileArchive },
  { id: "b", name: "Essay draft.pdf", size: "320 KB", icon: FileText },
  { id: "c", name: "Screenshot 22 Dec.png", size: "1.2 MB", icon: ImageIcon },
  { id: "d", name: "Clair de lune.mp3", size: "6.4 MB", icon: FileAudio },
]

export function TrayPage() {
  const { width } = usePageBox()
  const [files, setFiles] = useState(trayFiles)
  const [gone, setGone] = useState<(typeof trayFiles)[number] | null>(null)
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Tray"><HoodButton title="AirDrop all" label icon={<Share size={13} strokeWidth={2.6} />} className="px-3" onClick={() => say("On your Mac, AirDrop opens with them")} /></TitleRow>
      <div className="grid grid-cols-2 gap-2">
        <AnimatePresence initial={false}>
          {files.map((f) => {
            const I = f.icon
            return (
              <motion.div key={f.id} layout exit={{ opacity: 0, scale: 0.9, filter: "blur(6px)" }} transition={{ type: "spring", visualDuration: 0.36, bounce: 0.1 }}>
                <Well className="group flex items-center gap-3 p-3" radius={18}>
                  <span className="grid size-10 shrink-0 place-items-center rounded-[10px] bg-white/[0.14]"><I size={20} strokeWidth={2} /></span>
                  <span className="min-w-0 flex-1"><span className="block truncate text-[13.5px] font-semibold">{f.name}</span><span className="text-[11.5px] text-white/55">{f.size}</span></span>
                  <button type="button" aria-label={`Delete ${f.name}`} onClick={() => { setFiles((x) => x.filter((y) => y.id !== f.id)); setGone(f) }} className="grid size-7 place-items-center rounded-full text-white/70 opacity-0 transition-opacity hover:bg-white/15 group-hover:opacity-100 focus-visible:opacity-100"><X size={14} strokeWidth={2.6} /></button>
                </Well>
              </motion.div>
            )
          })}
        </AnimatePresence>
      </div>
      <div className="mt-2.5 min-h-[32px]">
        <AnimatePresence mode="popLayout" initial={false}>
          {gone ? (
            <motion.div key="gone" {...blurSwap} className="flex items-center gap-2 text-[13px] font-semibold">
              Deleted
              <HoodButton title="Undo" label icon={<Undo2 size={13} strokeWidth={2.6} />} className="px-3" onClick={() => { setFiles((x) => [...x, gone].sort((a, b) => a.id.localeCompare(b.id))); setGone(null) }} />
            </motion.div>
          ) : (
            <motion.p key="hint" {...blurSwap} className="text-[12.5px] text-white/60">Drop files on the camera to park them here. The originals never change.</motion.p>
          )}
        </AnimatePresence>
      </div>
    </div>
  )
}

/* ───────────── Mirror ───────────── */

export function MirrorPage() {
  const { width } = usePageBox()
  const video = useRef<HTMLVideoElement>(null)
  const [stream, setStream] = useState<MediaStream | null>(null)
  const [flip, setFlip] = useState(false)
  const [error, setError] = useState("")
  useEffect(() => () => stream?.getTracks().forEach((t) => t.stop()), [stream])
  useEffect(() => {
    if (video.current && stream) video.current.srcObject = stream
  }, [stream])
  const start = async () => {
    try {
      setStream(await navigator.mediaDevices.getUserMedia({ video: { width: 640, height: 480 } }))
    } catch {
      setError("The browser didn't allow the camera. Nothing was recorded.")
    }
  }
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Mirror">
        {stream && <HoodButton title={flip ? "As you see yourself" : "As others see you"} label icon={<FlipHorizontal2 size={13} strokeWidth={2.6} />} className="px-3" onClick={() => setFlip(!flip)} />}
      </TitleRow>
      <Well className="relative aspect-[4/3] overflow-hidden" radius={22}>
        {stream ? (
          <video ref={video} autoPlay playsInline muted className="size-full object-cover" style={{ transform: flip ? "scaleX(-1)" : undefined }} />
        ) : (
          <div className="flex size-full flex-col items-center justify-center gap-3 px-8 text-center">
            <Camera size={28} strokeWidth={1.8} className="text-white/80" />
            <p className="text-[14px] font-semibold">Off until you turn it on</p>
            <p className="text-[12.5px] leading-relaxed text-white/60">{error || "Check how you look before a call. Your picture stays in this tab and stops when you leave."}</p>
            <HoodButton title="Use my camera" label filled icon={<Camera size={13} strokeWidth={2.6} />} className="px-3.5" onClick={start} />
          </div>
        )}
      </Well>
    </div>
  )
}

/* ───────────── Clean ───────────── */

export function CleanPage() {
  const { width } = usePageBox()
  const [endAt, setEndAt] = useState<number | null>(null)
  useTick(250)
  const left = endAt ? Math.max(0, (endAt - Date.now()) / 1000) : 60
  useEffect(() => {
    if (endAt && left <= 0) setEndAt(null)
  }, [endAt, left])
  const r = 52
  const c = 2 * Math.PI * r
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Clean" />
      <Well className="flex items-center gap-5 p-4" radius={22}>
        <div className="relative grid size-[120px] shrink-0 place-items-center">
          <svg width={120} height={120} className="absolute -rotate-90" aria-hidden>
            <circle cx={60} cy={60} r={r} fill="none" stroke="rgb(255 255 255 / 0.14)" strokeWidth={6} />
            <circle cx={60} cy={60} r={r} fill="none" stroke="#fff" strokeWidth={6} strokeLinecap="round" strokeDasharray={c} strokeDashoffset={c * (1 - left / 60)} />
          </svg>
          <span className="tabular text-[30px] font-semibold">{Math.ceil(left)}</span>
        </div>
        <div className="min-w-0">
          <p className="text-[17px] font-semibold">{endAt ? "Keyboard locked" : "Wipe your keyboard"}</p>
          <p className="mt-1 text-[12.5px] leading-relaxed text-white/65">{endAt ? "On your Mac, keys do nothing until it ends. The trackpad still works." : "Locks the keyboard for a minute so you can wipe it. The trackpad still works."}</p>
          <HoodButton title={endAt ? "Stop" : "Lock for a minute"} label filled={!endAt} icon={endAt ? <Square size={11} strokeWidth={3} /> : <Play size={12} strokeWidth={3} />} className="mt-3 px-3.5" onClick={() => setEndAt(endAt ? null : Date.now() + 60_000)} />
        </div>
      </Well>
    </div>
  )
}

/* ───────────── Menu bar icons ───────────── */

const barItems = [
  { id: "wifi", name: "Wi-Fi", icon: Wifi },
  { id: "bt", name: "Bluetooth", icon: Bluetooth },
  { id: "cloud", name: "Cloud backup", icon: Cloud },
  { id: "vpn", name: "VPN", icon: Shield },
  { id: "stats", name: "Stats", icon: Gauge },
  { id: "battery", name: "Battery", icon: BatteryMedium },
]

export function MenuBarPage() {
  const { width } = usePageBox()
  const [shown, setShown] = useState<string[]>(["wifi", "battery"])
  const row = (title: string, ids: string[]) => (
    <Well className="p-3" radius={18}>
      <div className="mb-2 text-[12px] font-semibold text-white/60">{title}</div>
      <div className="flex min-h-[40px] flex-wrap gap-1.5">
        {ids.map((id) => {
          const it = barItems.find((b) => b.id === id)!
          const I = it.icon
          return (
            <motion.button key={id} layoutId={`bar-${id}`} type="button" aria-label={`${shown.includes(id) ? "Tuck away" : "Show"} ${it.name}`} onClick={() => setShown((s) => (s.includes(id) ? s.filter((x) => x !== id) : [...s, id]))} className="flex h-10 items-center gap-2 rounded-full bg-white/[0.12] px-3 text-[13px] font-semibold hover:bg-white/20" transition={{ type: "spring", visualDuration: 0.4, bounce: 0.15 }}>
              <I size={16} strokeWidth={2.2} />
              {it.name}
            </motion.button>
          )
        })}
        {ids.length === 0 && <span className="self-center text-[12.5px] text-white/50">None</span>}
      </div>
    </Well>
  )
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Menu bar icons" />
      <LayoutGroup id="menubar">
        <div className="flex flex-col gap-2">
          {row("In the menu bar", barItems.map((b) => b.id).filter((id) => shown.includes(id)))}
          {row("Tucked away until you want them", barItems.map((b) => b.id).filter((id) => !shown.includes(id)))}
        </div>
      </LayoutGroup>
      <Aside>Press one to move it. Moving icons on a Mac needs Accessibility access.</Aside>
    </div>
  )
}

/* ───────────── ClipSync ───────────── */

function ExampleCode({ size = 132 }: { size?: number }) {
  const n = 25
  const cells = useMemo(() => {
    let s = 7
    const rnd = () => ((s = (s * 16807) % 2147483647) / 2147483647)
    const finder = (x: number, y: number) => [[0, 0], [n - 7, 0], [0, n - 7]].some(([a, b]) => x >= a && x < a + 7 && y >= b && y < b + 7)
    const out: [number, number][] = []
    for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) if (!finder(x, y) && rnd() > 0.52) out.push([x, y])
    return out
  }, [])
  const eye = (x: number, y: number) => (
    <g key={`${x}${y}`}>
      <rect x={x + 0.5} y={y + 0.5} width={6} height={6} rx={1.6} fill="none" stroke="#000" strokeWidth={1} />
      <rect x={x + 2} y={y + 2} width={3} height={3} rx={0.8} />
    </g>
  )
  return (
    <svg viewBox={`-2 -2 ${n + 4} ${n + 4}`} width={size} height={size} className="rounded-[14px] bg-white" aria-label="An example code">
      {cells.map(([x, y]) => <rect key={`${x}-${y}`} x={x + 0.08} y={y + 0.08} width={0.84} height={0.84} rx={0.25} />)}
      {eye(0, 0)}
      {eye(n - 7, 0)}
      {eye(0, n - 7)}
    </svg>
  )
}

/** Off as Nook comes. It turns itself on once here, to show that's all there is to it, unless you get there first. */
export function ClipSyncPage() {
  const { width, compact } = usePageBox()
  const { visible } = useScreen()
  const reduce = useReducedMotion()
  const [on, setOn] = useState(!!reduce)
  const shown = useRef(!!reduce)
  useEffect(() => {
    if (shown.current || !visible) return
    const t = window.setTimeout(() => {
      shown.current = true
      setOn(true)
    }, 1300)
    return () => clearTimeout(t)
  }, [visible])
  const turn = (v: boolean) => {
    shown.current = true
    setOn(v)
  }
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="ClipSync">
        <span className="mr-2 text-[12px] font-semibold text-white/80" aria-hidden>{on ? "On" : "Off"}</span>
        <Switch checked={on} onCheckedChange={turn} ariaLabel="ClipSync" className="[&_[role=switch]]:data-[state=checked]:bg-[#30d158] [&_[role=switch]>div]:bg-white" />
      </TitleRow>
      <Well className={cn("flex items-center", compact ? "gap-3.5 p-3" : "gap-5 p-4")} radius={22} lit={on}>
        <div className="relative grid shrink-0 place-items-center text-center">
          <motion.div initial={false} animate={{ opacity: on ? 1 : 0.16, scale: on || reduce ? 1 : 0.94, filter: on ? "blur(0px)" : "blur(5px)" }} transition={{ type: "spring", visualDuration: 0.35, bounce: 0.1 }} aria-hidden={!on}>
            <ExampleCode size={compact ? 84 : 132} />
          </motion.div>
          <div className="mt-1.5 text-[11px] font-semibold text-white/55">Example code</div>
        </div>
        {/* Both in one place, so switching never moves the page. */}
        <div className="grid min-w-0 text-[13px] leading-relaxed text-white/75 [&>*]:col-start-1 [&>*]:row-start-1">
          {[false, true].map((state) => (
            <motion.div key={String(state)} initial={false} animate={{ opacity: on === state ? 1 : 0, filter: on === state ? "blur(0px)" : "blur(4px)" }} transition={{ duration: 0.2 }} aria-hidden={on !== state} className={on === state ? "" : "pointer-events-none"}>
              <p className="text-[16px] font-semibold text-white">{state ? "Scan it with your phone's camera" : "One switch, and it's on"}</p>
              <p className="mt-1.5">{state ? "A page opens with the newest copy, and sends back what you paste there. The phone needs no app." : "ClipSync comes inside Nook on a Mac, so there is nothing else to install."}</p>
              <p className="mt-1.5">{state ? "Other computers join with a one-time code. Copies are encrypted, and ones a password manager marks as private are never sent." : "Copy here, paste on your phone or another computer, and back."}</p>
            </motion.div>
          ))}
        </div>
      </Well>
      <Aside>Off until you turn it on. It can rest by itself when no device is around.</Aside>
    </div>
  )
}

/* ───────────── Websites ───────────── */

export const sites = ["Instagram", "WhatsApp", "YouTube", "X", "Pinterest", "Reddit", "Threads", "Telegram"]

export function WebsitesPage({ onOpen }: { onOpen: (site: string) => void }) {
  const { width, compact } = usePageBox()
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Websites"><HoodButton title="Edit" label icon={<Plus size={13} strokeWidth={2.8} />} className="px-3" onClick={() => say("Edit adds, removes and puts sites in order")} /></TitleRow>
      <div className={cn("grid gap-2", compact ? "grid-cols-4" : "grid-cols-4")}>
        {sites.map((s) => (
          <Press key={s} scale={0.95} onClick={() => onOpen(s)} className="flex flex-col items-center gap-2 rounded-[18px] bg-white/10 py-3.5 transition-colors hover:bg-white/[0.17]" aria-label={`Open ${s} in a small window`}>
            <span className="grid size-10 place-items-center rounded-full bg-white/[0.18] text-[16px] font-bold">{s[0]}</span>
            <span className="text-[12.5px] font-semibold">{s}</span>
          </Press>
        ))}
      </div>
    </div>
  )
}

/* ───────────── Windows on the screen ───────────── */

/** A window of Nook's own: a dark bar with its name and a close button. */
function NookWindow({ title, onClose, children, className, style, bar }: { title: string; onClose?: () => void; children: ReactNode; className?: string; style?: React.CSSProperties; bar?: ReactNode }) {
  return (
    <div className={cn("ui absolute flex flex-col overflow-hidden rounded-[14px] bg-[#1c1d22] text-white shadow-[0_24px_50px_-18px_rgb(10_20_40/0.7),inset_0_0_0_0.5px_rgb(255_255_255/0.2)]", className)} style={style}>
      <div className="flex h-8 shrink-0 items-center gap-2 px-2.5 text-[12px] font-semibold">
        {onClose && (
          <button type="button" aria-label={`Close ${title}`} onClick={onClose} className="grid size-5 place-items-center rounded-full bg-white/15 hover:bg-white/25"><X size={11} strokeWidth={3} /></button>
        )}
        <span className="truncate">{title}</span>
        <span className="ml-auto flex items-center gap-1.5 text-white/60">{bar}</span>
      </div>
      <div className="relative min-h-0 flex-1">{children}</div>
    </div>
  )
}

export function SiteWindow({ site, onClose }: { site: string; onClose: () => void }) {
  const { width, height, compact } = useScreen()
  const w = compact ? width - 40 : 330
  const h = height - 30 - 36
  return (
    <NookWindow title={site} onClose={onClose} bar={<span>…</span>} style={{ width: w, height: h, right: 18, top: 14 }}>
      <div className="flex h-full flex-col gap-3 overflow-hidden bg-[#f3f4f6] p-3">
        {[0, 1, 2].map((i) => (
          <motion.div key={i} initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: 0.25 + i * 0.08 }} className="rounded-[12px] bg-white p-2.5 shadow-sm">
            <div className="flex items-center gap-2"><span className="size-7 rounded-full bg-[#d9dde4]" /><span className="h-2.5 w-24 rounded-full bg-[#d9dde4]" /></div>
            <div className="mt-2.5 h-[110px] rounded-[8px]" style={{ background: ["linear-gradient(135deg,#c9d6ee,#f2d4c6)", "linear-gradient(135deg,#d7e7d3,#c4d7ee)", "linear-gradient(135deg,#efe0c5,#e3c9d9)"][i] }} />
          </motion.div>
        ))}
      </div>
    </NookWindow>
  )
}

/** Videos: a picture you can drag anywhere; let go and it settles into the nearest corner, which shows while you drag. */
export function VideoWindow() {
  const { width, height, scale, compact } = useScreen()
  const reduce = useReducedMotion()
  const H = height - 30
  const w = compact ? Math.round(width * 0.62) : 320
  const h = Math.round((w * 9) / 16) + 32
  const m = 14
  const corners = useMemo(() => [[m, m], [width - w - m, m], [m, H - h - m], [width - w - m, H - h - m]] as const, [width, w, H, h])
  const [corner, setCorner] = useState(3)
  const [aim, setAim] = useState<number | null>(null)
  const x = useMotionValue<number>(corners[3][0])
  const y = useMotionValue<number>(corners[3][1])
  useEffect(() => {
    x.set(corners[corner][0])
    y.set(corners[corner][1])
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [corners])
  const [playing, setPlaying] = useState(true)
  const t = useTick(100)
  const [at, setAt] = useState(0.18)
  useEffect(() => {
    if (playing) setAt((a) => (a + 0.002) % 1)
  }, [t, playing])

  const drag = useRef<{ px: number; py: number; x0: number; y0: number; moved: boolean } | null>(null)
  const nearest = (cx: number, cy: number) => (cx + w / 2 > width / 2 ? 1 : 0) + (cy + h / 2 > H / 2 ? 2 : 0)
  const down = (e: ReactPointerEvent) => {
    if ((e.target as HTMLElement).closest("[data-keep]")) return
    e.currentTarget.setPointerCapture(e.pointerId)
    drag.current = { px: e.clientX, py: e.clientY, x0: x.get(), y0: y.get(), moved: false }
  }
  const move = (e: ReactPointerEvent) => {
    const d = drag.current
    if (!d) return
    const dx = (e.clientX - d.px) / scale
    const dy = (e.clientY - d.py) / scale
    if (Math.hypot(dx, dy) > 4) d.moved = true
    if (!d.moved) return
    x.set(d.x0 + dx)
    y.set(d.y0 + dy)
    setAim(nearest(x.get(), y.get()))
  }
  const up = () => {
    const d = drag.current
    drag.current = null
    if (!d) return
    if (!d.moved) return setPlaying((p) => !p)
    const k = nearest(x.get(), y.get())
    setCorner(k)
    setAim(null)
    const c = reduce ? { duration: 0 } : ({ type: "spring", visualDuration: 0.42, bounce: 0.18 } as const)
    animate(x, corners[k][0], c)
    animate(y, corners[k][1], c)
  }

  return (
    <>
      <AnimatePresence>
        {aim != null && (
          <motion.div key="aim" initial={{ opacity: 0 }} animate={{ opacity: 1, left: corners[aim][0], top: corners[aim][1] }} exit={{ opacity: 0 }} transition={{ type: "spring", visualDuration: 0.25, bounce: 0 }} className="absolute rounded-[14px] bg-white/25 shadow-[inset_0_0_0_1.5px_rgb(255_255_255/0.7)]" style={{ width: w, height: h }} />
        )}
      </AnimatePresence>
      <motion.div style={{ x, y, width: w, height: h }} className="absolute left-0 top-0 cursor-grab touch-none select-none active:cursor-grabbing" onPointerDown={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up}>
        <NookWindow title="Holiday clip.mov" className="inset-0" bar={<span className="tabular">{`${Math.floor(at * 3)}:${String(Math.floor((at * 180) % 60)).padStart(2, "0")}`} / 3:00</span>}>
          <div className="absolute inset-0 overflow-hidden">
            <motion.div className="absolute inset-[-40%]" style={{ background: "radial-gradient(40% 40% at 30% 60%, #ffcfa8, transparent 70%), radial-gradient(35% 35% at 70% 35%, #9cc0ff, transparent 70%), linear-gradient(160deg,#3d5f9c,#e8b9a2)" }} animate={playing && !reduce ? { rotate: 360 } : undefined} transition={{ duration: 40, repeat: Infinity, ease: "linear" }} />
            <AnimatePresence>
              {!playing && (
                <motion.span key="p" initial={{ opacity: 0, scale: 0.8 }} animate={{ opacity: 1, scale: 1 }} exit={{ opacity: 0 }} className="absolute left-1/2 top-1/2 grid size-11 -translate-x-1/2 -translate-y-1/2 place-items-center rounded-full bg-black/45 backdrop-blur"><Play size={18} fill="#fff" strokeWidth={0} /></motion.span>
              )}
            </AnimatePresence>
            <div className="absolute inset-x-2.5 bottom-2.5 flex items-center gap-2" data-keep>
              <button type="button" aria-label={playing ? "Pause" : "Play"} onClick={() => setPlaying(!playing)} className="grid size-6 place-items-center rounded-full bg-black/40">{playing ? <Pause size={11} fill="#fff" strokeWidth={0} /> : <Play size={11} fill="#fff" strokeWidth={0} />}</button>
              <div className="relative h-1 flex-1 rounded-full bg-white/35"><div className="absolute inset-y-0 left-0 rounded-full bg-white" style={{ width: `${at * 100}%` }} /></div>
            </div>
          </div>
        </NookWindow>
      </motion.div>
    </>
  )
}

/** Tandem: another device's screen in a window of Nook's, no browser. Off, there's nothing there at all, which is the point. */
export function TandemWindow() {
  const { width, height, compact } = useScreen()
  const [device, setDevice] = useState<"phone" | "mac" | "off">("phone")
  const w = device === "phone" ? 220 : device === "off" ? Math.min(300, width - 40) : Math.min(compact ? width - 40 : 440, width - 40)
  const time = new Date().toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }).replace(/\s?[AP]M/i, "")
  return (
    <motion.div layout className="absolute left-1/2 top-3 -translate-x-1/2" style={{ width: w }} transition={{ type: "spring", visualDuration: 0.45, bounce: 0.12 }}>
      <AnimatePresence mode="popLayout" initial={false}>
        {device === "off" ? (
          <motion.p key="off" {...blurSwap} className="ui rounded-[20px] bg-black/45 px-5 py-4 text-center text-[14px] font-medium leading-relaxed">
            <span className="block text-[16px] font-semibold">Tandem is off</span>
            <span className="text-white/80">Nothing of it is running.</span>
          </motion.p>
        ) : (
          <motion.div key="window" {...blurSwap}>
          <NookWindow
            title={device === "phone" ? "Phone" : "Studio Mac"}
            className="relative"
            bar={<><span className="size-1.5 rounded-full bg-[#30d158]" />Connected</>}
            style={{ height: Math.min(height - 30 - 70, device === "phone" ? 400 : 300) }}
          >
            <div className="flex h-full items-center justify-center bg-[#0f1013] p-2.5">
              <AnimatePresence mode="popLayout" initial={false}>
                {device === "phone" ? (
                  <motion.div key="phone" {...blurSwap} className="relative aspect-[9/19.5] h-full overflow-hidden rounded-[26px] shadow-[inset_0_0_0_3px_#000]" style={{ background: "linear-gradient(170deg,#4a6fb0,#ebcdbd)" }}>
                    <div className="absolute left-1/2 top-2 h-4 w-14 -translate-x-1/2 rounded-full bg-black" />
                    <div className="tabular mt-10 text-center text-[40px] font-semibold leading-none">{time}</div>
                    <div className="mx-4 mt-6 grid grid-cols-4 gap-2.5">
                      {Array.from({ length: 12 }, (_, i) => <span key={i} className="aspect-square rounded-[9px] bg-white/30" />)}
                    </div>
                    <div className="absolute inset-x-3 bottom-3 grid grid-cols-4 gap-2.5 rounded-[18px] bg-white/25 p-2">
                      {Array.from({ length: 4 }, (_, i) => <span key={i} className="aspect-square rounded-[9px] bg-white/50" />)}
                    </div>
                  </motion.div>
                ) : (
                  <motion.div key="mac" {...blurSwap} className="relative h-full w-full overflow-hidden rounded-[8px]" style={{ background: "linear-gradient(170deg,#2f4f7f,#c9a9b6)" }}>
                    <div className="h-4 bg-black/20" />
                    <div className="absolute left-6 top-9 h-[55%] w-[55%] rounded-[8px] bg-white/80 shadow-lg" />
                    <div className="absolute right-6 top-14 h-[45%] w-[35%] rounded-[8px] bg-white/60 shadow-lg" />
                  </motion.div>
                )}
              </AnimatePresence>
            </div>
          </NookWindow>
          </motion.div>
        )}
      </AnimatePresence>
      <div className="ui mt-2.5 flex justify-center">
        <LensPicker label="Device" value={device} onChange={setDevice} className="bg-black/35" options={[{ value: "phone", label: "Phone" }, { value: "mac", label: "Mac" }, { value: "off", label: "Off" }]} />
      </div>
    </motion.div>
  )
}

/* ───────────── Flick ───────────── */

export const flickAsks = [
  { ask: "Put my screenshots in a folder", steps: ["Looking at Desktop", "Found 14 screenshots", "Moving them to Desktop › Screenshots"], answer: "Done. 14 screenshots are in Desktop › Screenshots." },
  { ask: "What's on after lunch?", steps: ["Opening Calendar", "Reading today"], answer: "Two things: the design review at 2:00 and the dentist at 4:30." },
  { ask: "Summarise this page", steps: ["Reading the page in Safari"], answer: "A long read on night trains in Europe: three routes, what each costs, and how to book a cabin." },
]

/** Flick's pill, out of the camera: only as big as what it has to say, and back in when it's done. */
export function FlickPill({ ask, onDone }: { ask: string | null; onDone: () => void }) {
  const [text, setText] = useState("")
  const [run, setRun] = useState<{ ask: string; step: number; answer?: string } | null>(null)
  const timers = useRef<number[]>([])
  const clear = () => {
    timers.current.forEach(clearTimeout)
    timers.current = []
  }
  const go = (words: string) => {
    clear()
    const plan = flickAsks.find((a) => a.ask === words) ?? { ask: words, steps: ["Thinking"], answer: "This page can only play the examples. On your Mac, Flick does it, with your own Codex or Claude account." }
    setText("")
    setRun({ ask: words, step: 0 })
    plan.steps.forEach((_, i) => timers.current.push(window.setTimeout(() => setRun({ ask: words, step: i }), i * 1100)))
    timers.current.push(window.setTimeout(() => setRun({ ask: words, step: plan.steps.length, answer: plan.answer }), plan.steps.length * 1100 + 300))
  }
  useEffect(() => {
    if (ask) go(ask)
    return clear
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ask])
  const plan = run ? flickAsks.find((a) => a.ask === run.ask) : null
  const phase = run && !run.answer ? (plan?.steps[run.step] ?? "Thinking") : null
  const spring = { type: "spring", visualDuration: 0.42, bounce: 0.14 } as const

  return (
    <div className="absolute inset-x-0 top-0 flex justify-center">
      <motion.div layout transition={spring} className="ui mt-1.5 overflow-hidden bg-[#141518] text-white shadow-[0_18px_40px_-14px_rgb(10_20_40/0.7),inset_0_0_0_0.5px_rgb(255_255_255/0.18)]" style={{ borderRadius: 22 }}>
        <AnimatePresence mode="popLayout" initial={false}>
          {!run && (
            <motion.form key="ask" layout {...blurSwap} className="flex h-11 w-[330px] items-center gap-2 pl-3.5 pr-1.5" onSubmit={(e) => { e.preventDefault(); if (text.trim()) go(text.trim()) }}>
              <MousePointerClick size={16} strokeWidth={2.2} className="shrink-0 text-[#0a84ff]" />
              <input value={text} onChange={(e) => setText(e.target.value)} placeholder="Ask Flick…" aria-label="Ask Flick" className="h-full min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-white/50" />
              <button type="submit" aria-label="Send" className="grid size-8 place-items-center rounded-full bg-[#0a84ff] disabled:opacity-40" disabled={!text.trim()}><ArrowUp size={16} strokeWidth={2.8} /></button>
            </motion.form>
          )}
          {run && phase && (
            <motion.div key="work" layout {...blurSwap} className="flex h-11 w-[300px] items-center gap-2.5 pl-3.5 pr-1.5">
              <MousePointerClick size={16} strokeWidth={2.2} className="shrink-0 animate-pulse text-[#0a84ff]" />
              <AnimatePresence mode="popLayout" initial={false}>
                <motion.span key={phase} {...blurSwap} className="min-w-0 flex-1 truncate text-[13px] font-semibold">{phase}…</motion.span>
              </AnimatePresence>
              <button type="button" onClick={() => { clear(); setRun(null); onDone() }} className="h-7 rounded-full bg-white/15 px-3 text-[12px] font-semibold hover:bg-white/25">Stop</button>
            </motion.div>
          )}
          {run?.answer && (
            <motion.div key="answer" layout {...blurSwap} className="w-[360px] p-3.5">
              <div className="flex items-center gap-2 text-[12px] font-semibold text-white/60"><MousePointerClick size={14} strokeWidth={2.2} className="text-[#0a84ff]" />{run.ask}</div>
              <p className="mt-1.5 text-[15px] font-medium leading-snug">{run.answer}</p>
              <div className="mt-3 flex justify-end">
                <button type="button" onClick={() => { setRun(null); onDone() }} className="h-7 rounded-full bg-white px-3.5 text-[12px] font-semibold text-black">Done</button>
              </div>
            </motion.div>
          )}
        </AnimatePresence>
      </motion.div>
    </div>
  )
}
