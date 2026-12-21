import { useEffect, useRef, useState, type ReactNode } from "react"
import { AnimatePresence, motion, useInView, useReducedMotion } from "motion/react"
import { Check, CornerDownLeft, Pause, Play, RotateCcw, Search } from "lucide-react"
import { Tabs, TabsList, TabsTrigger } from "@/components/motion/tabs"
import { contentOpacity, hoodAt, hoodPath, springAt } from "@/nook/hood"
import { Ring } from "@/components/nook/kit"
import { wallpaper } from "@/components/site/MiniNook"
import { Reveal } from "@/components/site/Reveal"
import { cn } from "@/lib/utils"

/* A short film, drawn live: every frame comes from the time, so it can be scrubbed, paused and replayed. */

const W = 960
const H = 600
const MID = W / 2
const REST = { width: 176, height: 32 }

type Pt = { x: number; y: number }
type Frame = {
  cursor: Pt
  press: boolean
  open: number
  openSize: { width: number; height: number }
  page: ReactNode
  beside: ReactNode
  window: ReactNode
  keys: string | null
}
type Scenario = { id: string; label: string; length: number; captions: [number, string][]; frame: (t: number) => Frame }

const clamp = (v: number, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, v))
const ease = (t: number, a: number, b: number) => {
  const k = clamp((t - a) / (b - a))
  return k * k * (3 - 2 * k)
}
const path = (t: number, stops: [number, Pt][]): Pt => {
  let p = stops[0][1]
  for (let i = 1; i < stops.length; i++) {
    const [t0, a] = stops[i - 1]
    const [t1, b] = stops[i]
    if (t >= t0) {
      const k = ease(t, t0 + (t1 - t0) * 0.1, t1)
      p = { x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k }
    }
  }
  return p
}
/** Motion.notchOpen to open and Motion.notchClose to close, as closed-form springs. */
const opened = (t: number, at: number, closeAt = Infinity) => {
  const up = springAt(t - at, 0.64, 0.04)
  return t < closeAt ? up : up * (1 - springAt(t - closeAt, 0.34, 0))
}
const typed = (t: number, at: number, text: string) => text.slice(0, clamp(Math.floor((t - at) / 0.075), 0, text.length))
const clockIn = (min: number) => new Date(Date.now() + min * 60_000).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }).toLowerCase()

const notchAt: Pt = { x: MID, y: 14 }

function TypeField({ text, caret }: { text: string; caret: boolean }) {
  return (
    <div className="flex h-9 items-center gap-2.5 rounded-full bg-white/10 px-3.5 text-[14px] font-semibold">
      <Search size={14} strokeWidth={2.6} className="text-white/80" />
      <span className="truncate">{text || <span className="text-white/50">Type anything</span>}</span>
      {caret && <span className="-ml-2 h-4 w-[2px] animate-pulse rounded-full bg-white" />}
    </div>
  )
}

function Answer({ title, detail, lit, icon }: { title: string; detail: string; lit?: boolean; icon: ReactNode }) {
  return (
    <div className={cn("flex h-11 items-center gap-3 rounded-[13px] px-3", lit && "bg-white/[0.14]")}>
      <span className="grid size-7 shrink-0 place-items-center rounded-[8px] bg-white/[0.12]">{icon}</span>
      <span className="flex min-w-0 flex-1 flex-col">
        <span className="truncate text-[14px] font-semibold">{title}</span>
        <span className="truncate text-[12px] font-semibold text-white/65">{detail}</span>
      </span>
      {lit && <CornerDownLeft size={14} strokeWidth={2.6} className="text-white/70" />}
    </div>
  )
}

const timerScene: Scenario = {
  id: "timer",
  label: "Start a timer",
  length: 8,
  captions: [
    [0, "Point at the camera."],
    [1.2, "It opens, ready for typing. No click, no shortcut."],
    [2.5, "It says what it will do before you press Return."],
    [3.5, "Return starts the timer, and Nook gets out of the way."],
    [4.4, "The time left waits beside the camera."],
  ],
  frame(t) {
    const text = typed(t, 1.75, "25m tea")
    const left = 25 * 60 - Math.max(0, t - 3.6)
    const mm = `${Math.floor(left / 60)}:${String(Math.floor(left % 60)).padStart(2, "0")}`
    return {
      cursor: path(t, [[0, { x: 690, y: 430 }], [1.05, notchAt], [3.7, notchAt], [4.9, { x: 720, y: 360 }]]),
      press: false,
      open: opened(t, 1.1, 3.55),
      openSize: { width: 440, height: text.length > 2 ? 186 : 92 },
      keys: t > 3.3 && t < 3.75 ? "Return" : null,
      page: (
        <div className="flex flex-col gap-2 p-4 pt-[40px]">
          <TypeField text={text} caret={t < 3.4} />
          {text.length > 2 && (
            <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="flex flex-col gap-1">
              <Answer lit title={text.length >= 7 ? "Tea" : "Timer"} detail={`25 minutes · ends at ${clockIn(25)}`} icon={<Ring frac={1} size={16} stroke={2.2} />} />
              <Answer title="Search the web" detail={text} icon={<Search size={14} strokeWidth={2.6} />} />
            </motion.div>
          )}
        </div>
      ),
      beside:
        t > 3.75 ? (
          <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="flex w-full items-center justify-between px-2.5 text-[13px] font-semibold">
            <Ring frac={left / 1500} size={16} stroke={2.2} />
            <span className="tabular text-timer">{mm}</span>
          </motion.div>
        ) : null,
      window: null,
    }
  },
}

const clipRows = ["See you at seven", "Meeting moved to Thursday", "12 Harbour Street", "#8474FC"]
const clipScene: Scenario = {
  id: "clip",
  label: "Copy it again",
  length: 8.5,
  captions: [
    [0, "Point at the camera."],
    [1.3, "Home shows the last thing you copied."],
    [2.2, "Scroll over it to go back through the rest."],
    [3.3, "Click, and it's on your clipboard again."],
    [4.4, "Paste it wherever you were."],
  ],
  frame(t) {
    const roll = ease(t, 2.3, 3.0) * 2
    const copied = t > 3.35
    const pasted = t > 5.6
    return {
      cursor: path(t, [[0, { x: 300, y: 460 }], [1.0, notchAt], [1.9, { x: 600, y: 118 }], [3.9, { x: 600, y: 118 }], [5.1, { x: 330, y: 330 }]]),
      press: (t > 3.2 && t < 3.4) || (t > 5.35 && t < 5.55),
      open: opened(t, 1.05, 4.05),
      openSize: { width: 520, height: 200 },
      keys: t > 5.3 && t < 5.9 ? "⌘V" : null,
      page: (
        <div className="grid grid-cols-[150px_1fr] gap-2.5 p-4 pt-[44px]">
          <div className="flex h-[130px] flex-col justify-between rounded-[16px] bg-gradient-to-b from-[#6b8ac4] to-[#c3cbe0] p-3">
            <span className="text-[24px] font-semibold leading-none">18°</span>
            <span className="text-[12px] font-semibold">Monday</span>
          </div>
          <div className="relative h-[130px] overflow-hidden rounded-[16px] bg-white/[0.14] px-3 pt-2.5">
            <div className="flex items-center gap-1 text-[11px] font-semibold text-white/75">
              {copied ? (
                <>
                  Copied <Check size={11} strokeWidth={3.2} />
                </>
              ) : (
                "Clipboard"
              )}
              <span className="ml-auto tabular">{Math.round(roll) + 1} of 4</span>
            </div>
            {clipRows.map((r, i) => {
              const d = i - roll
              const near = Math.max(0, 1 - Math.abs(d))
              return (
                <div key={r} className="absolute inset-x-3 flex h-[25px] items-center text-[13px] font-semibold" style={{ top: 30, transform: `translateY(${d * 25 + 3}px) scale(${0.93 + 0.07 * near})`, transformOrigin: "left center", opacity: d < 0 ? Math.max(0, 1 + 1.7 * d) : 0.34 + 0.66 * near }}>
                  {r}
                </div>
              )
            })}
          </div>
        </div>
      ),
      beside: null,
      window: (
        <div className="ui absolute left-[150px] top-[250px] w-[360px] overflow-hidden rounded-[14px] bg-[#fbfaf6] text-[#222] shadow-[0_30px_60px_-20px_rgb(0_0_0/0.55),0_0_0_0.5px_rgb(0_0_0/0.2)]">
          <div className="flex h-8 items-center gap-1.5 border-b border-black/5 px-3">
            {["#ff5f57", "#febc2e", "#28c840"].map((c) => (
              <span key={c} className="size-[9px] rounded-full" style={{ background: c }} />
            ))}
            <span className="ml-3 text-[11px] font-semibold text-black/50">Notes</span>
          </div>
          <div className="px-4 py-3 text-[14px] leading-relaxed">
            <div className="font-semibold">Saturday</div>
            <div>
              Meet at{" "}
              {pasted ? (
                <motion.span initial={{ opacity: 0, filter: "blur(4px)" }} animate={{ opacity: 1, filter: "blur(0px)" }} className="rounded bg-[#ffe58a]/70 px-0.5">
                  12 Harbour Street
                </motion.span>
              ) : (
                <span className="inline-block h-4 w-[2px] translate-y-0.5 animate-pulse bg-black/70" />
              )}
            </div>
          </div>
        </div>
      ),
    }
  },
}

const todoScene: Scenario = {
  id: "todo",
  label: "Keep a to-do",
  length: 9,
  captions: [
    [0, "Point at the camera, and say what you need to do."],
    [3.0, "A day or a time turns it into a reminder."],
    [4.3, "It goes into Plan."],
    [5.6, "When it's time, Nook opens with it."],
  ],
  frame(t) {
    const text = typed(t, 1.6, "call mum tomorrow 4pm")
    const reminding = t > 5.6
    return {
      cursor: path(t, [[0, { x: 640, y: 470 }], [1.0, notchAt], [4.4, notchAt], [5.3, { x: 700, y: 420 }]]),
      press: t > 7.25 && t < 7.45,
      open: reminding ? opened(t, 5.7, 7.6) : opened(t, 1.05, 4.2),
      openSize: reminding ? { width: 360, height: 110 } : { width: 460, height: text.length > 4 ? 186 : 92 },
      keys: t > 3.9 && t < 4.35 ? "Return" : null,
      page: reminding ? (
        <div className="flex items-center gap-3 p-4 pt-[44px]">
          <span className="grid size-9 shrink-0 place-items-center rounded-full bg-white/[0.12] text-[15px]">✓</span>
          <span className="flex min-w-0 flex-1 flex-col">
            <span className="text-[15px] font-semibold">Call mum</span>
            <span className="text-[12px] font-semibold text-white/65">Tomorrow, 4:00 pm</span>
          </span>
          <span className={cn("rounded-full px-3 py-1.5 text-[12px] font-semibold transition-colors", t > 7.25 ? "bg-white text-black" : "bg-white/[0.14]")}>Done</span>
        </div>
      ) : (
        <div className="flex flex-col gap-2 p-4 pt-[40px]">
          <TypeField text={text} caret={t < 4} />
          {text.length > 4 && (
            <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="flex flex-col gap-1">
              <Answer lit title={text.length > 14 ? "Call mum" : "Keep as a to-do"} detail={text.length > 14 ? "To-do with a reminder · tomorrow 4pm" : text} icon={<Check size={14} strokeWidth={2.8} />} />
              <Answer title="Search the web" detail={text} icon={<Search size={14} strokeWidth={2.6} />} />
            </motion.div>
          )}
        </div>
      ),
      beside: null,
      window:
        t > 4.6 && t < 5.6 ? (
          <motion.div initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} className="ui absolute left-1/2 top-[260px] -translate-x-1/2 rounded-full bg-black/55 px-4 py-2 text-[13px] font-semibold text-white backdrop-blur-xl">
            The next day, at 4:00 pm
          </motion.div>
        ) : null,
    }
  },
}

const scenes = [timerScene, clipScene, todoScene]

export function Tour() {
  const [which, setWhich] = useState(0)
  const [t, setT] = useState(0)
  const [playing, setPlaying] = useState(true)
  const reduce = useReducedMotion()
  const stage = useRef<HTMLDivElement>(null)
  const inView = useInView(stage, { amount: 0.4 })
  const [scale, setScale] = useState(1)
  const scene = scenes[which]

  useEffect(() => {
    const el = stage.current
    if (!el) return
    const ro = new ResizeObserver(() => setScale(el.offsetWidth / W))
    ro.observe(el)
    return () => ro.disconnect()
  }, [])
  useEffect(() => {
    if (reduce) setPlaying(false)
  }, [reduce])

  // Plays only while it can be seen; at the end, the next film starts after a breath.
  useEffect(() => {
    if (!playing || !inView) return
    let raf = 0
    let last = performance.now()
    const loop = (now: number) => {
      // A frame's timestamp can be earlier than the moment the loop started: never step backwards.
      const dt = clamp((now - last) / 1000, 0, 0.05)
      last = now
      setT((v) => v + dt)
      raf = requestAnimationFrame(loop)
    }
    raf = requestAnimationFrame(loop)
    return () => cancelAnimationFrame(raf)
  }, [playing, inView])
  useEffect(() => {
    if (t < scene.length + 1) return
    setWhich((w) => (w + 1) % scenes.length)
    setT(0)
  }, [t, scene.length])

  const time = clamp(t, 0, scene.length)
  const f = scene.frame(time)
  const caption = ([...scene.captions].reverse().find(([at]) => time >= at) ?? scene.captions[0])[1]
  const hood = hoodAt(f.open, REST, f.openSize, "pour")
  const d = hoodPath(hood, MID, 0)
  const inside = contentOpacity(f.open, 0)

  const scrub = useRef<HTMLDivElement>(null)
  const seekTo = (x: number) => {
    const r = scrub.current!.getBoundingClientRect()
    setT(clamp((x - r.left) / r.width) * scene.length)
  }

  return (
    <section id="tour" className="relative px-6 py-[14vh] text-white">
      <Reveal className="mx-auto max-w-[1180px]" amount={0.15}>
        <div className="flex flex-wrap items-end justify-between gap-6">
          <h2 className="display max-w-[640px] text-[clamp(40px,5.6vw,84px)]">Watch it work.</h2>
          <Tabs
            value={scene.id}
            onValueChange={(v) => {
              setWhich(scenes.findIndex((s) => s.id === v))
              setT(0)
              setPlaying(true)
            }}
          >
            <TabsList className="max-sm:[&_button]:px-2.5 max-sm:[&_button]:text-[13px]">
              {scenes.map((s) => (
                <TabsTrigger key={s.id} value={s.id}>
                  {s.label}
                </TabsTrigger>
              ))}
            </TabsList>
          </Tabs>
        </div>

        <div className="mx-auto mt-10 rounded-[30px] bg-[#0c0d10] p-[10px] shadow-[0_50px_90px_-40px_rgb(15_25_50/0.65)]" style={{ maxWidth: "min(100%, calc((100svh - 300px) * 1.6 + 20px))" }}>
          <div ref={stage} className="relative overflow-hidden rounded-[21px]" style={{ aspectRatio: `${W} / ${H}`, background: wallpaper }}>
            <div className="absolute left-0 top-0 origin-top-left" style={{ width: W, height: H, transform: `scale(${scale})` }}>
              <div className="ui flex h-[30px] items-center justify-between bg-black/10 px-4 text-[12px] font-semibold text-white/90 backdrop-blur">
                <span className="flex gap-4">
                  <span>Notes</span>
                  <span className="font-medium">File</span>
                  <span className="font-medium">Edit</span>
                </span>
                <span>{new Date().toLocaleDateString([], { weekday: "short" })} 4:00 pm</span>
              </div>
              {f.window}
              {/* Nook. */}
              <svg className="absolute inset-0" width={W} height={H} aria-hidden>
                <defs>
                  <linearGradient id="tour-shade" x1="0" y1="0" x2="0" y2="1">
                    <stop offset="0" stopColor="#000" />
                    <stop offset="0.5" stopColor="#0b0d12" stopOpacity="0.96" />
                    <stop offset="1" stopColor="#141821" stopOpacity="0.9" />
                  </linearGradient>
                </defs>
                <path d={d} fill="url(#tour-shade)" />
              </svg>
              <div className="ui absolute left-1/2 top-0 -translate-x-1/2 overflow-hidden text-white" style={{ width: f.openSize.width, height: f.openSize.height, opacity: inside, clipPath: `path("${hoodPath(hood, f.openSize.width / 2, 0)}")` }}>
                {f.page}
              </div>
              <div className="ui absolute left-1/2 top-0 flex -translate-x-1/2 items-center text-white" style={{ width: REST.width, height: REST.height, opacity: 1 - Math.min(1, f.open * 3) }}>
                {f.beside}
              </div>
              {/* You. */}
              <div className="pointer-events-none absolute left-0 top-0" style={{ transform: `translate(${f.cursor.x}px, ${f.cursor.y}px)` }}>
                <svg width="22" height="26" viewBox="0 0 22 26" className={cn("drop-shadow-[0_2px_3px_rgb(0_0_0/0.35)] transition-transform duration-100", f.press && "scale-[0.86]")} aria-hidden>
                  <path d="M2 1.5v20.2l5.3-5.1 3.4 7.6 3.4-1.5-3.3-7.4h7.3z" fill="#000" stroke="#fff" strokeWidth="1.6" strokeLinejoin="round" />
                </svg>
                <span className="ui absolute left-5 top-6 whitespace-nowrap rounded-full bg-[#1d6bf3] px-2 py-0.5 text-[11px] font-semibold text-white shadow">You</span>
              </div>
              <AnimatePresence>
                {f.keys && (
                  <motion.span key={f.keys} initial={{ opacity: 0, y: 8, scale: 0.9 }} animate={{ opacity: 1, y: 0, scale: 1 }} exit={{ opacity: 0, scale: 0.9 }} className="ui absolute bottom-8 left-1/2 -translate-x-1/2 rounded-[12px] bg-white/85 px-4 py-2 text-[16px] font-semibold text-black shadow-lg backdrop-blur">
                    {f.keys}
                  </motion.span>
                )}
              </AnimatePresence>
              {/* What's happening, as a subtitle in the middle of the screen. */}
              <div className="absolute inset-x-0 top-[430px] flex justify-center px-10 max-md:hidden">
                <AnimatePresence mode="wait" initial={false}>
                  <motion.p
                    key={caption}
                    initial={{ opacity: 0, filter: "blur(8px)", y: 6 }}
                    animate={{ opacity: 1, filter: "blur(0px)", y: 0 }}
                    exit={{ opacity: 0, filter: "blur(8px)", transition: { duration: 0.14 } }}
                    transition={{ type: "spring", visualDuration: 0.45, bounce: 0.08 }}
                    className="ui max-w-[640px] rounded-[18px] bg-black/45 px-5 py-3 text-center text-[22px] font-semibold leading-snug text-white shadow-[0_10px_30px_-12px_rgb(0_0_0/0.5)] backdrop-blur-xl"
                  >
                    {caption}
                  </motion.p>
                </AnimatePresence>
              </div>
            </div>
          </div>
        </div>

        {/* On a phone the screen is too small to read its subtitle: say it here too. */}
        <p className="lede mt-5 text-center text-white md:hidden">{caption}</p>
        <div className="mt-5 flex justify-center">
          <div className="ui flex items-center gap-3">
            <button
              type="button"
              aria-label={playing ? "Pause" : t >= scene.length ? "Play again" : "Play"}
              onClick={() => {
                if (t >= scene.length) setT(0)
                setPlaying((p) => !p || t >= scene.length)
              }}
              className="grid size-11 place-items-center rounded-full bg-white text-black transition-transform active:scale-90"
            >
              {playing && t < scene.length ? <Pause size={16} fill="currentColor" strokeWidth={0} /> : t >= scene.length ? <RotateCcw size={16} strokeWidth={2.6} /> : <Play size={16} fill="currentColor" strokeWidth={0} className="ml-0.5" />}
            </button>
            <div
              ref={scrub}
              role="slider"
              tabIndex={0}
              aria-label="Position in the film"
              aria-valuemin={0}
              aria-valuemax={Math.round(scene.length)}
              aria-valuenow={Math.round(time)}
              onPointerDown={(e) => {
                e.currentTarget.setPointerCapture(e.pointerId)
                setPlaying(false)
                seekTo(e.clientX)
              }}
              onPointerMove={(e) => e.buttons && seekTo(e.clientX)}
              onKeyDown={(e) => {
                if (e.key !== "ArrowLeft" && e.key !== "ArrowRight") return
                e.preventDefault()
                e.stopPropagation()
                setPlaying(false)
                setT((v) => clamp(v + (e.key === "ArrowRight" ? 0.5 : -0.5), 0, scene.length))
              }}
              className="group relative h-6 w-[260px] cursor-pointer touch-none outline-none max-md:flex-1"
            >
              <span className="absolute inset-x-0 top-1/2 h-1.5 -translate-y-1/2 overflow-hidden rounded-full bg-white/25 group-focus-visible:ring-2 group-focus-visible:ring-white/60">
                <span className="absolute inset-y-0 left-0 rounded-full bg-white" style={{ width: `${(time / scene.length) * 100}%` }} />
              </span>
              {scene.captions.map(([at]) => (
                <span key={at} className="absolute top-1/2 size-1 -translate-y-1/2 rounded-full bg-black/40" style={{ left: `${(at / scene.length) * 100}%` }} />
              ))}
            </div>
          </div>
        </div>
      </Reveal>
    </section>
  )
}
