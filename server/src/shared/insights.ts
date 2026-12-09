// Recovery %, weekly hard sets and weekly streaks: a hand-maintained TypeScript port of GymCore's Insights
// (ios/Packages/GymCore/Sources/GymCore/Insights/*.swift, the source of truth). Both run the shared fixture
// fixtures/insights.json, so a change on one side only fails a test suite. Keep in sync with the Swift source by
// hand. Pure: no I/O, `now` and the IANA time zone are parameters.

import { involvement, setShares } from './involvement.ts'

export const MUSCLE_GROUPS = [
  'chest',
  'shoulders',
  'traps',
  'upper_back',
  'lats',
  'lower_back',
  'biceps',
  'triceps',
  'forearms',
  'abs',
  'glutes',
  'quads',
  'hamstrings',
  'calves',
  'adductors',
  'abductors',
] as const
export type MuscleGroup = typeof MUSCLE_GROUPS[number]

export const LEGS: ReadonlySet<MuscleGroup> = new Set([
  'glutes',
  'quads',
  'hamstrings',
  'calves',
  'adductors',
  'abductors',
])
const MAJOR: ReadonlySet<MuscleGroup> = new Set([
  'chest',
  'shoulders',
  'upper_back',
  'lats',
  'glutes',
  'quads',
  'hamstrings',
])

export interface TargetRange {
  min: number
  max: number
}

export function defaultTarget(group: MuscleGroup): TargetRange {
  return MAJOR.has(group) ? { min: 10, max: 20 } : { min: 6, max: 12 }
}

/** Library/custom exercise fields the maths needs (`sm` = secondary muscles). */
export interface InsightExercise {
  id: string
  /** The name: recovery reads the movement pattern from it (`involvement.ts`). */
  n?: string | null
  bp: string
  tg: string
  sm?: string[] | null
  mode?: string | null
}

export interface InsightSet {
  /** Weight in kg (per dumbbell for a pair); 0 for bodyweight. Optional so older callers keep working. */
  w_kg?: number | null
  r: number
  sec?: number | null
  min?: number | null
  done: boolean
  warmup: boolean
  rir?: number | null
  rpe?: number | null
  style?: 'drop' | 'cooldown' | null
}

export interface InsightWorkout {
  started_at: string
  ended_at: string | null
  workout_entries: { exercise_id: string; workout_sets: InsightSet[] }[]
}

// ---- Taxonomy (MuscleTaxonomy.swift) ------------------------------------------------------------------------------

const TARGETS: Record<string, MuscleGroup[]> = {
  'pectorals': ['chest'],
  'serratus anterior': ['chest'],
  'delts': ['shoulders'],
  'traps': ['traps'],
  'levator scapulae': ['traps'],
  'upper back': ['upper_back'],
  'lats': ['lats'],
  'spine': ['lower_back'],
  'biceps': ['biceps'],
  'triceps': ['triceps'],
  'forearms': ['forearms'],
  'abs': ['abs'],
  'glutes': ['glutes'],
  'quads': ['quads'],
  'hamstrings': ['hamstrings'],
  'calves': ['calves'],
  'adductors': ['adductors'],
  'abductors': ['abductors'],
}

const MUSCLES: Record<string, MuscleGroup> = {
  'chest': 'chest',
  'upper chest': 'chest',
  'shoulders': 'shoulders',
  'deltoids': 'shoulders',
  'rear deltoids': 'shoulders',
  'rotator cuff': 'shoulders',
  'trapezius': 'traps',
  'traps': 'traps',
  'sternocleidomastoid': 'traps',
  'upper back': 'upper_back',
  'rhomboids': 'upper_back',
  'back': 'upper_back',
  'latissimus dorsi': 'lats',
  'lats': 'lats',
  'lower back': 'lower_back',
  'biceps': 'biceps',
  'brachialis': 'biceps',
  'triceps': 'triceps',
  'forearms': 'forearms',
  'wrists': 'forearms',
  'wrist flexors': 'forearms',
  'wrist extensors': 'forearms',
  'grip muscles': 'forearms',
  'hands': 'forearms',
  'core': 'abs',
  'obliques': 'abs',
  'abdominals': 'abs',
  'lower abs': 'abs',
  'hip flexors': 'abs',
  'glutes': 'glutes',
  'quadriceps': 'quads',
  'hamstrings': 'hamstrings',
  'calves': 'calves',
  'soleus': 'calves',
  'ankles': 'calves',
  'ankle stabilizers': 'calves',
  'feet': 'calves',
  'shins': 'calves',
  'inner thighs': 'adductors',
  'groin': 'adductors',
}

const BODY_PARTS: Record<string, MuscleGroup[]> = {
  'chest': ['chest'],
  'back': ['lats', 'upper_back'],
  'shoulders': ['shoulders'],
  'upper arms': ['biceps', 'triceps'],
  'lower arms': ['forearms'],
  'upper legs': ['quads', 'hamstrings', 'glutes'],
  'lower legs': ['calves'],
  'waist': ['abs'],
  'neck': ['traps'],
}

const norm = (s: string) => s.trim().toLowerCase()

export interface Contribution {
  group: MuscleGroup
  weight: number
  primary: boolean
}

function isCardio(ex: InsightExercise): boolean {
  return ex.mode ? ex.mode === 'cardio' : ex.bp === 'cardio'
}

export function contributions(ex: InsightExercise): Contribution[] {
  if (isCardio(ex)) return []
  const key = norm(ex.tg)
  let primary = TARGETS[key] ?? (MUSCLES[key] ? [MUSCLES[key]] : [])
  if (primary.length === 0) primary = BODY_PARTS[norm(ex.bp)] ?? []
  const share = primary.length === 0 ? 0 : 1 / primary.length
  const seen = new Set<MuscleGroup>(primary)
  const out: Contribution[] = primary.map((group) => ({ group, weight: share, primary: true }))
  for (const muscle of ex.sm ?? []) {
    const group = MUSCLES[norm(muscle)]
    if (!group || seen.has(group)) continue
    seen.add(group)
    out.push({ group, weight: 0.5, primary: false })
  }
  return out
}

// ---- Hard sets (HardSets.swift) -------------------------------------------------------------------------------

export function isHard(s: InsightSet): boolean {
  if (!s.done || s.warmup) return false
  return s.r > 0 || (s.sec ?? 0) > 0 || (s.min ?? 0) > 0
}

export const loggedRIR = (s: InsightSet): number | null => s.rir ?? (s.rpe != null ? 10 - s.rpe : null)

/** A set to failure, against 1 for a set one rep short of it. */
export const FAILURE_EFFORT = 1.15

/** HardSets.effort(rir:): RIR 0 → 1.15, 1 → 1, 2 → 0.9, 3 → 0.75, 4 → 0.6, 5 → 0.5, 6–7 → 0.35, 8–9 → 0.2, 10+ → 0.1. */
export function effortOfRIR(rir: number): number {
  const band = Math.floor(Math.max(0, rir))
  if (band < 1) return FAILURE_EFFORT
  if (band === 1) return 1
  if (band === 2) return 0.9
  if (band === 3) return 0.75
  if (band === 4) return 0.6
  if (band === 5) return 0.5
  if (band <= 7) return 0.35
  if (band <= 9) return 0.2
  return 0.1
}

/** HardSets.effort(share:): the share of the possible reps done, as effort. */
export function effortOfShare(share: number): number {
  if (share >= 0.85) return 1
  if (share >= 0.75) return 0.9
  if (share >= 0.65) return 0.75
  if (share >= 0.55) return 0.6
  if (share >= 0.45) return 0.5
  if (share >= 0.35) return 0.35
  if (share >= 0.25) return 0.2
  return 0.1
}

/** HardSets.effort: from a logged RIR/RPE, else as a top set (to failure). */
export function effort(s: InsightSet): number {
  return effortOfRIR(loggedRIR(s) ?? ASSUMED_TOP_SET_RIR)
}

/** RIR a set without one is taken to have had at the exercise's top weight: the owner trains to failure. */
export const ASSUMED_TOP_SET_RIR = 0
export const TOP_WEIGHT_SHARE = 0.975
export const WORKING_SET_SHARE = 0.9
export const WORKING_SET_MAX_RIR = 1
const epley = (kg: number, reps: number) => kg * (1 + reps / 30)
const epleyReps = (oneRepMax: number, kg: number) => 30 * (oneRepMax / kg - 1)

/**
 * HardSets.efforts: each hard set's effort. A set without RIR is judged against the exercise's strength that
 * session (Epley 1RM from logged sets' reps + RIR and every set's reps, else the best set at RIR 1): its RIR is the
 * reps its weight allows minus the reps done (0 at the top weight when no RIR was logged for the exercise, at most
 * 1, or the lowest logged RIR, within 90 % of it), and it counts by that or by the share of the possible reps done,
 * whichever is harder. A drop set without RIR is taken to failure; unweighted or timed sets count as top sets.
 */
export function efforts(sets: InsightSet[]): number[] {
  const kg = (s: InsightSet) => s.w_kg ?? 0
  const weighted = sets.filter((s) => kg(s) > 0 && s.r > 0)
  const logged: number[] = []
  for (const s of weighted) {
    const rir = loggedRIR(s)
    if (rir != null) logged.push(epley(kg(s), s.r + Math.max(0, rir)))
  }
  const done = weighted.map((s) => epley(kg(s), s.r))
  let capacity: number | null = null
  if (logged.length === 0) {
    if (weighted.length > 0) capacity = Math.max(...weighted.map((s) => epley(kg(s), s.r + ASSUMED_TOP_SET_RIR)))
  } else {
    capacity = Math.max(Math.max(...logged), done.length > 0 ? Math.max(...done) : 0)
  }
  const heaviest = weighted.length > 0 ? Math.max(...weighted.map(kg)) : 0
  const loggedRIRs = weighted.map(loggedRIR).filter((r): r is number => r != null)
  const lowestLogged = loggedRIRs.length > 0 ? Math.min(...loggedRIRs) : null
  const workingCap = Math.max(WORKING_SET_MAX_RIR, lowestLogged ?? 0)
  return sets.map((s) => {
    const rir = loggedRIR(s)
    if (rir != null) return effortOfRIR(rir)
    if (s.style === 'drop') return FAILURE_EFFORT
    if (capacity == null || kg(s) <= 0 || s.r <= 0) return effort(s)
    let est = Math.max(0, epleyReps(capacity, kg(s)) - s.r)
    if (kg(s) >= WORKING_SET_SHARE * heaviest) est = Math.min(est, workingCap)
    if (lowestLogged == null && kg(s) >= TOP_WEIGHT_SHARE * heaviest) est = Math.min(est, ASSUMED_TOP_SET_RIR)
    return Math.max(effortOfRIR(est), effortOfShare(s.r / (s.r + est)))
  })
}

interface Load {
  sets: number
  load: number
}

function loads(
  w: InsightWorkout,
  exercise: (id: string) => InsightExercise | undefined,
): Map<MuscleGroup, Load> {
  const out = new Map<MuscleGroup, Load>()
  const at = (group: MuscleGroup): Load => {
    let cur = out.get(group)
    if (!cur) out.set(group, cur = { sets: 0, load: 0 })
    return cur
  }
  for (const entry of w.workout_entries) {
    const ex = exercise(entry.exercise_id)
    if (!ex) continue
    const hard = entry.workout_sets.filter(isHard)
    if (hard.length === 0) continue
    // Weekly counts and recovery both read the movement (MuscleLoads.of): counts by role, recovery by effort.
    for (const c of setShares(ex)) at(c.group).sets += hard.length * c.weight
    const eff = efforts(hard).reduce((a, e) => a + e, 0)
    for (const c of involvement(ex)) at(c.group).load += eff * c.weight
  }
  return out
}

// ---- Recovery (RecoveryModel.swift) -----------------------------------------------------------------------------

export const RECOVERY_MAX_HOURS = 96
/** Effective hard sets that make a full session for a muscle. */
export const FULL_SESSION_LOAD = 4
const FAST: ReadonlySet<MuscleGroup> = new Set(['biceps', 'triceps', 'forearms', 'shoulders', 'traps', 'calves', 'abs'])
const SLOW: ReadonlySet<MuscleGroup> = new Set(['quads', 'hamstrings', 'glutes', 'lower_back'])
/** RecoveryModel.rate: small, quick groups 0.75 of the time, big leg and lower-back groups 1.25. */
export const recoveryRate = (g: MuscleGroup) => (FAST.has(g) ? 0.75 : SLOW.has(g) ? 1.25 : 1)
/** RecoveryModel.recoveryHours: 48 h for a full session, within 20…96, × the group's rate. */
export const recoveryHours = (load: number, group: MuscleGroup) =>
  Math.min(Math.max(48 * (0.4 + 0.6 * Math.max(0, load) / FULL_SESSION_LOAD), 20), RECOVERY_MAX_HOURS) *
  recoveryRate(group)
/** RecoveryModel.sessionFatigue: 0.95 × (1 − e^(−1.4 × load / 4)). */
export const sessionFatigue = (load: number) => 0.95 * (1 - Math.exp(-1.4 * Math.max(0, load) / FULL_SESSION_LOAD))
/** RecoveryModel.remaining: the lasting part ((1 − t / T)^1.5) and the session's own tiredness (0.6, halving every 3 h). */
export function remaining(initial: number, elapsedHours: number, hours: number): number {
  const t = Math.max(0, elapsedHours)
  if (t >= hours) return 0
  const lasting = initial * Math.pow(1 - t / hours, 1.5)
  const acute = 0.6 * initial * Math.pow(0.5, t / 3)
  return 1 - (1 - lasting) * (1 - acute)
}

export interface MuscleRecovery {
  group: MuscleGroup
  percent: number
  status: 'fresh' | 'recovering' | 'fatigued'
  last_trained: string | null
  recovered_at: string | null
}

export const statusOf = (percent: number): MuscleRecovery['status'] =>
  percent >= 90 ? 'fresh' : percent >= 50 ? 'recovering' : 'fatigued'

const HOUR = 3_600_000

export function recovery(
  workouts: InsightWorkout[],
  exercise: (id: string) => InsightExercise | undefined,
  now: Date,
): MuscleRecovery[] {
  const freshness = new Map<MuscleGroup, number>()
  const last = new Map<MuscleGroup, number>()
  const done = new Map<MuscleGroup, number>()
  for (const w of workouts) {
    const at = new Date(w.ended_at ?? w.started_at).getTime()
    if (at > now.getTime()) continue
    const elapsed = (now.getTime() - at) / HOUR
    for (const [group, l] of loads(w, exercise)) {
      if (l.load <= 0) continue
      last.set(group, Math.max(last.get(group) ?? -Infinity, at))
      const hours = recoveryHours(l.load, group)
      const left = remaining(sessionFatigue(l.load), elapsed, hours)
      if (left <= 0) continue
      freshness.set(group, (freshness.get(group) ?? 1) * (1 - left))
      done.set(group, Math.max(done.get(group) ?? -Infinity, at + hours * HOUR))
    }
  }
  return MUSCLE_GROUPS.map((group) => {
    const f = Math.min(1, Math.max(0, 1 - (freshness.get(group) ?? 1)))
    const percent = Math.round(100 * (1 - f))
    const l = last.get(group)
    const d = done.get(group)
    return {
      group,
      percent,
      status: statusOf(percent),
      last_trained: l !== undefined ? new Date(l).toISOString() : null,
      recovered_at: percent < 100 && d !== undefined ? new Date(d).toISOString() : null,
    }
  })
}

/** RecoveryModel.freshest: fresh, trained within `rotationDays`, not limited; most recovered, longest ago first. */
export function freshest(
  rows: MuscleRecovery[],
  limited: ReadonlySet<MuscleGroup>,
  now: Date,
  rotationDays = 28,
  count = 3,
): MuscleGroup[] {
  const since = now.getTime() - rotationDays * 24 * HOUR
  const order = (g: MuscleGroup) => MUSCLE_GROUPS.indexOf(g)
  const t = (r: MuscleRecovery) => (r.last_trained ? new Date(r.last_trained).getTime() : -Infinity)
  return rows
    .filter((r) => r.last_trained !== null && r.status === 'fresh' && t(r) >= since && !limited.has(r.group))
    .sort((a, b) => b.percent - a.percent || t(a) - t(b) || order(a.group) - order(b.group))
    .slice(0, count)
    .map((r) => r.group)
}

/** LimitedMuscles.swift: a knee/leg mention in the free-text limits note flags the leg groups (display only). */
export function limitedMuscles(limits: string): Set<MuscleGroup> {
  const words = limits.toLowerCase().split(/[^\p{L}]+/u)
  return words.some((w) => ['knee', 'knees', 'leg', 'legs'].includes(w)) ? new Set(LEGS) : new Set()
}

// ---- Weeks (TrainingWeek.swift): Monday–Sunday in an IANA time zone ------------------------------------------------

/** Throws RangeError for an unknown IANA zone. */
export function assertTimeZone(tz: string): void {
  new Intl.DateTimeFormat('en-US', { timeZone: tz })
}

const DAY_MS = 24 * HOUR

/** The civil date (yyyy-mm-dd, as a UTC-midnight epoch) of `t` in `tz`. */
export function civilDay(t: number, tz: string): number {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: tz,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  })
    .formatToParts(new Date(t))
  const get = (type: string) => Number(parts.find((p) => p.type === type)?.value)
  return Date.UTC(get('year'), get('month') - 1, get('day'))
}

/** The Monday (civil date epoch) of the week containing `t` in `tz`. */
export function weekKey(t: number, tz: string): number {
  const day = civilDay(t, tz)
  const weekday = (new Date(day).getUTCDay() + 6) % 7 // Monday = 0
  return day - weekday * DAY_MS
}

export const isoDay = (civil: number) => new Date(civil).toISOString().slice(0, 10)

/** WeeklySets.count: hard sets (prime mover 1, synergist 0.5) of workouts that started in `now`'s week. */
export function weeklySets(
  workouts: InsightWorkout[],
  exercise: (id: string) => InsightExercise | undefined,
  now: Date,
  tz: string,
): Map<MuscleGroup, number> {
  const week = weekKey(now.getTime(), tz)
  const out = new Map<MuscleGroup, number>()
  for (const w of workouts) {
    if (weekKey(new Date(w.started_at).getTime(), tz) !== week) continue
    for (const [group, l] of loads(w, exercise)) if (l.sets > 0) out.set(group, (out.get(group) ?? 0) + l.sets)
  }
  return out
}

// ---- Streak (StreakCalculator.swift) --------------------------------------------------------------------------

export interface Streak {
  current: number
  longest: number
  goal: number
  this_week_days: number
  this_week_met: boolean
}

export function streak(startedAt: string[], rawGoal: number, now: Date, tz: string): Streak {
  const goal = Math.min(Math.max(Math.trunc(rawGoal), 1), 7)
  const days = new Map<number, Set<number>>()
  for (const iso of startedAt) {
    const t = new Date(iso).getTime()
    if (t > now.getTime()) continue
    const week = weekKey(t, tz)
    days.set(week, (days.get(week) ?? new Set()).add(civilDay(t, tz)))
  }
  const count = (week: number) => days.get(week)?.size ?? 0
  const met = (week: number) => count(week) >= goal
  const thisWeek = weekKey(now.getTime(), tz)
  let current = 0
  for (let week = met(thisWeek) ? thisWeek : thisWeek - 7 * DAY_MS; met(week); week -= 7 * DAY_MS) current++
  let longest = 0
  let run = 0
  let prev: number | null = null
  for (const week of [...days.keys()].sort((a, b) => a - b)) {
    if (!met(week)) continue
    run = prev !== null && week - 7 * DAY_MS === prev ? run + 1 : 1
    longest = Math.max(longest, run)
    prev = week
  }
  return { current, longest, goal, this_week_days: count(thisWeek), this_week_met: met(thisWeek) }
}
