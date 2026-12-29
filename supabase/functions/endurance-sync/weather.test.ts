// The weather of a run (weather.ts), on made-up answers: no network. Every place
// here is made up. What leaves (rounding, whole days, nothing else), how "too
// many" is respected, what is averaged, and that nothing about a place is logged.
import { assert, assertAlmostEquals, assertEquals } from "jsr:@std/assert@^1";
import { weatherAfter } from "./index.ts";
import {
  type AirRow, type Box, clearSun, type DueRun, type FetchState, type ForecastRow, meanOver, overRun, readAir, readOpenMeteo, readPower, roundedPlace, runWeather,
  type Service, usualPlace, type WeatherRow, type WeatherStore, weatherUrl,
} from "./weather.ts";

const NOW = new Date("2026-07-10T20:00:00Z");
// In the middle of an ocean.
const BOX: Box = { min_lat: 10.12345, max_lat: 10.18765, min_lon: -140.27654, max_lon: -140.21234 };
const RUN: DueRun = {
  activity_id: "11111111-1111-4111-8111-111111111111", user_id: "22222222-2222-4222-8222-222222222222",
  started_at: "2026-07-10T15:07:00Z", elapsed_s: 7200, height_m: 400, has_weather: false, attempts: 0,
};

const stamps = (from: string, n: number) => Array.from({ length: n }, (_, i) => new Date(Date.parse(from) + i * 3_600_000).toISOString().slice(0, 16));
const days = (url: string) => {
  const q = new URL(url).searchParams;
  return stamps(`${q.get("start_date")}T00:00:00Z`, 24 * (1 + (Date.parse(q.get("end_date")!) - Date.parse(q.get("start_date")!)) / 86_400_000));
};
/** One degree warmer each UTC hour from 10 at midnight; dew 12, sun 500, wind 2 from the north. */
function meteo(url: string): unknown {
  const time = days(url), each = (v: number) => time.map(() => v);
  return {
    latitude: 10.2, longitude: -140.2, elevation: 100,
    hourly: {
      time, temperature_2m: time.map((t) => 10 + Number(t.slice(11, 13))), dew_point_2m: each(12), wind_speed_10m: each(2),
      wind_direction_10m: time.map((_, i) => i % 2 ? 350 : 10), shortwave_radiation: each(500), precipitation: each(1),
    },
  };
}
const air = (url: string) => ({ hourly: { time: days(url), pm2_5: days(url).map(() => 40), ozone: days(url).map(() => 60) } });
const ok = (x: unknown) => new Response(JSON.stringify(x), { status: 200 });

function fake(o: { due?: DueRun[]; box?: Box | null; forecast?: string[]; places?: { box: Box; height_m: number | null }[]; holds?: Partial<Record<Service, number>> } = {}) {
  const kept = {
    weather: [] as WeatherRow[], air: [] as AirRow[], state: [] as FetchState[], holds: [] as [Service, string][], forecast: [] as ForecastRow[],
  };
  const store: WeatherStore = {
    due: () => Promise.resolve(o.due ?? [RUN]),
    boxes: (runs) => Promise.resolve(new Map(o.box === null ? [] : runs.map((r) => [r.activity_id, o.box ?? BOX]))),
    holds: () => Promise.resolve({ ...o.holds }),
    hold: (s, until) => Promise.resolve(void kept.holds.push([s, until])),
    saveWeather: (_, row) => Promise.resolve(void kept.weather.push(row)),
    saveAir: (_, row) => Promise.resolve(void kept.air.push(row)),
    saveState: (_, s) => Promise.resolve(void kept.state.push(s)),
    forecastDue: () => Promise.resolve(o.forecast ?? []),
    recentPlaces: () => Promise.resolve(o.places ?? []),
    saveForecast: (_, f) => Promise.resolve(void kept.forecast.push(f)),
  };
  return { store, kept };
}
type Call = { url: string; init: RequestInit };
function net(answer: (url: string) => Response | Promise<Response>) {
  const calls: Call[] = [];
  return { calls, fetchFn: async (url: string, init: RequestInit) => (calls.push({ url, init }), await answer(url)) };
}
const usual = (url: string) => ok(url.includes("air-quality") ? air(url) : meteo(url));

Deno.test("the place is the middle of the stored route, to 0.1 degree, and a box too wide has none", () => {
  assertEquals(roundedPlace(BOX), { lat: 10.2, lon: -140.2 });
  // 1,000 boxes: never a second decimal.
  for (let i = 0; i < 1000; i++) {
    const a = -80 + i * 0.16013, b = -179 + i * 0.35717, p = roundedPlace({ min_lat: a, max_lat: a + 0.0312, min_lon: b, max_lon: b + 0.0271 })!;
    for (const x of [p.lat, p.lon]) assertAlmostEquals(x * 10, Math.round(x * 10), 1e-9);
    const url = weatherUrl("open_meteo_forecast", p, NOW.getTime(), NOW.getTime());
    assert(/latitude=-?\d{1,2}\.\d&longitude=-?\d{1,3}\.\d&/.test(url), url);
  }
  assertEquals(roundedPlace({ ...BOX, max_lon: BOX.min_lon + 2 }), null);
  assertEquals(roundedPlace({ ...BOX, max_lat: NaN }), null);
});

Deno.test("a request holds a rounded place and whole days, and nothing of the person, the run or the app", async () => {
  const { store, kept } = fake({ forecast: [RUN.user_id], places: [{ box: BOX, height_m: 380 }] });
  const n = net((url) => url.includes("nasa") ? ok({}) : url.includes("api.weather.gov") ? new Response("", { status: 404 }) : url.includes("air-quality") ? ok(air(url)) : ok({ hourly: {} }));
  await runWeather({ store, fetchFn: n.fetchFn, now: () => NOW }, { limit: 5 });
  assert(n.calls.length >= 5, "every source is asked in turn");
  const allowed = new Set(["latitude", "longitude", "hourly", "start_date", "end_date", "timezone", "wind_speed_unit", "parameters", "community", "start", "end", "format", "time-standard"]);
  for (const { url, init } of n.calls) {
    const u = new URL(url), text = url + JSON.stringify(init.headers);
    for (const k of u.searchParams.keys()) assert(allowed.has(k), `${k} is sent`);
    for (const k of ["latitude", "longitude"]) if (u.searchParams.has(k)) assert(/^-?\d+\.\d$/.test(u.searchParams.get(k)!));
    for (const k of ["start_date", "end_date"]) if (u.searchParams.has(k)) assert(/^\d{4}-\d\d-\d\d$/.test(u.searchParams.get(k)!));
    for (const k of ["start", "end"]) if (u.searchParams.has(k)) assert(/^\d{8}$/.test(u.searchParams.get(k)!));
    assert(!/15:07|T15|10\.12|10\.18|140\.27|140\.21/.test(text), "neither the hour nor the exact place");
    assert(!text.includes(RUN.activity_id) && !text.includes(RUN.user_id) && !/strength|garmin|supabase|@/i.test(text), text);
    assertEquals(Object.keys(init.headers as Record<string, string>).sort(), ["accept", "user-agent"]);
    assertEquals([init.method, init.body], [undefined, undefined]);
  }
  assertEquals(kept.weather, []);
});

Deno.test("over the run's own minutes: the mean, the first and last third, the hottest, the rain, the height", () => {
  const p = { lat: 10.2, lon: -140.2 }, start = Date.parse(RUN.started_at), end = start + 7_200_000;
  const url = weatherUrl("open_meteo_forecast", p, start, end), row = overRun(readOpenMeteo(meteo(url), p), "open_meteo_forecast", start, end, 400)!;
  // 15:07 to 17:07, a degree an hour: 25.1 to 27.1.
  assertAlmostEquals(row.temp_c, 26.1, 0.11);
  assertAlmostEquals(row.early_temp_c, 25.5, 0.11);
  assertAlmostEquals(row.late_temp_c, 26.8, 0.11);
  assertEquals([row.max_temp_c, row.dew_c, row.sun_wm2, row.rain_mm, row.height_gap_m, row.grid_km], [27, 12, 500, 2, 300, 0]);
  assert(row.wind_deg === 0 || row.wind_deg! <= 3 || row.wind_deg! >= 357, "north, not south");
  assertEquals(overRun(readOpenMeteo(meteo(url), p), "open_meteo_forecast", start + 30 * 86_400_000, end + 30 * 86_400_000, 400), null, "hours it does not have");
  assertEquals(meanOver([], start, end), null);
});

Deno.test("NASA POWER: hours by their beginning, -999 is not there yet", () => {
  const hour = (v: number) => Object.fromEntries(Array.from({ length: 24 }, (_, i) => [`20260701${String(i).padStart(2, "0")}`, v]));
  const raw = { geometry: { coordinates: [-140, 10, 55] }, properties: { parameter: { T2M: hour(20), T2MDEW: hour(9), WS10M: hour(3), WD10M: hour(90), ALLSKY_SFC_SW_DWN: hour(-999), PRECTOTCORR: hour(0) } } };
  const h = readPower(raw, { lat: 10.2, lon: -140.2 }), s = Date.parse("2026-07-01T10:00:00Z"), row = overRun(h, "nasa_power", s, s + 3_600_000, null)!;
  assertEquals([row.temp_c, row.dew_c, row.wind_deg, row.sun_wm2, row.height_gap_m], [20, 9, 90, null, null]);
  assertEquals(row.grid_km, 31);
});

Deno.test("too many requests: that service is left alone as long as it says, the next one answers, and the run is asked about again", async () => {
  const { store, kept } = fake({ due: [RUN, { ...RUN, activity_id: "33333333-3333-4333-8333-333333333333" }] });
  const n = net((url) => url.includes("historical-forecast") ? new Response("", { status: 429, headers: { "retry-after": "7200" } }) : usual(url));
  await runWeather({ store, fetchFn: n.fetchFn, now: () => NOW }, { limit: 5 });
  assertEquals(n.calls.filter((c) => c.url.includes("historical-forecast")).length, 1, "asked once, not once a run");
  assertEquals(kept.holds, [["open_meteo_forecast", "2026-07-10T22:00:00.000Z"]]);
  assertEquals(kept.weather.map((w) => w.source), ["open_meteo_era5", "open_meteo_era5"]);

  const all = fake(), refused = net(() => new Response("", { status: 429 }));
  await runWeather({ store: all.store, fetchFn: refused.fetchFn, now: () => NOW }, { limit: 5 });
  assertEquals([all.kept.weather.length, all.kept.state[0].state, all.kept.state[0].attempts], [0, "waiting", 0], "being put off is no attempt");
  assert(all.kept.holds.every(([, until]) => until === "2026-07-10T21:00:00.000Z"), "an hour when it says nothing");

  const still = fake({ holds: { open_meteo_forecast: NOW.getTime() + 1, open_meteo_era5: NOW.getTime() + 1, nasa_power: NOW.getTime() + 1 } }), none = net(usual);
  await runWeather({ store: still.store, fetchFn: none.fetchFn, now: () => NOW }, { limit: 5 });
  assertEquals(none.calls.length, 0, "a hold is kept by the next run too");
});

Deno.test("no route, no place: nothing is asked and nothing is guessed", async () => {
  const { store, kept } = fake({ box: null }), n = net(usual);
  const r = await runWeather({ store, fetchFn: n.fetchFn, now: () => NOW }, { limit: 5 });
  assertEquals([n.calls.length, r.no_place, kept.weather.length, kept.state[0].state], [0, 1, 0, "no_place"]);
});

Deno.test("the weather without the air is kept, and only the air is asked about again", async () => {
  const a = fake(), n = net((url) => url.includes("air-quality") ? new Response("", { status: 503 }) : usual(url));
  await runWeather({ store: a.store, fetchFn: n.fetchFn, now: () => NOW }, { limit: 5 });
  assertEquals([a.kept.weather.length, a.kept.air.length, a.kept.state[0].state], [1, 0, "waiting"]);
  const b = fake({ due: [{ ...RUN, has_weather: true }] }), m = net(usual);
  await runWeather({ store: b.store, fetchFn: m.fetchFn, now: () => NOW }, { limit: 5 });
  assertEquals([m.calls.length, b.kept.air[0].pm25_ugm3, b.kept.state[0].state], [1, 40, "done"]);
  // Before the air was kept there is none to wait for.
  const c = fake({ due: [{ ...RUN, started_at: "2019-07-10T15:07:00Z" }] }), k = net(usual);
  await runWeather({ store: c.store, fetchFn: k.fetchFn, now: () => NOW }, { limit: 5 });
  assertEquals([k.calls.length, c.kept.weather[0].source, c.kept.state[0].state], [1, "open_meteo_era5", "done"]);
});

Deno.test("nothing about a place is logged or reported, whatever fails", async () => {
  const said: string[] = [], { store } = fake({ forecast: [RUN.user_id], places: [{ box: BOX, height_m: null }] });
  const deps = {
    store, now: () => NOW, log: (f: Record<string, unknown>) => void said.push(JSON.stringify(f)),
    capture: (e: unknown) => Promise.resolve(void said.push(String(e))),
  };
  for (const answer of [usual, (url: string) => { throw new TypeError(`error sending request for url (${url})`); }, () => new Response("<html>", { status: 200 })]) {
    await runWeather({ ...deps, fetchFn: net(answer).fetchFn }, { limit: 5 });
  }
  await runWeather({ ...deps, store: { ...store, due: () => Promise.reject(new Error("database down")) }, fetchFn: net(usual).fetchFn }, { limit: 5 });
  assert(said.length >= 4);
  assert(!/10\.[12]|140|https?:|lat|lon/.test(said.join(" ")), said.join("\n"));
});

Deno.test("the forecast: the commonest place, hour by hour; else the US service's grid", async () => {
  const far: Box = { min_lat: 30, max_lat: 30.02, min_lon: -150, max_lon: -149.98 }, places = [{ box: far, height_m: 5 }, { box: BOX, height_m: 300 }, { box: BOX, height_m: 500 }];
  assertEquals(usualPlace(places), { place: { lat: 10.2, lon: -140.2 }, heightM: 400 });
  assertEquals(usualPlace([]), null);
  const a = fake({ due: [], forecast: [RUN.user_id], places }), n = net(usual);
  await runWeather({ store: a.store, fetchFn: n.fetchFn, now: () => NOW }, { limit: 5 });
  const f = a.kept.forecast[0];
  assertEquals([f.source, f.height_gap_m, f.hours[0].at, f.hours[0].temp_c, f.hours[0].pm25], ["open_meteo_forecast", 300, "2026-07-10T20:00:00.000Z", 30, 40]);
  assert(!JSON.stringify(f).includes("10.2") && !JSON.stringify(f).includes("140"), "no place is stored with it");

  const grid = (value: number) => ({ values: [{ validTime: "2026-07-10T18:00:00+00:00/P1DT6H", value }] });
  const b = fake({ due: [], forecast: [RUN.user_id], places }), m = net((url) =>
    url.includes("open-meteo") ? new Response("", { status: 429 }) :
    url.includes("/points/") ? ok({ properties: { forecastGridData: "https://api.weather.gov/gridpoints/ABC/1,2" } }) :
    ok({ properties: { elevation: { value: 50 }, temperature: grid(31), dewpoint: grid(20), windSpeed: grid(36), skyCover: grid(0) } }));
  await runWeather({ store: b.store, fetchFn: m.fetchFn, now: () => NOW }, { limit: 5 });
  const g = b.kept.forecast[0];
  assertEquals([g.source, g.height_gap_m, g.hours[0].temp_c, g.hours[0].wind_mps, g.hours[0].pm25, g.hours.length], ["us_weather_service", 350, 31, 10, null, 28]);
  // An answer that points somewhere else is not followed.
  const c = fake({ due: [], forecast: [RUN.user_id], places }), k = net((url) => url.includes("open-meteo") ? new Response("", { status: 429 }) : ok({ properties: { forecastGridData: "https://example.test/x" } }));
  await runWeather({ store: c.store, fetchFn: k.fetchFn, now: () => NOW }, { limit: 5 });
  assertEquals([c.kept.forecast.length, k.calls.some((x) => x.url.includes("example.test"))], [0, false]);
});

Deno.test("a clear sky: none at night, about 1,000 W/m2 with the sun overhead", () => {
  const p = { lat: 23.4, lon: 0 };
  assertAlmostEquals(clearSun(p, Date.parse("2026-06-21T12:00:00Z")), 1037, 15);
  assertEquals(clearSun(p, Date.parse("2026-06-21T00:00:00Z")), 0);
});

Deno.test("air: ug/m3 by the hour", () => {
  assertEquals(readAir(air("https://x.test/?start_date=2026-07-10&end_date=2026-07-10")).pm25.length, 24);
});

Deno.test("the weather starts after an answer that may have brought a run, never after a refusal, and never two at once", async () => {
  const req = (p: string) => new Request(`https://example.test/functions/v1/endurance-sync/${p}`, { method: "POST" }), good = new Response("{}"), limits: number[] = [];
  let release = () => {};
  const start = (n: number) => (limits.push(n), new Promise<void>((r) => release = r));
  assertEquals(weatherAfter(req("sweep"), new Response("", { status: 403 }), start, 1e12), null);
  assertEquals(weatherAfter(req("disconnect"), good, start, 1e12), null);
  const first = weatherAfter(req("sweep"), good, start, 1e12);
  assertEquals(weatherAfter(req("upload"), good, start, 1e12 + 1e6), null, "one at a time");
  release();
  await first;
  assertEquals(weatherAfter(req("mac"), good, start, 1e12 + 1000), null, "a minute apart");
  const second = weatherAfter(req("mac/file"), good, start, 1e12 + 61_000);
  release();
  await second;
  assertEquals(await weatherAfter(req("upload"), good, () => Promise.reject(new Error("x")), 1e12 + 200_000), null, "its failure stays its own");
  assertEquals(limits, [12, 4]);
});
