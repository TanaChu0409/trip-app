begin;
create extension if not exists pgtap with schema extensions;
select extensions.plan(1);
insert into auth.users(id,email) values
 ('c1000000-0000-0000-0000-000000000001','import-owner@example.test'),
 ('c1000000-0000-0000-0000-000000000002','import-editor@example.test'),
 ('c1000000-0000-0000-0000-000000000003','import-viewer@example.test');
insert into public.trips(id,title,start_date,end_date,owner_id) values
 ('c2000000-0000-0000-0000-000000000001','釜山旅遊','2027-03-14','2027-03-15','c1000000-0000-0000-0000-000000000001');
insert into public.days(id,trip_id,date,label,sort_order) values
 ('c3000000-0000-0000-0000-000000000001','c2000000-0000-0000-0000-000000000001','2027-03-14','第一天',0),
 ('c3000000-0000-0000-0000-000000000002','c2000000-0000-0000-0000-000000000001','2027-03-15','第二天',1);
-- The existing custom-colour trigger checks auth.uid() even during fixture setup.
select set_config('request.jwt.claim.sub','c1000000-0000-0000-0000-000000000001',true);
insert into public.stops(id,day_id,title,time,note,badge,map_url,sort_order,color,is_highlight) values
 ('c4000000-0000-0000-0000-000000000001','c3000000-0000-0000-0000-000000000001','原景點','09:30',E'搭車\n步行','散步','https://example.test/map',0,'#AABBCC',true),
 ('c4000000-0000-0000-0000-000000000002','c3000000-0000-0000-0000-000000000002','省略但保留',null,null,null,null,10,null,false);
insert into public.parking_spots(stop_id,name,map_url) values
 ('c4000000-0000-0000-0000-000000000001','停車場','https://example.test/parking');
insert into public.stop_photos(stop_id,storage_path) values
 ('c4000000-0000-0000-0000-000000000001','fixture/stop/photo.jpg');
insert into public.shared_access(trip_id,user_id,permission) values
 ('c2000000-0000-0000-0000-000000000001','c1000000-0000-0000-0000-000000000002','editor'),
 ('c2000000-0000-0000-0000-000000000001','c1000000-0000-0000-0000-000000000003','viewer');

-- Model a database failure after the existing row has been changed.
create function pg_temp.reject_test_stop() returns trigger language plpgsql as $$
begin
  if new.title = '測試拒絕' then raise exception 'fixture rejected'; end if;
  return new;
end $$;
create trigger test_import_abort before insert on public.stops
for each row execute function pg_temp.reject_test_stop();

set local role authenticated;
do $$
declare
  trip uuid := 'c2000000-0000-0000-0000-000000000001';
  snapshot jsonb := public.export_itinerary_v1(trip);
  moved jsonb := snapshot#>'{days,0,stops,0}' || '{"title":"已搬移","time":"11:45"}'::jsonb;
  new_stop jsonb := '{"title":"新增站","time":null,"note":null,"badge":null,"map_url":null}';
  doc jsonb;
  err text;
  preview jsonb;
  applied jsonb;
  bad jsonb;
begin
  doc := jsonb_set(jsonb_set(snapshot,'{days,0,stops}','[]'),'{days,1,stops}',jsonb_build_array(moved,new_stop));
  preview := public.import_itinerary_v1(trip,doc);
  assert jsonb_array_length(preview->'changes') = 3, 'preview includes moved, new and shifted omitted record';
  assert public.export_itinerary_v1(trip) = snapshot, 'preview writes nothing; no confirmation means no change';
  for err,bad in select * from (values
    ('trip_id', jsonb_set(doc,'{trip_id}','"c2000000-0000-0000-0000-000000000099"')),
    ('date', jsonb_set(doc,'{days,0,date}','"2027-02-31"')),
    ('time', jsonb_set(doc,'{days,1,stops,0,time}','"99:77"')),
    ('stop_id', jsonb_set(doc,'{days,1,stops,0,stop_id}','"c4000000-0000-0000-0000-000000000099"')),
    ('stop_id', jsonb_set(doc,'{days,1,stops}', jsonb_build_array(moved,moved))),
    ('title', jsonb_set(doc,'{days,1,stops,0,title}','10'))
  ) as cases(field,doc) loop
    begin
      perform public.import_itinerary_v1(trip,bad,true);
      raise exception 'accepted invalid %',err;
    exception when sqlstate '22023' then
      assert position(err in sqlerrm) > 0, 'validation names the invalid field';
    end;
  end loop;
  assert public.export_itinerary_v1(trip) = snapshot, 'invalid documents write nothing';

  perform set_config('request.jwt.claim.sub','c1000000-0000-0000-0000-000000000003',true);
  begin
    perform public.import_itinerary_v1(trip,doc,true);
    raise exception 'viewer wrote import';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub','c1000000-0000-0000-0000-000000000002',true);
  begin
    perform public.import_itinerary_v1(trip,jsonb_set(doc,'{days,1,stops,1,title}','"測試拒絕"'),true);
    raise exception 'trigger did not abort';
  exception when raise_exception then
    assert sqlerrm = 'fixture rejected';
  end;
  assert public.export_itinerary_v1(trip) = snapshot, 'rollback did not move or rename anything';

  applied := public.import_itinerary_v1(trip,doc,true);
  assert applied = preview, 'apply matches preview';
  assert (select count(*) = 3 from public.stops), 'originals retained and new stop inserted';
  assert (select day_id = 'c3000000-0000-0000-0000-000000000002'
    and time = '11:45' and color = '#AABBCC' and is_highlight from public.stops
    where id = 'c4000000-0000-0000-0000-000000000001'), 'move retains ID and style';
  assert (select sort_order = 2 from public.stops
    where id = 'c4000000-0000-0000-0000-000000000002'), 'omitted stop appended';
  assert exists(select 1 from public.parking_spots where stop_id = 'c4000000-0000-0000-0000-000000000001'),
    'parking still attached';
  assert exists(select 1 from public.stop_photos where
    stop_id = 'c4000000-0000-0000-0000-000000000001' and storage_path = 'fixture/stop/photo.jpg'),
    'photo association and path remain untouched';
  assert exists(select 1 from public.shared_access where trip_id=trip and
    user_id='c1000000-0000-0000-0000-000000000002' and permission='editor'),
    'collaborator permission remains unchanged';
  assert not has_function_privilege('anon','public.import_itinerary_v1(uuid,jsonb,boolean)','EXECUTE'),
    'anonymous cannot execute';

  begin
    perform public.import_itinerary_v1(trip,doc,true);
    raise exception 'accepted stale revision';
  exception when sqlstate 'PT409' then null; end;
end $$;
select extensions.pass('itinerary import preview, validation, authorization, transaction and stale revision');
select * from extensions.finish();
rollback;
