export const phases = ["ready", "focusing", "distracted", "warning", "break", "succeeded", "failed"];
export const studyAnimations = ["anim.study.write", "anim.study.read_turn", "anim.study.type",
  "anim.study.read_note", "anim.study.think", "anim.study.organize"];
export const warningAnimations = ["anim.warning.concerned", "anim.warning.urgent"];
export const scenes = ["scene.mountain_study", "scene.quiet_library", "scene.corner_cafe",
  "scene.rainy_study", "scene.sakura_courtyard", "scene.snow_cabin"];
export const phrases = ["phrase.cheer", "phrase.no_slacking", "phrase.take_break", "phrase.keep_going", "phrase.well_done", "phrase.good_work"];
export const emotes = ["emote.cheer", "emote.spark", "emote.wave", "emote.rest", "emote.blush", "emote.applause",
  "emote.heart", "emote.sleepy", "emote.sad", "emote.celebrate", "emote.peek", "emote.remind", "emote.well_done", "emote.flower"];
export const uuid = { type: "string", format: "uuid" };
const positive = { type: "integer", minimum: 1, maximum: 2147483647 };
const sequence = { type: "integer", minimum: 1, maximum: Number.MAX_SAFE_INTEGER };
const enumeration = (...values) => ({ enum: values });
const bounded = (maxLength) => ({ type: "string", minLength: 1, maxLength });
const shape = (properties, required = Object.keys(properties)) => ({
  type: "object", properties, required, additionalProperties: false
});
const empty = shape({});
const device = { device_session_id: uuid };
const seat = { ...device, generation: positive };
const asset = { type: "string", pattern: "^[0-9]{1,5}\\.[0-9]{1,5}\\.[0-9]{1,5}(?:-[0-9A-Za-z.-]{1,64})?$" };
const scene = { scene_id: enumeration(...scenes), asset_version: asset };
const pagination = { cursor: uuid, limit: { type: "integer", minimum: 1, maximum: 50 } };
const decision = enumeration("accept", "reject");
const phase = enumeration(...phases);
const quality = enumeration(null, "normal", "perfect");
const summary = { seq: sequence, phase, quality };
export const focusWrite = shape({
  ...seat, ...summary, focus_epoch: uuid, elapsed_seconds: { type: "integer", minimum: 0, maximum: 604800 },
  advancing: { type: "boolean" }, animation_id: enumeration(...studyAnimations, ...warningAnimations), activity: enumeration("research")
}, [...Object.keys(seat), ...Object.keys(summary), "focus_epoch", "elapsed_seconds", "advancing"]);
const interaction = shape({ ...seat, target_user_id: uuid, kind: enumeration("phrase", "emote", "poke"),
  content_id: enumeration(...phrases, ...emotes, "poke.auto") });

export const routes = [
  ["POST", "/auth/login", "login", shape({ login: bounded(256), password: bounded(256) })],
  ["POST", "/auth/refresh", "refresh", shape({ refresh_token: bounded(2048) })],
  ["POST", "/auth/logout", "logout", empty],
  ["GET", "/me", "me", empty],
  ["GET", "/users/search", "search", shape({ ...pagination, by: enumeration("nickname", "code"), q: bounded(128) }, ["by", "q"])],
  ["GET", "/friends", "friends", shape(pagination, [])],
  ["GET", "/friend-requests", "friend_requests", shape({ ...pagination, box: enumeration("incoming", "outgoing") }, ["box"])],
  ["POST", "/friend-requests", "friend_request", shape({ target_user_id: uuid })],
  ["POST", "/friend-requests/{id}/decision", "friend_decision", shape({ decision })],
  ["DELETE", "/friends/{id}", "friend_delete", empty],
  ["POST", "/devices", "device_create", empty],
  ["PUT", "/devices/{id}/heartbeat", "heartbeat", shape({ room_id: uuid, generation: positive }, [])],
  ["POST", "/rooms", "room_create", shape({ ...device, ...scene })],
  ["GET", "/rooms/current", "room_current", empty],
  ["GET", "/rooms/{id}", "room_get", empty],
  ["POST", "/rooms/{id}/invites", "invite", shape({ recipient_id: uuid })],
  ["GET", "/room-invites", "invites", shape(pagination, [])],
  ["POST", "/room-invites/{id}/decision", "invite_decision", shape({ decision, ...device, asset_version: asset }, ["decision"])],
  ["POST", "/rooms/{id}/leave", "room_leave", shape(seat)],
  ["POST", "/rooms/{id}/resume", "room_resume", shape(seat)],
  ["POST", "/rooms/{id}/scene", "room_scene", shape({ ...seat, ...scene, expected_version: positive })],
  ["PUT", "/presence/focus", "presence_focus", shape({ ...device, ...summary })],
  ["PUT", "/rooms/{id}/focus", "room_focus", focusWrite],
  ["POST", "/rooms/{id}/interactions", "interaction", interaction],
  ["GET", "/sync", "sync", shape({ after: { type: "string", pattern: "^[A-Za-z0-9_-]{1,32}$" }, limit: pagination.limit }, ["after"])],
  ["GET", "/bootstrap", "bootstrap", empty],
  ["GET", "/scenes", "scenes", empty],
  ["POST", "/scene-purchases", "purchase", shape({ scene_id: enumeration(...scenes), price_revision: bounded(64), wallet_id: bounded(128), device_session_id: uuid })],
  ["POST", "/scene-purchases/{id}/confirm", "purchase_confirm", shape({ wallet_id: bounded(128), device_session_id: uuid })],
  ["POST", "/scene-purchases/{id}/cancel", "purchase_cancel", shape({ wallet_id: bounded(128), device_session_id: uuid })],
  ["GET", "/scene-purchases/{id}", "purchase_get", empty],
  ["POST", "/identities/zhihu/link", "zhihu_link", empty]
];

export const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function validate(schema, payload) {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) return false;
  if (!schema.required.every((key) => Object.hasOwn(payload, key))) return false;
  return Object.entries(payload).every(([key, value]) => {
    if (!Object.hasOwn(schema.properties, key)) return false;
    const field = schema.properties[key];
    if (field.enum) return field.enum.includes(value);
    if (field.type === "boolean") return typeof value === "boolean";
    if (field.type === "integer") return Number.isSafeInteger(value) && value >= field.minimum && value <= field.maximum;
    if (typeof value !== "string") return false;
    if (field.format === "uuid") return uuidPattern.test(value);
    if (field.pattern) return new RegExp(field.pattern).test(value);
    return value.length >= field.minLength && value.length <= field.maxLength;
  });
}

export function validCombination(operation, data) {
  if (operation === "invite_decision" && data.decision === "accept" && (!data.device_session_id || !data.asset_version)) return false;
  if (operation === "heartbeat" && Boolean(data.room_id) !== Boolean(data.generation)) return false;
  if (operation === "interaction") {
    if (data.kind === "phrase") return phrases.includes(data.content_id);
    if (data.kind === "emote") return emotes.includes(data.content_id);
    return data.content_id === "poke.auto";
  }
  if (["room_focus", "presence_focus"].includes(operation)) {
    if ((data.phase === "succeeded") !== (data.quality !== null)) return false;
    if (data.advancing && data.phase !== "focusing") return false;
    if (data.activity && data.phase !== "focusing") return false;
    if (data.animation_id) {
      const allowed = data.phase === "focusing" ? studyAnimations
        : data.phase === "warning" ? warningAnimations : [];
      if (!allowed.includes(data.animation_id)) return false;
    }
  }
  return true;
}
