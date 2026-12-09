create table public.trip_stop_candidates (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references public.trips(id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 1 and 160 and title ~ '[^[:space:]]'),
  map_url text check (
    map_url is null or (char_length(map_url) <= 2048 and
      map_url ~* '^https?://[^/@?#[:space:]\\]+([/?#][^[:space:]\\]*)?$')
  ),
  created_at timestamptz not null default now()
);
create index trip_stop_candidates_trip_created_idx
  on public.trip_stop_candidates(trip_id, created_at, id);

alter table public.trip_stop_candidates enable row level security;
revoke all on table public.trip_stop_candidates from public, anon, authenticated, service_role;
grant select, delete on public.trip_stop_candidates to authenticated;
grant insert (trip_id, title, map_url) on public.trip_stop_candidates to authenticated;

-- RLS on trips already restricts this subquery to owners and shared members.
create policy trip_stop_candidates_read on public.trip_stop_candidates
  for select to authenticated
  using (exists (select 1 from public.trips where id = trip_stop_candidates.trip_id));

create policy trip_stop_candidates_insert on public.trip_stop_candidates
  for insert to authenticated
  with check (public.is_active_trip_owner(trip_id) or public.is_trip_editor(trip_id));

create policy trip_stop_candidates_delete on public.trip_stop_candidates
  for delete to authenticated
  using (public.is_active_trip_owner(trip_id) or public.is_trip_editor(trip_id));

-- Deleting the candidate claims it exactly once. A rejected insert rolls the
-- deletion back; a concurrent request for the same candidate cannot consume
-- it again. Both writes use the caller's existing trip/day/stop RLS.
create function public.schedule_trip_stop_candidate(
  p_trip_id uuid,
  p_candidate_id uuid,
  p_day_id uuid
)
returns uuid language plpgsql security invoker set search_path = ''
as $$
declare
  candidate public.trip_stop_candidates;
  stop_id uuid;
begin
  delete from public.trip_stop_candidates c
  where c.id = p_candidate_id and c.trip_id = p_trip_id
    and exists (
      select 1 from public.days d where d.id = p_day_id and d.trip_id = p_trip_id
    )
  returning c.* into candidate;
  if not found then
    raise exception 'candidate_or_day_unavailable' using errcode = '22023';
  end if;

  insert into public.stops(day_id, title, map_url, sort_order)
  select p_day_id, candidate.title, candidate.map_url, coalesce(max(s.sort_order), -1) + 1
  from public.stops s where s.day_id = p_day_id
  returning id into stop_id;

  return stop_id;
end;
$$;
revoke all on function public.schedule_trip_stop_candidate(uuid,uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.schedule_trip_stop_candidate(uuid,uuid,uuid) to authenticated;
