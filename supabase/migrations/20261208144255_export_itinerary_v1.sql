-- Export the editable itinerary fields from one consistent database snapshot.
-- The caller's table privileges and RLS still apply.
create function public.export_itinerary_v1(p_trip_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = pg_catalog
as $$
  select snapshot.payload || jsonb_build_object(
    'revision', 'sha256:' || encode(sha256(convert_to(snapshot.payload::text, 'UTF8')), 'hex')
  )
  from (
    select jsonb_build_object(
      'format', 'trip-app.itinerary',
      'version', 1,
      'trip_id', t.id,
      'trip_title', t.title,
      'days', coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'day_id', d.id,
            'date', to_char(d.date, 'YYYY-MM-DD'),
            'stops', coalesce((
              select jsonb_agg(
                jsonb_build_object(
                  'stop_id', s.id,
                  'title', s.title,
                  'time', left(s.time::text, 5),
                  'note', s.note,
                  'badge', s.badge,
                  'map_url', s.map_url
                ) order by s.sort_order, s.id
              )
              from public.stops s where s.day_id = d.id
            ), '[]'::jsonb)
          ) order by d.sort_order, d.id
        )
        from public.days d where d.trip_id = t.id
      ), '[]'::jsonb)
    ) as payload
    from public.trips t
    where t.id = p_trip_id
      and (select auth.uid()) is not null
      and not t.is_archived
      and (public.is_trip_owner(t.id) or public.is_trip_editor(t.id))
  ) snapshot;
$$;

revoke all on function public.export_itinerary_v1(uuid) from public, anon, authenticated, service_role;
grant execute on function public.export_itinerary_v1(uuid) to authenticated;
