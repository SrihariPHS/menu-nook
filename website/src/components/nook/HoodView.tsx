import { createContext, useContext, useLayoutEffect, useRef, type CSSProperties, type HTMLAttributes, type ReactNode } from "react"
import type { MotionValue } from "motion/react"
import { contentOpacity, hoodAt, hoodPath, shade, type Opening } from "@/nook/hood"
import { cn } from "@/lib/utils"

type Ctx = { progress: MotionValue<number>; opening: Opening }
const HoodCtx = createContext<Ctx | null>(null)

export type HoodSizes = {
  restW: MotionValue<number>
  restH: MotionValue<number>
  openW: MotionValue<number>
  openH: MotionValue<number>
}

/** Nook's three closed looks: the notch itself, a Dynamic Island pill, and a small camera dot. */
export type Shape = "notch" | "island" | "dot"

type Props = {
  progress: MotionValue<number>
  sizes: HoodSizes
  opening?: Opening
  shape?: Shape
  /** How far below the top edge a floating island or dot sits. */
  inset?: number
  /** How clear the glass gets at its foot, 0 to 1 (Nook's default is 0.6). */
  clear?: number
  blur?: number
  /** For phones: an island cut by its corner radius rather than a path, with its page on its own layer, so moving it draws nothing again. */
  light?: boolean
  children?: ReactNode
  className?: string
  style?: CSSProperties
} & Omit<HTMLAttributes<HTMLDivElement>, "children" | "className" | "style">

/**
 * Nook's notch on the web: the outline from HoodShape, black at the camera easing into clear glass
 * over whatever is behind it. Every frame comes from one progress value, as NotchHost does, and the
 * glass is only ever as big as the hood, so a closed notch blurs a few pixels, not a screenful.
 */
export function HoodView({ progress, sizes, opening = "pour", shape = "notch", inset = 0, clear = 0.6, blur = 22, light = false, children, className, style, ...rest }: Props) {
  const glass = useRef<HTMLDivElement>(null)
  const tint = useRef<HTMLDivElement>(null)
  const floating = shape !== "notch"
  const round = light && floating

  useLayoutEffect(() => {
    let raf = 0
    const draw = () => {
      raf = 0
      const g = glass.current
      const s = tint.current
      if (!g || !s) return
      const restH = sizes.restH.get()
      const p = progress.get()
      const h = hoodAt(p, { width: sizes.restW.get(), height: restH }, { width: sizes.openW.get(), height: sizes.openH.get() }, floating ? "bloom" : opening)
      // A floating island is round at rest (a pill, or a circle for the dot) and opens into a rounded slab.
      if (floating) h.radius = Math.min(h.height / 2, restH / 2 + (30 - restH / 2) * Math.min(1, p))
      const pad = floating ? 0 : Math.min(h.flare, h.height * 0.45)
      const w = h.width + pad * 2
      const ht = h.height + (floating ? 0 : h.sag) + (round ? 0 : 1)
      g.style.width = `${w}px`
      g.style.height = `${ht}px`
      g.style.top = `${inset}px`
      const d = round ? "none" : `path("${hoodPath(h, w / 2, 0, floating)}")`
      g.style.clipPath = d
      g.style.setProperty("-webkit-clip-path", d)
      g.style.borderRadius = round ? `${h.radius}px` : ""
      g.style.overflow = round ? "hidden" : ""
      s.style.background = floating ? islandShade(clear * Math.min(1, Math.max(0, p) * 2.5)) : shade(restH, h.height, clear)
      g.style.visibility = h.width < 1 ? "hidden" : "visible"
    }
    const schedule = () => {
      if (!raf) raf = requestAnimationFrame(draw)
    }
    draw()
    const offs = [progress, sizes.restW, sizes.restH, sizes.openW, sizes.openH].map((v) => v.on("change", schedule))
    return () => {
      cancelAnimationFrame(raf)
      offs.forEach((o) => o())
    }
  }, [progress, sizes, opening, floating, round, inset, clear])

  return (
    <HoodCtx.Provider value={{ progress, opening }}>
      <div
        ref={glass}
        {...rest}
        className={cn("absolute left-1/2 isolate -translate-x-1/2", className)}
        style={{
          // blur 0: no backdrop filter at all. Under a scaled parent, browsers blur the whole box and ignore the clip.
          ...(blur > 0 ? { backdropFilter: `blur(${blur}px) saturate(1.5)`, WebkitBackdropFilter: `blur(${blur}px) saturate(1.5)` } : {}),
          ...style,
        }}
      >
        <div ref={tint} aria-hidden className="absolute inset-0" />
        {children}
      </div>
    </HoodCtx.Provider>
  )
}

/** An island has no camera seam to hide: black at the top, easing into clear glass as it opens. Closed, it is all black. */
const islandShade = (clear: number) =>
  `linear-gradient(to bottom, rgb(0 0 0 / 1) 0px, rgb(0 0 0 / 1) 30px, rgb(0 0 0 / ${(1 - clear * 0.45).toFixed(2)}) 55%, rgb(0 0 0 / ${(1 - clear * 0.85).toFixed(2)}) 100%)`

export function useHood() {
  const ctx = useContext(HoodCtx)
  if (!ctx) throw new Error("useHood outside a HoodView")
  return ctx
}

/** Parts come into focus one after another as the hood pours (Hood.contentOpacity). */
export function Appear({ order = 0, children, className, style }: { order?: number; children: ReactNode; className?: string; style?: CSSProperties }) {
  const { progress, opening } = useHood()
  const ref = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    const set = (v: number) => {
      const el = ref.current
      if (!el) return
      const o = contentOpacity(v, order, opening)
      el.style.opacity = String(o)
      el.style.visibility = o < 0.01 ? "hidden" : "visible"
      el.style.pointerEvents = o < 0.6 ? "none" : ""
    }
    set(progress.get())
    return progress.on("change", set)
  }, [progress, order, opening])
  return (
    <div ref={ref} className={className} style={style}>
      {children}
    </div>
  )
}
