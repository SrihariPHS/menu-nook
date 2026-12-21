// A straight port of Nook's own notch geometry: Sources/NookCore/Hood.swift (Hood.at, contentOpacity)
// and Sources/Nook/Notch/HoodSurface.swift (HoodShape). The site's notch pours the way the app's does.

export type Size = { width: number; height: number }
export type Hood = { width: number; height: number; flare: number; radius: number; sag: number }
export type Opening = "pour" | "bloom"

const clamp = (v: number, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, v))

/** `rest`: the camera (and anything beside it). `open`: the page's size. Progress may overshoot 1. */
export function hoodAt(progress: number, rest: Size, open: Size, opening: Opening = "pour", gather = 0, restSag = 0): Hood {
  const p = Math.max(0, progress)
  const c = Math.min(1, p)
  const pours = opening === "pour"
  const fall = pours ? c * c * (3 - 2 * c) * 0.55 + c * 0.45 : c
  const lead = pours ? 1 - Math.pow(1 - c, 2.2) : c
  const spread = lead + (fall - lead) * clamp(gather)
  const drop = fall + (p - c)
  const width = rest.width + (open.width - rest.width) * spread
  const height = Math.max(1, rest.height + (open.height - rest.height) * drop)
  const radius = Math.min(10 + 22 * spread, height * 0.5, width * 0.5)
  const sag =
    (pours ? Math.min(34, Math.max(0, open.height - rest.height) * 0.18) * Math.pow(Math.sin(Math.PI * c), 1.5) : 0) +
    restSag * (1 - c)
  return { width, height, flare: Math.min(6 + 8 * spread, height * 0.4), radius, sag }
}

/** Content arrives once there is room for it, and is gone before the hood closes over it. */
export function contentOpacity(progress: number, order = 0, opening: Opening = "pour") {
  const start = opening === "pour" ? 0.46 + 0.07 * clamp(order, 0, 3) : 0.5
  const t = clamp((progress - start) / 0.33)
  return t * t * (3 - 2 * t)
}

/** The outline, attached to the top edge: it flares into the screen edge like the housing does. */
export function hoodPath(h: Hood, midX: number, top = 0, floating = false): string {
  const w = h.width
  const left = midX - w / 2
  const right = midX + w / 2
  const bottom = top + h.height
  const f2 = (n: number) => n.toFixed(2)
  if (floating) {
    const r = Math.min(h.radius, h.height / 2)
    return roundedRect(left, top, w, h.height, r)
  }
  const f = Math.min(h.flare, h.height * 0.45)
  const r = Math.min(h.radius, h.height - f, w / 2)
  // Handles past a circle's 0.552 give the softer, continuous corner the hardware has.
  const k = 0.64
  const mid = midX
  const reach = (w - 2 * r) * 0.22
  const low = bottom + h.sag
  return [
    `M${f2(left - f)} ${f2(top)}`,
    `L${f2(right + f)} ${f2(top)}`,
    `C${f2(right + f * (1 - k))} ${f2(top)} ${f2(right)} ${f2(top + f * (1 - k))} ${f2(right)} ${f2(top + f)}`,
    `L${f2(right)} ${f2(bottom - r)}`,
    `C${f2(right)} ${f2(bottom - r * (1 - k))} ${f2(right - r * (1 - k))} ${f2(bottom)} ${f2(right - r)} ${f2(bottom)}`,
    `C${f2(right - r - reach)} ${f2(bottom)} ${f2(mid + reach)} ${f2(low)} ${f2(mid)} ${f2(low)}`,
    `C${f2(mid - reach)} ${f2(low)} ${f2(left + r + reach)} ${f2(bottom)} ${f2(left + r)} ${f2(bottom)}`,
    `C${f2(left + r * (1 - k))} ${f2(bottom)} ${f2(left)} ${f2(bottom - r * (1 - k))} ${f2(left)} ${f2(bottom - r)}`,
    `L${f2(left)} ${f2(top + f)}`,
    `C${f2(left)} ${f2(top + f * (1 - k))} ${f2(left - f * (1 - k))} ${f2(top)} ${f2(left - f)} ${f2(top)}`,
    "Z",
  ].join(" ")
}

function roundedRect(x: number, y: number, w: number, h: number, r: number) {
  const k = 0.64
  return [
    `M${x + r} ${y}`,
    `L${x + w - r} ${y}`,
    `C${x + w - r * (1 - k)} ${y} ${x + w} ${y + r * (1 - k)} ${x + w} ${y + r}`,
    `L${x + w} ${y + h - r}`,
    `C${x + w} ${y + h - r * (1 - k)} ${x + w - r * (1 - k)} ${y + h} ${x + w - r} ${y + h}`,
    `L${x + r} ${y + h}`,
    `C${x + r * (1 - k)} ${y + h} ${x} ${y + h - r * (1 - k)} ${x} ${y + h - r}`,
    `L${x} ${y + r}`,
    `C${x} ${y + r * (1 - k)} ${x + r * (1 - k)} ${y} ${x + r} ${y}`,
    "Z",
  ].join(" ")
}

/** Solid black at the camera, easing into clear glass (NotchStage.ShadeView). `clear` 0…1. */
export function shade(restHeight: number, height: number, clear = 0.6) {
  const start = clamp(restHeight / Math.max(height, 1))
  const at = [0, start, ...[0.12, 0.34, 0.62].map((s) => start + (1 - start) * s), 1]
  const amount = [0, 0, 0.1, 0.45, 0.85, 1]
  return `linear-gradient(to bottom, ${at.map((s, i) => `rgb(0 0 0 / ${(1 - clear * amount[i]).toFixed(3)}) ${(s * 100).toFixed(2)}%`).join(", ")})`
}

/** Nook's motion tokens (Motion.swift), as motion's springs. */
export const springs = {
  pour: { type: "spring", visualDuration: 0.48, bounce: 0.04 },
  bloom: { type: "spring", visualDuration: 0.4, bounce: 0.22 },
  drain: { type: "spring", visualDuration: 0.28, bounce: 0 },
  page: { type: "spring", visualDuration: 0.46, bounce: 0.06 },
  hover: { type: "spring", visualDuration: 0.26, bounce: 0 },
  rebound: { type: "spring", visualDuration: 0.42, bounce: 0.34 },
  press: { type: "spring", visualDuration: 0.12, bounce: 0 },
  tick: { type: "spring", visualDuration: 0.12, bounce: 0.3 },
} as const

/** Closed form of an underdamped spring from 0 to 1, for timelines that must scrub (the tour). */
export function springAt(t: number, duration: number, bounce: number) {
  if (t <= 0) return 0
  const omega = (2 * Math.PI) / duration
  const zeta = 1 - bounce
  if (zeta >= 1) return 1 - Math.exp(-omega * t) * (1 + omega * t)
  const wd = omega * Math.sqrt(1 - zeta * zeta)
  return 1 - Math.exp(-zeta * omega * t) * (Math.cos(wd * t) + ((zeta * omega) / wd) * Math.sin(wd * t))
}

/** Minutes on the dial (DialScale.minutes): fine at the short end, coarse at the long one. */
export const dialMinutes: number[] = [
  ...Array.from({ length: 10 }, (_, i) => i + 1),
  ...Array.from({ length: 10 }, (_, i) => 15 + i * 5),
  ...Array.from({ length: 8 }, (_, i) => 75 + i * 15),
]
export const dialLabelled = (m: number) => (m < 60 ? m === 5 || m % 15 === 0 : m % 30 === 0)
export const dialIndex = (m: number) =>
  dialMinutes.reduce((best, v, i) => (Math.abs(v - m) < Math.abs(dialMinutes[best] - m) ? i : best), 0)
/** Past either end it gives a little, then stops giving. */
export function dialRubber(position: number, count = dialMinutes.length) {
  const top = Math.max(0, count - 1)
  const give = (over: number) => 1.6 * Math.tanh(over / 3.2)
  if (position < 0) return -give(-position)
  return position > top ? top + give(position - top) : position
}
/** `velocity` in stops per second. Returns the stop a flick would coast to. */
export function dialLanding(position: number, velocity: number, count = dialMinutes.length) {
  const coast = (velocity / 1000) * (0.994 / (1 - 0.994))
  return Math.min(Math.max(Math.round(position + coast), 0), Math.max(0, count - 1))
}
