import { useEffect, useMemo } from "react"
import Lenis from "lenis"
import { NotchNav } from "@/components/nook/NotchNav"
import { Hero } from "@/sections/Hero"
import { TypeAnything } from "@/sections/TypeAnything"
import { Tools } from "@/sections/Tools"
import { More } from "@/sections/More"
import { Shapes } from "@/sections/Shapes"
import { Sky, brightPart } from "@/components/site/Sky"
import { ReaderHost } from "@/components/nook/Reader"
import { nook } from "@/nook/store"
import { useScroll, useTransform } from "motion/react"
import { Tour } from "@/sections/Tour"
import { Craft } from "@/sections/Craft"
import { Footer, Install } from "@/sections/Install"
import { Feedback } from "@/sections/Feedback"

export default function App() {
  useEffect(() => {
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) return
    const lenis = new Lenis({ lerp: 0.11, wheelMultiplier: 1, anchors: { offset: -40 } })
    let raf = 0
    const loop = (t: number) => {
      lenis.raf(t)
      raf = requestAnimationFrame(loop)
    }
    raf = requestAnimationFrame(loop)
    return () => {
      cancelAnimationFrame(raf)
      lenis.destroy()
    }
  }, [])
  // One sky behind the whole page: the visitor's time of day at the top, sunset by the time they reach Install.
  const { scrollYProgress } = useScroll()
  const evening = useTransform(scrollYProgress, [0.45, 0.95], [0, 1])
  const part = useMemo(() => brightPart(), [])
  return (
    <ReaderHost onReading={(on) => nook.set({ reading: on })}>
      <div aria-hidden className="fixed inset-0 z-0">
        <Sky part={part} to="dawn" blend={evening} className="absolute inset-0" drift={1.2} />
        <div className="absolute inset-0 bg-[rgb(18_28_52/0.12)]" />
      </div>
      <NotchNav />
      <main className="relative z-[1]">
        <Hero />
        <TypeAnything />
        <Tools />
        <More />
        <Shapes />
        <Tour />
        <Craft />
        <Install />
        <Feedback />
      </main>
      <div className="relative z-[1]">
        <Footer />
      </div>
    </ReaderHost>
  )
}
