-- Apply after patch 044 and before deploying the revised notice.
begin;
alter table public.membership_renewal_2027
  add column if not exists accepted_v2_at timestamptz
  check (accepted_v2_at < timestamptz '2027-02-26 00:00:00+09');

create or replace function public.accept_membership_renewal_2027(p_terms_version text)
returns timestamptz language plpgsql security definer set search_path = '' as $$
declare
  accepted timestamptz;
begin
  if auth.uid() is null or p_terms_version is distinct from '2027-renewal-v2' then
    raise exception 'Invalid membership renewal';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(20270225);
  accepted := clock_timestamp();
  if accepted >= timestamptz '2027-02-26 00:00:00+09' then
    raise exception 'Membership renewal is closed';
  end if;
  update public.membership_renewal_2027
  set accepted_v2_at = coalesce(accepted_v2_at, accepted)
  where user_id = auth.uid()
  returning accepted_v2_at into accepted;
  if not found then raise exception 'Membership renewal is not available'; end if;
  return accepted;
end;
$$;
revoke all on function public.accept_membership_renewal_2027(text) from public, anon, authenticated;
grant execute on function public.accept_membership_renewal_2027(text) to authenticated;
commit;
