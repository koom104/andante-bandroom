-- Grant approved staff the existing in-app administration features.

-- Keep raw profile updates and the highest role restricted.

begin;

create or replace function public.protect_profile_role_update()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if old.role is distinct from new.role and auth.uid() is not null then
    if old.role = 'admin' or new.role = 'admin' then
      raise exception '최고 관리자 계정의 등급은 앱에서 변경할 수 없습니다.';
    end if;

    if not public.is_admin(auth.uid()) then
      raise exception '집기 권한을 변경하려면 관리 권한이 필요합니다.';
    end if;
  end if;

  return new;
end;
$$;

create or replace function public.protect_privileged_profile_update()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null
    and not public.is_super_admin(auth.uid())
    and old.role in ('admin', 'manager')
    and old.id <> auth.uid()
    and not (
      old.role = 'manager' and new.role = 'member'
      and public.is_admin(auth.uid())
      and (to_jsonb(old) - 'role') = (to_jsonb(new) - 'role')
    )
  then
    raise exception '상위 관리 계정은 최고 관리자만 변경할 수 있습니다.';
  end if;

  return new;
end;
$$;

create or replace function public.set_staff_role(p_profile_id uuid, p_role text)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_admin(auth.uid()) then
    raise exception '집기 권한을 변경하려면 관리 권한이 필요합니다.';
  end if;
  if p_role is null or p_role not in ('member', 'manager') then
    raise exception '변경할 수 없는 등급입니다.';
  end if;

  update public.profiles
  set role = p_role
  where id = p_profile_id and status = 'approved'
    and role in ('member', 'manager') and role <> p_role;
  if not found then
    raise exception '권한을 변경할 수 없는 계정입니다.';
  end if;

  insert into public.audit_logs (actor_id, action, target_type, target_id, reason)
  values (auth.uid(), 'set_staff_role', 'profile', p_profile_id, p_role);
end;
$$;

create or replace function public.reset_rehearsal_tracking()
returns date
language plpgsql
security definer
set search_path = public
as $$
declare
  next_count_from_date date := current_date + 1;
begin
  if not public.is_admin(auth.uid()) then
    raise exception '순위를 초기화하려면 관리 권한이 필요합니다.';
  end if;

  insert into public.rehearsal_tracking_settings (id, count_from_date, updated_by, updated_at)
  values (1, next_count_from_date, auth.uid(), now())
  on conflict (id) do update
  set count_from_date = excluded.count_from_date,
      updated_by = excluded.updated_by,
      updated_at = excluded.updated_at;

  insert into public.audit_logs (actor_id, action, target_type, reason)
  values (auth.uid(), 'reset_rehearsal_tracking', 'rehearsal_tracking', '합주시간 누적 기준 초기화');

  return next_count_from_date;
end;
$$;

create or replace function public.create_room_blocks(
  p_day text,
  p_booking_date date,
  p_reason text,
  p_groups jsonb
)
returns uuid[]
language plpgsql
security definer
set search_path = public
as $$
declare
  group_item jsonb;
  new_booking_id uuid;
  new_booking_ids uuid[] := '{}';
  group_start_time text;
  group_duration numeric;
  date_day text;
begin
  if not public.is_admin(auth.uid()) then
    raise exception '동아리방 사용 제한을 등록하려면 관리 권한이 필요합니다.';
  end if;

  if p_day not in ('월', '화', '수', '목', '금', '토', '일') then
    raise exception '예약 요일이 올바르지 않습니다.';
  end if;

  date_day := case extract(dow from p_booking_date)::integer
    when 0 then '일'
    when 1 then '월'
    when 2 then '화'
    when 3 then '수'
    when 4 then '목'
    when 5 then '금'
    when 6 then '토'
  end;

  if date_day <> p_day then
    raise exception '예약 날짜와 요일이 일치하지 않습니다.';
  end if;

  if char_length(trim(coalesce(p_reason, ''))) not between 1 and 120 then
    raise exception '사용 제한 사유를 120자 이내로 입력해 주세요.';
  end if;

  if p_groups is null or jsonb_typeof(p_groups) <> 'array' or jsonb_array_length(p_groups) = 0 then
    raise exception '사용을 제한할 시간대를 선택해 주세요.';
  end if;

  for group_item in select value from jsonb_array_elements(p_groups)
  loop
    group_start_time := group_item->>'start_time';
    group_duration := (group_item->>'duration')::numeric;

    if group_start_time !~ '^(1[0-9]|2[0-3]):(00|30)$'
      or group_duration is null
      or group_duration <= 0
      or group_duration * 2 <> floor(group_duration * 2)
    then
      raise exception '사용 제한 시간이 올바르지 않습니다.';
    end if;

    insert into public.bookings (
      team_id,
      booking_date,
      day_of_week,
      start_time,
      duration,
      purpose,
      booking_location,
      booking_type,
      created_by
    )
    values (
      null,
      p_booking_date,
      p_day,
      group_start_time,
      group_duration,
      trim(p_reason),
      'club_room',
      'room_block',
      auth.uid()
    )
    returning id into new_booking_id;

    new_booking_ids := array_append(new_booking_ids, new_booking_id);
  end loop;

  insert into public.audit_logs (actor_id, action, target_type, reason)
  values (
    auth.uid(),
    'create_room_blocks',
    'booking',
    p_booking_date::text || ' ' || trim(p_reason)
  );

  return new_booking_ids;
end;
$$;

create or replace function public.get_push_subscription_status()
returns table (
  user_id uuid,
  name text,
  cohort text,
  has_push boolean,
  registered_at timestamptz
)
language sql
stable
security definer
set search_path = public
as $$
  select
    p.id,
    p.name,
    p.cohort,
    (active_subscription.updated_at is not null) as has_push,
    active_subscription.updated_at
  from public.profiles p
  left join lateral (
    select ps.updated_at
    from public.push_subscriptions ps
    where ps.user_id = p.id
      and ps.disabled_at is null
    order by ps.updated_at desc
    limit 1
  ) active_subscription on true
  where p.status = 'approved'
    and p.role <> 'admin'
    and public.is_admin(auth.uid())
  order by p.cohort asc, p.name asc;
$$;

create or replace function public.cancel_booking(
  p_booking_id uuid,
  p_reason text default '예약 취소'
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  target_booking public.bookings%rowtype;
begin
  if not public.is_approved(auth.uid()) then
    raise exception '승인된 사용자만 예약을 취소할 수 있습니다.';
  end if;

  select *
  into target_booking
  from public.bookings
  where id = p_booking_id
  for update;

  if target_booking.id is null then
    raise exception '예약을 찾을 수 없습니다.';
  end if;

  if target_booking.status = 'cancelled' then
    return target_booking.id;
  end if;

  if target_booking.booking_type = 'room_block' and not public.is_admin(auth.uid()) then
    raise exception '동아리방 사용 제한을 취소하려면 관리 권한이 필요합니다.';
  end if;

  if target_booking.booking_type <> 'room_block'
    and not (public.is_admin(auth.uid()) or public.is_team_leader(target_booking.team_id, auth.uid()))
  then
    raise exception '관리자 또는 해당 팀의 팀장만 예약을 취소할 수 있습니다.';
  end if;

  update public.bookings
  set status = 'cancelled',
      cancelled_by = auth.uid(),
      cancelled_at = now(),
      cancel_reason = coalesce(nullif(trim(p_reason), ''), '예약 취소')
  where id = p_booking_id;

  insert into public.audit_logs (actor_id, action, target_type, target_id, reason)
  values (auth.uid(), 'cancel_booking', 'booking', p_booking_id, coalesce(nullif(trim(p_reason), ''), '예약 취소'));

  return p_booking_id;
end;
$$;

revoke all on function public.set_staff_role(uuid, text) from public, anon;
grant execute on function public.set_staff_role(uuid, text) to authenticated;

commit;
