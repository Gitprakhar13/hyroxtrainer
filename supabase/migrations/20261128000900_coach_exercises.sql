-- Lifts and accessories the plan builder uses to target weak stations
-- (engine/hyrox_engine/coaching.py).
insert into plans.exercises (id, name, station, unit, equipment, body_areas, substitutes) values
  ('deadlift',              'Deadlift',              null, 'kg',   '{barbell}',          '{back,hamstrings,legs}', '{romanian_deadlift,hip_thrust}'),
  ('bent_over_row',         'Bent-over row',         null, 'kg',   '{barbell}',          '{back,arms}',            '{cable_row}'),
  ('lat_pulldown',          'Lat pulldown',          null, 'kg',   '{cable}',            '{back,arms,shoulders}',  '{cable_row}'),
  ('bulgarian_split_squat', 'Bulgarian split squat', null, 'kg',   '{dumbbell,bench}',   '{legs,knees,hips}',      '{split_squat,leg_press}'),
  ('walking_lunge',         'Walking lunge',         null, 'm',    '{dumbbell}',         '{legs,knees,hips}',      '{step_up,leg_press}'),
  ('kb_swing',              'Kettlebell swing',      null, 'reps', '{kettlebell}',       '{hips,hamstrings,back}', '{hip_thrust}'),
  ('box_jump',              'Box jump',              null, 'reps', '{box}',              '{legs,knees,ankles}',    '{kb_swing,leg_press}'),
  ('wall_sit',              'Wall sit',              null, 's',    '{}',                 '{legs,knees}',           '{leg_press}'),
  ('dead_bug',              'Dead bug',              null, 'reps', '{}',                 '{core}',                 '{plank}'),
  ('pallof_press',          'Pallof press',          null, 'reps', '{cable}',            '{core}',                 '{plank}'),
  ('hanging_knee_raise',    'Hanging knee raise',    null, 'reps', '{bar}',              '{core,grip,shoulders}',  '{dead_bug}'),
  ('copenhagen_plank',      'Copenhagen plank',      null, 's',    '{bench}',            '{core,hips}',            '{plank}'),
  ('farmer_hold',           'Farmer hold',           null, 's',    '{kettlebell}',       '{grip,core}',            '{suitcase_hold}'),
  ('plate_pinch',           'Plate pinch',           null, 's',    '{plate}',            '{grip}',                 '{suitcase_hold}')
on conflict (id) do nothing;
