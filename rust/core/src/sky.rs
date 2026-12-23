//! The weather: what a forecast says, what to say about it, and how much of everything to draw.

use crate::{Calendar, Date};
use serde::{Deserialize, Serialize};

/// The weather as drawn: how much cloud, rain, snow and light there is.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Scene {
    pub cloud: f64,
    pub rain: f64,
    pub snow: f64,
    pub storm: bool,
    /// -1 (the middle of the night) to 1 (midday): the sun's height.
    pub sun: f64,
    /// 0 at sunrise, 1 at sunset (or across the night, for the moon).
    pub travel: f64,
}

/// Sunrise and sunset when known, else 6:15 and 18:45.
pub fn light(now: Date, sunrise: Option<Date>, sunset: Option<Date>, cal: &Calendar) -> (f64, f64) {
    let clock = |d: Option<Date>, or: f64| {
        d.map_or(or, |d| {
            let p = cal.parts(d);
            f64::from(p.hour) + f64::from(p.minute) / 60.0
        })
    };
    let rise = clock(sunrise, 6.25);
    let set = clock(sunset, 18.75).max(rise + 1.0);
    let hour = now.since(cal.start_of_day(now)) / 3600.0;
    if (rise..=set).contains(&hour) {
        let t = (hour - rise) / (set - rise);
        return ((t * std::f64::consts::PI).sin(), t);
    }
    let night = 24.0 - (set - rise);
    let t = if hour > set { hour - set } else { hour + 24.0 - set } / night;
    (-(t * std::f64::consts::PI).sin(), t)
}

impl Scene {
    pub fn new(code: Option<i64>, now: Date, sunrise: Option<Date>, sunset: Option<Date>, cal: &Calendar) -> Scene {
        let (sun, travel) = light(now, sunrise, sunset, cal);
        let (cloud, rain, snow, storm) = match code.unwrap_or(-1) {
            0 => (0.08, 0.0, 0.0, false),
            1 => (0.25, 0.0, 0.0, false),
            2 => (0.5, 0.0, 0.0, false),
            3 => (0.85, 0.0, 0.0, false),
            45 | 48 => (0.95, 0.0, 0.0, false),
            51 | 53 | 55 | 56 | 57 => (0.8, 0.35, 0.0, false),
            61 | 80 => (0.8, 0.5, 0.0, false),
            63 | 66 | 81 => (0.9, 0.75, 0.0, false),
            65 | 67 | 82 => (1.0, 1.0, 0.0, false),
            71 | 73 | 75 | 77 | 85 | 86 => (0.85, 0.0, 0.8, false),
            95 | 96 | 99 => (1.0, 0.9, 0.0, true),
            _ => (0.2, 0.0, 0.0, false),
        };
        Scene { cloud, rain, snow, storm, sun, travel }
    }
}

pub fn words(code: i64) -> &'static str {
    match code {
        0 => "Clear",
        1 => "Mostly clear",
        2 => "Partly cloudy",
        3 => "Cloudy",
        45 | 48 => "Fog",
        51..=57 => "Drizzle",
        61 | 63 | 65 | 66 | 67 => "Rain",
        71..=77 | 85 | 86 => "Snow",
        80..=82 => "Showers",
        95..=99 => "Storms",
        _ => "Weather",
    }
}

pub fn symbol(code: i64, night: bool) -> &'static str {
    match code {
        0 | 1 if night => "moon.stars.fill",
        0 | 1 => "sun.max.fill",
        2 if night => "cloud.moon.fill",
        2 => "cloud.sun.fill",
        45 | 48 => "cloud.fog.fill",
        51..=57 => "cloud.drizzle.fill",
        61..=67 | 80..=82 => "cloud.rain.fill",
        71..=77 | 85 | 86 => "cloud.snow.fill",
        95..=99 => "cloud.bolt.rain.fill",
        _ => "cloud.fill",
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Hour {
    pub at: Date,
    pub temperature: f64,
    pub code: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rain: Option<i64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Day {
    /// Midnight where the place is.
    pub at: Date,
    pub code: i64,
    pub high: f64,
    pub low: f64,
    /// Chance in percent, then millimetres.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rain: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub amount: Option<f64>,
    /// The day's strongest wind in km/h, and its highest UV index.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wind: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub uv: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sunrise: Option<Date>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sunset: Option<Date>,
}

/// What the next while is like, for one plain sentence.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Outlook {
    RainFrom(Date),
    RainUntil(Date),
    RainAllDay,
    RainAround(Date),
    Warmer(f64),
    Cooler(f64),
    Same,
    Dry,
}

/// Open-Meteo's reply, kept so the notch opens with the last reading at once.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Report {
    pub fetched: Date,
    pub temperature: f64,
    pub code: i64,
    pub high: f64,
    pub low: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sunrise: Option<Date>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sunset: Option<Date>,
    pub hours: Vec<Hour>,
    // These can be missing, so a reading saved by an older Nook still opens.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub days: Option<Vec<Day>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub feels: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub humidity: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wind: Option<f64>,
    /// Seconds from GMT where the place is.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub offset: Option<i32>,
}

impl Hour {
    fn wet(&self) -> bool {
        self.rain.unwrap_or(if self.code >= 51 { 100 } else { 0 }) >= 50
    }
}

impl Report {
    pub fn is_stale(&self, now: Date) -> bool {
        self.days.is_none() || now.since(self.fetched) > 1800.0 || self.fetched > now
    }
    /// Days and hours are the place's own, wherever this Mac is.
    pub fn calendar(&self) -> Calendar {
        self.offset.and_then(Calendar::offset).unwrap_or_else(Calendar::here)
    }
    /// Today and the days after it, dropping any that have passed since the reading.
    pub fn week(&self, now: Date) -> Vec<Day> {
        let cal = self.calendar();
        let today = cal.start_of_day(now);
        self.days.iter().flatten().filter(|d| cal.start_of_day(d.at) >= today).copied().collect()
    }

    fn coming(&self, now: Date) -> impl Iterator<Item = &Hour> {
        self.hours.iter().filter(move |h| h.at > now - 3600.0)
    }

    /// How likely rain still is that day, and what to draw for it. Rain that has already fallen today, or that probably
    /// won't come, isn't what you want to know.
    pub fn ahead(&self, day: &Day, now: Date) -> (i64, i64) {
        let cal = self.calendar();
        let mut rain = day.rain.unwrap_or(if day.code >= 51 { 100 } else { 0 });
        let mut code = day.code;
        if cal.same_day(day.at, now) {
            let left: Vec<&Hour> = self.coming(now).filter(|h| cal.same_day(h.at, day.at)).collect();
            if !left.is_empty() {
                rain = left.iter().filter_map(|h| h.rain).max().unwrap_or(0);
                code = if rain >= 30 { wettest(&left).map_or(code, |h| h.code) } else { self.code };
            }
        }
        if code >= 51 && rain < 30 {
            code = 2;
        }
        (rain, code)
    }

    /// From now on when it's today, else every second hour from 6 am.
    pub fn hours_on(&self, day: Option<&Day>, now: Date, count: usize) -> Vec<Hour> {
        let cal = self.calendar();
        match day.filter(|d| !cal.same_day(d.at, now)) {
            None => self.coming(now).take(count).copied().collect(),
            Some(d) => {
                let from = d.at + 6.0 * 3600.0;
                let every = |h: &&Hour| h.at >= from && cal.parts(h.at).hour % 2 == 0;
                self.hours.iter().filter(every).take(count).copied().collect()
            }
        }
    }

    pub fn outlook(&self, day: Option<&Day>, now: Date) -> Outlook {
        let cal = self.calendar();
        let week = self.week(now);
        let Some(today) = week.first() else { return Outlook::Dry };
        if let Some(day) = day.filter(|d| d.at != today.at) {
            let wet: Vec<&Hour> = self.hours.iter().filter(|h| cal.same_day(h.at, day.at) && h.wet()).collect();
            if wet.len() >= 12 {
                return Outlook::RainAllDay;
            }
            if let Some(worst) = wettest(&wet) {
                return Outlook::RainAround(worst.at);
            }
            let gap = day.high - today.high;
            return if gap.abs() < 2.0 {
                Outlook::Same
            } else if gap > 0.0 {
                Outlook::Warmer(gap)
            } else {
                Outlook::Cooler(-gap)
            };
        }
        let mut ahead = self.coming(now).take(13);
        if self.code >= 51 {
            return ahead.skip(1).find(|h| !h.wet()).map_or(Outlook::RainAllDay, |h| Outlook::RainUntil(h.at));
        }
        ahead.find(|h| h.wet() && h.at > now).map_or(Outlook::Dry, |h| Outlook::RainFrom(h.at))
    }

    /// Only replies with times in seconds. Nothing when the shape isn't the one asked for.
    pub fn parse(data: &[u8], now: Date) -> Option<Report> {
        let r: Reply = serde_json::from_slice(data).ok()?;
        let (h, d) = (r.hourly, r.daily);
        let date = |v: f64| Date(v);
        let pick = |l: &Option<Vec<Option<f64>>>, i: usize| l.as_ref().and_then(|l| l.get(i).copied().flatten());
        let hours = h
            .time
            .iter()
            .zip(&h.temperature_2m)
            .zip(&h.weather_code)
            .enumerate()
            .map(|(i, ((t, temperature), code))| Hour {
                at: date(*t),
                temperature: *temperature,
                code: *code,
                rain: h.precipitation_probability.as_ref().and_then(|p| p.get(i).copied().flatten()),
            })
            .filter(|h| h.at > now - 3600.0)
            .collect();
        let (times, codes) = (d.time.unwrap_or_default(), d.weather_code.unwrap_or_default());
        let (highs, lows) = (d.temperature_2m_max, d.temperature_2m_min);
        let n = times.len().min(codes.len()).min(highs.len()).min(lows.len());
        let days = (0..n).map(|i| Day {
            at: date(times[i]),
            code: codes[i],
            high: highs[i],
            low: lows[i],
            rain: pick(&d.precipitation_probability_max, i).map(|v| v as i64),
            amount: pick(&d.precipitation_sum, i),
            wind: pick(&d.wind_speed_10m_max, i),
            uv: pick(&d.uv_index_max, i),
            sunrise: d.sunrise.get(i).copied().map(date),
            sunset: d.sunset.get(i).copied().map(date),
        });
        Some(Report {
            fetched: now,
            temperature: r.current.temperature_2m,
            code: r.current.weather_code,
            high: *highs.first()?,
            low: *lows.first()?,
            sunrise: d.sunrise.first().copied().map(date),
            sunset: d.sunset.first().copied().map(date),
            hours,
            days: Some(days.collect()),
            feels: r.current.apparent_temperature,
            humidity: r.current.relative_humidity_2m.map(|v| v as i64),
            wind: r.current.wind_speed_10m,
            offset: r.utc_offset_seconds,
        })
    }
}

/// The first of the likeliest to rain, as Swift's `max` finds it.
fn wettest<'a>(hours: &[&'a Hour]) -> Option<&'a Hour> {
    let mut best: Option<&Hour> = None;
    for h in hours {
        if best.is_none_or(|b| h.rain.unwrap_or(0) > b.rain.unwrap_or(0)) {
            best = Some(h);
        }
    }
    best
}

#[derive(Deserialize)]
struct Reply {
    utc_offset_seconds: Option<i32>,
    current: Current,
    hourly: Hourly,
    daily: Daily,
}
#[derive(Deserialize)]
struct Current {
    temperature_2m: f64,
    weather_code: i64,
    apparent_temperature: Option<f64>,
    relative_humidity_2m: Option<f64>,
    wind_speed_10m: Option<f64>,
}
#[derive(Deserialize)]
struct Hourly {
    time: Vec<f64>,
    temperature_2m: Vec<f64>,
    weather_code: Vec<i64>,
    precipitation_probability: Option<Vec<Option<i64>>>,
}
#[derive(Deserialize)]
struct Daily {
    sunrise: Vec<f64>,
    sunset: Vec<f64>,
    temperature_2m_max: Vec<f64>,
    temperature_2m_min: Vec<f64>,
    time: Option<Vec<f64>>,
    weather_code: Option<Vec<i64>>,
    precipitation_probability_max: Option<Vec<Option<f64>>>,
    precipitation_sum: Option<Vec<Option<f64>>>,
    wind_speed_10m_max: Option<Vec<Option<f64>>>,
    uv_index_max: Option<Vec<Option<f64>>>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Place {
    pub name: String,
    pub region: String,
    pub latitude: f64,
    pub longitude: f64,
}

impl Place {
    pub fn new(name: &str, region: &str, latitude: f64, longitude: f64) -> Self {
        // Two decimals is about a kilometre: enough for a forecast, and no more than it needs.
        let round = |v: f64| (v * 100.0).round() / 100.0;
        Self { name: name.into(), region: region.into(), latitude: round(latitude), longitude: round(longitude) }
    }
    pub fn parse(data: &[u8]) -> Vec<Place> {
        #[derive(Deserialize)]
        struct Found {
            name: String,
            latitude: f64,
            longitude: f64,
            country: Option<String>,
            admin1: Option<String>,
        }
        #[derive(Deserialize)]
        struct Reply {
            results: Option<Vec<Found>>,
        }
        let found = serde_json::from_slice::<Reply>(data).ok().and_then(|r| r.results).unwrap_or_default();
        found
            .into_iter()
            .map(|p| {
                let region: Vec<String> = p.admin1.into_iter().chain(p.country).collect();
                Place::new(&p.name, &region.join(", "), p.latitude, p.longitude)
            })
            .collect()
    }
}

/// `weather.json`: where, and the last reading.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Saved {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub place: Option<Place>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub report: Option<Report>,
    /// Weather was turned off, and the place kept.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub hidden: Option<bool>,
}
