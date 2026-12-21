import { createContext, useContext, useEffect, useId, useRef, useState, type InputHTMLAttributes, type KeyboardEvent, type PointerEvent, type ReactNode } from "react"
import { animate, motion, useMotionValue, useMotionValueEvent, useReducedMotion, type HTMLMotionProps } from "motion/react"
import {
  BookOpen, Calculator, Calendar, Clipboard, Compass, Eye, Folder, Hammer, House, Image, Link2, ListChecks, Mail, Map, MapPin,
  MessageCircle, Music2, Pin, Search, Settings, SquareTerminal, StickyNote, Timer, Video, Globe, Type, CornerDownLeft, Palette, AlignLeft,
} from "lucide-react"
import { cn } from "@/lib/utils"

/** Width the page has to work with, and whether it is the small layout (a phone's island). */
export const PageBox = createContext<{ width: number; compact: boolean }>({ width: 900, compact: false })
export const usePageBox = () => useContext(PageBox)
/** Where a page sends you when you press one of its tiles: the notch at the top, or a demo Mac's own Nook. */
export const PageNav = createContext<((page: "home" | "timer" | "plan" | "clipboard" | "book" | "music" | "type") => void) | null>(null)

export const glyphs = {
  home: House, timer: Timer, plan: ListChecks, clipboard: Clipboard, book: BookOpen, music: Music2, type: Search,
  gear: Settings, pin: Pin, link: Link2, place: MapPin, text: Type, colour: Palette, web: Globe, return: CornerDownLeft, lines: AlignLeft,
} as const

export const appGlyph: Record<string, [typeof Timer, string]> = {
  calculator: [Calculator, "linear-gradient(#5b5b60,#2c2c30)"],
  calendar: [Calendar, "linear-gradient(#ffffff,#e9e9ee)"],
  safari: [Compass, "linear-gradient(#33aaff,#0a6cf0)"],
  mail: [Mail, "linear-gradient(#4fb6ff,#1675f2)"],
  messages: [MessageCircle, "linear-gradient(#6ae070,#22b43c)"],
  notes: [StickyNote, "linear-gradient(#ffe066,#f5c400)"],
  finder: [Folder, "linear-gradient(#73c3ff,#2c8ff0)"],
  photos: [Image, "linear-gradient(#fff,#f1f1f4)"],
  maps: [Map, "linear-gradient(#83d97a,#3fb24b)"],
  reminders: [ListChecks, "linear-gradient(#fff,#ececf0)"],
  settings: [Settings, "linear-gradient(#a3a3a8,#6c6c72)"],
  terminal: [SquareTerminal, "linear-gradient(#3a3a3e,#151517)"],
  xcode: [Hammer, "linear-gradient(#4aa3ff,#1c5fd6)"],
  preview: [Eye, "linear-gradient(#7fc4ff,#3a8ff0)"],
  facetime: [Video, "linear-gradient(#6ae070,#22b43c)"],
  figma: [Palette, "linear-gradient(#2c2c2c,#111)"],
}

/** An app's icon as a rounded square in its own colours (Nook shows the real one). */
export function AppIcon({ name, size = 28 }: { name: string; size?: number }) {
  const [G, bg] = appGlyph[name] ?? [Globe, "linear-gradient(#555,#333)"]
  const light = bg.includes("#fff") || bg.includes("#ffe")
  return (
    <span className="grid shrink-0 place-items-center shadow-[inset_0_0_0_0.5px_rgb(0_0_0/0.25)]" style={{ width: size, height: size, borderRadius: size * 0.24, background: bg }}>
      <G size={size * 0.58} strokeWidth={2.1} className={light ? (name === "calendar" || name === "reminders" ? "text-[#ff3b30]" : "text-[#222]") : "text-white"} />
    </span>
  )
}

/** Compresses on press and springs back past its size before settling (SoftPress, Motion.rebound). */
export function Press({ className, children, scale = 0.93, ...props }: HTMLMotionProps<"button"> & { scale?: number }) {
  const reduce = useReducedMotion()
  return (
    <motion.button
      type="button"
      whileTap={reduce ? undefined : { scale, transition: { type: "spring", visualDuration: 0.12, bounce: 0 } }}
      transition={{ type: "spring", visualDuration: 0.42, bounce: 0.34 }}
      className={cn("select-none outline-none focus-visible:ring-2 focus-visible:ring-white/60", className)}
      {...props}
    >
      {children}
    </motion.button>
  )
}

/** HoodButton: a 30-point capsule, white on the glass, or filled white with a black glyph. */
export function HoodButton({ title, icon, filled, label, size = 30, className, ...props }: { title: string; icon: ReactNode; filled?: boolean; label?: boolean; size?: number } & Omit<HTMLMotionProps<"button">, "title">) {
  return (
    <Press
      aria-label={title}
      title={title}
      className={cn(
        "ui flex shrink-0 items-center justify-center gap-1.5 rounded-full text-[12px] font-semibold transition-colors duration-200",
        filled ? "bg-white/[0.92] text-black hover:bg-white" : "bg-white/[0.12] text-white hover:bg-white/[0.22]",
        label && "px-3",
        className,
      )}
      style={{ width: label ? undefined : size, height: size }}
      {...props}
    >
      {icon}
      {label && <span>{title}</span>}
    </Press>
  )
}

export function Well({ className, children, lit, radius = 20, ...rest }: { className?: string; children: ReactNode; lit?: boolean; radius?: number } & React.HTMLAttributes<HTMLDivElement>) {
  return (
    <div {...rest} className={cn("relative overflow-hidden transition-colors duration-[260ms]", lit ? "bg-white/[0.17]" : "bg-white/10", className)} style={{ borderRadius: radius, ...rest.style }}>
      {children}
    </div>
  )
}

/** A choice of a few, with a white lens that glides to the one picked (LensPicker). */
export function LensPicker<T extends string>({ options, value, onChange, className, label }: { options: { value: T; label: string }[]; value: T; onChange: (v: T) => void; className?: string; label: string }) {
  const id = useId()
  return (
    <div role="radiogroup" aria-label={label} className={cn("ui flex gap-0.5 rounded-[18px] bg-white/10 p-[3px]", className)}>
      {options.map((o) => {
        const on = o.value === value
        return (
          <Press key={o.value} role="radio" aria-checked={on} scale={0.94} onClick={() => onChange(o.value)} className="relative h-[30px] flex-1 rounded-full px-3 text-[12.5px] font-semibold">
            {on && <motion.span layoutId={`lens-${id}`} className="absolute inset-0 rounded-full bg-white/[0.92]" transition={{ type: "spring", visualDuration: 0.36, bounce: 0.18 }} />}
            <span className={cn("relative transition-colors duration-200", on ? "text-black" : "text-white/[0.78]")}>{o.label}</span>
          </Press>
        )
      })}
    </div>
  )
}

/** The notch's field: a capsule on the glass with a glyph before it. */
export function Field({ icon, className, ...props }: { icon: ReactNode } & InputHTMLAttributes<HTMLInputElement>) {
  return (
    <label className={cn("ui flex h-9 items-center gap-2.5 rounded-full bg-white/10 px-3.5 text-white transition-colors focus-within:bg-white/[0.14]", className)}>
      <span className="shrink-0 text-white/90">{icon}</span>
      <input
        {...props}
        onKeyDown={(e) => {
          e.stopPropagation()
          props.onKeyDown?.(e)
        }}
        spellCheck={false}
        autoComplete="off"
        className="min-w-0 flex-1 bg-transparent text-[13.5px] font-semibold outline-none placeholder:text-white/[0.72]"
      />
    </label>
  )
}

/** LevelLines: a level told in the dial's own lines, full up to where it is, cresting there, low after. */
export function LevelLines({ value, count = 15, tall = 30, className }: { value: number; count?: number; tall?: number; className?: string }) {
  const reduce = useReducedMotion()
  const v = useMotionValue(value)
  const [shown, setShown] = useState(value)
  useMotionValueEvent(v, "change", setShown)
  useEffect(() => {
    const c = reduce ? { duration: 0 } : ({ type: "spring", visualDuration: 0.12, bounce: 0.3 } as const)
    const a = animate(v, value, c)
    return () => a.stop()
  }, [value, v, reduce])
  const at = shown * count - 0.5
  const filling = Math.floor(at + 0.5)
  return (
    <svg viewBox={`0 0 ${count * 10} ${tall}`} preserveAspectRatio="none" className={cn("block w-full", className)} style={{ height: tall }} aria-hidden>
      {Array.from({ length: count }, (_, i) => {
        const d = i - at
        const crest = shown <= 0 ? 0 : Math.exp((-d * d) / 3.2)
        const full = Math.min(1, Math.max(0, 0.5 - d))
        const h = tall * (0.3 + 0.1 * full + 0.6 * crest)
        const o = i < filling ? 0.946 : i === filling ? 0.26 + 0.686 * Math.min(1, Math.max(0, 0.5 + at - filling)) : 0.26
        return <rect key={i} x={i * 10 + 2.5} width={5} y={(tall - h) / 2} height={h} rx={2.5} fill={`rgb(255 255 255 / ${o})`} />
      })}
    </svg>
  )
}

/** LineSlider: drag along the lines and the crest follows your hand, stopping on detents. */
export function LineSlider({ name, value, onChange, detents = 16, count = 34, className }: { name: string; value: number; onChange: (v: number) => void; detents?: number; count?: number; className?: string }) {
  const box = useRef<HTMLDivElement>(null)
  const last = useRef(-1)
  const set = (unit: number) => {
    const at = Math.min(1, Math.max(0, unit)) * detents
    const stop = Math.round(at)
    // A still finger between two stops picks one and keeps it.
    if (stop === last.current || (last.current >= 0 && Math.abs(at - last.current) <= 0.64)) return
    last.current = stop
    onChange(stop / detents)
  }
  const fromPointer = (e: PointerEvent) => {
    const r = box.current!.getBoundingClientRect()
    set((e.clientX - r.left) / r.width)
  }
  const onKey = (e: KeyboardEvent) => {
    const step = e.key === "ArrowRight" || e.key === "ArrowUp" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowDown" ? -1 : 0
    if (!step) return
    e.preventDefault()
    e.stopPropagation()
    onChange(Math.min(1, Math.max(0, Math.round(value * detents + step) / detents)))
  }
  return (
    <div
      ref={box}
      role="slider"
      tabIndex={0}
      aria-label={name}
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={Math.round(value * 100)}
      aria-valuetext={`${Math.round(value * 100)} percent`}
      onPointerDown={(e) => {
        ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
        last.current = -1
        fromPointer(e)
      }}
      onPointerMove={(e) => e.buttons && fromPointer(e)}
      onPointerUp={() => (last.current = -1)}
      onKeyDown={onKey}
      className={cn("min-w-0 flex-1 cursor-pointer touch-none rounded-lg outline-none focus-visible:ring-2 focus-visible:ring-white/50", className)}
    >
      <LevelLines value={value} count={count} tall={30} />
    </div>
  )
}

export function Kbd({ children, className }: { children: ReactNode; className?: string }) {
  return <span className={cn("ui rounded-full bg-white/[0.14] px-2.5 py-1 text-[12px] font-semibold text-white/80", className)}>{children}</span>
}

/** The notch's top row: what this is on the left, the gear and the pin on the right. */
export function TitleRow({ title, children }: { title: ReactNode; children?: ReactNode }) {
  return (
    <div className="ui flex h-[38px] items-center justify-between text-white">
      <div className="text-[15px] font-semibold tracking-[-0.01em]">{title}</div>
      <div className="flex items-center gap-1 text-white/90">{children}</div>
    </div>
  )
}

/** The Music app's icon, as Nook shows it. */
export function MusicIcon({ app, size = 54 }: { app: "music" | "spotify"; size?: number }) {
  return app === "music" ? (
    <span className="grid shrink-0 place-items-center bg-gradient-to-b from-white to-[#ececef] shadow-[0_1px_2px_rgb(0_0_0/0.3)]" style={{ width: size, height: size, borderRadius: size * 0.235 }}>
      <svg viewBox="0 0 24 24" width={size * 0.6} height={size * 0.6} aria-hidden>
        <path d="M9 18.2a2.8 2.8 0 1 1-1.6-2.53V5.6l11-2.1v12.4a2.8 2.8 0 1 1-1.6-2.53V7.1L9 8.6z" fill="#111" />
      </svg>
    </span>
  ) : (
    <span className="grid shrink-0 place-items-center bg-[#1ed760]" style={{ width: size, height: size, borderRadius: size * 0.235 }}>
      <svg viewBox="0 0 24 24" width={size * 0.62} height={size * 0.62} aria-hidden fill="none" stroke="#000" strokeLinecap="round">
        <path d="M5 9.2c4.6-1.4 9.4-1 13.6 1.2" strokeWidth="2.4" />
        <path d="M6 12.9c3.8-1.1 7.7-.8 11 1" strokeWidth="2" />
        <path d="M7 16.3c3-.8 5.9-.6 8.4.7" strokeWidth="1.7" />
      </svg>
    </span>
  )
}

/** A to-do's ring: press it and it fills white, the mark draws in, then the row goes. */
export function PlanCheck({ done, onDone, label, size = 20 }: { done: boolean; onDone: () => void; label: string; size?: number }) {
  const reduce = useReducedMotion()
  return (
    <Press role="checkbox" aria-checked={done} aria-label={label} scale={0.82} onClick={() => !done && onDone()} className="relative grid shrink-0 place-items-center rounded-full" style={{ width: size + 8, height: size + 8 }}>
      <span className="absolute rounded-full border-[1.6px] border-white/40 transition-colors" style={{ width: size, height: size }} />
      <motion.span
        className="absolute rounded-full bg-white/[0.92]"
        style={{ width: size, height: size }}
        initial={false}
        animate={{ scale: done ? 1 : 0, opacity: done ? 1 : 0 }}
        transition={reduce ? { duration: 0.12 } : { type: "spring", visualDuration: 0.3, bounce: 0.34 }}
      />
      <svg viewBox="0 0 24 24" width={size * 0.7} height={size * 0.7} className="relative" aria-hidden>
        <motion.path d="M6 12.5l4 4L18 8" fill="none" stroke="#000" strokeWidth={3} strokeLinecap="round" strokeLinejoin="round" initial={false} animate={{ pathLength: done ? 1 : 0, opacity: done ? 1 : 0 }} transition={{ duration: reduce ? 0 : 0.22, delay: done && !reduce ? 0.06 : 0 }} />
      </svg>
    </Press>
  )
}

/** A timer's ring, in the timer's orange: what is left, going round. */
export function Ring({ frac, size = 22, stroke = 2.6 }: { frac: number; size?: number; stroke?: number }) {
  const r = (size - stroke) / 2
  const c = 2 * Math.PI * r
  return (
    <svg width={size} height={size} className="shrink-0 -rotate-90" aria-hidden>
      <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke="rgb(255 159 10 / 0.28)" strokeWidth={stroke} />
      <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke="#ff9f0a" strokeWidth={stroke} strokeLinecap="round" strokeDasharray={c} strokeDashoffset={c * (1 - Math.max(0, Math.min(1, frac)))} style={{ transition: "stroke-dashoffset 1s linear" }} />
    </svg>
  )
}

/** Two pieces of text that trade places through a blur, the way Nook swaps a label ("Copy" → "Copied"). */
export const blurSwap = {
  initial: { opacity: 0, filter: "blur(6px)", scale: 0.96 },
  animate: { opacity: 1, filter: "blur(0px)", scale: 1 },
  exit: { opacity: 0, filter: "blur(6px)", scale: 0.96, transition: { duration: 0.1 } },
}
