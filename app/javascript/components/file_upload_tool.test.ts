import { render, screen } from "@testing-library/svelte";
import { tick } from "svelte";
import { beforeEach, describe, expect, test, vi } from "vitest";
import { make_recorder } from "../work/file_activity";

// A recording is uploaded by the same path a chosen file is, so what is worth
// testing is the seam: that a take reaches the queue, that choosing files
// afterwards does not discard it, and that one run uploads both. The capture
// is mocked at lib/ldcjs/audio, which has its own tests -- but the recorder
// component itself is the real one, so this covers the handover too.
const put_file = vi.fn(async (_url: string, _file: File) => {});
const upload_link = vi.fn(async (_kit: string, folder: string, { name }: File) => {
  const path = folder ? `${folder}/${name}` : name;
  return { url: `put:${path}`, path, key: `7/${path}`, exists: "no" };
});

let stamp = "20261216T120000";

const graph = {
  analyze: vi.fn(),
  destroy: vi.fn(),
  worklet: { port: { onmessage: null as null | ((e: { data: unknown }) => void), postMessage: vi.fn() } },
};

vi.mock("../lib/ldcjs/service_config", () => ({ project_s3_available: () => true }));
vi.mock("../lib/ldcjs/s3_links", () => ({
  put_file: (url: string, file: File) => put_file(url, file),
  upload_link: (kit: string, folder: string, file: File) => upload_link(kit, folder, file),
}));
vi.mock("../lib/ldcjs/audio/main.js", () => ({
  getUserMedia: vi.fn(async () => ({ getTracks: () => [ { stop: vi.fn() } ] })),
  get_audio_context: vi.fn(() => ({ resume: async () => {}, audioWorklet: { addModule: async () => {} } })),
  create_node_graph: vi.fn(() => graph),
  create_blob: vi.fn(() => new Blob([ "RIFF" ], { type: "audio/wav" })),
  filename_from_date: () => stamp,
}));
vi.mock("../lib/ldcjs/audio/wave_riff.js", () => ({ WaveRiff: class { constructor(_n: string) {} } }));

import FileUploadTool from "./file_upload_tool.svelte";

const data = {
  project_name: "P", task_name: "T", may_upload: true, upload_task_set: true, upload_types: [ "wav", "json" ],
  s3_project: { project_id: 7, kit_uid: "k" },
};

function mount_tool(overrides = {}) {
  const recorder = make_recorder({ kit_uid: "k", task_user_id: 1, last_iid: 0, post: async () => ({}) });
  return render(FileUploadTool, { data, recorder, records: [], read_only: false, ...overrides });
}

async function flush() {
  for (let i = 0; i < 20; i++) { await tick(); await Promise.resolve(); }
}

async function record_a_take() {
  // After the first take the button reads "Record again", so match either.
  (screen.getByText(/^Record( again)?$/) as HTMLButtonElement).click();
  await flush();
  (screen.getByText("Stop") as HTMLButtonElement).click();
  await flush();
  graph.worklet.port.onmessage?.({ data: [ new Float32Array([ 0.1 ]) ] });
  await flush();
}

async function type_folder(value: string) {
  const folder = screen.getByTestId("upload-folder") as HTMLInputElement;
  folder.value = value;
  folder.dispatchEvent(new Event("input", { bubbles: true }));
  await flush();
}

async function choose(...files: File[]) {
  const input = screen.getByTestId("upload-files") as HTMLInputElement;
  Object.defineProperty(input, "files", { value: files, configurable: true });
  input.dispatchEvent(new Event("change", { bubbles: true }));
  await flush();
}

const names = () =>
  Array.from(document.querySelectorAll("[data-testid='upload-takes'] span")).map( (e) => e.textContent );
const upload_button = () => screen.getByTestId("upload-start") as HTMLButtonElement;
const written = () => put_file.mock.calls.map( ([ url ]) => url );

describe("file_upload_tool.svelte — recording into the upload queue", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    stamp = "20261216T120000";
    graph.worklet.port.onmessage = null;
    (window as unknown as { ldc: unknown }).ldc = { vars: { loop: new Map() } };
    URL.createObjectURL = vi.fn(() => "blob:take");
  });

  test("offers recording when uploading is allowed", async () => {
    const { container } = mount_tool();
    await tick();
    expect(container.querySelector("[data-testid='upload-record']")).not.toBeNull();
  });

  test("does not offer recording when the user may not upload", async () => {
    const { container } = mount_tool({ data: { ...data, may_upload: false } });
    await tick();
    expect(container.querySelector("[data-testid='upload-record']")).toBeNull();
    expect(container.querySelector("[data-testid='file-tool-reason']")).not.toBeNull();
  });

  test("does not offer recording on a read-only record of someone's uploads", async () => {
    const { container } = mount_tool({ read_only: true });
    await tick();
    expect(container.querySelector("[data-testid='upload-record']")).toBeNull();
  });

  test("the picker offers the types that can be uploaded", async () => {
    mount_tool();
    await tick();
    expect((screen.getByTestId("upload-files") as HTMLInputElement).accept).toBe(".wav,.json");
  });

  test("a take joins the queue and enables Upload", async () => {
    mount_tool();
    await tick();
    expect(upload_button().disabled).toBe(true);
    await record_a_take();
    expect(names()).toEqual([ "20261216T120000.wav" ]);
    expect(upload_button().disabled).toBe(false);
  });

  test("choosing files after recording does not discard the take", async () => {
    mount_tool();
    await record_a_take();
    await choose(new File([ "a" ], "interview.wav", { type: "audio/wav" }));
    expect(names()).toEqual([ "20261216T120000.wav" ]);
    expect(upload_button().textContent?.trim()).toBe("Upload 2 files");
  });

  test("one run uploads the take and the chosen file, under the folder", async () => {
    mount_tool();
    await type_folder("interviews/2026");
    await record_a_take();
    await choose(new File([ "a" ], "interview.wav", { type: "audio/wav" }));
    upload_button().click();
    await flush();

    expect(written()).toEqual([ "put:interviews/2026/20261216T120000.wav", "put:interviews/2026/interview.wav" ]);
    expect(names()).toEqual([]);   // the queue is emptied by a successful run
  });

  test("two takes in the same second get distinct names, so neither replaces the other", async () => {
    mount_tool();
    await record_a_take();
    await record_a_take();          // same stamp: the clock has not moved
    expect(names()).toEqual([ "20261216T120000.wav", "20261216T120000-2.wav" ]);

    upload_button().click();
    await flush();
    expect(written()).toEqual([ "put:20261216T120000.wav", "put:20261216T120000-2.wav" ]);
  });

  // The upload loop walks a snapshot of the queue, not the live derived value.
  // Without that, a take recorded during an upload lengthens the queue while
  // the rows array it is indexed against stays put, and the loop writes to
  // rows[i] === undefined. Reachable only by recording mid-upload, which no
  // other test here does.
  test("a take recorded during an upload joins the next run, not this one", async () => {
    let release: () => void = () => {};
    put_file.mockImplementationOnce(() => new Promise<void>( (r) => { release = () => r(); } ));

    mount_tool();
    await choose(new File([ "a" ], "interview.wav", { type: "audio/wav" }));
    upload_button().click();
    await flush();                   // the put is now in flight and waiting

    stamp = "20261216T130000";
    await record_a_take();           // recorded while the upload is running
    release();
    await flush();

    // Only the chosen file went, and no row was written past the end.
    expect(written()).toEqual([ "put:interview.wav" ]);
    expect(names()).toEqual([ "20261216T130000.wav" ]);
    expect(upload_button().disabled).toBe(false);

    upload_button().click();
    await flush();
    expect(written()).toEqual([ "put:interview.wav", "put:20261216T130000.wav" ]);
  });

  test("what's recorded is what the server said, and what happened", async () => {
    const recorder = make_recorder({ kit_uid: "k", task_user_id: 1, last_iid: 0, post: async () => ({}) });
    const record = vi.spyOn(recorder, "record");
    mount_tool({ recorder });
    upload_link.mockImplementationOnce(async () => ({ url: "put:x", path: "a.wav", key: "7/a.wav", exists: "yes" }));
    await choose(new File([ "abc" ], "a.wav", { type: "audio/wav" }));
    upload_button().click();
    await flush();
    expect(upload_link).toHaveBeenCalledWith("k", "", expect.objectContaining({ name: "a.wav", size: 3 }));
    expect(record.mock.calls[0]).toMatchObject([ "upload",
      { File: "a.wav", Key: "7/a.wav", Bytes: 3, Replaced: "yes", Result: "uploaded" } ]);

    upload_link.mockImplementationOnce(async () => { throw new Error("You may not upload to this project."); });
    await choose(new File([ "abc" ], "b.wav"));
    upload_button().click();
    await flush();
    expect(put_file).toHaveBeenCalledTimes(1);
    expect(record.mock.calls[1]).toMatchObject([ "upload",
      { File: "b.wav", Result: "failed: You may not upload to this project." } ]);
    expect(screen.getByText(/failed: You may not upload/)).toBeTruthy();
  });

  test("a take can be removed before uploading", async () => {
    mount_tool();
    await record_a_take();
    (screen.getByTestId("upload-take-remove") as HTMLButtonElement).click();
    await flush();
    expect(names()).toEqual([]);
    expect(upload_button().disabled).toBe(true);
  });

  test("the recorder offers no Save link here -- the take is for uploading", async () => {
    const { container } = mount_tool();
    await record_a_take();
    expect(container.querySelector("audio")).not.toBeNull();
    expect(container.querySelector("a[download]")).toBeNull();
  });
});
