// How hard an exercise works each muscle group, for recovery and the weekly sets: a hand-maintained TypeScript port
// of GymCore's MuscleInvolvement.swift (the source of truth). The exercise is read as a movement pattern from its name
// and target; each pattern has fixed weights (1 prime mover, 0.5 a synergist doing real work, 0.25 a helper).
// Exercises no pattern fits keep `contributions`. Both sides run fixtures/involvement.json over the whole library.

import { type Contribution, contributions, type InsightExercise, type MuscleGroup } from './insights.ts'

type Weights = [MuscleGroup, number][]

const LEG_GROUPS: ReadonlySet<MuscleGroup> = new Set([
  'glutes',
  'quads',
  'hamstrings',
  'calves',
  'adductors',
  'abductors',
  'lower_back',
])

/** The name as lowercase words in singular ("Cable Pull-Downs" → " cable pull down "), padded for whole words. */
export function words(name: string): string {
  const tokens = name.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter((t) => t.length > 0).map((t) =>
    [...t].length > 3 && t.endsWith('s') && !t.endsWith('ss') ? t.slice(0, -1) : t
  )
  return ` ${tokens.join(' ')} `
}

/** MuscleInvolvement.pattern: the rules, first match wins. */
export function pattern(name: string, primary: MuscleGroup[]): Weights | null {
  const text = words(name)
  const w = (...phrases: string[]) => phrases.some((p) => text.includes(` ${p} `))
  const only = primary.length === 1 ? primary[0] : null
  const subset = (of: ReadonlySet<MuscleGroup>) => primary.every((g) => of.has(g))
  const legs = primary.length === 0 || primary.some((g) => LEG_GROUPS.has(g))
  const anyLeg = primary.length > 1 && subset(LEG_GROUPS)
  const anyArm = primary.length > 1 && subset(new Set<MuscleGroup>(['biceps', 'triceps']))
  const back = primary.length === 0 || primary.some((g) => g === 'lats' || g === 'upper_back')

  // A loaded carry is grip and traps work, whatever the library files it under (a farmer's walk is "quads").
  if (w('farmer', 'suitcase carry')) return [['forearms', 1], ['traps', 0.5], ['abs', 0.25]]

  // Legs and hips.
  if (legs) {
    if (w('calf', 'calve') || only === 'calves') return [['calves', 1]]
    if (w('leg curl', 'hamstring curl', 'ham curl') || ((only === 'hamstrings' || anyLeg) && w('curl'))) {
      return [['hamstrings', 1]]
    }
    if (w('leg extension') || ((only === 'quads' || anyLeg) && w('extension'))) return [['quads', 1]]
    if (w('adduction', 'adductor') || only === 'adductors') return [['adductors', 1]]
    if (w('abduction', 'abductor') || only === 'abductors') return [['abductors', 1], ['glutes', 0.25]]
    if (w('hip thrust', 'thrust', 'bridge', 'kickback', 'pull through', 'donkey kick')) {
      return [['glutes', 1], ['hamstrings', 0.25]]
    }
    if (w('romanian', 'rdl', 'stiff', 'straight leg deadlift', 'good morning')) {
      return [['hamstrings', 1], ['glutes', 0.5], ['lower_back', 0.5]]
    }
    // The handles at the sides let the knees travel: the quads do real work (Swinton et al. 2011).
    if (w('trap bar deadlift', 'hex bar deadlift')) {
      return [['glutes', 1], ['quads', 0.5], ['hamstrings', 0.5], ['lower_back', 0.5], ['traps', 0.25], [
        'forearms',
        0.25,
      ]]
    }
    if (w('deadlift')) {
      return [['glutes', 1], ['hamstrings', 0.5], ['lower_back', 0.5], ['quads', 0.25], ['traps', 0.25], [
        'forearms',
        0.25,
      ]]
    }
    if (w('hyperextension', 'back extension') || only === 'lower_back') {
      return [['lower_back', 1], ['glutes', 0.5], ['hamstrings', 0.5]]
    }
    if (
      w('squat', 'leg press', 'lunge', 'step up', 'hack', 'split', 'pistol') ||
      ((anyLeg || only === 'quads') && w('press'))
    ) {
      return [['quads', 1], ['glutes', 0.5], ['adductors', 0.25]]
    }
    if (only === 'glutes') return [['glutes', 1], ['hamstrings', 0.25]]
    if (only === 'quads') return [['quads', 1], ['glutes', 0.5]]
    if (only === 'hamstrings') return [['hamstrings', 1], ['glutes', 0.25]]
  }

  // Shoulders and traps.
  if (w('shrug')) return [['traps', 1], ['forearms', 0.25]]
  if (w('upright row')) return [['shoulders', 1], ['traps', 0.5], ['biceps', 0.25]]
  if (
    w(
      'rear delt',
      'rear deltoid',
      'reverse fly',
      'reverse flye',
      'rear fly',
      'face pull',
      'rear lateral',
      'reverse pec deck',
    )
  ) {
    return [['shoulders', 1], ['upper_back', 0.5], ['traps', 0.25]]
  }
  if (only === 'shoulders') {
    if (w('raise')) return [['shoulders', 1], ['traps', 0.25]]
    if (w('press', 'arnold', 'handstand', 'pike')) return [['shoulders', 1], ['triceps', 0.5], ['traps', 0.25]]
    return [['shoulders', 1]]
  }

  // Chest.
  if (only === 'chest') {
    if (w('fly', 'flye', 'flie', 'crossover', 'cross over', 'pec deck')) return [['chest', 1], ['shoulders', 0.25]]
    if (w('pullover')) return [['chest', 1], ['lats', 0.5], ['triceps', 0.25]]
    return [['chest', 1], ['triceps', 0.5], ['shoulders', 0.5]]
  }

  // Back.
  if (back) {
    if (w('pullover', 'straight arm')) return [['lats', 1], ['triceps', 0.25]]
    if (
      w('pulldown', 'pull down', 'pull up', 'pullup', 'chin up', 'chinup', 'chin', 'muscle up') ||
      (only === 'lats' && !w('row'))
    ) {
      return [['lats', 1], ['biceps', 0.5], ['upper_back', 0.5], ['forearms', 0.25]]
    }
    if (w('row') || only === 'upper_back' || primary.length > 1) {
      const main: Weights = only === 'lats' ? [['lats', 1], ['upper_back', 0.5]] : [['upper_back', 1], ['lats', 0.5]]
      return [...main, ['biceps', 0.5], ['forearms', 0.25], ['traps', 0.25], ['shoulders', 0.25]]
    }
  }
  if (only === 'traps') return [['traps', 1]]

  // Arms.
  if (only === 'biceps' || (anyArm && w('curl'))) {
    return [['biceps', 1], ['forearms', w('hammer', 'reverse', 'zottman') ? 0.5 : 0.25]]
  }
  if (only === 'triceps' || (anyArm && w('tricep', 'pushdown', 'skull', 'extension', 'kickback', 'dip', 'jm'))) {
    // A JM press bends at the elbow like a skull crusher: chest and shoulders only steady the bar.
    if (w('jm')) return [['triceps', 1], ['chest', 0.25], ['shoulders', 0.25]]
    const pressing = w('dip', 'bench', 'push up', 'pushup') || (w('press') && !w('french'))
    if (pressing && !w('extension')) return [['triceps', 1], ['chest', 0.5], ['shoulders', 0.5]]
    return [['triceps', 1]]
  }
  if (only === 'forearms') return [['forearms', 1]]
  if (only === 'abs') return [['abs', 1]]
  return null
}

/** MuscleInvolvement.of. An exercise without a name (older callers) keeps `contributions`. */
export function involvement(ex: InsightExercise): Contribution[] {
  const fallback = contributions(ex)
  if (fallback.length === 0 && (ex.mode ? ex.mode === 'cardio' : ex.bp === 'cardio')) return []
  if (ex.n == null) return fallback
  const weights = pattern(ex.n, fallback.filter((c) => c.primary).map((c) => c.group))
  if (!weights) return fallback
  return weights.map(([group, weight]) => ({ group, weight, primary: weight >= 1 }))
}

/** A muscle counts toward the weekly sets from this weight up: a synergist's half set. Helpers (0.25) count nothing. */
export const COUNTED_SHARE = 0.5

/**
 * MuscleInvolvement.setShares: what one hard set adds to each muscle's weekly sets (prime mover 1, synergist 0.5,
 * helpers nothing). An exercise no pattern fits keeps its library roles, each of its primary groups included.
 */
export function setShares(ex: InsightExercise): Contribution[] {
  return involvement(ex).filter((c) => c.primary || c.weight >= COUNTED_SHARE)
}
