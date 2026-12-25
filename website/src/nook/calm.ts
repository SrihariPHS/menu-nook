/**
 * While the page's own notch is opening or closing, nothing else asks for the same frames: clouds hold still and
 * clocks wait for their next second.
 */
let until = 0
export const calm = (ms: number) => void (until = Math.max(until, performance.now() + ms))
/** Settles once nothing is moving. */
export async function still() {
  while (isCalm()) await new Promise((r) => setTimeout(r, until - performance.now() + 20))
}
export const isCalm = (now = performance.now()) => now < until
