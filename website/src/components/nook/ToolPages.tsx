import { useEffect, useRef, useState, type KeyboardEvent, type ReactNode } from "react"
import { AnimatePresence, motion, useAnimate, useReducedMotion } from "motion/react"
import {
  AlignLeft, ArrowUpRight, History, Check, ChevronDown, ClipboardPaste, Copy, Link2, MapPin, Palette, Pause, PencilLine, Pin, Pipette,
  Play, Plus, RotateCcw, ScanText, Search, SkipBack, SkipForward, Trash2, Volume1, Volume2, VolumeX, X,
} from "lucide-react"
import { books, tracks } from "@/nook/books"
import { addMinute, addTodo, copyText, left, mmss, nook, say, startTimer, stopTimer, toggleTimer, uid, useNook, useSecond, type Clip } from "@/nook/store"
import { find, humanize } from "@/nook/find"
import { seek, setVolume, skip, togglePlay, usePlayhead } from "@/nook/audio"
import { Dial } from "./Dial"
import { useReader } from "./Reader"
import { clipIcon } from "./HomePage"
import { AppIcon, Field, HoodButton, LensPicker, LevelLines, LineSlider, MusicIcon, PlanCheck, Press, TitleRow, Well, blurSwap, usePageBox } from "./kit"
import { cn } from "@/lib/utils"

export { Ring } from "./kit"

const page = { type: "spring", visualDuration: 0.46, bounce: 0.06 } as const
const rowIn = { initial: { opacity: 0, height: 0 }, animate: { opacity: 1, height: "auto" }, exit: { opacity: 0, height: 0 }, transition: { type: "spring", visualDuration: 0.3, bounce: 0.08 } } as const

/** Text that changes through a blur, never a cut. */
function Swap({ k, children, className }: { k: string; children: ReactNode; className?: string }) {
  return (
    <AnimatePresence mode="popLayout" initial={false}>
      <motion.span key={k} {...blurSwap} className={cn("inline-flex items-center", className)}>
        {children}
      </motion.span>
    </AnimatePresence>
  )
}

/** "Deleted · Undo", where the thing was, for a few seconds (notch.removed). */
function useRemoved() {
  const [gone, setGone] = useState<{ label: string; undo: () => void; id: number } | null>(null)
  const timer = useRef(0)
  const removed = (label: string, undo: () => void) => {
    window.clearTimeout(timer.current)
    const id = Date.now()
    setGone({ label, undo, id })
    timer.current = window.setTimeout(() => setGone((g) => (g?.id === id ? null : g)), 5000)
  }
  const bar = (
    <AnimatePresence>
      {gone && (
        <motion.div {...blurSwap} className="flex items-center gap-2 rounded-full bg-white/[0.14] py-1 pl-3 pr-1 text-[12px] font-semibold">
          {gone.label}
          <Press
            onClick={() => {
              gone.undo()
              setGone(null)
            }}
            className="h-6 rounded-full bg-white/[0.92] px-2.5 text-black"
          >
            Undo
          </Press>
        </motion.div>
      )}
    </AnimatePresence>
  )
  return [removed, bar] as const
}

/* ───────────── Timer ───────────── */

type Mode = "once" | "every" | "daily" | "study"
const modes: Record<Mode, { placeholder: string; hint: string }> = {
  once: { placeholder: "25m, 1h30, 3:30pm", hint: "Type a time, and a name if you like: “45m stretch”." },
  every: { placeholder: "45m stretch", hint: "It starts again each time it ends, until you stop it." },
  daily: { placeholder: "9:00 standup", hint: "It goes off at this time every day." },
  study: { placeholder: "chemistry 25/5x4", hint: "Focus and breaks in rounds: 25 on, 5 off, four times." },
}

export function TimerPage() {
  const { width, compact } = usePageBox()
  const minutes = useNook((s) => s.minutes)
  const timers = useNook((s) => s.timers)
  const recent = useNook((s) => s.recent)
  const [mode, setMode] = useState<Mode>("once")
  const [text, setText] = useState("")
  const [wrong, setWrong] = useState(false)
  const [field, shake] = useAnimate()
  const reduce = useReducedMotion()

  const begin = (seconds: number, name: string) => {
    startTimer(seconds, name, mode === "every")
    setText("")
    setWrong(false)
  }
  const submit = () => {
    const v = text.trim()
    if (!v) return begin(minutes * 60, mode === "every" ? `Every ${humanize(minutes * 60)}` : "Timer")
    if (mode === "study") {
      const m = v.match(/^(.*?)\s*(\d+)\/(\d+)(?:x(\d+))?$/i)
      if (m) {
        const subject = m[1].trim() || "Study"
        return begin(+m[2] * 60, `${subject[0].toUpperCase()}${subject.slice(1)}, round 1 of ${m[4] ?? 4}`)
      }
    }
    const t = find(v).find((a) => a.kind === "timer")
    if (t && t.kind === "timer") return begin(t.seconds, t.name)
    setWrong(true)
    if (!reduce) void shake(field.current, { x: [0, -7, 6, -3, 0] }, { duration: 0.34 })
  }

  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Timer" />
      <div className={cn("grid gap-2.5", compact ? "grid-cols-1" : "grid-cols-[300px_1fr]")}>
        <Well className="flex h-[176px] flex-col justify-between" lit>
          <div className="flex items-start justify-between px-4 pt-4">
            <div className="flex items-baseline gap-1.5">
              <Swap k={String(minutes)} className="tabular text-[46px] font-semibold leading-none tracking-[-0.045em]">
                {minutes}
              </Swap>
              <span className="text-[15px] font-semibold">min</span>
            </div>
            <Press aria-label={`Start ${humanize(minutes * 60)}`} scale={0.86} onClick={() => begin(minutes * 60, mode === "every" ? `Every ${humanize(minutes * 60)}` : "Timer")} className="grid size-[42px] place-items-center rounded-full bg-white/[0.92] text-black hover:bg-white">
              <Play size={16} fill="currentColor" strokeWidth={0} className="ml-0.5" />
            </Press>
          </div>
          <Dial minutes={minutes} onChange={(m) => nook.set({ minutes: m })} className="mb-1.5" />
        </Well>
        <div className="flex min-w-0 flex-col">
          <LensPicker
            label="How it repeats"
            value={mode}
            onChange={(m) => {
              setMode(m)
              setWrong(false)
            }}
            options={[
              { value: "once", label: "Once" },
              { value: "every", label: "Every" },
              { value: "daily", label: "Daily" },
              { value: "study", label: "Study" },
            ]}
          />
          <div ref={field} className="mt-2.5">
            <Field
              icon={<History size={15} strokeWidth={2.4} className="-scale-x-100" />}
              value={text}
              onChange={(e) => {
                setText(e.target.value)
                setWrong(false)
              }}
              onKeyDown={(e) => e.key === "Enter" && submit()}
              placeholder={modes[mode].placeholder}
              aria-label="Type a time"
            />
          </div>
          <p className="mt-3 min-h-[34px] px-1 text-[13px] font-semibold leading-snug text-white/[0.72]">
            <Swap k={wrong ? "wrong" : mode}>{wrong ? "That isn’t a time. Try “25m” or “3:30pm”." : modes[mode].hint}</Swap>
          </p>
          <div className="mt-auto flex flex-wrap gap-2 pt-2">
            <AnimatePresence initial={false} mode="popLayout">
              {recent.map((r) => (
                <motion.div key={r} layout initial={{ opacity: 0, scale: 0.8 }} animate={{ opacity: 1, scale: 1 }} exit={{ opacity: 0, scale: 0.8 }} transition={page}>
                  <Press onClick={() => begin(r, "Timer")} className="flex h-[30px] items-center gap-1.5 rounded-full bg-white/10 px-3 text-[13px] font-semibold transition-colors hover:bg-white/[0.17]" aria-label={`Start ${humanize(r)} again`}>
                    <RotateCcw size={13} strokeWidth={2.6} />
                    {short(r)}
                  </Press>
                </motion.div>
              ))}
            </AnimatePresence>
          </div>
        </div>
      </div>
      <AnimatePresence initial={false}>
        {timers.map((t) => (
          <motion.div key={t.id} {...rowIn} className="overflow-hidden">
            <TimerRow id={t.id} compact={compact} />
          </motion.div>
        ))}
      </AnimatePresence>
    </div>
  )
}

const short = (s: number) => (s % 3600 === 0 ? `${s / 3600}h` : s >= 3600 ? `${Math.floor(s / 3600)}h${Math.round((s % 3600) / 60)}` : s % 60 === 0 ? `${s / 60}m` : `${s}s`)

function TimerRow({ id, compact }: { id: string; compact: boolean }) {
  useSecond()
  const t = useNook((s) => s.timers.find((x) => x.id === id))
  if (!t) return null
  const secs = left(t)
  const paused = t.pausedLeft != null
  const ends = new Date(Date.now() + secs * 1000).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }).replace(" ", "\u202f").toLowerCase()
  return (
    <Well className="mt-2.5 flex h-[60px] items-center gap-3 pl-4 pr-3">
      <span className={cn("tabular shrink-0 text-[32px] font-semibold leading-none tracking-[-0.03em] transition-opacity", compact ? "w-[96px] text-[26px]" : "w-[128px]", paused && "opacity-60")}>{mmss(secs)}</span>
      <span className="flex min-w-0 flex-1 flex-col">
        <span className="truncate text-[15px] font-semibold">{t.name}</span>
        <span className="truncate text-[13px] font-semibold text-white/[0.72]">
          <Swap k={paused ? "p" : t.every ? "e" : "r"}>{paused ? "Paused" : t.every ? `Every ${humanize(t.total)}` : `Ends ${ends}`}</Swap>
        </span>
      </span>
      {!compact && <LevelLines value={1 - secs / t.total} count={13} tall={22} className="!w-[106px] shrink-0" />}
      <div className="flex shrink-0 items-center gap-2">
        {!compact && <HoodButton title="One more minute" icon={<Plus size={14} strokeWidth={2.6} />} onClick={() => addMinute(t.id)} />}
        <HoodButton filled title={paused ? "Resume" : "Pause"} icon={paused ? <Play size={12} fill="currentColor" strokeWidth={0} className="ml-px" /> : <Pause size={12} fill="currentColor" strokeWidth={0} />} onClick={() => toggleTimer(t.id)} />
        <HoodButton title="Stop" icon={<X size={14} strokeWidth={2.6} />} onClick={() => stopTimer(t.id)} />
      </div>
    </Well>
  )
}

/* ───────────── Plan ───────────── */

export function PlanPage() {
  const { width, compact } = usePageBox()
  const todos = useNook((s) => s.todos)
  const notes = useNook((s) => s.notes)
  const [text, setText] = useState("")
  const [note, setNote] = useState("")
  const [ticked, setTicked] = useState<string[]>([])
  const [calendar, setCalendar] = useState(false)
  const [removed, undoBar] = useRemoved()
  const open = todos.filter((t) => !t.done)

  const add = () => {
    const v = text.trim()
    if (!v) return
    const a = find(v).find((x) => x.kind === "todo")
    if (a && a.kind === "todo") addTodo(a.text, a.when)
    else addTodo(v[0].toUpperCase() + v.slice(1))
    setText("")
  }
  const tick = (id: string, title: string) => {
    setTicked((t) => [...t, id])
    window.setTimeout(() => {
      nook.set((s) => ({ todos: s.todos.map((t) => (t.id === id ? { ...t, done: true } : t)) }))
      setTicked((t) => t.filter((x) => x !== id))
      removed(`Done: ${title}`, () => nook.set((s) => ({ todos: s.todos.map((t) => (t.id === id ? { ...t, done: false } : t)) })))
    }, 620)
  }

  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Plan">{undoBar}</TitleRow>
      <div className={cn("grid gap-4", compact ? "grid-cols-1" : "grid-cols-[1fr_268px]")}>
        <div className="min-w-0">
          <Field icon={<Plus size={15} strokeWidth={2.6} />} value={text} onChange={(e) => setText(e.target.value)} onKeyDown={(e) => e.key === "Enter" && add()} placeholder="Add a to-do, like “call mum 4pm”" aria-label="Add a to-do" />
          <div className="mt-1.5">
            <AnimatePresence initial={false}>
              {open.map((t) => {
                const done = ticked.includes(t.id)
                return (
                  <motion.div key={t.id} {...rowIn} className="overflow-hidden">
                    <div className="flex h-[38px] items-center gap-2 pl-1.5 pr-2.5">
                      <PlanCheck done={done} label={`Mark “${t.title}” done`} onDone={() => tick(t.id, t.title)} />
                      <span className="relative min-w-0 flex-1 truncate text-[15px] font-semibold">
                        <motion.span animate={{ opacity: done ? 0.5 : 1 }}>{t.title}</motion.span>
                      </span>
                      {t.when && <span className="shrink-0 text-[13px] font-semibold text-white/[0.66]">{t.when}</span>}
                    </div>
                  </motion.div>
                )
              })}
            </AnimatePresence>
            {!open.length && <p className="px-2 py-2.5 text-[13px] font-semibold text-white/[0.66]">Nothing left to do. Type one above.</p>}
          </div>
          <button type="button" onClick={() => setCalendar((c) => !c)} className="mt-3 px-2 text-[12px] font-semibold text-white/[0.66] outline-none transition-colors hover:text-white focus-visible:text-white">
            <Swap k={calendar ? "h" : "s"}>{calendar ? "Hide my calendar" : "Show my calendar"}</Swap>
          </button>
          <AnimatePresence initial={false}>
            {calendar && (
              <motion.div {...rowIn} className="overflow-hidden">
                <Well className="mt-2 px-3.5 py-3 text-[13px] font-semibold">
                  {[
                    ["9:30 am", "Standup"],
                    ["1:00 pm", "Lunch with Priya"],
                    ["4:00 pm", "Dentist"],
                  ].map(([at, what]) => (
                    <div key={at} className="flex h-7 items-center gap-3">
                      <span className="w-16 text-white/[0.66]">{at}</span>
                      <span className="h-3.5 w-[3px] rounded-full bg-white/50" />
                      {what}
                    </div>
                  ))}
                  <p className="mt-1.5 text-[12px] text-white/[0.55]">On your Mac, this is today from your Calendar.</p>
                </Well>
              </motion.div>
            )}
          </AnimatePresence>
        </div>
        <div className="min-w-0">
          <Field
            icon={<PencilLine size={15} strokeWidth={2.4} />}
            value={note}
            onChange={(e) => setNote(e.target.value)}
            onKeyDown={(e) => {
              if (e.key !== "Enter" || !note.trim()) return
              nook.set((s) => ({ notes: [note.trim(), ...s.notes] }))
              setNote("")
            }}
            placeholder="Write a note"
            aria-label="Write a note"
          />
          <div className="mt-2.5 flex flex-col gap-2">
            <AnimatePresence initial={false}>
              {notes.map((n, i) => (
                <motion.div key={n} {...rowIn} className="overflow-hidden">
                  <Well className="group px-3.5 py-2.5 text-[13px] font-semibold leading-snug" radius={16}>
                    <span className="line-clamp-3 pr-6">{n}</span>
                    <button
                      type="button"
                      aria-label="Delete this note"
                      onClick={() => {
                        nook.set((s) => ({ notes: s.notes.filter((x) => x !== n) }))
                        removed("Note deleted", () => nook.set((s) => ({ notes: [...s.notes.slice(0, i), n, ...s.notes.slice(i)] })))
                      }}
                      className="absolute right-2 top-2 grid size-6 place-items-center rounded-full text-white/60 opacity-0 transition-opacity hover:bg-white/10 hover:text-white focus-visible:opacity-100 group-hover:opacity-100"
                    >
                      <X size={13} strokeWidth={2.6} />
                    </button>
                  </Well>
                </motion.div>
              ))}
            </AnimatePresence>
            {!notes.length && <p className="px-2.5 pt-1 text-[13px] font-semibold text-white/[0.66]">No notes yet</p>}
          </div>
        </div>
      </div>
    </div>
  )
}

/* ───────────── Clipboard ───────────── */

type Filter = "all" | "text" | "link" | "colour" | "pinned"
const keeps = [50, 200, 1000]

function ago(at: number) {
  const s = Math.max(0, Math.round((Date.now() - at) / 1000))
  if (s < 10) return "just now"
  if (s < 60) return `${s} seconds ago`
  const m = Math.round(s / 60)
  if (m < 60) return m === 1 ? "a minute ago" : `${m} minutes ago`
  const h = Math.round(m / 60)
  return h === 1 ? "an hour ago" : `${h} hours ago`
}
const kindGlyph = (c: Clip) => (c.kind === "link" ? Link2 : c.kind === "colour" ? Palette : c.kind === "place" ? MapPin : AlignLeft)

export function ClipboardPage() {
  const { width, compact } = usePageBox()
  const clips = useNook((s) => s.clips)
  const [query, setQuery] = useState("")
  const [filter, setFilter] = useState<Filter>("all")
  const [keep, setKeep] = useState(1)
  const [chosen, setChosen] = useState<string | null>(null)
  const [copied, setCopied] = useState(false)
  const [removed, undoBar] = useRemoved()
  const list = useRef<HTMLDivElement>(null)

  const q = query.trim().toLowerCase()
  const shown = clips.filter((c) => (filter === "all" ? true : filter === "pinned" ? c.pinned : filter === "text" ? c.kind === "text" || c.kind === "place" : c.kind === filter)).filter((c) => !q || c.text.toLowerCase().includes(q) || c.from.toLowerCase().includes(q))
  const current = shown.find((c) => c.id === chosen) ?? shown[0]

  useEffect(() => {
    // Scroll only the list: scrollIntoView would move the page too.
    const box = list.current
    const row = box?.querySelector<HTMLElement>(`[data-clip="${current?.id}"]`)
    if (!box || !row) return
    const top = row.offsetTop - 6
    const bottom = row.offsetTop + row.offsetHeight + 6 - box.clientHeight
    if (box.scrollTop > top) box.scrollTo({ top, behavior: "smooth" })
    else if (box.scrollTop < bottom) box.scrollTo({ top: bottom, behavior: "smooth" })
  }, [current?.id])

  const copy = (c = current) => {
    if (!c) return
    void copyText(c.text, c.from)
    setChosen(null)
    setCopied(true)
    window.setTimeout(() => setCopied(false), 1400)
  }
  const remove = (c: Clip) => {
    const at = clips.indexOf(c)
    nook.set((s) => ({ clips: s.clips.filter((x) => x.id !== c.id) }))
    removed("Deleted", () => nook.set((s) => ({ clips: [...s.clips.slice(0, at), c, ...s.clips.slice(at)] })))
  }
  const onKeys = (e: KeyboardEvent) => {
    if (!current) return
    const i = shown.indexOf(current)
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault()
      e.stopPropagation()
      setChosen(shown[Math.min(shown.length - 1, Math.max(0, i + (e.key === "ArrowDown" ? 1 : -1)))].id)
    } else if (e.key === "Enter") {
      e.stopPropagation()
      copy()
    }
  }
  const pickColour = async () => {
    const Dropper = (window as unknown as { EyeDropper?: new () => { open: () => Promise<{ sRGBHex: string }> } }).EyeDropper
    if (!Dropper) return say("On your Mac, this picks a colour from anywhere on screen")
    try {
      const { sRGBHex } = await new Dropper().open()
      void copyText(sRGBHex.toUpperCase(), "Colour picker")
    } catch {
      /* Esc: nothing picked. */
    }
  }

  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Clipboard">{undoBar}</TitleRow>
      <div className="flex items-center gap-2">
        <Field className="flex-1" icon={<Search size={15} strokeWidth={2.6} />} value={query} onChange={(e) => setQuery(e.target.value)} onKeyDown={onKeys} placeholder="Search what you copied" aria-label="Search what you copied" />
        <HoodButton
          title="Add what is on your clipboard"
          icon={<ClipboardPaste size={14} strokeWidth={2.4} />}
          onClick={async () => {
            try {
              const t = (await navigator.clipboard.readText()).trim()
              if (t) void copyText(t, "This Mac")
            } catch {
              say("The browser didn’t allow reading the clipboard")
            }
          }}
        />
        {!compact && <HoodButton title="Copy text from the screen" icon={<ScanText size={14} strokeWidth={2.4} />} onClick={() => say("On your Mac, drag over any text on screen to copy it")} />}
        <HoodButton title="Pick a colour" icon={<Pipette size={14} strokeWidth={2.4} />} onClick={pickColour} />
        <HoodButton
          title="Clear what isn’t pinned"
          icon={<Trash2 size={14} strokeWidth={2.4} />}
          onClick={() => {
            const before = clips
            if (!before.some((c) => !c.pinned)) return
            nook.set((s) => ({ clips: s.clips.filter((c) => c.pinned) }))
            removed("Cleared", () => nook.set({ clips: before }))
          }}
        />
      </div>
      <div className="mt-2.5 flex items-center gap-2">
        <LensPicker
          className="min-w-0 flex-1"
          label="Show"
          value={filter}
          onChange={setFilter}
          options={[
            { value: "all", label: "All" },
            { value: "text", label: "Text" },
            { value: "link", label: "Links" },
            { value: "colour", label: "Colours" },
            { value: "pinned", label: "Pinned" },
          ]}
        />
        {!compact && (
          <Press onClick={() => setKeep((k) => (k + 1) % keeps.length)} className="flex h-9 shrink-0 items-center gap-1.5 rounded-full bg-white/10 px-3.5 text-[13px] font-semibold transition-colors hover:bg-white/[0.17]" aria-label={`Keeps the last ${keeps[keep]}. Change`}>
            <span className="text-white/[0.72]">Keeps:</span>
            <Swap k={String(keep)}>last {keeps[keep]}</Swap>
            <ChevronDown size={14} strokeWidth={2.6} className="text-white/[0.72]" />
          </Press>
        )}
      </div>
      <div className={cn("mt-2.5 grid gap-2.5", compact ? "grid-cols-1" : "grid-cols-[360px_1fr]")}>
        <Well className="h-[258px]">
          <div
            ref={list}
            tabIndex={0}
            role="listbox"
            aria-label="What you copied"
            onKeyDown={onKeys}
            data-lenis-prevent
            className="h-full overflow-y-auto overscroll-contain p-1.5 outline-none [mask-image:linear-gradient(transparent,#000_10px,#000_calc(100%-18px),transparent)] [scrollbar-width:none]"
          >
            <AnimatePresence initial={false}>
              {shown.map((c) => {
                const on = c.id === current?.id
                const K = kindGlyph(c)
                return (
                  <motion.div key={c.id} layout="position" {...rowIn} className="overflow-hidden">
                    <button
                      type="button"
                      role="option"
                      aria-selected={on}
                      data-clip={c.id}
                      tabIndex={-1}
                      onClick={() => setChosen(c.id)}
                      onDoubleClick={() => copy(c)}
                      className="relative flex h-[35px] w-full items-center gap-2.5 rounded-[11px] px-2.5 text-left"
                    >
                      {on && <motion.span layoutId="clip-lit" className="absolute inset-0 rounded-[11px] bg-white/[0.12]" transition={{ type: "spring", visualDuration: 0.3, bounce: 0.12 }} />}
                      <span className="relative">{c.kind === "colour" ? <span className="block size-4 rounded-full shadow-[inset_0_0_0_1px_rgb(255_255_255/0.3)]" style={{ background: c.text }} /> : <AppIcon name={clipIcon(c)} size={17} />}</span>
                      <span className="relative min-w-0 flex-1 truncate text-[15px] font-semibold">{c.text}</span>
                      {c.pinned && <Pin size={12} strokeWidth={2.6} className="relative shrink-0 text-white/60" />}
                      <K size={14} strokeWidth={2.2} className="relative shrink-0 text-white/45" />
                    </button>
                  </motion.div>
                )
              })}
            </AnimatePresence>
            {!shown.length && <p className="px-2.5 py-2 text-[13px] font-semibold text-white/[0.66]">{q ? `Nothing copied matches “${query.trim()}”.` : "Nothing here yet. Copy something and it shows up here."}</p>}
          </div>
        </Well>
        {!compact && (
          <Well className="flex h-[258px] flex-col p-3">
            <AnimatePresence mode="popLayout" initial={false}>
              {current ? (
                <motion.div key={current.id} {...blurSwap} className="flex min-h-0 flex-1 flex-col">
                  {current.kind === "colour" ? (
                    <div className="flex items-center gap-3">
                      <span className="size-14 rounded-[14px] shadow-[inset_0_0_0_1px_rgb(255_255_255/0.2)]" style={{ background: current.text }} />
                      <span className="tabular text-[20px] font-semibold">{current.text}</span>
                    </div>
                  ) : (
                    <p className={cn("line-clamp-6 break-words text-[15px] font-medium leading-snug", current.kind === "link" && "underline decoration-white/30 underline-offset-[3px]")}>{current.text}</p>
                  )}
                  <div className="mt-auto line-clamp-2 text-[12.5px] font-semibold text-white/[0.66]">
                    {current.from} · {ago(current.at)} · {current.text.length} characters
                  </div>
                </motion.div>
              ) : (
                <motion.p key="none" {...blurSwap} className="text-[13px] font-semibold text-white/[0.66]">
                  Choose something on the left.
                </motion.p>
              )}
            </AnimatePresence>
            <div className="mt-2.5 flex items-center gap-2">
              <HoodButton filled label title={copied ? "Copied" : "Copy"} disabled={!current} onClick={() => copy()} className="h-[30px] min-w-[86px]" icon={<Swap k={copied ? "y" : "n"}>{copied ? <Check size={14} strokeWidth={3} /> : <Copy size={13} strokeWidth={2.6} />}</Swap>} />
              <span className="flex-1" />
              <HoodButton
                title={current?.pinned ? "Unpin" : "Pin"}
                disabled={!current}
                filled={current?.pinned}
                icon={<Pin size={13} strokeWidth={2.6} className={cn("transition-transform duration-300", current?.pinned && "rotate-45")} />}
                onClick={() => current && nook.set((s) => ({ clips: s.clips.map((c) => (c.id === current.id ? { ...c, pinned: !c.pinned } : c)) }))}
              />
              <HoodButton title="Delete" disabled={!current} icon={<Trash2 size={13} strokeWidth={2.4} />} onClick={() => current && remove(current)} />
            </div>
          </Well>
        )}
      </div>
    </div>
  )
}

/* ───────────── Book ───────────── */

export function BookPage() {
  const { width, compact } = usePageBox()
  const reading = useNook((s) => s.book)
  const pages = useNook((s) => s.bookPage)
  const reader = useReader()
  const shelf = [books.find((b) => b.id === reading)!, ...books.filter((b) => b.id !== reading)].slice(0, 5)
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Book" />
      <div className={cn("grid gap-2.5", compact ? "grid-cols-2" : "grid-cols-3")}>
        {shelf.map((b) => {
          const pct = (pages[b.id] ?? 1) / b.pages
          const now = b.id === reading
          return (
            <motion.div key={b.id} layout transition={page}>
              <Press
                scale={0.96}
                onClick={(e) => reader?.open(b.id, e.currentTarget)}
                aria-label={`Open ${b.title}, ${Math.round(pct * 100)} percent read`}
                className="flex h-[146px] w-full flex-col rounded-[20px] bg-white/10 p-3.5 text-left transition-colors hover:bg-white/[0.17]"
              >
                <span className="text-[12px] font-semibold text-white/[0.72]">{now ? "Reading now" : "Book"}</span>
                <span className="mt-0.5 truncate text-[16px] font-semibold">{b.title}</span>
                <span className="tabular mt-auto text-[34px] font-medium leading-none tracking-[-0.03em]">{Math.round(pct * 100)}%</span>
                <LevelLines value={pct} count={15} tall={30} className="mt-2.5" />
              </Press>
            </motion.div>
          )
        })}
        <Press scale={0.96} onClick={() => say("On your Mac, drop a PDF here, or: nook book add essay.pdf")} className="flex h-[146px] w-full flex-col rounded-[20px] bg-white/10 p-3.5 text-left transition-colors hover:bg-white/[0.17]">
          <span className="text-[12px] font-semibold text-white/[0.72]">Book</span>
          <span className="mt-0.5 text-[16px] font-semibold">Add a PDF</span>
          <Plus size={24} strokeWidth={2.4} className="mt-auto" />
        </Press>
      </div>
    </div>
  )
}

/* ───────────── Music ───────────── */

export function MusicPage() {
  const { width } = usePageBox()
  const playing = useNook((s) => s.playing)
  const track = useNook((s) => s.track)
  const volume = useNook((s) => s.volume)
  const [app, setApp] = useState<"music" | "spotify">("music")
  const [started, setStarted] = useState(playing)
  const before = useRef(volume || 64)
  const t = tracks[track]
  useEffect(() => {
    if (playing) setStarted(true)
  }, [playing])
  return (
    <div className="ui px-5 pb-5 text-white" style={{ width }}>
      <TitleRow title="Music" />
      <Well className="px-4 py-[18px]" radius={22}>
        <div className="flex items-center gap-4">
          <AnimatePresence mode="popLayout" initial={false}>
            {started ? (
              <motion.span key={`art-${track}`} {...blurSwap} className="relative block size-[54px] shrink-0 overflow-hidden rounded-[13px] shadow-[0_1px_3px_rgb(0_0_0/0.35)]" style={{ background: `linear-gradient(140deg, ${t.art[0]}, ${t.art[1]})` }}>
                <span className="absolute -bottom-3 -right-2 size-10 rounded-full bg-white/25 blur-md" />
              </motion.span>
            ) : (
              <motion.span key={`icon-${app}`} {...blurSwap}>
                <MusicIcon app={app} size={54} />
              </motion.span>
            )}
          </AnimatePresence>
          <div className="min-w-0 flex-1">
            <div className="truncate text-[17px] font-semibold">
              <Swap k={started ? t.title : app}>{started ? t.title : app === "music" ? "Music" : "Spotify"}</Swap>
            </div>
            <div className="truncate text-[14px] font-semibold text-white/[0.72]">
              <Swap k={started ? t.artist : "idle"}>{started ? t.artist : "Press play to start"}</Swap>
            </div>
          </div>
          {started ? (
            <div className="flex shrink-0 items-center gap-2">
              <HoodButton title="Previous" icon={<SkipBack size={13} fill="currentColor" strokeWidth={0} />} onClick={() => skip(-1)} />
              <HoodButton filled title={playing ? "Pause" : "Play"} size={36} icon={<Swap k={playing ? "pause" : "play"}>{playing ? <Pause size={14} fill="currentColor" strokeWidth={0} /> : <Play size={14} fill="currentColor" strokeWidth={0} className="ml-0.5" />}</Swap>} onClick={togglePlay} />
              <HoodButton title="Next" icon={<SkipForward size={13} fill="currentColor" strokeWidth={0} />} onClick={() => skip(1)} />
            </div>
          ) : (
            <div className="flex shrink-0 items-center gap-2.5">
              <HoodButton title={`Open ${app === "music" ? "Music" : "Spotify"}`} icon={<ArrowUpRight size={15} strokeWidth={2.4} />} onClick={() => say(`On your Mac, this opens ${app === "music" ? "Music" : "Spotify"}`)} />
              <HoodButton filled label title="Play" icon={<Play size={12} fill="currentColor" strokeWidth={0} />} onClick={togglePlay} className="h-[30px] px-3.5" />
            </div>
          )}
        </div>
        <AnimatePresence initial={false}>{started && <motion.div {...rowIn} className="overflow-hidden"><Playhead /></motion.div>}</AnimatePresence>
      </Well>
      <Well className="mt-2.5 flex h-[50px] items-center gap-3 px-2">
        <HoodButton
          title={volume ? "Mute" : "Unmute"}
          icon={volume ? <Volume1 size={14} strokeWidth={2.4} /> : <VolumeX size={14} strokeWidth={2.4} />}
          onClick={() => {
            if (volume) before.current = volume
            setVolume(volume ? 0 : before.current)
          }}
        />
        <LineSlider name="Volume" value={volume / 100} onChange={(v) => setVolume(Math.round(v * 100))} />
        <span className="tabular w-11 shrink-0 text-right text-[15px] font-semibold">{volume}%</span>
        <HoodButton title="Louder" size={34} icon={<Volume2 size={15} strokeWidth={2.4} />} onClick={() => setVolume(Math.min(100, Math.round(volume / 6.25 + 1) * 6.25))} />
      </Well>
      <LensPicker
        className="mt-2.5"
        label="Which app it follows"
        value={app}
        onChange={setApp}
        options={[
          { value: "music", label: "Music" },
          { value: "spotify", label: "Spotify" },
        ]}
      />
    </div>
  )
}

/** How far through the song: drag or click along it to move. */
function Playhead() {
  const [now, length] = usePlayhead()
  const bar = useRef<HTMLDivElement>(null)
  const frac = length ? now / length : 0
  const to = (x: number) => {
    const r = bar.current!.getBoundingClientRect()
    seek((x - r.left) / r.width)
  }
  return (
    <div className="flex items-center gap-3 pt-3.5 text-[11.5px] font-semibold text-white/[0.72]">
      <span className="tabular w-9">{mmss(now)}</span>
      <div
        ref={bar}
        role="slider"
        tabIndex={0}
        aria-label="Position in the song"
        aria-valuemin={0}
        aria-valuemax={Math.round(length)}
        aria-valuenow={Math.round(now)}
        aria-valuetext={`${mmss(now)} of ${mmss(length)}`}
        onPointerDown={(e) => {
          e.currentTarget.setPointerCapture(e.pointerId)
          to(e.clientX)
        }}
        onPointerMove={(e) => e.buttons && to(e.clientX)}
        onKeyDown={(e) => {
          if (e.key !== "ArrowLeft" && e.key !== "ArrowRight") return
          e.preventDefault()
          e.stopPropagation()
          seek(frac + (e.key === "ArrowRight" ? 10 : -10) / length)
        }}
        className="group relative h-4 flex-1 cursor-pointer touch-none outline-none"
      >
        <span className="absolute inset-x-0 top-1/2 h-[5px] -translate-y-1/2 overflow-hidden rounded-full bg-white/20 transition-[height] group-hover:h-[7px] group-focus-visible:h-[7px]">
          <span className="absolute inset-y-0 left-0 rounded-full bg-white/[0.92]" style={{ width: `${frac * 100}%` }} />
        </span>
      </div>
      <span className="tabular w-9 text-right">-{mmss(Math.max(0, length - now))}</span>
    </div>
  )
}

export const newId = uid
