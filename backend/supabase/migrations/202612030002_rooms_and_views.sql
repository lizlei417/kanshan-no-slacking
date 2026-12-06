alter table co_study.devices add column offline_processed_at timestamptz;

create function co_study.notify_presence(uid uuid) returns void language sql set search_path='' as $$
  select co_study.emit(array(
    select case when low=uid then high else low end from co_study.friendships where uid in(low,high)
  ),'friend.presence_updated');
$$;

create function co_study.end_room(rid uuid) returns void language plpgsql set search_path='' as $$
declare updated co_study.rooms%rowtype; invite co_study.invites%rowtype;
begin
  update co_study.rooms set status='closed',version=version+1,closed_at=now()
    where id=rid and status<>'closed' returning * into updated;
  if not found then return; end if;
  perform co_study.emit(array(select user_id from co_study.members where room_id=rid and left_at is null),
    'room.closed','{}',rid,updated.version);
  update co_study.members set left_at=now(),focus=null where room_id=rid and left_at is null;
  for invite in update co_study.invites set status='canceled' where room_id=rid and status='pending' returning * loop
    perform co_study.emit(array[invite.creator_id,invite.recipient_id],'room.invite_updated');
  end loop;
end $$;

create function co_study.leave_seat(rid uuid,uid uuid) returns void language plpgsql set search_path='' as $$
declare r co_study.rooms%rowtype;
begin
  select * into r from co_study.rooms where id=rid and status<>'closed';
  if not found then return; end if;
  if r.host_id=uid then perform co_study.end_room(rid); return; end if;
  update co_study.members set left_at=now(),focus=null where room_id=rid and user_id=uid and left_at is null;
  if not found then return; end if;
  update co_study.rooms set status='waiting',version=version+1,expires_at=now()+interval '30 minutes'
    where id=rid returning * into r;
  perform co_study.emit(array[r.host_id,uid],'room.members_updated','{}',rid,r.version);
end $$;

create function co_study.sweep() returns void language plpgsql set search_path='' as $$
declare m record; inv record; req record;
begin
  for m in select distinct user_id from co_study.devices
    where offline_processed_at is null and (revoked_at is not null or lease_expires_at<=now()) loop
    update co_study.devices set offline_processed_at=now()
      where user_id=m.user_id and offline_processed_at is null and (revoked_at is not null or lease_expires_at<=now());
    if not co_study.online(m.user_id) then perform co_study.notify_presence(m.user_id); end if;
  end loop;
  for m in select id from co_study.rooms where status='waiting' and expires_at<=now()
    and not exists(select 1 from co_study.invites where room_id=rooms.id and status='pending' and expires_at>now()) loop
    perform co_study.end_room(m.id);
  end loop;
  for m in select room_id,user_id from co_study.members where left_at is null and reconnect_until<=now() order by seat loop
    perform co_study.leave_seat(m.room_id,m.user_id);
  end loop;
  for inv in update co_study.invites set status='expired' where status='pending' and expires_at<=now() returning * loop
    perform co_study.emit(array[inv.creator_id,inv.recipient_id],'room.invite_updated');
  end loop;
  for req in update co_study.friend_requests set status='expired',updated_at=now()
    where status='pending' and expires_at<=now() returning * loop
    perform co_study.emit(array[req.from_id,req.to_id],'friend.request_updated');
  end loop;
end $$;

create function co_study.safe_focus(f jsonb, device_online boolean) returns jsonb language sql stable set search_path='' as $$
  select case when f is not null and not device_online then jsonb_set(f,'{advancing}','false') else f end;
$$;

create function co_study.room_view(rid uuid,uid uuid, auth_session uuid) returns jsonb
language sql stable set search_path='' as $$
  select case when not exists(select 1 from co_study.members m join co_study.devices d on d.id=m.device_id
    where m.room_id=r.id and m.user_id=uid and m.left_at is null and d.auth_session_id=auth_session)
    then jsonb_build_object('room_id',r.id,'status',r.status,'controlled_elsewhere',true)
    else jsonb_build_object('room_id',r.id,'status',r.status,'room_version',r.version,'host_user_id',r.host_id,
    'scene_id',r.scene_id,'min_asset_version',s.min_asset_version,'seats',
    (select jsonb_agg(jsonb_build_object('seat_index',n,'member',case when m.user_id is null then null else
        jsonb_build_object('user_id',m.user_id,'nickname',u.nickname,
          'presence',case when d.lease_expires_at>now() and d.revoked_at is null then 'online' else 'offline' end,
          'connection',case when d.lease_expires_at>now() and d.revoked_at is null then 'connected' else 'reconnecting' end,
          'focus',co_study.safe_focus(m.focus,d.lease_expires_at>now() and d.revoked_at is null))
        || case when m.user_id=uid and d.auth_session_id=auth_session then
          jsonb_build_object('generation',m.generation,'reconnect_until',m.reconnect_until,'device_session_id',d.id)
          else '{}'::jsonb end end) order by n)
      from generate_series(0,1) n
      left join co_study.members m on m.room_id=r.id and m.seat=n and m.left_at is null
      left join co_study.users u on u.user_id=m.user_id left join co_study.devices d on d.id=m.device_id)) end
  from co_study.rooms r join co_study.scenes s on s.scene_id=r.scene_id
  where r.id=rid and r.status<>'closed'
    and exists(select 1 from co_study.members m where m.room_id=rid and m.user_id=uid and m.left_at is null);
$$;

create function co_study.friend_views(uid uuid, after_id uuid, page_size int) returns jsonb
language sql stable set search_path='' as $$
  select coalesce(jsonb_agg(co_study.display(p.peer) || jsonb_build_object('presence',
    case when co_study.online(p.peer) then 'online' else 'offline' end,'phase',
    case when co_study.online(p.peer) then coalesce(
      (select m.focus->>'phase' from co_study.members m join co_study.devices d on d.id=m.device_id
       where m.user_id=p.peer and m.left_at is null and d.revoked_at is null and d.lease_expires_at>now()),
      (select d.focus->>'phase' from co_study.devices d where d.user_id=p.peer and d.revoked_at is null
       and d.lease_expires_at>now() and d.focus is not null order by d.last_sample_at desc limit 1),'ready')
    else null end) order by p.peer),'[]')
  from (select peer from (
    select high peer from co_study.friendships where low=uid union all
    select low from co_study.friendships where high=uid
  ) f where after_id is null or peer>after_id order by peer limit page_size) p;
$$;

create function co_study.scene_view(uid uuid) returns jsonb language sql stable set search_path='' as $$
  select jsonb_build_object('items',jsonb_agg(jsonb_build_object('scene_id',s.scene_id,'title',s.title,
    'candidate_price',s.candidate_price,'is_free',s.is_free,'min_asset_version',s.min_asset_version,
    'purchase_enabled',false) order by s.candidate_price),
    'owned_scene_ids',coalesce((select jsonb_agg(e.scene_id order by e.scene_id) from co_study.scene_entitlements e where e.user_id=uid),'[]'))
  from co_study.scenes s;
$$;

create function co_study.allowed_scene(scene text,uid uuid,asset_version text) returns void
language plpgsql set search_path='' as $$
declare s co_study.scenes%rowtype;
begin
  select * into s from co_study.scenes where scene_id=scene;
  if not found or (not s.is_free and not exists(select 1 from co_study.scene_entitlements e where e.user_id=uid and e.scene_id=scene)) then
    perform co_study.fail('SCENE_UNAVAILABLE');
  end if;
  if string_to_array(split_part(asset_version,'-',1),'.')::int[] <
    string_to_array(s.min_asset_version,'.')::int[] then perform co_study.fail('ASSET_UNSUPPORTED'); end if;
end $$;

create function co_study.sync_events(uid uuid,auth_session uuid,after_pos bigint,page_size int) returns jsonb
language plpgsql stable set search_path='' as $$
declare items jsonb; next_pos bigint; high bigint; floor_pos bigint;
begin
  select cursor into high from co_study.users where user_id=uid;
  select coalesce(min(cursor)-1,high) into floor_pos from co_study.events
    where user_id=uid and occurred_at>now()-interval '24 hours';
  if after_pos<floor_pos or after_pos>high then perform co_study.fail('CURSOR_EXPIRED'); end if;
  with page as (select * from co_study.events where user_id=uid and cursor>after_pos order by cursor limit page_size)
  select coalesce(jsonb_agg(body order by cursor) filter(where expires_at>now() and
    (peer_id is null or co_study.friends(uid,peer_id)) and
    (body->>'type' not in ('interaction.sent','focus.updated') or
      exists(select 1 from co_study.members m join co_study.devices d on d.id=m.device_id
        where m.user_id=uid and m.room_id=page.room_id and m.left_at is null and d.auth_session_id=auth_session)
      and (peer_id is null or exists(select 1 from co_study.members m
        where m.user_id=page.peer_id and m.room_id=page.room_id and m.left_at is null)))), '[]'),
    coalesce(max(cursor),high)
  into items,next_pos from page;
  return jsonb_build_object('events',items,'next_cursor',next_pos,'has_more',next_pos<high);
end $$;

-- Schedule this every minute in staging. Request-time sweeps make expiry authoritative even between jobs.
create function public.co_study_maintenance() returns void language plpgsql security definer set search_path='' as $$
begin
  perform pg_advisory_xact_lock(17007);
  perform co_study.sweep();
  delete from co_study.events where occurred_at<=now()-interval '24 hours';
  delete from co_study.idempotency where expires_at<=now();
  delete from co_study.rate_limits where window_start<=now()-interval '24 hours';
  delete from co_study.invites where status<>'pending' and expires_at<=now()-interval '7 days';
  delete from co_study.friend_requests where status<>'pending' and updated_at<=now()-interval '7 days';
  delete from co_study.members m using co_study.rooms r where m.room_id=r.id and r.closed_at<=now()-interval '7 days';
  delete from co_study.rooms where closed_at<=now()-interval '7 days';
  delete from co_study.devices d where lease_expires_at<=now()-interval '7 days'
    and not exists(select 1 from co_study.members m where m.device_id=d.id);
end $$;
revoke all on function public.co_study_maintenance() from public,anon,authenticated;
grant execute on function public.co_study_maintenance() to service_role;
