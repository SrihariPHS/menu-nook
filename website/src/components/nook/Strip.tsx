import { motion } from "motion/react"
import type { Page } from "@/nook/store"
import { Press, glyphs } from "./kit"
import { cn } from "@/lib/utils"

export const stripTools: { id: Exclude<Page, "type">; name: string }[] = [
  { id: "home", name: "Home" },
  { id: "timer", name: "Timer" },
  { id: "plan", name: "Plan" },
  { id: "clipboard", name: "Clipboard" },
  { id: "book", name: "Book" },
  { id: "music", name: "Music" },
]

/** The strip under the notch: the few tools used every day, with names, and Type anything. */
export function Strip({ page, onPick, compact, id = "strip", className }: { page: Page; onPick: (p: Page) => void; compact?: boolean; id?: string; className?: string }) {
  return (
    <div
      role="tablist"
      aria-label="Nook's tools"
      className={cn("ui flex items-center gap-1 rounded-[26px] p-2 text-white", className)}
      style={{ ...(compact ? { background: "rgb(16 16 18 / 0.96)" } : { background: "rgb(16 16 18 / 0.72)", backdropFilter: "blur(24px) saturate(1.6)", WebkitBackdropFilter: "blur(24px) saturate(1.6)" }), boxShadow: "0 18px 40px -22px rgb(0 0 0 / 0.6)" }}
    >
      {stripTools.map((t) => {
        const G = glyphs[t.id]
        const on = page === t.id
        return (
          <Press
            key={t.id}
            role="tab"
            aria-selected={on}
            aria-label={t.name}
            scale={0.92}
            onClick={() => onPick(t.id)}
            className={cn("relative flex shrink-0 flex-col items-center justify-center rounded-[16px]", compact ? "h-11 w-11" : "h-[58px] w-[74px] gap-1")}
          >
            {on && <motion.span layoutId={`${id}-lit`} className="absolute inset-0 rounded-[16px] bg-white/[0.14]" transition={{ type: "spring", visualDuration: 0.3, bounce: 0.18 }} />}
            <G size={compact ? 20 : 21} strokeWidth={2.3} className="relative" />
            {!compact && <span className="relative text-[12.5px] font-semibold tracking-[-0.01em]">{t.name}</span>}
          </Press>
        )
      })}
      <span className="mx-1.5 h-8 w-px shrink-0 bg-white/15" aria-hidden />
      <Press
        role="tab"
        aria-selected={page === "type"}
        onClick={() => onPick("type")}
        scale={0.95}
        className={cn("relative grid shrink-0 place-items-center rounded-full bg-white/[0.12] hover:bg-white/[0.18]", compact ? "size-11" : "size-[54px]")}
        aria-label="Type anything"
        title="Type anything"
      >
        {page === "type" && <motion.span layoutId={`${id}-lit`} className="absolute inset-0 rounded-full bg-white/[0.14]" transition={{ type: "spring", visualDuration: 0.3, bounce: 0.18 }} />}
        <glyphs.type size={compact ? 19 : 21} strokeWidth={2.6} className="relative" />
      </Press>
    </div>
  )
}
