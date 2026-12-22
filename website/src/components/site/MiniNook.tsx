import { createContext, useContext, useEffect, useId, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from "react"
import { AnimatePresence, LayoutGroup, animate, motion, useInView, useMotionValue, useReducedMotion, useTransform } from "motion/react"
import { HoodView, Appear, type Shape } from "@/components/nook/HoodView"
import { HomePage } from "@/components/nook/HomePage"
import { BookPage, ClipboardPage, MusicPage, PlanPage, TimerPage } from "@/components/nook/ToolPages"
import { TypePage } from "@/components/nook/TypePage"
import { Strip } from "@/components/nook/Strip"
import { PageBox, PageNav } from "@/components/nook/kit"
import { ReaderHost } from "@/components/nook/Reader"
import { pageWidth } from "@/components/nook/NotchNav"
import { contentOpacity } from "@/nook/hood"
import type { Answer } from "@/nook/find"
import type { Page } from "@/nook/store"
import { cn } from "@/lib/utils"

/** A Mac's wallpaper, bright enough that the black of the notch and the glass of the hood both show. */
export const wallpaper =
  "radial-gradient(55% 45% at 18% 88%, rgb(255 210 186 / 0.95), transparent 70%), radial-gradient(45% 40% at 86% 72%, rgb(196 214 255 / 0.9), transparent 70%), radial-gradient(40% 30% at 60% 30%, rgb(255 255 255 / 0.35), transparent 70%), linear-gradient(172deg, #4a6fb0 0%, #8ea9d8 46%, #ebcdbd 100%)"

type Props = {
  page: Page
  onPage: (p: Page) => void
  query?: string
  onQuery?: (q: string) => void
  onGo?: (a: Answer) => void
  shape?: Shape
  className?: string
  /** A page that isn't one of the strip's: drawn in the hood instead of `page`. */
  extra?: { key: string; width: number; node: ReactNode }
  /** Something that isn't in the notch at all (a window, Flick's pill): the hood closes and this shows on the screen. */
  away?: { key: string; node: ReactNode } | null
  /** The screen's least height, in design points: one height for every page, so switching doesn't move the page around it. */
  minScreen?: number
}

const DESIGN = 1040

/** The screen inside the frame: its size in design points and how much it's scaled, for things dragged across it. */
export const Screen = createContext({ width: DESIGN, height: 470, scale: 1, compact: false, visible: true })
export const useScreen = () => useContext(Screen)

/**
 * A Mac with Nook open on it: the same pages, the same hood and the same strip as the notch at the top
 * of this page, working, in a frame you can see. It pours open the first time it comes into view.
 */
export function MiniNook({ page, onPage, query, onQuery, onGo, shape = "notch", className, extra, away, minScreen }: Props) {
  const outer = useRef<HTMLDivElement>(null)
  const [room, setRoom] = useState(DESIGN)
  useLayoutEffect(() => {
    const el = outer.current
    if (!el) return
    const ro = new ResizeObserver(() => setRoom(el.offsetWidth))
    ro.observe(el)
    setRoom(el.offsetWidth)
    return () => ro.disconnect()
  }, [])
  // The bezel takes 7 points a side; everything inside is drawn at its own size and scaled to fit.
  const inner = Math.max(200, room - 14)
  const compact = inner < 620
  const design = compact ? inner : DESIGN
  const scale = compact ? 1 : inner / DESIGN
  const pw = compact ? Math.min(design - 20, 480) : Math.min(extra ? extra.width : pageWidth[page], design - 40)

  const reduce = useReducedMotion()
  const inView = useInView(outer, { once: true, amount: 0.4 })
  const visible = useInView(outer)
  const [reading, setReading] = useState(false)
  const closed = reading || !!away
  const progress = useMotionValue(0)
  const restW = useMotionValue(shape === "notch" ? 204 : 148)
  const restH = useMotionValue(shape === "notch" ? 38 : 34)
  const openW = useMotionValue(pw)
  const openH = useMotionValue(300)
  const sizes = useMemo(() => ({ restW, restH, openW, openH }), [restW, restH, openW, openH])
  const [height, setHeight] = useState(300)

  // Opens when it comes into view; steps aside while a book is open, and comes back after.
  useEffect(() => {
    if (!inView) return
    if (closed) {
      const a = animate(progress, 0, reduce ? { duration: 0.12 } : { type: "spring", visualDuration: 0.34, bounce: 0 })
      return () => a.stop()
    }
    const t = window.setTimeout(() => animate(progress, 1, reduce ? { duration: 0.2 } : { type: "spring", visualDuration: 0.64, bounce: 0.04 }), 180)
    return () => clearTimeout(t)
  }, [inView, closed, progress, reduce])
  useEffect(() => {
    animate(openW, pw, reduce ? { duration: 0 } : { type: "spring", visualDuration: 0.46, bounce: 0.06 })
  }, [pw, openW, reduce])

  const content = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    const el = content.current
    if (!el) return
    const ro = new ResizeObserver(() => {
      const h = el.offsetHeight
      if (h < 20) return
      setHeight(h)
      animate(openH, h, reduce ? { duration: 0 } : { type: "spring", visualDuration: 0.46, bounce: 0.06 })
    })
    ro.observe(el)
    return () => ro.disconnect()
  }, [openH, reduce])

  const stripO = useTransform(progress, (p) => contentOpacity(p, 3))
  const stripY = useTransform(stripO, (o) => (1 - o) * -14)
  const stripH = compact ? 60 : 74
  // The screen keeps the height it last needed while the hood is closed, so a window doesn't make it jump.
  const screenH = Math.max(compact ? 440 : 470, minScreen ?? 0, height + 14 + stripH + 50)
  const group = useId()
  const floating = shape !== "notch"

  return (
    <div ref={outer} className={cn("w-full min-w-0", className)}>
      <div className="w-full rounded-[26px] bg-[#0d0e12] p-[7px] shadow-[0_50px_90px_-40px_rgb(15_25_50/0.65),inset_0_0_0_1px_rgb(255_255_255/0.08)]">
        <div className="relative overflow-hidden rounded-[19px] transition-[height] duration-500 ease-[cubic-bezier(.2,.8,.2,1)]" style={{ height: screenH * scale, background: wallpaper }}>
          <div className="absolute left-0 top-0 origin-top-left" style={{ width: design, height: screenH, transform: `scale(${scale})` }}>
            <Screen.Provider value={{ width: design, height: screenH, scale, compact, visible }}>
            <ReaderHost contained onReading={setReading}>
              <div className="ui flex h-[30px] items-center justify-between px-4 text-[12px] font-semibold text-white/90">
                <span className="flex gap-4">
                  <span>Finder</span>
                  <span className="font-medium">File</span>
                  <span className="font-medium">Edit</span>
                </span>
                {!compact && <span className="font-medium">{new Date().toLocaleDateString([], { weekday: "short", day: "numeric", month: "short" })}</span>}
              </div>
              <div className="dark absolute inset-x-0 top-0 h-0">
                <HoodView progress={progress} sizes={sizes} shape={shape} inset={floating ? 6 : 0} clear={0.35} blur={0}>
                  <Appear order={0} className="absolute left-1/2 top-0 -translate-x-1/2" style={{ width: pw }}>
                    <PageNav.Provider value={onPage}>
                    <PageBox.Provider value={{ width: pw, compact }}>
                      <LayoutGroup id={group}>
                        <div ref={content}>
                          <AnimatePresence mode="popLayout" initial={false}>
                            <motion.div key={extra?.key ?? page} initial={{ opacity: 0, filter: "blur(6px)" }} animate={{ opacity: 1, filter: "blur(0px)", transition: { duration: 0.22, delay: 0.06 } }} exit={{ opacity: 0, transition: { duration: 0.1 } }}>
                              {extra ? extra.node : <Page page={page} query={query} onQuery={onQuery} onGo={onGo} onBack={() => onPage("home")} />}
                            </motion.div>
                          </AnimatePresence>
                        </div>
                      </LayoutGroup>
                    </PageBox.Provider>
                    </PageNav.Provider>
                  </Appear>
                </HoodView>
                <motion.div className="absolute left-1/2 -translate-x-1/2 transition-[top] duration-500 ease-[cubic-bezier(.2,.8,.2,1)]" style={{ top: (floating ? 6 : 0) + height + 14, opacity: stripO, y: stripY }}>
                  <LayoutGroup id={`${group}-strip`}>
                    <FitWidth room={design - 16}>
                      <Strip page={page} compact={compact} id={`${group}-strip`} onPick={onPage} />
                    </FitWidth>
                  </LayoutGroup>
                </motion.div>
              </div>
              <AnimatePresence>
                {away && (
                  <motion.div
                    key={away.key}
                    className="dark absolute inset-0 top-[30px]"
                    initial={reduce ? { opacity: 0 } : { opacity: 0, scale: 0.94, filter: "blur(8px)" }}
                    animate={{ opacity: 1, scale: 1, filter: "blur(0px)", transitionEnd: { filter: "none" } }}
                    exit={reduce ? { opacity: 0 } : { opacity: 0, scale: 0.96, filter: "blur(6px)", transition: { duration: 0.18 } }}
                    transition={reduce ? { duration: 0.2 } : { type: "spring", visualDuration: 0.4, bounce: 0.12, delay: 0.12 }}
                    style={{ transformOrigin: "50% 0%" }}
                  >
                    {away.node}
                  </motion.div>
                )}
              </AnimatePresence>
            </ReaderHost>
            </Screen.Provider>
          </div>
        </div>
      </div>
    </div>
  )
}

/** Shrinks what it holds to fit the room, when the screen is narrower than the strip (a phone). */
function FitWidth({ room, children }: { room: number; children: ReactNode }) {
  const box = useRef<HTMLDivElement>(null)
  const [k, setK] = useState(1)
  useLayoutEffect(() => {
    const el = box.current
    if (!el) return
    const ro = new ResizeObserver(() => setK(Math.min(1, room / Math.max(1, el.scrollWidth))))
    ro.observe(el)
    return () => ro.disconnect()
  }, [room])
  return (
    <div ref={box} className="w-max origin-top" style={{ transform: k < 1 ? `scale(${k})` : undefined }}>
      {children}
    </div>
  )
}

function Page({ page, query, onQuery, onGo, onBack }: { page: Page; query?: string; onQuery?: (q: string) => void; onGo?: (a: Answer) => void; onBack: () => void }) {
  switch (page) {
    case "home": return <HomePage />
    case "timer": return <TimerPage />
    case "plan": return <PlanPage />
    case "clipboard": return <ClipboardPage />
    case "book": return <BookPage />
    case "music": return <MusicPage />
    case "type": return <TypePage autoFocus={false} query={query ?? ""} onQuery={onQuery ?? (() => {})} onGo={onGo} onBack={onBack} />
  }
}
