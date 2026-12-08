begin;
create extension if not exists pgtap with schema extensions;
select extensions.plan(10);
insert into auth.users(id,email) values
 ('b1000000-0000-0000-0000-000000000001','export-owner@example.test'),
 ('b1000000-0000-0000-0000-000000000002','export-editor@example.test'),
 ('b1000000-0000-0000-0000-000000000003','export-viewer@example.test'),
 ('b1000000-0000-0000-0000-000000000004','export-stranger@example.test');
insert into public.trips(id,title,start_date,end_date,owner_id) values
 ('b2000000-0000-0000-0000-000000000001','釜山旅遊','2027-03-14','2027-03-15','b1000000-0000-0000-0000-000000000001');
insert into public.days(id,trip_id,date,label,sort_order) values
 ('b3000000-0000-0000-0000-000000000002','b2000000-0000-0000-0000-000000000001','2027-03-15','第二天',1),
 ('b3000000-0000-0000-0000-000000000001','b2000000-0000-0000-0000-000000000001','2027-03-14','第一天',0);
insert into public.stops(id,day_id,title,time,note,badge,map_url,sort_order) values
 ('b4000000-0000-0000-0000-000000000002','b3000000-0000-0000-0000-000000000001','咖啡店',null,null,null,null,1),
 ('b4000000-0000-0000-0000-000000000001','b3000000-0000-0000-0000-000000000001','海邊','09:30',E'搭車\n步行','散步','https://example.test/map',0);
insert into public.shared_access(trip_id,user_id,permission) values
 ('b2000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000002','editor'),
 ('b2000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000003','viewer');

set local role authenticated;
select set_config('request.jwt.claim.sub','b1000000-0000-0000-0000-000000000001',true);
select extensions.is(
 public.export_itinerary_v1('b2000000-0000-0000-0000-000000000001') - 'revision',
 '{
    "format":"trip-app.itinerary","version":1,"trip_id":"b2000000-0000-0000-0000-000000000001","trip_title":"釜山旅遊",
    "days":[
      {"day_id":"b3000000-0000-0000-0000-000000000001","date":"2027-03-14","stops":[
        {"stop_id":"b4000000-0000-0000-0000-000000000001","title":"海邊","time":"09:30","note":"搭車\n步行","badge":"散步","map_url":"https://example.test/map"},
        {"stop_id":"b4000000-0000-0000-0000-000000000002","title":"咖啡店","time":null,"note":null,"badge":null,"map_url":null}]},
      {"day_id":"b3000000-0000-0000-0000-000000000002","date":"2027-03-15","stops":[]}]}'::jsonb,
 'owner export contains only the agreed fields in order, including null times and empty days'
);
select set_config('test.export_revision',public.export_itinerary_v1('b2000000-0000-0000-0000-000000000001')->>'revision',true);
select extensions.matches(current_setting('test.export_revision'),'^sha256:[0-9a-f]{64}$','revision has versioned digest syntax');
select extensions.is(public.export_itinerary_v1('b2000000-0000-0000-0000-000000000001')->>'revision',current_setting('test.export_revision'),'unchanged export has the same revision');
update public.stops set note = '修改備註' where id = 'b4000000-0000-0000-0000-000000000001';
select extensions.isnt(public.export_itinerary_v1('b2000000-0000-0000-0000-000000000001')->>'revision',current_setting('test.export_revision'),'an edit changes the revision');
select set_config('test.edited_export',public.export_itinerary_v1('b2000000-0000-0000-0000-000000000001')::text,true);
select set_config('request.jwt.claim.sub','b1000000-0000-0000-0000-000000000002',true);
select extensions.is(public.export_itinerary_v1('b2000000-0000-0000-0000-000000000001'),current_setting('test.edited_export')::jsonb,'editor receives the same snapshot');
select set_config('request.jwt.claim.sub','b1000000-0000-0000-0000-000000000003',true);
select extensions.is(public.export_itinerary_v1('b2000000-0000-0000-0000-000000000001'),null::jsonb,'viewer denied');
select set_config('request.jwt.claim.sub','b1000000-0000-0000-0000-000000000004',true);
select extensions.is(public.export_itinerary_v1('b2000000-0000-0000-0000-000000000001'),null::jsonb,'nonmember denied');
select set_config('request.jwt.claim.sub','b1000000-0000-0000-0000-000000000001',true);
select extensions.is(public.export_itinerary_v1('b2000000-0000-0000-0000-000000000099'),null::jsonb,'unknown trip denied');
select public.set_owned_trip_archived('b2000000-0000-0000-0000-000000000001',true);
select extensions.is(public.export_itinerary_v1('b2000000-0000-0000-0000-000000000001'),null::jsonb,'archived trip denied even for owner');
select extensions.ok(not has_function_privilege('anon','public.export_itinerary_v1(uuid)','EXECUTE'),'anonymous execute not granted');
select * from extensions.finish();
rollback;
