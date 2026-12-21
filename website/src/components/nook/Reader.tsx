import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from "react"
import { AnimatePresence, motion, useReducedMotion } from "motion/react"
import { ALargeSmall, Bookmark, ChevronLeft, ChevronRight, Expand, Grip, List, Lock, LockOpen, Minimize2, Search, X } from "lucide-react"
import { bookPages, type Block } from "@/nook/pages"
import { books, timeLeft } from "@/nook/books"
import { nook, useNook } from "@/nook/store"

/**
 * The book reader, as Nook opens it: a Quick Look–style window that flies out of the tile you pressed
 * to the middle of the screen (ZoomTransition: a 0.4 s spring with a little bounce, uniform scale, the
 * card fading in as it lands), and flies back to the camera when you close it (0.34 s, no bounce).
 */

type Rect = { x: number; y: number; w: number; h: number }
type Opened = { id: string; from: Rect | null }
type ReaderApi = { open: (id: string, from: HTMLElement | null) => void }

const ReaderCtx = createContext<ReaderApi | null>(null)
export const useReader = () => useContext(ReaderCtx)

/**
 * Where readers open. The page has one over the whole window; each demo Mac has its own, over its screen.
 * `onReading` tells the owner when a book is open, so its notch can step aside as the app's does.
 */
export function ReaderHost({ children, contained = false, onReading }: { children: ReactNode; contained?: boolean; onReading?: (on: boolean) => void }) {
  const layer = useRef<HTMLDivElement>(null)
  const [opened, setOpened] = useState<Opened | null>(null)
  const reading = useRef(onReading)
  reading.current = onReading

  const open = useCallback((id: string, el: HTMLElement | null) => {
    const box = layer.current
    if (!box) return
    const host = box.getBoundingClientRect()
    // A demo Mac may be drawn smaller than it is: measure in its own points.
    const k = host.width / Math.max(1, box.offsetWidth)
    const r = el?.getBoundingClientRect()
    setOpened({ id, from: r ? { x: (r.left - host.left) / k, y: (r.top - host.top) / k, w: r.width / k, h: r.height / k } : null })
    nook.set({ book: id })
    reading.current?.(true)
  }, [])
  const close = useCallback(() => {
    setOpened(null)
    reading.current?.(false)
  }, [])

  return (
    <ReaderCtx.Provider value={{ open }}>
      {children}
      <div ref={layer} className={contained ? "pointer-events-none absolute inset-0 z-30 overflow-hidden" : "pointer-events-none fixed inset-0 z-[60]"}>
        <AnimatePresence>{opened && <ReaderCard key={opened.id} opened={opened} layer={layer} onClose={close} />}</AnimatePresence>
      </div>
    </ReaderCtx.Provider>
  )
}

/** Words found on the page, lit as Preview lights them. */
function mark(text: string, find: string | null) {
  if (!find) return text
  const parts = text.split(new RegExp(`(${find.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")})`, "gi"))
  return parts.map((part, i) => (i % 2 ? <mark key={i} className="rounded-[2px] bg-[#ffd60a] text-inherit">{part}</mark> : part))
}

function ReaderCard({ opened, layer, onClose }: { opened: Opened; layer: React.RefObject<HTMLDivElement | null>; onClose: () => void }) {
  const reduce = useReducedMotion()
  const b = books.find((x) => x.id === opened.id)!
  const page = useNook((s) => s.bookPage[b.id] ?? 1)
  const [chrome, setChrome] = useState(true)
  const [big, setBig] = useState(false)
  const [size, setSize] = useState(1)
  const [find, setFind] = useState<string | null>(null)
  const [marks, setMarks] = useState<number[]>([])
  const [list, setList] = useState(false)
  const [locked, setLocked] = useState(false)
  // A few real pages around the one you're on (nook/pages.ts); turning stays within them.
  const have = bookPages[b.id]
  const index = Math.min(Math.max(page - have.first, 0), have.pages.length - 1)
  const sheet = have.pages[index]
  const go = (n: number) => {
    const i = Math.min(Math.max(n - have.first, 0), have.pages.length - 1)
    nook.set((st) => ({ bookPage: { ...st.bookPage, [b.id]: have.first + i } }))
  }
  const turn = (by: number) => go(have.first + index + by)
  const card = useRef<HTMLDivElement>(null)
  const W = layer.current?.offsetWidth ?? window.innerWidth
  const H = layer.current?.offsetHeight ?? window.innerHeight

  // ReaderController.targetFrame, Quick Look style: 80% of the screen's height, the page's shape.
  const h = Math.round(H * (big ? 0.94 : 0.8))
  const w = Math.round(Math.min(W * (big ? 0.96 : 0.9), h * 0.75 + 24))
  const to = { x: (W - w) / 2, y: (H - h) / 2, w, h }
  const camera = { x: W / 2 - 60, y: 0, w: 120, h: 32 }
  const from = opened.from ?? camera
  const at = (r: Rect) => ({ x: r.x + r.w / 2 - (to.x + w / 2), y: r.y + r.h / 2 - (to.y + h / 2), scale: Math.min(r.w / w, r.h / h) })

  // Esc closes; the controls show, then step back until the pointer is over the reader.
  const turnRef = useRef(turn)
  turnRef.current = turn
  useEffect(() => {
    card.current?.focus({ preventScroll: true })
    const t = window.setTimeout(() => setChrome(false), 1600)
    const on = (e: KeyboardEvent) => {
      const typing = (e.target as HTMLElement)?.tagName === "INPUT"
      if (e.key === "Escape") {
        e.preventDefault()
        e.stopPropagation()
        if (typing) return setFind(null)
        onClose()
      } else if (!typing && (e.key === "ArrowRight" || e.key === "ArrowLeft" || e.key === " ")) {
        e.preventDefault()
        e.stopPropagation()
        turnRef.current(e.key === "ArrowLeft" ? -1 : 1)
      }
    }
    window.addEventListener("keydown", on, true)
    return () => {
      clearTimeout(t)
      window.removeEventListener("keydown", on, true)
    }
  }, [onClose])

  const icon = (label: string, I: typeof X, onClick?: () => void, on?: boolean) => (
    <button type="button" aria-label={label} title={label} aria-pressed={on} onClick={onClick} className={`grid size-7 place-items-center rounded-full transition-colors hover:bg-black/[0.07] hover:text-black ${on ? "bg-black/[0.08] text-black" : "text-black/75"}`}>
      <I size={14} strokeWidth={2.4} fill={on && I === Bookmark ? "currentColor" : "none"} />
    </button>
  )
  const hits = find ? sheet.blocks.reduce((n, x) => n + (x.p ? x.p.toLowerCase().split(find.toLowerCase()).length - 1 : 0), 0) : 0
  const marked = marks.includes(page)

  return (
    <>
      {/* A click outside closes it, as in the app (unless it's locked open). */}
      <motion.div className="pointer-events-auto absolute inset-0" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={() => !locked && onClose()} aria-hidden />
      <motion.div
        ref={card}
        tabIndex={-1}
        role="dialog"
        aria-label={`${b.title}, page ${page}`}
        onPointerEnter={() => setChrome(true)}
        onPointerLeave={() => setChrome(false)}
        onFocusCapture={(e) => e.target !== card.current && setChrome(true)}
        className="pointer-events-auto absolute overflow-hidden rounded-[18px] bg-white shadow-[0_30px_80px_-20px_rgb(10_20_40/0.55),0_0_0_0.5px_rgb(0_0_0/0.15)] outline-none [container-type:inline-size]"
        style={{ left: to.x, top: to.y, width: w, height: h, transformOrigin: "center", transition: "left .45s cubic-bezier(.2,.8,.2,1), top .45s cubic-bezier(.2,.8,.2,1), width .45s cubic-bezier(.2,.8,.2,1), height .45s cubic-bezier(.2,.8,.2,1)" }}
        initial={reduce ? { opacity: 0 } : { ...at(from), opacity: 0 }}
        animate={{ x: 0, y: 0, scale: 1, opacity: 1, transition: reduce ? { duration: 0.2 } : { type: "spring", visualDuration: 0.4, bounce: 0.12, opacity: { duration: 0.22 } } }}
        exit={reduce ? { opacity: 0, transition: { duration: 0.15 } } : { ...at(camera), opacity: 0, transition: { type: "spring", visualDuration: 0.34, bounce: 0, opacity: { duration: 0.3, ease: [0.4, 0, 1, 1] } } }}
      >
        {/* The page, edge to edge. Click its left or right edge to turn. */}
        <div className="flex h-full flex-col px-[9cqw] pb-[5cqw] pt-[13cqw] text-[#1d1b18]">
          <div className="flex justify-between gap-4 font-display text-[2.1cqw] uppercase tracking-[0.12em] text-black/40">
            <span className="truncate">{b.title}</span>
            <span className="truncate">{sheet.chapter}</span>
          </div>
          <AnimatePresence mode="popLayout" initial={false}>
            <motion.div key={page} initial={{ opacity: 0, filter: "blur(4px)" }} animate={{ opacity: 1, filter: "blur(0px)" }} exit={{ opacity: 0, transition: { duration: 0.08 } }} transition={{ duration: 0.2 }} className="mt-[5cqw] min-h-0 flex-1 overflow-hidden font-display leading-[1.55] [hyphens:auto] [text-align:justify]" style={{ fontSize: `${[2.8, 3.15, 3.6][size]}cqw` }}>
              {sheet.blocks.map((x: Block, i: number) =>
                x.h ? (
                  <h3 key={i} className="mb-[4cqw] mt-[2cqw] text-center text-[1.45em] font-medium leading-tight [text-align:center]">{x.h}</h3>
                ) : (
                  <p key={i} className={x.cont || i === 0 || sheet.blocks[i - 1]?.h ? "" : "indent-[5cqw]"}>
                    {mark(x.p!, find)}
                  </p>
                ),
              )}
            </motion.div>
          </AnimatePresence>
          <div className="tabular text-center font-display text-[2.4cqw] text-black/45">{page}</div>
        </div>
        <button type="button" aria-label="Previous page" onClick={() => turn(-1)} disabled={index === 0} className="group absolute inset-y-[12%] left-0 w-[14%] disabled:cursor-default">
          <ChevronLeft size={20} className="mx-auto text-black/40 opacity-0 transition-opacity group-hover:opacity-100 group-disabled:hidden" />
        </button>
        <button type="button" aria-label="Next page" onClick={() => turn(1)} disabled={index === have.pages.length - 1} className="group absolute inset-y-[12%] right-0 w-[14%] disabled:cursor-default">
          <ChevronRight size={20} className="mx-auto text-black/40 opacity-0 transition-opacity group-hover:opacity-100 group-disabled:hidden" />
        </button>

        {/* Glass controls that appear on hover. */}
        <motion.div animate={{ opacity: chrome ? 1 : 0 }} transition={{ duration: 0.15 }} className="ui absolute inset-x-2 top-2 flex items-center gap-0.5 rounded-full bg-white/60 p-1 shadow-[0_0_0_0.5px_rgb(0_0_0/0.1),0_6px_16px_-8px_rgb(0_0_0/0.3)] backdrop-blur-xl backdrop-saturate-150">
          {icon("Close (Esc)", X, onClose)}
          <span className="flex min-w-0 flex-1 items-center gap-1.5 px-1.5 text-[12px] font-semibold text-black/80">
            <Grip size={9} strokeWidth={3} className="shrink-0 text-black/40" />
            <span className="truncate">{b.title}</span>
          </span>
          {w > 300 && (
            <>
              {icon("Find (⌘F)", Search, () => setFind(find == null ? "" : null), find != null)}
              {icon(marked ? "Remove bookmark" : "Bookmark this page (⌘D)", Bookmark, () => setMarks(marked ? marks.filter((m) => m !== page) : [...marks, page].sort((x, y) => x - y)), marked)}
              {icon("Bookmarks", List, () => setList(!list), list)}
              {icon("Text size", ALargeSmall, () => setSize((size + 1) % 3))}
              {icon(big ? "Back to size" : "Expand (⌃⌘F)", big ? Minimize2 : Expand, () => setBig(!big), big)}
            </>
          )}
          {icon(locked ? "Unlock: a click outside closes it" : "Lock open while you work (⌘L)", locked ? Lock : LockOpen, () => setLocked(!locked), locked)}
        </motion.div>
        <AnimatePresence>
          {find != null && (
            <motion.label key="find" initial={{ opacity: 0, y: -6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -6 }} className="ui absolute inset-x-2 top-11 flex h-8 items-center gap-2 rounded-full bg-white/85 pl-3 pr-3 text-[12px] font-semibold text-black shadow-[0_0_0_0.5px_rgb(0_0_0/0.12),0_6px_16px_-8px_rgb(0_0_0/0.3)] backdrop-blur-xl">
              <Search size={13} strokeWidth={2.4} className="shrink-0 text-black/50" />
              <input autoFocus value={find} onChange={(e) => setFind(e.target.value)} placeholder="Find on this page" aria-label="Find on this page" className="min-w-0 flex-1 bg-transparent placeholder:text-black/40" />
              <span className="tabular shrink-0 whitespace-nowrap text-black/50">{find ? `${hits} found` : ""}</span>
            </motion.label>
          )}
          {list && (
            <motion.div key="list" initial={{ opacity: 0, y: -6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -6 }} className="ui absolute right-3 top-12 w-[170px] rounded-[14px] bg-white/85 p-1.5 text-[12.5px] font-semibold text-black shadow-[0_0_0_0.5px_rgb(0_0_0/0.12),0_10px_24px_-10px_rgb(0_0_0/0.35)] backdrop-blur-xl">
              {marks.length === 0 ? (
                <p className="px-2 py-1.5 font-medium text-black/55">No bookmarks yet. Press the bookmark to keep this page.</p>
              ) : (
                marks.map((m) => (
                  <button key={m} type="button" onClick={() => { go(m); setList(false) }} className="flex w-full justify-between rounded-[9px] px-2 py-1.5 hover:bg-black/[0.06]">
                    <span>Page {m}</span>
                    {m === page && <span className="text-black/45">Here</span>}
                  </button>
                ))
              )}
            </motion.div>
          )}
        </AnimatePresence>
        <motion.div animate={{ opacity: chrome ? 1 : 0 }} transition={{ duration: 0.15 }} className="ui tabular absolute bottom-2.5 left-1/2 -translate-x-1/2 whitespace-nowrap rounded-full bg-white/60 px-3.5 py-1.5 text-[12px] font-semibold text-black/75 shadow-[0_0_0_0.5px_rgb(0_0_0/0.1)] backdrop-blur-xl">
          Page {page} of {b.pages} · {timeLeft(b.pages - page).replace("About ", "")}
        </motion.div>
      </motion.div>
    </>
  )
}
