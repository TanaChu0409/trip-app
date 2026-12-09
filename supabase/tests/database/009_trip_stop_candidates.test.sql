begin;
create extension if not exists pgtap with schema extensions;
select extensions.plan(1);
insert into auth.users (id,email) values
 ('85000000-0000-4000-8000-000000000001','wishlist-owner@example.test'),
 ('85000000-0000-4000-8000-000000000002','wishlist-editor@example.test'),
 ('85000000-0000-4000-8000-000000000003','wishlist-viewer@example.test'),
 ('85000000-0000-4000-8000-000000000004','wishlist-stranger@example.test');
insert into public.trips (id,title,start_date,end_date,owner_id) values
 ('85000000-0000-4000-8000-000000000010','Trip','2027-03-14','2027-03-15','85000000-0000-4000-8000-000000000001'),
 ('85000000-0000-4000-8000-000000000011','Other trip','2027-03-14','2027-03-15','85000000-0000-4000-8000-000000000001');
insert into public.days (id,trip_id,date,label,sort_order) values
 ('85000000-0000-4000-8000-000000000020','85000000-0000-4000-8000-000000000010','2027-03-14','第一天',0),
 ('85000000-0000-4000-8000-000000000021','85000000-0000-4000-8000-000000000011','2027-03-14','第一天',0);
insert into public.shared_access(trip_id,user_id,permission) values
 ('85000000-0000-4000-8000-000000000010','85000000-0000-4000-8000-000000000002','editor'),
 ('85000000-0000-4000-8000-000000000010','85000000-0000-4000-8000-000000000003','viewer');

create function pg_temp.fail_wishlist_insert() returns trigger language plpgsql
set search_path = '' as $$
begin
  if new.title = 'Rollback candidate' then
    raise exception 'simulated stop insert failure' using errcode = '23514';
  end if;
  return new;
end;
$$;
create trigger test_reject_wishlist_stop before insert on public.stops
for each row execute function pg_temp.fail_wishlist_insert();

set local role authenticated;
select set_config('request.jwt.claim.sub','85000000-0000-4000-8000-000000000001',true);
do $$
declare
  t constant uuid := '85000000-0000-4000-8000-000000000010';
  d constant uuid := '85000000-0000-4000-8000-000000000020';
  other_d constant uuid := '85000000-0000-4000-8000-000000000021';
  c uuid;
  s uuid;
begin
  insert into public.trip_stop_candidates(trip_id,title,map_url)
    values(t,'Candidate','https://example.test/maps') returning id into c;
  assert not exists(select 1 from public.stops where day_id=d), 'no trip stop before conversion';
  begin
    perform public.schedule_trip_stop_candidate(t,c,other_d);
    raise exception 'cross-trip conversion allowed';
  exception when invalid_parameter_value then null; end;
  assert exists(select 1 from public.trip_stop_candidates where id=c), 'invalid destination preserves candidate';
  insert into public.trip_stop_candidates(trip_id,title)
    values(t,'Rollback candidate') returning id into s;
  begin
    perform public.schedule_trip_stop_candidate(t,s,d);
    raise exception 'simulated insert did not fail';
  exception when check_violation then null; end;
  assert exists(select 1 from public.trip_stop_candidates where id=s), 'insert failure restores the claimed candidate';
  delete from public.trip_stop_candidates where id=s;

  perform set_config('request.jwt.claim.sub','85000000-0000-4000-8000-000000000003',true);
  assert exists(select 1 from public.trip_stop_candidates where id=c), 'viewer can read';
  begin
    insert into public.trip_stop_candidates(trip_id,title) values(t,'No');
    raise exception 'viewer added candidate';
  exception when insufficient_privilege then null; end;
  begin
    perform public.schedule_trip_stop_candidate(t,c,d);
    raise exception 'viewer scheduled candidate';
  exception when invalid_parameter_value then null; end;
  assert exists(select 1 from public.trip_stop_candidates where id=c), 'view-only attempt did not consume candidate';

  perform set_config('request.jwt.claim.sub','85000000-0000-4000-8000-000000000004',true);
  assert not exists(select 1 from public.trip_stop_candidates where id=c), 'outsider cannot read';
  assert not has_table_privilege('anon','public.trip_stop_candidates','SELECT'), 'anon cannot access table';
  assert not has_function_privilege('anon','public.schedule_trip_stop_candidate(uuid,uuid,uuid)','EXECUTE'), 'anon cannot call RPC';

  perform set_config('request.jwt.claim.sub','85000000-0000-4000-8000-000000000002',true);
  insert into public.trip_stop_candidates(trip_id,title) values(t,'Editor candidate');
  s := public.schedule_trip_stop_candidate(t,c,d);
  assert exists(select 1 from public.stops where id=s and day_id=d and title='Candidate' and map_url='https://example.test/maps' and time is null), 'editor scheduled one untimed stop';
  assert not exists(select 1 from public.trip_stop_candidates where id=c), 'successful conversion removed candidate';
  begin
    perform public.schedule_trip_stop_candidate(t,c,d);
    raise exception 'retry created duplicate';
  exception when invalid_parameter_value then null; end;
  assert (select count(*) from public.stops where day_id=d)=1, 'retry did not duplicate';
  begin
    insert into public.trip_stop_candidates(trip_id,title,map_url) values(t,'Unsafe','javascript:no');
    raise exception 'unsupported URL accepted';
  exception when check_violation then null; end;

  perform set_config('request.jwt.claim.sub','85000000-0000-4000-8000-000000000001',true);
  perform public.set_owned_trip_archived(t,true);
  select id into c from public.trip_stop_candidates where trip_id=t and title='Editor candidate';
  assert c is not null, 'archived trip is readable';
  begin
    perform public.schedule_trip_stop_candidate(t,c,d);
    raise exception 'archived trip mutated';
  exception when invalid_parameter_value then null; end;
end $$;
select extensions.pass('Trip candidates respect access and are atomically moved exactly once');
select * from extensions.finish();
rollback;
