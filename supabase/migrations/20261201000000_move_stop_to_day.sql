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
      is_highlight = coalesce((p_stop->>'is_highlight')::boolean,false)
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
revoke all on function public.move_stop_to_day(uuid,uuid,uuid,jsonb,jsonb,integer) from public, anon, authenticated, service_role;
grant execute on function public.move_stop_to_day(uuid,uuid,uuid,jsonb,jsonb,integer) to authenticated, service_role;
