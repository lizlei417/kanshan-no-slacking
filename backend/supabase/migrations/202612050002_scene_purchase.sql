-- Limited-trust scene purchases for the hackathon.
-- The local Kanshan coin wallet is not a tamper-proof cloud ledger.
-- Server grants are permanent, idempotent, and tied to the product user UUID.

alter table co_study.settings
  add column scene_purchase_enabled boolean not null default true;
comment on column co_study.settings.scene_purchase_enabled is
  'Hackathon limited-trust local-wallet bridge. Not a commercial payment ledger.';

alter table co_study.scenes
  add column price_revision text not null default 'scene-prices-20261205';

update co_study.scenes as s
set candidate_price = v.price,
    is_free = v.price = 0,
    price_revision = 'scene-prices-20261205'
from (values
  ('scene.mountain_study', 0),
  ('scene.quiet_library', 240),
  ('scene.corner_cafe', 300),
  ('scene.rainy_study', 300),
  ('scene.sakura_courtyard', 360),
  ('scene.snow_cabin', 360)
) as v(scene_id, price)
where s.scene_id = v.scene_id;

alter table co_study.purchase_intents
  add column device_id uuid references co_study.devices,
  add column price_coins int,
  add column created_at timestamptz not null default now(),
  add column updated_at timestamptz not null default now();

update co_study.purchase_intents
set status = 'canceled', updated_at = now()
where status = 'pending' and device_id is null;

create table co_study.payment_wallets (
  user_id uuid primary key references co_study.users,
  wallet_id text not null check (length(wallet_id) between 1 and 128),
  device_id uuid not null references co_study.devices,
  bound_at timestamptz not null default now()
);
alter table co_study.payment_wallets enable row level security;
comment on table co_study.payment_wallets is
  'One local wallet and payment device per co-study account. Balance itself stays on that device.';

create or replace function co_study.scene_view(uid uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(jsonb_build_object(
      'scene_id', s.scene_id,
      'title', s.title,
      'candidate_price', s.candidate_price,
      'price_revision', s.price_revision,
      'is_free', s.is_free,
      'min_asset_version', s.min_asset_version,
      'purchase_enabled', (select scene_purchase_enabled from co_study.settings) and not s.is_free
    ) order by s.candidate_price, s.scene_id), '[]'),
    'owned_scene_ids', coalesce((select jsonb_agg(e.scene_id order by e.scene_id)
      from co_study.scene_entitlements e where e.user_id = uid), '[]'))
  from co_study.scenes s;
$$;

create function co_study.purchase_payload(intent co_study.purchase_intents) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object(
    'purchase_id', intent.purchase_id,
    'status', intent.status,
    'scene_id', intent.scene_id,
    'wallet_id', intent.wallet_id,
    'price_revision', intent.price_revision,
    'price_coins', intent.price_coins,
    'already_owned', intent.status = 'committed'
      or exists(select 1 from co_study.scene_entitlements e
        where e.user_id = intent.user_id and e.scene_id = intent.scene_id));
$$;

create function co_study.scene_purchase(uid uuid, auth_session uuid, op text, a jsonb)
returns jsonb language plpgsql set search_path='' as $$
declare
  cfg co_study.settings%rowtype;
  s co_study.scenes%rowtype;
  intent co_study.purchase_intents%rowtype;
  wallet co_study.payment_wallets%rowtype;
  device uuid := (a->>'device_session_id')::uuid;
  pid uuid := (a->>'id')::uuid;
  wallet_text text := a->>'wallet_id';
  original_live boolean;
  wallet_found boolean;
begin
  select * into cfg from co_study.settings;
  if not cfg.scene_purchase_enabled then perform co_study.fail('FEATURE_DISABLED'); end if;

  if op = 'purchase_get' then
    select * into intent from co_study.purchase_intents where purchase_id = pid and user_id = uid;
    if not found then perform co_study.fail('NOT_FOUND'); end if;
    return co_study.purchase_payload(intent);
  end if;

  if device is null or wallet_text is null or length(wallet_text) < 1 then
    perform co_study.fail('INVALID_INPUT');
  end if;
  if not exists(select 1 from co_study.devices d
    where d.id = device and d.user_id = uid and d.auth_session_id = auth_session and d.revoked_at is null) then
    perform co_study.fail('DEVICE_NOT_CONTROLLER');
  end if;

  perform pg_advisory_xact_lock(hashtextextended('scene-purchase:' || uid::text, 0));

  select * into wallet from co_study.payment_wallets where user_id = uid for update;
  wallet_found := found;

  if op = 'purchase' then
    select * into s from co_study.scenes where scene_id = a->>'scene_id' for update;
    if not found then perform co_study.fail('INVALID_INPUT'); end if;
    if s.is_free or s.candidate_price <= 0 then perform co_study.fail('SCENE_FREE'); end if;
    if a->>'price_revision' is distinct from s.price_revision then perform co_study.fail('PRICE_REVISION_MISMATCH'); end if;

    if not wallet_found then
      insert into co_study.payment_wallets(user_id, wallet_id, device_id) values(uid, wallet_text, device)
      returning * into wallet;
    elsif wallet.wallet_id <> wallet_text then
      perform co_study.fail('WALLET_MISMATCH');
    elsif wallet.device_id <> device then
      original_live := exists(select 1 from co_study.devices d where d.id = wallet.device_id and d.revoked_at is null);
      if original_live or exists(select 1 from co_study.purchase_intents p
        where p.user_id = uid and p.status = 'pending') then
        perform co_study.fail(case when original_live then 'DEVICE_NOT_CONTROLLER' else 'PURCHASE_PENDING' end);
      end if;
      update co_study.payment_wallets set device_id = device where user_id = uid returning * into wallet;
    end if;

    if exists(select 1 from co_study.scene_entitlements e where e.user_id = uid and e.scene_id = s.scene_id) then
      select * into intent from co_study.purchase_intents
        where user_id = uid and scene_id = s.scene_id and status = 'committed'
        order by updated_at desc limit 1;
      if not found then
        insert into co_study.purchase_intents(
          purchase_id, user_id, scene_id, wallet_id, price_revision, status, device_id, price_coins)
        values(gen_random_uuid(), uid, s.scene_id, wallet.wallet_id, s.price_revision, 'committed', device, s.candidate_price)
        returning * into intent;
      end if;
      return co_study.purchase_payload(intent) || jsonb_build_object('already_owned', true);
    end if;

    select * into intent from co_study.purchase_intents
      where user_id = uid and scene_id = s.scene_id and status = 'pending' for update;
    if found then
      if intent.wallet_id <> wallet.wallet_id then perform co_study.fail('WALLET_MISMATCH'); end if;
      if intent.device_id is distinct from device then perform co_study.fail('PURCHASE_PENDING'); end if;
      if intent.price_revision is distinct from s.price_revision or intent.price_coins is distinct from s.candidate_price then
        perform co_study.fail('PRICE_REVISION_MISMATCH');
      end if;
      return co_study.purchase_payload(intent) || jsonb_build_object('already_owned', false);
    end if;

    insert into co_study.purchase_intents(
      purchase_id, user_id, scene_id, wallet_id, price_revision, status, device_id, price_coins)
    values(gen_random_uuid(), uid, s.scene_id, wallet.wallet_id, s.price_revision, 'pending', device, s.candidate_price)
    returning * into intent;
    return co_study.purchase_payload(intent) || jsonb_build_object('already_owned', false);
  end if;

  select * into intent from co_study.purchase_intents where purchase_id = pid and user_id = uid for update;
  if not found then perform co_study.fail('NOT_FOUND'); end if;
  if not wallet_found then perform co_study.fail('WALLET_MISMATCH'); end if;
  if wallet.wallet_id <> wallet_text or intent.wallet_id <> wallet_text then
    perform co_study.fail('WALLET_MISMATCH');
  end if;

  if op = 'purchase_confirm' then
    if intent.status = 'canceled' then
      return co_study.purchase_payload(intent) || jsonb_build_object('already_owned', false);
    end if;
    if intent.status = 'committed' or exists(select 1 from co_study.scene_entitlements e
      where e.user_id = uid and e.scene_id = intent.scene_id) then
      insert into co_study.scene_entitlements(user_id, scene_id) values(uid, intent.scene_id) on conflict do nothing;
      if intent.status <> 'committed' then
        update co_study.purchase_intents set status = 'committed', updated_at = now()
          where purchase_id = intent.purchase_id returning * into intent;
      end if;
      return co_study.purchase_payload(intent) || jsonb_build_object('already_owned', true);
    end if;
    if intent.device_id is distinct from device then perform co_study.fail('DEVICE_NOT_CONTROLLER'); end if;
    select * into s from co_study.scenes where scene_id = intent.scene_id;
    if s.price_revision is distinct from intent.price_revision or s.candidate_price is distinct from intent.price_coins then
      perform co_study.fail('PRICE_REVISION_MISMATCH');
    end if;
    update co_study.purchase_intents set status = 'committed', updated_at = now()
      where purchase_id = intent.purchase_id returning * into intent;
    insert into co_study.scene_entitlements(user_id, scene_id) values(uid, intent.scene_id) on conflict do nothing;
    perform co_study.emit(array[uid], 'scene.entitlement_updated');
    return co_study.purchase_payload(intent) || jsonb_build_object('already_owned', false);
  end if;

  if op = 'purchase_cancel' then
    if intent.status = 'committed' or exists(select 1 from co_study.scene_entitlements e
      where e.user_id = uid and e.scene_id = intent.scene_id) then
      perform co_study.fail('PURCHASE_COMMITTED');
    end if;
    if intent.status = 'canceled' then
      return co_study.purchase_payload(intent) || jsonb_build_object('already_owned', false);
    end if;
    if intent.device_id is distinct from device then
      original_live := exists(select 1 from co_study.devices d where d.id = intent.device_id and d.revoked_at is null);
      if original_live then perform co_study.fail('DEVICE_NOT_CONTROLLER'); end if;
    end if;
    update co_study.purchase_intents set status = 'canceled', updated_at = now()
      where purchase_id = intent.purchase_id returning * into intent;
    return co_study.purchase_payload(intent) || jsonb_build_object('already_owned', false);
  end if;

  perform co_study.fail('NOT_FOUND');
  return null;
end $$;

create or replace function public.co_study_api(subject uuid, auth_session uuid, operation text, args jsonb,
  request_key uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare uid uuid; cached co_study.idempotency%rowtype; answer jsonb; signature text;
  limit_seconds int:=60; ceiling int:=120;
begin
  select s.user_id into uid from co_study.auth_subjects s where s.auth_id=subject
    and exists(select 1 from auth.sessions a where a.id=auth_session and a.user_id=subject
      and (a.not_after is null or a.not_after>now()));
  if not found then return jsonb_build_object('error','UNAUTHENTICATED'); end if;
  -- Small staging domain: serialize mutations and snapshots to enforce membership/cursor ordering.
  perform pg_advisory_xact_lock(17007);
  perform co_study.sweep();
  signature:=md5(auth_session::text||args::text);
  if request_key is not null then
    select * into cached from co_study.idempotency where user_id=uid and key=request_key and co_study.idempotency.operation=co_study_api.operation;
    if found then
      if cached.fingerprint<>signature then return jsonb_build_object('error','IDEMPOTENCY_MISMATCH'); end if;
      if cached.expires_at<=now() then return jsonb_build_object('error','IDEMPOTENCY_EXPIRED'); end if;
      if operation in ('room_create','room_resume','room_scene','invite_decision') and cached.response->>'room_id' is not null
         and cached.response ? 'seats' then
        answer:=co_study.room_view((cached.response->>'room_id')::uuid,uid,auth_session);
        if answer is null then return jsonb_build_object('error','NOT_MEMBER'); end if;
        return jsonb_build_object('data',answer);
      end if;
      if operation='interaction' and not exists(select 1 from co_study.members where
        room_id=(args->>'id')::uuid and user_id=uid and left_at is null) then
        return jsonb_build_object('error','NOT_MEMBER');
      end if;
      return jsonb_build_object('data',cached.response);
    end if;
  end if;
  if operation='search' then ceiling:=10;
  elsif operation='friend_request' then ceiling:=10; limit_seconds:=3600;
  elsif operation in ('invite','interaction') then ceiling:=8;
  elsif operation='device_create' then ceiling:=10;
  elsif operation in ('purchase','purchase_confirm','purchase_cancel') then ceiling:=30;
  end if;
  begin
    perform co_study.throttle(uid::text||':'||operation,limit_seconds,ceiling);
  exception when sqlstate 'P0001' then
    return jsonb_build_object('error','RATE_LIMITED','retry_after_seconds',limit_seconds);
  end;
  begin
    if operation in ('purchase','purchase_confirm','purchase_cancel','purchase_get') then
      answer:=co_study.scene_purchase(uid,auth_session,operation,args);
    else
      answer:=co_study.command(uid,auth_session,operation,args);
    end if;
  exception when sqlstate 'P0001' then
    return jsonb_build_object('error',sqlerrm)
      || case when sqlerrm='INTERACTION_COOLDOWN' then '{"retry_after_seconds":10}'::jsonb else '{}'::jsonb end;
  end;
  if operation='me' then
    answer:=jsonb_set(answer,'{features,scene_purchase}',
      to_jsonb((select scene_purchase_enabled from co_study.settings)),true);
  end if;
  if request_key is not null then
    insert into co_study.idempotency(user_id,operation,key,fingerprint,response)
    values(uid,operation,request_key,signature,coalesce(answer,'null'));
  end if;
  return jsonb_build_object('data',answer);
end $$;

revoke all on function public.co_study_api(uuid,uuid,text,jsonb,uuid) from public, anon, authenticated;
grant execute on function public.co_study_api(uuid,uuid,text,jsonb,uuid) to service_role;
