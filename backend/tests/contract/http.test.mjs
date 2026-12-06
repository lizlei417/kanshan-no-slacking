import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import Ajv2020 from "ajv/dist/2020.js";
import addFormats from "ajv-formats";
import { createHandler } from "../../supabase/functions/co-study/handler.mjs";
import { routes, validate, validCombination } from "../../supabase/functions/co-study/protocol.mjs";

const host="https://staging.example.test";
const user = "c596c540-c50e-4bc0-b93d-ec115f84366a";
const session = "e37a3f71-0ebd-42da-84fa-8624df28dc17";
const actor = {sub:user,session_id:session,iss:host+"/auth/v1",aud:"authenticated",role:"authenticated",exp:Date.now()/1000+30};
const tokenFor = (claims) => "e30."+Buffer.from(JSON.stringify(claims)).toString("base64url")+".signature";

test("HTTP contract, public state allowlist, staging auth proxy and tenant gates", async () => {
  const received = [];
  const fetchAdapter = async (path, init={}) => {
    if (path.endsWith("/auth/v1/user")) return Response.json({ id:user });
    const body = init.body ? JSON.parse(init.body) : null;
    received.push([path,body]);
    if (path.endsWith("co_study_api")) {
      assert.equal(body.subject,user);
      assert.equal(body.auth_session,session);
      if (body.operation==="bootstrap") return Response.json({ data:{ cursor:12, room:null, friends:[], room_invites:[], friend_requests:[] } });
      if (body.operation==="sync") return Response.json({ data:{ next_cursor:12, has_more:false, events:[] } });
      return Response.json({ data:{ phase:body.args.phase, room_id:body.args.id } });
    }
    if (path.endsWith("co_study_login_alias")) return Response.json("demo01@kanshan.example");
    if (path.includes("grant_type=password")) return Response.json({ access_token:"test", refresh_token:"test", expires_in:900, token_type:"bearer" });
    return Response.json({}, {status:404});
  };
  const handler=createHandler({url:host,serviceKey:"fixture-only",publicKey:"fixture-only",staging:true,request:fetchAdapter});
  const request = (path, options={}) => handler(new Request(host+"/functions/v1/co-study/v1/"+path,{
    ...options,headers:{ authorization:"Bearer "+tokenFor(actor),"idempotency-key":crypto.randomUUID(),...options.headers }
  }));
  assert.equal((await request("me",{ headers:{authorization:"Bearer "+tokenFor({...actor,iss:"https://wrong.test/auth/v1"})} })).status,401);
  assert.equal((await request("me",{ headers:{authorization:"Bearer "+tokenFor({...actor,aud:"anon"})} })).status,401);
  assert.equal((await request("auth/login",{method:"POST",body:JSON.stringify({login:"demo01",password:"fixture"})})).status,200);
  assert.equal(received.find(([path])=>path.includes("grant_type"))[1].email,"demo01@kanshan.example");
  const boot=(await (await request("bootstrap")).json()).data;
  assert.equal((await request("sync?after="+boot.cursor)).status,200);
  assert.equal((await request("sync?after=forged")).status,422);
  const focus={device_session_id:session,generation:1,seq:1,focus_epoch:session,phase:"focusing",quality:null,
    elapsed_seconds:120,advancing:true,animation_id:"anim.study.write"};
  const send=(value)=>request("rooms/"+session+"/focus",{method:"PUT",body:JSON.stringify(value)});
  assert.equal((await send(focus)).status,200);
  for (const field of ["app_name","url","allowlist","task_name","history"]) {
    assert.equal((await send({...focus,[field]:"private"})).status,422);
  }
  assert.equal((await send({...focus,animation_id:"app.monitor"})).status,422);
  assert.equal((await send({...focus,phase:"distracted"})).status,422);
  assert.equal((await send({...focus,seq:1.5})).status,422);
  assert.equal((await request("rooms/"+session+"/focus",{method:"PUT",headers:{"idempotency-key":""},body:JSON.stringify(focus)})).status,422);
  assert.ok(received.filter(([, body])=>body?.operation==="room_focus").length===1);
});

test("generated OpenAPI route coverage and event JSON Schema", async () => {
  const api=JSON.parse(await readFile("contracts/v1/openapi.json","utf8"));
  assert.equal(Object.values(api.paths).reduce((n,path)=>n+Object.keys(path).length,0),routes.length);
  for (const [method,path,op,schema] of routes) {
    const described=api.paths[path][method.toLowerCase()];
    assert.equal(described.operationId,op);
    if (described.requestBody) {
      assert.deepEqual(described.requestBody.content["application/json"].schema.properties,schema.properties);
    }
  }
  const schema=JSON.parse(await readFile("contracts/v1/events.schema.json","utf8"));
  const ajv=new Ajv2020({strict:false});
  addFormats(ajv);
  const check=ajv.compile(schema);
  const shared={event_id:session,version:1,occurred_at:"2026-12-03T07:00:00Z",expires_at:"2026-12-03T07:00:08Z",
    room_id:session,room_version:1};
  const event={...shared,type:"interaction.sent",data:{sender_user_id:user,target_user_id:session,kind:"phrase",content_id:"phrase.cheer"}};
  assert.ok(check(event),JSON.stringify(check.errors));
  assert.equal(check({...event,data:{...event.data,content_id:"emote.wave"}}),false);
  assert.equal(check({...event,data:{...event.data,task_name:"private"}}),false);
  assert.ok(check({...shared,type:"focus.updated",data:{user_id:user,focus:{generation:1,seq:3,focus_epoch:session,
    phase:"focusing",quality:null,elapsed_seconds:42,advancing:true,animation_id:"anim.study.read_turn",sampled_at:shared.occurred_at}}}));
  const focusSchema=routes.find((route)=>route[2]==="room_focus")[3];
  assert.equal(validate(focusSchema,{phase:"ready"}),false);
  for (const animation_id of ["anim.warning.concerned", "anim.warning.urgent"]) {
    assert.ok(validCombination("room_focus", {phase:"warning", quality:null, advancing:false, animation_id}));
    assert.equal(validCombination("room_focus", {phase:"focusing", quality:null, advancing:true, animation_id}), false);
  }
  assert.equal(validCombination("room_focus", {phase:"warning", quality:null, advancing:false,
    animation_id:"anim.study.write"}), false);
  assert.equal(validCombination("heartbeat",{generation:3}),false);
});
