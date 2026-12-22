import { beforeEach, describe, expect, test, vi } from "vitest";

// Links to S3 files, the client half: asked for one file at a time, reused
// while they last, and refusals passed on in the server's own words.

const reply = (body: unknown, { ok = true, status = 200 } = {}) =>
  Promise.resolve({ ok, status, json: () => Promise.resolve(body), text: () => Promise.resolve(String(body)) });
const in_minutes = (n: number) => new Date(Date.now() + n * 60_000).toISOString();
const fetchMock = vi.fn();
vi.stubGlobal("fetch", fetchMock);

import { audio_link, upload_link, put_file, _reset } from "./s3_links";

const sent = (i = 0) => {
  const [ url, init ] = fetchMock.mock.calls[i] as [ string, RequestInit ];
  return { url, init, body: typeof init.body === "string" ? JSON.parse(init.body) : init.body };
};

beforeEach(() => {
  _reset();
  fetchMock.mockReset();
  fetchMock.mockImplementation(() => reply({ url: "https://s3/a", expires_at: in_minutes(60) }));
  document.head.innerHTML = '<meta name="csrf-token" content="tok">';
});

describe("audio_link", () => {
  test("names the kit and the source, and carries the CSRF token", async () => {
    await expect(audio_link("k1", "s3://a.wav")).resolves.toMatchObject({ url: "https://s3/a" });
    expect(sent().url).toBe("/s3_links/audio");
    expect(sent().init.method).toBe("POST");
    expect((sent().init.headers as Record<string, string>)["X-CSRF-Token"]).toBe("tok");
    expect(sent().body).toEqual({ kit_uid: "k1", source: "s3://a.wav", describe: false });
  });

  test("the same file is asked for once, however many want it at a time", async () => {
    await Promise.all([ audio_link("k1", "s3://a.wav"), audio_link("k1", "s3://a.wav") ]);
    await audio_link("k1", "s3://a.wav");
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  test("another file, another kit, or its description is another question", async () => {
    await audio_link("k1", "s3://a.wav");
    await audio_link("k1", "s3://b.wav");
    await audio_link("k2", "s3://a.wav");
    await audio_link("k1", "s3://a.wav", { describe: true });
    expect(fetchMock).toHaveBeenCalledTimes(4);
  });

  test("a link that is nearly up is replaced", async () => {
    fetchMock.mockImplementationOnce(() => reply({ url: "https://s3/old", expires_at: in_minutes(4) }));
    await audio_link("k1", "s3://a.wav");
    await expect(audio_link("k1", "s3://a.wav")).resolves.toMatchObject({ url: "https://s3/a" });
  });

  test("a refusal is the server's message, and isn't remembered", async () => {
    fetchMock.mockImplementationOnce(() => reply({ error: "You are not a member" }, { ok: false, status: 403 }));
    await expect(audio_link("k1", "s3://a.wav")).rejects.toThrow("You are not a member");
    await expect(audio_link("k1", "s3://a.wav")).resolves.toMatchObject({ url: "https://s3/a" });
  });
});

describe("uploading", () => {
  test("a link is asked for each time", async () => {
    const file = new File([ "xyz" ], "a.wav");
    await upload_link("k1", "interviews", file);
    await upload_link("k1", "interviews", file);
    expect(fetchMock).toHaveBeenCalledTimes(2);
    expect(sent()).toMatchObject({ url: "/s3_links/upload", body: { kit_uid: "k1", folder: "interviews", name: "a.wav", size: 3 } });
  });

  test("the file goes to the link as it is, with nothing of this site's", async () => {
    const file = new File([ "x" ], "a.wav", { type: "audio/wav" });
    await put_file("https://s3/put", file);
    expect(sent().url).toBe("https://s3/put");
    expect(sent().init).toEqual({ method: "PUT", headers: { "Content-Type": "audio/wav" }, body: file });
  });

  test("S3's reason for refusing is passed on", async () => {
    fetchMock.mockImplementationOnce(() => reply(
      "<Error><Code>AccessDenied</Code><Message>Request has expired</Message></Error>", { ok: false, status: 403 }));
    await expect(put_file("https://s3/put", new File([], "a"))).rejects.toThrow("S3 refused: Request has expired");
  });

  test("a request that never got there says what to look at", async () => {
    fetchMock.mockImplementationOnce(() => Promise.reject(new TypeError("Failed to fetch")));
    await expect(put_file("https://s3/put", new File([], "a"))).rejects.toThrow(/CORS/);
  });
});
