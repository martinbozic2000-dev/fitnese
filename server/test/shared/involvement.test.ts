// Runs fixtures/involvement.json — the same cases GymCore's MuscleInvolvementFixtureTests.swift runs — through the
// TS port, over the whole bundled exercise library.
import involvementJson from '../../../fixtures/involvement.json?raw'
import libraryJson from '../../../ios/GymRollins/Resources/exercises.json?raw'
import { test } from 'vitest'
import { assertEquals } from '../assert.ts'
import type { InsightExercise } from '../../src/shared/insights.ts'
import { involvement, words } from '../../src/shared/involvement.ts'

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
