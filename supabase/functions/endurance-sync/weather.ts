// The weather a run was run in, and the forecast before the next one
// (docs/decisions.md 2026-12-28 "Weather of a run, and one correction for heat").
//
// PRIVACY. A weather service is told a place rounded to 0.1 degree (about 10 km)
// and whole UTC days, and nothing else: no time of day, no person, no activity, no app.
// The place is the middle of the STORED route's box (its ends are cut off
// already), read here because no other function may read activity_routes. No
// coordinate is logged, stored or returned, and an error never quotes a URL.
//
// MANNERS. One request at a time, few a run, and "too many requests" means the
// service is left alone by everybody until it said to come back (weather_sources). The
// services count by network address and ours is shared, so that will happen: the
// next source is another service, never another way into the same one.
//
//   run past    Open-Meteo's kept forecasts (2022 on), its ERA5 archive, NASA POWER
//               (coarse, some days late); air quality from Open-Meteo (CAMS, 2022-08 on)
//   run ahead   Open-Meteo, then the US weather service (United States only)
//
// Nothing here can fail a sync: runWeather catches everything and is only started
// once the sync's own work is done.

export type WeatherSource = "open_meteo_forecast" | "open_meteo_era5" | "nasa_power" | "us_weather_service";
export const AIR_SOURCE = "open_meteo_cams";
/** What a hold is kept under: one a service and host, since they count apart. */
export type Service = "open_meteo_forecast" | "open_meteo_era5" | "open_meteo_now" | "open_meteo_cams" | "nasa_power" | "us_weather_service";

/** Bump when the averaging changes. */
export const WEATHER_VERSION = 1;
/** Runs asked about at once: by the hourly sweep, and after a run arrived. */
export const SWEEP_RUNS = 12;
export const ARRIVAL_RUNS = 4;
/** After so many answers without the weather no source has it. */
export const MAX_ATTEMPTS = 14;
const HOUR = 3_600_000;
const DAY = 24 * HOUR;
const TIMEOUT_MS = 10_000;
const MAX_BYTES = 2_000_000;
/** Of 0.1 degree; the middle of a box over this far across is nowhere in particular. */
const MAX_BOX_DEG = 1.5;
/** The user agent the services see. The US one asks for one; it names nobody. */
const HEADERS = { "user-agent": "weather-client/1.0", accept: "application/json" };

export interface Place {
  lat: number;
  lon: number;
}
export interface Box {
  min_lat: number;
  max_lat: number;
  min_lon: number;
  max_lon: number;
}

const tenth = (x: number) => Math.round(x * 10) / 10 + 0;

/** The only place that ever leaves: the middle of the box, to 0.1 degree. Null for a box too wide to have one. */
export function roundedPlace(b: Box): Place | null {
  if (![b.min_lat, b.max_lat, b.min_lon, b.max_lon].every(Number.isFinite)) return null;
  if (b.max_lat - b.min_lat > MAX_BOX_DEG || b.max_lon - b.min_lon > MAX_BOX_DEG) return null;
  return { lat: tenth((b.min_lat + b.max_lat) / 2), lon: tenth((b.min_lon + b.max_lon) / 2) };
}

const isoDay = (ms: number) => new Date(ms).toISOString().slice(0, 10);

const HOURLY = "temperature_2m,dew_point_2m,wind_speed_10m,wind_direction_10m,shortwave_radiation,precipitation";
const OPEN_METEO = {
  open_meteo_forecast: "https://historical-forecast-api.open-meteo.com/v1/forecast",
  open_meteo_era5: "https://archive-api.open-meteo.com/v1/archive",
  open_meteo_now: "https://api.open-meteo.com/v1/forecast",
} as const;

/** What is asked: whole days, a rounded place. */
export function weatherUrl(service: keyof typeof OPEN_METEO | "nasa_power" | "open_meteo_cams", p: Place, from: number, to: number): string {
  const lat = p.lat.toFixed(1), lon = p.lon.toFixed(1);
  if (service === "nasa_power") {
    const d = (ms: number) => isoDay(ms).replaceAll("-", "");
    return `https://power.larc.nasa.gov/api/temporal/hourly/point?parameters=T2M,T2MDEW,WS10M,WD10M,ALLSKY_SFC_SW_DWN,PRECTOTCORR` +
      `&community=RE&latitude=${lat}&longitude=${lon}&start=${d(from)}&end=${d(to)}&format=JSON&time-standard=UTC`;
  }
  const days = `&start_date=${isoDay(from)}&end_date=${isoDay(to)}&timezone=GMT`;
  return service === "open_meteo_cams"
    ? `https://air-quality-api.open-meteo.com/v1/air-quality?latitude=${lat}&longitude=${lon}&hourly=pm2_5,ozone${days}`
    : `${OPEN_METEO[service]}?latitude=${lat}&longitude=${lon}&hourly=${HOURLY}&wind_speed_unit=ms${days}`;
}

// ------------------------------------------------------------------ answers

/** Values at moments (ms), in order, gaps left out. */
export type Series = [number, number][];
export interface Hours {
  temp: Series;
  dew: Series;
  wind: Series;
  windDeg: Series;
  sun: Series;
  /** The middle of the hour it fell in, mm. */
  rain: Series;
  heightM: number | null;
  /** From the rounded place to the grid point. */
  gridKm: number | null;
}

const isObj = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === "object" && !Array.isArray(v);
const num = (v: unknown): number | null => typeof v === "number" && Number.isFinite(v) ? v : null;
class BadAnswer extends Error {}

function series(times: unknown, values: unknown, shift: number, lo: number, hi: number): Series {
  if (!Array.isArray(times) || !Array.isArray(values) || times.length !== values.length || times.length > 24 * 20) throw new BadAnswer("hours");
  const out: Series = [];
  for (let i = 0; i < times.length; i++) {
    const t = typeof times[i] === "string" ? Date.parse(`${times[i]}Z`) : NaN, v = num(values[i]);
    if (Number.isFinite(t) && v !== null && v >= lo && v <= hi) out.push([t + shift, v]);
  }
  return out;
}

function km(a: Place, b: Place): number {
  const r = Math.PI / 180, x = (b.lon - a.lon) * r * Math.cos((a.lat + b.lat) / 2 * r), y = (b.lat - a.lat) * r;
  return Math.round(6371 * Math.hypot(x, y));
}

/** Open-Meteo: temperature and wind at the hour, sun and rain of the hour before it. */
export function readOpenMeteo(raw: unknown, p: Place): Hours {
  if (!isObj(raw) || !isObj(raw.hourly)) throw new BadAnswer("shape");
  const h = raw.hourly, lat = num(raw.latitude), lon = num(raw.longitude);
  const at = (k: string, shift: number, lo: number, hi: number) => series(h.time, h[k], shift, lo, hi);
  return {
    temp: at("temperature_2m", 0, -80, 60), dew: at("dew_point_2m", 0, -80, 60), wind: at("wind_speed_10m", 0, 0, 100),
    windDeg: at("wind_direction_10m", 0, 0, 360), sun: at("shortwave_radiation", -HOUR / 2, 0, 1500), rain: at("precipitation", -HOUR / 2, 0, 500),
    heightM: num(raw.elevation), gridKm: lat === null || lon === null ? null : km(p, { lat, lon }),
  };
}

/** NASA POWER: means of the hour that begins at the label; -999 is not there yet. */
export function readPower(raw: unknown, p: Place): Hours {
  const q = isObj(raw) && isObj(raw.properties) && isObj(raw.properties.parameter) ? raw.properties.parameter : null;
  const c = isObj(raw) && isObj(raw.geometry) && Array.isArray(raw.geometry.coordinates) ? raw.geometry.coordinates.map(num) : [];
  if (!q) throw new BadAnswer("shape");
  const at = (k: string, lo: number, hi: number): Series => {
    const v = q[k];
    if (!isObj(v)) return [];
    const labels = Object.keys(v).filter((x) => /^\d{10}$/.test(x)).sort();
    return series(labels.map((x) => `${x.slice(0, 4)}-${x.slice(4, 6)}-${x.slice(6, 8)}T${x.slice(8)}:00`), labels.map((x) => v[x]), HOUR / 2, lo, hi);
  };
  const [lon, lat, height] = c;
  return {
    temp: at("T2M", -80, 60), dew: at("T2MDEW", -80, 60), wind: at("WS10M", 0, 100), windDeg: at("WD10M", 0, 360),
    sun: at("ALLSKY_SFC_SW_DWN", 0, 1500), rain: at("PRECTOTCORR", 0, 500),
    heightM: height ?? null, gridKm: lat == null || lon == null ? null : km(p, { lat, lon }),
  };
}

export function readAir(raw: unknown): { pm25: Series; ozone: Series } {
  if (!isObj(raw) || !isObj(raw.hourly)) throw new BadAnswer("shape");
  return { pm25: series(raw.hourly.time, raw.hourly.pm2_5, 0, 0, 5000), ozone: series(raw.hourly.time, raw.hourly.ozone, 0, 0, 5000) };
}

/** Between the two hours around it; null more than 90 minutes from any. */
function at(s: Series, t: number): number | null {
  let i = 0;
  while (i < s.length && s[i][0] < t) i++;
  const b = s[i], a = s[i - 1];
  if (a && b && b[0] - a[0] <= 1.5 * HOUR) return a[1] + (b[1] - a[1]) * (t - a[0]) / (b[0] - a[0]);
  const near = [a, b].filter((x) => x && Math.abs(x[0] - t) <= 0.75 * HOUR)[0];
  return near ? near[1] : null;
}

/** The mean between two moments, read every few minutes; null when some of it is not known. */
export function meanOver(s: Series, from: number, to: number, of: (x: number) => number = (x) => x): number | null {
  const n = Math.max(6, Math.ceil((to - from) / (10 * 60_000)));
  let sum = 0;
  for (let i = 0; i < n; i++) {
    const v = at(s, from + (to - from) * (i + 0.5) / n);
    if (v === null) return null;
    sum += of(v);
  }
  return sum / n;
}

/** A direction has no mean of its own number: 350 and 10 are north. */
function meanDirection(h: Hours, from: number, to: number): number | null {
  const near = h.windDeg.filter(([t]) => t >= from - HOUR / 2 && t <= to + HOUR / 2);
  if (near.length === 0) return null;
  let x = 0, y = 0;
  for (const [t, d] of near) {
    const v = at(h.wind, t) ?? 1;
    x += v * Math.cos(d * Math.PI / 180);
    y += v * Math.sin(d * Math.PI / 180);
  }
  return (Math.round(Math.atan2(y, x) * 180 / Math.PI) + 360) % 360;
}

const one = (x: number | null) => x === null ? null : Math.round(x * 10) / 10 + 0;
const whole = (x: number | null) => x === null ? null : Math.round(x) + 0;

export interface WeatherRow {
  source: "open_meteo_forecast" | "open_meteo_era5" | "nasa_power";
  temp_c: number;
  dew_c: number;
  wind_mps: number | null;
  wind_deg: number | null;
  sun_wm2: number | null;
  rain_mm: number | null;
  max_temp_c: number;
  early_temp_c: number;
  early_dew_c: number;
  early_wind_mps: number | null;
  early_sun_wm2: number | null;
  late_temp_c: number;
  late_dew_c: number;
  late_wind_mps: number | null;
  late_sun_wm2: number | null;
  height_m: number | null;
  height_gap_m: number | null;
  grid_km: number | null;
}

/** The run's own hours of an answer; null when it does not have them (yet). */
export function overRun(h: Hours, source: WeatherRow["source"], start: number, end: number, heightM: number | null): WeatherRow | null {
  const third = (end - start) / 3;
  const part = (a: number, b: number) => ({ temp: one(meanOver(h.temp, a, b)), dew: one(meanOver(h.dew, a, b)), wind: one(meanOver(h.wind, a, b)), sun: whole(meanOver(h.sun, a, b)) });
  const all = part(start, end), early = part(start, start + third), late = part(end - third, end);
  if (all.temp === null || all.dew === null || early.temp === null || early.dew === null || late.temp === null || late.dew === null) return null;
  let hottest = Math.max(all.temp, early.temp, late.temp);
  for (const [t, v] of h.temp) if (t >= start && t <= end) hottest = Math.max(hottest, v);
  // Each hour's rain, as much of it as the run was in.
  const wet = h.rain.length === 0 ? null : h.rain.reduce((n, [t, mm]) => n + mm * Math.max(0, Math.min(end, t + HOUR / 2) - Math.max(start, t - HOUR / 2)) / HOUR, 0);
  return {
    source, temp_c: all.temp, dew_c: all.dew, wind_mps: all.wind, wind_deg: meanDirection(h, start, end), sun_wm2: all.sun, rain_mm: one(wet),
    max_temp_c: one(hottest)!, early_temp_c: early.temp, early_dew_c: early.dew, early_wind_mps: early.wind, early_sun_wm2: early.sun,
    late_temp_c: late.temp, late_dew_c: late.dew, late_wind_mps: late.wind, late_sun_wm2: late.sun,
    height_m: heightM, height_gap_m: heightM === null || h.heightM === null || Math.abs(heightM - h.heightM) > 5000 ? null : Math.round(heightM - h.heightM),
    grid_km: h.gridKm,
  };
}

// ------------------------------------------------------------------ asking

export interface DueRun {
  activity_id: string;
  user_id: string;
  started_at: string;
  elapsed_s: number;
  height_m: number | null;
  has_weather: boolean;
  attempts: number;
}
export interface AirRow {
  air_source: typeof AIR_SOURCE;
  pm25_ugm3: number | null;
  ozone_ugm3: number | null;
}
export interface FetchState {
  attempts: number;
  next_at: string;
  state: "waiting" | "no_place" | "done" | "gave_up";
}
export interface ForecastHour {
  at: string;
  temp_c: number;
  dew_c: number;
  wind_mps: number | null;
  sun_wm2: number | null;
  pm25: number | null;
  ozone: number | null;
}
export interface ForecastRow {
  source: "open_meteo_forecast" | "us_weather_service";
  fetched_at: string;
  height_gap_m: number | null;
  hours: ForecastHour[];
}

export interface WeatherStore {
  due(limit: number, userId: string | null): Promise<DueRun[]>;
  /** The boxes of the stored routes, by activity. */
  boxes(runs: DueRun[]): Promise<Map<string, Box>>;
  holds(): Promise<Partial<Record<Service, number>>>;
  hold(service: Service, until: string): Promise<void>;
  saveWeather(run: DueRun, row: WeatherRow, fetchedAt: string): Promise<void>;
  saveAir(run: DueRun, row: AirRow): Promise<void>;
  saveState(run: DueRun, state: FetchState): Promise<void>;
  forecastDue(limit: number, userId: string | null): Promise<string[]>;
  /** Their last outdoor runs of six weeks with a route, newest first: the box, and the mean height. */
  recentPlaces(userId: string, since: string): Promise<{ box: Box; height_m: number | null }[]>;
  saveForecast(userId: string, row: ForecastRow): Promise<void>;
}

export interface WeatherDeps {
  store: WeatherStore;
  fetchFn: (url: string, init: RequestInit) => Promise<Response>;
  now: () => Date;
  log?: (fields: Record<string, unknown>) => void;
  capture?: (e: unknown, tags: Record<string, string | undefined>) => Promise<void>;
}

class Held extends Error {}

/** One polite question at a time to services that may be on hold. */
class Asker {
  constructor(private deps: WeatherDeps, private holds: Partial<Record<Service, number>>) {}
  requests = 0;

  /** The answer, or why there is none: held (429, down; now left alone), or bad (nothing to use). */
  async ask(service: Service, url: string): Promise<unknown> {
    const now = this.deps.now().getTime();
    if ((this.holds[service] ?? 0) > now) throw new Held(service);
    this.requests++;
    let res: Response;
    try {
      res = await this.deps.fetchFn(url, { headers: HEADERS, redirect: "error", signal: AbortSignal.timeout(TIMEOUT_MS) });
    } catch {
      // Never the error itself: it quotes the URL, and the URL has the place.
      return await this.leave(service, now + HOUR);
    }
    if (res.status === 429 || res.status >= 500) {
      await res.body?.cancel();
      const said = res.headers.get("retry-after") ?? "", s = /^\d+$/.test(said) ? Number(said) * 1000 : Date.parse(said) - now;
      // An hour at least: asked for less, a daily limit is still the daily limit.
      return await this.leave(service, now + Math.min(DAY, Math.max(HOUR, Number.isFinite(s) ? s : 0)));
    }
    if (!res.ok) {
      await res.body?.cancel();
      throw new BadAnswer(`status ${res.status}`);
    }
    const text = await res.text();
    if (text.length > MAX_BYTES) throw new BadAnswer("size");
    try {
      return JSON.parse(text);
    } catch {
      throw new BadAnswer("json");
    }
  }

  private async leave(service: Service, until: number): Promise<never> {
    this.holds[service] = until;
    await this.deps.store.hold(service, new Date(until).toISOString());
    throw new Held(service);
  }
}

/** Kept forecasts reach back to here; the air, a little less far. */
const KEPT_FROM = Date.parse("2022-01-01T00:00:00Z");
const AIR_FROM = Date.parse("2022-08-01T00:00:00Z");

type Got<T> = { got: T } | { held: true } | { nothing: true };

async function weatherOf(ask: Asker, p: Place, start: number, end: number, heightM: number | null): Promise<Got<WeatherRow>> {
  const order: WeatherRow["source"][] = start >= KEPT_FROM ? ["open_meteo_forecast", "open_meteo_era5", "nasa_power"] : ["open_meteo_era5", "nasa_power"];
  let held = false;
  for (const source of order) {
    try {
      // An hour either side, so the first and last minutes lie between two values.
      const raw = await ask.ask(source, weatherUrl(source, p, start - HOUR, end + HOUR));
      const row = overRun(source === "nasa_power" ? readPower(raw, p) : readOpenMeteo(raw, p), source, start, end, heightM);
      if (row) return { got: row };
    } catch (e) {
      if (e instanceof Held) held = true;
      else if (!(e instanceof BadAnswer)) throw e;
    }
  }
  return held ? { held } : { nothing: true };
}

async function airOf(ask: Asker, p: Place, start: number, end: number): Promise<Got<AirRow>> {
  try {
    const a = readAir(await ask.ask("open_meteo_cams", weatherUrl("open_meteo_cams", p, start - HOUR, end + HOUR)));
    const pm25 = one(meanOver(a.pm25, start, end)), ozone = one(meanOver(a.ozone, start, end));
    return pm25 === null && ozone === null ? { nothing: true } : { got: { air_source: AIR_SOURCE, pm25_ugm3: pm25, ozone_ugm3: ozone } };
  } catch (e) {
    if (e instanceof Held) return { held: true };
    if (e instanceof BadAnswer) return { nothing: true };
    throw e;
  }
}

/** The US weather service's grid: [{validTime: "2026-12-29T03:00:00+00:00/PT2H", value}], in C and km/h. */
function readGrid(v: unknown, scale: number): Map<number, number> {
  const out = new Map<number, number>();
  if (!isObj(v) || !Array.isArray(v.values)) return out;
  for (const x of v.values) {
    const m = isObj(x) && typeof x.validTime === "string" ? /^(.+)\/P(?:(\d+)D)?(?:T(\d+)H)?$/.exec(x.validTime) : null, y = isObj(x) ? num(x.value) : null;
    if (!m || y === null) continue;
    const from = Date.parse(m[1]), hours = Number(m[2] ?? 0) * 24 + Number(m[3] ?? 0);
    for (let i = 0; i < Math.min(hours, 96); i++) out.set(from + i * HOUR, y * scale);
  }
  return out;
}

export interface Ahead {
  source: ForecastRow["source"];
  heightM: number | null;
  hours: Omit<ForecastHour, "pm25" | "ozone">[];
}

async function forecastOf(ask: Asker, p: Place, now: number): Promise<Ahead | null> {
  const from = Math.floor(now / HOUR) * HOUR, to = from + 60 * HOUR;
  try {
    const h = readOpenMeteo(await ask.ask("open_meteo_now", weatherUrl("open_meteo_now", p, from, to)), p);
    const hours = hoursOf(from, to, (t) => at(h.temp, t), (t) => at(h.dew, t), (t) => at(h.wind, t), (t) => at(h.sun, t + HOUR / 2));
    if (hours.length > 0) return { source: "open_meteo_forecast", heightM: h.heightM, hours };
  } catch (e) {
    if (!(e instanceof Held) && !(e instanceof BadAnswer)) throw e;
  }
  try {
    const where = await ask.ask("us_weather_service", `https://api.weather.gov/points/${p.lat.toFixed(1)},${p.lon.toFixed(1)}`);
    const grid = isObj(where) && isObj(where.properties) ? where.properties.forecastGridData : null;
    if (typeof grid !== "string" || !/^https:\/\/api\.weather\.gov\/gridpoints\/[A-Z]{3}\/\d+,\d+$/.test(grid)) return null;
    const raw = await ask.ask("us_weather_service", grid);
    if (!isObj(raw) || !isObj(raw.properties)) return null;
    const g = raw.properties, temp = readGrid(g.temperature, 1), dew = readGrid(g.dewpoint, 1), wind = readGrid(g.windSpeed, 1 / 3.6), sky = readGrid(g.skyCover, 1);
    const value = (m: Map<number, number>) => (t: number) => m.get(t) ?? null;
    // It gives cloud, not sun: a clear sky's, less what the cloud takes (Kasten and Czeplak 1980).
    const sun = (t: number) => sky.has(t) ? clearSun(p, t + HOUR / 2) * (1 - 0.75 * Math.pow(Math.min(100, sky.get(t)!) / 100, 3.4)) : null;
    const hours = hoursOf(from, to, value(temp), value(dew), value(wind), sun);
    return hours.length === 0 ? null : { source: "us_weather_service", heightM: isObj(g.elevation) ? num(g.elevation.value) : null, hours };
  } catch (e) {
    if (e instanceof Held || e instanceof BadAnswer) return null;
    throw e;
  }
}

function hoursOf(from: number, to: number, temp: (t: number) => number | null, dew: (t: number) => number | null, wind: (t: number) => number | null, sun: (t: number) => number | null) {
  const out: Ahead["hours"] = [];
  for (let t = from; t <= to; t += HOUR) {
    const c = one(temp(t)), d = one(dew(t));
    if (c !== null && d !== null) out.push({ at: new Date(t).toISOString(), temp_c: c, dew_c: d, wind_mps: one(wind(t)), sun_wm2: whole(sun(t)) });
  }
  return out;
}

/** Sun on the flat under a clear sky, W/m2 (Haurwitz 1945). The rounded place is near enough. */
export function clearSun(p: Place, t: number): number {
  const d = new Date(t), day = (t - Date.UTC(d.getUTCFullYear(), 0, 1)) / DAY, r = Math.PI / 180;
  const tilt = -23.44 * r * Math.cos(2 * Math.PI * (day + 10) / 365), turn = ((d.getUTCHours() + d.getUTCMinutes() / 60 - 12) * 15 + p.lon) * r;
  const up = Math.sin(p.lat * r) * Math.sin(tilt) + Math.cos(p.lat * r) * Math.cos(tilt) * Math.cos(turn);
  return up <= 0.01 ? 0 : 1098 * up * Math.exp(-0.057 / up);
}

/** Where they lately run most: the commonest rounded place, the newest of two as common. */
export function usualPlace(places: { box: Box; height_m: number | null }[]): { place: Place; heightM: number | null } | null {
  const by = new Map<string, { n: number; place: Place; heights: number[] }>();
  for (const x of places) {
    const place = roundedPlace(x.box);
    if (!place) continue;
    const key = `${place.lat},${place.lon}`, e = by.get(key) ?? { n: 0, place, heights: [] };
    e.n++;
    if (x.height_m !== null) e.heights.push(x.height_m);
    by.set(key, e);
  }
  let best: { n: number; place: Place; heights: number[] } | null = null;
  for (const e of by.values()) if (!best || e.n > best.n) best = e;
  return best && { place: best.place, heightM: best.heights.length === 0 ? null : best.heights.reduce((a, b) => a + b, 0) / best.heights.length };
}

export interface WeatherResult {
  runs: number;
  stored: number;
  no_place: number;
  waiting: number;
  forecasts: number;
  requests: number;
}

/**
 * The weather of a few runs that lack it, newest first, then the forecasts that are due.
 * Never throws: nothing of the sync's rests on it. Counts only in the log.
 */
export async function runWeather(deps: WeatherDeps, o: { limit: number; userId?: string | null; budgetMs?: number }): Promise<WeatherResult> {
  const out: WeatherResult = { runs: 0, stored: 0, no_place: 0, waiting: 0, forecasts: 0, requests: 0 };
  const began = Date.now(), over = () => Date.now() - began > (o.budgetMs ?? 60_000), user = o.userId ?? null;
  try {
    const ask = new Asker(deps, await deps.store.holds());
    // First what is about today, then history.
    for (const u of await deps.store.forecastDue(5, user)) {
      if (over()) break;
      if (await forecast(deps, ask, u)) out.forecasts++;
    }
    const due = await deps.store.due(o.limit, user), boxes = due.length === 0 ? new Map<string, Box>() : await deps.store.boxes(due);
    for (const run of due) {
      if (over()) break;
      out.runs++;
      const s = await oneRun(deps, ask, run, boxes.get(run.activity_id));
      if (s === "stored") out.stored++;
      else if (s === "no_place") out.no_place++;
      else out.waiting++;
    }
    out.requests = ask.requests;
  } catch (e) {
    try {
      await deps.capture?.(e, { stage: "weather" });
    } catch {
      // best effort
    }
  }
  if (out.runs + out.forecasts > 0) deps.log?.({ event: "weather", ...out });
  return out;
}

async function oneRun(deps: WeatherDeps, ask: Asker, run: DueRun, box: Box | undefined): Promise<"stored" | "no_place" | "waiting"> {
  const now = deps.now().getTime(), later = (ms: number) => new Date(now + ms).toISOString();
  const place = box ? roundedPlace(box) : null;
  if (!place) {
    // A treadmill has none, and a route can still come: looked at again, less and less often.
    await deps.store.saveState(run, { attempts: Math.min(run.attempts + 1, 100), next_at: later(Math.min(30, 2 ** Math.min(run.attempts, 5)) * DAY), state: "no_place" });
    return "no_place";
  }
  const start = Date.parse(run.started_at), end = start + run.elapsed_s * 1000;
  const weather: Got<WeatherRow> | null = run.has_weather ? null : await weatherOf(ask, place, start, end, run.height_m);
  if (weather && "got" in weather) await deps.store.saveWeather(run, weather.got, new Date(now).toISOString());
  const has = weather === null || "got" in weather;
  // The air is only asked about where the weather is, and where there can be any.
  const air: Got<AirRow> = !has || start < AIR_FROM ? { nothing: true } : await airOf(ask, place, start, end);
  if ("got" in air) await deps.store.saveAir(run, air.got);
  const isHeld = (weather !== null && "held" in weather) || "held" in air;
  // Being put off is no attempt: the service never answered about this run.
  const attempts = isHeld ? run.attempts : run.attempts + 1;
  const done = has && ("got" in air || start < AIR_FROM);
  const state = done ? "done" : attempts >= MAX_ATTEMPTS ? (has ? "done" : "gave_up") : "waiting";
  await deps.store.saveState(run, { attempts, next_at: later(isHeld ? HOUR : Math.min(24, 2 ** attempts) * HOUR), state });
  return has ? "stored" : "waiting";
}

async function forecast(deps: WeatherDeps, ask: Asker, userId: string): Promise<boolean> {
  const now = deps.now().getTime(), usual = usualPlace(await deps.store.recentPlaces(userId, new Date(now - 42 * DAY).toISOString()));
  if (!usual) return false;
  const f = await forecastOf(ask, usual.place, now);
  if (!f) return false;
  let air: { pm25: Series; ozone: Series } = { pm25: [], ozone: [] };
  try {
    air = readAir(await ask.ask("open_meteo_cams", weatherUrl("open_meteo_cams", usual.place, now, now + 60 * HOUR)));
  } catch (e) {
    if (!(e instanceof Held) && !(e instanceof BadAnswer)) throw e;
  }
  await deps.store.saveForecast(userId, {
    source: f.source, fetched_at: new Date(now).toISOString(),
    height_gap_m: usual.heightM === null || f.heightM === null ? null : Math.round(usual.heightM - f.heightM),
    hours: f.hours.map((h) => ({ ...h, pm25: one(at(air.pm25, Date.parse(h.at))), ozone: one(at(air.ozone, Date.parse(h.at))) })),
  });
  return true;
}
