-- 0038: ready for thousands of students.
-- Every change here came from a test with 5,000 pretend students, 2,000 posts
-- and 300,000 alerts on a copy of the database. Who may do what stays the
-- same, except where a section says it fixes a hole.

-- ------------------------------------------------------------ 1. missing indexes
create index if not exists access_log_actor_idx on public.access_log (actor_id);
create index if not exists attachments_uploaded_by_idx on public.attachments (uploaded_by);
create index if not exists department_heads_user_idx on public.department_heads (user_id);
create index if not exists department_heads_appointed_by_idx on public.department_heads (appointed_by);
create index if not exists push_tokens_session_idx on public.push_tokens (session_id);
create index if not exists session_devices_user_idx on public.session_devices (user_id);
create index if not exists session_labels_user_idx on public.session_labels (user_id);
create index if not exists staff_powers_granted_by_idx on public.staff_powers (granted_by);
create index if not exists unit_requests_decided_by_idx on public.unit_requests (decided_by);
create index if not exists unit_requests_department_idx on public.unit_requests (department_id);
create index if not exists announcements_feed_idx on public.announcements (is_pinned desc, created_at desc);

-- ------------------------------------------------------------ 2. one rule per read
-- "for all" write rules were also checked on every read. Split into the three
-- writes. "(select f())" makes the database work the answer out once per
-- request instead of once per row.
drop policy if exists "super admin settings" on public.app_settings;
create policy "super admin settings (add)" on public.app_settings for insert to authenticated with check ((select public.is_super_admin()));
create policy "super admin settings (change)" on public.app_settings for update to authenticated using ((select public.is_super_admin())) with check ((select public.is_super_admin()));
create policy "super admin settings (delete)" on public.app_settings for delete to authenticated using ((select public.is_super_admin()));
drop policy if exists "staff write campuses" on public.campuses;
create policy "staff write campuses (add)" on public.campuses for insert to authenticated with check ((select public.has_power('directory')));
create policy "staff write campuses (change)" on public.campuses for update to authenticated using ((select public.has_power('directory'))) with check ((select public.has_power('directory')));
create policy "staff write campuses (delete)" on public.campuses for delete to authenticated using ((select public.has_power('directory')));
drop policy if exists "staff assign lecturers" on public.course_lecturers;
create policy "staff assign lecturers (add)" on public.course_lecturers for insert to authenticated with check ((select public.has_power('directory')));
create policy "staff assign lecturers (change)" on public.course_lecturers for update to authenticated using ((select public.has_power('directory'))) with check ((select public.has_power('directory')));
create policy "staff assign lecturers (delete)" on public.course_lecturers for delete to authenticated using ((select public.has_power('directory')));
drop policy if exists "exams office writes papers" on public.exam_papers;
create policy "exams office writes papers (add)" on public.exam_papers for insert to authenticated with check ((select public.can_manage_exams()));
create policy "exams office writes papers (change)" on public.exam_papers for update to authenticated using ((select public.can_manage_exams())) with check ((select public.can_manage_exams()));
create policy "exams office writes papers (delete)" on public.exam_papers for delete to authenticated using ((select public.can_manage_exams()));
drop policy if exists "super admin email types" on public.institution_email_domains;
create policy "super admin email types (add)" on public.institution_email_domains for insert to authenticated with check ((select public.is_super_admin()));
create policy "super admin email types (change)" on public.institution_email_domains for update to authenticated using ((select public.is_super_admin())) with check ((select public.is_super_admin()));
create policy "super admin email types (delete)" on public.institution_email_domains for delete to authenticated using ((select public.is_super_admin()));
drop policy if exists "super admin institutions" on public.institutions;
create policy "super admin institutions (add)" on public.institutions for insert to authenticated with check ((select public.is_super_admin()));
create policy "super admin institutions (change)" on public.institutions for update to authenticated using ((select public.is_super_admin())) with check ((select public.is_super_admin()));
create policy "super admin institutions (delete)" on public.institutions for delete to authenticated using ((select public.is_super_admin()));
drop policy if exists "super admin manages publishers" on public.publishers;
create policy "super admin manages publishers (add)" on public.publishers for insert to authenticated with check ((select public.is_super_admin()));
create policy "super admin manages publishers (change)" on public.publishers for update to authenticated using ((select public.is_super_admin())) with check ((select public.is_super_admin()));
create policy "super admin manages publishers (delete)" on public.publishers for delete to authenticated using ((select public.is_super_admin()));
drop policy if exists "staff write polls" on public.pulse_polls;
create policy "staff write polls (add)" on public.pulse_polls for insert to authenticated with check ((select public.has_power('announce')));
create policy "staff write polls (change)" on public.pulse_polls for update to authenticated using ((select public.has_power('announce'))) with check ((select public.has_power('announce')));
create policy "staff write polls (delete)" on public.pulse_polls for delete to authenticated using ((select public.has_power('announce')));
drop policy if exists "super admin edits role presets" on public.role_presets;
create policy "super admin edits role presets (add)" on public.role_presets for insert to authenticated with check ((select public.is_super_admin()));
create policy "super admin edits role presets (change)" on public.role_presets for update to authenticated using ((select public.is_super_admin())) with check ((select public.is_super_admin()));
create policy "super admin edits role presets (delete)" on public.role_presets for delete to authenticated using ((select public.is_super_admin()));
drop policy if exists "own tutor modules" on public.tutor_modules;
create policy "own tutor modules (add)" on public.tutor_modules for insert to authenticated with check (tutor_id = (select auth.uid()));
create policy "own tutor modules (change)" on public.tutor_modules for update to authenticated using (tutor_id = (select auth.uid())) with check (tutor_id = (select auth.uid()));
create policy "own tutor modules (delete)" on public.tutor_modules for delete to authenticated using (tutor_id = (select auth.uid()));
drop policy if exists "own tutor profile" on public.tutor_profiles;
create policy "own tutor profile (add)" on public.tutor_profiles for insert to authenticated with check (tutor_id = (select auth.uid()));
create policy "own tutor profile (change)" on public.tutor_profiles for update to authenticated using (tutor_id = (select auth.uid())) with check (tutor_id = (select auth.uid()));
create policy "own tutor profile (delete)" on public.tutor_profiles for delete to authenticated using (tutor_id = (select auth.uid()));

drop policy if exists "organiser manages speakers" on public.event_speakers;
create policy "organiser adds speakers" on public.event_speakers for insert to authenticated
  with check (exists (select 1 from public.events e where e.id = event_id and (e.created_by = (select auth.uid()) or (select public.is_super_admin()))));
create policy "organiser changes speakers" on public.event_speakers for update to authenticated
  using (exists (select 1 from public.events e where e.id = event_id and (e.created_by = (select auth.uid()) or (select public.is_super_admin()))))
  with check (exists (select 1 from public.events e where e.id = event_id and (e.created_by = (select auth.uid()) or (select public.is_super_admin()))));
create policy "organiser removes speakers" on public.event_speakers for delete to authenticated
  using (exists (select 1 from public.events e where e.id = event_id and (e.created_by = (select auth.uid()) or (select public.is_super_admin()))));

drop policy if exists "owners write questions" on public.survey_questions;
create policy "owners add questions" on public.survey_questions for insert to authenticated
  with check (exists (select 1 from public.surveys s where s.id = survey_id and s.created_by = (select auth.uid()) and s.status = 'draft'));
create policy "owners change questions" on public.survey_questions for update to authenticated
  using (exists (select 1 from public.surveys s where s.id = survey_id and s.created_by = (select auth.uid())))
  with check (exists (select 1 from public.surveys s where s.id = survey_id and s.created_by = (select auth.uid()) and s.status = 'draft'));
create policy "owners remove questions" on public.survey_questions for delete to authenticated
  using (exists (select 1 from public.surveys s where s.id = survey_id and s.created_by = (select auth.uid())));

drop policy if exists "super admin events" on public.events;
drop policy if exists "offices create events" on public.events;
drop policy if exists "offices edit events" on public.events;
drop policy if exists "read events" on public.events;
create policy "read events" on public.events for select to authenticated
  using (status = 'published' or created_by = (select auth.uid()) or (select public.is_super_admin()));
create policy "offices create events" on public.events for insert to authenticated
  with check ((select public.is_super_admin())
    or (public.can_publish(publisher_id, 'events') and created_by = (select auth.uid()) and status in ('draft', 'published')));
create policy "offices edit events" on public.events for update to authenticated
  using ((select public.is_super_admin())
    or (created_by = (select auth.uid()) and public.can_publish(publisher_id, 'events') and status <> 'removed'))
  with check ((select public.is_super_admin())
    or (created_by = (select auth.uid()) and status in ('draft', 'published')));
create policy "super admin deletes events" on public.events for delete to authenticated using ((select public.is_super_admin()));

drop policy if exists "super admin offices" on public.help_offices;
drop policy if exists "directory editors add offices" on public.help_offices;
drop policy if exists "directory editors edit offices" on public.help_offices;
drop policy if exists "handlers edit own office" on public.help_offices;
-- Super admins hold the directory power, so one rule covers both.
create policy "directory editors add offices" on public.help_offices for insert to authenticated
  with check ((select public.has_power('directory')));
create policy "editors and handlers edit offices" on public.help_offices for update to authenticated
  using ((select public.has_power('directory')) or public.handles_office(id))
  with check ((select public.has_power('directory')) or public.handles_office(id));
create policy "super admin deletes offices" on public.help_offices for delete to authenticated using ((select public.is_super_admin()));

drop policy if exists "leave group" on public.study_group_members;
drop policy if exists "owner removes member" on public.study_group_members;
create policy "leave or be removed by the owner" on public.study_group_members for delete to authenticated
  using (user_id = (select auth.uid()) or public.is_group_owner(group_id));

-- ------------------------------------------------------------ 3. the slow lists
-- Help requests: 299 ms with 3,000 requests, because the "may I see it?"
-- function ran for every row. Now my offices are looked up once.
create or replace function public.my_request_offices() returns uuid[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(o.id), '{}') from public.help_offices o
  where exists (select 1 from public.help_office_staff s where s.office_id = o.id and s.user_id = (select auth.uid()))
     or ((select public.is_super_admin()) and not coalesce(o.confidential, false));
$$;
revoke all on function public.my_request_offices() from public, anon;
grant execute on function public.my_request_offices() to authenticated;

drop policy if exists "student own requests" on public.help_requests;
create policy "student own requests" on public.help_requests for select to authenticated
  using (student_id = (select auth.uid())
    or office_id = any ((select public.my_request_offices())::uuid[])
    or (office_id is null and (select public.is_full_staff())));

-- Course notices: 78 ms, my units were looked up again for every notice.
drop policy if exists "read my unit notices" on public.course_notices;
create policy "read my unit notices" on public.course_notices for select to authenticated
  using (lecturer_id = (select auth.uid()) or (select public.is_staff())
    or course_codes && (select public.my_course_codes())::text[]);

drop policy if exists "read comments" on public.comments;
create policy "read comments" on public.comments for select to authenticated
  using (status = 'visible' or author_id = (select auth.uid()) or (select public.has_power('moderate')));

drop policy if exists "read posts" on public.posts;
create policy "read posts" on public.posts for select to authenticated
  using ((status = 'published' and (expires_at is null or expires_at > now()))
    or author_id = (select auth.uid()) or (select public.is_super_admin()));

-- security_invoker: visitors must keep seeing only themselves.
create or replace view public.public_profiles with (security_invoker = true) as
 SELECT p.id,
    COALESCE(p.display_name, p.full_name) AS full_name,
    p.username,
        CASE
            WHEN (p.show_studies OR (p.id = ( SELECT auth.uid() AS uid)) OR (SELECT public.is_staff())) THEN p.programme
            ELSE NULL::text
        END AS programme,
        CASE
            WHEN (p.show_studies OR (p.id = ( SELECT auth.uid() AS uid)) OR (SELECT public.is_staff())) THEN p.year_of_study
            ELSE NULL::integer
        END AS year_of_study,
        CASE
            WHEN (p.show_studies OR (p.id = ( SELECT auth.uid() AS uid)) OR (SELECT public.is_staff())) THEN p.faculty
            ELSE NULL::text
        END AS faculty,
    p.is_tutor,
    p.tutor_subjects,
    p.is_buddy_mentor,
    p.tutor_verified,
    p.avatar_path,
        CASE
            WHEN ((p.status_until IS NULL) OR (p.status_until > now())) THEN p.status_text
            ELSE NULL::text
        END AS status_text,
        CASE
            WHEN (p.status_until > now()) THEN p.status_until
            ELSE NULL::timestamp with time zone
        END AS status_until,
    COALESCE(o.position_title,
        CASE
            WHEN l.is_lecturer THEN 'Lecturer'::text
            ELSE NULL::text
        END) AS office_title,
    o.office_name,
        CASE
            WHEN ((p.role = 'super_admin'::text) OR (o.kind = 'administration'::text)) THEN 'red'::text
            WHEN l.is_lecturer THEN 'orange'::text
            WHEN (o.kind = 'guild'::text) THEN 'green'::text
            WHEN (o.kind = 'press'::text) THEN 'purple'::text
            WHEN (p.account_type = 'guest'::text) THEN 'guest'::text
            WHEN p.tutor_verified THEN 'blue'::text
            ELSE NULL::text
        END AS badge
   FROM ((public.profiles p
     LEFT JOIN LATERAL ( SELECT m.position_title,
            pb.kind,
            pb.name AS office_name
           FROM (public.publisher_members m
             JOIN public.publishers pb ON (((pb.id = m.publisher_id) AND pb.is_active)))
          WHERE ((m.user_id = p.id) AND (m.revoked_at IS NULL) AND (now() >= m.starts_at) AND (now() <= m.expires_at))
          ORDER BY (pb.kind = 'administration'::text) DESC, (pb.kind = 'guild'::text) DESC, (pb.kind = 'press'::text) DESC
         LIMIT 1) o ON (true))
     LEFT JOIN LATERAL ( SELECT (EXISTS ( SELECT 1
                   FROM public.course_lecturers cl
                  WHERE (cl.lecturer_id = p.id))) AS is_lecturer) l ON (true))
  WHERE ((p.closing_at IS NULL) OR (p.id = ( SELECT auth.uid() AS uid)));

-- ------------------------------------------------------------ 4. Campus Pulse: really anonymous
-- Before: every vote was readable, tagged with a code anyone could work out
-- from a student's id, so votes were not secret; anyone could add fake votes;
-- and the app's own Vote button was refused. Now "who has voted" and "what was
-- voted" are kept apart with nothing linking them, one vote each.
create table if not exists public.pulse_voters (
  poll_id uuid not null references public.pulse_polls(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  primary key (poll_id, user_id)
);
create index if not exists pulse_voters_user_idx on public.pulse_voters (user_id);
alter table public.pulse_voters enable row level security;
revoke all on public.pulse_voters from anon, authenticated;

drop policy if exists "read votes" on public.pulse_votes;
drop policy if exists "vote" on public.pulse_votes;
revoke all on public.pulse_votes from anon, authenticated;
revoke all on public.pulse_results from anon, authenticated;
alter table public.pulse_votes alter column voter_hash set default gen_random_uuid()::text;
alter table public.pulse_votes alter column created_at set default date_trunc('day', now()); -- no exact time either

create or replace function public.pulse_board()
returns table (id uuid, question text, options text[], counts integer[], voted boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.question, p.options,
         array(select count(v.option_index)::int
                 from generate_series(0, cardinality(p.options) - 1) i
                 left join public.pulse_votes v on v.poll_id = p.id and v.option_index = i
                group by i order by i),
         exists (select 1 from public.pulse_voters w where w.poll_id = p.id and w.user_id = (select auth.uid()))
  from public.pulse_polls p
  where p.is_active and (select auth.uid()) is not null
  order by p.created_at desc;
$$;

create or replace function public.cast_pulse_vote(p_poll uuid, p_option integer) returns void
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if auth.uid() is null then raise exception 'Sign in to vote.'; end if;
  select cardinality(options) into n from public.pulse_polls where id = p_poll and is_active;
  if n is null then raise exception 'This poll is closed.'; end if;
  if p_option is null or p_option < 0 or p_option >= n then raise exception 'Pick one of the answers.'; end if;
  insert into public.pulse_voters (poll_id, user_id) values (p_poll, auth.uid()) on conflict do nothing;
  if not found then raise exception 'You already voted in this poll.'; end if;
  insert into public.pulse_votes (poll_id, option_index) values (p_poll, p_option); -- visitors are refused by its trigger
end $$;
revoke all on function public.pulse_board() from public, anon;
revoke all on function public.cast_pulse_vote(uuid, integer) from public, anon;
grant execute on function public.pulse_board() to authenticated;
grant execute on function public.cast_pulse_vote(uuid, integer) to authenticated;

-- ------------------------------------------------------------ 5. announcements tell people
-- Posting an announcement alerted nobody. Now everyone it is meant for gets
-- one alert, and the reminder uses the same audience. Someone whose year or
-- programme is not filled in is included: better one extra alert than a
-- student who misses an exam change.
create or replace function public.announcement_is_for(p_audience text, p_year integer, p_faculty text, p_programme text)
returns boolean language sql immutable set search_path = public as $$
  select case split_part(coalesce(p_audience, 'all'), ':', 1)
    when 'year' then p_year is null or p_year::text = split_part(p_audience, ':', 2)
    when 'faculty' then coalesce(trim(p_faculty), '') = '' or lower(p_faculty) = lower(split_part(p_audience, ':', 2))
    when 'programme' then coalesce(trim(p_programme), '') = '' or lower(p_programme) = lower(split_part(p_audience, ':', 2))
    else true end;
$$;

create or replace function public.notify_announcement() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications (user_id, kind, title, body, link)
  select p.id, 'official', new.title, left(new.body, 200), '/announcements'
  from public.profiles p
  where p.closed_at is null and p.closing_at is null and p.id is distinct from new.author_id
    and public.announcement_is_for(new.audience, p.year_of_study, p.faculty, p.programme);
  return null;
end $$;
revoke all on function public.notify_announcement() from public, anon, authenticated;
drop trigger if exists notify_announcement on public.announcements;
create trigger notify_announcement after insert on public.announcements
  for each row execute function public.notify_announcement();

create or replace function public.remind_announcement(p_id uuid) returns integer
language plpgsql security definer set search_path = public as $$
declare a public.announcements; n int;
begin
  select * into a from public.announcements where id = p_id for update;
  if a.id is null then raise exception 'Announcement not found.'; end if;
  if not (a.author_id = auth.uid() or public.is_super_admin()) then
    raise exception 'Only the author or the super admin can send a reminder.';
  end if;
  if a.retracted_at is not null then raise exception 'This announcement was retracted.'; end if;
  if a.reminded_at is not null then raise exception 'A reminder was already sent for this announcement.'; end if;
  insert into public.notifications (user_id, kind, title, body, link)
  select p.id, 'official', 'Reminder: ' || a.title, left(a.body, 160), '/announcements'
  from public.profiles p
  where p.closed_at is null and p.closing_at is null and p.id is distinct from a.author_id
    and public.announcement_is_for(a.audience, p.year_of_study, p.faculty, p.programme)
    and not exists (select 1 from public.announcement_views v where v.announcement_id = a.id and v.user_id = p.id);
  get diagnostics n = row_count;
  update public.announcements set reminded_at = now() where id = a.id;
  return n;
end $$;

-- ------------------------------------------------------------ 6. study groups
-- The app downloaded every member of every group to show "7/12 members".
alter table public.study_groups add column if not exists kind text not null default 'study' check (kind in ('study', 'buddy'));

drop policy if exists "read groups" on public.study_groups;
create policy "read groups" on public.study_groups for select to authenticated
  using (kind = 'study' or public.is_group_member(id)); -- a buddy chat is only for its two people
drop policy if exists "read members" on public.study_group_members;
create policy "read members" on public.study_group_members for select to authenticated
  using (user_id = (select auth.uid()) or exists (select 1 from public.study_groups g where g.id = group_id));
drop policy if exists "create group" on public.study_groups;
create policy "create group" on public.study_groups for insert to authenticated
  with check (owner_id = (select auth.uid()) and kind = 'study');

create or replace function public.study_group_list(p_query text default null, p_id uuid default null, p_limit integer default 50)
returns table (id uuid, name text, course_code text, description text, meeting_time text, location text, owner_id uuid,
               max_members integer, privacy text, kind text, member_count integer, joined boolean)
language sql stable set search_path = public as $$
  with q as (select replace(replace(lower(trim(coalesce(p_query, ''))), '%', ''), '_', '\_') as t),
  mine as (select m.group_id from public.study_group_members m where m.user_id = (select auth.uid())),
  pick as (
    select g.*, exists (select 1 from mine where mine.group_id = g.id) as is_mine
    from public.study_groups g, q
    where case when p_id is not null then g.id = p_id
               else g.kind = 'study' and (q.t = '' or lower(g.name) like '%' || q.t || '%' or lower(g.course_code) like '%' || q.t || '%') end
    order by is_mine desc, g.created_at desc, g.id
    limit least(greatest(coalesce(p_limit, 50), 1), 100))
  select p.id, p.name, p.course_code, p.description, p.meeting_time, p.location, p.owner_id, p.max_members, p.privacy, p.kind,
         (select count(*)::int from public.study_group_members m where m.group_id = p.id), p.is_mine
  from pick p order by p.is_mine desc, p.created_at desc, p.id;
$$;
revoke all on function public.study_group_list(text, uuid, integer) from public, anon;
grant execute on function public.study_group_list(text, uuid, integer) to authenticated;

-- Two people joining the last place at the same moment both got in.
create or replace function public.group_join_guard() returns trigger
language plpgsql set search_path = public as $$
declare g public.study_groups; n int;
begin
  perform pg_advisory_xact_lock(hashtextextended(new.group_id::text, 38));
  select * into g from public.study_groups where id = new.group_id;
  if g.id is null then raise exception 'Group not found.'; end if; -- hidden from you = you can't join
  select count(*) into n from public.study_group_members where group_id = new.group_id;
  if n >= g.max_members then raise exception 'This group is full.'; end if;
  if current_user in ('authenticated', 'anon') and g.privacy = 'invite' and g.owner_id <> new.user_id then
    raise exception 'This group is invite-only. Ask to join instead.';
  end if;
  return new;
end $$;

-- ------------------------------------------------------------ 7. first-year buddy that works
-- Before: the phone picked the mentor, but a student cannot see other pairs,
-- so every mentor looked free and the first one got everybody. The mentor was
-- never told, and there was no way to talk. Now the database matches fairly,
-- tells both people and opens a private chat for the two of them.
alter table public.buddy_pairs add column if not exists group_id uuid references public.study_groups(id) on delete set null;
create index if not exists buddy_pairs_group_idx on public.buddy_pairs (group_id);
drop policy if exists "request buddy" on public.buddy_pairs;
drop policy if exists "mentor accepts" on public.buddy_pairs;
revoke insert, update on public.buddy_pairs from authenticated, anon;

create or replace function public.match_buddy(p_pair uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare b public.buddy_pairs; mentor uuid; gid uuid; mentee_name text; mentor_name text; prog text;
begin
  perform pg_advisory_xact_lock(3800); -- one match at a time, so the load count is right
  select * into b from public.buddy_pairs where id = p_pair for update;
  if b.id is null or b.status <> 'waiting' then return false; end if;
  select coalesce(display_name, full_name), programme into mentee_name, prog from public.profiles where id = b.mentee_id;
  select p.id, coalesce(p.display_name, p.full_name) into mentor, mentor_name
  from public.profiles p
  cross join lateral (select count(*) n from public.buddy_pairs x where x.mentor_id = p.id and x.status = 'matched') l
  where p.is_buddy_mentor and p.id <> b.mentee_id and p.closing_at is null and p.closed_at is null and l.n < 5
  order by l.n, (coalesce(prog, '') <> '' and lower(p.programme) = lower(prog)) desc nulls last, p.id
  limit 1;
  if mentor is null then return false; end if;
  insert into public.study_groups (name, course_code, description, owner_id, max_members, privacy, kind)
  values ('Buddy chat', 'BUDDY', 'A private chat for a new student and their mentor.', mentor, 2, 'invite', 'buddy')
  returning id into gid;
  insert into public.study_group_members (group_id, user_id) values (gid, mentor), (gid, b.mentee_id);
  update public.buddy_pairs set mentor_id = mentor, status = 'matched', group_id = gid where id = b.id;
  insert into public.notifications (user_id, kind, title, body, link) values
    (mentor, 'group', 'You have a new buddy: ' || coalesce(mentee_name, 'a new student'), 'Say hello and ask how they are settling in.', '/groups/' || gid),
    (b.mentee_id, 'group', 'Your buddy is ' || coalesce(mentor_name, 'ready'), 'Ask them anything about campus.', '/groups/' || gid);
  return true;
end $$;
revoke all on function public.match_buddy(uuid) from public, anon, authenticated;

create or replace function public.request_buddy() returns text
language plpgsql security definer set search_path = public as $$
declare pid uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first.'; end if;
  perform pg_advisory_xact_lock(3800);
  select id into pid from public.buddy_pairs where mentee_id = auth.uid() and status in ('waiting', 'matched') order by created_at desc limit 1;
  if pid is null then
    insert into public.buddy_pairs (mentee_id, status) values (auth.uid(), 'waiting') returning id into pid;
  end if;
  perform public.match_buddy(pid);
  return (select status from public.buddy_pairs where id = pid);
end $$;

create or replace function public.my_buddies()
returns table (id uuid, status text, i_am_mentor boolean, other_name text, other_programme text, other_year integer, group_id uuid, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select b.id, b.status, b.mentor_id = (select auth.uid()), coalesce(o.display_name, o.full_name), o.programme, o.year_of_study, b.group_id, b.created_at
  from public.buddy_pairs b
  left join public.profiles o on o.id = case when b.mentor_id = (select auth.uid()) then b.mentee_id else b.mentor_id end
  where (b.mentee_id = (select auth.uid()) or b.mentor_id = (select auth.uid())) and b.status <> 'ended'
  order by b.created_at desc;
$$;
revoke all on function public.request_buddy() from public, anon;
revoke all on function public.my_buddies() from public, anon;
grant execute on function public.request_buddy() to authenticated;
grant execute on function public.my_buddies() to authenticated;

-- A new mentor picks up the students who were waiting.
create or replace function public.match_waiting_buddies() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select id from public.buddy_pairs where status = 'waiting' order by created_at limit 5 loop
    exit when not public.match_buddy(r.id);
  end loop;
  return null;
end $$;
revoke all on function public.match_waiting_buddies() from public, anon, authenticated;
drop trigger if exists match_waiting_buddies on public.profiles;
create trigger match_waiting_buddies after update of is_buddy_mentor on public.profiles
  for each row when (new.is_buddy_mentor and not old.is_buddy_mentor) execute function public.match_waiting_buddies();

-- ------------------------------------------------------------ 8. keep the inbox small
-- Alerts were the biggest table by far. The notices they point to stay.
create or replace function public.clear_old_alerts() returns integer
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  delete from public.notifications where created_at < now() - interval '90 days';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.clear_old_alerts() from public, anon, authenticated;
create index if not exists notifications_time_idx on public.notifications (created_at);
select cron.schedule('campuslink-clear-old-alerts', '30 0 * * *', 'select public.clear_old_alerts()');
