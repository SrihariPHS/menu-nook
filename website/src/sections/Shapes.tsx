import { useEffect, useRef, useState } from "react"
import { AnimatePresence, motion, useInView, useReducedMotion } from "motion/react"
import { Check, Pause, Play } from "lucide-react"
import { useAutoplay } from "@/components/site/useAutoplay"
import { Tabs, TabsList, TabsTrigger } from "@/components/motion/tabs"
import { StretchSwitch } from "@/components/ui/stretch-switch"
import { LiveChip, useLiveItems } from "@/components/nook/Live"
import { Reveal } from "@/components/site/Reveal"
import { wallpaper } from "@/components/site/MiniNook"
import { nook, useNook, type LiveKind, type LiveSide, type LiveStyle } from "@/nook/store"
import { cn } from "@/lib/utils"

type Shape = "notch" | "island" | "dot"
const shapes: { shape: Shape; title: string; body: string }[] = [
  { shape: "notch", title: "The notch, put to use", body: "On a MacBook, the gap in the screen becomes the way in. A timer's ring sits on one side of the camera and the time left on the other." },
  { shape: "island", title: "An island", body: "On a display without a notch, Nook is a small pill at the top of the screen. Everything opens from it the same way." },
  { shape: "dot", title: "Or just a dot", body: "Rather see less? A dot by the camera, which widens only while something is running. Point at this one." },
]

const kinds: { kind: LiveKind; label: string }[] = [
  { kind: "timer", label: "Timers" },
  { kind: "music", label: "Music" },
  { kind: "battery", label: "Battery" },
]

/** Notch, island or dot: three ways to sit at the top of the screen, and the page's own notch can be any of them. */
export function Shapes() {
  const section = useRef<HTMLElement>(null)
  const inView = useInView(section, { amount: 0.25 })
  useEffect(() => {
    nook.set({ demo: inView })
  }, [inView])
  const current = useNook((s) => s.shape) ?? "island"
  const live = useNook((s) => s.live)
  const setLive = (patch: Partial<typeof live>) => nook.set((st) => ({ live: { ...st.live, ...patch } }))

  // While the cards are on screen, the page's own notch becomes each shape in turn, three seconds each,
  // until you choose one. Scroll past without choosing and it goes back to how it was.
  const cards = useRef<HTMLDivElement>(null)
  const cardsInView = useInView(cards, { amount: 0.45 })
  const before = useRef(nook.get().shape)
  const shown = useRef(false)
  const auto = useAutoplay(
    shapes.map((x) => x.shape),
    current,
    (shape) => {
      shown.current = true
      nook.set({ shape })
    },
    cards,
    3000,
  )
  useEffect(() => {
    if (!cardsInView && auto.playing && shown.current) {
      nook.set({ shape: before.current })
      shown.current = false
    }
  }, [cardsInView, auto.playing])
  // "Show them" plays through too, with its own pill, until you choose a style.
  const styleAuto = useAutoplay<LiveStyle>(["notch", "pills", "dots"], live.style, (style) => setLive({ style }), cards, 3000)
  const choose = (shape: Shape) => {
    auto.stop()
    nook.set({ shape })
  }

  return (
    <section ref={section} id="shapes" className="relative px-6 py-[14vh] text-white">
      <div className="mx-auto max-w-[1240px]">
        <Reveal className="mx-auto max-w-[720px] text-center">
          <h2 className="display text-[clamp(40px,5.4vw,80px)]">A notch, an island, or a dot.</h2>
          <p className="lede mx-auto mt-4 max-w-[560px] text-white/85">Most people would rather not see the notch. Nook makes it the way in, and keeps what's running beside the camera while it's closed.</p>
        </Reveal>

        <div ref={cards} className="mt-14 grid gap-5 md:grid-cols-3">
          {shapes.map((s, i) => {
            const on = current === s.shape
            return (
              <Reveal key={s.shape} delay={i * 0.08} className="flex flex-col">
                {/* The whole card chooses it; the button is the same choice for the keyboard. */}
                <div
                  onClick={() => choose(s.shape)}
                  className={cn(
                    "group flex flex-1 cursor-pointer flex-col rounded-[30px] bg-white/[0.12] p-3 shadow-[inset_0_0_0_0.5px_rgb(255_255_255/0.3)] backdrop-blur-xl transition-[background-color,box-shadow] duration-300 hover:bg-white/[0.16]",
                    on && "shadow-[inset_0_0_0_2px_rgb(255_255_255/0.85)]",
                  )}
                >
                  <Bezel shape={s.shape} />
                  <div className="flex flex-1 flex-col px-3 pb-2 pt-5">
                    <h3 className="ui text-[19px] font-semibold tracking-[-0.01em]">{s.title}</h3>
                    <p className="mb-5 mt-2 text-[14.5px] leading-relaxed text-white/80">{s.body}</p>
                    <button
                      type="button"
                      onClick={(e) => {
                        e.stopPropagation()
                        choose(s.shape)
                      }}
                      aria-pressed={on}
                      className={cn("ui mt-auto flex h-9 w-fit items-center gap-1.5 rounded-full px-4 text-[13px] font-semibold transition-colors", on ? "bg-white text-black" : "bg-white/15 hover:bg-white/25")}
                    >
                      <AnimatePresence mode="popLayout" initial={false}>
                        <motion.span key={on ? "on" : "off"} initial={{ opacity: 0, filter: "blur(4px)" }} animate={{ opacity: 1, filter: "blur(0px)" }} exit={{ opacity: 0 }} className="flex items-center gap-1.5">
                          {on ? (
                            <>
                              <Check size={14} strokeWidth={3} /> On this page
                            </>
                          ) : (
                            "Try it on this page"
                          )}
                        </motion.span>
                      </AnimatePresence>
                    </button>
                  </div>
                </div>
                {/* How long until the next shape: fills on the one showing now. */}
                <div aria-hidden className="mx-auto mt-3 h-[5px] w-14 overflow-hidden rounded-full bg-white/20">
                  {on && auto.playing && <motion.div className="h-full origin-left rounded-full bg-white/85" style={{ scaleX: auto.progress }} />}
                  {on && !auto.playing && <div className="h-full rounded-full bg-white/85" />}
                </div>
              </Reveal>
            )
          })}
        </div>
        <div className="mt-2 flex justify-center">
          <button type="button" onClick={() => { auto.toggle(); if (auto.playing === styleAuto.playing) styleAuto.toggle() }} className="ui flex h-8 items-center gap-1.5 rounded-full px-3 text-[13px] font-semibold text-white/80 transition-colors hover:bg-white/10 hover:text-white">
            {auto.playing ? <Pause size={13} strokeWidth={2.6} /> : <Play size={13} strokeWidth={2.6} />}
            {auto.playing ? "Pause" : "Show each in turn"}
          </button>
        </div>

        <Reveal delay={0.1}>
          <div className="ui mt-5 grid items-center gap-x-10 gap-y-5 rounded-[30px] bg-white/[0.12] px-6 py-5 shadow-[inset_0_0_0_0.5px_rgb(255_255_255/0.3)] backdrop-blur-xl lg:grid-cols-[auto_auto_1fr]">
            <div className="flex flex-wrap items-center gap-3">
              <span className="text-[14px] font-semibold">Show them</span>
              <div className="flex flex-col items-center gap-2">
                <Tabs<LiveStyle> variant="segment" value={live.style} onValueChange={(v) => { styleAuto.stop(); setLive({ style: v }) }}>
                  <TabsList>
                    <TabsTrigger value="notch">In it</TabsTrigger>
                    <TabsTrigger value="pills">As pills</TabsTrigger>
                    <TabsTrigger value="dots">As dots</TabsTrigger>
                  </TabsList>
                </Tabs>
                {/* How long until the next style. */}
                <div aria-hidden className="h-[4px] w-12 overflow-hidden rounded-full bg-white/20">
                  {styleAuto.playing ? <motion.div className="h-full origin-left rounded-full bg-white/85" style={{ scaleX: styleAuto.progress }} /> : <div className="h-full rounded-full bg-white/85" />}
                </div>
              </div>
            </div>
            <div className={cn("flex flex-wrap items-center gap-3 transition-opacity", live.style === "notch" && "pointer-events-none opacity-40")}>
              <span className="text-[14px] font-semibold">Side</span>
              <Tabs<LiveSide> variant="segment" value={live.side} onValueChange={(v) => setLive({ side: v })}>
                <TabsList>
                  <TabsTrigger value="left">Left</TabsTrigger>
                  <TabsTrigger value="right">Right</TabsTrigger>
                  <TabsTrigger value="below">Below</TabsTrigger>
                </TabsList>
              </Tabs>
            </div>
            <div className="grid grid-cols-3 gap-x-6 gap-y-3 lg:justify-self-end">
              {kinds.map((k) => (
                <StretchSwitch key={k.kind} label={<span className="text-[14px] font-semibold text-white">{k.label}</span>} checked={live.kinds[k.kind]} onChange={(v) => setLive({ kinds: { ...live.kinds, [k.kind]: v } })} />
              ))}
            </div>
          </div>
        </Reveal>
      </div>
    </section>
  )
}

/** The top of a screen, close up: the camera, and what Nook keeps beside it. */
function Bezel({ shape }: { shape: Shape }) {
  const box = useRef<HTMLDivElement>(null)
  const units = 300
  const [scale, setScale] = useState(1.2)
  const [over, setOver] = useState(false)
  const reduce = useReducedMotion()
  useEffect(() => {
    const el = box.current
    if (!el) return
    const ro = new ResizeObserver(() => setScale(el.offsetWidth / units))
    ro.observe(el)
    return () => ro.disconnect()
  }, [])
  const items = useLiveItems(true)
  const live = useNook((s) => s.live)
  // A dot stays a dot until something needs room: here, until you point at it.
  const quiet = shape === "dot" && !over
  const lead = live.style === "notch" && !quiet ? items[0] : undefined
  const wing = lead ? lead.trailWidth * 0.8 + 12 : 0
  const g = shape === "notch" ? { w: 110, h: 26, top: 0, r: "0 0 10px 10px" } : shape === "island" ? { w: 84, h: 22, top: 5, r: "999px" } : { w: 20, h: 20, top: 6, r: "999px" }
  const spring = reduce ? { duration: 0.15 } : ({ type: "spring", visualDuration: 0.5, bounce: 0.2 } as const)

  return (
    <div ref={box} onPointerEnter={() => setOver(true)} onPointerLeave={() => setOver(false)} className="relative overflow-hidden rounded-[20px]" style={{ height: 74 * scale, background: wallpaper }}>
      <div className="absolute left-0 top-0 origin-top-left" style={{ width: units, transform: `scale(${scale})` }}>
        <div className="ui flex h-[22px] items-center justify-between px-2.5 text-[7.5px] font-semibold text-white/90">
          <span className="flex gap-2.5">
            <span>Finder</span>
            <span className="font-medium">File</span>
          </span>
          <span className="tabular">{new Date().toLocaleTimeString([], { hour: "numeric", minute: "2-digit" })}</span>
        </div>
        <div className="absolute inset-x-0 top-0 flex justify-center">
          <div className="relative">
            <motion.div
              className="relative flex items-center justify-between bg-black px-1.5"
              initial={false}
              animate={{ width: g.w + wing * 2, height: g.h, marginTop: g.top, borderRadius: g.r }}
              transition={spring}
            >
              {shape === "notch" &&
                (["left", "right"] as const).map((side) => (
                  <span
                    key={side}
                    className="absolute top-0 size-[8px]"
                    style={side === "left" ? { left: -8, background: "radial-gradient(circle at 0 100%, transparent 8px, #000 8.5px)" } : { right: -8, background: "radial-gradient(circle at 100% 100%, transparent 8px, #000 8.5px)" }}
                  />
                ))}
              <span className="absolute left-1/2 top-1/2 size-[6px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[#12151e] shadow-[inset_0_0_0_1.2px_#212736]" />
              <AnimatePresence mode="popLayout">
                {lead && (
                  <motion.span key={`l-${lead.kind}`} initial={{ opacity: 0, scale: 0.4 }} animate={{ opacity: 1, scale: 0.72 }} exit={{ opacity: 0, scale: 0.4 }} className="ui grid origin-left place-items-center text-[13px] font-semibold text-white">
                    {lead.lead}
                  </motion.span>
                )}
              </AnimatePresence>
              <AnimatePresence mode="popLayout">
                {lead && (
                  <motion.span key={`t-${lead.kind}`} initial={{ opacity: 0, filter: "blur(3px)" }} animate={{ opacity: 1, filter: "blur(0px)" }} exit={{ opacity: 0 }} className="ui flex origin-right scale-[0.72] items-center justify-end whitespace-nowrap text-[13px] font-semibold text-white">
                    {lead.trail}
                  </motion.span>
                )}
              </AnimatePresence>
            </motion.div>
            <div
              className={cn("absolute flex scale-[0.66] items-center gap-1.5", live.side === "below" && "left-1/2 -translate-x-1/2")}
              style={
                live.side === "below"
                  ? { top: g.top + g.h + 3, transformOrigin: "top center" }
                  : live.side === "right"
                    ? { left: "calc(100% + 3px)", top: g.top + g.h / 2 - 15, transformOrigin: "left center" }
                    : { right: "calc(100% + 3px)", top: g.top + g.h / 2 - 15, flexDirection: "row-reverse", transformOrigin: "right center" }
              }
            >
              <AnimatePresence>
                {(live.style === "notch" || quiet ? [] : items).map((it) => (
                  <LiveChip key={it.kind} item={it} style={live.style === "pills" ? "pills" : "dots"} />
                ))}
              </AnimatePresence>
            </div>
          </div>
        </div>
      </div>
    </div>
  )
}
