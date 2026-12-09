-- Nullable metadata so old stops and legacy payloads remain usable.
-- Deliberately separate from arrival and reservation times.
alter table public.stops add column transition jsonb;

alter table public.stops add constraint stops_transition_valid check (
  transition is null or (
    jsonb_typeof(transition) = 'object'
    and (transition - array['end_time', 'travel_minutes']) = '{}'::jsonb
    and transition <> '{}'::jsonb
    and (not (transition ? 'end_time') or (
      jsonb_typeof(transition->'end_time') = 'string'
      and transition->>'end_time' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
    ))
    and (not (transition ? 'travel_minutes') or (
      jsonb_typeof(transition->'travel_minutes') = 'number'
      and transition->>'travel_minutes' ~ '^(0|[1-9][0-9]{0,3})$'
      and transition->'travel_minutes' <= '1439'::jsonb
    ))
  ) is true
);

-- Replace in place to preserve existing ACLs, RLS checks and update locking.
-- If an old client omits the key, keep the metadata; explicit null clears it.
create or replace function public.create_stop_with_palette(p_day_id uuid, p_stop jsonb)
returns public.stops language plpgsql security definer set search_path = public as $$
declare saved public.stops; trip uuid;
begin
  select trip_id into trip from public.days where id = p_day_id;
  if trip is null or not public.can_edit_trip(trip) then raise exception 'Permission denied' using errcode = '42501'; end if;
  insert into public.stops (day_id, time, title, note, badge, map_url, color, is_highlight, sort_order, reservation, transition)
  values (p_day_id, nullif(p_stop->>'time','')::time, coalesce(p_stop->>'title',''), p_stop->>'note', p_stop->>'badge', p_stop->>'map_url', upper(nullif(p_stop->>'color','')), coalesce((p_stop->>'is_highlight')::boolean, false), coalesce((p_stop->>'sort_order')::integer, 0), nullif(p_stop->'reservation', 'null'::jsonb),
          nullif(p_stop->'transition', 'null'::jsonb)) returning * into saved;
  perform public.add_custom_stop_color(trip, saved.color); return saved;
end;
$$;

create or replace function public.update_stop_with_palette(p_stop_id uuid, p_stop jsonb)
returns public.stops language plpgsql security definer set search_path = public as $$
declare saved public.stops; trip uuid; previous_color text;
begin
  select d.trip_id, s.color into trip, previous_color
  from public.stops s join public.days d on d.id = s.day_id
  where s.id = p_stop_id;
  if trip is null or not public.can_edit_trip(trip) then raise exception 'Permission denied' using errcode = '42501'; end if;
  update public.stops set time = nullif(p_stop->>'time','')::time, title = coalesce(p_stop->>'title',''), note = p_stop->>'note', badge = p_stop->>'badge', map_url = p_stop->>'map_url', color = upper(nullif(p_stop->>'color','')), is_highlight = coalesce((p_stop->>'is_highlight')::boolean, false), sort_order = coalesce((p_stop->>'sort_order')::integer, 0),
    reservation = case when p_stop ? 'reservation'
      then nullif(p_stop->'reservation', 'null'::jsonb) else reservation end,
    transition = case when p_stop ? 'transition'
      then nullif(p_stop->'transition', 'null'::jsonb) else transition end
  where id = p_stop_id returning * into saved;
  if saved.color is distinct from previous_color then
    perform public.add_custom_stop_color(trip, saved.color);
  end if;
  return saved;
end;
$$;

create or replace function public.move_stop_to_day(
  p_stop_id uuid,
  p_from_day_id uuid,
  p_to_day_id uuid,
  p_stop jsonb,
  p_color_names jsonb default '{}'::jsonb,
  p_restore_sort_order integer default null
)
returns public.stops
language plpgsql
security definer
set search_path = public
as $$
declare
  v_trip_id uuid;
  v_next_order integer;
  saved public.stops;
begin
  if auth.uid() is null then
    raise exception 'Permission denied' using errcode = '42501';
  end if;
  -- Match the lock order used by stop edits: trip first, then stop.
  select d.trip_id into v_trip_id
  from public.days d
  where d.id = p_from_day_id;
  if v_trip_id is null or not public.can_edit_trip(v_trip_id)
     or not exists (select 1 from public.days d where d.id = p_to_day_id and d.trip_id = v_trip_id) then
    raise exception 'Stop or target day unavailable' using errcode = '22023';
  end if;
  perform 1 from public.trips t where t.id = v_trip_id for update;
  if not public.can_edit_trip(v_trip_id) then
    raise exception 'Permission denied' using errcode = '42501';
  end if;
  perform public.merge_trip_color_names(v_trip_id, p_color_names);
  select d.trip_id into v_trip_id
  from public.stops s join public.days d on d.id = s.day_id
  where s.id = p_stop_id and s.day_id = p_from_day_id
  for update of s;
  if v_trip_id is null then
    raise exception 'Stop or target day unavailable' using errcode = '22023';
  end if;
  select coalesce(max(s.sort_order), -1) + 1 into v_next_order
  from public.stops s where s.day_id = p_to_day_id;
  if p_restore_sort_order is not null then
    update public.stops s
    set sort_order = s.sort_order + 1
    where s.day_id = p_to_day_id and s.sort_order >= greatest(p_restore_sort_order, 0);
    v_next_order := greatest(p_restore_sort_order, 0);
  end if;
  update public.stops
  set day_id = p_to_day_id,
      sort_order = v_next_order,
      time = nullif(p_stop->>'time','')::time,
      title = coalesce(p_stop->>'title',''),
      note = p_stop->>'note', badge = p_stop->>'badge',
      map_url = p_stop->>'map_url', color = upper(nullif(p_stop->>'color','')),
      is_highlight = coalesce((p_stop->>'is_highlight')::boolean,false),
      reservation = case when p_stop ? 'reservation'
        then nullif(p_stop->'reservation', 'null'::jsonb) else reservation end,
    transition = case when p_stop ? 'transition'
      then nullif(p_stop->'transition', 'null'::jsonb) else transition end
  where id = p_stop_id returning * into saved;
  update public.stops s set sort_order = ranked.position - 1
  from (select id, row_number() over(order by sort_order, id) position from public.stops where day_id=p_from_day_id and id <> p_stop_id) ranked
  where s.id=ranked.id;
  if p_restore_sort_order is null then
    with ordered as (
      select id, row_number() over(order by time nulls last, sort_order, moved_last, id) position
      from (select id, time, sort_order, (id = p_stop_id) as moved_last
        from public.stops where day_id=p_to_day_id) candidates
    )
    update public.stops s set sort_order=ordered.position-1 from ordered where s.id=ordered.id;
  else
    update public.stops s set sort_order = ranked.position - 1
    from (select id, row_number() over(order by sort_order, id) position from public.stops where day_id=p_to_day_id) ranked
    where s.id=ranked.id;
  end if;
  return saved;
end;
$$;
