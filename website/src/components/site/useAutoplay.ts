import { useEffect, useRef, useState, type RefObject } from "react"
import { animate, useInView, useMotionValue } from "motion/react"

/**
 * Plays through a list by itself while it's on screen: each item for `ms`, with `progress` running 0 → 1 for a bar
 * to show how long is left. Pointing at the demo holds it; choosing something yourself stops it for good,
 * and `toggle` pauses and resumes it (content that changes by itself needs a way to stop it).
 */
export function useAutoplay<T>(items: readonly T[], current: T, set: (t: T) => void, box: RefObject<HTMLElement | null>, ms = 4200) {
  const inView = useInView(box, { amount: 0.45 })
  const [stopped, setStopped] = useState(false)
  const [held, setHeld] = useState(false)
  const progress = useMotionValue(0)
  const latest = useRef({ items, current, set })
  latest.current = { items, current, set }
  const running = inView && !stopped && !held

  useEffect(() => {
    if (!running) return
    const c = animate(progress, 1, {
      duration: (ms / 1000) * (1 - progress.get()),
      ease: "linear",
      onComplete: () => {
        const { items, current, set } = latest.current
        progress.set(0)
        set(items[(items.indexOf(current) + 1) % items.length])
      },
    })
    return () => c.stop()
  }, [running, current, progress, ms])

  return {
    progress,
    playing: !stopped,
    /** The person chose something: stop playing through. */
    stop: () => {
      setStopped(true)
      progress.set(0)
    },
    toggle: () => {
      setStopped((s) => !s)
      progress.set(0)
    },
    hold: { onPointerEnter: () => setHeld(true), onPointerLeave: () => setHeld(false) },
  }
}
