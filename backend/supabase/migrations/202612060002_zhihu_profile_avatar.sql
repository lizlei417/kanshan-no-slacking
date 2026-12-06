alter table co_study.users add column avatar_url text;

create or replace function co_study.display(uid uuid)
returns jsonb language sql stable set search_path='' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'user_id',user_id,'nickname',nickname,'friend_code',friend_code,'avatar_url',avatar_url))
  from co_study.users where user_id=uid;
$$;

create function public.co_study_bind_zhihu_profile(account uuid, subject text, display_name text, avatar_url text)
returns uuid language plpgsql security definer set search_path='' as $$
declare uid uuid;
begin
  uid := public.co_study_bind_zhihu(account, subject, display_name);
  if avatar_url is not null and length(avatar_url) <= 2048 and
     avatar_url ~ '^https://([a-z0-9-]+\.)*(zhimg\.com|zhihu\.com)/' then
    update co_study.users set avatar_url=co_study_bind_zhihu_profile.avatar_url where user_id=uid;
  end if;
  return uid;
end $$;

revoke execute on function public.co_study_bind_zhihu_profile(uuid,text,text,text) from public, anon, authenticated;
grant execute on function public.co_study_bind_zhihu_profile(uuid,text,text,text) to service_role;
