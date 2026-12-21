import { useSyncExternalStore } from "react"
import { nook } from "./store"
import { tracks } from "./books"

/** One player for the page. It only exists once someone presses play. */
let el: HTMLAudioElement | null = null
const listeners = new Set<() => void>()
/** What the playhead hook reads. It changes only when the player says so: reading `currentTime` live
 *  gives a new answer on every call while playing, which React treats as an endless update. */
let snap = ""
const read = () => `${el ? el.currentTime : 0}|${el && isFinite(el.duration) ? el.duration : tracks[nook.get().track].length}`
const emit = () => {
  snap = read()
  listeners.forEach((l) => l())
}

function player() {
  if (el) return el
  el = new Audio()
  el.preload = "metadata"
  el.volume = nook.get().volume / 100
  el.addEventListener("timeupdate", emit)
  el.addEventListener("loadedmetadata", emit)
  el.addEventListener("play", () => nook.set({ playing: true }))
  el.addEventListener("pause", () => nook.set({ playing: false }))
  el.addEventListener("ended", () => skip(1, true))
  return el
}

const src = (i: number) => `${import.meta.env.BASE_URL}music/${tracks[i].file}`

export function togglePlay() {
  const a = player()
  const i = nook.get().track
  if (!a.src.endsWith(tracks[i].file)) a.src = src(i)
  if (a.paused) void a.play().catch(() => nook.set({ playing: false }))
  else a.pause()
}

export function skip(d: number, keepPlaying = nook.get().playing) {
  const i = (nook.get().track + d + tracks.length) % tracks.length
  nook.set({ track: i })
  if (!el) return
  el.src = src(i)
  if (keepPlaying) void el.play().catch(() => nook.set({ playing: false }))
  emit()
}

export function seek(fraction: number) {
  if (!el || !isFinite(el.duration)) return
  el.currentTime = Math.max(0, Math.min(1, fraction)) * el.duration
}

export function setVolume(v: number) {
  nook.set({ volume: v })
  if (el) el.volume = v / 100
}

/** Where the song is, as the player reports it (about four times a second, only while playing). */
export function usePlayhead() {
  if (!snap) snap = read()
  return useSyncExternalStore(
    (l) => {
      listeners.add(l)
      return () => listeners.delete(l)
    },
    () => snap,
  )
    .split("|")
    .map(Number) as [number, number]
}
