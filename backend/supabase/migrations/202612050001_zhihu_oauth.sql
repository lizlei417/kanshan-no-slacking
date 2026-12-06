create table co_study.zhihu_oauth_attempts (
  state_digest text primary key,
  poll_digest text not null unique,
  expires_at timestamptz not null default now() + interval '5 minutes',
  status text not null default 'pending' check (status in ('pending','claimed','authorized','denied')),
  profile jsonb
);
alter table co_study.zhihu_oauth_attempts enable row level security;

create function public.co_study_zhihu_attempt(
  action text, state_digest text default null, poll_digest text default null,
  client_bucket text default null, profile jsonb default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare item co_study.zhihu_oauth_attempts%rowtype;
begin
  if action = 'start' then
    begin
      perform co_study.throttle('zhihu-oauth:' || client_bucket, 60, 8);
    exception when raise_exception then
      if sqlerrm = 'RATE_LIMITED' then return 'false'::jsonb; end if;
      raise;
    end;
    delete from co_study.zhihu_oauth_attempts where expires_at <= now();
    insert into co_study.zhihu_oauth_attempts(state_digest,poll_digest) values($2,$3);
    return 'true'::jsonb;
  elsif action = 'claim' then
    update co_study.zhihu_oauth_attempts a set status='claimed'
    where a.state_digest=$2 and a.status='pending' and a.expires_at>now();
    return to_jsonb(found);
  elsif action in ('complete','deny') then
    update co_study.zhihu_oauth_attempts a set
      status=case when action='complete' then 'authorized' else 'denied' end,
      profile=$5
    where a.state_digest=$2 and a.status='claimed' and a.expires_at>now();
    return to_jsonb(found);
  elsif action = 'cancel' then
    delete from co_study.zhihu_oauth_attempts a where a.poll_digest=$3;
    return 'true'::jsonb;
  elsif action = 'poll' then
    select * into item from co_study.zhihu_oauth_attempts a
    where a.poll_digest=$3 and a.expires_at>now() for update;
    if not found then return jsonb_build_object('status','expired'); end if;
    if item.status in ('pending','claimed') then return jsonb_build_object('status','pending'); end if;
    delete from co_study.zhihu_oauth_attempts a where a.poll_digest=$3;
    return jsonb_build_object('status',item.status,'profile',item.profile);
  end if;
  raise exception 'invalid OAuth operation';
end $$;

create function public.co_study_bind_zhihu(account uuid, subject text, display_name text)
returns uuid language plpgsql security definer set search_path='' as $$
declare bound_user uuid;
declare product_user uuid;
begin
  if account is null or subject is null or length(subject) not between 1 and 256 then
    raise exception 'invalid provider identity';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('zhihu:' || subject,0));
  select e.user_id into bound_user from co_study.external_identities e
  where e.provider='zhihu' and e.subject=$2;
  select a.user_id into product_user from co_study.auth_subjects a where a.auth_id=$1 and a.demo_alias is null;
  if bound_user is not null then
    if product_user is distinct from bound_user then raise exception 'provider identity mismatch'; end if;
    return bound_user;
  end if;
  if exists (select 1 from co_study.auth_subjects a where a.auth_id=$1) then
    raise exception 'auth account is already provisioned';
  end if;
  product_user := public.co_study_provision(account, display_name, null);
  insert into co_study.external_identities(provider,subject,user_id) values('zhihu',$2,product_user);
  return product_user;
end $$;

revoke execute on function public.co_study_zhihu_attempt(text,text,text,text,jsonb) from public, anon, authenticated;
grant execute on function public.co_study_zhihu_attempt(text,text,text,text,jsonb) to service_role;
revoke execute on function public.co_study_bind_zhihu(uuid,text,text) from public, anon, authenticated;
grant execute on function public.co_study_bind_zhihu(uuid,text,text) to service_role;
