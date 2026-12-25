import { motion } from "motion/react"
import { BatteryCharging, ListChecks } from "lucide-react"
import { left, mmss, useNook, useSecond, type LiveKind } from "@/nook/store"
import { tracks } from "@/nook/books"
import { Ring } from "./kit"
import { cn } from "@/lib/utils"

export type LiveItem = { kind: LiveKind | "said"; lead: React.ReactNode; trail: React.ReactNode; tint: string; trailWidth: number; label: string }

/** Music bars that move only while something is playing and the page is on screen. */
export function Bars({ on = true, className }: { on?: boolean; className?: string }) {
  return (
    <span className={cn("flex h-3.5 items-end gap-[2.5px]", className)} aria-hidden>
      {[0.55, 1, 0.7, 0.85].map((h, i) => (
        <span
          key={i}
          className="w-[3px] rounded-full bg-white"
          style={{ height: `${h * 100}%`, animation: on ? `bar 0.9s ${i * 0.13}s ease-in-out infinite alternate` : undefined, transformOrigin: "bottom" }}
        />
      ))}
    </span>
  )
}

/** What Nook would show beside the camera right now, from what is going on in this page. */
export function useLiveItems(demo = false, only?: Record<LiveKind, boolean>): LiveItem[] {
  const timers = useNook((s) => s.timers)
  useSecond(timers.some((t) => t.pausedLeft == null))
  const playing = useNook((s) => s.playing)
  const track = useNook((s) => s.track)
  const said = useNook((s) => s.said)
  const chosen = useNook((s) => s.live.kinds)
  const kinds = only ?? chosen
  const items: LiveItem[] = []
  if (said && !demo) items.push({ kind: "said", lead: <span className="size-2 rounded-full bg-timer" />, trail: <span className="truncate">{said.text}</span>, tint: "#ff9f0a", trailWidth: Math.min(320, said.text.length * 7.4 + 18), label: said.text })
  const t = timers[0]
  if (kinds.timer && (t || demo)) {
    const secs = t ? left(t) : 12 * 60 + 4
    items.push({
      kind: "timer",
      lead: <Ring frac={t ? secs / t.total : 0.48} size={18} stroke={2.4} />,
      trail: <span className="tabular text-timer">{mmss(secs)}</span>,
      tint: "#ff9f0a",
      trailWidth: secs >= 3600 ? 62 : 48,
      label: `${t?.name ?? "Tea"}, ${mmss(secs)} left`,
    })
  }
  if (kinds.music && (playing || demo))
    items.push({
      kind: "music",
      lead: <span className="block size-[18px] rounded-[5px]" style={{ background: `linear-gradient(140deg, ${tracks[track].art[0]}, ${tracks[track].art[1]})` }} />,
      trail: <Bars />,
      tint: "#ffffff",
      trailWidth: 22,
      label: `${tracks[track].title} by ${tracks[track].artist}`,
    })
  if (demo && kinds.battery) items.push({ kind: "battery", lead: <BatteryCharging size={18} strokeWidth={2.2} className="text-[#34c759]" />, trail: <span className="tabular text-[#34c759]">82%</span>, tint: "#34c759", trailWidth: 34, label: "Charging, 82 percent" })
  if (demo && kinds.todo) items.push({ kind: "todo", lead: <ListChecks size={17} strokeWidth={2.4} />, trail: <span>Call Mum</span>, tint: "#ffffff", trailWidth: 64, label: "Call Mum, due in 10 minutes" })
  return items
}

/** How wide a mark is beside the camera, so a row of them can be fitted before it's drawn. */
export const chipWidth = (item: LiveItem, style: "dots" | "pills") => (style === "pills" ? item.trailWidth + 46 : 14)

/** A dot or pill beside the camera, outside the hood. Its real size is animated, so a circle stays a circle on the way. */
export function LiveChip({ item, style, expanded, onHover }: { item: LiveItem; style: "dots" | "pills"; expanded?: boolean; onHover?: (on: boolean) => void }) {
  const open = style === "pills" || !!expanded
  const size = open ? { width: chipWidth(item, "pills"), height: 30 } : { width: 14, height: 14 }
  return (
    <motion.div
      initial={{ opacity: 0, scale: 0.6, ...size }}
      animate={{ opacity: 1, scale: 1, ...size }}
      exit={{ opacity: 0, scale: 0.6, transition: { duration: 0.12 } }}
      transition={{ type: "spring", visualDuration: 0.34, bounce: 0.12 }}
      onPointerEnter={() => onHover?.(true)}
      onPointerLeave={() => onHover?.(false)}
      aria-label={item.label}
      className="ui relative grid shrink-0 place-items-center overflow-hidden rounded-full bg-black text-[13px] font-semibold text-white"
    >
      <motion.span key={open ? "pill" : "dot"} initial={{ opacity: 0 }} animate={{ opacity: 1 }} transition={{ duration: 0.16, delay: open ? 0.08 : 0 }} className="col-start-1 row-start-1 flex items-center justify-center gap-2">
        {open ? (
          <>
            <span className="grid shrink-0 place-items-center">{item.lead}</span>
            <span className="flex items-center whitespace-nowrap">{item.trail}</span>
          </>
        ) : (
          <span className="size-2 rounded-full" style={{ background: item.tint }} />
        )}
      </motion.span>
    </motion.div>
  )
}

export const trackName = (i: number) => tracks[i].title
