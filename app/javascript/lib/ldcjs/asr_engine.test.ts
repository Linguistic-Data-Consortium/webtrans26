import { readFileSync } from "fs";
import { describe, expect, test } from "vitest";
import { own_engine_files } from "./asr_engine";

const cdn = "https://cdn.jsdelivr.net/npm/onnxruntime-web@1.31.0/dist/";

describe("the speech engine's files", () => {
  test.each([ ".asyncify", "" ])("the ort-wasm-simd-threaded%s build comes from this site", (build) => {
    const own = own_engine_files({
      mjs: `${cdn}ort-wasm-simd-threaded${build}.mjs`,
      wasm: `${cdn}ort-wasm-simd-threaded${build}.wasm`,
    });
    for (const part of [ "mjs", "wasm" ] as const) {
      expect(own[part]).not.toMatch(/^https?:/);
      expect(own[part]).toContain(`ort-wasm-simd-threaded${build}`);
      expect(own[part]).toMatch(new RegExp(`\\.${part}$`));
    }
  });

  test("a file there is no copy of is named, not fetched from elsewhere", () => {
    expect(() => own_engine_files({ mjs: `${cdn}ort-new.mjs`, wasm: `${cdn}ort-new.wasm` })).toThrow(/ort-new\.mjs/);
    expect(() => own_engine_files(undefined)).toThrow(/no copy of the speech engine/);
  });

  // The two builds above are the ones the installed library can choose. If an
  // update adds another, this is where to find out.
  test("the library still chooses between the same two", () => {
    const library = readFileSync("node_modules/@huggingface/transformers/src/backends/onnx.js", "utf8");
    const suffixes = [ ...library.matchAll(/wasmPathSuffix = '([^']*)'/g) ].map((m) => m[1]);
    expect(suffixes.sort()).toEqual([ "", ".asyncify" ]);
  });

  test("the Worker uses them", () => {
    const worker = readFileSync("app/javascript/lib/ldcjs/local_asr_worker.js", "utf8");
    expect(worker).toContain("wasmPaths = own_engine_files(");
  });
});
