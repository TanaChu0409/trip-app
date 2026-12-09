begin;
create extension if not exists pgtap with schema extensions;
select extensions.plan(1);

insert into auth.users (id, email) values
 ('73000000-0000-4000-8000-000000000001','reservation-owner@example.test'),
 ('73000000-0000-4000-8000-000000000002','reservation-editor@example.test'),
 ('73000000-0000-4000-8000-000000000003','reservation-viewer@example.test'),
 ('73000000-0000-4000-8000-000000000004','reservation-stranger@example.test');
insert into public.trips(id,title,start_date,end_date,owner_id) values
 ('73000000-0000-4000-8000-000000000010','Reservations','2027-03-14','2027-03-15','73000000-0000-4000-8000-000000000001');
insert into public.days(id,trip_id,date,label,sort_order) values
 ('73000000-0000-4000-8000-000000000021','73000000-0000-4000-8000-000000000010','2027-03-14','第一天',0),
 ('73000000-0000-4000-8000-000000000022','73000000-0000-4000-8000-000000000010','2027-03-15','第二天',1);
insert into public.shared_access(trip_id,user_id,permission) values
 ('73000000-0000-4000-8000-000000000010','73000000-0000-4000-8000-000000000002','editor'),
 ('73000000-0000-4000-8000-000000000010','73000000-0000-4000-8000-000000000003','viewer');

set local role authenticated;
select set_config('request.jwt.claim.sub','73000000-0000-4000-8000-000000000001',true);
do $$
declare
  first_day constant uuid := '73000000-0000-4000-8000-000000000021';
  second_day constant uuid := '73000000-0000-4000-8000-000000000022';
  booking constant jsonb := '{"local_time":"12:34","meeting":"車站北門","url":"https://example.test/booking?ref=1"}';
  changed constant jsonb := '{"local_time":"15:00"}';
  saved public.stops;
  invalid jsonb;
begin
  select * into saved from public.create_stop_with_color_names(first_day, '{"title":"Flexible"}');
  assert saved.reservation is null, 'older payload inserts a flexible stop';
  select * into saved from public.create_stop_with_color_names(
    first_day, jsonb_build_object('title','Train','time','12:15','reservation',booking));
  assert saved.reservation is not distinct from booking and saved.time = '12:15', 'reservation and arrival are separate';

  select * into saved from public.update_stop_with_color_names(saved.id, '{"title":"Train legacy edit"}');
  assert saved.reservation is not distinct from booking, 'older update preserves booking';

  foreach invalid in array array['{}'::jsonb, '{"local_time":"24:00"}',
       '{"local_time":"12:34","url":"javascript:bad"}', '{"local_time":"12:34","url":"https://user@example.test"}']
  loop
    begin
      perform public.update_stop_with_color_names(saved.id,jsonb_build_object('title','Bad','reservation',invalid));
      raise exception 'accepted invalid booking';
    exception when check_violation then null;
    end;
  end loop;
  assert (select title = 'Train legacy edit' and reservation = booking from public.stops where id = saved.id),
    'invalid reservation update is atomic';

  perform set_config('request.jwt.claim.sub','73000000-0000-4000-8000-000000000002',true);
  select * into saved from public.move_stop_to_day(saved.id,first_day,second_day,
    jsonb_build_object('title','Moved train','reservation',changed));
  assert saved.day_id = second_day and saved.reservation is not distinct from changed, 'editor can change booking during move';

  perform set_config('request.jwt.claim.sub','73000000-0000-4000-8000-000000000003',true);
  assert exists(select 1 from public.stops where id = saved.id and reservation = changed), 'viewer can read booking';
  begin
    perform public.update_stop_with_color_names(saved.id,'{"title":"Denied","reservation":null}');
    raise exception 'viewer updated reservation';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub','73000000-0000-4000-8000-000000000004',true);
  assert not exists(select 1 from public.stops where id = saved.id), 'stranger cannot read booking';
  assert not has_table_privilege('anon','public.stops','SELECT'), 'anon cannot query stops';

  perform set_config('request.jwt.claim.sub','73000000-0000-4000-8000-000000000001',true);
  select * into saved from public.update_stop_with_color_names(saved.id,'{"title":"Cleared","reservation":null}');
  assert saved.reservation is null, 'explicit null clears booking';
end $$;
select extensions.pass('Stop reservation write paths, validation and existing trip permissions');
select * from extensions.finish();
rollback;
