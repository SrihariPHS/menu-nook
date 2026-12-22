import { motion } from "motion/react"
import { ArrowDownToLine, Play } from "lucide-react"
import { TextReveal } from "@/components/motion/text-reveal"
import { onWindows } from "@/lib/platform"
import { PressButton } from "@/components/ui/press-button"
import { useViewport } from "@/components/nook/NotchNav"

/** The page is the Mac: its notch hangs open above the headline, and works. */
export function Hero() {
  const { width } = useViewport()
  const compact = width < 760

  return (
    <section id="top" className="relative min-h-[100svh] text-white">

      <motion.div
        style={{ paddingTop: compact ? 660 : "max(430px, 47vh)" }}
        className="mx-auto flex max-w-[1180px] flex-col items-center px-6 pb-24 text-center"
      >
        <h1 className="display text-[clamp(46px,7.4vw,112px)]">
          <TextReveal text={onWindows ? ["The top of your screen,", "put to work."] : ["Your Mac's notch,", "put to work."]} split="word" stagger={0.05} delay={compact ? 1.2 : 0.9} blur={compact ? 5 : 8} />
        </h1>
        <motion.p
          initial={{ opacity: 0, y: 10 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 1.35, type: "spring", visualDuration: 0.5, bounce: 0.1 }}
          className="lede mt-6 max-w-[560px] text-white/85"
        >
          Nook opens from {onWindows ? "the top of the screen" : "the camera"}. Type an app, a timer, a to-do or a sum and press {onWindows ? "Enter" : "Return"}. While it's closed, what's
          running stays {onWindows ? "in view" : "beside the camera"}.
        </motion.p>
        <motion.div initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: 1.5, type: "spring", visualDuration: 0.5, bounce: 0.1 }} className="mt-9 flex flex-wrap items-center justify-center gap-3">
          <a href="#install" className="contents">
            <PressButton size="lg" className="h-[52px] rounded-full bg-white px-7 text-[16px] font-semibold text-black hover:opacity-100">
              <ArrowDownToLine size={18} strokeWidth={2.4} /> Get Nook for {onWindows ? "Windows" : "Mac"}
            </PressButton>
          </a>
          <a href="#tour" className="contents">
            <PressButton size="lg" variant="ghost" className="h-[52px] rounded-full bg-white/15 px-6 text-[16px] font-semibold text-white backdrop-blur-xl hover:bg-white/25 hover:text-white">
              <Play size={16} fill="currentColor" strokeWidth={0} /> Watch it work
            </PressButton>
          </a>
        </motion.div>
        <motion.p initial={{ opacity: 0 }} animate={{ opacity: 1 }} transition={{ delay: 1.8 }} className="ui mt-5 text-[13px] font-medium text-white/60">
          Free, for macOS 26 and Windows 11.
        </motion.p>
      </motion.div>
    </section>
  )
}
