import { useEffect, useId, useRef, useState, type KeyboardEvent, type PointerEvent } from "react"
import { animate, useMotionValue, useMotionValueEvent, useReducedMotion } from "motion/react"
import { dialIndex, dialLabelled, dialLanding, dialMinutes, dialRubber } from "@/nook/hood"
import { cn } from "@/lib/utils"

const PITCH = 17
const BASE = 32
/** Under your hand the ruler trails a touch behind, so it glides rather than jumps from one touch to the next. */
const follow = { type: "spring", visualDuration: 0.15, bounce: 0 } as const
/** Coming to rest on a mark: the app's own soft spring, a little longer the further it has to go. */
const settle = (marks: number) => {
  const far = Math.min(1, Math.abs(marks) / 14)
  return { type: "spring", visualDuration: 0.46 + 0.3 * far, bounce: 0.18 * (1 - far), velocity: 0 } as const
}
/** Thrown: it glides, slowing all the way, and every mark goes by under the glass. Started at just the speed that never overshoots. */
const GLIDE = 0.28
const glide = (marks: number) => ({ type: "spring", stiffness: 1 / GLIDE ** 2, damping: 2 / GLIDE, mass: 1, velocity: marks / GLIDE, restDelta: 0.004, restSpeed: 0.02 }) as const
const word = (m: number) => (m < 60 ? `${m}` : m % 60 === 0 ? `${m / 60}h` : `${Math.floor(m / 60)}½h`)

type Props = { minutes: number; onChange: (minutes: number) => void; className?: string; labels?: boolean; lit?: boolean }

/**
 * TimerZone's ruler: minutes under a pill of liquid glass. Drag or swipe it sideways and it coasts to a
 * stop; the mark under your hand swells, its neighbours rise towards it and step aside.
 */
export function Dial({ minutes, onChange, className, labels = true, lit = true }: Props) {
  // Several dials can be on the page at once: each lens needs its own id.
  const lens = `dial-lens-${useId().replace(/[^a-zA-Z0-9]/g, "")}`
  const position = useMotionValue(dialIndex(minutes))
  const held = useMotionValue(0)
  const [p, setP] = useState(position.get())
  const [hold, setHold] = useState(0)
  const [width, setWidth] = useState(300)
  useMotionValueEvent(position, "change", setP)
  useMotionValueEvent(held, "change", setHold)
  const reduce = useReducedMotion()
  const box = useRef<HTMLDivElement>(null)
  const drag = useRef<{ x: number; origin: number; samples: { t: number; p: number }[] } | null>(null)
  const wheelEnd = useRef(0)
  // Where your hand has taken it; `position` glides after this.
  const aim = useRef(dialIndex(minutes))
  const last = useRef(dialIndex(minutes))
  // Several dials show the same minutes. Only the one being turned may say what they are: a dial that is
  // following passes every mark on its way, and reporting those would pull the turned one backwards.
  const turning = useRef(false)

  useEffect(() => {
    const i = dialIndex(minutes)
    if (i !== last.current && !drag.current) {
      last.current = i
      turning.current = false
      aim.current = i
      animate(position, i, reduce ? { duration: 0 } : settle(i - position.get()))
    }
  }, [minutes, position, reduce])

  useEffect(() => {
    const el = box.current
    if (!el) return
    const ro = new ResizeObserver(([e]) => setWidth(e.contentRect.width))
    ro.observe(el)
    return () => ro.disconnect()
  }, [])

  useMotionValueEvent(position, "change", (v) => {
    if (!turning.current) return
    const i = Math.min(Math.max(Math.round(v), 0), dialMinutes.length - 1)
    if (i !== last.current) {
      last.current = i
      onChange(dialMinutes[i])
    }
  })

  const land = (i: number, thrown = false) => {
    turning.current = true
    const to = Math.min(Math.max(i, 0), dialMinutes.length - 1)
    aim.current = to
    const marks = to - position.get()
    return animate(position, to, reduce ? { duration: 0 } : thrown && Math.abs(marks) > 1.5 ? glide(marks) : settle(marks))
  }
  const lead = (v: number) => {
    aim.current = v
    if (reduce) position.set(v)
    else animate(position, v, follow)
  }
  const grip = (on: boolean) => animate(held, on ? 1 : 0, { type: "spring", visualDuration: on ? 0.2 : 0.42, bounce: on ? 0 : 0.34 })

  const onDown = (e: PointerEvent) => {
    if (e.button !== 0) return
    ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
    position.stop()
    window.clearTimeout(wheelEnd.current)
    turning.current = true
    aim.current = position.get()
    grip(true)
    drag.current = { x: e.clientX, origin: position.get(), samples: [{ t: e.timeStamp, p: position.get() }] }
  }
  const onMove = (e: PointerEvent) => {
    const d = drag.current
    if (!d) return
    const v = dialRubber(d.origin - (e.clientX - d.x) / PITCH)
    lead(v)
    d.samples.push({ t: e.timeStamp, p: v })
    if (d.samples.length > 6) d.samples.shift()
  }
  const onUp = (e: PointerEvent) => {
    const d = drag.current
    drag.current = null
    grip(false)
    if (!d) return
    if (Math.abs(e.clientX - d.x) < 4) {
      const r = box.current!.getBoundingClientRect()
      land(Math.round(d.origin + (e.clientX - (r.left + r.width / 2)) / PITCH))
      return
    }
    const a = d.samples[0]
    const b = d.samples[d.samples.length - 1]
    // Paused before letting go: it stays where you put it instead of coasting.
    const flung = b.t > a.t && e.timeStamp - b.t < 80
    land(dialLanding(aim.current, flung ? ((b.p - a.p) / (b.t - a.t)) * 1000 : 0), flung)
  }
  // A native, non-passive listener: React's wheel events can't stop the page scrolling under the dial.
  // Once a gesture goes sideways, the dial keeps all of it (the drift up or down included) until it rests.
  const land_ = useRef(land)
  land_.current = land
  const lead_ = useRef(lead)
  lead_.current = lead
  useEffect(() => {
    const el = box.current
    if (!el) return
    let mine = 0
    let at: number | null = null // where the fingers have taken it, before it gives at either end
    let landed = 0
    const top = dialMinutes.length - 1
    const on = (e: globalThis.WheelEvent) => {
      const sideways = Math.abs(e.deltaX) > Math.abs(e.deltaY) * 0.6 || e.shiftKey
      if (!sideways && e.timeStamp > mine) return
      e.preventDefault()
      e.stopPropagation()
      mine = e.timeStamp + 180
      const dx = e.shiftKey && !e.deltaX ? e.deltaY : e.deltaX
      if (!dx) return
      // The last crumbs of a swipe's momentum: it has landed, so leave it be.
      if (at == null && Math.abs(dx) < 3 && e.timeStamp - landed < 220) return
      if (at == null) {
        position.stop()
        at = Math.min(Math.max(position.get(), 0), top)
      }
      turning.current = true
      at = Math.min(Math.max(at + dx / PITCH / 1.4, -3), top + 3)
      lead_.current(dialRubber(at))
      window.clearTimeout(wheelEnd.current)
      wheelEnd.current = window.setTimeout(() => {
        at = null
        landed = performance.now()
        land_.current(Math.round(aim.current))
      }, 110)
    }
    el.addEventListener("wheel", on, { passive: false })
    return () => {
      el.removeEventListener("wheel", on)
      window.clearTimeout(wheelEnd.current)
    }
  }, [position])
  const onKey = (e: KeyboardEvent) => {
    const i = Math.round(aim.current)
    const to = e.key === "ArrowLeft" || e.key === "ArrowDown" ? i - 1 : e.key === "ArrowRight" || e.key === "ArrowUp" ? i + 1 : null
    if (to == null) return
    e.preventDefault()
    e.stopPropagation()
    land(to)
  }

  // Dial.marks(_:), as written in the app.
  const mid = width / 2
  const reach = Math.floor(width / PITCH / 2) + 3
  const centre = Math.round(p)
  const pillW = 80 + 8 * hold
  const pillH = 46 + 4 * hold
  const half = pillW / 2
  const marks = []
  for (let i = centre - reach; i <= centre + reach; i++) {
    if (i < 0 || i >= dialMinutes.length) continue
    const m = dialMinutes[i]
    const flat = (i - p) * PITCH
    const swell = Math.exp(-Math.pow(flat / 25, 2))
    const d = flat + flat * swell * 0.22
    const major = dialLabelled(m)
    const edge = Math.min(1, Math.max(0, (mid - Math.abs(d)) / 40))
    const warm = Math.min(1, swell * 1.5)
    const alpha = Math.min(1, (0.32 + (major ? 0.18 : 0) + 0.68 * swell) * edge * (lit ? 1 : 0.88))
    const ink = [255, 255 - (255 - 165) * warm, 255 - (255 - 77) * warm].map(Math.round)
    marks.push({ m, x: mid + d, w: 3.4 + 1.4 * swell, h: (major ? 18 : 11) * (1 - swell) + 36 * swell, colour: `rgb(${ink.join(" ")} / ${alpha.toFixed(3)})`, major, swell, edge })
  }

  return (
    <div
      ref={box}
      role="slider"
      tabIndex={0}
      aria-label="Minutes"
      aria-valuemin={1}
      aria-valuemax={180}
      aria-valuenow={minutes}
      aria-valuetext={`${minutes} minutes`}
      onPointerDown={onDown}
      onPointerMove={onMove}
      onPointerUp={onUp}
      onPointerCancel={onUp}
      onKeyDown={onKey}
      className={cn("relative cursor-grab touch-pan-y select-none overscroll-x-contain rounded-2xl outline-none active:cursor-grabbing focus-visible:ring-2 focus-visible:ring-white/40", className)}
      style={{ height: labels ? 90 : 66 }}
    >
      <svg width={width} height={labels ? 90 : 66} className="absolute inset-0 overflow-visible" aria-hidden>
        <defs>
          <clipPath id={lens}>
            <rect x={mid - half} y={BASE - pillH / 2} width={pillW} height={pillH} rx={pillH / 2} />
          </clipPath>
        </defs>
        {/* The glass: a lighter part of the same well, no highlight or shadow. */}
        <rect x={mid - half} y={BASE - pillH / 2} width={pillW} height={pillH} rx={pillH / 2} fill="rgb(255 255 255 / 0.075)" />
        {marks.map((k) => {
          const dx = k.x - mid
          const inside = Math.abs(dx) < half - 2
          if (!inside) return <rect key={k.m} x={k.x - k.w / 2} y={BASE - k.h / 2} width={k.w} height={k.h} rx={k.w / 2} fill={k.colour} />
          // Under the glass a line bends the nearer it is to the rim: "( | )".
          const t = dx / half
          const bend = Math.sign(t) * Math.pow(Math.abs(t), 2.2) * 7
          const top = BASE - k.h / 2
          const bot = BASE + k.h / 2
          return <path key={k.m} d={`M${k.x} ${top} Q${k.x + bend * 2} ${BASE} ${k.x} ${bot}`} stroke={k.colour} strokeWidth={k.w} strokeLinecap="round" fill="none" clipPath={`url(#${lens})`} />
        })}
        {labels &&
          marks
            .filter((k) => k.major)
            .map((k) => (
              <text
                key={`w${k.m}`}
                x={k.x}
                y={78}
                textAnchor="middle"
                fill="#fff"
                fillOpacity={Math.min(1, 0.62 + k.swell * 0.4) * k.edge}
                style={{ fontWeight: 600, fontSize: 11 + k.swell * 2, fontFamily: '-apple-system, BlinkMacSystemFont, "Inter Variable", sans-serif', fontVariantNumeric: "tabular-nums" }}
              >
                {word(k.m)}
              </text>
            ))}
      </svg>
    </div>
  )
}
