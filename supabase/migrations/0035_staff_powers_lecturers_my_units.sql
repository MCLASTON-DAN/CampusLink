-- CampusLink 0035: smaller staff powers, lecturers in Team & roles, and
-- "My units" with taking / retake / done / dropped.
--
-- 1. Staff was one big switch. It is now three separate powers:
--      moderate  - reports, hidden comments, removing comments, tutor reports, feedback
--      directory - campuses, offices, who teaches which unit
--      announce  - university announcements and pulse polls
--    The old 'staff'/'admin' account role keeps all three, so nothing breaks.
--    Only the super admin gives or takes a power.
--
-- 2. Lecturer is a role like the others, with no end date: it stays until the
--    lecturer is removed (left, resigned, contract ended, let go). The super
--    admin or a directory editor gives and removes it.
--
-- 3. Course messages go to students by their own unit list, not by whatever
--    is on this semester's timetable. A student can mark a unit done or
--    dropped (no more messages) and mark a retake (messages again), in any
--    year or semester.

-- ======================================================== 1. staff powers
create table if not exists public.staff_powers (
  user_id    uuid not null references public.profiles(id) on delete cascade,
  power      text not null check (power in ('moderate', 'directory', 'announce')),
  granted_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (user_id, power)
);
alter table public.staff_powers enable row level security;
drop policy if exists "see own powers" on public.staff_powers;
create policy "see own powers" on public.staff_powers for select to authenticated
  using (user_id = (select auth.uid()) or public.is_super_admin());
revoke all on public.staff_powers from anon, authenticated;
grant select on public.staff_powers to authenticated;

-- The old all-in-one staff role (and the super admin).
create or replace function public.is_full_staff() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles
                 where id = (select auth.uid()) and role in ('staff', 'admin', 'super_admin'));
$$;

create or replace function public.has_power(p_power text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_full_staff()
      or exists (select 1 from public.staff_powers where user_id = (select auth.uid()) and power = p_power);
$$;

-- "Some kind of staff": only for read-only things (dashboard numbers, people
-- search). Anything that changes data asks has_power() for the exact power.
create or replace function public.is_staff() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_full_staff()
      or exists (select 1 from public.staff_powers where user_id = (select auth.uid()));
$$;

revoke execute on function public.is_full_staff() from public, anon;
revoke execute on function public.has_power(text) from public, anon;
grant execute on function public.is_full_staff() to authenticated;
grant execute on function public.has_power(text) to authenticated;

-- announce
drop policy if exists "staff post announcements" on public.announcements;
create policy "staff post announcements" on public.announcements for insert to authenticated
  with check (public.has_power('announce') and author_id = (select auth.uid()));
drop policy if exists "staff write polls" on public.pulse_polls;
create policy "staff write polls" on public.pulse_polls for all to authenticated
  using (public.has_power('announce')) with check (public.has_power('announce'));
create or replace function public.announcement_seen_counts(p_ids uuid[])
returns table(announcement_id uuid, seen integer, reminded_at timestamptz)
language sql stable security definer set search_path = public as $$
  select a.id, (select count(*)::int from public.announcement_views v where v.announcement_id = a.id), a.reminded_at
  from public.announcements a
  where a.id = any (p_ids) and (a.author_id = (select auth.uid()) or public.has_power('announce'));
$$;

-- directory
drop policy if exists "staff write campuses" on public.campuses;
create policy "staff write campuses" on public.campuses for all to authenticated
  using (public.has_power('directory')) with check (public.has_power('directory'));
drop policy if exists "directory editors add offices" on public.help_offices;
create policy "directory editors add offices" on public.help_offices for insert to authenticated
  with check (public.has_power('directory'));
drop policy if exists "directory editors edit offices" on public.help_offices;
create policy "directory editors edit offices" on public.help_offices for update to authenticated
  using (public.has_power('directory')) with check (public.has_power('directory'));
drop policy if exists "staff assign lecturers" on public.course_lecturers;
create policy "staff assign lecturers" on public.course_lecturers for all to authenticated
  using (public.has_power('directory')) with check (public.has_power('directory'));

-- moderate
drop policy if exists "read reports" on public.reports;
create policy "read reports" on public.reports for select to authenticated
  using (reporter_id = (select auth.uid()) or public.has_power('moderate'));
drop policy if exists "staff handle reports" on public.reports;
create policy "staff handle reports" on public.reports for update to authenticated
  using (public.has_power('moderate')) with check (public.has_power('moderate'));
drop policy if exists "see own or staff" on public.tutor_reports;
create policy "see own or staff" on public.tutor_reports for select to authenticated
  using (reporter_id = (select auth.uid()) or public.has_power('moderate'));
drop policy if exists "staff handle" on public.tutor_reports;
create policy "staff handle" on public.tutor_reports for update to authenticated
  using (public.has_power('moderate')) with check (public.has_power('moderate'));
drop policy if exists "read comments" on public.comments;
create policy "read comments" on public.comments for select to authenticated
  using (status = 'visible' or author_id = (select auth.uid()) or public.has_power('moderate'));
drop policy if exists "staff read feedback" on public.feedback;
create policy "staff read feedback" on public.feedback for select to authenticated
  using (public.has_power('moderate'));

create or replace function public.tutor_report_summary()
returns table(tutor_id uuid, tutor_name text, reason text, n integer, pct numeric, total integer, reporters integer, open_reports integer)
language sql stable security definer set search_path = public as $$
  with r as (select * from public.tutor_reports where public.has_power('moderate'))
  select r.tutor_id, p.full_name, r.reason, count(*)::int,
         round(100.0 * count(*) / sum(count(*)) over (partition by r.tutor_id), 1),
         (sum(count(*)) over (partition by r.tutor_id))::int,
         (select count(distinct x.reporter_id)::int from r x where x.tutor_id = r.tutor_id),
         (select count(*)::int from r x where x.tutor_id = r.tutor_id and x.status = 'open')
  from r join public.profiles p on p.id = r.tutor_id
  group by r.tutor_id, p.full_name, r.reason
  order by 6 desc, 4 desc;
$$;

create or replace function public.moderate(p_action text, p_type text, p_id uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare v_title text; v_new text;
begin
  if p_action not in ('remove','restore') then raise exception 'Unknown action'; end if;
  if char_length(coalesce(p_reason,'')) < 20 then
    raise exception 'A clear reason (20+ characters) is required, it will be shown publicly';
  end if;
  v_new := case p_action when 'remove' then 'removed' else 'published' end;
  if p_type = 'comment' then
    if not public.has_power('moderate') then raise exception 'Not allowed' using errcode = '42501'; end if;
    select left(body, 80) into v_title from public.comments where id = p_id;
    update public.comments set status = case p_action when 'remove' then 'removed' else 'visible' end
     where id = p_id;
  elsif p_type = 'post' then
    if not public.is_super_admin() then raise exception 'Only a super admin can act on official posts' using errcode = '42501'; end if;
    select title into v_title from public.posts where id = p_id;
    update public.posts set status = v_new where id = p_id;
  elsif p_type = 'event' then
    if not public.is_super_admin() then raise exception 'Only a super admin can act on events' using errcode = '42501'; end if;
    select title into v_title from public.events where id = p_id;
    update public.events set status = v_new where id = p_id;
  else
    raise exception 'Unknown target type';
  end if;
  if v_title is null then raise exception 'Nothing found to act on'; end if;
  insert into public.moderation_actions (actor_id, target_type, target_id, target_title, action, reason)
  values (auth.uid(), p_type, p_id, v_title, p_action, p_reason);
  update public.reports set status = 'actioned', handled_by = auth.uid(), handled_at = now()
   where target_type = p_type and target_id = p_id and status = 'open';
end $$;

-- Requests sent to no office, and checking results slips for any unit, stay
-- with the old full staff and the super admin (lecturers check their units).
create or replace function public.can_handle_request(p_office uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select case
    when p_office is null then public.is_full_staff()
    else public.handles_office(p_office)
      or (public.is_super_admin()
          and not coalesce((select o.confidential from public.help_offices o where o.id = p_office), false))
  end;
$$;
create or replace function public.can_review_unit(p_code text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_full_staff() or exists (
    select 1 from public.course_lecturers cl
    where cl.lecturer_id = (select auth.uid()) and cl.course_code = public.norm_code(p_code));
$$;

-- Course messages: only lecturers of those units (and the super admin) send them.
drop policy if exists "lecturer posts to own units" on public.course_notices;
create policy "lecturer posts to own units" on public.course_notices for insert to authenticated
  with check (lecturer_id = (select auth.uid()) and (public.is_super_admin() or not exists (
    select 1 from unnest(course_codes) c(c)
    where public.norm_code(c.c) not in (select cl.course_code from public.course_lecturers cl
                                        where cl.lecturer_id = (select auth.uid())))));

-- ================================================= 2. presets: powers, lecturer
alter table public.role_presets drop constraint if exists role_presets_grants_check;
alter table public.role_presets drop constraint if exists role_presets_check;
alter table public.role_presets add column if not exists power text check (power in ('moderate', 'directory', 'announce'));
alter table public.role_presets add constraint role_presets_grants_check
  check (grants in ('office', 'account', 'power', 'lecturer'));
alter table public.role_presets add constraint role_presets_check check (
     (grants = 'office'   and publisher_kind is not null and account_role is null and power is null and cardinality(scopes) > 0 and default_title is not null)
  or (grants = 'account'  and account_role is not null and publisher_kind is null and power is null and cardinality(scopes) = 0)
  or (grants = 'power'    and power is not null and publisher_kind is null and account_role is null and cardinality(scopes) = 0)
  or (grants = 'lecturer' and power is null and publisher_kind is null and account_role is null and cardinality(scopes) = 0));

-- Lead = super admin only: appoints others, or reaches the whole app.
create or replace function public.preset_is_lead(p public.role_presets) returns boolean
language sql immutable set search_path = public as $$
  select p.grants in ('account', 'power') or 'manage_members' = any (p.scopes)
$$;
revoke execute on function public.preset_is_lead(public.role_presets) from public, anon;

-- The all-in-one staff role is no longer offered; give the exact powers instead.
update public.role_presets set is_active = false where key = 'staff';

insert into public.role_presets (key, label, description, grants, power, icon, sort) values
  ('moderator', 'Moderator',
   'Handles reports: hides or restores comments, closes reports, checks tutor reports and reads student feedback.',
   'power', 'moderate', 'moderate', 80),
  ('directory_editor', 'Directory editor',
   'Keeps campus information right: edits campuses and offices, and chooses who teaches which unit.',
   'power', 'directory', 'directory', 82),
  ('announcer', 'Announcer',
   'Posts university-wide announcements and quick polls for all students.',
   'power', 'announce', 'announce', 84)
on conflict (key) do nothing;
insert into public.role_presets (key, label, description, grants, icon, sort) values
  ('lecturer', 'Lecturer',
   'Messages the students of the units they teach and checks their results slips. Orange tick. Stays until removed.',
   'lecturer', 'lecturer', 70)
on conflict (key) do nothing;

-- Give a role. p_units is only for Lecturer (unit codes like BIT1101).
drop function if exists public.assign_role(uuid, text, text, int, uuid);
create or replace function public.assign_role(
  p_user uuid, p_preset text, p_title text default null, p_months int default null,
  p_publisher uuid default null, p_units text[] default null
) returns text
language plpgsql security definer set search_path = public as $$
declare
  me       uuid := (select auth.uid());
  r        public.role_presets;
  person   public.profiles;
  pub      public.publishers;
  n_pubs   int;
  v_title  text;
  v_months int;
  v_units  text[];
  v_new    int;
  cur      public.publisher_members;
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

  -- Staff powers: super admin only.
  if r.grants in ('account', 'power') then
    if not public.is_super_admin() then
      raise exception 'Only the super admin gives staff powers.' using errcode = '42501';
    end if;
    if person.role in ('staff', 'admin', 'super_admin') then
      raise exception '% already has every staff power.', person.full_name;
    end if;
    if r.grants = 'account' then
      update public.profiles set role = r.account_role where id = p_user;
      return person.full_name || ' now has ' || r.label || ' access.';
    end if;
    insert into public.staff_powers (user_id, power, granted_by) values (p_user, r.power, me)
    on conflict do nothing;
    if not found then raise exception '% is already %.', person.full_name, r.label; end if;
    insert into public.notifications (user_id, kind, title, body, link)
    values (p_user, 'access', 'You are now ' || r.label, r.description, '/profile');
    return person.full_name || ' is now ' || r.label || '.';
  end if;

  -- Lecturer: super admin or a directory editor. No end date.
  if r.grants = 'lecturer' then
    if not public.has_power('directory') then
      raise exception 'Only the super admin or a directory editor gives the lecturer role.' using errcode = '42501';
    end if;
    select coalesce(array_agg(distinct c), '{}') into v_units
    from (select public.norm_code(u) c from unnest(coalesce(p_units, '{}')) u) x
    where char_length(c) between 3 and 20;
    if cardinality(v_units) = 0 then raise exception 'Add at least one unit code, like BIT1101.'; end if;
    if cardinality(v_units) > 30 then raise exception 'At most 30 units at a time.'; end if;
    insert into public.course_lecturers (course_code, lecturer_id, assigned_by)
    select u, p_user, me from unnest(v_units) u
    on conflict do nothing;
    get diagnostics v_new = row_count;
    if v_new = 0 then raise exception '% already teaches all of those units.', person.full_name; end if;
    insert into public.notifications (user_id, kind, title, body, link)
    values (p_user, 'access', 'You are now a lecturer on CampusLink',
            'Units: ' || array_to_string(v_units, ', ') || '. You can message their students from Courses.', '/courses');
    return person.full_name || ' now teaches ' || array_to_string(v_units, ', ') || '.';
  end if;

  -- Office roles.
  if p_publisher is not null then
    select * into pub from public.publishers where id = p_publisher and kind = r.publisher_kind and is_active;
    if not found then raise exception 'That office does not match this role.'; end if;
  else
    select count(*) into n_pubs from public.publishers where kind = r.publisher_kind and is_active;
    if n_pubs = 0 then raise exception 'There is no active office for this role yet.'; end if;
    if n_pubs > 1 then raise exception 'Pick which office this role is for.'; end if;
    select * into pub from public.publishers where kind = r.publisher_kind and is_active;
  end if;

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
revoke execute on function public.assign_role(uuid, text, text, int, uuid, text[]) from public, anon;
grant execute on function public.assign_role(uuid, text, text, int, uuid, text[]) to authenticated;

create or replace function public.remove_staff_power(p_user uuid, p_power text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then
    raise exception 'Only the super admin can change staff powers.' using errcode = '42501';
  end if;
  delete from public.staff_powers where user_id = p_user and power = p_power;
  if not found then raise exception 'They do not have that power.'; end if;
  insert into public.notifications (user_id, kind, title, body, link)
  values (p_user, 'access', 'A staff power was removed',
          case p_power when 'moderate' then 'Moderator' when 'directory' then 'Directory editor' else 'Announcer' end
          || ' access has ended.', '/profile');
end $$;
revoke execute on function public.remove_staff_power(uuid, text) from public, anon;
grant execute on function public.remove_staff_power(uuid, text) to authenticated;

-- Remove a lecturer completely (left, resigned, contract ended, let go).
-- Their old messages stay; they can no longer send new ones.
create or replace function public.remove_lecturer(p_user uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.has_power('directory') then
    raise exception 'Only the super admin or a directory editor removes lecturers.' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Give a short reason.'; end if;
  delete from public.course_lecturers where lecturer_id = p_user;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'They are not a lecturer.'; end if;
  insert into public.access_log (actor_id, user_id, action, detail)
  values ((select auth.uid()), p_user, 'lecturer_removed', left(btrim(p_reason), 300));
  insert into public.notifications (user_id, kind, title, body, link)
  values (p_user, 'access', 'Your lecturer role has ended', left(btrim(p_reason), 200), '/profile');
end $$;
revoke execute on function public.remove_lecturer(uuid, text) from public, anon;
grant execute on function public.remove_lecturer(uuid, text) to authenticated;

-- Log every change of powers and units too.
alter table public.access_log drop constraint if exists access_log_action_check;
alter table public.access_log add constraint access_log_action_check check (action in (
  'role_changed', 'appointed', 'term_ended', 'help_desk_added', 'help_desk_removed',
  'power_added', 'power_removed', 'unit_added', 'unit_removed', 'lecturer_removed'));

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
  elsif tg_table_name = 'staff_powers' then
    if tg_op = 'INSERT' then
      insert into public.access_log (actor_id, user_id, action, detail) values ((select auth.uid()), new.user_id, 'power_added', new.power);
    else
      insert into public.access_log (actor_id, user_id, action, detail) values ((select auth.uid()), old.user_id, 'power_removed', old.power);
    end if;
  elsif tg_table_name = 'course_lecturers' then
    if tg_op = 'INSERT' then
      insert into public.access_log (actor_id, user_id, action, detail) values ((select auth.uid()), new.lecturer_id, 'unit_added', new.course_code);
    else
      insert into public.access_log (actor_id, user_id, action, detail) values ((select auth.uid()), old.lecturer_id, 'unit_removed', old.course_code);
    end if;
  end if;
  return null;
end $$;
revoke execute on function public.log_access_change() from public, anon, authenticated;

drop trigger if exists staff_powers_log_access on public.staff_powers;
create trigger staff_powers_log_access after insert or delete on public.staff_powers
  for each row execute function public.log_access_change();
drop trigger if exists course_lecturers_log_access on public.course_lecturers;
create trigger course_lecturers_log_access after insert or delete on public.course_lecturers
  for each row execute function public.log_access_change();

-- The team: now with powers and lecturer units.
drop function if exists public.team_overview();
create or replace function public.team_overview()
returns table (user_id uuid, full_name text, username text, avatar_path text, account_role text,
               powers text[], units text[], offices jsonb)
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
  ),
  pw as (select s.user_id, array_agg(s.power order by s.power) powers from public.staff_powers s
         where public.is_super_admin() group by s.user_id),
  un as (select cl.lecturer_id user_id, array_agg(cl.course_code order by cl.course_code) units from public.course_lecturers cl
         where public.has_power('directory') group by cl.lecturer_id)
  select pr.id, pr.full_name, pr.username, pr.avatar_path,
         case when public.is_super_admin() then pr.role else null end,
         coalesce(pw.powers, '{}'), coalesce(un.units, '{}'),
         coalesce(o.offices, '[]'::jsonb)
  from public.profiles pr
  left join seen_offices o on o.user_id = pr.id
  left join pw on pw.user_id = pr.id
  left join un on un.user_id = pr.id
  where o.user_id is not null or pw.user_id is not null or un.user_id is not null
     or (public.is_super_admin() and pr.role in ('staff', 'admin', 'super_admin'))
  order by pr.full_name
$$;
revoke execute on function public.team_overview() from public, anon;
grant execute on function public.team_overview() to authenticated;

-- ============================================================ 3. my units
create table if not exists public.student_units (
  user_id     uuid not null references public.profiles(id) on delete cascade,
  course_code text not null check (char_length(course_code) between 3 and 20),
  course_name text check (course_name is null or char_length(course_name) <= 120),
  status      text not null default 'taking' check (status in ('taking', 'retake', 'done', 'dropped')),
  source      text not null default 'manual' check (source in ('timetable', 'manual')),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  primary key (user_id, course_code)
);
create index if not exists student_units_code_idx on public.student_units (course_code) where status in ('taking', 'retake');

create or replace function public.student_units_clean() returns trigger
language plpgsql set search_path = public as $$
begin
  new.course_code := public.norm_code(new.course_code);
  new.course_name := left(nullif(btrim(coalesce(new.course_name, '')), ''), 120);
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists student_units_clean on public.student_units;
create trigger student_units_clean before insert or update on public.student_units
  for each row execute function public.student_units_clean();

alter table public.student_units enable row level security;
drop policy if exists "own units" on public.student_units;
create policy "own units" on public.student_units for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
revoke all on public.student_units from anon;
grant select, insert, update, delete on public.student_units to authenticated;

-- A unit on the timetable joins My units as "taking". Its status is never
-- changed by the timetable: only the student marks done, dropped or retake.
create or replace function public.units_from_timetable() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if char_length(public.norm_code(new.course_code)) between 3 and 20 then
    insert into public.student_units (user_id, course_code, course_name, status, source)
    values (new.user_id, new.course_code, new.course_name, 'taking', 'timetable')
    on conflict (user_id, course_code) do update
      set course_name = coalesce(public.student_units.course_name, excluded.course_name);
  end if;
  return null;
end $$;
revoke execute on function public.units_from_timetable() from public, anon, authenticated;
drop trigger if exists timetable_units on public.timetable_entries;
create trigger timetable_units after insert on public.timetable_entries
  for each row execute function public.units_from_timetable();

insert into public.student_units (user_id, course_code, course_name, status, source)
select distinct on (t.user_id, public.norm_code(t.course_code))
       t.user_id, public.norm_code(t.course_code), t.course_name, 'taking', 'timetable'
from public.timetable_entries t
where char_length(public.norm_code(t.course_code)) between 3 and 20
on conflict do nothing;

-- Units I'm taking or retaking: who reads and receives course messages.
create or replace function public.my_course_codes() returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(course_code), '{}') from public.student_units
  where user_id = (select auth.uid()) and status in ('taking', 'retake');
$$;

create or replace function public.notify_course_notice() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications (user_id, kind, title, body, link, priority)
  select distinct u.user_id, 'course',
         array_to_string(new.course_codes, ', ') || ': ' || new.title,
         left(new.body, 200), '/courses', new.priority
  from public.student_units u
  where u.course_code = any (new.course_codes) and u.status in ('taking', 'retake')
    and u.user_id <> new.lecturer_id;
  return null;
end $$;

create or replace function public.notify_exam_paper() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' or new.exam_date is distinct from old.exam_date
     or new.start_time is distinct from old.start_time or new.room is distinct from old.room then
    insert into public.notifications (user_id, kind, title, body, link)
    select distinct u.user_id, 'course',
           case when tg_op = 'INSERT' then 'Exam date out: ' else 'Exam changed: ' end || new.course_code,
           to_char(new.exam_date, 'Dy DD Mon') || ' at ' || to_char(new.start_time, 'HH24:MI')
             || coalesce(' · ' || new.room, ''),
           '/exams'
      from public.student_units u
     where u.course_code = public.norm_code(new.course_code) and u.status in ('taking', 'retake');
  end if;
  return null;
end $$;

-- A closed account keeps no units and no staff powers.
create or replace function public.closed_account_cleanup() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from public.student_units where user_id = new.id;
  delete from public.staff_powers where user_id = new.id;
  return null;
end $$;
revoke execute on function public.closed_account_cleanup() from public, anon, authenticated;
drop trigger if exists profiles_closed_cleanup on public.profiles;
create trigger profiles_closed_cleanup after update of closed_at on public.profiles
  for each row when (new.closed_at is not null and old.closed_at is null)
  execute function public.closed_account_cleanup();
