-- The API wrapper is invoker-only. The implementation in an unexposed schema
-- needs row locks even on permission records that an editor cannot update.
create schema if not exists itinerary_private;
revoke all on schema itinerary_private from public, anon, authenticated, service_role;
grant usage on schema itinerary_private to authenticated;

create function itinerary_private.import_v1(
  p_trip_id uuid, p_document jsonb, p_apply boolean
) returns jsonb
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  actor uuid := auth.uid();
  snapshot jsonb;
  old_days jsonb;
  old_stops jsonb;
  seen_days text[] := '{}';
  seen_stops text[] := '{}';
  plan jsonb := '[]';
  changes jsonb := '[]';
  day_row record;
  stop_row record;
  old_day record;
  old_stop record;
  d jsonb;
  s jsonb;
  old jsonb;
  planned jsonb;
  day_key text;
  stop_key text;
  field text;
  field_path text;
  base_path text;
  order_no integer;
  item_count integer := 0;
  affected_days text[] := '{}';
begin
  if actor is null or p_trip_id is null or not public.can_edit_trip(p_trip_id) then
    raise exception '沒有編輯權限，或旅程已封存。' using errcode = '42501';
  end if;
  if p_apply is null or p_document is null or jsonb_typeof(p_document) <> 'object'
     or octet_length(p_document::text) > 2097152 then
    raise exception 'JSON 根節點必須是物件，且資料不可超過 2 MB。' using errcode = '22023';
  end if;
  if p_document->'format' is distinct from '"trip-app.itinerary"'::jsonb
     or p_document->'version' is distinct from '1'::jsonb then
    raise exception 'format 或 version 不符，請使用 Trip App v1 匯出的 JSON。' using errcode = '22023';
  end if;
  if p_document->>'trip_id' is distinct from p_trip_id::text then
    raise exception 'trip_id 不符：這不是目前旅程的 JSON。' using errcode = '22023';
  end if;
  if p_apply then
    -- Trip first, then the caller's membership, days and stops. Lock the days
    -- FOR UPDATE so new stops cannot acquire their FK lock mid-apply.
    perform 1 from public.trips t where t.id = p_trip_id for update;
    perform 1 from public.shared_access a where a.trip_id = p_trip_id and a.user_id = actor for share;
    if not public.can_edit_trip(p_trip_id) then
      raise exception '沒有編輯權限，或旅程已封存。' using errcode = '42501';
    end if;
    perform 1 from public.days d1 where d1.trip_id = p_trip_id order by d1.id for update;
    perform 1 from public.stops s1 join public.days d1 on d1.id = s1.day_id
      where d1.trip_id = p_trip_id order by s1.id for update of s1;
  end if;

  -- Export defines the digest. Re-read after locks rather than trusting the
  -- preview result or hashing the edited JSON supplied by the user.
  snapshot := public.export_itinerary_v1(p_trip_id);
  if snapshot is null then
    raise exception '沒有編輯權限，或旅程已封存。' using errcode = '42501';
  end if;
  if jsonb_typeof(p_document->'revision') is distinct from 'string'
     or p_document->>'revision' !~ '^sha256:[0-9a-f]{64}$' then
    raise exception 'revision 格式錯誤，請保留原始匯出的修訂版本。' using errcode = '22023';
  end if;
  if p_document->'revision' is distinct from snapshot->'revision' then
    raise exception '匯出後行程已更新，請重新匯出再匯入。' using errcode = 'PT409';
  end if;
  if p_document->'trip_title' is distinct from snapshot->'trip_title'
     or jsonb_typeof(p_document->'days') is distinct from 'array'
     or p_document - array['format','version','trip_id','trip_title','revision','days'] <> '{}'::jsonb then
    raise exception '請保留原始 trip_title、日期清單和 v1 欄位。' using errcode = '22023';
  end if;
  if jsonb_array_length(p_document->'days') <> jsonb_array_length(snapshot->'days') then
    raise exception 'days 必須保留原旅程的全部日期。' using errcode = '22023';
  end if;

  select coalesce(jsonb_object_agg(x->>'day_id', x->'date'), '{}')
    into old_days from jsonb_array_elements(snapshot->'days') x;
  select coalesce(jsonb_object_agg(v->>'stop_id', v || jsonb_build_object(
    'day_id', x->'day_id', 'date', x->'date', 'position', ord
  )), '{}')
    into old_stops from jsonb_array_elements(snapshot->'days') x,
      lateral jsonb_array_elements(x->'stops') with ordinality as stops(v, ord);

  for day_row in select value, ordinality from jsonb_array_elements(p_document->'days') with ordinality loop
    d := day_row.value;
    base_path := format('days[%s]', day_row.ordinality - 1);
    if jsonb_typeof(d) is distinct from 'object'
       or jsonb_typeof(d->'day_id') is distinct from 'string'
       or jsonb_typeof(d->'stops') is distinct from 'array'
       or d - array['day_id','date','stops'] <> '{}'::jsonb then
      raise exception '%：需包含 day_id、date 和 stops。', base_path using errcode = '22023';
    end if;
    day_key := d->>'day_id';
    if not (old_days ? day_key) or day_key = any(seen_days) then
      raise exception '%.day_id：未知或重複日期 ID。', base_path using errcode = '22023';
    end if;
    if d->'date' is distinct from old_days->day_key then
      raise exception '%.date：請保留原日期（YYYY-MM-DD），移動景點請換到另一個日期的 stops。', base_path using errcode = '22023';
    end if;
    seen_days := array_append(seen_days, day_key);
    item_count := item_count + jsonb_array_length(d->'stops');
    if item_count > 2000 then
      raise exception '單次最多匯入 2,000 筆景點。' using errcode = '22023';
    end if;

    for stop_row in select value, ordinality from jsonb_array_elements(d->'stops') with ordinality loop
      s := stop_row.value;
      field_path := format('%s.stops[%s]', base_path, stop_row.ordinality - 1);
      if jsonb_typeof(s) is distinct from 'object'
         or s - array['stop_id','title','time','note','badge','map_url'] <> '{}'::jsonb then
        raise exception '%：景點必須是物件，且不能包含未支援欄位。', field_path using errcode = '22023';
      end if;
      stop_key := s->>'stop_id';
      if s ? 'stop_id' then
        if jsonb_typeof(s->'stop_id') is distinct from 'string'
           or not (old_stops ? stop_key) or stop_key = any(seen_stops) then
          raise exception '%.stop_id：未知或重複景點 ID；新增景點請省略 stop_id。', field_path using errcode = '22023';
        end if;
        seen_stops := array_append(seen_stops, stop_key);
      end if;
      old := old_stops->stop_key;
      if jsonb_typeof(s->'title') is distinct from 'string'
         or (s->>'title' !~ '[^[:space:]]' and (s->'title' is distinct from old->'title')) then
        raise exception '%.title：請填寫景點名稱。', field_path using errcode = '22023';
      end if;
      foreach field in array array['time','note','badge','map_url'] loop
        if coalesce(jsonb_typeof(s->field), '') not in ('string','null') then
          raise exception '%.%：須是字串或 null。', field_path, field using errcode = '22023';
        end if;
      end loop;
      if s->>'time' is not null and s->>'time' !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
         and s->'time' is distinct from old->'time' then
        raise exception '%.time：須為 24 小時制 HH:mm 或 null。', field_path using errcode = '22023';
      end if;
      if s->>'map_url' is not null and s->'map_url' is distinct from old->'map_url'
         and s->>'map_url' !~* '^https?://[^[:space:]/?#]+([/?#][^[:space:]]*)?$' then
        raise exception '%.map_url：請填寫 http(s) 網址或 null。', field_path using errcode = '22023';
      end if;
      plan := plan || jsonb_build_array(s || jsonb_build_object(
        'day_id', day_key, 'date', d->'date', 'position', stop_row.ordinality
      ));
    end loop;
  end loop;

  -- Omitted originals stay on their old day, after explicitly listed stops,
  -- in their previous relative order. Neither preview nor apply deletes them.
  for old_day in select value from jsonb_array_elements(snapshot->'days') loop
    d := old_day.value;
    day_key := d->>'day_id';
    select count(*) into order_no from jsonb_array_elements(plan) v where v->>'day_id' = day_key;
    for old_stop in select value from jsonb_array_elements(d->'stops') loop
      s := old_stop.value;
      if not ((s->>'stop_id') = any(seen_stops)) then
        order_no := order_no + 1;
        plan := plan || jsonb_build_array(s || jsonb_build_object(
          'day_id', day_key, 'date', d->'date', 'position', order_no
        ));
      end if;
    end loop;
  end loop;

  for planned in select value from jsonb_array_elements(plan) loop
    stop_key := planned->>'stop_id';
    old := old_stops->stop_key;
    if planned is not distinct from old then continue; end if;
    changes := changes || jsonb_build_array(jsonb_build_object('before', old, 'after', planned));
    affected_days := array_append(affected_days, planned->>'day_id');
    if old is not null then affected_days := array_append(affected_days, old->>'day_id'); end if;
  end loop;

  if p_apply and cardinality(affected_days) > 0 then
    -- Normalize persisted order for touched days, including unchanged cards.
    -- Stored ranks can have ties or gaps even when the preview is contiguous.
    for planned in
      select value from jsonb_array_elements(plan)
      where value->>'day_id' = any(affected_days)
    loop
      stop_key := planned->>'stop_id';
      old := old_stops->stop_key;
      if stop_key is null then
        insert into public.stops(day_id, title, time, note, badge, map_url, sort_order)
        values ((planned->>'day_id')::uuid, planned->>'title', (planned->>'time')::time,
          planned->>'note', planned->>'badge', planned->>'map_url', (planned->>'position')::integer - 1);
      else
        update public.stops as target
        set day_id = (planned->>'day_id')::uuid,
            title = planned->>'title',
            time = case when planned->'time' is not distinct from old->'time'
              then target.time else (planned->>'time')::time end,
            note = planned->>'note',
            badge = planned->>'badge',
            map_url = planned->>'map_url',
            sort_order = (planned->>'position')::integer - 1
        where target.id = stop_key::uuid
          and (planned is distinct from old
            or target.sort_order <> (planned->>'position')::integer - 1);
      end if;
    end loop;
  end if;
  return jsonb_build_object('changes', changes);
end;
$$;

create function public.import_itinerary_v1(p_trip_id uuid, p_document jsonb, p_apply boolean default false)
returns jsonb
language sql
security invoker
set search_path = pg_catalog
as $$
  select itinerary_private.import_v1(p_trip_id, p_document, p_apply);
$$;

revoke all on function itinerary_private.import_v1(uuid,jsonb,boolean) from public, anon, authenticated, service_role;
revoke all on function public.import_itinerary_v1(uuid,jsonb,boolean) from public, anon, authenticated, service_role;
grant execute on function itinerary_private.import_v1(uuid,jsonb,boolean) to authenticated;
grant execute on function public.import_itinerary_v1(uuid,jsonb,boolean) to authenticated;
