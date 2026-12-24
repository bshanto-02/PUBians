-- PUBians complete database setup (CSE only). Run the whole file in the Supabase SQL editor. Safe to run again.
create table if not exists departments(id serial primary key, name text not null unique, created_at timestamptz not null default now());
create table if not exists semesters(id serial primary key, name text not null unique, created_at timestamptz not null default now());
create table if not exists material_categories(id serial primary key, name text not null unique, created_at timestamptz not null default now());
create table if not exists subjects(id serial primary key, name text not null,
  code text, title text, credit numeric(3,1),
  department_id int not null references departments, semester_id int not null references semesters,
  created_at timestamptz not null default now(), unique(name, department_id, semester_id));
-- For databases that already have the old subjects table (keeps all rows and IDs)
alter table subjects add column if not exists code   text;
alter table subjects add column if not exists title  text;
alter table subjects add column if not exists credit numeric(3,1);

create table if not exists profiles(id uuid primary key references auth.users on delete cascade,
  full_name text not null check (length(full_name) between 1 and 100),
  role text not null default 'student' check (role in ('student','admin')),
  department_id int references departments on delete set null, created_at timestamptz not null default now());
create table if not exists study_materials(id bigserial primary key,
  uploader_id uuid not null default auth.uid() references profiles on delete cascade,
  subject_id int not null references subjects, category_id int not null references material_categories,
  title text not null check (length(title) between 3 and 150), description text not null default '' check (length(description) <= 1000),
  file_path text not null unique, is_published boolean not null default true,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now());
create table if not exists user_activity_logs(id bigserial primary key, user_id uuid not null references profiles on delete cascade,
  action text not null, material_title text not null, created_at timestamptz not null default now());
create index if not exists study_materials_subject_id_idx on study_materials(subject_id);
create index if not exists study_materials_uploader_id_idx on study_materials(uploader_id);
create index if not exists study_materials_category_id_idx on study_materials(category_id);
create index if not exists user_activity_logs_user_id_idx on user_activity_logs(user_id);

create or replace function is_admin() returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from profiles where id = auth.uid() and role = 'admin') $$;

create or replace function new_user() returns trigger language plpgsql security definer set search_path = public as $$
begin insert into profiles(id, full_name) values (new.id, left(coalesce(nullif(new.raw_user_meta_data->>'full_name',''), 'Student'), 100)); return new; end $$;
drop trigger if exists on_signup on auth.users;
create trigger on_signup after insert on auth.users for each row execute function new_user();

-- only admins control publishing
create or replace function guard_material() returns trigger language plpgsql as $$
begin
  if tg_op = 'UPDATE' then
    new.uploader_id := old.uploader_id; new.updated_at := now();
    if not is_admin() then new.is_published := old.is_published; end if;
  elsif not is_admin() then new.is_published := true;
  end if;
  return new;
end $$;
drop trigger if exists guard on study_materials;
create trigger guard before insert or update on study_materials for each row execute function guard_material();

create or replace function log_material() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null then
    insert into user_activity_logs(user_id, action, material_title)
    values (auth.uid(), tg_op, case when tg_op = 'DELETE' then old.title else new.title end);
  end if;
  return null;
end $$;
drop trigger if exists log on study_materials;
create trigger log after insert or update or delete on study_materials for each row execute function log_material();

do $$ declare t text; begin
  foreach t in array array['departments','semesters','material_categories','subjects','profiles','study_materials','user_activity_logs'] loop
    execute format('alter table %I enable row level security', t);
    execute format('revoke all on %I from anon, authenticated', t);
    execute format('grant select on %I to authenticated', t);
  end loop;
  foreach t in array array['departments','semesters','material_categories','subjects'] loop
    execute format('drop policy if exists read on %I', t);
    execute format('drop policy if exists manage on %I', t);
    execute format('create policy read on %I for select to authenticated using (true)', t);
    execute format('create policy manage on %I for all to authenticated using (is_admin()) with check (is_admin())', t);
    execute format('grant insert, update, delete on %I to authenticated', t);
    execute format('grant usage on sequence %I to authenticated', t || '_id_seq');
  end loop;
end $$;
grant update(full_name, department_id) on profiles to authenticated; -- role cannot be changed from the app
grant insert, update, delete on study_materials to authenticated;
grant usage on sequence study_materials_id_seq to authenticated;

drop policy if exists read on profiles;
create policy read on profiles for select to authenticated using (true);
drop policy if exists own on profiles;
create policy own on profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
drop policy if exists read on study_materials;
create policy read on study_materials for select to authenticated using (is_published or uploader_id = auth.uid() or is_admin());
drop policy if exists add on study_materials;
create policy add on study_materials for insert to authenticated
  with check (uploader_id = auth.uid() and file_path like auth.uid()::text || '/%');
drop policy if exists change on study_materials;
create policy change on study_materials for update to authenticated using (uploader_id = auth.uid() or is_admin())
  with check (is_admin() or (uploader_id = auth.uid() and file_path like auth.uid()::text || '/%'));
drop policy if exists remove on study_materials;
create policy remove on study_materials for delete to authenticated using (uploader_id = auth.uid() or is_admin());
drop policy if exists read on user_activity_logs;
create policy read on user_activity_logs for select to authenticated using (user_id = auth.uid() or is_admin());

insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types) values ('materials','materials',false,10485760, array[
 'application/pdf','application/msword','application/vnd.openxmlformats-officedocument.wordprocessingml.document',
 'application/vnd.ms-powerpoint','application/vnd.openxmlformats-officedocument.presentationml.presentation'])
on conflict do nothing;
drop policy if exists mat_add on storage.objects;
create policy mat_add on storage.objects for insert to authenticated
  with check (bucket_id = 'materials' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists mat_read on storage.objects;
create policy mat_read on storage.objects for select to authenticated using (bucket_id = 'materials' and (
  (storage.foldername(name))[1] = auth.uid()::text or public.is_admin()
  or exists(select 1 from public.study_materials m where m.file_path = objects.name)));
drop policy if exists mat_remove on storage.objects;
create policy mat_remove on storage.objects for delete to authenticated
  using (bucket_id = 'materials' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

insert into departments(name) values ('CSE') on conflict do nothing;   -- CSE only
insert into semesters(name) select 'Semester ' || g from generate_series(1,8) g on conflict do nothing;
insert into material_categories(name) values ('Lecture notes'),('Previous questions'),('Lab report'),('Book') on conflict do nothing;

-- ===================== SUBJECTS =====================
-- CSE courses from Class Routine Summer-2026 v1.8. Safe to run more than once.
-- Correct the two sample subjects (any uploaded files stay attached)
update subjects set name='CSE 2103 Database Management System', semester_id=(select id from semesters where name='Semester 4')
  where name='Database Management System' and not exists(select 1 from subjects x where x.name='CSE 2103 Database Management System');
update subjects set name='CSE 2201 Web Engineering', semester_id=(select id from semesters where name='Semester 5')
  where name='Web Programming' and not exists(select 1 from subjects x where x.name='CSE 2201 Web Engineering');
-- Fix spelling of an existing row so the insert below does not create a duplicate
update subjects set name='EEE 1201 Electronic Devices and Circuits'
  where name='EEE 1201 Electronic Devices and Circuit'
  and not exists(select 1 from subjects x where x.name='EEE 1201 Electronic Devices and Circuits');

insert into subjects(name, department_id, semester_id)
select v.name, d.id, s.id from (values
  ('CSE 1101 Structured Programming Language', 1),
  ('CSE 1102 Structured Programming Language Sessional', 1),
  ('EEE 1101 Basic Electrical Engineering', 1),
  ('EEE 1102 Basic Electrical Engineering Sessional', 1),
  ('MTH 1101 Differential and Integral Calculus and Matrices', 1),
  ('PHY 1101 Physics I', 1),
  ('ENG 1101 Technical and Communicative English', 1),
  ('CE 1102 Engineering Drawing and CAD Sessional', 1),
  ('BAN 1201 Functional Bengali Language', 1),
  ('CSE 1203 Object Oriented Programming Language', 2),
  ('CSE 1204 Object Oriented Programming Language Sessional', 2),
  ('EEE 1201 Electronic Devices and Circuits', 2),
  ('EEE 1202 Electronic Devices and Circuits Sessional', 2),
  ('PHY 1201 Physics II', 2),
  ('PHY 1202 Physics Sessional', 2),
  ('MTH 1201 Differential Equations and Transform Mathematics', 2),
  ('ENG 1202 Developing English Skills Sessional', 2),
  ('CSE 1103 Discrete Mathematics', 2),
  ('CSE 2105 Digital Electronics', 3),
  ('CSE 2106 Digital Electronics Sessional', 3),
  ('CSE 1201 Data Structure', 3),
  ('CSE 1202 Data Structure Sessional', 3),
  ('MTH 2101 Linear Algebra, Vector Analysis and Co-ordinate Geometry', 3),
  ('CHM 2101 Chemistry', 3),
  ('CHM 2102 Chemistry Sessional', 3),
  ('SS 2101 Engineering Economics', 3),
  ('BUS 2201 Financial, Cost and Managerial Accounting', 3),
  ('CSE 3100 Software Development Project I', 4),
  ('CSE 2103 Database Management System', 4),
  ('CSE 2104 Database Management System Sessional', 4),
  ('CSE 2101 Design and Analysis of Algorithm', 4),
  ('CSE 2102 Design and Analysis of Algorithm Sessional', 4),
  ('CSE 2203 Data Communication', 4),
  ('CSE 2207 Numerical Methods', 4),
  ('MTH 2201 Complex Variable, Probability and Statistics', 4),
  ('HUM 2201 Bangladesh Studies and History of Independence', 4),
  ('HUM 3101 Professional Ethics and Environmental Protection', 4),
  ('CSE 2205 Computer Architecture and Organization', 5),
  ('CSE 2206 Computer Architecture and Organization Sessional', 5),
  ('CSE 3103 Operating Systems', 5),
  ('CSE 3104 Operating Systems Sessional', 5),
  ('CSE 2201 Web Engineering', 5),
  ('CSE 2202 Web Engineering Sessional', 5),
  ('CSE 3205 Computer Networking', 5),
  ('CSE 3206 Computer Networking Sessional', 5),
  ('LAW 3201 Cyber and Intellectual Property Law', 5),
  ('BUS 3101 Technology Entrepreneurship for Business', 5),
  ('CSE 3200 Software Development Project II', 6),
  ('CSE 3201 Compiler Design', 6),
  ('CSE 3202 Compiler Design Sessional', 6),
  ('CSE 3203 Digital Signal Processing', 6),
  ('CSE 3204 Digital Signal Processing Sessional', 6),
  ('CSE 3105 Microprocessors, Microcontrollers and Embedded Systems', 6),
  ('CSE 3106 Microprocessors, Microcontrollers and Embedded Systems Sessional', 6),
  ('CSE 4201 Computer Graphics', 6),
  ('CSE 4202 Computer Graphics Sessional', 6),
  ('CSE 3102 Mobile Application Development Sessional', 6),
  ('CSE 3107 Software Design Pattern', 6),
  ('CSE 4205 Digital Image Processing', 7),
  ('CSE 4206 Digital Image Processing Sessional', 7),
  ('CSE 4103 Cryptography and Network Security', 7),
  ('CSE 4104 Cryptography and Network Security Sessional', 7),
  ('CSE 4105 Artificial Intelligence', 7),
  ('CSE 4106 Artificial Intelligence Sessional', 7),
  ('CSE 4123 Simulation and Modeling (Optional I)', 7),
  ('CSE 4124 Simulation and Modeling Sessional (Optional I)', 7),
  ('CSE 3110 Technical Writing and Presentation', 7),
  ('CSE 4000(A) Thesis / Project', 7),
  ('CSE 4203 Machine Learning', 8),
  ('CSE 4204 Machine Learning Sessional', 8),
  ('CSE 4101 Big Data Analysis', 8),
  ('CSE 4102 Big Data Analysis Sessional', 8),
  ('CSE 4237 Data Mining and Warehousing (Optional II)', 8),
  ('CSE 4238 Data Mining and Warehousing Sessional (Optional II)', 8),
  ('CSE 4251 Computer Vision (Optional III)', 8),
  ('CSE 4252 Computer Vision Sessional (Optional III)', 8),
  ('CSE 3250 Industrial Training', 8),
  ('CSE 4000(B) Thesis or Project Work', 8)
) v(name, sem)
join departments d on d.name = 'CSE'
join semesters s on s.name = 'Semester ' || v.sem
on conflict (name, department_id, semester_id) do nothing;

-- Split "CSE 2103 Database ..." into code + title (also handles "CSE 4000(A) ...")
update subjects
set code  = substring(name from '^[A-Z]+ [0-9]+(?:\([A-Z]\))?'),
    title = trim(substring(name from '^[A-Z]+ [0-9]+(?:\([A-Z]\))?\s+(.*)$'))
where code is null;
-- Same code cannot appear twice in one department
create unique index if not exists subjects_code_dept_uidx on subjects(code, department_id);

-- ===================== TEACHERS =====================
create table if not exists teachers(id serial primary key, short_code text unique, name text not null unique, created_at timestamptz not null default now());
create table if not exists subject_teachers(subject_id int references subjects on delete cascade,
  teacher_id int references teachers on delete cascade, primary key(subject_id, teacher_id));
alter table teachers enable row level security;
alter table subject_teachers enable row level security;
revoke all on teachers, subject_teachers from anon, authenticated;
grant select, insert, update, delete on teachers, subject_teachers to authenticated;
grant usage on sequence teachers_id_seq to authenticated;
drop policy if exists read on teachers;
drop policy if exists manage on teachers;
drop policy if exists read on subject_teachers;
drop policy if exists manage on subject_teachers;
create policy read on teachers for select to authenticated using (true);
create policy manage on teachers for all to authenticated using (is_admin()) with check (is_admin());
create policy read on subject_teachers for select to authenticated using (true);
create policy manage on subject_teachers for all to authenticated using (is_admin()) with check (is_admin());
insert into teachers(short_code, name) values
 ('DD','Prof. Dr. Dipankar Das'),
 ('AMAR','Prof. Dr. Aurangzib Md. Abdur Rahman'),
 ('MRA','Prof. Dr. Md. Rafiqul Ahsan'),
 ('HEH','Md. Habib Ehsanul Haque'),
 ('MJ','Moslema Jahan'),
 ('IM','Indraneel Misra'),
 ('MRK','Mst. Rehena Khatun'),
 ('MM','Mrittika Mahbub'),
 ('RIC','Md. Riadul Islam Chowdhury'),
 ('RRP','Radha Rani Paul'),
 ('SR','Mst. Sahela Rahman'),
 ('NH','Nahid Hasan'),
 ('MZI','M. Z. I. Juwel'),
 ('FSF','Md. Forhan Shahriar Fahim'),
 ('NR','Nafiu Rahman'),
 ('AKS','Ankar Kumar Saha'),
 ('APS','Apurbo Saha'),
 ('SJJ','Syed Jahin Jarif'),
 ('MAA','Md. Abdul Alim'),
 ('DSR','Dr. Saidur Rahman'),
 ('MRI','Md. Rakibul Islam'),
 ('MHK','Mahbub Hassan Khan'),
 ('MAS','Mst. Aysha Siddika'),
 ('SSI','Sheikh Shafaet Islam'),
 ('AR','Abdur Rouf'),
 ('AHS','Anamul Haque Sayem'),
 ('SHM','Sheikh Hayat Mahmud'),
 ('RRR','Rijuan Rahman Rodro'),
 ('SA','Mst. Shima Akter'),
 ('MR','Masud Rana'),
 ('IAZ','Imran Ali Zehadi'),
 ('AAM','Abdulla Al Mamun'),
 ('APR','Apurba Roy'),
 ('AP','Anindita Paul'),
 ('JH','Jakir Hossain'),
 ('MAR','Md. Atiqur Rahman'),
 ('BNR','Brazendra Nath Roy'),
 ('JR','Jannatul Rafia')
on conflict do nothing;
insert into subject_teachers(subject_id, teacher_id)
select s.id, t.id from (values
 ('LAW 3201','JH'),
 ('CSE 3103','MRK'),
 ('CSE 2205','SJJ'),
 ('CSE 2205','AKS'),
 ('CSE 2206','SJJ'),
 ('MTH 1101','MJ'),
 ('EEE 1101','RIC'),
 ('EEE 1101','AR'),
 ('CSE 1101','HEH'),
 ('CSE 1101','NR'),
 ('CSE 1203','NH'),
 ('CSE 1204','NH'),
 ('CSE 1103','AKS'),
 ('CSE 2105','AMAR'),
 ('CSE 2105','SR'),
 ('BUS 2201','BNR'),
 ('BUS 2201','MAR'),
 ('CSE 2103','AKS'),
 ('CSE 2103','MRK'),
 ('CSE 2207','MJ'),
 ('CSE 2203','AMAR'),
 ('CSE 2203','IM'),
 ('CSE 2201','MAA'),
 ('CSE 2201','SJJ'),
 ('CSE 2202','SJJ'),
 ('CSE 3104','MRK'),
 ('CSE 4201','RRP'),
 ('CSE 4201','MAA'),
 ('CSE 3107','MM'),
 ('CSE 3200','SR'),
 ('CSE 3200','SJJ'),
 ('CSE 3203','MAA'),
 ('CSE 3203','MM'),
 ('CSE 4105','DD'),
 ('CSE 4105','MM'),
 ('CSE 4103','APS'),
 ('CSE 4123','SJJ'),
 ('CSE 4123','APS'),
 ('CSE 4203','FSF'),
 ('CSE 4101','MAA'),
 ('CSE 4237','NR'),
 ('CSE 4237','SR'),
 ('PHY 1101','MRI'),
 ('PHY 1101','RIC'),
 ('CE 1102','RRR'),
 ('CE 1102','SHM'),
 ('EEE 1201','SSI'),
 ('EEE 1201','MAS'),
 ('MTH 1201','MJ'),
 ('MTH 1201','MHK'),
 ('EEE 1202','AHS'),
 ('CSE 1201','APS'),
 ('CSE 1201','NH'),
 ('CHM 2102','DSR'),
 ('CHM 2101','DSR'),
 ('CSE 1202','APS'),
 ('CSE 1202','NH'),
 ('CSE 2101','AKS'),
 ('CSE 2101','SJJ'),
 ('HUM 3101','IAZ'),
 ('HUM 2201','MR'),
 ('CSE 3102','FSF'),
 ('CSE 4202','RRP'),
 ('CSE 4202','MAA'),
 ('CSE 3105','MZI'),
 ('CSE 4205','RRP'),
 ('CSE 4106','MM'),
 ('CSE 4104','APS'),
 ('CSE 4238','NR'),
 ('CSE 4238','SR'),
 ('CSE 4251','NR'),
 ('CSE 4251','HEH'),
 ('CSE 4252','NR'),
 ('CSE 4252','HEH'),
 ('EEE 1102','RIC'),
 ('EEE 1102','AR'),
 ('ENG 1101','AAM'),
 ('ENG 1101','AP'),
 ('CSE 1102','HEH'),
 ('CSE 1102','NR'),
 ('PHY 1201','MRA'),
 ('CSE 2102','AKS'),
 ('CSE 2102','MAA'),
 ('CSE 3205','IM'),
 ('CSE 3206','IM'),
 ('CSE 3204','MAA'),
 ('CSE 3204','MM'),
 ('CSE 3202','NH'),
 ('CSE 3202','MZI'),
 ('CSE 3201','NH'),
 ('CSE 3201','MZI'),
 ('CSE 4124','SJJ'),
 ('CSE 4124','APS'),
 ('CSE 4206','RRP'),
 ('BAN 1201','SA'),
 ('ENG 1202','APR'),
 ('ENG 1202','AAM'),
 ('PHY 1202','RIC'),
 ('CSE 2106','SR'),
 ('MTH 2101','MJ'),
 ('CSE 2104','AKS'),
 ('CSE 2104','MRK'),
 ('CSE 3100','FSF'),
 ('CSE 3106','MZI'),
 ('CSE 3110','SR'),
 ('CSE 4204','FSF'),
 ('CSE 4102','MZI'),
 ('BUS 3101','JR')
) v(code, short)
join subjects s on s.code = v.code and s.department_id = 1
join teachers t on t.short_code = v.short
on conflict do nothing;

update profiles set role='admin'
where id=(select id from auth.users where email='bshanto567@gmail.com');
