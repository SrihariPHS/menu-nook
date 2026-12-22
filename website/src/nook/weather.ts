import { still } from "./calm"
import { useEffect, useState } from "react"

/** Nook's weather comes from Open-Meteo. The page guesses the city from your time zone, so it never asks where you are. */
export type Weather = { city: string; temp: number; condition: string; code: number; day: boolean }

const conditions: [number[], string][] = [
  [[0], "Clear"], [[1], "Mostly clear"], [[2], "Partly cloudy"], [[3], "Cloudy"], [[45, 48], "Fog"],
  [[51, 53, 55, 56, 57], "Drizzle"], [[61, 63, 65, 66, 67, 80, 81, 82], "Rain"], [[71, 73, 75, 77, 85, 86], "Snow"], [[95, 96, 99], "Storms"],
]
const describe = (code: number) => conditions.find(([c]) => c.includes(code))?.[1] ?? "Cloudy"

let cached: Promise<Weather | null> | null = null
function load(): Promise<Weather | null> {
  if (cached) return cached
  cached = (async () => {
    try {
      const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
      const city = zone.split("/").pop()!.replace(/_/g, " ")
      if (!city || zone.startsWith("Etc")) return null
      const geo = await fetch(`https://geocoding-api.open-meteo.com/v1/search?name=${encodeURIComponent(city)}&count=1`).then((r) => r.json())
      const at = geo.results?.[0]
      if (!at) return null
      const fahrenheit = /^(America\/(New_York|Chicago|Denver|Los_Angeles|Phoenix|Anchorage|Detroit|Indiana|Boise)|Pacific\/Honolulu)/.test(zone)
      const now = await fetch(
        `https://api.open-meteo.com/v1/forecast?latitude=${at.latitude}&longitude=${at.longitude}&current=temperature_2m,weather_code,is_day${fahrenheit ? "&temperature_unit=fahrenheit" : ""}`,
      ).then((r) => r.json())
      const c = now.current
      return { city: at.name, temp: Math.round(c.temperature_2m), code: c.weather_code, condition: describe(c.weather_code), day: !!c.is_day }
    } catch {
      return null
    }
  })()
  return cached
}

export function useWeather() {
  const [w, set] = useState<Weather | null>(null)
  useEffect(() => {
    let live = true
    void load().then(async (v) => {
      await still()
      if (live) set(v)
    })
    return () => {
      live = false
    }
  }, [])
  return w
}
