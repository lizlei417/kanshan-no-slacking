create schema co_study;
revoke all on schema co_study from public, anon, authenticated;

create table co_study.settings (
  singleton boolean primary key default true check (singleton),
  invitation_seconds int not null default 120 check (invitation_seconds > 0),
  heartbeat_seconds int not null default 30 check (heartbeat_seconds > 0),
  online_seconds int not null default 90,
  reconnect_seconds int not null default 180,
  check (online_seconds > heartbeat_seconds and reconnect_seconds > online_seconds)
);
insert into co_study.settings default values;

create table co_study.users (
  user_id uuid primary key default gen_random_uuid(),
  nickname text not null check (length(nickname) between 1 and 128),
  nickname_norm text not null,
  friend_code text not null unique default upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)),
  cursor bigint not null default 0
);
create index on co_study.users(nickname_norm, user_id);

create table co_study.auth_subjects (
  auth_id uuid primary key references auth.users(id) on delete cascade,
  user_id uuid not null unique references co_study.users on delete cascade,
  demo_alias text unique check (demo_alias in ('demo01','demo02'))
);
create table co_study.external_identities (
  provider text not null, subject text not null, user_id uuid not null references co_study.users on delete cascade,
  primary key(provider, subject), unique(user_id, provider)
);

create table co_study.friend_requests (
  id uuid primary key default gen_random_uuid(),
  from_id uuid not null references co_study.users, to_id uuid not null references co_study.users,
  low uuid generated always as (least(from_id,to_id)) stored,
  high uuid generated always as (greatest(from_id,to_id)) stored,
  status text not null default 'pending' check (status in ('pending','accepted','rejected','expired','canceled')),
  expires_at timestamptz not null, updated_at timestamptz not null default now(),
  check (from_id <> to_id)
);
create unique index on co_study.friend_requests(low,high) where status='pending';
create index on co_study.friend_requests(to_id, id);
create index on co_study.friend_requests(from_id, id);
create table co_study.friendships (
  low uuid references co_study.users, high uuid references co_study.users,
  created_at timestamptz not null default now(), primary key(low, high), check(low < high)
);
create index on co_study.friendships(high, low);

create table co_study.scenes (
  scene_id text primary key, title text not null, candidate_price int not null,
  is_free boolean not null default false, min_asset_version text not null default '1.0.0'
);
insert into co_study.scenes(scene_id,title,candidate_price,is_free) values
  ('scene.mountain_study','山间自习室',0,true), ('scene.quiet_library','静谧图书馆',240,false),
  ('scene.corner_cafe','街角咖啡厅',300,false), ('scene.rainy_study','雨夜书房',360,false),
  ('scene.sakura_courtyard','樱花庭院',420,false), ('scene.snow_cabin','雪山木屋',480,false);
create table co_study.scene_entitlements (
  user_id uuid references co_study.users, scene_id text references co_study.scenes,
  granted_at timestamptz not null default now(), primary key(user_id,scene_id)
);
create table co_study.purchase_intents (
  purchase_id uuid primary key, user_id uuid not null references co_study.users,
  scene_id text not null references co_study.scenes, wallet_id text not null,
  price_revision text not null, status text not null check (status in ('pending','committed','canceled'))
);
create unique index on co_study.purchase_intents(user_id,scene_id) where status='pending';

create table co_study.devices (
  id uuid primary key default gen_random_uuid(), user_id uuid not null references co_study.users,
  auth_session_id uuid not null, lease_expires_at timestamptz not null,
  revoked_at timestamptz, focus jsonb, last_sample_at timestamptz
);
create index on co_study.devices(user_id, lease_expires_at);
create table co_study.rooms (
  id uuid primary key default gen_random_uuid(), host_id uuid not null references co_study.users,
  scene_id text not null references co_study.scenes, status text not null check (status in ('waiting','active','closed')),
  version int not null default 1, expires_at timestamptz not null, closed_at timestamptz
);
create table co_study.members (
  room_id uuid references co_study.rooms, user_id uuid references co_study.users,
  seat smallint not null check (seat in (0,1)), device_id uuid not null references co_study.devices,
  generation int not null default 1, reconnect_until timestamptz not null,
  joined_at timestamptz not null default now(), focus jsonb, left_at timestamptz,
  primary key(room_id, user_id)
);
create unique index on co_study.members(user_id) where left_at is null;
create unique index on co_study.members(room_id,seat) where left_at is null;
create table co_study.invites (
  id uuid primary key default gen_random_uuid(), room_id uuid not null references co_study.rooms,
  creator_id uuid not null references co_study.users, recipient_id uuid not null references co_study.users,
  status text not null default 'pending' check (status in ('pending','accepted','rejected','expired','canceled')),
  expires_at timestamptz not null
);
create unique index on co_study.invites(room_id) where status='pending';
create index on co_study.invites(recipient_id,expires_at);

create table co_study.events (
  user_id uuid references co_study.users, cursor bigint not null, event_id uuid not null,
  body jsonb not null, room_id uuid references co_study.rooms,
  peer_id uuid references co_study.users,
  occurred_at timestamptz not null default now(), expires_at timestamptz not null default now()+interval '24 hours',
  primary key(user_id,cursor), unique(user_id,event_id)
);
create index on co_study.events(expires_at);
create table co_study.idempotency (
  user_id uuid references co_study.users, operation text not null, key uuid,
  fingerprint text not null, response jsonb not null, expires_at timestamptz not null default now()+interval '48 hours',
  primary key(user_id,operation,key)
);
create table co_study.rate_limits (
  bucket text not null, window_start timestamptz not null, used int not null,
  primary key(bucket,window_start)
);

do $$
declare item record;
begin
  for item in select tablename from pg_tables where schemaname='co_study' loop
    execute format('alter table co_study.%I enable row level security',item.tablename);
  end loop;
end $$;

create function co_study.fail(code text) returns void language plpgsql set search_path='' as $$
begin raise exception using message=code, errcode='P0001'; end $$;

create function co_study.throttle(bucket_key text, seconds int, ceiling int) returns void
language plpgsql set search_path='' as $$
declare hits int;
begin
  insert into co_study.rate_limits values(bucket_key,to_timestamp(floor(extract(epoch from now())/seconds)*seconds),1)
  on conflict(bucket,window_start) do update set used=co_study.rate_limits.used+1 returning used into hits;
  if hits > ceiling then perform co_study.fail('RATE_LIMITED'); end if;
end $$;

create function co_study.friends(a uuid,b uuid) returns boolean language sql stable set search_path='' as $$
  select exists(select 1 from co_study.friendships where low=least(a,b) and high=greatest(a,b));
$$;

create function co_study.display(uid uuid) returns jsonb language sql stable set search_path='' as $$
  select jsonb_build_object('user_id',user_id,'nickname',nickname,'friend_code',friend_code)
  from co_study.users where user_id=uid;
$$;

create function co_study.online(uid uuid) returns boolean language sql stable set search_path='' as $$
  select exists(select 1 from co_study.devices where user_id=uid and revoked_at is null and lease_expires_at > now());
$$;

-- Called in the business transaction. Realtime consumes only opaque wake-up hints.
create function co_study.emit(recipients uuid[], kind text, payload jsonb default '{}',
  rid uuid default null, ver int default null, peer uuid default null, lifetime interval default interval '24 hours')
returns uuid language plpgsql set search_path='' as $$
declare uid uuid; pos bigint; eid uuid:=gen_random_uuid(); expiry timestamptz:=now()+lifetime;
begin
  for uid in select distinct unnest(recipients) order by 1 loop
    update co_study.users set cursor=cursor+1 where user_id=uid returning cursor into pos;
    insert into co_study.events(user_id,cursor,event_id,body,room_id,peer_id,expires_at)
    values(uid,pos,eid,jsonb_build_object('event_id',eid,'version',1,'type',kind,
      'occurred_at',now(),'expires_at',expiry,'data',payload)
      || case when rid is null then '{}' else jsonb_build_object('room_id',rid,'room_version',ver) end,rid,peer,expiry);
  end loop;
  return eid;
end $$;

-- Persisted product identity is distinct from the Supabase Auth ID.
create function public.co_study_provision(auth_id uuid, display_name text, alias text default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare uid uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended(auth_id::text,0));
  select user_id into uid from co_study.auth_subjects s where s.auth_id=co_study_provision.auth_id;
  if uid is null then
    insert into co_study.users(nickname,nickname_norm) values(display_name,lower(normalize(trim(display_name),NFKC))) returning user_id into uid;
    insert into co_study.auth_subjects values(auth_id,uid,alias);
  elsif alias is not null and not exists(select 1 from co_study.auth_subjects s where s.auth_id=co_study_provision.auth_id and s.demo_alias=alias) then
    perform co_study.fail('IDENTITY_CONFLICT');
  end if;
  return uid;
end $$;

create function public.co_study_login_alias(alias text, client_bucket text) returns text
language plpgsql security definer set search_path='' as $$
begin
  perform co_study.throttle('auth:ip:'||client_bucket,60,25);
  perform co_study.throttle('auth:login:'||md5(client_bucket||':'||left(lower(alias),256)),60,5);
  if alias in ('demo01','demo02') then
    return (select a.email from auth.users a join co_study.auth_subjects s on s.auth_id=a.id where s.demo_alias=alias);
  end if;
  return alias;
end $$;

revoke all on function public.co_study_provision(uuid,text,text), public.co_study_login_alias(text,text) from public, anon, authenticated;
grant execute on function public.co_study_provision(uuid,text,text), public.co_study_login_alias(text,text) to service_role;
