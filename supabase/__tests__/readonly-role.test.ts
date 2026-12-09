import { readdirSync, readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const DIR = "supabase/migrations";

function withoutComments(sql: string): string {
  return sql
    .split("\n")
    .filter((line) => !line.trimStart().startsWith("--"))
    .join("\n");
}

const migrations = readdirSync(DIR)
  .filter((file) => /^v\d+\.sql$/.test(file))
  .map((file) => ({ file, statements: withoutComments(readFileSync(`${DIR}/${file}`, "utf8")) }));
const touchingReadonly = migrations.filter(({ statements }) => /\bplypick_readonly\b/i.test(statements));
const v29 = migrations.find(({ file }) => file === "v29.sql")!.statements;

// What each GRANT ... TO plypick_readonly hands over, up to the TO, in every migration.
const grantsToReadonly = touchingReadonly.flatMap(({ file, statements }) =>
  [...statements.matchAll(/GRANT\s+([^;]*?)\s+TO\s+plypick_readonly\b/gi)].map((m) => ({ file, grant: m[1] })),
);

describe("plypick_readonly, the production read-only login", () => {
  // A role membership or any write privilege would make the login more than read-only.
  it("is granted nothing but SELECT and schema USAGE by any migration", () => {
    expect(grantsToReadonly.length).toBeGreaterThan(0);
    for (const { file, grant } of grantsToReadonly) {
      expect(grant, file).toMatch(/^(SELECT(\s*\([^)]*\))?|USAGE)\s+ON\s/i);
    }
  });

  it("never reaches playlist_admin, which holds the host's admin_token", () => {
    expect(v29).toMatch(/REVOKE\s+ALL\s+ON\s+playlist_admin\s+FROM\s+plypick_readonly\s*;/i);
    for (const { file, grant } of grantsToReadonly) {
      expect(grant, file).not.toMatch(/\bplaylist_admin\b/i);
    }
  });

  // The operator turns LOGIN on by hand; a re-run must not set a password or close the login again.
  it("leaves LOGIN and the password to the operator", () => {
    for (const { file, statements } of touchingReadonly) {
      expect(statements, file).not.toMatch(/\bLOGIN\b/i);
      expect(statements, file).not.toMatch(/\bPASSWORD\b/i);
      expect(statements, file).not.toMatch(/ALTER\s+ROLE[^;]*\bNOLOGIN\b/i);
    }
  });

  // Both trust auth.uid(), and a direct login can set the session setting auth.uid() reads to anyone's id.
  it("takes the vote and member functions away from PUBLIC and keeps them for authenticated", () => {
    for (const fn of ["cast_playlist_vote(UUID, SMALLINT, TEXT)", "register_playlist_member(UUID)"]) {
      expect(v29).toContain(`REVOKE ALL ON FUNCTION ${fn} FROM PUBLIC, anon;`);
      expect(v29).toContain(`GRANT EXECUTE ON FUNCTION ${fn} TO authenticated;`);
    }
  });
});
