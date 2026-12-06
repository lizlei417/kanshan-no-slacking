create table co_study.account_saves (
  user_id uuid primary key references co_study.users on delete cascade,
  revision bigint not null default 0,
  snapshot jsonb,
  last_write uuid,
  writer uuid,
  writer_until timestamptz,
  check ((revision = 0) = (snapshot is null)),
  check ((writer is null) = (writer_until is null))
);
alter table co_study.account_saves enable row level security;
revoke all on co_study.account_saves from public, anon, authenticated;

-- The caller supplies a device identifier for coordination, never an account identifier.
create function public.co_study_account_save(
  operation text, device uuid, expected bigint default null,
  write_id uuid default null, payload jsonb default null
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  account uuid;
  row co_study.account_saves%rowtype;
  moment timestamptz;
begin
  if device is null or operation is null or operation not in ('acquire','write','release') then
    return jsonb_build_object('error','INVALID_INPUT');
  end if;

  select a.user_id into account
  from co_study.auth_subjects a
  join co_study.external_identities i on i.user_id = a.user_id and i.provider = 'zhihu'
  join auth.sessions s on s.user_id = a.auth_id and s.id::text = auth.jwt()->>'session_id'
  where a.auth_id = auth.uid() and (s.not_after is null or s.not_after > now());

  if account is null then
    return jsonb_build_object('error','UNAUTHENTICATED');
  end if;

  insert into co_study.account_saves(user_id) values(account) on conflict do nothing;
  select * into row from co_study.account_saves where user_id = account for update;
  moment := clock_timestamp();

  if operation = 'release' then
    if row.writer = device then
      update co_study.account_saves set writer = null, writer_until = null where user_id = account;
    end if;
    return jsonb_build_object('revision',row.revision);
  end if;

  if row.writer is distinct from device and row.writer_until > moment then
    return jsonb_build_object('error','SAVE_IN_USE');
  end if;

  if operation = 'acquire' then
    update co_study.account_saves set writer = device, writer_until = moment + interval '90 seconds'
    where user_id = account;
    return jsonb_build_object('revision',row.revision,'snapshot',row.snapshot);
  end if;

  if row.writer is distinct from device or row.writer_until <= moment then
    return jsonb_build_object('error','SAVE_LEASE_EXPIRED');
  end if;
  if write_id is null or expected is null or payload is null or jsonb_typeof(payload) <> 'object'
    or pg_column_size(payload) > 2097152
    or payload->'version' is distinct from '1'::jsonb
    or jsonb_typeof(payload->'economy') is distinct from 'string'
    or jsonb_typeof(payload->'collection') is distinct from 'string'
    or length(payload->>'economy') = 0 or length(payload->>'collection') = 0
    or payload - array['version','economy','collection','focus','layout','theme','pinnedFriends'] <> '{}'::jsonb then
    return jsonb_build_object('error','INVALID_INPUT');
  end if;
  if row.last_write = write_id then
    if expected = row.revision - 1 and payload = row.snapshot then
      return jsonb_build_object('revision',row.revision);
    end if;
    return jsonb_build_object('error','IDEMPOTENCY_MISMATCH');
  end if;
  if row.revision <> expected then
    return jsonb_build_object('error','SAVE_CONFLICT');
  end if;
  update co_study.account_saves
  set revision = row.revision + 1, snapshot = payload, last_write = write_id,
      writer_until = moment + interval '90 seconds'
  where user_id = account;
  return jsonb_build_object('revision',row.revision + 1);
end $$;

revoke all on function public.co_study_account_save(text,uuid,bigint,uuid,jsonb) from public, anon;
grant execute on function public.co_study_account_save(text,uuid,bigint,uuid,jsonb) to authenticated;
