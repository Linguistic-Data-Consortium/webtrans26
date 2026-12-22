import { describe, expect, test, vi, beforeEach } from "vitest";
import { readFileSync, readdirSync, statSync } from "fs";
import path from "path";

// The one rule for what a kit's s3:// source means and where its link comes
// from — lib/ldcjs/s3_source.js, aws/s3_project_prefixes.md.

const links = vi.hoisted(() => ({
  audio_link: vi.fn((kit: string, src: string, _o?: unknown) =>
    Promise.resolve({ url: `link:${kit}:${src}`, content_type: "audio/wav", uid: "abc" })),
}));
vi.mock("./s3_links", () => links);

import { is_s3_source, head_source, entry_source, resolve_audio, set_s3_project, signed_url_for } from "./s3_source";

const on = { kit_uid: "k1", project_id: 7 };

beforeEach(() => {
  set_s3_project(null);
  links.audio_link.mockClear();
});

describe("everything after s3:// is a path under the project", () => {
  test("whatever follows s3://, with or without a slash", () => {
    expect(is_s3_source("s3://foo", on)).toBe(true);
    expect(is_s3_source("s3://foo/bar/take1.wav", on)).toBe(true);
  });

  test("a kit with no project has no s3 sources", () => {
    expect(is_s3_source("s3://foo", { kit_uid: "k1", project_id: null })).toBe(false);
    expect(is_s3_source("s3://foo", { kit_uid: "k1", project_id: undefined })).toBe(false);
  });

  test("http urls, paths and nothing are not s3 sources", () => {
    for (const src of [ "https://example.org/a.wav", "/test_tone_10s.wav", "s3://", "s3", "", null, undefined ])
      expect(is_s3_source(src, on)).toBe(false);
  });

  test("the link comes from the server, for this kit and the source as written", async () => {
    await expect(signed_url_for("s3://my-bucket/a.wav", on)).resolves.toBe("link:k1:s3://my-bucket/a.wav");
  });

  test("so does what the file says about itself", async () => {
    await expect(head_source("s3://foo/rec", on)).resolves.toEqual({ ContentType: "audio/wav", Metadata: { uid: "abc" } });
    expect(links.audio_link).toHaveBeenCalledWith("k1", "s3://foo/rec", { describe: true });
  });
});

describe("with project S3 off", () => {
  test("nothing is an s3 source, and no link is asked for", async () => {
    expect(is_s3_source("s3://my-bucket/a.wav")).toBe(false);
    await expect(signed_url_for("s3://my-bucket/a.wav")).rejects.toThrow(/not an s3 source/);
    expect(links.audio_link).not.toHaveBeenCalled();
  });

  test("a kit with s3 audio says that's why there is none", () => {
    const alert = vi.spyOn(window, "alert").mockImplementation(() => {});
    expect(resolve_audio("s3://b/a.wav", { "s3://b/a.wav": "s3://b/a.wav" })).toBeUndefined();
    expect(alert.mock.calls[0][0]).toMatch(/isn't set up on this server/);
    alert.mockRestore();
  });
});

describe("one manifest entry, one answer, whichever string a site starts from", () => {
  test("the entry's own name wins when it is a source", () => {
    expect(entry_source("s3://b/k.wav", { "s3://b/k.wav": "s3://b/k.wav" }, on)).toBe("s3://b/k.wav");
  });

  test("otherwise the manifest's value for it", () => {
    expect(entry_source("doc1", { doc1: "s3://b/k.wav" }, on)).toBe("s3://b/k.wav");
  });

  test("neither: not an s3 entry", () => {
    expect(entry_source("doc1", { doc1: "https://x/a.wav" }, on)).toBeNull();
  });

  test("resolve_audio signs an s3 entry and records the url", async () => {
    set_s3_project(on);
    const urls: Record<string, string> = { "s3://foo": "s3://foo" };
    await expect(resolve_audio("s3://foo", urls)).resolves.toEqual({ wav: "s3://foo", wav_url: "link:k1:s3://foo" });
    expect(urls["s3://foo"]).toBe("link:k1:s3://foo");
  });

  test("resolve_audio passes an http url through", async () => {
    const urls: Record<string, string> = {};
    await expect(resolve_audio("https://x/a.wav", urls)).resolves.toEqual({ wav: "https://x/a.wav", wav_url: "https://x/a.wav" });
  });

  test("resolve_audio passes a path through", async () => {
    const urls = { doc: "/a.wav" };
    await expect(resolve_audio("doc", urls)).resolves.toEqual({ wav: "doc", wav_url: "/a.wav" });
  });

  test("resolve_audio with nothing to go on returns undefined, as the copies it replaced did", () => {
    expect(resolve_audio("doc", {})).toBeUndefined();
  });

  test("resolve_audio alerts on an s3 value it can't resolve", () => {
    const alert = vi.spyOn(window, "alert").mockImplementation(() => {});
    expect(resolve_audio("doc", { doc: "s3" })).toBeUndefined();
    expect(alert).toHaveBeenCalledOnce();
    alert.mockRestore();
  });
});

// What these guard against is not a wrong answer but another way in: code that
// works out S3 locations for itself, or holds credentials to reach them with.
describe("one way to S3", () => {
  const root = path.resolve("app/javascript");
  function files(dir: string): string[] {
    return readdirSync(dir).flatMap((f) => {
      const p = path.join(dir, f);
      if (statSync(p).isDirectory()) return files(p);
      return /\.(js|ts|svelte)$/.test(p) && !/\.test\.ts$/.test(p) ? [p] : [];
    });
  }
  const sources = files(root).map((p) => [path.relative(root, p), readFileSync(p, "utf8")] as const);

  test("nothing in the browser uses the AWS SDK, or asks the server for credentials", () => {
    const hits = sources.filter(([, src]) => /@aws-sdk|secretAccessKey|secret_access_key|['"`]\/(token|s3_session)\b/.test(src));
    expect(hits.map(([ f ]) => f)).toEqual([]);
    expect(readFileSync("package.json", "utf8")).not.toContain("@aws-sdk");
  });

  test("links are asked for in one place", () => {
    const hits = sources.filter(([, src]) => src.includes("/s3_links/")).map(([ f ]) => f);
    expect(hits).toEqual([ "lib/ldcjs/s3_links.js" ]);
  });
});
