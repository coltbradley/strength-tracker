# What overnight HRV can and cannot say

Research pass, 2026-12-28, for the Body page (branch `feat/body-insights`). The
question: how does Marco Altini, who wrote HRV4Training, say HRV should be read,
and which parts of that hold for the overnight numbers a Garmin watch gives us?

"Read" below means the page or paper itself was opened. "Summary only" means a
search summary or an abstract was seen, not the full text.

## What the sources say

**A range, not a number.** There is no universal good HRV, and higher is not
better. A value matters only when it leaves the person's own normal range; 61 ms
after 71 ms is the same reading if both are inside it. HRV4Training builds the
range from the last 60 days, so that a long illness does not become the new
normal and a past season does not linger. (Read:
[normal range][range], [the big picture][big].)

**Two ranges, one wider.** A single day is held against normal values. The 7-day
average is held against a slightly narrower range, because an average moves less.
Buchheit and Plews made the 7-day average with a "smallest worthwhile change"
band standard; 0.5 SD is the usual width. The first guided protocol (Kiviniemi,
2007) used 1 SD below a 10-day baseline for a single day. (Read:
[big picture][big], [history of guided training][history]. The 0.5 SD figure:
summary only, [TrainingPeaks][tp].)

**The decision rule.** In the later studies (Vesterinen, Javaloyes) a hard
session goes ahead while the 7-day average is inside the range, and becomes an
easy one when the average is outside it, above as well as below. An unusually
high average can accompany overreaching. A low reading does not mean a hard
session cannot be done, only that it may be absorbed less well. Altini puts how
the athlete feels beside it: soreness, for one, does not show in HRV. (Read:
[history][history].)

**How much it helps.** A little. A meta-analysis of a handful of trials found a
small advantage for VO2max (between-group effect 0.19; read:
[PMC7663087][meta1]). A 2021 review concluded that any group-level advantage is
by a small margin, with fewer people responding badly (summary only:
[PubMed 34489178][meta2]).

**HRV and resting heart rate together.** Usually they mirror each other: strain
lowers HRV and raises heart rate. HRV moves three to four times more in percent.
Both low together can be parasympathetic saturation, a rare state in endurance
athletes under high load, where low HRV does not mean more stress. (Read:
[saturation][sat], [Altini and Plews 2021][ap].)

**Common causes, with sizes.** From 28,175 people measuring in the morning:

| | Heart rate | HRV (rMSSD) |
|---|---|---|
| A lot of alcohol | +6% | -12% |
| Sick | +6% | -10% |
| The day after hard training | +1% | -4.8% |

The menstrual cycle also moves both, by less. The authors note that several
causes overlap on any day and cannot be separated outside a laboratory. (Read:
[Altini and Plews 2021][ap].) Late meals, evening workouts, travel, altitude and
stress are described from cases, not measured there (read: [timing][timing]).
Heat is listed as an influence in a 2024 review (summary only:
[Frontiers][frontiers]).

**How much it swings.** Quick drops and rebounds with an unchanged average raise
the coefficient of variation, which Altini reads as a less than ideal response
(read: [timing][timing]). Overnight, a higher value went with more alcohol, less
activity and shorter, less regular sleep, and at least 5 of 7 nights were needed
for a week's figure (summary only: [Grosicki and Carter][cv]; the site refused
the page).

## Night is not morning

Altini's method is a short reading after waking, sitting up. He is critical of
night data for day-to-day decisions, and our data is night data:

- The night sits closer to the evening. A late workout, a large dinner or
  alcohol lowers it even when the body has recovered by morning.
- Asleep, the body is not challenged. Some strain that shows on sitting up does
  not show at night, including in one study of overtrained athletes.
- He still calls both useful for long-term changes.

(Read: [timing][timing].)

Garmin gives a nightly average from the wrist, needs three weeks of nights, and
compares a 7-day average with a baseline, above and below alike (read:
[Garmin manual][garmin]). In 13 adults over 536 nights, a Fenix 6 agreed less
well with a chest strap than Oura or WHOOP did, about 10% off on average
(summary only: [Dial 2025][dial]).

So: our nights support the weekly and monthly view best, and a single night
least. The screen says so.

## What it cannot say

- Whether you are fit, recovered, ready or ill. It is one indirect marker.
- Why it moved. Things logged beside a night are neighbours, not causes.
- How you compare with anyone else.
- That there is no problem, when it looks normal.

## What the app does with it

| Finding | On the Body page |
|---|---|
| Range, not number | Every value is drawn on the athlete's own range, with its two ends as numbers |
| The average deserves the narrow range | 7 days: the server's band (`v_wellness_signals`, 28 nights, mean ± 0.5 SD) |
| A single night needs a wider one | Today: mean ± 1 SD, worked out from that same band. A night is listed as standing out only when both signals agree or one is past 2 SD |
| Swing | 7 days: the SD in ms, from at least 5 nights, beside the usual |
| Outside either way counts | "Below" and "above" are drawn and worded alike |
| Both signals together | One sentence, only when both have a reading |
| The rule | Told as what the studies did. Nothing in the app acts on it |

Differences from his method, on purpose or for now: our baseline is 28 nights
and leaves out the last 7, his is 60 days; we use milliseconds as they are,
where papers often take the logarithm first; our readings are nights.

## Not verified

- The original trials (Kiviniemi, Vesterinen, Javaloyes, Le Meur, Plews) were
  not opened; they are cited through Altini or the reviews.
- Whether 1 SD is what HRV4Training uses for a day. A reader asks under one post;
  no answer was seen.
- How newer Garmin watches compare. The study above used an older one.
- Whether 28 nights gives a range as steady as 60 for this athlete.

[range]: https://marcoaltini.substack.com/p/whats-your-normal-range-for-heart
[big]: https://www.hrv4training.com/blog2/the-big-picture
[history]: https://marcoaltini.substack.com/p/a-brief-history-of-heart-rate-variability
[timing]: https://marcoaltini.substack.com/p/heart-rate-variability-hrv-measurement
[sat]: https://marcoaltini.substack.com/p/parasympathetic-saturation
[ap]: https://pmc.ncbi.nlm.nih.gov/articles/PMC8659706/
[meta1]: https://pmc.ncbi.nlm.nih.gov/articles/PMC7663087/
[meta2]: https://pubmed.ncbi.nlm.nih.gov/34489178/
[tp]: https://www.trainingpeaks.com/blog/new-study-widens-hrv-evidence-for-more-athletes/
[frontiers]: https://www.frontiersin.org/journals/physiology/articles/10.3389/fphys.2024.1430458/text
[cv]: https://research.vu.nl/en/publications/heart-rate-variability-coefficient-of-variation-during-sleep-as-a/
[garmin]: https://www8.garmin.com/manuals/webhelp/GUID-3D8FCD7B-7C56-43A9-8665-5CDE4FFD7DF3/EN-US/GUID-9282196F-D969-404D-B678-F48A13D8D0CB.html
[dial]: https://pmc.ncbi.nlm.nih.gov/articles/PMC12367097/
