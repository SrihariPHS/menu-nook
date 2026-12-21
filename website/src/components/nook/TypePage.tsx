import { useEffect, useMemo, useRef, useState } from "react"
import { AnimatePresence, motion } from "motion/react"
import { ChevronLeft, CircleX } from "lucide-react"
import { find, type Answer } from "@/nook/find"
import { addTodo, copyText, nook, say, startTimer, useNook } from "@/nook/store"
import { AppIcon, Kbd, Press, glyphs, usePageBox } from "./kit"
import { cn } from "@/lib/utils"

export const tries = ["25m tea", "20% of 85", "call mum tomorrow 4pm", "cal", "clpbrd", "3:30pm call", "whatsapp", "download"]

/** Does what Return does in Nook, as far as a web page can. Returns whether the notch should close. */
export function perform(a: Answer): boolean {
  switch (a.kind) {
    case "timer":
      startTimer(a.seconds, a.name)
      nook.set({ page: "timer", query: "" })
      return false
    case "todo":
      addTodo(a.text, a.when)
      nook.set({ page: "plan", query: "" })
      return false
    case "sum":
      void copyText(a.value, "Nook")
      say(`Copied ${a.value}`)
      return false
    case "tool":
      nook.set({ page: a.tool, query: "" })
      return false
    case "app":
      say(`On your Mac, Return opens ${a.title}`)
      return false
    case "site":
      say(`On your Mac, ${a.title} opens in a window of its own`)
      return false
    case "section":
      nook.set({ query: "", page: "home" })
      document.getElementById(a.target)?.scrollIntoView({ behavior: "smooth", block: "start" })
      return true
    case "web":
      window.open(`https://www.google.com/search?q=${encodeURIComponent(a.query)}`, "_blank", "noopener")
      return false
  }
}

function Icon({ a }: { a: Answer }) {
  if (a.kind === "app") return <AppIcon name={a.icon} />
  const G =
    a.kind === "timer" ? glyphs.timer : a.kind === "todo" ? glyphs.plan : a.kind === "sum" ? glyphs.text : a.kind === "tool" ? glyphs[a.tool] : a.kind === "site" || a.kind === "web" ? glyphs.web : glyphs.return
  return (
    <span className={cn("grid size-7 shrink-0 place-items-center", a.kind === "timer" && "text-timer")}>
      <G size={22} strokeWidth={2.2} />
    </span>
  )
}

type TypeProps = {
  onDone?: () => void
  autoFocus?: boolean
  /** A Nook of its own (the demos on the page): its own words, and its own idea of what Return does. */
  query?: string
  onQuery?: (q: string) => void
  onGo?: (a: Answer) => void
  onBack?: () => void
}

const rowKey = (a: Answer) => (a.kind === "app" || a.kind === "site" || a.kind === "tool" || a.kind === "section" ? `${a.kind}-${a.title}` : a.kind)

export function TypePage({ onDone, autoFocus = true, query: own, onQuery, onGo, onBack }: TypeProps) {
  const { width, compact } = usePageBox()
  const shared = useNook((s) => s.query)
  const query = own ?? shared
  const setQuery = (q: string) => (onQuery ? onQuery(q) : nook.set({ query: q }))
  const answers = useMemo(() => find(query), [query])
  const [sel, setSel] = useState(0)
  const input = useRef<HTMLInputElement>(null)
  useEffect(() => setSel(0), [query])
  useEffect(() => {
    if (!autoFocus) return
    const el = input.current
    if (!el) return
    el.focus({ preventScroll: true })
    const n = el.value.length
    el.setSelectionRange(n, n)
  }, [autoFocus])

  const go = (a: Answer | undefined) => {
    if (!a) return
    if (onGo) return onGo(a)
    if (perform(a)) onDone?.()
  }

  return (
    <div className="ui px-5 pb-5 pt-1.5 text-white" style={{ width }}>
      <div className="flex h-9 items-center gap-1">
        <Press aria-label="Back to Home" onClick={() => (onBack ? onBack() : nook.set({ page: "home", query: "" }))} className="-ml-2 grid size-8 place-items-center rounded-full hover:bg-white/10">
          <ChevronLeft size={20} strokeWidth={2.6} />
        </Press>
        <span className="text-[16px] font-semibold">All tools</span>
      </div>
      <div className="mt-2.5 flex items-center gap-3 rounded-full bg-white/[0.13] px-4" style={{ height: compact ? 46 : 54 }}>
        <glyphs.type size={20} strokeWidth={2.6} className="shrink-0 text-white/90" />
        <input
          ref={input}
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          onKeyDown={(e) => {
            e.stopPropagation()
            if (e.key === "ArrowDown") (e.preventDefault(), setSel((s) => Math.min(s + 1, answers.length - 1)))
            else if (e.key === "ArrowUp") (e.preventDefault(), setSel((s) => Math.max(s - 1, 0)))
            else if (e.key === "Enter") go(answers[sel])
            else if (e.key === "Escape") {
              if (query) setQuery("")
              else onDone?.()
            }
          }}
          placeholder="Type anything"
          aria-label="Type anything"
          aria-controls="answers"
          aria-activedescendant={answers[sel] ? `answer-${sel}` : undefined}
          spellCheck={false}
          autoComplete="off"
          className="min-w-0 flex-1 bg-transparent text-[20px] font-semibold outline-none placeholder:text-white/45"
        />
        {query && (
          <Press aria-label="Clear" onClick={() => setQuery("")} className="text-white/60 hover:text-white">
            <CircleX size={20} fill="currentColor" className="text-white/60 [&>path]:stroke-black" />
          </Press>
        )}
      </div>
      <div id="answers" role="listbox" aria-label="Answers" className="mt-2.5" style={{ minHeight: compact ? 120 : 128 }}>
        <AnimatePresence mode="popLayout" initial={false}>
          {answers.length ? (
            answers.map((a, i) => (
              <motion.div
                // Each row keeps its place in the list. While you type, answers change faster than anything could slide,
                // so rows never move: what's in a row changes in place, with a quick cross-fade when it becomes a different answer.
                key={`slot-${i}`}
                id={`answer-${i}`}
                role="option"
                aria-selected={i === sel}
                initial={{ opacity: 0 }}
                animate={{ opacity: 1, transition: { duration: 0.18 } }}
                exit={{ opacity: 0, transition: { duration: 0.12 } }}
                onPointerEnter={() => setSel(i)}
                onClick={() => go(a)}
                className="relative cursor-pointer overflow-hidden rounded-[18px]"
                style={{ height: compact ? 48 : 56 }}
              >
                {i === sel && <motion.div layoutId="answer-lit" className="absolute inset-0 rounded-[18px] bg-white/[0.13]" transition={{ type: "spring", visualDuration: 0.22, bounce: 0 }} />}
                <AnimatePresence initial={false}>
                  <motion.div
                    key={rowKey(a)}
                    initial={{ opacity: 0, filter: "blur(4px)" }}
                    animate={{ opacity: 1, filter: "blur(0px)", transition: { duration: 0.18, delay: 0.04 } }}
                    exit={{ opacity: 0, filter: "blur(4px)", transition: { duration: 0.1 } }}
                    className="absolute inset-0 flex items-center gap-3.5 px-3.5"
                  >
                    <Icon a={a} />
                    <span className={cn("min-w-0 truncate font-semibold", a.kind === "sum" ? "text-[22px]" : "text-[17px]")}>{a.title}</span>
                    <span className="min-w-0 flex-1 truncate text-[15px] font-semibold text-white/55">{a.detail}</span>
                    {i === sel && !compact && <Kbd>Return</Kbd>}
                  </motion.div>
                </AnimatePresence>
              </motion.div>
            ))
          ) : (
            <motion.div key="empty" initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="px-1 pt-2">
              <div className="text-[15px] font-semibold text-white/60">An app, a timer, a to-do or a sum. Try one:</div>
              <div className="mt-3 flex flex-wrap gap-2">
                {tries.map((t) => (
                  <Press key={t} scale={0.95} onClick={() => setQuery(t)} className="rounded-full bg-white/10 px-3.5 py-2 text-[14px] font-semibold hover:bg-white/15">
                    {t}
                  </Press>
                ))}
              </div>
            </motion.div>
          )}
        </AnimatePresence>
      </div>
    </div>
  )
}
