create or replace function public.get_exam_percentile(p_session_id uuid)
returns table (
  percentile numeric,
  better_than integer,
  cohort_size integer,
  rank_position integer,
  average_score numeric,
  top_score numeric
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid;
  v_score numeric;
  v_exam uuid;
  v_better numeric;
  v_total numeric;
  v_rank numeric;
  v_avg numeric;
  v_top numeric;
begin
  if auth.uid() is null then
    return;
  end if;

  if to_regclass('public.examination_sessions') is null then
    return;
  end if;

  execute format(
    'select user_id::uuid, score::numeric, examination_id::uuid
     from public.examination_sessions
     where id = $1'
  ) into v_user, v_score, v_exam using p_session_id;

  if v_user is null or v_user <> auth.uid() or v_score is null then
    return;
  end if;

  execute format(
    'select
       count(*) filter (where score::numeric < $2),
       count(*),
       count(*) filter (where score::numeric > $2) + 1,
       avg(score::numeric),
       max(score::numeric)
     from public.examination_sessions
     where examination_id = $1
       and status in (''submitted'', ''expired'')
       and score is not null'
  ) into v_better, v_total, v_rank, v_avg, v_top using v_exam, v_score;

  percentile := case
    when coalesce(v_total, 0) <= 1 then 100
    else round((v_better / nullif(v_total - 1, 0)) * 100)
  end;
  better_than := round(percentile);
  cohort_size := coalesce(v_total::integer, 0);
  rank_position := coalesce(v_rank::integer, 1);
  average_score := coalesce(v_avg, 0);
  top_score := coalesce(v_top, v_score);

  return next;
end;
$$;

revoke all on function public.get_exam_percentile(uuid) from public, anon;
grant execute on function public.get_exam_percentile(uuid) to authenticated;
