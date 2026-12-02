-- CampusLink 0034: give people a role in one tap.
--
-- Before: appointing someone meant ticking permission boxes by hand, and one
-- wrong tick (e.g. "Appoint office members") quietly made them an office lead.
-- Now each role is a named, fixed bundle ("Guild minister", "Newsroom
-- reporter", "Staff"). The database applies the bundle, so the screen can't
-- grant more than the role says. Ticking boxes stays as an advanced option.
--
-- Also: every change of who-can-do-what is written to access_log (who gave or
-- took which access, and when), whichever screen made the change.

-- ------------------------------------------------------------------ presets
create table if not exists public.role_presets (
  key            text primary key check (key ~ '^[a-z_]{3,40}$'),
  label          text not null check (char_length(label) between 3 and 40),
  description    text not null check (char_length(description) between 10 and 200),
  -- 'office': a term in an office (guild, newsroom, administration).
  -- 'account': a change of account role (staff). Super admin only.
  grants         text not null check (grants in ('office', 'account')),
  publisher_kind text check (publisher_kind in ('administration', 'guild', 'press')),
  account_role   text check (account_role in ('staff')),
  scopes         text[] not null default '{}'
                 check (scopes <@ array['news','notices','events','meeting_links','surveys','lost_found','manage_members']),
  default_title  text check (default_title is null or char_length(default_title) between 3 and 80),
  default_months int not null default 12 check (default_months between 1 and 12),
  icon           text not null default 'badge',
  sort           int not null default 100,
  is_active      boolean not null default true,
  check ((grants = 'office'  and publisher_kind is not null and account_role is null and cardinality(scopes) > 0 and default_title is not null)
      or (grants = 'account' and account_role is not null and publisher_kind is null and cardinality(scopes) = 0))
);

-- A lead role can appoint others, or reaches the whole app. Only the super
-- admin gives lead roles; office leads give the other roles of their office.
create or replace function public.preset_is_lead(p public.role_presets) returns boolean
language sql immutable set search_path = public as $$
  select p.grants = 'account' or 'manage_members' = any (p.scopes)
$$;

alter table public.role_presets enable row level security;
drop policy if exists "read role presets" on public.role_presets;
create policy "read role presets" on public.role_presets for select to authenticated using (true);
drop policy if exists "super admin edits role presets" on public.role_presets;
create policy "super admin edits role presets" on public.role_presets for all to authenticated
  using (public.is_super_admin()) with check (public.is_super_admin());
revoke all on public.role_presets from anon;
grant select on public.role_presets to authenticated;
grant insert, update, delete on public.role_presets to authenticated;

insert into public.role_presets
  (key, label, description, grants, publisher_kind, account_role, scopes, default_title, default_months, icon, sort) values
  ('guild_lead', 'Guild leader',
   'Runs the Guild Office: posts news, notices, events, meeting links and surveys, and appoints guild members.',
   'office', 'guild', null, '{news,notices,events,meeting_links,surveys,lost_found,manage_members}', 'Guild President', 12, 'guild', 10),
  ('guild_minister', 'Guild minister',
   'Posts guild news, notices, events, meeting links and surveys. Cannot appoint anyone.',
   'office', 'guild', null, '{news,notices,events,meeting_links,surveys}', 'Guild Minister', 12, 'guild', 20),
  ('newsroom_editor', 'Newsroom editor',
   'Leads the Campus Newsroom: posts news and events, and appoints reporters.',
   'office', 'press', null, '{news,events,manage_members}', 'Editor-in-Chief', 12, 'press', 30),
  ('newsroom_reporter', 'Newsroom reporter',
   'Writes news stories and event posts for the Campus Newsroom. Cannot appoint anyone.',
   'office', 'press', null, '{news,events}', 'Reporter', 12, 'press', 40),
  ('admin_officer', 'Administration officer',
   'Posts official university news, notices, events, meeting links and surveys. Cannot appoint anyone.',
   'office', 'administration', null, '{news,notices,events,meeting_links,surveys}', 'Administration Officer', 12, 'administration', 50),
  ('admin_lead', 'Administration lead',
   'Runs the university Administration page: everything an officer does, plus appointing officers.',
   'office', 'administration', null, '{news,notices,events,meeting_links,surveys,manage_members}', 'Head of Administration', 12, 'administration', 60),
  ('staff', 'Staff & admin',
   'University staff and lecturers. Can post announcements, close reports, edit offices and campuses, and see the dashboard.',
   'account', null, 'staff', '{}', null, 12, 'staff', 90)
on conflict (key) do nothing;

-- ---------------------------------------------------------------- access log
create table if not exists public.access_log (
  id          bigint generated always as identity primary key,
  created_at  timestamptz not null default now(),
  actor_id    uuid references public.profiles(id) on delete set null,
  user_id     uuid references public.profiles(id) on delete cascade,
  action      text not null check (action in ('role_changed', 'appointed', 'term_ended', 'help_desk_added', 'help_desk_removed')),
  detail      text not null check (char_length(detail) <= 300)
);
create index if not exists access_log_user_idx on public.access_log (user_id, created_at desc);
create index if not exists access_log_time_idx on public.access_log (created_at desc);

alter table public.access_log enable row level security;
drop policy if exists "super admin reads access log" on public.access_log;
create policy "super admin reads access log" on public.access_log for select to authenticated
  using (public.is_super_admin() or user_id = (select auth.uid()));
revoke all on public.access_log from anon, authenticated;
grant select on public.access_log to authenticated;

create or replace function public.log_access_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare office text;
begin
  if tg_table_name = 'profiles' then
    if new.role is distinct from old.role then
      insert into public.access_log (actor_id, user_id, action, detail)
      values ((select auth.uid()), new.id, 'role_changed', replace(old.role, '_', ' ') || ' → ' || replace(new.role, '_', ' '));
    end if;
  elsif tg_table_name = 'publisher_members' then
    select name into office from public.publishers where id = new.publisher_id;
    if tg_op = 'INSERT' then
      insert into public.access_log (actor_id, user_id, action, detail)
      values ((select auth.uid()), new.user_id, 'appointed',
              left(new.position_title || ' · ' || coalesce(office, 'office') || ' · ' || array_to_string(new.scopes, ', '), 300));
    elsif new.revoked_at is not null and old.revoked_at is null then
      insert into public.access_log (actor_id, user_id, action, detail)
      values ((select auth.uid()), new.user_id, 'term_ended',
              left(old.position_title || ' · ' || coalesce(office, 'office') || coalesce(' · ' || new.end_reason, ''), 300));
    end if;
  elsif tg_table_name = 'help_office_staff' then
    select name into office from public.help_offices where id = coalesce(new.office_id, old.office_id);
    if tg_op = 'INSERT' then
      insert into public.access_log (actor_id, user_id, action, detail)
      values ((select auth.uid()), new.user_id, 'help_desk_added', coalesce(office, 'office'));
    else
      insert into public.access_log (actor_id, user_id, action, detail)
      values ((select auth.uid()), old.user_id, 'help_desk_removed', coalesce(office, 'office'));
    end if;
  end if;
  return null;
end $$;

drop trigger if exists profiles_log_access on public.profiles;
create trigger profiles_log_access after update of role on public.profiles
  for each row execute function public.log_access_change();
drop trigger if exists publisher_members_log_access on public.publisher_members;
create trigger publisher_members_log_access after insert or update of revoked_at on public.publisher_members
  for each row execute function public.log_access_change();
drop trigger if exists help_office_staff_log_access on public.help_office_staff;
create trigger help_office_staff_log_access after insert or delete on public.help_office_staff
  for each row execute function public.log_access_change();
-- Only the triggers run it; it is not an API.
revoke execute on function public.log_access_change() from public, anon, authenticated;
revoke execute on function public.preset_is_lead(public.role_presets) from public, anon;

-- ---------------------------------------------------------------- give a role
-- One call gives one role. Returns a short sentence for the screen.
-- p_publisher is only needed when more than one office of that kind exists.
create or replace function public.assign_role(
  p_user uuid, p_preset text, p_title text default null, p_months int default null, p_publisher uuid default null
) returns text
language plpgsql security definer set search_path = public as $$
declare
  me      uuid := (select auth.uid());
  r       public.role_presets;
  person  public.profiles;
  pub     public.publishers;
  n_pubs  int;
  v_title  text;
  v_months int;
  cur     public.publisher_members;
begin
  if me is null then raise exception 'Sign in first.' using errcode = '42501'; end if;
  select * into r from public.role_presets where key = p_preset and is_active;
  if not found then raise exception 'That role does not exist.'; end if;
  if p_user = me then raise exception 'You cannot give yourself a role.' using errcode = '42501'; end if;

  select * into person from public.profiles where id = p_user;
  if not found or person.closing_at is not null or person.closed_at is not null then
    raise exception 'That account cannot get a role (it is closed or closing).';
  end if;
  if person.account_type = 'guest' then
    raise exception 'Guests cannot hold roles. Ask them to join with their school email first.';
  end if;

  -- Account roles (staff): super admin only, never a step down.
  if r.grants = 'account' then
    if not public.is_super_admin() then
      raise exception 'Only the super admin gives staff access.' using errcode = '42501';
    end if;
    if person.role = r.account_role then
      raise exception '% already has % access.', person.full_name, r.label;
    end if;
    if person.role in ('admin', 'super_admin') then
      raise exception '% already has more access than %.', person.full_name, r.label;
    end if;
    update public.profiles set role = r.account_role where id = p_user;
    return person.full_name || ' now has ' || r.label || ' access.';
  end if;

  -- Office roles: which office?
  if p_publisher is not null then
    select * into pub from public.publishers where id = p_publisher and kind = r.publisher_kind and is_active;
    if not found then raise exception 'That office does not match this role.'; end if;
  else
    select count(*) into n_pubs from public.publishers where kind = r.publisher_kind and is_active;
    if n_pubs = 0 then raise exception 'There is no active office for this role yet.'; end if;
    if n_pubs > 1 then raise exception 'Pick which office this role is for.'; end if;
    select * into pub from public.publishers where kind = r.publisher_kind and is_active;
  end if;

  -- Super admin gives any role; an office lead gives non-lead roles of their own office.
  if not public.is_super_admin() then
    if not public.can_publish(pub.id, 'manage_members') then
      raise exception 'You can only give roles in offices you lead.' using errcode = '42501';
    end if;
    if public.preset_is_lead(r) then
      raise exception 'Only the super admin gives lead roles.' using errcode = '42501';
    end if;
  end if;

  v_title := coalesce(nullif(btrim(p_title), ''), r.default_title);
  if char_length(v_title) not between 3 and 80 then raise exception 'The position must be 3 to 80 characters.'; end if;
  v_months := least(greatest(coalesce(p_months, r.default_months), 1), 12);

  -- One active role per office: a new role replaces the current one, and the
  -- record shows the move.
  select * into cur from public.publisher_members
  where publisher_id = pub.id and user_id = p_user and revoked_at is null and now() between starts_at and expires_at
  limit 1;
  if found then
    if 'manage_members' = any (cur.scopes) and not public.is_super_admin() then
      raise exception 'Only the super admin changes the role of an office lead.' using errcode = '42501';
    end if;
    if cur.position_title = v_title and cur.scopes @> r.scopes and r.scopes @> cur.scopes then
      raise exception '% is already % in %.', person.full_name, v_title, pub.name;
    end if;
    update public.publisher_members
       set revoked_at = now(), end_kind = 'early', end_reason = left('Moved to ' || v_title, 500)
     where id = cur.id;
  end if;

  insert into public.publisher_members (publisher_id, user_id, position_title, scopes, expires_at, appointed_by)
  values (pub.id, p_user, v_title, r.scopes, now() + make_interval(0, v_months), me);

  return person.full_name || ' is now ' || v_title || ' in ' || pub.name || ' for ' || v_months || ' months.';
end $$;
revoke execute on function public.assign_role(uuid, text, text, int, uuid) from public, anon;
grant execute on function public.assign_role(uuid, text, text, int, uuid) to authenticated;

-- Take staff access away (back to a normal student account). Super admin only;
-- set_user_role keeps the "never lose the last super admin" rule.
create or replace function public.remove_staff_access(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then
    raise exception 'Only the super admin can change staff access.' using errcode = '42501';
  end if;
  if (select role from public.profiles where id = p_user) = 'super_admin' then
    raise exception 'This person is a super admin. That role is not changed from here.';
  end if;
  perform public.set_user_role(p_user, 'student');
end $$;
revoke execute on function public.remove_staff_access(uuid) from public, anon;
grant execute on function public.remove_staff_access(uuid) to authenticated;

-- ------------------------------------------------------------------ the team
-- Everyone who holds a role. The super admin sees all of it; an office lead
-- sees the people in the offices they lead.
create or replace function public.team_overview()
returns table (user_id uuid, full_name text, username text, avatar_path text, account_role text, offices jsonb)
language sql stable security definer set search_path = public as $$
  with mine as (
    select m.publisher_id from public.publisher_members m
    where m.user_id = (select auth.uid()) and m.revoked_at is null
      and now() between m.starts_at and m.expires_at and 'manage_members' = any (m.scopes)
  ),
  seen_offices as (
    select m.user_id,
           jsonb_agg(jsonb_build_object(
             'membership_id', m.id, 'publisher_id', p.id, 'publisher_name', p.name, 'publisher_kind', p.kind,
             'title', m.position_title, 'scopes', m.scopes, 'expires_at', m.expires_at)
             order by p.name) as offices
    from public.publisher_members m join public.publishers p on p.id = m.publisher_id
    where m.revoked_at is null and now() between m.starts_at and m.expires_at
      and (public.is_super_admin() or m.publisher_id in (select publisher_id from mine))
    group by m.user_id
  )
  select pr.id, pr.full_name, pr.username, pr.avatar_path,
         case when public.is_super_admin() then pr.role else null end,
         coalesce(o.offices, '[]'::jsonb)
  from public.profiles pr
  left join seen_offices o on o.user_id = pr.id
  where (o.user_id is not null)
     or (public.is_super_admin() and pr.role in ('staff', 'admin', 'super_admin'))
  order by pr.full_name
$$;
revoke execute on function public.team_overview() from public, anon;
grant execute on function public.team_overview() to authenticated;
