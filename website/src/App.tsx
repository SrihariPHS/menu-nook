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
import { AtRest } from "@/sections/AtRest"
import { Footer, Install } from "@/sections/Install"
import { Feedback } from "@/sections/Feedback"

export default function App() {
  useEffect(() => {
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) return
    // It smooths a mouse wheel. A finger already scrolls smoothly, and links do too (index.css).
    if (matchMedia("(pointer: coarse)").matches) return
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
      {/* As tall as the screen gets (lvh): a phone's address bar slides away before it resizes the page. */}
      <div aria-hidden className="fixed inset-x-0 top-0 z-0 h-lvh">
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
        <AtRest />
        <Install />
        <Feedback />
      </main>
      <div className="relative z-[1]">
        <Footer />
      </div>
    </ReaderHost>
  )
}
