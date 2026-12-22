import { Reveal } from "@/components/site/Reveal"

const points = [
  ["It sleeps until it's needed", "No checking in the background. Nook wakes for the next thing that's due, then stops again."],
  ["A little memory, then less", "Pages open quickly and give their memory back once you've finished with them."],
  ["Kind to your battery", "Closed, it draws nothing and measures nothing. Even Stats only reads while you're looking."],
]

/** What Nook costs while it's closed. The 0% was measured with it closed and no timers, on a Mac and on Windows 11. */
export function AtRest() {
  return (
    <section id="at-rest" className="relative px-6 py-[14vh] text-white">
      <div className="mx-auto grid max-w-[1000px] items-center gap-12 lg:grid-cols-[1fr_1fr]">
        <Reveal>
          <div className="display tabular text-[clamp(120px,19vw,260px)] leading-[0.85] tracking-[-0.05em]">0%</div>
          <p className="ui mt-5 text-[14px] font-medium text-white/70">Processor use while closed, on Mac and Windows</p>
        </Reveal>
        <Reveal delay={0.08}>
          <h2 className="display text-[clamp(34px,4vw,56px)]">Endlessly polished to do nothing.</h2>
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
