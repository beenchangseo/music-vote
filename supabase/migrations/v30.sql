-- Plypick v30: 읽기 전용 역할이 playlists·teams 를 표 전체로 읽는다
-- Run after supabase/migrations/v29.sql. 코드 배포와 무관하다. 앱은 plypick_readonly 를 쓰지 않는다.
--
-- 배경
--   v29 는 두 표의 SELECT 를 열 단위로 주면서 share_code·invite_code 를 뺐다. 그래서 SELECT * 와 DataGrip 의 표
--   열기가 permission denied 였다. 운영자가 2026-12-09 두 열까지 읽게 하기로 했다. 읽는 사람은 share_code 로 아무
--   플레이리스트에, invite_code(/join/{invite_code})로 아무 밴드에 자기 카카오 계정으로 들어갈 수 있다. DB 쓰기
--   권한은 여전히 없고, 방장 토큰 playlist_admin.admin_token 은 계속 못 읽는다.
--
-- 하는 일
--   두 표의 SELECT 를 표 단위로 바꾼다. 표 단위 회수가 v29 의 열 권한까지 걷어서 두 표에 권한이 한 줄씩만 남는다.
--   나중에 더하는 열도 바로 읽힌다.
--
-- 다시 실행해도 무해하다 (REVOKE·GRANT 는 멱등). 데이터를 바꾸지 않는다.

BEGIN;

REVOKE SELECT ON playlists, teams FROM plypick_readonly;
GRANT SELECT ON playlists, teams TO plypick_readonly;

COMMIT;

-- ============================================================
-- 적용 확인
-- ============================================================
-- 1) 두 표는 표 전체로 읽고 playlist_admin 은 못 읽는다. true, true, true, true, false 다.
--
--   SELECT
--     has_table_privilege('plypick_readonly', 'public.playlists', 'SELECT') AS playlists,
--     has_table_privilege('plypick_readonly', 'public.teams', 'SELECT') AS teams,
--     has_column_privilege('plypick_readonly', 'public.playlists', 'share_code', 'SELECT') AS share_code,
--     has_column_privilege('plypick_readonly', 'public.teams', 'invite_code', 'SELECT') AS invite_code,
--     has_table_privilege('plypick_readonly', 'public.playlist_admin', 'SELECT') AS playlist_admin;
--
-- 2) v29 의 열 권한이 남지 않았다. 0행이다.
--
--   SELECT c.relname, a.attname
--   FROM pg_attribute a
--   JOIN pg_class c ON c.oid = a.attrelid
--   WHERE c.oid IN ('public.playlists'::regclass, 'public.teams'::regclass)
--     AND a.attacl::text LIKE '%plypick_readonly=%';
--
-- 3) 쓰기 권한은 여전히 없다. v29.sql "적용 확인" 2) 의 세 SELECT 가 모두 0행이다.
--
-- 4) plypick_readonly 로 접속해서 돌린다. 둘 다 한 줄이 나온다.
--
--   SELECT * FROM teams LIMIT 1;
--   SELECT * FROM playlists LIMIT 1;

-- ============================================================
-- 되돌리기
-- ============================================================
-- v29 의 열 단위 권한으로 돌아간다. v29.sql 을 다시 돌리면 표 단위 권한을 걷고 비밀 열을 뺀 열마다 다시 준다.
