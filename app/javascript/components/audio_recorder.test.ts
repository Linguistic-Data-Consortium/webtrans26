import { render, screen } from "@testing-library/svelte";
import { tick } from "svelte";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";

// The capture itself belongs to lib/ldcjs/audio and is exercised by its own
// tests. What is worth testing here is the seam this component adds: that a
// finished take becomes a File with a name, handed to whoever asked for it,
// and that the Save link is the caller's choice rather than always present.
const graph = {
  analyze: vi.fn(),
  destroy: vi.fn(),
  worklet: { port: { onmessage: null as null | ((e: { data: unknown }) => void), postMessage: vi.fn() } },
};

const audio_context = {
  resume: vi.fn(async () => {}),
  audioWorklet: { addModule: vi.fn(async () => {}) },
};

const track = { stop: vi.fn() };
const stream = { getTracks: () => [ track ] };

vi.mock("../lib/ldcjs/audio/main.js", () => ({
  getUserMedia: vi.fn(async () => stream),
  get_audio_context: vi.fn(() => audio_context),
  create_node_graph: vi.fn(() => graph),
  create_blob: vi.fn(() => new Blob([ "RIFF" ], { type: "audio/wav" })),
  filename_from_date: () => "20261216T120000",
}));

vi.mock("../lib/ldcjs/audio/wave_riff.js", () => ({
  WaveRiff: class { constructor(_name: string) {} },
}));

import AudioRecorder from "./audio_recorder.svelte";

// Record, then stop, then let the worklet hand its chunks back -- which is the
// only point at which a take exists.
// start() awaits getUserMedia, then resume(), then addModule before the graph
// exists, so a single tick is not enough -- the button still says Record and
// the test fails looking for Stop, which reads like the component is broken.
async function flush() {
  for (let i = 0; i < 10; i++) { await tick(); await Promise.resolve(); }
}

async function record_a_take(finish = true) {
  (screen.getByText("Record") as HTMLButtonElement).click();
  await flush();
  (screen.getByText("Stop") as HTMLButtonElement).click();
  await flush();
  if (finish) {
    graph.worklet.port.onmessage?.({ data: [ new Float32Array([ 0.1, 0.2 ]) ] });
    await flush();
  }
}

describe("audio_recorder.svelte", () => {
  let originalCreateObjectURL: typeof URL.createObjectURL;

  beforeEach(() => {
    originalCreateObjectURL = URL.createObjectURL;
    URL.createObjectURL = vi.fn(() => "blob:take");
    (window as unknown as { ldc: unknown }).ldc = { vars: { loop: new Map() } };
    graph.worklet.port.onmessage = null;
    vi.clearAllMocks();
  });

  afterEach(() => {
    URL.createObjectURL = originalCreateObjectURL;
  });

  test("hands a finished take to onrecorded as a named File", async () => {
    const onrecorded = vi.fn();
    render(AudioRecorder, { onrecorded });
    await record_a_take();

    expect(onrecorded).toHaveBeenCalledTimes(1);
    const file = onrecorded.mock.calls[0][0];
    expect(file).toBeInstanceOf(File);
    expect(file.name).toBe("20261216T120000.wav");
    expect(file.type).toBe("audio/wav");
  });

  test("hands over nothing when the worklet returns no audio", async () => {
    const onrecorded = vi.fn();
    render(AudioRecorder, { onrecorded });
    await record_a_take(false);
    graph.worklet.port.onmessage?.({ data: [] });
    await flush();

    expect(onrecorded).not.toHaveBeenCalled();
    expect(screen.getByText(/Nothing was captured/)).toBeTruthy();
  });

  test("offers the Save link by default", async () => {
    const { container } = render(AudioRecorder);
    await record_a_take();
    expect(container.querySelector("a[download]")).not.toBeNull();
  });

  test("omits the Save link when the caller does not want one", async () => {
    const { container } = render(AudioRecorder, { offer_download: false });
    await record_a_take();
    // The take still exists -- it is playable, just not saveable here.
    expect(container.querySelector("audio")).not.toBeNull();
    expect(container.querySelector("a[download]")).toBeNull();
  });

  test("releases the microphone once the take is handed back", async () => {
    render(AudioRecorder, { onrecorded: vi.fn() });
    await record_a_take();
    expect(track.stop).toHaveBeenCalled();
  });

  test("says nothing about where the audio goes -- that is the page's claim", async () => {
    const { container } = render(AudioRecorder, { onrecorded: vi.fn() });
    await record_a_take();
    expect(container.textContent).not.toMatch(/nothing is uploaded/i);
    expect(container.textContent).not.toMatch(/stay on this computer/i);
  });
});
