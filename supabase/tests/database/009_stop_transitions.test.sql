begin;
create extension if not exists pgtap with schema extensions;
select extensions.plan(1);

insert into auth.users (id, email) values
 ('84000000-0000-4000-8000-000000000001','transition-owner@example.test'),
 ('84000000-0000-4000-8000-000000000002','transition-editor@example.test'),
 ('84000000-0000-4000-8000-000000000003','transition-viewer@example.test'),
 ('84000000-0000-4000-8000-000000000004','transition-stranger@example.test');
insert into public.trips(id,title,start_date,end_date,owner_id) values
 ('84000000-0000-4000-8000-000000000010','Transitions','2027-03-14','2027-03-15','84000000-0000-4000-8000-000000000001');
insert into public.days(id,trip_id,date,label,sort_order) values
 ('84000000-0000-4000-8000-000000000021','84000000-0000-4000-8000-000000000010','2027-03-14','第一天',0),
 ('84000000-0000-4000-8000-000000000022','84000000-0000-4000-8000-000000000010','2027-03-15','第二天',1);
insert into public.shared_access(trip_id,user_id,permission) values
 ('84000000-0000-4000-8000-000000000010','84000000-0000-4000-8000-000000000002','editor'),
 ('84000000-0000-4000-8000-000000000010','84000000-0000-4000-8000-000000000003','viewer');

set local role authenticated;
select set_config('request.jwt.claim.sub','84000000-0000-4000-8000-000000000001',true);
do $$
declare
  first_day constant uuid := '84000000-0000-4000-8000-000000000021';
  second_day constant uuid := '84000000-0000-4000-8000-000000000022';
  outgoing constant jsonb := '{"end_time":"12:10","travel_minutes":30}';
  changed constant jsonb := '{"travel_minutes":0}';
  booking constant jsonb := '{"local_time":"12:34"}';
  saved public.stops;
  invalid jsonb;
begin
  select * into saved from public.create_stop_with_color_names(first_day, '{"title":"Legacy"}');
  assert saved.transition is null, 'old client can create a stop with no timing';
  select * into saved from public.create_stop_with_color_names(
    first_day, jsonb_build_object('title','Museum','time','11:00',
      'reservation',booking,'transition',outgoing));
  assert saved.transition is not distinct from outgoing, 'create keeps timing';
  assert saved.reservation is not distinct from booking and saved.time = '11:00',
    'transition does not replace arrival or reservation';

  select * into saved from public.update_stop_with_color_names(saved.id, '{"title":"Legacy edit"}');
  assert saved.transition is not distinct from outgoing, 'legacy update preserves timing';

  foreach invalid in array array['{}'::jsonb, '{"end_time":"24:00"}',
    '{"travel_minutes":"30"}', '{"travel_minutes":1.5}', '{"travel_minutes":-1}',
    '{"travel_minutes":1440}', '{"travel_minutes":30,"unexpected":true}']
  loop
    begin
      perform public.update_stop_with_color_names(saved.id,jsonb_build_object('title','Bad','transition',invalid));
      raise exception 'invalid transition accepted';
    exception when check_violation then null;
    end;
  end loop;
  assert (select title = 'Legacy edit' and transition = outgoing from public.stops where id = saved.id),
    'a failed check does not save any stop edits';

  perform set_config('request.jwt.claim.sub','84000000-0000-4000-8000-000000000002',true);
  select * into saved from public.move_stop_to_day(saved.id,first_day,second_day,
    jsonb_build_object('title','Moved','transition',changed));
  assert saved.day_id = second_day and saved.transition is not distinct from changed, 'editor can move stop and change travel plan';
  assert saved.reservation is not distinct from booking, 'legacy omission still preserves reservation';

  perform set_config('request.jwt.claim.sub','84000000-0000-4000-8000-000000000003',true);
  assert exists(select 1 from public.stops where id = saved.id and transition = changed), 'viewer can read plan';
  begin
    perform public.update_stop_with_color_names(saved.id,'{"title":"Denied","transition":null}');
    raise exception 'viewer updated travel plan';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub','84000000-0000-4000-8000-000000000004',true);
  assert not exists(select 1 from public.stops where id = saved.id), 'nonmember cannot read timing';

  perform set_config('request.jwt.claim.sub','84000000-0000-4000-8000-000000000001',true);
  select * into saved from public.update_stop_with_color_names(saved.id,'{"title":"Cleared","transition":null}');
  assert saved.transition is null, 'explicit null removes timing';
end $$;

select extensions.pass('stop timing writes, checks, backwards compatibility and access control');
select * from extensions.finish();
rollback;
