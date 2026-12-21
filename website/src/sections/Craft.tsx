import { useEffect, useRef, useState } from "react"
import { animate, useInView, useMotionValue, useMotionValueEvent, useReducedMotion } from "motion/react"
import { RotateCcw } from "lucide-react"
import { Tabs, TabsList, TabsTrigger } from "@/components/motion/tabs"
import { Reveal } from "@/components/site/Reveal"
import { wallpaper } from "@/components/site/MiniNook"
import { contentOpacity, hoodAt, hoodPath, type Opening } from "@/nook/hood"

const W = 640
const H = 330
const OPEN = { width: 560, height: 236 }

const facts = [
  { title: "Native, all the way down", body: "Swift 6, AppKit and SwiftUI. No web view and no Electron, so it starts at once and stays small." },
  { title: "Every move is a spring", body: "Click again halfway through and it turns around from where it is, instead of finishing first." },
  { title: "Checked frame by frame", body: "A script films the notch opening and the reader's zoom, and fails on a jump, a clip or a dropped frame." },
  { title: "A command for everything", body: "Each action has one, like nook timer 25m tea. Reads come back as JSON, for scripts and AI agents." },
]

/** How it opens: the pour, played at half speed when it comes into view, and again whenever you like. */
export function Craft() {
  const box = useRef<HTMLDivElement>(null)
  const seen = useInView(box, { once: true, amount: 0.5 })
  const reduce = useReducedMotion()
  const progress = useMotionValue(reduce ? 1 : 0)
  const [p, setP] = useState(progress.get())
  useMotionValueEvent(progress, "change", setP)
  const [opening, setOpening] = useState<Opening>("pour")

  const play = () => {
    if (reduce) return progress.set(1)
    progress.set(0)
    // Motion.notchOpen, at half speed so the shape can be followed.
    animate(progress, 1, { type: "spring", visualDuration: 1.28, bounce: 0.04, delay: 0.25 })
  }
  useEffect(() => {
    if (seen) play()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [seen])

  const floating = opening === "bloom"
  const rest = floating ? { width: 132, height: 30 } : { width: 176, height: 32 }
  const h = hoodAt(p, rest, OPEN, opening)
  if (floating) h.radius = Math.min(h.height / 2, 15 + 15 * Math.min(1, p))
  const top = floating ? 8 : 0
  const tw = (OPEN.width - 40 - 30) / 4

  return (
    <section id="craft" className="relative px-6 py-[14vh] text-white">
      <div className="mx-auto grid max-w-[1240px] items-center gap-12 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.2fr)] lg:gap-16">
        <Reveal>
          <h2 className="display text-[clamp(40px,5vw,72px)]">It pours out of the camera.</h2>
          <p className="lede mt-5 max-w-[470px] text-white/85">
            The middle drops first and sags a little, the sides follow, and the tiles arrive once there's room for them. From an island, it blooms instead. This page runs the same maths.
          </p>
          <div className="mt-7 flex flex-wrap items-center gap-3">
            <Tabs<Opening>
              variant="segment"
              value={opening}
              onValueChange={(v) => {
                setOpening(v)
                play()
              }}
            >
              <TabsList>
                <TabsTrigger value="pour">Pour, from a notch</TabsTrigger>
                <TabsTrigger value="bloom">Bloom, from an island</TabsTrigger>
              </TabsList>
            </Tabs>
            <button type="button" onClick={play} className="ui flex h-9 items-center gap-1.5 rounded-full bg-white/15 px-4 text-[13px] font-semibold backdrop-blur-md transition-colors hover:bg-white/25 active:scale-95">
              <RotateCcw size={14} strokeWidth={2.6} /> Play again
            </button>
          </div>
        </Reveal>
        <Reveal delay={0.1}>
          <div ref={box} className="rounded-[26px] bg-[#0d0e12] p-[7px] shadow-[0_50px_90px_-40px_rgb(15_25_50/0.65)]">
            <div className="relative overflow-hidden rounded-[19px]" style={{ aspectRatio: `${W} / ${H}`, background: wallpaper }}>
              <svg viewBox={`0 0 ${W} ${H}`} className="absolute inset-0 size-full" aria-label="Nook opening">
                <defs>
                  <linearGradient id="craft-shade" x1="0" y1="0" x2="0" y2="1">
                    <stop offset="0" stopColor="#000" />
                    <stop offset={Math.min(0.99, rest.height / Math.max(h.height, 1))} stopColor="#000" />
                    <stop offset="1" stopColor="#0c1018" stopOpacity="0.82" />
                  </linearGradient>
                </defs>
                <path d={hoodPath(h, W / 2, top, floating)} fill="url(#craft-shade)" />
                {[0, 1, 2, 3].map((i) => {
                  const o = contentOpacity(p, i, opening)
                  return <rect key={i} x={W / 2 - OPEN.width / 2 + 20 + i * (tw + 10)} y={top + 46} width={tw} height={OPEN.height - 66} rx={16} fill={`rgb(255 255 255 / ${0.14 * o})`} />
                })}
              </svg>
              <div className="ui absolute bottom-3.5 left-4 flex gap-4 rounded-full bg-black/25 px-3 py-1 text-[12px] font-semibold text-white/85 backdrop-blur-md">
                <span className="tabular">Open {Math.round(Math.min(1, p) * 100)}%</span>
                {!floating && <span className="tabular">Sag {h.sag.toFixed(1)} pt</span>}
                <span>Half speed</span>
              </div>
            </div>
          </div>
        </Reveal>
      </div>
      <div className="mx-auto mt-[12vh] grid max-w-[1240px] gap-x-10 gap-y-10 sm:grid-cols-2 lg:grid-cols-4">
        {facts.map((f, i) => (
          <Reveal key={f.title} delay={i * 0.06}>
            <h3 className="ui text-[17px] font-semibold">{f.title}</h3>
            <p className="mt-2 text-[15px] leading-relaxed text-white/80">{f.body}</p>
          </Reveal>
        ))}
      </div>
    </section>
  )
}

