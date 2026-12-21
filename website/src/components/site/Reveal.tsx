import type { ReactNode } from "react"
import { motion, useReducedMotion } from "motion/react"

/** Comes into focus once, the first time it's on screen: a blur that clears as it rises a little. */
export function Reveal({ children, delay = 0, className, amount = 0.3 }: { children: ReactNode; delay?: number; className?: string; amount?: number }) {
  const reduce = useReducedMotion()
  return (
    <motion.div
      className={className}
      initial={reduce ? { opacity: 0 } : { opacity: 0, y: 22, filter: "blur(14px)" }}
      whileInView={{ opacity: 1, y: 0, filter: "blur(0px)", transitionEnd: { filter: "none" } }}
      viewport={{ once: true, amount }}
      transition={reduce ? { duration: 0.3, delay } : { type: "spring", visualDuration: 0.8, bounce: 0.08, delay }}
    >
      {children}
    </motion.div>
  )
}
