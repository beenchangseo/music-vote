import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const sql = readFileSync("supabase/migrations/v29.sql", "utf8");
const statements = sql
  .split("\n")
  .filter((line) => !line.trimStart().startsWith("--"))
  .join("\n");

// What each GRANT ... TO plypick_readonly hands over, up to the TO.
const grantsToReadonly = [...statements.matchAll(/GRANT\s+([^;]*?)\s+TO\s+plypick_readonly\b/gi)].map(
  (m) => m[1],
);

describe("plypick_readonly, the production read-only login", () => {
  // A role membership or any write privilege would make the login more than read-only.
  it("grants plypick_readonly nothing but SELECT and schema USAGE", () => {
    expect(grantsToReadonly.length).toBeGreaterThan(0);
    for (const grant of grantsToReadonly) {
      expect(grant).toMatch(/^(SELECT(\s*\([^)]*\))?|USAGE)\s+ON\s/i);
    }
  });

  it("keeps playlist_admin, which holds the host's admin_token, out of reach", () => {
    expect(statements).toMatch(/REVOKE\s+ALL\s+ON\s+playlist_admin\s+FROM\s+plypick_readonly\s*;/i);
    expect(grantsToReadonly.join("\n")).not.toMatch(/\bplaylist_admin\b/i);
  });

  // A table-level grant on either table would expose the secret column whatever the column grants say.
  it("reads playlists and teams column by column, without share_code and invite_code", () => {
    expect(statements).toMatch(/\(\s*'playlists'\s*,\s*'share_code'\s*\)/);
    expect(statements).toMatch(/\(\s*'teams'\s*,\s*'invite_code'\s*\)/);
    expect(grantsToReadonly.join("\n")).not.toMatch(/\b(playlists|teams)\b/i);
  });

  // The operator turns LOGIN on by hand; a re-run must not set a password or close the login again.
  it("leaves LOGIN and the password to the operator", () => {
    expect(statements).not.toMatch(/\bLOGIN\b/i);
    expect(statements).not.toMatch(/\bPASSWORD\b/i);
    expect(statements).not.toMatch(/ALTER\s+ROLE[^;]*\bNOLOGIN\b/i);
  });

  // Both trust auth.uid(), and a direct login can set the session setting auth.uid() reads to anyone's id.
  it("takes the vote and member functions away from PUBLIC and keeps them for authenticated", () => {
    for (const fn of ["cast_playlist_vote(UUID, SMALLINT, TEXT)", "register_playlist_member(UUID)"]) {
      expect(statements).toContain(`REVOKE ALL ON FUNCTION ${fn} FROM PUBLIC, anon;`);
      expect(statements).toContain(`GRANT EXECUTE ON FUNCTION ${fn} TO authenticated;`);
    }
  });
});
