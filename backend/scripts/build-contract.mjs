import { writeFile } from "node:fs/promises";
import { routes, uuid, phases, studyAnimations, warningAnimations, scenes, phrases, emotes } from "../supabase/functions/co-study/protocol.mjs";

const object = (properties, required = Object.keys(properties)) => ({ type:"object",properties,required,additionalProperties:false });
const text = { type:"string" };
const int = { type:"integer" };
const date = { type:"string",format:"date-time" };
const nullable = (schema) => ({ anyOf:[schema,{type:"null"}] });
const array = (items) => ({ type:"array",items });
const ref = (name) => ({ $ref:"#/components/schemas/"+name });
const schemaFile = "./events.schema.json";
const phase = { enum:phases };
const quality = { enum:[null,"normal","perfect"] };
const focusSummary = object({ generation:int,seq:int,focus_epoch:uuid,phase,quality,elapsed_seconds:int,
  advancing:{type:"boolean"},sampled_at:date,animation_id:nullable({enum:[...studyAnimations, ...warningAnimations]}),activity:{enum:["research"]} },
  ["generation","seq","focus_epoch","phase","quality","elapsed_seconds","advancing","sampled_at"]);
const publicUser = object({user_id:uuid,nickname:text,friend_code:text});
const friend = object({...publicUser.properties,presence:{enum:["online","offline"]},phase:nullable(phase),in_room:{type:"boolean"}},
  ["user_id","nickname","friend_code","presence","phase"]);
const member = object({user_id:uuid,nickname:text,presence:{enum:["online","offline"]},connection:{enum:["connected","reconnecting"]},
  focus:nullable(ref("FocusSummary")),generation:int,device_session_id:uuid,reconnect_until:date},
  ["user_id","nickname","presence","connection","focus"]);
const fullRoom = object({room_id:uuid,status:{enum:["waiting","active"]},room_version:int,host_user_id:uuid,
  scene_id:{enum:scenes},min_asset_version:text,seats:{...array(object({seat_index:{enum:[0,1]},member:nullable(ref("RoomMember"))})),minItems:2,maxItems:2}});
const requestStates = {enum:["pending","accepted","rejected","expired","canceled"]};
const request = object({id:uuid,from_id:uuid,to_id:uuid,status:requestStates,expires_at:date,updated_at:date,requester:ref("PublicUser"),recipient:ref("PublicUser")},
  ["id","from_id","to_id","status","expires_at","updated_at"]);
const invite = object({id:uuid,room_id:uuid,creator_id:uuid,recipient_id:uuid,status:requestStates,expires_at:date,
  creator:ref("PublicUser")},["id","room_id","creator_id","recipient_id","status","expires_at"]);
const page = (item) => object({ items:array(item),next_cursor:nullable(uuid) });
const okFlag = (key) => object({[key]:{const:true}});
const error = object({error:object({code:text,message:text,retry_after_seconds:int},["code","message"]),request_id:uuid,server_time:date});
const token = object({access_token:text,refresh_token:text,token_type:text,expires_in:int,expires_at:int},
  ["access_token","refresh_token","token_type","expires_in"]);
const lease = object({device_session_id:uuid,lease_expires_at:date});
const summary = object({seq:int,phase,quality});
const roomTopic = {enum:["room.members_updated","room.scene_updated","room.closed"]};
const actorTopic = {enum:["friend.request_updated","friend.relationship_updated","friend.presence_updated","room.invite_updated",
  "scene.entitlement_updated"]};
const eventCommon = {event_id:uuid, type:text, version:{const:1},occurred_at:date,expires_at:date};
const timedCommon = {...eventCommon,room_id:uuid,room_version:int};
const interactionData = object({sender_user_id:uuid,target_user_id:uuid,kind:text,content_id:text});
interactionData.oneOf = [
  {properties:{kind:{const:"phrase"},content_id:{enum:phrases}}},
  {properties:{kind:{const:"emote"},content_id:{enum:emotes}}},
  {properties:{kind:{const:"poke"},content_id:{enum:["poke.nudge","poke.greet"]}}}
];
const events = {
  $schema:"https://json-schema.org/draft/2020-12/schema",
  title:"Kanshan co-study v1 event",
  oneOf:[
    object({...eventCommon,type:actorTopic,data:object({})}),
    object({...timedCommon,type:roomTopic,data:object({})}),
    object({...timedCommon,type:{const:"focus.updated"},data:object({user_id:uuid,focus:focusSummary})}),
    object({...timedCommon,type:{const:"interaction.sent"},data:interactionData})
  ]
};
const schema = {
  FocusSummary:focusSummary,PublicUser:publicUser,Friend:friend,RoomMember:member,Room:fullRoom,
  RoomElsewhere:object({room_id:uuid,status:{enum:["waiting","active"]},controlled_elsewhere:{const:true}}),
  FriendRequest:request,RoomInvite:invite,Error:error
};
const successful = {
  login:token,refresh:token,logout:okFlag("logged_out"),
  me:object({...publicUser.properties,env:{enum:["staging","production"]},
    features:object({scene_purchase:{type:"boolean"},zhihu_link:{const:false}}),
    heartbeat_seconds:int,online_lease_seconds:int,reconnect_seconds:int,invite_seconds:int}),
  search:page(ref("PublicUser")),friends:page(ref("Friend")),friend_requests:page(ref("FriendRequest")),
  friend_request:{oneOf:[ref("FriendRequest"),object({status:{const:"accepted"}})]},friend_decision:ref("FriendRequest"),
  friend_delete:okFlag("deleted"),device_create:lease,heartbeat:lease,room_create:ref("Room"),
  room_current:nullable({oneOf:[ref("Room"),ref("RoomElsewhere")]}),room_get:{oneOf:[ref("Room"),ref("RoomElsewhere")]},
  invite:ref("RoomInvite"),invites:page(ref("RoomInvite")),invite_decision:{oneOf:[ref("RoomInvite"),ref("Room")]},
  room_leave:okFlag("left"),room_resume:ref("Room"),room_scene:ref("Room"),presence_focus:summary,room_focus:ref("FocusSummary"),
  interaction:object({event_id:uuid,expires_at:date}),
  sync:object({events:array({$ref:schemaFile}),next_cursor:text,has_more:{type:"boolean"}}),
  bootstrap:object({cursor:text,room:nullable({oneOf:[ref("Room"),ref("RoomElsewhere")]}),
    room_invites:array(ref("RoomInvite")),friend_requests:array(ref("FriendRequest")),friends:array(ref("Friend"))}),
  scenes:object({items:array(object({scene_id:{enum:scenes},title:text,candidate_price:int,price_revision:text,
    is_free:{type:"boolean"},min_asset_version:text,purchase_enabled:{type:"boolean"}})),owned_scene_ids:array({enum:scenes})}),
  purchase:object({purchase_id:uuid,status:{enum:["pending","committed","canceled"]},scene_id:{enum:scenes},
    wallet_id:text,price_revision:text,price_coins:int,already_owned:{type:"boolean"}}),
  purchase_confirm:object({purchase_id:uuid,status:{enum:["pending","committed","canceled"]},scene_id:{enum:scenes},
    wallet_id:text,price_revision:text,price_coins:int,already_owned:{type:"boolean"}}),
  purchase_cancel:object({purchase_id:uuid,status:{enum:["pending","committed","canceled"]},scene_id:{enum:scenes},
    wallet_id:text,price_revision:text,price_coins:int,already_owned:{type:"boolean"}}),
  purchase_get:object({purchase_id:uuid,status:{enum:["pending","committed","canceled"]},scene_id:{enum:scenes},
    wallet_id:text,price_revision:text,price_coins:int,already_owned:{type:"boolean"}})
};

const api = {openapi:"3.1.0",info:{title:"看山不摸鱼 Co-study",version:"1.0.0"},
  servers:[{url:"https://{project}.supabase.co/functions/v1/co-study/v1",variables:{project:{default:"staging-project-ref"}}}],
  components:{securitySchemes:{bearerAuth:{type:"http",scheme:"bearer",bearerFormat:"JWT"}},schemas:schema},paths:{}};
for (const [method,path,op,input] of routes) {
  const publicAccess=["login","refresh"].includes(op);
  const parameters=[];
  if (path.includes("{id}")) parameters.push({name:"id",in:"path",required:true,schema:uuid});
  if (method==="GET") for (const [name,querySchema] of Object.entries(input.properties)) {
    parameters.push({name,in:"query",required:input.required.includes(name),schema:querySchema});
  }
  if (method!=="GET" && !publicAccess && op!=="logout") parameters.push({name:"Idempotency-Key",in:"header",required:true,schema:uuid});
  const responses={};
  if (successful[op]) responses["200"]={description:"OK",content:{"application/json":{schema:object({data:successful[op],server_time:date})}}};
  if (op==="zhihu_link" || op.startsWith("purchase")) responses["403"]={description:"FEATURE_DISABLED",
    content:{"application/json":{schema:ref("Error")}}};
  responses.default={description:"Protocol error",content:{"application/json":{schema:ref("Error")}}};
  const route={operationId:op,security:publicAccess?[]:[{bearerAuth:[]}],parameters,responses};
  if (method!=="GET" && Object.keys(input.properties).length) {
    const conditional = op==="invite_decision" ? { allOf:[{if:{properties:{decision:{const:"accept"}}},then:{required:["device_session_id","asset_version"]}}] } : {};
    route.requestBody={required:input.required.length>0,content:{"application/json":{schema:{...input,...conditional}}}};
  }
  (api.paths[path]??={})[method.toLowerCase()]=route;
}
for (const [name,content] of Object.entries({"openapi.json":api,"events.schema.json":events,
  "assets.json":{scenes,phrases,emotes,study_animations:studyAnimations,
    candidate_animations:["anim.idle.seated",...studyAnimations,"anim.distracted.look_around","anim.distracted.daydream",
      "anim.distracted.phone","anim.warning.concerned","anim.warning.urgent","anim.break.stretch","anim.break.nap",
      "anim.social.startled","anim.social.pat_happy","anim.social.nudged","anim.social.look_peer",
      "anim.social.clap","anim.social.blush","anim.result.success","anim.result.perfect","anim.result.failed"],
    poke:["poke.greet","poke.nudge"]}})) {
  await writeFile(new URL("../contracts/v1/"+name,import.meta.url),JSON.stringify(content,null,2)+"\n");
}
