import { Reveal } from "@/components/site/Reveal"

const points = [
  ["It won't slow you down", "Leave it open all day. Your other apps have the computer to themselves."],
  ["It won't drain your battery", "When you're not using Nook, it does next to nothing."],
  ["Off is off", "Turn off ClipSync or Tandem and nothing of theirs keeps running. Nook is as quiet as if you'd never turned them on."],
]

/** What Nook costs while it's closed. The 0% was measured with it closed and no timers, on a Mac and on Windows 11. */
export function AtRest() {
  return (
    <section id="at-rest" className="relative px-6 py-[14vh] text-white">
      <div className="mx-auto grid max-w-[1000px] items-center gap-12 lg:grid-cols-[1fr_1fr]">
        <Reveal>
          <div className="display tabular text-[clamp(120px,19vw,260px)] leading-[0.85] tracking-[-0.05em]">0%</div>
          <p className="ui mt-5 text-[14px] font-medium text-white/70">of your computer's power, while Nook is closed</p>
        </Reveal>
        <Reveal delay={0.08}>
          <h2 className="display text-[clamp(34px,4vw,56px)]">Endlessly polished, so you never notice it.</h2>
          <dl className="mt-8 flex flex-col gap-6">
            {points.map(([title, body]) => (
              <div key={title}>
                <dt className="ui text-[16px] font-semibold">{title}</dt>
                <dd className="mt-1 max-w-[440px] text-[15px] leading-relaxed text-white/80">{body}</dd>
              </div>
            ))}
          </dl>
        </Reveal>
      </div>
    </section>
  )
}
