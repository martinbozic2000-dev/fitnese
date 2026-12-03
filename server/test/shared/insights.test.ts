// Runs fixtures/insights.json — the same cases GymCore's InsightsFixtureTests.swift runs — through the TS port.
import insightsJson from '../../../fixtures/insights.json?raw'
import { test } from 'vitest'
import { assertEquals, assertThrows } from '../assert.ts'
import {
  assertTimeZone,
  contributions,
  effort,
  effortOfShare,
  efforts,
  freshest,
  type InsightExercise,
  type InsightWorkout,
  limitedMuscles,
  MUSCLE_GROUPS,
  recovery,
  recoveryHours,
  remaining,
  sessionFatigue,
  streak,
  weekKey,
  weeklySets,
} from '../../src/shared/insights.ts'

interface Fixture {
  exercises: InsightExercise[]
  cases: {
    name: string
    now: string
    time_zone: string
    goal: number
    limits: string
    workouts: InsightWorkout[]
    expected: {
      recovery: Record<string, number>
      weekly_sets: Record<string, number>
      streak: { current: number; longest: number; this_week_days: number; this_week_met: boolean }
      fresh: string[]
      limited: string[]
    }
  }[]
}

const fixture = JSON.parse(
  insightsJson,
) as Fixture
const byId = new Map(fixture.exercises.map((e) => [e.id, e]))
const lookup = (id: string) => byId.get(id)

for (const c of fixture.cases) {
  test(`insights fixture: ${c.name}`, () => {
    const now = new Date(c.now)
    const rec = recovery(c.workouts, lookup, now)
    assertEquals(
      Object.fromEntries(rec.map((r) => [r.group, r.percent])),
      Object.fromEntries(MUSCLE_GROUPS.map((g) => [g, c.expected.recovery[g] ?? 100])),
      'recovery',
    )
    assertEquals(
      Object.fromEntries(weeklySets(c.workouts, lookup, now, c.time_zone)),
      c.expected.weekly_sets,
      'sets',
    )
    const s = streak(c.workouts.map((w) => w.started_at), c.goal, now, c.time_zone)
    assertEquals(
      {
        current: s.current,
        longest: s.longest,
        this_week_days: s.this_week_days,
        this_week_met: s.this_week_met,
      },
      c.expected.streak,
      'streak',
    )
    const limited = limitedMuscles(c.limits)
    assertEquals([...limited].sort(), [...c.expected.limited].sort(), 'limited')
    assertEquals(freshest(rec, limited, now), c.expected.fresh, 'fresh')
  })
}

test('taxonomy: bench is chest + half triceps/shoulders; cardio works nothing; custom falls back to body part', () => {
  assertEquals(contributions({ id: 'b', bp: 'chest', tg: 'pectorals', sm: ['triceps', 'shoulders'] }), [
    { group: 'chest', weight: 1, primary: true },
    { group: 'triceps', weight: 0.5, primary: false },
    { group: 'shoulders', weight: 0.5, primary: false },
  ])
  assertEquals(contributions({ id: 'r', bp: 'cardio', tg: 'cardiovascular system' }), [])
  assertEquals(
    contributions({ id: 'c', bp: 'upper legs', tg: 'upper legs', mode: 'reps' }).map((c) => c.group),
    [
      'quads',
      'hamstrings',
      'glutes',
    ],
  )
  assertEquals(contributions({ id: 'x', bp: 'chest', tg: 'chest', mode: 'cardio' }), [])
})

test('effort bands and recovery hours match GymCore', () => {
  const set = (rir?: number, rpe?: number) => ({ r: 8, done: true, warmup: false, rir, rpe })
  assertEquals([undefined, 0, 1, 2, 2.5, 3, 4, 5, 6, 9, 24].map((r) => effort(set(r))), [
    1.15,
    1.15,
    1,
    0.9,
    0.9,
    0.75,
    0.6,
    0.5,
    0.35,
    0.2,
    0.1,
  ])
  assertEquals(effort(set(undefined, 8)), 0.9)
  assertEquals([0, 4, 20].map((l) => recoveryHours(l, 'chest')), [20, 48, 96])
  assertEquals(recoveryHours(4, 'biceps'), 36)
  assertEquals(recoveryHours(4, 'quads'), 60)
  assertEquals([1, 0.8, 0.7, 0.6, 0.5, 0.4, 0.3, 0.1].map(effortOfShare), [1, 0.9, 0.75, 0.6, 0.5, 0.35, 0.2, 0.1])
  // A full session: 16 % right after, 52 % after 12 h, 75 % after a day, recovered after two.
  const pct = (h: number) => Math.round(100 * (1 - remaining(sessionFatigue(4), h, 48)))
  assertEquals([0, 12, 24, 36, 48].map(pct), [16, 52, 75, 91, 100])
})

test('sets without RIR are judged against the exercise that day (HardSets.efforts)', () => {
  const s = (w_kg: number, r: number, rir?: number, style?: 'drop') => ({ w_kg, r, done: true, warmup: false, rir, style })
  assertEquals(efforts([s(60, 11), s(80, 9), s(100, 8, 1)]), [0.2, 0.5, 1])
  assertEquals(efforts([s(55, 10), s(60, 10), s(65, 10)]), [0.6, 1, 1.15])
  assertEquals(efforts([s(25, 16), s(25, 12), s(25, 10)]), [1.15, 1.15, 1.15])
  assertEquals(efforts([s(60, 8, 3), s(60, 8)]), [0.75, 0.75])
  assertEquals(efforts([s(100, 8, 1), s(60, 10, undefined, 'drop')]), [1, 1.15])
  assertEquals(efforts([s(0, 12)]), [1.15])
  assertEquals(efforts([s(60, 8, 3)]), [0.75])
})

test('weeks: Monday start in the zone, across DST', () => {
  const day = (iso: string) => new Date(iso).getTime()
  assertEquals(new Date(weekKey(day('2026-09-27T23:30:00Z'), 'UTC')).toISOString().slice(0, 10), '2026-09-21')
  assertEquals(
    new Date(weekKey(day('2026-09-27T23:30:00Z'), 'Europe/Berlin')).toISOString().slice(0, 10),
    '2026-09-28',
  )
  assertEquals(
    new Date(weekKey(day('2026-10-25T22:30:00Z'), 'Europe/Berlin')).toISOString().slice(0, 10),
    '2026-10-19',
  )
  assertThrows(() => assertTimeZone('Mars/Olympus'))
})
