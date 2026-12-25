import { memo, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from "react"
import { AnimatePresence, animate, motion, useMotionValue, useReducedMotion, useScroll, useTransform, type MotionValue } from "motion/react"
import { ArrowDownToLine } from "lucide-react"
import { contentOpacity, hoodAt, springs } from "@/nook/hood"
import { nook, useNook, type Page } from "@/nook/store"
import { Appear, HoodView, drawnAt, type Shape } from "./HoodView"
import { HomePage } from "./HomePage"
import { BookPage, ClipboardPage, MusicPage, PlanPage, TimerPage } from "./ToolPages"
import { TypePage } from "./TypePage"
import { Strip, stripTools } from "./Strip"
import { LiveChip, chipWidth, useLiveItems } from "./Live"
import { PageBox } from "./kit"
import { calm } from "@/nook/calm"
import { cn } from "@/lib/utils"

export const pageWidth: Record<Page, number> = { home: 1010, timer: 670, plan: 708, clipboard: 680, book: 534, music: 520, type: 700 }

export const NookPage = memo(function NookPage({ page, onDone, autoFocus }: { page: Page; onDone?: () => void; autoFocus?: boolean }) {
  switch (page) {
    case "home": return <HomePage />
    case "timer": return <TimerPage />
    case "plan": return <PlanPage />
    case "clipboard": return <ClipboardPage />
    case "book": return <BookPage />
    case "music": return <MusicPage />
    case "type": return <TypePage onDone={onDone} autoFocus={autoFocus} />
  }
})

export function useViewport() {
  const [v, set] = useState(() => ({ width: window.innerWidth, height: window.innerHeight }))
  useEffect(() => {
    // A phone's address bar coming and going changes only the height, and mid-scroll: nothing should move for it.
    const on = () =>
      set((v) => {
        const width = window.innerWidth
        const height = window.innerHeight
        const bar = width === v.width && Math.abs(height - v.height) < 160 && matchMedia("(pointer: coarse)").matches
        return bar ? v : { width, height }
      })
    window.addEventListener("resize", on)
    return () => window.removeEventListener("resize", on)
  }, [])
  return v
}

const typingTarget = (t: EventTarget | null) => t instanceof HTMLElement && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName))

/**
 * The page's own notch. At the top of the page it hangs open on Home; scrolling drains it into the
 * camera, where it stays. Point at it and it pours open again, wherever you are.
 */
export function NotchNav() {
  const { width: vw, height: vh } = useViewport()
  const compact = vw < 760
  const reduce = useReducedMotion()
  const page = useNook((s) => s.page)
  const pinned = useNook((s) => s.pinned)
  const stage = useNook((s) => s.stage)
  const query = useNook((s) => s.query)
  const live = useNook((s) => s.live)
  const demo = useNook((s) => s.demo)
  const items = useLiveItems(demo)

  const [hover, setHover] = useState(false)
  const [tapped, setTapped] = useState(false)
  const [heroOpen, setHeroOpen] = useState(true)
  const leaveTimer = useRef(0)
  const root = useRef<HTMLDivElement>(null)

  // Sizes.
  const chosen = useNook((s) => s.shape)
  const shape: Shape = chosen ?? "island"
  const floating = shape !== "notch"
  const cam = shape === "notch" ? { w: compact ? 150 : 204, h: 38 } : shape === "island" ? { w: compact ? 124 : 148, h: 34 } : { w: 34, h: 34 }
  const inset = floating ? (compact ? 8 : 6) : 0
  const lead = live.style === "notch" ? items[0] : undefined
  // On a phone it stays between the two buttons, whatever it has to say.
  const wing = lead ? Math.min(lead.trailWidth + 18, compact ? (vw - 100 - cam.w) / 2 : Infinity) : 0
  // There is no room for pills beside the camera on a phone, so they go under it.
  const side = compact && live.style === "pills" ? "below" : live.side
  const pageW = compact ? Math.min(vw - 16, 480) : Math.min(pageWidth[page], vw - 48)

  const restW = useMotionValue(cam.w)
  const restH = useMotionValue(cam.h)
  const openW = useMotionValue(pageW)
  const openH = useMotionValue(270)
  const sizes = useMemo(() => ({ restW, restH, openW, openH }), [restW, restH, openW, openH])

  useEffect(() => {
    const c = reduce ? { duration: 0.15 } : springs.bloom
    animate(restW, cam.w + wing * 2, c)
    animate(restH, cam.h, c)
  }, [cam.w, cam.h, wing, restW, restH, reduce])
  useEffect(() => {
    animate(openW, pageW, reduce ? { duration: 0 } : springs.page)
  }, [pageW, openW, reduce])

  // Measure the page so the hood fits it (PageRoot).
  const content = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    const el = content.current
    if (!el) return
    const ro = new ResizeObserver(() => {
      const h = el.offsetHeight
      if (h > 20) animate(openH, h, reduce ? { duration: 0 } : springs.page)
    })
    ro.observe(el)
    return () => ro.disconnect()
  }, [openH, reduce])

  // Two ways open: the hero (scroll-driven, scrubbed) and you (springs).
  const intro = useMotionValue(0)
  const scrollOpen = useMotionValue(1)
  const userP = useMotionValue(0)
  const { scrollY } = useScroll()
  useEffect(() => {
    // Once the lettering has arrived and the page has settled, so nothing else wants the same frames.
    let t = 0
    let gone = false
    const ready = Promise.race([document.fonts?.ready, new Promise((r) => setTimeout(r, 900))])
    void ready.then(() => {
      if (gone) return
      intro.set(0.002) // the tiles are drawn now, while it still looks closed
      t = window.setTimeout(() => {
        calm(1100)
        animate(intro, 1, reduce ? { duration: 0.2 } : { type: "spring", visualDuration: 0.64, bounce: 0.04 })
      }, 380)
    })
    return () => {
      gone = true
      clearTimeout(t)
    }
  }, [intro, reduce])
  // On a phone the finger is too coarse to scrub it by: past the first bit of scrolling it closes by itself,
  // in the time the app takes, and it opens again back at the top.
  useEffect(() => {
    if (!compact) return
    let open: boolean | null = null
    let told = 0
    const on = (y: number) => {
      const next = y < (open ? 72 : 36)
      if (next === open) return
      const first = open === null
      open = next
      // Only told once it has finished moving: telling React costs a frame, and this is the frame that shows.
      window.clearTimeout(told)
      told = window.setTimeout(() => setHeroOpen(next), first ? 0 : 750)
      calm(900)
      if (first) scrollOpen.set(next ? 1 : 0)
      else animate(scrollOpen, next ? 1 : 0, reduce ? { duration: 0.15 } : { type: "spring", visualDuration: next ? 0.62 : 0.56, bounce: 0 })
    }
    on(scrollY.get())
    const off = scrollY.on("change", on)
    return () => {
      off()
      window.clearTimeout(told)
    }
  }, [compact, reduce, scrollY, scrollOpen])
  useEffect(() => {
    if (compact) return
    const on = (y: number) => {
      const v = 1 - Math.min(1, Math.max(0, (y - 24) / (vh * 0.5)))
      scrollOpen.set(v)
      setHeroOpen(v > 0.02)
    }
    on(scrollY.get())
    return scrollY.on("change", on)
  }, [compact, scrollY, scrollOpen, vh])
  const heroP = useTransform(() => Math.min(intro.get(), scrollOpen.get()))
  const progress = useTransform(() => Math.max(heroP.get(), userP.get()))

  const typing = page === "type" && query.length > 0
  const reading = useNook((s) => s.reading)
  const want = !reading && (hover || tapped || pinned || stage != null || typing)
  useEffect(() => {
    calm(900)
    // Motion.notchOpen with Pour, and Motion.notchClose: slow and damped to look at, and every value retargets.
    animate(userP, want ? 1 : 0, reduce ? { duration: 0.14 } : want ? { type: "spring", visualDuration: 0.64, bounce: 0.04 } : { type: "spring", visualDuration: 0.34, bounce: 0 })
  }, [want, userP, reduce])

  // On a phone the glass blurs only what a tap opens it over. At the top there is nothing behind it but sky.
  const [glass, setGlass] = useState(false)
  useEffect(() => {
    if (want) return setGlass(true)
    const t = window.setTimeout(() => setGlass(false), 600)
    return () => clearTimeout(t)
  }, [want])

  // A section that let go of the notch, while it is closed: back to Home for next time.
  useEffect(() => {
    if (stage == null && !want && !heroOpen) {
      const t = window.setTimeout(() => nook.get().stage == null && nook.set({ page: "home", query: "" }), 400)
      return () => clearTimeout(t)
    }
  }, [stage, want, heroOpen])
  useEffect(() => {
    if (stage) nook.set({ page: stage })
  }, [stage])

  const close = useCallback(() => {
    setHover(false)
    setTapped(false)
    nook.set({ pinned: false, query: "", page: "home" })
    ;(document.activeElement as HTMLElement | null)?.blur?.()
  }, [])

  // Pointing: in opens, out closes after a moment, unless you are typing or it is pinned.
  const pointer = () => matchMedia("(hover: hover) and (pointer: fine)").matches
  const enter = () => {
    window.clearTimeout(leaveTimer.current)
    if (pointer()) setHover(true)
  }
  const leave = () => {
    window.clearTimeout(leaveTimer.current)
    if (!pointer()) return
    leaveTimer.current = window.setTimeout(() => {
      setHover(false)
      setTapped(false)
    }, 320)
  }

  // A tap outside closes what a tap opened.
  useEffect(() => {
    if (!tapped) return
    const on = (e: PointerEvent) => {
      if (!root.current?.contains(e.target as Node)) setTapped(false)
    }
    document.addEventListener("pointerdown", on)
    return () => document.removeEventListener("pointerdown", on)
  }, [tapped])

  // One place to type: letters typed anywhere on the page go to the notch.
  useEffect(() => {
    const on = (e: KeyboardEvent) => {
      if (e.metaKey || e.ctrlKey || e.altKey || typingTarget(e.target)) return
      const open = progress.get() > 0.5
      if (e.key === "Escape" && open) {
        close()
        return
      }
      if (open && (e.key === "ArrowLeft" || e.key === "ArrowRight") && !(e.target instanceof HTMLElement && e.target.getAttribute("role") === "slider")) {
        const ids = stripTools.map((t) => t.id as Page)
        const i = Math.max(0, ids.indexOf(nook.get().page))
        nook.set({ page: ids[(i + (e.key === "ArrowRight" ? 1 : ids.length - 1)) % ids.length] })
        e.preventDefault()
        return
      }
      if (e.key.length === 1 && /[\p{L}\p{N}%:+\-*/.]/u.test(e.key)) {
        e.preventDefault()
        nook.set((s) => ({ page: "type", query: (s.page === "type" ? s.query : "") + e.key }))
        setTapped(true)
      }
    }
    window.addEventListener("keydown", on)
    return () => window.removeEventListener("keydown", on)
  }, [progress])

  // The strip and what beside the camera follow the hood.
  const stripTop = useTransform(() => inset + hoodAt(progress.get(), { width: restW.get(), height: restH.get() }, { width: openW.get(), height: openH.get() }, floating ? "bloom" : "pour").height + 12)
  const stripO = useTransform(progress, (p) => (compact ? drawnAt(p, contentOpacity(p, 3)) : contentOpacity(p, 3)))
  const stripY = useTransform(stripO, (o) => (1 - o) * -14)
  const stripAt = useTransform(() => stripTop.get() + stripY.get())
  const closedO = useTransform(progress, (p) => Math.max(0, 1 - p * 3.2))
  const camera = useTransform(progress, (p) => (p < 0.5 ? "auto" : "none"))

  const box = useMemo(() => ({ width: pageW, compact }), [pageW, compact])
  const others = lead ? items.slice(1) : items
  const [expanded, setExpanded] = useState<string | null>(null)
  // The links in the bar step aside when what's beside the camera needs their room.
  const row = live.style === "notch" || side !== "right" ? 0 : others.reduce((n, it) => n + chipWidth(it, live.style === "pills" ? "pills" : "dots") + 6, 8)
  const crowded = vw / 2 + cam.w / 2 + wing + row > vw - 450

  return (
    <div ref={root} className="dark" data-nook>
      <MenuBar compact={compact} height={38} closed={closedO} crowded={crowded} />
      <div className="fixed inset-x-0 top-0 z-50 h-0">
        <HoodView
          progress={progress}
          sizes={sizes}
          shape={shape}
          inset={inset}
          clear={0.5}
          light={compact}
          blur={compact ? (glass ? 16 : 0) : 22}
          onPointerEnter={enter}
          onPointerLeave={leave}
        >
          <motion.button
            type="button"
            aria-label={want || heroOpen ? "Nook is open" : "Open Nook"}
            aria-expanded={want || heroOpen}
            onClick={() => (pointer() ? setHover(true) : setTapped((v) => !v))}
            className="absolute left-1/2 z-10 -translate-x-1/2 rounded-b-[14px] outline-none focus-visible:ring-2 focus-visible:ring-white/70"
            style={{ top: 0, width: cam.w + wing * 2, height: cam.h, pointerEvents: camera, borderRadius: floating ? 999 : undefined }}
          />
          {/* Beside the camera, as part of the notch. */}
          <motion.div aria-hidden className="ui pointer-events-none absolute left-1/2 flex -translate-x-1/2 items-center justify-between px-3 text-[13px] font-semibold text-white" style={{ top: 0, height: cam.h, width: cam.w + wing * 2, opacity: closedO }}>
            <AnimatePresence mode="popLayout">
              {lead && (
                <motion.span key={`l-${lead.kind}`} initial={{ opacity: 0, scale: 0.6 }} animate={{ opacity: 1, scale: 1 }} exit={{ opacity: 0, scale: 0.6 }} className="grid place-items-center">
                  {lead.lead}
                </motion.span>
              )}
            </AnimatePresence>
            {!lead && <span />}
            <AnimatePresence mode="popLayout">
              {lead && (
                <motion.span key={`t-${lead.kind}`} initial={{ opacity: 0, filter: "blur(4px)" }} animate={{ opacity: 1, filter: "blur(0px)" }} exit={{ opacity: 0 }} className="flex max-w-[320px] items-center justify-end overflow-hidden whitespace-nowrap" style={{ width: Math.min(lead.trailWidth, wing - 18) }}>
                  {lead.trail}
                </motion.span>
              )}
            </AnimatePresence>
          </motion.div>
          <Appear order={0} className="absolute left-1/2 top-0 -translate-x-1/2" style={{ width: pageW, willChange: compact ? "opacity" : undefined }}>
            <PageBox.Provider value={box}>
              <div ref={content}>
                <AnimatePresence mode="popLayout" initial={false}>
                  <motion.div key={page} initial={{ opacity: 0 }} animate={{ opacity: 1, transition: { duration: 0.18, delay: 0.06 } }} exit={{ opacity: 0, transition: { duration: 0.1 } }}>
                    <NookPage page={page} onDone={close} autoFocus={page === "type" && stage !== "type"} />
                  </motion.div>
                </AnimatePresence>
              </div>
            </PageBox.Provider>
          </Appear>
        </HoodView>

        {/* Dots and pills sit beside the camera, outside the hood. */}
        <motion.div
          className={cn("absolute flex items-center gap-1.5", side === "below" ? "left-1/2 -translate-x-1/2" : "")}
          style={{
            opacity: closedO,
            top: side === "below" ? inset + cam.h + 6 : inset + (cam.h - 30) / 2,
            ...(side === "right" ? { left: `calc(50% + ${cam.w / 2 + wing + 8}px)` } : side === "left" ? { right: `calc(50% + ${cam.w / 2 + wing + 8}px)`, flexDirection: "row-reverse" } : {}),
          }}
        >
          <AnimatePresence>
            {(live.style === "notch" ? [] : others).map((it) => (
              <LiveChip key={it.kind} item={it} style={live.style === "pills" ? "pills" : "dots"} expanded={expanded === it.kind} onHover={(on) => setExpanded(on ? it.kind : null)} />
            ))}
          </AnimatePresence>
        </motion.div>

        <motion.div className="pointer-events-none absolute left-1/2 -translate-x-1/2" style={{ top: 0, opacity: stripO, y: stripAt, willChange: compact ? "transform, opacity" : undefined, visibility: useTransform(stripO, (o) => (o < (compact ? 0.001 : 0.01) ? "hidden" : "visible")) }}>
          <motion.div style={{ pointerEvents: useTransform(stripO, (o) => (o > 0.6 ? "auto" : "none")) }} onPointerEnter={enter} onPointerLeave={leave}>
            <Strip page={page} compact={compact} id="nav-strip" onPick={(p) => nook.set({ page: p, query: p === "type" ? nook.get().query : "" })} />
          </motion.div>
        </motion.div>
      </div>
    </div>
  )
}

/** The site's menu bar: no bar at all, just the name on the left and the way in on the right, on the sky. */
function MenuBar({ compact, height, closed, crowded }: { compact: boolean; height: number; closed: MotionValue<number>; crowded: boolean }) {
  const glass = "bg-white/[0.14] shadow-[inset_0_0_0_0.5px_rgb(255_255_255/0.28),0_8px_24px_-12px_rgb(20_30_60/0.35)] backdrop-blur-xl backdrop-saturate-150"
  return (
    <header className="ui pointer-events-none fixed inset-x-0 top-0 z-40 flex items-center justify-between px-3 text-white sm:px-5" style={{ height: compact ? 56 : height + 14 }}>
      <a href="#top" className={cn("pointer-events-auto flex h-9 items-center gap-2 rounded-full text-[15px] font-bold tracking-[-0.02em]", compact ? "w-9 justify-center" : "pl-2.5 pr-3.5", glass)} aria-label="Nook, back to the top">
        <Mark /> {!compact && "Nook"}
      </a>
      <nav className={cn("pointer-events-auto flex h-9 items-center gap-1 rounded-full p-1 text-[14px] font-semibold", glass)} aria-label="Sections">
        <AnimatePresence initial={false}>
          {!compact && !crowded && (
            <motion.span key="links" className="hidden overflow-hidden xl:block" initial={{ width: 0, opacity: 0 }} animate={{ width: "auto", opacity: 1 }} exit={{ width: 0, opacity: 0 }} transition={{ type: "spring", visualDuration: 0.34, bounce: 0 }}>
              <motion.span className="flex w-max items-center" style={{ opacity: closed, pointerEvents: useTransform(closed, (o) => (o > 0.5 ? "auto" : "none")) }}>
                <BarLink href="#tools">Tools</BarLink>
                <BarLink href="#shapes">Notch or island</BarLink>
                <BarLink href="#tour">Watch it work</BarLink>
              </motion.span>
            </motion.span>
          )}
        </AnimatePresence>
        <a href="#install" aria-label="Download Nook" className={cn("flex h-7 items-center gap-1.5 rounded-full bg-white text-[13px] font-semibold text-black transition-transform active:scale-95", compact ? "w-7 justify-center" : "px-3.5")}>
          <ArrowDownToLine size={14} strokeWidth={2.6} />
          {!compact && "Download"}
        </a>
      </nav>
    </header>
  )
}

function BarLink({ href, children }: { href: string; children: ReactNode }) {
  return (
    <a href={href} className="flex h-7 items-center rounded-full px-3 opacity-85 transition-[opacity,background-color] hover:bg-white/15 hover:opacity-100">
      {children}
    </a>
  )
}

/** Nook's mark: the notch, pouring. */
export function Mark({ size = 18 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden className="shrink-0">
      <rect x="1" y="1" width="22" height="22" rx="6.5" fill="currentColor" opacity="0.16" />
      <path d="M4 4h16c-1.6 0-2.4.7-2.4 2.2v5.3c0 3-1.9 4.6-5.6 5.3-3.7-.7-5.6-2.3-5.6-5.3V6.2C6.4 4.7 5.6 4 4 4Z" fill="currentColor" />
    </svg>
  )
}
