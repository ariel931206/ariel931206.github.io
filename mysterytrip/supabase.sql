-- MysteryTrip MVP: consented pseudonymous event collection; administrator-only aggregates.
create schema if not exists mtrip_private;
revoke all on schema mtrip_private from public, anon, authenticated;
create table if not exists mtrip_private.events (
 id uuid primary key,
 browser uuid not null,
 action text not null check (action in ('visit','search','save_wish','reveal','interest','decline')),
 at timestamptz not null default now(),
 region text check (region in ('all','jp','kr','sea','hk')),
 budget integer check (budget in (8000,10000,12000,15000,18000,20000,25000,30000)),
 people integer check (people between 1 and 6)
);
alter table mtrip_private.events add column if not exists lead integer check (lead between 0 and 30);
alter table mtrip_private.events add column if not exists duration text check (duration in ('all','3','4','5'));
create index if not exists mtrip_events_at_idx on mtrip_private.events(at);
create index if not exists mtrip_events_browser_at_idx on mtrip_private.events(browser,at desc);
create table if not exists mtrip_private.admins(uid uuid primary key references auth.users(id) on delete cascade);
alter table mtrip_private.events enable row level security;
alter table mtrip_private.admins enable row level security;
revoke all on all tables in schema mtrip_private from public, anon, authenticated;

create or replace function public.mtrip_record(p_event jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
 a text := p_event->>'action';
 b uuid := (p_event->>'browser')::uuid;
 e uuid := (p_event->>'id')::uuid;
 r text := p_event->>'region';
 v integer := (p_event->>'budget')::integer;
 n integer := (p_event->>'people')::integer;
 l integer := (p_event->>'lead')::integer;
 d text := p_event->>'duration';
begin
 if a is null or a not in ('visit','search','save_wish','reveal','interest','decline') or b is null or e is null then
   raise exception 'invalid event';
 end if;
 if a in ('search','save_wish') and (r is null or v is null or n is null) then
   raise exception 'missing request conditions';
 end if;
 if a not in ('search','save_wish') then r:=null; v:=null; l:=null; d:=null; end if;
 -- Bound event frequency per pseudonymous browser; client identity is not proof of a unique person.
 if (select count(*) from mtrip_private.events where browser=b and at>now()-interval '1 minute') >= 60 then
   raise exception 'rate limit';
 end if;
 insert into mtrip_private.events(id,browser,action,region,budget,people,lead,duration)
 values(e,b,a,r,v,n,l,d) on conflict(id) do nothing;
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.mtrip_record(jsonb) from public;
grant execute on function public.mtrip_record(jsonb) to anon,authenticated;

create or replace function public.mtrip_stats() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from mtrip_private.admins where uid=auth.uid()) then
  raise exception 'administrator access required' using errcode='42501';
 end if;
 with recent as (select * from mtrip_private.events where at>=now()-interval '30 days'),
 latest as (select distinct on (browser) * from recent where action='save_wish' order by browser,at desc,id desc),
 regions as (select case region when 'all' then '亞洲不限' when 'jp' then '日本' when 'kr' then '韓國' when 'sea' then '東南亞' when 'hk' then '港澳' end as label,count(*) as n from latest group by 1),
 budgets as (select case when budget<=10000 then '10,000 以下' when budget<=15000 then '10,001–15,000' when budget<=20000 then '15,001–20,000' when budget<=25000 then '20,001–25,000' else '25,001 以上' end as label,count(*) as n from latest group by 1),
 parties as (select people::text||' 人' as label,count(*) as n from latest group by 1),
 leads as (select case when lead is null then '未記錄' when lead<=7 then '7 天內' when lead<=14 then '8–14 天' else '15–30 天' end as label,count(*) as n from latest group by 1),
 durations as (select case duration when 'all' then '3–5 天皆可' when '3' then '3 天' when '4' then '4 天' when '5' then '5 天' else '未記錄' end as label,count(*) as n from latest group by 1),
 counts as (select action,count(*) as n from recent group by action)
 select jsonb_build_object(
 'browsers',(select count(distinct browser) from recent),
 'requests',(select count(*) from latest),
 'travelers',(select coalesce(sum(people),0) from latest),
 'counts',coalesce((select jsonb_object_agg(action,n) from counts),'{}'::jsonb),
 'groups',jsonb_build_object(
 'region',coalesce((select jsonb_object_agg(label,n) from regions),'{}'::jsonb),
 'budget',coalesce((select jsonb_object_agg(label,n) from budgets),'{}'::jsonb),
 'party',coalesce((select jsonb_object_agg(label,n) from parties),'{}'::jsonb),
 'lead',coalesce((select jsonb_object_agg(label,n) from leads),'{}'::jsonb),
 'duration',coalesce((select jsonb_object_agg(label,n) from durations),'{}'::jsonb)
 )) into result;
 return result;
end $$;
revoke all on function public.mtrip_stats() from public,anon;
grant execute on function public.mtrip_stats() to authenticated;

-- Create an administrator in Supabase Authentication > Users, then execute:
-- insert into mtrip_private.admins(uid) values ('REPLACE-WITH-AUTH-USER-UUID') on conflict do nothing;
-- Set project URL and PUBLIC publishable/anon key in mysterytrip/config.js.
-- For actual launch: enforce stronger abuse protection, explicit retention/deletion policy, and access audit.
