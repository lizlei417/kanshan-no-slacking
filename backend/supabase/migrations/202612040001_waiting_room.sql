-- Keep the remaining seat and its focus sample when either participant leaves.
create or replace function co_study.leave_seat(rid uuid, uid uuid) returns void
language plpgsql set search_path='' as $$
declare
  r co_study.rooms%rowtype;
  remaining uuid;
begin
  select * into r from co_study.rooms where id=rid and status<>'closed';
  if not found or not exists(select 1 from co_study.members where room_id=rid and user_id=uid and left_at is null) then return; end if;
  select user_id into remaining from co_study.members
    where room_id=rid and left_at is null and user_id<>uid and reconnect_until>now();
  if remaining is null then
    perform co_study.end_room(rid);
    return;
  end if;
  update co_study.members set left_at=now(),focus=null where room_id=rid and user_id=uid and left_at is null;
  if not found then return; end if;
  update co_study.rooms
    set host_id=remaining,
        scene_id=case when r.host_id<>uid or r.scene_id='scene.mountain_study' or exists(
          select 1 from co_study.scene_entitlements where user_id=remaining and scene_id=r.scene_id
        ) then r.scene_id else 'scene.mountain_study' end,
        status='waiting',version=version+1,expires_at=now()+interval '30 minutes'
    where id=rid returning * into r;
  perform co_study.emit(array[remaining,uid],'room.members_updated','{}',rid,r.version);
end $$;

create function co_study.notify_membership() returns trigger language plpgsql set search_path='' as $$
begin
  if TG_OP='INSERT' or (old.left_at is null) <> (new.left_at is null) then
    perform co_study.notify_presence(new.user_id);
  end if;
  return new;
end $$;

create trigger co_study_membership_changed after insert or update of left_at on co_study.members
for each row execute function co_study.notify_membership();

create or replace function co_study.friend_views(uid uuid, after_id uuid, page_size int) returns jsonb
language sql stable set search_path='' as $$
  select coalesce(jsonb_agg(co_study.display(p.peer) || jsonb_build_object('presence',
    case when co_study.online(p.peer) then 'online' else 'offline' end,
    'in_room',exists(select 1 from co_study.members occupied where occupied.user_id=p.peer and occupied.left_at is null),
    'phase',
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

-- Version 1 RPC replacement keeps pre-existing callers and write checks intact.
create or replace function co_study.command(uid uuid, session_id uuid, op text, a jsonb)
returns jsonb language plpgsql set search_path='' as $$
declare
  target uuid:=(a->>'target')::uuid; object_id uuid:=(a->>'id')::uuid;
  device_id uuid:=(a->>'device_session_id')::uuid; room_id uuid;
  page_size int:=coalesce((a->>'limit')::int,20); after_id uuid:=(a->>'cursor')::uuid;
  r co_study.rooms%rowtype; m co_study.members%rowtype; peer co_study.members%rowtype;
  d co_study.devices%rowtype; req co_study.friend_requests%rowtype; inv co_study.invites%rowtype;
  cfg co_study.settings%rowtype; result jsonb; sample jsonb; peers uuid[];
  old_online boolean; content text:=a->>'content_id'; category text:=a->>'kind'; scene text:=a->>'scene_id';
  event_uuid uuid; since timestamptz;
begin
  select * into cfg from co_study.settings;
  select mm.room_id into room_id from co_study.members mm where mm.user_id=uid and mm.left_at is null;
  if device_id is not null then
    select * into d from co_study.devices where id=device_id and user_id=uid and auth_session_id=session_id and revoked_at is null;
    if not found then perform co_study.fail('DEVICE_NOT_CONTROLLER'); end if;
  end if;

  case op
  when 'me' then
    return co_study.display(uid)||jsonb_build_object('features',jsonb_build_object('scene_purchase',false,'zhihu_link',false),
      'heartbeat_seconds',cfg.heartbeat_seconds,'online_lease_seconds',cfg.online_seconds,'reconnect_seconds',cfg.reconnect_seconds,
      'invite_seconds',cfg.invitation_seconds);
  when 'zhihu_link', 'purchase', 'purchase_get' then perform co_study.fail('FEATURE_DISABLED');
  when 'scenes' then return co_study.scene_view(uid);
  when 'sync' then return co_study.sync_events(uid,session_id,(a->>'after')::bigint,page_size);
  when 'bootstrap' then
    return jsonb_build_object('cursor',(select cursor from co_study.users where user_id=uid),
      'room',co_study.room_view(room_id,uid,session_id),'friends',co_study.friend_views(uid,null,200),
      'friend_requests',coalesce((select jsonb_agg(to_jsonb(fr)-'low'-'high'||jsonb_build_object('requester',co_study.display(fr.from_id),'recipient',co_study.display(fr.to_id))) from co_study.friend_requests fr
        where uid in(fr.from_id,fr.to_id) and fr.status='pending'),'[]'),
      'room_invites',coalesce((select jsonb_agg(to_jsonb(i)||jsonb_build_object('creator',co_study.display(i.creator_id)))
        from co_study.invites i where (uid in(i.creator_id,i.recipient_id) and i.status='pending')
           or (i.creator_id=uid and i.expires_at>now()-interval '1 minute')),'[]'));
  when 'search' then
    return coalesce((select jsonb_agg(co_study.display(u.user_id) order by u.user_id) from
      (select user_id from co_study.users where user_id<>uid and (after_id is null or user_id>after_id)
        and case when a->>'by'='code' then friend_code=upper(trim(a->>'q')) or user_id::text=lower(trim(a->>'q'))
        else nickname_norm=lower(normalize(trim(a->>'q'),NFKC)) end order by user_id limit page_size) u),'[]');
  when 'friends' then return co_study.friend_views(uid,after_id,page_size);
  when 'friend_requests' then
    return coalesce((select jsonb_agg(to_jsonb(fr)-'low'-'high'||jsonb_build_object('requester',co_study.display(fr.from_id),'recipient',co_study.display(fr.to_id)) order by fr.id) from
      (select * from co_study.friend_requests f where
        case when a->>'box'='incoming' then to_id=uid else from_id=uid end
        and (after_id is null or f.id>after_id) order by f.id limit page_size) fr),'[]');
  when 'invites' then
    return coalesce((select jsonb_agg(to_jsonb(invitation)||jsonb_build_object('creator',co_study.display(invitation.creator_id)) order by invitation.id)
      from (select * from co_study.invites i where uid in(i.creator_id,i.recipient_id)
        and (after_id is null or i.id>after_id) order by i.id limit page_size) invitation),'[]');
  when 'room_current' then return co_study.room_view(room_id,uid,session_id);
  when 'room_get' then
    result:=co_study.room_view(object_id,uid,session_id);
    if result is null then perform co_study.fail('NOT_MEMBER'); end if;
    return result;
  when 'friend_request' then
    if target=uid or not exists(select 1 from co_study.users u where u.user_id=target) then perform co_study.fail('INVALID_INPUT'); end if;
    if co_study.friends(uid,target) then return jsonb_build_object('status','accepted'); end if;
    select * into req from co_study.friend_requests where low=least(uid,target) and high=greatest(uid,target) and status='pending';
    if found then
      if req.from_id<>uid then perform co_study.fail('INCOMING_REQUEST_EXISTS'); end if;
      return to_jsonb(req)-'low'-'high';
    end if;
    if exists(select 1 from co_study.friend_requests where from_id=uid and to_id=target and
      status='rejected' and updated_at>now()-interval '24 hours') then perform co_study.fail('REQUEST_COOLDOWN'); end if;
    if (select count(*) from co_study.friend_requests where status='pending' and from_id=uid)>=50
      or (select count(*) from co_study.friend_requests where status='pending' and to_id=target)>=50 then
      perform co_study.fail('REQUEST_LIMIT'); end if;
    insert into co_study.friend_requests(from_id,to_id,expires_at) values(uid,target,now()+interval '7 days') returning * into req;
    perform co_study.emit(array[uid,target],'friend.request_updated');
    return to_jsonb(req)-'low'-'high';
  when 'friend_decision' then
    select * into req from co_study.friend_requests where id=object_id and to_id=uid;
    if not found then perform co_study.fail('NOT_FOUND'); end if;
    if req.status<>'pending' then perform co_study.fail('REQUEST_HANDLED'); end if;
    if a->>'decision'='accept' then
      if (select count(*) from co_study.friendships where uid in(low,high))>=200
        or (select count(*) from co_study.friendships where req.from_id in(low,high))>=200 then perform co_study.fail('FRIEND_LIMIT'); end if;
      insert into co_study.friendships(low,high) values(req.low,req.high) on conflict do nothing;
      perform co_study.emit(array[req.from_id,uid],'friend.relationship_updated');
    end if;
    update co_study.friend_requests set status=case a->>'decision' when 'accept' then 'accepted' else 'rejected' end,
      updated_at=now() where id=req.id returning * into req;
    perform co_study.emit(array[req.from_id,uid],'friend.request_updated');
    return to_jsonb(req)-'low'-'high';
  when 'friend_delete' then
    target:=object_id;
    delete from co_study.friendships where low=least(uid,target) and high=greatest(uid,target);
    if found then
      for r in select rr.* from co_study.rooms rr where rr.status<>'closed' and
        (select count(*) from co_study.members mm where mm.room_id=rr.id and mm.left_at is null and mm.user_id in(uid,target))=2 loop
        perform co_study.end_room(r.id);
      end loop;
      update co_study.invites set status='canceled' where status='pending' and least(creator_id,recipient_id)=least(uid,target)
        and greatest(creator_id,recipient_id)=greatest(uid,target);
      perform co_study.emit(array[uid,target],'friend.relationship_updated');
      perform co_study.emit(array[uid,target],'room.invite_updated');
    end if;
    return jsonb_build_object('deleted',true);
  when 'device_create' then
    old_online:=co_study.online(uid);
    if (select count(*) from co_study.devices where user_id=uid and revoked_at is null and lease_expires_at>now())>=5 then
      perform co_study.fail('DEVICE_LIMIT');
    end if;
    insert into co_study.devices(user_id,auth_session_id,lease_expires_at) values(uid,session_id,now()+make_interval(secs=>cfg.online_seconds))
      returning * into d;
    if not old_online then perform co_study.notify_presence(uid); end if;
    return jsonb_build_object('device_session_id',d.id,'lease_expires_at',d.lease_expires_at);
  when 'logout' then
    for m in select mm.* from co_study.members mm join co_study.devices dd on dd.id=mm.device_id
      where mm.user_id=uid and dd.auth_session_id=session_id and mm.left_at is null loop
      perform co_study.leave_seat(m.room_id,uid);
    end loop;
    update co_study.devices set revoked_at=now() where user_id=uid and auth_session_id=session_id and revoked_at is null;
    perform co_study.notify_presence(uid);
    return jsonb_build_object('logged_out',true);
  when 'heartbeat' then
    if a ? 'room_id' then
      select * into m from co_study.members mm where mm.room_id=(a->>'room_id')::uuid and mm.user_id=uid and mm.left_at is null;
      if not found or m.device_id<>d.id or m.generation<>(a->>'generation')::int then perform co_study.fail('DEVICE_NOT_CONTROLLER'); end if;
      if d.lease_expires_at<=now() then perform co_study.fail('RESUME_REQUIRED'); end if;
      update co_study.members mm set reconnect_until=now()+make_interval(secs=>cfg.reconnect_seconds)
        where mm.room_id=m.room_id and mm.user_id=uid;
      update co_study.rooms set expires_at=now()+interval '30 minutes' where id=m.room_id and status='waiting';
    end if;
    old_online:=co_study.online(uid);
    update co_study.devices set lease_expires_at=now()+make_interval(secs=>cfg.online_seconds),offline_processed_at=null
      where id=d.id returning * into d;
    if not old_online then perform co_study.notify_presence(uid); end if;
    return jsonb_build_object('device_session_id',d.id,'lease_expires_at',d.lease_expires_at);
  when 'room_create' then
    if room_id is not null then perform co_study.fail('ALREADY_IN_ROOM'); end if;
    if d.lease_expires_at<=now() then perform co_study.fail('OFFLINE'); end if;
    perform co_study.allowed_scene(scene,uid,a->>'asset_version');
    insert into co_study.rooms(host_id,scene_id,status,expires_at) values(uid,scene,'waiting',now()+interval '30 minutes') returning * into r;
    insert into co_study.members(room_id,user_id,seat,device_id,reconnect_until)
      values(r.id,uid,0,d.id,now()+make_interval(secs=>cfg.reconnect_seconds));
    perform co_study.emit(array[uid],'room.members_updated','{}',r.id,r.version);
    return co_study.room_view(r.id,uid,session_id);
  when 'invite' then
    select * into r from co_study.rooms where id=object_id and status<>'closed' and host_id=uid and id=room_id;
    if not found then perform co_study.fail('NOT_MEMBER'); end if;
    if not exists(select 1 from co_study.members mm join co_study.devices dd on dd.id=mm.device_id
      where mm.room_id=r.id and mm.user_id=uid and dd.auth_session_id=session_id and dd.lease_expires_at>now() and dd.revoked_at is null) then
      perform co_study.fail('DEVICE_NOT_CONTROLLER');
    end if;
    if not co_study.friends(uid,target) then perform co_study.fail('NOT_FRIEND'); end if;
    if r.status='active' then perform co_study.fail('ROOM_FULL'); end if;
    select * into inv from co_study.invites i where i.room_id=r.id and i.status='pending';
    if found then
      if inv.recipient_id<>target then perform co_study.fail('INVITE_PENDING'); end if;
      return to_jsonb(inv);
    end if;
    if not co_study.online(target) then perform co_study.fail('OFFLINE'); end if;
    if exists(select 1 from co_study.members where user_id=target and left_at is null) then perform co_study.fail('ALREADY_IN_ROOM'); end if;
    if (select count(*) from co_study.invites where recipient_id=target and status='pending')>=50 then perform co_study.fail('INVITE_PENDING'); end if;
    insert into co_study.invites(room_id,creator_id,recipient_id,expires_at)
      values(r.id,uid,target,now()+make_interval(secs=>cfg.invitation_seconds)) returning * into inv;
    perform co_study.emit(array[uid,target],'room.invite_updated');
    return to_jsonb(inv);
  when 'invite_decision' then
    select * into inv from co_study.invites where id=object_id and recipient_id=uid;
    if not found then perform co_study.fail('NOT_FOUND'); end if;
    if inv.expires_at<=now() then perform co_study.fail('INVITE_EXPIRED'); end if;
    if inv.status<>'pending' then perform co_study.fail('INVITE_HANDLED'); end if;
    if not co_study.friends(uid,inv.creator_id) then perform co_study.fail('NOT_FRIEND'); end if;
    if a->>'decision'='reject' then
      update co_study.invites set status='rejected' where id=object_id returning * into inv;
      perform co_study.emit(array[uid,inv.creator_id],'room.invite_updated');
      return to_jsonb(inv);
    end if;
    if room_id is not null then perform co_study.fail('ALREADY_IN_ROOM'); end if;
    if d.lease_expires_at<=now() then perform co_study.fail('OFFLINE'); end if;
    select * into r from co_study.rooms where id=inv.room_id and status<>'closed';
    if not found then perform co_study.fail('INVITE_HANDLED'); end if;
    if r.status='active' then perform co_study.fail('ROOM_FULL'); end if;
    if not exists(select 1 from co_study.members mm join co_study.devices dd on dd.id=mm.device_id
      where mm.room_id=r.id and mm.user_id=r.host_id and mm.left_at is null and dd.lease_expires_at>now() and dd.revoked_at is null) then
      perform co_study.fail('OFFLINE');
    end if;
    perform co_study.allowed_scene(r.scene_id,r.host_id,a->>'asset_version');
    insert into co_study.members as seats(room_id,user_id,seat,device_id,reconnect_until)
      select r.id,uid,1-host.seat,d.id,now()+make_interval(secs=>cfg.reconnect_seconds)
      from co_study.members host where host.room_id=r.id and host.user_id=r.host_id and host.left_at is null
      on conflict on constraint members_pkey do update set left_at=null,focus=null,device_id=excluded.device_id,
        seat=excluded.seat,generation=seats.generation+1,reconnect_until=excluded.reconnect_until,joined_at=now();
    update co_study.invites set status='accepted' where id=object_id;
    update co_study.rooms set status='active',version=version+1 where id=r.id returning * into r;
    perform co_study.emit(array[uid,r.host_id],'room.invite_updated');
    perform co_study.emit(array[uid,r.host_id],'room.members_updated','{}',r.id,r.version);
    return co_study.room_view(r.id,uid,session_id);
  when 'room_leave','room_resume','room_scene','room_focus','interaction' then
    select * into m from co_study.members mm where mm.room_id=object_id and mm.user_id=uid and mm.left_at is null;
    if not found then
      if op='room_leave' then return jsonb_build_object('left',true); end if;
      perform co_study.fail('NOT_MEMBER');
    end if;
    if m.device_id<>d.id or (a->>'generation')::int<>m.generation then perform co_study.fail('DEVICE_NOT_CONTROLLER'); end if;
    select * into r from co_study.rooms where id=object_id;
    select array_agg(mm.user_id) into peers from co_study.members mm where mm.room_id=r.id and mm.left_at is null;
    if op='room_leave' then
      perform co_study.leave_seat(r.id,uid);
      return jsonb_build_object('left',true);
    end if;
    if op='room_resume' then
      old_online:=co_study.online(uid);
      update co_study.devices set lease_expires_at=now()+make_interval(secs=>cfg.online_seconds),offline_processed_at=null,
        focus=null,last_sample_at=null where id=d.id;
      update co_study.members mm set focus=case when m.focus is not null then jsonb_set(m.focus,'{advancing}','false') end,
        reconnect_until=now()+make_interval(secs=>cfg.reconnect_seconds) where mm.room_id=r.id and mm.user_id=uid;
      perform co_study.emit(peers,'room.members_updated','{}',r.id,r.version);
      if not old_online then perform co_study.notify_presence(uid); end if;
      return co_study.room_view(r.id,uid,session_id);
    end if;
    if d.lease_expires_at<=now() then perform co_study.fail('RESUME_REQUIRED'); end if;
    if op='room_scene' then
      if uid<>r.host_id then perform co_study.fail('NOT_HOST'); end if;
      if (a->>'expected_version')::int<>r.version then perform co_study.fail('STALE_VERSION'); end if;
      perform co_study.allowed_scene(scene,uid,a->>'asset_version');
      update co_study.rooms set scene_id=scene,version=version+1 where id=r.id returning * into r;
      perform co_study.emit(peers,'room.scene_updated','{}',r.id,r.version);
      return co_study.room_view(r.id,uid,session_id);
    end if;
    if op='room_focus' then
      if coalesce((m.focus->>'seq')::bigint,0)>=(a->>'seq')::bigint
        or (m.focus->>'focus_epoch'=a->>'focus_epoch' and (m.focus->>'elapsed_seconds')::int>(a->>'elapsed_seconds')::int) then
        perform co_study.fail('STALE_FOCUS');
      end if;
      sample:=jsonb_build_object('generation',m.generation,'seq',a->'seq','focus_epoch',a->'focus_epoch','phase',a->'phase',
        'quality',a->'quality','elapsed_seconds',a->'elapsed_seconds','advancing',a->'advancing','sampled_at',now())
        || case when a ? 'animation_id' then jsonb_build_object('animation_id',a->'animation_id') else '{}' end
        || case when a ? 'activity' then jsonb_build_object('activity',a->'activity') else '{}' end;
      update co_study.members mm set focus=sample where mm.room_id=r.id and mm.user_id=uid;
      foreach target in array peers loop
        perform co_study.emit(array[target],'focus.updated',jsonb_build_object('user_id',uid,'focus',sample),r.id,r.version,
          case when target<>uid then uid end);
      end loop;
      perform co_study.notify_presence(uid);
      return sample;
    end if;
    select * into peer from co_study.members mm where mm.room_id=r.id and mm.user_id=target and mm.user_id<>uid and mm.left_at is null;
    if not found or not co_study.friends(uid,target) then perform co_study.fail('NOT_MEMBER'); end if;
    if not exists(select 1 from co_study.devices dd where dd.id=peer.device_id and dd.revoked_at is null and dd.lease_expires_at>now()) then
      perform co_study.fail('OFFLINE');
    end if;
    if category='poke' then
      content:=case when peer.focus->>'phase' in ('distracted','warning') then 'poke.nudge' else 'poke.greet' end;
    end if;
    select max(occurred_at) into since from co_study.events e where e.user_id=uid and e.body->>'type'='interaction.sent'
      and e.body->'data'->>'sender_user_id'=uid::text;
    if since>now()-interval '3 seconds' then perform co_study.fail('INTERACTION_COOLDOWN'); end if;
    if category='poke' and exists(select 1 from co_study.events e where e.user_id=uid and e.body->>'type'='interaction.sent'
      and e.occurred_at>now()-interval '10 seconds' and e.body->'data'->>'kind'='poke'
      and e.body->'data'->>'sender_user_id'=uid::text and e.body->'data'->>'target_user_id'=target::text) then
      perform co_study.fail('INTERACTION_COOLDOWN');
    end if;
    sample:=jsonb_build_object('sender_user_id',uid,'target_user_id',target,'kind',category,'content_id',content);
    -- Separate recipient rows share the same event id; authorize replay against the other member.
    event_uuid:=co_study.emit(array[uid,target],'interaction.sent',sample,r.id,r.version,null,interval '8 seconds');
    update co_study.events set peer_id=case when user_id=uid then target else uid end where event_id=event_uuid and user_id in(uid,target);
    return jsonb_build_object('event_id',event_uuid,'expires_at',now()+interval '8 seconds');
  when 'presence_focus' then
    if d.lease_expires_at<=now() then perform co_study.fail('OFFLINE'); end if;
    if coalesce((d.focus->>'seq')::bigint,0)>=(a->>'seq')::bigint then perform co_study.fail('STALE_FOCUS'); end if;
    sample:=jsonb_build_object('seq',a->'seq','phase',a->'phase','quality',a->'quality');
    update co_study.devices set focus=sample,last_sample_at=now() where id=d.id;
    perform co_study.notify_presence(uid);
    return sample;
  else perform co_study.fail('NOT_FOUND');
  end case;
  return null;
end $$;
