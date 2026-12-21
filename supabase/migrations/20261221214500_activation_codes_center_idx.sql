-- Covering index for the foreign key student_activation_codes.center_id
-- (Supabase performance advisor 0001). Used when a center's rows are
-- deleted or scanned by center.
create index if not exists student_activation_codes_center_idx
  on private.student_activation_codes (center_id);
