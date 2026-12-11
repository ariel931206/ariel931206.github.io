-- MysteryTrip v5: opt-in pseudonymous events. Private rows, read-only aggregates.
create schema if not exists mtrip_private;
revoke all on schema mtrip_private from public,anon,authenticated;
grant usage on schema mtrip_private to anon,authenticated;
create table if not exists mtrip_private.events_v5 (
 id uuid primary key,
 browser uuid not null,
 action text not null check(action in ('visit','search','save_wish','reveal','interest','decline')),
 at timestamptz not null,
 received_at timestamptz not null default now(),
 regions text[],
 exclusions text[],
 durations text[],
 budget integer check(budget in (8000,10000,12000,15000,18000,20000,25000,30000)),
 people integer check(people between 1 and 6),
 lead integer check(lead between 0 and 30)
);
create index if not exists events_v5_at_idx on mtrip_private.events_v5(at);
create index if not exists events_v5_browser_received_idx on mtrip_private.events_v5(browser,received_at desc);
create table if not exists mtrip_private.dashboard_access_v5 (
 id boolean primary key default true check(id),
 digest bytea not null
);
alter table mtrip_private.events_v5 enable row level security;
alter table mtrip_private.events_v5 add column if not exists is_test boolean not null default false;
alter table mtrip_private.dashboard_access_v5 enable row level security;
revoke all on all tables in schema mtrip_private from public,anon,authenticated;

create or replace function mtrip_private.record_v5(p_event jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 a text:=p_event->>'action';
 b uuid:=(p_event->>'browser')::uuid;
 e uuid:=(p_event->>'id')::uuid;
 t timestamptz:=coalesce((p_event->>'at')::timestamptz,now());
 r text[];
 x text[];
 d text[];
 v integer;
 n integer;
 l integer;
begin
 if a is null or a not in ('visit','search','save_wish','reveal','interest','decline') or b is null or e is null then raise exception 'invalid event'; end if;
 if exists(select 1 from mtrip_private.events_v5 where id=e) then return jsonb_build_object('ok',true); end if;
 if t < now()-interval '30 days' then return jsonb_build_object('ok',true,'ignored','expired'); end if;
 t:=least(t,now());
 if a in ('search','save_wish') then
  r:=case when jsonb_typeof(p_event->'regions')='array' then array(select distinct value from jsonb_array_elements_text(p_event->'regions') order by value) when p_event->>'region'='sea' then array['vn','th','sg','my','ph','id'] when p_event->>'region'='hk' then array['hk','mo'] when p_event->>'region' is not null then array[p_event->>'region'] else null end;
  x:=case when jsonb_typeof(p_event->'exclusions')='array' then array(select distinct value from jsonb_array_elements_text(p_event->'exclusions') order by value) else array['none'] end;
  d:=case when jsonb_typeof(p_event->'durations')='array' then array(select distinct value from jsonb_array_elements_text(p_event->'durations') order by value) when p_event->>'duration'='all' then array['3','4','5'] when p_event->>'duration' is not null then array[p_event->>'duration'] else null end;
  v:=(p_event->>'budget')::integer;
  n:=(p_event->>'people')::integer;
  l:=(p_event->>'lead')::integer;
  if r is null or cardinality(r)=0 or not r <@ array['all','jp','kr','vn','th','hk','mo','sg','my','ph','id','city:1','city:2','city:3','city:4','city:5','city:6','city:7','city:8','city:9','city:10','city:11','city:12','city:13','city:14','city:15','city:16','city:17','city:18','city:19','city:20'] or ('all'=any(r) and cardinality(r)>1) or
     cardinality(x)=0 or not x <@ array['none','jp','kr','vn','th','hk','mo','sg','my','ph','id','city:1','city:2','city:3','city:4','city:5','city:6','city:7','city:8','city:9','city:10','city:11','city:12','city:13','city:14','city:15','city:16','city:17','city:18','city:19','city:20'] or ('none'=any(x) and cardinality(x)>1) or
     (d is not null and (cardinality(d)=0 or not d <@ array['all','3','4','5','6','7'] or ('all'=any(d) and cardinality(d)>1))) or
     v is null or n is null then raise exception 'invalid request conditions'; end if;
  if not exists(select 1 from unnest(case when 'all'=any(r) then array['jp','kr','vn','th','hk','mo','sg','my','ph','id'] else r end) c where not c=any(x)) then raise exception 'all destinations excluded'; end if;
 else n:=(p_event->>'people')::integer; end if;
 -- Limited per browser; public classroom MVP is not fraud-proof.
 if (select count(*) from mtrip_private.events_v5 where browser=b and received_at>now()-interval '1 minute')>=60 then raise exception 'rate limit'; end if;
 insert into mtrip_private.events_v5(id,browser,action,at,regions,exclusions,durations,budget,people,lead,is_test)
 values(e,b,a,t,r,x,d,v,n,l,coalesce(p_event->'is_test' = 'true'::jsonb,false)) on conflict(id) do nothing;
 return jsonb_build_object('ok',true);
end $$;
revoke all on function mtrip_private.record_v5(jsonb) from public,anon,authenticated;
grant execute on function mtrip_private.record_v5(jsonb) to anon,authenticated;
create or replace function public.mtrip_record(p_event jsonb) returns jsonb
language sql security invoker set search_path='' as $$ select mtrip_private.record_v5(p_event) $$;
revoke all on function public.mtrip_record(jsonb) from public,anon,authenticated;
grant execute on function public.mtrip_record(jsonb) to anon,authenticated;

create or replace function mtrip_private.aggregate_events_v5(p_is_test boolean) returns jsonb
language sql stable set search_path='' as $$
 with recent as (select * from mtrip_private.events_v5 where at>=now()-interval '30 days' and is_test=p_is_test),
 latest as (select distinct on (browser) * from recent where action='save_wish' order by browser,at desc,received_at desc,id desc),
 labels(code,label) as (values ('all','不限（亞洲）'),('none','不排除'),('jp','日本'),('kr','韓國'),('vn','越南'),('th','泰國'),('hk','香港'),('mo','澳門'),('sg','新加坡'),('my','馬來西亞'),('ph','菲律賓'),('id','印尼'),('city:1','城市・濟州島'),('city:2','城市・福岡'),('city:3','城市・峴港'),('city:4','城市・釜山'),('city:5','城市・沖繩'),('city:6','城市・北海道'),('city:7','城市・曼谷'),('city:8','城市・香港'),('city:9','城市・吉隆坡'),('city:10','城市・峇里島'),('city:11','城市・東京'),('city:12','城市・大阪・京都'),('city:13','城市・首爾'),('city:14','城市・河內'),('city:15','城市・清邁'),('city:16','城市・新加坡'),('city:17','城市・沙巴・亞庇'),('city:18','城市・宿霧'),('city:19','城市・澳門'),('city:20','城市・胡志明市')),
 regions as (select lab.label,count(*) n from latest cross join lateral unnest(regions) c(code) join labels lab on lab.code=c.code where not c.code=any(latest.exclusions) group by 1),
 excluded as (select lab.label,count(*) n from latest cross join lateral unnest(exclusions) c(code) join labels lab on lab.code=c.code group by 1),
 budgets as (select case when budget<=10000 then '10,000 以下' when budget<=15000 then '10,001–15,000' when budget<=20000 then '15,001–20,000' when budget<=25000 then '20,001–25,000' else '25,001 以上' end label,count(*) n from latest group by 1),
 parties as (select people::text||' 人' label,count(*) n from latest group by 1),
 leads as (select case when lead is null then '未記錄' when lead<=7 then '7 天內' when lead<=14 then '8–14 天' else '15–30 天' end label,count(*) n from latest group by 1),
 duration_groups as (select case c.code when 'all' then '不限（3–7 天）' when 'unknown' then '未記錄' else c.code||' 天' end label,count(*) n from latest cross join lateral unnest(coalesce(durations,array['unknown'])) c(code) group by 1),
 counts as (select action,count(*) n from recent group by 1)
 select jsonb_build_object('browsers',(select count(distinct browser) from recent),'requests',(select count(*) from latest),'travelers',(select coalesce(sum(people),0) from latest),'counts',coalesce((select jsonb_object_agg(action,n) from counts),'{}'::jsonb),'groups',jsonb_build_object(
 'region',coalesce((select jsonb_object_agg(label,n) from regions),'{}'::jsonb),
 'excluded',coalesce((select jsonb_object_agg(label,n) from excluded),'{}'::jsonb),
 'budget',coalesce((select jsonb_object_agg(label,n) from budgets),'{}'::jsonb),
 'party',coalesce((select jsonb_object_agg(label,n) from parties),'{}'::jsonb),
 'lead',coalesce((select jsonb_object_agg(label,n) from leads),'{}'::jsonb),
 'duration',coalesce((select jsonb_object_agg(label,n) from duration_groups),'{}'::jsonb)));
$$;
revoke all on function mtrip_private.aggregate_events_v5(boolean) from public,anon,authenticated;

create or replace function mtrip_private.stats_v5(p_code text) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 if p_code is null or length(p_code)>128 or not exists(select 1 from mtrip_private.dashboard_access_v5 where id and digest=sha256(convert_to(p_code,'UTF8'))) then
  raise exception 'invalid dashboard access code' using errcode='42501';
 end if;
 return mtrip_private.aggregate_events_v5(false);
end $$;
revoke all on function mtrip_private.stats_v5(text) from public,anon,authenticated;
grant execute on function mtrip_private.stats_v5(text) to anon,authenticated;
create or replace function public.mtrip_stats_v5(p_code text) returns jsonb
language sql security invoker set search_path='' as $$ select mtrip_private.stats_v5(p_code) $$;
revoke all on function public.mtrip_stats_v5(text) from public,anon,authenticated;
grant execute on function public.mtrip_stats_v5(text) to anon,authenticated;
-- Access code is provisioned privately in the database. Never commit its plaintext.
