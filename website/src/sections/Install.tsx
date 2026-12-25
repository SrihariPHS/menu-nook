import { ArrowUpRight } from "lucide-react"
import { CopyButton } from "@/components/motion/copy-button"
import { BouncyAccordion } from "@/components/motion/bouncy-accordion"
import { onWindows } from "@/lib/platform"

export const links = {
  repo: "https://github.com/SrihariPHS/menu-nook",
  changelog: "https://github.com/SrihariPHS/menu-nook/blob/main/CHANGELOG.md",
  agents: "https://github.com/SrihariPHS/menu-nook/blob/main/AGENTS.md",
}
/** One line for each computer. It fetches Nook from its GitHub release and opens it. */
const ways = {
  mac: { name: "Mac", app: "Terminal", line: "curl -fsSL https://nook.inkwork.studio/mac.txt | bash", needs: "macOS 26 or later" },
  windows: { name: "Windows", app: "PowerShell", line: "irm https://nook.inkwork.studio/windows.txt | iex", needs: "Windows 11" },
}

const faq = [
  {
    id: "notch",
    title: "Does it work on a Mac without a notch?",
    description: "Yes. On a display without one, Nook is a small island at the top of the screen, or a dot by the camera if you'd rather see less. It opens the same way.",
  },
  {
    id: "windows",
    title: "Is it the same on Windows?",
    description: "It's the same Nook, built from the same source: the same pages, look and typing. A few things only a Mac has are left out, such as Apple Reminders, Calendar, Messages and tidying menu bar icons.",
  },
  {
    id: "permissions",
    title: "What will it ask for?",
    description: "Only what a tool needs, when you first use it. Mirror asks for the camera. Syncing Plan with Apple Reminders and Calendar is off until you turn it on.",
  },
  {
    id: "clipsync",
    title: "What do I need to copy between my devices?",
    description: "On a Mac, nothing more: ClipSync is inside Nook, off until you turn it on in Settings. A phone needs no app, only its camera to scan the code. Another Mac needs Nook, and a Windows or Linux computer needs ClipSync.",
  },
  {
    id: "line",
    title: "What does the line do?",
    description: "It downloads Nook from its page on GitHub, puts it with your apps and opens it. Run it again to update. Some work computers may still block it.",
  },
  {
    id: "updates",
    title: "How does it update?",
    description: "On a Mac, by itself, or right away with nook update. On Windows, run the line above again. What changed is in the changelog.",
  },
  {
    id: "agents",
    title: "Can scripts and AI agents use it?",
    description: "Yes. Everything has a command, like nook timer 25m tea or nook plan list --json. AGENTS.md in the repository explains how to control it and add a tool.",
  },
  {
    id: "who",
    title: "Who makes it?",
    description: "One person, as a portfolio project. It's a real app, used every day and free to install, but it comes with no warranty or support promises.",
  },
]

export function Install() {
  return (
    <section id="install" className="dark relative px-6 pb-[14vh] pt-[16vh] text-white">
      <div className="mx-auto max-w-[1180px]">
        <div className="mx-auto max-w-[760px] text-center">
          <h2 className="display text-[clamp(48px,7vw,104px)]">Get Nook.</h2>
          <p className="lede mx-auto mt-5 max-w-[480px] text-white/80">Free. Copy the line for your computer, paste it in and press {onWindows ? "Enter" : "Return"}. Nook opens by itself.</p>
          <div className="mx-auto mt-10 flex max-w-[680px] flex-col gap-6 text-left">
            {(onWindows ? [ways.windows, ways.mac] : [ways.mac, ways.windows]).map((w) => (
              <div key={w.name}>
                <div className="ui flex items-baseline justify-between px-5">
                  <h3 className="text-[17px] font-semibold">{w.name}</h3>
                  <p className="text-[13px] text-white/70">Paste into {w.app}. {w.needs}</p>
                </div>
                <div className="ui mt-2 flex items-center gap-2 rounded-full bg-black/35 py-1.5 pl-5 pr-1.5 backdrop-blur-xl">
                  <code className="min-w-0 flex-1 overflow-x-auto whitespace-nowrap font-mono text-[13px] text-white/90 [scrollbar-width:none]" title={w.line}>
                    {w.line}
                  </code>
                  <CopyButton value={w.line} showLabel className="shrink-0 rounded-full bg-white px-4 text-black hover:bg-white/85" aria-label={`Copy the line for ${w.name}`} />
                </div>
              </div>
            ))}
          </div>
        </div>

        <div id="faq" className="mx-auto mt-[12vh] grid max-w-[1000px] gap-10 rounded-[32px] bg-white/[0.08] p-6 shadow-[inset_0_0_0_1px_rgb(255_255_255/0.08)] backdrop-blur-2xl sm:p-10 lg:grid-cols-[0.8fr_1.2fr]">
          <div>
            <h2 className="display text-[clamp(32px,3.6vw,48px)]">Questions</h2>
            <p className="mt-3 text-[15px] leading-relaxed text-white/65">
              Anything else is in the{" "}
              <a href={links.repo} className="underline decoration-white/30 underline-offset-4 hover:decoration-white">
                repository
              </a>
              .
            </p>
          </div>
          <div className="min-w-0">
            <BouncyAccordion items={faq} defaultValue="notch" className="ui" />
          </div>
        </div>
      </div>
    </section>
  )
}

export function Footer() {
  return (
    <footer className="dark relative overflow-hidden px-6 pt-16 text-white">
      <div className="mx-auto grid max-w-[1180px] gap-10 md:grid-cols-[1fr_auto]">
        <div className="ui max-w-[520px] text-[13px] leading-relaxed text-white/70">
          <p className="font-semibold text-white/90">Music on this page</p>
          <p className="mt-1">
            Clair de lune by Claude Debussy, a public-domain recording from Wikimedia Commons. Gymnopédie No. 1 by Erik Satie, recorded by Teknopazzo (CC0). Vivaldi's Spring, first movement, played by John Harrison (CC BY-SA 4.0). Weather from Open-Meteo.
          </p>
        </div>
        <nav className="ui flex flex-wrap gap-x-6 gap-y-2 text-[14px] font-semibold text-white/90" aria-label="Elsewhere">
          {[
            ["Source on GitHub", links.repo],
            ["What changed", links.changelog],
            ["Report a bug or an idea", "#feedback"],
            ["For AI agents", links.agents],
          ].map(([label, href]) => (
            <a key={href} href={href} className="inline-flex items-center gap-1 hover:text-white">
              {label} {!href.startsWith("#") && <ArrowUpRight size={14} strokeWidth={2.4} />}
            </a>
          ))}
        </nav>
      </div>
      <div aria-hidden className="display pointer-events-none mt-10 select-none text-center text-[clamp(120px,30vw,420px)] leading-[0.78] tracking-[-0.05em] text-white/25">
        Nook
      </div>
    </footer>
  )
}
