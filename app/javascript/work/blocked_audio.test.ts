import { beforeEach, describe, expect, test, vi } from "vitest";

const error = vi.hoisted(() => vi.fn());
vi.mock("svelte-sonner", () => ({ toast: { error } }));

import { report_blocked_audio } from "./blocked_audio";

function refuse(effectiveDirective: string, blockedURI: string) {
  document.dispatchEvent(Object.assign(new Event("securitypolicyviolation"), { effectiveDirective, blockedURI }));
}

describe("audio the browser refuses to load", () => {
  report_blocked_audio();
  beforeEach(() => error.mockClear());

  test("the site is named once, however many requests it refused", () => {
    refuse("connect-src", "https://one.example.org/a.wav");
    refuse("media-src", "https://one.example.org/b.wav");
    expect(error).toHaveBeenCalledOnce();
    expect(error.mock.calls[0][0]).toContain("https://one.example.org");
    expect(error.mock.calls[0][0]).toContain("AUDIO_HOSTS");

    refuse("connect-src", "https://two.example.org/a.wav");
    expect(error).toHaveBeenCalledTimes(2);
  });

  test("other refusals aren't about audio", () => {
    refuse("script-src-elem", "https://three.example.org/x.js");
    refuse("connect-src", "inline");
    expect(error).not.toHaveBeenCalled();
  });
});
