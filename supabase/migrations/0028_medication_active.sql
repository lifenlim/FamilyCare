-- Active / not-active medications. A medication that is no longer being taken
-- (course finished, stopped by the doctor) should not be tracked, should not
-- appear in the daily checklist, and should not trigger refill reminders.
--
-- Existing medications stay active.

alter table public.medications
  add column if not exists is_active boolean not null default true;

-- medications_with_balance is "select m.*", expanded once at creation, so the
-- view must be rebuilt to expose is_active. Same definition as 0027 except
-- the balance only depletes while the medication is active.
drop view if exists public.medications_with_balance;

create view public.medications_with_balance
with (security_invoker = true) as
select
  m.*,
  greatest(
    0,
    m.last_refill_balance
      - case when m.is_active then 1 else 0 end
        * coalesce(m.dose_amount, 0)
        * case m.frequency
            when 'once_daily' then 1
            when 'alternate_day' then 0.5
            when 'twice_daily' then 2
            when 'thrice_daily' then 3
            else 0
          end
        * floor(extract(epoch from (now() - m.last_refill_at)) / 86400.0)
  ) as current_balance
from public.medications m;

grant select on public.medications_with_balance to authenticated;

-- Push alerts: skip inactive medications. (Switching a medication between
-- active and not active in the app re-anchors its balance, which also re-arms
-- the zero/low alerts via the existing trigger.)
create or replace function public.get_due_critical_alerts(p_secret text)
returns table(
  circle_id uuid,
  alert_type text,
  entity_id uuid,
  title text,
  body text,
  user_id uuid,
  endpoint text,
  p256dh text,
  auth_key text
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_secret is null or p_secret <> (select value from public.app_secrets where key = 'cron_secret') then
    raise exception 'unauthorized';
  end if;

  return query
  with due as (
    select
      m.circle_id,
      'medication_zero'::text as alert_type,
      m.id as entity_id,
      m.name || ' is out' as title,
      '0 left for ' || coalesce(cc.patient_name, 'the patient')
        || '. Refill today.' as body
    from public.medications_with_balance m
    join public.care_circles cc on cc.id = m.circle_id
    where m.is_active
      and m.current_balance <= 0
      and not exists (
        select 1 from public.critical_alerts_sent s
        where s.alert_type = 'medication_zero' and s.entity_id = m.id
      )
    union all
    -- Inside the medication's chosen refill window but not yet out. A null
    -- days_left (no dose, or "as needed") compares as unknown and is skipped.
    select
      m.circle_id,
      'medication_low'::text,
      m.id,
      m.name || ' is running low',
      'About ' || floor(m.days_left)::int
        || case when floor(m.days_left) = 1 then ' day' else ' days' end
        || ' left for ' || coalesce(cc.patient_name, 'the patient')
        || '. Time to arrange a refill.'
    from (
      select
        mb.*,
        mb.current_balance / nullif(
          mb.dose_amount * case mb.frequency
            when 'once_daily' then 1
            when 'alternate_day' then 0.5
            when 'twice_daily' then 2
            when 'thrice_daily' then 3
            else 0
          end,
          0
        ) as days_left
      from public.medications_with_balance mb
    ) m
    join public.care_circles cc on cc.id = m.circle_id
    where m.is_active
      and m.current_balance > 0
      and m.days_left <= m.refill_reminder_weeks * 7
      and not exists (
        select 1 from public.critical_alerts_sent s
        where s.alert_type = 'medication_low' and s.entity_id = m.id
      )
    union all
    select
      a.circle_id,
      'appointment_today'::text,
      a.id,
      'Appointment today',
      a.title || ' at ' || to_char(a.appointment_at, 'FMHH12:MI AM')
        || coalesce(' — ' || a.location, '')
    from public.appointments a
    where a.appointment_at::date = current_date
      and not exists (
        select 1 from public.critical_alerts_sent s
        where s.alert_type = 'appointment_today' and s.entity_id = a.id
      )
  ),
  recipients as (
    select cc.id as circle_id, cc.owner_id as user_id from public.care_circles cc
    union
    select ccm.circle_id, ccm.user_id
    from public.care_circle_members ccm
    where ccm.role = 'editor'
  )
  select d.circle_id, d.alert_type, d.entity_id, d.title, d.body,
         r.user_id, ps.endpoint, ps.p256dh, ps.auth as auth_key
  from due d
  join recipients r on r.circle_id = d.circle_id
  join public.push_subscriptions ps on ps.user_id = r.user_id;
end;
$$;

grant execute on function public.get_due_critical_alerts(text) to anon;

notify pgrst, 'reload schema';
