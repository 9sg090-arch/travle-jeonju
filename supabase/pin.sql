create table jeonju_private.pin_gate (
 singleton boolean primary key default true check(singleton),
 pin_hash text not null,
 failures integer not null default 0,
 last_failure timestamptz
);
alter table jeonju_private.pin_gate enable row level security;
revoke all on jeonju_private.pin_gate from public, anon, authenticated;
create function public.jeonju_unlock(p_pin text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 gate jeonju_private.pin_gate%rowtype;
 retry integer;
begin
 if p_pin is null or p_pin !~ '^[0-9]{4}$' then return '{"error":"invalid"}'::jsonb; end if;
 select * into gate from jeonju_private.pin_gate where singleton for update;
 if not found then return '{"error":"disabled"}'::jsonb; end if;
 retry:=ceil(extract(epoch from gate.last_failure+interval '15 minutes'-clock_timestamp()));
 if gate.failures>=5 and retry>0 then return jsonb_build_object('retry',retry); end if;
 if extensions.crypt(p_pin,gate.pin_hash) is distinct from gate.pin_hash then
  update jeonju_private.pin_gate set failures=case when retry>0 then failures+1 else 1 end,last_failure=clock_timestamp() where singleton returning failures into gate.failures;
  return case when gate.failures>=5 then '{"retry":900}'::jsonb else '{"error":"invalid"}'::jsonb end;
 end if;
 update jeonju_private.pin_gate set failures=0,last_failure=null where singleton;
 return (select jsonb_build_object('code',edit_code) from jeonju_private.planner where singleton);
end $$;
revoke all on function public.jeonju_unlock(text) from public, anon, authenticated;
grant execute on function public.jeonju_unlock(text) to anon,authenticated;
