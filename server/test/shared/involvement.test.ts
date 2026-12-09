// Runs fixtures/involvement.json — the same cases GymCore's MuscleInvolvementFixtureTests.swift runs — through the
// TS port, over the whole bundled exercise library.
import involvementJson from '../../../fixtures/involvement.json?raw'
import libraryJson from '../../../ios/GymRollins/Resources/exercises.json?raw'
import { test } from 'vitest'
import { assertEquals } from '../assert.ts'
import type { InsightExercise } from '../../src/shared/insights.ts'
import { weeklySets } from '../../src/shared/insights.ts'
import { involvement, setShares, words } from '../../src/shared/involvement.ts'

const fixture = JSON.parse(involvementJson) as {
  custom: { n: string; bp: string; expected: string }[]
  library: Record<string, string>
}
const library = JSON.parse(libraryJson) as (InsightExercise & { n: string })[]
const text = (ex: InsightExercise) =>
  involvement(ex).map((c) => `${c.group}:${Math.round(c.weight * 100)}`).join(',')

test('involvement: every library exercise matches GymCore', () => {
  assertEquals(library.length, Object.keys(fixture.library).length)
  const wrong = library.filter((ex) => text(ex) !== fixture.library[ex.id])
    .map((ex) => `${ex.id} ${ex.n}: ${text(ex)} != ${fixture.library[ex.id]}`)
  assertEquals(wrong, [])
})

test('involvement: custom exercises are read from their name', () => {
  for (const c of fixture.custom) {
    assertEquals(text({ id: 'custom', n: c.n, bp: c.bp, tg: c.bp, mode: 'reps' }), c.expected, c.n)
  }
})

test('involvement: words are lowercase, singular and whole; no name keeps the contributions', () => {
  assertEquals(words('Cable Pull-Downs (v. 2)'), ' cable pull down v 2 ')
  assertEquals(words('Bench Press'), ' bench press ')
  assertEquals(text({ id: 'b', bp: 'chest', tg: 'pectorals', sm: ['triceps', 'shoulders'] }), 'chest:100,triceps:50,shoulders:50')
  assertEquals(text({ id: 's', bp: 'back', tg: 'traps', sm: ['shoulders'] }), 'traps:100,shoulders:50')
  assertEquals(text({ id: 's', n: 'dumbbell shrug', bp: 'back', tg: 'traps', sm: ['shoulders'] }), 'traps:100,forearms:25')
  assertEquals(text({ id: 'r', n: 'run', bp: 'cardio', tg: 'cardiovascular system' }), '')
})

test('set shares: the prime mover and synergists count toward the weekly sets, helpers do not', () => {
  const shares = (ex: InsightExercise) => setShares(ex).map((c) => `${c.group}:${Math.round(c.weight * 100)}`).join(',')
  assertEquals(
    shares({ id: 'p', n: 'pull-up', bp: 'back', tg: 'lats', sm: ['biceps', 'forearms'] }),
    'lats:100,biceps:50,upper_back:50',
  )
  assertEquals(shares({ id: 'f', n: 'cable low fly', bp: 'chest', tg: 'pectorals', sm: ['deltoids', 'triceps'] }), 'chest:100')
  assertEquals(shares({ id: 'e', n: 'lever leg extension', bp: 'upper legs', tg: 'quads', sm: ['hamstrings'] }), 'quads:100')
  // No pattern: every primary group keeps its share of the set, however small.
  assertEquals(
    shares({ id: 'j', n: 'Box Jump', bp: 'upper legs', tg: 'upper legs', mode: 'reps' }),
    'quads:33,hamstrings:33,glutes:33',
  )
  // No name (older callers): the library's roles.
  assertEquals(shares({ id: 's', bp: 'back', tg: 'traps', sm: ['shoulders'] }), 'traps:100,shoulders:50')
})

test("weekly sets: a leg day counts by movement, not by the library's roles", () => {
  // The owner's leg day of 2026-12-08: 9 quad sets and 5 hamstring sets showed as quads 6, hamstrings 9.5.
  const exercises: InsightExercise[] = [
    { id: '0586', n: 'lever lying leg curl', bp: 'upper legs', tg: 'hamstrings', sm: ['calves'] },
    { id: 'pendulum', n: 'Machine Pendulum Squat', bp: 'upper legs', tg: 'upper legs', mode: 'reps' },
    { id: '0085', n: 'barbell romanian deadlift', bp: 'upper legs', tg: 'glutes', sm: ['hamstrings', 'lower back'] },
    { id: 'press', n: 'Machine Leg Press (Moving Chair)', bp: 'upper legs', tg: 'upper legs', mode: 'reps' },
    { id: '1391', n: 'sled calf press on leg press', bp: 'lower legs', tg: 'calves', sm: ['hamstrings', 'quadriceps'] },
    { id: '0585', n: 'lever leg extension', bp: 'upper legs', tg: 'quads', sm: ['hamstrings'] },
    { id: '0598', n: 'lever seated hip adduction', bp: 'upper legs', tg: 'adductors', sm: ['hamstrings', 'glutes'] },
    { id: '1452', n: 'lever seated crunch', bp: 'waist', tg: 'abs', sm: ['obliques'] },
  ]
  const sets = (n: number, warmups = 0) => [
    ...Array.from({ length: warmups }, () => ({ w_kg: 20, r: 8, done: true, warmup: true })),
    ...Array.from({ length: n }, () => ({ w_kg: 60, r: 8, done: true, warmup: false })),
  ]
  const workout = {
    started_at: '2026-12-08T15:23:00Z',
    ended_at: '2026-12-08T16:23:00Z',
    workout_entries: [
      { exercise_id: '0586', workout_sets: sets(3) },
      { exercise_id: 'pendulum', workout_sets: sets(3, 2) },
      { exercise_id: '0085', workout_sets: sets(2, 2) },
      { exercise_id: 'press', workout_sets: sets(3) },
      { exercise_id: '1391', workout_sets: sets(2) },
      { exercise_id: '0585', workout_sets: sets(3) },
      { exercise_id: '0598', workout_sets: sets(2) },
      { exercise_id: '1452', workout_sets: sets(2) },
    ],
  }
  const counts = weeklySets([workout], (id) => exercises.find((e) => e.id === id), new Date('2026-12-09T03:00:00Z'), 'UTC')
  assertEquals(Object.fromEntries(counts), {
    lower_back: 1,
    abs: 2,
    glutes: 4,
    quads: 9,
    hamstrings: 5,
    calves: 2,
    adductors: 2,
  })
})
