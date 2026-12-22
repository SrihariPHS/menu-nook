import { useSyncExternalStore } from "react"
import { isCalm } from "./calm"

export type Timer = { id: string; name: string; total: number; endAt: number; pausedLeft: number | null; every?: boolean }
export type Todo = { id: string; title: string; when?: string; done: boolean }
export type Clip = { id: string; text: string; kind: "text" | "link" | "colour" | "place"; from: string; at: number; pinned?: boolean }
export type LiveStyle = "dots" | "pills" | "notch"
export type LiveSide = "right" | "left" | "below"
export type LiveKind = "timer" | "music" | "battery" | "todo"
export type Page = "home" | "timer" | "plan" | "clipboard" | "book" | "music" | "type"

export type State = {
  timers: Timer[]
  todos: Todo[]
  notes: string[]
  clips: Clip[]
  playing: boolean
  track: number
  volume: number
  book: string
  bookPage: Record<string, number>
  live: { style: LiveStyle; side: LiveSide; kinds: Record<LiveKind, boolean> }
  /** What the notch last said, shown for a moment where it happened. */
  said: { id: number; text: string } | null
  /** The notch: which page, what is typed, the dial's minutes. */
  page: Page
  query: string
  minutes: number
  /** Keeps the notch open while the pointer is elsewhere (state.pinned). */
  pinned: boolean
  /** A part of the page asking the notch to open on one of its pages (the tools tour). */
  stage: Page | null
  /** Beside the camera is on screen: show every kind, so the controls have something to move. */
  demo: boolean
  /** The notch, a Dynamic Island pill, or a camera dot. Unset: the notch on a desktop, the island on a phone. */
  shape: "notch" | "island" | "dot" | null
  /** A book's reader is open: like the app, the notch steps aside for it. */
  reading: boolean
  /** The last few lengths started, newest first (the Timer page's quick chips). */
  recent: number[]
}

let n = 0
export const uid = (p = "x") => `${p}${Date.now().toString(36)}${(n++).toString(36)}`

let state: State = {
  timers: [],
  todos: [
    { id: "t1", title: "Call Mum", when: "tomorrow 4:00 pm", done: false },
    { id: "t2", title: "Return the library books", when: "Friday", done: false },
    { id: "t3", title: "Sketch the new icons", done: false },
    { id: "t4", title: "Book a haircut", done: true },
  ],
  notes: ["Spanish verbs: ser for what something is, estar for how it is right now.", "Gift ideas: the green notebook, a film camera."],
  clips: [
    { id: "c1", text: "See you at seven", kind: "text", from: "Messages", at: Date.now() - 41_000 },
    { id: "c2", text: "12 Harbour Street", kind: "place", from: "Maps", at: Date.now() - 6 * 60_000 },
    { id: "c3", text: "https://github.com/SrihariPHS/menu-nook", kind: "link", from: "Safari", at: Date.now() - 22 * 60_000, pinned: true },
    { id: "c4", text: "#8474FC", kind: "colour", from: "Figma", at: Date.now() - 64 * 60_000 },
    { id: "c5", text: "Meeting moved to Thursday. Same room, half an hour later, and bring the printed plans.", kind: "text", from: "Mail", at: Date.now() - 3 * 3600_000 },
    { id: "c6", text: "Spanish: estar for how it is right now", kind: "text", from: "Notes", at: Date.now() - 5 * 3600_000 },
  ],
  recent: [3600, 1500],
  reading: false,
  playing: false,
  track: 0,
  volume: 64,
  book: "jane-eyre",
  bookPage: { "jane-eyre": 212, "secret-garden": 41, frankenstein: 96, "pride-prejudice": 180, "little-women": 12, "moby-dick": 300 },
  live: { style: "notch", side: "right", kinds: { timer: false, music: true, battery: true, todo: false } },
  said: null,
  page: "home",
  query: "",
  minutes: 25,
  pinned: false,
  stage: null,
  demo: false,
  shape: null,
}

const listeners = new Set<() => void>()
export const nook = {
  get: () => state,
  set(patch: Partial<State> | ((s: State) => Partial<State>)) {
    state = { ...state, ...(typeof patch === "function" ? patch(state) : patch) }
    listeners.forEach((l) => l())
  },
  subscribe(l: () => void) {
    listeners.add(l)
    return () => listeners.delete(l)
  },
}

export function useNook<T>(pick: (s: State) => T): T {
  return useSyncExternalStore(nook.subscribe, () => pick(state), () => pick(state))
}

let sayId = 0
export function say(text: string) {
  const id = ++sayId
  nook.set({ said: { id, text } })
  window.setTimeout(() => {
    if (nook.get().said?.id === id) nook.set({ said: null })
  }, 2600)
}

export function startTimer(seconds: number, name = "Timer", every = false) {
  const t: Timer = { id: uid("tm"), name, total: seconds, endAt: Date.now() + seconds * 1000, pausedLeft: null, every }
  nook.set((s) => ({ timers: [...s.timers, t].sort((a, b) => left(a) - left(b)), recent: [seconds, ...s.recent.filter((r) => r !== seconds)].slice(0, 3) }))
  say(`${name} · ends at ${clock(new Date(t.endAt))}`)
  return t
}
export function stopTimer(id: string) {
  nook.set((s) => ({ timers: s.timers.filter((t) => t.id !== id) }))
}
export function toggleTimer(id: string) {
  nook.set((s) => ({
    timers: s.timers.map((t) =>
      t.id !== id ? t : t.pausedLeft == null ? { ...t, pausedLeft: left(t) } : { ...t, endAt: Date.now() + t.pausedLeft * 1000, pausedLeft: null },
    ),
  }))
}
/** The + on a timer's row: one more minute. */
export function addMinute(id: string) {
  nook.set((s) => ({
    timers: s.timers.map((t) => (t.id !== id ? t : { ...t, total: t.total + 60, endAt: t.endAt + 60_000, pausedLeft: t.pausedLeft == null ? null : t.pausedLeft + 60 })),
  }))
}
export const left = (t: Timer, now = Date.now()) => (t.pausedLeft != null ? t.pausedLeft : Math.max(0, (t.endAt - now) / 1000))

export function addTodo(title: string, when?: string) {
  nook.set((s) => ({ todos: [{ id: uid("td"), title, when, done: false }, ...s.todos] }))
  say(when ? `To-do added · ${when}` : "To-do added")
}

const kindOf = (text: string): Clip["kind"] => (/^https?:\/\//i.test(text) ? "link" : /^#[0-9a-f]{3,8}$/i.test(text) ? "colour" : "text")
export async function copyText(text: string, from = "Nook") {
  try {
    await navigator.clipboard.writeText(text)
  } catch {
    /* The page may not have clipboard access; the clip is still kept below. */
  }
  nook.set((s) => ({ clips: [{ id: uid("c"), text, kind: kindOf(text), from, at: Date.now(), pinned: s.clips.find((c) => c.text === text)?.pinned }, ...s.clips.filter((c) => c.text !== text)].slice(0, 40) }))
}

export const clock = (d: Date) => d.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }).replace(" ", "\u202f").toLowerCase()
export const mmss = (secs: number) => {
  const s = Math.ceil(secs)
  const h = Math.floor(s / 3600)
  const m = Math.floor((s % 3600) / 60)
  const r = s % 60
  return h ? `${h}:${String(m).padStart(2, "0")}:${String(r).padStart(2, "0")}` : `${m}:${String(r).padStart(2, "0")}`
}

/** Ticks once a second, only while something that needs it is mounted and, when `on` says so, a timer runs. */
let ticker: number | null = null
let second = Math.floor(Date.now() / 1000)
const tickers = new Set<() => void>()
const still = () => () => {}
export function useSecond(on = true) {
  return useSyncExternalStore(on ? everySecond : still, on ? thisSecond : never)
}
const thisSecond = () => second
const never = () => 0
function everySecond(l: () => void) {
  tickers.add(l)
  if (ticker == null)
    ticker = window.setInterval(() => {
      second = Math.floor(Date.now() / 1000)
      if (state.timers.some((t) => t.pausedLeft == null)) {
        const now = Date.now()
        const done = state.timers.filter((t) => t.pausedLeft == null && t.endAt <= now)
        if (done.length) {
          // One that repeats starts again; the rest end.
          nook.set((s) => ({ timers: s.timers.flatMap((t) => (!done.includes(t) ? [t] : t.every ? [{ ...t, endAt: now + t.total * 1000 }] : [])) }))
          say(`${done[0].name} is done`)
        }
      }
      if (!isCalm()) tickers.forEach((t) => t())
    }, 1000)
  return () => {
    tickers.delete(l)
    if (!tickers.size && ticker != null) {
      clearInterval(ticker)
      ticker = null
    }
  }
}
