import { useEffect, useRef, useState } from "react"
import { AnimatePresence, motion, useInView } from "motion/react"
import { CopyButton } from "@/components/motion/copy-button"
import { MiniNook } from "@/components/site/MiniNook"
import { Reveal } from "@/components/site/Reveal"
import { perform } from "@/components/nook/TypePage"
import { addTodo, copyText, say, startTimer, type Page } from "@/nook/store"
import type { Answer } from "@/nook/find"
import { cn } from "@/lib/utils"

export const examples = [
  { typed: "25m tea", title: "A time starts a timer.", body: "25m tea, 1h30, 3:30pm call, in 20m. It says when it will end before you press Return.", cli: "nook timer 25m tea" },
  { typed: "20% of 85", title: "A sum gives the answer.", body: "Percentages, brackets, 17×23. Return copies the answer, ready to paste.", cli: "nook say 20% of 85" },
  { typed: "call mum tomorrow 4pm", title: "A day or a time makes a reminder.", body: "It goes into Plan as a to-do, and Nook reminds you then.", cli: "nook plan add call mum tomorrow 4pm" },
  { typed: "clpbrd", title: "A few letters find the rest.", body: "An app, a website or one of Nook's tools. A slip is forgiven, and what you picked last time comes first.", cli: "nook notch clipboard" },
]

/** One place to type: a Nook of its own, typing an example for you, then yours to use. */
export function TypeAnything() {
  const [page, setPage] = useState<Page>("type")
  const [query, setQuery] = useState("")
  const queryRef = useRef(query)
  queryRef.current = query
  const [pick, setPick] = useState(0)
  const timer = useRef(0)
  const box = useRef<HTMLDivElement>(null)
  const seen = useInView(box, { once: true, amount: 0.5 })

  const typeOut = (i: number) => {
    window.clearInterval(timer.current)
    setPick(i)
    setPage("type")
    // Rub out what's there back to what the two share, then type the rest, so the field is never empty
    // and the answers change as they would under your fingers.
    const word = examples[i].typed
    let now = queryRef.current
    const step = () => {
      const erasing = !word.startsWith(now)
      if (erasing) now = now.length > 1 ? now.slice(0, -1) : word.slice(0, 1)
      else now = word.slice(0, now.length + 1)
      setQuery(now)
      // Rubbing out is quick; typing goes at a steady hand's pace.
      if (now !== word) timer.current = window.setTimeout(step, erasing ? 26 : 70)
    }
    step()
  }
  useEffect(() => {
    if (!seen) return
    const t = window.setTimeout(() => typeOut(0), 900)
    return () => clearTimeout(t)
  }, [seen])
  useEffect(() => () => window.clearInterval(timer.current), [])

  // What Return does here: the same as in the notch, but this Mac shows the result.
  const go = (a: Answer) => {
    window.clearInterval(timer.current)
    switch (a.kind) {
      case "timer":
        startTimer(a.seconds, a.name)
        setPage("timer")
        break
      case "todo":
        addTodo(a.text, a.when)
        setPage("plan")
        break
      case "sum":
        void copyText(a.value, "Nook")
        say(`Copied ${a.value}`)
        return
      case "tool":
        setPage(a.tool)
        break
      default:
        perform(a)
        return
    }
    setQuery("")
  }

  const ex = examples[pick]
  return (
    <section id="type" className="relative px-6 py-[14vh] text-white">
      <div ref={box} className="mx-auto grid max-w-[1240px] items-center gap-12 lg:grid-cols-[380px_minmax(0,1fr)] lg:gap-16">
        <div>
          <Reveal>
            <h2 className="display text-[clamp(40px,5vw,72px)]">One place to type.</h2>
            <p className="lede mt-4 text-white/85">Point at the camera and start typing. Nook shows what Return will do before you press it.</p>
          </Reveal>
          <Reveal delay={0.08}>
            <div className="ui mt-8 flex flex-col gap-1.5" role="tablist" aria-label="Examples">
              {examples.map((e, i) => (
                <button
                  key={e.typed}
                  type="button"
                  role="tab"
                  aria-selected={i === pick}
                  onClick={() => typeOut(i)}
                  className={cn("relative flex items-center gap-3 rounded-2xl px-3 py-2.5 text-left transition-colors", i !== pick && "hover:bg-white/10")}
                >
                  {i === pick && <motion.span layoutId="example-lit" className="absolute inset-0 rounded-2xl bg-white/20 shadow-[inset_0_0_0_0.5px_rgb(255_255_255/0.35)]" transition={{ type: "spring", visualDuration: 0.38, bounce: 0.12 }} />}
                  <span className="relative shrink-0 rounded-full bg-black/30 px-3 py-1 text-[13px] font-semibold">{e.typed}</span>
                  <span className="relative text-[14px] font-semibold text-white/85">{e.title}</span>
                </button>
              ))}
            </div>
            {/* The old words and the new share one place and cross-fade, so nothing jumps or goes blank. */}
            <div className="mt-5 grid [&>*]:col-start-1 [&>*]:row-start-1">
            <AnimatePresence initial={false}>
              <motion.div
                key={pick}
                initial={{ opacity: 0, filter: "blur(4px)", y: 4 }}
                animate={{ opacity: 1, filter: "blur(0px)", y: 0, transition: { type: "spring", visualDuration: 0.4, bounce: 0, delay: 0.06 } }}
                exit={{ opacity: 0, filter: "blur(4px)", transition: { duration: 0.16 } }}
                className="px-1"
              >
                <p className="text-[15px] leading-relaxed text-white/80">{ex.body}</p>
                <div className="ui mt-4 inline-flex max-w-full items-center gap-2 rounded-full bg-black/30 py-1 pl-4 pr-1 backdrop-blur-md">
                  <code className="truncate font-mono text-[12.5px] text-white/85">$ {ex.cli}</code>
                  <CopyButton value={ex.cli} className="size-7 shrink-0 rounded-full text-white/80 hover:bg-white/15" aria-label="Copy the command" />
                </div>
              </motion.div>
            </AnimatePresence>
            </div>
          </Reveal>
        </div>
        <Reveal delay={0.12} amount={0.2}>
          <MiniNook page={page} onPage={setPage} query={query} onQuery={setQuery} onGo={go} />
          <p className="ui mt-4 text-center text-[13px] font-medium text-white/75">It's live: press Return, click an answer, or type your own.</p>
        </Reveal>
      </div>
    </section>
  )
}
