-- BR@VO rebuild — migration 5 of 7
-- Notifications: level-targeted campaigns; audit fields; content manifest
-- for offline clients.
--
-- Additive and idempotent.

begin;

-- ============================================================
-- 1) notifications: targeting and provenance
-- ============================================================
alter table public.notifications
  add column if not exists academic_level text
    check (academic_level is null or public.normalize_level(academic_level) = academic_level),
  add column if not exists campaign_id uuid,
  add column if not exists created_by uuid references auth.users(id) on delete set null,
  add column if not exists channel text not null default 'in_app',
  add column if not exists sent_at timestamptz,
  add column if not exists metadata jsonb not null default '{}'::jsonb;

do $$
begin
  alter table public.notifications
    drop constraint if exists notifications_category_check;
  alter table public.notifications
    add constraint notifications_category_check
    check (category in (
      'payment', 'registration', 'examination', 'result', 'payout',
      'competition', 'announcement', 'system',
      'level_change', 'material', 'reward', 'wallet'
    )) not valid;

  alter table public.notifications
    drop constraint if exists notifications_channel_check;
  alter table public.notifications
    add constraint notifications_channel_check
    check (channel in ('in_app', 'email', 'sms', 'push')) not valid;
end
$$;

create index if not exists notifications_level_created_idx
  on public.notifications (academic_level, created_at desc);
create index if not exists notifications_campaign_idx
  on public.notifications (campaign_id);

-- ============================================================
-- 2) notification_campaigns
-- ============================================================
create table if not exists public.notification_campaigns (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(trim(title)) between 1 and 120),
  body text not null check (char_length(trim(body)) between 1 and 2000),
  category text not null default 'announcement',
  audience_level text
    check (audience_level is null or public.normalize_level(audience_level) = audience_level),
  audience_track text references public.academic_tracks(id),
  audience_university uuid,
  competition_id uuid,
  status text not null default 'sent'
    check (status in ('draft', 'scheduled', 'sent', 'cancelled')),
  scheduled_at timestamptz,
  sent_at timestamptz,
  recipient_count integer not null default 0 check (recipient_count >= 0),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists notification_campaigns_created_idx
  on public.notification_campaigns (created_at desc);
create index if not exists notification_campaigns_level_idx
  on public.notification_campaigns (audience_level, created_at desc);

alter table public.notification_campaigns enable row level security;

drop policy if exists "Admins manage notification campaigns" on public.notification_campaigns;
create policy "Admins manage notification campaigns"
on public.notification_campaigns for all to authenticated
using (public.has_role((select auth.uid()), 'admin'))
with check (public.has_role((select auth.uid()), 'admin'));

revoke all on public.notification_campaigns from public, anon, authenticated;
grant select, insert, update, delete on public.notification_campaigns to authenticated;

-- ============================================================
-- 3) Notification RLS
-- ============================================================
alter table public.notifications enable row level security;

-- Production already has `notifications_read` (own rows + admins) and
-- `notifications_admin`. Do not add wider duplicates; only add the missing
-- self-update policy, which neither production policy provides.
drop policy if exists "Students read their own notifications" on public.notifications;
drop policy if exists "Admins manage notifications" on public.notifications;
drop policy if exists "Students mark their own notifications read" on public.notifications;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'notifications'
      and policyname in ('notifications_read', 'notifications_admin')
  ) then
    create policy "Students read their own notifications"
    on public.notifications for select to authenticated
    using (user_id = (select auth.uid()));

    create policy "Admins manage notifications"
    on public.notifications for all to authenticated
    using (public.has_role((select auth.uid()), 'admin'))
    with check (public.has_role((select auth.uid()), 'admin'));
  end if;
end
$$;

create policy "Students mark their own notifications read"
on public.notifications for update to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

-- ============================================================
-- 4) audit_logs: request correlation
-- ============================================================
alter table public.audit_logs
  add column if not exists request_id uuid,
  add column if not exists ip_address inet,
  add column if not exists user_agent text;

create index if not exists audit_logs_actor_idx
  on public.audit_logs (actor_id, created_at desc);
create index if not exists audit_logs_request_idx
  on public.audit_logs (request_id)
  where request_id is not null;

alter table public.audit_logs enable row level security;

-- Production's `audit_logs_admin` already grants admins full access. Only add
-- the narrower read policy when no production equivalent exists, otherwise the
-- duplicate would be dead weight.
drop policy if exists "Admins read audit logs" on public.audit_logs;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'audit_logs'
      and policyname = 'audit_logs_admin'
  ) then
    create policy "Admins read audit logs"
    on public.audit_logs for select to authenticated
    using (public.has_role((select auth.uid()), 'admin'));
  end if;
end
$$;

-- ============================================================
-- 5) Content manifest for offline clients
-- ============================================================
-- Exposes only published content, with the version/checksum pair the client
-- uses to decide what to download. security_invoker keeps RLS in force.
create or replace view public.content_manifest
with (security_invoker = true)
as
select
  'material'::text as entity,
  material.id,
  material.version,
  material.checksum,
  material.object_path,
  material.mime_type,
  material.size_bytes,
  material.updated_at,
  material.status
from public.academic_materials as material
where material.status in ('published', 'archived')
union all
select
  'exam'::text as entity,
  exam.id,
  exam.version,
  null::text as checksum,
  null::text as object_path,
  null::text as mime_type,
  null::bigint as size_bytes,
  exam.updated_at,
  exam.status
from public.examinations as exam
where exam.access_type = 'free'
  and exam.published_at is not null;

revoke all on public.content_manifest from public, anon, authenticated;
grant select on public.content_manifest to authenticated;

commit;
