// get_training_insights: the app's recovery map, weekly set targets and streak, computed from the synced workouts
// the caller's RLS exposes (same maths as GymCore via _shared/insights.ts and the shared fixture).
import {
  assertTimeZone,
  defaultTarget,
  freshest,
  isoDay,
  limitedMuscles,
  MUSCLE_GROUPS,
  type MuscleGroup,
  recovery,
  streak,
  type TargetRange,
  weekKey,
  weeklySets,
} from '../../shared/insights.ts'
import { counted, resolveActivities } from '../../shared/activity.ts'
import type { ExerciseRow, MuscleTargetRow } from '../db.ts'
import { exerciseMap } from './common.ts'
import { round } from './format.ts'
import { requireReads, switchedOff, withheld } from './permissions.ts'
import { ok, type ToolCtx, ToolError, type ToolResult } from './result.ts'

const WINDOW_DAYS = 28
const MAX_WORKOUTS = 400
/** The app's default when no profile was saved (ProfileRecord.trainingDays). */
const DEFAULT_TRAINING_DAYS = 4

function targetsByGroup(rows: MuscleTargetRow[]): Map<MuscleGroup, TargetRange & { custom: boolean }> {
  const stored = new Map(rows.map((r) => [r.muscle, r]))
  return new Map(MUSCLE_GROUPS.map((g) => {
    const row = stored.get(g)
    return [
      g,
      row ? { min: row.min_sets, max: row.max_sets, custom: true } : { ...defaultTarget(g), custom: false },
    ]
  }))
}

export async function getTrainingInsights(
  { db, now }: ToolCtx,
  args: { time_zone?: string },
): Promise<ToolResult> {
  const tz = args.time_zone ?? 'UTC'
  try {
    assertTimeZone(tz)
  } catch {
    throw new ToolError(`Unknown time zone "${tz}". Use an IANA name such as Europe/Berlin.`)
  }
  // Workouts give the numbers; the plan permission covers the profile (weekly goal, limits note), custom exercises
  // and weekly targets, which RLS hides otherwise. Without it the goal/targets would be silent guesses.
  await requireReads(db, 'workouts', 'plan')
  // Outside workouts count toward the streak (plan 39, decision 5) while the owner lets agents read activity.
  const activityOff = await switchedOff(db, 'activity')
  const profile = await db.profile()
  const since = new Date(now.getTime() - WINDOW_DAYS * 86_400_000).toISOString()
  const [workouts, dates, targetRows, outside, spans] = await Promise.all([
    db.workouts({ since, limit: MAX_WORKOUTS }),
    db.workoutDates(),
    db.muscleTargets(),
    activityOff.length > 0 ? [] : db.healthActivities(),
    activityOff.length > 0 ? [] : db.workoutSpans(),
  ])
  const outsideDates = counted(resolveActivities(outside, spans)).map((a) => a.started_at)
  const exercises: Map<string, ExerciseRow> = await exerciseMap(
    db,
    workouts.flatMap((w) => w.workout_entries.map((e) => e.exercise_id)),
  )
  const lookup = (id: string) => exercises.get(id)
  const limited = limitedMuscles(profile?.limits ?? '')
  const rec = recovery(workouts, lookup, now)
  const sets = weeklySets(workouts, lookup, now, tz)
  const targets = targetsByGroup(targetRows)
  const week = weekKey(now.getTime(), tz)
  const goal = profile?.training_days ?? DEFAULT_TRAINING_DAYS
  const s = streak([...dates, ...outsideDates], goal, now, tz)

  return ok({
    ...(activityOff.length > 0 ? { withheld: [withheld(activityOff, 'Outside workouts in the streak')] } : {}),
    time_zone: tz,
    as_of: now.toISOString(),
    recovery: rec.map((r) => ({
      muscle: r.group,
      recovered_pct: r.percent,
      status: r.status,
      last_trained: r.last_trained,
      fully_recovered_at: r.recovered_at,
      ...(limited.has(r.group) ? { limited_by_injury_note: true } : {}),
    })),
    fresh: freshest(rec, limited, now),
    limits_note: profile?.limits ?? '',
    weekly_sets: {
      week_start: isoDay(week),
      week_end: isoDay(week + 6 * 86_400_000),
      muscles: MUSCLE_GROUPS.map((g) => {
        const t = targets.get(g)!
        const n = round(sets.get(g) ?? 0, 1)
        return {
          muscle: g,
          hard_sets: n,
          target_min: t.min,
          target_max: t.max,
          custom_target: t.custom,
          status: n < t.min ? 'below' : n > t.max ? 'above' : 'within',
        }
      }),
    },
    streak: {
      current_weeks: s.current,
      longest_weeks: s.longest,
      goal_days_per_week: s.goal,
      this_week_days: s.this_week_days,
      this_week_met: s.this_week_met,
    },
    method:
      'Hard sets = done, non-warm-up, non-cardio sets; an exercise counts 1 set for the muscle that does the ' +
      'movement and 0.5 for each muscle that does real work beside it (triceps in a press, biceps in a row), ' +
      'read from the movement pattern; muscles that only help count nothing. Recovery: load = effective hard ' +
      'sets = set effort × how hard the movement ' +
      "works the muscle (1 prime mover, 0.5 synergist, 0.25 helper, read from the exercise's movement pattern); " +
      "effort comes from logged RIR/RPE (failure 1.15, RIR 1 = 1), else from the set's reps against that day's " +
      'best set (Epley 1RM; unrated sets at the top weight are taken to failure), so ramp-up sets count in part. A session leaves fatigue 0.95 × (1 − e^(−1.4 × load/4)) fading as ' +
      '(1 − t/T)^1.5 over T = 48 h × (0.4 + 0.6 × load/4) (20–96 h), × 0.75 for arms, delts, traps, calves and ' +
      'abs or × 1.25 for quads, hamstrings, glutes and lower back, plus short-lived tiredness (0.6 of it, ' +
      'halving every 3 h); sessions ' +
      'combine as 1 − Π(1 − fatigue). A streak week has ' +
      'at least goal_days_per_week distinct days with a workout, an outside workout from Apple Health of 10 minutes ' +
      "or more that isn't part of a GymRollins workout included; the current week never breaks it. " +
      "limited_by_injury_note: the owner's limits note mentions a knee/legs (display only).",
  })
}
