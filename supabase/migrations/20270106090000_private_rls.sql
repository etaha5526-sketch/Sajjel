-- Four early internal tables had no row security, unlike all later ones. Nobody
-- holds a grant on them and the schema is not exposed, so nothing was open; this
-- is the second lock (found by supabase/scripts/check-hosted.sql).
alter table private.counters enable row level security;
alter table private.counters force row level security;
alter table private.student_activation_codes enable row level security;
alter table private.student_activation_codes force row level security;
alter table private.rate_limits enable row level security;
alter table private.rate_limits force row level security;
alter table private.outbox_dedupe enable row level security;
alter table private.outbox_dedupe force row level security;
