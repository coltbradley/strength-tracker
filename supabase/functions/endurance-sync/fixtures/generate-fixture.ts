// Writes fixtures/synthetic-trail-run.fit: a 20-minute "trail run" encoded
// with Garmin's own FIT SDK. Every value is invented (device "development",
// serial 1234567890): no personal data. Re-run after changing it:
//
//   deno run --allow-write=fixtures fixtures/generate-fixture.ts
//
// Shape, chosen so the tests can assert exact numbers:
//   1200 one-second records, two 600 s laps; 3.0 m/s throughout except a
//   10 s stop (records 300-309: speed 0, ground contact 0, as a watch writes);
//   altitude climbs 100 -> 160 m over lap 1 and falls to 95 m over lap 2;
//   native power 280 W; 85.5 strides/min (171 spm); ground contact 245 ms at
//   49.6% left; vertical oscillation 85 mm, ratio 7.9%, step length 1050 mm;
//   12 C. Session ascent 60 m, descent 65 m (the source's own numbers).
import { Encoder, Profile } from "@garmin/fitsdk";

const start = new Date("2026-01-15T07:00:00Z");
const at = (s: number) => new Date(start.getTime() + s * 1000);
const enc = new Encoder();
const M = Profile.MesgNum;

enc.onMesg(M.FILE_ID, {
  type: "activity", manufacturer: "development", product: 1,
  serialNumber: 1234567890, timeCreated: start,
});
enc.onMesg(M.EVENT, { timestamp: start, event: "timer", eventType: "start" });

let dist = 0;
for (let i = 0; i < 1200; i++) {
  const stopped = i >= 300 && i < 310;
  const speed = stopped ? 0 : 3.0;
  dist += speed;
  const altitude = i < 600 ? 100 + (60 * i) / 599 : 160 - (65 * (i - 600)) / 599;
  enc.onMesg(M.RECORD, {
    timestamp: at(i),
    distance: dist,
    enhancedSpeed: speed,
    enhancedAltitude: altitude,
    heartRate: 140 + Math.round((20 * i) / 1199),
    cadence: stopped ? 0 : 85,
    fractionalCadence: stopped ? 0 : 0.5,
    power: stopped ? 0 : 280,
    stanceTime: stopped ? 0 : 245,
    stanceTimeBalance: stopped ? 0 : 49.6,
    verticalOscillation: stopped ? 0 : 85,
    verticalRatio: stopped ? 0 : 7.9,
    stepLength: stopped ? 0 : 1050,
    temperature: 12,
  });
}

const lapDist = [1770, 1800];
for (let l = 0; l < 2; l++) {
  enc.onMesg(M.LAP, {
    messageIndex: l, timestamp: at(l * 600 + 599), startTime: at(l * 600),
    totalElapsedTime: 600, totalTimerTime: 600, totalDistance: lapDist[l],
    totalAscent: l === 0 ? 60 : 0, totalDescent: l === 0 ? 0 : 65,
    avgHeartRate: l === 0 ? 145 : 155, maxHeartRate: l === 0 ? 150 : 160,
    enhancedAvgSpeed: lapDist[l] / 600, avgPower: 280,
    avgCadence: 85, avgFractionalCadence: 0.5,
    avgStanceTime: 245, avgStanceTimeBalance: 49.6, avgVerticalOscillation: 85,
    avgVerticalRatio: 7.9, avgStepLength: 1050, avgTemperature: 12,
    intensity: "active", lapTrigger: "time", event: "lap", eventType: "stop",
    sport: "running", subSport: "trail",
  });
}
enc.onMesg(M.EVENT, { timestamp: at(1199), event: "timer", eventType: "stopAll" });
enc.onMesg(M.SESSION, {
  messageIndex: 0, timestamp: at(1199), startTime: start,
  totalElapsedTime: 1200, totalTimerTime: 1200, totalDistance: 3570,
  totalAscent: 60, totalDescent: 65, avgHeartRate: 150, maxHeartRate: 160,
  avgPower: 280, avgCadence: 85, avgFractionalCadence: 0.5,
  sport: "running", subSport: "trail", firstLapIndex: 0, numLaps: 2,
  event: "lap", eventType: "stop",
});
enc.onMesg(M.ACTIVITY, {
  timestamp: at(1199), totalTimerTime: 1200, numSessions: 1, type: "manual",
  event: "activity", eventType: "stop",
});

const bytes = enc.close();
Deno.writeFileSync(new URL("./synthetic-trail-run.fit", import.meta.url), bytes);
console.log(`wrote ${bytes.length} bytes`);
