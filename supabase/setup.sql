-- Supabase SQL Editor에서 실행합니다. 마지막 결과의 edit_code는 비공개로 보관하세요.
begin;
create schema if not exists jeonju_private;
revoke all on schema jeonju_private from public, anon, authenticated;
create table if not exists jeonju_private.planner (
  singleton boolean primary key default true check (singleton),
  edit_code text not null default replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-',''),
  revision bigint not null default 0,
  plan jsonb,
  updated_at timestamptz not null default now()
);
alter table jeonju_private.planner enable row level security;
revoke all on jeonju_private.planner from public, anon, authenticated;
insert into jeonju_private.planner(singleton) values (true) on conflict do nothing;

-- 편집 코드가 일치할 때만 읽기와 저장을 허용합니다.
create or replace function public.jeonju_sync(p_code text, p_revision bigint, p_plan jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  current_plan jeonju_private.planner%rowtype;
  item jsonb;
  images jsonb;
  attached jsonb := '{}'::jsonb;
  photo_key text;
  photo text;
begin
  select * into current_plan from jeonju_private.planner where singleton and edit_code=p_code for update;
  if not found then raise exception 'invalid_edit_code' using errcode='42501'; end if;
  if p_plan is null and p_revision=current_plan.revision then
    return jsonb_build_object('revision',current_plan.revision,'plan',null);
  end if;
  if p_plan is not null then
    if current_plan.revision is distinct from p_revision then
      return jsonb_build_object('conflict',true,'revision',current_plan.revision);
    end if;
    if jsonb_typeof(p_plan) is distinct from 'object'
      or jsonb_typeof(p_plan->'date') is distinct from 'string'
      or (p_plan->>'date') !~ '^([0-9]{4}-[0-9]{2}-[0-9]{2})?$'
      or jsonb_typeof(p_plan->'places') is distinct from 'array'
      or jsonb_array_length(p_plan->'places')>500
      or octet_length(p_plan::text)>4000000 then raise exception 'invalid_plan'; end if;
    images := coalesce(p_plan->'images',current_plan.plan->'images','{}'::jsonb);
    if jsonb_typeof(images)<>'object' then raise exception 'invalid_photos'; end if;
    for item in select value from jsonb_array_elements(p_plan->'places') loop
      if jsonb_typeof(item)<>'array' or jsonb_array_length(item)<>8
        or jsonb_typeof(item->0)<>'number' or (item->>0) not in ('-1','0','1','2')
        or jsonb_typeof(item->1)<>'string' or jsonb_typeof(item->2)<>'number'
        or jsonb_typeof(item->3)<>'number' or jsonb_typeof(item->4)<>'string'
        or (item->>4) !~ '^(([01][0-9]|2[0-3]):[0-5][0-9])?$'
        or jsonb_typeof(item->5)<>'string' or jsonb_typeof(item->6)<>'number'
        or jsonb_typeof(item->7)<>'string' then raise exception 'invalid_place'; end if;
      photo_key := item->>6;
      if (item->>6)::numeric < -1 and not (attached ? photo_key) then
        photo := images->>photo_key;
        if photo is null or length(photo)>65000 or photo !~ '^data:image/(jpeg|webp);base64,[A-Za-z0-9+/]+=*$'
          then raise exception 'invalid_photo'; end if;
        attached := attached || jsonb_build_object(photo_key,photo);
      end if;
    end loop;
    if octet_length(attached::text)>3000000 then raise exception 'photos_too_large'; end if;
    update jeonju_private.planner set plan=jsonb_build_object('date',p_plan->'date','places',p_plan->'places','images',attached),
      revision=revision+1, updated_at=now() where singleton returning * into current_plan;
  end if;
  return jsonb_build_object('revision',current_plan.revision,'plan',current_plan.plan,'updated_at',current_plan.updated_at);
end;
$$;
revoke all on function public.jeonju_sync(text,bigint,jsonb) from public, anon, authenticated;
grant execute on function public.jeonju_sync(text,bigint,jsonb) to anon, authenticated;
commit;
select edit_code from jeonju_private.planner;
