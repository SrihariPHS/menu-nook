import { useEffect, useRef } from "react"
import { useReducedMotion, type MotionValue } from "motion/react"
import { isCalm } from "@/nook/calm"
import { cn } from "@/lib/utils"

/** The sky follows the visitor's own clock, as Nook's Home does. */
export type Daypart = "dawn" | "day" | "dusk" | "night"
export function daypart(d = new Date()): Daypart {
  const h = d.getHours() + d.getMinutes() / 60
  if (h >= 5 && h < 8) return "dawn"
  if (h >= 8 && h < 17) return "day"
  if (h >= 17 && h < 20.5) return "dusk"
  return "night"
}
export function greeting(d = new Date()) {
  const h = d.getHours()
  if (h >= 5 && h < 12) return "Good morning"
  if (h >= 12 && h < 17) return "Good afternoon"
  if (h >= 17 && h < 22) return "Good evening"
  return "Good night"
}

type RGB = [number, number, number]
const hex = (h: string): RGB => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16) / 255) as RGB
/** top, horizon, cloud light, cloud shade */
export const palettes: Record<Daypart, [string, string, string, string]> = {
  dawn: ["#4c5f8a", "#e3b9a6", "#fbe3d6", "#8b7f99"],
  day: ["#3f72ad", "#b4cbe0", "#ffffff", "#93a9c2"],
  dusk: ["#4b6180", "#b3b9c2", "#e6e9ee", "#6c7f98"],
  night: ["#070c1f", "#1d2a4a", "#3a4a6b", "#121a33"],
}

const VERT = `attribute vec2 p;void main(){gl_Position=vec4(p,0.,1.);}`
const FRAG = `precision mediump float;
uniform vec2 r;uniform float t;uniform vec3 top,hor,lit,shd;uniform float night,drift;
float h(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float n(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
return mix(mix(h(i),h(i+vec2(1,0)),f.x),mix(h(i+vec2(0,1)),h(i+vec2(1,1)),f.x),f.y);}
float fbm(vec2 p){float v=0.,a=.5;mat2 m=mat2(1.6,1.2,-1.2,1.6);for(int i=0;i<6;i++){v+=a*n(p);p=m*p;a*=.5;}return v;}
void main(){vec2 uv=gl_FragCoord.xy/r;vec2 q=vec2(uv.x*r.x/r.y,uv.y);
float y=1.-uv.y;vec3 sky=mix(top,hor,smoothstep(0.,1.,y*1.05));
vec2 w=q*1.6+vec2(t*.012+drift,t*.004);
float c=fbm(w+fbm(w*1.7+t*.01)*.9);
float band=smoothstep(.15,.95,y)*.85+.15;
float cl=smoothstep(.46,.86,c)*band;
float rim=smoothstep(.55,.95,fbm(w*1.2+vec2(.3,.1)));
vec3 cloud=mix(shd,lit,rim);
vec3 col=mix(sky,cloud,cl*.9);
if(night>.5){vec2 g=gl_FragCoord.xy*.32;vec2 id=floor(g);vec2 f=fract(g)-.5;vec2 o=vec2(h(id+3.1),h(id+7.7))-.5;float on=step(.982,h(id));float s=on*smoothstep(.26,0.,length(f-o*.5))*(.65+.35*sin(t*1.1+h(id)*40.));col+=vec3(s)*(1.-cl)*.85*(1.-y*.8);}
col+=(h(gl_FragCoord.xy+t)-.5)*.018;
gl_FragColor=vec4(col,1.);}`

/** The page's own sky: the visitor's time of day, never the black of night (the notch has to show against it). */
export const brightPart = (d = new Date()): Daypart => (daypart(d) === "night" ? "dusk" : daypart(d))

export function Sky({ part, to, blend, className, drift = 0, still = false }: { part?: Daypart; to?: Daypart; blend?: MotionValue<number>; className?: string; drift?: number; still?: boolean }) {
  const ref = useRef<HTMLCanvasElement>(null)
  const reduce = useReducedMotion()
  const which = part ?? daypart()

  useEffect(() => {
    const canvas = ref.current
    if (!canvas) return
    const gl = canvas.getContext("webgl", { antialias: false, premultipliedAlpha: false, powerPreference: "low-power" })
    if (!gl) {
      canvas.style.background = `linear-gradient(${palettes[which][0]}, ${palettes[which][1]})`
      return
    }
    const sh = (type: number, src: string) => {
      const s = gl.createShader(type)!
      gl.shaderSource(s, src)
      gl.compileShader(s)
      return s
    }
    const prog = gl.createProgram()!
    gl.attachShader(prog, sh(gl.VERTEX_SHADER, VERT))
    gl.attachShader(prog, sh(gl.FRAGMENT_SHADER, FRAG))
    gl.linkProgram(prog)
    gl.useProgram(prog)
    const buf = gl.createBuffer()
    gl.bindBuffer(gl.ARRAY_BUFFER, buf)
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW)
    const loc = gl.getAttribLocation(prog, "p")
    gl.enableVertexAttribArray(loc)
    gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0)
    const u = (k: string) => gl.getUniformLocation(prog, k)
    const from = palettes[which].map(hex)
    const goal = palettes[to ?? which].map(hex)
    const colours = (k: number) => {
      ;(["top", "hor", "lit", "shd"] as const).forEach((name, i) => gl.uniform3fv(u(name), from[i].map((v, j) => v + (goal[i][j] - v) * k)))
    }
    colours(blend?.get() ?? 0)
    gl.uniform1f(u("night"), which === "night" ? 1 : 0)
    gl.uniform1f(u("drift"), drift)

    // Clouds are soft: half resolution is plenty, and costs a quarter.
    // A phone gets by on less, and its clouds hold nearly still while the page is moving under a finger.
    const touch = matchMedia("(pointer: coarse)").matches
    const scale = touch ? 0.6 : Math.min(window.devicePixelRatio, 2) * 0.5
    const size = () => {
      const { width, height } = canvas.getBoundingClientRect()
      canvas.width = Math.max(1, Math.round(width * scale))
      canvas.height = Math.max(1, Math.round(height * scale))
      gl.viewport(0, 0, canvas.width, canvas.height)
      gl.uniform2f(u("r"), canvas.width, canvas.height)
    }
    // Its own clock, so it picks up where it was after a wait.
    let clock = 40
    let drawn = performance.now()
    const time = u("t")
    const draw = (now: number) => {
      clock += Math.min(0.1, Math.max(0, now - drawn) / 1000)
      drawn = now
      gl.uniform1f(time, clock)
      gl.drawArrays(gl.TRIANGLES, 0, 3)
    }
    size()
    draw(performance.now())

    let raf = 0
    let visible = false
    let last = 0
    let looked = 0
    let shown = true
    let scrolled = -1000
    const onScroll = () => (scrolled = performance.now())
    if (touch) window.addEventListener("scroll", onScroll, { passive: true })
    const loop = (now: number) => {
      raf = requestAnimationFrame(loop)
      if (now - last < (touch && (now - scrolled < 200 || isCalm(now)) ? 700 : 33)) return // thirty frames a second is plenty for clouds
      // A closed notch still counts as on screen: don't draw the sky inside it.
      if (now - looked > 300) {
        looked = now
        shown = canvas.checkVisibility?.({ visibilityProperty: true }) ?? true
      }
      if (!shown) return
      last = now
      draw(now)
    }
    const moving = !reduce && !still
    const io = new IntersectionObserver(([e]) => {
      visible = e.isIntersecting
      cancelAnimationFrame(raf)
      if (visible && moving) raf = requestAnimationFrame(loop)
    })
    io.observe(canvas)
    const ro = new ResizeObserver(() => {
      size()
      draw(performance.now())
    })
    ro.observe(canvas)
    const onVis = () => {
      cancelAnimationFrame(raf)
      if (!document.hidden && visible && moving) raf = requestAnimationFrame(loop)
    }
    document.addEventListener("visibilitychange", onVis)
    // Scrolling moves the sky towards evening. When it isn't drifting, that change draws its own frame.
    const offBlend = blend?.on("change", (k) => {
      colours(k)
      if (!moving || !visible) draw(performance.now())
    })
    return () => {
      offBlend?.()
      window.removeEventListener("scroll", onScroll)
      cancelAnimationFrame(raf)
      io.disconnect()
      ro.disconnect()
      document.removeEventListener("visibilitychange", onVis)
      // Not loseContext(): a remount gets this same context back, and a lost one draws nothing.
      gl.deleteProgram(prog)
      gl.deleteBuffer(buf)
    }
  }, [which, to, blend, reduce, still, drift])

  return <canvas ref={ref} aria-hidden className={cn("block h-full w-full", className)} />
}
