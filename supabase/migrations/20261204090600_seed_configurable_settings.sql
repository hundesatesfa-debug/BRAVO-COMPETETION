-- BR@VO rebuild — migration 7 of 7
-- Configurable defaults. Never overwrites a value an admin already set.
--
-- system_settings.key is constrained to lowercase letters, digits and
-- underscores (^[a-z][a-z0-9_]{1,63}$), so keys use underscores, not dots.

begin;

insert into public.system_settings (key, value)
values
  ('competition_grand_premium_fee_etb', '100'::jsonb),
  ('competition_weekly_challenge_fee_etb', '10'::jsonb),
  ('competition_grand_premium_reward_share_pct', '75'::jsonb),
  ('competition_weekly_challenge_reward_share_pct', '75'::jsonb),
  ('competition_grand_premium_winner_percent', '10'::jsonb),
  ('competition_weekly_challenge_winner_percent', '10'::jsonb),
  ('platform_currency', '"ETB"'::jsonb),
  ('exams_default_seconds_per_question', '40'::jsonb),
  ('exams_default_attempt_limit', '1'::jsonb),
  ('exams_default_pass_mark', '50'::jsonb),
  ('materials_max_upload_mb', '50'::jsonb),
  ('notifications_default_category', '"announcement"'::jsonb)
on conflict (key) do nothing;

commit;
