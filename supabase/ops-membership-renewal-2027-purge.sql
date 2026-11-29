-- Run in the Supabase SQL Editor. First run with apply_purge = false.
-- Review free-text records, external exports and backup retention before applying.
begin;
do $$
declare
  apply_purge constant boolean := false;
  target_ids uuid[];
  removed integer;
begin
  perform pg_advisory_xact_lock(20270225);
  if not exists (select 1 from public.membership_renewal_2027_rollout where started_at < timestamptz '2027-02-26 00:00:00+09') then
    raise exception 'The renewal notice was not initialized before the cutoff';
  end if;
  select array(select user_id from public.membership_renewal_2027 where accepted_at is null)
  into target_ids;
  raise notice 'Non-renewed accounts: %', cardinality(target_ids);
  if not apply_purge then return; end if;
  if clock_timestamp() < timestamptz '2027-02-26 00:00:00+09' then
    raise exception 'The renewal deadline has not passed';
  end if;
  if cardinality(target_ids) = 0 then return; end if;
  if not exists (
    select 1 from public.profiles
    where role = 'admin' and status = 'approved' and not password_reset_required
      and not (id = any(target_ids))
  ) then
    raise exception 'Confirm a retained, usable top-level administrator before proceeding';
  end if;

  -- Retain shared bookings and assign a replacement where a retained member exists.
  with replacements as (
    select distinct on (candidate.team_id) candidate.team_id, candidate.user_id
    from public.team_members leader
    join public.team_members candidate on candidate.team_id = leader.team_id
    join public.profiles p on p.id = candidate.user_id
    where leader.is_leader and leader.user_id = any(target_ids)
      and not (candidate.user_id = any(target_ids))
      and p.status = 'approved'
    order by candidate.team_id, candidate.created_at, candidate.user_id
  ), cleared as (
    update public.team_members set is_leader = false
    where is_leader and user_id = any(target_ids)
    returning team_id
  )
  update public.team_members m set is_leader = true
  from replacements r join cleared c on c.team_id = r.team_id
  where m.team_id = r.team_id and m.user_id = r.user_id;

  update public.profiles set approved_by = null where approved_by = any(target_ids);
  update public.teams set created_by = null where created_by = any(target_ids);
  update public.rehearsal_goal_categories set created_by = null where created_by = any(target_ids);
  update public.club_room_status set updated_by = null where updated_by = any(target_ids);
  update public.member_schedules set updated_by = null where updated_by = any(target_ids);
  update public.member_schedule_date_slots set updated_by = null where updated_by = any(target_ids);
  update public.rehearsal_tracking_settings set updated_by = null where updated_by = any(target_ids);
  update public.bookings set created_by = null where created_by = any(target_ids);
  update public.bookings set cancelled_by = null where cancelled_by = any(target_ids);
  delete from public.audit_logs where actor_id = any(target_ids) or target_id = any(target_ids);
  if to_regclass('public.historical_rehearsal_roster') is not null then
    delete from public.historical_rehearsal_roster where user_id = any(target_ids);
  end if;
  delete from auth.users where id = any(target_ids);
  get diagnostics removed = row_count;
  if removed <> cardinality(target_ids) then raise exception 'Target count changed'; end if;
  raise notice 'Removed accounts: %', removed;
end;
$$;
commit;
