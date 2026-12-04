-- Plypick v29: 운영 DB 읽기 전용 접속 역할
-- Run after supabase/migrations/v28.sql. 코드 배포와 무관하다. 앱은 이 역할을 쓰지 않는다. 실행 권한을 걷는 두 함수는
-- 앱이 createServerSupabaseClient 의 authenticated 로 부르고(src/actions/vote.ts, src/actions/member.ts), 그 권한은
-- 아래에서 다시 적는다.
--
-- 배경
--   운영자 말고 한 사람이 운영 DB 를 읽어야 한다. 대시보드의 Read-only 멤버 역할은 Team 요금제라서, Postgres 역할을
--   하나 만들고 그 사람은 공유 pooler 에 plypick_readonly.vwygluhbrxtfcegkmgid 로 로그인한다. 읽는 범위는 운영자와
--   같다. public 의 테이블·뷰를 모두 읽고, 비밀 값과 auth 스키마만 못 읽는다.
--
-- 하는 일
--   1) plypick_readonly 역할을 NOLOGIN 으로 만든다. LOGIN 과 비밀번호는 운영자가 손으로 켠다(supabase/README.md
--      "읽기 전용 접속"). 이 파일은 LOGIN 을 건드리지 않아서, 다시 돌려도 열어 둔 접속을 닫지 않는다.
--   2) cast_playlist_vote·register_playlist_member 의 PUBLIC·anon 실행 권한을 걷는다. 둘 다 auth.uid() 를 믿는
--      SECURITY DEFINER 인데, v10·v12·v23·v24 는 authenticated 에 주기만 하고 PUBLIC 에서 걷지 않았다. 그래서
--      plypick_readonly 도 두 함수를 부를 수 있다. DB 에 바로 로그인한 세션은 auth.uid() 가 읽는 세션 설정
--      (request.jwt.claim.sub·request.jwt.claims)을 아무 사용자의 id 로 바꿀 수 있으니, 읽기 전용 계정이 누구로든
--      투표하고 멤버로 등록하게 된다. 함수 본문은 다시 정의하지 않는다.
--   3) public 을 읽게 한다. 테이블·뷰를 이름으로 적는다(권한은 기본값에 기대지 않는다, supabase/README.md).
--      비밀 값은 빼고 준다.
--        playlist_admin.admin_token  방장 토큰. 표 전체를 주지 않는다
--        playlists.share_code        플레이리스트 주소. 알면 그 플레이리스트에 들어간다
--        teams.invite_code           밴드 초대 링크 /join/{invite_code}
--      auth 와 다른 스키마에는 아무것도 주지 않는다.
--
-- 다시 실행해도 무해하다 (역할은 없을 때만 만들고, ALTER ROLE·REVOKE·GRANT 는 멱등). 데이터를 바꾸지 않는다.

BEGIN;

-- ============================================================
-- 1. 역할
-- ============================================================
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'plypick_readonly') THEN
    CREATE ROLE plypick_readonly NOLOGIN;
  END IF;
END
$$;

-- public 의 모든 표에 RLS 가 켜져 있고 v18 뒤로 SELECT 정책이 하나도 없다(앱의 읽기는 RLS 를 넘는 service_role 이
-- 한다). 그래서 BYPASSRLS 가 없으면 이 역할은 어느 표에서든 0행을 읽는다. 쓰기 권한이 하나도 없으니 BYPASSRLS 는
-- SELECT 할 수 있는 표의 행 거르기만 걷는다. DataGrip 은 introspection 과 콘솔마다 연결을 따로 열어서 한도를 5 로 둔다.
ALTER ROLE plypick_readonly BYPASSRLS CONNECTION LIMIT 5;

-- 작은 운영 인스턴스에서 실수로 무거운 쿼리나 쓰기를 돌리지 않게 한다. 세션이 read_only 를 끌 수 있어서 보안 경계는
-- 아니다. 경계는 권한이다. 열어 둔 트랜잭션은 읽은 표의 잠금을 쥐고 있어서, 운영자의 ALTER TABLE 과 그 뒤에 줄 선 앱
-- 쿼리를 세운다. statement_timeout 은 그 상태를 끊지 않아서 따로 끊는다.
ALTER ROLE plypick_readonly SET default_transaction_read_only = on;
ALTER ROLE plypick_readonly SET statement_timeout = '30s';
ALTER ROLE plypick_readonly SET idle_in_transaction_session_timeout = '1min';

-- ============================================================
-- 2. auth.uid() 를 믿는 함수의 PUBLIC 실행 권한 회수
-- ============================================================
REVOKE ALL ON FUNCTION cast_playlist_vote(UUID, SMALLINT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION cast_playlist_vote(UUID, SMALLINT, TEXT) TO authenticated;

REVOKE ALL ON FUNCTION register_playlist_member(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION register_playlist_member(UUID) TO authenticated;

-- ============================================================
-- 3. 읽기
-- ============================================================
GRANT USAGE ON SCHEMA public TO plypick_readonly;

GRANT SELECT ON
  songs, votes, comments, setlist_items, playlist_members, song_versions, youtube_search_cache, team_members,
  song_vote_summary, song_voters, song_engagement_counts, playlist_stats, home_stats
TO plypick_readonly;

REVOKE ALL ON playlist_admin FROM plypick_readonly;

-- 비밀 값이 든 열. 표 단위 SELECT 를 걷고 그 열 말고 지금 있는 열을 모두 준다. 표 단위 회수는 열 권한도 함께 걷어서,
-- 다시 돌리면 그 사이 생긴 열까지 처음부터 다시 센다.
DO $$
DECLARE
  v_secret RECORD;
  v_columns TEXT;
BEGIN
  FOR v_secret IN
    SELECT * FROM (VALUES
      ('playlists', 'share_code'),
      ('teams', 'invite_code')
    ) AS s(table_name, column_name)
  LOOP
    EXECUTE format('REVOKE SELECT ON public.%I FROM plypick_readonly', v_secret.table_name);
    EXECUTE format('REVOKE SELECT (%I) ON public.%I FROM plypick_readonly', v_secret.column_name, v_secret.table_name);

    SELECT string_agg(quote_ident(a.attname), ', ' ORDER BY a.attnum)
    INTO v_columns
    FROM pg_attribute a
    WHERE a.attrelid = format('public.%I', v_secret.table_name)::regclass
      AND a.attnum > 0
      AND NOT a.attisdropped
      AND a.attname <> v_secret.column_name;

    EXECUTE format('GRANT SELECT (%s) ON public.%I TO plypick_readonly', v_columns, v_secret.table_name);
  END LOOP;
END
$$;

COMMIT;

-- ============================================================
-- 적용 확인
-- ============================================================
-- 0) 적용 **전**에 postgres 로 돌린다. 앞의 둘이 모두 true 이고 server_version 이 16 이상이어야 한다. 16 부터는
--    BYPASSRLS 를 가진 역할이 남에게 BYPASSRLS 를 준다. 15 까지는 superuser 만 줘서, 그냥 15 에서는 ALTER ROLE 이
--    "must be superuser to change bypassrls attribute" 로 멈춘다. Supabase 문서에 alter role … with bypassrls 가
--    있지만 운영 DB 에서 확인하지는 않았다. 멈춰도 BEGIN … COMMIT 안이라 아무것도 남지 않는다.
--
--   SELECT rolcreaterole, rolbypassrls, current_setting('server_version') AS server_version
--   FROM pg_roles
--   WHERE rolname = current_user;
--
-- 1) 역할 속성. rolcanlogin 은 적용 직후 false 이고 운영자가 LOGIN 을 켠 뒤 true 다. rolbypassrls true,
--    rolconnlimit 5, rolconfig {default_transaction_read_only=on,statement_timeout=30s,idle_in_transaction_session_timeout=1min}.
--
--   SELECT rolcanlogin, rolbypassrls, rolconnlimit, rolconfig
--   FROM pg_roles
--   WHERE rolname = 'plypick_readonly';
--
-- 2) 쓰기 권한이 하나도 없다. 세 SELECT 모두 0행이어야 한다. 표·뷰의 쓰기(열 단위 포함), 시퀀스 nextval, 스키마에
--    객체 만들기 순서다.
--
--   SELECT n.nspname, c.relname, p.priv
--   FROM pg_class c
--   JOIN pg_namespace n ON n.oid = c.relnamespace
--   CROSS JOIN unnest(ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER']) AS p(priv)
--   WHERE c.relkind IN ('r', 'p', 'v', 'm', 'f')
--     AND n.nspname NOT IN ('pg_catalog', 'information_schema')
--     AND CASE WHEN p.priv IN ('INSERT', 'UPDATE', 'REFERENCES')
--              THEN has_any_column_privilege('plypick_readonly', c.oid, p.priv)
--              ELSE has_table_privilege('plypick_readonly', c.oid, p.priv) END
--   ORDER BY 1, 2, 3;
--
--   SELECT n.nspname, c.relname
--   FROM pg_class c
--   JOIN pg_namespace n ON n.oid = c.relnamespace
--   WHERE CASE WHEN c.relkind = 'S'
--              THEN has_sequence_privilege('plypick_readonly', c.oid, 'USAGE,UPDATE')
--              ELSE false END;
--
--   SELECT nspname FROM pg_namespace WHERE has_schema_privilege('plypick_readonly', oid, 'CREATE');
--
-- 3) 비밀 값과 auth 를 못 읽는다. 다섯 칸 모두 false 다.
--
--   SELECT
--     has_column_privilege('plypick_readonly', 'public.playlists', 'share_code', 'SELECT') AS share_code,
--     has_column_privilege('plypick_readonly', 'public.teams', 'invite_code', 'SELECT') AS invite_code,
--     has_table_privilege('plypick_readonly', 'public.playlist_admin', 'SELECT') AS playlist_admin,
--     has_schema_privilege('plypick_readonly', 'auth', 'USAGE') AS auth_schema,
--     has_table_privilege('plypick_readonly', 'auth.users', 'SELECT') AS auth_users;
--
--    public 밖에서 읽히는 표·뷰. 0행이 기대값이다. Supabase 가 PUBLIC 에 열어 둔 것이 나오면 운영자와 하나씩 본다.
--
--   SELECT n.nspname, c.relname
--   FROM pg_class c
--   JOIN pg_namespace n ON n.oid = c.relnamespace
--   WHERE c.relkind IN ('r', 'p', 'v', 'm', 'f')
--     AND n.nspname NOT IN ('public', 'pg_catalog', 'information_schema')
--     AND has_schema_privilege('plypick_readonly', n.oid, 'USAGE')
--     AND has_any_column_privilege('plypick_readonly', c.oid, 'SELECT')
--   ORDER BY 1, 2;
--
-- 4) 이 역할이 부를 수 있는 SECURITY DEFINER 함수. public 은 0행이어야 한다. Supabase 내부 스키마의 함수가 나오면
--    비밀번호를 건네기 전에 운영자와 하나씩 본다. auth.uid() 같은 세션 설정을 믿는 함수면 막는다.
--
--   SELECT n.nspname, p.proname, pg_get_function_identity_arguments(p.oid) AS args
--   FROM pg_proc p
--   JOIN pg_namespace n ON n.oid = p.pronamespace
--   WHERE p.prosecdef
--     AND has_schema_privilege('plypick_readonly', n.oid, 'USAGE')
--     AND has_function_privilege('plypick_readonly', p.oid, 'EXECUTE')
--   ORDER BY 1, 2;
--
-- 5) 비밀 값 말고 다른 열은 읽는다. 두 칸 모두 true 다.
--
--   SELECT
--     has_column_privilege('plypick_readonly', 'public.playlists', 'id', 'SELECT') AS playlists_id,
--     has_column_privilege('plypick_readonly', 'public.teams', 'name', 'SELECT') AS teams_name;
--
-- 6) 운영자가 LOGIN 을 켠 뒤 plypick_readonly 로 접속해서 돌린다.
--
--   SELECT count(*) FROM songs;               -- 0 보다 크다. 0 이면 BYPASSRLS 가 빠졌다
--   SELECT count(*) FROM song_vote_summary;   -- 오류 없이 수가 나온다
--   SELECT id, title FROM playlists LIMIT 1;  -- 한 줄
--   SELECT share_code FROM playlists LIMIT 1; -- permission denied for table playlists

-- ============================================================
-- 되돌리기
-- ============================================================
-- 역할을 없앤다. 먼저 supabase/README.md "읽기 전용 접속"의 닫기로 접속을 끊는다. 두 함수의 실행 권한은 되돌리지
-- 않는다. PUBLIC 에 다시 줄 이유가 없다.
--
-- REVOKE ALL ON ALL TABLES IN SCHEMA public FROM plypick_readonly;
-- REVOKE USAGE ON SCHEMA public FROM plypick_readonly;
-- DROP ROLE plypick_readonly;
