// The speech engine's own files (onnxruntime's WebAssembly and the script that
// loads it), served by this app.
//
// Left alone, @huggingface/transformers fetches them from cdn.jsdelivr.net every
// time, though the build puts a copy beside the Worker. That is code from
// another site running in the page, and the Content-Security-Policy doesn't
// allow it.
//
// Two builds: the library picks the plain one for older Safari, and the asyncify
// one for everything else. It has chosen by the time we look, so go by the name
// it chose. These come with the library rather than from package.json, so they
// are always the version it expects.
import asyncify_js from 'onnxruntime-web/ort-wasm-simd-threaded.asyncify.mjs?url';
import asyncify_wasm from 'onnxruntime-web/ort-wasm-simd-threaded.asyncify.wasm?url';
import plain_js from 'onnxruntime-web/ort-wasm-simd-threaded.mjs?url';
import plain_wasm from 'onnxruntime-web/ort-wasm-simd-threaded.wasm?url';

const OURS = {
    'ort-wasm-simd-threaded.asyncify.mjs': asyncify_js,
    'ort-wasm-simd-threaded.asyncify.wasm': asyncify_wasm,
    'ort-wasm-simd-threaded.mjs': plain_js,
    'ort-wasm-simd-threaded.wasm': plain_wasm
};

// The library's { mjs, wasm } addresses, as ones on this site.
export function own_engine_files(paths){
    const own = {};
    for(const part of [ 'mjs', 'wasm' ]){
        const name = String(paths?.[part] ?? '').split('/').pop();
        // An update to the library that changed the names would otherwise show up
        // as "Failed to fetch".
        if(!OURS[name]) throw new Error(`this app has no copy of the speech engine file ${name || `for ${part}`}`);
        own[part] = OURS[name];
    }
    return own;
}
