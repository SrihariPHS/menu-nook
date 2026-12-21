import { useRef, useState } from "react"
import { AnimatePresence, motion } from "motion/react"
import { Pause, Play } from "lucide-react"
import { useAutoplay } from "@/components/site/useAutoplay"
import { MiniNook } from "@/components/site/MiniNook"
import { Reveal } from "@/components/site/Reveal"
import { glyphs } from "@/components/nook/kit"
import { perform } from "@/components/nook/TypePage"
import type { Page } from "@/nook/store"
import { cn } from "@/lib/utils"

const tools: { id: Exclude<Page, "type">; name: string; body: string; cli: string }[] = [
  { id: "home", name: "Home", body: "The weather, a timer, the book you're reading, the next to-do and what you copied, at a glance.", cli: "nook notch home" },
  { id: "timer", name: "Timer", body: "Turn the dial and it coasts to a mark, or type a time. Repeating, daily and study timers too.", cli: "nook timer study chemistry 25/5x4" },
  { id: "plan", name: "Plan", body: "To-dos and notes side by side. A day or a time becomes a reminder.", cli: "nook plan add call mum tomorrow 4pm" },
  { id: "clipboard", name: "Clipboard", body: "What you copied, kept. Search it, pin it, copy it again.", cli: "nook clipboard search harbour" },
  { id: "book", name: "Book", body: "A PDF reader that keeps your place. Press a book and it opens over everything, then flies back when you close it.", cli: "nook book open ~/Books/jane-eyre.pdf" },
  { id: "music", name: "Music", body: "What's playing and how loud, for Music or Spotify. Press play: this one really plays.", cli: "nook notch media" },
]

/** The strip's tools, each open on a Mac you can use. */
export function Tools() {
  const [page, setPage] = useState<Page>("home")
  const [query, setQuery] = useState("")
  const at = tools.find((t) => t.id === page)
  // On screen, it plays through each tool by itself until you choose one.
  const section = useRef<HTMLElement>(null)
  const auto = useAutoplay(tools.map((t) => t.id as Page), page, setPage, section, 4600)
  const choose = (p: Page) => {
    auto.stop()
    setPage(p)
  }

  return (
    <section ref={section} id="tools" className="relative px-6 py-[14vh] text-white">
      <div className="mx-auto grid max-w-[1240px] items-center gap-12 lg:grid-cols-[minmax(0,1fr)_360px] lg:gap-16">
        <Reveal amount={0.2} className="max-lg:order-2">
          <div {...auto.hold} onPointerDownCapture={auto.stop} onKeyDownCapture={auto.stop}>
          <MiniNook
            page={page}
            onPage={choose}
            query={query}
            onQuery={setQuery}
            onGo={(a) => {
              if (a.kind === "tool") setPage(a.tool)
              else perform(a) && setPage("home")
              setQuery("")
            }}
          />
          </div>
        </Reveal>
        <div>
          <Reveal>
            <h2 className="display text-[clamp(40px,5vw,72px)]">Five in the strip.</h2>
            <p className="lede mt-4 text-white/85">The tools you use every day sit under the notch with their names. Videos, Websites, Inbox, Stats and the rest are one word away.</p>
          </Reveal>
          <Reveal delay={0.08}>
            <div className="ui mt-8 flex flex-col gap-1" role="tablist" aria-label="Tools">
              {tools.map((t) => {
                const G = glyphs[t.id]
                const on = t.id === page
                return (
                  <button key={t.id} type="button" role="tab" aria-selected={on} onClick={() => choose(t.id)} className={cn("relative overflow-hidden rounded-2xl px-3.5 py-2.5 text-left transition-colors", !on && "hover:bg-white/10")}>
                    {on && <motion.span layoutId="tool-lit" className="absolute inset-0 rounded-2xl bg-white/20 shadow-[inset_0_0_0_0.5px_rgb(255_255_255/0.35)]" transition={{ type: "spring", visualDuration: 0.4, bounce: 0.1 }} />}
                    {on && auto.playing && <motion.span aria-hidden className="absolute inset-x-3.5 bottom-0 h-[2px] origin-left rounded-full bg-white/70" style={{ scaleX: auto.progress }} />}
                    <span className={cn("relative flex items-center gap-3 text-[15px] font-semibold", !on && "text-white/80")}>
                      <G size={18} strokeWidth={2.4} />
                      {t.name}
                    </span>
                    <AnimatePresence initial={false}>
                      {on && (
                        <motion.span initial={{ height: 0, opacity: 0, filter: "blur(4px)" }} animate={{ height: "auto", opacity: 1, filter: "blur(0px)" }} exit={{ height: 0, opacity: 0 }} transition={{ type: "spring", visualDuration: 0.36, bounce: 0.06 }} className="relative block overflow-hidden">
                          <span className="block pl-[30px] pt-1.5 text-[14px] leading-relaxed text-white/80">{t.body}</span>
                          <code className="ml-[30px] mt-2.5 inline-block rounded-full bg-black/30 px-3 py-1 font-mono text-[12px] text-white/85">$ {t.cli}</code>
                        </motion.span>
                      )}
                    </AnimatePresence>
                  </button>
                )
              })}
            </div>
            {!at && <p className="mt-4 px-1 text-[14px] text-white/75">Type anything: an app, a site, a time, a sum.</p>}
            <button type="button" onClick={auto.toggle} className="ui mt-4 flex h-8 items-center gap-1.5 rounded-full px-3 text-[13px] font-semibold text-white/80 transition-colors hover:bg-white/10 hover:text-white">
              {auto.playing ? <Pause size={13} strokeWidth={2.6} /> : <Play size={13} strokeWidth={2.6} />}
              {auto.playing ? "Pause" : "Play through them"}
            </button>
          </Reveal>
        </div>
      </div>
    </section>
  )
}
