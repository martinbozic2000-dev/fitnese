-- A set's style beyond warm-up: 'drop' (a drop set, straight after the set before) or 'cooldown'. Null for plain sets
-- and rows from before this.
ALTER TABLE workout_sets ADD COLUMN style TEXT CHECK (style IS NULL OR style IN ('drop', 'cooldown'));
