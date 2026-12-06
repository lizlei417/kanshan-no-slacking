import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import { randomUUID } from "node:crypto";
import test from "node:test";
import { PGlite } from "@electric-sql/pglite";

test("PostgreSQL co-study lifecycle and access gates", async (t) => {
  const db = new PGlite();
  t.after(() => db.close());
  // Only Supabase-owned Auth/Realtime/cron boundaries are stubbed. All product SQL is real.
  await db.exec(`
    create role anon; create role authenticated; create role service_role;
    create schema auth;
    create table auth.users(id uuid primary key,email text);
    create table auth.sessions(id uuid primary key,user_id uuid not null,not_after timestamptz);
    create function auth.uid() returns uuid language sql as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
    create function auth.jwt() returns jsonb language sql as $$ select coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb,'{}') $$;
    create schema realtime;
    create table realtime.messages(topic text, extension text,payload jsonb, event text, private boolean);
    alter table realtime.messages enable row level security;
    create function realtime.topic() returns text language sql as $$ select current_setting('realtime.topic',true) $$;
    create function realtime.send(payload jsonb,event text,topic text,private boolean) returns void
    language sql as $$ insert into realtime.messages values(topic,'broadcast',payload,event,private) $$;
    grant usage on schema auth,realtime to authenticated;
    grant select,insert on realtime.messages to authenticated;
  `);
  for (const migration of (await readdir("supabase/migrations")).sort()) {
    let sql = await readFile("supabase/migrations/" + migration, "utf8");
    sql = sql.split("create extension if not exists pg_cron")[0];
    await db.exec(sql);
  }
  async function account(name, alias = null) {
    const subject = randomUUID(), session = randomUUID();
    await db.query("insert into auth.users values($1,$2)", [subject, name+"@example.invalid"]);
    await db.query("insert into auth.sessions values($1,$2,null)", [session,subject]);
    const { rows: [{ id }] } = await db.query("select public.co_study_provision($1,$2,$3) id",[subject,name,alias]);
    return { subject, session, id };
  }
  const zhihuAuth = randomUUID();
  await db.query("insert into auth.users values($1,$2)", [zhihuAuth, "zhihu-test@accounts.kanshan.invalid"]);
  const bind = (auth, subject) => db.query(
    "select public.co_study_bind_zhihu($1,$2,'知乎测试用户') as id", [auth, subject]
  );
  const firstIdentity = await bind(zhihuAuth, "provider-subject-for-test");
  assert.deepEqual(await bind(zhihuAuth, "provider-subject-for-test"), firstIdentity);
  const productID = firstIdentity.rows[0].id;
  const profile = async () => (await db.query("select co_study.display($1) as result", [productID])).rows[0].result;
  const friendCode = (await profile()).friend_code;
  const bindAvatar = avatar => db.query(
    "select public.co_study_bind_zhihu_profile($1,$2,'知乎测试用户',$3) as id",
    [zhihuAuth, "provider-subject-for-test", avatar]
  );
  const avatar = "https://pic1.zhimg.com/avatar.jpg";
  assert.deepEqual(await bindAvatar(avatar), firstIdentity);
  assert.equal((await profile()).avatar_url, avatar);
  assert.equal((await profile()).friend_code, friendCode);
  await bindAvatar("https://pic1.zhimg.com.attacker.example/avatar.jpg");
  assert.equal((await profile()).avatar_url, avatar);
  assert.equal((await db.query(
    "select has_function_privilege('authenticated','public.co_study_bind_zhihu_profile(uuid,text,text,text)','execute') as allowed"
  )).rows[0].allowed, false);
  const secondAuth = randomUUID();
  await db.query("insert into auth.users values($1,$2)", [secondAuth, "second-zhihu-test@accounts.kanshan.invalid"]);
  await assert.rejects(bind(secondAuth, "provider-subject-for-test"), /provider identity mismatch/);
  assert.notEqual((await bind(secondAuth, "other-subject")).rows[0].id, firstIdentity.rows[0].id);
  assert.equal((await db.query(
    "select has_function_privilege('anon','public.co_study_bind_zhihu(uuid,text,text)','execute') as allowed"
  )).rows[0].allowed, false);

  await t.test("account save isolates identities and serializes device writes", async () => {
    const session = randomUUID(), secondSession = randomUUID();
    await db.query("insert into auth.sessions values($1,$2,null),($3,$4,null)", [session, zhihuAuth, secondSession, secondAuth]);
    const mac = randomUUID(), otherMac = randomUUID(), write = randomUUID();
    const snapshot = {version: 1, economy: "ZWNvbm9teQ==", collection: "Y29sbGVjdGlvbg=="};
    async function save(subject, sid, operation, device, expected = null, writeId = null, payload = null) {
      await db.query("select set_config('request.jwt.claim.sub',$1,false), set_config('request.jwt.claims',$2,false)",
        [subject, JSON.stringify({session_id:sid})]);
      await db.exec("set role authenticated");
      try {
        const {rows:[{result}]} = await db.query(
          "select public.co_study_account_save($1,$2,$3,$4,$5) result",
          [operation,device,expected,writeId,payload]);
        return result;
      } finally {
        await db.exec("reset role");
      }
    }
    assert.equal((await db.query(
      "select has_function_privilege('anon','public.co_study_account_save(text,uuid,bigint,uuid,jsonb)','execute') as allowed"
    )).rows[0].allowed, false);
    assert.deepEqual(await save(zhihuAuth, secondSession,"acquire",mac), {error:"UNAUTHENTICATED"});
    assert.deepEqual(await save(zhihuAuth, session,"acquire",mac), {revision:0,snapshot:null});
    assert.deepEqual(await save(zhihuAuth, session,"write",mac,0,write,snapshot), {revision:1});
    assert.deepEqual(await save(zhihuAuth, session,"write",mac,0,write,snapshot), {revision:1});
    assert.deepEqual(await save(zhihuAuth, session,"write",mac,0,write,{...snapshot,theme:"blue"}), {error:"IDEMPOTENCY_MISMATCH"});
    assert.deepEqual(await save(zhihuAuth, session,"acquire",otherMac), {error:"SAVE_IN_USE"});
    assert.deepEqual(await save(secondAuth, secondSession,"acquire",mac), {revision:0,snapshot:null});
    assert.deepEqual(await save(zhihuAuth, session,"release",mac), {revision:1});
    assert.deepEqual(await save(zhihuAuth, session,"acquire",otherMac), {revision:1,snapshot});
    assert.deepEqual(await save(zhihuAuth, session,"write",otherMac,0,randomUUID(),snapshot), {error:"SAVE_CONFLICT"});
    assert.deepEqual(await save(zhihuAuth, session,"write",otherMac,1,randomUUID(),{}), {error:"INVALID_INPUT"});
  });

  const oauth = async (action, state = null, poll = null, bucket = null, profile = null) => (await db.query(
    "select public.co_study_zhihu_attempt($1,$2,$3,$4,$5) as result",
    [action, state, poll, bucket, profile]
  )).rows[0].result;
  assert.equal(await oauth("start", "state-digest", "client-digest", "client-test"), true);
  assert.equal(await oauth("claim", "state-digest"), true);
  assert.equal(await oauth("claim", "state-digest"), false);
  assert.equal((await oauth("poll", null, "client-digest")).status, "pending");
  assert.equal(await oauth("complete", "state-digest", null, null, { subject: "provider-subject-for-test" }), true);
  assert.equal((await oauth("poll", null, "another-client")).status, "expired");
  assert.equal((await oauth("poll", null, "client-digest")).status, "authorized");
  assert.equal((await oauth("poll", null, "client-digest")).status, "expired");

  const [a,b,c] = [await account("看山同学","demo01"), await account("看海同学","demo02"), await account("其他用户")];
  async function call(actor, op, args = {}, key = null) {
    const { rows: [{ result }] } = await db.query("select public.co_study_api($1,$2,$3,$4,$5) result",
      [actor.subject,actor.session,op,JSON.stringify(args),key]);
    return result;
  }
  async function data(actor, op, args = {}, key = null) {
    const response = await call(actor,op,args,key);
    assert.equal(response.error, undefined, `${op}: ${JSON.stringify(response)}`);
    return response.data;
  }
  assert.equal((await call({...a,session:randomUUID()},"me")).error,"UNAUTHENTICATED");
  assert.deepEqual(await data(a,"friends"),[]);
  assert.equal((await data(a,"search",{by:"nickname",q:"看海同学"}))[0].user_id,b.id);
  const code = (await data(b,"me")).friend_code;
  assert.equal((await data(a,"search",{by:"code",q:code.toLowerCase()}))[0].user_id,b.id);
  assert.equal((await data(a,"search",{by:"code",q:b.id}))[0].user_id,b.id);
  const req = await data(a,"friend_request",{target:b.id});
  assert.equal((await call(c,"friend_decision",{id:req.id,decision:"accept"})).error,"NOT_FOUND");
  assert.equal((await call(a,"friend_decision",{id:req.id,decision:"accept"})).error,"NOT_FOUND");
  await data(b,"friend_decision",{id:req.id,decision:"accept"});
  const other = await data(a,"friend_request",{target:c.id});
  await data(c,"friend_decision",{id:other.id,decision:"reject"});
  assert.equal((await call(a,"friend_request",{target:c.id})).error,"REQUEST_COOLDOWN");

  const ad=(await data(a,"device_create")).device_session_id;
  const bd=(await data(b,"device_create")).device_session_id;
  const create={device_session_id:ad,scene_id:"scene.mountain_study",asset_version:"1.0.0"};
  const key=randomUUID();
  const { room_id:id }=await data(a,"room_create",create,key);
  assert.equal((await data(a,"room_create",create,key)).room_id,id);
  assert.equal((await call(a,"room_create",{...create,asset_version:"1.0.1"},key)).error,"IDEMPOTENCY_MISMATCH");
  assert.equal((await call(c,"room_get",{id})).error,"NOT_MEMBER");
  assert.equal((await call(a,"invite",{id,target:c.id})).error,"NOT_FRIEND");
  const inv = await data(a,"invite",{id,target:b.id});
  await db.query("update co_study.invites set expires_at=now()-interval '1 second' where id=$1",[inv.id]);
  assert.equal((await call(b,"invite_decision",{id:inv.id,decision:"accept",device_session_id:bd,asset_version:"1.0.0"})).error,"INVITE_EXPIRED");
  const reject = await data(a,"invite",{id,target:b.id});
  await data(b,"invite_decision",{id:reject.id,decision:"reject"});
  const newInvite=await data(a,"invite",{id,target:b.id});
  const acceptance={id:newInvite.id,decision:"accept",device_session_id:bd,asset_version:"1.0.0"};
  const race=await Promise.all([call(b,"invite_decision",acceptance,randomUUID()),call(b,"invite_decision",acceptance,randomUUID())]);
  assert.equal(race.filter((r)=>r.data?.status==="active").length,1);
  assert.equal(race.filter((r)=>r.error==="INVITE_HANDLED").length,1);
  assert.equal((await call(b,"room_create",{...create,device_session_id:bd})).error,"ALREADY_IN_ROOM");
  assert.equal((await call(b,"room_scene",{id,device_session_id:bd,generation:1,scene_id:"scene.mountain_study",asset_version:"1.0.0",expected_version:2})).error,"NOT_HOST");
  assert.equal((await call(a,"room_scene",{id,device_session_id:ad,generation:1,scene_id:"scene.quiet_library",asset_version:"1.0.0",expected_version:2})).error,"SCENE_UNAVAILABLE");
  await db.query("update co_study.settings set scene_purchase_enabled=false");
  assert.equal((await call(b,"purchase",{scene_id:"scene.quiet_library",price_revision:"scene-prices-20261205",wallet_id:"wallet-b",device_session_id:bd})).error,"FEATURE_DISABLED");
  await db.query("update co_study.settings set scene_purchase_enabled=true");
  assert.equal((await data(b,"me")).features.scene_purchase,true);
  assert.equal((await data(b,"me")).features.zhihu_link,false);

  const focus={id,device_session_id:ad,generation:1,seq:1,focus_epoch:randomUUID(),phase:"focusing",quality:null,advancing:true,
    elapsed_seconds:123,animation_id:"anim.study.write",private_task_name:"client must reject this field"};
  const summary=await data(a,"room_focus",focus);
  assert.equal(summary.animation_id,"anim.study.write");
  assert.ok(!("private_task_name" in summary));
  assert.equal((await call(a,"room_focus",focus)).error,"STALE_FOCUS");
  await data(b,"room_focus",{...focus,device_session_id:bd,phase:"distracted",advancing:false,elapsed_seconds:31,animation_id:null});
  assert.equal((await data(b,"room_get",{id})).seats[0].member.focus.elapsed_seconds,123);

  const baseline=(await data(a,"bootstrap")).cursor;
  const pokeKey=randomUUID();
  const poke={id,device_session_id:ad,generation:1,target:b.id,kind:"poke"};
  const sent=await data(a,"interaction",poke,pokeKey);
  assert.equal((await data(a,"interaction",poke,pokeKey)).event_id,sent.event_id);
  await data(b,"interaction",{id,device_session_id:bd,generation:1,target:a.id,kind:"phrase",content_id:"phrase.cheer"});
  const witnessed=(await data(a,"sync",{after:baseline})).events;
  const interactions=witnessed.filter((e)=>e.type==="interaction.sent");
  assert.equal(interactions.length,2);
  assert.equal(interactions[0].data.content_id,"poke.nudge");
  assert.equal(interactions[1].data.content_id,"phrase.cheer");
  const hints=(await db.query("select * from realtime.messages where topic=$1",["v1:user:"+a.id])).rows;
  assert.ok(hints.length>0 && hints.every((row)=>row.event==="sync_hint" && row.private && !Object.keys(row.payload).length));
  await db.query("update co_study.events set expires_at=now()-interval '1 second' where event_id=$1",[sent.event_id]);
  assert.ok(!(await data(a,"sync",{after:baseline})).events.some((e)=>e.event_id===sent.event_id));

  await db.query("update co_study.devices set lease_expires_at=now()-interval '1 second' where id=$1",[bd]);
  assert.equal((await data(a,"room_get",{id})).seats[1].member.connection,"reconnecting");
  await data(b,"room_resume",{id,device_session_id:bd,generation:1});
  assert.equal((await data(a,"room_get",{id})).seats[1].member.connection,"connected");
  await data(b,"room_leave",{id,device_session_id:bd,generation:1});
  assert.equal((await data(a,"room_get",{id})).status,"waiting");
  assert.equal((await call(b,"room_get",{id})).error,"NOT_MEMBER");
  const repeat=await data(a,"invite",{id,target:b.id});
  await data(b,"invite_decision",{...acceptance,id:repeat.id});
  assert.equal((await call(b,"room_leave",{id,device_session_id:bd,generation:1})).error,"DEVICE_NOT_CONTROLLER");
  await data(a,"room_leave",{id,device_session_id:ad,generation:1});
  const remaining=await data(b,"room_current");
  assert.equal(remaining.host_user_id,b.id);
  assert.equal(remaining.status,"waiting");
  assert.equal(remaining.seats[0].member,null);
  assert.equal(remaining.seats[1].member.user_id,b.id);
  assert.equal((await data(a,"friends"))[0].in_room,true);
  const handoff=await data(b,"invite",{id,target:a.id});
  const rejoined=await data(a,"invite_decision",{...acceptance,id:handoff.id,device_session_id:ad});
  assert.equal(rejoined.room_id,id);
  assert.equal(rejoined.seats[0].member.user_id,a.id);
  assert.equal(rejoined.seats[1].member.user_id,b.id);
  await data(a,"room_leave",{id,device_session_id:ad,generation:2});
  await data(b,"room_leave",{id,device_session_id:bd,generation:2});
  assert.equal(await data(b,"room_current"),null);

  const revision = "scene-prices-20261205";
  const wallet = "wallet-b";
  const quote = Object.fromEntries((await data(a,"scenes")).items.map((item) => [item.scene_id, item]));
  assert.deepEqual(Object.fromEntries(Object.values(quote).map((item) => [item.scene_id, item.candidate_price])), {
    "scene.mountain_study": 0, "scene.quiet_library": 240, "scene.corner_cafe": 300,
    "scene.rainy_study": 300, "scene.sakura_courtyard": 360, "scene.snow_cabin": 360
  });
  assert.equal(quote["scene.mountain_study"].title, "山间自习室");
  assert.equal(quote["scene.quiet_library"].title, "静谧图书馆");
  assert.equal(quote["scene.mountain_study"].purchase_enabled, false);
  assert.equal(quote["scene.quiet_library"].purchase_enabled, true);
  assert.equal(quote["scene.quiet_library"].price_revision, revision);
  assert.equal((await call(b,"purchase",{scene_id:"scene.mountain_study",price_revision:revision,wallet_id:wallet,device_session_id:bd})).error,"SCENE_FREE");
  assert.equal((await call(b,"purchase",{scene_id:"scene.quiet_library",price_revision:"other-price",wallet_id:wallet,device_session_id:bd})).error,"PRICE_REVISION_MISMATCH");
  const prepared = await data(b,"purchase",{scene_id:"scene.quiet_library",price_revision:revision,wallet_id:wallet,device_session_id:bd});
  assert.equal(prepared.status, "pending");
  assert.equal(prepared.price_coins, 240);
  assert.equal(prepared.already_owned, false);
  const replayed = await data(b,"purchase",{scene_id:"scene.quiet_library",price_revision:revision,wallet_id:wallet,device_session_id:bd});
  assert.equal(replayed.purchase_id, prepared.purchase_id);
  assert.equal((await call(b,"purchase",{scene_id:"scene.corner_cafe",price_revision:revision,wallet_id:"other-wallet",device_session_id:bd})).error,"WALLET_MISMATCH");
  const secondDevice = (await data(b,"device_create")).device_session_id;
  assert.equal((await call(b,"purchase_confirm",{id:prepared.purchase_id,wallet_id:wallet,device_session_id:secondDevice})).error,"DEVICE_NOT_CONTROLLER");
  const committed = await data(b,"purchase_confirm",{id:prepared.purchase_id,wallet_id:wallet,device_session_id:bd});
  assert.equal(committed.status, "committed");
  assert.equal(committed.already_owned, false);
  const committedAgain = await data(b,"purchase_confirm",{id:prepared.purchase_id,wallet_id:wallet,device_session_id:bd});
  assert.equal(committedAgain.status, "committed");
  assert.equal(committedAgain.already_owned, true);
  assert.equal((await db.query("select count(*)::int as n from co_study.scene_entitlements where user_id=$1 and scene_id='scene.quiet_library'",[b.id])).rows[0].n, 1);
  assert.equal((await call(b,"purchase_cancel",{id:prepared.purchase_id,wallet_id:wallet,device_session_id:bd})).error,"PURCHASE_COMMITTED");
  assert.equal((await call(a,"purchase_get",{id:prepared.purchase_id})).error,"NOT_FOUND");
  const ownedAgain = await data(b,"purchase",{scene_id:"scene.quiet_library",price_revision:revision,wallet_id:wallet,device_session_id:bd});
  assert.equal(ownedAgain.already_owned, true);
  assert.equal(ownedAgain.status, "committed");
  assert.equal((await db.query("select count(*)::int as n from co_study.scene_entitlements where user_id=$1",[b.id])).rows[0].n, 1);
  const rainy = await data(b,"purchase",{scene_id:"scene.rainy_study",price_revision:revision,wallet_id:wallet,device_session_id:bd});
  assert.equal((await data(b,"purchase_cancel",{id:rainy.purchase_id,wallet_id:wallet,device_session_id:bd})).status, "canceled");
  assert.equal((await data(b,"purchase_get",{id:rainy.purchase_id})).status, "canceled");
  assert.equal((await call(b,"room_create",{device_session_id:bd,scene_id:"scene.rainy_study",asset_version:"1.0.0"})).error,"SCENE_UNAVAILABLE");
  const paidRoom = await data(b,"room_create",{device_session_id:bd,scene_id:"scene.quiet_library",asset_version:"1.0.0"});
  const paidInvite = await data(b,"invite",{id:paidRoom.room_id,target:a.id});
  const guest = await data(a,"invite_decision",{id:paidInvite.id,decision:"accept",device_session_id:ad,asset_version:"1.0.0"});
  assert.equal(guest.scene_id, "scene.quiet_library");
  assert.equal((await data(a,"scenes")).owned_scene_ids.includes("scene.quiet_library"), false);
  assert.equal((await call(b,"room_scene",{id:paidRoom.room_id,device_session_id:bd,generation:1,scene_id:"scene.snow_cabin",asset_version:"1.0.0",expected_version:guest.room_version})).error,"SCENE_UNAVAILABLE");
  const switched = await data(b,"room_scene",{id:paidRoom.room_id,device_session_id:bd,generation:1,scene_id:"scene.mountain_study",asset_version:"1.0.0",expected_version:guest.room_version});
  assert.equal(switched.scene_id, "scene.mountain_study");
  assert.equal((await data(a,"room_get",{id:paidRoom.room_id})).scene_id, "scene.mountain_study");
  const restored = await data(b,"room_scene",{id:paidRoom.room_id,device_session_id:bd,generation:1,scene_id:"scene.quiet_library",asset_version:"1.0.0",expected_version:switched.room_version});
  assert.equal(restored.scene_id, "scene.quiet_library");
  assert.equal((await db.query("select count(*)::int as n from co_study.scene_entitlements where user_id=$1 and scene_id='scene.quiet_library'",[b.id])).rows[0].n, 1);
  assert.equal((await data(a,"scenes")).owned_scene_ids.includes("scene.quiet_library"), false);
  const guestSeat = guest.seats.find((seat) => seat.member?.user_id === a.id);
  await data(a,"room_leave",{id:paidRoom.room_id,device_session_id:ad,generation:guestSeat.member.generation});
  await data(b,"room_leave",{id:paidRoom.room_id,device_session_id:bd,generation:1});
  assert.equal(await data(a,"room_current"), null);

  const reverse = await data(b,"room_create",{...create,device_session_id:bd});
  const reverseInvite = await data(b,"invite",{id:reverse.room_id,target:a.id});
  await data(a,"invite_decision",{id:reverseInvite.id,decision:"accept",device_session_id:ad,asset_version:"1.0.0"});
  await data(b,"interaction",{id:reverse.room_id,device_session_id:bd,generation:1,target:a.id,kind:"emote",content_id:"emote.cheer"}).catch(async (error) => {
    assert.match(error.message,/INTERACTION_COOLDOWN/);
    await db.query("update co_study.events set occurred_at=now()-interval '11 seconds' where body->>'type'='interaction.sent'");
    await data(b,"interaction",{id:reverse.room_id,device_session_id:bd,generation:1,target:a.id,kind:"emote",content_id:"emote.cheer"});
  });
  await data(a,"friend_delete",{id:b.id});
  assert.equal(await data(b,"room_current"),null);
  assert.deepEqual(await data(a,"friends"),[]);

  await db.query("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claims',$2,false)",
    [a.subject,JSON.stringify({session_id:a.session})]);
  await db.query("select set_config('realtime.topic',$1,false)",["v1:user:"+a.id]);
  await db.exec("set role authenticated");
  assert.equal((await db.query("select public.co_study_can_subscribe($1) ok",["v1:user:"+b.id])).rows[0].ok,false);
  assert.equal((await db.query("select public.co_study_can_subscribe($1) ok",["v1:user:"+a.id])).rows[0].ok,true);
  await assert.rejects(db.query("select * from co_study.users"),/permission denied/);
  await assert.rejects(db.query("select public.co_study_api($1,$2,'me','{}',null)",[a.subject,a.session]),/permission denied/);
  await assert.rejects(db.exec("insert into realtime.messages values('x','broadcast','{}','x',true)"),/row-level security/);
  await db.exec("reset role");
});
