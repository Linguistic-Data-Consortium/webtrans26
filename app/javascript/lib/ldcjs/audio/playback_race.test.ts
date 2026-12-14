import { beforeEach, describe, expect, test, vi } from "vitest";

// The playback race: pressing space a second time while the first playback is
// still loading. play_audio_object awaits `canplay` before calling play(), and
// everything here is about that window.
//
// Three properties, all of which the pre-fix shape got wrong, and none of
// which had a test in any app — the fix was found by reading the code.

// A fake media element that never loads on its own: the test decides when
// `canplay` fires, which is what makes the window observable at all.
class FakeAudio {
  readyState = 0;
  currentTime = 0;
  duration = 10;
  muted = true;
  seekable = { end: () => 0 };
  listeners: Record<string, Array<() => void>> = {};
  load_calls = 0;
  play_calls = 0;
  pause_calls = 0;
  play_result: Promise<void> = Promise.resolve();

  addEventListener(name: string, f: () => void) {
    (this.listeners[name] ||= []).push(f);
  }
  load() { this.load_calls++; }
  play() { this.play_calls++; return this.play_result; }
  pause() { this.pause_calls++; }
  fire(name: string) { (this.listeners[name] || []).forEach(f => f()); }
}

let audio_main: any;

beforeEach(async () => {
  vi.resetModules();
  (globalThis as any).Audio = FakeAudio;
  (globalThis as any).AudioContext = class {
    state = "running";
    resume() {}
    createMediaStreamSource() { return { connect() {} }; }
    get destination() { return {}; }
  };
  (window as any).ldc = { vars: { loop: { set: () => {} } } };
  (window as any).AudioContext = (globalThis as any).AudioContext;
  audio_main = await import("./main");
});

const src = () => ({ beg: 0, end: 1 });

// play_src_with_audio takes an audio *node*, not an element: it reads .docid
// and awaits .audio, which resolves to the element. Getting this wrong is how
// the first version of this test failed — on `undefined.then`, not on any
// property of the fix.
const node = (element: FakeAudio) => ({ docid: "a.wav", audio: Promise.resolve(element) });

// One tick for the .audio promise, one for play_audio_object to reach its await.
async function start(element: FakeAudio) {
  audio_main.play_src_with_audio(node(element), src());
  for (let i = 0; i < 4; i++) await Promise.resolve();
}

describe("a stop during the load window", () => {
  // Property 1: is_playing() must be true while the load is in flight, or a
  // concurrent stop takes the "start playing" branch instead of the stop one.
  test("is_playing() is true before canplay fires", async () => {
    const audio = new FakeAudio();
    await start(audio);
    expect(audio.load_calls).toBe(1);
    expect(audio.play_calls).toBe(0);
    expect(audio_main.is_playing()).toBe(true);
  });

  // Property 2: a stop that fires during the window must win. Without the
  // bail, canplay re-arms playback the user already cancelled.
  test("a stop before canplay means play() is never called", async () => {
    const audio = new FakeAudio();
    await start(audio);

    audio_main.stop_playing();
    expect(audio_main.is_playing()).toBe(false);

    audio.fire("canplay");
    await Promise.resolve();
    await Promise.resolve();

    expect(audio.play_calls).toBe(0);
    expect(audio_main.is_playing()).toBe(false);
  });

  test("without a stop, canplay does start playback", async () => {
    const audio = new FakeAudio();
    await start(audio);
    audio.fire("canplay");
    for (let i = 0; i < 4; i++) await Promise.resolve();
    expect(audio.play_calls).toBe(1);
  });
});

describe("play() rejecting", () => {
  // Property 3: pause()/load() interrupting a pending play() rejects with
  // AbortError. It is expected here and must not reach the console.
  //
  // On its own this test proves nothing — the pre-fix shape passes it too,
  // because it has no rejection handler at all and so logs nothing either.
  // Its companion below is what makes the pair discriminate: against the
  // unfixed code that one fails, this one does not.
  test("an AbortError is swallowed", async () => {
    const spy = vi.spyOn(console, "error").mockImplementation(() => {});
    const audio = new FakeAudio();
    const err: any = new Error("interrupted"); err.name = "AbortError";
    audio.play_result = Promise.reject(err);

    await start(audio);
    audio.fire("canplay");
    for (let i = 0; i < 6; i++) await Promise.resolve();

    expect(spy).not.toHaveBeenCalled();
    spy.mockRestore();
  });

  // Any other rejection is a real fault and must still be reported.
  test("any other rejection is still logged", async () => {
    const spy = vi.spyOn(console, "error").mockImplementation(() => {});
    const audio = new FakeAudio();
    audio.play_result = Promise.reject(new Error("something else"));

    await start(audio);
    audio.fire("canplay");
    for (let i = 0; i < 6; i++) await Promise.resolve();

    expect(spy).toHaveBeenCalled();
    spy.mockRestore();
  });
});
