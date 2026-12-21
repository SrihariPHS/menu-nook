// A small take on Nook's Finding: one place to type, the best answer first, the same letters always
// giving the same order. It covers what the site can show for real; apps and sites are explained.

export type Answer =
  | { kind: "timer"; title: string; detail: string; seconds: number; name: string }
  | { kind: "todo"; title: string; detail: string; text: string; when?: string }
  | { kind: "sum"; title: string; detail: string; value: string }
  | { kind: "app"; title: string; detail: string; icon: string }
  | { kind: "site"; title: string; detail: string; url: string }
  | { kind: "tool"; title: string; detail: string; tool: ToolId }
  | { kind: "section"; title: string; detail: string; target: string }
  | { kind: "web"; title: string; detail: string; query: string }

export type ToolId = "home" | "timer" | "plan" | "clipboard" | "book" | "music"

const tools: { id: ToolId; name: string; words: string[]; detail: string }[] = [
  { id: "home", name: "Home", words: ["home"], detail: "The date, a timer, your book, your next to-do" },
  { id: "timer", name: "Timer", words: ["timer", "countdown", "alarm", "study", "focus"], detail: "Turn the dial or type a time" },
  { id: "plan", name: "Plan", words: ["plan", "todo", "to-do", "notes", "reminders", "tasks"], detail: "To-dos, notes and reminders" },
  { id: "clipboard", name: "Clipboard", words: ["clipboard", "clips", "copied", "paste"], detail: "What you copied, kept" },
  { id: "book", name: "Book", words: ["book", "read", "pdf", "reader", "shelf"], detail: "A PDF reader that keeps your place" },
  { id: "music", name: "Music", words: ["music", "spotify", "song", "playing", "volume"], detail: "What's playing, and its volume" },
]

const apps: [string, string][] = [
  ["Calculator", "calculator"], ["Calendar", "calendar"], ["Safari", "safari"], ["Mail", "mail"], ["Messages", "messages"],
  ["Notes", "notes"], ["Finder", "finder"], ["Photos", "photos"], ["Maps", "maps"], ["Reminders", "reminders"],
  ["System Settings", "settings"], ["Terminal", "terminal"], ["Xcode", "xcode"], ["Preview", "preview"], ["FaceTime", "facetime"],
]

const sites: [string, string][] = [
  ["WhatsApp", "https://web.whatsapp.com"], ["YouTube", "https://www.youtube.com"], ["Instagram", "https://www.instagram.com"],
  ["X", "https://x.com"], ["Pinterest", "https://www.pinterest.com"], ["Wikipedia", "https://www.wikipedia.org"],
]

const sections: [string, string, string[]][] = [
  ["Install Nook", "install", ["download", "install", "get", "mac", "windows", "update"]],
  ["Questions", "faq", ["faq", "questions", "help", "battery", "privacy", "free"]],
  ["How it opens", "craft", ["pour", "bloom", "opens", "motion", "how"]],
  ["Notch, island or dot", "shapes", ["beside", "live", "camera", "dots", "pills", "closed", "notch", "island", "dot"]],
  ["Watch it work", "tour", ["watch", "video", "tour", "demo"]],
]

/** Letters in order, a missing or swapped letter, and prefixes: "clpbrd", "timre", "cal". */
export function score(query: string, name: string): number {
  const q = query.toLowerCase().trim()
  const s = name.toLowerCase()
  if (!q) return 0
  if (s === q) return 100
  if (s.startsWith(q)) return 90 - (s.length - q.length) * 0.5
  if (s.split(/\s+/).some((w) => w.startsWith(q))) return 75
  if (q.length >= 3 && s.includes(q)) return 60
  if (q.length >= 4 && editDistance(q, s.slice(0, q.length)) <= 1) return 55
  let i = 0
  for (const ch of s) if (ch === q[i]) i++
  if (i === q.length && q.length >= 3) return 40 + (q.length / s.length) * 10
  return 0
}

function editDistance(a: string, b: string) {
  const d = Array.from({ length: a.length + 1 }, (_, i) => [i, ...Array(b.length).fill(0)])
  for (let j = 1; j <= b.length; j++) d[0][j] = j
  for (let i = 1; i <= a.length; i++)
    for (let j = 1; j <= b.length; j++) {
      d[i][j] = Math.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1))
      if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) d[i][j] = Math.min(d[i][j], d[i - 2][j - 2] + 1)
    }
  return d[a.length][b.length]
}

const unit = /^(\d+(?:\.\d+)?)\s*(h|hr|hrs|hours?|m|min|mins|minutes?|s|sec|secs|seconds?)$/i
/** "25m", "1h30", "90s", "1:30:00" → seconds. */
export function duration(word: string): number | null {
  const w = word.trim().toLowerCase()
  const hm = w.match(/^(\d+)h(\d{1,2})m?$/)
  if (hm) return +hm[1] * 3600 + +hm[2] * 60
  const u = w.match(unit)
  if (u) {
    const v = parseFloat(u[1])
    const k = u[2][0]
    return Math.round(k === "h" ? v * 3600 : k === "m" ? v * 60 : v)
  }
  return null
}

function clockTime(text: string): { seconds: number; label: string } | null {
  const m = text.match(/^(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$/i)
  if (!m || (!m[2] && !m[3] && !/^at\s/i.test(text))) return null
  let h = +m[1]
  const min = m[2] ? +m[2] : 0
  if (h > 23 || min > 59) return null
  const now = new Date()
  const ap = m[3]?.toLowerCase()
  if (ap === "pm" && h < 12) h += 12
  if (ap === "am" && h === 12) h = 0
  const target = new Date(now)
  target.setHours(h, min, 0, 0)
  if (!ap && h < 12 && target <= now) target.setHours(h + 12)
  if (target <= now) target.setDate(target.getDate() + 1)
  return { seconds: Math.round((target.getTime() - now.getTime()) / 1000), label: target.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }).toLowerCase() }
}

const dayWords = /\b(today|tonight|tomorrow|monday|tuesday|wednesday|thursday|friday|saturday|sunday|next week|this evening|this afternoon)\b/i
const timeWords = /\b(at\s+\d{1,2}(:\d{2})?\s*(am|pm)?|\d{1,2}(:\d{2})?\s*(am|pm)|in\s+\d+\s*(m|min|minutes|h|hours?))\b/i

function sum(text: string): string | null {
  const pct = text.match(/^(\d+(?:\.\d+)?)\s*%\s*of\s*(\d+(?:\.\d+)?)$/i)
  if (pct) return fmt((+pct[1] / 100) * +pct[2])
  const t = text.replace(/×|x/gi, "*").replace(/÷/g, "/").replace(/\s+/g, "")
  if (!/^[\d.+\-*/()%]+$/.test(t) || !/[+\-*/%]/.test(t) || !/\d/.test(t)) return null
  try {
    // Only digits and operators reach here.
    const v = Function(`"use strict";return (${t.replace(/(\d+(?:\.\d+)?)%/g, "($1/100)")})`)()
    return typeof v === "number" && isFinite(v) ? fmt(v) : null
  } catch {
    return null
  }
}
const fmt = (v: number) => (Number.isInteger(v) ? v.toLocaleString() : (+v.toFixed(6)).toLocaleString(undefined, { maximumFractionDigits: 6 }))

export function find(input: string): Answer[] {
  const text = input.trim()
  if (!text) return []
  const out: (Answer & { score: number })[] = []
  const words = text.split(/\s+/)

  // A time: "25m tea", "tea 25m", "1h30", "in 20m", "3:30pm call", "at 9".
  const firstD = duration(words[0])
  const lastD = words.length > 1 ? duration(words[words.length - 1]) : null
  const inD = text.match(/^in\s+(\S+)(.*)$/i)
  let timer: { seconds: number; name: string; detail?: string } | null = null
  if (firstD) timer = { seconds: firstD, name: words.slice(1).join(" ") }
  else if (lastD && !dayWords.test(text)) timer = { seconds: lastD, name: words.slice(0, -1).join(" ") }
  else if (inD && duration(inD[1])) timer = { seconds: duration(inD[1])!, name: inD[2].trim() }
  else {
    const ct = clockTime(words[0]) ?? clockTime(words.slice(0, 2).join(" "))
    if (ct && !dayWords.test(text)) {
      const used = clockTime(words[0]) ? 1 : 2
      timer = { seconds: ct.seconds, name: words.slice(used).join(" "), detail: `Ends at ${ct.label}` }
    }
  }
  if (timer && timer.seconds > 0 && timer.seconds <= 24 * 3600) {
    const name = timer.name ? cap(timer.name) : "Timer"
    out.push({ kind: "timer", title: timer.name ? `${name}` : "Timer", detail: timer.detail ?? `${humanize(timer.seconds)} · ends at ${endAt(timer.seconds)}`, seconds: timer.seconds, name, score: 120 })
  }

  const s = sum(text)
  if (s != null) out.push({ kind: "sum", title: s, detail: `${text} · Return copies it`, value: s, score: 130 })

  if (dayWords.test(text) || (timeWords.test(text) && !timer)) {
    const when = (text.match(dayWords)?.[0] ?? "") + (text.match(timeWords) ? ` ${text.match(timeWords)![0]}` : "")
    const title = cap(text.replace(dayWords, "").replace(timeWords, "").replace(/\s+/g, " ").trim()) || "To-do"
    out.push({ kind: "todo", title, detail: `To-do with a reminder · ${when.trim()}`, text: title, when: when.trim(), score: 110 })
  }

  const q = text.toLowerCase()
  for (const t of tools) {
    const sc = Math.max(score(q, t.name), ...t.words.map((w) => score(q, w) - 4))
    if (sc > 0) out.push({ kind: "tool", title: t.name, detail: t.detail, tool: t.id, score: sc + 2 })
  }
  for (const [name, icon] of apps) {
    const sc = score(q, name)
    if (sc > 0) out.push({ kind: "app", title: name, detail: "App", icon, score: sc })
  }
  for (const [name, url] of sites) {
    const sc = score(q, name)
    if (sc > 0) out.push({ kind: "site", title: name, detail: "Website, in a small window", url, score: sc - 1 })
  }
  for (const [name, target, ws] of sections) {
    const sc = Math.max(score(q, name), ...ws.map((w) => score(q, w) - 6))
    if (sc > 0) out.push({ kind: "section", title: name, detail: "On this page", target, score: sc - 8 })
  }

  if (!out.some((a) => a.kind === "todo") && words.length >= 2 && !timer && s == null)
    out.push({ kind: "todo", title: cap(text), detail: "Keep as a to-do", text: cap(text), score: 30 })
  out.push({ kind: "web", title: "Search the web", detail: text, query: text, score: 1 })

  // Ties go by kind, never by what loaded first.
  const order: Answer["kind"][] = ["sum", "timer", "todo", "tool", "app", "site", "section", "web"]
  return out
    .sort((a, b) => b.score - a.score || order.indexOf(a.kind) - order.indexOf(b.kind) || a.title.localeCompare(b.title))
    .slice(0, 5)
    .map(({ score: _s, ...a }) => a as Answer)
}

const cap = (s: string) => (s ? s[0].toUpperCase() + s.slice(1) : s)
export function humanize(sec: number) {
  const h = Math.floor(sec / 3600)
  const m = Math.round((sec % 3600) / 60)
  if (sec < 60) return `${sec} seconds`
  return [h ? `${h} h` : "", m ? `${m} min` : ""].filter(Boolean).join(" ")
}
const endAt = (sec: number) => new Date(Date.now() + sec * 1000).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }).toLowerCase()
