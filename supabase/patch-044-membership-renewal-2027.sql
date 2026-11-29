-- Apply before deploying the notice. Applying this patch does not delete data.
begin;

create table if not exists public.membership_renewal_2027 (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  accepted_at timestamptz,
  terms_version text,
  check ((accepted_at is null and terms_version is null) or
    (accepted_at is not null and terms_version is not distinct from '2027-renewal-v1'
      and accepted_at < timestamptz '2027-02-26 00:00:00+09'))
);
alter table public.membership_renewal_2027 enable row level security;
revoke all on public.membership_renewal_2027 from public, anon, authenticated;
grant select on public.membership_renewal_2027 to authenticated;
drop policy if exists renewal_read_self on public.membership_renewal_2027;
create policy renewal_read_self on public.membership_renewal_2027
  for select to authenticated using (user_id = auth.uid());

-- Snapshot the existing cohort once, even if this migration is rerun.
create table if not exists public.membership_renewal_2027_rollout (
  singleton boolean primary key check (singleton),
  started_at timestamptz not null default now()
);
alter table public.membership_renewal_2027_rollout enable row level security;
revoke all on public.membership_renewal_2027_rollout from public, anon, authenticated;

with rollout as (
  insert into public.membership_renewal_2027_rollout (singleton)
  values (true) on conflict do nothing returning started_at
)
insert into public.membership_renewal_2027 (user_id)
select p.id from public.profiles p cross join rollout
where rollout.started_at < timestamptz '2027-02-26 00:00:00+09'
on conflict do nothing;

create or replace function public.accept_membership_renewal_2027(p_terms_version text)
returns timestamptz language plpgsql security definer set search_path = '' as $$
declare
  accepted timestamptz;
begin
  if auth.uid() is null or p_terms_version is distinct from '2027-renewal-v1' then
    raise exception 'Invalid membership renewal';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(20270225);
  accepted := clock_timestamp();
  if accepted >= timestamptz '2027-02-26 00:00:00+09' then
    raise exception 'Membership renewal is closed';
  end if;
  update public.membership_renewal_2027
  set accepted_at = coalesce(accepted_at, accepted), terms_version = p_terms_version
  where user_id = auth.uid()
  returning accepted_at into accepted;
  if not found then raise exception 'Membership renewal is not available'; end if;
  return accepted;
end;
$$;
revoke all on function public.accept_membership_renewal_2027(text) from public, anon, authenticated;
grant execute on function public.accept_membership_renewal_2027(text) to authenticated;
commit;
