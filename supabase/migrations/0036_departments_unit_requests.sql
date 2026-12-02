-- CampusLink 0036: departments, heads of department, and lecturers asking
-- for units.
--
-- * A department owns unit-code prefixes (Department of IT: BIT, BSE). Each
--   prefix belongs to one department only, so every unit has one owner.
-- * The super admin appoints heads of department (up to 3 per department:
--   head and deputies) from Team & roles.
-- * A lecturer asks for a unit; the head of that unit's department decides.
--   A department with no head yet: directory editors decide. The super admin
--   can always decide. Nobody decides their own request.
-- * A lecturer can stop teaching a unit alone (giving up power needs no
--   approval). Directory editors can remove one unit from a lecturer.

-- ------------------------------------------------------------ departments
create table if not exists public.departments (
  id            uuid primary key default gen_random_uuid(),
  name          text not null unique check (char_length(name) between 3 and 80),
  faculty       text check (faculty is null or char_length(faculty) between 2 and 80),
  unit_prefixes text[] not null default '{}'
                check (cardinality(unit_prefixes) <= 20 and array_to_string(unit_prefixes, ',') ~ '^([A-Z]{2,6}(,|$))*$'),
  is_active     boolean not null default true,
  created_at    timestamptz not null default now()
);

-- Capitals, no repeats; one prefix belongs to one department only.
create or replace function public.departments_clean() returns trigger
language plpgsql set search_path = public as $$
declare clash text;
begin
  new.name := btrim(new.name);
  new.faculty := nullif(btrim(coalesce(new.faculty, '')), '');
  new.unit_prefixes := coalesce((select array_agg(distinct upper(btrim(p)) order by upper(btrim(p)))
                                 from unnest(new.unit_prefixes) p where btrim(p) <> ''), '{}');
  select d.name into clash from public.departments d
   where d.id <> new.id and d.is_active and d.unit_prefixes && new.unit_prefixes limit 1;
  if clash is not null then
    raise exception 'Some of those unit codes already belong to %.', clash;
  end if;
  return new;
end $$;
drop trigger if exists departments_clean on public.departments;
create trigger departments_clean before insert or update on public.departments
  for each row execute function public.departments_clean();

alter table public.departments enable row level security;
drop policy if exists "read departments" on public.departments;
create policy "read departments" on public.departments for select to authenticated using (true);
drop policy if exists "directory edits departments" on public.departments;
create policy "directory edits departments" on public.departments for insert to authenticated
  with check (public.has_power('directory'));
drop policy if exists "directory updates departments" on public.departments;
create policy "directory updates departments" on public.departments for update to authenticated
  using (public.has_power('directory')) with check (public.has_power('directory'));
revoke all on public.departments from anon;
grant select, insert, update on public.departments to authenticated;

-- "BIT1101" -> "BIT"
create or replace function public.unit_prefix(p_code text) returns text
language sql immutable set search_path = public as $$
  select regexp_replace(public.norm_code(p_code), '[^A-Z].*$', '')
$$;

create or replace function public.department_of_unit(p_code text) returns uuid
language sql stable security definer set search_path = public as $$
  select id from public.departments
  where is_active and public.unit_prefix(p_code) = any (unit_prefixes) limit 1
$$;

-- ------------------------------------------------------ heads of department
create table if not exists public.department_heads (
  department_id uuid not null references public.departments(id) on delete cascade,
  user_id       uuid not null references public.profiles(id) on delete cascade,
  appointed_by  uuid references public.profiles(id) on delete set null,
  created_at    timestamptz not null default now(),
  primary key (department_id, user_id)
);
alter table public.department_heads enable row level security;
drop policy if exists "read department heads" on public.department_heads;
create policy "read department heads" on public.department_heads for select to authenticated using (true);
revoke all on public.department_heads from anon, authenticated;
grant select on public.department_heads to authenticated;

create or replace function public.is_department_head(p_department uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.department_heads
                 where department_id = p_department and user_id = (select auth.uid()))
$$;
revoke execute on function public.is_department_head(uuid) from public, anon;
grant execute on function public.is_department_head(uuid) to authenticated;

-- ---------------------------------------------------------- unit requests
create table if not exists public.unit_requests (
  id             uuid primary key default gen_random_uuid(),
  lecturer_id    uuid not null references public.profiles(id) on delete cascade,
  course_code    text not null check (char_length(course_code) between 3 and 20),
  note           text check (note is null or char_length(note) <= 300),
  department_id  uuid references public.departments(id) on delete set null,
  status         text not null default 'pending' check (status in ('pending', 'approved', 'declined', 'cancelled')),
  decided_by     uuid references public.profiles(id) on delete set null,
  decided_at     timestamptz,
  decline_reason text check (decline_reason is null or char_length(decline_reason) <= 300),
  created_at     timestamptz not null default now()
);
create index if not exists unit_requests_pending_idx on public.unit_requests (status, department_id) where status = 'pending';
create unique index if not exists unit_requests_one_pending on public.unit_requests (lecturer_id, course_code) where status = 'pending';

-- Who decides a request: that department's heads; with no head, directory
-- editors; the super admin always. Never the person who asked.
create or replace function public.can_decide_unit_request(p_lecturer uuid, p_department uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p_lecturer <> (select auth.uid()) and (
    public.is_super_admin()
    or (p_department is not null and public.is_department_head(p_department))
    or (public.has_power('directory') and not exists (
          select 1 from public.department_heads h where h.department_id = p_department)))
$$;
revoke execute on function public.can_decide_unit_request(uuid, uuid) from public, anon;
grant execute on function public.can_decide_unit_request(uuid, uuid) to authenticated;

alter table public.unit_requests enable row level security;
drop policy if exists "see own or decide" on public.unit_requests;
create policy "see own or decide" on public.unit_requests for select to authenticated
  using (lecturer_id = (select auth.uid()) or public.can_decide_unit_request(lecturer_id, department_id));
revoke all on public.unit_requests from anon, authenticated;
grant select on public.unit_requests to authenticated;

-- People told about a new request: the department's heads; else directory
-- editors; else the super admin.
create or replace function public.unit_request_deciders(p_department uuid, p_lecturer uuid) returns setof uuid
language plpgsql stable security definer set search_path = public as $$
begin
  if p_department is not null and exists (select 1 from public.department_heads where department_id = p_department) then
    return query select user_id from public.department_heads where department_id = p_department and user_id <> p_lecturer;
    return;
  end if;
  if exists (select 1 from public.staff_powers where power = 'directory' and user_id <> p_lecturer) then
    return query select user_id from public.staff_powers where power = 'directory' and user_id <> p_lecturer;
    return;
  end if;
  return query select id from public.profiles where role = 'super_admin' and id <> p_lecturer;
end $$;
revoke execute on function public.unit_request_deciders(uuid, uuid) from public, anon, authenticated;

create or replace function public.request_unit(p_code text, p_note text default null) returns text
language plpgsql security definer set search_path = public as $$
declare
  me     uuid := (select auth.uid());
  v_code text := public.norm_code(p_code);
  v_dept uuid;
  v_name text;
begin
  if me is null then raise exception 'Sign in first.' using errcode = '42501'; end if;
  if not exists (select 1 from public.course_lecturers where lecturer_id = me) then
    raise exception 'Only lecturers can ask for units. Ask the super admin to add you as a lecturer first.' using errcode = '42501';
  end if;
  if char_length(v_code) not between 3 and 20 or public.unit_prefix(v_code) = '' then
    raise exception 'Type a unit code like BIT1101.';
  end if;
  if exists (select 1 from public.course_lecturers where lecturer_id = me and course_code = v_code) then
    raise exception 'You already teach %.', v_code;
  end if;
  if exists (select 1 from public.unit_requests where lecturer_id = me and course_code = v_code and status = 'pending') then
    raise exception 'You already asked for %. Wait for the answer.', v_code;
  end if;
  if (select count(*) from public.unit_requests where lecturer_id = me and status = 'pending') >= 10 then
    raise exception 'You have 10 requests waiting. Wait for answers before asking for more.';
  end if;
  if exists (select 1 from public.unit_requests where lecturer_id = me and course_code = v_code
             and status = 'declined' and decided_at > now() - interval '7 days') then
    raise exception '% was declined less than 7 days ago. Talk to your head of department first.', v_code;
  end if;
  v_dept := public.department_of_unit(v_code);
  insert into public.unit_requests (lecturer_id, course_code, note, department_id)
  values (me, v_code, nullif(btrim(coalesce(p_note, '')), ''), v_dept);
  select full_name into v_name from public.profiles where id = me;
  insert into public.notifications (user_id, kind, title, body, link)
  select d, 'access', v_name || ' asks to teach ' || v_code,
         coalesce(left(nullif(btrim(coalesce(p_note, '')), ''), 160), 'Approve or decline in Unit requests.'), '/courses/requests'
  from public.unit_request_deciders(v_dept, me) d;
  return 'Asked for ' || v_code || '. You will get a notification when it is decided.';
end $$;
revoke execute on function public.request_unit(text, text) from public, anon;
grant execute on function public.request_unit(text, text) to authenticated;

create or replace function public.cancel_unit_request(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.unit_requests set status = 'cancelled', decided_at = now()
   where id = p_id and lecturer_id = (select auth.uid()) and status = 'pending';
  if not found then raise exception 'That request is no longer waiting.'; end if;
end $$;
revoke execute on function public.cancel_unit_request(uuid) from public, anon;
grant execute on function public.cancel_unit_request(uuid) to authenticated;

create or replace function public.decide_unit_request(p_id uuid, p_approve boolean, p_reason text default null) returns text
language plpgsql security definer set search_path = public as $$
declare
  me  uuid := (select auth.uid());
  req public.unit_requests;
  who text;
begin
  select * into req from public.unit_requests where id = p_id for update;
  if not found or req.status <> 'pending' then raise exception 'That request is no longer waiting.'; end if;
  if not public.can_decide_unit_request(req.lecturer_id, req.department_id) then
    raise exception 'Only the head of this department decides this request.' using errcode = '42501';
  end if;
  select full_name into who from public.profiles where id = req.lecturer_id;
  if p_approve then
    if not exists (select 1 from public.course_lecturers where lecturer_id = req.lecturer_id) then
      raise exception '% is no longer a lecturer.', who;
    end if;
    insert into public.course_lecturers (course_code, lecturer_id, assigned_by)
    values (req.course_code, req.lecturer_id, me) on conflict do nothing;
    update public.unit_requests set status = 'approved', decided_by = me, decided_at = now() where id = p_id;
    insert into public.notifications (user_id, kind, title, body, link)
    values (req.lecturer_id, 'access', 'You now teach ' || req.course_code,
            'Your request was approved. You can message its students from Courses.', '/courses');
    return who || ' now teaches ' || req.course_code || '.';
  end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Give a short reason for declining.'; end if;
  update public.unit_requests set status = 'declined', decided_by = me, decided_at = now(),
         decline_reason = left(btrim(p_reason), 300) where id = p_id;
  insert into public.notifications (user_id, kind, title, body, link)
  values (req.lecturer_id, 'access', 'Request for ' || req.course_code || ' declined', left(btrim(p_reason), 200), '/courses/teaching');
  return 'Declined. ' || who || ' was told why.';
end $$;
revoke execute on function public.decide_unit_request(uuid, boolean, text) from public, anon;
grant execute on function public.decide_unit_request(uuid, boolean, text) to authenticated;

-- Requests I can decide, oldest first, with names.
create or replace function public.unit_request_queue()
returns table (id uuid, lecturer_id uuid, lecturer_name text, lecturer_username text, course_code text, note text,
               department_name text, created_at timestamptz, current_units text[])
language sql stable security definer set search_path = public as $$
  select r.id, r.lecturer_id, p.full_name, p.username, r.course_code, r.note, d.name, r.created_at,
         coalesce((select array_agg(cl.course_code order by cl.course_code) from public.course_lecturers cl
                   where cl.lecturer_id = r.lecturer_id), '{}')
  from public.unit_requests r
  join public.profiles p on p.id = r.lecturer_id
  left join public.departments d on d.id = r.department_id
  where r.status = 'pending' and public.can_decide_unit_request(r.lecturer_id, r.department_id)
  order by r.created_at
$$;
revoke execute on function public.unit_request_queue() from public, anon;
grant execute on function public.unit_request_queue() to authenticated;

-- A lecturer stops teaching one unit alone. Old messages stay.
create or replace function public.drop_my_unit(p_code text) returns void
language plpgsql security definer set search_path = public as $$
begin
  delete from public.course_lecturers where lecturer_id = (select auth.uid()) and course_code = public.norm_code(p_code);
  if not found then raise exception 'You do not teach that unit.'; end if;
end $$;
revoke execute on function public.drop_my_unit(text) from public, anon;
grant execute on function public.drop_my_unit(text) to authenticated;

-- Directory editors remove one unit from a lecturer.
create or replace function public.remove_lecturer_unit(p_user uuid, p_code text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_power('directory') then
    raise exception 'Only the super admin or a directory editor changes lecturers'' units.' using errcode = '42501';
  end if;
  delete from public.course_lecturers where lecturer_id = p_user and course_code = public.norm_code(p_code);
  if not found then raise exception 'They do not teach that unit.'; end if;
  insert into public.notifications (user_id, kind, title, body, link)
  values (p_user, 'access', 'You no longer teach ' || public.norm_code(p_code), 'Messages you already sent stay.', '/courses');
end $$;
revoke execute on function public.remove_lecturer_unit(uuid, text) from public, anon;
grant execute on function public.remove_lecturer_unit(uuid, text) to authenticated;

create or replace function public.remove_department_head(p_user uuid, p_department uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_name text;
begin
  if not public.is_super_admin() then
    raise exception 'Only the super admin changes heads of department.' using errcode = '42501';
  end if;
  delete from public.department_heads where user_id = p_user and department_id = p_department;
  if not found then raise exception 'They are not head of that department.'; end if;
  select name into v_name from public.departments where id = p_department;
  insert into public.notifications (user_id, kind, title, body, link)
  values (p_user, 'access', 'You are no longer head of ' || coalesce(v_name, 'the department'),
          'Unit requests for it no longer come to you.', '/profile');
end $$;
revoke execute on function public.remove_department_head(uuid, uuid) from public, anon;
grant execute on function public.remove_department_head(uuid, uuid) to authenticated;

-- ------------------------------------------------- presets + access log
alter table public.role_presets drop constraint if exists role_presets_grants_check;
alter table public.role_presets drop constraint if exists role_presets_check;
alter table public.role_presets add constraint role_presets_grants_check
  check (grants in ('office', 'account', 'power', 'lecturer', 'department'));
alter table public.role_presets add constraint role_presets_check check (
     (grants = 'office'   and publisher_kind is not null and account_role is null and power is null and cardinality(scopes) > 0 and default_title is not null)
  or (grants = 'account'  and account_role is not null and publisher_kind is null and power is null and cardinality(scopes) = 0)
  or (grants = 'power'    and power is not null and publisher_kind is null and account_role is null and cardinality(scopes) = 0)
  or (grants in ('lecturer', 'department') and power is null and publisher_kind is null and account_role is null and cardinality(scopes) = 0));

create or replace function public.preset_is_lead(p public.role_presets) returns boolean
language sql immutable set search_path = public as $$
  select p.grants in ('account', 'power', 'department') or 'manage_members' = any (p.scopes)
$$;
revoke execute on function public.preset_is_lead(public.role_presets) from public, anon;

insert into public.role_presets (key, label, description, grants, icon, sort) values
  ('head_of_department', 'Head of department',
   'Approves or declines lecturers'' requests to teach the department''s units. Up to 3 per department.',
   'department', 'department', 75)
on conflict (key) do nothing;

alter table public.access_log drop constraint if exists access_log_action_check;
alter table public.access_log add constraint access_log_action_check check (action in (
  'role_changed', 'appointed', 'term_ended', 'help_desk_added', 'help_desk_removed',
  'power_added', 'power_removed', 'unit_added', 'unit_removed', 'lecturer_removed',
  'head_added', 'head_removed'));

create or replace function public.log_department_head() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_name text;
begin
  select name into v_name from public.departments where id = coalesce(new.department_id, old.department_id);
  insert into public.access_log (actor_id, user_id, action, detail)
  values ((select auth.uid()), coalesce(new.user_id, old.user_id),
          case when tg_op = 'INSERT' then 'head_added' else 'head_removed' end, coalesce(v_name, 'department'));
  return null;
end $$;
revoke execute on function public.log_department_head() from public, anon, authenticated;
drop trigger if exists department_heads_log on public.department_heads;
create trigger department_heads_log after insert or delete on public.department_heads
  for each row execute function public.log_department_head();

-- assign_role learns "department" (head of department; super admin only).
drop function if exists public.assign_role(uuid, text, text, int, uuid, text[]);
create or replace function public.assign_role(
  p_user uuid, p_preset text, p_title text default null, p_months int default null,
  p_publisher uuid default null, p_units text[] default null, p_department uuid default null
) returns text
language plpgsql security definer set search_path = public as $$
declare
  me       uuid := (select auth.uid());
  r        public.role_presets;
  person   public.profiles;
  pub      public.publishers;
  dept     public.departments;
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

  if r.grants = 'department' then
    if not public.is_super_admin() then
      raise exception 'Only the super admin appoints heads of department.' using errcode = '42501';
    end if;
    select * into dept from public.departments where id = p_department and is_active;
    if not found then raise exception 'Pick the department.'; end if;
    if (select count(*) from public.department_heads where department_id = dept.id) >= 3 then
      raise exception '% already has 3 heads. Remove one first.', dept.name;
    end if;
    insert into public.department_heads (department_id, user_id, appointed_by) values (dept.id, p_user, me)
    on conflict do nothing;
    if not found then raise exception '% is already head of %.', person.full_name, dept.name; end if;
    insert into public.notifications (user_id, kind, title, body, link)
    values (p_user, 'access', 'You are now head of ' || dept.name,
            'Lecturers'' requests to teach its units come to you in Unit requests.', '/courses/requests');
    return person.full_name || ' is now head of ' || dept.name || '.';
  end if;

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
revoke execute on function public.assign_role(uuid, text, text, int, uuid, text[], uuid) from public, anon;
grant execute on function public.assign_role(uuid, text, text, int, uuid, text[], uuid) to authenticated;

-- The team, now with heads of department.
drop function if exists public.team_overview();
create or replace function public.team_overview()
returns table (user_id uuid, full_name text, username text, avatar_path text, account_role text,
               powers text[], units text[], offices jsonb, heads jsonb)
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
         where public.has_power('directory') group by cl.lecturer_id),
  hd as (select h.user_id, jsonb_agg(jsonb_build_object('department_id', d.id, 'name', d.name) order by d.name) heads
         from public.department_heads h join public.departments d on d.id = h.department_id
         where public.has_power('directory') group by h.user_id)
  select pr.id, pr.full_name, pr.username, pr.avatar_path,
         case when public.is_super_admin() then pr.role else null end,
         coalesce(pw.powers, '{}'), coalesce(un.units, '{}'),
         coalesce(o.offices, '[]'::jsonb), coalesce(hd.heads, '[]'::jsonb)
  from public.profiles pr
  left join seen_offices o on o.user_id = pr.id
  left join pw on pw.user_id = pr.id
  left join un on un.user_id = pr.id
  left join hd on hd.user_id = pr.id
  where o.user_id is not null or pw.user_id is not null or un.user_id is not null or hd.user_id is not null
     or (public.is_super_admin() and pr.role in ('staff', 'admin', 'super_admin'))
  order by pr.full_name
$$;
revoke execute on function public.team_overview() from public, anon;
grant execute on function public.team_overview() to authenticated;

-- A closed account heads no department and asks for nothing.
create or replace function public.closed_account_cleanup() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from public.student_units where user_id = new.id;
  delete from public.staff_powers where user_id = new.id;
  delete from public.department_heads where user_id = new.id;
  update public.unit_requests set status = 'cancelled', decided_at = now() where lecturer_id = new.id and status = 'pending';
  return null;
end $$;
revoke execute on function public.closed_account_cleanup() from public, anon, authenticated;

-- Not part of the public API.
revoke execute on function public.department_of_unit(text) from public, anon;
grant execute on function public.department_of_unit(text) to authenticated;
revoke execute on function public.departments_clean() from public, anon, authenticated;
