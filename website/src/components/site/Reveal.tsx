import type { ReactNode } from "react"
import { motion, useReducedMotion } from "motion/react"

/** A phone: one column, scrolled by flicking, with less to draw with. */
const phone = matchMedia("(max-width: 759px)").matches

/**
 * Comes into focus once, the first time it's on screen: a blur that clears as it rises a little.
 * On a phone it starts just before it's on screen, so a quick flick never lands on something still blurred,
 * and `transform` is animated whole, which runs off the main thread.
 */
export function Reveal({ children, delay = 0, className, amount = 0.3 }: { children: ReactNode; delay?: number; className?: string; amount?: number }) {
  const reduce = useReducedMotion()
  if (phone && !reduce)
    return (
      <motion.div
        className={className}
        initial={{ opacity: 0, transform: "translateY(18px)", filter: "blur(5px)" }}
        whileInView={{ opacity: 1, transform: "translateY(0px)", filter: "blur(0px)", transitionEnd: { filter: "none", transform: "none" } }}
        viewport={{ once: true, amount: "some", margin: "0px 0px 12% 0px" }}
        transition={{ type: "spring", visualDuration: 0.45, bounce: 0 }}
      >
        {children}
      </motion.div>
    )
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
