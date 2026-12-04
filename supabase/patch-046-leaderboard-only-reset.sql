begin;

create or replace function public.get_team_rehearsal_totals()
returns table (
  team_id uuid,
  total_duration numeric,
  total_session_duration numeric
)
language sql
stable
security definer
set search_path = public
as $$
  with relevant_bookings as (
    select b.id, b.team_id, b.duration
    from public.bookings b
    where b.status = 'confirmed'
      and b.booking_type = 'rehearsal'
      and b.booking_date < current_date
  ),
  booking_totals as (
    select relevant_bookings.team_id, sum(relevant_bookings.duration)::numeric as total_duration
    from relevant_bookings
    group by relevant_bookings.team_id
  ),
  roster_counts as (
    select br.booking_id, count(*) as member_count
    from public.booking_roster br
    join relevant_bookings rb on rb.id = br.booking_id
    group by br.booking_id
  ),
  full_team_slots as (
    select rb.team_id, bas.booking_id, bas.start_time
    from relevant_bookings rb
    join public.booking_attendance_slots bas on bas.booking_id = rb.id
    join roster_counts rc on rc.booking_id = rb.id
    group by rb.team_id, bas.booking_id, bas.start_time, rc.member_count
    having count(*) = rc.member_count and rc.member_count > 0
  ),
  full_team_totals as (
    select full_team_slots.team_id, (count(*) * 0.5)::numeric as total_session_duration
    from full_team_slots
    group by full_team_slots.team_id
  )
  select
    t.id as team_id,
    coalesce(booking_totals.total_duration, 0)::numeric as total_duration,
    coalesce(full_team_totals.total_session_duration, 0)::numeric as total_session_duration
  from public.teams t
  left join booking_totals on booking_totals.team_id = t.id
  left join full_team_totals on full_team_totals.team_id = t.id
  where public.is_approved(auth.uid())
  order by total_duration desc, t.name asc;
$$;

create or replace function public.get_my_total_rehearsal_duration()
returns numeric
language sql stable security definer set search_path = public
as $$
  select (count(*) * 0.5)::numeric
  from public.booking_attendance_slots bas
  join public.bookings b on b.id = bas.booking_id
  where bas.user_id = auth.uid()
    and public.is_approved(auth.uid())
    and b.status = 'confirmed'
    and b.booking_type = 'rehearsal'
    and b.booking_date < current_date;
$$;

-- New UI calls this only after the independent team and lifetime totals exist.
create or replace function public.reset_rehearsal_leaderboard()
returns date
language sql security invoker set search_path = public
as $$ select public.reset_rehearsal_tracking(); $$;

revoke all on function public.get_my_total_rehearsal_duration() from public, anon;
revoke all on function public.reset_rehearsal_leaderboard() from public, anon;
grant execute on function public.get_my_total_rehearsal_duration() to authenticated;
grant execute on function public.reset_rehearsal_leaderboard() to authenticated;

commit;
