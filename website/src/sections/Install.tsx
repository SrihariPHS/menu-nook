import { ArrowDownToLine, ArrowUpRight } from "lucide-react"
import { CopyButton } from "@/components/motion/copy-button"
import { BouncyAccordion } from "@/components/motion/bouncy-accordion"
import { PressButton } from "@/components/ui/press-button"
import { onWindows } from "@/lib/platform"

export const links = {
  mac: "https://github.com/SrihariPHS/menu-nook/releases/download/beta-3/Nook-Mac.zip",
  windows: "https://github.com/SrihariPHS/menu-nook/releases/download/beta-4/Nook-Windows-x64.zip",
  repo: "https://github.com/SrihariPHS/menu-nook",
  changelog: "https://github.com/SrihariPHS/menu-nook/blob/main/CHANGELOG.md",
  agents: "https://github.com/SrihariPHS/menu-nook/blob/main/AGENTS.md",
}
const curl = "curl -fsSL https://raw.githubusercontent.com/SrihariPHS/menu-nook/main/scripts/install.sh | bash"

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
    id: "open",
    title: "macOS says it can't check it. Is that right?",
    description: "Nook is signed but not notarized by Apple, so macOS may block it the first time. Open System Settings, then Privacy & Security, and choose Open Anyway.",
  },
  {
    id: "smartscreen",
    title: "Windows says it doesn't recognise it. Is that right?",
    description: "Yes. Nook isn't signed for Windows yet, so SmartScreen asks the first time. Choose More info, then Run anyway.",
  },
  {
    id: "updates",
    title: "How does it update?",
    description: "By itself. Nook installs new versions in the background, or right away with nook update. What changed is in the changelog.",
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
          <p className="lede mx-auto mt-5 max-w-[480px] text-white/80">Free, for macOS 26 and Windows 11. On a Mac, move it to Applications. On Windows, unzip it and open Nook.</p>
          <div className="mt-9 flex flex-wrap items-center justify-center gap-3">
            {(onWindows ? ["windows", "mac"] : ["mac", "windows"]).map((id, i) => (
              <a key={id} href={id === "mac" ? links.mac : links.windows} className="contents">
                <PressButton
                  size="lg"
                  variant={i ? "ghost" : undefined}
                  className={i ? "h-[52px] rounded-full bg-white/15 px-6 text-[16px] font-semibold text-white backdrop-blur-xl hover:bg-white/25 hover:text-white" : "h-[52px] rounded-full bg-white px-7 text-[16px] font-semibold text-black hover:opacity-100"}
                >
                  <ArrowDownToLine size={18} strokeWidth={2.4} /> Download for {id === "mac" ? "Mac" : "Windows"}
                </PressButton>
              </a>
            ))}
          </div>
          <div className="ui mx-auto mt-7 flex max-w-[640px] items-center gap-2 rounded-full bg-black/35 py-1.5 pl-5 pr-1.5 text-left backdrop-blur-xl">
            <code className="min-w-0 flex-1 truncate font-mono text-[13px] text-white/85" title={curl}>
              {curl}
            </code>
            <CopyButton value={curl} showLabel className="shrink-0 rounded-full bg-white/15 px-3 text-white hover:bg-white/25" aria-label="Copy the install command" />
          </div>
          <p className="ui mt-3 text-[13px] text-white/55">Or on a Mac, paste this into Terminal. It installs the newest build.</p>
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
