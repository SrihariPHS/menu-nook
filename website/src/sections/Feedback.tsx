import { useState } from "react"
import { AnimatePresence, motion } from "motion/react"
import { ArrowUpRight, Bug, HelpCircle, Lightbulb } from "lucide-react"
import { Tabs, TabsList, TabsTrigger } from "@/components/motion/tabs"
import { CopyButton } from "@/components/motion/copy-button"
import { PressButton } from "@/components/ui/press-button"
import { Reveal } from "@/components/site/Reveal"
import { links } from "@/sections/Install"
import { cn } from "@/lib/utils"

const news = [
  "Now the same Nook on Windows: the same pages, look and typing as on a Mac.",
  "Type as soon as it opens: an app, a site, a timer, a reminder or a sum, with the answer shown first.",
  "On a Mac without a notch, a Dynamic Island in the menu bar: a dip, a pill or a dot.",
  "On a Mac, Tandem is built in: your other computers and Android phones, in a window of Nook's.",
  "ClipSync is built in too. Turn it on, and copy between your Mac and your phone.",
  "Turn either one off and nothing of it keeps running.",
  "Under 40 MB of memory with any page open, and half the processor time when you swipe.",
]

type Kind = "bug" | "idea" | "question"
const kinds: Record<Kind, { label: string; icon: typeof Bug; title: string; details: string; ghLabel: string; body: (d: string, on: string) => string }> = {
  bug: {
    label: "A problem",
    icon: Bug,
    title: "What went wrong, in a few words",
    details: "What did you do, what happened, and what did you expect?",
    ghLabel: "bug",
    body: (d, on) => `**What happened**\n${d}\n\n**What I expected**\n\n\n**Mac or Windows:** ${on}\n**Nook version** (run \`nook version\`): \n`,
  },
  idea: {
    label: "An idea",
    icon: Lightbulb,
    title: "What would you like Nook to do?",
    details: "When would you use it, and what would it save you?",
    ghLabel: "enhancement",
    body: (d, on) => `**What I'd like**\n${d}\n\n**Using:** ${on}\n`,
  },
  question: {
    label: "A question",
    icon: HelpCircle,
    title: "Your question",
    details: "Anything that helps: what you tried, and on which computer.",
    ghLabel: "question",
    body: (d, on) => `${d}\n\n**Using:** ${on}\n`,
  },
}

const field = "ui w-full rounded-[16px] bg-white/[0.13] px-4 text-[15px] text-white outline-none transition-colors placeholder:text-white/55 hover:bg-white/[0.17] focus:bg-white/20"

/** What changed lately, and a way to say what's wrong or what you'd like: it opens GitHub with it written out. */
export function Feedback() {
  const [kind, setKind] = useState<Kind>("bug")
  const [title, setTitle] = useState("")
  const [details, setDetails] = useState("")
  const [on, setOn] = useState(() => (typeof navigator !== "undefined" && /Win/i.test(navigator.platform) ? "Windows" : "Mac"))
  const [opened, setOpened] = useState(false)
  const k = kinds[kind]

  const open = () => {
    const url = new URL(`${links.repo}/issues/new`)
    url.searchParams.set("title", title.trim())
    url.searchParams.set("body", k.body(details.trim(), on))
    url.searchParams.set("labels", k.ghLabel)
    window.open(url.toString(), "_blank", "noopener")
    setOpened(true)
  }

  return (
    <section id="feedback" className="relative px-6 pb-[12vh] text-white">
      <div className="mx-auto grid max-w-[1000px] gap-5 lg:grid-cols-[minmax(0,0.9fr)_minmax(0,1.1fr)] [&>*]:min-w-0">
        <Reveal>
          <div className="flex h-full flex-col rounded-[32px] bg-white/[0.1] p-6 shadow-[inset_0_0_0_0.5px_rgb(255_255_255/0.25)] backdrop-blur-2xl sm:p-8">
            <h2 className="display text-[clamp(32px,3.4vw,46px)]">What's new</h2>
            <p className="ui mt-1 text-[14px] font-semibold text-white/70">Nook 2.0, 20 December 2026</p>
            <ul className="mt-5 flex flex-col gap-3">
              {news.map((n) => (
                <li key={n} className="flex gap-3 text-[15px] leading-relaxed text-white/85">
                  <span className="mt-[11px] size-1.5 shrink-0 rounded-full bg-white/70" />
                  {n}
                </li>
              ))}
            </ul>
            <div className="mt-auto pt-6">
              <p className="text-[14px] leading-relaxed text-white/75">To update now:</p>
              <div className="ui mt-2 flex items-center justify-between gap-2 rounded-full bg-black/25 py-1 pl-4 pr-1">
                <code className="font-mono text-[13px]">nook update</code>
                <CopyButton value="nook update" className="size-8 rounded-full text-white/80 hover:bg-white/15" aria-label="Copy the command" />
              </div>
              <a href={links.changelog} className="ui mt-4 inline-flex items-center gap-1 text-[14px] font-semibold hover:underline">
                Everything that changed <ArrowUpRight size={15} strokeWidth={2.4} />
              </a>
            </div>
          </div>
        </Reveal>

        <Reveal delay={0.08}>
          <form
            className="flex h-full flex-col rounded-[32px] bg-white/[0.1] p-6 shadow-[inset_0_0_0_0.5px_rgb(255_255_255/0.25)] backdrop-blur-2xl sm:p-8"
            onSubmit={(e) => {
              e.preventDefault()
              if (title.trim()) open()
            }}
          >
            <h2 className="display text-[clamp(32px,3.4vw,46px)]">Tell me about it</h2>
            <p className="mt-2 text-[15px] leading-relaxed text-white/80">A bug, an idea or a question. It's read by the person who makes Nook.</p>
            <Tabs<Kind> variant="segment" value={kind} onValueChange={(v) => { setKind(v); setOpened(false) }} className="mt-5">
              <TabsList className="max-w-full max-sm:[&_button]:px-3 max-sm:[&_button]:text-[13.5px]">
                {(Object.keys(kinds) as Kind[]).map((id) => {
                  const I = kinds[id].icon
                  return (
                    <TabsTrigger key={id} value={id}>
                      <span className="flex items-center gap-1.5"><I size={14} strokeWidth={2.4} className="max-sm:hidden" />{kinds[id].label}</span>
                    </TabsTrigger>
                  )
                })}
              </TabsList>
            </Tabs>
            <label className="ui mt-5 block text-[13px] font-semibold text-white/80">
              Title
              <input value={title} onChange={(e) => { setTitle(e.target.value); setOpened(false) }} placeholder={k.title} className={cn(field, "mt-1.5 h-12")} />
            </label>
            <label className="ui mt-3 block text-[13px] font-semibold text-white/80">
              Details
              <textarea value={details} onChange={(e) => { setDetails(e.target.value); setOpened(false) }} placeholder={k.details} rows={4} className={cn(field, "mt-1.5 resize-none py-3 leading-relaxed")} />
            </label>
            <div className="ui mt-3 flex items-center gap-2 text-[13px] font-semibold text-white/80">
              On
              {["Mac", "Windows"].map((o) => (
                <button key={o} type="button" aria-pressed={on === o} onClick={() => setOn(o)} className={cn("h-8 rounded-full px-3.5 transition-colors", on === o ? "bg-white text-black" : "bg-white/[0.13] text-white hover:bg-white/20")}>
                  {o}
                </button>
              ))}
            </div>
            <div className="mt-6 flex flex-wrap items-center gap-x-4 gap-y-3">
              <PressButton type="submit" disabled={!title.trim()} className="h-11 rounded-full bg-white px-5 text-[15px] font-semibold text-black hover:opacity-100 disabled:opacity-50">
                Open on GitHub <ArrowUpRight size={16} strokeWidth={2.4} />
              </PressButton>
              <AnimatePresence mode="wait" initial={false}>
                <motion.p key={opened ? "opened" : title.trim() ? "ready" : "empty"} initial={{ opacity: 0, filter: "blur(4px)" }} animate={{ opacity: 1, filter: "blur(0px)" }} exit={{ opacity: 0 }} className="min-w-0 flex-1 text-[13px] leading-snug text-white/70">
                  {opened ? "It's written out on GitHub, in a new tab. Nothing is sent until you submit it there." : title.trim() ? "Opens a new issue on GitHub with this filled in. You'll need a GitHub account." : "Give it a title first."}
                </motion.p>
              </AnimatePresence>
            </div>
          </form>
        </Reveal>
      </div>
    </section>
  )
}
