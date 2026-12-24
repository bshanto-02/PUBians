# PUBians

Only for PUB students.

Student academic resource management system (Next.js, TypeScript, Supabase).

## Setup
1. Create a Supabase project and run `supabase/schema.sql` in the SQL editor.
2. Copy `.env.example` to `.env.local`; add the project URL and anon (publishable) key. Never add the service-role key.
3. In Authentication > URL Configuration set the site URL to (https://bshanto-02.github.io/PUBians/)
4. `npm install`, then `npm run dev`.
5. Register, then make yourself admin in the SQL editor:
   `update profiles set role='admin' where id=(select id from auth.users where email='bshanto567@gmail.com');`

## ER diagram
```mermaid
erDiagram
  AUTH_USERS ||--|| profiles : has
  departments |o--o{ profiles : groups
  departments ||--o{ subjects : offers
  semesters ||--o{ subjects : schedules
  subjects ||--o{ study_materials : covers
  material_categories ||--o{ study_materials : classifies
  profiles ||--o{ study_materials : uploads
  profiles ||--o{ user_activity_logs : generates
  AUTH_USERS { uuid id PK }
  profiles { uuid id PK, FK
    string full_name
    string role
    int department_id FK
    timestamp created_at }
  departments { int id PK
    string name UK
    timestamp created_at }
  semesters { int id PK
    string name UK
    timestamp created_at }
  material_categories { int id PK
    string name UK
    timestamp created_at }
  subjects { int id PK
    string name
    int department_id FK
    int semester_id FK
    timestamp created_at }
  study_materials { bigint id PK
    uuid uploader_id FK
    int subject_id FK
    int category_id FK
    string title
    string description
    string file_path UK
    boolean is_published
    timestamp created_at
    timestamp updated_at }
  user_activity_logs { bigint id PK
    uuid user_id FK
    string action
    string material_title
    timestamp created_at }
```
The design is normalized: a material stores only its subject, and the subject determines department and semester. Row Level Security enforces permissions in the database.

## Test checklist (run against your Supabase project)
- [ ] Register, log in, log out, wrong password, password reset
- [ ] Signed-out visitor sees only the login screen
- [ ] Upload, list, search, filter, download, edit, delete
- [ ] A second student cannot edit or delete your material
- [ ] Admin can publish, unpublish and manage lists
