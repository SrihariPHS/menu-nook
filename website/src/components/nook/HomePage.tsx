import { useContext, useEffect, useRef, useState } from "react"
import { AnimatePresence, animate, motion, useMotionValue, useMotionValueEvent, useReducedMotion } from "motion/react"
import { Check, Pause, Play, Plus, SkipBack, SkipForward, X } from "lucide-react"
import { skip, togglePlay } from "@/nook/audio"
import { DigitSwap } from "@/components/motion/digit-swap"
import { books, tracks } from "@/nook/books"
import { dialRubber } from "@/nook/hood"
import { copyText, left, mmss, nook, startTimer, stopTimer, toggleTimer, useNook, useSecond, type Clip } from "@/nook/store"
import { useWeather } from "@/nook/weather"
import { Sky, daypart, greeting } from "@/components/site/Sky"
import { Dial } from "./Dial"
import { useReader } from "./Reader"
import { AppIcon, HoodButton, LevelLines, PageNav, PlanCheck, Press, TitleRow, Well, blurSwap, glyphs, usePageBox } from "./kit"
import { cn } from "@/lib/utils"

/** Ticks once a minute, on the minute: the date and the greeting never need more. */
export function useMinute() {
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    let id = 0
    const next = () => {
      const d = new Date()
      id = window.setTimeout(() => {
        setNow(new Date())
        next()
      }, 60_000 - (d.getSeconds() * 1000 + d.getMilliseconds()) + 20)
    }
    next()
    return () => clearTimeout(id)
  }, [])
  return now
}

export function HeaderButtons() {
  const pinned = useNook((s) => s.pinned)
  return (
    <>
      <Press aria-label="Settings for this page" onClick={() => document.getElementById("install")?.scrollIntoView({ behavior: "smooth" })} className="grid size-8 place-items-center rounded-full hover:bg-white/10">
        <glyphs.gear size={16} strokeWidth={2.4} />
      </Press>
      <Press aria-label={pinned ? "Unpin" : "Keep it open"} aria-pressed={pinned} onClick={() => nook.set({ pinned: !pinned })} className={cn("grid size-8 place-items-center rounded-full hover:bg-white/10", pinned && "bg-white/15")}>
        <glyphs.pin size={15} strokeWidth={2.4} className={cn("transition-transform duration-300", pinned && "rotate-45")} fill={pinned ? "currentColor" : "none"} />
      </Press>
    </>
  )
}

export function HomePage() {
  const { compact, width } = usePageBox()
  const now = useMinute()
  const tile = compact ? 150 : 182
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title={greeting(now)}>
        <HeaderButtons />
      </TitleRow>
      {compact ? (
        <div className="mt-1 grid grid-cols-2 gap-2.5">
          <TimerTile className="col-span-2" height={tile} />
          <WeatherTile now={now} />
          <ReadingTile />
          <MusicTile />
          {/* Stacked beside Music, as on a wide Home, so the notch stays clear of the headline below it. */}
          <div className="grid h-[182px] min-h-0 grid-rows-[minmax(0,1fr)_minmax(0,1fr)] gap-2.5">
            <TodoTile />
            <ClipTile />
          </div>
        </div>
      ) : (
        <div className="mt-1 grid gap-2.5" style={{ gridTemplateColumns: `${tile}px 270fr 150fr 150fr 213fr`, gridTemplateRows: `${tile}px` }}>
          <WeatherTile now={now} />
          <TimerTile height={tile} />
          <ReadingTile />
          <MusicTile />
          <div className="grid min-h-0 grid-rows-[minmax(0,1fr)_minmax(0,1fr)] gap-2.5">
            <TodoTile />
            <ClipTile />
          </div>
        </div>
      )}
    </div>
  )
}

/** The weather tile: a moving sky behind the temperature and the date, as Home's own does. */
function WeatherTile({ now }: { now: Date }) {
  const w = useWeather()
  const part = w ? (w.day ? (daypart(now) === "night" ? "dusk" : daypart(now)) : "night") : daypart(now)
  return (
    <div className="relative flex min-h-[150px] flex-col justify-between overflow-hidden rounded-[20px] p-3.5" title={w ? `${w.city}, from Open-Meteo` : undefined}>
      <Sky part={part} className="absolute inset-0 scale-[1.15]" drift={1.7} />
      <div aria-hidden className="absolute inset-0 bg-gradient-to-b from-black/5 via-transparent to-black/25" />
      <div className="relative">
        <AnimatePresence mode="popLayout" initial={false}>
          {w ? (
            <motion.div key="w" initial={{ opacity: 0, filter: "blur(6px)" }} animate={{ opacity: 1, filter: "blur(0px)" }}>
              <div className="tabular text-[34px] font-semibold leading-none tracking-[-0.03em]">{w.temp}°</div>
              <div className="mt-1 text-[13px] font-semibold">{w.condition}</div>
            </motion.div>
          ) : (
            <motion.div key="t" exit={{ opacity: 0 }}>
              <div className="tabular text-[26px] font-semibold leading-none tracking-[-0.02em]">{now.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }).toLowerCase()}</div>
            </motion.div>
          )}
        </AnimatePresence>
      </div>
      <div className="relative">
        <div className="tabular text-[40px] font-semibold leading-[0.95] tracking-[-0.04em]">{now.getDate()}</div>
        <div className="mt-1 text-[14px] font-semibold leading-tight">{now.toLocaleDateString([], { weekday: "long" })}</div>
        <div className="text-[13px] font-semibold leading-tight text-white/85">{now.toLocaleDateString([], { month: "long" })}</div>
      </div>
    </div>
  )
}

/** The minutes roll over one at a time, the way you're turning. Turned quickly they just count, or half-finished rolls pile up. */
function Minutes({ value, className }: { value: number; className?: string }) {
  const pace = useRef({ value, at: 0, fast: false, up: true })
  if (pace.current.value !== value) {
    const now = performance.now()
    pace.current = { value, at: now, fast: now - pace.current.at < 130, up: value > pace.current.value }
  }
  const { fast, up } = pace.current
  return <DigitSwap value={value} direction={up ? "up" : "down"} duration={fast ? 0 : 0.26} stagger={fast ? 0 : 0.006} className={className} />
}

function TimerTile({ className, height }: { className?: string; height: number }) {
  const timers = useNook((s) => s.timers)
  const minutes = useNook((s) => s.minutes)
  const [another, setAnother] = useState(false)
  const setting = !timers.length || another
  useEffect(() => {
    if (!timers.length) setAnother(false)
  }, [timers.length])
  return (
    <Well className={cn("flex flex-col", className)} lit={!setting}>
      <AnimatePresence mode="popLayout" initial={false}>
        {setting ? (
          <motion.div key="set" {...blurSwap} className="flex h-full flex-col justify-between">
            <div className="flex items-start justify-between px-4 pt-3.5">
              <div className="flex items-baseline gap-1">
                <Minutes value={minutes} className="tabular text-[44px] font-semibold leading-none tracking-[-0.045em]" />
                <span className="text-[16px] font-semibold">min</span>
              </div>
              <Press
                aria-label={`Start a ${minutes} minute timer`}
                scale={0.86}
                onClick={() => {
                  startTimer(minutes * 60, "Timer")
                  setAnother(false)
                }}
                className="grid size-[42px] place-items-center rounded-full bg-white/[0.92] text-black hover:bg-white"
              >
                <Play size={17} fill="currentColor" strokeWidth={0} className="ml-0.5" />
              </Press>
            </div>
            <Dial minutes={minutes} onChange={(m) => nook.set({ minutes: m })} className="mb-1" labels={height > 160} />
          </motion.div>
        ) : (
          <motion.div key="run" {...blurSwap} className="flex h-full flex-col p-2.5">
            <div className="flex items-center justify-between px-1.5 pb-2 pt-0.5">
              <span className="text-[12px] font-semibold text-white/[0.78]">{timers.length === 1 ? "1 timer" : `${timers.length} timers`}</span>
              <HoodButton title="New timer" label icon={<Plus size={13} strokeWidth={2.8} />} onClick={() => setAnother(true)} />
            </div>
            <div className="flex flex-col gap-1.5 overflow-hidden">
              <AnimatePresence initial={false}>
                {timers.slice(0, 3).map((t) => (
                  <motion.div key={t.id} layout initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 38 }} exit={{ opacity: 0, height: 0 }} transition={{ type: "spring", visualDuration: 0.3, bounce: 0.1 }}>
                    <TimerLine id={t.id} />
                  </motion.div>
                ))}
              </AnimatePresence>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </Well>
  )
}

function TimerLine({ id }: { id: string }) {
  useSecond()
  const t = useNook((s) => s.timers.find((x) => x.id === id))
  if (!t) return null
  const paused = t.pausedLeft != null
  return (
    <div className="flex h-[38px] items-center gap-2 rounded-[13px] bg-white/[0.07] pl-3 pr-1">
      <span className="tabular text-[21px] font-semibold tracking-[-0.02em]">{mmss(left(t))}</span>
      <span className="min-w-0 flex-1 truncate text-[12.5px] font-semibold text-white/[0.78]">{t.name}</span>
      <HoodButton title={paused ? "Resume" : "Pause"} icon={paused ? <Play size={12} fill="currentColor" strokeWidth={0} /> : <Pause size={12} fill="currentColor" strokeWidth={0} />} onClick={() => toggleTimer(t.id)} />
      <HoodButton title="Stop" icon={<X size={13} strokeWidth={2.8} />} onClick={() => stopTimer(t.id)} />
    </div>
  )
}

function ReadingTile() {
  const id = useNook((s) => s.book)
  const page = useNook((s) => s.bookPage[id] ?? 1)
  const b = books.find((x) => x.id === id)!
  const pct = page / b.pages
  const reader = useReader()
  return (
    <Press scale={0.97} onClick={(e) => (reader ? reader.open(b.id, e.currentTarget) : nook.set({ page: "book" }))} className="flex h-full min-h-[150px] flex-col justify-between rounded-[20px] bg-white/10 p-3.5 text-left transition-colors hover:bg-white/[0.17]" aria-label={`Reading ${b.title}, ${Math.round(pct * 100)} percent`}>
      <div>
        <div className="text-[12px] font-semibold text-white/[0.78]">Reading</div>
        <div className="mt-0.5 line-clamp-2 text-[15px] font-semibold leading-tight">{b.title}</div>
      </div>
      <div>
        <div className="tabular text-[32px] font-semibold leading-none tracking-[-0.035em]">{Math.round(pct * 100)}%</div>
        <LevelLines value={pct} count={15} tall={26} className="mt-2.5" />
      </div>
    </Press>
  )
}

/**
 * Music on Home, as the app's MusicTile draws it when it's tall: the art, the track and who it's by,
 * then previous, play and next. Pressing the tile opens the Music page; its buttons play right here.
 */
function MusicTile() {
  const playing = useNook((s) => s.playing)
  const t = tracks[useNook((s) => s.track)]
  const nav = useContext(PageNav)
  const open = () => (nav ? nav("music") : nook.set({ page: "music" }))
  const stop = (f: () => void) => (e: React.MouseEvent) => {
    e.stopPropagation()
    f()
  }
  return (
    <div
      role="link"
      tabIndex={0}
      aria-label={`Open Music: ${t.title} by ${t.artist}`}
      onClick={open}
      onKeyDown={(e) => e.key === "Enter" && e.target === e.currentTarget && open()}
      className="flex h-full min-h-[150px] min-w-0 cursor-pointer flex-col rounded-[20px] bg-white/10 p-3.5 transition-colors hover:bg-white/[0.17]"
    >
      <motion.span
        className="block size-[30px] shrink-0 rounded-[8px] shadow-[inset_0_0_0_0.5px_rgb(255_255_255/0.2)]"
        animate={{ scale: playing ? 1 : 0.94 }}
        transition={{ type: "spring", visualDuration: 0.42, bounce: 0.34 }}
        style={{ background: `linear-gradient(140deg, ${t.art[0]}, ${t.art[1]})` }}
      />
      <AnimatePresence mode="popLayout" initial={false}>
        <motion.div key={t.title} {...blurSwap} className="mt-2 min-w-0">
          <div className="line-clamp-2 text-[13px] font-semibold leading-tight">{t.title}</div>
          <div className="mt-0.5 truncate text-[11px] font-medium text-white/[0.78]">{playing ? t.artist : "Paused"}</div>
        </motion.div>
      </AnimatePresence>
      <div className="mt-auto flex items-center gap-1.5">
        <HoodButton title="Previous" size={28} icon={<SkipBack size={12} fill="currentColor" strokeWidth={0} />} onClick={stop(() => skip(-1))} />
        <HoodButton title={playing ? "Pause" : "Play"} filled size={32} icon={playing ? <Pause size={13} fill="currentColor" strokeWidth={0} /> : <Play size={13} fill="currentColor" strokeWidth={0} className="translate-x-px" />} onClick={stop(togglePlay)} />
        <HoodButton title="Next" size={28} icon={<SkipForward size={12} fill="currentColor" strokeWidth={0} />} onClick={stop(() => skip(1))} />
      </div>
    </div>
  )
}

function TodoTile({ className }: { className?: string }) {
  const todos = useNook((s) => s.todos)
  const open = todos.filter((t) => !t.done)
  const next = open[0]
  return (
    <Well className={cn("flex flex-col px-3.5 py-3", className)}>
      <div className="flex items-center justify-between text-[12px] font-semibold text-white/[0.78]">
        <span>Next to-do</span>
        <span className="tabular">{open.length}</span>
      </div>
      <AnimatePresence mode="popLayout" initial={false}>
        {next ? (
          <motion.div key={next.id} {...blurSwap} className="-ml-1 mt-1 flex items-start gap-1.5">
            <NextCheck id={next.id} title={next.title} />
            <span className="flex min-w-0 flex-col pt-[5px]">
              <span className="truncate text-[14px] font-semibold leading-tight">{next.title}</span>
              {next.when && <span className="mt-0.5 truncate text-[12px] font-semibold text-white/[0.78]">{next.when}</span>}
            </span>
          </motion.div>
        ) : (
          <motion.div key="none" {...blurSwap} className="mt-1 text-[13px] font-semibold text-white/[0.78]">
            Nothing left. Type one in.
          </motion.div>
        )}
      </AnimatePresence>
    </Well>
  )
}

function NextCheck({ id, title }: { id: string; title: string }) {
  const [done, setDone] = useState(false)
  return <PlanCheck done={done} label={`Mark “${title}” done`} onDone={() => { setDone(true); window.setTimeout(() => nook.set((s) => ({ todos: s.todos.map((t) => (t.id === id ? { ...t, done: true } : t)) })), 620) }} />
}

export const clipIcon = (c: Clip) => (c.from === "Messages" ? "messages" : c.from === "Maps" ? "maps" : c.from === "Mail" ? "mail" : c.from === "Figma" ? "figma" : c.from === "Notes" ? "notes" : "safari")

/**
 * ClipZone: what you copied, newest first, on a small wheel. Two fingers roll through it and a click
 * copies the one you stopped on.
 */
export function ClipTile() {
  const clips = useNook((s) => s.clips)
  const row = 25
  const pos = useMotionValue(0)
  const [p, setP] = useState(0)
  const [target, setTarget] = useState(0)
  const [copied, setCopied] = useState(false)
  const [over, setOver] = useState(false)
  const reduce = useReducedMotion()
  useMotionValueEvent(pos, "change", setP)
  const box = useRef<HTMLDivElement>(null)
  const rest = useRef(0)
  const count = useRef(clips.length)
  count.current = clips.length
  const roll = (i: number) => {
    const t = Math.min(Math.max(i, 0), count.current - 1)
    setTarget(t)
    animate(pos, t, reduce ? { duration: 0 } : { type: "spring", visualDuration: 0.34, bounce: 0.12 })
  }
  // Something new was copied: back to the top, where it is.
  const first = clips[0]?.id
  useEffect(() => {
    animate(pos, 0, { type: "spring", visualDuration: 0.46, bounce: 0.06 })
    setTarget(0)
  }, [first, pos])
  useEffect(() => {
    const el = box.current
    if (!el) return
    const on = (e: WheelEvent) => {
      if (Math.abs(e.deltaY) < Math.abs(e.deltaX)) return
      e.preventDefault()
      const v = dialRubber(pos.get() + e.deltaY / (row * 1.5), count.current)
      animate(pos, v, { type: "spring", visualDuration: 0.14, bounce: 0 })
      setTarget(Math.min(Math.max(Math.round(v), 0), count.current - 1))
      window.clearTimeout(rest.current)
      rest.current = window.setTimeout(() => {
        const t = Math.min(Math.max(Math.round(pos.get()), 0), count.current - 1)
        setTarget(t)
        animate(pos, t, { type: "spring", visualDuration: 0.34, bounce: 0.12 })
      }, 120)
    }
    el.addEventListener("wheel", on, { passive: false })
    return () => el.removeEventListener("wheel", on)
  }, [pos])
  const copy = () => {
    const c = clips[target]
    if (!c) return
    void copyText(c.text, c.from)
    setCopied(true)
    window.setTimeout(() => setCopied(false), 1400)
  }
  const centre = Math.round(p)
  return (
    <div
      ref={box}
      data-lenis-prevent
      onPointerEnter={() => setOver(true)}
      onPointerLeave={() => setOver(false)}
      className={cn("relative flex min-h-[86px] flex-col overflow-hidden rounded-[18px] transition-colors duration-[260ms]", over ? "bg-white/[0.17]" : "bg-white/10")}
      title="Scroll to look through what you copied. Click to copy it again."
    >
      <div className="flex items-center gap-1.5 px-3 pt-2.5 text-[11px] font-semibold text-white/[0.78]">
        <AnimatePresence mode="popLayout" initial={false}>
          <motion.span key={copied ? "c" : "n"} {...blurSwap} className="flex items-center gap-1">
            {copied ? "Copied" : "Clipboard"}
            {copied && <Check size={11} strokeWidth={3.2} />}
          </motion.span>
        </AnimatePresence>
        <span className="flex-1" />
        <AnimatePresence>
          {clips.length > 1 && (over || target > 0) && !copied && (
            <motion.span initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} className="tabular">
              {target + 1} of {clips.length}
            </motion.span>
          )}
        </AnimatePresence>
      </div>
      <button
        type="button"
        onClick={copy}
        onKeyDown={(e) => {
          if (e.key !== "ArrowDown" && e.key !== "ArrowUp") return
          e.preventDefault()
          e.stopPropagation()
          roll(target + (e.key === "ArrowDown" ? 1 : -1))
        }}
        aria-label={`Copy ${clips[target]?.text ?? ""}`}
        className="relative flex-1 text-left outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-white/40"
      >
        {clips.map((c, i) => {
          if (i < centre - 1 || i > centre + 9) return null
          const d = i - p
          const near = Math.max(0, 1 - Math.abs(d))
          return (
            <div
              key={c.id}
              className="absolute inset-x-0 top-0 flex items-center gap-2 px-3"
              style={{ height: row, transform: `translateY(${d * row + 3}px) scale(${reduce ? 1 : 0.93 + 0.07 * near})`, transformOrigin: "left center", opacity: d < 0 ? Math.max(0, 1 + d * 1.7) : 0.34 + 0.66 * near }}
            >
              {c.kind === "colour" ? <span className="size-4 shrink-0 rounded-full shadow-[inset_0_0_0_1px_rgb(255_255_255/0.3)]" style={{ background: c.text }} /> : <AppIcon name={clipIcon(c)} size={16} />}
              <span className="truncate text-[13px] font-semibold">{c.text}</span>
            </div>
          )
        })}
      </button>
    </div>
  )
}
