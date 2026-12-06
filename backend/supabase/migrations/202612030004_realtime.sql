-- Subscription authorization checks both the product identity and the real Auth session.
create function public.co_study_can_subscribe(topic text) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from co_study.auth_subjects s join auth.sessions a on a.user_id=s.auth_id
    where s.auth_id=(select auth.uid()) and a.id::text=(select auth.jwt()->>'session_id')
      and (a.not_after is null or a.not_after>now()) and topic='v1:user:'||s.user_id::text);
$$;
revoke all on function public.co_study_can_subscribe(text) from public,anon;
grant execute on function public.co_study_can_subscribe(text) to authenticated;

create policy co_study_receive_own_hint on realtime.messages for select to authenticated
  using (extension='broadcast' and (select public.co_study_can_subscribe(realtime.topic())));

create function co_study.realtime_hint() returns trigger language plpgsql security definer set search_path='' as $$
begin
  -- Broadcast insert and business event commit in the same database transaction.
  perform realtime.send('{}'::jsonb,'sync_hint','v1:user:'||new.user_id::text,true);
  return new;
end $$;
create trigger co_study_send_hint after insert on co_study.events
  for each row execute function co_study.realtime_hint();

create extension if not exists pg_cron with schema pg_catalog;
select cron.schedule('co-study-v1-maintenance','* * * * *','select public.co_study_maintenance()');
