import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { CLICK_IDS } from "../click-ids";

const SRC = join(__dirname, "..", "..");

function sourceFiles(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) return entry.name === "__tests__" ? [] : sourceFiles(path);
    return /\.tsx?$/.test(entry.name) ? [path] : [];
  });
}

describe("CLICK_IDS", () => {
  it("every id is a distinct kebab-case value, safe to read as an HTML id in GTM", () => {
    const ids = Object.values(CLICK_IDS);
    expect(new Set(ids).size).toBe(ids.length);
    for (const id of ids) expect(id).toMatch(/^[a-z]+(-[a-z]+)*$/);
  });

  it("every id is passed at exactly one place in the code; the landing e2e checks the page has each once", () => {
    const code = sourceFiles(SRC).map((path) => readFileSync(path, "utf8"));
    const uses = Object.keys(CLICK_IDS).map((key) => ({
      key,
      count: code.reduce((sum, text) => sum + (text.match(new RegExp(`CLICK_IDS\\.${key}\\b`, "g"))?.length ?? 0), 0),
    }));
    expect(uses).toEqual(Object.keys(CLICK_IDS).map((key) => ({ key, count: 1 })));
  });
});
